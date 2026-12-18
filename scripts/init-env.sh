#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
tmp=$(mktemp .env.XXXXXX)
trap 'rm -f "$tmp"' EXIT
while IFS='=' read -r key _; do
  value=$(openssl rand -hex 24)
  printf '%s=%s\n' "$key" "$value" >> "$tmp"
done < .env.example
ln "$tmp" .env
