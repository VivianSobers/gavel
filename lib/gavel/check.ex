defmodule Gavel.Check do
  @moduledoc """
  Checks committed auction logs and acknowledged bids for consistency.
  """

  import Ecto.Query

  alias Gavel.Clock
  alias Gavel.Repo
  alias Gavel.Rules
  alias Gavel.Store.AuctionRecord
  alias Gavel.Store.Codec
  alias Gavel.Store.EventRecord

  @spec run([map()]) :: %{ok: boolean(), violations: [map()], stats: map()}
  def run(acks) do
    now = Clock.now_ms()
    records = Repo.all(from(e in EventRecord, order_by: [asc: e.auction_id, asc: e.seq]))
    definite_acks = Enum.filter(acks, &(Map.fetch!(&1, "outcome") in ["accepted", "duplicate"]))

    bids =
      records
      |> Enum.reject(&is_nil(&1.request_id))
      |> Enum.group_by(&{&1.auction_id, &1.request_id}, &Map.fetch!(&1.payload, "amount"))

    violations =
      records
      |> Enum.chunk_by(& &1.auction_id)
      |> Enum.flat_map(fn records ->
        sequence_violations(records) ++ history_violations(records, now)
      end)
      |> Kernel.++(ack_violations(definite_acks, bids))

    stored_unacked = bids |> Map.drop(Enum.map(definite_acks, &ack_key/1)) |> map_size()

    %{
      ok: violations == [],
      violations: violations,
      stats: %{
        auctions: Repo.aggregate(AuctionRecord, :count),
        bids: Enum.count(records, &(&1.type == "bid_accepted")),
        stored_unacked: stored_unacked
      }
    }
  end

  defp ack_violations(acks, bids) do
    Enum.flat_map(acks, fn ack ->
      amount = Map.fetch!(ack, "amount")

      kind =
        case Map.get(bids, ack_key(ack), []) do
          [^amount] -> nil
          [] -> "lost_ack"
          [_] -> "amount_mismatch"
          _ -> "duplicate_request"
        end

      if kind do
        {auction_id, request_id} = ack_key(ack)
        [%{auction_id: auction_id, request_id: request_id, kind: kind}]
      else
        []
      end
    end)
  end

  defp ack_key(ack), do: {Map.fetch!(ack, "auction_id"), Map.fetch!(ack, "request_id")}

  defp sequence_violations(records) do
    records
    |> Enum.with_index(1)
    |> Enum.find_value(fn {record, expected_seq} ->
      if record.seq != expected_seq do
        %{auction_id: record.auction_id, kind: "gap", at_seq: expected_seq}
      end
    end)
    |> List.wrap()
  end

  defp history_violations([first | _] = records, now) do
    events = Enum.map(records, &Codec.decode(&1.type, &1.payload))

    case Rules.validate_history(events) do
      {:ok, %{status: :open, ends_at: ends_at}} when ends_at + 10_000 < now ->
        [%{auction_id: first.auction_id, kind: "unclosed"}]

      {:ok, _view} ->
        []

      {:error, _reason} ->
        [%{auction_id: first.auction_id, kind: "invalid_history"}]
    end
  end
end
