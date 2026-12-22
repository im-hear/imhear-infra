#!/usr/bin/env bash
# Run after market-init. Passwords stay in the operator-owned backend.env and stdin.
set -euo pipefail
cd "$(dirname "$0")/.."
set +x
read_password() {
    local value
    value=$(sed -n "s/^$1=//p" backend.env)
    [[ $value =~ ^[0-9a-fA-F]{64}$ ]] || {
        echo "Set $1 to a separate 32-byte hex secret in backend.env" >&2
        exit 1
    }
    printf %s "$value"
}
reader=$(read_password MARKET_DB_PASSWORD)
events=$(read_password QUOTE_EVENTS_DB_PASSWORD)
[[ $reader != "$events" ]] || { echo "Use distinct DB passwords" >&2; exit 1; }
grep -qx 'MARKET_DB_USER=imhear_market_read' backend.env
grep -qx 'QUOTE_EVENTS_DB_USER=imhear_quote_consumer' backend.env
# Never reset passwords of accounts that already exist.
docker compose exec -T mysql sh -ec 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysql -uroot' <<SQL
CREATE USER IF NOT EXISTS 'imhear_market_read'@'%' IDENTIFIED BY '$reader';
GRANT SELECT ON market_data.processing_latest TO 'imhear_market_read'@'%';
GRANT SELECT ON market_data.processing_bars TO 'imhear_market_read'@'%';
GRANT SELECT ON market_data.processing_reference TO 'imhear_market_read'@'%';
CREATE DATABASE IF NOT EXISTS imhear_be_events CHARACTER SET utf8mb4;
CREATE USER IF NOT EXISTS 'imhear_quote_consumer'@'%' IDENTIFIED BY '$events';
GRANT SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, INDEX, REFERENCES
ON imhear_be_events.* TO 'imhear_quote_consumer'@'%';
SQL

verify() {
    printf '%s\n' "$1" | docker compose exec -T mysql sh -ec '
        read -r password
        MYSQL_PWD="$password" exec mysql -h127.0.0.1 -u"$1" "$2" -e "$3"
    ' check "$2" "$3" "$4"
}
verify "$reader" imhear_market_read market_data 'SELECT 1 FROM processing_latest LIMIT 0;'
verify "$events" imhear_quote_consumer imhear_be_events 'SELECT 1;'
