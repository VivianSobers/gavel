defmodule Gavel.CheckTest do
  use Gavel.DataCase, async: true

  alias Gavel.Check
  alias Gavel.Rules.Bid
  alias Gavel.Rules.Config
  alias Gavel.Rules.Event
  alias Gavel.Store.AuctionRecord
  alias Gavel.Store.Codec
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

  test "reports every history with a tampered bid amount" do
    tampered = for _ <- 1..2, do: insert_log([1, 2])
    insert_log([1, 2, 3])

    for auction_id <- tampered do
      record = Repo.get_by!(EventRecord, auction_id: auction_id, seq: 2)
      payload = Map.put(record.payload, "amount", 500)
      record |> change(payload: payload) |> Repo.update!()
    end

    assert %{ok: false, violations: violations} = Check.run([])

    assert Enum.sort_by(violations, & &1.auction_id) ==
             Enum.sort_by(
               for(
                 auction_id <- tampered,
                 do: %{auction_id: auction_id, kind: "invalid_history"}
               ),
               & &1.auction_id
             )
  end

  test "reports accepted and duplicate acknowledgements missing from their auction" do
    other_auction = insert_log([1, 2])
    empty_auction = insert_log([1])
    absent_auction = Ecto.UUID.generate()

    acks = [
      ack(empty_auction, "req-2", 2_000, "accepted"),
      ack(other_auction, "missing", 3_000, "duplicate"),
      ack(absent_auction, "req-2", 2_000, "accepted")
    ]

    assert %{ok: false, violations: violations} = Check.run(acks)

    assert violations == [
             %{auction_id: empty_auction, request_id: "req-2", kind: "lost_ack"},
             %{auction_id: other_auction, request_id: "missing", kind: "lost_ack"},
             %{auction_id: absent_auction, request_id: "req-2", kind: "lost_ack"}
           ]
  end

  test "reports acknowledgement amounts that differ from the stored bid" do
    auction_id = insert_log([1, 2, 3])

    acks = [
      ack(auction_id, "req-2", 2_001, "accepted"),
      ack(auction_id, "req-3", 3_001, "duplicate")
    ]

    assert %{ok: false, violations: violations} = Check.run(acks)

    assert violations == [
             %{auction_id: auction_id, request_id: "req-2", kind: "amount_mismatch"},
             %{auction_id: auction_id, request_id: "req-3", kind: "amount_mismatch"}
           ]
  end

  test "accepts repeated acknowledgements of a single stored bid per auction" do
    first = insert_log([1, 2])
    second = insert_log([1, 2])

    acks = [
      ack(first, "req-2", 2_000, "accepted"),
      ack(first, "req-2", 2_000, "duplicate"),
      ack(first, "req-2", 2_000, "duplicate"),
      ack(second, "req-2", 2_000, "duplicate")
    ]

    assert %{ok: true, violations: [], stats: %{stored_unacked: 0}} = Check.run(acks)
  end

  test "counts stored bids without definite acknowledgements without a violation" do
    first = insert_log([1, 2, 3, 4])
    insert_log([1, 2])

    acks = [
      ack(first, "req-2", 2_000, "accepted"),
      ack(first, "req-2", 2_000, "duplicate"),
      ack(first, "req-3", 3_000, "unavailable"),
      ack(first, "not-stored", 5_000, "rejected")
    ]

    assert %{ok: true, violations: [], stats: %{stored_unacked: 3}} = Check.run(acks)
    assert %{ok: true, violations: [], stats: %{stored_unacked: 4}} = Check.run([])
  end

  defp ack(auction_id, request_id, amount, outcome) do
    %{
      "auction_id" => auction_id,
      "request_id" => request_id,
      "amount" => amount,
      "outcome" => outcome
    }
  end

  defp insert_log(seqs) do
    config = %Config{
      title: "Lot",
      seller: "seller",
      starting_price: 1_000,
      reserve: nil,
      ends_at: 1_700_000_000_000,
      snipe_window_ms: 0,
      extension_ms: 0,
      max_extensions: 0
    }

    {_, config_payload, _} = Codec.encode(%Event{type: :opened, config: config})

    auction =
      Repo.insert!(%AuctionRecord{
        title: "Lot",
        seller: "seller",
        config: config_payload,
        ends_at: DateTime.from_unix!(config.ends_at * 1_000, :microsecond)
      })

    for seq <- seqs do
      event =
        if seq == Enum.min(seqs) do
          %Event{type: :opened, config: config}
        else
          %Event{
            type: :bid_accepted,
            bid: %Bid{
              request_id: "req-#{seq}",
              bidder: "bidder_#{seq}",
              amount: seq * 1_000,
              at: 100
            }
          }
        end

      {type, payload, request_id} = Codec.encode(event)

      Repo.insert!(%EventRecord{
        auction_id: auction.id,
        seq: seq,
        type: type,
        payload: payload,
        request_id: request_id
      })
    end

    auction.id
  end
end
