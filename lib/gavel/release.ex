defmodule Gavel.Release do
  @moduledoc """
  Used for executing DB release tasks when run in production without Mix
  installed.
  """
  alias Gavel.Bots
  alias Gavel.Bots.AckLog
  alias Gavel.Bots.Bidder

  @app :gavel

  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end

    :ok
  end

  @doc "Prints a JSON consistency report and exits with its result."
  @spec check(Path.t()) :: no_return()
  def check(ack_file) do
    load_app()
    acks = ack_file |> File.stream!() |> Enum.map(&Jason.decode!/1)
    {:ok, report, _} = Ecto.Migrator.with_repo(Gavel.Repo, fn _ -> Gavel.Check.run(acks) end)
    IO.puts(Jason.encode!(report, pretty: true))
    System.halt(if report.ok, do: 0, else: 1)
  end

  @doc "Runs a seeded load session and saves its acknowledgements and configuration."
  @spec bots(keyword()) :: :ok
  def bots(opts) do
    load_app()

    unless Process.whereis(Gavel.Supervisor) do
      endpoint = Application.fetch_env!(@app, GavelWeb.Endpoint)
      Application.put_env(@app, GavelWeb.Endpoint, Keyword.put(endpoint, :server, false))
    end

    {:ok, _} = Application.ensure_all_started(@app)
    config = bot_config(opts)
    directory = Path.dirname(config[:ack_file])
    File.mkdir_p!(directory)
    ids = Bots.setup_auctions(config[:auctions], config[:auction_seconds], config[:seed])

    {:ok, supervisor} =
      Supervisor.start_link([{AckLog, path: config[:ack_file]}],
        strategy: :one_for_one
      )

    try do
      [{_, log, _, _}] = Supervisor.which_children(supervisor)

      for number <- 1..config[:bidders]//1 do
        child =
          Supervisor.child_spec(
            {Bidder,
             number: number,
             seed: config[:seed] + number,
             auction_ids: ids,
             sink: &AckLog.append(log, &1)},
            id: {:bidder, number}
          )

        {:ok, _} = Supervisor.start_child(supervisor, child)
      end

      Process.sleep(config[:duration_s] * 1_000)
    after
      Supervisor.stop(supervisor, :normal, :infinity)
    end

    File.write!(Path.join(directory, "config.json"), Jason.encode!(Map.new(config), pretty: true))
    IO.puts(config[:ack_file])
    :ok
  end

  defp bot_config(opts) do
    timestamp = Calendar.strftime(DateTime.utc_now(), "%Y%m%dT%H%M%S%fZ")

    Keyword.merge(
      [
        auctions: 40,
        bidders: 60,
        duration_s: 120,
        seed: 42,
        ack_file: "runs/#{timestamp}/acks.jsonl",
        auction_seconds: Keyword.get(opts, :duration_s, 120)
      ],
      opts
    )
  end

  def rollback(repo, version) do
    load_app()
    {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :down, to: version))
  end

  defp repos do
    Application.fetch_env!(@app, :ecto_repos)
  end

  defp load_app do
    # Many platforms require SSL when connecting to the database
    Application.ensure_all_started(:ssl)
    Application.ensure_loaded(@app)
  end
end
