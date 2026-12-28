-- Removes sessions, tokens, password hashes and key secrets from one database of the copy.
-- `copy.sh scrub` runs it on each of the four databases, and it may run again. Each statement
-- skips a table the database does not have. `check.sql` proves the result.

-- A Cloud SQL administrator owns no tenant table, so it takes each owner's role first.
DO $$
DECLARE
    owner text;
BEGIN
    FOR owner IN
        SELECT DISTINCT tableowner FROM pg_tables
        WHERE schemaname NOT IN ('pg_catalog', 'information_schema')
          AND NOT pg_has_role(current_user, tableowner, 'MEMBER')
          AND tableowner <> 'cloudsqladmin'
    LOOP
        EXECUTE format('GRANT %I TO CURRENT_USER', owner);
    END LOOP;
END $$;

DO $$
DECLARE
    -- Rows that are nothing but a credential, or count calls by network address.
    emptied text[] := ARRAY[
        'public.session', 'public.verification', 'public.day_salt', 'public.limit_counter',
        'public.conversation_write_tokens'
    ];
    -- Credential columns of rows that stay. The replacement is an SQL expression.
    cleared text[][] := ARRAY[
        ['public.account', 'access_token', 'NULL'],
        ['public.account', 'refresh_token', 'NULL'],
        ['public.account', 'id_token', 'NULL'],
        ['public.account', 'password', 'NULL'],
        ['public.apikey', 'key', '''removed-'' || id'],
        ['public.share_token', 'write_token', '''removed'''],
        ['public.share_cleanup', 'write_token', '''removed'''],
        ['public.library_artifact', 'share_write_token', 'NULL'],
        ['presentation.component', 'write_token_sha256', 'NULL'],
        ['presentation.composition', 'write_token_sha256', 'NULL'],
        ['presentation.share', 'write_token_sha256', 'NULL']
    ];
    entry text;
    pair text[];
BEGIN
    FOREACH entry IN ARRAY emptied LOOP
        IF to_regclass(entry) IS NOT NULL THEN
            EXECUTE format('TRUNCATE TABLE %s', entry::regclass);
        END IF;
    END LOOP;
    FOREACH pair SLICE 1 IN ARRAY cleared LOOP
        IF EXISTS (
            SELECT FROM pg_attribute
            WHERE attrelid = to_regclass(pair[1]) AND attname = pair[2] AND NOT attisdropped
        ) THEN
            EXECUTE format(
                'UPDATE %s SET %I = %s WHERE %2$I IS DISTINCT FROM %3$s',
                pair[1]::regclass, pair[2], pair[3]
            );
        END IF;
    END LOOP;
END $$;

-- Free text and JSON, such as a conversation's record, can quote a write token or an API key.
DO $$
DECLARE
    held record;
    pattern constant text := '(shw|cmw|cpw|dfo_k)_[A-Za-z0-9_-]{20,}';
BEGIN
    FOR held IN
        SELECT c.oid::regclass AS tbl, a.attname, format_type(a.atttypid, NULL) AS kind
        FROM pg_attribute a
        JOIN pg_class c ON c.oid = a.attrelid
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE c.relkind = 'r' AND a.attnum > 0 AND NOT a.attisdropped AND a.attgenerated = ''
          AND n.nspname !~ '^(pg_|information_schema$)'
          AND format_type(a.atttypid, NULL) IN ('text', 'character varying', 'json', 'jsonb')
    LOOP
        EXECUTE format(
            'UPDATE %s SET %I = regexp_replace(%2$I::text, %L, ''\1_removed'', ''g'')::%s '
            'WHERE %2$I::text ~ %3$L',
            held.tbl, held.attname, pattern, held.kind
        );
    END LOOP;
END $$;
