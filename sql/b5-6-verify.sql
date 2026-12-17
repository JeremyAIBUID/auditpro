-- =====================================================================================
-- B5.6 — VERIFY (read-only)                                                 sql/b5-6-verify.sql
-- Run AFTER sql/b5-6-lock-ap-clients.sql has shown "B5.6 ap_clients locked".
--
-- HOW TO RUN: SQL Editor → New query → paste this WHOLE file → Run.
-- It is ONE read-only SELECT. It changes nothing, so it is safe to run as often as you like.
--
-- WHAT YOU SHOULD SEE: one row per check, plus a last row "SUMMARY".
--   Every row has ok = true, and SUMMARY reads "all 25 checks ok".
--   Any ok = false → copy the whole result to Claude. Do not roll back on your own.
--
-- Area A: ap_clients is read and saved per venue, only the owner adds or deletes a venue, and a
--   venue's slug is fixed (docs/auth-design.md §3; the keep-slug trigger, decided 16 Dec 2026).
-- Area B: ap_clients is otherwise unchanged: its columns, keys, the two foreign keys that point at
--   it, and a new venue can still get an id.
-- Area C: every other table is as its own step left it (B5.1–B5.5, and B1's two auth tables), and,
--   B5.6 being the last step, the whole schema is locked: RLS on every table, nothing the
--   publishable key alone can do anywhere, no allow-all policy left.
--
-- Note: older verify files compare ap_clients with what B1 recorded, so after B5.6 they report it
-- as changed, by design (measured by the B5.6 harness; docs/auth-design.md §4 "B5.6" lists which).
-- =====================================================================================
with
live_policies as (
  select tablename::text as tablename, policyname::text as policyname, permissive::text as permissive,
         roles::text as roles, cmd::text as cmd, qual::text as qual, with_check::text as with_check
    from pg_policies where schemaname = 'public'
),
-- Every access-list entry on every table in public and on its columns, read from the catalog
-- directly: information_schema does not show MAINTAIN (Postgres 17+).
acl as (
  select c.relname::text as tbl, 'table' as lvl, c.relowner, a.grantor, a.grantee, a.privilege_type, a.is_grantable
    from pg_class c cross join lateral aclexplode(c.relacl) a
   where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p')
  union all
  select c.relname::text, 'column ' || att.attname, c.relowner, a.grantor, a.grantee, a.privilege_type, a.is_grantable
    from pg_class c join pg_attribute att on att.attrelid = c.oid and att.attnum > 0 and not att.attisdropped
         cross join lateral aclexplode(att.attacl) a
   where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p')
),
acl_named as (
  select *, case when grantee = 0 then 'PUBLIC' else pg_get_userbyid(grantee) end as who from acl
),
std_privs (p) as (values ('DELETE'), ('INSERT'), ('REFERENCES'), ('SELECT'), ('TRIGGER'), ('TRUNCATE'), ('UPDATE')),
can_do (role, privs) as (
  select r, coalesce((select string_agg(p, ',' order by p collate "C") from std_privs
                       where has_table_privilege(r, 'public.ap_clients', p)
                          or (p in ('INSERT', 'REFERENCES', 'SELECT', 'UPDATE')
                              and has_any_column_privilege(r, 'public.ap_clients', p))), 'nothing')
    from unnest(array['anon', 'authenticated']) r
),
-- How Postgres prints each policy's test, spaces and case ignored, put into words.
tests (printed, word) as (values
  ('(selectprivate.is_owner()asis_owner)', 'owner'),
  ('(selectprivate.is_staff()asis_staff)', 'staff'),
  ('private.can_work(slug)', 'can_work'),
  ('private.can_work(client_slug)', 'can_work'),
  ('((client_slugisnotnull)andprivate.can_work(client_slug))', 'tagged and can_work')
),
pol_words as (
  select l.*,
         coalesce((select word from tests where printed = lower(regexp_replace(coalesce(l.qual, '-'), '\s+', '', 'g'))),
                  coalesce(l.qual, '-')) as q,
         coalesce((select word from tests where printed = lower(regexp_replace(coalesce(l.with_check, '-'), '\s+', '', 'g'))),
                  coalesce(l.with_check, '-')) as w
    from live_policies l
),
-- One table's lock, in words: RLS, its policies, what anon and authenticated hold.
locked (tbl, said) as (
  select c.relname::text,
         case when c.relrowsecurity then 'RLS on' else 'RLS OFF' end
         || '; ' || coalesce((select string_agg(policyname || ' ' || permissive || ' ' || roles || ' ' || cmd || ': ' || q || ' / ' || w,
                                                '; ' order by policyname collate "C")
                                from pol_words where tablename = c.relname::text), 'no policy')
         || '; anon ' || coalesce((select string_agg(privilege_type || case when lvl <> 'table' then ' (' || lvl || ')' else '' end,
                                                     ',' order by privilege_type collate "C")
                                     from acl_named where tbl = c.relname::text and who in ('anon', 'PUBLIC')), 'nothing')
         || '; authenticated ' || coalesce((select string_agg(privilege_type
                                                              || case when lvl <> 'table' then ' (' || lvl || ')' else '' end
                                                              || case when is_grantable then ' WITH GRANT OPTION' else '' end,
                                                              ',' order by lvl collate "C" desc, privilege_type collate "C")
                                              from acl_named where tbl = c.relname::text and who = 'authenticated'), 'nothing')
    from pg_class c
   where c.relnamespace = 'public'::regnamespace
     and c.relname in ('ap_batches', 'ap_master_products', 'ap_mobile_counts', 'ap_audit_sessions')
),
-- A table's own triggers, as Postgres prints them, with their on/off state.
own_triggers (tbl, said) as (
  select c.relname::text,
         coalesce((select string_agg(replace(pg_get_triggerdef(t.oid), 'public.', '') || ' [' || t.tgenabled::text || ']', '; '
                                     order by t.tgname collate "C")
                     from pg_trigger t where t.tgrelid = c.oid and not t.tgisinternal), 'none')
    from pg_class c
   where c.relnamespace = 'public'::regnamespace and c.relname in ('ap_clients', 'ap_audit_sessions')
),
-- B1's helpers, in words.
helpers (said) as (
  select string_agg(p.proname || ': '
                    || case when p.prosecdef then 'definer' else 'INVOKER' end
                    || ', ' || case when p.proconfig @> array['search_path=""'] then 'empty search_path'
                                    else 'search_path ' || coalesce(array_to_string(p.proconfig, ' '), 'not pinned') end
                    || ', authenticated ' || case when has_schema_privilege('authenticated', 'private', 'USAGE')
                                                   and has_function_privilege('authenticated', p.oid, 'EXECUTE')
                                                  then 'may run it' else 'may NOT run it' end
                    || ', anon ' || case when has_function_privilege('anon', p.oid, 'EXECUTE')
                                          and has_schema_privilege('anon', 'private', 'USAGE')
                                         then 'MAY run it' else 'may not' end,
                    '; ' order by p.proname collate "C")
    from pg_proc p
   where p.oid in (to_regprocedure('private.can_work(text)'), to_regprocedure('private.is_owner()'))
),
-- The keep-slug function, in words.
keeper (said) as (
  select coalesce((select case when p.prosecdef then 'DEFINER' else 'invoker' end
                          || ', ' || case when p.proconfig @> array['search_path=""'] then 'empty search_path'
                                          else 'search_path ' || coalesce(array_to_string(p.proconfig, ' '), 'not pinned') end
                          || ', returns ' || format_type(p.prorettype, null)
                          || ', ' || case when lower(regexp_replace(p.prosrc, '\s+', '', 'g'))
                                               like '%ifnew.slugisdistinctfromold.slugthen%raiseexception%'
                                          then 'refuses a slug change' else 'does NOT refuse a slug change' end
                          || ', ' || case when has_function_privilege('anon', p.oid, 'EXECUTE')
                                            or has_function_privilege('authenticated', p.oid, 'EXECUTE')
                                          then 'anon or authenticated MAY call it' else 'anon and authenticated may not call it' end
                     from pg_proc p where p.oid = to_regprocedure('private.ap_clients_keep_slug()')), 'missing')
),
-- The id a new venue gets: an identity column draws it without any privilege; a serial one
-- (DEFAULT nextval) needs USAGE or UPDATE on its sequence.
new_id (said) as (
  select case
           when att.attidentity in ('a', 'd') then 'yes'
           when pg_get_expr(d.adbin, d.adrelid) like 'nextval(%' then
             case when has_sequence_privilege('authenticated', pg_get_serial_sequence('public.ap_clients', 'id'), 'USAGE')
                    or has_sequence_privilege('authenticated', pg_get_serial_sequence('public.ap_clients', 'id'), 'UPDATE')
                  then 'yes' else 'NO: authenticated may not use the id sequence' end
           else 'NO: id has no default' end
    from pg_attribute att
    left join pg_attrdef d on d.adrelid = att.attrelid and d.adnum = att.attnum
   where att.attrelid = 'public.ap_clients'::regclass and att.attname = 'id'
),
-- What anon can do on each table in public, counting anything inherited through PUBLIC or a role.
anon_can (tbl, privs) as (
  select c.relname::text,
         (select string_agg(p, ',' order by p collate "C") from std_privs
           where has_table_privilege('anon', c.oid, p)
              or (p in ('INSERT', 'REFERENCES', 'SELECT', 'UPDATE') and has_any_column_privilege('anon', c.oid, p)))
    from pg_class c
   where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p')
),

checks (n, area, check_name, expected, actual) as (

  -- ═══ A. ap_clients: per venue, owner adds and deletes, a slug is fixed ═══════════════════════
  -- Expected: on
  select 1, 'A per venue', 'RLS on ap_clients',
         'on',
         (select case when relrowsecurity then 'on' else 'OFF' end from pg_class
           where oid = 'public.ap_clients'::regclass)
  union all
  -- Expected: the four B5.6 policies, all PERMISSIVE and TO authenticated; USING / WITH CHECK in words
  select 2, 'A per venue', 'policies on ap_clients',
         'ap_clients_owner_delete PERMISSIVE {authenticated} DELETE: owner / -; '
         || 'ap_clients_owner_insert PERMISSIVE {authenticated} INSERT: - / owner; '
         || 'ap_clients_venue_read PERMISSIVE {authenticated} SELECT: can_work / -; '
         || 'ap_clients_venue_update PERMISSIVE {authenticated} UPDATE: can_work / can_work',
         coalesce((select string_agg(policyname || ' ' || permissive || ' ' || roles || ' ' || cmd || ': ' || q || ' / ' || w,
                                     '; ' order by policyname collate "C")
                     from pol_words where tablename = 'ap_clients'), 'none')
  union all
  -- Expected: none (anon and PUBLIC hold no privilege of any type, MAINTAIN included, on the table or a column)
  select 3, 'A per venue', 'privileges granted on ap_clients to anon / PUBLIC',
         'none',
         coalesce((select string_agg(who || ' ' || privilege_type || ' (' || lvl || ')', ', '
                                     order by who collate "C", lvl collate "C", privilege_type collate "C")
                     from acl_named where tbl = 'ap_clients' and who in ('anon', 'PUBLIC')), 'none')
  union all
  -- Expected: nothing (what anon can really do, counting anything inherited through PUBLIC or a role)
  select 4, 'A per venue', 'what anon (the publishable key alone) can do to ap_clients',
         'nothing',
         (select privs from can_do where role = 'anon')
  union all
  -- Expected: DELETE,INSERT,SELECT,UPDATE (Delete venue, Add venue, the loads, every venue save),
  -- granted by the owner, no grant option, no column grants
  select 5, 'A per venue', 'privileges granted on ap_clients to authenticated',
         'DELETE,INSERT,SELECT,UPDATE',
         coalesce((select string_agg(privilege_type
                                     || case when lvl <> 'table' then ' (' || lvl || ')' else '' end
                                     || case when is_grantable then ' WITH GRANT OPTION' else '' end
                                     || case when grantor <> relowner then ' by ' || pg_get_userbyid(grantor) else '' end,
                                     ',' order by lvl collate "C" desc, privilege_type collate "C")
                     from acl_named where tbl = 'ap_clients' and who = 'authenticated'), 'none')
  union all
  -- Expected: DELETE,INSERT,SELECT,UPDATE (no TRUNCATE: it is not governed by RLS)
  select 6, 'A per venue', 'what authenticated (any signed-in login) can do to ap_clients, before the policies',
         'DELETE,INSERT,SELECT,UPDATE',
         (select privs from can_do where role = 'authenticated')
  union all
  -- Expected: the two B1 helpers, SECURITY DEFINER with an empty search_path, runnable by authenticated, not by anon
  select 7, 'A per venue', 'private.can_work(text) and private.is_owner(), the policies'' tests',
         'can_work: definer, empty search_path, authenticated may run it, anon may not; '
         || 'is_owner: definer, empty search_path, authenticated may run it, anon may not',
         coalesce((select said from helpers), 'missing')
  union all
  -- Expected: at least 1 (can_work says yes to the owner for every venue; B1 recorded exactly one owner, Jeremy)
  select 8, 'A per venue', 'logins marked owner in ap_profiles',
         'at least 1',
         (select case when count(*) >= 1 then 'at least 1' else 'none: only an auditor could load a venue, and nobody add one' end
            from public.ap_profiles where is_owner)
  union all
  -- Expected: none (a view runs as its owner and could hand the rows round the policies)
  select 9, 'A per venue', 'views that read ap_clients',
         'none',
         coalesce((select string_agg(distinct v.oid::regclass::text, ', ')
                     from pg_depend d
                     join pg_rewrite rw on rw.oid = d.objid
                     join pg_class v on v.oid = rw.ev_class
                    where d.classid = 'pg_rewrite'::regclass and d.refclassid = 'pg_class'::regclass
                      and d.refobjid = 'public.ap_clients'::regclass
                      and v.oid <> 'public.ap_clients'::regclass), 'none')
  union all
  -- Expected: none (a SECURITY DEFINER function could also hand the rows round the policies)
  select 10, 'A per venue', 'functions whose code mentions ap_clients',
         'none',
         coalesce((select string_agg(n.nspname || '.' || p.proname, ', ' order by n.nspname collate "C", p.proname collate "C")
                     from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                    where n.nspname not in ('pg_catalog', 'information_schema')
                      and p.prosrc ilike '%ap_clients%'), 'none')
  union all
  -- Expected: exactly the keep-slug trigger, enabled ([O]), BEFORE UPDATE, FOR EACH ROW (the foreign
  -- keys' own internal triggers are not listed)
  select 11, 'A per venue', 'triggers on ap_clients',
         'CREATE TRIGGER ap_clients_keep_slug BEFORE UPDATE ON ap_clients FOR EACH ROW EXECUTE FUNCTION private.ap_clients_keep_slug() [O]',
         (select said from own_triggers where tbl = 'ap_clients')
  union all
  -- Expected: the trigger's function, SECURITY INVOKER with an empty search_path, refusing a slug change,
  -- callable by nobody directly (a trigger runs it without asking)
  select 12, 'A per venue', 'private.ap_clients_keep_slug(), the trigger''s function',
         'invoker, empty search_path, returns trigger, refuses a slug change, anon and authenticated may not call it',
         (select said from keeper)

  -- ═══ B. ap_clients is otherwise unchanged ═════════════════════════════════════════════════
  union all
  -- Expected: the four columns, and nothing else
  select 13, 'B unchanged', 'columns of ap_clients',
         'data, id, slug, updated_at',
         coalesce((select string_agg(column_name::text, ', ' order by column_name::text collate "C")
                     from information_schema.columns
                    where table_schema = 'public' and table_name = 'ap_clients'), 'none')
  union all
  -- Expected: the primary key and UNIQUE (slug), which every save and both foreign keys depend on
  select 14, 'B unchanged', 'constraints on ap_clients',
         'ap_clients_pkey: PRIMARY KEY (id); ap_clients_slug_key: UNIQUE (slug)',
         coalesce((select string_agg(conname || ': ' || replace(pg_get_constraintdef(oid), 'public.', ''), '; '
                                     order by conname collate "C")
                     from pg_constraint
                    where conrelid = 'public.ap_clients'::regclass and contype <> 'n'), 'none')
  union all
  -- Expected: yes (Add venue draws an id; B5.6 does not touch the counter)
  select 15, 'B unchanged', 'a signed-in login can draw an id for a new venue',
         'yes',
         coalesce((select said from new_id), 'NO: no id column')
  union all
  -- Expected: B1's two foreign keys to ap_clients(slug), unchanged: a venue delete removes its
  -- memberships and untags its phone counts
  select 16, 'B unchanged', 'foreign keys that point at ap_clients',
         'ap_memberships.ap_memberships_client_slug_fkey: FOREIGN KEY (client_slug) REFERENCES ap_clients(slug) ON UPDATE CASCADE ON DELETE CASCADE; '
         || 'ap_mobile_counts.ap_mobile_counts_client_slug_fkey: FOREIGN KEY (client_slug) REFERENCES ap_clients(slug) ON UPDATE CASCADE ON DELETE SET NULL',
         coalesce((select string_agg(conrelid::regclass::text || '.' || conname || ': ' || replace(pg_get_constraintdef(oid), 'public.', ''), '; '
                                     order by conrelid::regclass::text collate "C", conname collate "C")
                     from pg_constraint
                    where confrelid = 'public.ap_clients'::regclass and contype = 'f'), 'none')

  -- ═══ C. The other tables, and the whole schema ════════════════════════════════════════════
  union all
  -- Expected: ap_products exactly as B5.1 left it
  select 20, 'C other tables', 'ap_products, locked by B5.1',
         'RLS on, no policy, nothing granted to anon / authenticated / PUBLIC',
         (select case when relrowsecurity then 'RLS on' else 'RLS OFF' end
                 || ', ' || coalesce((select string_agg(policyname, ', ' order by policyname collate "C")
                                        from live_policies where tablename = 'ap_products') || ' policy', 'no policy')
                 || ', ' || coalesce((select string_agg(distinct who || ' ' || privilege_type, ', ')
                                        from acl_named where tbl = 'ap_products'
                                         and who in ('anon', 'authenticated', 'PUBLIC')) || ' granted',
                                     'nothing granted to anon / authenticated / PUBLIC')
            from pg_class where oid = 'public.ap_products'::regclass)
  union all
  -- Expected: ap_batches exactly as B5.2 left it
  select 21, 'C other tables', 'ap_batches, locked by B5.2',
         'RLS on; ap_batches_owner_only PERMISSIVE {authenticated} ALL: owner / owner; anon nothing; authenticated INSERT,SELECT,UPDATE',
         (select said from locked where tbl = 'ap_batches')
  union all
  -- Expected: ap_master_products exactly as B5.3 left it
  select 22, 'C other tables', 'ap_master_products, locked by B5.3',
         'RLS on; ap_master_products_owner_insert PERMISSIVE {authenticated} INSERT: - / owner; '
         || 'ap_master_products_owner_update PERMISSIVE {authenticated} UPDATE: owner / owner; '
         || 'ap_master_products_staff_read PERMISSIVE {authenticated} SELECT: staff / -; anon nothing; authenticated INSERT,SELECT,UPDATE',
         (select said from locked where tbl = 'ap_master_products')
  union all
  -- Expected: ap_mobile_counts exactly as B5.4 left it
  select 23, 'C other tables', 'ap_mobile_counts, locked by B5.4',
         'RLS on; ap_mobile_counts_venue_insert PERMISSIVE {authenticated} INSERT: - / tagged and can_work; '
         || 'ap_mobile_counts_venue_read PERMISSIVE {authenticated} SELECT: can_work / -; '
         || 'ap_mobile_counts_venue_update PERMISSIVE {authenticated} UPDATE: can_work / tagged and can_work; '
         || 'anon nothing; authenticated INSERT,SELECT,UPDATE',
         (select said from locked where tbl = 'ap_mobile_counts')
  union all
  -- Expected: ap_audit_sessions exactly as B5.5 left it, its keep-venue trigger enabled
  select 24, 'C other tables', 'ap_audit_sessions, locked by B5.5',
         'RLS on; ap_audit_sessions_venue_insert PERMISSIVE {authenticated} INSERT: - / tagged and can_work; '
         || 'ap_audit_sessions_venue_read PERMISSIVE {authenticated} SELECT: can_work / -; '
         || 'ap_audit_sessions_venue_update PERMISSIVE {authenticated} UPDATE: can_work / tagged and can_work; '
         || 'anon nothing; authenticated INSERT,SELECT,UPDATE; '
         || 'CREATE TRIGGER ap_audit_sessions_keep_venue BEFORE UPDATE ON ap_audit_sessions FOR EACH ROW EXECUTE FUNCTION private.ap_audit_sessions_keep_venue() [O]',
         (select l.said || '; ' || t.said from locked l join own_triggers t on t.tbl = l.tbl where l.tbl = 'ap_audit_sessions')
  union all
  -- Expected: B1's two auth tables as B1 made them: read your own rows (or the owner reads all), no writes
  select 25, 'C other tables', 'ap_profiles and ap_memberships, as B1 made them',
         'ap_memberships: RLS on; ap_memberships_read_own_or_owner PERMISSIVE {authenticated} SELECT; anon nothing; authenticated SELECT | '
         || 'ap_profiles: RLS on; ap_profiles_read_own_or_owner PERMISSIVE {authenticated} SELECT; anon nothing; authenticated SELECT',
         (select string_agg(c.relname || ': ' || case when c.relrowsecurity then 'RLS on' else 'RLS OFF' end
                 || '; ' || coalesce((select string_agg(policyname || ' ' || permissive || ' ' || roles || ' ' || cmd, '; '
                                                        order by policyname collate "C")
                                        from live_policies where tablename = c.relname::text), 'no policy')
                 || '; anon ' || coalesce((select string_agg(privilege_type, ',' order by privilege_type collate "C")
                                             from acl_named where tbl = c.relname::text and who in ('anon', 'PUBLIC')), 'nothing')
                 || '; authenticated ' || coalesce((select string_agg(privilege_type || case when lvl <> 'table' then ' (' || lvl || ')' else '' end,
                                                                      ',' order by privilege_type collate "C")
                                                      from acl_named where tbl = c.relname::text and who = 'authenticated'), 'nothing'),
                 ' | ' order by c.relname collate "C")
            from pg_class c
           where c.relnamespace = 'public'::regnamespace and c.relname in ('ap_profiles', 'ap_memberships'))
  union all
  -- Expected: all on (every table in public has RLS on)
  select 26, 'C whole schema', 'tables in public with RLS off',
         'none',
         coalesce((select string_agg(relname, ', ' order by relname collate "C")
                     from pg_class where relnamespace = 'public'::regnamespace and relkind in ('r', 'p')
                      and not relrowsecurity), 'none')
  union all
  -- Expected: none (the publishable key alone can do nothing to any table in public)
  select 27, 'C whole schema', 'tables in public that anon (the publishable key alone) can do anything to',
         'none',
         coalesce((select string_agg(tbl || ' (' || privs || ')', ', ' order by tbl collate "C")
                     from anon_can where privs is not null), 'none')
  union all
  -- Expected: none (no policy anywhere in public still says USING (true) or WITH CHECK (true))
  select 28, 'C whole schema', 'allow-all policies left in public',
         'none',
         coalesce((select string_agg(tablename || '.' || policyname, ', ' order by tablename collate "C", policyname collate "C")
                     from live_policies
                    where lower(regexp_replace(coalesce(qual, ''), '\s+', '', 'g')) = 'true'
                       or lower(regexp_replace(coalesce(with_check, ''), '\s+', '', 'g')) = 'true'), 'none')
)
select n, area, check_name, expected, actual, (actual = expected) as ok
  from checks
union all
select 99, 'SUMMARY', 'all checks', 'all ' || count(*) || ' checks ok',
       case when count(*) filter (where actual is distinct from expected) = 0
            then 'all ' || count(*) || ' checks ok'
            else count(*) filter (where actual is distinct from expected) || ' of ' || count(*) || ' FAILED: '
                 || string_agg(n::text, ', ' order by n) filter (where actual is distinct from expected) end,
       count(*) filter (where actual is distinct from expected) = 0
  from checks
order by n;
