defmodule Gavel.Bots.AckLogTest do
  use ExUnit.Case, async: false

  alias Gavel.Bots.AckLog
  alias Gavel.Clock
  alias Gavel.Rules.Bid
  alias Gavel.Rules.View

  setup do
    Clock.Test.set(1_800_000_000_000)
    :ok
  end

  @tag :tmp_dir
  test "writes parseable acknowledgements in order with all four outcomes", %{tmp_dir: dir} do
    path = Path.join(dir, "acks.jsonl")
    pid = start_supervised!({AckLog, path: path})

    replies = [
      {:accepted, %Bid{}, %View{}},
      {:duplicate, %Bid{}, %View{}},
      {:rejected, {:below_minimum, 1_100}},
      {:error, :unavailable}
    ]

    for {reply, index} <- Enum.with_index(replies, 1) do
      assert :ok = AckLog.append(pid, acknowledgement(index, reply))
    end

    contents = File.read!(path)
    assert String.ends_with?(contents, "\n")
    lines = contents |> String.split("\n", trim: true) |> Enum.map(&Jason.decode!/1)

    assert Enum.map(lines, & &1["outcome"]) ==
             ["accepted", "duplicate", "rejected", "unavailable"]

    for {line, index} <- Enum.with_index(lines, 1) do
      assert Map.delete(line, "at") == %{
               "request_id" => "request_#{index}",
               "auction_id" => "auction_#{index}",
               "bidder" => "bot_\"7\n",
               "amount" => index * 100,
               "outcome" =>
                 Enum.at(["accepted", "duplicate", "rejected", "unavailable"], index - 1)
             }

      assert line["at"] == 1_800_000_000_000
    end
  end

  @tag :tmp_dir
  test "appends without replacing earlier records after restart", %{tmp_dir: dir} do
    path = Path.join(dir, "acks.jsonl")
    pid = start_supervised!({AckLog, path: path})
    assert :ok = AckLog.append(pid, acknowledgement(1, {:rejected, :too_late}))
    stop_supervised!(AckLog)
    pid = start_supervised!({AckLog, path: path})
    assert :ok = AckLog.append(pid, acknowledgement(2, {:error, :unavailable}))
    stop_supervised!(AckLog)

    assert path |> File.stream!() |> Enum.map(&Jason.decode!(&1)["request_id"]) ==
             ["request_1", "request_2"]
  end

  @tag :tmp_dir
  test "omits view failures without a bid request", %{tmp_dir: dir} do
    path = Path.join(dir, "acks.jsonl")
    pid = start_supervised!({AckLog, path: path})
    failure = %{acknowledgement(1, {:error, :unavailable}) | request_id: nil, amount: nil}
    assert :ok = AckLog.append(pid, failure)
    assert File.read!(path) == ""
  end

  defp acknowledgement(index, reply) do
    %{
      request_id: "request_#{index}",
      auction_id: "auction_#{index}",
      bidder: "bot_\"7\n",
      amount: index * 100,
      outcome: reply
    }
  end
end
