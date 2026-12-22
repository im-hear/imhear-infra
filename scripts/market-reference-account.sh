#!/usr/bin/env bash
# After market-init. Keep the reference password out of arguments and logs.
set -euo pipefail
set +x
cd "$(dirname "$0")/.."
password=$(sed -n 's/^MYSQL_PASSWORD=//p' reference.env)
[[ $password =~ ^[0-9a-fA-F]{64}$ ]] || {
    echo "Expected a separate 32-byte hex secret in reference.env" >&2
    exit 1
}
docker compose exec -T mysql sh -ec 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysql -uroot' <<SQL
CREATE USER IF NOT EXISTS 'imhear_market_reference'@'%' IDENTIFIED BY '$password';
GRANT SELECT, INSERT, UPDATE (symbol) ON market_data.processing_reference TO 'imhear_market_reference'@'%';
SQL
printf '%s\n' "$password" | docker compose exec -T mysql sh -ec '
    read -r password
    MYSQL_PWD="$password" exec mysql -h127.0.0.1 -uimhear_market_reference market_data \
        -e "SELECT 1 FROM processing_reference LIMIT 0 FOR UPDATE"
'
