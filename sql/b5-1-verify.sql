-- =====================================================================================
-- B5.1 — VERIFY (read-only)                                             sql/b5-1-verify.sql
-- Run AFTER sql/b5-1-lock-ap-products.sql has shown "B5.1 ap_products locked".
--
-- HOW TO RUN: SQL Editor → New query → paste this WHOLE file → Run.
-- It is ONE read-only SELECT. It changes nothing, so it is safe to run as often as you like.
--
-- WHAT YOU SHOULD SEE: one row per check, plus a last row "SUMMARY".
--   Every row has ok = true, and SUMMARY reads "all 14 checks ok".
--   Any ok = false → copy the whole result to Claude. Do not roll back on your own.
--
-- Area A: ap_products is locked (deny all, docs/auth-design.md §3).
-- Area B: ap_products itself is otherwise unchanged. Check 10 counts its rows (10, read 14 Dec 2026);
--   a different number means something wrote to the table before the lock.
-- Area C: the five other original tables are exactly as B1 recorded them (sql/baseline-2026-11-24.json).
--   B5.2–B5.6 lock those tables one at a time, so once a later step has run, its table is
--   EXPECTED to fail checks 20–23. Only then is a "false" in area C not a problem.
--
-- Note: sql/b1-verify.sql compares ap_products with the 24 Nov baseline, so after B5.1 its checks
-- 21 and 23 report ap_products as changed. That is this step, by design.
-- =====================================================================================
with
-- ── The other five tables as B1 recorded them (copied from sql/b1-verify.sql) ────────────────
base_policies (tablename, policyname, roles, cmd, qual, with_check) as (values
  ('ap_mobile_counts', 'allow all', '{public}', 'ALL', 'true', 'true'),
  ('ap_clients', 'public_all', '{public}', 'ALL', 'true', 'true'),
  ('ap_audit_sessions', 'public_all', '{public}', 'ALL', 'true', 'true'),
  ('ap_batches', 'public_all', '{public}', 'ALL', 'true', 'true'),
  ('ap_master_products', 'public_all', '{public}', 'ALL', 'true', 'true')
),
base_grants (table_name, grantee, privs) as (values
  ('ap_audit_sessions', 'anon', 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'),
  ('ap_audit_sessions', 'authenticated', 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'),
  ('ap_batches', 'anon', 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'),
  ('ap_batches', 'authenticated', 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'),
  ('ap_clients', 'anon', 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'),
  ('ap_clients', 'authenticated', 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'),
  ('ap_master_products', 'anon', 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'),
  ('ap_master_products', 'authenticated', 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'),
  ('ap_mobile_counts', 'anon', 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'),
  ('ap_mobile_counts', 'authenticated', 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE')
),
five (tbl) as (select distinct tablename from base_policies),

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
-- Every access-list entry on ap_products (table and columns) held by anon, authenticated or PUBLIC.
-- Read from the catalog directly: information_schema does not show MAINTAIN (Postgres 17+).
ap_acl as (
  select 'table' as lvl, a.grantee, a.privilege_type
    from pg_class c cross join lateral aclexplode(c.relacl) a
   where c.oid = 'public.ap_products'::regclass
  union all
  select 'column ' || att.attname, a.grantee, a.privilege_type
    from pg_attribute att cross join lateral aclexplode(att.attacl) a
   where att.attrelid = 'public.ap_products'::regclass and att.attnum > 0 and not att.attisdropped
),
ap_acl_api as (
  select lvl, case when grantee = 0 then 'PUBLIC' else pg_get_userbyid(grantee) end as who, privilege_type
    from ap_acl
   where grantee in (to_regrole('anon')::oid, to_regrole('authenticated')::oid, 0::oid)
),
std_privs (p) as (values ('DELETE'), ('INSERT'), ('REFERENCES'), ('SELECT'), ('TRIGGER'), ('TRUNCATE'), ('UPDATE')),

checks (n, area, check_name, expected, actual) as (

  -- ═══ A. ap_products is locked ═════════════════════════════════════════════════════════════
  -- Expected: on (with no policy, RLS lets no row through)
  select 1, 'A locked', 'RLS on ap_products',
         'on',
         (select case when relrowsecurity then 'on' else 'OFF' end from pg_class
           where oid = 'public.ap_products'::regclass)
  union all
  -- Expected: none (§3: deny all; the allow-all "public_all" is gone and nothing replaced it)
  select 2, 'A locked', 'policies on ap_products',
         'none',
         coalesce((select string_agg(policyname || ' ' || roles || ' ' || cmd, '; ' order by policyname collate "C")
                     from live_policies where tablename = 'ap_products'), 'none')
  union all
  -- Expected: none (every privilege type, MAINTAIN included, on the table AND on any column)
  select 3, 'A locked', 'privileges granted on ap_products to anon / authenticated / PUBLIC',
         'none',
         coalesce((select string_agg(who || ' ' || privilege_type || ' (' || lvl || ')', ', '
                                     order by who collate "C", lvl collate "C", privilege_type collate "C")
                     from ap_acl_api), 'none')
  union all
  -- Expected: nothing (what anon can really do, counting anything inherited through PUBLIC or a role)
  select 4, 'A locked', 'what anon (the publishable key alone) can do to ap_products',
         'nothing',
         coalesce((select string_agg(p, ',' order by p collate "C") from std_privs
                    where has_table_privilege('anon', 'public.ap_products', p)
                       or (p in ('INSERT', 'REFERENCES', 'SELECT', 'UPDATE')
                           and has_any_column_privilege('anon', 'public.ap_products', p))), 'nothing')
  union all
  -- Expected: nothing (a signed-in login gets no more than anon: deny all includes the owner's login)
  select 5, 'A locked', 'what authenticated (any signed-in login) can do to ap_products',
         'nothing',
         coalesce((select string_agg(p, ',' order by p collate "C") from std_privs
                    where has_table_privilege('authenticated', 'public.ap_products', p)
                       or (p in ('INSERT', 'REFERENCES', 'SELECT', 'UPDATE')
                           and has_any_column_privilege('authenticated', 'public.ap_products', p))), 'nothing')
  union all
  -- Expected: none (a view runs as its owner and could hand the rows round the lock)
  select 6, 'A locked', 'views that read ap_products',
         'none',
         coalesce((select string_agg(distinct v.oid::regclass::text, ', ')
                     from pg_depend d
                     join pg_rewrite rw on rw.oid = d.objid
                     join pg_class v on v.oid = rw.ev_class
                    where d.classid = 'pg_rewrite'::regclass and d.refclassid = 'pg_class'::regclass
                      and d.refobjid = 'public.ap_products'::regclass
                      and v.oid <> 'public.ap_products'::regclass), 'none')
  union all
  -- Expected: none (a SECURITY DEFINER function could also hand the rows round the lock)
  select 7, 'A locked', 'functions whose code mentions ap_products',
         'none',
         coalesce((select string_agg(n.nspname || '.' || p.proname, ', ' order by n.nspname collate "C", p.proname collate "C")
                     from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                    where n.nspname not in ('pg_catalog', 'information_schema')
                      and p.prosrc ilike '%ap_products%'), 'none')

  -- ═══ B. ap_products is otherwise unchanged ════════════════════════════════════════════════
  union all
  -- Expected: 10 (read 14 Dec 2026: 5 under c_1775024388916, 5 under c_1_up_sports_bar)
  select 10, 'B unchanged', 'rows in ap_products',
         '10',
         (select count(*)::text from public.ap_products)
  union all
  -- Expected: its columns as read 14 Dec 2026
  select 11, 'B unchanged', 'columns of ap_products',
         'client_slug, data, id, product_name, updated_at',
         coalesce((select string_agg(column_name::text, ', ' order by column_name::text collate "C")
                     from information_schema.columns
                    where table_schema = 'public' and table_name = 'ap_products'), 'none')
  union all
  -- Expected: only its primary key (as B1 recorded)
  select 12, 'B unchanged', 'constraints on ap_products',
         'ap_products_pkey: PRIMARY KEY (id)',
         coalesce((select string_agg(conname || ': ' || pg_get_constraintdef(oid), '; ' order by conname collate "C")
                     from pg_constraint
                    where conrelid = 'public.ap_products'::regclass and contype <> 'n'), 'none')

  -- ═══ C. The five other original tables are as B1 recorded them (until B5.2–B5.6) ═════════
  union all
  -- Expected: RLS on, on all five
  select 20, 'C other tables', 'RLS on the five other original tables',
         '5 of 5 on',
         (select count(*) filter (where relrowsecurity) || ' of ' || count(*) || ' on'
            from pg_class where relnamespace = 'public'::regnamespace and relkind = 'r'
             and relname in (select tbl from five))
  union all
  -- Expected: their five allow-all policies, each still there and unchanged
  select 21, 'C other tables', 'the five allow-all policies, unchanged',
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
  -- Expected: 0 added (no new policy on any of the five)
  select 22, 'C other tables', 'policies added to the five',
         '0 added',
         (select count(*) || ' added'
                 || coalesce(': ' || string_agg(l.tablename || '.' || l.policyname, ', ' order by l.tablename collate "C"), '')
            from live_policies l
           where l.tablename in (select tbl from five)
             and not exists (select 1 from base_policies b
                              where b.tablename = l.tablename and b.policyname = l.policyname))
  union all
  -- Expected: 0 differ (anon and authenticated keep exactly the 7 privileges on all five)
  select 23, 'C other tables', 'anon / authenticated grants on the five',
         '0 differ',
         (select count(*) || ' differ' || coalesce(': ' || string_agg(x, ', ' order by x collate "C"), '')
            from (select b.table_name || '/' || b.grantee as x
                    from base_grants b
                    left join live_grants l on l.table_name = b.table_name and l.grantee = b.grantee
                   where l.privs is distinct from b.privs
                  union all
                  select l.table_name || '/' || l.grantee || ' (new)'
                    from live_grants l
                   where l.table_name in (select tbl from five)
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
