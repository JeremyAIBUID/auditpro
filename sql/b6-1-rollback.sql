-- =====================================================================================
-- B6.1 — ROLLBACK                                                         sql/b6-1-rollback.sql
-- Puts postgres's default privileges back EXACTLY as they were before B6.1 (as the B6 survey of
-- 18 Dec 2026 found them): new tables, sequences and functions in public go to anon and
-- authenticated with ALL rights again, and every role may run a new function again.
--
-- Run ONLY if Claude or Jeremy decides to undo B6.1. It changes no object that exists: objects
-- created while B6.1 was on keep the (locked) privileges they were born with.
--
-- HOW TO RUN: SQL Editor → New query → paste this WHOLE file → Run. One transaction.
--   SUCCESS = one result row reading "B6.1 rolled back".
--   FAILURE = a red error message starting "B6.1 ROLLBACK NOT APPLIED". Nothing was changed.
-- =====================================================================================

begin;

-- ── 0. Guard: only from the exact state B6.1 leaves ─────────────────────────────────────────
do $guard$
declare
  v_pg17  boolean := current_setting('server_version_num')::int >= 170000;
  v_tbl   text;
  v_want  text;
  v_done  text;
  v_found text;
begin
  if to_regrole('postgres') is null or to_regrole('anon') is null or to_regrole('authenticated') is null then
    raise exception 'B6.1 ROLLBACK NOT APPLIED: the roles postgres, anon and authenticated are not all there — wrong project? Nothing was changed.';
  end if;
  if not pg_has_role(current_user, 'postgres', 'MEMBER') then
    raise exception 'B6.1 ROLLBACK NOT APPLIED: this editor runs as %, which may not change the default privileges of postgres. Nothing was changed.', current_user;
  end if;

  v_tbl := case when v_pg17 then 'DELETE,INSERT,MAINTAIN,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'
                else 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE' end;
  v_want := 'r anon=' || v_tbl || '; r authenticated=' || v_tbl
            || '; S anon=SELECT,UPDATE,USAGE; S authenticated=SELECT,UPDATE,USAGE'
            || '; f anon=EXECUTE; f authenticated=EXECUTE; global r=none; global S=none; global f=none';
  v_done := 'r anon=none; r authenticated=none; S anon=none; S authenticated=none; f anon=none; f authenticated=none'
            || '; global r=none; global S=none; global f=postgres:EXECUTE';

  -- The same one-line reading as sql/b6-1-default-privileges.sql.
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

  if v_found = v_want then
    raise exception 'B6.1 ROLLBACK NOT APPLIED: postgres''s defaults are already as they were before B6.1 (B6.1 was never run, or was already rolled back). Nothing was changed.';
  end if;
  if v_found is distinct from v_done then
    raise exception 'B6.1 ROLLBACK NOT APPLIED: postgres''s default privileges are not as B6.1 left them, so this rollback could not restore them exactly. Nothing was changed. Send this message to Claude. Expected: [%] Found: [%]', v_done, v_found;
  end if;
end
$guard$;

create temp table b6_1_before on commit drop as
select pg_get_userbyid(d.defaclrole)::text as role, d.defaclnamespace::regnamespace::text as schema, d.defaclobjtype::text as t,
       case when a.grantee = 0 then 'PUBLIC' else pg_get_userbyid(a.grantee)::text end as grantee,
       pg_get_userbyid(a.grantor)::text as grantor, a.privilege_type, a.is_grantable
  from pg_default_acl d cross join lateral aclexplode(d.defaclacl) a;

-- ── 1. Back as before: every role may run a new function (Postgres's own default) ───────────
alter default privileges for role postgres grant execute on functions to public;

-- ── 2. Back as before: new objects in public go to anon and authenticated with ALL ──────────
-- The table list is spelled out (MAINTAIN only on Postgres 17+), so the restore is exact on either.
do $restore$
declare
  v_tbl text := case when current_setting('server_version_num')::int >= 170000
                     then 'select, insert, update, delete, truncate, references, trigger, maintain'
                     else 'select, insert, update, delete, truncate, references, trigger' end;
begin
  execute 'alter default privileges for role postgres in schema public grant ' || v_tbl || ' on tables to anon, authenticated';
end
$restore$;
alter default privileges for role postgres in schema public grant usage, select, update on sequences to anon, authenticated;
alter default privileges for role postgres in schema public grant execute on functions to anon, authenticated;

-- ── 3. Proof, before anything is committed ──────────────────────────────────────────────────
do $check$
declare
  v_pg17    boolean := current_setting('server_version_num')::int >= 170000;
  v_tbl     text;
  v_want    text;
  v_found   text;
  v_extra   text;
  v_missing text;
begin
  v_tbl := case when v_pg17 then 'DELETE,INSERT,MAINTAIN,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE'
                else 'DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE' end;
  v_want := 'r anon=' || v_tbl || '; r authenticated=' || v_tbl
            || '; S anon=SELECT,UPDATE,USAGE; S authenticated=SELECT,UPDATE,USAGE'
            || '; f anon=EXECUTE; f authenticated=EXECUTE; global r=none; global S=none; global f=none';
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
  if v_found is distinct from v_want then
    raise exception 'B6.1 ROLLBACK NOT APPLIED: postgres''s defaults did not come back as before B6.1. Nothing was changed. Send this message to Claude. Expected: [%] Found: [%]', v_want, v_found;
  end if;

  -- Nothing else moved: every other role's defaults, and postgres's for other schemas and kinds.
  create temp table b6_1_after on commit drop as
  select pg_get_userbyid(d.defaclrole)::text as role, d.defaclnamespace::regnamespace::text as schema, d.defaclobjtype::text as t,
         case when a.grantee = 0 then 'PUBLIC' else pg_get_userbyid(a.grantee)::text end as grantee,
         pg_get_userbyid(a.grantor)::text as grantor, a.privilege_type, a.is_grantable
    from pg_default_acl d cross join lateral aclexplode(d.defaclacl) a;
  select string_agg(format('%s/%s/%s %s:%s', role, schema, t, grantee, privilege_type), ', ')
    into v_extra
    from (select * from b6_1_after
           where not (role = 'postgres' and schema = 'public' and t in ('r', 'S', 'f') and grantee in ('anon', 'authenticated'))
          except
          select * from b6_1_before) x;
  select string_agg(format('%s/%s/%s %s:%s', role, schema, t, grantee, privilege_type), ', ')
    into v_missing
    from (select * from b6_1_before where not (role = 'postgres' and schema = '-' and t = 'f')
          except
          select * from b6_1_after) x;
  if v_extra is not null or v_missing is not null then
    raise exception 'B6.1 ROLLBACK NOT APPLIED: other default privileges moved (unexpected: %; missing: %). Nothing was changed. Send this message to Claude.',
      coalesce(v_extra, 'none'), coalesce(v_missing, 'none');
  end if;
end
$check$;

commit;

-- Expected: result = B6.1 rolled back · postgres_defaults_in_public = anon and authenticated get ALL again ·
--           new_functions_public_execute = yes (Postgres's own default)
select 'B6.1 rolled back' as result,
       (select string_agg(d.defaclobjtype::text || ': ' || array_to_string(d.defaclacl, ' '), ' ;; ' order by d.defaclobjtype)
          from pg_default_acl d
         where d.defaclrole = to_regrole('postgres')::oid and d.defaclnamespace = 'public'::regnamespace::oid) as postgres_defaults_in_public,
       case when exists (select 1 from pg_default_acl d
                          where d.defaclrole = to_regrole('postgres')::oid and d.defaclnamespace = 0 and d.defaclobjtype = 'f')
            then 'no (an all-schema entry is still there)' else 'yes (Postgres''s own default)' end               as new_functions_public_execute;
