\set ON_ERROR_STOP on
\getenv collector DOCUMENT_COLLECTOR_PASSWORD
\getenv indexer DOCUMENT_INDEXER_PASSWORD
\getenv reader DOCUMENT_READER_PASSWORD
BEGIN;
SELECT current_database() = 'imhear_documents' AS target \gset
\if :target
CREATE EXTENSION IF NOT EXISTS vector;
SELECT format('CREATE ROLE %I LOGIN', name)
FROM (VALUES ('document_collector'), ('document_indexer'), ('document_reader')) roles(name)
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = name) \gexec
ALTER ROLE document_collector PASSWORD :'collector';
ALTER ROLE document_indexer PASSWORD :'indexer';
ALTER ROLE document_reader PASSWORD :'reader';
ALTER ROLE document_reader IN DATABASE imhear_documents SET default_transaction_read_only = on;
GRANT CONNECT ON DATABASE imhear_documents TO document_collector, document_indexer, document_reader;
GRANT USAGE ON SCHEMA public TO document_collector, document_indexer, document_reader;
SELECT '[1,0]'::vector <=> '[1,0]'::vector AS cosine_distance;
\else
ROLLBACK;
\quit
\endif
COMMIT;
