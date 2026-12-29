-- =====================================================================================
-- P3 — ROLLBACK                                                              sql/p3-rollback.sql
-- Removes the four triggers and the function that sql/p3-updated-at.sql added, and nothing else. The
-- stamps already written stay.
--
-- The apps keep saving after this (r109 included), but updated_at stops moving, so two devices can
-- overwrite each other again, without a word.
--
-- RUN THIS ONLY IF P3 succeeded AND Claude asks you to. If p3-updated-at.sql showed an ERROR, it changed
-- nothing — do NOT run this file.
--
-- HOW TO RUN: SQL Editor → New query → paste this WHOLE file → Run. One transaction. Supabase may warn
-- about a destructive operation (it drops the triggers and their function); confirm.
--   SUCCESS = one result row reading "P3 rolled back".
--   FAILURE = a red error starting "ROLLBACK NOT RUN". Nothing was changed. Send it to Claude.
-- Afterwards sql/b6-final-verify.sql reports the P3 trigger checks as failed: expected.
-- =====================================================================================

begin;

do $guard$
declare
  v_trg text;
begin
  if to_regprocedure('private.ap_touch_updated_at()') is null then
    raise exception 'ROLLBACK NOT RUN: P3 is not applied (or was already rolled back). Nothing was changed.';
  end if;
  select string_agg(c.relname || '.' || t.tgname, ', ' order by t.tgname collate "C") into v_trg
    from pg_trigger t join pg_class c on c.oid = t.tgrelid
   where t.tgfoid = to_regprocedure('private.ap_touch_updated_at()') and not t.tgisinternal;
  if v_trg is distinct from 'ap_audit_sessions.ap_audit_sessions_touch, ap_batches.ap_batches_touch, ap_clients.ap_clients_touch, ap_master_products.ap_master_products_touch' then
    raise exception 'ROLLBACK NOT RUN: the P3 triggers are not the four P3 left. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_trg, 'none');
  end if;
end
$guard$;

drop trigger ap_clients_touch         on public.ap_clients;
drop trigger ap_audit_sessions_touch  on public.ap_audit_sessions;
drop trigger ap_batches_touch         on public.ap_batches;
drop trigger ap_master_products_touch on public.ap_master_products;
drop function private.ap_touch_updated_at();

commit;

notify pgrst, 'reload schema';

-- Expected: result = P3 rolled back · triggers_left = the three from B5.5, B5.6 and P1
select 'P3 rolled back' as result,
       (select string_agg(t.tgname, ', ' order by t.tgname collate "C")
          from pg_trigger t join pg_class c on c.oid = t.tgrelid
         where c.relnamespace = 'public'::regnamespace and not t.tgisinternal) as triggers_left;
