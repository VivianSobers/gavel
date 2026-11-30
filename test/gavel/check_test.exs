defmodule Gavel.CheckTest do
  use Gavel.DataCase, async: true

  alias Gavel.Check
  alias Gavel.Store.AuctionRecord
  alias Gavel.Store.EventRecord

  test "reports the first missing sequence in every gapped auction log" do
    middle_gap = insert_log([1, 3, 4])
    missing_start = insert_log([2, 3])
    insert_log([1, 2])

    assert %{ok: false, violations: violations, stats: %{}} = Check.run([])

    assert Enum.sort_by(violations, & &1.auction_id) ==
             Enum.sort_by(
               [
                 %{auction_id: middle_gap, kind: "gap", at_seq: 2},
                 %{auction_id: missing_start, kind: "gap", at_seq: 1}
               ],
               & &1.auction_id
             )
  end

  test "accepts contiguous logs independently of insertion order and other auctions" do
    insert_log([3, 1, 2])
    insert_log([1])

    assert %{ok: true, violations: [], stats: %{}} = Check.run([])
  end

  test "accepts an empty database" do
    assert %{ok: true, violations: [], stats: %{}} = Check.run([])
  end

  defp insert_log(seqs) do
    auction =
      Repo.insert!(%AuctionRecord{
        title: "Lot",
        seller: "seller",
        config: %{},
        ends_at: DateTime.utc_now()
      })

    for seq <- seqs do
      Repo.insert!(%EventRecord{
        auction_id: auction.id,
        seq: seq,
        type: "opened",
        payload: %{}
      })
    end

    auction.id
  end
end
