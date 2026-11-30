defmodule Gavel.ReleaseEnvTest do
  use ExUnit.Case, async: true

  test "defaults to a long node name" do
    assert release_env(%{}) == {"name\ngavel@127.0.0.1\n\n", 0}
  end

  test "preserves explicit release settings" do
    assert release_env(%{
             "RELEASE_DISTRIBUTION" => "sname",
             "RELEASE_NODE" => "gavel@x",
             "RELEASE_COOKIE" => "release_cookie"
           }) == {"sname\ngavel@x\nrelease_cookie\n", 0}
  end

  test "uses the application cookie when set" do
    assert release_env(%{
             "GAVEL_COOKIE" => "shared_cookie",
             "RELEASE_COOKIE" => "release_cookie"
           }) == {"name\ngavel@127.0.0.1\nshared_cookie\n", 0}
  end

  defp release_env(overrides) do
    env =
      Map.merge(
        Map.new(~w(RELEASE_DISTRIBUTION RELEASE_NODE RELEASE_COOKIE GAVEL_COOKIE), &{&1, nil}),
        overrides
      )

    System.cmd(
      "sh",
      [
        "-c",
        ". rel/env.sh.eex; printf '%s\\n' \"$RELEASE_DISTRIBUTION\" \"$RELEASE_NODE\" \"$RELEASE_COOKIE\""
      ],
      env: Map.to_list(env),
      stderr_to_stdout: true
    )
  end
end
