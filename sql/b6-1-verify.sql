-- =====================================================================================
-- B6.1 — VERIFY (read-only)                                                 sql/b6-1-verify.sql
-- Run AFTER sql/b6-1-default-privileges.sql has shown "B6.1 new objects start locked".
--
-- HOW TO RUN: SQL Editor → New query → paste this WHOLE file → Run.
-- It is ONE read-only SELECT. It changes nothing, so it is safe to run as often as you like.
--
-- WHAT YOU SHOULD SEE: one row per check, plus a last row "SUMMARY".
--   Every row has ok = true, and SUMMARY reads "all 14 checks ok".
--   Any ok = false → copy the whole result to Claude. Do not roll back on your own.
--
-- Area A: what a NEW object gets by default (postgres's default privileges, which B6.1 changed).
-- Area B: what B6.1 left alone: service_role's defaults, supabase_admin's defaults.
-- Area C: every EXISTING table and function is still as B5 left it: B6.1 cannot change one, and
--   this re-checks the whole schema anyway.
-- =====================================================================================
with
dacl as (
  select pg_get_userbyid(d.defaclrole)::text as role, d.defaclnamespace, d.defaclobjtype::text as t,
         case when a.grantee = 0 then 'PUBLIC' else pg_get_userbyid(a.grantee)::text end as grantee,
         a.grantor, a.privilege_type, a.is_grantable
    from pg_default_acl d cross join lateral aclexplode(d.defaclacl) a
),
-- What postgres's defaults in public give one role on one kind of object ("none" if nothing).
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
-- Every access-list entry on every table in public and on its columns (catalog: shows MAINTAIN).
acl as (
  select c.relname::text as tbl, a.grantee, a.privilege_type
    from pg_class c cross join lateral aclexplode(c.relacl) a
   where c.relnamespace = 'public'::regnamespace::oid and c.relkind in ('r', 'p')
  union all
  select c.relname::text, a.grantee, a.privilege_type
    from pg_class c join pg_attribute att on att.attrelid = c.oid and att.attnum > 0 and not att.attisdropped
         cross join lateral aclexplode(att.attacl) a
   where c.relnamespace = 'public'::regnamespace::oid and c.relkind in ('r', 'p')
),
tables as (
  select relname::text as tbl from pg_class where relnamespace = 'public'::regnamespace::oid and relkind in ('r', 'p')
),
fns as (
  select n.nspname::text || '.' || p.proname::text as fn, p.oid
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'private')
),
checks (n, area, check_name, expected, actual) as (
  -- Expected: none (B6.1: a new table in public gives the publishable key alone nothing)
  select 1, 'A new objects', 'new table in public: what anon gets', 'none',
         (select privs from pg_pub where t = 'r' and grantee = 'anon')
  union all
  select 2, 'A new objects', 'new table in public: what authenticated gets', 'none',
         (select privs from pg_pub where t = 'r' and grantee = 'authenticated')
  union all
  select 3, 'A new objects', 'new sequence (id counter) in public: what anon gets', 'none',
         (select privs from pg_pub where t = 'S' and grantee = 'anon')
  union all
  select 4, 'A new objects', 'new sequence (id counter) in public: what authenticated gets', 'none',
         (select privs from pg_pub where t = 'S' and grantee = 'authenticated')
  union all
  select 5, 'A new objects', 'new function in public: what anon gets', 'none',
         (select privs from pg_pub where t = 'f' and grantee = 'anon')
  union all
  select 6, 'A new objects', 'new function in public: what authenticated gets', 'none',
         (select privs from pg_pub where t = 'f' and grantee = 'authenticated')
  union all
  -- Expected: postgres:EXECUTE (postgres's default for ALL schemas: the owner may run its new
  -- functions, and PUBLIC is not in the list, so no other role may)
  select 7, 'A new objects', 'new function in ANY schema: postgres''s default for all schemas', 'postgres:EXECUTE',
         coalesce((select string_agg(grantee || ':' || privilege_type || case when is_grantable then '*' else '' end, ','
                                     order by grantee collate "C", privilege_type collate "C")
                     from dacl where role = 'postgres' and defaclnamespace = 0 and t = 'f'), 'none (PUBLIC may run every new function)')
  union all
  -- Expected: none (postgres has no all-schema default for tables or sequences)
  select 8, 'A new objects', 'postgres''s all-schema defaults for tables and sequences', 'none',
         coalesce((select string_agg(t || ' ' || grantee || ':' || privilege_type, ',' order by t, grantee collate "C", privilege_type collate "C")
                     from dacl where role = 'postgres' and defaclnamespace = 0 and t in ('r', 'S')), 'none')
  union all
  -- Expected: r=<all>; S=SELECT,UPDATE,USAGE; f=EXECUTE (the secret key keeps what it had: B6.1
  -- changed only anon, authenticated and PUBLIC)
  select 9, 'B left alone', 'new objects in public: what service_role gets',
         'r=' || (select privs from tbl_full) || '; S=SELECT,UPDATE,USAGE; f=EXECUTE',
         'r=' || (select privs from pg_pub where t = 'r' and grantee = 'service_role')
         || '; S=' || (select privs from pg_pub where t = 'S' and grantee = 'service_role')
         || '; f=' || (select privs from pg_pub where t = 'f' and grantee = 'service_role')
  union all
  -- Expected: S (sequences), f (functions), r (tables): anon, authenticated, each.
  -- supabase_admin's defaults, untouched: the SQL Editor may not change them, and they apply only
  -- to objects supabase_admin itself creates (Supabase's platform work), never to a table made in
  -- the SQL Editor or the Table Editor (check 14).
  select 10, 'B left alone', 'supabase_admin''s defaults in public: which of anon, authenticated get something',
         'S: anon, authenticated; f: anon, authenticated; r: anon, authenticated',
         coalesce((select string_agg(t || ': ' || who, '; ' order by t collate "C")
                     from (select t, string_agg(distinct grantee, ', ' order by grantee) as who
                             from dacl where role = 'supabase_admin' and defaclnamespace = 'public'::regnamespace::oid
                                         and grantee in ('anon', 'authenticated')
                            group by t) x), 'none')
  union all
  -- Expected: as B5 left each table (B5.1 ap_products none; B5.2/3/4/5 SELECT, INSERT, UPDATE;
  -- B5.6 ap_clients adds DELETE; B1's two auth tables SELECT)
  select 11, 'C existing objects', 'what authenticated may do to each table in public',
         'ap_audit_sessions INSERT,SELECT,UPDATE; ap_batches INSERT,SELECT,UPDATE; ap_clients DELETE,INSERT,SELECT,UPDATE; '
         || 'ap_master_products INSERT,SELECT,UPDATE; ap_memberships SELECT; ap_mobile_counts INSERT,SELECT,UPDATE; '
         || 'ap_products none; ap_profiles SELECT',
         (select string_agg(t.tbl || ' ' || coalesce((select string_agg(distinct a.privilege_type, ',' order by a.privilege_type)
                                                        from acl a where a.tbl = t.tbl
                                                         and a.grantee in (to_regrole('authenticated')::oid, 0::oid)), 'none'),
                            '; ' order by t.tbl collate "C")
            from tables t)
  union all
  -- Expected: none (the publishable key alone can do nothing to any table in public)
  select 12, 'C existing objects', 'tables in public that anon (the publishable key alone) can do anything to', 'none',
         coalesce((select string_agg(distinct tbl, ', ' order by tbl)
                     from acl where grantee in (to_regrole('anon')::oid, 0::oid)), 'none')
  union all
  -- Expected: none, and the six helpers and RPCs still runnable by signed-in users (B1)
  select 13, 'C existing objects', 'functions in public or private: anon may run / authenticated may run',
         'anon: none | authenticated: private.can_view, private.can_work, private.is_owner, private.is_staff, public.ap_can_work, public.ap_is_staff',
         'anon: ' || coalesce((select string_agg(fn, ', ' order by fn collate "C") from fns
                                where has_function_privilege('anon', oid, 'EXECUTE')), 'none')
         || ' | authenticated: ' || coalesce((select string_agg(fn, ', ' order by fn collate "C") from fns
                                where has_function_privilege('authenticated', oid, 'EXECUTE')), 'none')
  union all
  -- Expected: none (every table in public belongs to postgres, so a table made the same way, in the
  -- SQL Editor or the Table Editor, gets postgres's new defaults; and RLS is on everywhere)
  select 14, 'C existing objects', 'tables in public not owned by postgres, or with RLS off', 'none',
         coalesce((select string_agg(relname || ' (' || pg_get_userbyid(relowner) || case when relrowsecurity then '' else ', RLS OFF' end || ')',
                                     ', ' order by relname collate "C")
                     from pg_class where relnamespace = 'public'::regnamespace::oid and relkind in ('r', 'p')
                      and (relowner <> to_regrole('postgres')::oid or not relrowsecurity)), 'none')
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
