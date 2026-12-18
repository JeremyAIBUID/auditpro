-- =====================================================================================
-- B6.1 — NEW TABLES, COUNTERS AND FUNCTIONS START LOCKED            sql/b6-1-default-privileges.sql
-- Jeremyaibuild (repo: auditpro) · written 2026-12-19 · needs B5 complete (B5.1–B5.6 live).
-- Why: the B6 survey (18 Dec 2026) found that Supabase's default privileges hand every NEW table,
-- counter and function in schema public to anon (the publishable key alone) and to authenticated,
-- with ALL rights. B5 locked the eight tables that exist; this stops the next one being born open.
--
-- HOW TO RUN: Supabase dashboard → SQL Editor → New query → paste this WHOLE file → Run.
-- It is one transaction: it either all lands or none of it does. It drops nothing, and it changes
-- NO object that exists today: default privileges only apply to objects created afterwards.
--   SUCCESS = one result row reading "B6.1 new objects start locked".
--   FAILURE = a red error message starting "B6.1 NOT APPLIED". NOTHING was changed. Do not run
--             the rollback. Send the message to Claude.
-- Then run sql/b6-1-verify.sql. Undo (only if told to): sql/b6-1-rollback.sql.
-- =====================================================================================
--
-- WHAT THIS DOES (only the default privileges of the role "postgres", which the SQL Editor runs as)
--   1. New TABLES postgres creates in public: anon and authenticated get nothing (they got ALL:
--      SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER, and MAINTAIN on Postgres 17+).
--   2. New SEQUENCES (the counters behind id columns) in public: anon and authenticated get nothing
--      (they got SELECT, UPDATE, USAGE).
--   3. New FUNCTIONS in public: anon and authenticated get nothing (they got EXECUTE).
--   4. New FUNCTIONS postgres creates in ANY schema: no EXECUTE for PUBLIC. Postgres itself lets
--      every role run a new function; that can only be switched off for all schemas at once, not for
--      public alone. This is the one part that reaches beyond public. B1 and B5.5–B5.6 already did
--      the same by hand for each function they made.
--   service_role (the secret key) and postgres keep their defaults: unchanged.
--
-- WHAT IT MEANS FROM NOW ON
--   A new table is reachable by NO browser until a step grants it: GRANT what the apps need to
--   authenticated, enable RLS, add policies (the B5 pattern). A new function that the apps or the
--   Worker must call needs GRANT EXECUTE to authenticated. Until then it answers "permission denied".
--
-- WHAT THIS DOES NOT TOUCH (sql/b6-1-verify.sql checks each one)
--   - Every existing table, counter, function, policy, trigger and grant (B1, r105, B5.1–B5.6).
--   - The default privileges of supabase_admin, Supabase's own admin role: the SQL Editor may not
--     change them (postgres is not a member of supabase_admin). They apply only to objects THAT role
--     creates, which is Supabase's own platform work, never a table made in the SQL Editor or the
--     Table Editor. The result row shows the owner of every table in public, so that can be checked.
--   - Storage, Auth, the Worker.
--
-- THE GUARD refuses (changing nothing) unless:
--   - the editor runs as postgres (or a member of it);
--   - postgres's defaults in public are EXACTLY what the survey found and what
--     sql/b6-1-rollback.sql restores: anon and authenticated each hold ALL on new tables (8 on
--     Postgres 17+, 7 before), SELECT, UPDATE, USAGE on new sequences, and EXECUTE on new functions,
--     granted by postgres, without grant option;
--   - postgres has no default of its own for ALL schemas (on tables, sequences or functions), so
--     new functions still follow Postgres's built-in rule (EXECUTE for PUBLIC).
--   The refusal prints what it found.
-- =====================================================================================

begin;

-- ── 0. Guard ────────────────────────────────────────────────────────────────────────────────
do $guard$
declare
  v_pg17  boolean := current_setting('server_version_num')::int >= 170000;
  v_tbl   text;
  v_want  text;
  v_done  text;
  v_found text;
begin
  if to_regrole('postgres')::oid is null or to_regrole('anon')::oid is null or to_regrole('authenticated')::oid is null
     or to_regrole('service_role')::oid is null then
    raise exception 'B6.1 NOT APPLIED: the roles postgres, anon, authenticated and service_role are not all there — wrong project? Nothing was changed.';
  end if;
  if not pg_has_role(current_user, 'postgres', 'MEMBER') then
    raise exception 'B6.1 NOT APPLIED: this editor runs as %, which may not change the default privileges of postgres. Nothing was changed. Send this message to Claude.', current_user;
  end if;

  v_tbl := case when v_pg17 then 'DELETE,INSERT,MAINTAIN,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'
                else 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE' end;
  v_want := 'r anon=' || v_tbl || '; r authenticated=' || v_tbl
            || '; S anon=SELECT,UPDATE,USAGE; S authenticated=SELECT,UPDATE,USAGE'
            || '; f anon=EXECUTE; f authenticated=EXECUTE; global r=none; global S=none; global f=none';
  v_done := 'r anon=none; r authenticated=none; S anon=none; S authenticated=none; f anon=none; f authenticated=none'
            || '; global r=none; global S=none; global f=postgres:EXECUTE';

  -- postgres's defaults, as one line: per type, what anon and authenticated get in public
  -- ("@x" = granted by x, not postgres; "*" = with grant option), then its defaults for ALL schemas.
  with want (t, g, ord) as (values ('r', 'anon', 1), ('r', 'authenticated', 2), ('S', 'anon', 3),
                                   ('S', 'authenticated', 4), ('f', 'anon', 5), ('f', 'authenticated', 6)),
  ex as (
    select d.defaclnamespace, d.defaclobjtype::text as t, a.grantee, a.grantor, a.privilege_type, a.is_grantable
      from pg_default_acl d cross join lateral aclexplode(d.defaclacl) a
     where d.defaclrole = to_regrole('postgres')::oid
  )
  select (select string_agg(w.t || ' ' || w.g || '=' || coalesce(
                    (select string_agg(e.privilege_type
                                       || case when e.grantor <> to_regrole('postgres')::oid then '@' || pg_get_userbyid(e.grantor) else '' end
                                       || case when e.is_grantable then '*' else '' end, ',' order by e.privilege_type collate "C")
                       from ex e where e.defaclnamespace = 'public'::regnamespace::oid and e.t = w.t and e.grantee = to_regrole(w.g)::oid),
                    'none'), '; ' order by w.ord) from want w)
         || (select string_agg('; global ' || g.t || '=' || coalesce(
                    (select string_agg(case when e.grantee = 0 then 'PUBLIC' else pg_get_userbyid(e.grantee) end || ':'
                                       || e.privilege_type || case when e.is_grantable then '*' else '' end, ','
                                       order by case when e.grantee = 0 then 'PUBLIC' else pg_get_userbyid(e.grantee) end collate "C",
                                                e.privilege_type collate "C")
                       from ex e where e.defaclnamespace = 0 and e.t = g.t), 'none'), '' order by g.ord)
               from (values ('r', 1), ('S', 2), ('f', 3)) g (t, ord))
    into v_found;

  if v_found = v_done then
    raise exception 'B6.1 NOT APPLIED: postgres''s defaults are already as B6.1 leaves them, so B6.1 has probably been run already. Nothing was changed. Run sql/b6-1-verify.sql to check.';
  end if;
  if v_found is distinct from v_want then
    raise exception 'B6.1 NOT APPLIED: postgres''s default privileges are not what the B6 survey found, so the rollback could not restore them exactly. Nothing was changed. Send this message to Claude. Expected: [%] Found: [%]', v_want, v_found;
  end if;
end
$guard$;

-- Every default access-list entry, of every role, as it stands now: the proof below compares.
create temp table b6_1_before on commit drop as
select pg_get_userbyid(d.defaclrole)::text as role, d.defaclnamespace::regnamespace::text as schema, d.defaclobjtype::text as t,
       case when a.grantee = 0 then 'PUBLIC' else pg_get_userbyid(a.grantee)::text end as grantee,
       pg_get_userbyid(a.grantor)::text as grantor, a.privilege_type, a.is_grantable
  from pg_default_acl d cross join lateral aclexplode(d.defaclacl) a;

-- ── 1–3. New tables, sequences and functions in public: nothing for anon or authenticated ───
alter default privileges for role postgres in schema public revoke all on tables    from anon, authenticated;
alter default privileges for role postgres in schema public revoke all on sequences from anon, authenticated;
alter default privileges for role postgres in schema public revoke all on functions from anon, authenticated;

-- ── 4. New functions postgres creates anywhere: no EXECUTE for PUBLIC ───────────────────────
alter default privileges for role postgres revoke execute on functions from public;

-- ── 5. Proof, before anything is committed ──────────────────────────────────────────────────
do $check$
declare
  v_after   text;
  v_extra   text;
  v_missing text;
  v_left    text;
  v_t       regclass;
  v_s       regclass;
  v_f       regprocedure;
  v_g       regprocedure;
  v_fail    text := '';
  v_p       text;
begin
  -- (a) The default lists: exactly the before-list, minus anon's and authenticated's entries in
  --     public, plus the one entry the PUBLIC revoke writes (postgres:EXECUTE, for all schemas).
  create temp table b6_1_after on commit drop as
  select pg_get_userbyid(d.defaclrole)::text as role, d.defaclnamespace::regnamespace::text as schema, d.defaclobjtype::text as t,
         case when a.grantee = 0 then 'PUBLIC' else pg_get_userbyid(a.grantee)::text end as grantee,
         pg_get_userbyid(a.grantor)::text as grantor, a.privilege_type, a.is_grantable
    from pg_default_acl d cross join lateral aclexplode(d.defaclacl) a;

  select string_agg(format('%s/%s/%s %s:%s', role, schema, t, grantee, privilege_type), ', ')
    into v_extra
    from (select * from b6_1_after
          except
          select * from b6_1_before
          except
          select 'postgres', '-', 'f', 'postgres', 'postgres', 'EXECUTE', false) x;
  select string_agg(format('%s/%s/%s %s:%s', role, schema, t, grantee, privilege_type), ', ')
    into v_missing
    from (select * from b6_1_before
           where not (role = 'postgres' and schema = 'public' and t in ('r', 'S', 'f') and grantee in ('anon', 'authenticated'))
          union all
          select 'postgres', '-', 'f', 'postgres', 'postgres', 'EXECUTE', false
          except
          select * from b6_1_after) x;
  select string_agg(format('%s/%s/%s %s:%s', role, schema, t, grantee, privilege_type), ', ')
    into v_left
    from b6_1_after
   where role = 'postgres' and schema = 'public' and t in ('r', 'S', 'f') and grantee in ('anon', 'authenticated');
  if v_extra is not null or v_missing is not null or v_left is not null then
    raise exception 'B6.1 NOT APPLIED: the default privileges did not come out as intended (unexpected: %; missing: %; still granted: %). Nothing was changed. Send this message to Claude.',
      coalesce(v_extra, 'none'), coalesce(v_missing, 'none'), coalesce(v_left, 'none');
  end if;

  -- (b) Behaviour: make a table (with its counter) and a function in public, and a function in
  --     private, check who may use them, then undo all three (the block ends in a planned error,
  --     which rolls back everything inside it; the variables keep what was found).
  begin
    create table public.b6_1_probe (id serial primary key);
    v_t := 'public.b6_1_probe'::regclass;
    v_s := pg_get_serial_sequence('public.b6_1_probe', 'id')::regclass;
    create function public.b6_1_probe_f() returns integer language sql as 'select 1';
    create function private.b6_1_probe_g() returns integer language sql as 'select 1';
    v_f := 'public.b6_1_probe_f()'::regprocedure;
    v_g := 'private.b6_1_probe_g()'::regprocedure;
    foreach v_p in array array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER'] loop
      if has_table_privilege('anon', v_t, v_p) then v_fail := v_fail || ' anon:table:' || v_p; end if;
      if has_table_privilege('authenticated', v_t, v_p) then v_fail := v_fail || ' authenticated:table:' || v_p; end if;
      if not has_table_privilege('service_role', v_t, v_p) then v_fail := v_fail || ' service_role-missing:table:' || v_p; end if;
    end loop;
    foreach v_p in array array['SELECT', 'UPDATE', 'USAGE'] loop
      if has_sequence_privilege('anon', v_s, v_p) then v_fail := v_fail || ' anon:sequence:' || v_p; end if;
      if has_sequence_privilege('authenticated', v_s, v_p) then v_fail := v_fail || ' authenticated:sequence:' || v_p; end if;
      if not has_sequence_privilege('service_role', v_s, v_p) then v_fail := v_fail || ' service_role-missing:sequence:' || v_p; end if;
    end loop;
    if has_function_privilege('anon', v_f, 'EXECUTE') then v_fail := v_fail || ' anon:public-function'; end if;
    if has_function_privilege('authenticated', v_f, 'EXECUTE') then v_fail := v_fail || ' authenticated:public-function'; end if;
    if not has_function_privilege('service_role', v_f, 'EXECUTE') then v_fail := v_fail || ' service_role-missing:public-function'; end if;
    if has_function_privilege('anon', v_g, 'EXECUTE') then v_fail := v_fail || ' anon:private-function'; end if;
    if has_function_privilege('authenticated', v_g, 'EXECUTE') then v_fail := v_fail || ' authenticated:private-function'; end if;
    raise exception using errcode = 'P0001', message = 'b6_1_probe_undo';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'b6_1_probe_undo' then raise; end if;
  end;
  if to_regclass('public.b6_1_probe') is not null or to_regprocedure('public.b6_1_probe_f()') is not null
     or to_regprocedure('private.b6_1_probe_g()') is not null then
    raise exception 'B6.1 NOT APPLIED: the proof could not undo its test objects. Nothing was changed. Send this message to Claude.';
  end if;
  if v_fail <> '' then
    raise exception 'B6.1 NOT APPLIED: a new object was not locked as intended:%. Nothing was changed. Send this message to Claude.', v_fail;
  end if;
end
$check$;

commit;

-- ── The one result row you should see ─────────────────────────────────────────────────────────
-- Expected: result = B6.1 new objects start locked · new_tables_in_public = anon none, authenticated none ·
--           new_sequences_in_public = anon none, authenticated none ·
--           new_functions = anon none, authenticated none, PUBLIC none (all schemas) ·
--           service_role = unchanged · public_tables_by_owner = postgres 8 (every table made by postgres) ·
--           supabase_admin_defaults = (listed; untouched)
select 'B6.1 new objects start locked'                                                       as result,
       (select 'anon ' || coalesce(string_agg(a.privilege_type, ',' order by a.privilege_type collate "C") filter (where a.grantee = to_regrole('anon')::oid), 'none')
               || ', authenticated ' || coalesce(string_agg(a.privilege_type, ',' order by a.privilege_type collate "C") filter (where a.grantee = to_regrole('authenticated')::oid), 'none')
          from pg_default_acl d cross join lateral aclexplode(d.defaclacl) a
         where d.defaclrole = to_regrole('postgres')::oid and d.defaclnamespace = 'public'::regnamespace::oid and d.defaclobjtype = 'r')
                                                                                              as new_tables_in_public,
       (select 'anon ' || coalesce(string_agg(a.privilege_type, ',' order by a.privilege_type collate "C") filter (where a.grantee = to_regrole('anon')::oid), 'none')
               || ', authenticated ' || coalesce(string_agg(a.privilege_type, ',' order by a.privilege_type collate "C") filter (where a.grantee = to_regrole('authenticated')::oid), 'none')
          from pg_default_acl d cross join lateral aclexplode(d.defaclacl) a
         where d.defaclrole = to_regrole('postgres')::oid and d.defaclnamespace = 'public'::regnamespace::oid and d.defaclobjtype = 'S')
                                                                                              as new_sequences_in_public,
       (select 'anon ' || case when count(*) filter (where a.grantee = to_regrole('anon')::oid and d.defaclnamespace = 'public'::regnamespace::oid) > 0 then 'EXECUTE' else 'none' end
               || ', authenticated ' || case when count(*) filter (where a.grantee = to_regrole('authenticated')::oid and d.defaclnamespace = 'public'::regnamespace::oid) > 0 then 'EXECUTE' else 'none' end
               || ', PUBLIC ' || case when count(*) filter (where d.defaclnamespace = 0) = 0
                                           or count(*) filter (where d.defaclnamespace = 0 and a.grantee = 0) > 0
                                      then 'EXECUTE' else 'none (all schemas)' end
          from pg_default_acl d cross join lateral aclexplode(d.defaclacl) a
         where d.defaclrole = to_regrole('postgres')::oid and d.defaclobjtype = 'f')                as new_functions,
       (select case when count(distinct d.defaclobjtype) = 3 then 'unchanged' else 'CHANGED' end
          from pg_default_acl d cross join lateral aclexplode(d.defaclacl) a
         where d.defaclrole = to_regrole('postgres')::oid and d.defaclnamespace = 'public'::regnamespace::oid
           and a.grantee = to_regrole('service_role')::oid)                                       as service_role,
       (select string_agg(o || ' ' || n, ', ' order by o collate "C")
          from (select pg_get_userbyid(relowner) as o, count(*)::text as n from pg_class
                 where relnamespace = 'public'::regnamespace::oid and relkind in ('r', 'p') group by 1) x)  as public_tables_by_owner,
       coalesce((select string_agg(d.defaclobjtype::text || ': ' || array_to_string(d.defaclacl, ' '), ' ;; ' order by d.defaclobjtype)
                   from pg_default_acl d
                  where d.defaclrole = to_regrole('supabase_admin')::oid and d.defaclnamespace = 'public'::regnamespace::oid), 'none')
                                                                                              as supabase_admin_defaults;
