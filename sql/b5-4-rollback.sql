-- =====================================================================================
-- B5.4 — ROLLBACK                                                        sql/b5-4-rollback.sql
-- Undoes exactly sql/b5-4-lock-ap-mobile-counts.sql and nothing else: ap_mobile_counts goes back
-- to the state B1 recorded on 24 Nov 2026 (open to anyone with the publishable key, as before).
--
-- RUN THIS ONLY IF b5-4-lock-ap-mobile-counts.sql SUCCEEDED (you saw "B5.4 ap_mobile_counts
-- locked") AND THEN one of these happened:
--   - a phone's Accept & sync, or the desktop's Import by code, stopped working and Claude traces
--     it to ap_mobile_counts;
--   - sql/b5-4-verify.sql shows a check with ok = false that Claude says cannot be fixed forward;
--   - Claude asks you to.
-- If b5-4-lock-ap-mobile-counts.sql showed an ERROR, it changed nothing — do NOT run this file.
-- No app change goes with B5.4, so there is no app to revert first. A count refused while the lock
-- was on is still on the phone: sync it again after the rollback.
--
-- HOW TO RUN: SQL Editor → New query → paste this WHOLE file → Run. One transaction.
-- Supabase may warn about a destructive operation (it drops the three B5.4 policies); confirm.
--   SUCCESS = one result row reading "B5.4 rolled back".
--   FAILURE = a red error starting "ROLLBACK NOT RUN". Nothing was changed. Send it to Claude.
--
-- WHAT IT PUTS BACK, exactly as the B5.4 guard required it to be before the lock:
--   - the policy "allow all": PERMISSIVE, FOR ALL, TO public, USING (true), WITH CHECK (true), in
--     place of the three B5.4 policies;
--   - for anon and for authenticated: SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER,
--     and MAINTAIN on Postgres 17+, granted by the owner, without grant option.
-- The rows are not touched: a count synced after the lock stays. RLS stayed on throughout.
--
-- SAFETY: it refuses unless ap_mobile_counts is exactly as B5.4 left it: the three B5.4 policies,
-- nothing granted to anon or PUBLIC, and exactly SELECT, INSERT, UPDATE for authenticated. A policy
-- or grant changed later must be undone first, on purpose.
-- =====================================================================================

begin;

do $guard$
declare
  v_t      regclass := to_regclass('public.ap_mobile_counts');
  v_work   text     := 'private.can_work(client_slug)';                                   -- how Postgres prints
  v_tagged text     := '((client_slugisnotnull)andprivate.can_work(client_slug))';       -- the policies' tests
  v_may    boolean;
  v_owner  text;
  v_rls    boolean;
  v_pol    text;
  v_acl    text;
  v_auth   text;
begin
  if v_t is null then
    raise exception 'ROLLBACK NOT RUN: public.ap_mobile_counts does not exist — wrong project? Nothing was changed.';
  end if;
  select pg_get_userbyid(relowner), pg_has_role(current_user, relowner, 'MEMBER'), relrowsecurity
    into v_owner, v_may, v_rls
    from pg_class where oid = v_t;
  select string_agg(policyname || ' ' || permissive || ' ' || roles::text || ' ' || cmd || ' '
                    || lower(regexp_replace(coalesce(qual, 'null'), '\s+', '', 'g')) || ' '
                    || lower(regexp_replace(coalesce(with_check, 'null'), '\s+', '', 'g')), '; '
                    order by policyname collate "C")
    into v_pol
    from pg_policies where schemaname = 'public' and tablename = 'ap_mobile_counts';
  -- anon or PUBLIC on the table or a column, and authenticated on a column: B5.4 leaves none.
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
  -- authenticated on the table: B5.4 leaves exactly INSERT, SELECT, UPDATE, from the owner.
  select string_agg(a.privilege_type || case when a.is_grantable then ' WITH GRANT OPTION' else '' end
                    || case when a.grantor <> c.relowner then ' by ' || pg_get_userbyid(a.grantor) else '' end,
                    ',' order by a.privilege_type collate "C")
    into v_auth
    from pg_class c cross join lateral aclexplode(c.relacl) a
   where c.oid = v_t and a.grantee = to_regrole('authenticated')::oid;

  if v_pol like '%allow all%' then
    raise exception 'ROLLBACK NOT RUN: ap_mobile_counts has its "allow all" policy, so B5.4 is not applied (or was already rolled back). Nothing was changed.';
  end if;
  if v_pol is distinct from
       'ap_mobile_counts_venue_insert PERMISSIVE {authenticated} INSERT null ' || v_tagged || '; '
    || 'ap_mobile_counts_venue_read PERMISSIVE {authenticated} SELECT ' || v_work || ' null; '
    || 'ap_mobile_counts_venue_update PERMISSIVE {authenticated} UPDATE ' || v_work || ' ' || v_tagged then
    raise exception 'ROLLBACK NOT RUN: the policies on ap_mobile_counts are not the three B5.4 left. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_pol, 'none');
  end if;
  if v_acl is not null then
    raise exception 'ROLLBACK NOT RUN: ap_mobile_counts has grants B5.4 did not leave: %. Nothing was changed. Send this message to Claude.', v_acl;
  end if;
  if v_auth is distinct from 'INSERT,SELECT,UPDATE' then
    raise exception 'ROLLBACK NOT RUN: authenticated holds % on ap_mobile_counts; B5.4 left exactly INSERT,SELECT,UPDATE. Nothing was changed. Send this message to Claude.', coalesce(v_auth, 'nothing');
  end if;
  if not v_rls then
    raise exception 'ROLLBACK NOT RUN: RLS is OFF on ap_mobile_counts, which B5.4 never does. Nothing was changed. Send this message to Claude.';
  end if;
  if not v_may then
    raise exception 'ROLLBACK NOT RUN: ap_mobile_counts belongs to %, and this editor runs as %, which may not change it. Nothing was changed. Send this message to Claude.', v_owner, current_user;
  end if;
end
$guard$;

drop policy ap_mobile_counts_venue_read on public.ap_mobile_counts;
drop policy ap_mobile_counts_venue_insert on public.ap_mobile_counts;
drop policy ap_mobile_counts_venue_update on public.ap_mobile_counts;
create policy "allow all" on public.ap_mobile_counts
  as permissive for all to public using (true) with check (true);
grant select, insert, update, delete, truncate, references, trigger on table public.ap_mobile_counts to anon;
grant delete, truncate, references, trigger on table public.ap_mobile_counts to authenticated;
do $maintain$
begin
  -- MAINTAIN exists from Postgres 17; written as text so an older server never has to read it.
  if current_setting('server_version_num')::int >= 170000 then
    execute 'grant maintain on table public.ap_mobile_counts to anon, authenticated';
  end if;
end
$maintain$;

-- Prove it is back to the state the lock's guard required, before committing.
do $check$
declare
  v_t     regclass := to_regclass('public.ap_mobile_counts');
  v_want  text := 'DELETE,INSERT,'
                  || case when current_setting('server_version_num')::int >= 170000 then 'MAINTAIN,' else '' end
                  || 'REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE';
  v_pol   text;
  v_anon  text;
  v_auth  text;
  v_by    text;
  v_owner text;
  v_more  integer;
begin
  select string_agg(policyname || ' ' || permissive || ' ' || roles::text || ' ' || cmd || ' '
                    || coalesce(qual, 'null') || ' ' || coalesce(with_check, 'null'), '; ')
    into v_pol
    from pg_policies where schemaname = 'public' and tablename = 'ap_mobile_counts';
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
  if v_pol is distinct from 'allow all PERMISSIVE {public} ALL true true'
     or v_anon is distinct from v_want or v_auth is distinct from v_want or v_by is distinct from v_owner
     or v_more > 0 then
    raise exception 'ROLLBACK NOT RUN: the result was not the pre-B5.4 state (policy: %; anon: %; authenticated: %; granted by %). Nothing was changed. Send this message to Claude.',
      coalesce(v_pol, 'none'), coalesce(v_anon, 'none'), coalesce(v_auth, 'none'), coalesce(v_by, 'nobody');
  end if;
end
$check$;

commit;

notify pgrst, 'reload schema';

-- Expected: result = B5.4 rolled back · policy = allow all PERMISSIVE {public} ALL true true ·
--           anon_privileges = authenticated_privileges = DELETE,INSERT,(MAINTAIN,)REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE ·
--           rows = what the table held (2 on 15 Dec 2026, plus any count synced since)
select 'B5.4 rolled back'                                                                   as result,
       (select string_agg(policyname || ' ' || permissive || ' ' || roles::text || ' ' || cmd || ' '
                          || coalesce(qual, 'null') || ' ' || coalesce(with_check, 'null'), '; ')
          from pg_policies where schemaname = 'public' and tablename = 'ap_mobile_counts')   as policy,
       (select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
          from pg_class c cross join lateral aclexplode(c.relacl) a
         where c.oid = 'public.ap_mobile_counts'::regclass and a.grantee = to_regrole('anon')::oid) as anon_privileges,
       (select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
          from pg_class c cross join lateral aclexplode(c.relacl) a
         where c.oid = 'public.ap_mobile_counts'::regclass and a.grantee = to_regrole('authenticated')::oid)
                                                                                            as authenticated_privileges,
       (select count(*) from public.ap_mobile_counts)                                       as rows;
