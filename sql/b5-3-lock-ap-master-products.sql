-- =====================================================================================
-- B5.3 — LOCK ap_master_products (read: staff · write: owner)  sql/b5-3-lock-ap-master-products.sql
-- Jeremyaibuild (repo: auditpro) · written 2026-12-15 · needs B1 applied, B4 live, desktop r106
-- and phone r105 in use. B5.1 and B5.2 are live; this file does not depend on them.
-- Why: docs/auth-design.md §3 ("ap_master_products: SELECT is_staff(). Writes: is_owner()"),
--      §4 (B5.3), §6 notes 1, 3 and 4.
--
-- HOW TO RUN: Supabase dashboard → SQL Editor → New query → paste this WHOLE file → Run.
-- Supabase may warn that the query has destructive operations (it drops one policy): expected
-- for THIS file; confirm. It is one transaction: it either all lands or none of it does.
--   SUCCESS = one result row reading "B5.3 ap_master_products locked".
--   FAILURE = a red error message starting "B5.3 NOT APPLIED". NOTHING was changed. Do not run
--             the rollback. Send the message to Claude.
-- Then run sql/b5-3-verify.sql. Undo (only if told to): sql/b5-3-rollback.sql.
-- =====================================================================================
--
-- WHAT THIS DOES (only to public.ap_master_products)
--   1. Drops the allow-all policy "public_all" (FOR ALL TO public USING (true) WITH CHECK (true)).
--   2. REVOKE ALL from anon: SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER, and
--      MAINTAIN on Postgres 17+. The publishable key alone now gets "permission denied".
--   3. authenticated keeps only what the apps use: SELECT (the desktop's load and backup, the
--      phone's density read), INSERT and UPDATE (every master save is one upsert on slug).
--      DELETE, TRUNCATE, REFERENCES, TRIGGER and MAINTAIN are revoked. TRUNCATE is not governed by
--      RLS (§6 note 1), so the revoke is what stops it. Nothing in either app deletes a master row.
--   4. Adds THREE policies, all TO authenticated, each calling a B1 helper:
--        ap_master_products_staff_read    FOR SELECT  USING      (select private.is_staff())
--        ap_master_products_owner_insert  FOR INSERT  WITH CHECK (select private.is_owner())
--        ap_master_products_owner_update  FOR UPDATE  USING and WITH CHECK (select private.is_owner())
--      So the owner and every auditor read the catalogue; only the owner writes it. A signed-in
--      login that is neither (a client member, or a login with no profile) sees no row: an empty
--      list, not an error. Any write by a non-owner is refused ("permission denied", HTTP 403; the
--      desktop logs it as a console warning and keeps the change in the venue's own products, the
--      accepted consequence in §6 note 3; it does not sign anyone out).
--      There is no DELETE policy: with DELETE revoked, no login deletes a master row through the
--      API, the owner's included. The owner can still delete one in the Table Editor.
--
-- WHY THIS IS SAFE (measured 15 Dec 2026, docs/auth-design.md §4 "B5.3")
--   - The desktop (r106) reads it at load (GET ?order=id.asc) and in the backup (owner only), and
--     writes it only through addToMasterCatalogue (one upsert, on_conflict=slug). The phone (r105)
--     only reads it (GET ?select=slug,data) when it connects to a venue. Both send the signed-in
--     login's token. The Worker does not touch it.
--   - The only login is the owner's (B1: owner_logins 1), so nothing either app does changes for it.
--   - 66 rows (read 15 Dec 2026), every slug set and unique. The rows are not touched.
--
-- WHAT THIS DOES NOT TOUCH (sql/b5-3-verify.sql checks each one)
--   - The rows, the columns (id, slug, data, updated_at), the primary key and UNIQUE (slug), RLS
--     itself (stays on).
--   - service_role (the secret key, which bypasses RLS) and the table owner.
--   - The counter behind ap_master_products.id: a new master row still draws its id from it. The
--     REST API cannot reach a sequence.
--   - The helpers and the two auth tables (B1), ap_products (B5.1), ap_batches (B5.2), and the
--     three tables still open: ap_clients, ap_audit_sessions, ap_mobile_counts (B5.4–B5.6).
--     Storage is untouched.
--
-- THE GUARD refuses (changing nothing) unless:
--   - ap_master_products is EXACTLY as B1 recorded it on 24 Nov 2026: RLS on; one policy,
--     "public_all", PERMISSIVE, {public}, ALL, true, true; anon and authenticated each hold exactly
--     the 7 privileges (plus MAINTAIN on Postgres 17+), granted by the owner, without grant option;
--     nothing granted to PUBLIC or on single columns. That is what sql/b5-3-rollback.sql restores.
--   - private.is_owner() and private.is_staff() exist, are SECURITY DEFINER, and authenticated may
--     run them (B1).
--   - at least one login is marked owner in ap_profiles, so the lock cannot shut everyone out.
-- =====================================================================================

begin;

-- ── 0. Guard: refuse to run twice, or against a state the rollback could not restore ─────────
do $guard$
declare
  v_t          regclass := to_regclass('public.ap_master_products');
  v_own_fn     regprocedure := to_regprocedure('private.is_owner()');
  v_staff_fn   regprocedure := to_regprocedure('private.is_staff()');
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
  v_fn         regprocedure;
begin
  if v_t is null then
    raise exception 'B5.3 NOT APPLIED: public.ap_master_products does not exist — wrong project? Nothing was changed.';
  end if;

  if exists (select 1 from pg_policies
              where schemaname = 'public' and tablename = 'ap_master_products'
                and policyname in ('ap_master_products_staff_read', 'ap_master_products_owner_insert',
                                   'ap_master_products_owner_update')) then
    raise exception 'B5.3 NOT APPLIED: ap_master_products already has a B5.3 policy, so B5.3 has probably been run already. Nothing was changed. Run sql/b5-3-verify.sql to check.';
  end if;

  select pg_get_userbyid(c.relowner), pg_has_role(current_user, c.relowner, 'MEMBER'), c.relrowsecurity
    into v_owner, v_may, v_rls
    from pg_class c where c.oid = v_t;

  select string_agg(policyname || ' ' || permissive || ' ' || roles::text || ' ' || cmd || ' '
                    || coalesce(qual, 'null') || ' ' || coalesce(with_check, 'null'), '; '
                    order by policyname collate "C")
    into v_pol
    from pg_policies where schemaname = 'public' and tablename = 'ap_master_products';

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
    raise exception 'B5.3 NOT APPLIED: ap_master_products belongs to %, and this editor runs as %, which may not change it. Nothing was changed. Send this message to Claude.', v_owner, current_user;
  end if;
  if not v_rls then
    raise exception 'B5.3 NOT APPLIED: RLS is OFF on ap_master_products; B1 recorded it ON. Nothing was changed. Send this message to Claude.';
  end if;
  if v_pol is distinct from 'public_all PERMISSIVE {public} ALL true true' then
    raise exception 'B5.3 NOT APPLIED: the policies on ap_master_products are not the one allow-all policy B1 recorded. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_pol, 'none');
  end if;

  v_want := 'DELETE,INSERT,' || case when v_pg17 then 'MAINTAIN,' else '' end
            || 'REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE';
  if v_anon is distinct from v_want or v_auth is distinct from v_want then
    raise exception 'B5.3 NOT APPLIED: expected anon and authenticated to hold % on ap_master_products. Found anon: %; authenticated: %. Nothing was changed. Send this message to Claude.',
      v_want, coalesce(v_anon, 'none'), coalesce(v_auth, 'none');
  end if;
  if v_grantors is distinct from v_owner then
    raise exception 'B5.3 NOT APPLIED: the anon / authenticated privileges on ap_master_products were granted by %, not by the owner %. Nothing was changed. Send this message to Claude.', v_grantors, v_owner;
  end if;
  if v_grantable then
    raise exception 'B5.3 NOT APPLIED: anon, authenticated or PUBLIC holds a privilege on ap_master_products WITH GRANT OPTION. Nothing was changed. Send this message to Claude.';
  end if;
  if v_public > 0 then
    raise exception 'B5.3 NOT APPLIED: PUBLIC holds % privilege(s) on ap_master_products; B1 recorded none. Nothing was changed. Send this message to Claude.', v_public;
  end if;
  if v_cols > 0 then
    raise exception 'B5.3 NOT APPLIED: anon, authenticated or PUBLIC holds % column-level privilege(s) on ap_master_products; B1 recorded none. Nothing was changed. Send this message to Claude.', v_cols;
  end if;

  -- The two helpers the new policies call (B1), and that a signed-in login may actually call them.
  foreach v_fn in array array[v_own_fn, v_staff_fn] loop
    if v_fn is null or not (select p.prosecdef and p.prorettype = 'boolean'::regtype from pg_proc p where p.oid = v_fn) then
      raise exception 'B5.3 NOT APPLIED: private.is_owner() or private.is_staff() is missing, or is not the SECURITY DEFINER boolean function B1 created. Nothing was changed. Send this message to Claude.';
    end if;
    if not (has_schema_privilege('authenticated', 'private', 'USAGE')
            and has_function_privilege('authenticated', v_fn, 'EXECUTE')) then
      raise exception 'B5.3 NOT APPLIED: authenticated may not run %, so the new policies would refuse every login, the owner included. Nothing was changed. Send this message to Claude.', v_fn;
    end if;
  end loop;
  select count(*) into v_owners from public.ap_profiles where is_owner;
  if v_owners < 1 then
    raise exception 'B5.3 NOT APPLIED: no login is marked owner in ap_profiles, so nobody could save the master catalogue after the lock. Nothing was changed. Send this message to Claude.';
  end if;
end
$guard$;

-- ── 1. The lock ───────────────────────────────────────────────────────────────────────────────
drop policy "public_all" on public.ap_master_products;
revoke all on table public.ap_master_products from anon;
revoke delete, truncate, references, trigger on table public.ap_master_products from authenticated;
do $maintain$
begin
  -- MAINTAIN exists from Postgres 17; written as text so an older server never has to read it.
  if current_setting('server_version_num')::int >= 170000 then
    execute 'revoke maintain on table public.ap_master_products from authenticated';
  end if;
end
$maintain$;

create policy ap_master_products_staff_read on public.ap_master_products
  as permissive for select to authenticated
  using ((select private.is_staff()));
create policy ap_master_products_owner_insert on public.ap_master_products
  as permissive for insert to authenticated
  with check ((select private.is_owner()));
create policy ap_master_products_owner_update on public.ap_master_products
  as permissive for update to authenticated
  using ((select private.is_owner()))
  with check ((select private.is_owner()));
comment on policy ap_master_products_staff_read on public.ap_master_products is
  'B5.3 — docs/auth-design.md §3: the owner and every auditor read the shared master catalogue.';
comment on policy ap_master_products_owner_insert on public.ap_master_products is
  'B5.3 — docs/auth-design.md §3: only the owner adds a master row (§6 note 3: an auditor''s save is refused).';
comment on policy ap_master_products_owner_update on public.ap_master_products is
  'B5.3 — docs/auth-design.md §3: only the owner changes a master row (§6 note 3: an auditor''s save is refused).';

-- ── 2. Prove it before committing: any doubt rolls the whole file back ────────────────────────
do $check$
declare
  v_t      regclass := to_regclass('public.ap_master_products');
  v_isown  text     := '(selectprivate.is_owner()asis_owner)';   -- how Postgres prints the policies' tests
  v_isstf  text     := '(selectprivate.is_staff()asis_staff)';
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
    raise exception 'B5.3 NOT APPLIED: RLS is not on for ap_master_products. Nothing was changed. Send this message to Claude.';
  end if;

  -- Exactly the three B5.3 policies. Spaces and case are ignored, so the check does not depend on
  -- how this server prints "(select private.is_owner())".
  select string_agg(policyname || ' ' || permissive || ' ' || roles::text || ' ' || cmd || ' '
                    || lower(regexp_replace(coalesce(qual, 'null'), '\s+', '', 'g')) || ' '
                    || lower(regexp_replace(coalesce(with_check, 'null'), '\s+', '', 'g')), '; '
                    order by policyname collate "C")
    into v_pol
    from pg_policies where schemaname = 'public' and tablename = 'ap_master_products';
  if v_pol is distinct from
       'ap_master_products_owner_insert PERMISSIVE {authenticated} INSERT null ' || v_isown || '; '
    || 'ap_master_products_owner_update PERMISSIVE {authenticated} UPDATE ' || v_isown || ' ' || v_isown || '; '
    || 'ap_master_products_staff_read PERMISSIVE {authenticated} SELECT ' || v_isstf || ' null' then
    raise exception 'B5.3 NOT APPLIED: the policies on ap_master_products are not the three B5.3 policies. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_pol, 'none');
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
    raise exception 'B5.3 NOT APPLIED: still granted on ap_master_products: %. Nothing was changed. Send this message to Claude.', v_left;
  end if;

  -- authenticated: exactly INSERT, SELECT, UPDATE, granted by the owner, without grant option.
  select string_agg(a.privilege_type || case when a.is_grantable then ' WITH GRANT OPTION' else '' end
                    || case when pg_get_userbyid(a.grantor) <> v_owner then ' by ' || pg_get_userbyid(a.grantor) else '' end,
                    ',' order by a.privilege_type collate "C")
    into v_auth
    from (select (aclexplode(relacl)).* from pg_class where oid = v_t) a
   where a.grantee = to_regrole('authenticated')::oid;
  if v_auth is distinct from 'INSERT,SELECT,UPDATE' then
    raise exception 'B5.3 NOT APPLIED: authenticated should hold exactly INSERT,SELECT,UPDATE on ap_master_products (granted by the owner). Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_auth, 'none');
  end if;

  -- And what each role can actually do, including through any role it is a member of.
  foreach v_role in array array['anon', 'authenticated'] loop
    foreach v_priv in array array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER'] loop
      v_yes := has_table_privilege(v_role, v_t, v_priv)
               or (v_priv in ('SELECT', 'INSERT', 'UPDATE', 'REFERENCES') and has_any_column_privilege(v_role, v_t, v_priv));
      if v_yes is distinct from (v_role = 'authenticated' and v_priv in ('SELECT', 'INSERT', 'UPDATE')) then
        raise exception 'B5.3 NOT APPLIED: % % % on ap_master_products, which B5.3 does not intend. Nothing was changed. Send this message to Claude.',
          v_role, case when v_yes then 'can still' else 'cannot' end, v_priv;
      end if;
    end loop;
    if current_setting('server_version_num')::int >= 170000 and has_table_privilege(v_role, v_t, 'MAINTAIN') then
      raise exception 'B5.3 NOT APPLIED: % still holds MAINTAIN on ap_master_products. Nothing was changed. Send this message to Claude.', v_role;
    end if;
  end loop;
end
$check$;

commit;

-- Harmless: the REST API checks privileges on every request anyway; this just refreshes its cache now.
notify pgrst, 'reload schema';

-- ── The one result row you should see ─────────────────────────────────────────────────────────
-- Expected: result = B5.3 ap_master_products locked · rows = 66 (or more, if products were added) ·
--           policies = ap_master_products_owner_insert (INSERT); ap_master_products_owner_update
--           (UPDATE); ap_master_products_staff_read (SELECT) · rls = on · anon_privileges = none ·
--           authenticated_privileges = INSERT,SELECT,UPDATE · owner_logins = 1 · readers = 1
--           (readers = the logins the read policy lets in: the owner plus anyone with an auditor
--           membership; today that is Jeremy alone)
select 'B5.3 ap_master_products locked'                                                     as result,
       (select count(*) from public.ap_master_products)                                     as rows,
       (select string_agg(policyname || ' (' || cmd || ')', '; ' order by policyname collate "C")
          from pg_policies where schemaname = 'public' and tablename = 'ap_master_products') as policies,
       (select case when relrowsecurity then 'on' else 'OFF' end
          from pg_class where oid = 'public.ap_master_products'::regclass)                  as rls,
       coalesce((select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
                   from pg_class c cross join lateral aclexplode(c.relacl) a
                  where c.oid = 'public.ap_master_products'::regclass and a.grantee = to_regrole('anon')::oid), 'none')
                                                                                            as anon_privileges,
       coalesce((select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
                   from pg_class c cross join lateral aclexplode(c.relacl) a
                  where c.oid = 'public.ap_master_products'::regclass and a.grantee = to_regrole('authenticated')::oid), 'none')
                                                                                            as authenticated_privileges,
       (select count(*) from public.ap_profiles where is_owner)                             as owner_logins,
       (select count(distinct u) from (select user_id u from public.ap_profiles where is_owner
                                       union select user_id from public.ap_memberships where role = 'auditor') r)
                                                                                            as readers;
