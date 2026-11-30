defmodule Gavel.CheckTest do
  use Gavel.DataCase, async: false

  alias Gavel.Check
  alias Gavel.Clock
  alias Gavel.Rules.Bid
  alias Gavel.Rules.Config
  alias Gavel.Rules.Event
  alias Gavel.Store.AuctionRecord
  alias Gavel.Store.Codec
  alias Gavel.Store.EventRecord

  @ends_at 1_700_000_000_000

  setup do
    Clock.Test.set(@ends_at)
  end

  test "reports auction and bid totals alongside unacknowledged bids" do
    first = insert_log([1, 2, 3])
    insert_log([1, 2])
    insert_log([1])

    assert Check.run([ack(first, "req-2", 2_000, "accepted")]) == %{
             ok: true,
             violations: [],
             stats: %{auctions: 3, bids: 3, stored_unacked: 2}
           }
  end

  test "reports every unclosed auction only after the ten second grace period" do
    overdue = for _ <- 1..2, do: insert_log([1])

    for now <- [@ends_at - 1, @ends_at, @ends_at + 9_999, @ends_at + 10_000] do
      Clock.Test.set(now)
      assert %{ok: true, violations: []} = Check.run([])
    end

    Clock.Test.set(@ends_at + 10_001)
    assert %{ok: false, violations: violations} = Check.run([])

    assert Enum.sort_by(violations, & &1.auction_id) ==
             Enum.sort_by(
               for(auction_id <- overdue, do: %{auction_id: auction_id, kind: "unclosed"}),
               & &1.auction_id
             )
  end

  test "uses the extended end time for the close grace period" do
    auction_id =
      insert_log([1], snipe_window_ms: 5_000, extension_ms: 30_000, max_extensions: 1)

    {:ok, epoch} = Gavel.Store.acquire_lease(auction_id, "node1")
    bid = %Bid{request_id: "late", bidder: "bidder", amount: 1_000, at: @ends_at - 1_000}

    assert {:ok, 3} =
             Gavel.Store.append(
               auction_id,
               1,
               [
                 %Event{type: :bid_accepted, bid: bid},
                 %Event{type: :extended, ends_at: @ends_at + 29_000}
               ],
               epoch
             )

    Clock.Test.set(@ends_at + 39_000)
    assert %{ok: true, violations: []} = Check.run([])
    Clock.Test.advance(1)

    assert %{ok: false, violations: [%{auction_id: ^auction_id, kind: "unclosed"}]} =
             Check.run([])
  end

  test "requires a single final close with the expected winner" do
    auction_id = insert_log([1, 2])
    {:ok, [_, %{bid: winner}]} = Gavel.Store.load(auction_id)
    {:ok, epoch} = Gavel.Store.acquire_lease(auction_id, "node1")
    close = %Event{type: :closed, winner: winner}
    Clock.Test.set(@ends_at + 10_001)

    assert {:ok, 3} = Gavel.Store.append(auction_id, 2, [close], epoch)
    assert %{ok: true, violations: []} = Check.run([])

    record = Repo.get_by!(EventRecord, auction_id: auction_id, seq: 3)
    record |> change(payload: %{"winner" => nil}) |> Repo.update!()

    assert %{ok: false, violations: [%{kind: "invalid_history"}]} = Check.run([])

    {_, payload, _} = Codec.encode(close)
    record |> change(payload: payload) |> Repo.update!()
    assert {:ok, 4} = Gavel.Store.append(auction_id, 3, [close], epoch)
    assert %{ok: false, violations: [%{kind: "invalid_history"}]} = Check.run([])

    Repo.get_by!(EventRecord, auction_id: auction_id, seq: 4) |> Repo.delete!()

    bid = %Bid{request_id: "after-close", bidder: "another", amount: 3_000, at: 200}

    assert {:ok, 4} =
             Gavel.Store.append(auction_id, 3, [%Event{type: :bid_accepted, bid: bid}], epoch)

    assert %{ok: false, violations: [%{kind: "invalid_history"}]} = Check.run([])
  end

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
    assert Check.run([]) == %{
             ok: true,
             violations: [],
             stats: %{auctions: 0, bids: 0, stored_unacked: 0}
           }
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

  defp insert_log(seqs, overrides \\ []) do
    config =
      struct!(
        %Config{
          title: "Lot",
          seller: "seller",
          starting_price: 1_000,
          reserve: nil,
          ends_at: @ends_at,
          snipe_window_ms: 0,
          extension_ms: 0,
          max_extensions: 0
        },
        overrides
      )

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
