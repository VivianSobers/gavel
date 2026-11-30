defmodule Gavel.ChaosRunTest do
  use ExUnit.Case, async: true

  @tag :tmp_dir
  test "saves run artifacts and tears down after either checker result", %{tmp_dir: dir} do
    defaults = %{
      "seed" => 42,
      "auctions" => 40,
      "bidders" => 60,
      "duration_s" => 120,
      "auction_seconds" => 120,
      "kill_every_s" => 15,
      "down_s" => 5
    }

    custom = %{
      "seed" => 7,
      "auctions" => 3,
      "bidders" => 4,
      "duration_s" => 65,
      "auction_seconds" => 65,
      "kill_every_s" => 10,
      "down_s" => 2
    }

    cases = [
      {0, "", defaults, 6, "auctions: 40, bidders: 60, duration_s: 120, seed: 42"},
      {1, "SEED=7 AUCTIONS=3 BIDDERS=4 DURATION=65 KILL_EVERY=10 DOWN=2", custom, 5,
       "auctions: 3, bidders: 4, duration_s: 65, seed: 7"}
    ]

    for {result, args, config, rounds, bot_args} <- cases do
      run = Path.join(dir, "result_#{result}")
      File.mkdir_p!(Path.join(run, "scripts"))
      File.cp!("Makefile", Path.join(run, "Makefile"))

      for script <- Path.wildcard("scripts/*.sh") do
        File.cp!(script, Path.join(run, script))
      end

      bin = Path.join(run, "bin")
      File.mkdir_p!(bin)

      write_command(bin, "docker", ~S"""
      test "$DOCKER_CONFIG" = "$PWD/.docker-local"
      printf 'docker %s\n' "$*" >> trace
      case "$*" in
        'run '*)
          sleep 120
          printf 'bots finished\n' >> trace
          ;;
        *'psql '*) printf '23\n' ;;
        *'Gavel.Release.check('*)
          printf '{"ok":%s,"violations":[],"stats":{"auctions":40,"bids":100,"stored_unacked":0}}\n' "$REPORT_OK"
          exit "$CHECK_STATUS"
          ;;
        'cp '*) printf '{"outcome":"accepted"}\n' > "$3" ;;
      esac
      """)

      write_command(bin, "sleep", ~S"""
      printf 'sleep %s\n' "$*" >> trace
      """)

      {output, status} =
        System.cmd(
          "sh",
          ["-c", ~s(export DOCKER_CONFIG="$PWD/.docker-local"; make chaos-run #{args})],
          cd: run,
          env: [
            {"PATH", bin <> ":" <> System.fetch_env!("PATH")},
            {"CHECK_STATUS", "#{result}"},
            {"REPORT_OK", "#{result == 0}"}
          ],
          stderr_to_stdout: true
        )

      assert status == if(result == 0, do: 0, else: 2), output
      [directory] = Path.wildcard(Path.join(run, "runs/*"))
      assert File.read!(Path.join(directory, "acks.jsonl")) =~ "accepted"
      assert Jason.decode!(File.read!(Path.join(directory, "report.json")))["ok"] == (result == 0)

      assert Jason.decode!(File.read!(Path.join(directory, "config.json"))) == config

      actions = File.read!(Path.join(directory, "chaos.log"))
      assert length(Regex.scan(~r/ kill node[123]/, actions)) == rounds
      assert length(Regex.scan(~r/ start node[123]/, actions)) == rounds

      trace = File.read!(Path.join(run, "trace"))
      assert trace =~ "docker run --name gavel-bots-"
      assert trace =~ bot_args
      assert trace =~ "Application.put_env(:gavel, :ring_member, false)"
      assert trace =~ "type IN ('opened', 'extended')"
      assert trace =~ "15000"

      assert trace =~
               ~r/bots finished[\s\S]*psql[\s\S]*sleep 23[\s\S]*docker cp[\s\S]*Release.check[\s\S]*cluster down/

      assert trace =~ "docker rm -f gavel-bots-"
    end
  end

  defp write_command(bin, name, body) do
    path = Path.join(bin, name)
    File.write!(path, "#!/bin/sh\nset -eu\n" <> body)
    File.chmod!(path, 0o755)
  end
end
