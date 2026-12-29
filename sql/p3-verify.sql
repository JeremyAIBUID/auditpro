-- =====================================================================================
-- P3 — VERIFY (read-only)                                                      sql/p3-verify.sql
-- Run AFTER sql/p3-updated-at.sql has shown "P3 every save stamps its row".
--
-- HOW TO RUN: SQL Editor → New query → paste this WHOLE file → Run.
-- It is ONE read-only SELECT. It changes nothing, so it is safe to run as often as you like.
--
-- WHAT YOU SHOULD SEE: one row per check, plus a last row "SUMMARY".
--   Every row has ok = true, and SUMMARY reads "all 7 checks ok".
--   Any ok = false → copy the whole result to Claude. Do not roll back on your own.
-- =====================================================================================
with
trg (tbl, said) as (
  select v.tbl, coalesce((select string_agg(replace(pg_get_triggerdef(t.oid), 'public.', '') || ' [' || t.tgenabled::text || ']', '; '
                                            order by t.tgname collate "C")
                            from pg_trigger t where t.tgrelid = to_regclass('public.' || v.tbl) and not t.tgisinternal), 'none')
    from (values ('ap_clients'), ('ap_audit_sessions'), ('ap_batches'), ('ap_master_products')) v (tbl)
),
checks (n, check_name, expected, actual) as (
  select 1, 'triggers on ap_clients',
         'CREATE TRIGGER ap_clients_keep_slug BEFORE UPDATE ON ap_clients FOR EACH ROW EXECUTE FUNCTION private.ap_clients_keep_slug() [O]; '
         || 'CREATE TRIGGER ap_clients_touch BEFORE INSERT OR UPDATE ON ap_clients FOR EACH ROW EXECUTE FUNCTION private.ap_touch_updated_at() [O]',
         (select said from trg where tbl = 'ap_clients')
  union all
  select 2, 'triggers on ap_audit_sessions',
         'CREATE TRIGGER ap_audit_sessions_keep_venue BEFORE UPDATE ON ap_audit_sessions FOR EACH ROW EXECUTE FUNCTION private.ap_audit_sessions_keep_venue() [O]; '
         || 'CREATE TRIGGER ap_audit_sessions_touch BEFORE INSERT OR UPDATE ON ap_audit_sessions FOR EACH ROW EXECUTE FUNCTION private.ap_touch_updated_at() [O]',
         (select said from trg where tbl = 'ap_audit_sessions')
  union all
  select 3, 'triggers on ap_batches',
         'CREATE TRIGGER ap_batches_touch BEFORE INSERT OR UPDATE ON ap_batches FOR EACH ROW EXECUTE FUNCTION private.ap_touch_updated_at() [O]',
         (select said from trg where tbl = 'ap_batches')
  union all
  select 4, 'triggers on ap_master_products',
         'CREATE TRIGGER ap_master_products_approved_only BEFORE INSERT OR UPDATE ON ap_master_products FOR EACH ROW EXECUTE FUNCTION private.ap_master_products_approved_only() [O]; '
         || 'CREATE TRIGGER ap_master_products_touch BEFORE INSERT OR UPDATE ON ap_master_products FOR EACH ROW EXECUTE FUNCTION private.ap_touch_updated_at() [O]',
         (select said from trg where tbl = 'ap_master_products')
  union all
  select 5, 'private.ap_touch_updated_at(), the triggers'' function',
         'invoker, empty search_path, returns trigger, anon and authenticated may not call it',
         coalesce((select case when p.prosecdef then 'DEFINER' else 'invoker' end
                          || ', ' || case when p.proconfig @> array['search_path=""'] then 'empty search_path'
                                          else 'search_path ' || coalesce(array_to_string(p.proconfig, ' '), 'not pinned') end
                          || ', returns ' || format_type(p.prorettype, null)
                          || ', ' || case when has_function_privilege('anon', p.oid, 'EXECUTE')
                                            or has_function_privilege('authenticated', p.oid, 'EXECUTE')
                                          then 'anon or authenticated MAY call it' else 'anon and authenticated may not call it' end
                     from pg_proc p where p.oid = to_regprocedure('private.ap_touch_updated_at()')), 'missing')
  union all
  select 6, 'what it does',
         'stamps every save, always later than the last',
         coalesce((select case when md5(regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', '', 'g')) = '920e567f76e10e17e511f209664fdb24'
                               then 'stamps every save, always later than the last' else 'CODE CHANGED' end
                     from pg_proc p where p.oid = to_regprocedure('private.ap_touch_updated_at()')), 'missing')
  union all
  select 7, 'updated_at on the four tables',
         'timestamp with time zone on all 4',
         (select case when count(*) filter (where format_type(a.atttypid, a.atttypmod) = 'timestamp with time zone') = 4
                      then 'timestamp with time zone on all 4' else 'NOT on all 4' end
            from pg_attribute a
           where a.attname = 'updated_at' and not a.attisdropped
             and a.attrelid in (to_regclass('public.ap_clients'), to_regclass('public.ap_audit_sessions'),
                                to_regclass('public.ap_batches'), to_regclass('public.ap_master_products')))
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
