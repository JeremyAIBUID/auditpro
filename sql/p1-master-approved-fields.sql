-- =====================================================================================
-- P1 — THE MASTER LIST KEEPS APPROVED FIELDS ONLY              sql/p1-master-approved-fields.sql
-- Jeremyaibuild (repo: auditpro) · written 2026-12-28 · pre-invite job 1 · needs B5.3 live.
-- Why: docs/auth-design.md §4 "P1". Every auditor, at any venue, can read every master row (B5.3), and
-- the desktop used to save the WHOLE product there: cost, price history, sell price, supplier.
-- The rule (decided by Jeremy, 28 Dec 2026): no venue's prices or suppliers reach another venue or
-- the shared master.
--
-- BEFORE YOU RUN IT: download a backup (desktop → Finalise audit → Download backup) and keep it. This
-- file REMOVES fields from the master list for good. sql/p1-rollback.sql does NOT bring them back:
-- only that backup holds them.
--
-- HOW TO RUN: Supabase dashboard → SQL Editor → New query → paste this WHOLE file → Run.
-- Supabase may warn that the query has destructive operations: expected for THIS file; confirm.
-- It is one transaction: it either all lands or none of it does.
--   SUCCESS = one result row reading "P1 master list keeps approved fields only".
--   FAILURE = a red error message starting "P1 NOT APPLIED". NOTHING was changed. Do not run the
--             rollback. Send the message to Claude.
-- Then run sql/p1-verify.sql. Undo (only if told to): sql/p1-rollback.sql.
-- =====================================================================================
--
-- WHAT THIS DOES (only to public.ap_master_products, plus one new function in schema private)
--   1. Adds a trigger, ap_master_products_approved_only (BEFORE INSERT OR UPDATE, FOR EACH ROW), and
--      its function private.ap_master_products_approved_only() (SECURITY INVOKER, empty search_path).
--      It keeps these 17 keys of data and silently drops every other one:
--        n, name, cat, subcat, barcode, barcodes, caseBarcode, unitVol, vol, fullMl, serveVol, serves,
--        tareG, fullG, density, soldAs, caseSize
--      It is an APPROVED list: a field invented later is dropped until it is added here AND to
--      MASTER_FIELDS in index.html (the same list; the desktop, since r107, already sends only these).
--      Dropping is silent on purpose: a desktop tab still on r106 saves the whole product, and its
--      save must land, not fail. A data value that is not a JSON object is refused (no app sends one).
--      It applies to EVERY write: the apps, the Table Editor, the SQL Editor, the secret key, and a
--      restore of an old backup.
--   2. Re-saves every existing row through that trigger, so the fields already there go too.
--
-- WHAT IT DOES NOT TOUCH (sql/p1-verify.sql checks)
--   - The approved fields' values, the ids, slugs and updated_at of every row (compared before and
--     after, inside the transaction), the number of rows, the three B5.3 policies, the grants, RLS.
--   - ap_clients: every venue keeps its own costs, prices, suppliers and history.
--   - It looks at the top level of data only. barcodes and serves are lists the app fills with codes
--     and with {name, ml}.
--
-- THE GUARD refuses (changing nothing) unless the table is as B5.3 left it (RLS on, its three policies,
-- nothing for anon or PUBLIC, INSERT,SELECT,UPDATE for authenticated), has no trigger of its own, data
-- is jsonb, every row's data is a JSON object, and the P1 function does not exist yet. It also refuses
-- unless master holds what the live check of 28 Dec 2026 found: at least 66 rows, and each field in
-- exactly as many rows as then. (So do not add products on the desktop between that check and this
-- run. Editing a price in a venue does not matter.) A master with nothing left to remove is accepted,
-- so P1 can be run again after its rollback.
-- =====================================================================================

begin;

-- Nobody saves a master product between the two comparisons below (reads carry on).
lock table public.ap_master_products in share row exclusive mode;

-- ── 0. Guard ──────────────────────────────────────────────────────────────────────────────────
do $guard$
declare
  v_t       regclass := to_regclass('public.ap_master_products');
  v_owner_  text := '(selectprivate.is_owner()asis_owner)';       -- how Postgres prints
  v_staff_  text := '(selectprivate.is_staff()asis_staff)';       -- the policies' tests
  v_owner   text;
  v_may     boolean;
  v_rls     boolean;
  v_pol     text;
  v_left    text;
  v_auth    text;
  v_trg     text;
  v_type    text;
  v_bad     bigint;
  v_rows    bigint;
  v_extra   bigint;
  v_found   text;
  v_want    text := '_userAdded 4, barcode 66, barcodes 11, caseBarcode 53, caseSize 53, cat 66, cost 57, costHistory 53, costPrice 57, costPriceExGST 53, density 66, fullG 57, fullMl 4, idealGP 57, lastCount 4, n 66, name 66, par 56, parunit 56, pc 57, pcv 57, sell 57, sellPrice 57, serveVol 66, serves 10, soldAs 57, subcat 66, supplier 53, supplierCode 53, tareG 66, unitVol 66, vol 4';
begin
  if to_regprocedure('private.ap_master_products_approved_only()') is not null then
    raise exception 'P1 NOT APPLIED: private.ap_master_products_approved_only() exists, so P1 has probably been run already. Nothing was changed. Run sql/p1-verify.sql to check.';
  end if;
  select pg_get_userbyid(relowner), pg_has_role(current_user, relowner, 'MEMBER'), relrowsecurity
    into v_owner, v_may, v_rls from pg_class where oid = v_t;
  if not v_may then
    raise exception 'P1 NOT APPLIED: ap_master_products belongs to %, and this editor runs as %, which may not change it. Nothing was changed. Send this message to Claude.', v_owner, current_user;
  end if;
  if not v_rls then
    raise exception 'P1 NOT APPLIED: RLS is OFF on ap_master_products; B5.3 left it ON. Nothing was changed. Send this message to Claude.';
  end if;
  select string_agg(policyname || ' ' || permissive || ' ' || roles::text || ' ' || cmd || ' '
                    || lower(regexp_replace(coalesce(qual, 'null'), '\s+', '', 'g')) || ' '
                    || lower(regexp_replace(coalesce(with_check, 'null'), '\s+', '', 'g')), '; '
                    order by policyname collate "C")
    into v_pol
    from pg_policies where schemaname = 'public' and tablename = 'ap_master_products';
  if v_pol is distinct from
       'ap_master_products_owner_insert PERMISSIVE {authenticated} INSERT null ' || v_owner_ || '; '
    || 'ap_master_products_owner_update PERMISSIVE {authenticated} UPDATE ' || v_owner_ || ' ' || v_owner_ || '; '
    || 'ap_master_products_staff_read PERMISSIVE {authenticated} SELECT ' || v_staff_ || ' null' then
    raise exception 'P1 NOT APPLIED: the policies on ap_master_products are not the three B5.3 left. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_pol, 'none');
  end if;
  select string_agg(case when a.grantee = 0 then 'PUBLIC' else pg_get_userbyid(a.grantee) end || ' ' || a.privilege_type, ', ')
           filter (where a.grantee in (to_regrole('anon')::oid, 0::oid)),
         string_agg(a.privilege_type, ',' order by a.privilege_type collate "C")
           filter (where a.grantee = to_regrole('authenticated')::oid)
    into v_left, v_auth
    from pg_class c cross join lateral aclexplode(c.relacl) a where c.oid = v_t;
  if v_left is not null or v_auth is distinct from 'INSERT,SELECT,UPDATE' then
    raise exception 'P1 NOT APPLIED: the grants on ap_master_products are not what B5.3 left (anon / PUBLIC: %; authenticated: %). Nothing was changed. Send this message to Claude.', coalesce(v_left, 'none'), coalesce(v_auth, 'none');
  end if;
  select string_agg(tgname, ', ' order by tgname collate "C") into v_trg
    from pg_trigger where tgrelid = v_t and not tgisinternal;
  if v_trg is not null then
    raise exception 'P1 NOT APPLIED: ap_master_products has a trigger P1 did not expect: %. Nothing was changed. Send this message to Claude.', v_trg;
  end if;
  select format_type(atttypid, atttypmod) into v_type
    from pg_attribute where attrelid = v_t and attname = 'data' and not attisdropped;
  if v_type is distinct from 'jsonb' then
    raise exception 'P1 NOT APPLIED: ap_master_products.data is %, not jsonb. Nothing was changed. Send this message to Claude.', coalesce(v_type, 'missing');
  end if;
  select count(*) into v_bad from public.ap_master_products where data is null or jsonb_typeof(data) <> 'object';
  if v_bad > 0 then
    raise exception 'P1 NOT APPLIED: % master row(s) hold something other than a JSON object. Nothing was changed. Send this message to Claude.', v_bad;
  end if;
  select count(*) into v_rows from public.ap_master_products;
  if v_rows < 66 then
    raise exception 'P1 NOT APPLIED: master has % rows; the live check of 28 Dec 2026 found 66, and nothing deletes them. Nothing was changed. Send this message to Claude.', v_rows;
  end if;
  select string_agg(x.key || ' ' || x.n, ', ' order by x.key collate "C"),
         count(*) filter (where x.key <> all (array['n', 'name', 'cat', 'subcat', 'barcode', 'barcodes', 'caseBarcode', 'unitVol', 'vol',
                               'fullMl', 'serveVol', 'serves', 'tareG', 'fullG', 'density', 'soldAs', 'caseSize']))
    into v_found, v_extra
    from (select e.key, count(*) as n
            from public.ap_master_products t cross join lateral jsonb_each(t.data) e group by e.key) x;
  if v_extra > 0 and v_found is distinct from v_want then
    raise exception 'P1 NOT APPLIED: the fields in master are not what the live check of 28 Dec 2026 found (a product added since then would do this). Expected: %. Found: %. Nothing was changed. Send this message to Claude.', v_want, v_found;
  end if;
end
$guard$;

-- ── 1. What is there now, for the proof and the result row (settings of this session, not a table) ─
select set_config('p1.before', (
         select count(*) || ':' || md5(coalesce(string_agg(concat_ws('|', t.id, t.slug, t.updated_at,
                  (select jsonb_object_agg(e.key, e.value) from jsonb_each(t.data) e
                    where e.key = any (array['n', 'name', 'cat', 'subcat', 'barcode', 'barcodes', 'caseBarcode', 'unitVol', 'vol',
                          'fullMl', 'serveVol', 'serves', 'tareG', 'fullG', 'density', 'soldAs', 'caseSize']))), E'\n' order by t.id), ''))
           from public.ap_master_products t), false),
       set_config('p1.removed', coalesce((
         select string_agg(x.key || ' ' || x.n || '/' || x.filled, ', ' order by x.key collate "C")
           from (select e.key, count(*) as n,
                        count(*) filter (where case when e.key = 'costHistory' then jsonb_path_exists(e.value, '$[*] ? (@.price > 0)')
                                                    else e.value::text not in ('0', '""', 'null', '[]', '"—"', '"$0.00"') end) as filled
                   from public.ap_master_products t cross join lateral jsonb_each(t.data) e
                  where e.key <> all (array['n', 'name', 'cat', 'subcat', 'barcode', 'barcodes', 'caseBarcode', 'unitVol', 'vol',
                          'fullMl', 'serveVol', 'serves', 'tareG', 'fullG', 'density', 'soldAs', 'caseSize'])
                  group by e.key) x), 'nothing'), false),
       set_config('p1.priced', (
         select count(*)::text from public.ap_master_products t
          where jsonb_path_exists(t.data, '$.costPrice ? (@ > 0)')
             or jsonb_path_exists(t.data, '$.costHistory[*].price ? (@ > 0)')
             or coalesce(t.data ->> 'supplier', '') <> ''), false);

-- ── 2. The trigger ────────────────────────────────────────────────────────────────────────────
create function private.ap_master_products_approved_only()
  returns trigger
  language plpgsql
  set search_path = ''
as $fn$
begin
  if new.data is null or jsonb_typeof(new.data) <> 'object' then
    raise exception 'P1: a master product must be a JSON object'
      using errcode = '23514';
  end if;
  select coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb)
    into new.data
    from jsonb_each(new.data) e
   where e.key = any (
      array['n', 'name', 'cat', 'subcat', 'barcode', 'barcodes', 'caseBarcode', 'unitVol', 'vol',
            'fullMl', 'serveVol', 'serves', 'tareG', 'fullG', 'density', 'soldAs', 'caseSize']);
  return new;
end
$fn$;
-- Nobody calls a trigger function; the trigger runs it without asking.
revoke all on function private.ap_master_products_approved_only() from public, anon, authenticated, service_role;
comment on function private.ap_master_products_approved_only() is
  'P1 — keeps only the approved fields of a master product (decided by Jeremy, 28 Dec 2026). The same list as MASTER_FIELDS in index.html.';
create trigger ap_master_products_approved_only
  before insert or update on public.ap_master_products
  for each row execute function private.ap_master_products_approved_only();
comment on trigger ap_master_products_approved_only on public.ap_master_products is
  'P1 — no venue''s prices or suppliers reach the shared master. Applies to every write, the Table Editor and a restored backup included.';

-- ── 3. Clean the rows already there: each one is re-saved as it is, and the trigger strips it ─────
update public.ap_master_products set data = data;

-- ── 4. Prove it before committing: any doubt rolls the whole file back ────────────────────────
do $check$
declare
  v_t      regclass := to_regclass('public.ap_master_products');
  v_f      regprocedure := to_regprocedure('private.ap_master_products_approved_only()');
  v_ok     text[] := array['n', 'name', 'cat', 'subcat', 'barcode', 'barcodes', 'caseBarcode', 'unitVol', 'vol',
                        'fullMl', 'serveVol', 'serves', 'tareG', 'fullG', 'density', 'soldAs', 'caseSize'];
  v_full   jsonb;
  v_want   jsonb;
  v_got    jsonb;
  v_got2   jsonb;
  v_left   text;
  v_after  text;
  v_trg    text;
begin
  select string_agg(distinct e.key, ', ') into v_left
    from public.ap_master_products t cross join lateral jsonb_each(t.data) e where e.key <> all (v_ok);
  if v_left is not null then
    raise exception 'P1 NOT APPLIED: master rows still hold %. Nothing was changed. Send this message to Claude.', v_left;
  end if;

  select count(*) || ':' || md5(coalesce(string_agg(concat_ws('|', t.id, t.slug, t.updated_at,
           (select jsonb_object_agg(e.key, e.value) from jsonb_each(t.data) e)), E'\n' order by t.id), ''))
    into v_after from public.ap_master_products t;
  if v_after is distinct from current_setting('p1.before', true) then
    raise exception 'P1 NOT APPLIED: an approved field, id, slug or date changed, or a row went missing. Nothing was changed. Send this message to Claude.';
  end if;

  select string_agg(replace(pg_get_triggerdef(oid), 'public.', '') || ' [' || tgenabled::text || ']', '; ')
    into v_trg from pg_trigger where tgrelid = v_t and not tgisinternal;
  if v_trg is distinct from
       'CREATE TRIGGER ap_master_products_approved_only BEFORE INSERT OR UPDATE ON ap_master_products FOR EACH ROW EXECUTE FUNCTION private.ap_master_products_approved_only() [O]' then
    raise exception 'P1 NOT APPLIED: the triggers on ap_master_products are not the one P1 adds. Found: %. Nothing was changed. Send this message to Claude.', coalesce(v_trg, 'none');
  end if;
  if v_f is null or not coalesce((select not p.prosecdef and p.proconfig @> array['search_path=""'] from pg_proc p where p.oid = v_f), false)
     or has_function_privilege('anon', v_f, 'EXECUTE') or has_function_privilege('authenticated', v_f, 'EXECUTE')
     or has_function_privilege('service_role', v_f, 'EXECUTE') then
    raise exception 'P1 NOT APPLIED: private.ap_master_products_approved_only() is not as P1 creates it. Nothing was changed. Send this message to Claude.';
  end if;

  -- A real insert, update and insert-or-update with every approved field and a set of others, then undone.
  -- The id is given, so the table's counter does not move.
  select jsonb_object_agg(k, to_jsonb('v ' || k)) into v_want from unnest(v_ok) k;
  v_full := v_want || '{"costPrice": 9, "costPriceExGST": 8, "cost": "$9.00", "costHistory": [{"price": 9}], "sellPrice": 5, "sell": "$5", "idealGP": 72, "pc": "1%", "pcv": "x", "supplier": "S", "supplierCode": "1", "supplierCodeFrom": "S", "invoiceName": "I", "par": "1", "parunit": "Bottles", "noCostPrice": true, "lastCount": 1, "_userAdded": true, "serveVolGuessed": true, "some_future_field": 1}'::jsonb;
  begin
    insert into public.ap_master_products (id, slug, data) overriding system value
      values (-1, 'p1_probe_row', v_full) returning data into v_got;
    update public.ap_master_products set data = v_full where id = -1 returning data into v_got2;
    if v_got2 is distinct from v_want then v_got := v_got2; end if;
    insert into public.ap_master_products (id, slug, data) overriding system value
      values (-1, 'p1_probe_row', v_full) on conflict (slug) do update set data = excluded.data returning data into v_got2;
    if v_got2 is distinct from v_want then v_got := v_got2; end if;
    raise exception using errcode = 'P0001', message = 'p1_probe_undo';
  exception when raise_exception then
    if sqlerrm <> 'p1_probe_undo' then raise; end if;
  end;
  if v_got is distinct from v_want then
    raise exception 'P1 NOT APPLIED: a test save was not reduced to the approved fields. It kept: %. Nothing was changed. Send this message to Claude.', v_got;
  end if;
  if exists (select 1 from public.ap_master_products where slug = 'p1_probe_row') then
    raise exception 'P1 NOT APPLIED: the test row was not removed. Nothing was changed. Send this message to Claude.';
  end if;
end
$check$;

commit;

notify pgrst, 'reload schema';

-- ── The one result row you should see ─────────────────────────────────────────────────────────
-- Expected: result = P1 master list keeps approved fields only · rows = 66 ·
--           fields_removed (rows that had the field / rows with a real value in it; the first number is
--           what the guard insisted on, the second may differ a little and is only for information) =
--             _userAdded 4/4, cost 57/16, costHistory 53/10, costPrice 57/10, costPriceExGST 53/10, idealGP 57/57, lastCount 4/0, par 56/3, parunit 56/56, pc 57/15, pcv 57/57, sell 57/12, sellPrice 57/0, supplier 53/10, supplierCode 53/0 ·
--           rows_that_had_a_price_or_supplier = 10 to 20 or so ·
--           fields_left = the 17 approved names ·
--           trigger = ap_master_products_approved_only (BEFORE INSERT OR UPDATE)
select 'P1 master list keeps approved fields only'                                          as result,
       (select count(*) from public.ap_master_products)                                     as rows,
       current_setting('p1.removed', true)                                                  as fields_removed,
       current_setting('p1.priced', true)                                                   as rows_that_had_a_price_or_supplier,
       (select string_agg(distinct e.key, ', ')
          from public.ap_master_products t cross join lateral jsonb_each(t.data) e)         as fields_left,
       (select string_agg(tgname || ' (BEFORE INSERT OR UPDATE)', '; ')
          from pg_trigger where tgrelid = 'public.ap_master_products'::regclass and not tgisinternal) as trigger;
