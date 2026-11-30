defmodule Gavel.Check do
  @moduledoc """
  Checks committed auction logs for sequence gaps.
  """

  import Ecto.Query

  alias Gavel.Repo
  alias Gavel.Store.EventRecord

  @spec run([map()]) :: %{ok: boolean(), violations: [map()], stats: map()}
  def run(_acks) do
    violations =
      from(e in EventRecord, order_by: [asc: e.auction_id, asc: e.seq])
      |> Repo.all()
      |> Enum.chunk_by(& &1.auction_id)
      |> Enum.flat_map(&sequence_violations/1)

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
end
