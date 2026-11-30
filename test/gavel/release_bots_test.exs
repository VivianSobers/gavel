defmodule Gavel.ReleaseBotsTest do
  use Gavel.DataCase, async: false

  alias Gavel.Bots.Bidder
  alias Gavel.Clock

  @tag :tmp_dir
  test "runs supervised bidders, stops them, and saves acknowledgements and config", %{
    tmp_dir: dir
  } do
    Clock.Test.set(1_800_000_000_000)
    path = Path.join([dir, "run", "acks.jsonl"])
    opts = [auctions: 2, bidders: 3, duration_s: 2, seed: 1, auction_seconds: 30, ack_file: path]
    started = System.monotonic_time(:millisecond)
    task = Task.async(fn -> Gavel.Release.bots(opts) end)

    assert eventually(fn -> File.exists?(path) and File.stat!(path).size > 0 end)
    {:links, links} = Process.info(task.pid, :links)
    supervisor = Enum.find(links, &(&1 != self()))
    children = Supervisor.which_children(supervisor)
    assert Enum.count(children, fn {_, _, _, modules} -> Bidder in modules end) == 3
    refs = Enum.map(children, fn {_, pid, _, _} -> {Process.monitor(pid), pid} end)

    assert Task.await(task, 5_000) == :ok
    assert System.monotonic_time(:millisecond) - started >= 2_000

    for {ref, pid} <- refs do
      assert_receive {:DOWN, ^ref, :process, ^pid, _}
    end

    assert Jason.decode!(File.read!(Path.join(dir, "run/config.json"))) ==
             Map.new(opts, fn {key, value} -> {Atom.to_string(key), value} end)

    acks = path |> File.stream!() |> Enum.map(&Jason.decode!/1)
    assert Enum.any?(acks, &(&1["outcome"] == "accepted"))
    ids = Gavel.Store.open_auction_ids()
    assert length(ids) == 2
    assert Enum.all?(acks, &(&1["auction_id"] in ids))
    assert Enum.all?(acks, &(&1["bidder"] in ["bot_1", "bot_2", "bot_3"]))
  end

  defp eventually(check, attempts \\ 100)
  defp eventually(_check, 0), do: false

  defp eventually(check, attempts) do
    if check.() do
      true
    else
      Process.sleep(10)
      eventually(check, attempts - 1)
    end
  end
end
