-- =====================================================================================
-- r105 — VERIFY (read-only)                                             sql/r105-verify.sql
-- Run AFTER sql/r105-count-id.sql has shown "r105 count_id applied".
--
-- HOW TO RUN: SQL Editor → New query → paste this WHOLE file → Run.
-- It is ONE read-only SELECT. It changes nothing, so it is safe to run as often as you like.
--
-- WHAT YOU SHOULD SEE: one row per check, plus a last row "SUMMARY".
--   Every row has ok = true, and SUMMARY reads "all 14 checks ok".
--   Any ok = false → copy the whole result to Claude. Do not roll back on your own.
--   "column count_id does not exist" → r105-count-id.sql has not been run (or was rolled back).
--
-- Area B compares ap_mobile_counts against the state B1 left it in (sql/b1-verify.sql checks the
-- same views). Checks 21 and 22 are about the table's policy: once B5.4 has locked the table they
-- are EXPECTED to differ — that is the only time a "false" here is not a problem.
-- =====================================================================================
with
live_columns as (
  select column_name::text as column_name, data_type::text as data_type, is_nullable::text as is_nullable,
         column_default::text as column_default
    from information_schema.columns
   where table_schema = 'public' and table_name = 'ap_mobile_counts'
),
live_constraints as (
  select co.conname::text as conname, pg_get_constraintdef(co.oid) as def
    from pg_constraint co
   where co.conrelid = 'public.ap_mobile_counts'::regclass
     and co.contype <> 'n'          -- NOT NULL rows only exist from Postgres 18
),
live_grants as (
  select grantee::text as grantee,
         string_agg(privilege_type::text, ',' order by privilege_type::text collate "C") as privs
    from information_schema.role_table_grants
   where table_schema = 'public' and table_name = 'ap_mobile_counts'
     and grantee in ('anon', 'authenticated')
   group by grantee
),
checks (n, area, check_name, expected, actual) as (

  -- ═══ A. The new column ════════════════════════════════════════════════════════════════════
  -- Expected: uuid, NOT NULL, default gen_random_uuid() — so a phone that sends none still gets one
  select 1, 'A count_id', 'ap_mobile_counts.count_id column',
         'uuid, NOT NULL, default gen_random_uuid()',
         coalesce((select data_type || ', ' || case is_nullable when 'YES' then 'nullable' else 'NOT NULL' end
                          || ', ' || coalesce('default ' || column_default, 'no default')
                     from live_columns where column_name = 'count_id'), 'absent')
  union all
  -- Expected: one count_id per count, never shared
  select 2, 'A count_id', 'unique key on count_id',
         'UNIQUE (count_id)',
         coalesce((select def from live_constraints where conname = 'ap_mobile_counts_count_id_key'), 'absent')
  union all
  -- Expected: 0 (every count has its own identity)
  select 3, 'A count_id', 'counts without a count_id',
         '0',
         (select count(*)::text from public.ap_mobile_counts where count_id is null)
  union all
  -- Expected: as many distinct ids as rows
  select 4, 'A count_id', 'distinct count_ids = counts',
         'equal',
         (select case when count(distinct count_id) = count(*) then 'equal'
                      else count(distinct count_id) || ' ids for ' || count(*) || ' counts' end
            from public.ap_mobile_counts)
  union all
  -- Expected: both counts that existed before r105 have one (the backfill)
  select 5, 'A count_id', 'the two counts from before r105 have a count_id',
         'AP-3128, AP-5723',
         coalesce((select string_agg(code, ', ' order by code collate "C")
                     from public.ap_mobile_counts
                    where code in ('AP-3128', 'AP-5723') and count_id is not null), 'none')

  -- ═══ B. Everything else on ap_mobile_counts is as B1 left it ═════════════════════════════
  union all
  -- Expected: UNIQUE (code) is still there (r104 phones and the desktop still rely on it)
  select 10, 'B unchanged', 'UNIQUE (code) still present',
         'UNIQUE (code)',
         coalesce((select def from live_constraints where conname = 'ap_mobile_counts_code_key'), 'absent')
  union all
  -- Expected: B1's venue key, unchanged
  select 11, 'B unchanged', 'client_slug foreign key (B1)',
         'FOREIGN KEY (client_slug) REFERENCES ap_clients(slug) ON UPDATE CASCADE ON DELETE SET NULL',
         coalesce((select replace(def, 'public.', '') from live_constraints
                    where conname = 'ap_mobile_counts_client_slug_fkey'), 'absent')
  union all
  -- Expected: exactly these four constraints
  select 12, 'B unchanged', 'all constraints on ap_mobile_counts',
         'ap_mobile_counts_client_slug_fkey, ap_mobile_counts_code_key, ap_mobile_counts_count_id_key, ap_mobile_counts_pkey',
         coalesce((select string_agg(conname, ', ' order by conname collate "C") from live_constraints), 'none')
  union all
  -- Expected: the 7 original columns + B1's client_slug + r105's count_id, and nothing else
  select 13, 'B unchanged', 'all columns on ap_mobile_counts',
         'client, client_id, client_slug, code, count_id, created_at, csv_data, id, lines',
         coalesce((select string_agg(column_name, ', ' order by column_name collate "C") from live_columns), 'none')
  union all
  -- Expected: the 8 columns that existed before r105 keep their type and nullability
  select 14, 'B unchanged', 'the 8 older columns, type and nullability',
         'client text YES; client_id text YES; client_slug text YES; code text YES; created_at timestamp with time zone YES; csv_data text YES; id bigint NO; lines integer YES',
         coalesce((select string_agg(column_name || ' ' || data_type || ' ' || is_nullable, '; '
                                     order by column_name collate "C")
                     from live_columns where column_name <> 'count_id'), 'none')
  union all
  -- Expected: RLS still on
  select 20, 'B unchanged', 'RLS on ap_mobile_counts',
         'on',
         (select case when c.relrowsecurity then 'on' else 'OFF' end from pg_class c
           where c.oid = 'public.ap_mobile_counts'::regclass)
  union all
  -- Expected: still the one allow-all policy (DIFFERS BY DESIGN once B5.4 has locked the table)
  select 21, 'B unchanged', 'policies on ap_mobile_counts (until B5.4)',
         'allow all {public} ALL true true',
         coalesce((select string_agg(policyname || ' ' || roles::text || ' ' || cmd || ' '
                                     || coalesce(qual, 'null') || ' ' || coalesce(with_check, 'null'), '; '
                                     order by policyname collate "C")
                     from pg_policies where schemaname = 'public' and tablename = 'ap_mobile_counts'), 'none')
  union all
  -- Expected: anon and authenticated keep exactly the 7 privileges they had (until B5.4)
  select 22, 'B unchanged', 'anon / authenticated grants on ap_mobile_counts (until B5.4)',
         'anon: DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE; authenticated: DELETE,INSERT,REFERENCES,SELECT,TRIGGER,TRUNCATE,UPDATE',
         coalesce((select string_agg(grantee || ': ' || privs, '; ' order by grantee collate "C") from live_grants), 'none')

  -- ═══ C. For the desktop's r105 import (no untagged fallback any more) ══════════════════════
  union all
  -- Expected: 0. The r105 desktop imports a count only when it is tagged with the venue.
  select 30, 'C import', 'counts with no venue (client_slug NULL)',
         '0',
         (select count(*)::text from public.ap_mobile_counts where client_slug is null)
)
select n, area, check_name, expected, actual, (actual = expected) as ok
  from checks
union all
select 99, 'SUMMARY', 'all checks', 'all ' || count(*) || ' checks ok',
       case when count(*) filter (where actual is distinct from expected) = 0
            then 'all ' || count(*) || ' checks ok'
            else count(*) filter (where actual is distinct from expected) || ' of ' || count(*) || ' FAILED: '
                 || string_agg(n::text, ', ' order by n) filter (where actual is distinct from expected) end,
       count(*) filter (where actual is distinct from expected) = 0
  from checks
order by n;
