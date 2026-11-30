defmodule Gavel.ReleaseCheckTest do
  use ExUnit.Case, async: false

  @tag :tmp_dir
  test "prints pretty JSON and exits according to violations", %{tmp_dir: dir} do
    path = Path.join(dir, "acks.jsonl")
    auction_id = Ecto.UUID.generate()

    ack = %{
      "auction_id" => auction_id,
      "request_id" => "missing",
      "amount" => 1_000,
      "outcome" => "accepted"
    }

    for {acks, status, violations} <- [
          {[], 0, []},
          {[ack], 1,
           [%{"auction_id" => auction_id, "request_id" => "missing", "kind" => "lost_ack"}]}
        ] do
      File.write!(path, Enum.map(acks, &[Jason.encode!(&1), "\n"]))

      source = """
      Application.load(:gavel)
      config = #{inspect(Application.fetch_env!(:gavel, Gavel.Repo))}
      Application.put_env(:gavel, Gavel.Repo, Keyword.put(config, :pool, DBConnection.ConnectionPool))
      Application.put_env(:gavel, :clock, Gavel.Clock.System)
      Logger.configure(level: :warning)
      Gavel.Release.check(#{inspect(path)})
      """

      paths = Enum.flat_map(:code.get_path(), &["-pa", List.to_string(&1)])

      {output, exit_status} =
        System.cmd("elixir", ["--erl", "+S 2:2"] ++ paths ++ ["-e", source],
          stderr_to_stdout: true
        )

      assert exit_status == status, output
      report = Jason.decode!(output)

      assert report == %{
               "ok" => status == 0,
               "violations" => violations,
               "stats" => %{"auctions" => 0, "bids" => 0, "stored_unacked" => 0}
             }

      assert output =~ "\n  \"stats\": {\n"
    end
  end
end
