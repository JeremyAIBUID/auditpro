-- =====================================================================================
-- B5.2 — LOCK ap_batches (owner only)                         sql/b5-2-lock-ap-batches.sql
-- Jeremyaibuild (repo: auditpro) · written 2026-12-15 · needs B1 and B5.1 applied, B4 live
-- Why: docs/auth-design.md §3 ("ap_batches: owner only"), §4 (B5.2), §6 notes 1 and 4.
--
-- HOW TO RUN: Supabase dashboard → SQL Editor → New query → paste this WHOLE file → Run.
-- Supabase may warn that the query has destructive operations (it drops one policy): expected
-- for THIS file; confirm. It is one transaction: it either all lands or none of it does.
--   SUCCESS = one result row reading "B5.2 ap_batches locked".
--   FAILURE = a red error message starting "B5.2 NOT APPLIED". NOTHING was changed. Do not run
--             the rollback. Send the message to Claude.
-- Then run sql/b5-2-verify.sql. Undo (only if told to): sql/b5-2-rollback.sql.
-- =====================================================================================
--
-- WHAT THIS DOES (only to public.ap_batches)
--   1. Drops the allow-all policy "public_all" (FOR ALL TO public USING (true) WITH CHECK (true)).
--   2. REVOKE ALL from anon: SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER, and
--      MAINTAIN on Postgres 17+. The publishable key alone now gets "permission denied".
--   3. authenticated keeps only what the desktop uses: SELECT (the load, the backup), INSERT and
--      UPDATE (Save batch sends one upsert of row 1). DELETE, TRUNCATE, REFERENCES, TRIGGER and
--      MAINTAIN are revoked. TRUNCATE is not governed by RLS (§6 note 1), so the revoke is what
--      stops it. Nothing in the app deletes a batch row: the list lives in row 1 and is saved whole.
--   4. Adds ONE policy, "ap_batches_owner_only": FOR ALL, TO authenticated, USING and WITH CHECK
--      (select private.is_owner()). §3 says owner only. A signed-in login that is not the owner sees
--      no row (an empty list, not an error) and cannot write one ("permission denied", HTTP 403,
--      which the desktop shows as a failed save; it does not sign anyone out).
--
-- WHY THIS IS SAFE (measured 15 Dec 2026, docs/auth-design.md §4 "B5.2")
--   - Only the desktop reads or writes ap_batches, always with the signed-in login's token
--     (dbLoadAll: GET ?id=eq.1; the backup: GET ?order=id.asc; dbSaveBatches: one upsert of
--     row 1). No phone build has ever used it, and the Worker does not touch it.
--   - The only login is the owner's (B1: owner_logins 1), so nothing the app does changes for it.
--   - The table is empty (read 15 Dec 2026: 0 rows). No calculation reads cocktail batches.
--
-- WHAT THIS DOES NOT TOUCH (sql/b5-2-verify.sql checks each one)
--   - The rows, the columns (id, data, updated_at), the primary key, RLS itself (stays on).
--   - service_role (the secret key, which bypasses RLS) and the table owner.
--   - The sequence behind ap_batches.id. The app always writes id 1, and the REST API cannot
--     reach a sequence.
--   - The helpers and the two auth tables (B1), ap_products (locked by B5.1), and the four tables
--     still open: ap_clients, ap_audit_sessions, ap_master_products, ap_mobile_counts
--     (B5.3–B5.6). Storage is untouched.
--
-- THE GUARD refuses (changing nothing) unless:
--   - ap_batches is EXACTLY as B1 recorded it on 24 Nov 2026: RLS on; one policy, "public_all",
--     PERMISSIVE, {public}, ALL, true, true; anon and authenticated each hold exactly the 7
--     privileges (plus MAINTAIN on Postgres 17+), granted by the owner, without grant option;
--     nothing granted to PUBLIC or on single columns. That is what sql/b5-2-rollback.sql restores.
--   - private.is_owner() exists, is SECURITY DEFINER, and authenticated may run it (B1).
--   - at least one login is marked owner in ap_profiles, so the lock cannot shut everyone out.
-- =====================================================================================

begin;

-- ── 0. Guard: refuse to run twice, or against a state the rollback could not restore ─────────
do $guard$
declare
  v_t          regclass := to_regclass('public.ap_batches');
  v_fn         regprocedure := to_regprocedure('private.is_owner()');
  v_pg17       boolean  := current_setting('server_version_num')::int >= 170000;
  v_want       text;
  v_owner      text;
  v_may        boolean;
  v_rls        boolean;
  v_npol       integer;
  v_pol        text;
  v_anon       text;
  v_auth       text;
  v_public     integer;
  v_grantors   text;
  v_grantable  boolean;
  v_cols       integer;
  v_owners     integer;
begin
  if v_t is null then
    raise exception 'B5.2 NOT APPLIED: public.ap_batches does not exist — wrong project? Nothing was changed.';
  end if;

  if exists (select 1 from pg_policies
              where schemaname = 'public' and tablename = 'ap_batches' and policyname = 'ap_batches_owner_only') then
    raise exception 'B5.2 NOT APPLIED: ap_batches already has the policy "ap_batches_owner_only", so B5.2 has probably been run already. Nothing was changed. Run sql/b5-2-verify.sql to check.';
  end if;

  select pg_get_userbyid(c.relowner), pg_has_role(current_user, c.relowner, 'MEMBER'), c.relrowsecurity
    into v_owner, v_may, v_rls
    from pg_class c where c.oid = v_t;

  select count(*),
         string_agg(policyname || ' ' || permissive || ' ' || roles::text || ' ' || cmd || ' '
                    || coalesce(qual, 'null') || ' ' || coalesce(with_check, 'null'), '; '
                    order by policyname collate "C")
    into v_npol, v_pol
    from pg_policies where schemaname = 'public' and tablename = 'ap_batches';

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
    raise exception 'B5.2 NOT APPLIED: ap_batches belongs to %, and this editor runs as %, which may not change it. Nothing was changed. Send this message to Claude.', v_owner, current_user;
  end if;
  if not v_rls then
    raise exception 'B5.2 NOT APPLIED: RLS is OFF on ap_batches; B1 recorded it ON. Nothing was changed. Send this message to Claude.';
  end if;
  if v_pol is distinct from 'public_all PERMISSIVE {public} ALL true true' then
    raise exception 'B5.2 NOT APPLIED: the policies on ap_batches are not the one allow-all policy B1 recorded. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_pol, 'none');
  end if;

  v_want := 'DELETE,INSERT,' || case when v_pg17 then 'MAINTAIN,' else '' end
            || 'REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE';
  if v_anon is distinct from v_want or v_auth is distinct from v_want then
    raise exception 'B5.2 NOT APPLIED: expected anon and authenticated to hold % on ap_batches. Found anon: %; authenticated: %. Nothing was changed. Send this message to Claude.',
      v_want, coalesce(v_anon, 'none'), coalesce(v_auth, 'none');
  end if;
  if v_grantors is distinct from v_owner then
    raise exception 'B5.2 NOT APPLIED: the anon / authenticated privileges on ap_batches were granted by %, not by the owner %. Nothing was changed. Send this message to Claude.', v_grantors, v_owner;
  end if;
  if v_grantable then
    raise exception 'B5.2 NOT APPLIED: anon, authenticated or PUBLIC holds a privilege on ap_batches WITH GRANT OPTION. Nothing was changed. Send this message to Claude.';
  end if;
  if v_public > 0 then
    raise exception 'B5.2 NOT APPLIED: PUBLIC holds % privilege(s) on ap_batches; B1 recorded none. Nothing was changed. Send this message to Claude.', v_public;
  end if;
  if v_cols > 0 then
    raise exception 'B5.2 NOT APPLIED: anon, authenticated or PUBLIC holds % column-level privilege(s) on ap_batches; B1 recorded none. Nothing was changed. Send this message to Claude.', v_cols;
  end if;

  -- The helper the new policy calls (B1), and that a signed-in login may actually call it.
  if v_fn is null or not (select p.prosecdef and p.prorettype = 'boolean'::regtype from pg_proc p where p.oid = v_fn) then
    raise exception 'B5.2 NOT APPLIED: private.is_owner() is missing, or is not the SECURITY DEFINER boolean function B1 created. Nothing was changed. Send this message to Claude.';
  end if;
  if not (has_schema_privilege('authenticated', 'private', 'USAGE')
          and has_function_privilege('authenticated', v_fn, 'EXECUTE')) then
    raise exception 'B5.2 NOT APPLIED: authenticated may not run private.is_owner(), so the new policy would refuse every login, the owner included. Nothing was changed. Send this message to Claude.';
  end if;
  select count(*) into v_owners from public.ap_profiles where is_owner;
  if v_owners < 1 then
    raise exception 'B5.2 NOT APPLIED: no login is marked owner in ap_profiles, so nobody could use cocktail batches after the lock. Nothing was changed. Send this message to Claude.';
  end if;
end
$guard$;

-- ── 1. The lock ───────────────────────────────────────────────────────────────────────────────
drop policy "public_all" on public.ap_batches;
revoke all on table public.ap_batches from anon;
revoke delete, truncate, references, trigger on table public.ap_batches from authenticated;
do $maintain$
begin
  -- MAINTAIN exists from Postgres 17; written as text so an older server never has to read it.
  if current_setting('server_version_num')::int >= 170000 then
    execute 'revoke maintain on table public.ap_batches from authenticated';
  end if;
end
$maintain$;

create policy ap_batches_owner_only on public.ap_batches
  as permissive for all to authenticated
  using ((select private.is_owner()))
  with check ((select private.is_owner()));
comment on policy ap_batches_owner_only on public.ap_batches is
  'B5.2 — docs/auth-design.md §3: ap_batches is owner only. authenticated holds SELECT, INSERT, UPDATE; anon nothing.';

-- ── 2. Prove it before committing: any doubt rolls the whole file back ────────────────────────
do $check$
declare
  v_t      regclass := to_regclass('public.ap_batches');
  v_isown  text     := '(selectprivate.is_owner()asis_owner)';   -- how Postgres prints the policy's test
  v_owner  text;
  v_pol    text;
  v_left   text;
  v_auth   text;
  v_role   text;
  v_priv   text;
  v_yes    boolean;
begin
  select pg_get_userbyid(relowner) into v_owner from pg_class where oid = v_t;

  if not (select relrowsecurity from pg_class where oid = v_t) then
    raise exception 'B5.2 NOT APPLIED: RLS is not on for ap_batches. Nothing was changed. Send this message to Claude.';
  end if;

  -- Exactly one policy, the owner-only one. Spaces and case are ignored, so the check does not
  -- depend on how this server prints "(select private.is_owner())".
  select string_agg(policyname || ' ' || permissive || ' ' || roles::text || ' ' || cmd || ' '
                    || lower(regexp_replace(coalesce(qual, 'null'), '\s+', '', 'g')) || ' '
                    || lower(regexp_replace(coalesce(with_check, 'null'), '\s+', '', 'g')), '; ')
    into v_pol
    from pg_policies where schemaname = 'public' and tablename = 'ap_batches';
  if v_pol is distinct from 'ap_batches_owner_only PERMISSIVE {authenticated} ALL ' || v_isown || ' ' || v_isown then
    raise exception 'B5.2 NOT APPLIED: the policies on ap_batches are not the one owner-only policy. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_pol, 'none');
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
    raise exception 'B5.2 NOT APPLIED: still granted on ap_batches: %. Nothing was changed. Send this message to Claude.', v_left;
  end if;

  -- authenticated: exactly INSERT, SELECT, UPDATE, granted by the owner, without grant option.
  select string_agg(a.privilege_type || case when a.is_grantable then ' WITH GRANT OPTION' else '' end
                    || case when pg_get_userbyid(a.grantor) <> v_owner then ' by ' || pg_get_userbyid(a.grantor) else '' end,
                    ',' order by a.privilege_type collate "C")
    into v_auth
    from (select (aclexplode(relacl)).* from pg_class where oid = v_t) a
   where a.grantee = to_regrole('authenticated')::oid;
  if v_auth is distinct from 'INSERT,SELECT,UPDATE' then
    raise exception 'B5.2 NOT APPLIED: authenticated should hold exactly INSERT,SELECT,UPDATE on ap_batches (granted by the owner). Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_auth, 'none');
  end if;

  -- And what each role can actually do, including through any role it is a member of.
  foreach v_role in array array['anon', 'authenticated'] loop
    foreach v_priv in array array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER'] loop
      v_yes := has_table_privilege(v_role, v_t, v_priv)
               or (v_priv in ('SELECT', 'INSERT', 'UPDATE', 'REFERENCES') and has_any_column_privilege(v_role, v_t, v_priv));
      if v_yes is distinct from (v_role = 'authenticated' and v_priv in ('SELECT', 'INSERT', 'UPDATE')) then
        raise exception 'B5.2 NOT APPLIED: % % % on ap_batches, which B5.2 does not intend. Nothing was changed. Send this message to Claude.',
          v_role, case when v_yes then 'can still' else 'cannot' end, v_priv;
      end if;
    end loop;
    if current_setting('server_version_num')::int >= 170000 and has_table_privilege(v_role, v_t, 'MAINTAIN') then
      raise exception 'B5.2 NOT APPLIED: % still holds MAINTAIN on ap_batches. Nothing was changed. Send this message to Claude.', v_role;
    end if;
  end loop;
end
$check$;

commit;

-- Harmless: the REST API checks privileges on every request anyway; this just refreshes its cache now.
notify pgrst, 'reload schema';

-- ── The one result row you should see ─────────────────────────────────────────────────────────
-- Expected: result = B5.2 ap_batches locked · rows = 0 · policy = ap_batches_owner_only (ALL, to
--           authenticated) · rls = on · anon_privileges = none ·
--           authenticated_privileges = INSERT,SELECT,UPDATE · owner_logins = 1
select 'B5.2 ap_batches locked'                                                             as result,
       (select count(*) from public.ap_batches)                                             as rows,
       (select string_agg(policyname || ' (' || cmd || ', to ' || array_to_string(roles, ',') || ')', '; ')
          from pg_policies where schemaname = 'public' and tablename = 'ap_batches')         as policy,
       (select case when relrowsecurity then 'on' else 'OFF' end
          from pg_class where oid = 'public.ap_batches'::regclass)                          as rls,
       coalesce((select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
                   from pg_class c cross join lateral aclexplode(c.relacl) a
                  where c.oid = 'public.ap_batches'::regclass and a.grantee = to_regrole('anon')::oid), 'none')
                                                                                            as anon_privileges,
       coalesce((select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
                   from pg_class c cross join lateral aclexplode(c.relacl) a
                  where c.oid = 'public.ap_batches'::regclass and a.grantee = to_regrole('authenticated')::oid), 'none')
                                                                                            as authenticated_privileges,
       (select count(*) from public.ap_profiles where is_owner)                             as owner_logins;
