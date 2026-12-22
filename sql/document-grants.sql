\set ON_ERROR_STOP on
BEGIN;
GRANT SELECT, INSERT, UPDATE ON dart_disclosures, dart_corporations, dart_checkpoints,
 dart_outbox, naver_news_documents, naver_news_symbols, naver_news_search_snapshots,
 naver_news_outbox, naver_news_checkpoints, naver_news_budget, naver_news_collection_state,
 naver_news_collector_control TO document_collector;
GRANT DELETE ON naver_news_collector_control TO document_collector;
GRANT SELECT ON dart_disclosures TO document_indexer;
-- SELECT ... FOR SHARE when rechecking a revision needs a column UPDATE privilege.
GRANT UPDATE (revision) ON dart_disclosures TO document_indexer;
GRANT SELECT, INSERT, UPDATE, DELETE ON rag_documents, rag_chunks, rag_vectors,
 rag_vector_stage, rag_outbox TO document_indexer;
GRANT SELECT ON rag_search TO document_reader;
SELECT format('GRANT USAGE ON SEQUENCE %s TO %I', seq.oid::regclass,
 CASE WHEN tab.relname='rag_outbox' THEN 'document_indexer' ELSE 'document_collector' END)
 FROM pg_class seq JOIN pg_depend dep ON dep.objid=seq.oid AND dep.classid='pg_class'::regclass
 JOIN pg_class tab ON dep.refobjid=tab.oid AND dep.refclassid='pg_class'::regclass
 WHERE seq.relkind='S' AND tab.relnamespace='public'::regnamespace
 AND tab.relname IN ('dart_outbox','naver_news_outbox','rag_outbox','naver_news_documents',
 'naver_news_search_snapshots','naver_news_symbols','dart_disclosures') \gexec
COMMIT;
