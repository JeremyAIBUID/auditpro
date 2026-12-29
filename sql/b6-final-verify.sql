-- =====================================================================================
-- B6 — FINAL VERIFY: the whole security end state (read-only)       sql/b6-final-verify.sql
-- Run any time after B6.1 (live 19 Dec 2026). It replaces nothing: each step's own verify file
-- still checks that step in detail. First run live 20 Dec 2026: all 41 checks ok.
-- Since 28 Dec 2026 it also checks P1 (the master list keeps approved fields only): checks 17, 18, 27
-- and 28. Until sql/p1-master-approved-fields.sql has been run, those four fail (18 only if master
-- holds such a field), by design.
-- Since 29 Dec 2026 it also checks P3 (every save stamps its row): checks 5, 7, 17, 19 and 29. Until
-- sql/p3-updated-at.sql has been run, those five fail, by design.
--
-- HOW TO RUN: SQL Editor → New query → paste this WHOLE file → Run.
-- It is ONE read-only SELECT. It changes nothing, so it is safe to run as often as you like.
--
-- WHAT YOU SHOULD SEE: one row per check, plus a last row "SUMMARY".
--   Every row has ok = true, and SUMMARY reads "all 47 checks ok".
--   Any ok = false → copy the whole result to Claude. Do not roll back on your own.
--
-- Area A: the eight tables in public, each locked as its step left it (B1, B5.1–B5.6).
-- Area B: the functions: B1's helpers and Worker RPCs, who may run them, the four trigger functions.
-- Area C: what a NEW table, counter or function starts with (B6.1).
-- Area D: Storage: the Invoices bucket and who may reach its files.
-- Area E: the rest of the database: Realtime, extensions, login roles.
--
-- Every expected value is copied from the verify file (or survey) that last confirmed it live:
--   b5-6-verify.sql (25/25, 18 Dec 2026), b6-1-verify.sql (14/14, 19 Dec 2026), b5-5-verify.sql
--   (23/23, 16 Dec 2026), b1-verify.sql (30/30, 24 Nov 2026), and the B6 survey (18 Dec 2026).
--   Each check says which. Checks 42, 43, 44, 51 and 52 had not been read live by name or value
--   before this file's first run (20 Dec 2026), which confirmed them. Checks 17, 18, 27 and 28 are
--   p1-verify.sql's checks 1, 4, 2 and 3. The stamp triggers in 5, 7, 17 and 19, and check 29, are
--   p3-verify.sql's checks 1 to 6.
--
-- What SQL cannot see, so this file does not check: Auth's settings (sign-ups off, email
-- confirmation, minimum password length 12), the Worker (Cloudflare), which schemas the API
-- exposes, the publishable key, and two-factor sign-in on the four accounts. See
-- docs/security-summary.md for those.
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
-- How Postgres prints each policy's test, spaces and case ignored, put into words (as b5-6-verify.sql).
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
-- One table's lock, in words: RLS, its policies, what anon and authenticated hold (as b5-6-verify.sql).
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
     and c.relname in ('ap_batches', 'ap_master_products', 'ap_mobile_counts', 'ap_audit_sessions', 'ap_clients')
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
-- What anon can do on each table in public, counting anything inherited through PUBLIC or a role.
anon_can (tbl, privs) as (
  select c.relname::text,
         (select string_agg(p, ',' order by p collate "C") from std_privs
           where has_table_privilege('anon', c.oid, p)
              or (p in ('INSERT', 'REFERENCES', 'SELECT', 'UPDATE') and has_any_column_privilege('anon', c.oid, p)))
    from pg_class c
   where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p')
),
-- B1's six functions: the four helpers and the two Worker RPCs.
b1_functions as (
  select p.oid, n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' as fn,
         p.prosecdef, p.proconfig
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where (n.nspname = 'private' and p.proname in ('can_view', 'can_work', 'is_owner', 'is_staff'))
      or (n.nspname = 'public' and p.proname in ('ap_can_work', 'ap_is_staff'))
),
fns as (
  select n.nspname::text || '.' || p.proname::text as fn, p.oid, p.prosecdef, p.proconfig
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'private')
),
-- A trigger function, in words (as b5-5-verify.sql and b5-6-verify.sql).
keepers (fn, said) as (
  select k.fn,
         coalesce((select case when p.prosecdef then 'DEFINER' else 'invoker' end
                          || ', ' || case when p.proconfig @> array['search_path=""'] then 'empty search_path'
                                          else 'search_path ' || coalesce(array_to_string(p.proconfig, ' '), 'not pinned') end
                          || ', returns ' || format_type(p.prorettype, null)
                          || ', ' || case when lower(regexp_replace(p.prosrc, '\s+', '', 'g'))
                                               like '%ifnew.' || k.col || 'isdistinctfromold.' || k.col || 'then%raiseexception%'
                                          then 'refuses a ' || k.col || ' change' else 'does NOT refuse a ' || k.col || ' change' end
                          || ', ' || case when has_function_privilege('anon', p.oid, 'EXECUTE')
                                            or has_function_privilege('authenticated', p.oid, 'EXECUTE')
                                          then 'anon or authenticated MAY call it' else 'anon and authenticated may not call it' end
                     from pg_proc p where p.oid = to_regprocedure(k.fn)), 'missing')
    from (values ('private.ap_clients_keep_slug()', 'slug'),
                 ('private.ap_audit_sessions_keep_venue()', 'client_slug')) k (fn, col)
),
-- Default privileges (as b6-1-verify.sql).
dacl as (
  select pg_get_userbyid(d.defaclrole)::text as role, d.defaclnamespace, d.defaclobjtype::text as t,
         case when a.grantee = 0 then 'PUBLIC' else pg_get_userbyid(a.grantee)::text end as grantee,
         a.grantor, a.privilege_type, a.is_grantable
    from pg_default_acl d cross join lateral aclexplode(d.defaclacl) a
),
pg_pub (t, grantee, privs) as (
  select k.t, r.g,
         coalesce((select string_agg(x.privilege_type || case when x.is_grantable then '*' else '' end, ','
                                     order by x.privilege_type collate "C")
                     from dacl x where x.role = 'postgres' and x.defaclnamespace = 'public'::regnamespace::oid
                                   and x.t = k.t and x.grantee = r.g), 'none')
    from (values ('r'), ('S'), ('f')) k (t) cross join (values ('anon'), ('authenticated'), ('service_role')) r (g)
),
tbl_full (privs) as (
  select case when current_setting('server_version_num')::int >= 170000
              then 'DELETE,INSERT,MAINTAIN,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'
              else 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE' end
),

checks (n, area, check_name, expected, actual) as (

  -- ═══ A. The eight tables ══════════════════════════════════════════════════════════════════
  -- Expected: as b5-6-verify.sql check 20 (B5.1: deny all)
  select 1, 'A tables', 'ap_products, locked by B5.1 (deny all)',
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
  -- Expected: as b5-6-verify.sql check 21 (B5.2: owner only)
  select 2, 'A tables', 'ap_batches, locked by B5.2 (owner only)',
         'RLS on; ap_batches_owner_only PERMISSIVE {authenticated} ALL: owner / owner; anon nothing; authenticated INSERT,SELECT,UPDATE',
         (select said from locked where tbl = 'ap_batches')
  union all
  -- Expected: as b5-6-verify.sql check 22 (B5.3: staff read, owner write)
  select 3, 'A tables', 'ap_master_products, locked by B5.3 (staff read, owner write)',
         'RLS on; ap_master_products_owner_insert PERMISSIVE {authenticated} INSERT: - / owner; '
         || 'ap_master_products_owner_update PERMISSIVE {authenticated} UPDATE: owner / owner; '
         || 'ap_master_products_staff_read PERMISSIVE {authenticated} SELECT: staff / -; anon nothing; authenticated INSERT,SELECT,UPDATE',
         (select said from locked where tbl = 'ap_master_products')
  union all
  -- Expected: as b5-6-verify.sql check 23 (B5.4: per venue, no delete, updates stay tagged)
  select 4, 'A tables', 'ap_mobile_counts, locked by B5.4 (per venue)',
         'RLS on; ap_mobile_counts_venue_insert PERMISSIVE {authenticated} INSERT: - / tagged and can_work; '
         || 'ap_mobile_counts_venue_read PERMISSIVE {authenticated} SELECT: can_work / -; '
         || 'ap_mobile_counts_venue_update PERMISSIVE {authenticated} UPDATE: can_work / tagged and can_work; '
         || 'anon nothing; authenticated INSERT,SELECT,UPDATE',
         (select said from locked where tbl = 'ap_mobile_counts')
  union all
  -- Expected: as b5-6-verify.sql check 24 (B5.5: per venue, no delete, the keep-venue trigger enabled)
  select 5, 'A tables', 'ap_audit_sessions, locked by B5.5 (per venue, keep-venue trigger)',
         'RLS on; ap_audit_sessions_venue_insert PERMISSIVE {authenticated} INSERT: - / tagged and can_work; '
         || 'ap_audit_sessions_venue_read PERMISSIVE {authenticated} SELECT: can_work / -; '
         || 'ap_audit_sessions_venue_update PERMISSIVE {authenticated} UPDATE: can_work / tagged and can_work; '
         || 'anon nothing; authenticated INSERT,SELECT,UPDATE; '
         || 'CREATE TRIGGER ap_audit_sessions_keep_venue BEFORE UPDATE ON ap_audit_sessions FOR EACH ROW EXECUTE FUNCTION private.ap_audit_sessions_keep_venue() [O]; '
         || 'CREATE TRIGGER ap_audit_sessions_touch BEFORE INSERT OR UPDATE ON ap_audit_sessions FOR EACH ROW EXECUTE FUNCTION private.ap_touch_updated_at() [O]',
         (select l.said || '; ' || t.said from locked l join own_triggers t on t.tbl = l.tbl where l.tbl = 'ap_audit_sessions')
  union all
  -- Expected: as b5-6-verify.sql checks 1–5 (B5.6: read and save per venue, add and delete owner only)
  select 6, 'A tables', 'ap_clients, locked by B5.6 (per venue; owner adds and deletes)',
         'RLS on; ap_clients_owner_delete PERMISSIVE {authenticated} DELETE: owner / -; '
         || 'ap_clients_owner_insert PERMISSIVE {authenticated} INSERT: - / owner; '
         || 'ap_clients_venue_read PERMISSIVE {authenticated} SELECT: can_work / -; '
         || 'ap_clients_venue_update PERMISSIVE {authenticated} UPDATE: can_work / can_work; '
         || 'anon nothing; authenticated DELETE,INSERT,SELECT,UPDATE',
         (select said from locked where tbl = 'ap_clients')
  union all
  -- Expected: as b5-6-verify.sql check 11 (the keep-slug trigger, enabled)
  select 7, 'A tables', 'ap_clients triggers: keep-slug (B5.6), stamp (P3)',
         'CREATE TRIGGER ap_clients_keep_slug BEFORE UPDATE ON ap_clients FOR EACH ROW EXECUTE FUNCTION private.ap_clients_keep_slug() [O]; '
         || 'CREATE TRIGGER ap_clients_touch BEFORE INSERT OR UPDATE ON ap_clients FOR EACH ROW EXECUTE FUNCTION private.ap_touch_updated_at() [O]',
         (select said from own_triggers where tbl = 'ap_clients')
  union all
  -- Expected: as b5-6-verify.sql check 25 (B1's two auth tables: read your own rows, or the owner reads all; no writes)
  select 8, 'A tables', 'ap_profiles and ap_memberships, as B1 made them',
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
  -- Expected: as b5-6-verify.sql check 26 (every table in public has RLS on)
  select 9, 'A tables', 'tables in public with RLS off',
         'none',
         coalesce((select string_agg(relname, ', ' order by relname collate "C")
                     from pg_class where relnamespace = 'public'::regnamespace and relkind in ('r', 'p')
                      and not relrowsecurity), 'none')
  union all
  -- Expected: as b5-6-verify.sql check 27 (the publishable key alone can do nothing to any table)
  select 10, 'A tables', 'tables in public that anon (the publishable key alone) can do anything to',
         'none',
         coalesce((select string_agg(tbl || ' (' || privs || ')', ', ' order by tbl collate "C")
                     from anon_can where privs is not null), 'none')
  union all
  -- Expected: as b6-1-verify.sql check 11 (exactly these eight tables, and what any signed-in login may do
  -- to each before the policies; a ninth table would show here)
  select 11, 'A tables', 'what authenticated may do to each table in public',
         'ap_audit_sessions INSERT,SELECT,UPDATE; ap_batches INSERT,SELECT,UPDATE; ap_clients DELETE,INSERT,SELECT,UPDATE; '
         || 'ap_master_products INSERT,SELECT,UPDATE; ap_memberships SELECT; ap_mobile_counts INSERT,SELECT,UPDATE; '
         || 'ap_products none; ap_profiles SELECT',
         (select string_agg(c.relname || ' ' || coalesce((select string_agg(distinct a.privilege_type, ',' order by a.privilege_type)
                                                            from acl_named a where a.tbl = c.relname::text
                                                             and a.who in ('authenticated', 'PUBLIC')), 'none'),
                            '; ' order by c.relname collate "C")
            from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p'))
  union all
  -- Expected: as b6-1-verify.sql check 14 (every table belongs to postgres, so B6.1's defaults cover the next one)
  select 12, 'A tables', 'tables in public not owned by postgres, or with RLS off',
         'none',
         coalesce((select string_agg(relname || ' (' || pg_get_userbyid(relowner) || case when relrowsecurity then '' else ', RLS OFF' end || ')',
                                     ', ' order by relname collate "C")
                     from pg_class where relnamespace = 'public'::regnamespace and relkind in ('r', 'p')
                      and (relowner <> to_regrole('postgres')::oid or not relrowsecurity)), 'none')
  union all
  -- Expected: as b5-6-verify.sql check 28 (no USING (true) / WITH CHECK (true) left in public)
  select 13, 'A tables', 'allow-all policies left in public',
         'none',
         coalesce((select string_agg(tablename || '.' || policyname, ', ' order by tablename collate "C", policyname collate "C")
                     from live_policies
                    where lower(regexp_replace(coalesce(qual, ''), '\s+', '', 'g')) = 'true'
                       or lower(regexp_replace(coalesce(with_check, ''), '\s+', '', 'g')) = 'true'), 'none')
  union all
  -- Expected: none (a view runs as its owner and could hand the rows round the policies). As each B5 step's
  -- check "views that read <table>"; the two auth tables are included here for the first time.
  select 14, 'A tables', 'views that read any of the eight tables',
         'none',
         coalesce((select string_agg(distinct v.oid::regclass::text || ' reads ' || d.refobjid::regclass::text, ', ')
                     from pg_depend d
                     join pg_rewrite rw on rw.oid = d.objid
                     join pg_class v on v.oid = rw.ev_class
                    where d.classid = 'pg_rewrite'::regclass and d.refclassid = 'pg_class'::regclass
                      and d.refobjid in (select oid from pg_class
                                          where relnamespace = 'public'::regnamespace
                                            and relname in ('ap_products', 'ap_batches', 'ap_master_products', 'ap_mobile_counts',
                                                            'ap_audit_sessions', 'ap_clients', 'ap_profiles', 'ap_memberships'))
                      and v.oid <> d.refobjid), 'none')
  union all
  -- Expected: none (a SECURITY DEFINER function could also hand the rows round the policies). As each B5
  -- step's check "functions whose code mentions <table>", for the six data tables.
  select 15, 'A tables', 'functions whose code mentions any of the six data tables',
         'none',
         coalesce((select string_agg(n.nspname || '.' || p.proname, ', ' order by n.nspname collate "C", p.proname collate "C")
                     from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                    where n.nspname not in ('pg_catalog', 'information_schema')
                      and p.prosrc ilike any (array['%ap_products%', '%ap_batches%', '%ap_master_products%', '%ap_mobile_counts%',
                                                    '%ap_audit_sessions%', '%ap_clients%'])), 'none')
  union all
  -- Expected: as b5-6-verify.sql check 8 (the owner flag is what owner-only rules test)
  select 16, 'A tables', 'logins marked owner in ap_profiles',
         'at least 1',
         (select case when count(*) >= 1 then 'at least 1' else 'none: only an auditor could load a venue, and nobody add one' end
            from public.ap_profiles where is_owner)
  union all
  -- Expected: as p1-verify.sql check 1 (the approved-fields trigger, enabled, and no other)
  select 17, 'A tables', 'ap_master_products triggers: approved fields (P1), stamp (P3)',
         'CREATE TRIGGER ap_master_products_approved_only BEFORE INSERT OR UPDATE ON ap_master_products FOR EACH ROW EXECUTE FUNCTION private.ap_master_products_approved_only() [O]; '
         || 'CREATE TRIGGER ap_master_products_touch BEFORE INSERT OR UPDATE ON ap_master_products FOR EACH ROW EXECUTE FUNCTION private.ap_touch_updated_at() [O]',
         coalesce((select string_agg(replace(pg_get_triggerdef(t.oid), 'public.', '') || ' [' || t.tgenabled::text || ']', '; '
                                     order by t.tgname collate "C")
                     from pg_trigger t where t.tgrelid = 'public.ap_master_products'::regclass and not t.tgisinternal), 'none')
  union all
  -- Expected: as p1-verify.sql check 4 (no venue's prices or suppliers in the shared master)
  select 18, 'A tables', 'fields in ap_master_products that are not approved (P1)',
         'none',
         coalesce((select string_agg(x.key || ' ' || x.n, ', ' order by x.key collate "C")
                     from (select e.key, count(*) as n
                             from public.ap_master_products t
                                  cross join lateral jsonb_each(case when jsonb_typeof(t.data) = 'object' then t.data
                                                                     else '{"(not an object)": 1}'::jsonb end) e
                            where e.key <> all (array['n', 'name', 'cat', 'subcat', 'barcode', 'barcodes', 'caseBarcode', 'unitVol', 'vol',
                                    'fullMl', 'serveVol', 'serves', 'tareG', 'fullG', 'density', 'soldAs', 'caseSize'])
                            group by e.key) x), 'none')
  union all
  -- Expected: as p3-verify.sql check 3
  select 19, 'A tables', 'ap_batches trigger: stamp (P3)',
         'CREATE TRIGGER ap_batches_touch BEFORE INSERT OR UPDATE ON ap_batches FOR EACH ROW EXECUTE FUNCTION private.ap_touch_updated_at() [O]',
         coalesce((select string_agg(replace(pg_get_triggerdef(t.oid), 'public.', '') || ' [' || t.tgenabled::text || ']', '; '
                                     order by t.tgname collate "C")
                     from pg_trigger t where t.tgrelid = 'public.ap_batches'::regclass and not t.tgisinternal), 'none')

  -- ═══ B. The functions ═════════════════════════════════════════════════════════════════════
  union all
  -- Expected: as b1-verify.sql checks 5–7 (the four helpers SECURITY DEFINER, the two RPCs INVOKER,
  -- all six with an empty search_path)
  select 20, 'B functions', 'B1''s six functions',
         'private.can_view(p_slug text): definer, empty search_path; private.can_work(p_slug text): definer, empty search_path; '
         || 'private.is_owner(): definer, empty search_path; private.is_staff(): definer, empty search_path; '
         || 'public.ap_can_work(p_slug text): invoker, empty search_path; public.ap_is_staff(): invoker, empty search_path',
         coalesce((select string_agg(fn || ': ' || case when prosecdef then 'definer' else 'invoker' end || ', '
                                     || case when proconfig @> array['search_path=""'] then 'empty search_path'
                                             else 'search_path ' || coalesce(array_to_string(proconfig, ' '), 'not pinned') end,
                                     '; ' order by fn collate "C")
                     from b1_functions), 'none')
  union all
  -- Expected: as the B6 survey's check 13 (18 Dec 2026: exactly the four helpers, each pinned)
  select 21, 'B functions', 'SECURITY DEFINER functions in public and private',
         'private.can_view, private.can_work, private.is_owner, private.is_staff',
         coalesce((select string_agg(fn, ', ' order by fn collate "C") from fns where prosecdef), 'none')
  union all
  -- Expected: as b6-1-verify.sql check 13 (nothing for anon; the six for signed-in logins)
  select 22, 'B functions', 'functions in public or private: anon may run / authenticated may run',
         'anon: none | authenticated: private.can_view, private.can_work, private.is_owner, private.is_staff, public.ap_can_work, public.ap_is_staff',
         'anon: ' || coalesce((select string_agg(fn, ', ' order by fn collate "C") from fns
                                where has_function_privilege('anon', oid, 'EXECUTE')), 'none')
         || ' | authenticated: ' || coalesce((select string_agg(fn, ', ' order by fn collate "C") from fns
                                where has_function_privilege('authenticated', oid, 'EXECUTE')), 'none')
  union all
  -- Expected: as b1-verify.sql check 35 (the Worker calls the RPCs with the user's own login, never the secret key)
  select 23, 'B functions', 'who may execute the two Worker RPCs (of anon / authenticated / service_role)',
         'public.ap_can_work(p_slug text): authenticated; public.ap_is_staff(): authenticated',
         coalesce((select string_agg(f.fn || ': ' || coalesce(
                                       (select string_agg(r.rolname, ', ' order by r.rolname collate "C")
                                          from (values ('anon'), ('authenticated'), ('service_role')) r (rolname)
                                         where has_function_privilege(r.rolname, f.oid, 'EXECUTE')), 'nobody'),
                                     '; ' order by f.fn collate "C")
                     from b1_functions f where f.fn like 'public.%'), 'none')
  union all
  -- Expected: as b1-verify.sql check 32
  select 24, 'B functions', 'USAGE on schema private',
         'anon: no, authenticated: yes',
         'anon: ' || case has_schema_privilege('anon', to_regnamespace('private')::oid, 'USAGE')
                       when true then 'yes' when false then 'no' else 'schema absent' end
           || ', authenticated: ' || case has_schema_privilege('authenticated', to_regnamespace('private')::oid, 'USAGE')
                       when true then 'yes' when false then 'no' else 'schema absent' end
  union all
  -- Expected: as b5-6-verify.sql check 12
  select 25, 'B functions', 'private.ap_clients_keep_slug(), the keep-slug trigger''s function',
         'invoker, empty search_path, returns trigger, refuses a slug change, anon and authenticated may not call it',
         (select said from keepers where fn = 'private.ap_clients_keep_slug()')
  union all
  -- Expected: as b5-5-verify.sql check 12
  select 26, 'B functions', 'private.ap_audit_sessions_keep_venue(), the keep-venue trigger''s function',
         'invoker, empty search_path, returns trigger, refuses a client_slug change, anon and authenticated may not call it',
         (select said from keepers where fn = 'private.ap_audit_sessions_keep_venue()')
  union all
  -- Expected: as p1-verify.sql check 2
  select 27, 'B functions', 'private.ap_master_products_approved_only(), the approved-fields trigger''s function',
         'invoker, empty search_path, returns trigger, anon and authenticated may not call it',
         coalesce((select case when p.prosecdef then 'DEFINER' else 'invoker' end
                          || ', ' || case when p.proconfig @> array['search_path=""'] then 'empty search_path'
                                          else 'search_path ' || coalesce(array_to_string(p.proconfig, ' '), 'not pinned') end
                          || ', returns ' || format_type(p.prorettype, null)
                          || ', ' || case when has_function_privilege('anon', p.oid, 'EXECUTE')
                                            or has_function_privilege('authenticated', p.oid, 'EXECUTE')
                                          then 'anon or authenticated MAY call it' else 'anon and authenticated may not call it' end
                     from pg_proc p where p.oid = to_regprocedure('private.ap_master_products_approved_only()')), 'missing')
  union all
  -- Expected: as p1-verify.sql check 3 (the same list as MASTER_FIELDS in index.html)
  select 28, 'B functions', 'the fields the approved-fields trigger keeps',
         'barcode,barcodes,caseBarcode,caseSize,cat,density,fullG,fullMl,n,name,serveVol,serves,soldAs,subcat,tareG,unitVol,vol',
         coalesce((select (select string_agg(m[1], ',' order by m[1] collate "C")
             from regexp_matches(substring(p.prosrc from 'any \(\s*array\[([^]]*)\]'), '''([^'']+)''', 'g') m)
                      || case when md5(regexp_replace(p.prosrc, '\s+', '', 'g')) = '728a099cac28e56fc00c4770502b3586' then '' else ' (CODE CHANGED)' end
                     from pg_proc p where p.oid = to_regprocedure('private.ap_master_products_approved_only()')), 'missing')
  union all
  -- Expected: as p3-verify.sql checks 5 and 6
  select 29, 'B functions', 'private.ap_touch_updated_at(), the stamp triggers'' function (P3)',
         'invoker, empty search_path, returns trigger, anon and authenticated may not call it, stamps every save later than the last',
         coalesce((select case when p.prosecdef then 'DEFINER' else 'invoker' end
                          || ', ' || case when p.proconfig @> array['search_path=""'] then 'empty search_path'
                                          else 'search_path ' || coalesce(array_to_string(p.proconfig, ' '), 'not pinned') end
                          || ', returns ' || format_type(p.prorettype, null)
                          || ', ' || case when has_function_privilege('anon', p.oid, 'EXECUTE')
                                            or has_function_privilege('authenticated', p.oid, 'EXECUTE')
                                          then 'anon or authenticated MAY call it' else 'anon and authenticated may not call it' end
                          || ', ' || case when md5(regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', '', 'g')) = '920e567f76e10e17e511f209664fdb24'
                                          then 'stamps every save later than the last' else 'CODE CHANGED' end
                     from pg_proc p where p.oid = to_regprocedure('private.ap_touch_updated_at()')), 'missing')

  -- ═══ C. New objects start locked (B6.1) ═══════════════════════════════════════════════════
  union all
  -- Expected: as b6-1-verify.sql checks 1–10
  select 30, 'C new objects', 'new table in public: what anon gets', 'none',
         (select privs from pg_pub where t = 'r' and grantee = 'anon')
  union all
  select 31, 'C new objects', 'new table in public: what authenticated gets', 'none',
         (select privs from pg_pub where t = 'r' and grantee = 'authenticated')
  union all
  select 32, 'C new objects', 'new sequence (id counter) in public: what anon gets', 'none',
         (select privs from pg_pub where t = 'S' and grantee = 'anon')
  union all
  select 33, 'C new objects', 'new sequence (id counter) in public: what authenticated gets', 'none',
         (select privs from pg_pub where t = 'S' and grantee = 'authenticated')
  union all
  select 34, 'C new objects', 'new function in public: what anon gets', 'none',
         (select privs from pg_pub where t = 'f' and grantee = 'anon')
  union all
  select 35, 'C new objects', 'new function in public: what authenticated gets', 'none',
         (select privs from pg_pub where t = 'f' and grantee = 'authenticated')
  union all
  select 36, 'C new objects', 'new function in ANY schema: postgres''s default for all schemas', 'postgres:EXECUTE',
         coalesce((select string_agg(grantee || ':' || privilege_type || case when is_grantable then '*' else '' end, ','
                                     order by grantee collate "C", privilege_type collate "C")
                     from dacl where role = 'postgres' and defaclnamespace = 0 and t = 'f'), 'none (PUBLIC may run every new function)')
  union all
  select 37, 'C new objects', 'postgres''s all-schema defaults for tables and sequences', 'none',
         coalesce((select string_agg(t || ' ' || grantee || ':' || privilege_type, ',' order by t, grantee collate "C", privilege_type collate "C")
                     from dacl where role = 'postgres' and defaclnamespace = 0 and t in ('r', 'S')), 'none')
  union all
  select 38, 'C new objects', 'new objects in public: what service_role gets',
         'r=' || (select privs from tbl_full) || '; S=SELECT,UPDATE,USAGE; f=EXECUTE',
         'r=' || (select privs from pg_pub where t = 'r' and grantee = 'service_role')
         || '; S=' || (select privs from pg_pub where t = 'S' and grantee = 'service_role')
         || '; f=' || (select privs from pg_pub where t = 'f' and grantee = 'service_role')
  union all
  select 39, 'C new objects', 'supabase_admin''s defaults in public: which of anon, authenticated get something',
         'S: anon, authenticated; f: anon, authenticated; r: anon, authenticated',
         coalesce((select string_agg(t || ': ' || who, '; ' order by t collate "C")
                     from (select t, string_agg(distinct grantee, ', ' order by grantee) as who
                             from dacl where role = 'supabase_admin' and defaclnamespace = 'public'::regnamespace::oid
                                         and grantee in ('anon', 'authenticated')
                            group by t) x), 'none')

  -- ═══ D. Storage ═══════════════════════════════════════════════════════════════════════════
  union all
  -- Expected: private (the B6 survey, 18 Dec 2026: "Invoices: public=false")
  select 40, 'D storage', 'the Invoices bucket',
         'private',
         coalesce((select case when public then 'PUBLIC' else 'private' end from storage.buckets where id = 'Invoices'), 'missing')
  union all
  -- Expected: none (the survey found only Invoices, private)
  select 41, 'D storage', 'public buckets',
         'none',
         coalesce((select string_agg(id, ', ' order by id collate "C") from storage.buckets where public), 'none')
  union all
  -- Expected: on, on. No survey read it; confirmed live 20 Dec 2026 (this file's first run). It is
  -- Supabase's own setting for these two tables, and the policies below mean something only while it is on.
  select 42, 'D storage', 'RLS on storage.buckets and storage.objects',
         'buckets on, objects on',
         coalesce((select string_agg(relname || ' ' || case when relrowsecurity then 'on' else 'OFF' end, ', ' order by relname collate "C")
                     from pg_class where relnamespace = to_regnamespace('storage') and relname in ('buckets', 'objects')),
                  'storage schema absent')
  union all
  -- Expected: the four policies recorded in sql/baseline-2026-11-24.json (b1-verify.sql check 21,
  -- 30/30 live 24 Nov 2026), all for service_role only. The B6 survey (18 Dec 2026) counted four,
  -- all for service_role; it did not print their names again. The names were confirmed live
  -- 20 Dec 2026 (this file's first run).
  select 43, 'D storage', 'policies on storage.objects',
         'invoices_full_access blin7q_0 {service_role} SELECT: true / -; '
         || 'invoices_full_access blin7q_1 {service_role} INSERT: - / true; '
         || 'invoices_full_access blin7q_2 {service_role} UPDATE: true / -; '
         || 'invoices_full_access blin7q_3 {service_role} DELETE: true / -',
         coalesce((select string_agg(policyname || ' ' || roles::text || ' ' || cmd || ': ' || coalesce(qual, '-') || ' / ' || coalesce(with_check, '-'),
                                     '; ' order by policyname collate "C")
                     from pg_policies where schemaname = 'storage' and tablename = 'objects'), 'none')
  union all
  -- Expected: none (no browser login, and not the publishable key, may list, read, write or delete a
  -- file or a bucket; only the Worker can, with the secret key). The survey reported the four
  -- service_role policies on storage.objects, but not the other storage tables' policies
  -- (storage.buckets among them); those were confirmed live 20 Dec 2026 (this file's first run).
  select 44, 'D storage', 'policies in schema storage that apply to anon, authenticated or public',
         'none',
         coalesce((select string_agg(tablename || '.' || policyname || ' ' || roles::text, ', ' order by tablename collate "C", policyname collate "C")
                     from pg_policies
                    where schemaname = 'storage' and roles && array['anon', 'authenticated', 'public']::name[]), 'none')

  -- ═══ E. The rest of the database ══════════════════════════════════════════════════════════
  union all
  -- Expected: none (the B6 survey's check 10, 18 Dec 2026: no table broadcasts its changes)
  select 50, 'E database', 'tables in the Realtime publication',
         'none',
         coalesce((select string_agg(schemaname || '.' || tablename, ', ' order by schemaname collate "C", tablename collate "C")
                     from pg_publication_tables where pubname = 'supabase_realtime'), 'none')
  union all
  -- Expected: the five the B6 survey found (18 Dec 2026), confirmed live 20 Dec 2026 (this file's first
  -- run). Versions are left out: Supabase upgrades them.
  -- A sixth here is not a hole by itself, but it is a change nobody recorded: tell Claude.
  select 51, 'E database', 'extensions installed',
         'pg_stat_statements, pgcrypto, plpgsql, supabase_vault, uuid-ossp',
         coalesce((select string_agg(extname::text, ', ' order by extname::text collate "C") from pg_extension), 'none')
  union all
  -- Expected: none (the B6 survey's check 12, with the same list of Supabase's own roles; confirmed
  -- live 20 Dec 2026, this file's first run). If Supabase
  -- adds a platform role later, it shows here: tell Claude, and the list is updated after a look.
  select 52, 'E database', 'roles that can log in, beyond Supabase''s own',
         'none',
         coalesce((select string_agg(rolname::text, ', ' order by rolname::text collate "C") from pg_roles
                    where rolcanlogin and rolname not in ('postgres', 'authenticator', 'supabase_admin', 'supabase_auth_admin',
                          'supabase_storage_admin', 'supabase_replication_admin', 'supabase_read_only_user', 'pgbouncer',
                          'supabase_realtime_admin', 'supabase_functions_admin', 'dashboard_user', 'supabase_etl_admin',
                          'supabase_privileged_role', 'cli_login_postgres')), 'none')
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
