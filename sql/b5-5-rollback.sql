-- =====================================================================================
-- B5.5 — ROLLBACK                                                        sql/b5-5-rollback.sql
-- Undoes exactly sql/b5-5-lock-ap-audit-sessions.sql and nothing else: ap_audit_sessions goes back
-- to the state B1 recorded on 24 Nov 2026 (open to anyone with the publishable key, as before), and
-- the keep-venue trigger and its function are removed.
--
-- RUN THIS ONLY IF b5-5-lock-ap-audit-sessions.sql SUCCEEDED (you saw "B5.5 ap_audit_sessions
-- locked") AND THEN one of these happened:
--   - loading the desktop, or saving an audit period (finalise, roll over, reopen, re-close, an
--     amendment, an invoice, a stock adjustment, a sales import), stopped working and Claude traces
--     it to ap_audit_sessions;
--   - sql/b5-5-verify.sql shows a check with ok = false that Claude says cannot be fixed forward;
--   - Claude asks you to.
-- If b5-5-lock-ap-audit-sessions.sql showed an ERROR, it changed nothing — do NOT run this file.
-- No app change goes with B5.5, so there is no app to revert first. A period save refused while
-- the lock was on is NOT kept anywhere: redo that change after the rollback.
--
-- HOW TO RUN: SQL Editor → New query → paste this WHOLE file → Run. One transaction.
-- Supabase may warn about a destructive operation (it drops the three B5.5 policies, the trigger
-- and its function); confirm.
--   SUCCESS = one result row reading "B5.5 rolled back".
--   FAILURE = a red error starting "ROLLBACK NOT RUN". Nothing was changed. Send it to Claude.
--
-- WHAT IT PUTS BACK, exactly as the B5.5 guard required it to be before the lock:
--   - the policy "public_all": PERMISSIVE, FOR ALL, TO public, USING (true), WITH CHECK (true), in
--     place of the three B5.5 policies;
--   - for anon and for authenticated: SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER,
--     and MAINTAIN on Postgres 17+, granted by the owner, without grant option;
--   - no trigger on the table, and no private.ap_audit_sessions_keep_venue().
-- The rows are not touched: a period saved after the lock stays. RLS stayed on throughout.
--
-- SAFETY: it refuses unless ap_audit_sessions is exactly as B5.5 left it: the three B5.5 policies,
-- the one B5.5 trigger, nothing granted to anon or PUBLIC, and exactly SELECT, INSERT, UPDATE for
-- authenticated. A policy, trigger or grant changed later must be undone first, on purpose.
-- =====================================================================================

begin;

do $guard$
declare
  v_t      regclass := to_regclass('public.ap_audit_sessions');
  v_work   text     := 'private.can_work(client_slug)';                                   -- how Postgres prints
  v_tagged text     := '((client_slugisnotnull)andprivate.can_work(client_slug))';       -- the policies' tests
  v_may    boolean;
  v_owner  text;
  v_rls    boolean;
  v_pol    text;
  v_acl    text;
  v_auth   text;
  v_trg    text;
begin
  if v_t is null then
    raise exception 'ROLLBACK NOT RUN: public.ap_audit_sessions does not exist — wrong project? Nothing was changed.';
  end if;
  select pg_get_userbyid(relowner), pg_has_role(current_user, relowner, 'MEMBER'), relrowsecurity
    into v_owner, v_may, v_rls
    from pg_class where oid = v_t;
  select string_agg(policyname || ' ' || permissive || ' ' || roles::text || ' ' || cmd || ' '
                    || lower(regexp_replace(coalesce(qual, 'null'), '\s+', '', 'g')) || ' '
                    || lower(regexp_replace(coalesce(with_check, 'null'), '\s+', '', 'g')), '; '
                    order by policyname collate "C")
    into v_pol
    from pg_policies where schemaname = 'public' and tablename = 'ap_audit_sessions';
  -- anon or PUBLIC on the table or a column, and authenticated on a column: B5.5 leaves none.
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
  -- authenticated on the table: B5.5 leaves exactly INSERT, SELECT, UPDATE, from the owner.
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
    raise exception 'ROLLBACK NOT RUN: ap_audit_sessions has its "public_all" policy, so B5.5 is not applied (or was already rolled back). Nothing was changed.';
  end if;
  if v_pol is distinct from
       'ap_audit_sessions_venue_insert PERMISSIVE {authenticated} INSERT null ' || v_tagged || '; '
    || 'ap_audit_sessions_venue_read PERMISSIVE {authenticated} SELECT ' || v_work || ' null; '
    || 'ap_audit_sessions_venue_update PERMISSIVE {authenticated} UPDATE ' || v_work || ' ' || v_tagged then
    raise exception 'ROLLBACK NOT RUN: the policies on ap_audit_sessions are not the three B5.5 left. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_pol, 'none');
  end if;
  if v_trg is distinct from
       'CREATE TRIGGER ap_audit_sessions_keep_venue BEFORE UPDATE ON ap_audit_sessions FOR EACH ROW EXECUTE FUNCTION private.ap_audit_sessions_keep_venue() [O]' then
    raise exception 'ROLLBACK NOT RUN: the triggers on ap_audit_sessions are not the one B5.5 left. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_trg, 'none');
  end if;
  if v_acl is not null then
    raise exception 'ROLLBACK NOT RUN: ap_audit_sessions has grants B5.5 did not leave: %. Nothing was changed. Send this message to Claude.', v_acl;
  end if;
  if v_auth is distinct from 'INSERT,SELECT,UPDATE' then
    raise exception 'ROLLBACK NOT RUN: authenticated holds % on ap_audit_sessions; B5.5 left exactly INSERT,SELECT,UPDATE. Nothing was changed. Send this message to Claude.', coalesce(v_auth, 'nothing');
  end if;
  if not v_rls then
    raise exception 'ROLLBACK NOT RUN: RLS is OFF on ap_audit_sessions, which B5.5 never does. Nothing was changed. Send this message to Claude.';
  end if;
  if not v_may then
    raise exception 'ROLLBACK NOT RUN: ap_audit_sessions belongs to %, and this editor runs as %, which may not change it. Nothing was changed. Send this message to Claude.', v_owner, current_user;
  end if;
end
$guard$;

drop trigger ap_audit_sessions_keep_venue on public.ap_audit_sessions;
drop function private.ap_audit_sessions_keep_venue();
drop policy ap_audit_sessions_venue_read on public.ap_audit_sessions;
drop policy ap_audit_sessions_venue_insert on public.ap_audit_sessions;
drop policy ap_audit_sessions_venue_update on public.ap_audit_sessions;
create policy "public_all" on public.ap_audit_sessions
  as permissive for all to public using (true) with check (true);
grant select, insert, update, delete, truncate, references, trigger on table public.ap_audit_sessions to anon;
grant delete, truncate, references, trigger on table public.ap_audit_sessions to authenticated;
do $maintain$
begin
  -- MAINTAIN exists from Postgres 17; written as text so an older server never has to read it.
  if current_setting('server_version_num')::int >= 170000 then
    execute 'grant maintain on table public.ap_audit_sessions to anon, authenticated';
  end if;
end
$maintain$;

-- Prove it is back to the state the lock's guard required, before committing.
do $check$
declare
  v_t     regclass := to_regclass('public.ap_audit_sessions');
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
    from pg_policies where schemaname = 'public' and tablename = 'ap_audit_sessions';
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
     or v_more > 0 or v_trg > 0 or to_regprocedure('private.ap_audit_sessions_keep_venue()') is not null then
    raise exception 'ROLLBACK NOT RUN: the result was not the pre-B5.5 state (policy: %; anon: %; authenticated: %; granted by %; triggers: %). Nothing was changed. Send this message to Claude.',
      coalesce(v_pol, 'none'), coalesce(v_anon, 'none'), coalesce(v_auth, 'none'), coalesce(v_by, 'nobody'), v_trg;
  end if;
end
$check$;

commit;

notify pgrst, 'reload schema';

-- Expected: result = B5.5 rolled back · policy = public_all PERMISSIVE {public} ALL true true ·
--           anon_privileges = authenticated_privileges = DELETE,INSERT,(MAINTAIN,)REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE ·
--           triggers = 0 · rows = what the table held (3 on 16 Dec 2026, plus any period created since)
select 'B5.5 rolled back'                                                                   as result,
       (select string_agg(policyname || ' ' || permissive || ' ' || roles::text || ' ' || cmd || ' '
                          || coalesce(qual, 'null') || ' ' || coalesce(with_check, 'null'), '; ')
          from pg_policies where schemaname = 'public' and tablename = 'ap_audit_sessions')  as policy,
       (select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
          from pg_class c cross join lateral aclexplode(c.relacl) a
         where c.oid = 'public.ap_audit_sessions'::regclass and a.grantee = to_regrole('anon')::oid) as anon_privileges,
       (select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
          from pg_class c cross join lateral aclexplode(c.relacl) a
         where c.oid = 'public.ap_audit_sessions'::regclass and a.grantee = to_regrole('authenticated')::oid)
                                                                                            as authenticated_privileges,
       (select count(*) from pg_trigger
         where tgrelid = 'public.ap_audit_sessions'::regclass and not tgisinternal)        as triggers,
       (select count(*) from public.ap_audit_sessions)                                      as rows;
