-- =====================================================================================
-- P3 — EVERY SAVE STAMPS ITS ROW                                        sql/p3-updated-at.sql
-- Jeremyaibuild (repo: auditpro) · written 2026-12-29 · pre-invite job 3 · needs B5 and P1 live.
-- Why: docs/auth-design.md §4 "P3". Two devices could overwrite each other without a word. From desktop
-- r109 and phone r109 a save says "only if this row is still the one I loaded", and updated_at is how
-- the database tells. Until this file runs, nothing ever changes updated_at.
--
-- HOW TO RUN: download a backup first (desktop → Finalise audit → Download backup). Then Supabase
-- dashboard → SQL Editor → New query → paste this WHOLE file → Run.
-- It is one transaction: it either all lands or none of it does. It changes no stored row.
--   SUCCESS = one result row reading "P3 every save stamps its row".
--   FAILURE = a red error message starting "P3 NOT APPLIED". NOTHING was changed. Do not run the
--             rollback. Send the message to Claude.
-- Then run sql/p3-verify.sql and sql/b6-final-verify.sql, and only then push r109.
-- Undo (only if told to): sql/p3-rollback.sql.
-- =====================================================================================
--
-- WHAT THIS DOES
--   1. One function, private.ap_touch_updated_at() (SECURITY INVOKER, empty search_path, callable by no
--      role): it sets updated_at to the time of the save, always later than the stored one, whatever the
--      save itself sent.
--   2. One trigger on each of ap_clients, ap_audit_sessions, ap_batches and ap_master_products, named
--      <table>_touch (BEFORE INSERT OR UPDATE, FOR EACH ROW). It applies to every write: the apps, the
--      Table Editor, the SQL Editor and the secret key.
--
-- WHAT IT DOES NOT TOUCH (compared inside the transaction)
--   - Any stored row, any policy, any grant, RLS, the keep-slug, keep-venue and approved-fields triggers.
--   - The apps running now (desktop r108, phone r106): they save exactly as before. They do not look at
--     updated_at, so a device still on them can still overwrite others until it is reloaded.
--
-- THE GUARD refuses (changing nothing) unless each table has updated_at (timestamptz), RLS on, and
-- exactly the triggers B5.5, B5.6 and P1 left, and the P3 function does not exist yet.
-- =====================================================================================

begin;

-- ── 0. Guard ───────────────────────────────────────────────────────────────────────────────
do $guard$
declare
  r      record;
  v_oid  oid;
  v_cls  record;
  v_type text;
  v_trg  text;
begin
  if to_regprocedure('private.ap_touch_updated_at()') is not null then
    raise exception 'P3 NOT APPLIED: private.ap_touch_updated_at() exists, so P3 has probably been run already. Nothing was changed. Run sql/p3-verify.sql to check.';
  end if;
  for r in select * from (values
      ('ap_clients',         'ap_clients_keep_slug'),
      ('ap_audit_sessions',  'ap_audit_sessions_keep_venue'),
      ('ap_batches',         'none'),
      ('ap_master_products', 'ap_master_products_approved_only')) v (tbl, trg)
  loop
    v_oid := to_regclass('public.' || r.tbl);
    if v_oid is null then
      raise exception 'P3 NOT APPLIED: there is no table %. Nothing was changed. Send this message to Claude.', r.tbl;
    end if;
    select pg_get_userbyid(relowner) as owner, pg_has_role(current_user, relowner, 'MEMBER') as may, relrowsecurity as rls
      into v_cls from pg_class where oid = v_oid;
    if not v_cls.may then
      raise exception 'P3 NOT APPLIED: % belongs to %, and this editor runs as %, which may not change it. Nothing was changed. Send this message to Claude.', r.tbl, v_cls.owner, current_user;
    end if;
    if not v_cls.rls then
      raise exception 'P3 NOT APPLIED: RLS is OFF on %; B5 left it ON. Nothing was changed. Send this message to Claude.', r.tbl;
    end if;
    select format_type(atttypid, atttypmod) into v_type
      from pg_attribute where attrelid = v_oid and attname = 'updated_at' and not attisdropped;
    if v_type is distinct from 'timestamp with time zone' then
      raise exception 'P3 NOT APPLIED: %.updated_at is %, not a timestamp with time zone. Nothing was changed. Send this message to Claude.', r.tbl, coalesce(v_type, 'missing');
    end if;
    select coalesce(string_agg(tgname || case when tgenabled = 'O' then '' else ' (disabled)' end, ', ' order by tgname collate "C"), 'none')
      into v_trg from pg_trigger where tgrelid = v_oid and not tgisinternal;
    if v_trg is distinct from r.trg then
      raise exception 'P3 NOT APPLIED: the triggers on % are not the ones expected (%). Found: %. Nothing was changed. Send this message to Claude.', r.tbl, r.trg, v_trg;
    end if;
  end loop;
end
$guard$;

lock table public.ap_clients, public.ap_audit_sessions, public.ap_batches, public.ap_master_products in share row exclusive mode;

-- ── 1. What is there now, for the proof (a setting of this session, not a table) ───────────────
select set_config('p3.before', concat_ws(' ',
  (select count(*) || ':' || md5(coalesce(string_agg(to_jsonb(t)::text, E'\n' order by t.id), '')) from public.ap_clients t),
  (select count(*) || ':' || md5(coalesce(string_agg(to_jsonb(t)::text, E'\n' order by t.id), '')) from public.ap_audit_sessions t),
  (select count(*) || ':' || md5(coalesce(string_agg(to_jsonb(t)::text, E'\n' order by t.id), '')) from public.ap_batches t),
  (select count(*) || ':' || md5(coalesce(string_agg(to_jsonb(t)::text, E'\n' order by t.id), '')) from public.ap_master_products t)), false);

-- ── 2. The function and the four triggers ─────────────────────────────────────────────────────
create function private.ap_touch_updated_at()
  returns trigger
  language plpgsql
  set search_path = ''
as $fn$
begin
  if tg_op = 'UPDATE' then
    -- Later than the stored one even if the clock stepped back; two saves never share a stamp.
    new.updated_at := greatest(clock_timestamp(), old.updated_at + interval '1 microsecond');
  else
    new.updated_at := clock_timestamp();
  end if;
  return new;
end
$fn$;
revoke all on function private.ap_touch_updated_at() from public, anon, authenticated, service_role;
comment on function private.ap_touch_updated_at() is
  'P3 — stamps updated_at on every save, so an app can save "only if this row is still the one I loaded".';

create trigger ap_clients_touch         before insert or update on public.ap_clients
  for each row execute function private.ap_touch_updated_at();
create trigger ap_audit_sessions_touch  before insert or update on public.ap_audit_sessions
  for each row execute function private.ap_touch_updated_at();
create trigger ap_batches_touch         before insert or update on public.ap_batches
  for each row execute function private.ap_touch_updated_at();
create trigger ap_master_products_touch before insert or update on public.ap_master_products
  for each row execute function private.ap_touch_updated_at();

-- ── 3. Prove it before committing: any doubt rolls the whole file back ────────────────────────
do $check$
declare
  v_f   regprocedure := to_regprocedure('private.ap_touch_updated_at()');
  v_trg text;
  v_t   text;
  v_a   timestamptz;
  v_b   timestamptz;
  v_c   timestamptz;
  v_n   int := 0;
begin
  select string_agg(replace(pg_get_triggerdef(oid), 'public.', '') || ' [' || tgenabled::text || ']', '; ' order by tgname collate "C")
    into v_trg from pg_trigger where tgfoid = v_f and not tgisinternal;
  if v_trg is distinct from
       'CREATE TRIGGER ap_audit_sessions_touch BEFORE INSERT OR UPDATE ON ap_audit_sessions FOR EACH ROW EXECUTE FUNCTION private.ap_touch_updated_at() [O]; '
    || 'CREATE TRIGGER ap_batches_touch BEFORE INSERT OR UPDATE ON ap_batches FOR EACH ROW EXECUTE FUNCTION private.ap_touch_updated_at() [O]; '
    || 'CREATE TRIGGER ap_clients_touch BEFORE INSERT OR UPDATE ON ap_clients FOR EACH ROW EXECUTE FUNCTION private.ap_touch_updated_at() [O]; '
    || 'CREATE TRIGGER ap_master_products_touch BEFORE INSERT OR UPDATE ON ap_master_products FOR EACH ROW EXECUTE FUNCTION private.ap_touch_updated_at() [O]' then
    raise exception 'P3 NOT APPLIED: the triggers are not as P3 creates them. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_trg, 'none');
  end if;
  if not coalesce((select not p.prosecdef and p.proconfig @> array['search_path=""'] from pg_proc p where p.oid = v_f), false)
     or has_function_privilege('anon', v_f, 'EXECUTE') or has_function_privilege('authenticated', v_f, 'EXECUTE')
     or has_function_privilege('service_role', v_f, 'EXECUTE') then
    raise exception 'P3 NOT APPLIED: private.ap_touch_updated_at() is not as P3 creates it. Nothing was changed. Send this message to Claude.';
  end if;

  -- Real saves on every table, then undone: a new row, a save that changes nothing, and one that tries to
  -- set its own stamp. The ids are given, so no table's counter moves.
  begin
    insert into public.ap_clients (id, slug, data) overriding system value values (-1, 'p3_probe', '{}');
    insert into public.ap_audit_sessions (id, client_slug, session_id, data) overriding system value values (-1, 'p3_probe', 'p3_probe', '{}');
    insert into public.ap_batches (id, data) overriding system value values (-1, '[]');
    insert into public.ap_master_products (id, slug, data) overriding system value values (-1, 'p3_probe', '{"n": "p3"}');
    foreach v_t in array array['ap_clients', 'ap_audit_sessions', 'ap_batches', 'ap_master_products'] loop
      execute format('select updated_at from public.%I where id = -1', v_t) into v_a;
      execute format('update public.%I set data = data where id = -1 returning updated_at', v_t) into v_b;
      execute format('update public.%I set updated_at = ''2000-01-01'' where id = -1 returning updated_at', v_t) into v_c;
      if v_a > now() - interval '1 minute' and v_b > v_a and v_c > v_b then v_n := v_n + 1; end if;
    end loop;
    raise exception using errcode = 'P0001', message = 'p3_probe_undo';
  exception when raise_exception then
    if sqlerrm <> 'p3_probe_undo' then raise; end if;
  end;
  if v_n <> 4 then
    raise exception 'P3 NOT APPLIED: a test save was stamped correctly on only % of the 4 tables. Nothing was changed. Send this message to Claude.', v_n;
  end if;

  if current_setting('p3.before', true) is distinct from concat_ws(' ',
    (select count(*) || ':' || md5(coalesce(string_agg(to_jsonb(t)::text, E'\n' order by t.id), '')) from public.ap_clients t),
    (select count(*) || ':' || md5(coalesce(string_agg(to_jsonb(t)::text, E'\n' order by t.id), '')) from public.ap_audit_sessions t),
    (select count(*) || ':' || md5(coalesce(string_agg(to_jsonb(t)::text, E'\n' order by t.id), '')) from public.ap_batches t),
    (select count(*) || ':' || md5(coalesce(string_agg(to_jsonb(t)::text, E'\n' order by t.id), '')) from public.ap_master_products t)) then
    raise exception 'P3 NOT APPLIED: a stored row changed. Nothing was changed. Send this message to Claude.';
  end if;
end
$check$;

commit;

notify pgrst, 'reload schema';

-- ── The one result row you should see ───────────────────────────────────────────────────────
-- Expected: result = P3 every save stamps its row · triggers = the four <table>_touch · stored_rows = unchanged
select 'P3 every save stamps its row' as result,
       (select string_agg(tgname, ', ' order by tgname collate "C") from pg_trigger
         where tgfoid = 'private.ap_touch_updated_at()'::regprocedure and not tgisinternal) as triggers,
       'unchanged' as stored_rows;
