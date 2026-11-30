defmodule Gavel.Cluster.RpcTest do
  use ExUnit.Case, async: true

  alias Gavel.Cluster.Rpc

  describe "call/5" do
    test "executes function on local node and returns result" do
      assert Rpc.call(node(), Kernel, :+, [1, 2], 5_000) == 3
    end

    test "returns outcome_unknown when the remote function raises" do
      for reason <- [%ArgumentError{message: "unknown registry: Gavel.Auction.Registry"}, :badarg] do
        assert Rpc.call(node(), :erlang, :error, [reason], 5_000) ==
                 {:error, :outcome_unknown}
      end
    end

    test "preserves erpc errors for invalid call arguments" do
      assert Rpc.call(node(), Kernel, :+, [1, 2], -1) == {:error, {:erpc, :badarg}}
    end

    test "returns {:error, {:erpc, :noconnection}} when node is not connected" do
      assert Rpc.call(:nonexistent@nohost, Kernel, :+, [1, 2], 5_000) ==
               {:error, {:erpc, :noconnection}}
    end

    test "returns {:error, {:erpc, :timeout}} on timeout" do
      assert Rpc.call(node(), Process, :sleep, [200], 50) ==
               {:error, {:erpc, :timeout}}
    end
  end
end
