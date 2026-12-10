-- =====================================================================================
-- r105 — COUNT IDENTITY (purely additive)                            sql/r105-count-id.sql
-- Jeremyaibuild (repo: auditpro) · written 2026-12-10 · needs B1 (sql/b1-foundation.sql) applied
-- Why: docs/auth-design.md §4, "r105 — count identity".
--
-- HOW TO RUN: Supabase dashboard → SQL Editor → New query → paste this WHOLE file → Run.
-- Run it ONCE, BEFORE the r105 app is pushed. It is one transaction: it either all lands or
-- none of it does.
--   SUCCESS = one result row reading "r105 count_id applied".
--   FAILURE = a red error message. NOTHING was changed. Do not run the rollback.
-- Then run sql/r105-verify.sql. Undo (only if told to): sql/r105-rollback.sql.
-- =====================================================================================
--
-- WHAT THIS ADDS
--   public.ap_mobile_counts.count_id — uuid, NOT NULL, DEFAULT gen_random_uuid(), UNIQUE.
--   Each existing row gets its own random id (measured 10 Dec 2026: 2 rows, AP-5723 and AP-3128).
--
-- WHY
--   The session code (AP-1000 … AP-9999) is what a person types on the desktop. It is not an
--   identity. The phone keeps one code per venue until "Reset for next audit", so on 9 Dec 2026
--   a later count was synced under AP-3128, and r104's re-sync (a PATCH matched on code + venue)
--   rewrote the 78-line 21 August count with a 1-line test. From r105 every count carries its
--   own count_id, made on the phone when the count starts. A sync updates ONLY the row holding
--   that count_id; a code held by any other count is never touched.
--
-- WHY THE APPS ALREADY LIVE KEEP WORKING (r104 phone and desktop; the B1 harness pattern)
--   - r104's phone INSERT does not send count_id: the DEFAULT gives the new row one.
--   - r104's phone PATCH (code + client_slug) does not name count_id, so the row keeps the id it has.
--   - r104's desktop reads select=*: it receives one more field and uses none of it.
--   So the SQL can run before the r105 app goes live, and must: the r105 phone sends count_id,
--   and refuses to sync (saying why, the count kept) while the server does not have the column.
--
-- WHAT THIS DOES NOT TOUCH (sql/r105-verify.sql checks each one)
--   - UNIQUE (code). It stays: an r104 phone still matches its re-sync on code, and the desktop
--     imports by code. Moving the key to (client_slug, code) is a later, separate decision.
--   - client_slug, its foreign key and its index (B1).
--   - The table's RLS flag, its "allow all" policy and the anon / authenticated grants. Who can
--     read or write ap_mobile_counts is EXACTLY what it was. (B5.4 locks it later.)
--   - Every other table.
-- =====================================================================================

begin;

-- ── 0. Guard: refuse to run twice, or against a database that is not in the B1 state ──────────
do $guard$
begin
  if to_regclass('public.ap_mobile_counts') is null then
    raise exception 'r105 NOT APPLIED: ap_mobile_counts is missing — wrong project? Nothing was changed.';
  end if;
  if exists (select 1 from information_schema.columns
              where table_schema = 'public' and table_name = 'ap_mobile_counts'
                and column_name = 'count_id') then
    raise exception 'r105 NOT APPLIED: ap_mobile_counts.count_id already exists, so this has probably been run already. Nothing was changed. Run sql/r105-verify.sql to check.';
  end if;
  if not exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'ap_mobile_counts'
                    and column_name = 'client_slug') then
    raise exception 'r105 NOT APPLIED: ap_mobile_counts.client_slug is missing, so B1 is not applied here. Nothing was changed. Send this message to Claude.';
  end if;
  if not exists (select 1 from pg_constraint
                  where conrelid = 'public.ap_mobile_counts'::regclass
                    and conname = 'ap_mobile_counts_code_key') then
    raise exception 'r105 NOT APPLIED: the UNIQUE (code) constraint ap_mobile_counts_code_key is missing — this is not the state B1 left. Nothing was changed. Send this message to Claude.';
  end if;
  if to_regprocedure('gen_random_uuid()') is null then
    raise exception 'r105 NOT APPLIED: gen_random_uuid() is not available in this database. Nothing was changed. Send this message to Claude.';
  end if;
end
$guard$;

-- ── 1. The column, its backfill, then its rules ───────────────────────────────────────────────
-- In three steps so the backfill is visible and checked: added nullable, every existing row given
-- its own id, then made NOT NULL with a default (so a phone that does not send one still gets one).
alter table public.ap_mobile_counts add column count_id uuid;

do $backfill$
declare
  v_rows     integer;
  v_filled   integer;
  v_distinct integer;
begin
  select count(*) into v_rows from public.ap_mobile_counts;

  update public.ap_mobile_counts set count_id = gen_random_uuid() where count_id is null;
  get diagnostics v_filled = row_count;

  select count(distinct count_id) into v_distinct from public.ap_mobile_counts where count_id is not null;
  if v_filled <> v_rows or v_distinct <> v_rows then
    raise exception 'r105 NOT APPLIED: the backfill gave % of % rows a count_id (% distinct). Nothing was changed. Send this message to Claude.',
      v_filled, v_rows, v_distinct;
  end if;
  raise notice 'r105 backfill: % mobile count(s) given their own count_id.', v_filled;
end
$backfill$;

alter table public.ap_mobile_counts alter column count_id set default gen_random_uuid();
alter table public.ap_mobile_counts alter column count_id set not null;
alter table public.ap_mobile_counts
  add constraint ap_mobile_counts_count_id_key unique (count_id);

comment on column public.ap_mobile_counts.count_id is
  'r105 — this count''s own identity, made on the phone when the count starts and kept until Reset. A sync updates ONLY the row with its count_id; the code (AP-####) is what a person types, not an identity. DEFAULT gen_random_uuid() covers a phone that does not send one (r104).';

commit;

-- Tell the REST API about the new column now, rather than at its next automatic reload.
notify pgrst, 'reload schema';

-- ── The one result row you should see ─────────────────────────────────────────────────────────
-- Expected: result = r105 count_id applied · counts = 2 (more only if a phone synced since 10 Dec) ·
--           counts_with_id = the same number · distinct_ids = the same number · counts_untagged = 0
select 'r105 count_id applied'                                                          as result,
       (select count(*) from public.ap_mobile_counts)                                   as counts,
       (select count(count_id) from public.ap_mobile_counts)                            as counts_with_id,
       (select count(distinct count_id) from public.ap_mobile_counts)                   as distinct_ids,
       (select count(*) from public.ap_mobile_counts where client_slug is null)         as counts_untagged;
