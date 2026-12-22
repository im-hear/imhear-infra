#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/../scripts/https.sh"
export MYSQL_ROOT_PASSWORD=test MYSQL_PASSWORD=test POSTGRES_PASSWORD=test DOCUMENT_PG_PASSWORD=test REDIS_PASSWORD=test
TLS_ROOT=$(mktemp -d "$PWD/.imhear-tls.XXXXXX")
export TLS_ROOT
compose() {
    docker compose -p "imhear-tls-test-$$" -f tests/proxy.yaml -f compose.https.yaml \
        -f tests/https.yaml --profile proxy --profile acme "$@"
}
trap 'compose down --timeout 1; rm -rf "$TLS_ROOT"' EXIT
ip=127.0.0.1
cert="$TLS_ROOT/certs/live/imhear/fullchain.pem"
test_ca="$cert"
mkdir -p "$TLS_ROOT"/{sites,certs/archive,certs/live/imhear,webroot/.well-known/acme-challenge}
echo challenge > "$TLS_ROOT/webroot/.well-known/acme-challenge/test"
render http
compose run --rm --no-deps certbot --version
compose run --rm --no-deps nginx nginx -t
compose up -d --wait nginx backend
http="http://$(compose port nginx 8088)"
port=$(compose port nginx 443 | cut -d: -f2)
base="https://$ip:$port"
test "$(curl -fsS "$http/.well-known/acme-challenge/test")" = challenge
test "$(curl -sS -H 'Host: invalid.example' -o /dev/null -w '%{http_code} %{redirect_url}' "$http/test?q=1")" = "308 https://$ip/test?q=1"
test "$(curl -fsS "http://$(compose port nginx 80)/healthz")" = ok
rotate() {
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 6 \
        -subj /CN=localhost -addext "subjectAltName=IP:$ip" \
        -keyout "$(dirname "$cert")/privkey.pem" -out "$cert"
    activate
}
rotate
request() {
    curl --cacert "$cert" --max-time 5 -sS "$@"
}
id=22222222-2222-4222-8222-222222222222
for path in market/indices market/ranking 'quotes/005930' 'charts/005930?period=DAY&limit=2' news disclosures companies auth/csrf members/me accounts "accounts/$id/balance" "accounts/$id/order-drafts/$id"; do
    test "$(request -f "$base/api/v1/$path")" = "/api/v1/$path"
done
for path in api/v1/market/ranking/extra api/v1/market/unknown actuator/health healthz swagger-ui/index.html v3/api-docs api/v1/auth/unknown "api/v1/accounts/$id/orders"; do
    test "$(request -o /dev/null -w '%{http_code}' "$base/$path")" = 404
done
test "$(request -o /dev/null -w '%{http_code}' "$base/api/v1/auth/login")" = 405
test "$(request -X POST -o /dev/null -w '%{http_code}' "$base/api/v1/news")" = 405
for endpoint in indices ranking; do
    test "$(request -X POST -o /dev/null -w '%{http_code}' "$base/api/v1/market/$endpoint")" = 405
done
headers="$TLS_ROOT/headers"
test "$(request -D "$headers" -d 'payload' -H 'Cookie: test=1' -H 'Authorization: Bearer mock' \
    -H 'Origin: https://example.org' -H 'X-CSRF-TOKEN: value' -H 'X-Forwarded-Proto: http' \
    "$base/api/v1/auth/login?private-test=abc")" = 'payload|test=1|Bearer mock|https://example.org|value|https'
grep -i '^HTTP/1.1 201' "$headers"
grep -i '^Set-Cookie: test=ok; Secure; HttpOnly' "$headers"
grep -i '^Cache-Control: no-store' "$headers"
if compose logs nginx | grep -E 'private-test|Bearer mock|payload'; then exit 1; fi
python3 - "$base" "$cert" <<'PY'
import ssl, sys, urllib.request
ctx = ssl.create_default_context(cafile=sys.argv[2])
with urllib.request.urlopen(sys.argv[1] + '/api/v1/quotes/005930/stream', context=ctx, timeout=2) as r:
    if r.readline() != b'data: ok\n':
        raise SystemExit("Missing SSE event")
PY
activate reload
first=$(served)
rotate
test "$first" != "$(served)"
# Force a DNS change without restarting the gateway.
started=$(compose ps -q nginx)
old=$(compose ps -q backend)
compose up -d --wait --scale backend=2 backend
docker stop -t 1 "$old"
request --retry 8 --retry-delay 1 -f "$base/api/v1/auth/csrf"
test "$(compose ps -q nginx)" = "$started"
echo " HTTPS checks passed"
