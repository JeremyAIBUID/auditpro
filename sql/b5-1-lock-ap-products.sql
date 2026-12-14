-- =====================================================================================
-- B5.1 — LOCK ap_products (deny all)                         sql/b5-1-lock-ap-products.sql
-- Jeremyaibuild (repo: auditpro) · written 2026-12-14 · needs B1 applied, B4 live
-- Why: docs/auth-design.md §3 ("ap_products: deny all (legacy)"), §4 (B5.1), §6 note 1.
--
-- HOW TO RUN: Supabase dashboard → SQL Editor → New query → paste this WHOLE file → Run.
-- Supabase may warn that the query has destructive operations (it drops one policy): expected
-- for THIS file; confirm. It is one transaction: it either all lands or none of it does.
--   SUCCESS = one result row reading "B5.1 ap_products locked".
--   FAILURE = a red error message starting "B5.1 NOT APPLIED". NOTHING was changed. Do not run
--             the rollback. Send the message to Claude.
-- Then run sql/b5-1-verify.sql. Undo (only if told to): sql/b5-1-rollback.sql.
-- =====================================================================================
--
-- WHAT THIS DOES (two statements, and only to public.ap_products)
--   1. Drops the table's one policy, "public_all" (FOR ALL TO public USING (true) WITH CHECK (true)).
--      RLS stays ON, so with no policy left, no row is visible or writable to any API caller.
--   2. REVOKE ALL on the table from anon AND authenticated: SELECT, INSERT, UPDATE, DELETE,
--      TRUNCATE, REFERENCES, TRIGGER, and MAINTAIN on Postgres 17+. TRUNCATE is not governed by
--      RLS (§6 note 1), so the revoke is what stops it. A caller now gets "permission denied",
--      not an empty list.
--   No policy is added: §3 says deny all, for every role, the owner's login included. (The
--   private.* helpers are not used. That would be a change to the design, made in §3 first.)
--
-- WHY THIS IS SAFE (measured 14 Dec 2026, docs/auth-design.md §4 "B5.1")
--   - Nothing in the live apps or the Worker reads or writes ap_products. The desktop stopped on
--     9 May 2026 and the phone on 19 May 2026. Those builds use the legacy keys, refused since
--     19 Nov 2026. Today it appears only in the desktop's commented-out bootstrap SQL, two lookup
--     maps no caller reaches, and the backup's list of tables it leaves out.
--   - It holds 10 stale rows (5 under c_1775024388916, last written 5 May; 5 under the old
--     name-made slug c_1_up_sports_bar, last written 15 May). Until this runs, anyone with the
--     publishable key (it is in the page source) can read, change, or TRUNCATE them.
--
-- WHAT THIS DOES NOT TOUCH (sql/b5-1-verify.sql checks each one)
--   - The 10 rows, the columns, the primary key, RLS itself (stays on).
--   - service_role (the secret key, which bypasses RLS) and the table owner. The dashboard's
--     Table Editor still shows the rows.
--   - The sequence behind ap_products.id. The REST API cannot reach a sequence, and with no table
--     privilege there is nothing to insert anyway.
--   - Every other table: ap_clients, ap_audit_sessions, ap_master_products, ap_mobile_counts and
--     ap_batches keep their allow-all policies and grants until B5.2–B5.6. Storage is untouched.
--
-- THE GUARD refuses (changing nothing) unless ap_products is EXACTLY as B1 recorded it on
-- 24 Nov 2026: RLS on; one policy, "public_all", PERMISSIVE, {public}, ALL, true, true; anon and
-- authenticated each hold exactly the 7 privileges (plus MAINTAIN on Postgres 17+, which the
-- baseline's view could not show), granted by the table's owner, without grant option; nothing
-- granted to PUBLIC or on single columns. That exact state is what sql/b5-1-rollback.sql puts back.
-- =====================================================================================

begin;

-- ── 0. Guard: refuse to run twice, or against a state the rollback could not restore ─────────
do $guard$
declare
  v_t          regclass := to_regclass('public.ap_products');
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
begin
  if v_t is null then
    raise exception 'B5.1 NOT APPLIED: public.ap_products does not exist — wrong project? Nothing was changed.';
  end if;

  select pg_get_userbyid(c.relowner), pg_has_role(current_user, c.relowner, 'MEMBER'), c.relrowsecurity
    into v_owner, v_may, v_rls
    from pg_class c where c.oid = v_t;

  select count(*),
         string_agg(policyname || ' ' || permissive || ' ' || roles::text || ' ' || cmd || ' '
                    || coalesce(qual, 'null') || ' ' || coalesce(with_check, 'null'), '; '
                    order by policyname collate "C")
    into v_npol, v_pol
    from pg_policies where schemaname = 'public' and tablename = 'ap_products';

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

  if v_npol = 0 and v_anon is null and v_auth is null then
    raise exception 'B5.1 NOT APPLIED: ap_products already has no policy and no anon or authenticated privileges, so B5.1 has probably been run already. Nothing was changed. Run sql/b5-1-verify.sql to check.';
  end if;
  if not v_may then
    raise exception 'B5.1 NOT APPLIED: ap_products belongs to %, and this editor runs as %, which may not change it. Nothing was changed. Send this message to Claude.', v_owner, current_user;
  end if;
  if not v_rls then
    raise exception 'B5.1 NOT APPLIED: RLS is OFF on ap_products; B1 recorded it ON. Nothing was changed. Send this message to Claude.';
  end if;
  if v_pol is distinct from 'public_all PERMISSIVE {public} ALL true true' then
    raise exception 'B5.1 NOT APPLIED: the policies on ap_products are not the one allow-all policy B1 recorded. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_pol, 'none');
  end if;

  v_want := 'DELETE,INSERT,' || case when v_pg17 then 'MAINTAIN,' else '' end
            || 'REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE';
  if v_anon is distinct from v_want or v_auth is distinct from v_want then
    raise exception 'B5.1 NOT APPLIED: expected anon and authenticated to hold % on ap_products. Found anon: %; authenticated: %. Nothing was changed. Send this message to Claude.',
      v_want, coalesce(v_anon, 'none'), coalesce(v_auth, 'none');
  end if;
  if v_grantors is distinct from v_owner then
    raise exception 'B5.1 NOT APPLIED: the anon / authenticated privileges on ap_products were granted by %, not by the owner %. Nothing was changed. Send this message to Claude.', v_grantors, v_owner;
  end if;
  if v_grantable then
    raise exception 'B5.1 NOT APPLIED: anon, authenticated or PUBLIC holds a privilege on ap_products WITH GRANT OPTION. Nothing was changed. Send this message to Claude.';
  end if;
  if v_public > 0 then
    raise exception 'B5.1 NOT APPLIED: PUBLIC holds % privilege(s) on ap_products; B1 recorded none. Nothing was changed. Send this message to Claude.', v_public;
  end if;
  if v_cols > 0 then
    raise exception 'B5.1 NOT APPLIED: anon, authenticated or PUBLIC holds % column-level privilege(s) on ap_products; B1 recorded none. Nothing was changed. Send this message to Claude.', v_cols;
  end if;
end
$guard$;

-- ── 1. The lock ───────────────────────────────────────────────────────────────────────────────
drop policy "public_all" on public.ap_products;
revoke all on table public.ap_products from anon, authenticated;

-- ── 2. Prove it before committing: any doubt rolls the whole file back ────────────────────────
do $check$
declare
  v_t     regclass := to_regclass('public.ap_products');
  v_left  text;
  v_role  text;
  v_priv  text;
begin
  if exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'ap_products') then
    raise exception 'B5.1 NOT APPLIED: a policy is still on ap_products after the drop. Nothing was changed. Send this message to Claude.';
  end if;
  if not (select relrowsecurity from pg_class where oid = v_t) then
    raise exception 'B5.1 NOT APPLIED: RLS is not on for ap_products. Nothing was changed. Send this message to Claude.';
  end if;

  -- Nothing left in the access lists for anon, authenticated or PUBLIC, on the table or a column.
  select string_agg(case when a.grantee = 0 then 'PUBLIC' else pg_get_userbyid(a.grantee) end || ' ' || a.privilege_type
                    || ' (granted by ' || pg_get_userbyid(a.grantor) || ')', ', ')
    into v_left
    from (select (aclexplode(relacl)).* from pg_class where oid = v_t
          union all
          select (aclexplode(attacl)).* from pg_attribute
           where attrelid = v_t and attnum > 0 and not attisdropped) a
   where a.grantee in (to_regrole('anon')::oid, to_regrole('authenticated')::oid, 0::oid);
  if v_left is not null then
    raise exception 'B5.1 NOT APPLIED: still granted on ap_products after the revoke: %. Nothing was changed. Send this message to Claude.', v_left;
  end if;

  -- And what each role can actually do, including through any role it is a member of.
  foreach v_role in array array['anon', 'authenticated'] loop
    foreach v_priv in array array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER'] loop
      if has_table_privilege(v_role, v_t, v_priv) then
        raise exception 'B5.1 NOT APPLIED: % can still % on ap_products (through another role?). Nothing was changed. Send this message to Claude.', v_role, v_priv;
      end if;
    end loop;
    foreach v_priv in array array['SELECT', 'INSERT', 'UPDATE', 'REFERENCES'] loop
      if has_any_column_privilege(v_role, v_t, v_priv) then
        raise exception 'B5.1 NOT APPLIED: % can still % a column of ap_products. Nothing was changed. Send this message to Claude.', v_role, v_priv;
      end if;
    end loop;
    if current_setting('server_version_num')::int >= 170000 and has_table_privilege(v_role, v_t, 'MAINTAIN') then
      raise exception 'B5.1 NOT APPLIED: % still holds MAINTAIN on ap_products. Nothing was changed. Send this message to Claude.', v_role;
    end if;
  end loop;
end
$check$;

commit;

-- Harmless: the REST API checks privileges on every request anyway; this just refreshes its cache now.
notify pgrst, 'reload schema';

-- ── The one result row you should see ─────────────────────────────────────────────────────────
-- Expected: result = B5.1 ap_products locked · rows_kept = 10 · policies = 0 · rls = on ·
--           anon_privileges = none · authenticated_privileges = none
select 'B5.1 ap_products locked'                                                            as result,
       (select count(*) from public.ap_products)                                            as rows_kept,
       (select count(*) from pg_policies where schemaname = 'public' and tablename = 'ap_products') as policies,
       (select case when relrowsecurity then 'on' else 'OFF' end
          from pg_class where oid = 'public.ap_products'::regclass)                         as rls,
       coalesce((select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
                   from pg_class c cross join lateral aclexplode(c.relacl) a
                  where c.oid = 'public.ap_products'::regclass and a.grantee = to_regrole('anon')::oid), 'none')
                                                                                            as anon_privileges,
       coalesce((select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
                   from pg_class c cross join lateral aclexplode(c.relacl) a
                  where c.oid = 'public.ap_products'::regclass and a.grantee = to_regrole('authenticated')::oid), 'none')
                                                                                            as authenticated_privileges;
