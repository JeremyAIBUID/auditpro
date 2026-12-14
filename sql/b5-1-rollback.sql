-- =====================================================================================
-- B5.1 — ROLLBACK                                                      sql/b5-1-rollback.sql
-- Undoes exactly sql/b5-1-lock-ap-products.sql and nothing else: ap_products goes back to the
-- state B1 recorded on 24 Nov 2026 (open to anyone with the publishable key, as before).
--
-- RUN THIS ONLY IF b5-1-lock-ap-products.sql SUCCEEDED (you saw "B5.1 ap_products locked") AND
-- THEN one of these happened:
--   - something stopped working and Claude traces it to ap_products;
--   - sql/b5-1-verify.sql shows a check with ok = false that Claude says cannot be fixed forward;
--   - Claude asks you to.
-- If b5-1-lock-ap-products.sql showed an ERROR, it changed nothing — do NOT run this file.
-- No app change goes with B5.1, so there is no app to revert first.
--
-- HOW TO RUN: SQL Editor → New query → paste this WHOLE file → Run. One transaction.
--   SUCCESS = one result row reading "B5.1 rolled back".
--   FAILURE = a red error starting "ROLLBACK NOT RUN". Nothing was changed. Send it to Claude.
--
-- WHAT IT PUTS BACK, exactly as the B5.1 guard required it to be before the lock:
--   - the policy "public_all": PERMISSIVE, FOR ALL, TO public, USING (true), WITH CHECK (true);
--   - for anon and for authenticated: SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER,
--     and MAINTAIN on Postgres 17+ (the lock's guard refused to run unless exactly these were held,
--     granted by the owner, without grant option).
-- The rows were never touched, so there is nothing to put back there. RLS stayed on throughout.
--
-- SAFETY: it refuses unless ap_products is exactly as B5.1 left it: no policy at all, and nothing
-- granted to anon, authenticated or PUBLIC. A policy added later (a change to §3) must be undone
-- first, on purpose.
-- =====================================================================================

begin;

do $guard$
declare
  v_t     regclass := to_regclass('public.ap_products');
  v_may   boolean;
  v_owner text;
  v_rls   boolean;
  v_pol   text;
  v_acl   text;
begin
  if v_t is null then
    raise exception 'ROLLBACK NOT RUN: public.ap_products does not exist — wrong project? Nothing was changed.';
  end if;
  select pg_get_userbyid(relowner), pg_has_role(current_user, relowner, 'MEMBER'), relrowsecurity
    into v_owner, v_may, v_rls
    from pg_class where oid = v_t;
  select string_agg(policyname, ', ' order by policyname collate "C") into v_pol
    from pg_policies where schemaname = 'public' and tablename = 'ap_products';
  select string_agg(case when a.grantee = 0 then 'PUBLIC' else pg_get_userbyid(a.grantee) end || ' ' || a.privilege_type, ', ')
    into v_acl
    from (select (aclexplode(relacl)).* from pg_class where oid = v_t
          union all
          select (aclexplode(attacl)).* from pg_attribute
           where attrelid = v_t and attnum > 0 and not attisdropped) a
   where a.grantee in (to_regrole('anon')::oid, to_regrole('authenticated')::oid, 0::oid);

  if v_pol = 'public_all' then
    raise exception 'ROLLBACK NOT RUN: ap_products still has its "public_all" policy, so B5.1 is not applied (or was already rolled back). Nothing was changed.';
  end if;
  if v_pol is not null then
    raise exception 'ROLLBACK NOT RUN: ap_products has policies B5.1 did not leave: %. Nothing was changed. Send this message to Claude.', v_pol;
  end if;
  if v_acl is not null then
    raise exception 'ROLLBACK NOT RUN: ap_products has grants B5.1 did not leave: %. Nothing was changed. Send this message to Claude.', v_acl;
  end if;
  if not v_rls then
    raise exception 'ROLLBACK NOT RUN: RLS is OFF on ap_products, which B5.1 never does. Nothing was changed. Send this message to Claude.';
  end if;
  if not v_may then
    raise exception 'ROLLBACK NOT RUN: ap_products belongs to %, and this editor runs as %, which may not change it. Nothing was changed. Send this message to Claude.', v_owner, current_user;
  end if;
end
$guard$;

create policy "public_all" on public.ap_products
  as permissive for all to public using (true) with check (true);
grant select, insert, update, delete, truncate, references, trigger on table public.ap_products to anon, authenticated;
do $maintain$
begin
  -- MAINTAIN exists from Postgres 17; written as text so an older server never has to read it.
  if current_setting('server_version_num')::int >= 170000 then
    execute 'grant maintain on table public.ap_products to anon, authenticated';
  end if;
end
$maintain$;

-- Prove it is back to the state the lock's guard required, before committing.
do $check$
declare
  v_t     regclass := to_regclass('public.ap_products');
  v_want  text := 'DELETE,INSERT,'
                  || case when current_setting('server_version_num')::int >= 170000 then 'MAINTAIN,' else '' end
                  || 'REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE';
  v_pol   text;
  v_anon  text;
  v_auth  text;
  v_by    text;
  v_owner text;
begin
  select string_agg(policyname || ' ' || permissive || ' ' || roles::text || ' ' || cmd || ' '
                    || coalesce(qual, 'null') || ' ' || coalesce(with_check, 'null'), '; ')
    into v_pol
    from pg_policies where schemaname = 'public' and tablename = 'ap_products';
  select pg_get_userbyid(relowner) into v_owner from pg_class where oid = v_t;
  select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
           filter (where a.grantee = to_regrole('anon')::oid),
         string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
           filter (where a.grantee = to_regrole('authenticated')::oid),
         string_agg(distinct pg_get_userbyid(a.grantor), ', ')
           filter (where a.grantee in (to_regrole('anon')::oid, to_regrole('authenticated')::oid))
    into v_anon, v_auth, v_by
    from pg_class c cross join lateral aclexplode(c.relacl) a
   where c.oid = v_t;
  if v_pol is distinct from 'public_all PERMISSIVE {public} ALL true true'
     or v_anon is distinct from v_want or v_auth is distinct from v_want or v_by is distinct from v_owner then
    raise exception 'ROLLBACK NOT RUN: the result was not the pre-B5.1 state (policy: %; anon: %; authenticated: %; granted by %). Nothing was changed. Send this message to Claude.',
      coalesce(v_pol, 'none'), coalesce(v_anon, 'none'), coalesce(v_auth, 'none'), coalesce(v_by, 'nobody');
  end if;
end
$check$;

commit;

notify pgrst, 'reload schema';

-- Expected: result = B5.1 rolled back · policy = public_all PERMISSIVE {public} ALL true true ·
--           anon_privileges = authenticated_privileges = DELETE,INSERT,(MAINTAIN,)REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE ·
--           rows = 10
select 'B5.1 rolled back'                                                                   as result,
       (select string_agg(policyname || ' ' || permissive || ' ' || roles::text || ' ' || cmd || ' '
                          || coalesce(qual, 'null') || ' ' || coalesce(with_check, 'null'), '; ')
          from pg_policies where schemaname = 'public' and tablename = 'ap_products')        as policy,
       (select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
          from pg_class c cross join lateral aclexplode(c.relacl) a
         where c.oid = 'public.ap_products'::regclass and a.grantee = to_regrole('anon')::oid) as anon_privileges,
       (select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
          from pg_class c cross join lateral aclexplode(c.relacl) a
         where c.oid = 'public.ap_products'::regclass and a.grantee = to_regrole('authenticated')::oid)
                                                                                            as authenticated_privileges,
       (select count(*) from public.ap_products)                                            as rows;
