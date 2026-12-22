#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
case "${1:-}" in
  roles)
    : "${DOCUMENT_COLLECTOR_PASSWORD:?}" "${DOCUMENT_INDEXER_PASSWORD:?}" "${DOCUMENT_READER_PASSWORD:?}"
    set -- -e DOCUMENT_COLLECTOR_PASSWORD -e DOCUMENT_INDEXER_PASSWORD -e DOCUMENT_READER_PASSWORD
    file=sql/document-roles.sql ;;
  grants) set --; file=sql/document-grants.sql ;;
  check) set --; file=sql/document-check.sql ;;
  *) echo "usage: sh scripts/document-db.sh roles|grants|check" >&2; exit 2 ;;
esac
docker compose -f compose.yaml -f compose.documents.yaml exec -T "$@" postgres \
  psql -X -U imhear_admin -d imhear_documents < "$file"
