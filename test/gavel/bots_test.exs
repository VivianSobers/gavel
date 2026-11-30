defmodule Gavel.BotsTest do
  use Gavel.DataCase, async: false

  alias Gavel.Bots
  alias Gavel.Clock
  alias Gavel.Store

  setup do
    Clock.Test.set(1_800_000_000_000)
    :ok
  end

  test "creates the requested auctions with staggered end times and load settings" do
    ids = Bots.setup_auctions(12, 100, 42)

    assert length(ids) == 12
    assert length(Enum.uniq(ids)) == 12
    assert MapSet.new(Store.open_auction_ids()) == MapSet.new(ids)

    configs = configs(ids)

    for config <- configs do
      assert config.seller == "bot_seller"
      assert config.ends_at in (Clock.now_ms() + 80_000)..(Clock.now_ms() + 120_000)
      assert config.snipe_window_ms == 5_000
      assert config.extension_ms == 5_000
    end

    assert Enum.any?(configs, &(&1.ends_at < Clock.now_ms() + 100_000))
    assert Enum.any?(configs, &(&1.ends_at > Clock.now_ms() + 100_000))
    assert length(Enum.uniq_by(configs, & &1.ends_at)) > 1
  end

  test "a fixed seed reproduces end times" do
    first = Bots.setup_auctions(5, 60, 42) |> configs()
    second = Bots.setup_auctions(5, 60, 42) |> configs()

    assert Enum.map(first, & &1.ends_at) == Enum.map(second, & &1.ends_at)
  end

  test "a zero count creates no auctions" do
    assert Bots.setup_auctions(0, 60, 42) == []
    assert Store.open_auction_ids() == []
  end

  defp configs(ids) do
    Enum.map(ids, fn id ->
      assert {:ok, [opened]} = Store.load(id)
      opened.config
    end)
  end
end
