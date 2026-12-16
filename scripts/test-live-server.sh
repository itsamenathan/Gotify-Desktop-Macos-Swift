#!/bin/bash
set -euo pipefail
container_id=$(docker run -d --rm -p 127.0.0.1::80 -e GOTIFY_DEFAULTUSER_PASS=local-test-only gotify/server:2.9.0)
proxy_pid=
port_file=$(mktemp)
cleanup() { if [[ -n "$proxy_pid" ]]; then kill "$proxy_pid" 2>/dev/null || true; wait "$proxy_pid" 2>/dev/null || true; fi; rm -f "$port_file"; docker stop "$container_id" >/dev/null 2>&1 || true; }
trap cleanup EXIT
port=$(docker port "$container_id" 80/tcp | awk -F: 'NR == 1 {print $NF}')
server_url="http://127.0.0.1:$port"
for attempt in {1..60}; do
  if curl -fsS "$server_url/health" >/dev/null 2>&1; then break; fi
  sleep 0.5
done
client_json=$(curl -fsS -u admin:local-test-only -H 'Content-Type: application/json' -d '{"name":"integration test"}' "$server_url/client")
client_token=$(printf '%s' "$client_json" | python3 -c 'import json,sys; print(json.load(sys.stdin)["token"])')
app_json=$(curl -fsS -H "X-Gotify-Key: $client_token" -H 'Content-Type: application/json' -d '{"name":"test application"}' "$server_url/application")
app_token=$(printf '%s' "$app_json" | python3 -c 'import json,sys; print(json.load(sys.stdin)["token"])')
for number in {1..205}; do
  curl -fsS -o /dev/null -H "X-Gotify-Key: $app_token" -H 'Content-Type: application/json' -d "{\"message\":\"test $number\"}" "$server_url/message"
done
node scripts/test-proxy.mjs "$port" "$port_file" &
proxy_pid=$!
for attempt in {1..40}; do
  if [[ -s "$port_file" ]]; then break; fi
  sleep 0.1
done
proxy_port=$(cat "$port_file")
GOTIFY_TEST_URL="http://127.0.0.1:$proxy_port/gotify" GOTIFY_TEST_CLIENT_TOKEN="$client_token" GOTIFY_TEST_APP_TOKEN="$app_token" swift test --filter LiveServerTests/testServerAuthenticationFetchDeleteAndStream
