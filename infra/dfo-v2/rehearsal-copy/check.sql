-- Lists what `scrub.sql` left behind in one database, one row a finding, and
-- a row `everything, checked` with the number of tables. That row alone is a pass.
-- `copy.sh check` runs it on each of the four databases.
CREATE OR REPLACE FUNCTION pg_temp.left_behind() RETURNS TABLE (place text, finding text, found bigint)
LANGUAGE plpgsql AS $$
DECLARE
    held record;
    counted bigint;
    test text;
    -- Columns whose name says credential and whose content is none, each read in its schema.
    harmless constant text[] := ARRAY[
        'account.access_token_expires_at', 'account.refresh_token_expires_at',
        'conversations.last_write_xid', 'run_keys.idempotency_key'
    ];
BEGIN
    FOR held IN
        SELECT c.oid::regclass AS tbl, c.relname || '.' || a.attname AS name, a.attname,
               format_type(a.atttypid, NULL) AS kind,
               a.attname ~ '(token|secret|password|salt|api_?key)' AS named
        FROM pg_attribute a
        JOIN pg_class c ON c.oid = a.attrelid
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE c.relkind = 'r' AND a.attnum > 0 AND NOT a.attisdropped
          AND n.nspname !~ '^(pg_|information_schema$)'
    LOOP
        IF held.named AND NOT held.name = ANY (harmless) THEN
            EXECUTE format(
                'SELECT count(*) FROM %s WHERE %I IS NOT NULL AND %2$I::text !~ ''^removed''',
                held.tbl, held.attname
            ) INTO counted;
            IF counted > 0 THEN
                RETURN QUERY SELECT held.tbl::text || '.' || held.attname,
                    'a column named for a credential holds a value', counted;
            END IF;
        END IF;
        IF held.kind IN ('text', 'character varying', 'json', 'jsonb') THEN
            EXECUTE format(
                'SELECT count(*) FROM %s WHERE %I::text ~ ''(shw|cmw|cpw|dfo_k)_[A-Za-z0-9_-]{20,}''',
                held.tbl, held.attname
            ) INTO counted;
            IF counted > 0 THEN
                RETURN QUERY SELECT held.tbl::text || '.' || held.attname,
                    'text holds a write token or an API key', counted;
            END IF;
        END IF;
    END LOOP;
    FOREACH test IN ARRAY ARRAY[
        'public.session', 'public.verification', 'public.day_salt', 'public.limit_counter',
        'public.conversation_write_tokens'
    ] LOOP
        IF to_regclass(test) IS NOT NULL THEN
            EXECUTE format('SELECT count(*) FROM %s', test::regclass) INTO counted;
            IF counted > 0 THEN
                RETURN QUERY SELECT test, 'a table that must be empty has rows', counted;
            END IF;
        END IF;
    END LOOP;
    IF to_regclass('public.apikey') IS NOT NULL THEN
        EXECUTE 'SELECT count(*) FROM public.apikey WHERE key !~ ''^removed-''' INTO counted;
        IF counted > 0 THEN
            RETURN QUERY SELECT 'public.apikey.key'::text, 'a key hash is left'::text, counted;
        END IF;
    END IF;
END $$;

SELECT place, finding, found FROM (
    SELECT * FROM pg_temp.left_behind()
    UNION ALL
    SELECT 'everything', 'checked', count(*) FROM pg_tables
    WHERE schemaname NOT IN ('pg_catalog', 'information_schema')
) AS answer
ORDER BY finding <> 'checked', place;
