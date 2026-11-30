defmodule Gavel.Bots do
  @moduledoc """
  Auction setup for seeded load runs.
  """

  alias Gavel.Clock
  alias Gavel.Rules.Config
  alias Gavel.Store

  @doc """
  Creates auctions and returns their ids, with durations within 20% of `seconds`.
  """
  @spec setup_auctions(non_neg_integer(), pos_integer(), integer()) :: [binary()]
  def setup_auctions(count, seconds, seed) when count >= 0 and seconds > 0 do
    now = Clock.now_ms()
    spread = seconds * 200
    random = :rand.seed_s(:exsss, {seed, seed, seed})

    {ids, _random} =
      Enum.map_reduce(1..count//1, random, fn number, random ->
        {offset, random} = :rand.uniform_s(2 * spread + 1, random)

        config = %Config{
          title: "Load auction #{number}",
          seller: "bot_seller",
          starting_price: 100,
          reserve: nil,
          ends_at: now + seconds * 1_000 - spread + offset - 1,
          snipe_window_ms: 5_000,
          extension_ms: 5_000,
          max_extensions: 10
        }

        {:ok, id} = Store.create_auction(config)
        {id, random}
      end)

    ids
  end
end
