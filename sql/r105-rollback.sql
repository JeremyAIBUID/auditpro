-- =====================================================================================
-- r105 — ROLLBACK                                                     sql/r105-rollback.sql
-- Undoes exactly sql/r105-count-id.sql and nothing else: ap_mobile_counts goes back to the
-- state B1 left it in.
--
-- RUN THIS ONLY IF r105-count-id.sql SUCCEEDED (you saw "r105 count_id applied") AND THEN
-- one of these happened:
--   - sql/r105-verify.sql shows a check with ok = false that Claude says cannot be fixed forward;
--   - Claude asks you to.
-- If r105-count-id.sql showed an ERROR, it changed nothing — do NOT run this file.
--
-- ORDER: if the r105 app is LIVE, take the app back to r104 FIRST (Claude reverts the r105 commit
-- and you push it), and only then run this. An r105 phone needs the column: without it, it refuses
-- to sync and says "the server is missing this build's update" (the count stays on the phone, and
-- Download CSV still works), so nothing is lost if the order slips, but no phone can sync until the
-- app is back on r104. The r104 apps work the same with or without the column.
--
-- HOW TO RUN: SQL Editor → New query → paste this WHOLE file → Run. Supabase will warn that
-- the query contains destructive operations — that is expected for THIS file only; confirm.
--   SUCCESS = one result row reading "r105 count_id rolled back".
--   FAILURE = a red error. Nothing was changed. Send the message to Claude.
--
-- WHAT IS LOST: each count's count_id. The counts themselves (codes, venues, CSVs, line totals,
-- times) are NOT touched.
--
-- SAFETY: no CASCADE. If something built later (a B5.4 policy, say) uses count_id, Postgres refuses
-- and this whole file changes nothing — roll that later step back first.
-- =====================================================================================

begin;

do $guard$
begin
  if not exists (select 1 from information_schema.columns
                  where table_schema = 'public' and table_name = 'ap_mobile_counts'
                    and column_name = 'count_id') then
    raise exception 'ROLLBACK NOT RUN: ap_mobile_counts.count_id does not exist, so r105 is not applied. Nothing was changed.';
  end if;
  if not exists (select 1 from pg_constraint
                  where conrelid = 'public.ap_mobile_counts'::regclass
                    and conname = 'ap_mobile_counts_count_id_key') then
    raise exception 'ROLLBACK NOT RUN: count_id exists but its unique key ap_mobile_counts_count_id_key does not, so this is not the state r105 leaves. Nothing was changed. Send this message to Claude.';
  end if;
end
$guard$;

-- The column. Its unique key, that key's index and its default belong to it and go with it.
alter table public.ap_mobile_counts drop column count_id;

commit;

notify pgrst, 'reload schema';

-- Expected: result = r105 count_id rolled back · count_id_column = absent ·
--           code_unique = present · mobile_counts = however many existed
select 'r105 count_id rolled back'                                                        as result,
       case when exists (select 1 from information_schema.columns
                          where table_schema = 'public' and table_name = 'ap_mobile_counts'
                            and column_name = 'count_id')
            then 'STILL PRESENT' else 'absent' end                                       as count_id_column,
       case when exists (select 1 from pg_constraint
                          where conrelid = 'public.ap_mobile_counts'::regclass
                            and conname = 'ap_mobile_counts_code_key')
            then 'present' else 'MISSING' end                                            as code_unique,
       (select count(*) from public.ap_mobile_counts)                                    as mobile_counts;
