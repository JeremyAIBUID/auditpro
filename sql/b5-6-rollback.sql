-- =====================================================================================
-- B5.6 — ROLLBACK                                                         sql/b5-6-rollback.sql
-- Undoes exactly sql/b5-6-lock-ap-clients.sql and nothing else: ap_clients goes back to the state
-- B1 recorded on 24 Nov 2026 (open to anyone with the publishable key, as before), and the
-- keep-slug trigger and its function are removed.
--
-- RUN THIS ONLY IF b5-6-lock-ap-clients.sql SUCCEEDED (you saw "B5.6 ap_clients locked") AND THEN
-- one of these happened:
--   - loading the desktop or the phone's venue list, saving a venue (any save: invoices, products,
--     periods, sales), Add venue or Delete venue stopped working, and Claude traces it to ap_clients;
--   - sql/b5-6-verify.sql shows a check with ok = false that Claude says cannot be fixed forward;
--   - Claude asks you to.
-- If b5-6-lock-ap-clients.sql showed an ERROR, it changed nothing — do NOT run this file.
-- No app change goes with B5.6, so there is no app to revert first. A venue save refused while
-- the lock was on is NOT kept anywhere: redo that change after the rollback.
--
-- HOW TO RUN: SQL Editor → New query → paste this WHOLE file → Run. One transaction.
-- Supabase may warn about a destructive operation (it drops the four B5.6 policies, the trigger
-- and its function); confirm.
--   SUCCESS = one result row reading "B5.6 rolled back".
--   FAILURE = a red error starting "ROLLBACK NOT RUN". Nothing was changed. Send it to Claude.
--
-- WHAT IT PUTS BACK, exactly as the B5.6 guard required it to be before the lock:
--   - the policy "public_all": PERMISSIVE, FOR ALL, TO public, USING (true), WITH CHECK (true), in
--     place of the four B5.6 policies;
--   - for anon and for authenticated: SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER,
--     and MAINTAIN on Postgres 17+, granted by the owner, without grant option;
--   - no trigger of its own on the table, and no private.ap_clients_keep_slug().
-- The rows are not touched: a venue added or saved after the lock stays. RLS stayed on throughout.
--
-- SAFETY: it refuses unless ap_clients is exactly as B5.6 left it: the four B5.6 policies, the one
-- B5.6 trigger, nothing granted to anon or PUBLIC, and exactly SELECT, INSERT, UPDATE, DELETE for
-- authenticated. A policy, trigger or grant changed later must be undone first, on purpose.
-- =====================================================================================

begin;

do $guard$
declare
  v_t      regclass := to_regclass('public.ap_clients');
  v_work   text     := 'private.can_work(slug)';                     -- how Postgres prints
  v_owner_ text     := '(selectprivate.is_owner()asis_owner)';       -- the policies' tests
  v_may    boolean;
  v_owner  text;
  v_rls    boolean;
  v_pol    text;
  v_acl    text;
  v_auth   text;
  v_trg    text;
begin
  if v_t is null then
    raise exception 'ROLLBACK NOT RUN: public.ap_clients does not exist — wrong project? Nothing was changed.';
  end if;
  select pg_get_userbyid(relowner), pg_has_role(current_user, relowner, 'MEMBER'), relrowsecurity
    into v_owner, v_may, v_rls
    from pg_class where oid = v_t;
  select string_agg(policyname || ' ' || permissive || ' ' || roles::text || ' ' || cmd || ' '
                    || lower(regexp_replace(coalesce(qual, 'null'), '\s+', '', 'g')) || ' '
                    || lower(regexp_replace(coalesce(with_check, 'null'), '\s+', '', 'g')), '; '
                    order by policyname collate "C")
    into v_pol
    from pg_policies where schemaname = 'public' and tablename = 'ap_clients';
  -- anon or PUBLIC on the table or a column, and authenticated on a column: B5.6 leaves none.
  select string_agg(case when x.grantee = 0 then 'PUBLIC' else pg_get_userbyid(x.grantee) end
                    || ' ' || x.privilege_type || ' (' || x.lvl || ')', ', ')
    into v_acl
    from (select 'table' as lvl, a.grantee, a.privilege_type
            from pg_class c cross join lateral aclexplode(c.relacl) a where c.oid = v_t
          union all
          select 'column ' || att.attname, a.grantee, a.privilege_type
            from pg_attribute att cross join lateral aclexplode(att.attacl) a
           where att.attrelid = v_t and att.attnum > 0 and not att.attisdropped) x
   where x.grantee in (to_regrole('anon')::oid, 0::oid)
      or (x.lvl <> 'table' and x.grantee = to_regrole('authenticated')::oid);
  -- authenticated on the table: B5.6 leaves exactly DELETE, INSERT, SELECT, UPDATE, from the owner.
  select string_agg(a.privilege_type || case when a.is_grantable then ' WITH GRANT OPTION' else '' end
                    || case when a.grantor <> c.relowner then ' by ' || pg_get_userbyid(a.grantor) else '' end,
                    ',' order by a.privilege_type collate "C")
    into v_auth
    from pg_class c cross join lateral aclexplode(c.relacl) a
   where c.oid = v_t and a.grantee = to_regrole('authenticated')::oid;
  select string_agg(replace(pg_get_triggerdef(oid), 'public.', '') || ' [' || tgenabled::text || ']', '; '
                    order by tgname collate "C")
    into v_trg
    from pg_trigger where tgrelid = v_t and not tgisinternal;

  if v_pol like '%public_all%' then
    raise exception 'ROLLBACK NOT RUN: ap_clients has its "public_all" policy, so B5.6 is not applied (or was already rolled back). Nothing was changed.';
  end if;
  if v_pol is distinct from
       'ap_clients_owner_delete PERMISSIVE {authenticated} DELETE ' || v_owner_ || ' null; '
    || 'ap_clients_owner_insert PERMISSIVE {authenticated} INSERT null ' || v_owner_ || '; '
    || 'ap_clients_venue_read PERMISSIVE {authenticated} SELECT ' || v_work || ' null; '
    || 'ap_clients_venue_update PERMISSIVE {authenticated} UPDATE ' || v_work || ' ' || v_work then
    raise exception 'ROLLBACK NOT RUN: the policies on ap_clients are not the four B5.6 left. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_pol, 'none');
  end if;
  if v_trg is distinct from
       'CREATE TRIGGER ap_clients_keep_slug BEFORE UPDATE ON ap_clients FOR EACH ROW EXECUTE FUNCTION private.ap_clients_keep_slug() [O]' then
    raise exception 'ROLLBACK NOT RUN: the triggers on ap_clients are not the one B5.6 left. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_trg, 'none');
  end if;
  if v_acl is not null then
    raise exception 'ROLLBACK NOT RUN: ap_clients has grants B5.6 did not leave: %. Nothing was changed. Send this message to Claude.', v_acl;
  end if;
  if v_auth is distinct from 'DELETE,INSERT,SELECT,UPDATE' then
    raise exception 'ROLLBACK NOT RUN: authenticated holds % on ap_clients; B5.6 left exactly DELETE,INSERT,SELECT,UPDATE. Nothing was changed. Send this message to Claude.', coalesce(v_auth, 'nothing');
  end if;
  if not v_rls then
    raise exception 'ROLLBACK NOT RUN: RLS is OFF on ap_clients, which B5.6 never does. Nothing was changed. Send this message to Claude.';
  end if;
  if not v_may then
    raise exception 'ROLLBACK NOT RUN: ap_clients belongs to %, and this editor runs as %, which may not change it. Nothing was changed. Send this message to Claude.', v_owner, current_user;
  end if;
end
$guard$;

drop trigger ap_clients_keep_slug on public.ap_clients;
drop function private.ap_clients_keep_slug();
drop policy ap_clients_venue_read on public.ap_clients;
drop policy ap_clients_owner_insert on public.ap_clients;
drop policy ap_clients_venue_update on public.ap_clients;
drop policy ap_clients_owner_delete on public.ap_clients;
create policy "public_all" on public.ap_clients
  as permissive for all to public using (true) with check (true);
grant select, insert, update, delete, truncate, references, trigger on table public.ap_clients to anon;
grant truncate, references, trigger on table public.ap_clients to authenticated;
do $maintain$
begin
  -- MAINTAIN exists from Postgres 17; written as text so an older server never has to read it.
  if current_setting('server_version_num')::int >= 170000 then
    execute 'grant maintain on table public.ap_clients to anon, authenticated';
  end if;
end
$maintain$;

-- Prove it is back to the state the lock's guard required, before committing.
do $check$
declare
  v_t     regclass := to_regclass('public.ap_clients');
  v_want  text := 'DELETE,INSERT,'
                  || case when current_setting('server_version_num')::int >= 170000 then 'MAINTAIN,' else '' end
                  || 'REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE';
  v_pol   text;
  v_anon  text;
  v_auth  text;
  v_by    text;
  v_owner text;
  v_more  integer;
  v_trg   integer;
begin
  select string_agg(policyname || ' ' || permissive || ' ' || roles::text || ' ' || cmd || ' '
                    || coalesce(qual, 'null') || ' ' || coalesce(with_check, 'null'), '; ')
    into v_pol
    from pg_policies where schemaname = 'public' and tablename = 'ap_clients';
  select pg_get_userbyid(relowner) into v_owner from pg_class where oid = v_t;
  select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
           filter (where a.grantee = to_regrole('anon')::oid),
         string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
           filter (where a.grantee = to_regrole('authenticated')::oid),
         string_agg(distinct pg_get_userbyid(a.grantor), ', ')
           filter (where a.grantee in (to_regrole('anon')::oid, to_regrole('authenticated')::oid)),
         count(*) filter (where a.grantee = 0::oid
                             or (a.is_grantable and a.grantee in (to_regrole('anon')::oid, to_regrole('authenticated')::oid)))
    into v_anon, v_auth, v_by, v_more
    from pg_class c cross join lateral aclexplode(c.relacl) a
   where c.oid = v_t;
  select count(*) into v_trg from pg_trigger where tgrelid = v_t and not tgisinternal;
  if v_pol is distinct from 'public_all PERMISSIVE {public} ALL true true'
     or v_anon is distinct from v_want or v_auth is distinct from v_want or v_by is distinct from v_owner
     or v_more > 0 or v_trg > 0 or to_regprocedure('private.ap_clients_keep_slug()') is not null then
    raise exception 'ROLLBACK NOT RUN: the result was not the pre-B5.6 state (policy: %; anon: %; authenticated: %; granted by %; triggers: %). Nothing was changed. Send this message to Claude.',
      coalesce(v_pol, 'none'), coalesce(v_anon, 'none'), coalesce(v_auth, 'none'), coalesce(v_by, 'nobody'), v_trg;
  end if;
end
$check$;

commit;

notify pgrst, 'reload schema';

-- Expected: result = B5.6 rolled back · policy = public_all PERMISSIVE {public} ALL true true ·
--           anon_privileges = authenticated_privileges = DELETE,INSERT,(MAINTAIN,)REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE ·
--           triggers = 0 · rows = what the table held (1 on 16 Dec 2026, plus any venue added since)
select 'B5.6 rolled back'                                                                   as result,
       (select string_agg(policyname || ' ' || permissive || ' ' || roles::text || ' ' || cmd || ' '
                          || coalesce(qual, 'null') || ' ' || coalesce(with_check, 'null'), '; ')
          from pg_policies where schemaname = 'public' and tablename = 'ap_clients')         as policy,
       (select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
          from pg_class c cross join lateral aclexplode(c.relacl) a
         where c.oid = 'public.ap_clients'::regclass and a.grantee = to_regrole('anon')::oid) as anon_privileges,
       (select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
          from pg_class c cross join lateral aclexplode(c.relacl) a
         where c.oid = 'public.ap_clients'::regclass and a.grantee = to_regrole('authenticated')::oid)
                                                                                            as authenticated_privileges,
       (select count(*) from pg_trigger
         where tgrelid = 'public.ap_clients'::regclass and not tgisinternal)               as triggers,
       (select count(*) from public.ap_clients)                                             as rows;
