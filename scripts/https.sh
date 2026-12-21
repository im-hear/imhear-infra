#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

compose() {
    docker compose -f compose.yaml -f compose.https.yaml --profile proxy --profile acme "$@"
}

render() {
    local dest="$TLS_ROOT/sites/$1.conf"
    sed "s/@IP@/$ip/g" "tls/$1.template" > "$dest.tmp"
    mv "$dest.tmp" "$dest"
}

fingerprint() {
    openssl x509 -noout -fingerprint -sha256
}

served() {
    # Only the local leaf fingerprint is compared here. External tests check trust.
    python3 - "$port" <<'PYTHON' | fingerprint
import socket, ssl, sys
with socket.create_connection(("127.0.0.1", int(sys.argv[1])), timeout=5) as sock:
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    with ctx.wrap_socket(sock) as conn:
        print(ssl.DER_cert_to_PEM_cert(conn.getpeercert(binary_form=True)))
PYTHON
}

# Compare the served leaf with disk, including after a previous failed reload.
activate() {
    local expected attempt
    openssl x509 -in "$cert" -noout -checkend 0
    openssl x509 -in "$cert" -noout -checkip "$ip" | grep -F 'does match certificate'
    expected=$(fingerprint < "$cert")
    if [[ ! -f "$TLS_ROOT/sites/https.conf" || $(served 2>/dev/null) != "$expected" ]]; then
        render https
        compose exec -T nginx nginx -t
        compose exec -T nginx nginx -s reload
    fi
    for attempt in {1..10}; do
        if [[ $(served 2>/dev/null) == "$expected" ]]; then
            echo "Serving $expected"
            return 0
        fi
        sleep 1
    done
    echo "TLS certificate mismatch on port $port" >&2
    return 1
}

issue() {
    : "${ACME_EMAIL:?Set ACME_EMAIL after reviewing the Let’s Encrypt terms}"
    compose run --rm --no-deps certbot certonly --non-interactive --agree-tos \
        --email "$ACME_EMAIL" --cert-name imhear --ip-address "$ip" \
        --preferred-profile shortlived --webroot -w /var/www/acme "$@"
}

main() {
    export TLS_ROOT=/var/lib/imhear-tls
    port=443
    cert="$TLS_ROOT/certs/live/imhear/fullchain.pem"
    ip=$(python3 -c 'import ipaddress,sys; print(ipaddress.IPv4Address(sys.argv[1]))' "${PUBLIC_IP:?Set PUBLIC_IP}")
    install -d -m 700 "$TLS_ROOT" "$TLS_ROOT/certs" "$TLS_ROOT/certs"/{live,archive}
    install -d -m 755 "$TLS_ROOT"/{sites,webroot}
    exec 9>"$TLS_ROOT/lock"
    flock -n 9 || { echo "TLS operation in progress" >&2; exit 1; }
    case "${1:-}" in
        bootstrap)
            render http
            compose run --rm --no-deps nginx nginx -t
            compose up -d --no-deps --wait nginx
            compose exec -T nginx nginx -s reload
            ;;
        staging) issue --dry-run ;;
        issue)
            issue
            activate
            ;;
        renew)
            local failed=0
            compose run --rm --no-deps certbot renew --cert-name imhear --non-interactive || failed=1
            activate
            if ! openssl x509 -in "$cert" -noout -checkend 172800; then
                echo "CRITICAL: certificate expires within 48 hours" >&2
                failed=1
            fi
            return "$failed"
            ;;
        *) echo "Usage: $0 bootstrap|staging|issue|renew" >&2; exit 2 ;;
    esac
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    main "$@"
fi
