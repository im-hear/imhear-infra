\set ON_ERROR_STOP on
DO $$
BEGIN
  IF current_database() <> 'imhear_documents'
     OR NOT has_table_privilege('document_reader','rag_search','SELECT')
     OR has_table_privilege('document_reader','rag_documents','SELECT')
     OR has_table_privilege('document_collector','rag_vectors','SELECT')
     OR NOT has_table_privilege('document_collector','dart_disclosures','INSERT')
     OR NOT has_table_privilege('document_collector','naver_news_documents','INSERT')
     OR NOT has_table_privilege('document_indexer','rag_vectors','INSERT')
     OR NOT has_table_privilege('document_indexer','dart_disclosures','SELECT')
     OR EXISTS (SELECT FROM pg_roles WHERE rolname IN
       ('document_collector','document_reader','document_indexer')
       AND (rolsuper OR rolcreaterole OR rolcreatedb OR NOT rolcanlogin))
  THEN RAISE EXCEPTION 'Unexpected document database permissions';
  END IF;
END $$;
BEGIN READ ONLY;
SET LOCAL ROLE document_reader;
SELECT document_id FROM rag_search LIMIT 0;
SELECT '[1,0]'::vector <=> '[1,0]'::vector AS cosine_distance;
COMMIT;
