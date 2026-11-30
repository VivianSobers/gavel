defmodule Gavel.StoreHandoverTest do
  use ExUnit.Case, async: false

  alias Ecto.Adapters.SQL.Sandbox
  alias Gavel.Repo
  alias Gavel.Rules.Bid
  alias Gavel.Rules.Config
  alias Gavel.Rules.Event
  alias Gavel.Store

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    supervisor = start_supervised!(Task.Supervisor)

    {:ok, auction_id} =
      Store.create_auction(%Config{
        title: "Handover lot",
        seller: "alice",
        starting_price: 100,
        reserve: nil,
        ends_at: 1_700_000_000_000,
        snipe_window_ms: 10,
        extension_ms: 5,
        max_extensions: 2
      })

    on_exit(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        id = Ecto.UUID.dump!(auction_id)
        Repo.query!("DELETE FROM auction_leases WHERE auction_id = $1", [id])
        Repo.query!("DELETE FROM auctions WHERE id = $1", [id])
      end)
    end)

    {:ok, epoch} = Store.acquire_lease(auction_id, "old-owner")
    bid = %Bid{request_id: "R", bidder: "bob", amount: 200, at: 500}
    event = %Event{type: :bid_accepted, bid: bid}
    %{auction_id: auction_id, epoch: epoch, event: event, supervisor: supervisor}
  end

  test "handover waits for an uncommitted append and loads its bid", context do
    %{auction_id: id, epoch: epoch, event: event, supervisor: supervisor} = context
    parent = self()

    old_owner =
      async(supervisor, fn ->
        Repo.transaction(fn ->
          assert {:ok, 2} = Store.append(id, 1, [event], epoch)
          send(parent, {:appended, backend_pid()})

          receive do
            :commit -> :committed
          after
            5_000 -> Repo.rollback(:commit_timeout)
          end
        end)
      end)

    assert_receive {:appended, old_backend}, 1_000
    assert {:ok, [%Event{type: :opened}]} = Store.load(id)

    new_owner =
      async(supervisor, fn ->
        send(parent, {:acquiring, backend_pid()})
        lease = Store.acquire_lease(id, "new-owner")
        {lease, Store.load(id)}
      end)

    assert_receive {:acquiring, new_backend}, 1_000
    assert old_backend != new_backend
    assert_waiting(old_backend, new_backend, 100)
    assert Task.yield(new_owner, 0) == nil

    send(old_owner.pid, :commit)
    assert Task.await(old_owner) == {:ok, :committed}

    assert {{:ok, 2}, {:ok, [%Event{type: :opened}, ^event]}} = Task.await(new_owner)
  end

  test "acquiring first fences the old owner's append", context do
    %{auction_id: id, epoch: epoch, event: event, supervisor: supervisor} = context

    new_owner = async(supervisor, fn -> Store.acquire_lease(id, "new-owner") end)
    assert Task.await(new_owner) == {:ok, 2}
    assert Store.append(id, 1, [event], epoch) == {:error, :conflict}
    assert {:ok, [%Event{type: :opened}]} = Store.load(id)
  end

  defp async(supervisor, fun) do
    Task.Supervisor.async(supervisor, fn -> Sandbox.unboxed_run(Repo, fun) end)
  end

  defp backend_pid do
    %{rows: [[pid]]} = Repo.query!("SELECT pg_backend_pid()")
    pid
  end

  defp assert_waiting(blocker, waiter, attempts) do
    %{rows: [[blocked]]} =
      Repo.query!("SELECT $1::int = ANY(pg_blocking_pids($2::int))", [blocker, waiter])

    cond do
      blocked ->
        :ok

      attempts == 0 ->
        flunk("lease acquisition did not wait for the append transaction")

      true ->
        Process.sleep(10)
        assert_waiting(blocker, waiter, attempts - 1)
    end
  end
end
