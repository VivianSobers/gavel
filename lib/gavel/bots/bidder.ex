defmodule Gavel.Bots.Bidder do
  @moduledoc """
  A seeded bidder with 50–500 ms between steps.

  Options are `:number`, `:seed`, a nonempty `:auction_ids` list, and a `:sink`
  function. `:auctions` defaults to `Gavel.Router` and implements `dispatch/2`.
  The sink receives each reply as `%{auction_id:, request_id:, bidder:, amount:,
  outcome:}`. View failures have nil request ids and amounts; bid retries retain
  both and report each attempt's reply unchanged.
  """

  use GenServer

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  @impl true
  def init(opts) do
    seed = Keyword.fetch!(opts, :seed)
    [_ | _] = ids = Keyword.fetch!(opts, :auction_ids)

    state = %{
      handle: "bot_#{Keyword.fetch!(opts, :number)}",
      random: :rand.seed_s(:exsss, {seed, seed, seed}),
      auction_ids: ids,
      auctions: Keyword.get(opts, :auctions, Gavel.Router),
      sink: Keyword.fetch!(opts, :sink)
    }

    {:ok, schedule(state)}
  end

  @impl true
  def handle_info(:step, state) do
    {index, random} = :rand.uniform_s(length(state.auction_ids), state.random)
    id = Enum.at(state.auction_ids, index - 1)
    state = %{state | random: random}

    {:noreply, state |> step(id) |> schedule()}
  end

  defp step(state, id) do
    case state.auctions.dispatch(id, :view) do
      {:view, view} ->
        {roll, random} = :rand.uniform_s(3, state.random)
        price = if view.high_bid, do: view.high_bid.amount, else: view.minimum_next_bid
        amount = view.minimum_next_bid + (roll - 1) * increment(price)
        command = {:place_bid, Ecto.UUID.generate(), state.handle, amount}
        bid(state, id, command, 3)
        %{state | random: random}

      reply ->
        report(state, id, nil, nil, reply)
        state
    end
  end

  defp bid(state, id, {:place_bid, request_id, _, amount} = command, retries) do
    reply = state.auctions.dispatch(id, command)
    report(state, id, request_id, amount, reply)

    if reply == {:error, :unavailable} and retries > 0 do
      bid(state, id, command, retries - 1)
    end
  end

  defp report(state, id, request_id, amount, reply) do
    state.sink.(%{
      auction_id: id,
      request_id: request_id,
      bidder: state.handle,
      amount: amount,
      outcome: reply
    })
  end

  defp schedule(state) do
    {delay, random} = :rand.uniform_s(451, state.random)
    Process.send_after(self(), :step, delay + 49)
    %{state | random: random}
  end

  defp increment(price) when price < 1_000, do: 50
  defp increment(price) when price < 10_000, do: 100
  defp increment(price) when price < 100_000, do: 500
  defp increment(_price), do: 2_500
end
