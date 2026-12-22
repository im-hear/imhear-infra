#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
# Compose interpolates all services when extending nginx. No DB containers run.
export MYSQL_ROOT_PASSWORD=test MYSQL_PASSWORD=test POSTGRES_PASSWORD=test DOCUMENT_PG_PASSWORD=test REDIS_PASSWORD=test
project="imhear-proxy-test-$$"
compose() {
    docker compose -p "$project" -f tests/proxy.yaml --profile proxy "$@"
}
trap 'compose down --timeout 1' EXIT
compose up -d --wait --wait-timeout 45 nginx
compose exec -T nginx nginx -t
base="http://$(compose port nginx 80)"
test "$(curl -fsS --max-time 3 "$base/healthz")" = ok
compose up -d --wait backend
for path in /api/v1/quotes/005930 /api/v1/quotes/005930/snapshot '/api/v1/bars/005930?limit=2' \
    /api/v1/market/indices '/api/v1/market/ranking?limit=6'; do
    test "$(curl -fsS --max-time 4 "$base$path")" = "$path"
done
for path in /actuator/health /api/v1/auth/csrf /swagger-ui/index.html /api/v1/quotes/invalid \
    /api/v1/market /api/v1/market/rankings /api/v1/market/indices/extra; do
    test "$(curl -sS -o /dev/null -w '%{http_code}' "$base$path")" = 404
done
test "$(curl -sS -X POST -o /dev/null -w '%{http_code}' "$base/api/v1/quotes/005930")" = 405
for endpoint in indices ranking; do
    for method in POST PUT DELETE OPTIONS; do
        test "$(curl -sS -X "$method" -o /dev/null -w '%{http_code}' "$base/api/v1/market/$endpoint")" = 405
    done
done
# The mock keeps the connection open for five seconds.
python3 - "$base" <<'PY'
import sys, urllib.request
with urllib.request.urlopen(sys.argv[1] + '/api/v1/quotes/005930/stream', timeout=2) as r:
    if r.readline() != b'data: ok\n':
        raise SystemExit("Missing SSE event")
PY

# Keep the first IP occupied while the second container gets a different IP.
nginx_id=$(compose ps -q nginx)
started=$(docker inspect -f '{{.State.StartedAt}}' "$nginx_id")
old=$(compose ps -q backend)
compose up -d --wait --scale backend=2 backend
docker stop -t 1 "$old"
path=/api/v1/quotes/005930
attempt=0
until [ "$(curl -s --max-time 4 "$base$path")" = "$path" ]; do
    attempt=$((attempt + 1))
    if [ "$attempt" -ge 10 ]; then
        echo "Backend replacement failed" >&2
        compose logs nginx >&2
        exit 1
    fi
    sleep 1
done
test "$(compose ps -q nginx)" = "$nginx_id"
test "$(docker inspect -f '{{.State.StartedAt}}' "$nginx_id")" = "$started"
echo "Proxy checks passed"
