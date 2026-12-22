#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
export COMPOSE_PROJECT_NAME="imhear-pg17-test-$$"
export MYSQL_ROOT_PASSWORD=test MYSQL_PASSWORD=test POSTGRES_PASSWORD=test DOCUMENT_PG_PASSWORD=test REDIS_PASSWORD=test
export DOCUMENT_COLLECTOR_PASSWORD=test1 DOCUMENT_INDEXER_PASSWORD=test2 DOCUMENT_READER_PASSWORD=test3
cp -R scripts sql postgres compose.documents.yaml "$tmp/"
# Replace the host data mount before starting any service.
sed '/^  postgres:$/,/^  redis:$/ {
  /- type: bind/,/bind: {create_host_path: false}/c\
      - pgtest:/var/lib/postgresql/data
}' compose.yaml > "$tmp/compose.yaml"
printf '\nvolumes:\n  pgtest: {}\n' >> "$tmp/compose.yaml"
cd "$tmp"
touch backend.env
grep -q 'pgtest:/var/lib/postgresql/data' compose.yaml
trap 'docker compose down -v; echo "Disposable test directory: $tmp"' EXIT
docker compose up -d --wait postgres
pg() { docker compose exec -T postgres psql -XAt -v ON_ERROR_STOP=1 -U imhear_admin -d imhear_documents -c "$1"; }
pg 'CREATE TABLE marker (n int); INSERT INTO marker VALUES(17)'
sh scripts/document-backup.sh "$tmp"
docker compose -f compose.yaml -f compose.documents.yaml up -d --no-deps --wait postgres
sh scripts/document-db.sh roles
test "$(pg 'SELECT n FROM marker')" = 17
test "$(pg "SELECT count(*) FROM pg_roles WHERE rolname IN ('document_reader','document_indexer','document_collector')")" = 3
echo 'PG17 rollout passed'
if [ -n "${DATA_IMAGE:-}" ]; then
    for pass in 1 2; do
        for module in dart news rag rag.worker; do
            docker run --rm --network "${COMPOSE_PROJECT_NAME}_data" -e DOCUMENT_PG_HOST=postgres \
                -e DOCUMENT_PG_PORT=5432 -e DOCUMENT_PG_PASSWORD -e DOCUMENT_PG_SSLMODE=disable \
                "$DATA_IMAGE" python -m "imhear_market_data.$module" init
        done
        sh scripts/document-db.sh grants
        sh scripts/document-db.sh check
    done
    echo 'Document schema replay and grants passed'
fi
