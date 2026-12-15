-- =====================================================================================
-- B5.4 — VERIFY (read-only)                                               sql/b5-4-verify.sql
-- Run AFTER sql/b5-4-lock-ap-mobile-counts.sql has shown "B5.4 ap_mobile_counts locked".
--
-- HOW TO RUN: SQL Editor → New query → paste this WHOLE file → Run.
-- It is ONE read-only SELECT. It changes nothing, so it is safe to run as often as you like.
--
-- WHAT YOU SHOULD SEE: one row per check, plus a last row "SUMMARY".
--   Every row has ok = true, and SUMMARY reads "all 21 checks ok".
--   Any ok = false → copy the whole result to Claude. Do not roll back on your own.
--
-- Area A: ap_mobile_counts is read and written per venue (docs/auth-design.md §3, as amended on
--   16 Dec 2026: no DELETE, and an update must leave the count tagged).
-- Area B: ap_mobile_counts is otherwise unchanged, and a new count can still get an id.
-- Area C: the other tables. ap_products is as B5.1 left it (deny all), ap_batches as B5.2 left it
--   (owner only), ap_master_products as B5.3 left it (staff read, owner write). The two still open
--   are exactly as B1 recorded them (sql/baseline-2026-11-24.json). B5.5 and B5.6 lock those one at
--   a time, so once a later step has run, its table is EXPECTED to fail checks 23–26.
--
-- Note: older verify files compare ap_mobile_counts with what B1 or r105 recorded, so after B5.4
-- they report it as changed, by design (measured by the B5.4 harness; docs/auth-design.md §4 "B5.4"
-- lists which checks).
-- =====================================================================================
with
-- ── The two tables still open, as B1 recorded them (copied from sql/b1-verify.sql) ───────────
base_policies (tablename, policyname, roles, cmd, qual, with_check) as (values
  ('ap_clients', 'public_all', '{public}', 'ALL', 'true', 'true'),
  ('ap_audit_sessions', 'public_all', '{public}', 'ALL', 'true', 'true')
),
base_grants (table_name, grantee, privs) as (values
  ('ap_audit_sessions', 'anon', 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'),
  ('ap_audit_sessions', 'authenticated', 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'),
  ('ap_clients', 'anon', 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'),
  ('ap_clients', 'authenticated', 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE')
),
open_two (tbl) as (select distinct tablename from base_policies),

-- ── Read live ────────────────────────────────────────────────────────────────────────────────
live_policies as (
  select tablename::text as tablename, policyname::text as policyname, permissive::text as permissive,
         roles::text as roles, cmd::text as cmd, qual::text as qual, with_check::text as with_check
    from pg_policies where schemaname = 'public'
),
live_grants as (
  select table_name::text as table_name, grantee::text as grantee,
         string_agg(privilege_type::text, ',' order by privilege_type::text collate "C") as privs
    from information_schema.role_table_grants
   where table_schema = 'public'
   group by table_name, grantee
),
-- Every access-list entry on a table and on its columns, read from the catalog directly:
-- information_schema does not show MAINTAIN (Postgres 17+).
acl as (
  select c.relname::text as tbl, 'table' as lvl, c.relowner, a.grantor, a.grantee, a.privilege_type, a.is_grantable
    from pg_class c cross join lateral aclexplode(c.relacl) a
   where c.relnamespace = 'public'::regnamespace
     and c.relname in ('ap_mobile_counts', 'ap_master_products', 'ap_batches', 'ap_products')
  union all
  select c.relname::text, 'column ' || att.attname, c.relowner, a.grantor, a.grantee, a.privilege_type, a.is_grantable
    from pg_class c join pg_attribute att on att.attrelid = c.oid and att.attnum > 0 and not att.attisdropped
         cross join lateral aclexplode(att.attacl) a
   where c.relnamespace = 'public'::regnamespace
     and c.relname in ('ap_mobile_counts', 'ap_master_products', 'ap_batches', 'ap_products')
),
acl_named as (
  select *, case when grantee = 0 then 'PUBLIC' else pg_get_userbyid(grantee) end as who from acl
),
std_privs (p) as (values ('DELETE'), ('INSERT'), ('REFERENCES'), ('SELECT'), ('TRIGGER'), ('TRUNCATE'), ('UPDATE')),
can_do (role, privs) as (
  select r, coalesce((select string_agg(p, ',' order by p collate "C") from std_privs
                       where has_table_privilege(r, 'public.ap_mobile_counts', p)
                          or (p in ('INSERT', 'REFERENCES', 'SELECT', 'UPDATE')
                              and has_any_column_privilege(r, 'public.ap_mobile_counts', p))), 'nothing')
    from unnest(array['anon', 'authenticated']) r
),
-- How Postgres prints each policy's test, spaces and case ignored, put into words.
tests (printed, word) as (values
  ('(selectprivate.is_owner()asis_owner)', 'owner'),
  ('(selectprivate.is_staff()asis_staff)', 'staff'),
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
helper (said) as (
  select coalesce((select case when p.prosecdef then 'definer' else 'INVOKER' end
                          || ', ' || case when p.proconfig @> array['search_path=""'] then 'empty search_path'
                                          else 'search_path ' || coalesce(array_to_string(p.proconfig, ' '), 'not pinned') end
                          || ', authenticated ' || case when has_schema_privilege('authenticated', 'private', 'USAGE')
                                                         and has_function_privilege('authenticated', p.oid, 'EXECUTE')
                                                        then 'may run it' else 'may NOT run it' end
                          || ', anon ' || case when has_function_privilege('anon', p.oid, 'EXECUTE')
                                                and has_schema_privilege('anon', 'private', 'USAGE')
                                               then 'MAY run it' else 'may not' end
                     from pg_proc p where p.oid = to_regprocedure('private.can_work(text)')), 'missing')
),
-- The id a new count gets: an identity column draws it without any privilege; a serial one
-- (DEFAULT nextval) needs USAGE or UPDATE on its sequence.
new_id (said) as (
  select case
           when att.attidentity in ('a', 'd') then 'yes'
           when pg_get_expr(d.adbin, d.adrelid) like 'nextval(%' then
             case when has_sequence_privilege('authenticated', pg_get_serial_sequence('public.ap_mobile_counts', 'id'), 'USAGE')
                    or has_sequence_privilege('authenticated', pg_get_serial_sequence('public.ap_mobile_counts', 'id'), 'UPDATE')
                  then 'yes' else 'NO: authenticated may not use the id sequence' end
           else 'NO: id has no default' end
    from pg_attribute att
    left join pg_attrdef d on d.adrelid = att.attrelid and d.adnum = att.attnum
   where att.attrelid = 'public.ap_mobile_counts'::regclass and att.attname = 'id'
),

checks (n, area, check_name, expected, actual) as (

  -- ═══ A. ap_mobile_counts: per venue ═════════════════════════════════════════════════════════
  -- Expected: on
  select 1, 'A per venue', 'RLS on ap_mobile_counts',
         'on',
         (select case when relrowsecurity then 'on' else 'OFF' end from pg_class
           where oid = 'public.ap_mobile_counts'::regclass)
  union all
  -- Expected: the three B5.4 policies, all PERMISSIVE and TO authenticated; USING / WITH CHECK in words.
  -- No DELETE policy (decided 16 Dec 2026).
  select 2, 'A per venue', 'policies on ap_mobile_counts',
         'ap_mobile_counts_venue_insert PERMISSIVE {authenticated} INSERT: - / tagged and can_work; '
         || 'ap_mobile_counts_venue_read PERMISSIVE {authenticated} SELECT: can_work / -; '
         || 'ap_mobile_counts_venue_update PERMISSIVE {authenticated} UPDATE: can_work / tagged and can_work',
         coalesce((select string_agg(policyname || ' ' || permissive || ' ' || roles || ' ' || cmd || ': ' || q || ' / ' || w,
                                     '; ' order by policyname collate "C")
                     from pol_words where tablename = 'ap_mobile_counts'), 'none')
  union all
  -- Expected: none (anon and PUBLIC hold no privilege of any type, MAINTAIN included, on the table or a column)
  select 3, 'A per venue', 'privileges granted on ap_mobile_counts to anon / PUBLIC',
         'none',
         coalesce((select string_agg(who || ' ' || privilege_type || ' (' || lvl || ')', ', '
                                     order by who collate "C", lvl collate "C", privilege_type collate "C")
                     from acl_named where tbl = 'ap_mobile_counts' and who in ('anon', 'PUBLIC')), 'none')
  union all
  -- Expected: nothing (what anon can really do, counting anything inherited through PUBLIC or a role)
  select 4, 'A per venue', 'what anon (the publishable key alone) can do to ap_mobile_counts',
         'nothing',
         (select privs from can_do where role = 'anon')
  union all
  -- Expected: INSERT,SELECT,UPDATE (sync, re-sync, import, backup), granted by the owner, no grant option, no column grants
  select 5, 'A per venue', 'privileges granted on ap_mobile_counts to authenticated',
         'INSERT,SELECT,UPDATE',
         coalesce((select string_agg(privilege_type
                                     || case when lvl <> 'table' then ' (' || lvl || ')' else '' end
                                     || case when is_grantable then ' WITH GRANT OPTION' else '' end
                                     || case when grantor <> relowner then ' by ' || pg_get_userbyid(grantor) else '' end,
                                     ',' order by lvl collate "C" desc, privilege_type collate "C")
                     from acl_named where tbl = 'ap_mobile_counts' and who = 'authenticated'), 'none')
  union all
  -- Expected: INSERT,SELECT,UPDATE (no DELETE, no TRUNCATE: neither app deletes a count)
  select 6, 'A per venue', 'what authenticated (any signed-in login) can do to ap_mobile_counts, before the policies',
         'INSERT,SELECT,UPDATE',
         (select privs from can_do where role = 'authenticated')
  union all
  -- Expected: the B1 helper, SECURITY DEFINER with an empty search_path, runnable by authenticated, not by anon
  select 7, 'A per venue', 'private.can_work(text), every policy''s test',
         'definer, empty search_path, authenticated may run it, anon may not',
         (select said from helper)
  union all
  -- Expected: at least 1 (can_work says yes to the owner for every venue; B1 recorded exactly one owner, Jeremy)
  select 8, 'A per venue', 'logins marked owner in ap_profiles',
         'at least 1',
         (select case when count(*) >= 1 then 'at least 1' else 'none: only an auditor could sync or import a count' end
            from public.ap_profiles where is_owner)
  union all
  -- Expected: none (a view runs as its owner and could hand the rows round the policies)
  select 9, 'A per venue', 'views that read ap_mobile_counts',
         'none',
         coalesce((select string_agg(distinct v.oid::regclass::text, ', ')
                     from pg_depend d
                     join pg_rewrite rw on rw.oid = d.objid
                     join pg_class v on v.oid = rw.ev_class
                    where d.classid = 'pg_rewrite'::regclass and d.refclassid = 'pg_class'::regclass
                      and d.refobjid = 'public.ap_mobile_counts'::regclass
                      and v.oid <> 'public.ap_mobile_counts'::regclass), 'none')
  union all
  -- Expected: none (a SECURITY DEFINER function could also hand the rows round the policies)
  select 10, 'A per venue', 'functions whose code mentions ap_mobile_counts',
         'none',
         coalesce((select string_agg(n.nspname || '.' || p.proname, ', ' order by n.nspname collate "C", p.proname collate "C")
                     from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                    where n.nspname not in ('pg_catalog', 'information_schema')
                      and p.prosrc ilike '%ap_mobile_counts%'), 'none')

  -- ═══ B. ap_mobile_counts is otherwise unchanged ═══════════════════════════════════════════
  union all
  -- Expected: the 7 original columns + B1's client_slug + r105's count_id, and nothing else
  select 11, 'B unchanged', 'columns of ap_mobile_counts',
         'client, client_id, client_slug, code, count_id, created_at, csv_data, id, lines',
         coalesce((select string_agg(column_name::text, ', ' order by column_name::text collate "C")
                     from information_schema.columns
                    where table_schema = 'public' and table_name = 'ap_mobile_counts'), 'none')
  union all
  -- Expected: the primary key, UNIQUE (code), r105's UNIQUE (count_id), and B1's venue key, whose
  -- ON DELETE SET NULL is what untags a deleted venue's counts
  select 12, 'B unchanged', 'constraints on ap_mobile_counts',
         'ap_mobile_counts_client_slug_fkey: FOREIGN KEY (client_slug) REFERENCES ap_clients(slug) ON UPDATE CASCADE ON DELETE SET NULL; '
         || 'ap_mobile_counts_code_key: UNIQUE (code); ap_mobile_counts_count_id_key: UNIQUE (count_id); '
         || 'ap_mobile_counts_pkey: PRIMARY KEY (id)',
         coalesce((select string_agg(conname || ': ' || replace(pg_get_constraintdef(oid), 'public.', ''), '; '
                                     order by conname collate "C")
                     from pg_constraint
                    where conrelid = 'public.ap_mobile_counts'::regclass and contype <> 'n'), 'none')
  union all
  -- Expected: as r105 created it — so a phone that sends no count_id still gets one
  select 13, 'B unchanged', 'ap_mobile_counts.count_id (r105)',
         'uuid, NOT NULL, default gen_random_uuid()',
         coalesce((select data_type || ', ' || case is_nullable when 'YES' then 'nullable' else 'NOT NULL' end
                          || ', ' || coalesce('default ' || column_default, 'no default')
                     from information_schema.columns
                    where table_schema = 'public' and table_name = 'ap_mobile_counts' and column_name = 'count_id'), 'absent')
  union all
  -- Expected: yes (a phone's first sync of a count draws an id; B5.4 does not touch the counter)
  select 14, 'B unchanged', 'a signed-in login can draw an id for a new count',
         'yes',
         coalesce((select said from new_id), 'NO: no id column')

  -- ═══ C. The other tables ═════════════════════════════════════════════════════════════════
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
         (select case when relrowsecurity then 'RLS on' else 'RLS OFF' end
                 || '; ' || coalesce((select string_agg(policyname || ' ' || permissive || ' ' || roles || ' ' || cmd || ': ' || q || ' / ' || w,
                                                        '; ' order by policyname collate "C")
                                        from pol_words where tablename = 'ap_batches'), 'no policy')
                 || '; anon ' || coalesce((select string_agg(privilege_type || case when lvl <> 'table' then ' (' || lvl || ')' else '' end,
                                                             ',' order by privilege_type collate "C")
                                             from acl_named where tbl = 'ap_batches' and who in ('anon', 'PUBLIC')), 'nothing')
                 || '; authenticated ' || coalesce((select string_agg(privilege_type
                                                                      || case when lvl <> 'table' then ' (' || lvl || ')' else '' end
                                                                      || case when is_grantable then ' WITH GRANT OPTION' else '' end,
                                                                      ',' order by lvl collate "C" desc, privilege_type collate "C")
                                                      from acl_named where tbl = 'ap_batches' and who = 'authenticated'), 'nothing')
            from pg_class where oid = 'public.ap_batches'::regclass)
  union all
  -- Expected: ap_master_products exactly as B5.3 left it
  select 22, 'C other tables', 'ap_master_products, locked by B5.3',
         'RLS on; ap_master_products_owner_insert PERMISSIVE {authenticated} INSERT: - / owner; '
         || 'ap_master_products_owner_update PERMISSIVE {authenticated} UPDATE: owner / owner; '
         || 'ap_master_products_staff_read PERMISSIVE {authenticated} SELECT: staff / -; anon nothing; authenticated INSERT,SELECT,UPDATE',
         (select case when relrowsecurity then 'RLS on' else 'RLS OFF' end
                 || '; ' || coalesce((select string_agg(policyname || ' ' || permissive || ' ' || roles || ' ' || cmd || ': ' || q || ' / ' || w,
                                                        '; ' order by policyname collate "C")
                                        from pol_words where tablename = 'ap_master_products'), 'no policy')
                 || '; anon ' || coalesce((select string_agg(privilege_type || case when lvl <> 'table' then ' (' || lvl || ')' else '' end,
                                                             ',' order by privilege_type collate "C")
                                             from acl_named where tbl = 'ap_master_products' and who in ('anon', 'PUBLIC')), 'nothing')
                 || '; authenticated ' || coalesce((select string_agg(privilege_type
                                                                      || case when lvl <> 'table' then ' (' || lvl || ')' else '' end
                                                                      || case when is_grantable then ' WITH GRANT OPTION' else '' end,
                                                                      ',' order by lvl collate "C" desc, privilege_type collate "C")
                                                      from acl_named where tbl = 'ap_master_products' and who = 'authenticated'), 'nothing')
            from pg_class where oid = 'public.ap_master_products'::regclass)
  union all
  -- Expected: RLS on, on both still open
  select 23, 'C other tables', 'RLS on the two tables still open',
         '2 of 2 on',
         (select count(*) filter (where relrowsecurity) || ' of ' || count(*) || ' on'
            from pg_class where relnamespace = 'public'::regnamespace and relkind = 'r'
             and relname in (select tbl from open_two))
  union all
  -- Expected: their two allow-all policies, each still there and unchanged
  select 24, 'C other tables', 'the two allow-all policies, unchanged',
         '0 missing or changed',
         (select count(*) || ' missing or changed'
                 || coalesce(': ' || string_agg(b.tablename || '.' || b.policyname, ', ' order by b.tablename collate "C"), '')
            from base_policies b
           where not exists (select 1 from live_policies l
                              where l.tablename = b.tablename and l.policyname = b.policyname
                                and l.permissive = 'PERMISSIVE' and l.roles = b.roles and l.cmd = b.cmd
                                and l.qual is not distinct from b.qual
                                and l.with_check is not distinct from b.with_check))
  union all
  -- Expected: 0 added (no new policy on either)
  select 25, 'C other tables', 'policies added to the two',
         '0 added',
         (select count(*) || ' added'
                 || coalesce(': ' || string_agg(l.tablename || '.' || l.policyname, ', ' order by l.tablename collate "C"), '')
            from live_policies l
           where l.tablename in (select tbl from open_two)
             and not exists (select 1 from base_policies b
                              where b.tablename = l.tablename and b.policyname = l.policyname))
  union all
  -- Expected: 0 differ (anon and authenticated keep exactly the 7 privileges on both)
  select 26, 'C other tables', 'anon / authenticated grants on the two',
         '0 differ',
         (select count(*) || ' differ' || coalesce(': ' || string_agg(x, ', ' order by x collate "C"), '')
            from (select b.table_name || '/' || b.grantee as x
                    from base_grants b
                    left join live_grants l on l.table_name = b.table_name and l.grantee = b.grantee
                   where l.privs is distinct from b.privs
                  union all
                  select l.table_name || '/' || l.grantee || ' (new)'
                    from live_grants l
                   where l.table_name in (select tbl from open_two)
                     and l.grantee = 'PUBLIC') d)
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
