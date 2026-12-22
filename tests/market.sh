#!/usr/bin/env bash
# Test the actual overlay in a temporary Compose project. No host secrets, ports or EBS.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${MARKET_DATA_IMAGE:?point this at a local DATA image}"
root=$(mktemp -d)
project="imhear-market-test-$$"
mkdir "$root/scripts"
cp compose.yaml compose.market.yaml "$root/"
cp scripts/market-{accounts.sh,session.py} "$root/scripts/"
cp backend.env.example "$root/backend.env"
cd "$root"
export MYSQL_ROOT_PASSWORD=test MYSQL_PASSWORD=test POSTGRES_PASSWORD=test DOCUMENT_PG_PASSWORD=test REDIS_PASSWORD=test
export COMPOSE_PROJECT_NAME="$project"
cat > collector.env <<'EOF'
KIWOOM_APP_KEY=fixture
KIWOOM_APP_SECRET=fixture
MARKET_SYMBOLS=005930
MARKET_START=08:50
MARKET_END=15:40
EOF
# Prevent real subscriptions even if the test runs in the middle of a session.
python3 - <<'PY'
from datetime import datetime, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo
import secrets
today = datetime.now(ZoneInfo("Asia/Seoul")).date()
with Path("collector.env").open("a") as env:
    print(f"MARKET_EXTRA_CLOSED={today},{today + timedelta(days=1)}", file=env)
p = Path("backend.env")
text = p.read_text()
for key in ["MARKET_DB_PASSWORD", "QUOTE_EVENTS_DB_PASSWORD"]:
    text = text.replace(key + "=", key + "=" + secrets.token_hex(32))
p.write_text(text)
PY
cat > isolated.yaml <<'YAML'
services:
  mysql:
    volumes: !override [test-mysql:/var/lib/mysql]
  redis:
    volumes: !override [test-redis:/data]
  kafka:
    volumes: !override [test-kafka:/var/lib/kafka/data]
  market-collector:
    networks: !override [data]
    volumes: !override
      - ./scripts/market-session.py:/app/market-session.py:ro
    tmpfs: ["/captures:uid=10001,mode=700"]
volumes:
  test-mysql: {}
  test-redis: {}
  test-kafka: {}
YAML
compose() { docker compose -p "$project" -f compose.yaml -f compose.market.yaml -f isolated.yaml "$@"; }
cleanup() {
    if [ "$?" -ne 0 ]; then compose logs --tail 8 market-init market-collector market-process market-raw market-outbox; fi
    compose down --timeout 5 -v
    rm -rf "$root"
}
trap cleanup EXIT
docker compose -f compose.yaml -f compose.market.yaml --profile backend config -q
compose config --format json | python3 -c '
import json, sys
services = json.load(sys.stdin)["services"]
for name, svc in services.items():
    env = svc.get("environment", {})
    assert ("KIWOOM_APP_SECRET" in env) == (name == "market-collector")
    if name.startswith("market-"):
        assert not svc.get("ports") and "MYSQL_ROOT_PASSWORD" not in env
        assert set(svc["networks"]) == {"data"}
assert "MYSQL_PASSWORD" not in services["market-collector"]["environment"]
assert services["market-raw"]["command"][-1] != services["market-process"]["command"][-1]
'
compose up -d --wait --wait-timeout 180 market-collector
bash scripts/market-accounts.sh
bash scripts/market-accounts.sh
compose run --rm --no-deps market-init
# Verify that an application credential cannot modify DATA tables.
if sed -n 's/^MARKET_DB_PASSWORD=//p' backend.env | compose exec -T mysql sh -ec '
    read -r password
    MYSQL_PWD="$password" exec mysql -h127.0.0.1 -uimhear_market_read market_data \
        -e "UPDATE processing_latest SET payload=NULL WHERE 1=0"
' 2>permission.log; then
    echo "Reader unexpectedly has UPDATE" >&2
    exit 1
fi
grep -q 'ERROR 1142' permission.log
for service in market-collector market-process market-outbox market-raw; do
    id=$(compose ps -q "$service")
    test "$(docker inspect -f '{{.State.Running}}:{{.RestartCount}}' "$id")" = true:0
done
compose exec -T kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server kafka:9092 --list > topics
for kind in ticks derived; do
    grep -Fx "imhear.live-kiwoom-paper.$kind.v1" topics
done
compose exec -T mysql sh -ec 'MYSQL_PWD="$MYSQL_PASSWORD" mysql -umarket_data market_data -e "SELECT COUNT(*) FROM processing_latest"'
echo "Market checks passed"
