# gavel

gavel v0.1.0 is a clustered realtime auction service built with Elixir, Phoenix LiveView and Gleam. Each open auction runs in its own Erlang process. Bidders follow live prices in the browser. When an app node dies, surviving nodes take over its auctions and rebuild state from the Postgres event log.

## Guarantees

The checker verifies stored histories and bid acknowledgements after each chaos run.

1. A bid is acknowledged as accepted only after its event is committed to Postgres.
2. Each auction's log is a single ordered sequence `seq = 1..n` with no gaps.
3. A client request id appears at most once in the log. A retried request gets the original outcome back.
4. Replaying an auction's log through the rules core accepts every event, so the log is a valid history under the rules.
5. Every auction whose end time has passed gets exactly one close event. It is the last event, and the winner is the highest bid if the reserve is met.

Postgres provides durability and ordering. Per-auction lease epochs and sequence checks fence writes during handover. The application processes validate bids, schedule closes and send live updates.

## Requirements

Use Docker with Docker Compose, make and Bash. The build downloads dependencies and needs internet access. Elixir, Erlang, Gleam, Node.js and Postgres run in containers.

## Quickstart

```sh
export DOCKER_CONFIG="$PWD/.docker-local"
make image
make cluster-up
```

Open [localhost:4000](http://localhost:4000). Choose a handle, create an auction and bid from another browser session. The cluster runs three app nodes, Caddy and Postgres. The cluster command builds the release image and runs migrations.

Stop the cluster with:

```sh
export DOCKER_CONFIG="$PWD/.docker-local"
make cluster-down
```

The database volume is retained.

Watch the [short chaos run recording](docs/demo/chaos-run.cast) with `asciinema play docs/demo/chaos-run.cast` to see cluster startup, bots, node kills and the final checker report.

## Chaos run

Run bots while killing and restarting app nodes:

```sh
export DOCKER_CONFIG="$PWD/.docker-local"
make chaos-run AUCTIONS=10 BIDDERS=20 DURATION=60 KILL_EVERY=15 DOWN=5
```

This uses the default seed of 42, ten auctions and twenty bidders. Bidders run for sixty seconds. The killer waits fifteen seconds between rounds and keeps a chosen node down for five seconds. Auctions can extend near their deadlines. The runner waits for them to end, checks the log and stops the cluster.

The command above printed this checker report:

```json
{
  "ok": true,
  "stats": {
    "auctions": 105,
    "bids": 36116,
    "stored_unacked": 32101
  },
  "violations": []
}
```

Each run prints its directory under `runs/`. That directory keeps the parameters in `config.json`, bid outcomes in `acks.jsonl`, bot output in `bots.log`, node kills and restarts in `chaos.log`, and the checker result in `report.json`.

`ok: true` and an empty `violations` list mean the checked histories and acknowledgements passed. A violation makes the command exit with failure. `stats.auctions` and `stats.bids` count all retained database records, including earlier runs. `stored_unacked` counts committed bids without a definite acknowledgement in this run's file. These are allowed because a node can die after commit and before reply.

## Testing

Run the full format, static analysis, JavaScript, Gleam, Elixir and cluster checks:

```sh
export DOCKER_CONFIG="$PWD/.docker-local"
make check
```

Run individual suites:

```sh
export DOCKER_CONFIG="$PWD/.docker-local"
make asset-test
make gleam-test
make test
make test-cluster
```

Format source files or verify the release image:

```sh
export DOCKER_CONFIG="$PWD/.docker-local"
make fmt
make release-smoke
```

## Architecture

Read [the architecture](docs/architecture.md) for the request path, database fences, handover, timers and checker.

## Limits

Postgres must be available for writes and recovery. Availability during database failure or network partitions, instant handover and exact close deadlines are not guaranteed. Deadline decisions depend on application node clocks. Ordering is per auction.

A timeout can hide a committed bid. Retry with the same request id. Deduplication covers accepted bids within one auction. Rejections are not stored. Live updates have no durable delivery or replay, so a connected browser can miss an update.

Handles are session values, not authenticated accounts. The Compose defaults are for local use. The chaos run checks stored histories and supplied acknowledgements after a run. It does not prove continuous availability, browser delivery or behaviour under every fault. The checker cannot establish close timing from events or validate an auction row with no events.
