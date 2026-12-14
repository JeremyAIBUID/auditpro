-- =====================================================================================
-- B5.2 — VERIFY (read-only)                                             sql/b5-2-verify.sql
-- Run AFTER sql/b5-2-lock-ap-batches.sql has shown "B5.2 ap_batches locked".
--
-- HOW TO RUN: SQL Editor → New query → paste this WHOLE file → Run.
-- It is ONE read-only SELECT. It changes nothing, so it is safe to run as often as you like.
--
-- WHAT YOU SHOULD SEE: one row per check, plus a last row "SUMMARY".
--   Every row has ok = true, and SUMMARY reads "all 18 checks ok".
--   Any ok = false → copy the whole result to Claude. Do not roll back on your own.
--
-- Area A: ap_batches is owner only (docs/auth-design.md §3).
-- Area B: ap_batches itself is otherwise unchanged. Check 11 accepts an empty table or row 1 only:
--   the app keeps every batch in row 1, and the live check saves that row once.
-- Area C: the other tables. ap_products is as B5.1 left it (deny all). The four still open are
--   exactly as B1 recorded them (sql/baseline-2026-11-24.json). B5.3–B5.6 lock those one at a time,
--   so once a later step has run, its table is EXPECTED to fail checks 21–24.
--
-- Note: two older verify files compare ap_batches with what B1 recorded, so after B5.2 they report
-- it as changed, by design: sql/b1-verify.sql checks 21, 22 and 23, and sql/b5-1-verify.sql checks
-- 21, 22 and 23.
-- =====================================================================================
with
-- ── The four tables still open, as B1 recorded them (copied from sql/b1-verify.sql) ──────────
base_policies (tablename, policyname, roles, cmd, qual, with_check) as (values
  ('ap_mobile_counts', 'allow all', '{public}', 'ALL', 'true', 'true'),
  ('ap_clients', 'public_all', '{public}', 'ALL', 'true', 'true'),
  ('ap_audit_sessions', 'public_all', '{public}', 'ALL', 'true', 'true'),
  ('ap_master_products', 'public_all', '{public}', 'ALL', 'true', 'true')
),
base_grants (table_name, grantee, privs) as (values
  ('ap_audit_sessions', 'anon', 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'),
  ('ap_audit_sessions', 'authenticated', 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'),
  ('ap_clients', 'anon', 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'),
  ('ap_clients', 'authenticated', 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'),
  ('ap_master_products', 'anon', 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'),
  ('ap_master_products', 'authenticated', 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'),
  ('ap_mobile_counts', 'anon', 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'),
  ('ap_mobile_counts', 'authenticated', 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE')
),
four (tbl) as (select distinct tablename from base_policies),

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
   where c.relnamespace = 'public'::regnamespace and c.relname in ('ap_batches', 'ap_products')
  union all
  select c.relname::text, 'column ' || att.attname, c.relowner, a.grantor, a.grantee, a.privilege_type, a.is_grantable
    from pg_class c join pg_attribute att on att.attrelid = c.oid and att.attnum > 0 and not att.attisdropped
         cross join lateral aclexplode(att.attacl) a
   where c.relnamespace = 'public'::regnamespace and c.relname in ('ap_batches', 'ap_products')
),
acl_named as (
  select *, case when grantee = 0 then 'PUBLIC' else pg_get_userbyid(grantee) end as who from acl
),
std_privs (p) as (values ('DELETE'), ('INSERT'), ('REFERENCES'), ('SELECT'), ('TRIGGER'), ('TRUNCATE'), ('UPDATE')),
can_do (role, privs) as (
  select r, coalesce((select string_agg(p, ',' order by p collate "C") from std_privs
                       where has_table_privilege(r, 'public.ap_batches', p)
                          or (p in ('INSERT', 'REFERENCES', 'SELECT', 'UPDATE')
                              and has_any_column_privilege(r, 'public.ap_batches', p))), 'nothing')
    from unnest(array['anon', 'authenticated']) r
),
-- How Postgres prints "(select private.is_owner())", with spaces and case ignored.
owner_test (t) as (values ('(selectprivate.is_owner()asis_owner)')),

checks (n, area, check_name, expected, actual) as (

  -- ═══ A. ap_batches is owner only ══════════════════════════════════════════════════════════
  -- Expected: on
  select 1, 'A owner only', 'RLS on ap_batches',
         'on',
         (select case when relrowsecurity then 'on' else 'OFF' end from pg_class
           where oid = 'public.ap_batches'::regclass)
  union all
  -- Expected: the one owner-only policy (FOR ALL, TO authenticated, USING and WITH CHECK is_owner())
  select 2, 'A owner only', 'policies on ap_batches',
         'ap_batches_owner_only PERMISSIVE {authenticated} ALL: owner only / owner only',
         coalesce((select string_agg(policyname || ' ' || permissive || ' ' || roles || ' ' || cmd || ': '
                                     || case when lower(regexp_replace(coalesce(qual, 'null'), '\s+', '', 'g')) = (select t from owner_test)
                                             then 'owner only' else coalesce(qual, 'null') end || ' / '
                                     || case when lower(regexp_replace(coalesce(with_check, 'null'), '\s+', '', 'g')) = (select t from owner_test)
                                             then 'owner only' else coalesce(with_check, 'null') end,
                                     '; ' order by policyname collate "C")
                     from live_policies where tablename = 'ap_batches'), 'none')
  union all
  -- Expected: none (anon and PUBLIC hold no privilege of any type, MAINTAIN included, on the table or a column)
  select 3, 'A owner only', 'privileges granted on ap_batches to anon / PUBLIC',
         'none',
         coalesce((select string_agg(who || ' ' || privilege_type || ' (' || lvl || ')', ', '
                                     order by who collate "C", lvl collate "C", privilege_type collate "C")
                     from acl_named where tbl = 'ap_batches' and who in ('anon', 'PUBLIC')), 'none')
  union all
  -- Expected: nothing (what anon can really do, counting anything inherited through PUBLIC or a role)
  select 4, 'A owner only', 'what anon (the publishable key alone) can do to ap_batches',
         'nothing',
         (select privs from can_do where role = 'anon')
  union all
  -- Expected: INSERT,SELECT,UPDATE (what Save batch and the load use), granted by the owner, no grant option, no column grants
  select 5, 'A owner only', 'privileges granted on ap_batches to authenticated',
         'INSERT,SELECT,UPDATE',
         coalesce((select string_agg(privilege_type
                                     || case when lvl <> 'table' then ' (' || lvl || ')' else '' end
                                     || case when is_grantable then ' WITH GRANT OPTION' else '' end
                                     || case when grantor <> relowner then ' by ' || pg_get_userbyid(grantor) else '' end,
                                     ',' order by lvl collate "C" desc, privilege_type collate "C")
                     from acl_named where tbl = 'ap_batches' and who = 'authenticated'), 'none')
  union all
  -- Expected: INSERT,SELECT,UPDATE (no DELETE, no TRUNCATE: the app never deletes a batch row)
  select 6, 'A owner only', 'what authenticated (any signed-in login) can do to ap_batches, before the policy',
         'INSERT,SELECT,UPDATE',
         (select privs from can_do where role = 'authenticated')
  union all
  -- Expected: the B1 helper, SECURITY DEFINER with an empty search_path, runnable by authenticated, not by anon
  select 7, 'A owner only', 'private.is_owner(), the test the policy runs',
         'definer, empty search_path, authenticated may run it, anon may not',
         coalesce((select case when p.prosecdef then 'definer' else 'INVOKER' end
                          || ', ' || case when p.proconfig @> array['search_path=""'] then 'empty search_path'
                                          else 'search_path ' || coalesce(array_to_string(p.proconfig, ' '), 'not pinned') end
                          || ', authenticated ' || case when has_schema_privilege('authenticated', 'private', 'USAGE')
                                                         and has_function_privilege('authenticated', p.oid, 'EXECUTE')
                                                        then 'may run it' else 'may NOT run it' end
                          || ', anon ' || case when has_function_privilege('anon', p.oid, 'EXECUTE')
                                                and has_schema_privilege('anon', 'private', 'USAGE')
                                               then 'MAY run it' else 'may not' end
                     from pg_proc p where p.oid = to_regprocedure('private.is_owner()')), 'missing')
  union all
  -- Expected: at least 1 (the logins the policy lets in; B1 recorded exactly one, Jeremy's)
  select 8, 'A owner only', 'logins marked owner in ap_profiles',
         'at least 1',
         (select case when count(*) >= 1 then 'at least 1' else 'none: nobody can use cocktail batches' end
            from public.ap_profiles where is_owner)
  union all
  -- Expected: none (a view runs as its owner and could hand the rows round the policy)
  select 9, 'A owner only', 'views that read ap_batches',
         'none',
         coalesce((select string_agg(distinct v.oid::regclass::text, ', ')
                     from pg_depend d
                     join pg_rewrite rw on rw.oid = d.objid
                     join pg_class v on v.oid = rw.ev_class
                    where d.classid = 'pg_rewrite'::regclass and d.refclassid = 'pg_class'::regclass
                      and d.refobjid = 'public.ap_batches'::regclass
                      and v.oid <> 'public.ap_batches'::regclass), 'none')
  union all
  -- Expected: none (a SECURITY DEFINER function could also hand the rows round the policy)
  select 10, 'A owner only', 'functions whose code mentions ap_batches',
         'none',
         coalesce((select string_agg(n.nspname || '.' || p.proname, ', ' order by n.nspname collate "C", p.proname collate "C")
                     from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                    where n.nspname not in ('pg_catalog', 'information_schema')
                      and p.prosrc ilike '%ap_batches%'), 'none')

  -- ═══ B. ap_batches is otherwise unchanged ═════════════════════════════════════════════════
  union all
  -- Expected: empty, or row 1 only (read 15 Dec 2026: empty; the live check saves row 1)
  select 11, 'B unchanged', 'rows in ap_batches',
         'empty, or row 1 only',
         (select case when count(*) = 0 or (count(*) = 1 and min(id) = 1) then 'empty, or row 1 only'
                      else count(*) || ' rows, ids ' || string_agg(id::text, ', ' order by id) end
            from public.ap_batches)
  union all
  -- Expected: its columns (read 15 Dec 2026, and as the desktop's bootstrap SQL defines them)
  select 12, 'B unchanged', 'columns of ap_batches',
         'data, id, updated_at',
         coalesce((select string_agg(column_name::text, ', ' order by column_name::text collate "C")
                     from information_schema.columns
                    where table_schema = 'public' and table_name = 'ap_batches'), 'none')
  union all
  -- Expected: only its primary key (as B1 recorded)
  select 13, 'B unchanged', 'constraints on ap_batches',
         'ap_batches_pkey: PRIMARY KEY (id)',
         coalesce((select string_agg(conname || ': ' || pg_get_constraintdef(oid), '; ' order by conname collate "C")
                     from pg_constraint
                    where conrelid = 'public.ap_batches'::regclass and contype <> 'n'), 'none')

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
  -- Expected: RLS on, on all four still open
  select 21, 'C other tables', 'RLS on the four tables still open',
         '4 of 4 on',
         (select count(*) filter (where relrowsecurity) || ' of ' || count(*) || ' on'
            from pg_class where relnamespace = 'public'::regnamespace and relkind = 'r'
             and relname in (select tbl from four))
  union all
  -- Expected: their four allow-all policies, each still there and unchanged
  select 22, 'C other tables', 'the four allow-all policies, unchanged',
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
  -- Expected: 0 added (no new policy on any of the four)
  select 23, 'C other tables', 'policies added to the four',
         '0 added',
         (select count(*) || ' added'
                 || coalesce(': ' || string_agg(l.tablename || '.' || l.policyname, ', ' order by l.tablename collate "C"), '')
            from live_policies l
           where l.tablename in (select tbl from four)
             and not exists (select 1 from base_policies b
                              where b.tablename = l.tablename and b.policyname = l.policyname))
  union all
  -- Expected: 0 differ (anon and authenticated keep exactly the 7 privileges on all four)
  select 24, 'C other tables', 'anon / authenticated grants on the four',
         '0 differ',
         (select count(*) || ' differ' || coalesce(': ' || string_agg(x, ', ' order by x collate "C"), '')
            from (select b.table_name || '/' || b.grantee as x
                    from base_grants b
                    left join live_grants l on l.table_name = b.table_name and l.grantee = b.grantee
                   where l.privs is distinct from b.privs
                  union all
                  select l.table_name || '/' || l.grantee || ' (new)'
                    from live_grants l
                   where l.table_name in (select tbl from four)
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
