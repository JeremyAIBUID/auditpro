-- =====================================================================================
-- P1 — VERIFY (read-only)                                                      sql/p1-verify.sql
-- Run AFTER sql/p1-master-approved-fields.sql has shown "P1 master list keeps approved fields only".
--
-- HOW TO RUN: SQL Editor → New query → paste this WHOLE file → Run.
-- It is ONE read-only SELECT. It changes nothing, so it is safe to run as often as you like.
--
-- WHAT YOU SHOULD SEE: one row per check, plus a last row "SUMMARY".
--   Every row has ok = true, and SUMMARY reads "all 10 checks ok".
--   Any ok = false → copy the whole result to Claude. Do not roll back on your own.
-- =====================================================================================
with
checks (n, check_name, expected, actual) as (
  select 1, 'triggers on ap_master_products',
         'CREATE TRIGGER ap_master_products_approved_only BEFORE INSERT OR UPDATE ON ap_master_products FOR EACH ROW EXECUTE FUNCTION private.ap_master_products_approved_only() [O]',
         coalesce((select string_agg(replace(pg_get_triggerdef(t.oid), 'public.', '') || ' [' || t.tgenabled::text || ']', '; '
                                     order by t.tgname collate "C")
                     from pg_trigger t where t.tgrelid = 'public.ap_master_products'::regclass and not t.tgisinternal), 'none')
  union all
  select 2, 'private.ap_master_products_approved_only(), the trigger''s function',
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
  select 3, 'the fields it keeps',
         'barcode,barcodes,caseBarcode,caseSize,cat,density,fullG,fullMl,n,name,serveVol,serves,soldAs,subcat,tareG,unitVol,vol',
         coalesce((select (select string_agg(m[1], ',' order by m[1] collate "C")
             from regexp_matches(substring(p.prosrc from 'any \(\s*array\[([^]]*)\]'), '''([^'']+)''', 'g') m)
                      || case when md5(regexp_replace(p.prosrc, '\s+', '', 'g')) = '728a099cac28e56fc00c4770502b3586' then '' else ' (CODE CHANGED)' end
                     from pg_proc p where p.oid = to_regprocedure('private.ap_master_products_approved_only()')), 'missing')
  union all
  select 4, 'fields in master that are not approved (and how many rows have each)',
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
  select 5, 'master still has its products',
         'at least 66',
         (select case when count(*) >= 66 then 'at least 66' else 'only ' || count(*) end from public.ap_master_products)
  union all
  select 6, 'master rows with a density (what both apps read)',
         'all of them',
         (select case when count(*) filter (where coalesce(data ->> 'density', '') = '') = 0 then 'all of them'
                      else count(*) filter (where coalesce(data ->> 'density', '') = '') || ' without' end
            from public.ap_master_products)
  union all
  select 7, 'the three B5.3 policies, unchanged',
         'ap_master_products_owner_insert INSERT - / owner; ap_master_products_owner_update UPDATE owner / owner; ap_master_products_staff_read SELECT staff / -',
         coalesce((select string_agg(policyname || ' ' || cmd || ' '
                          || case lower(regexp_replace(coalesce(qual, '-'), '\s+', '', 'g'))
                               when '(selectprivate.is_owner()asis_owner)' then 'owner' when '(selectprivate.is_staff()asis_staff)' then 'staff' else coalesce(qual, '-') end
                          || ' / '
                          || case lower(regexp_replace(coalesce(with_check, '-'), '\s+', '', 'g'))
                               when '(selectprivate.is_owner()asis_owner)' then 'owner' else coalesce(with_check, '-') end,
                          '; ' order by policyname collate "C")
                     from pg_policies where schemaname = 'public' and tablename = 'ap_master_products'), 'none')
  union all
  select 8, 'RLS, and what anon / PUBLIC and authenticated hold',
         'RLS on; anon and PUBLIC nothing; authenticated INSERT,SELECT,UPDATE',
         (select case when c.relrowsecurity then 'RLS on' else 'RLS OFF' end
                 || '; anon and PUBLIC ' || coalesce((select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
                                                        from aclexplode(c.relacl) a where a.grantee in (to_regrole('anon')::oid, 0::oid)), 'nothing')
                 || '; authenticated ' || coalesce((select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
                                                      from aclexplode(c.relacl) a where a.grantee = to_regrole('authenticated')::oid), 'nothing')
            from pg_class c where c.oid = 'public.ap_master_products'::regclass)
  union all
  select 9, 'triggers in public, on every table',
         'ap_audit_sessions_keep_venue, ap_clients_keep_slug, ap_master_products_approved_only',
         coalesce((select string_agg(t.tgname, ', ' order by t.tgname collate "C")
                     from pg_trigger t join pg_class c on c.oid = t.tgrelid
                    where c.relnamespace = 'public'::regnamespace and not t.tgisinternal), 'none')
  union all
  -- The live check of 28 Dec 2026 counted these before P1. Fewer rows with a field = something was lost.
  select 10, 'approved fields in fewer rows than before P1',
         'none',
         coalesce((select string_agg(w.k || ' ' || w.had || ' -> ' || w.has, ', ' order by w.k collate "C")
                     from (select v.k, v.had, (select count(*) from public.ap_master_products t where t.data ? v.k) as has
                             from (values ('barcode', 66), ('barcodes', 11), ('caseBarcode', 53), ('caseSize', 53), ('cat', 66), ('density', 66), ('fullG', 57), ('fullMl', 4), ('n', 66), ('name', 66), ('serveVol', 66), ('serves', 10), ('soldAs', 57), ('subcat', 66), ('tareG', 66), ('unitVol', 66), ('vol', 4)) v (k, had)) w
                    where w.has < w.had), 'none')
)
select n, check_name, expected, actual, (actual is not distinct from expected) as ok
  from checks
union all
select 99, 'SUMMARY', 'all ' || count(*) || ' checks ok',
       case when count(*) filter (where actual is distinct from expected) = 0
            then 'all ' || count(*) || ' checks ok'
            else count(*) filter (where actual is distinct from expected) || ' of ' || count(*) || ' FAILED: '
                 || string_agg(n::text, ', ' order by n) filter (where actual is distinct from expected) end,
       count(*) filter (where actual is distinct from expected) = 0
  from checks
order by n;
