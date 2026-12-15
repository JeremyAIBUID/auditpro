-- =====================================================================================
-- B5.5 — LOCK ap_audit_sessions (per venue: can_work; a period keeps its venue)
--                                                              sql/b5-5-lock-ap-audit-sessions.sql
-- Jeremyaibuild (repo: auditpro) · written 2026-12-16 · needs B1 applied, B4 live and desktop r106.
-- B5.1–B5.4 are live; this file does not depend on them.
-- Why: docs/auth-design.md §3 (ap_audit_sessions, as amended by Jeremy on 16 Dec 2026), §4 (B5.5),
--      §6 notes 1 and 7.
--
-- HOW TO RUN: Supabase dashboard → SQL Editor → New query → paste this WHOLE file → Run.
-- Supabase may warn that the query has destructive operations (it drops one policy): expected
-- for THIS file; confirm. It is one transaction: it either all lands or none of it does.
--   SUCCESS = one result row reading "B5.5 ap_audit_sessions locked".
--   FAILURE = a red error message starting "B5.5 NOT APPLIED". NOTHING was changed. Do not run
--             the rollback. Send the message to Claude.
-- Then run sql/b5-5-verify.sql. Undo (only if told to): sql/b5-5-rollback.sql.
-- =====================================================================================
--
-- WHAT THIS DOES (only to public.ap_audit_sessions, plus one new function in schema private)
--   1. Drops the allow-all policy "public_all" (FOR ALL TO public USING (true) WITH CHECK (true)).
--   2. REVOKE ALL from anon: SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER, and
--      MAINTAIN on Postgres 17+. The publishable key alone now gets "permission denied".
--   3. authenticated keeps only what the desktop uses: SELECT (the load and the backup), INSERT
--      and UPDATE (every period save is one insert-or-update: POST ?on_conflict=session_id with
--      Prefer: resolution=merge-duplicates). DELETE, TRUNCATE, REFERENCES, TRIGGER and MAINTAIN are
--      revoked. TRUNCATE is not governed by RLS (§6 note 1), so the revoke is what stops it.
--      No app deletes a period.
--   4. Adds THREE policies, all TO authenticated, each calling B1's helper private.can_work():
--        ap_audit_sessions_venue_read    FOR SELECT  USING      (private.can_work(client_slug))
--        ap_audit_sessions_venue_insert  FOR INSERT  WITH CHECK (client_slug is not null and private.can_work(client_slug))
--        ap_audit_sessions_venue_update  FOR UPDATE  USING      (private.can_work(client_slug))
--                                                    WITH CHECK (client_slug is not null and private.can_work(client_slug))
--      can_work says yes to the owner for every venue, and to an auditor for their own venue only.
--      A period save needs all three: INSERT is checked on the proposed row even when the save
--      ends up updating, UPDATE on the existing row and the result, and SELECT because the save
--      asks for its row back (measured, docs/auth-design.md §4 "B5.5").
--   5. Adds a trigger, ap_audit_sessions_keep_venue (BEFORE UPDATE, FOR EACH ROW), and its function
--      private.ap_audit_sessions_keep_venue() (SECURITY INVOKER, empty search_path). It refuses
--      any update that changes client_slug, so a period can never move to another venue. Row
--      security cannot do this: a policy sees either the old row or the new one, never both, and
--      column privileges would refuse every save (the insert-or-update sets every column it sends).
--      A trigger fires for EVERY update, the Table Editor and the SQL Editor included: a deliberate
--      move needs the trigger disabled by hand first (docs/auth-design.md §4 "B5.5").
--      Decided by Jeremy on 16 Dec 2026, with: no DELETE policy (DELETE revoked; a deleted venue's
--      leftover periods are cleaned up in the Table Editor), and every insert and update must leave
--      the period tagged (can_work(NULL) is true for the owner, so without "client_slug is not null"
--      the owner could save a period no venue would ever load).
--
-- WHY THIS IS SAFE (measured 16 Dec 2026, docs/auth-design.md §4 "B5.5")
--   - Only the desktop touches the table (the phone and the Worker never do), with exactly three
--     request shapes, derived from the real code of desktop r106, each carrying the signed-in
--     login's token: the load (GET ?order=updated_at.desc), the backup (GET ?order=id.asc, owner
--     only), and dbSaveSession's insert-or-update. All 17 places that save a period pass the venue
--     that owns it, so every save names the period's own venue.
--   - The only login is the owner's (B1: owner_logins 1), so nothing the desktop does changes.
--   - 3 rows (read 16 Dec 2026), all tagged 1 Up Sports Bar; none untagged, none naming a missing
--     venue. The rows are not touched.
--
-- WHAT THIS DOES NOT TOUCH (sql/b5-5-verify.sql checks each one)
--   - The rows, the columns, the primary key, UNIQUE (session_id) (every save depends on it),
--     RLS itself (stays on).
--   - service_role (the secret key, which bypasses RLS) and the table owner, except that the
--     trigger applies to them too.
--   - The counter behind ap_audit_sessions.id: a new period still draws its id from it.
--   - The helpers and the two auth tables (B1), ap_products (B5.1), ap_batches (B5.2),
--     ap_master_products (B5.3), ap_mobile_counts (B5.4), and ap_clients, still open until B5.6.
--     Storage is untouched.
--
-- THE GUARD refuses (changing nothing) unless:
--   - ap_audit_sessions is EXACTLY as B1 recorded it on 24 Nov 2026: RLS on; one policy,
--     "public_all", PERMISSIVE, {public}, ALL, true, true; anon and authenticated each hold exactly
--     the 7 privileges (plus MAINTAIN on Postgres 17+), granted by the owner, without grant option;
--     nothing granted to PUBLIC or on single columns; no trigger. That is what
--     sql/b5-5-rollback.sql restores.
--   - client_slug is there (text), and session_id carries UNIQUE (session_id).
--   - private.ap_audit_sessions_keep_venue() does not exist yet.
--   - private.can_work(text) exists, is SECURITY DEFINER, and authenticated may run it (B1).
--   - at least one login is marked owner in ap_profiles, so the lock cannot shut everyone out.
-- =====================================================================================

begin;

-- ── 0. Guard: refuse to run twice, or against a state the rollback could not restore ─────────
do $guard$
declare
  v_t          regclass := to_regclass('public.ap_audit_sessions');
  v_fn         regprocedure := to_regprocedure('private.can_work(text)');
  v_pg17       boolean  := current_setting('server_version_num')::int >= 170000;
  v_want       text;
  v_owner      text;
  v_may        boolean;
  v_rls        boolean;
  v_pol        text;
  v_anon       text;
  v_auth       text;
  v_public     integer;
  v_grantors   text;
  v_grantable  boolean;
  v_cols       integer;
  v_owners     integer;
  v_trg        text;
  v_slug_type  text;
  v_unique     text;
begin
  if v_t is null then
    raise exception 'B5.5 NOT APPLIED: public.ap_audit_sessions does not exist — wrong project? Nothing was changed.';
  end if;

  if exists (select 1 from pg_policies
              where schemaname = 'public' and tablename = 'ap_audit_sessions'
                and policyname in ('ap_audit_sessions_venue_read', 'ap_audit_sessions_venue_insert',
                                   'ap_audit_sessions_venue_update'))
     or to_regprocedure('private.ap_audit_sessions_keep_venue()') is not null then
    raise exception 'B5.5 NOT APPLIED: ap_audit_sessions already has a B5.5 policy, or private.ap_audit_sessions_keep_venue() exists, so B5.5 has probably been run already. Nothing was changed. Run sql/b5-5-verify.sql to check.';
  end if;

  select pg_get_userbyid(c.relowner), pg_has_role(current_user, c.relowner, 'MEMBER'), c.relrowsecurity
    into v_owner, v_may, v_rls
    from pg_class c where c.oid = v_t;

  select string_agg(policyname || ' ' || permissive || ' ' || roles::text || ' ' || cmd || ' '
                    || coalesce(qual, 'null') || ' ' || coalesce(with_check, 'null'), '; '
                    order by policyname collate "C")
    into v_pol
    from pg_policies where schemaname = 'public' and tablename = 'ap_audit_sessions';

  -- The table's own access list, read directly: information_schema does not show MAINTAIN.
  select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
           filter (where a.grantee = to_regrole('anon')::oid),
         string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
           filter (where a.grantee = to_regrole('authenticated')::oid),
         count(*) filter (where a.grantee = 0::oid),
         string_agg(distinct pg_get_userbyid(a.grantor), ', ')
           filter (where a.grantee in (to_regrole('anon')::oid, to_regrole('authenticated')::oid)),
         coalesce(bool_or(a.is_grantable)
           filter (where a.grantee in (to_regrole('anon')::oid, to_regrole('authenticated')::oid, 0::oid)), false)
    into v_anon, v_auth, v_public, v_grantors, v_grantable
    from pg_class c cross join lateral aclexplode(c.relacl) a
   where c.oid = v_t;

  select count(*) into v_cols
    from pg_attribute att cross join lateral aclexplode(att.attacl) a
   where att.attrelid = v_t and att.attnum > 0 and not att.attisdropped
     and a.grantee in (to_regrole('anon')::oid, to_regrole('authenticated')::oid, 0::oid);

  if not v_may then
    raise exception 'B5.5 NOT APPLIED: ap_audit_sessions belongs to %, and this editor runs as %, which may not change it. Nothing was changed. Send this message to Claude.', v_owner, current_user;
  end if;
  if not v_rls then
    raise exception 'B5.5 NOT APPLIED: RLS is OFF on ap_audit_sessions; B1 recorded it ON. Nothing was changed. Send this message to Claude.';
  end if;
  if v_pol is distinct from 'public_all PERMISSIVE {public} ALL true true' then
    raise exception 'B5.5 NOT APPLIED: the policies on ap_audit_sessions are not the one allow-all policy B1 recorded. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_pol, 'none');
  end if;

  v_want := 'DELETE,INSERT,' || case when v_pg17 then 'MAINTAIN,' else '' end
            || 'REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE';
  if v_anon is distinct from v_want or v_auth is distinct from v_want then
    raise exception 'B5.5 NOT APPLIED: expected anon and authenticated to hold % on ap_audit_sessions. Found anon: %; authenticated: %. Nothing was changed. Send this message to Claude.',
      v_want, coalesce(v_anon, 'none'), coalesce(v_auth, 'none');
  end if;
  if v_grantors is distinct from v_owner then
    raise exception 'B5.5 NOT APPLIED: the anon / authenticated privileges on ap_audit_sessions were granted by %, not by the owner %. Nothing was changed. Send this message to Claude.', v_grantors, v_owner;
  end if;
  if v_grantable then
    raise exception 'B5.5 NOT APPLIED: anon, authenticated or PUBLIC holds a privilege on ap_audit_sessions WITH GRANT OPTION. Nothing was changed. Send this message to Claude.';
  end if;
  if v_public > 0 then
    raise exception 'B5.5 NOT APPLIED: PUBLIC holds % privilege(s) on ap_audit_sessions; B1 recorded none. Nothing was changed. Send this message to Claude.', v_public;
  end if;
  if v_cols > 0 then
    raise exception 'B5.5 NOT APPLIED: anon, authenticated or PUBLIC holds % column-level privilege(s) on ap_audit_sessions; B1 recorded none. Nothing was changed. Send this message to Claude.', v_cols;
  end if;

  -- No trigger yet: the rollback removes only B5.5's own, so any other would make it inexact.
  select string_agg(tgname, ', ' order by tgname collate "C") into v_trg
    from pg_trigger where tgrelid = v_t and not tgisinternal;
  if v_trg is not null then
    raise exception 'B5.5 NOT APPLIED: ap_audit_sessions has a trigger B5.5 did not expect: %. Nothing was changed. Send this message to Claude.', v_trg;
  end if;

  -- The columns the policies, the trigger and every save depend on.
  select format_type(att.atttypid, att.atttypmod) into v_slug_type
    from pg_attribute att where att.attrelid = v_t and att.attname = 'client_slug' and not att.attisdropped;
  select pg_get_constraintdef(co.oid) into v_unique
    from pg_constraint co where co.conrelid = v_t and co.conname = 'ap_audit_sessions_session_id_key';
  if v_slug_type is distinct from 'text' or v_unique is distinct from 'UNIQUE (session_id)' then
    raise exception 'B5.5 NOT APPLIED: ap_audit_sessions.client_slug or UNIQUE (session_id) is not as B1 recorded it (column: %; key: %). Nothing was changed. Send this message to Claude.',
      coalesce(v_slug_type, 'missing'), coalesce(v_unique, 'missing');
  end if;

  -- The helper the new policies call (B1), and that a signed-in login may actually call it.
  if v_fn is null or not (select p.prosecdef and p.prorettype = 'boolean'::regtype from pg_proc p where p.oid = v_fn) then
    raise exception 'B5.5 NOT APPLIED: private.can_work(text) is missing, or is not the SECURITY DEFINER boolean function B1 created. Nothing was changed. Send this message to Claude.';
  end if;
  if not (has_schema_privilege('authenticated', 'private', 'USAGE')
          and has_function_privilege('authenticated', v_fn, 'EXECUTE')) then
    raise exception 'B5.5 NOT APPLIED: authenticated may not run private.can_work(text), so the new policies would refuse every login, the owner included. Nothing was changed. Send this message to Claude.';
  end if;
  select count(*) into v_owners from public.ap_profiles where is_owner;
  if v_owners < 1 then
    raise exception 'B5.5 NOT APPLIED: no login is marked owner in ap_profiles, so nobody could load or save an audit period after the lock. Nothing was changed. Send this message to Claude.';
  end if;
end
$guard$;

-- ── 1. The lock ───────────────────────────────────────────────────────────────────────────────
drop policy "public_all" on public.ap_audit_sessions;
revoke all on table public.ap_audit_sessions from anon;
revoke delete, truncate, references, trigger on table public.ap_audit_sessions from authenticated;
do $maintain$
begin
  -- MAINTAIN exists from Postgres 17; written as text so an older server never has to read it.
  if current_setting('server_version_num')::int >= 170000 then
    execute 'revoke maintain on table public.ap_audit_sessions from authenticated';
  end if;
end
$maintain$;

create policy ap_audit_sessions_venue_read on public.ap_audit_sessions
  as permissive for select to authenticated
  using (private.can_work(client_slug));
create policy ap_audit_sessions_venue_insert on public.ap_audit_sessions
  as permissive for insert to authenticated
  with check (client_slug is not null and private.can_work(client_slug));
create policy ap_audit_sessions_venue_update on public.ap_audit_sessions
  as permissive for update to authenticated
  using (private.can_work(client_slug))
  with check (client_slug is not null and private.can_work(client_slug));
comment on policy ap_audit_sessions_venue_read on public.ap_audit_sessions is
  'B5.5 — docs/auth-design.md §3: an audit period is read by the owner, or by an auditor of its venue (the load, the backup).';
comment on policy ap_audit_sessions_venue_insert on public.ap_audit_sessions is
  'B5.5 — docs/auth-design.md §3: an audit period is saved by the owner, or by an auditor of its venue, and must name its venue.';
comment on policy ap_audit_sessions_venue_update on public.ap_audit_sessions is
  'B5.5 — docs/auth-design.md §3: a re-save updates a period of a venue the login works at, and the row must stay tagged (decided 16 Dec 2026).';

-- The keep-venue trigger. SECURITY INVOKER: it reads nothing, only compares the old and new row.
create function private.ap_audit_sessions_keep_venue()
  returns trigger
  language plpgsql
  set search_path = ''
as $fn$
begin
  if new.client_slug is distinct from old.client_slug then
    raise exception 'B5.5: an audit period cannot move to another venue (client_slug is fixed once saved)'
      using errcode = '42501',
            hint = 'A deliberate move needs this trigger disabled by hand first: docs/auth-design.md section 4, B5.5.';
  end if;
  return new;
end
$fn$;
-- Nobody calls a trigger function; the trigger runs it without asking. Take back what Postgres and
-- Supabase's defaults hand out.
revoke all on function private.ap_audit_sessions_keep_venue() from public, anon, authenticated, service_role;
comment on function private.ap_audit_sessions_keep_venue() is
  'B5.5 — refuses any update that changes ap_audit_sessions.client_slug: a period keeps its venue (decided by Jeremy, 16 Dec 2026).';
create trigger ap_audit_sessions_keep_venue
  before update on public.ap_audit_sessions
  for each row execute function private.ap_audit_sessions_keep_venue();
comment on trigger ap_audit_sessions_keep_venue on public.ap_audit_sessions is
  'B5.5 — a period cannot move to another venue. Applies in the Table Editor and the SQL Editor too: disable it by hand for a deliberate move.';

-- ── 2. Prove it before committing: any doubt rolls the whole file back ────────────────────────
do $check$
declare
  v_t      regclass := to_regclass('public.ap_audit_sessions');
  v_f      regprocedure := to_regprocedure('private.ap_audit_sessions_keep_venue()');
  v_work   text     := 'private.can_work(client_slug)';                                   -- how Postgres prints
  v_tagged text     := '((client_slugisnotnull)andprivate.can_work(client_slug))';       -- the policies' tests
  v_owner  text;
  v_pol    text;
  v_left   text;
  v_auth   text;
  v_trg    text;
  v_role   text;
  v_priv   text;
  v_yes    boolean;
begin
  select pg_get_userbyid(relowner) into v_owner from pg_class where oid = v_t;

  if not (select relrowsecurity from pg_class where oid = v_t) then
    raise exception 'B5.5 NOT APPLIED: RLS is not on for ap_audit_sessions. Nothing was changed. Send this message to Claude.';
  end if;

  -- Exactly the three B5.5 policies. Spaces and case are ignored, so the check does not depend on
  -- how this server lays out the expressions.
  select string_agg(policyname || ' ' || permissive || ' ' || roles::text || ' ' || cmd || ' '
                    || lower(regexp_replace(coalesce(qual, 'null'), '\s+', '', 'g')) || ' '
                    || lower(regexp_replace(coalesce(with_check, 'null'), '\s+', '', 'g')), '; '
                    order by policyname collate "C")
    into v_pol
    from pg_policies where schemaname = 'public' and tablename = 'ap_audit_sessions';
  if v_pol is distinct from
       'ap_audit_sessions_venue_insert PERMISSIVE {authenticated} INSERT null ' || v_tagged || '; '
    || 'ap_audit_sessions_venue_read PERMISSIVE {authenticated} SELECT ' || v_work || ' null; '
    || 'ap_audit_sessions_venue_update PERMISSIVE {authenticated} UPDATE ' || v_work || ' ' || v_tagged then
    raise exception 'B5.5 NOT APPLIED: the policies on ap_audit_sessions are not the three B5.5 policies. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_pol, 'none');
  end if;

  -- Nothing left for anon or PUBLIC, on the table or a column; nothing on a column for authenticated.
  select string_agg(case when x.grantee = 0 then 'PUBLIC' else pg_get_userbyid(x.grantee) end
                    || ' ' || x.privilege_type || ' (' || x.lvl || ')', ', ')
    into v_left
    from (select 'table' as lvl, a.grantee, a.privilege_type
            from pg_class c cross join lateral aclexplode(c.relacl) a where c.oid = v_t
          union all
          select 'column ' || att.attname, a.grantee, a.privilege_type
            from pg_attribute att cross join lateral aclexplode(att.attacl) a
           where att.attrelid = v_t and att.attnum > 0 and not att.attisdropped) x
   where x.grantee in (to_regrole('anon')::oid, 0::oid)
      or (x.lvl <> 'table' and x.grantee = to_regrole('authenticated')::oid);
  if v_left is not null then
    raise exception 'B5.5 NOT APPLIED: still granted on ap_audit_sessions: %. Nothing was changed. Send this message to Claude.', v_left;
  end if;

  -- authenticated: exactly INSERT, SELECT, UPDATE, granted by the owner, without grant option.
  select string_agg(a.privilege_type || case when a.is_grantable then ' WITH GRANT OPTION' else '' end
                    || case when pg_get_userbyid(a.grantor) <> v_owner then ' by ' || pg_get_userbyid(a.grantor) else '' end,
                    ',' order by a.privilege_type collate "C")
    into v_auth
    from (select (aclexplode(relacl)).* from pg_class where oid = v_t) a
   where a.grantee = to_regrole('authenticated')::oid;
  if v_auth is distinct from 'INSERT,SELECT,UPDATE' then
    raise exception 'B5.5 NOT APPLIED: authenticated should hold exactly INSERT,SELECT,UPDATE on ap_audit_sessions (granted by the owner). Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_auth, 'none');
  end if;

  -- And what each role can actually do, including through any role it is a member of.
  foreach v_role in array array['anon', 'authenticated'] loop
    foreach v_priv in array array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER'] loop
      v_yes := has_table_privilege(v_role, v_t, v_priv)
               or (v_priv in ('SELECT', 'INSERT', 'UPDATE', 'REFERENCES') and has_any_column_privilege(v_role, v_t, v_priv));
      if v_yes is distinct from (v_role = 'authenticated' and v_priv in ('SELECT', 'INSERT', 'UPDATE')) then
        raise exception 'B5.5 NOT APPLIED: % % % on ap_audit_sessions, which B5.5 does not intend. Nothing was changed. Send this message to Claude.',
          v_role, case when v_yes then 'can still' else 'cannot' end, v_priv;
      end if;
    end loop;
    if current_setting('server_version_num')::int >= 170000 and has_table_privilege(v_role, v_t, 'MAINTAIN') then
      raise exception 'B5.5 NOT APPLIED: % still holds MAINTAIN on ap_audit_sessions. Nothing was changed. Send this message to Claude.', v_role;
    end if;
  end loop;

  -- The keep-venue trigger: the only trigger on the table, enabled, BEFORE UPDATE FOR EACH ROW, and
  -- its function SECURITY INVOKER with an empty search_path, refusing a client_slug change, callable
  -- by nobody directly.
  select string_agg(replace(pg_get_triggerdef(oid), 'public.', '') || ' [' || tgenabled::text || ']', '; '
                    order by tgname collate "C")
    into v_trg
    from pg_trigger where tgrelid = v_t and not tgisinternal;
  if v_trg is distinct from
       'CREATE TRIGGER ap_audit_sessions_keep_venue BEFORE UPDATE ON ap_audit_sessions FOR EACH ROW EXECUTE FUNCTION private.ap_audit_sessions_keep_venue() [O]' then
    raise exception 'B5.5 NOT APPLIED: the triggers on ap_audit_sessions are not the one B5.5 adds. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_trg, 'none');
  end if;
  if v_f is null or not (select not p.prosecdef and p.prorettype = 'trigger'::regtype
                                and p.proconfig @> array['search_path=""']
                                and lower(regexp_replace(p.prosrc, '\s+', '', 'g')) like '%ifnew.client_slugisdistinctfromold.client_slugthen%raiseexception%'
                           from pg_proc p where p.oid = v_f)
     or has_function_privilege('anon', v_f, 'EXECUTE') or has_function_privilege('authenticated', v_f, 'EXECUTE') then
    raise exception 'B5.5 NOT APPLIED: private.ap_audit_sessions_keep_venue() is not as B5.5 creates it. Nothing was changed. Send this message to Claude.';
  end if;
end
$check$;

commit;

-- Harmless: the REST API checks privileges on every request anyway; this just refreshes its cache now.
notify pgrst, 'reload schema';

-- ── The one result row you should see ─────────────────────────────────────────────────────────
-- Expected: result = B5.5 ap_audit_sessions locked · rows = 3 (or more, if a period was created
--           since 16 Dec 2026) · untagged = 0 · policies = ap_audit_sessions_venue_insert (INSERT);
--           ap_audit_sessions_venue_read (SELECT); ap_audit_sessions_venue_update (UPDATE) ·
--           trigger = ap_audit_sessions_keep_venue (BEFORE UPDATE) · rls = on · anon_privileges = none ·
--           authenticated_privileges = INSERT,SELECT,UPDATE · owner_logins = 1
select 'B5.5 ap_audit_sessions locked'                                                      as result,
       (select count(*) from public.ap_audit_sessions)                                      as rows,
       (select count(*) from public.ap_audit_sessions where client_slug is null)            as untagged,
       (select string_agg(policyname || ' (' || cmd || ')', '; ' order by policyname collate "C")
          from pg_policies where schemaname = 'public' and tablename = 'ap_audit_sessions') as policies,
       (select string_agg(tgname || ' (BEFORE UPDATE)', '; ' order by tgname collate "C")
          from pg_trigger where tgrelid = 'public.ap_audit_sessions'::regclass and not tgisinternal) as trigger,
       (select case when relrowsecurity then 'on' else 'OFF' end
          from pg_class where oid = 'public.ap_audit_sessions'::regclass)                  as rls,
       coalesce((select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
                   from pg_class c cross join lateral aclexplode(c.relacl) a
                  where c.oid = 'public.ap_audit_sessions'::regclass and a.grantee = to_regrole('anon')::oid), 'none')
                                                                                            as anon_privileges,
       coalesce((select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
                   from pg_class c cross join lateral aclexplode(c.relacl) a
                  where c.oid = 'public.ap_audit_sessions'::regclass and a.grantee = to_regrole('authenticated')::oid), 'none')
                                                                                            as authenticated_privileges,
       (select count(*) from public.ap_profiles where is_owner)                             as owner_logins;
