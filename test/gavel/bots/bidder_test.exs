defmodule Gavel.Bots.BidderTest do
  use ExUnit.Case, async: false

  alias Gavel.Bots.Bidder
  alias Gavel.Rules.Bid
  alias Gavel.Rules.View

  defmodule FakeAuctions do
    use Agent

    def start_link(opts), do: Agent.start_link(fn -> opts end, name: __MODULE__)

    def dispatch(id, command) do
      Agent.get_and_update(__MODULE__, fn state ->
        send(state.owner, {:call, id, command})

        case command do
          :view ->
            {state.view, state}

          {:place_bid, _, _, _} ->
            [reply | rest] = state.replies
            {reply, %{state | replies: if(rest == [], do: [reply], else: rest)}}
        end
      end)
    end
  end

  setup do
    start_supervised!(
      {FakeAuctions,
       %{
         owner: self(),
         view: {:view, %View{minimum_next_bid: 950}},
         replies: [{:rejected, :too_late}]
       }}
    )

    :ok
  end

  test "a fixed seed reproduces auction choices and amounts with fresh request ids" do
    first = outcomes(6)
    second = outcomes(6)

    assert Enum.map(first, &{&1.auction_id, &1.amount}) ==
             Enum.map(second, &{&1.auction_id, &1.amount})

    assert length(Enum.uniq_by(first, & &1.request_id)) == 6

    assert MapSet.disjoint?(
             MapSet.new(first, & &1.request_id),
             MapSet.new(second, & &1.request_id)
           )

    assert length(Enum.uniq_by(first, & &1.auction_id)) > 1
    assert length(Enum.uniq_by(first, & &1.amount)) > 1

    for outcome <- first ++ second do
      assert outcome.auction_id in ["a", "b", "c"]
      assert outcome.amount in [950, 1_000, 1_050]
      assert outcome.bidder == "bot_7"
      assert outcome.outcome == {:rejected, :too_late}
      assert {:ok, _} = Ecto.UUID.cast(outcome.request_id)
    end
  end

  test "retries an unavailable bid with the same command and reports each reply" do
    duplicate = {:duplicate, %Bid{}, %View{}}
    Agent.update(FakeAuctions, &%{&1 | replies: [{:error, :unavailable}, duplicate]})
    pid = start_bidder()

    assert_receive {:call, id, :view}, 1_000
    assert_receive {:call, ^id, {:place_bid, request_id, "bot_7", amount} = command}, 1_000
    assert_receive {:outcome, %{request_id: ^request_id, outcome: {:error, :unavailable}}}, 1_000
    assert_receive {:call, ^id, ^command}, 1_000

    assert_receive {:outcome, %{request_id: ^request_id, amount: ^amount, outcome: ^duplicate}},
                   1_000

    GenServer.stop(pid)
  end

  test "stops retrying after three retries and starts a fresh request next step" do
    Agent.update(FakeAuctions, &%{&1 | replies: [{:error, :unavailable}]})
    pid = start_bidder()
    replies = for _ <- 1..4, do: receive_outcome()
    assert length(Enum.uniq_by(replies, & &1.request_id)) == 1
    next = receive_outcome()
    assert next.request_id != hd(replies).request_id
    GenServer.stop(pid)
  end

  test "reports view failures without placing a bid and continues after think time" do
    Agent.update(FakeAuctions, &%{&1 | view: {:error, :unavailable}})
    started_at = System.monotonic_time(:millisecond)
    pid = start_bidder()
    assert_receive {:call, _, :view}, 1_000
    assert System.monotonic_time(:millisecond) - started_at >= 50
    outcome = receive_outcome()
    assert outcome.request_id == nil
    assert outcome.amount == nil
    assert outcome.outcome == {:error, :unavailable}
    refute_receive {:call, _, {:place_bid, _, _, _}}, 40
    assert_receive {:call, _, :view}, 1_000
    GenServer.stop(pid)
  end

  test "uses the current price band for increments including a crossed boundary" do
    for {high, minimum, increment} <- [
          {nil, 1_000, 100},
          {950, 1_000, 50},
          {9_900, 10_000, 100},
          {99_500, 100_000, 500},
          {100_000, 102_500, 2_500}
        ] do
      view = %View{minimum_next_bid: minimum, high_bid: if(high, do: %Bid{amount: high})}
      Agent.update(FakeAuctions, &%{&1 | view: {:view, view}})
      amounts = Enum.map(outcomes(6), & &1.amount)
      assert Enum.all?(amounts, &(&1 in [minimum, minimum + increment, minimum + 2 * increment]))
      assert Enum.any?(amounts, &(&1 > minimum))
    end
  end

  defp start_bidder do
    owner = self()

    child =
      {Bidder,
       number: 7,
       seed: 42,
       auction_ids: ["a", "b", "c"],
       auctions: FakeAuctions,
       sink: fn outcome -> send(owner, {:outcome, outcome}) end}

    start_supervised!(Supervisor.child_spec(child, id: make_ref(), restart: :temporary))
  end

  defp outcomes(count) do
    pid = start_bidder()
    outcomes = for _ <- 1..count, do: receive_outcome()
    GenServer.stop(pid)
    outcomes
  end

  defp receive_outcome do
    assert_receive {:outcome, outcome}, 1_000
    outcome
  end
end
