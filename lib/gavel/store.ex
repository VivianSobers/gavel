defmodule Gavel.Store do
  @moduledoc """
  Persistence layer for auctions and events backed by PostgreSQL.
  """

  import Ecto.Query

  alias Gavel.Clock
  alias Gavel.Repo
  alias Gavel.Rules
  alias Gavel.Rules.Config
  alias Gavel.Rules.Event
  alias Gavel.Store.AuctionRecord
  alias Gavel.Store.Codec
  alias Gavel.Store.EventRecord

  @doc """
  Validates an auction config with rules and persists the auction row and opened event at sequence 1.
  """
  @spec create_auction(Config.t()) :: {:ok, binary()} | {:error, Rules.rejection()}
  def create_auction(%Config{} = config) do
    with {:ok, [opened_event]} <- Rules.open(config) do
      insert_auction_and_opened(config, opened_event)
    end
  end

  @doc """
  Acquires an auction lease for an owner and returns its next fencing epoch.
  """
  @spec acquire_lease(binary(), binary()) :: {:ok, pos_integer()} | {:error, :not_found}
  def acquire_lease(auction_id, owner) do
    with {:ok, id} <- Ecto.UUID.dump(auction_id),
         %{rows: [[epoch]]} <-
           Repo.query!(
             """
             INSERT INTO auction_leases (auction_id, owner, epoch, updated_at)
             SELECT id, $2, 1, now() FROM auctions WHERE id = $1
             ON CONFLICT (auction_id) DO UPDATE
             SET epoch = auction_leases.epoch + 1, owner = EXCLUDED.owner, updated_at = now()
             RETURNING epoch
             """,
             [id, owner]
           ) do
      {:ok, epoch}
    else
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Appends events for an auction starting at `expected_seq + 1` in one transaction.
  Returns `{:ok, new_seq}` on success or `{:error, :conflict}` for a missing or
  stale lease epoch or a unique violation on the sequence primary key or request id index. Appending a `:closed` event sets
  `auctions.closed_at` in the same transaction.
  """
  @spec append(binary(), integer(), [Event.t()], pos_integer()) ::
          {:ok, integer()} | {:error, :conflict}
  def append(auction_id, expected_seq, events, epoch) do
    Repo.transaction(fn ->
      case Repo.query!(
             "SELECT epoch FROM auction_leases WHERE auction_id = $1 FOR SHARE",
             [Ecto.UUID.dump!(auction_id)]
           ) do
        %{rows: [[^epoch]]} -> :ok
        _ -> Repo.rollback(:conflict)
      end

      events
      |> Enum.with_index(expected_seq + 1)
      |> Enum.each(fn {event, seq} ->
        {type, payload, request_id} = Codec.encode(event)

        Repo.insert!(%EventRecord{
          auction_id: auction_id,
          seq: seq,
          type: type,
          payload: payload,
          request_id: request_id
        })
      end)

      if Enum.any?(events, &(&1.type == :closed)) do
        closed_at = DateTime.from_unix!(Clock.now_ms() * 1_000, :microsecond)

        from(a in AuctionRecord, where: a.id == ^auction_id)
        |> Repo.update_all(set: [closed_at: closed_at])
      end

      expected_seq + length(events)
    end)
  rescue
    e in Ecto.ConstraintError ->
      if e.type == :unique and e.constraint in ["events_pkey", "events_auction_request_index"] do
        {:error, :conflict}
      else
        reraise e, __STACKTRACE__
      end
  end

  @doc """
  Loads events for an auction ordered by sequence number.
  """
  @spec load(binary()) :: {:ok, [Event.t()]} | {:error, :not_found}
  def load(auction_id) do
    with {:ok, valid_id} <- Ecto.UUID.cast(auction_id),
         true <- Repo.exists?(from(a in AuctionRecord, where: a.id == ^valid_id)) do
      records =
        Repo.all(
          from(e in EventRecord,
            where: e.auction_id == ^valid_id,
            order_by: [asc: e.seq]
          )
        )

      events = Enum.map(records, &Codec.decode(&1.type, &1.payload))
      {:ok, events}
    else
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Returns the sequence number of the auction's latest event, or 0 if it has none.
  """
  @spec head_seq(binary()) :: integer()
  def head_seq(auction_id) do
    Repo.one(
      from(e in EventRecord, where: e.auction_id == ^auction_id, select: coalesce(max(e.seq), 0))
    )
  end

  @doc """
  Lists the IDs of all auctions that have not been closed (`closed_at IS NULL`).
  """
  @spec open_auction_ids() :: [binary()]
  def open_auction_ids do
    Repo.all(
      from(a in AuctionRecord,
        where: is_nil(a.closed_at),
        select: a.id
      )
    )
  end

  defp insert_auction_and_opened(%Config{} = config, %Event{} = opened_event) do
    {type, payload, request_id} = Codec.encode(opened_event)

    Repo.transaction(fn ->
      auction =
        Repo.insert!(%AuctionRecord{
          title: config.title,
          seller: config.seller,
          config: payload,
          ends_at: DateTime.from_unix!(config.ends_at * 1_000, :microsecond)
        })

      Repo.insert!(%EventRecord{
        auction_id: auction.id,
        seq: 1,
        type: type,
        payload: payload,
        request_id: request_id
      })

      auction.id
    end)
  end
end
