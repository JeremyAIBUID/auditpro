-- =====================================================================================
-- B5.6 — LOCK ap_clients (per venue: can_work reads and saves; owner adds and deletes; a slug is fixed)
--                                                                         sql/b5-6-lock-ap-clients.sql
-- Jeremyaibuild (repo: auditpro) · written 2026-12-16 · needs B1 applied, B4 live, desktop r106 and
-- phone r105. B5.1–B5.5 are live; this file does not depend on them. It is the LAST B5 step.
-- Why: docs/auth-design.md §3 (ap_clients), §4 (B5.6), §6 notes 1 and 7.
--
-- HOW TO RUN: Supabase dashboard → SQL Editor → New query → paste this WHOLE file → Run.
-- Supabase may warn that the query has destructive operations (it drops one policy): expected
-- for THIS file; confirm. It is one transaction: it either all lands or none of it does.
--   SUCCESS = one result row reading "B5.6 ap_clients locked".
--   FAILURE = a red error message starting "B5.6 NOT APPLIED". NOTHING was changed. Do not run
--             the rollback. Send the message to Claude.
-- Then run sql/b5-6-verify.sql. Undo (only if told to): sql/b5-6-rollback.sql.
-- =====================================================================================
--
-- WHAT THIS DOES (only to public.ap_clients, plus one new function in schema private)
--   1. Drops the allow-all policy "public_all" (FOR ALL TO public USING (true) WITH CHECK (true)).
--   2. REVOKE ALL from anon: SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER, and
--      MAINTAIN on Postgres 17+. The publishable key alone now gets "permission denied".
--   3. authenticated keeps only what the apps use: SELECT (the desktop load and backup; the phone's
--      venue list, connect, Site info and product push), INSERT (Add venue), UPDATE (every venue
--      save: PATCH ?slug=eq.<slug> with body {data}) and DELETE (Delete venue). TRUNCATE,
--      REFERENCES, TRIGGER and MAINTAIN are revoked. TRUNCATE is not governed by RLS (§6 note 1),
--      so the revoke is what stops it.
--   4. Adds FOUR policies, all TO authenticated, calling B1's helpers:
--        ap_clients_venue_read    FOR SELECT  USING      (private.can_work(slug))
--        ap_clients_owner_insert  FOR INSERT  WITH CHECK ((select private.is_owner()))
--        ap_clients_venue_update  FOR UPDATE  USING      (private.can_work(slug))
--                                             WITH CHECK (private.can_work(slug))
--        ap_clients_owner_delete  FOR DELETE  USING      ((select private.is_owner()))
--      can_work says yes to the owner for every venue, and to an auditor for their own venue only.
--      A client member and a login with no venue reach no row at all (decided by Jeremy, 16 Dec 2026:
--      a client's reads come later, through published reports). An auditor reads and edits the
--      whole venue record, data.info (the site access details) included: the phone's Site info
--      screen exists for whoever counts on site (decided 16 Dec 2026).
--   5. Adds a trigger, ap_clients_keep_slug (BEFORE UPDATE, FOR EACH ROW), and its function
--      private.ap_clients_keep_slug() (SECURITY INVOKER, empty search_path). It refuses any update
--      that changes slug. No app ever sends one (every save's body is {data} only), and a rename
--      would cascade to ap_memberships and ap_mobile_counts (ON UPDATE CASCADE) but orphan the
--      venue's audit periods (no foreign key) and its invoice PDFs in Storage. A trigger fires for
--      EVERY update, the Table Editor and the SQL Editor included: a deliberate rename needs the
--      trigger disabled by hand first (docs/auth-design.md §4 "B5.6"). Decided by Jeremy, 16 Dec 2026.
--
-- WHY THIS IS SAFE (measured 16 Dec 2026, docs/auth-design.md §4 "B5.6")
--   - Nine request shapes reach the table, derived from the real code of desktop r106 and phone
--     r105, each carrying the signed-in login's token. The Worker never touches it. No app upserts
--     it, and no write sends a slug except the INSERT that creates a venue.
--   - The only login is the owner's (B1: owner_logins 1), so nothing the apps do changes.
--   - 1 row (read 16 Dec 2026). The rows are not touched.
--
-- WHAT THIS DOES NOT TOUCH (sql/b5-6-verify.sql checks each one)
--   - The rows, the columns, the primary key, UNIQUE (slug), the two foreign keys that point at it
--     (ap_memberships: ON UPDATE CASCADE ON DELETE CASCADE; ap_mobile_counts: ON UPDATE CASCADE ON
--     DELETE SET NULL), RLS itself (stays on).
--   - service_role (the secret key, which bypasses RLS) and the table owner, except that the
--     trigger applies to them too.
--   - The counter behind ap_clients.id: a new venue still draws its id from it.
--   - The helpers and the two auth tables (B1), ap_products (B5.1), ap_batches (B5.2),
--     ap_master_products (B5.3), ap_mobile_counts (B5.4), ap_audit_sessions (B5.5). Storage.
--
-- THE GUARD refuses (changing nothing) unless:
--   - ap_clients is EXACTLY as B1 recorded it on 24 Nov 2026: RLS on; one policy, "public_all",
--     PERMISSIVE, {public}, ALL, true, true; anon and authenticated each hold exactly the 7
--     privileges (plus MAINTAIN on Postgres 17+), granted by the owner, without grant option;
--     nothing granted to PUBLIC or on single columns; no trigger of its own. That is what
--     sql/b5-6-rollback.sql restores.
--   - slug is there (text), and carries UNIQUE (slug) (ap_clients_slug_key).
--   - private.ap_clients_keep_slug() does not exist yet.
--   - private.can_work(text) and private.is_owner() exist, are SECURITY DEFINER, and authenticated
--     may run them (B1).
--   - at least one login is marked owner in ap_profiles, so the lock cannot shut everyone out.
-- =====================================================================================

begin;

-- ── 0. Guard: refuse to run twice, or against a state the rollback could not restore ─────────
do $guard$
declare
  v_t          regclass := to_regclass('public.ap_clients');
  v_work       regprocedure := to_regprocedure('private.can_work(text)');
  v_own        regprocedure := to_regprocedure('private.is_owner()');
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
    raise exception 'B5.6 NOT APPLIED: public.ap_clients does not exist — wrong project? Nothing was changed.';
  end if;

  if exists (select 1 from pg_policies
              where schemaname = 'public' and tablename = 'ap_clients'
                and policyname in ('ap_clients_venue_read', 'ap_clients_owner_insert',
                                   'ap_clients_venue_update', 'ap_clients_owner_delete'))
     or to_regprocedure('private.ap_clients_keep_slug()') is not null then
    raise exception 'B5.6 NOT APPLIED: ap_clients already has a B5.6 policy, or private.ap_clients_keep_slug() exists, so B5.6 has probably been run already. Nothing was changed. Run sql/b5-6-verify.sql to check.';
  end if;

  select pg_get_userbyid(c.relowner), pg_has_role(current_user, c.relowner, 'MEMBER'), c.relrowsecurity
    into v_owner, v_may, v_rls
    from pg_class c where c.oid = v_t;

  select string_agg(policyname || ' ' || permissive || ' ' || roles::text || ' ' || cmd || ' '
                    || coalesce(qual, 'null') || ' ' || coalesce(with_check, 'null'), '; '
                    order by policyname collate "C")
    into v_pol
    from pg_policies where schemaname = 'public' and tablename = 'ap_clients';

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
    raise exception 'B5.6 NOT APPLIED: ap_clients belongs to %, and this editor runs as %, which may not change it. Nothing was changed. Send this message to Claude.', v_owner, current_user;
  end if;
  if not v_rls then
    raise exception 'B5.6 NOT APPLIED: RLS is OFF on ap_clients; B1 recorded it ON. Nothing was changed. Send this message to Claude.';
  end if;
  if v_pol is distinct from 'public_all PERMISSIVE {public} ALL true true' then
    raise exception 'B5.6 NOT APPLIED: the policies on ap_clients are not the one allow-all policy B1 recorded. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_pol, 'none');
  end if;

  v_want := 'DELETE,INSERT,' || case when v_pg17 then 'MAINTAIN,' else '' end
            || 'REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE';
  if v_anon is distinct from v_want or v_auth is distinct from v_want then
    raise exception 'B5.6 NOT APPLIED: expected anon and authenticated to hold % on ap_clients. Found anon: %; authenticated: %. Nothing was changed. Send this message to Claude.',
      v_want, coalesce(v_anon, 'none'), coalesce(v_auth, 'none');
  end if;
  if v_grantors is distinct from v_owner then
    raise exception 'B5.6 NOT APPLIED: the anon / authenticated privileges on ap_clients were granted by %, not by the owner %. Nothing was changed. Send this message to Claude.', v_grantors, v_owner;
  end if;
  if v_grantable then
    raise exception 'B5.6 NOT APPLIED: anon, authenticated or PUBLIC holds a privilege on ap_clients WITH GRANT OPTION. Nothing was changed. Send this message to Claude.';
  end if;
  if v_public > 0 then
    raise exception 'B5.6 NOT APPLIED: PUBLIC holds % privilege(s) on ap_clients; B1 recorded none. Nothing was changed. Send this message to Claude.', v_public;
  end if;
  if v_cols > 0 then
    raise exception 'B5.6 NOT APPLIED: anon, authenticated or PUBLIC holds % column-level privilege(s) on ap_clients; B1 recorded none. Nothing was changed. Send this message to Claude.', v_cols;
  end if;

  -- No trigger of its own yet (the foreign keys' internal triggers do not count): the rollback
  -- removes only B5.6's own, so any other would make it inexact.
  select string_agg(tgname, ', ' order by tgname collate "C") into v_trg
    from pg_trigger where tgrelid = v_t and not tgisinternal;
  if v_trg is not null then
    raise exception 'B5.6 NOT APPLIED: ap_clients has a trigger B5.6 did not expect: %. Nothing was changed. Send this message to Claude.', v_trg;
  end if;

  -- The column the policies, the trigger and every save depend on.
  select format_type(att.atttypid, att.atttypmod) into v_slug_type
    from pg_attribute att where att.attrelid = v_t and att.attname = 'slug' and not att.attisdropped;
  select pg_get_constraintdef(co.oid) into v_unique
    from pg_constraint co where co.conrelid = v_t and co.conname = 'ap_clients_slug_key';
  if v_slug_type is distinct from 'text' or v_unique is distinct from 'UNIQUE (slug)' then
    raise exception 'B5.6 NOT APPLIED: ap_clients.slug or UNIQUE (slug) is not as B1 recorded it (column: %; key: %). Nothing was changed. Send this message to Claude.',
      coalesce(v_slug_type, 'missing'), coalesce(v_unique, 'missing');
  end if;

  -- The helpers the new policies call (B1), and that a signed-in login may actually call them.
  if v_work is null or v_own is null
     or not (select bool_and(p.prosecdef and p.prorettype = 'boolean'::regtype) from pg_proc p where p.oid in (v_work, v_own)) then
    raise exception 'B5.6 NOT APPLIED: private.can_work(text) or private.is_owner() is missing, or is not the SECURITY DEFINER boolean function B1 created. Nothing was changed. Send this message to Claude.';
  end if;
  if not (has_schema_privilege('authenticated', 'private', 'USAGE')
          and has_function_privilege('authenticated', v_work, 'EXECUTE')
          and has_function_privilege('authenticated', v_own, 'EXECUTE')) then
    raise exception 'B5.6 NOT APPLIED: authenticated may not run private.can_work(text) or private.is_owner(), so the new policies would refuse every login, the owner included. Nothing was changed. Send this message to Claude.';
  end if;
  select count(*) into v_owners from public.ap_profiles where is_owner;
  if v_owners < 1 then
    raise exception 'B5.6 NOT APPLIED: no login is marked owner in ap_profiles, so nobody could load a venue after the lock. Nothing was changed. Send this message to Claude.';
  end if;
end
$guard$;

-- ── 1. The lock ───────────────────────────────────────────────────────────────────────────────
drop policy "public_all" on public.ap_clients;
revoke all on table public.ap_clients from anon;
revoke truncate, references, trigger on table public.ap_clients from authenticated;
do $maintain$
begin
  -- MAINTAIN exists from Postgres 17; written as text so an older server never has to read it.
  if current_setting('server_version_num')::int >= 170000 then
    execute 'revoke maintain on table public.ap_clients from authenticated';
  end if;
end
$maintain$;

create policy ap_clients_venue_read on public.ap_clients
  as permissive for select to authenticated
  using (private.can_work(slug));
create policy ap_clients_owner_insert on public.ap_clients
  as permissive for insert to authenticated
  with check ((select private.is_owner()));
create policy ap_clients_venue_update on public.ap_clients
  as permissive for update to authenticated
  using (private.can_work(slug))
  with check (private.can_work(slug));
create policy ap_clients_owner_delete on public.ap_clients
  as permissive for delete to authenticated
  using ((select private.is_owner()));
comment on policy ap_clients_venue_read on public.ap_clients is
  'B5.6 — docs/auth-design.md §3: a venue is read by the owner, or by an auditor of that venue (the whole record, site info included). A client member reads nothing here (decided 16 Dec 2026).';
comment on policy ap_clients_owner_insert on public.ap_clients is
  'B5.6 — docs/auth-design.md §3: only the owner adds a venue (Add venue).';
comment on policy ap_clients_venue_update on public.ap_clients is
  'B5.6 — docs/auth-design.md §3: a venue is saved by the owner, or by an auditor of that venue.';
comment on policy ap_clients_owner_delete on public.ap_clients is
  'B5.6 — docs/auth-design.md §3: only the owner deletes a venue (Delete venue).';

-- The keep-slug trigger. SECURITY INVOKER: it reads nothing, only compares the old and new row.
create function private.ap_clients_keep_slug()
  returns trigger
  language plpgsql
  set search_path = ''
as $fn$
begin
  if new.slug is distinct from old.slug then
    raise exception 'B5.6: a venue''s slug cannot change once created'
      using errcode = '42501',
            hint = 'A deliberate rename needs this trigger disabled by hand first: docs/auth-design.md section 4, B5.6.';
  end if;
  return new;
end
$fn$;
-- Nobody calls a trigger function; the trigger runs it without asking. Take back what Postgres and
-- Supabase's defaults hand out.
revoke all on function private.ap_clients_keep_slug() from public, anon, authenticated, service_role;
comment on function private.ap_clients_keep_slug() is
  'B5.6 — refuses any update that changes a venue''s slug (decided by Jeremy, 16 Dec 2026).';
create trigger ap_clients_keep_slug
  before update on public.ap_clients
  for each row execute function private.ap_clients_keep_slug();
comment on trigger ap_clients_keep_slug on public.ap_clients is
  'B5.6 — a venue''s slug is fixed once created. Applies in the Table Editor and the SQL Editor too: disable it by hand for a deliberate rename.';

-- ── 2. Prove it before committing: any doubt rolls the whole file back ────────────────────────
do $check$
declare
  v_t      regclass := to_regclass('public.ap_clients');
  v_f      regprocedure := to_regprocedure('private.ap_clients_keep_slug()');
  v_work   text     := 'private.can_work(slug)';                     -- how Postgres prints
  v_owner_ text     := '(selectprivate.is_owner()asis_owner)';       -- the policies' tests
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
    raise exception 'B5.6 NOT APPLIED: RLS is not on for ap_clients. Nothing was changed. Send this message to Claude.';
  end if;

  -- Exactly the four B5.6 policies. Spaces and case are ignored, so the check does not depend on
  -- how this server lays out the expressions.
  select string_agg(policyname || ' ' || permissive || ' ' || roles::text || ' ' || cmd || ' '
                    || lower(regexp_replace(coalesce(qual, 'null'), '\s+', '', 'g')) || ' '
                    || lower(regexp_replace(coalesce(with_check, 'null'), '\s+', '', 'g')), '; '
                    order by policyname collate "C")
    into v_pol
    from pg_policies where schemaname = 'public' and tablename = 'ap_clients';
  if v_pol is distinct from
       'ap_clients_owner_delete PERMISSIVE {authenticated} DELETE ' || v_owner_ || ' null; '
    || 'ap_clients_owner_insert PERMISSIVE {authenticated} INSERT null ' || v_owner_ || '; '
    || 'ap_clients_venue_read PERMISSIVE {authenticated} SELECT ' || v_work || ' null; '
    || 'ap_clients_venue_update PERMISSIVE {authenticated} UPDATE ' || v_work || ' ' || v_work then
    raise exception 'B5.6 NOT APPLIED: the policies on ap_clients are not the four B5.6 policies. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_pol, 'none');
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
    raise exception 'B5.6 NOT APPLIED: still granted on ap_clients: %. Nothing was changed. Send this message to Claude.', v_left;
  end if;

  -- authenticated: exactly DELETE, INSERT, SELECT, UPDATE, granted by the owner, without grant option.
  select string_agg(a.privilege_type || case when a.is_grantable then ' WITH GRANT OPTION' else '' end
                    || case when pg_get_userbyid(a.grantor) <> v_owner then ' by ' || pg_get_userbyid(a.grantor) else '' end,
                    ',' order by a.privilege_type collate "C")
    into v_auth
    from (select (aclexplode(relacl)).* from pg_class where oid = v_t) a
   where a.grantee = to_regrole('authenticated')::oid;
  if v_auth is distinct from 'DELETE,INSERT,SELECT,UPDATE' then
    raise exception 'B5.6 NOT APPLIED: authenticated should hold exactly DELETE,INSERT,SELECT,UPDATE on ap_clients (granted by the owner). Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_auth, 'none');
  end if;

  -- And what each role can actually do, including through any role it is a member of.
  foreach v_role in array array['anon', 'authenticated'] loop
    foreach v_priv in array array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER'] loop
      v_yes := has_table_privilege(v_role, v_t, v_priv)
               or (v_priv in ('SELECT', 'INSERT', 'UPDATE', 'REFERENCES') and has_any_column_privilege(v_role, v_t, v_priv));
      if v_yes is distinct from (v_role = 'authenticated' and v_priv in ('SELECT', 'INSERT', 'UPDATE', 'DELETE')) then
        raise exception 'B5.6 NOT APPLIED: % % % on ap_clients, which B5.6 does not intend. Nothing was changed. Send this message to Claude.',
          v_role, case when v_yes then 'can still' else 'cannot' end, v_priv;
      end if;
    end loop;
    if current_setting('server_version_num')::int >= 170000 and has_table_privilege(v_role, v_t, 'MAINTAIN') then
      raise exception 'B5.6 NOT APPLIED: % still holds MAINTAIN on ap_clients. Nothing was changed. Send this message to Claude.', v_role;
    end if;
  end loop;

  -- The keep-slug trigger: the only trigger of its own on the table, enabled, BEFORE UPDATE FOR EACH
  -- ROW, and its function SECURITY INVOKER with an empty search_path, refusing a slug change,
  -- callable by nobody directly.
  select string_agg(replace(pg_get_triggerdef(oid), 'public.', '') || ' [' || tgenabled::text || ']', '; '
                    order by tgname collate "C")
    into v_trg
    from pg_trigger where tgrelid = v_t and not tgisinternal;
  if v_trg is distinct from
       'CREATE TRIGGER ap_clients_keep_slug BEFORE UPDATE ON ap_clients FOR EACH ROW EXECUTE FUNCTION private.ap_clients_keep_slug() [O]' then
    raise exception 'B5.6 NOT APPLIED: the triggers on ap_clients are not the one B5.6 adds. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_trg, 'none');
  end if;
  -- coalesce: with no search_path setting at all, proconfig is NULL, and a NULL here would let the
  -- function through (`if NULL` does not raise).
  if v_f is null or not coalesce((select not p.prosecdef and p.prorettype = 'trigger'::regtype
                                         and p.proconfig @> array['search_path=""']
                                         and lower(regexp_replace(p.prosrc, '\s+', '', 'g')) like '%ifnew.slugisdistinctfromold.slugthen%raiseexception%'
                                    from pg_proc p where p.oid = v_f), false)
     or has_function_privilege('anon', v_f, 'EXECUTE') or has_function_privilege('authenticated', v_f, 'EXECUTE') then
    raise exception 'B5.6 NOT APPLIED: private.ap_clients_keep_slug() is not as B5.6 creates it. Nothing was changed. Send this message to Claude.';
  end if;
end
$check$;

commit;

-- Harmless: the REST API checks privileges on every request anyway; this just refreshes its cache now.
notify pgrst, 'reload schema';

-- ── The one result row you should see ─────────────────────────────────────────────────────────
-- Expected: result = B5.6 ap_clients locked · rows = 1 (or more, if a venue was added since
--           16 Dec 2026) · policies = ap_clients_owner_delete (DELETE); ap_clients_owner_insert (INSERT);
--           ap_clients_venue_read (SELECT); ap_clients_venue_update (UPDATE) ·
--           trigger = ap_clients_keep_slug (BEFORE UPDATE) · rls = on · anon_privileges = none ·
--           authenticated_privileges = DELETE,INSERT,SELECT,UPDATE · owner_logins = 1
select 'B5.6 ap_clients locked'                                                             as result,
       (select count(*) from public.ap_clients)                                             as rows,
       (select string_agg(policyname || ' (' || cmd || ')', '; ' order by policyname collate "C")
          from pg_policies where schemaname = 'public' and tablename = 'ap_clients')         as policies,
       (select string_agg(tgname || ' (BEFORE UPDATE)', '; ' order by tgname collate "C")
          from pg_trigger where tgrelid = 'public.ap_clients'::regclass and not tgisinternal) as trigger,
       (select case when relrowsecurity then 'on' else 'OFF' end
          from pg_class where oid = 'public.ap_clients'::regclass)                          as rls,
       coalesce((select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
                   from pg_class c cross join lateral aclexplode(c.relacl) a
                  where c.oid = 'public.ap_clients'::regclass and a.grantee = to_regrole('anon')::oid), 'none')
                                                                                            as anon_privileges,
       coalesce((select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
                   from pg_class c cross join lateral aclexplode(c.relacl) a
                  where c.oid = 'public.ap_clients'::regclass and a.grantee = to_regrole('authenticated')::oid), 'none')
                                                                                            as authenticated_privileges,
       (select count(*) from public.ap_profiles where is_owner)                             as owner_logins;
