#!/usr/bin/env bash
set -eu

cd "$(dirname "$0")/.."
export DOCKER_CONFIG="$PWD/.docker-local"

interval_s=$1
down_s=$2
rounds=$3
RANDOM=$4

round=0
while [ "$round" -lt "$rounds" ]; do
  sleep "$interval_s"
  node="node$((RANDOM % 3 + 1))"
  docker compose --project-name gavel --file compose.yaml kill -s KILL "$node" >/dev/null
  printf '%s kill %s\n' "$(date -u +'%Y-%m-%dT%H:%M:%SZ')" "$node"
  sleep "$down_s"
  docker compose --project-name gavel --file compose.yaml start "$node" >/dev/null
  printf '%s start %s\n' "$(date -u +'%Y-%m-%dT%H:%M:%SZ')" "$node"
  round=$((round + 1))
done
