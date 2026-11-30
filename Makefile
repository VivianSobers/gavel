HOST_UID := $(shell id -u)
HOST_GID := $(shell id -g)
export HOST_UID HOST_GID
DC  := docker compose
RUN := $(DC) run --rm dev

.PHONY: image toolchain mix gleam gleam-test asset-test db-up db-down db-reset deps test test-cluster fmt check release-image release-smoke cluster-up cluster-down bots check-log chaos-run

image:
	$(DC) build dev

toolchain: image
	$(RUN) sh -c 'elixir --version && gleam --version'

mix:
	$(RUN) mix $(ARGS)

gleam:
	$(RUN) sh -c 'cd rules && gleam $(ARGS)'

gleam-test:
	$(RUN) sh -c 'cd rules && gleam test'

asset-test:
	docker run --rm --user $(HOST_UID):$(HOST_GID) -v "$(CURDIR):/app" -w /app/assets/js node:22.16.0-bookworm-slim node --test

db-up:
	$(DC) up -d --wait db

db-down:
	$(DC) down

db-reset:
	$(DC) down -v

deps:
	$(RUN) mix deps.get

test: db-up
	$(RUN) mix test

test-cluster: db-up
	$(RUN) elixir --sname gavel_test --cookie gavel_test -S mix test --only cluster

fmt:
	$(RUN) sh -c 'mix format && cd rules && gleam format'

check: db-up
	$(MAKE) asset-test
	$(RUN) sh -c 'mix format --check-formatted && (cd rules && gleam format --check && gleam test) && mix credo --strict && mix compile --warnings-as-errors && mix test'
	$(MAKE) test-cluster

release-image:
	docker build -t gavel:local .

cluster-up: release-image
	$(DC) --profile cluster up -d --wait

bots:
	$(DC) exec -T node1 bin/gavel rpc 'Gavel.Release.bots([$(ARGS)])'

check-log:
	$(DC) exec -T node1 bin/gavel eval 'Gavel.Release.check("$(ACK_FILE)")'

SEED ?= 42
AUCTIONS ?= 40
BIDDERS ?= 60
DURATION ?= 120
KILL_EVERY ?= 15
DOWN ?= 5

chaos-run:
	bash scripts/chaos-run.sh $(SEED) $(AUCTIONS) $(BIDDERS) $(DURATION) $(KILL_EVERY) $(DOWN)

cluster-down:
	$(DC) --profile cluster down

release-smoke: release-image
	out=$$(docker run --rm -e DATABASE_URL=ecto://u:p@nowhere/db -e SECRET_KEY_BASE=$$(printf '%064d' 0) gavel:local bin/gavel eval 'IO.puts(:gavel_rules.version())') && test "$$out" = "0.1.0" && echo "$$out"
	@set -eu; \
	c=$$(docker run -d -e RELEASE_NODE=gavel@127.0.0.1 -e GAVEL_COOKIE=smoke -e RELEASE_BOOT_SCRIPT=start_clean -e DATABASE_URL=ecto://u:p@nowhere/db -e SECRET_KEY_BASE=$$(printf '%064d' 0) gavel:local bin/gavel start); \
	trap 'docker rm -f "$$c" >/dev/null 2>&1' EXIT; \
	trap 'exit 1' HUP INT TERM; \
	attempt=0; \
	until out=$$(docker exec "$$c" bin/gavel rpc 'IO.puts(node()); IO.puts(Node.get_cookie())' 2>&1); do \
		attempt=$$((attempt + 1)); \
		if [ "$$attempt" -ge 30 ]; then printf '%s\n' "$$out"; docker logs "$$c"; exit 1; fi; \
		sleep 1; \
	done; \
	printf '%s\n' "$$out"; \
	test "$$out" = "$$(printf 'gavel@127.0.0.1\nsmoke')"
