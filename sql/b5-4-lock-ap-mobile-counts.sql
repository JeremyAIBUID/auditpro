-- =====================================================================================
-- B5.4 — LOCK ap_mobile_counts (per venue: can_work)           sql/b5-4-lock-ap-mobile-counts.sql
-- Jeremyaibuild (repo: auditpro) · written 2026-12-16 · needs B1 and r105's SQL applied, B4 live,
-- desktop r106, and phone r105 on every phone in use. B5.1–B5.3 are live; this file does not
-- depend on them.
-- Why: docs/auth-design.md §3 (ap_mobile_counts, as amended by Jeremy on 16 Dec 2026), §4 (B5.4 and
--      "Before B5.4"), §6 notes 1, 2, 4, 6 and 7.
--
-- HOW TO RUN: Supabase dashboard → SQL Editor → New query → paste this WHOLE file → Run.
-- Supabase may warn that the query has destructive operations (it drops one policy): expected
-- for THIS file; confirm. It is one transaction: it either all lands or none of it does.
--   SUCCESS = one result row reading "B5.4 ap_mobile_counts locked".
--   FAILURE = a red error message starting "B5.4 NOT APPLIED". NOTHING was changed. Do not run
--             the rollback. Send the message to Claude.
-- Then run sql/b5-4-verify.sql. Undo (only if told to): sql/b5-4-rollback.sql.
-- =====================================================================================
--
-- WHAT THIS DOES (only to public.ap_mobile_counts)
--   1. Drops the allow-all policy "allow all" (FOR ALL TO public USING (true) WITH CHECK (true)).
--   2. REVOKE ALL from anon: SELECT, INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER, and
--      MAINTAIN on Postgres 17+. The publishable key alone now gets "permission denied".
--   3. authenticated keeps only what the apps use: SELECT (the desktop's Import by code and the
--      backup), INSERT and UPDATE (the phone's Accept & sync: an insert, and on a duplicate code an
--      update of this count's own row). DELETE, TRUNCATE, REFERENCES, TRIGGER and MAINTAIN are
--      revoked. TRUNCATE is not governed by RLS (§6 note 1), so the revoke is what stops it.
--      Neither app deletes a count (Jeremy deletes test rows in the Table Editor, which this does
--      not affect).
--   4. Adds THREE policies, all TO authenticated, each calling B1's helper private.can_work():
--        ap_mobile_counts_venue_read    FOR SELECT  USING      (private.can_work(client_slug))
--        ap_mobile_counts_venue_insert  FOR INSERT  WITH CHECK (client_slug is not null and private.can_work(client_slug))
--        ap_mobile_counts_venue_update  FOR UPDATE  USING      (private.can_work(client_slug))
--                                                   WITH CHECK (client_slug is not null and private.can_work(client_slug))
--      can_work says yes to the owner for every venue, and to an auditor for their own venue only.
--      So the owner reads and syncs every venue's counts; an auditor only their venue's. A login
--      that is neither (an auditor of another venue, a client member, a login with no profile)
--      sees no count, and its sync is refused ("permission denied", HTTP 403: the phone says "the
--      server refused it" and the count stays on the phone; nobody is signed out).
--      Two choices beyond §3 as first written, decided by Jeremy on 16 Dec 2026:
--        - no DELETE policy, and DELETE revoked: a count row is the only copy of a count as it
--          was counted, so no login deletes one through the API, the owner's included;
--        - an update must leave the row tagged: can_work(NULL) is true for the owner, so without
--          "client_slug is not null" the owner could untag a count, and an untagged count can no
--          longer be imported anywhere (r105). No app sends client_slug in an update.
--      A venue delete still untags that venue's counts: the foreign key's ON DELETE SET NULL is
--      carried out by the database itself, which row security does not apply to (tested).
--
-- WHY THIS IS SAFE (measured 15–16 Dec 2026, docs/auth-design.md §4 "B5.4")
--   - Exactly four request shapes reach the table, derived from the real code of desktop r106 and
--     phone r105, each carrying the signed-in login's token: the phone's INSERT (?select=code,count_id)
--     and its PATCH by count_id AND client_slug; the desktop's Import by code (GET by code AND
--     client_slug) and its backup (GET ?order=id.asc, owner only). The Worker does not touch it.
--   - Every phone in use is on r105 (Jeremy, 16 Dec 2026: only his phone has ever counted for 1 Up).
--     r105 tags every count, and never sends client_slug or count_id in an update.
--   - The only login is the owner's (B1: owner_logins 1), so nothing either app does changes for it.
--   - 2 rows (read 15 Dec 2026), both tagged 1 Up Sports Bar; none untagged. The rows are not touched.
--
-- WHAT THIS DOES NOT TOUCH (sql/b5-4-verify.sql checks each one)
--   - The rows, the columns, the primary key, UNIQUE (code), UNIQUE (count_id), the client_slug
--     foreign key (ON UPDATE CASCADE, ON DELETE SET NULL) and its index, RLS itself (stays on).
--   - service_role (the secret key, which bypasses RLS) and the table owner.
--   - The counter behind ap_mobile_counts.id: a new count still draws its id from it. The REST API
--     cannot reach a sequence.
--   - The helpers and the two auth tables (B1), ap_products (B5.1), ap_batches (B5.2),
--     ap_master_products (B5.3), and the two tables still open: ap_audit_sessions and ap_clients
--     (B5.5, B5.6). Storage is untouched.
--
-- THE GUARD refuses (changing nothing) unless:
--   - ap_mobile_counts is EXACTLY as B1 recorded it on 24 Nov 2026: RLS on; one policy, "allow all",
--     PERMISSIVE, {public}, ALL, true, true; anon and authenticated each hold exactly the 7
--     privileges (plus MAINTAIN on Postgres 17+), granted by the owner, without grant option;
--     nothing granted to PUBLIC or on single columns. That is what sql/b5-4-rollback.sql restores.
--   - client_slug is there with B1's foreign key (ON UPDATE CASCADE ON DELETE SET NULL), and
--     count_id is there (r105's SQL).
--   - private.can_work(text) exists, is SECURITY DEFINER, and authenticated may run it (B1).
--   - at least one login is marked owner in ap_profiles, so the lock cannot shut everyone out.
-- =====================================================================================

begin;

-- ── 0. Guard: refuse to run twice, or against a state the rollback could not restore ─────────
do $guard$
declare
  v_t          regclass := to_regclass('public.ap_mobile_counts');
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
  v_fk         text;
  v_slug_type  text;
  v_id_type    text;
begin
  if v_t is null then
    raise exception 'B5.4 NOT APPLIED: public.ap_mobile_counts does not exist — wrong project? Nothing was changed.';
  end if;

  if exists (select 1 from pg_policies
              where schemaname = 'public' and tablename = 'ap_mobile_counts'
                and policyname in ('ap_mobile_counts_venue_read', 'ap_mobile_counts_venue_insert',
                                   'ap_mobile_counts_venue_update')) then
    raise exception 'B5.4 NOT APPLIED: ap_mobile_counts already has a B5.4 policy, so B5.4 has probably been run already. Nothing was changed. Run sql/b5-4-verify.sql to check.';
  end if;

  select pg_get_userbyid(c.relowner), pg_has_role(current_user, c.relowner, 'MEMBER'), c.relrowsecurity
    into v_owner, v_may, v_rls
    from pg_class c where c.oid = v_t;

  select string_agg(policyname || ' ' || permissive || ' ' || roles::text || ' ' || cmd || ' '
                    || coalesce(qual, 'null') || ' ' || coalesce(with_check, 'null'), '; '
                    order by policyname collate "C")
    into v_pol
    from pg_policies where schemaname = 'public' and tablename = 'ap_mobile_counts';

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
    raise exception 'B5.4 NOT APPLIED: ap_mobile_counts belongs to %, and this editor runs as %, which may not change it. Nothing was changed. Send this message to Claude.', v_owner, current_user;
  end if;
  if not v_rls then
    raise exception 'B5.4 NOT APPLIED: RLS is OFF on ap_mobile_counts; B1 recorded it ON. Nothing was changed. Send this message to Claude.';
  end if;
  if v_pol is distinct from 'allow all PERMISSIVE {public} ALL true true' then
    raise exception 'B5.4 NOT APPLIED: the policies on ap_mobile_counts are not the one allow-all policy B1 recorded. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_pol, 'none');
  end if;

  v_want := 'DELETE,INSERT,' || case when v_pg17 then 'MAINTAIN,' else '' end
            || 'REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE';
  if v_anon is distinct from v_want or v_auth is distinct from v_want then
    raise exception 'B5.4 NOT APPLIED: expected anon and authenticated to hold % on ap_mobile_counts. Found anon: %; authenticated: %. Nothing was changed. Send this message to Claude.',
      v_want, coalesce(v_anon, 'none'), coalesce(v_auth, 'none');
  end if;
  if v_grantors is distinct from v_owner then
    raise exception 'B5.4 NOT APPLIED: the anon / authenticated privileges on ap_mobile_counts were granted by %, not by the owner %. Nothing was changed. Send this message to Claude.', v_grantors, v_owner;
  end if;
  if v_grantable then
    raise exception 'B5.4 NOT APPLIED: anon, authenticated or PUBLIC holds a privilege on ap_mobile_counts WITH GRANT OPTION. Nothing was changed. Send this message to Claude.';
  end if;
  if v_public > 0 then
    raise exception 'B5.4 NOT APPLIED: PUBLIC holds % privilege(s) on ap_mobile_counts; B1 recorded none. Nothing was changed. Send this message to Claude.', v_public;
  end if;
  if v_cols > 0 then
    raise exception 'B5.4 NOT APPLIED: anon, authenticated or PUBLIC holds % column-level privilege(s) on ap_mobile_counts; B1 recorded none. Nothing was changed. Send this message to Claude.', v_cols;
  end if;

  -- The columns the policies and the phone depend on: B1's venue tag (with its foreign key, which is
  -- what untags a deleted venue's counts) and r105's count identity.
  select format_type(att.atttypid, att.atttypmod) into v_slug_type
    from pg_attribute att where att.attrelid = v_t and att.attname = 'client_slug' and not att.attisdropped;
  select format_type(att.atttypid, att.atttypmod) into v_id_type
    from pg_attribute att where att.attrelid = v_t and att.attname = 'count_id' and not att.attisdropped;
  select replace(pg_get_constraintdef(co.oid), 'public.', '') into v_fk
    from pg_constraint co where co.conrelid = v_t and co.conname = 'ap_mobile_counts_client_slug_fkey';
  if v_slug_type is distinct from 'text'
     or v_fk is distinct from 'FOREIGN KEY (client_slug) REFERENCES ap_clients(slug) ON UPDATE CASCADE ON DELETE SET NULL' then
    raise exception 'B5.4 NOT APPLIED: ap_mobile_counts.client_slug or its foreign key is not as B1 created it (column: %; key: %). Nothing was changed. Send this message to Claude.',
      coalesce(v_slug_type, 'missing'), coalesce(v_fk, 'missing');
  end if;
  if v_id_type is distinct from 'uuid' then
    raise exception 'B5.4 NOT APPLIED: ap_mobile_counts.count_id is missing (found: %), so sql/r105-count-id.sql has not been run, and an r105 phone cannot sync. Nothing was changed. Send this message to Claude.', coalesce(v_id_type, 'no column');
  end if;

  -- The helper the new policies call (B1), and that a signed-in login may actually call it.
  if v_fn is null or not (select p.prosecdef and p.prorettype = 'boolean'::regtype from pg_proc p where p.oid = v_fn) then
    raise exception 'B5.4 NOT APPLIED: private.can_work(text) is missing, or is not the SECURITY DEFINER boolean function B1 created. Nothing was changed. Send this message to Claude.';
  end if;
  if not (has_schema_privilege('authenticated', 'private', 'USAGE')
          and has_function_privilege('authenticated', v_fn, 'EXECUTE')) then
    raise exception 'B5.4 NOT APPLIED: authenticated may not run private.can_work(text), so the new policies would refuse every login, the owner included. Nothing was changed. Send this message to Claude.';
  end if;
  select count(*) into v_owners from public.ap_profiles where is_owner;
  if v_owners < 1 then
    raise exception 'B5.4 NOT APPLIED: no login is marked owner in ap_profiles, so nobody could sync or import a count after the lock. Nothing was changed. Send this message to Claude.';
  end if;
end
$guard$;

-- ── 1. The lock ───────────────────────────────────────────────────────────────────────────────
drop policy "allow all" on public.ap_mobile_counts;
revoke all on table public.ap_mobile_counts from anon;
revoke delete, truncate, references, trigger on table public.ap_mobile_counts from authenticated;
do $maintain$
begin
  -- MAINTAIN exists from Postgres 17; written as text so an older server never has to read it.
  if current_setting('server_version_num')::int >= 170000 then
    execute 'revoke maintain on table public.ap_mobile_counts from authenticated';
  end if;
end
$maintain$;

create policy ap_mobile_counts_venue_read on public.ap_mobile_counts
  as permissive for select to authenticated
  using (private.can_work(client_slug));
create policy ap_mobile_counts_venue_insert on public.ap_mobile_counts
  as permissive for insert to authenticated
  with check (client_slug is not null and private.can_work(client_slug));
create policy ap_mobile_counts_venue_update on public.ap_mobile_counts
  as permissive for update to authenticated
  using (private.can_work(client_slug))
  with check (client_slug is not null and private.can_work(client_slug));
comment on policy ap_mobile_counts_venue_read on public.ap_mobile_counts is
  'B5.4 — docs/auth-design.md §3: a count is read by the owner, or by an auditor of its venue (Import by code, the backup).';
comment on policy ap_mobile_counts_venue_insert on public.ap_mobile_counts is
  'B5.4 — docs/auth-design.md §3: a count is synced by the owner, or by an auditor of its venue, and must name its venue.';
comment on policy ap_mobile_counts_venue_update on public.ap_mobile_counts is
  'B5.4 — docs/auth-design.md §3: a re-sync updates a count of a venue the login works at, and the row must stay tagged (decided 16 Dec 2026).';

-- ── 2. Prove it before committing: any doubt rolls the whole file back ────────────────────────
do $check$
declare
  v_t      regclass := to_regclass('public.ap_mobile_counts');
  v_work   text     := 'private.can_work(client_slug)';                                   -- how Postgres prints
  v_tagged text     := '((client_slugisnotnull)andprivate.can_work(client_slug))';       -- the policies' tests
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
    raise exception 'B5.4 NOT APPLIED: RLS is not on for ap_mobile_counts. Nothing was changed. Send this message to Claude.';
  end if;

  -- Exactly the three B5.4 policies. Spaces and case are ignored, so the check does not depend on
  -- how this server lays out the expressions.
  select string_agg(policyname || ' ' || permissive || ' ' || roles::text || ' ' || cmd || ' '
                    || lower(regexp_replace(coalesce(qual, 'null'), '\s+', '', 'g')) || ' '
                    || lower(regexp_replace(coalesce(with_check, 'null'), '\s+', '', 'g')), '; '
                    order by policyname collate "C")
    into v_pol
    from pg_policies where schemaname = 'public' and tablename = 'ap_mobile_counts';
  if v_pol is distinct from
       'ap_mobile_counts_venue_insert PERMISSIVE {authenticated} INSERT null ' || v_tagged || '; '
    || 'ap_mobile_counts_venue_read PERMISSIVE {authenticated} SELECT ' || v_work || ' null; '
    || 'ap_mobile_counts_venue_update PERMISSIVE {authenticated} UPDATE ' || v_work || ' ' || v_tagged then
    raise exception 'B5.4 NOT APPLIED: the policies on ap_mobile_counts are not the three B5.4 policies. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_pol, 'none');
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
    raise exception 'B5.4 NOT APPLIED: still granted on ap_mobile_counts: %. Nothing was changed. Send this message to Claude.', v_left;
  end if;

  -- authenticated: exactly INSERT, SELECT, UPDATE, granted by the owner, without grant option.
  select string_agg(a.privilege_type || case when a.is_grantable then ' WITH GRANT OPTION' else '' end
                    || case when pg_get_userbyid(a.grantor) <> v_owner then ' by ' || pg_get_userbyid(a.grantor) else '' end,
                    ',' order by a.privilege_type collate "C")
    into v_auth
    from (select (aclexplode(relacl)).* from pg_class where oid = v_t) a
   where a.grantee = to_regrole('authenticated')::oid;
  if v_auth is distinct from 'INSERT,SELECT,UPDATE' then
    raise exception 'B5.4 NOT APPLIED: authenticated should hold exactly INSERT,SELECT,UPDATE on ap_mobile_counts (granted by the owner). Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_auth, 'none');
  end if;

  -- And what each role can actually do, including through any role it is a member of.
  foreach v_role in array array['anon', 'authenticated'] loop
    foreach v_priv in array array['SELECT', 'INSERT', 'UPDATE', 'DELETE', 'TRUNCATE', 'REFERENCES', 'TRIGGER'] loop
      v_yes := has_table_privilege(v_role, v_t, v_priv)
               or (v_priv in ('SELECT', 'INSERT', 'UPDATE', 'REFERENCES') and has_any_column_privilege(v_role, v_t, v_priv));
      if v_yes is distinct from (v_role = 'authenticated' and v_priv in ('SELECT', 'INSERT', 'UPDATE')) then
        raise exception 'B5.4 NOT APPLIED: % % % on ap_mobile_counts, which B5.4 does not intend. Nothing was changed. Send this message to Claude.',
          v_role, case when v_yes then 'can still' else 'cannot' end, v_priv;
      end if;
    end loop;
    if current_setting('server_version_num')::int >= 170000 and has_table_privilege(v_role, v_t, 'MAINTAIN') then
      raise exception 'B5.4 NOT APPLIED: % still holds MAINTAIN on ap_mobile_counts. Nothing was changed. Send this message to Claude.', v_role;
    end if;
  end loop;
end
$check$;

commit;

-- Harmless: the REST API checks privileges on every request anyway; this just refreshes its cache now.
notify pgrst, 'reload schema';

-- ── The one result row you should see ─────────────────────────────────────────────────────────
-- Expected: result = B5.4 ap_mobile_counts locked · rows = 2 (or more, if counts were synced since
--           15 Dec 2026) · untagged = 0 (counts no venue can import; only the owner sees them) ·
--           policies = ap_mobile_counts_venue_insert (INSERT); ap_mobile_counts_venue_read (SELECT);
--           ap_mobile_counts_venue_update (UPDATE) · rls = on · anon_privileges = none ·
--           authenticated_privileges = INSERT,SELECT,UPDATE · owner_logins = 1
select 'B5.4 ap_mobile_counts locked'                                                       as result,
       (select count(*) from public.ap_mobile_counts)                                       as rows,
       (select count(*) from public.ap_mobile_counts where client_slug is null)             as untagged,
       (select string_agg(policyname || ' (' || cmd || ')', '; ' order by policyname collate "C")
          from pg_policies where schemaname = 'public' and tablename = 'ap_mobile_counts')  as policies,
       (select case when relrowsecurity then 'on' else 'OFF' end
          from pg_class where oid = 'public.ap_mobile_counts'::regclass)                   as rls,
       coalesce((select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
                   from pg_class c cross join lateral aclexplode(c.relacl) a
                  where c.oid = 'public.ap_mobile_counts'::regclass and a.grantee = to_regrole('anon')::oid), 'none')
                                                                                            as anon_privileges,
       coalesce((select string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
                   from pg_class c cross join lateral aclexplode(c.relacl) a
                  where c.oid = 'public.ap_mobile_counts'::regclass and a.grantee = to_regrole('authenticated')::oid), 'none')
                                                                                            as authenticated_privileges,
       (select count(*) from public.ap_profiles where is_owner)                             as owner_logins;
