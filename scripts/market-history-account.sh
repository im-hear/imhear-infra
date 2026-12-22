#!/usr/bin/env bash
# Run after both market-init and market-history-init.
set -euo pipefail
set +x
cd "$(dirname "$0")/.."
password=$(sed -n 's/^MYSQL_PASSWORD=//p' history.env)
[[ $password =~ ^[0-9a-fA-F]{64}$ ]] || {
    echo "Expected a separate 32-byte hex secret in history.env" >&2
    exit 1
}
docker compose exec -T mysql sh -ec 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysql -uroot' <<SQL
CREATE USER IF NOT EXISTS 'imhear_market_history'@'%' IDENTIFIED BY '$password';
GRANT SELECT ON market_data.processing_bars TO 'imhear_market_history'@'%';
GRANT SELECT, INSERT ON market_data.market_rest_bars TO 'imhear_market_history'@'%';
GRANT SELECT ON market_data.market_rest_bars TO 'imhear_market_read'@'%';
SQL
printf '%s\n' "$password" | docker compose exec -T mysql sh -ec '
    read -r password
    MYSQL_PWD="$password" exec mysql -h127.0.0.1 -uimhear_market_history market_data \
        -e "SELECT 1 FROM processing_bars LIMIT 0; SELECT 1 FROM market_rest_bars LIMIT 0"
'
