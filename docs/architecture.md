# Architecture

Each auction has a GenServer with state rebuilt from its Postgres event log.
The Gleam package in `rules/` decides bids and closes without IO or clock reads.
Elixir supplies the time, persistence, routing, timers and live updates.
Money is integer cents. Times passed to the rules are Unix milliseconds.

## Request path

```text
LiveView or Gavel.Bots.Bidder
  -> Gavel.Router.dispatch/2
  -> Gavel.Cluster.Rpc -> :erpc.call to the owner node
  -> Gavel.Auction.Local.command/2
  -> Gavel.Auction.Server
  -> Gavel.Rules.decide/3 -> Gleam rules
  -> Gavel.Store.append/4 -> Postgres commit
  -> evolve state -> PubSub broadcasts -> reply to caller
```

`GavelWeb.AuctionLive.Show` sends bids with a request id and keeps that id when
the result is uncertain. Reloading the page starts a new id.
`Gavel.Bots.Bidder` also keeps the id and amount when retrying an unavailable bid.
Both obtain auction views through `Gavel.Router`.

The router reads the current ring and calls the owner through
`Gavel.Cluster.Rpc`. Each RPC has a five second timeout. Stale ownership, unknown
outcomes, lost connections and RPC timeouts trigger retries. The default is one
attempt plus three retries, with waits of 50, 150 and 400 ms. Each retry reads
the ring again. Exhaustion returns `{:error, :unavailable}`.

`Gavel.Auction.Local` finds or starts a local server and calls it. The server
serializes commands for that auction. `Gavel.Rules` wraps the Gleam decisions,
events and views. A decision can emit events, return an already accepted bid,
or reject the command. Accepted request ids return the original bid, even after
close. Rejected commands are not logged. Before rejecting from open state, the
server checks that its sequence still matches the stored head.

For emitted events, the server commits first, evolves its state, broadcasts each
event on `auction:<id>` and a summary on `auctions`, then replies. The LiveViews
ignore views whose sequence is not newer. Auction creation is a separate path:
`GavelWeb.AuctionLive.New` and `Gavel.Bots` call `Gavel.Store.create_auction/1`,
which inserts the auction and its `opened` event in one transaction.

## Postgres fences

The schema is in `priv/repo/migrations/`. `Gavel.Store` supplies three fences.

1. The `events` primary key is `(auction_id, seq)`. An append inserts its whole
   event batch at `expected_seq + 1` onward in one transaction. Competing writers
   at the same sequence cannot both commit.
2. A partial unique index on `(auction_id, request_id)` covers non-null request
   ids. An accepted bid can be stored only once per auction. An extension has
   its own sequence and no request id.
3. `auction_leases` stores an owner and increasing epoch per auction. A server
   acquires a new epoch before loading the log. `append/4` locks that lease row
   with `FOR SHARE` and checks the epoch inside the append transaction. Missing
   or old epochs fail with `:conflict`, as do sequence and request id collisions.

Lease acquisition waits for an append holding the row lock. The new server then
loads that committed write before handling commands. If acquisition wins first,
an old server cannot append with its old epoch. This is a fencing token, with no
expiry or renewal timer. A conflict makes the server return `:stale` and stop.
A close also sets `auctions.closed_at` in the event transaction. The current end
time comes from replay, including extensions, rather than the auction row.

## Placement and handover

`Gavel.Cluster.Topology` configures libcluster from `GAVEL_CLUSTER_NODES`.
`Gavel.Cluster.Membership` monitors a distributed `:pg` group of participating
processes. It sorts their node names, builds a `Gavel.Cluster.Ring` with libring,
and stores it in `:persistent_term`. The ring maps auction ids to owners.
Membership changes produce a local PubSub notification.

`Gavel.Cluster.Placement` reconciles on that notification and every five seconds
by default. It stops local auction servers assigned elsewhere and starts missing
servers for locally owned open auctions. This keeps close timers running even
without bids. Local registration prevents duplicate servers on one node.
Different nodes can briefly disagree about ownership. The database fences
arbitrate writes while placement converges. Handover reconstructs state from
the log rather than transferring process memory.

## Close timer

After acquiring its epoch and replaying the log, a server closes an overdue
auction immediately. Otherwise it schedules `:close_due` from the current end
time. Delays are capped at one day and rechecked when they fire.
`Gavel.Clock` supplies the current time.

An accepted bid near the deadline can emit an extension under the configured
window and extension limit. Every commit reschedules the timer. A close passes
through the rules and the same append fence as a bid. The winner is the high bid
if it meets the reserve, or no winner. A closed server lingers for 30 seconds by
default, then stops normally. A later request can start it again from the log.

## Checker and chaos runs

`Gavel.Check.run/1` reads stored events and the supplied acknowledgement records.
It checks contiguous sequences starting at one. It validates each history through
`Gavel.Rules.validate_history/1`, including bid amounts, required extensions, the
close winner and no events after close. An open history more than ten seconds
past its replayed end time is an `unclosed` violation.

Each `accepted` or `duplicate` acknowledgement must match exactly one stored bid
for its auction and request id, with the same amount. Stored bids without a
definite acknowledgement count as `stored_unacked` and are allowed.
`Gavel.Release.check/1` prints a JSON report and exits with failure on violations.
The checker scans event histories, so an auction row with no events is not
validated as a history. Close events carry no close timestamp, so replay checks
the winner and position but cannot prove when the close happened.

`make chaos-run` invokes `scripts/chaos-run.sh`. It starts the Compose cluster
and a separate bot container that does not join the ownership ring.
`Gavel.Release.bots/1` creates seeded auctions and bidders.
`Gavel.Bots.AckLog` writes bid outcomes to JSONL. The seeded `scripts/chaos.sh`
kills and restarts only `node1`, `node2` or `node3` in the `gavel` Compose project.
The runner waits for bots and the latest stored end time plus a grace period,
copies acknowledgements, runs the checker and tears down the cluster.
Parameters, acknowledgements, logs and the report are kept in `runs/<timestamp>/`.

## Limits

Postgres is required for writes and recovery. The system does not promise
availability during database failure or a network partition, instant handover,
or a precise close deadline. Decisions use application node clocks, so clock
skew affects deadline decisions. Ordering is per auction, with no global order.

A timeout can hide a committed bid. Safe retries require the same request id.
Deduplication covers accepted bids within one auction. It does not persist
rejections or compare a retried command's fields with its original fields.
PubSub has no durable delivery or replay. A process can die after commit but
before broadcast or reply. The show page refreshes an overdue open view, but
connected pages are not guaranteed to receive every update.

Handles are session values, not authenticated accounts. The checker is a check
of stored histories and supplied acknowledgements after a run. It does not
prove continuous availability, browser delivery or behaviour under every fault.
