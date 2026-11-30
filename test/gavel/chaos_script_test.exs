defmodule Gavel.ChaosScriptTest do
  use ExUnit.Case, async: true

  @tag :tmp_dir
  test "kills and restarts seeded nodes with the requested delays and UTC logs", %{tmp_dir: dir} do
    {lines, trace} = run_chaos(dir, 42)

    nodes =
      lines
      |> Enum.chunk_every(2)
      |> Enum.map(fn [kill, start] ->
        [killed_at, "kill", node] = String.split(kill)
        [started_at, "start", ^node] = String.split(start)
        assert {:ok, _, 0} = DateTime.from_iso8601(killed_at)
        assert {:ok, _, 0} = DateTime.from_iso8601(started_at)
        assert node in ~w(node1 node2 node3)
        node
      end)

    assert length(nodes) == 6

    assert trace ==
             Enum.flat_map(nodes, fn node ->
               [
                 "sleep 7",
                 "docker compose --project-name gavel --file compose.yaml kill -s KILL #{node}",
                 "sleep 2",
                 "docker compose --project-name gavel --file compose.yaml start #{node}"
               ]
             end)

    {repeated, _} = run_chaos(dir, 42)
    {different, _} = run_chaos(dir, 43)
    actions = fn entries -> Enum.map(entries, &(&1 |> String.split() |> tl())) end
    assert actions.(lines) == actions.(repeated)
    refute actions.(lines) == actions.(different)
  end

  defp run_chaos(dir, seed) do
    root = File.cwd!()
    trace = Path.join(dir, "trace")
    File.write!(trace, "")

    for command <- ~w(docker sleep) do
      path = Path.join(dir, command)

      File.write!(path, """
      #!/bin/sh
      set -eu
      test "$PWD" = "$PROJECT_ROOT"
      test "$DOCKER_CONFIG" = "$PWD/.docker-local"
      printf '%s %s\\n' '#{command}' "$*" >> "$TRACE"
      """)

      File.chmod!(path, 0o755)
    end

    {output, status} =
      System.cmd("bash", [Path.join(root, "scripts/chaos.sh"), "7", "2", "6", "#{seed}"],
        cd: dir,
        env: [
          {"PATH", dir <> ":" <> System.fetch_env!("PATH")},
          {"TRACE", trace},
          {"PROJECT_ROOT", root},
          {"COMPOSE_PROJECT_NAME", "other_project"},
          {"COMPOSE_FILE", "/missing/compose.yaml"}
        ],
        stderr_to_stdout: true
      )

    assert status == 0, output

    {String.split(output, "\n", trim: true),
     trace |> File.read!() |> String.split("\n", trim: true)}
  end
end
