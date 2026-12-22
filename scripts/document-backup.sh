#!/bin/sh
# Back up the live cluster. Only the isolated disposable copy receives SQL writes.
set -eu
umask 077
cd "$(dirname "$0")/.."
case ${1:-} in /*) ;; *) echo 'usage: sh scripts/document-backup.sh /absolute/private/backup-dir' >&2; exit 2;; esac
mkdir -p "$1"
dir=$(mktemp -d "$1/documents.XXXXXXXX")
compose() { docker compose -f compose.yaml -f compose.documents.yaml "$@"; }
source_id=$(compose ps -q postgres)
test -n "$source_id"
source_pg() { docker exec "$source_id" psql -XAt -v ON_ERROR_STOP=1 -U imhear_admin -d imhear_documents -c "$1"; }
version=$(source_pg 'SHOW server_version_num')
case "$version" in 17????) ;; *) echo "Expected PostgreSQL 17" >&2; exit 1;; esac
count="SELECT count(*) FROM pg_tables WHERE schemaname NOT IN ('pg_catalog','information_schema')"
tables=$(source_pg "$count")
image=$(compose config --images postgres)
docker image inspect "$image" >/dev/null 2>&1 || docker pull "$image"
docker exec "$source_id" pg_dumpall -U imhear_admin > "$dir/cluster.sql.partial"
mv "$dir/cluster.sql.partial" "$dir/cluster.sql"
echo "Private cluster backup: $dir/cluster.sql"
copy=$(docker run -d --rm --network none --memory 384m -e POSTGRES_USER=restore_probe   -e POSTGRES_HOST_AUTH_METHOD=trust "$image")
trap 'docker stop "$copy" >/dev/null' EXIT
trap 'exit 1' HUP INT TERM
i=0
until docker exec "$copy" pg_isready -h 127.0.0.1 -U restore_probe -d postgres >/dev/null; do
    i=$((i + 1))
    test "$i" -lt 60 || exit 1
    sleep 1
done
docker exec -i "$copy" psql -Xq -v ON_ERROR_STOP=1 -U restore_probe -d postgres < "$dir/cluster.sql" >/dev/null
probe() { docker exec "$copy" psql -XAt -v ON_ERROR_STOP=1 -U imhear_admin -d imhear_documents -c "$1"; }
test "$(probe 'SHOW server_version_num')" = "$version"
test "$(probe "$count")" = "$tables"
probe 'CREATE EXTENSION IF NOT EXISTS vector'
test "$(probe "SELECT '[1,0]'::vector <=> '[1,0]'::vector")" = 0
echo "Restore verified: PostgreSQL $version, document tables $tables, cosine distance 0"
