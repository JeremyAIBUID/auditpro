-- =====================================================================================
-- P1 — ROLLBACK                                                              sql/p1-rollback.sql
-- Removes the trigger and the function that sql/p1-master-approved-fields.sql added, and nothing else.
--
-- IT DOES NOT BRING THE REMOVED FIELDS BACK. They are only in the backup you downloaded before P1.
-- No screen, report or calculation reads them from master, so nothing in the app needs them.
-- After this, a desktop tab still on r106 could save prices to master again; r107 does not.
--
-- RUN THIS ONLY IF P1 succeeded AND Claude asks you to (for example: saving a product or importing an
-- invoice logs "Master catalogue save status" and Claude traces it to this trigger).
-- If p1-master-approved-fields.sql showed an ERROR, it changed nothing — do NOT run this file.
--
-- HOW TO RUN: SQL Editor → New query → paste this WHOLE file → Run. One transaction. Supabase may warn
-- about a destructive operation (it drops the trigger and its function); confirm.
--   SUCCESS = one result row reading "P1 rolled back".
--   FAILURE = a red error starting "ROLLBACK NOT RUN". Nothing was changed. Send it to Claude.
-- Afterwards sql/b6-final-verify.sql reports the P1 trigger checks as failed: expected.
-- =====================================================================================

begin;

do $guard$
declare
  v_trg text;
begin
  select string_agg(replace(pg_get_triggerdef(oid), 'public.', '') || ' [' || tgenabled::text || ']', '; '
                    order by tgname collate "C")
    into v_trg
    from pg_trigger where tgrelid = to_regclass('public.ap_master_products') and not tgisinternal;
  if v_trg is null and to_regprocedure('private.ap_master_products_approved_only()') is null then
    raise exception 'ROLLBACK NOT RUN: P1 is not applied (or was already rolled back). Nothing was changed.';
  end if;
  if v_trg is distinct from
       'CREATE TRIGGER ap_master_products_approved_only BEFORE INSERT OR UPDATE ON ap_master_products FOR EACH ROW EXECUTE FUNCTION private.ap_master_products_approved_only() [O]' then
    raise exception 'ROLLBACK NOT RUN: the triggers on ap_master_products are not the one P1 left. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_trg, 'none');
  end if;
end
$guard$;

drop trigger ap_master_products_approved_only on public.ap_master_products;
drop function private.ap_master_products_approved_only();

do $check$
begin
  if exists (select 1 from pg_trigger where tgrelid = 'public.ap_master_products'::regclass and not tgisinternal)
     or to_regprocedure('private.ap_master_products_approved_only()') is not null then
    raise exception 'ROLLBACK NOT RUN: the trigger or its function is still there. Nothing was changed. Send this message to Claude.';
  end if;
end
$check$;

commit;

notify pgrst, 'reload schema';

-- Expected: result = P1 rolled back · triggers = 0 · rows = as before (66 on 15 Dec 2026, or more)
select 'P1 rolled back'                                                                     as result,
       (select count(*) from pg_trigger
         where tgrelid = 'public.ap_master_products'::regclass and not tgisinternal)       as triggers,
       (select count(*) from public.ap_master_products)                                     as rows;
