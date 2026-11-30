#!/usr/bin/env bash
set -eu

cd "$(dirname "$0")/.."
export DOCKER_CONFIG="$PWD/.docker-local"
seed=$1 auctions=$2 bidders=$3 duration=$4 interval=$5 down=$6
for value in "$@"; do
  [[ "$value" =~ ^[0-9]+$ ]] || { echo "parameters must be nonnegative integers" >&2; exit 1; }
done
[ "$auctions" -gt 0 ] && [ "$bidders" -gt 0 ] && [ "$duration" -gt 0 ] && [ "$interval" -gt 0 ]

stamp=$(date -u +'%Y%m%dT%H%M%S%NZ')
run="runs/$stamp"
runner="gavel-bots-$stamp"
ack="/app/$run/acks.jsonl"
mkdir -p "$run"
printf '{"seed":%s,"auctions":%s,"bidders":%s,"duration_s":%s,"auction_seconds":%s,"kill_every_s":%s,"down_s":%s}\n' \
  "$seed" "$auctions" "$bidders" "$duration" "$duration" "$interval" "$down" > "$run/config.json"
printf 'run: %s\n' "$run"

trap '
  status=$?
  docker rm -f "$runner" >/dev/null 2>&1 || :
  make --no-print-directory cluster-down || :
  exit "$status"
' EXIT
trap 'exit 1' HUP INT TERM
make --no-print-directory cluster-up

docker run --name "$runner" --network gavel_default \
  --env-file <(docker inspect "$(docker compose ps -q node1)" --format '{{range .Config.Env}}{{println .}}{{end}}') \
  -e RELEASE_NODE="gavel@$runner" gavel:local bin/gavel eval "
  Application.load(:gavel)
  Application.put_env(:gavel, :ring_member, false)
  :os.cmd(~c\"epmd -daemon\")
  {:ok, _} = :net_kernel.start([String.to_atom(System.fetch_env!(\"RELEASE_NODE\")), :shortnames])
  Node.set_cookie(String.to_atom(System.fetch_env!(\"GAVEL_COOKIE\")))
  Gavel.Release.bots([auctions: $auctions, bidders: $bidders, duration_s: $duration, seed: $seed, ack_file: \"$ack\"])
" > "$run/bots.log" 2>&1 &
bots=$!
bash scripts/chaos.sh "$interval" "$down" "$((duration / (interval + down)))" "$seed" > "$run/chaos.log"
wait "$bots"

remaining=$(docker compose exec -T db psql -U postgres -d gavel -Atc \
  "SELECT COALESCE(GREATEST(0, CEIL((MAX((payload->>'ends_at')::bigint) + 15000 - EXTRACT(EPOCH FROM clock_timestamp()) * 1000) / 1000)), 0)::bigint FROM events WHERE type IN ('opened', 'extended')")
sleep "$remaining"
docker cp "$runner:$ack" "$run/acks.jsonl"
docker compose exec -T node1 mkdir -p "/app/$run"
docker compose cp "$run/acks.jsonl" "node1:$ack"
status=0
make --no-print-directory -s check-log ACK_FILE="$ack" > "$run/report.json" || status=1
cat "$run/report.json"
exit "$status"
