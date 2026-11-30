defmodule Gavel.Bots.AckLog do
  @moduledoc """
  Serializes bid acknowledgements to an append-only JSONL file.

  Start with `path: path`, then use `append/2` as a bidder sink. Each call
  writes before returning. View failures without a request id are omitted;
  `at` is the receipt time in Unix milliseconds.
  """

  use GenServer

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  def append(pid, acknowledgement), do: GenServer.call(pid, {:append, acknowledgement})

  @impl true
  def init(opts) do
    {:ok, File.open!(Keyword.fetch!(opts, :path), [:append, :binary])}
  end

  @impl true
  def handle_call({:append, %{request_id: nil}}, _from, file) do
    {:reply, :ok, file}
  end

  def handle_call({:append, acknowledgement}, _from, file) do
    record =
      acknowledgement
      |> Map.take([:request_id, :auction_id, :bidder, :amount])
      |> Map.put(:outcome, outcome(acknowledgement.outcome))
      |> Map.put(:at, Gavel.Clock.now_ms())

    :ok = IO.binwrite(file, [Jason.encode_to_iodata!(record), "\n"])
    {:reply, :ok, file}
  end

  @impl true
  def terminate(_reason, file), do: File.close(file)

  defp outcome({:accepted, _bid, _view}), do: "accepted"
  defp outcome({:duplicate, _bid, _view}), do: "duplicate"
  defp outcome({:rejected, _reason}), do: "rejected"
  defp outcome({:error, :unavailable}), do: "unavailable"
end
