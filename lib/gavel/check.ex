defmodule Gavel.Check do
  @moduledoc """
  Checks committed auction logs for sequence gaps and invalid histories.
  """

  import Ecto.Query

  alias Gavel.Repo
  alias Gavel.Rules
  alias Gavel.Store.Codec
  alias Gavel.Store.EventRecord

  @spec run([map()]) :: %{ok: boolean(), violations: [map()], stats: map()}
  def run(_acks) do
    violations =
      from(e in EventRecord, order_by: [asc: e.auction_id, asc: e.seq])
      |> Repo.all()
      |> Enum.chunk_by(& &1.auction_id)
      |> Enum.flat_map(fn records ->
        sequence_violations(records) ++ history_violations(records)
      end)

    %{ok: violations == [], violations: violations, stats: %{}}
  end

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

  defp history_violations([first | _] = records) do
    events = Enum.map(records, &Codec.decode(&1.type, &1.payload))

    case Rules.validate_history(events) do
      {:ok, _view} -> []
      {:error, _reason} -> [%{auction_id: first.auction_id, kind: "invalid_history"}]
    end
  end
end
