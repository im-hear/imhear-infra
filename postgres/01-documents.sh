#!/usr/bin/env bash
set -eu
psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" <<'SQL'
\getenv app_password DOCUMENT_PG_PASSWORD
CREATE ROLE imhear_documents LOGIN PASSWORD :'app_password';
CREATE DATABASE imhear_documents OWNER imhear_documents;
SQL
