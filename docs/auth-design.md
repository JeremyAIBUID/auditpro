# Auth design: roles, helpers, table policies, build plan

**Agreed 20 Nov 2026** in the planning chat. **Written into the repo 24 Nov 2026**, because the first
B1 draft (commit `e1b4b70`) had to reconstruct it and got it wrong: it invented `staff` and `viewer`
roles and made `is_staff` per-venue. That draft is superseded.

**This file is the authority.** If a SQL file, a prompt or a CLAUDE.md line disagrees with it, that
thing is wrong. To change the design, edit this file first and on purpose, then change the SQL to
match. Never let the SQL drift on its own.

---

## 1. Roles

| Role | Where it lives | Scope | What it may do |
|---|---|---|---|
| **owner** | `ap_profiles.is_owner` (a **global** flag) | every venue, **including venues created later** | Everything, everywhere, whatever memberships exist. Nothing can be orphaned from Jeremy. |
| **auditor** | `ap_memberships` row, `role = 'auditor'` | **per venue** | All the work on the venues they are assigned to: desktop (counts, invoices, finalise, reports) **and** phone counting. One person does both. There is no separate phone-only role. |
| **client** | `ap_memberships` row, `role = 'client'` | **per venue**, **read-only** | Intended for report history. Gets **no access to any existing table** in this build. `ap_clients` holds site alarm/safe codes and costs, and RLS can't split a JSON column, so the whole row is off-limits. A future `ap_published_reports` table will serve clients. |

- `ap_memberships.role` is `CHECK (role IN ('auditor','client'))`. **There is no `staff` role and no
  `viewer` role.** `owner` is not a membership role either; it is the flag.
- One role per login per venue (primary key `(user_id, client_slug)`).
- A login with no profile, or a profile with no membership, gets nothing. So does every anonymous
  caller, because `auth.uid()` is NULL.

## 2. Helpers

They live in schema `private`, which the REST API does not expose. All are `SECURITY DEFINER` with
`search_path = ''`, and each always returns true or false, never NULL.

| Helper | True when |
|---|---|
| `private.is_owner()` | the caller's `ap_profiles` row has `is_owner` |
| `private.can_work(slug)` | `is_owner()` **or** the caller has an **auditor** membership of that slug |
| `private.is_staff()` | `is_owner()` **or** the caller has **any** auditor membership, at any venue. Used for the shared master catalogue and for AI spend. |
| `private.can_view(slug)` | `can_work(slug)` **or** the caller has a **client** membership of that slug. For the future published reports. |

Public RPCs for the Worker, **executable by `authenticated` only** (no `anon`, no `service_role`):

| RPC | Returns |
|---|---|
| `public.ap_can_work(p_slug)` | `private.can_work(p_slug)` |
| `public.ap_is_staff()` | `private.is_staff()` |

The Worker calls them with the publishable key as `apikey` and the **user's** access token as
`Bearer`. With the secret key there is no user, so the call is refused. Treat anything other than
a literal `true` as "no".

### Who each helper says yes to

| | `is_owner()` | `can_work(v)` | `is_staff()` | `can_view(v)` |
|---|---|---|---|---|
| owner | yes | yes, every venue | yes | yes, every venue |
| auditor of venue v | no | **v only** | yes | **v only** |
| client of venue v | no | no | no | **v only** |
| no membership, or anonymous | no | no | no | no |

## 3. Intended table policies (written in B5, NOT in B1)

B1 creates the helpers but writes **no** policy on any existing table. Those tables keep their
allow-all policies until B5 locks them one at a time.

| Table | Policy |
|---|---|
| `ap_clients` | SELECT / UPDATE: `can_work(slug)`. INSERT / DELETE: `is_owner()`. A client member reads nothing. An update may not change `slug` (a trigger). (Decided by Jeremy, 16 Dec 2026: see below.) |
| `ap_audit_sessions` | SELECT / INSERT / UPDATE: `can_work(client_slug)`. INSERT, and UPDATE as the row ends up, also require `client_slug IS NOT NULL`. **No DELETE.** An update may not change `client_slug` (a trigger). (Amended by Jeremy, 16 Dec 2026: see below.) |
| `ap_master_products` | SELECT: `is_staff()`. Writes: `is_owner()` |
| `ap_mobile_counts` | SELECT / INSERT / UPDATE: `can_work(client_slug)`. INSERT, and UPDATE as the row ends up, also require `client_slug IS NOT NULL`. **No DELETE.** (Amended by Jeremy, 16 Dec 2026: see below.) |
| `ap_batches` | owner only |
| `ap_products` | deny all (legacy) |
| `ap_profiles` / `ap_memberships` | read your own rows, or the owner reads all. Writes only via the SQL Editor. (B1 creates these two tables already with exactly this.) |

No existing table has a client policy. A client membership is useful only once
`ap_published_reports` exists.

**`ap_mobile_counts`, amended by Jeremy on 16 Dec 2026 (B5.4).** The row first read "all operations:
`can_work(client_slug)`. INSERT also requires `client_slug IS NOT NULL`". Two changes:
1. **No DELETE.** There is no DELETE policy, and `authenticated` has no DELETE privilege, so no login
   deletes a count through the API, the owner's included.
   - Why: a count row is the only copy of a count as it was counted. The August `AP-3128` CSV was
     lost to an overwrite, and no backup held it.
   - Under the first wording, an auditor could have deleted their venue's counts.
   - No app deletes a count. Test rows are deleted in the Table Editor, which row security does not
     affect.
2. **An update must leave the count tagged.** The UPDATE policy's WITH CHECK is
   `client_slug IS NOT NULL AND can_work(client_slug)`.
   - Why: `can_work(NULL)` is true for the owner, so without it the owner could untag a count with an
     update. Since r105 an untagged count cannot be imported into any venue, and only the owner can
     see it.
   - No app sends `client_slug` in an update, so neither app is affected.
   - A venue delete still untags that venue's counts. The foreign key's `ON DELETE SET NULL` does it,
     and row security does not apply to it (tested in B5.4, §4).

**`ap_audit_sessions`, amended by Jeremy on 16 Dec 2026 (B5.5).** The row first read "SELECT / INSERT /
UPDATE: `can_work(client_slug)`. DELETE: `is_owner()`". Three changes:
1. **No DELETE.** There is no DELETE policy, and `authenticated` has no DELETE privilege, so no login
   deletes a period through the API, the owner's included.
   - Why: no app deletes a period, and the table copy of a period is the one that wins at load.
   - A deleted venue's leftover periods are cleaned up in the Table Editor, which row security does
     not affect (§6 note 7).
2. **Every save must leave the period tagged.** The INSERT policy's WITH CHECK, and the UPDATE
   policy's, are `client_slug IS NOT NULL AND can_work(client_slug)`.
   - Why: `can_work(NULL)` is true for the owner, so without it the owner could save a period that no
     venue would ever load.
   - Every desktop save sends the period's own venue, so the desktop is not affected.
3. **A period keeps its venue.** A trigger, `ap_audit_sessions_keep_venue` (BEFORE UPDATE, FOR EACH
   ROW), refuses any update that changes `client_slug`.
   - Why: a policy sees either the old row or the new one, never both, so it cannot tell a move from
     a save. Without the trigger, a login that works at two venues (the owner, or an auditor of both)
     could move a period by saving it with the other venue open.
   - **The trigger also applies in the Table Editor and the SQL Editor**, which row security does
     not. A deliberate move needs the trigger disabled by hand first (§4 "B5.5" gives the steps).

**`ap_clients`, decided by Jeremy on 16 Dec 2026 (B5.6).** The row is §3 as written, plus:
1. **A client member reads nothing here.** The read policy is `can_work(slug)`, not `can_view(slug)`.
   - Why: one venue row is the whole venue: site access details (`data.info`), costs, invoices,
     recipes. Row security works on whole rows and cannot hide one field.
   - A client's reads come later, through published reports (the pre-invite gate, §4).
2. **An auditor reads and edits the whole venue record, `data.info` included.** The phone's Site
   info screen exists for whoever counts on site.
3. **A venue keeps its slug.** A trigger, `ap_clients_keep_slug` (BEFORE UPDATE, FOR EACH ROW),
   refuses any update that changes `slug`.
   - Why: no app ever sends one (every save's body is `{data}` only). A rename would carry
     `ap_memberships` and `ap_mobile_counts` along (their foreign keys are `ON UPDATE CASCADE`), but
     leave the venue's periods (no foreign key) and its invoice PDFs in Storage on the old slug.
   - **The trigger also applies in the Table Editor and the SQL Editor**, the secret key included. A
     deliberate rename needs the trigger disabled by hand first (§4 "B5.6" gives the steps).

## 4. Build plan

Use these names everywhere: SQL headers, commits, prompts, CLAUDE.md, memory.

| Build | What |
|---|---|
| **B0** | Pre-flight. **Done 24 Nov 2026** (the baseline capture, `sql/baseline-2026-11-24.json`). |
| **B1** | Foundation SQL: `sql/b1-foundation.sql`, `b1-verify.sql`, `b1-rollback.sql`. Purely additive. **Done 24 Nov 2026** (see below). |
| **B2** | Worker **log-only** mode. It verifies logins and refuses nothing (§7). **Done: deployed live 25 Nov 2026** (`271c1d6`, see below). |
| **B3a** | App **r102**: sign-in on the **desktop**. Every desktop request carries the user's token. **Done: pushed and live 30 Nov 2026** (`01a21ae` + `67974f3`); Jeremy's 8 live checks all passed (see below). |
| **B3b** | App **r104**: sign-in on the **phone**, and the phone tags its counts with `client_slug`. (Planned as r103 until 30 Nov 2026; r103 became a desktop-only build, the owner-only "Delete venue", which is not a B step.) **Done: pushed and live 30 Nov 2026** (`31812e3`); Jeremy's live checks all passed 9 Dec 2026, and the server shows the synced count, tagged (see below). The desktop's `client_slug IS NULL` import fallback does NOT come out in r104: see "Before B5.4" below. |
| **B4** | Worker **enforce**. **Done: deployed live 10 Dec 2026** (`c308c10`; Cloudflare version `6de39e40`; `AUTH_MODE` = `enforce`). Its live checks passed (§7, "B4 — enforce" and "Deployed, 10 Dec 2026"). |
| **B5.1–B5.6** | Lock the six tables **one at a time**, `ap_products` first and `ap_clients` last. **B5.1** (`ap_products`, deny all): **Done: applied live and verified 15 Dec 2026** (`b837b70`; "B5.1 — lock `ap_products`", below). **B5.2** (`ap_batches`, owner only): **Done: applied live and verified 15 Dec 2026** (`facab85`). The owner's save through it passed on r106, which fixed a pre-existing Save batch bug ("B5.2 — lock `ap_batches`", below). **B5.3** (`ap_master_products`, read: staff, write: owner): **Done: applied live and verified 15 Dec 2026** (`0cef1c8`; "B5.3 — lock `ap_master_products`", below). **B5.4** (`ap_mobile_counts`, per venue, no DELETE, updates stay tagged): **Done: applied live and verified 16 Dec 2026** (`2fab406`). Its phone check L4 waits for the next real Accept & sync ("B5.4 — lock `ap_mobile_counts`", below). **B5.5** (`ap_audit_sessions`, per venue, no DELETE, every save tagged, a period keeps its venue): **Done: applied live and verified 16 Dec 2026** (`bd3caff`). Its first new period through the lock waits for the next real roll over ("B5.5 — lock `ap_audit_sessions`", below). **B5.6** (`ap_clients`, per venue, owner adds and deletes, clients read nothing, a slug is fixed): **Done: applied live and verified 18 Dec 2026** (`38e99b7`; "B5.6 — lock `ap_clients`", below). **B5 is complete: all six tables are locked.** |
| **B6** | Close-out. **Done 20 Dec 2026**, apart from four live checks that wait on real use ("B6" below; the owner's own account jobs were finished 28 Dec 2026): Step 1 (the read-only survey) done 18 Dec 2026, with public sign-ups turned off, the old `audit-proxy` Worker deleted and an Anthropic spend limit set; **B6.1** (new tables, counters and functions start locked) **applied live and verified 19 Dec 2026** (`e00b0a7`); the Worker's AI-route limits **deployed live and verified 19 Dec 2026** (`e00b0a7`); the final verify (`sql/b6-final-verify.sql`) and `docs/security-summary.md` written 20 Dec 2026, and the final verify **run live the same day: all 41 checks ok** (`4f8be47`; see "B6" below, and §7 "B6"). |

**Status as of 28 Dec 2026: B0, B1, B2, B3a, B3b, B4, B5 (B5.1–B5.6) and B6 are done. B6 (close-out): Step 1 done 18 Dec 2026, B6.1 applied live and verified 19 Dec 2026, the Worker change deployed live and verified the same day, and the final verify (`sql/b6-final-verify.sql`) run live 20 Dec 2026, all 41 checks ok; the owner's summary is `docs/security-summary.md`. Still open: four live checks that wait on real use ("B6", below). The owner's own account jobs were finished 28 Dec 2026. B3a (r102, desktop sign-in) went live on
30 Nov 2026 and passed all 8 live checks. r103 (desktop: an owner-only, typed-name "Delete venue",
not a B step) went live the same day. B3b (r104, phone sign-in and tagged counts) went live on
30 Nov 2026 and passed its live checks on 9 Dec 2026. The check also found that a re-sync under an
old code overwrites that code's earlier count (below). B4 (Worker enforce) went live on
10 Dec 2026 with `AUTH_MODE` = `enforce`, and its live checks passed (§7). **r105 (count identity, not a B
step) is live: its SQL was applied 10 Dec 2026, the app was pushed the same day, and the live checks
passed 11 Dec 2026** ("r105 — count identity", below). It fixes that overwrite and does "Before B5.4"
step 2. B5.1 (`ap_products`, deny all) was applied live and verified on 15 Dec 2026 (below). B5.2
(`ap_batches`, owner only) was applied live and verified on 15 Dec 2026, and its owner-save check passed
on r106 the same day (below). B5.3 (`ap_master_products`, read: staff, write: owner) was applied live
and verified on 15 Dec 2026 (below). B5.4 (`ap_mobile_counts`) was applied and verified on 16 Dec 2026 (below); its phone check L4 waits for the next real Accept & sync. B5.5 (`ap_audit_sessions`) was applied and verified on 16 Dec 2026 (below); its first new period through the lock waits for the next real roll over. B5.6 (`ap_clients`, last) was applied and verified on 18 Dec 2026 (below), so every table is locked: the publishable key alone gets `401` on all eight.**

### B5.1 — lock `ap_products` (written 14 Dec 2026; applied live and verified 15 Dec 2026)
§3 says **deny all (legacy)**, so B5.1 adds **no** policy, for any role. The owner's login is
included: nothing in either app reads the table. The `private.*` helpers are not used, and giving
the owner access would be a change to §3, made there first.

**Files:** `sql/b5-1-lock-ap-products.sql`, `b5-1-verify.sql` (14 checks), `b5-1-rollback.sql`.
- **What it does:** one transaction, two statements. It drops the one policy, `public_all`
  (FOR ALL TO public, true / true), and REVOKEs ALL from `anon` AND `authenticated`. That covers
  TRUNCATE, which RLS does not govern (§6 note 1), and MAINTAIN on Postgres 17+.
- **What it leaves:** RLS stays on, so with no policy no row passes. The rows, columns and key are
  kept. `service_role` and the table owner are not touched, so the dashboard's Table Editor still
  shows the rows. The sequence is not touched either: the REST API cannot reach it. Every other
  table keeps its allow-all policy.
- **The guard** refuses, changing nothing, unless the table is exactly as B1 recorded it on
  24 Nov 2026 (the baseline):
  - RLS on;
  - one policy, `public_all`, PERMISSIVE, `{public}`, ALL, true / true;
  - `anon` and `authenticated` each hold exactly the 7 privileges, granted by the owner, with no
    grant option;
  - nothing granted to PUBLIC, and no column-level grant.
  That exact state is what the rollback puts back.
- **Postgres 17's MAINTAIN** (measured in PGlite): `GRANT ALL` includes it there, and the
  `information_schema` view the baseline came from does **not** show it. So the baseline cannot
  say whether `anon` holds it live. The guard reads the table's own access list, and on Postgres
  17+ expects MAINTAIN too. If the live server differs, it refuses and names what it found.
- **Before committing, the file proves the lock:**
  - no policy is left, and RLS is on;
  - no access-list entry is left for `anon`, `authenticated` or PUBLIC, on the table or a column;
  - `has_table_privilege` and `has_any_column_privilege` are false for both roles, for every
    privilege.
  Any doubt raises, and the whole file rolls back.

**Why it is safe (measured 14 Dec 2026):**
- **No live code path reads or writes `ap_products`.** In the current files it appears only in:
  - the desktop's commented-out bootstrap SQL;
  - two lookup maps in `DB` (`keyCol`, `upsertResult`'s conflict column), which no caller reaches;
  - the backup's list of tables it leaves out.

  The census of every `DB.*` call's table argument (15 in `index.html`) and every phone
  `sbRequest` path (8) names it nowhere, and nor does `BACKUP_TABLES`. The Worker calls only
  Storage and the two RPCs.
- **Git history:** the desktop last used it on 8 May 2026 (`2733505`; gone from 9 May, `3e1840d`).
  The phone used it until 19 May (`6651eeb`; gone later the same day, `24f491f`). Those builds use
  the legacy keys, refused since 19 Nov, so no old device can reach it either.
- **Live before B5.1 (read-only, the publishable key alone, 14 Dec 2026):** 10 rows. 5 are under `c_1775024388916` (last
  written 5 May 2026) and 5 under the old name-made slug `c_1_up_sports_bar` (last written
  15 May). Columns: `id`, `client_slug`, `data`, `product_name`, `updated_at`. **Anyone with the
  publishable key could read them until B5.1**, and by the baseline grants also change or TRUNCATE them.
- The REST API refuses the OpenAPI root to the publishable key (401), so the live policy and
  grants cannot be read from outside. The baseline and B1's verify (30/30, 24 Nov) are the last
  full read, and the guard re-reads the exact state when it runs.

**Harness** (scratchpad, PGlite; Postgres 19, plus a text-substituted run of the pre-17 branch):
**117 / 117**. The SQL files are run whole, as the SQL Editor runs them.
- **The verify fails exactly checks 2, 3, 4 and 5 before the lock** (the negative control), and
  passes all 14 after.
- **After the lock, as `anon` and as `authenticated`:** SELECT, INSERT, UPDATE, DELETE and
  TRUNCATE are each refused with `42501`. `service_role` and the owner still read all 10 rows.
  `anon` still reads and writes the five other tables; that probe was first shown to pass on the
  pre-lock state.
- **A whole-catalog diff is derived, not listed:** only `ap_products`' access list and its one
  policy changed. 16 entries were removed (8 privileges × 2 roles), none were added, and one
  policy was dropped.
- **The rollback gives back the exact pre-state:** access lists, policies (PERMISSIVE included),
  RLS, columns, constraints and the rows' md5. A second run of either file refuses and changes
  nothing.
- **Refusals:** 15 wrong pre-states are each refused, and nothing changes. Among them: RLS off,
  the policy missing, restrictive, narrowed or with a changed condition, an extra policy, a missing
  TRUNCATE or MAINTAIN, a grant option, a PUBLIC grant, a column grant, a second grantor, and not
  the owner. A role that `anon` inherits SELECT through is caught by the proof before commit, and
  the whole file is rolled back. The rollback refuses 5 wrong states.
- **18 verify mutations** each fail exactly the check they should.
- **13 / 13 mutants of the three files caught.** Among them: no REVOKE, no DROP POLICY, a revoke
  from `anon` only, no grant-option or PUBLIC guard, MAINTAIN ignored, no proof before commit, the
  rollback without MAINTAIN or permissive or its guard, and three weakened verify checks.

**Run (Jeremy), in this order:**
1. SQL Editor → paste `sql/b5-1-lock-ap-products.sql` whole → Run. Supabase may warn about a
   destructive operation (the one DROP POLICY); confirm. Expect one row:
   `B5.1 ap_products locked`, `rows_kept` 10, `policies` 0, `rls` on, `anon_privileges` none,
   `authenticated_privileges` none. A red "B5.1 NOT APPLIED" means nothing changed: send it to
   Claude.
2. Paste `sql/b5-1-verify.sql` → Run → "all 14 checks ok".
3. **The live checks** (nothing in the apps should change):
   - **Desktop:**
     - D1. Hard refresh. Still signed in, 1 Up Sports Bar on Overview, no red banner.
     - D2. Products lists the catalogue as before.
     - D3. Finalise audit → **Download backup** downloads. It reads the seven backed-up tables,
       not `ap_products`.
     - D4. In the desktop console, signed in, read the table through the app's own door. Expect
       `403` and `permission denied for table ap_products`: even the owner's login is refused.
       Before B5.1 this answered `200` and a row.
       ```js
       const r = await sbFetch(SUPABASE_CONFIG.url + '/rest/v1/ap_products?select=id&limit=1');
       console.log(r.status, await r.text());
       ```
   - **Phone:**
     - P1. Open the app: still signed in, the venue list loads, connect to 1 Up.
     - P2. Product search finds a product.
     - No sync is needed: sync writes only `ap_mobile_counts`, and it would leave a test row.
   - **Anonymous is refused:**
     - A1. The publishable key alone, as a stranger would send it. Expect `401` and
       `permission denied for table ap_products` (code `42501`). Before B5.1 it answered `200`
       with 10 rows. Claude can run the same read-only check from here.
       ```js
       const r = await fetch(SUPABASE_CONFIG.url + '/rest/v1/ap_products?select=id&limit=1',
         { headers: { apikey: SUPABASE_CONFIG.key } });
       console.log(r.status, await r.text());
       ```
4. Supabase's Security Advisor may now list `ap_products` under "RLS enabled, no policy". That is
   deny-all, as intended.

**Roll back:** SQL Editor → `sql/b5-1-rollback.sql` → "B5.1 rolled back". No app change goes with
B5.1, so there is nothing to revert first. After B5.1, `sql/b1-verify.sql` reports `ap_products`
as changed (its checks 21 and 23): that is this step, by design.

**Applied live and verified, 15 Dec 2026.** Jeremy ran the file byte-identical to `b837b70`.
- **Lock:** Supabase's destructive-operation warning was confirmed, and the result row read
  `B5.1 ap_products locked | 10 | 0 | on | none | none`.
- **Verify:** all 14 checks ok. Check 5 is the server's own answer that `authenticated` can do
  nothing on the table.
- **A1, anonymous refused:** the publishable key alone answered `200` with 10 rows before the
  lock, and `401` `42501` "permission denied" after. `ap_clients` still answers `200`, as
  expected until B5.6.
- **Desktop:** signed in, Products loads, Download backup works.
- **D4 (desktop console, `403`):** not run, on purpose: covered by verify check 5.
- **Phone:** signed in, the venue list and product search load.
- **Probed by Claude, 15 Dec 2026** (read-only, the publishable key alone): `GET ap_products` →
  `401`, code `42501`, "permission denied for table ap_products", and a HEAD count → `401`.
  `ap_clients`, `ap_master_products` and `ap_mobile_counts` still answer `200` (1, 66 and 2 rows),
  unchanged, as intended.

### B5.2 — lock `ap_batches` (written, applied live and verified 15 Dec 2026; the owner's save passed on r106)
§3 says **owner only**. B5.2 is the first B5 step that adds a policy (B5.1 added none).

**Why `ap_batches` second** (Jeremy's pick on 15 Dec 2026, from a read-only census of the three
tables the plan leaves unordered: `ap_batches`, `ap_master_products`, `ap_audit_sessions`):
- it has the smallest blast radius: 0 rows, desktop only, never used by any phone build, and no
  calculation reads it;
- §3's rule for it is the simplest: `is_owner()`, with no per-venue test;
- a mistake shows as a failed Save batch, with nothing in the table to lose.

**Files:** `sql/b5-2-lock-ap-batches.sql`, `b5-2-verify.sql` (18 checks), `b5-2-rollback.sql`.
- **What it does** (one transaction):
  - drops the allow-all policy `public_all`;
  - REVOKEs ALL from `anon`, TRUNCATE and MAINTAIN (Postgres 17+) included;
  - leaves `authenticated` only SELECT, INSERT and UPDATE, which is what the desktop uses. DELETE,
    TRUNCATE, REFERENCES, TRIGGER and MAINTAIN are revoked. The app never deletes a batch row:
    every batch lives in row 1's list, which is saved whole;
  - adds ONE policy, `ap_batches_owner_only`: PERMISSIVE, FOR ALL, TO `authenticated`, with USING
    and WITH CHECK both `(select private.is_owner())`, the style B1 used for its own policies.
- **What each caller gets afterwards** (measured in the harness, with the SQL the REST API runs
  for each desktop request):
  - **the owner:** load and backup work, and so does Save batch from r106. Before r106 it never
    saved at all (see "Applied live" below). The first save creates row 1, and later saves update
    it. DELETE and TRUNCATE are refused, and the app sends neither;
  - **a signed-in login that is not the owner** (an auditor, a client member, or a login with no
    profile): it sees no row, which is an empty list, not an error. Save batch is refused with
    `42501`, which the REST API answers as 403. So the desktop shows a failed save and does not
    sign anyone out. DELETE and TRUNCATE are refused. A PATCH, which the app never sends, matches
    no row;
  - **`anon`:** every request is refused (401);
  - **`service_role` and the table owner:** unchanged.
- **The guard** refuses, changing nothing, unless:
  - the table is exactly as B1 recorded it, the same test as B5.1's (RLS on; the one `public_all`
    policy; the 7 privileges, plus MAINTAIN on 17+, for `anon` and `authenticated`, from the owner,
    with no grant option; nothing for PUBLIC or on a column);
  - `private.is_owner()` exists, is SECURITY DEFINER, and `authenticated` may run it. Without that,
    the policy would refuse every login, the owner's included;
  - at least one login is marked owner in `ap_profiles`, so the lock cannot shut everyone out.
- **Before committing, the file proves:**
  - RLS is on;
  - exactly the one owner-only policy is there. Its printed test is compared with spaces and
    case ignored, so the check does not depend on how the server prints it;
  - nothing is granted to `anon` or PUBLIC, on the table or a column;
  - `authenticated` holds exactly INSERT, SELECT and UPDATE, from the owner;
  - `has_table_privilege` and `has_any_column_privilege` give exactly that for both roles,
    counting anything inherited through another role.

  Any doubt raises, and the whole file rolls back.

**Why it is safe (measured 15 Dec 2026):**
- **Only the desktop uses `ap_batches`, and always with the signed-in login's token:**
  - `dbLoadAll`: `GET ?id=eq.1`, the last read of the load. A failure there is only a console
    error;
  - the backup: `GET ?order=id.asc`. It is owner-only already, and an empty table is a clean read;
  - `dbSaveBatches`: one upsert of row 1 (`POST`), from **Save batch**. It is sent twice per save,
    because both `saveBatch` and its wrapper call it. **This census said it merges on the primary
    key. It did not:** it was sent with `on_conflict=slug`, and failed (see "Applied live" below).

  No phone build has ever used the table (the git history of `mobile.html`), and the Worker does
  not touch it. Nothing reaches it while signed out: the desktop refuses a request with no token
  before sending it.
- **No calculation reads cocktail batches.** The array is only rendered and saved.
- **Live (read-only, the publishable key alone):** 0 rows. The columns are `id`, `data` and
  `updated_at`: each was probed by name, and other names answer `42703`.
- **The only login is the owner's** (B1: `owner_logins` 1), so nothing the app does changes.
- **Found in passing:** the Delete button on a batch card calls `deleteBatch`, which does not
  exist (CLAUDE.md backlog). When it is fixed, it should save the shortened list rather than
  delete the row, because `authenticated` has no DELETE.

**Harness** (scratchpad, PGlite; Postgres 19, plus a text-substituted run of the pre-17 branch):
**201 / 201**. The fixture is the live state, built from the repo's own SQL where it can be:
- B1's real schema, tables, helpers, grants and policies;
- the real B5.1 lock;
- an owner, an auditor, a client member, and a login with no profile.

Each request runs as the REST API runs it: `SET LOCAL ROLE`, plus the login's claims.
- **The verify fails exactly checks 2–6 before the lock** (the negative control), and passes all
  18 after. It still passes once row 1 exists.
- **`private.is_owner()` answers as the design says** under each login's claims: true for the
  owner only, and `anon` may not call it.
- **After the lock:**
  - `anon` is refused on every request;
  - the owner saves (creating row 1, then updating it), loads and backs up. **The save was written
    by hand as `ON CONFLICT (id)`, from the census, not derived from the app's code, so it tested
    a request the app never sent** (see "Applied live" below);
  - the three non-owner logins see no row, and their save, delete and TRUNCATE are refused, on an
    empty table and on row 1 alike. Row 1's data is unchanged by every refused request;
  - `service_role` still reads it;
  - `anon` still reads and writes the four open tables, and `ap_products` stays refused.
- **A whole-catalog diff is derived, not listed:**
  - only `ap_batches`' access list, its policies and one comment changed;
  - 13 access-list entries were removed: `anon`'s 8, and `authenticated`'s DELETE, MAINTAIN,
    REFERENCES, TRIGGER and TRUNCATE. None were added;
  - one policy was swapped for the other.
- **`sql/b5-1-verify.sql` on the locked state fails exactly 21, 22 and 23**, as its header says it
  will.
- **The rollback gives back the exact pre-state:** access lists, policies, comments, columns,
  constraints and rows. A row 1 saved after the lock stays, and only the rows differ. A second run
  of either file refuses and changes nothing, and re-applying after a rollback gives the same
  locked state.
- **Refusals:**
  - 21 wrong pre-states are each refused, and nothing changes. These are B5.1's cases, plus: the
    owner-only policy already there, the helper missing or not SECURITY DEFINER, `authenticated`
    unable to run it (no EXECUTE, or no USAGE on `private`), and no owner login;
  - a role through which `anon` inherits SELECT, or `authenticated` inherits DELETE, is caught by
    the proof before commit, and the whole file is rolled back;
  - the rollback refuses 9 wrong states, among them a widened owner policy, a column grant, and
    DELETE given back to `authenticated`.
- **34 verify mutations** each fail exactly the check they should.
- **24 / 24 mutants of the three files caught.** Among them:
  - in the lock: no REVOKE, `authenticated` keeping DELETE/TRUNCATE or MAINTAIN, no DROP POLICY,
    the policy widened (USING true, WITH CHECK true, TO public), each guard removed, no proof
    before commit;
  - in the rollback: no MAINTAIN or no DELETE given back, the policy not permissive, the guard
    removed or loosened;
  - six weakened verify checks.

**Run (Jeremy), in this order:**
1. SQL Editor → paste `sql/b5-2-lock-ap-batches.sql` whole → Run. Supabase may warn about a
   destructive operation (the DROP POLICY); confirm. Expect one row: `B5.2 ap_batches locked`,
   `rows` 0, `policy` `ap_batches_owner_only (ALL, to authenticated)`, `rls` on, `anon_privileges`
   none, `authenticated_privileges` `INSERT,SELECT,UPDATE`, `owner_logins` 1. A red
   "B5.2 NOT APPLIED" means nothing changed: send it to Claude.
2. Paste `sql/b5-2-verify.sql` → Run → "all 18 checks ok".
3. **The live checks:**
   - L1. **Desktop:** hard refresh. Still signed in, and no red banner.
   - L2. **Desktop console**, signed in: save the current, empty batch list. The line refuses to
     save if any batch is in memory. Expect `saved: true`:
     ```js
     batches.length === 0 ? console.log('saved:', await dbSaveBatches()) : console.log('NOT SAVED:', batches.length, 'batches in memory');
     ```
     `true` also proves the owner's read: the save asks for its row back, which has to pass the
     policy's SELECT side too. Then SQL Editor → `select id, data from public.ap_batches;` → one
     row: `id` 1, `data` `[]`.
     That row is what the app reads as "no batches", the same as no row. The verify still passes:
     its check 11 allows row 1.
   - L3. **A stranger is refused:** the publishable key alone. Expect `401` and
     `permission denied for table ap_batches` (code `42501`). Before B5.2 it answered `200` and
     `[]`. Claude can run the same read-only check from here.
     ```js
     const r = await fetch(SUPABASE_CONFIG.url + '/rest/v1/ap_batches?select=id&limit=1',
       { headers: { apikey: SUPABASE_CONFIG.key } });
     console.log(r.status, await r.text());
     ```

**Roll back:** SQL Editor → `sql/b5-2-rollback.sql` → "B5.2 rolled back". No app change goes with
B5.2, so there is nothing to revert first. Row 1, if L2 saved it, stays. After B5.2,
`sql/b1-verify.sql` checks 21, 22 and 23 and `sql/b5-1-verify.sql` checks 21, 22 and 23 report
`ap_batches` as changed: that is this step, by design.

**Applied live and verified, 15 Dec 2026 (Jeremy).** He ran the file byte-identical to `facab85`.
- **Lock:** `B5.2 ap_batches locked | 0 | ap_batches_owner_only (ALL, to authenticated) | on | none`.
- **Verify:** all 18 checks ok.
- **L3, a stranger:** the publishable key alone answered `200 []` before the lock, and `401` `42501`
  after.
- **L1, desktop hard refresh:** OK.
- **L2 failed, for a reason older than B5.2.** `dbSaveBatches` sent
  `POST ap_batches?on_conflict=slug` and got `400` `42703` "column slug does not exist".
  - `DB.upsertResult` maps `ap_batches` (and `ap_products`) to `null`, meaning "merge on the primary
    key". But the lookup ended `|| 'slug'`, which turned `null` back into `'slug'`.
  - It has been so since at least 8 May 2026, the repo's first commit of the desktop file. So
    **Save batch has never saved**, which is why the table is empty.
  - B5.2 did not cause it. A missing column is refused while the statement is planned, before any
    policy is checked, and the r106 harness reproduces the same 400 for the owner.
- **r106 (desktop only) fixed the lookup.** It was pushed on 15 Dec 2026 (`dbe0e37..537fc6c`), and
  GitHub Pages served `2026-06-10-r106` about 20 s later. The served `index.html`, `mobile.html` and
  `mobile2.html` are byte-identical to the commit.
- **L2 passed on r106** (Jeremy, 15 Dec 2026, 16:17 NZDT): the console printed `saved: true`.
  A server read then found exactly one row: id `1`, data `[]`, `updated_at` 2026-12-15 03:17:34 UTC.
- **B5.2 is done:** the lock, verify 18/18, a stranger refused `401`, and the owner's save through
  the policy.
- **What the B5.2 harness missed, and why:** its save was written by hand from this section's
  census ("merge on the primary key") as `ON CONFLICT (id)`, instead of being derived from the
  app's code, so it tested a request the app never sent. r106's harness lifts the real `DB` code
  out of both builds and builds each statement from the URL that code sends. Before passing r106,
  it reproduces the live 400 under r105. Later B5 harnesses should do the same.

### B5.3 — lock `ap_master_products` (written, applied live and verified 15 Dec 2026)
§3 says **SELECT: `is_staff()`. Writes: `is_owner()`.** The owner and every auditor read the shared
catalogue, and only the owner writes it.

**Why `ap_master_products` third:** Jeremy's pick on 15 Dec 2026, of the two tables the plan
leaves unordered (the other is `ap_audit_sessions`). The apps use it in only three ways (below),
and today the only login is the owner's.

**§6 note 3, decided by Jeremy on 15 Dec 2026: master writes stay OWNER-ONLY.**
- **The accepted consequence:** an auditor's density or product edit stays in that venue's own
  products and does not reach master. Today the desktop says so only with a console warning
  (`Master catalogue save status: http 403`).
- **Before any auditor is invited,** the app must show a visible message when a master save is
  refused, not just a console warning. This is now on the pre-invite gate (§4, "A separate gate
  comes before inviting anyone else"), next to stripping the commercial fields from master.

**Files:** `sql/b5-3-lock-ap-master-products.sql`, `b5-3-verify.sql` (21 checks),
`b5-3-rollback.sql`.
- **What it does** (one transaction):
  - drops the allow-all policy `public_all`;
  - REVOKEs ALL from `anon`, TRUNCATE and MAINTAIN (Postgres 17+) included;
  - leaves `authenticated` only SELECT, INSERT and UPDATE, which is what the apps use. DELETE,
    TRUNCATE, REFERENCES, TRIGGER and MAINTAIN are revoked. Neither app deletes a master row;
  - adds THREE policies, all PERMISSIVE and TO `authenticated`, in B1's style:
    - `ap_master_products_staff_read`: FOR SELECT, USING `(select private.is_staff())`;
    - `ap_master_products_owner_insert`: FOR INSERT, WITH CHECK `(select private.is_owner())`;
    - `ap_master_products_owner_update`: FOR UPDATE, USING and WITH CHECK
      `(select private.is_owner())`.

    There is no DELETE policy. With DELETE revoked, no login deletes a master row through the API,
    the owner's included. The owner can still delete one in the Table Editor.
- **What each caller gets afterwards** (measured with the real app code, below):
  - **the owner:**
    - the desktop load, the backup and the phone's connect read all work;
    - every master save works: a new product inserts a row (its id comes from the table's
      counter), and an existing one updates its own row, found by slug;
    - DELETE and TRUNCATE are refused, and neither app sends one;
  - **an auditor:**
    - reads the whole catalogue, on the desktop and the phone;
    - every master save is refused with `403`. The desktop logs
      `Master catalogue save status: http 403` and keeps the change only in that page and in the
      venue's own products: the accepted consequence above. Nobody is signed out;
  - **a client member, or a login with no profile:**
    - reads an empty list (`200`, not an error). The desktop merges no master density.
    - The phone keeps the venue's own densities, and does **not** show its amber
      "Master densities did not load" banner: that shows only when the read fails.
    - Every write is refused with `403`.
    - Neither kind of login has work in the apps today, and B5.6 will close `ap_clients` to them;
  - **`anon`:** every request is refused (`401`);
  - **`service_role` and the table owner:** unchanged.
- **The guard** refuses, changing nothing, unless:
  - the table is exactly as B1 recorded it, the same test as B5.1's and B5.2's;
  - `private.is_owner()` and `private.is_staff()` both exist, are SECURITY DEFINER, and
    `authenticated` may run them;
  - at least one login is marked owner.
- **Before committing, the file proves:**
  - RLS is on;
  - exactly the three policies are there, compared with spaces and case ignored;
  - nothing is granted to `anon` or PUBLIC, on the table or a column;
  - `authenticated` holds exactly INSERT, SELECT and UPDATE, from the owner;
  - what each role can really do, counting inherited roles.

  Any doubt raises, and the whole file rolls back.

**Why it is safe (measured 15 Dec 2026):**
- **What the apps send, derived from their real code** (the harness ran it and recorded every
  request; nothing was transcribed). Exactly three request shapes reach the table, and each carries
  the signed-in login's token:
  - **desktop** `GET ?order=id.asc`, sent twice:
    - by `dbLoadAll`. A failure there is silent: the load goes on without master densities;
    - by the backup, which is owner-only already;
  - **desktop** `POST ?on_conflict=slug&select=slug` with `resolution=merge-duplicates`: the one
    master save, `addToMasterCatalogue`. It is called by:
    - `saveProduct` (an edit, and a new product);
    - invoice import (`applyInvoiceToProducts`, twice);
    - `confirmNewBarcodeProduct`;
  - **phone** `GET ?select=slug,data`: `loadProductsFromSupabase`, when it connects to a venue.

  The phone has no master writer. The Worker does not touch the table.
- **Live, read-only, with the publishable key alone (15 Dec 2026):**
  - 66 rows, ids 13 to 5890; every slug is set and unique; the newest `updated_at` is 27 Aug 2026;
  - every one of the 25,320 numbers in the rows' data prints back identically in a browser. So
    live check L2's re-save changes no stored value;
  - the default on the `id` column cannot be read: the API's schema answer needs a secret key. So
    the harness runs both possibilities, a serial id (as the desktop's bootstrap SQL defines it) and
    an identity id. Verify check 15 covers both.
- **The only login is the owner's** (B1: `owner_logins` 1), so nothing either app does changes.
- **An r101 phone**, which sends the key as its bearer, would lose master densities and fall back to
  the venue's own. Every phone should be on r105 anyway ("Before B5.4").

**Harness** (scratchpad `b53/`, PGlite; Postgres 19, plus a text-substituted run of the pre-17
branch): **267 / 267**.
- **The fixture is the live state:**
  - B1's real helpers, the real B5.1 and B5.2 locks, and row 1 in `ap_batches`;
  - an owner, an auditor, a client member, and a login with no profile.
- **Every app request comes from the real code** of desktop r106 and phone r105:
  - `DB`, `dbLoadAll`, `addToMasterCatalogue`, `fetchBackupTables`, `loadProductsFromSupabase` and
    both apps' request door (`sbFetch` → `sbHeaders`) are lifted out with `acorn` and run in a
    node `vm`;
  - only `fetch` is replaced, by a translator that runs each request as PostgREST does: one
    transaction, `SET LOCAL ROLE`, and the token's claims;
  - the census above is the list of requests that code sent.
- **Negative control:** before the lock, the verify fails exactly checks 2–6, `b5-2-verify.sql`
  passes all 18, a stranger reads the table (`200`), and an auditor's master save lands.
- **After the lock:** the verify passes all 21. Each login gets what is listed above, through the
  real code:
  - the owner's load runs the density merge, a new product inserts, an existing one updates by
    slug, and the backup reads every table;
  - the auditor reads, and both of its saves (insert and update) are refused `403`, with the table
    unchanged;
  - the client member and the no-profile login read an empty list, and their saves are refused;
  - `anon` is refused on GET, POST, PATCH and DELETE (`401`);
  - TRUNCATE is refused for every login and `anon`, and a `403` never signs anyone out;
  - the three still-open tables stay open, `ap_products` stays refused, and `ap_batches` stays
    owner-only.
- **The live-check lines below are the ones the harness runs**, and it checks that this file
  carries them exactly.
- **A whole-catalog diff is derived, not listed:**
  - only the table's access list, its policies and three comments changed;
  - 13 access-list entries were removed: `anon`'s 8, and `authenticated`'s DELETE, MAINTAIN,
    REFERENCES, TRIGGER and TRUNCATE. None were added;
  - one policy was removed, and the three were added.
- **The older verify files, measured on the locked state:**
  - `b5-2-verify.sql` now fails exactly 22, 23 and 24;
  - `b1-verify.sql` and `b5-1-verify.sql`: checks 21, 22 and 23, which already fail since B5.1 and
    B5.2, now also name `ap_master_products`.
- **The rollback** gives back the exact pre-state; a row saved after the lock stays. A second run
  of either file refuses and changes nothing.
- **Refusals:**
  - 24 wrong pre-states are refused, among them each helper missing, not SECURITY DEFINER, or not
    runnable by `authenticated`;
  - roles through which `anon` or `authenticated` would inherit too much are caught by the proof;
  - the rollback refuses 10 wrong states.
- **39 verify mutations** each fail exactly the check they should. Check 15 is also tested against
  reality: with the counter closed to `authenticated`, the owner's insert really fails, and an
  identity id needs no privilege at all.
- **33 / 33 mutants of the three files caught.** Among them:
  - in the lock: no REVOKE, `authenticated` keeping DELETE/TRUNCATE or MAINTAIN, no DROP POLICY,
    each policy widened or narrowed (the read owner-only or `true`, the insert open to staff, the
    update's USING or WITH CHECK loosened, TO public), a policy missing, each guard removed, no
    proof before commit;
  - in the rollback: no MAINTAIN or no DELETE given back, the policy not permissive, a B5.3 policy
    left in place, the guard removed or loosened;
  - seven weakened verify checks.

**Run (Jeremy), in this order:**
1. SQL Editor → paste `sql/b5-3-lock-ap-master-products.sql` whole → Run. Supabase may warn about a
   destructive operation (the DROP POLICY); confirm. Expect one row:
   - `result`: B5.3 ap_master_products locked;
   - `rows` 66 (more if products were added since 15 Dec);
   - `policies`: `ap_master_products_owner_insert (INSERT); ap_master_products_owner_update (UPDATE);
     ap_master_products_staff_read (SELECT)`;
   - `rls` on, `anon_privileges` none, `authenticated_privileges` `INSERT,SELECT,UPDATE`;
   - `owner_logins` 1, `readers` 1.

   A red "B5.3 NOT APPLIED" means nothing changed: send it to Claude.
2. Paste `sql/b5-3-verify.sql` → Run → "all 21 checks ok".
3. **The live checks.** None of them leaves anything behind:
   - L1. **Desktop:** hard refresh. Still signed in, no red banner, and Products lists the
     catalogue. In the console, `masterProducts.length` should print 66 (or the current count).
   - L2. **Desktop console: the owner's master save.** The line re-saves the first master row
     exactly as it reads it, through `DB.upsertResult`, the request every master save sends. It
     then reads the row back. Expect
     `saved: true 201 | same row: true | data unchanged: true | updated_at unchanged: true`
     (the number may read 200; any 2xx is a success):
     ```js
     (async () => { const m = (await DB.getResult('ap_master_products', '?order=id.asc&limit=1')).rows[0]; const r = await DB.upsertResult('ap_master_products', { slug: m.slug, data: m.data }); const b = (await DB.getResult('ap_master_products', '?slug=eq.' + encodeURIComponent(m.slug))).rows[0]; console.log('saved:', r.ok, r.status, '| same row:', b.id === m.id, '| data unchanged:', JSON.stringify(b.data) === JSON.stringify(m.data), '| updated_at unchanged:', b.updated_at === m.updated_at); })();
     ```
     `true` proves the owner's write through the policies (the update path) and the owner's read.
     Nothing changes: the data goes back as it came, and the probe above found that no number in
     the table changes on the way.
   - L3. **A stranger is refused:** the publishable key alone. Expect `401` and
     `permission denied for table ap_master_products` (code `42501`). Before B5.3 it answers `200`
     and `[{"id":13}]`. Claude can run the same read-only check from here.
     ```js
     const r = await fetch(SUPABASE_CONFIG.url + '/rest/v1/ap_master_products?select=id&limit=1', { headers: { apikey: SUPABASE_CONFIG.key } }); console.log(r.status, await r.text());
     ```
   - L4. **Phone:** open the app and connect to 1 Up Sports Bar. The products load, product search
     works, and there is no amber "Master densities did not load" banner.
   - **Not checked live: the insert path** (a new product's first master save). A live test would
     leave a row that no login can delete through the API. The harness covers it. Your next real
     new product exercises it: if the desktop console then shows
     `Master catalogue save status: http 403`, tell Claude.

**Roll back:** SQL Editor → `sql/b5-3-rollback.sql` → "B5.3 rolled back". No app change goes with
B5.3, so there is nothing to revert first. Rows saved after the lock stay. After B5.3,
`sql/b5-2-verify.sql` fails checks 22, 23 and 24: that is this step, by design.

**Applied live and verified, 15 Dec 2026 (Jeremy).** He ran the file byte-identical to `0cef1c8`, and
confirmed Supabase's destructive-operation warning.
- **Lock:** `B5.3 ap_master_products locked | 66 | owner_insert (INSERT); owner_update (UPDATE); staff_read (SELECT) | on`.
- **Verify:** all 21 checks ok.
- **L1, desktop:** signed in, no banner, Products loads, and `masterProducts.length` printed 66.
- **L2, the owner's master save:**
  `saved: true 200 | same row: true | data unchanged: true | updated_at unchanged: true`. The live
  upsert answered `200`, where the harness's stand-in for the REST API answers `201`; the check
  allowed for either. So the owner's write and read through the policies work, and the row is
  unchanged.
- **L3, a stranger** (Claude, read-only, the publishable key alone): `200` and 66 rows before the
  lock (earlier on 15 Dec), and `401` `42501` "permission denied for table ap_master_products"
  after (04:09:33 UTC). The same probe found `ap_batches` and `ap_products` still `401`, and the
  three open tables still `200`.
- **L4, phone:** connects to 1 Up Sports Bar, products and search load, and no amber banner shows.
- **B5.3 is done:** the lock, verify 21/21, a stranger refused `401`, and the owner's read and save
  through the policies. The insert path (a new product's first master save) stays covered by the
  harness until the next real new product, as planned above.

### Before B5.4 (locking `ap_mobile_counts`)
In this order, each one confirmed before the next:
1. **r104 is live, and EVERY phone in use runs it.** Each phone should show
   `3.8-2026-06-10-r104`, be signed in, and have synced one count that arrived tagged. A phone
   still on r101 sends no token and no `client_slug`, so §3's policy refuses its every write
   (§6 notes 2 and 4). **r104 live since 30 Nov 2026; Jeremy's phone verified 9 Dec 2026** (AP-3128,
   tagged, below). **Closed 16 Dec 2026:** Jeremy confirmed that only his phone has ever counted for
   1 Up Sports Bar, and that it has run r105 since 10–11 Dec (confirmed 11 Dec). There is no other
   phone to check.
2. **Then remove the desktop's `client_slug IS NULL` import fallback** in `importByCode` (the
   comment above it still says "REMOVE … in B3b (r103)"). While it exists, an untagged count can be
   imported into any venue by its code. That includes counts untagged by a venue delete (§6 note 7).
   **Done in r105** (live 10 Dec 2026). The live table held no untagged count
   that day (read-only: 2 rows, both tagged). This makes step 1's "any other phone" check urgent:
   once r105 is live, a count from a phone still on r101 arrives untagged, and the desktop answers
   "not found" for its code. The count is not lost (it is on the server, and on the phone).
3. Then B5.4 itself, with the TRUNCATE revoke (§6 note 1): applied live 16 Dec 2026 (below).

Not an auth prerequisite, but strongly advised before B5.4: **every phone on r105.** B5.4's
per-venue policy does not stop an r104 phone from overwriting its own venue's older count by code.
Only r105 does that. **Met:** the one phone in use has run r105 since 10–11 Dec (step 1).

r104 also fixed the desktop's delete-venue box (r103), which showed the venue name in CAPITALS: a
global `label` rule uppercased it, while the typed match is case-sensitive. That is the only desktop
change in r104.

### B5.4 — lock `ap_mobile_counts` (written, applied live and verified 16 Dec 2026; the phone check L4 pending)
§3, as amended by Jeremy on 16 Dec 2026, says **SELECT / INSERT / UPDATE: `can_work(client_slug)`;
INSERT, and UPDATE as the row ends up, also require `client_slug IS NOT NULL`; no DELETE.** The owner
syncs and imports every venue's counts; an auditor only their own venue's.

**Why now:** the plan fixes `ap_mobile_counts` as B5.4. Every step of "Before B5.4" above is met:
- every phone in use runs r105 (Jeremy, 16 Dec 2026: only his phone has ever counted for 1 Up);
- the desktop's untagged import fallback is gone (r105);
- the TRUNCATE revoke is part of this file.

**Jeremy's decisions, 16 Dec 2026:** the policies proposed in B5.4's read-only Step 1, including two
changes to §3 as first written (both recorded in §3):
- no DELETE policy, and DELETE revoked from `authenticated`;
- an update must leave the count tagged, as well as at a venue the login works at.

**Files:** `sql/b5-4-lock-ap-mobile-counts.sql`, `b5-4-verify.sql` (21 checks), `b5-4-rollback.sql`.
- **What it does** (one transaction):
  - drops the allow-all policy `allow all`;
  - REVOKEs ALL from `anon`, TRUNCATE and MAINTAIN (Postgres 17+) included;
  - leaves `authenticated` only SELECT, INSERT and UPDATE, which is what the apps use. DELETE,
    TRUNCATE, REFERENCES, TRIGGER and MAINTAIN are revoked;
  - adds THREE policies, all PERMISSIVE and TO `authenticated`, each calling B1's
    `private.can_work`:
    - `ap_mobile_counts_venue_read`: FOR SELECT, USING `private.can_work(client_slug)`;
    - `ap_mobile_counts_venue_insert`: FOR INSERT, WITH CHECK
      `client_slug is not null and private.can_work(client_slug)`;
    - `ap_mobile_counts_venue_update`: FOR UPDATE, USING `private.can_work(client_slug)`, WITH CHECK
      `client_slug is not null and private.can_work(client_slug)`.

    `can_work` reads the row's own venue, so it is not wrapped in `(select …)` as B5.2's and B5.3's
    tests are: it is asked once per row, which costs nothing at this table's size.
- **What each caller gets afterwards** (measured with the real app code, below):
  - **the owner:**
    - every phone path works: a first sync inserts, a re-sync updates the count's own row, and both
      "code already taken" paths behave as in r105;
    - the desktop's Import by code and the backup read every venue's counts, untagged ones included;
    - an untag, an untagged insert, a DELETE and TRUNCATE are all refused. The owner CAN move a
      count to another venue (it works at every venue); no app sends that;
  - **an auditor of the venue:**
    - syncs and imports that venue's counts, through every phone path;
    - sees no other venue's count. A code held by another venue's count still answers "duplicate"
      (`409`), so the phone takes a fresh code, as r105 does for any taken code. That reveals only
      that the code exists;
    - cannot move a count to another venue, untag it, delete it or truncate the table;
  - **an auditor of another venue, a client member, or a login with no profile:**
    - Accept & sync is refused with `403`. The phone says "Not synced — the server refused it
      (HTTP 403)", and the count stays on the phone, with the same lines and code. Download CSV still
      works. Nobody is signed out;
    - even a code that is taken answers `403`, not `409`: the policy is checked first, so the refusal
      gives no hint that the code exists;
    - Import by code answers "not found" (the read is allowed, and returns no row);
  - **`anon`:** every request is refused (`401`);
  - **`service_role` and the table owner** (the Table Editor): unchanged.
- **A venue delete still untags that venue's counts.** The desktop's Delete venue deletes only the
  `ap_clients` row. The foreign key's `ON DELETE SET NULL` then clears `client_slug` on that venue's
  counts. The database carries that out itself, and row security does not apply to it, so the "stays
  tagged" rule does not block it. The count is kept, only the owner sees it, and the backup still
  carries it (§6 note 7).
- **The guard** refuses, changing nothing, unless:
  - the table is exactly as B1 recorded it, the same test as B5.1–B5.3;
  - `client_slug` is there with B1's foreign key (`ON UPDATE CASCADE ON DELETE SET NULL`), and
    `count_id` is there (r105's SQL);
  - `private.can_work(text)` exists, is SECURITY DEFINER, and `authenticated` may run it;
  - at least one login is marked owner.
- **Before committing, the file proves:**
  - RLS is on;
  - exactly the three policies are there, compared with spaces and case ignored;
  - nothing is granted to `anon` or PUBLIC, on the table or a column;
  - `authenticated` holds exactly INSERT, SELECT and UPDATE, from the owner;
  - what each role can really do, counting inherited roles.

  Any doubt raises, and the whole file rolls back.

**Why it is safe (measured 15–16 Dec 2026):**
- **What the apps send, derived from their real code** (Step 1, and again in the harness, which runs
  that code and records every request). Exactly four request shapes reach the table, and each carries
  the signed-in login's token:
  - **phone** `POST ?select=code,count_id`, the count with its venue tag and `count_id`, by
    `pushCountToSupabase`. It is called by Accept & sync (`acceptAndSync`) and by Sync with a typed
    code (`syncWithCode`);
  - **phone** `PATCH ?count_id=eq.<id>&client_slug=eq.<venue>&select=code,count_id`, only after a
    duplicate code. Its body carries neither `client_slug` nor `count_id`, so the "stays tagged" rule
    cannot refuse it;
  - **desktop** `GET ?code=eq.<code>&client_slug=eq.<venue>&order=created_at.desc.nullslast&limit=1&select=*`:
    Import by code;
  - **desktop** `GET ?order=id.asc`: the backup, which is owner-only already.

  Nothing in either app deletes a count. A signed-out phone sends nothing. The Worker does not touch
  the table.
- **Live, read-only, with the publishable key alone (15 Dec 2026, 14:39 UTC):**
  - 2 rows: `AP-5723` (id 24, 88 lines, 24 Jul 2026) and `AP-3128` (id 25, 1 line, 8 Dec 2026,
    21:16:22 UTC);
  - both are tagged `c_1775024388916` and have their own `count_id`;
  - no row is untagged or names a missing venue, and no code repeats.
- **The only login is the owner's** (B1: `owner_logins` 1), so nothing either app does changes.
- **The `id` column's default cannot be read** with the publishable key, so the harness runs both
  possibilities, a serial id and an identity id. Verify check 14 covers both.

**Harness** (scratchpad `b54/`, PGlite; Postgres 19, plus a text-substituted run of the pre-17
branch): **357/357 checks passed**.
- **The fixture is the live state:**
  - B1's real helpers and its real `client_slug` column, foreign key and index;
  - r105's real SQL, run whole;
  - the real B5.1, B5.2 and B5.3 locks, and row 1 in `ap_batches`;
  - the two live counts (ids 24 and 25, with their dates);
  - two more venues, each with one count and one auditor;
  - an owner, an auditor of 1 Up, a client member of 1 Up, and a login with no profile.
- **Every app request comes from the real code** of phone r105 and desktop r106:
  - lifted out with `acorn` and run in a node `vm`: `acceptAndSync`, `syncWithCode`,
    `pushCountToSupabase`, `importByCode`, `confirmDeleteVenue`, `fetchBackupTables`, and both apps'
    request door;
  - only `fetch` is replaced, by a translator that runs each request as PostgREST does: one
    transaction, `SET LOCAL ROLE`, and the token's claims;
  - the census above is the list of requests that code sent.
- **Negative control:** before the lock:
  - the verify fails exactly checks 2–6, and `b5-3-verify.sql` and `r105-verify.sql` pass in full;
  - a stranger reads the table (`200`);
  - an auditor of another venue syncs a count tagged 1 Up, a client member imports one, and the
    owner can untag one.

  So the lock is what stops each of these.
- **After the lock:** the verify passes all 21. Each login gets what is listed above, through the
  real code. For the owner and for an auditor of 1 Up, each of these works:
  - the first sync;
  - a re-sync after an edit;
  - a re-sync through the typed-code box;
  - a phone-made code that an older count holds (a fresh code; the older count untouched);
  - a typed code that another count holds (refused, both rows untouched, the phone's code
    restored), with and without an earlier sync of this count;
  - Import by code;
  - a re-import question, where Cancel changes nothing.

  The other three logins are refused `403` with the count kept on the phone. Their import finds
  nothing.
- **Delete venue, run through the real desktop code with the lock on:**
  - one DELETE to `ap_clients`;
  - the venue's count is kept and untagged, and its memberships are gone;
  - the owner's backup still carries the count, and no other login sees it;
  - Import by code answers "not found";
  - the verify still passes.

  This was run twice: with the table owned by a superuser, and by an ordinary role with no
  BYPASSRLS.
- **The id counter:** with an identity id, the owner's first sync needs no sequence privilege. With
  a serial id closed to `authenticated`, the first sync really fails and check 14 fails.
- **A whole-catalog diff is derived, not listed:**
  - only the table's access list, its policies and three comments changed;
  - 13 access-list entries were removed: `anon`'s 8, and `authenticated`'s DELETE, MAINTAIN,
    REFERENCES, TRIGGER and TRUNCATE. None were added;
  - one policy was removed, and the three were added;
  - the columns, constraints, index and rows are unchanged.
- **The older verify files, measured on the locked state:**
  - `b5-3-verify.sql` now fails exactly 23, 24 and 25 (its "three still open" checks);
  - `r105-verify.sql` now fails exactly 21 and 22 (its "until B5.4" checks);
  - `b5-2-verify.sql` checks 22–24, and `b1-verify.sql` and `b5-1-verify.sql` checks 21–23, already
    fail since B5.1–B5.3. They now also name `ap_mobile_counts`.
- **The rollback** gives back the exact pre-state, and every older verify file reads as before. A
  count synced under the lock stays. A count refused under the lock syncs once the lock is rolled
  back. A second run of either file refuses and changes nothing.
- **Refusals:**
  - 25 wrong pre-states are refused. Among them: the venue key changed to delete counts with the
    venue, `count_id` missing, and `can_work` missing, not SECURITY DEFINER, or not runnable by
    `authenticated`;
  - roles through which `anon` or `authenticated` would inherit too much are caught by the proof;
  - the rollback refuses 12 wrong states, among them a DELETE policy added and the "stays tagged"
    test removed.
- **41 verify mutations** each fail exactly the check they should.
- **44/44 mutants of the three files caught.** Among them:
  - in the lock: each policy widened (the read open to all staff or `true`, the insert or the update
    no longer requiring a tag, the update's USING `true`, TO public), a policy missing, a DELETE
    policy added, `authenticated` keeping DELETE, TRUNCATE or MAINTAIN, no REVOKE, no DROP POLICY,
    each guard removed, no proof before commit;
  - in the rollback: no MAINTAIN, TRUNCATE or DELETE given back, the policy not permissive or not
    TO public, a B5.4 policy left in place, the guard removed or loosened;
  - ten weakened verify checks.

**Run (Jeremy), in this order:**
1. SQL Editor → paste `sql/b5-4-lock-ap-mobile-counts.sql` whole → Run. Supabase may warn about a
   destructive operation (the DROP POLICY); confirm. Expect one row:
   - `result`: B5.4 ap_mobile_counts locked;
   - `rows` 2 (more if counts were synced since 15 Dec), `untagged` 0;
   - `policies`: `ap_mobile_counts_venue_insert (INSERT); ap_mobile_counts_venue_read (SELECT);
     ap_mobile_counts_venue_update (UPDATE)`;
   - `rls` on, `anon_privileges` none, `authenticated_privileges` `INSERT,SELECT,UPDATE`;
   - `owner_logins` 1.

   A red "B5.4 NOT APPLIED" means nothing changed: send it to Claude.
2. Paste `sql/b5-4-verify.sql` → Run → "all 21 checks ok".
3. **The live checks.** L1–L3 leave nothing behind. L4 leaves one test row, which you delete.
   - L1. **Desktop:** hard refresh. Still signed in, no red banner. Then Finalise audit →
     **Download backup**: it completes. It reads every table, `ap_mobile_counts` included, and one
     refused table would refuse the whole export. The file is saved on your computer; nothing changes
     on the server.
   - L2. **Desktop console: the owner's read and write through the policies.** The line reads
     `AP-3128` exactly as Import by code asks for it. It then saves it back unchanged, through the
     request a phone's re-sync sends: an update by its `count_id` at its venue. Last, it reads it
     again. Expect `read: true 200 1 | re-saved: true 200 | same row: true | unchanged: true` (any
     2xx is a success):
     ```js
     (async () => { const S = 'c_1775024388916'; const g = await DB.getResult('ap_mobile_counts', '?code=eq.AP-3128&client_slug=eq.' + S + '&order=created_at.desc.nullslast&limit=1&select=*'); const m = g.rows[0]; const p = await DB.patchResult('ap_mobile_counts', '?count_id=eq.' + m.count_id + '&client_slug=eq.' + S, { code: m.code, client: m.client, csv_data: m.csv_data, created_at: m.created_at, lines: m.lines }); const b = (await DB.getResult('ap_mobile_counts', '?count_id=eq.' + m.count_id + '&select=*')).rows[0]; console.log('read:', g.ok, g.status, g.rows.length, '| re-saved:', p.ok, p.status, '| same row:', b.id === m.id, '| unchanged:', JSON.stringify(b) === JSON.stringify(m)); })();
     ```
     Nothing changes: every value goes back as it came, and the table has no "updated" column. You
     can also run it once BEFORE step 1: it prints the same line, which shows the lock changed
     nothing for you.
   - L3. **A stranger is refused:** the publishable key alone. Expect `401` and
     `permission denied for table ap_mobile_counts` (code `42501`). Before B5.4 it answers `200`
     and `[{"id":24}]`. Claude can run the same read-only check from here.
     ```js
     const r = await fetch(SUPABASE_CONFIG.url + '/rest/v1/ap_mobile_counts?select=id&limit=1', { headers: { apikey: SUPABASE_CONFIG.key } }); console.log(r.status, await r.text());
     ```
   - L4. **Phone: the sync itself (optional; it leaves one row, which you delete).** Skip it if the
     phone holds a count you still need: your next real Accept & sync is then the check.
     1. On the phone, connected to 1 Up Sports Bar, count one line: any product, quantity 1.
     2. Review → **Accept & sync**. Expect "✓ Synced to cloud — enter code AP-#### on desktop".
        Write the code down.
     3. On the same screen, under "— or enter code manually —", type that same code → **Sync**.
        Expect "✓ Re-synced — this count's earlier sync was updated". That is the update path.
     4. Do NOT import it on the desktop.
     5. Supabase → Table Editor → `ap_mobile_counts` → the row with that code (`client_slug`
        `c_1775024388916`, `lines` 1) → delete that one row. Leave `AP-5723` and `AP-3128`.
     6. Phone → **Reset all counts** → OK. Otherwise its next sync would bring the deleted row back
        (r105: a count whose row is gone syncs again as a new row).

     If step 2 says "Not synced — the server refused it (HTTP 403)", the count is still on the phone:
     send Claude the message.

**Roll back:** SQL Editor → `sql/b5-4-rollback.sql` → "B5.4 rolled back". No app change goes with
B5.4, so there is nothing to revert first. Counts synced after the lock stay. A count refused while
the lock was on is still on the phone: sync it again after the rollback.

**After B5.4, older verify files report `ap_mobile_counts` as changed, by design:**
- `sql/b5-3-verify.sql` fails checks 23, 24 and 25;
- `sql/r105-verify.sql` fails checks 21 and 22 (its header expects this once B5.4 has run).

**Applied live and verified, 16 Dec 2026 (Jeremy, about 04:45 NZDT):**
- **Lock:** "B5.4 ap_mobile_counts locked | 2 | 0 untagged | venue_insert (INSERT); venue_read
  (SELECT); venue_update (UPDATE) | on". The file was byte-identical to `2fab406`, and the
  destructive-operation warning was confirmed.
- **Verify:** all 21 checks ok.
- **L1 (desktop):** signed in, no banner, and Download backup completes.
  - **The schema-3 backup was seen live** (r105's format; build r106, taken 16 Dec 04:50 NZDT, after the lock): all 7 tables, and each table's row count matches the header (clients 1, sessions 3, master 66, batches 1, profiles 1, memberships 0, mobile_counts 2). The two counts' CSV md5s are unchanged (`AP-5723` `ee0ec0a7…`, `AP-3128` `c2462875…`).
- **L2 (desktop console):** `read: true 200 1 | re-saved: true 200 | same row: true | unchanged:
  true`. The owner's read, and the request a phone's re-sync sends, both pass the policies and change
  nothing.
- **L3 (a stranger), run by Claude in the claude.ai chat:** the publishable key alone, `GET
  ap_mobile_counts`. Immediately BEFORE the lock (16 Dec about 04:42 NZDT): `200` with both rows
  (24 `AP-5723`, 25 `AP-3128`). Right AFTER it: `401` and `42501`.
  - Claude Code ran it again (read-only, at 15 Dec 15:52:44 UTC, 16 Dec 04:52 NZDT): `401` and
    `42501` "permission denied for table ap_mobile_counts".
  - The same probe: `ap_products`, `ap_batches` and `ap_master_products` still `401`;
    `ap_clients` and `ap_audit_sessions` still `200` (open until B5.5 and B5.6).
- **L4 (a phone sync): pending.** Not run, on purpose: Jeremy's next real **Accept & sync** is the
  check.
  - It is a real count, so there is no test row to delete.
  - Expect "✓ Synced to cloud — enter code AP-#### on desktop". That is the INSERT through
    `ap_mobile_counts_venue_insert`, the one app request no live check has sent yet. L2 already sent
    the re-sync's update.
  - "Not synced — the server refused it (HTTP 403)" means the count is still on the phone: send
    Claude the message.

**B5.4 is done:** lock, verify 21/21, stranger `401`, and the owner's read and update through the
policies. Until L4 passes, the phone's first sync through the lock is tested only in the harness.

### B5.5 — lock `ap_audit_sessions` (written, applied live and verified 16 Dec 2026; the first new period pending)
§3, as amended by Jeremy on 16 Dec 2026, says **SELECT / INSERT / UPDATE: `can_work(client_slug)`;
INSERT, and UPDATE as the row ends up, also require `client_slug IS NOT NULL`; no DELETE; an update
may not change `client_slug`.** The owner loads and saves every venue's periods; an auditor only
their own venue's.

**Why now:** the plan locks `ap_clients` last (B5.6), so `ap_audit_sessions` is the last table but
one. It holds the copy of each period that wins at load (pitfall 13 in `CLAUDE.md`), so it carries
more risk than the four tables locked so far.

**Step 1, read-only (16 Dec 2026).** Every request was taken from the real code of desktop r106 run
against a fake server, never copied by hand.
- **Only the desktop touches the table.** The phone (r105) and the Worker never do. Every request
  carries the signed-in login's token as the bearer and the publishable key as `apikey` only.
- **Exactly three request shapes:**
  - the load, `dbLoadAll`: `GET ?order=updated_at.desc`;
  - the backup (owner only): `GET ?order=id.asc`;
  - every save, `dbSaveSession`: `POST ?on_conflict=session_id&select=session_id`, with `Prefer:
    resolution=merge-duplicates,return=representation`, body `{ client_slug, data, session_id }`.
    One insert-or-update, sent whether the period is new or not.
- **17 places save a period** (16 lines; roll over saves twice). Each passes the venue that owns the
  period, so every save names the period's own venue:
  - sales import; invoice import, edit, delete (both delete paths); stock adjustment;
  - finalise (twice: the stocktake and its wrapper), the Finalise page, roll over (the closed period
    and the new one), reopen, re-close (the period and its successor), amend closing;
  - **two run on load:** the ghost-purchase purge and the `seq` backfill.
- **No app ever deletes a period.**
- **Live (read with the publishable key alone):** 3 rows (ids 298, 301, 314), all tagged 1 Up Sports
  Bar. None untagged, none naming a missing venue. `session_id` is UNIQUE, so no duplicates.
- **Measured in a throwaway Postgres:** a save needs INSERT (checked on the proposed row even when
  the save ends up updating), UPDATE (on the existing row and the result) and SELECT (the save asks
  for its row back). An upsert naming another venue's `session_id` is refused, so a period cannot be
  taken over by its id. But a login that works at both venues passes every policy when it saves a
  period with the other venue open: that is a MOVE, and only a trigger can stop it.

**Jeremy's decisions, 16 Dec 2026** (all recorded in §3):
- no DELETE policy, and DELETE revoked from `authenticated`; a deleted venue's leftover periods are
  cleaned up in the Table Editor (§6 note 7);
- every insert and update must leave the period tagged;
- the keep-venue trigger;
- on the pre-invite gate (above): no login other than the owner's until B5.6 is live (removed
  18 Dec 2026, when B5.6 went live).

**Files:** `sql/b5-5-lock-ap-audit-sessions.sql`, `b5-5-verify.sql` (23 checks), `b5-5-rollback.sql`.
- **What it does** (one transaction):
  - drops the allow-all policy `public_all`;
  - REVOKEs ALL from `anon`, TRUNCATE and MAINTAIN (Postgres 17+) included;
  - leaves `authenticated` only SELECT, INSERT and UPDATE. DELETE, TRUNCATE, REFERENCES, TRIGGER and
    MAINTAIN are revoked;
  - adds THREE policies, all PERMISSIVE and TO `authenticated`, each calling B1's
    `private.can_work`:
    - `ap_audit_sessions_venue_read`: FOR SELECT, USING `private.can_work(client_slug)`;
    - `ap_audit_sessions_venue_insert`: FOR INSERT, WITH CHECK
      `client_slug is not null and private.can_work(client_slug)`;
    - `ap_audit_sessions_venue_update`: FOR UPDATE, USING `private.can_work(client_slug)`, WITH CHECK
      `client_slug is not null and private.can_work(client_slug)`;
  - adds the function `private.ap_audit_sessions_keep_venue()` (SECURITY INVOKER, empty
    `search_path`; no role may call it directly) and the trigger `ap_audit_sessions_keep_venue`
    (BEFORE UPDATE, FOR EACH ROW) that runs it. Any update that changes `client_slug` is refused with
    `42501`, "B5.5: an audit period cannot move to another venue (client_slug is fixed once saved)",
    and a hint pointing here.
- **The guard** refuses unless the table is exactly as B1 recorded it: the one allow-all policy;
  `anon` and `authenticated` holding all 8 privileges (7 before Postgres 17), granted by the owner,
  no grant option, no PUBLIC or column grant; no trigger of its own; `client_slug` of type `text`;
  `UNIQUE (session_id)` (every save depends on it); `private.can_work` there, SECURITY DEFINER and
  runnable by `authenticated`; at least one owner login; and B5.5 not already run. The person running
  it must be the table's owner.
- **The proof** before COMMIT re-reads the policies, the privileges (inherited ones included), the
  trigger's definition and the function's settings, and rolls the whole file back if any differs.
- **Not touched:** the rows, the columns, the keys, RLS itself (stays on), the id counter, the
  helpers, and the other five tables.

**What each login gets afterwards** (measured with the real desktop r106 code, below):
- **the owner:** everything as today, every venue. A move of a period to another venue is refused.
- **an auditor of 1 Up:** loads and saves 1 Up's periods only, through all 17 places.
- **an auditor of another venue:** 1 Up's periods are invisible, and every save at 1 Up is refused
  `403`, including one that carries a 1 Up `session_id` under its own venue.
- **a client member, or a login with no profile:** loads no period at all. Every save is refused
  `403`.
- **a stranger (the publishable key alone):** `401` on everything; the desktop stays signed out.
- **The Table Editor and the SQL Editor** still read, change and delete any row (row security does not
  apply there), **except that a move is refused there too**, by the trigger, the secret key included.
  A deliberate move, run in the SQL Editor as one query:
  ```sql
  alter table public.ap_audit_sessions disable trigger ap_audit_sessions_keep_venue;
  update public.ap_audit_sessions set client_slug = '<new slug>' where session_id = '<session id>';
  alter table public.ap_audit_sessions enable trigger ap_audit_sessions_keep_venue;
  ```
  `b5-5-verify.sql` fails check 11 while the trigger is off. The period also lives in the venue's own
  data in `ap_clients` (both stores, pitfall 13), so a real move must change that copy too.

**What the desktop shows when a period save is refused** (only a login that should not be editing
that venue is ever refused):
- the console logs `[AuditPro] r98 — WRITE DID NOT LAND: Audit period "…" — http 403`, and the red
  banner reads "⚠ A save did NOT reach the database (Audit period …)";
- **but the banner does not always stay up (the B5.5→B5.6 gap, measured).** r98's `noteWriteOk()`
  clears the banner on the next write that lands. While `ap_clients` is still open, the venue's own
  save lands right after the refused period save in 10 of the 14 actions (invoice edit, both invoice
  deletes, invoice import, finalise, the Finalise page, roll over, reopen, re-close, amend closing),
  and the banner is gone a moment later. It stays up in the other four (sales import, stock
  adjustment, and the two on-load saves). Either way the period change is lost on the next load,
  because the table copy wins. Hence the pre-invite gate item above (removed 18 Dec 2026, when B5.6
  went live). B5.6 closes the gap for a login
  with no venue, since its `ap_clients` save will be refused too. That a later successful write
  clears an earlier failure's banner is r98's own behaviour, older than B5, and not changed here.

**The id counter, measured:** an insert-or-update draws a new id from the counter before it finds
the existing row. So with the counter closed to `authenticated`, EVERY save fails, re-saves
included. `b5-5-verify.sql` check 15 watches it. Each save, and each run of L2 below, uses up one id
number; ids are not shown anywhere, and the live ids already have gaps.

**Tests** (a scratchpad harness against PGlite, which is Postgres; **1160 checks pass**, and
**61 deliberately broken copies** of the three files are each caught):
- **The real desktop r106**, the whole inline script booted as the browser boots it, signed in as each
  login, with only `fetch` replaced by a translator to PostgREST's rules. Each of the 17 save sites
  is reached through the function its button calls, and the set reached equals the set of
  `dbSaveSession` calls derived from the file's syntax tree.
- Before the lock (a negative control): the verify fails exactly checks 2–6, 11 and 12; an auditor
  of another venue's save at 1 Up lands; a client member reads every period; the owner can move or
  delete a period. So the lock, the revoke and the trigger are each what stops it afterwards.
- After the lock, for the owner and a 1 Up auditor: all 17 sites, each both re-saving a period and
  saving a new one. Every save lands `201`, no red banner, each row tagged 1 Up and holding exactly
  the period as the app has it, new rows drawing an id, no other venue's period changed. Roll over's
  automatic backup downloads for the owner and is refused for the auditor before it reads a period.
- Refused (an auditor of another venue, a client member, a login with no profile): all 17 sites, both
  paths, each save `403`, the refusal logged, the table unchanged, and the banner behaviour above.
- Moves (the owner, an auditor of two venues, a PATCH through the API, the SQL Editor as superuser
  and as an ordinary table owner, the secret key): all refused by the trigger. Untagging, an untagged
  insert, DELETE and TRUNCATE: refused. The deliberate-move steps above: work, and verify fails only
  check 11 meanwhile.
- Delete venue (the real `confirmDeleteVenue`): the venue's period stays, tagged with the deleted
  slug; only the owner sees it, the backup carries it, and the Table Editor (the secret key) can
  delete it.
- The load per login (owner 5 rows of the fixture's 5, a 1 Up auditor 3, an auditor of both venues 4,
  a client member 0, no profile 0), with no partial load; Download backup for the owner, refused for
  an auditor before it reads.
- The files: the result row; verify all 23 ok; a derived catalog diff (exactly 13 grants removed,
  one policy dropped and three added, one function, one trigger, five comments; nothing else);
  a second run refuses; the rollback restores the exact pre-state (the trigger and function gone)
  and keeps periods saved meanwhile; 26 guard refusals (the owner check included), 3 failures of the proof and 15 rollback refusals each
  change nothing;
  50 verify mutations each caught by exactly the right check; identity or serial ids, NOT NULL
  columns, and the Postgres 15 branch.
- L1–L3 below, exactly as written here, before and after the lock.

**After B5.5, older verify files report `ap_audit_sessions` as changed, by design:**
- `sql/b5-4-verify.sql` fails checks 24, 25 and 26 (its "two tables still open" checks);
- `sql/b1-verify.sql` also fails checks 5, 7 and 31 (they list and count the functions in schema
  `private`, and B5.5 adds one that no login may call); the checks it already failed still fail.
  **Corrected 16 Dec 2026 (B5.6):** this said check 5 only. B5.5's harness copy lacked B1's two Worker
  functions, so 7 and 31 already failed there before the lock; B5.6's harness, on a copy that has
  them as live does, measured all three;
- `sql/r105-verify.sql`, `b5-1-verify.sql`, `b5-2-verify.sql` and `b5-3-verify.sql` fail exactly the
  checks they fail now.

**Run order** (Jeremy, SQL Editor, the owner's dashboard):
1. Optional, before the lock: run L2 and L3 once, as a baseline. L2 should print the line below;
   L3 `200 [{"id":298}]`.
2. Paste `sql/b5-5-lock-ap-audit-sessions.sql` → Run. Confirm the destructive-operation warning (the
   one dropped policy). Expect one row: "B5.5 ap_audit_sessions locked | 3 | 0 |
   ap_audit_sessions_venue_insert (INSERT); ap_audit_sessions_venue_read (SELECT);
   ap_audit_sessions_venue_update (UPDATE) | ap_audit_sessions_keep_venue (BEFORE UPDATE) | on |
   none | INSERT,SELECT,UPDATE | 1". A red "B5.5 NOT APPLIED" message means nothing changed: send
   it to Claude.
3. Paste `sql/b5-5-verify.sql` → Run. Expect "all 23 checks ok".
4. The live checks, which leave nothing behind:
   - **L1 (desktop):** hard refresh. Signed in, no red banner, and the period selector shows the
     history. Finalise audit → **Download backup** completes, with sessions 3.
   - **L2 (desktop console):** re-saves the oldest period exactly as it is, through the policies and
     the trigger, and reads it back. Expect `read: true 200 1 | re-saved: true 200 | same row: true |
     unchanged: true` (the second number may read `201`; any 2xx is a save).
     ```js
     (async () => { const g = await DB.getResult('ap_audit_sessions', '?order=id.asc&limit=1&select=*'); const m = g.rows[0]; const p = await DB.upsertResult('ap_audit_sessions', { client_slug: m.client_slug, session_id: m.session_id, data: m.data }); const b = (await DB.getResult('ap_audit_sessions', '?session_id=eq.' + encodeURIComponent(m.session_id) + '&select=*')).rows[0]; console.log('read:', g.ok, g.status, g.rows.length, '| re-saved:', p.ok, p.status, '| same row:', b.id === m.id, '| unchanged:', JSON.stringify(b) === JSON.stringify(m)); })();
     ```
     "unchanged: true" compares the whole row, `updated_at` included, so nothing was rewritten.
   - **L3 (a stranger):** expect `401` and "permission denied for table ap_audit_sessions". Before the
     lock it answers `200 [{"id":298}]`. Claude can run this one too.
     ```js
     const r = await fetch(SUPABASE_CONFIG.url + '/rest/v1/ap_audit_sessions?select=id&limit=1', { headers: { apikey: SUPABASE_CONFIG.key } }); console.log(r.status, await r.text());
     ```
   - **Pending, on purpose: the first NEW period through the lock.** No console check can create a
     period without leaving one behind. Jeremy's next real **Close period & roll over** is the
     check. The red banner alone does not prove it (roll over's venue save, which lands after it,
     would clear a refusal's banner; see above), so check two things:
     - the console (F12) shows no `WRITE DID NOT LAND` line;
     - in the SQL Editor, `select id, session_id, client_slug from public.ap_audit_sessions order by
       id;` shows one row more than before the roll over, the newest tagged `c_1775024388916`.

     If either fails, do not reload: send Claude the console line.

**Roll back:** SQL Editor → `sql/b5-5-rollback.sql` → "B5.5 rolled back". It drops the trigger and its
function, drops the three policies, and restores `public_all` and every grant exactly as B1 recorded
them. No app change goes with B5.5, so there is nothing to revert first. Periods saved after the lock
stay.

**Found later (18 Dec 2026, by B5.6's broken copies):** this file's proof has the same NULL gap as
B5.6's had: its check of `private.ap_audit_sessions_keep_venue()` would let a function with no
`search_path` setting through. It did not matter: the file pins `search_path`, and `b5-5-verify.sql`
(all 23 ok live) confirmed the live function has an empty one. The file has run and must not run
again, so it is left as it is.

**Applied live and verified, 16 Dec 2026 (about 13:30 NZDT):**
- **Lock, run by Claude in the claude.ai chat:** "B5.5 ap_audit_sessions locked | 3 | 0 |
  venue_insert (INSERT); venue_read (SELECT); venue_update (UPDATE) | ap_audit_sessions_keep_venue
  (BEFORE UPDATE)". The file was byte-identical to `bd3caff`, and the destructive-operation warning
  was confirmed.
- **Verify:** all 23 checks ok.
- **L1 (desktop, Jeremy):** signed in, no banner, the period history shown, and Download backup
  completes with sessions 3.
- **L2 (desktop console, Jeremy):** `read: true 200 1 | re-saved: true 200 | same row: true |
  unchanged: true`. The owner's read, and the insert-or-update every period save sends, pass the
  policies and the trigger and change nothing.
- **L3 (a stranger), run by Claude in the claude.ai chat:** the publishable key alone. Immediately
  BEFORE the lock: `200` with all 3 periods (298, 301, 314). Right AFTER it: `401` and `42501`.
  - Claude Code ran it again (read-only, at 16 Dec 00:40:48 UTC, 13:40 NZDT): `401` and `42501`
    "permission denied for table ap_audit_sessions".
  - The same probe: `ap_products`, `ap_batches`, `ap_master_products` and `ap_mobile_counts` still
    `401`; `ap_clients` still `200` (open until B5.6).
- **Pending: the first NEW period through the lock.** Jeremy's next real **Close period & roll
  over** is the check: the console shows no `WRITE DID NOT LAND` line, and the SQL Editor query in
  step 4 above shows one more row, tagged `c_1775024388916`.

**B5.5 is done:** lock, verify 23/23, stranger `401`, and the owner's read and save through the
policies and the trigger. Until the roll over, saving a NEW period through the lock is tested only in
the harness.

### B5.6 — lock `ap_clients` (written 16 Dec 2026, applied live and verified 18 Dec 2026)
§3, with Jeremy's decisions of 16 Dec 2026, says **SELECT / UPDATE: `can_work(slug)`; INSERT / DELETE:
`is_owner()`; a client member reads nothing; a venue's slug never changes.** The owner reads, saves,
adds and deletes every venue; an auditor reads and saves their own venue only. It is the last B5 step.

**Why last:** every screen loads from it, both apps read it, and B1's two foreign keys point at it.

**Step 1, read-only (16 Dec 2026).** Every request was taken from the real code of desktop r106 and
phone r105 run against a fake server, never copied by hand.
- **Both apps touch the table; the Worker never does.** Every request carries the signed-in login's
  token as the bearer and the publishable key as `apikey` only.
- **Exactly nine request shapes:**
  - desktop, the load and the backup (owner only): `GET ?order=id.asc`;
  - desktop, Add venue (owner only): `POST ?select=slug`, `Prefer: return=representation`, body
    `{ data, slug }`, then the read-back `GET ?slug=eq.<slug>&select=slug`;
  - desktop, every venue save: `PATCH ?slug=eq.<slug>&select=slug`, `Prefer: return=representation`,
    body `{ data }`;
  - desktop, Delete venue (owner only): `DELETE ?slug=eq.<slug>&select=slug`, `Prefer:
    return=representation`;
  - phone, the venue list: `GET ?select=slug,name:data->>name,color:data->>color&order=id.asc`;
  - phone, connect: `GET ?slug=eq.<slug>&select=slug,products:data->products`;
  - phone, Site info: `GET ?slug=eq.<slug>&select=info:data->info`;
  - phone, the product push (add product, pack size, link barcode): `GET ?slug=eq.<slug>&select=data`,
    then the same PATCH as the desktop.
- **37 places in the desktop save a venue** (24 calls of `dbSaveClient`, 13 of `dbSaveProducts`).
  Both functions send the one PATCH above.
- **No app upserts the table, and no write but the INSERT names a slug**, so nothing in either app
  renames a venue.
- **Live (read with the publishable key alone):** 1 row, id 5, `c_1775024388916`. Its `data` has 32
  top-level fields (about 277 KB), `info` (the site access details) among them. Its `updated_at` reads
  8 May 2026: nothing has set it since (backlog in `CLAUDE.md`).
- **Found while reading:** Client info's Save sends nothing (backlog in `CLAUDE.md`).

**Jeremy's decisions, 16 Dec 2026** (recorded in §3):
- a client member gets no access to `ap_clients`; a client's reads come later, through published
  reports (that pre-invite gate item stays);
- an auditor reads and edits the whole venue record, `data.info` included (needed on site);
- the keep-slug trigger;
- the rest of §3 as written: SELECT and UPDATE `can_work(slug)`, INSERT and DELETE `is_owner()`;
  TRUNCATE and the rest revoked; `anon` gets nothing;
- the pre-invite gate (above): "make the backup owner-only" is ticked off (done in r102); "no login
  other than the owner's until B5.6 is live" comes off once B5.6 is live (it came off on 18 Dec 2026).

**Files:** `sql/b5-6-lock-ap-clients.sql`, `b5-6-verify.sql` (25 checks), `b5-6-rollback.sql`.
- **What it does** (one transaction):
  - drops the allow-all policy `public_all`;
  - REVOKEs ALL from `anon`, TRUNCATE and MAINTAIN (Postgres 17+) included;
  - leaves `authenticated` SELECT, INSERT, UPDATE and DELETE (Delete venue). TRUNCATE, REFERENCES,
    TRIGGER and MAINTAIN are revoked;
  - adds FOUR policies, all PERMISSIVE and TO `authenticated`, each calling one of B1's helpers:
    - `ap_clients_venue_read`: FOR SELECT, USING `private.can_work(slug)`;
    - `ap_clients_owner_insert`: FOR INSERT, WITH CHECK `(select private.is_owner())`;
    - `ap_clients_venue_update`: FOR UPDATE, USING and WITH CHECK `private.can_work(slug)`;
    - `ap_clients_owner_delete`: FOR DELETE, USING `(select private.is_owner())`;
  - adds the function `private.ap_clients_keep_slug()` (SECURITY INVOKER, empty `search_path`; no role
    may call it directly) and the trigger `ap_clients_keep_slug` (BEFORE UPDATE, FOR EACH ROW) that
    runs it. Any update that changes `slug` is refused with `42501`, "B5.6: a venue's slug cannot
    change once created", and a hint pointing here.
- **The guard** refuses unless the table is exactly as B1 recorded it: the one allow-all policy;
  `anon` and `authenticated` holding all 8 privileges (7 before Postgres 17), granted by the owner,
  no grant option, no PUBLIC or column grant; no trigger of its own; `slug` of type `text` with
  `UNIQUE (slug)`; `private.can_work` and `private.is_owner` there, SECURITY DEFINER and runnable by
  `authenticated`; at least one owner login; and B5.6 not already run. The person running it must be
  the table's owner.
- **The proof** before COMMIT re-reads the policies, the privileges (inherited ones included), the
  trigger's definition and the function's settings, and rolls the whole file back if any differs.
- **Not touched:** the rows, the columns, the keys, the two foreign keys that point at it, RLS itself
  (stays on), the id counter, the helpers, and the other seven tables.

**What each login gets afterwards** (measured with the real desktop r106 and phone r105, below):
- **the owner:** everything as today, every venue: the load, every save, Add venue, Delete venue,
  the backup; on the phone the venue list, connect, Site info and the product push. A slug rename is
  refused.
- **an auditor of 1 Up:** 1 Up only, on both apps, every save included. Add venue, Delete venue and
  the backup are refused in the app before any request; on the server an INSERT is refused `403` and
  a DELETE deletes nothing.
- **an auditor of another venue:** 1 Up is invisible. It is in neither app's list; connecting to it
  says it is not visible to this login, and so does Site info; a save of it changes no row; the
  phone's product push finds "no record" and sends no write.
- **a client member, or a login with no profile:** no venue at all, on either app.
- **a stranger (the publishable key alone):** `401` on everything; the desktop stays signed out and
  the phone sends nothing.
- **The Table Editor and the SQL Editor** still read, change and delete any row (row security does not
  apply there), **except that a slug rename is refused there too**, by the trigger, the secret key
  included. A deliberate rename, run in the SQL Editor as one query:
  ```sql
  alter table public.ap_clients disable trigger ap_clients_keep_slug;
  update public.ap_clients set slug = '<new slug>' where slug = '<old slug>';
  alter table public.ap_clients enable trigger ap_clients_keep_slug;
  ```
  `b5-6-verify.sql` fails check 11 while the trigger is off. The memberships and the phone counts
  follow the rename (their foreign keys are `ON UPDATE CASCADE`); the venue's periods
  (`ap_audit_sessions.client_slug`, no foreign key) and its invoice PDFs (`Invoices/<slug>/`) do not,
  so a real rename must move those too, and the venue's own `id` inside `data` still names the old
  slug (`clientSlug` is `'c_' + id`).

**What the desktop shows when a venue save is refused:** the console logs `[AuditPro] r98 — WRITE DID
NOT LAND: Venue data for …`, and the red banner reads "⚠ A save did NOT reach the database (Venue data
for …) — your most recent change is not stored. ↺ Retry". The change stays in memory and is lost on
reload. After B5.6 only a login whose access is removed while it is signed in can reach this (any
other refused login never loads the venue), and the banner **stays**: the period save before it is
refused too, so no later save lands to clear it.
- **The B5.5→B5.6 gap is closed:** a client member, or an auditor of another venue, can no longer
  open 1 Up at all (measured before and after).

**The id counter:** Add venue draws a new id from the counter. `b5-6-verify.sql` check 15 watches it;
with the counter closed to `authenticated`, Add venue fails (measured).

**Tests** (a scratchpad harness against PGlite, which is Postgres; **619 checks pass**, and
**70 deliberately broken copies** of the three files are each caught):
- **The real apps.** Desktop r106: the whole inline script booted as the browser boots it, signed in
  as each login. Phone r105: its venue list, connect, Site info and product push, lifted from the file.
  Only `fetch` is replaced, by a translator to PostgREST's rules. The copy of the database has B1,
  r105's SQL and B5.1–B5.5 applied from their real files, plus B1's two Worker functions and the
  `updated_at` column, as live.
- **The census:** the nine shapes above are derived from that code, and the 37 save calls from the
  file's syntax tree.
- Before the lock (a negative control): the verify fails exactly checks 2–6, 11, 12, 27 and 28; a
  client member's desktop loads every venue; an auditor of another venue saves 1 Up; a login with no
  profile reads 1 Up's site info on the phone; the owner can rename a slug; a client member can delete
  a venue; a login with no profile can add one. So the lock and the trigger are each what stops it
  afterwards.
- After the lock, for the owner and a 1 Up auditor: the 14 actions that save a period (each both
  re-saving and saving a new period), every venue and period save among them landing, no red banner,
  1 Up's row holding exactly the venue as the app has it, no other venue's row changed (the auditor's
  two master-catalogue saves in invoice import are refused `403`, as B5.3 decided); `dbSaveClient` and
  `dbSaveProducts` directly; the phone's venue list, connect, Site info and product push (which
  changes only `data.products`). The owner's Add venue: `201`, read back.
- The load per login (the owner 3 venues of the copy's 3, a 1 Up auditor 1, an auditor of another
  venue 1, an auditor of two venues 2, a client member 0, no profile 0), each answered `200`, with no
  partial load and no red banner.
- Refused (an auditor of another venue, a client member, a login with no profile): reading 1 Up
  `200 []`; saving it `200 []` (no row changed); adding a venue `403`; deleting 1 Up deletes nothing;
  TRUNCATE refused; on the phone the list, connect, Site info and the push as above. An auditor removed
  while signed in: the period save `403`, the venue save changes no row, and the red banner stays.
- Add venue and Delete venue: an auditor is refused in the app before any request, and by the server
  (`403` for an INSERT; a DELETE deletes nothing), its own venue included. The owner adds a venue, and
  deletes another through the real `confirmDeleteVenue`: its membership is removed by the foreign key
  (`ON DELETE CASCADE`), its period is left tagged with the deleted slug (§6 note 7), its phone count
  is left untagged (`ON DELETE SET NULL`, despite B5.4's "stays tagged" rule), and the owner's backup
  carries both.
- Slug renames: refused for the owner, a 1 Up auditor and an auditor of two venues through the API,
  through the app's own `DB.patchResult`, in the SQL Editor as superuser and as an ordinary table
  owner, and with the secret key. An update that keeps the slug still works. The deliberate-rename
  steps above work, verify fails only check 11 meanwhile, and the rename carries the memberships and
  counts but leaves the periods behind.
- The stranger: L3 `401`; GET, POST, PATCH and DELETE `401`; TRUNCATE refused; the phone sends nothing.
- The files: the result row; verify all 25 ok; a derived catalog diff (exactly 12 grants removed,
  one policy dropped and four added, one function, one trigger, six comments; nothing else); a second
  run refuses; the rollback restores the exact pre-state (the trigger and function gone) and keeps
  venues saved or added meanwhile; 32 guard refusals (the owner check included), 7 failures of the
  proof (three of them a typo in the file itself, which only the proof can stop) and 16 rollback
  refusals (its owner check included) each change nothing; 53 verify mutations
  each caught by exactly the right checks; the id counter, NOT NULL data, and the Postgres 15 branch.
- L1–L4 below, run as written here: L2 and L3 both before and after the lock, L1 and L4 after it.
- **What the broken copies found** (18 Dec 2026), each fixed before the final run:
  - **one gap in the lock file itself:** the proof's check of the trigger function let a function
    with no `search_path` setting through. With no setting, `proconfig` is NULL, the test came out
    NULL, and `if NULL` does not raise. The file pins `search_path`, so what it creates was always
    right, and the verify (check 12) catches an unpinned one afterwards; but the proof is meant to
    stop it before COMMIT. Fixed with `coalesce(…, false)`, and tested both ways (the file with its
    `search_path` line removed is refused; a copy without the `coalesce` is caught);
  - **three gaps in the tests, none in the SQL:** the grantor guard was only ever reached after the
    privilege guard had already refused, and no test gave the proof a wrong file, so dropping its
    policy or trigger check went unnoticed. The three tests above now reach each one on its own.

**After B5.6, older verify files report `ap_clients` as changed, by design:**
- `sql/b5-5-verify.sql` fails checks 25, 26 and 27 (its "`ap_clients` still open" checks; 24, RLS
  on, still passes);
- `sql/b1-verify.sql` fails exactly the checks it fails now; checks 5, 7 and 31 (the list and counts of
  functions in schema `private`) also name the keep-slug function;
- `sql/r105-verify.sql` and `b5-1-verify.sql` to `b5-4-verify.sql` fail exactly the checks they fail
  now.

**Run order** (Jeremy, SQL Editor, the owner's dashboard):
1. Optional, before the lock: run L2 and L3 once, as a baseline. L2 should print the line below;
   L3 `200 [{"id":5}]`.
2. Paste `sql/b5-6-lock-ap-clients.sql` → Run. Confirm the destructive-operation warning (the one
   dropped policy). Expect one row: "B5.6 ap_clients locked | 1 | ap_clients_owner_delete (DELETE);
   ap_clients_owner_insert (INSERT); ap_clients_venue_read (SELECT); ap_clients_venue_update (UPDATE)
   | ap_clients_keep_slug (BEFORE UPDATE) | on | none | DELETE,INSERT,SELECT,UPDATE | 1". A red
   "B5.6 NOT APPLIED" message means nothing changed: send it to Claude.
3. Paste `sql/b5-6-verify.sql` → Run. Expect "all 25 checks ok".
4. The live checks, which leave nothing behind:
   - **L1 (desktop):** hard refresh. Signed in, no red banner, and 1 Up Sports Bar loads with its
     products and period history. Finalise audit → **Download backup** completes, with clients 1.
   - **L2 (desktop console):** re-saves 1 Up's venue record exactly as the server holds it (row 5,
     read fresh; never the copy in memory, which has the master densities merged in), through the
     policies and the trigger, and reads it back. Expect `read: true 200 1 | re-saved: true 200 | same
     row: true | unchanged: true`.
     ```js
     (async () => { const g = await DB.getResult('ap_clients', '?slug=eq.c_1775024388916&select=*'); const m = g.rows[0]; const p = await DB.patchResult('ap_clients', '?slug=eq.' + encodeURIComponent(m.slug), { data: m.data }); const b = (await DB.getResult('ap_clients', '?slug=eq.' + encodeURIComponent(m.slug) + '&select=*')).rows[0]; console.log('read:', g.ok, g.status, g.rows.length, '| re-saved:', p.ok, p.status, '| same row:', b.id === m.id, '| unchanged:', JSON.stringify(b) === JSON.stringify(m)); })();
     ```
     "unchanged: true" compares the whole row, `updated_at` included, so nothing was rewritten. All
     6,677 numbers in the live row come back from the browser exactly as stored (read 16 Dec 2026).
   - **L3 (a stranger):** expect `401` and "permission denied for table ap_clients". Before the lock it
     answers `200 [{"id":5}]`. Claude can run this one too.
     ```js
     const r = await fetch(SUPABASE_CONFIG.url + '/rest/v1/ap_clients?select=id&limit=1', { headers: { apikey: SUPABASE_CONFIG.key } }); console.log(r.status, await r.text());
     ```
   - **L4 (phone):** connect to 1 Up Sports Bar: the products load and search works, with no banner.
     Open **Site info**: it shows. Both are reads only.
   - **Not to test live:** Delete venue (it cannot be undone, and leaves periods and counts behind);
     Add venue (it creates a row that would then need Delete venue); a slug rename; a phone product
     push or a Client info edit (both change the live record). The harness covers each of them.

**Roll back:** SQL Editor → `sql/b5-6-rollback.sql` → "B5.6 rolled back". It drops the trigger and its
function, drops the four policies, and restores `public_all` and every grant exactly as B1 recorded
them. No app change goes with B5.6, so there is nothing to revert first. Venues saved or added after
the lock stay.

**Applied live and verified, 18 Dec 2026 (about 05:00 NZDT). All run by Claude in the claude.ai chat:**
- **Lock:** "B5.6 ap_clients locked | 1 | ap_clients_owner_delete (DELETE); ap_clients_owner_insert
  (INSERT); ap_clients_venue_read (SELECT); ap_clients_venue_update (UPDATE) | ap_clients_keep_slug
  (BEFORE UPDATE)" (the row as reported). The file was byte-identical to `38e99b7`, and the
  destructive-operation warning was confirmed.
- **Verify:** all 25 checks ok, the whole-schema checks included.
- **L3 (a stranger):** immediately before the lock, `ap_clients` answered `200` with the full row.
  After it, the publishable key alone gets `401` on all eight tables: `ap_clients`,
  `ap_audit_sessions`, `ap_mobile_counts`, `ap_master_products`, `ap_batches`, `ap_products`,
  `ap_profiles` and `ap_memberships`.
  - Claude Code ran the same probe again (read-only, the publishable key alone, at 17 Dec 16:10:34
    UTC, 18 Dec 05:10 NZDT): `401` and `42501` on all eight.
- **The venue's data did not change:** the sha256 of `data` (first 16 hex digits) read
  `2a1bd0bb7ed639ff` before the lock and again after L2.
- **L1 (desktop r106, signed in as the owner, in Claude's browser pane):** no banner; 1 Up loads with
  60 products, 3 periods and 10 deliveries. The owner's reads of all seven backup tables answered
  `200` (clients 1, sessions 3, master 66, batches 1, profiles 1, memberships 0, mobile_counts 2). The
  backup file itself was not downloaded.
- **L2:** "read: true 200 1 | re-saved: true 200 | same row: true | unchanged: true".
- **L4 (phone r105):** the venue list loads; "Connected to 1 Up Sports Bar · 60 products"; Site info
  opens.
- **B5.6 is done, and with it B5:** every table is locked, and the pre-invite gate item "no login
  other than the owner's until B5.6 is live" came off (Jeremy, 18 Dec 2026). Still pending from
  earlier steps: B5.4's L4 (the next real Accept & sync) and B5.5's first new period (the next real
  roll over).

### B6 — close-out (Step 1 done 18 Dec 2026; B6.1 and the Worker change live and verified 19 Dec 2026; the final verify run live 20 Dec 2026, all 41 checks ok)

**Step 1, the read-only survey (17–18 Dec 2026).** Claude Code probed what the publishable key alone
can reach (17 Dec 2026, about 16:25 UTC), and the claude.ai chat read the dashboards and ran a
read-only survey query in the SQL Editor (18 Dec 2026). What it found:
- **Public sign-ups were ON** (`/auth/v1/settings`: `disable_signup: false`), although the docs said
  they were off. It was not a hole: a self-made login gets no `ap_profiles` row, so under B5 it
  reaches nothing, and the Worker refuses it as not staff. Email confirmation was required, email was
  the only provider, and anonymous and SAML sign-in were off.
- **Logins:** 1 (the owner), 0 unconfirmed, 0 without a profile, 0 with an MFA factor.
- **Storage:** the `Invoices` bucket is private, and `storage.objects` has only four policies, all
  for `service_role`, so no browser login can list, read, write or delete a file there: only the
  Worker can (with the secret key), and the app opens PDFs through the signed links it returns. A
  stranger's probes: the bucket list is empty, `Invoices` answers "Bucket not found", the public URL
  is refused. 8 objects, all under `c_1775024388916/`, `B4-LIVE-CHECK.pdf` among them (deleted 19 Dec 2026). Nothing
  at the never-reuse path `c_1775024388916/94681023.pdf` (CLAUDE.md, Security item 2).
- **Default privileges:** Supabase's defaults give `anon` and `authenticated` ALL rights on every NEW
  table, sequence and function in `public`, for objects made by `postgres` and by `supabase_admin`.
  B5 locked the tables that exist; the next one would be born open. This is B6.1 (below).
- **The rest of the database:** RLS on all 8 tables; no table in the Realtime publication;
  extensions `pg_stat_statements`, `pgcrypto`, `plpgsql`, `supabase_vault`, `uuid-ossp`; no login
  role beyond Supabase's own; the 4 SECURITY DEFINER functions are B1's helpers, each with
  `search_path=""`. The REST API's root needs the secret key; schema `private` is not exposed; the two
  Worker RPCs refuse the publishable key alone; GraphQL is not enabled.
- **Old keys:** both legacy JWT keys from git history answer `401` "Legacy API keys are disabled":
  disabled, not deleted.
- **Security Advisor:** 1 WARN, leaked-password protection off; 1 INFO, `ap_products` has RLS and no
  policy (B5.1, by design). **Performance Advisor:** 2 INFO, unused indexes on the foreign keys of
  `ap_memberships` and `ap_mobile_counts`: kept (a foreign key without an index makes a venue
  delete scan the whole table).
- **A second Cloudflare Worker, `audit-proxy`,** was still deployed: an old relay from April, with
  no login check and CORS `*`, that nothing in the repo or its history ever called. It had no
  bindings and no secrets, so its Anthropic key was undefined and it could not spend.
- **The Worker `auditpro-proxi`:** with no login every route answers `401 auth_required` (B4). It
  had no model allowlist and no cap on a request's size or text, and no rate limit: the Worker change
  below.

**Done in B6 so far:**
- **Public sign-ups turned OFF** (18 Dec 2026, by the claude.ai chat: Authentication → "Allow new
  users to sign up" off). `/auth/v1/settings` now answers `disable_signup: true`; email confirmation is
  still on. New logins are made by the owner in the dashboard.
- **`audit-proxy` deleted** (18 Dec 2026, about 06:28 NZDT, by the claude.ai chat through the
  Cloudflare API: `200`, success). The account now holds only `auditpro-proxi`, whose bindings are
  intact.
- **Anthropic monthly spend limit set** (Jeremy, 18 Dec 2026): the backstop for AI spend, since the
  Worker has no rate limit.
- **Leaked-password protection is Pro only** (Supabase's docs: "Leaked password protection is
  available on the Pro Plan and above."). Jeremy accepted the Advisor's warning on Free
  (19 Dec 2026).
- **Minimum password length 12** (decided by Jeremy, 19 Dec 2026; set 19 Dec 2026, about 09:26 NZDT,
  by the claude.ai chat with Jeremy's approval: Authentication → the Email provider → Minimum
  password length 6 → 12, "Successfully updated settings", re-read as 12). It applies to passwords
  set or changed from then on; existing passwords are unaffected. `/auth/v1/settings` afterwards:
  `disable_signup` true, email on, `mailer_autoconfirm` false.
- **`B4-LIVE-CHECK.pdf` deleted** (19 Dec 2026, about 09:26 NZDT, by the claude.ai chat with Jeremy's
  approval, in the dashboard: "Successfully deleted 1 file"). Left in `c_1775024388916/`:
  `94774304.pdf`, `94783679.pdf`, `94784557.pdf`, `94784558.pdf`, `94796190.pdf`, `94807583.pdf`
  and the `INV` folder. The never-reuse path `c_1775024388916/94681023.pdf` is still empty.

**Decided by Jeremy, 19 Dec 2026: keep `ap_products` locked** (B5.1) rather than drop it. Dropping
cannot be undone and gains nothing; locked, no key or login reaches it, and its 10 stale rows stay
readable in the Table Editor.

#### B6.1 — new tables, counters and functions start locked (written, applied live and verified 19 Dec 2026)

Files: `sql/b6-1-default-privileges.sql`, `sql/b6-1-verify.sql` (14 checks), `sql/b6-1-rollback.sql`.

**What it changes:** only the default privileges of `postgres`, the role the SQL Editor (and the
Table Editor) runs as. A default privilege applies to objects created afterwards, so **no existing
table, counter, function, policy, trigger or grant changes**.
- New tables in `public`: nothing for `anon` or `authenticated` (they got ALL, MAINTAIN included).
- New sequences (id counters) in `public`: nothing for either (they got SELECT, UPDATE, USAGE).
- New functions in `public`: nothing for either (they got EXECUTE).
- New functions `postgres` makes in ANY schema: no EXECUTE for PUBLIC. Postgres lets every role run a
  new function, and that can be switched off only for all schemas at once. B1, B5.5 and B5.6 already
  revoked it by hand from each function they made.
- `service_role` keeps its defaults, and so does `postgres` itself.

**What it leaves:** `supabase_admin`'s defaults, which the SQL Editor may not change (`postgres` is
not a member of `supabase_admin`). They apply only to objects that role makes, which is Supabase's
own platform work; the result row lists the owner of every table in `public`, and the verify checks
they are all `postgres`.

**What it means from then on (the rule for a new table):** it is reachable by no browser until a
step grants it. Grant `authenticated` what the apps need, enable RLS and add policies (the B5
pattern), and grant EXECUTE to `authenticated` on any function an app or the Worker must call. Until
then the API answers "permission denied". Install extensions into schema `extensions` (Supabase's
default), never `public`.

**The guard** refuses, changing nothing and printing what it found, unless `postgres`'s defaults are
exactly what the survey found (and what the rollback restores): `anon` and `authenticated` each hold
ALL on new tables (8 privileges on Postgres 17+, 7 before), SELECT, UPDATE, USAGE on new sequences
and EXECUTE on new functions, granted by `postgres`, without grant option; and `postgres` has no
default of its own for all schemas. It also refuses an editor that is not `postgres`, and a second run.

**The proof, before commit:** every default entry of every role compared with the list before the
change: exactly `anon`'s and `authenticated`'s 24 entries gone, exactly one entry added
(`postgres:EXECUTE`, all schemas), nothing else moved. Then it makes a test table (with its counter)
and a test function in `public` and one in `private`, checks that neither `anon` nor
`authenticated` may use any of them and that `service_role` still may use those in `public`, and
undoes all three before going on.

**Tests** (local Postgres 17, the live state as of 18 Dec 2026 built from the real B1, r105 and
B5.1–B5.6 files, plus Supabase's default privileges for `postgres` and `supabase_admin`): 114/114 checks
passed, and 24 of 24 deliberately broken copies were caught, each by the check that matches it (three
needed sharper tests first: an extra grant to another role, and verify checks fed one change at a time):
- before: a new table, counter and function are open to both roles (the survey's finding,
  reproduced), and the verify fails exactly checks 1–7;
- after: a new table, counter and function in `public`, a function in `private` and one in a new
  schema: nothing for `anon` or `authenticated` (through the API: `42501` for the publishable key and
  for the owner's login); `service_role` keeps all of it in `public`;
- no existing object changed (every relation, column, function, schema, policy and trigger compared),
  the owner, an auditor and the publishable key reach what they did (spot-checked), and `b5-6-verify.sql`
  gives the same rows before and after;
- the guard refuses 11 other starting states and changes nothing (and the proof stops a 12th:
  `service_role` missing from the defaults); the proof refuses 9 broken files;
  the rollback restores every default entry exactly, refuses a second run and any state B6.1 did not
  leave, and its proof refuses 3 broken files; the pre-17 branch (7 privileges) applies and rolls back
  exactly;
- after B6.1, each of 13 single changes fails exactly its own verify check, and no other.

**To run it (Jeremy):**
1. SQL Editor → New query → paste the WHOLE `sql/b6-1-default-privileges.sql` → Run.
   - Supabase may first show a dialog saying the query "creates a table without enabling RLS"
     (`b6_1_before`). That is the file's own temporary table, dropped at commit: choose **Run without
     RLS**, so the file runs unmodified (seen live 19 Dec 2026).
   - Expect one row:
   `B6.1 new objects start locked`, new tables and new sequences in public "anon none,
   authenticated none", new functions "anon none, authenticated none, PUBLIC none (all schemas)",
   service_role "unchanged", tables by owner "postgres 8", and supabase_admin's defaults listed.
   A red "B6.1 NOT APPLIED" means nothing changed: send the message to Claude.
2. Paste `sql/b6-1-verify.sql` → Run. Expect "all 14 checks ok".
3. No app check is needed: nothing that exists changes. A desktop hard refresh should show nothing
   new, and the publishable key alone still gets `401` on all eight tables (Claude can probe it).

**Rollback:** `sql/b6-1-rollback.sql` (one transaction; expect "B6.1 rolled back"). Objects made while
B6.1 was on keep the locked privileges they were born with. The rollback makes the same temporary
table, so the same dialog may appear: choose **Run without RLS**.

**Applied live and verified, 19 Dec 2026** (about 09:15 NZDT; run by Claude in the claude.ai chat):
- The file was byte-identical to `e00b0a7`. Supabase's new pre-run dialog ("creates a table without
  enabling RLS … `b6_1_before`") appeared; "Run without RLS" ran the file unmodified.
- The result row: "B6.1 new objects start locked | anon none, authenticated none | anon none,
  authenticated none | anon none, authenticated none, PUBLIC none (all schemas)" (new tables, new
  sequences, new functions).
- `b6-1-verify.sql`: all 14 checks ok. Checks 9, 10 and 14 also cover the columns the report did
  not quote: `service_role`'s defaults, `supabase_admin`'s, and every table owned by `postgres` with
  RLS on.
- The publishable key alone: `401` on all eight tables (re-probed by the chat).
- No older verify file reads default privileges, so none of them changes its answer.
- **B6.1 is done.** No existing object changed, so no app check was needed. From now on a new
  table, counter or function starts locked: the rule above.

**The Worker change:** §7 "B6".

#### The final verify and the security summary (written 20 Dec 2026; the final verify run live the same day, all 41 checks ok)

- **`sql/b6-final-verify.sql`:** one read-only SELECT, 41 checks and a SUMMARY row, over the whole end
  state. It replaces no step's own verify file.
  - the eight tables as B1 and B5.1–B5.6 left them: RLS, each policy in words, what `anon` and
    `authenticated` hold, the two triggers, no view or function that reads round the policies, at
    least one owner;
  - B1's six functions and who may run them, and the two trigger functions;
  - B6.1's default privileges;
  - Storage: the `Invoices` bucket private, no public bucket, RLS on, exactly the four `service_role`
    policies on `storage.objects`, and no Storage policy for `anon`, `authenticated` or `public`;
  - the Realtime publication empty, the extensions, and no extra login role.
- **Every expected value is copied** from the verify file or survey that last confirmed it live; each
  check names its source. **Five had not been read live by name or value before the first run, which
  confirmed them all (20 Dec 2026):**
  - check 42, RLS on `storage.buckets` and `storage.objects`: Supabase's own setting, never read by a
    survey;
  - check 44 beyond `storage.objects`: no survey had reported the policies of `storage.buckets` or the
    other Storage tables;
  - check 43, the policy names recorded on 24 Nov 2026 (`sql/baseline-2026-11-24.json`): the B6
    survey had counted four `service_role` policies but did not print their names again;
  - checks 51 and 52, compared with the survey's lists. A platform change by Supabase (a new extension
    or login role) would show there: it needs a look, not a rollback.
- **What it cannot see:** Auth's settings, the Worker, which schemas the API exposes, two-factor
  sign-in. `docs/security-summary.md` covers those.
- **Tests** (local Postgres 17; the live state built from the real B1, r105, B5.1–B5.6 and B6.1 files,
  plus Storage as the 24 Nov baseline recorded it, an empty `supabase_realtime` publication and the
  survey's extension list): 72/72.
  - On the end state all 41 checks are ok, and `b6-1-verify.sql` and `b5-6-verify.sql` agree.
  - Before B6.1, exactly checks 30–36 fail.
  - 54 single changes each fail exactly the checks that describe them, and every one of the 41 checks
    fails in at least one.
  - It changes nothing, and it is one SELECT.
  - PGlite has only `plpgsql`, so the extension check read a stand-in table: the one change made to
    the file under test.
- **P1 (28 Dec 2026) added checks 17, 18, 27 and 28**, so the file now has 45. **Run live
  28 Dec 2026, after P1: all 45 checks ok** (§4 "P1").
- **To run it:** SQL Editor → New query → paste the whole file → Run. Expect "all 45 checks ok". Any
  false: send the whole result to Claude, and roll nothing back.
- **Run live, 20 Dec 2026** (about 11:00 NZDT; run by Claude in the claude.ai chat):
  - The file was byte-identical to `4f8be47` (sha256 `4853f6de…0a63`, 35,603 bytes). It ran read-only
    in the SQL Editor, wrapped to show only the SUMMARY row and any failing row
    (`where n = 99 or not ok`). No dialog appeared.
  - SUMMARY "all 41 checks ok", and no failing row.
  - So the five values not read live before are confirmed: RLS is on for both Storage tables, the four
    `storage.objects` policies carry the names recorded on 24 Nov, no Storage policy applies to `anon`,
    `authenticated` or `public`, and the extensions and login roles are the survey's.
  - The publishable key alone: `401` on all eight tables (re-probed by the chat). Claude Code probed
    again at 19 Dec 22:42 UTC (20 Dec 11:42 NZDT): `401` / `42501` on all eight.
  - After the run only the file's comments changed: the "not yet seen live" markers now say "confirmed
    live 20 Dec 2026". Every line of the query is byte-identical to the run's, and the harness still
    passes 72/72.
- **`docs/security-summary.md`:** the owner's short version: who can do what, how it is protected,
  what was tested live and when, the accepted risks, what is still to do, the pre-invite gate and how
  an invite works, how to undo each piece, backup and restore.

**B6 is done (20 Dec 2026), apart from these.** None of them is a change to the database or the Worker.
- **Waiting on real use:**
  - the Worker's W4: the next real invoice read by the AI (§7 "B6");
  - the first real Reports AI commentary through the B6 Worker (§7 "B6");
  - B5.4's L4: the phone's next real Accept & sync;
  - B5.5's first new period: the next real Close period & roll over.

**The owner's own account jobs are all done (28 Dec 2026):** a second sign-in step on GitHub, Supabase,
Cloudflare and Anthropic, and the GitHub clean-up. The details follow.

**Account jobs done, 20 Dec 2026:**
- Two-factor sign-in turned on for GitHub and Supabase (by Jeremy).
- The old GitHub token, checked by Claude in the claude.ai chat: no classic and no fine-grained personal
  access tokens exist on `JeremyAIBUID`, so it is revoked (CLAUDE.md, Security item 3). Also seen: one
  SSH key, "Sculp laptop" (in use, keep), and four authorized OAuth apps: Cloudflare, the only one used
  (within the last 2 weeks; keep), and Git Credential Manager, GitHub Desktop and Supabase, all three
  never used. Those three were revoked the next day (below).

**Account job done, 21 Dec 2026** (about 05:30 NZDT, by Claude in the claude.ai chat, with Jeremy's
approval):
- Revoked the three never-used authorized OAuth apps on `JeremyAIBUID`: Git Credential Manager, GitHub
  Desktop and Supabase. Each was confirmed "…has been revoked from your account".
- Only Cloudflare remains ("You have granted 1 application access").
- Revoking Supabase removed only GitHub sign-in to Supabase; the Supabase account and project are
  unaffected. The SSH key "Sculp laptop" is unchanged.

**Account jobs finished, 28 Dec 2026** (by Jeremy):
- **Cloudflare:** two-factor sign-in is on.
- **Anthropic:** the Console has no password or 2FA setting of its own (sign-in is via Google or an
  email link). So Jeremy turned on Claude two-step verification (claude.ai → Settings → Account; it
  also applies to Console sign-in) and secured the account he signs in with.
- With GitHub and Supabase (20 Dec), all four accounts are done, and this item is closed.

### r104 live, and what its checks showed (9 Dec 2026)
r104 went live on 30 Nov 2026 at 03:26:59 UTC (16:27 NZDT), when the GitHub Pages deployment of
`31812e3` succeeded. On 9 Dec both pages served the r104 stamps. Jeremy ran the checks on 9 Dec 2026:

| # | Check | Result |
|---|---|---|
| 1 | Phone: sign in | pass |
| 2 | Phone: the venue list loads | pass |
| 3 | Phone: product search | pass |
| 4 | Phone: counting with no signal | pass |
| 5 | Phone: Accept & sync | pass |
| 6 | Desktop: import that count by code | pass |
| 7 | Phone: still signed in after closing and reopening the app | pass |
| 8 | Phone: signed out, sync is refused | pass |
| 9 | Desktop: the delete-venue box shows "1 Up Sports Bar" in its real case | pass |

**Confirmed on the server** (read-only GET, 9 Dec 2026): `ap_mobile_counts` row 25, code `AP-3128`,
1 line, `client_slug` `c_1775024388916`, and the CSV's `ClientId` line the same. Row 24 (`AP-5723`,
24 July) was unchanged, and there is no other row.
- **Its synced time is 2026-12-08 21:16:22 UTC (9 Dec 10:16 NZDT).** Corrected 16 Dec 2026: this
  record first said 21:12:34 UTC, the time read on 9 Dec. Every read since 10 Dec shows 21:16:22.93:
  the r104 phone re-synced the same 1-line count about four minutes after the first sync, before
  r105, and a re-sync rewrites `created_at`.
- The desktop imported it 8 s after the first sync (`importedCounts`: 21:12:42 UTC). A first read earlier on
9 Dec found no new row at all; the sync was re-run, and the server then showed it. A sync check
counts only when the server shows the row.

**Found by the check: a re-sync under an old code overwrites that code's earlier count.** Fixed by
r105 ("r105 — count identity", below): live 10 Dec 2026, live checks passed 11 Dec.
- The phone keeps its session code per venue until **Reset for next audit**, and this phone had kept
  `AP-3128` since 21 August. r104's INSERT hit the duplicate code. Its PATCH (code + this venue's
  slug, meant for a re-sync of the SAME count) then rewrote the 21 August row with the 1-line test.
- **The 78-line August CSV is gone from the server.** No backup holds it, because backups exclude
  `ap_mobile_counts`. What it fed survives: it was imported on 21 Aug (21:03:25 UTC), and it is the
  closing count of period seq 1 ("September 2026", `rolledover`, 50 products).
- The desktop's re-import then replaced the `importedCounts` record for `AP-3128` (21 Aug, 78 lines →
  9 Dec, 1 line). The old record is in the 19 Nov backup.
- §3's per-venue policy allows this PATCH (it is the venue's own row), so B5.4 does not stop it.

### r105 — count identity (SQL applied and app live 10 Dec 2026; live checks passed 11 Dec)
The fix for the overwrite above. Not a B step. Full write-up: `docs/build-history.md`, "EVERY COUNT
GETS ITS OWN IDENTITY (r105)".
- **SQL** (`sql/r105-count-id.sql`, `r105-verify.sql`, `r105-rollback.sql`): `ap_mobile_counts.count_id`
  is `uuid NOT NULL DEFAULT gen_random_uuid() UNIQUE`. Each existing row gets its own id.
  `UNIQUE (code)` stays. Nothing else on the table changes: not RLS, the policy, the grants or
  `client_slug`.
- **Phone:** every count gets a `count_id` when it starts, kept beside its code until Reset. A sync
  updates ONLY the row with that `count_id` at this venue. A code held by any other count (older, or
  another phone's) is never touched: the count goes under a fresh code, which the phone shows. Reset
  gives a new code AND a new id. A count saved by r104 has no id, so it gets a new one; its first
  sync therefore leaves the old code's row alone.
- **Desktop:** every import is kept (`importedCounts` is appended, never replaced). A count imported
  before, by code or by `count_id`, is imported again only after a question that names when and how
  many lines. The untagged fallback is gone (step 2 above). Backups carry `ap_mobile_counts`
  (schema 3).
- **The order:** the SQL first, then push r105. The r104 apps work the same before and after the
  SQL, because the DEFAULT gives an r104 INSERT an id. An r105 phone on a server without the column
  refuses to sync and names the SQL, writing nothing.
- **Live, in that order:**
  - Jeremy ran the SQL and `r105-verify.sql` (14/14) on 10 Dec 2026. A read-only check confirmed
    both rows had their own `count_id` and were otherwise unchanged.
  - Then the push (`4f5b924`), the same day. Pages served r105 within a minute, byte-identical to
    the commit.
- **Jeremy's live checks passed (reported 11 Dec 2026):**
  - a sync made a new row, and a re-sync updated it in place;
  - Reset gave a new code and a new row;
  - a manual sync to `AP-3128` was refused.
- **The server, read 11 Dec 2026 (read-only):**
  - `AP-5723` and `AP-3128` have the same `created_at` and CSV as before the push.
  - Every row has its own `count_id`, and none is untagged.
  - Jeremy deleted the test rows; `AP-4019` (1 line) was still there at that read. It was the
    phone re-syncing after the first delete: r105 INSERTs first, so a count whose row is gone comes
    back as a new row until the phone is Reset. Jeremy deleted it again and Reset the phone (its
    code is now `AP-1375`, not synced yet).
- **Read again 14 Dec 2026 (read-only):** `AP-4019` is gone. Two rows remain, `AP-5723` and
  `AP-3128`, with the same `created_at` and line counts as before; each has its own `count_id`,
  and none is untagged.
- **Not yet seen live: the desktop's re-import question.** At 06:42 UTC on 10 Dec, about 1½ hours
  after the push, AP-3128 was imported by a desktop page still running r104 (its entry has no
  `syncedAt`, which r105 always writes). That replaced the code's earlier entry, as r104 does. **An
  open desktop tab keeps its old build until it is reloaded.**

The first sync attempt stopped on a message about a Kirin product. The only message in the sync path
that names a product is r90's "shadowed product" confirm in `acceptAndSync`: a phone-made product
under a name the venue catalogue now uses. It is a confirm, not a refusal (Cancel stops, OK syncs),
and it is not an r104 change. **r105** asks it only when the count contains a clashing product, and
spells out what OK and Cancel do. It also ends a false alarm: a product the phone had made AND saved
to the catalogue was reported as clashing with itself on the next load. Now only a different vessel
(volume, empty or full weight) counts as a clash. The live Kirin rows cannot show whether that false
alarm is what fired on 9 Dec.

### What live showed on 30 Nov 2026 (read-only probes)
- **"B3A Test" is deleted, and left nothing behind.** Only 1 Up Sports Bar remains in `ap_clients`.
  No `ap_audit_sessions` row or tagged count names a missing venue.
- **`ap_mobile_counts` holds only its two B1-tagged rows, from 24 July and 21 August.** No count
  synced on 30 Nov reached the server, although r102 live check 6 ("an r101 phone count syncs and
  imports by code") passed. r101 writes `created_at` = now on every sync, so a fresh sync would show
  a 30 Nov row. The import most likely picked up an older code. The r104 phone live checks prove a
  new, tagged row instead of assuming one.

B3a was approved on 25 Nov 2026, but the push did not happen then. The live site stayed on r101
until it was pushed on 30 Nov 2026 (`b54fe1c..67974f3`). GitHub Pages served `2026-06-10-r102` about
a minute later. The same day Jeremy ran the live checks, in order:

| # | Check | Result |
|---|---|---|
| 1 | Sign in | pass |
| 2 | Reload: still signed in | pass |
| 3 | Supabase requests carry `authorization: Bearer eyJ…` | pass |
| 4 | A Par edit saves and survives a reload | pass |
| 5 | The Worker log for an AI call shows `[auth] mode=report route=anthropic auth=ok sub=<Jeremy's user id>` | pass |
| 6 | An r101 phone count syncs and imports by code | pass |
| 7 | Sign out shows the sign-in card and the red banner | pass |
| 8 | Add venue "B3A Test": created, and survives a reload | pass |

Check 8 also found that the desktop had no delete control anyone could see: a bare "×" at 40%
opacity on the Overview card. r103 replaces it (owner only, the venue's name typed to confirm). It
also records what a venue delete leaves behind (§6 note 7).

B3 was split in two on 25 Nov 2026: the desktop first (B3a), the phone after (B3b). Until B3b, the
r101 phone keeps sending the publishable key as its bearer, which the allow-all policies still
accept. That is why **no B5 step can start before B3b is live on every phone** (§6 notes 2 and 4).

B2 was deployed live on 25 Nov 2026 by Jeremy, by pasting `worker/auditpro-proxi.js` as
committed in `271c1d6` into the Cloudflare editor. How that was checked is in §7, "Deployed,
25 Nov 2026".

B1 was applied live on 24 Nov 2026 by Jeremy, in the Supabase SQL Editor, as committed in
`a73dc67`.

- `b1-foundation.sql` returned "B1 foundation applied": `owner_logins` 1, `counts_tagged_1up` 2,
  `counts_untagged` 0.
- `b1-verify.sql` returned **all 30 checks ok**.
- Afterwards, r101 still worked: desktop load, phone sync and import-by-code.
- The superseded `e1b4b70` draft was **never run** live.

To re-check the live state at any time, run `b1-verify.sql`. It is read-only. A count synced by an
r101 phone after B1 arrives without a venue tag, by design, and does not fail any check.

**A separate gate comes before inviting anyone else:**

- ~~strip the commercial fields from the master catalogue~~: **done 28 Dec 2026** ("P1", just below: the
  SQL applied and verified, r107 pushed the same day);
- ~~a visible message when a master save, or any save, is refused~~: **pushed and live 29 Dec 2026** ("P2",
  below; live checks 1 and 2 passed, 3 and 4 pending). Since B5.3,
  master writes are owner-only (§6 note 3, decided 15 Dec 2026), so an auditor's density or product
  edit stays in the venue's own products and never reaches master;
- ~~the overwrite job, with `updated_at`, the tare copied between venues, and new products added to other
  venues~~: **live 30 Dec 2026** ("P3", below: the SQL applied and verified, r109 pushed the same day; its
  live checks 1, 2, 4 and 5 passed, 3 is pending);
- an escaping/injection pass;
- ~~make the backup owner-only~~: **done in r102** (B3a). `runBackupExport` asks `authCheckOwner()`
  before it reads a single table, and refuses anyone but the owner (ticked off 16 Dec 2026);
- decide how clients get published reports.

### P3 — two devices no longer overwrite each other (live 30 Dec 2026)

**Live:** the SQL was applied and verified 30 Dec 2026 (about 04:15 NZDT, by the claude.ai chat), and r109 was
pushed the same day, after it.
- Backup: Jeremy's of 28 Dec 2026, 17:02; no audit data had been entered since.
- `sql/p3-updated-at.sql`, byte-identical to `6ccb45d`, run once: "P3 every save stamps its row", the triggers
  `ap_audit_sessions_touch`, `ap_batches_touch`, `ap_clients_touch` and `ap_master_products_touch`, "unchanged".
- `sql/p3-verify.sql`: all 7 checks ok. `sql/b6-final-verify.sql`: all 47 checks ok.
- The publishable key alone: `401` on all eight tables (the claude.ai chat, and Claude Code again before the push).
- Jeremy closed every app tab and the phone app before the push, so none should stay on r108 / r106.
- **Live checks 1, 2, 4 and 5 below passed 30 Dec 2026** (about 08:00–08:15 NZDT, by the claude.ai chat, in real
  browsers). **3 is pending, Jeremy's.**
  - 1: both desktop tabs on r109. 2: two products' par levels from two tabs, both there after a fresh load, then
    restored. The "Combined with changes…" message was not captured.
  - 4: the shared list filled size 1000, serve 30, tare 715 and density 0.94 for Appleton. Cancelled.
  - 5: a pack size from the phone and a par from an already open desktop tab, both there after a fresh load, then
    restored. The phone's `savePackSize` was called directly, so its typed prompt was not exercised.
  - The save that matches no row logs as a red console error, though it is the normal combining path.
  - Side effect of 2, found afterwards by replaying it on the local database: saving SCAPEGRACE CLASSIC DRY GIN
    from the product form also turns its stored density 0.94 into 0.9467, there and on the shared list
    (`densityMap` in `editProduct`). Not yet read back live.

Do NOT run the SQL again; re-check with the read-only `p3-verify.sql`.

Pre-invite job 3, committed as `6ccb45d`: desktop
r109, phone r109 and `sql/p3-updated-at.sql`. The rules for the code are in `CLAUDE.md` "Two devices".

**Decided by Jeremy, 29 Dec 2026:**
1. Check before saving, then combine.
2. The same field of the same thing changed by two people: neither wins silently. The first save stays; the
   second person sees both values and picks. Delete against edit of a product: the product is kept, and a
   message says what changed it. (He asked for who/what. **The message cannot name the person**: no save
   records who made it. It says what changed, and "on another device". Naming needs a new column.)
3. A period finalised, closed or rolled over on another device: the second change is refused, "Not saved: this
   period was closed on another device.", and the screen is updated. Late changes go through Reopen.
4. Add product fills size, serve, tare and density from the shared list when the name matches. Every field stays
   editable, except density for anyone but the owner.
5. An owner-only box, unticked, "Also use this tare and full weight in my other venues". Nothing else is copied
   to other venues, and a new product is not added to them. Claude's choice: a same-named product of another size
   is skipped, and the message names the venue, because the tare of another bottle size would be wrong.

**How it works:** `updated_at` had never changed since May, so nothing could tell that a row had moved on. P3's
trigger stamps it on every save. r109 sends "only if `updated_at` is still the one I loaded". A save that matches
nothing answers like a refused one, so the row is read again: same stamp = not allowed, new stamp = combine.

**Tested 29 Dec 2026** on the local database with the real SQL, whole desktops and phones sharing it:
- two devices: 327 checks: every case of the survey, in both orders, as owner, auditor, auditor of two venues, client
  member and a login with no role; both choices; lost answers; two roll overs at the same moment; plus random
  runs of three desktops and a phone (3 further seeds, 84 checks). r108 / r106 fail the same tests;
- the r108 failure suite again: desktop 3,376, phone 337; the SQL 61;
- 105 broken copies, all caught (51 for r108's rules less one that r109 made meaningless, and 55 new);
- Variance and Reports against r108: the functions behind the numbers are byte-identical, and 126,726 values over
  3 periods in 5 states had 0 differences.

These tests did not include a real browser: the live checks below are the first.

| File (as committed) | sha256 |
|---|---|
| `index.html` | `ddcafb385047c38d3648a3fa27d2e2541c23b772dec24bcebc50b30d6425bc74` |
| `mobile.html` = `mobile2.html` | `3d3490eaa8eca0ca7563edc78581408b7871a630f9aec7c1b2150be7df4aa9fa` |
| `sql/p3-updated-at.sql` | `0aa14bde0f405b0a8d1ba60ac1829ce984ec9f63ded8bec0eb622597507ceefd` |
| `sql/p3-verify.sql` | `fbdad4699c7c88654608285c8ce5c30b47e58af070af8131ff9f8197b1acc32a` |
| `sql/p3-rollback.sql` | `5828483d77e9153f315fec33cbcb2d51b18a7b548514beeebdeb2f77067b99c0` |
| `sql/b6-final-verify.sql` | `d2b471a9801b04abd3f63f90ac8b3030c2be6fd1b2f42f83b976f9e7729faef8` |

**Run order (followed 30 Dec 2026):**
1. Desktop → Finalise audit → Download backup.
2. SQL Editor: `sql/p3-updated-at.sql`. Success is one row, "P3 every save stamps its row".
3. `sql/p3-verify.sql`: all 7 ok. Then `sql/b6-final-verify.sql`: all 47 ok.
4. Push r109. The SQL goes first: without it r109 cannot see another device's save.
5. Reload every open desktop tab and phone. One still on r108 / r106 can still overwrite.

**Live checks:**
1. The desktop console shows `2026-06-10-r109`, the phone r109; 1 Up's variance is unchanged.
2. Two desktop tabs, both loaded: change one product's par in the first and another product's in the second. The
   second says "Combined with changes made on another device", and after a reload both are there.
3. The same two tabs, the same product's par, two values: the second tab shows both and asks.
4. Add product, type a name from the shared list, leave the box: size, serve, tare and density fill in. Cancel.
5. The phone: change a pack size while a desktop tab is open, then save something else on that tab. Both stay.

**Known limits:** a refused period change reads the venue back, so another unsaved edit of that venue in the same
moment can go with it. A product renamed on one device and edited on another ends up twice (nothing is lost).

**Undo:** revert the build commit and push, reload every device, then `sql/p3-rollback.sql`. In that order.

### P2 — a save that did not land is always visible (live 29 Dec 2026)

**Live:** pushed and live 29 Dec 2026 (08:27 NZDT, the three served files byte-identical to `4b23e91`). Live checks 1 and 2 below passed the same day; 3 and 4 are Jeremy's, pending.

Pre-invite job 2. Desktop r108 and phone r106; **no SQL and no Worker change**. The rules for the code are in
`CLAUDE.md` "Saving".

**Decided by Jeremy, 29 Dec 2026:**
- **Density: master wins.** For anyone but the owner the density box is read-only, with the note "Set on the
  shared product list — ask the owner to change it". The owner's edit goes to master as before. Tare is not
  locked: it may differ by venue. (Measured: density is the only field a load takes from master.)
- "✓" only when every save in the action landed; refused → a lasting message and the stored values back on
  screen; no connection or a server error → the change is kept, with Retry and "Discard and reload".
- Client info's Save really saves. Cocktail batches: owner-only buttons, Edit then Cancel keeps the batch, no
  save after a failed load, Delete works. Sales edits, Zero all sales and the sales import save to the open
  period, and are refused when it is closed.
- An auditor's roll over ends with "Period closed. Ask the owner to download a backup."
- A login with no venue is told so, on both apps. The phone's Save batch is removed.
- **The overwrite problem (phone push, two desktops) and `updated_at` are the next job, before the first
  invite.**

**Also found and fixed on the way:** editing a quantity in the sales table changed the wrong line when the
table was filtered or a product had variants; POS waste rows were added to the venue before the import was
confirmed; a sales import could land in a closed period; an invoice went back to the review bay even when its
removal was refused (a second import would then count it twice).

**Tested 29 Dec 2026** on the local database with the real SQL and the whole apps, as owner, auditor, client
member and a login with no role: desktop 3,426 checks (42 save actions, each with a 403, 0 rows, a server
error and no connection, on every table it writes and on all of them), phone 337; 51 broken copies, all
caught. Variance and reports against r107: the functions behind the numbers are byte-identical, and 126,726
values over 3 periods in 5 states had 0 differences. Not seen in a real browser, and no auditor or client
login exists live.

| File (as committed) | sha256 |
|---|---|
| `index.html` | `2812d629623efc4429906c10fe7090692d05da32ce3ef28b7a04c71e57e5906c` |
| `mobile.html` = `mobile2.html` | `2961b1f34ffcffd969e12d801bc44bb0edf43e4e2edd45bfb47231528df552ff` |

**Live checks** (1 and 2 by Claude in the claude.ai chat, about 08:45 NZDT on 29 Dec 2026: r108 served, signed
in, `saveAndReport` loaded, the variance comparison not mentioned; a note typed in Client info survived a hard
reload, and clearing it did too. 3 and 4 are Jeremy's, pending):
1. Desktop console shows `2026-06-10-r108`; 1 Up's variance is unchanged.
2. Client info: edit a note, Save, reload: it is still there.
3. Turn the network off, save a product: "Not saved yet…" stays on screen. Network on, Retry: "✓", and it is
   there after a reload.
4. The phone shows r106; its + menu has no "New batch".

**Undo:** revert the build commit and push; nothing in the database changes. An r105 phone ignores the
waiting list, so check no phone still shows a change waiting.

### P1 — the master list keeps approved fields only (live 28 Dec 2026)

Pre-invite job 1. Every auditor, at any venue, can read every master row (B5.3), and until r107 the desktop
saved the WHOLE product there when it was new: cost, price history, sell price, supplier.

**Decided by Jeremy, 28 Dec 2026:**
- **The rule: no venue's prices or suppliers reach another venue or the shared master.**
- Master keeps an APPROVED list, and drops everything else, any future field included: `n`, `name`,
  `cat`, `subcat`, `barcode`, `barcodes`, `caseBarcode`, `unitVol`, `vol`, `fullMl`, `serveVol`,
  `serves`, `tareG`, `fullG`, `density`, `soldAs`, `caseSize`.
- An auditor seeing their OWN venue's costs is fine (B5.6 stays as it is).
- `backup-pre-r18.json` leaves the repo (`git rm`). Cleaning the history, or making the repo private, is
  decided separately.

**What was wrong** (measured by running r106's real code): a new product, or a renamed one, went to
master whole; the copy shared its `costHistory` list with the venue's product, so a later price could
follow; `saveProduct` pushed a new product, prices included, into every other venue of the owner's, and
copied `supplier` on every edit; and every invoice import blanked the master's `subcat`.

**The app (r107, desktop only).** `MASTER_FIELDS` is the list. `approvedProductFields` picks those
fields into a copy that shares nothing. `addToMasterCatalogue` sends only that. `productForOtherVenue`
is what another venue gets: the approved fields plus blank prices. `supplier` left `syncFields`. A
blank sub-category never wipes a stored one while the category is the same, and the invoice import
passes the venue product's own.

**The database (`sql/p1-master-approved-fields.sql`).** A BEFORE INSERT OR UPDATE trigger,
`ap_master_products_approved_only`, keeps the same list and silently drops the rest, on every write
(the Table Editor, the secret key and a restored backup included). Silent on purpose: an r106 tab still
sends the whole product, and its save must land. The file then re-saves every row through the trigger,
and proves before it commits that ids, slugs, dates and approved values did not change. The policies
and grants are B5.3's, untouched.

**To add a field to master later:** put it in `MASTER_FIELDS` (index.html), the trigger's function,
`p1-verify.sql` and `b6-final-verify.sql` (checks 18 and 28) together.

**Applied live and verified, 28 Dec 2026** (about 17:05 NZDT, by Claude in the claude.ai chat, after Jeremy
downloaded a backup):
- `sql/p1-master-approved-fields.sql` was byte-identical to `db42d12` (sha256 `fb1ac8d5…6090`).
- **Its result row was not captured.** A second Run click ran the file again, and the guard answered "P1 NOT
  APPLIED: private.ap_master_products_approved_only() exists, so P1 has probably been run already. Nothing
  was changed." So the first run had applied, and the second changed nothing. The proof is the three reads
  below, not the result row.
- Master read live afterwards: 66 rows, only the 17 approved fields, each in as many rows as before:
  `n`, `name`, `cat`, `subcat`, `barcode`, `unitVol`, `serveVol`, `tareG`, `density` 66; `fullG`, `soldAs`
  57; `caseBarcode`, `caseSize` 53; `barcodes` 11; `serves` 10; `vol`, `fullMl` 4. No other key.
- `sql/p1-verify.sql` (sha256 `f7855fa2…507e`): all 10 checks ok.
- `sql/b6-final-verify.sql` (sha256 `d53d4210…6344`): all 45 checks ok.
- The publishable key alone: `401` on all eight tables.
- r107 was pushed after that, the same day (`40f551b`). Its live checks (step 5 below), about 17:55 NZDT, by
  Claude in the claude.ai chat, signed in:
  - **L1 passed:** the desktop runs `2026-06-10-r107` (`MASTER_FIELDS` has 17 fields), and 1 Up's Products
    still show the venue's costs (17 rows with a $ cost).
  - **L2 passed:** LION RED (draught) opened and saved with no edits. Nothing in the console, the box closed,
    and its row and cost were unchanged. Master's two LION RED rows (ids 72 and 5441) hold approved fields only.
    Their `updated_at` did not change, which does NOT mean that no master save was sent: `saveProduct` sends
    one on every edit of an existing product, and neither the app nor a trigger sets that date. The empty
    console is the evidence that the save landed, because `addToMasterCatalogue` warns on any failure.
  - **L3 is pending:** Jeremy's next real invoice import.

Do NOT run the SQL again (its guard refuses anyway); re-check with the read-only `p1-verify.sql`. The
removed fields are only in the backup taken before the run.

**Run order** (as planned; all done except step 5's L3):
1. Desktop → Finalise audit → **Download backup**, and keep the file. The removed fields live only there.
   Add no new product on the desktop between the live check below and step 2: the guard would refuse
   (harmlessly; it changes nothing).
2. SQL Editor: `sql/p1-master-approved-fields.sql`. Expect "P1 master list keeps approved fields only".
3. `sql/p1-verify.sql`: "all 10 checks ok". Then `sql/b6-final-verify.sql`: "all 45 checks ok".
4. Push r107. Reload the desktop; the console shows `2026-06-10-r107`.
5. Live checks: L1, the desktop loads 1 Up with its products, costs and suppliers as before. L2, open
   any product and Save unchanged: no "Master catalogue save" warning in the console, and p1-verify is
   still 10 of 10. L3, on the next real invoice import, the master sub-categories stay.

SQL first is safe: r106 works through the trigger (tested). r107 first is safe too, but until the SQL
runs the old rows keep their prices, and an r106 tab can still add some.

**Tested** in a throwaway local Postgres 17 over the live end state (all the live SQL files, applied
from the repo), with every app request built by the real r106 and r107 desktops and the real r105 phone:
206/206 checks, 46 deliberately broken copies all caught. Covered: r107 and r106, with and
without the trigger (r106 without it leaks, so the tests can fail); three venues; new, edited, renamed,
scanned and invoiced products; the owner, auditor, client member, no-profile and public logins; the
real old backup's rows; each guard; the rollback and a re-run. 602 of the desktop's top-level items are
byte-identical to r106, `computeVariances` and `calculateReportData` among them. Every older verify file
reports the same before and after P1.

**What master held before P1** (read-only live check, 28 Dec 2026, by the claude.ai chat; rows with the field /
rows with a real value): 66 rows, every one with a name, category, unit volume and density.
- Removed by P1: `_userAdded` 4/4, `cost` 57/16, `costHistory` 53/10 (a price above 0), `costPrice`
  57/10, `costPriceExGST` 53/10, `idealGP` 57/57, `lastCount` 4/0, `par` 56/3, `parunit` 56/56, `pc`
  57/15, `pcv` 57/57, `sell` 57/12, `sellPrice` 57/0, `supplier` 53/10, `supplierCode` 53/0. So real
  costs, suppliers and sell prices WERE in master until P1, in about 10 to 16 rows.
- Kept: `barcode` 66/51, `barcodes` 11/11, `caseBarcode` 53/0, `caseSize` 53/6, `cat` 66/66, `density`
  66/66, `fullG` 57/33, `fullMl` 4/4, `n` 66/66, `name` 66/66, `serves` 10/5, `serveVol` 66/59, `soldAs`
  57/57, `subcat` 66/50, `tareG` 66/34, `unitVol` 66/66, `vol` 4/4.
- No field outside the two lists.

The guard insists on at least 66 rows and on the first number of every field; the second is shown in the
result, not enforced. A master with nothing left to remove is accepted (a re-run after the rollback).
p1-verify check 10 fails if a kept field is in fewer rows than above.

Known and left alone: the invoice import's last loop
takes the category from the invoice's reading, not from the review screen.

**Rollback:** `sql/p1-rollback.sql` removes the trigger and its function. It does not bring the removed
fields back; only the backup has them, and nothing in the app reads them.

## 5. Decisions made in B1 (kept)

The SQL header of `sql/b1-foundation.sql` gives the full reasoning.

- **A new `ap_mobile_counts.client_slug`** (nullable, FK to `ap_clients.slug`, `ON DELETE SET NULL`),
  backfilled from each CSV's `ClientId,<slug>` line. The unused `client_id` is left untouched,
  because its name reads as `ap_clients.id`, the bigint row id.
- **Keep `UNIQUE (code)`.** r101's desktop imports by code alone. Move to `(client_slug, code)` only
  in the build where both apps send and filter by slug.
  **r105** adds `count_id` (uuid, unique) as each count's identity and still keeps `UNIQUE (code)`:
  the r104 phone's re-sync relies on it.

## 6. Notes for B5, measured by the B1 harness (NOT part of the 20 Nov design)

These are facts for B5 to plan around, not decisions. They come from the B1 PGlite harness
(scratchpad only; 24 Nov 2026, 157/157 pass), which applied §3's policies to a copy of the
baseline and ran r101's real request shapes against them.

1. **TRUNCATE is not governed by RLS.** The baseline grants `TRUNCATE` (and `REFERENCES`,
   `TRIGGER`) on all six tables to `anon` and `authenticated`. With only §3's policies in place, a
   client, a login with no membership, and `anon` (the public publishable key alone) can all still
   TRUNCATE. Measured on `ap_batches` and `ap_audit_sessions`. **Every B5 step must also REVOKE
   TRUNCATE on the table it locks**, and decide what `anon` keeps at all.
   (`ap_clients` is the one exception since B1: the two new foreign keys make a plain TRUNCATE of
   it fail.)
2. **The phone must send `client_slug` before B5 locks `ap_mobile_counts`.** r101's insert carries
   no `client_slug`, so under §3 it is refused for everyone, the owner included. **r104 sends it on
   every count** (the server slug). It never deletes, and it updates only a row whose code AND
   `client_slug` are its own, so §3's per-venue policy changes nothing it does. That includes
   overwriting an OLDER count of its own venue under a reused code (found live 9 Dec 2026, §4). See
   "Before B5.4" in §4. **r105** updates only the row whose `count_id` (and `client_slug`) is its
   own, so that overwrite ends once a phone runs r105; §3's policy is still unaffected.
3. **Master writes are owner-only, so an auditor's master write is refused.** That includes
   `addToMasterCatalogue` (density edits from `saveProduct` and invoice import). r101 only
   `console.warn`s on that failure, so an auditor's density correction would silently never reach
   master. The fix needs an app change, or a deliberate acceptance.
   **Decided by Jeremy, 15 Dec 2026 (B5.3): the deliberate acceptance.** Master writes stay
   owner-only. An auditor's edit stays in the venue's own products. Before any auditor is invited,
   the app must show a visible message when a master save is refused (the pre-invite gate, §4).
4. **Under §3, `anon` gets nothing.** Every r101 request fails once its table is locked, so B3
   sign-in, and every device actually running it (desktop r102 = B3a, phone r104 = B3b), must come
   before each B5 step.
5. **Read in the code, not run:** r101's `addClient` saves a new venue through `dbSaveClient`,
   which is `PATCH ap_clients?slug=eq.<new slug>`. That matches zero rows and returns 204, and the
   app shows "✓ Saved". No r101 code path INSERTs into `ap_clients`, so a venue added on the desktop
   never reaches the server. This predates B1 and B1 did not cause it. It matters for B5's
   `ap_clients` INSERT = `is_owner()`. **Fixed in r102 (B3a):** `addClient` is now an owner-only
   INSERT, read back by slug before it goes on screen.
6. **These already behave correctly under §3:**
   - An auditor's `dbSaveSession` upsert works at their own venue.
   - An upsert that names another venue's `session_id` is refused, so a period can't be taken
     over by its ID.
   - Moving a count to another venue is refused.
   - `importByCode` with another venue's code returns no rows. Per-venue RLS therefore also
     closes the cross-venue import risk that keeps `UNIQUE (code)` in place today (§5).
7. **What a venue delete leaves behind** (read from the schema 30 Nov 2026, for r103). The desktop
   deletes only the venue's `ap_clients` row. r103 makes that owner-only in the app, matching §3's
   `DELETE: is_owner()`; B5 is still what enforces it on the server: **B5.6's
   `ap_clients_owner_delete`** (live since 18 Dec 2026). Its harness deleted a venue through the real
   desktop code with every table locked, and each item below behaved as described.
   - `ap_memberships`: removed with it (`ON DELETE CASCADE`).
   - `ap_audit_sessions`: **kept**. The table has no foreign key, so its rows still name the deleted
     slug. `dbLoadAll` attaches a period only to a venue with that slug, so they never show again,
     but every backup still includes them. **Since B5.5 (decided by Jeremy, 16 Dec 2026) no login
     deletes a period through the API, the owner's included: a deleted venue's leftover periods are
     cleaned up in the Table Editor**, which row security does not affect. Until then only the owner
     sees them (`can_work`), and the owner's backup carries them (tested in B5.5's harness).
   - `ap_mobile_counts`: **kept**, with `client_slug` cleared to NULL (`ON DELETE SET NULL`). An
     untagged count can be imported into **any** venue by its code while r102's `IS NULL` fallback
     exists. That is one more reason to remove it: **r105 does** (live 10 Dec 2026). **B5.4 keeps
     this:** its harness deleted a venue through the real desktop code with the lock on, and the
     foreign key still untagged that venue's counts. Row security does not apply to it, while an
     untag sent through the API is refused.
   - Storage: the PDFs under `Invoices/<slug>/` are **kept**.
   - "B3A Test" (`c_1796002583035`), measured live 30 Nov 2026: 0 period rows, 0 phone counts,
     0 products, 0 invoices. It was deleted the same day; re-measured afterwards, nothing was left
     behind.

## 7. The Worker's login check (B2 reports it, B4 enforces it; B6 limits the AI route)

Recorded 24 Nov 2026 with B2. Its rules come from the B2 brief. The code is the B2 section of
`worker/auditpro-proxi.js`. B4 must enforce **these same rules**, not a re-derivation of them. It
does: B4 refuses on the result of the same `checkAuth` that B2 logs.

### What a token must be

1. The request carries `Authorization: Bearer <jwt>`.
2. The JWT header's `alg` is **ES256**, and its `kid` is a key in the project JWKS
   (`SUPABASE_URL` + `/auth/v1/.well-known/jwks.json`).
   - The key set is cached for **10 minutes**.
   - On an unknown `kid` it is refetched **at most once a minute**.
3. The signature verifies with WebCrypto (ECDSA P-256, SHA-256), with no imports.
4. The claims check out:
   - `iss` = `SUPABASE_URL` + `/auth/v1`;
   - `aud` includes `authenticated`;
   - `role` = `authenticated`;
   - `exp` is in the future and `iat` is not;
   - `sub` is a UUID;
   - `is_anonymous` is not true.

Each request gets exactly one result:

| Result | Meaning |
|---|---|
| `ok` | passes every rule above |
| `missing` | no Authorization header |
| `expired` | genuinely signed, and fails only on `exp` |
| `invalid` | anything else, with a short reason |

### `AUTH_MODE` (a plain Cloudflare variable)

- **Unset, or `report`:** check, log one line, then serve the request exactly as r100 did,
  whatever the result.
- **`enforce` (B4):** refuse before anything is sent upstream unless the login is valid and allowed.
  See "B4 — enforce" below.
- **Any other value** is named in the log as unsupported and treated exactly like `report`. That
  includes `Enforce` and `ENFORCE`: the value must be exactly `enforce`. (In B2, `enforce` itself was
  one of these.)

### Choices made while writing B2 (not in the brief)

- **The check runs alongside the request, not in front of it** (`ctx.waitUntil`). A slow or
  unreachable JWKS therefore can't delay or break an AI call or an upload.
- **Preflights (OPTIONS) are not checked or logged.** Browsers never send Authorization on a
  preflight.
- **`Access-Control-Allow-Headers` changed only on the preflight response.** That is the only
  response that carried it, and the only one a browser reads it from. Every other response is
  byte-identical to r100. `Access-Control-Allow-Origin` stays `*` for now.
- **`iat` gets 30 seconds of clock leeway. `exp` gets none.**
- **A key set older than 10 minutes is not trusted**, even when the refetch fails: the result is
  then `invalid reason=jwks_unavailable`. Refetches are limited to one a minute in every case.
  Concurrent requests share one fetch. Only EC / P-256 / ES256 / `sig` keys are used.
- **Log format** (the token and its parts are never logged):

  ```
  [auth] mode=report route=<anthropic|invoice-pdf> auth=<ok sub=<uuid>|missing|expired|invalid reason=<word>>
  ```

  The reason words are: `not_bearer`, `malformed`, `alg`, `no_kid`, `not_configured`,
  `jwks_unavailable`, `unknown_kid`, `bad_signature`, `iss`, `aud`, `role`, `sub`, `anonymous`,
  `iat`, `exp`, `internal`.

### Measured, 24 Nov 2026

- The project JWKS is public: it answers HTTP 200 without an API key.
- It holds **one** key: EC, P-256, ES256, `use: sig`.
- Whether real login tokens are signed with that key shows only once r102 sends one. A legacy
  HS256 token would log `invalid reason=alg`.
- **Answered 30 Nov 2026:** yes. r102's first live AI call logged
  `[auth] mode=report route=anthropic auth=ok sub=<Jeremy's user id>`, so real login tokens are
  ES256, signed with the project key, and pass every rule above.

### Deployed, 25 Nov 2026

B2 (`271c1d6`) is live. Checked three ways:

- **A real AI call (Jeremy).** After an AI comments run, the Cloudflare log showed
  `[auth] mode=report route=anthropic auth=missing`, and the comments came back normally. r101
  sends no token, so `missing` is the correct result.
- **The preflight (curl, no upstream call).** An `OPTIONS` asking for
  `authorization, content-type`, on both `/` and `/invoice-pdf`, answered `200`, empty body,
  with `Access-Control-Allow-Headers: Content-Type, Authorization`. r102's first request with a
  token will therefore pass CORS.
- **A junk-token upload (curl, nothing written).** A `POST /invoice-pdf` with
  `Content-Type: application/pdf` and a body that is not a PDF, sent twice: once with no
  `Authorization`, once with `Authorization: Bearer junk`.
  - Both answered `415 not_pdf`. The status, body and headers were identical.
  - So the token changed nothing, which is what report mode promises.
  - The magic-byte check comes before any Storage call, so nothing could be written.
  - Those two requests should log `auth=missing` and `auth=invalid reason=malformed`, on
    `route=invoice-pdf`. Jeremy can see them in the Cloudflare log; from here only the
    responses could be checked.

### Left for B4 by B2, and how B4 decided it

- What enforce refuses, route by route: **AI calls need `ap_is_staff()`, uploads need
  `ap_can_work(slug)`** (§2), as below.
- Whether the allowed origin is tightened: **not in B4.** CORS is unchanged.

### What r102 (B3a) already expects of B4

The desktop is built against these. If B4 does it differently, the desktop must change with it.

- **An expired token gets `401` with the JSON body `{"error": "token_expired"}`.** That is the only
  Worker answer r102 refreshes the login for and retries, once (`workerFetch`). Any other `401`, or
  a `403`, is shown as an error and not retried.
- **The token arrives as `Authorization: Bearer <access token>`.** r102 sends no `apikey` to the
  Worker.
- **Preflights still need `Access-Control-Allow-Headers: Content-Type, Authorization`** (B2 already
  sends it).

B4 keeps all three. The harness runs the desktop's own `workerFetch` and `workerSaysTokenExpired`,
taken from `index.html`, against the enforcing Worker (below).

### B4 — enforce (written 9 Dec 2026; deployed live 10 Dec 2026)

The code is the B4 section of `worker/auditpro-proxi.js`. It changes the Worker only: no app file,
no SQL. With `AUTH_MODE` unset or `report`, B4 is B2 (measured, below).

**The gate.** With `AUTH_MODE` = `enforce`, every request except a preflight is checked first, in
this order. The first failure is the answer, and nothing reaches Anthropic or Storage before the gate
says yes.

| Step | Result | Answer |
|---|---|---|
| 1. The login (`checkAuth`, the rules above) | `missing` | **401 `auth_required`** |
| | `expired` | **401 `token_expired`** (r102+ renews and retries once) |
| | `invalid`, any reason except the two below | **401 `token_invalid`** |
| | `invalid reason=jwks_unavailable` or `internal` | **503 `auth_check_failed`** |
| | `invalid reason=not_configured` (`SUPABASE_URL`) | **500 `not_configured`** |
| 2. Membership | the RPC answers `false` | **403 `not_a_member`** |
| | the RPC unreachable, timed out, non-2xx, or answering anything but `true`/`false` | **503 `membership_check_failed`** |
| | `SUPABASE_PUBLISHABLE_KEY` missing or not `sb_publishable_…` | **500 `not_configured`**, nothing sent |
| 3. AI route only: `max_tokens` | missing, or not a whole number ≥ 1 | **400 `bad_max_tokens`** |
| | over **4096** | **400 `max_tokens_over_cap`** |

- **Membership is asked of Supabase with the caller's own token.** `apikey` is
  `SUPABASE_PUBLISHABLE_KEY` (a new plain variable); `Bearer` is the token step 1 has just verified.
  The headers are built, never copied.
  - **AI route:** `ap_is_staff()`. The answer, yes or no, is remembered per user for **5 minutes**, per
    Worker instance, at most 500 users. A failure is never remembered. So a login removed from every
    venue keeps AI for up to 5 minutes; a new auditor waits up to 5.
  - **`/invoice-pdf`:** `ap_can_work(slug)`, asked on **every** upload. It comes after the request's
    own local checks and after `ALLOWED_SLUGS` (still an extra kill-switch, which no login gets past),
    and before the body is read or Storage is called.
  - Only a literal JSON `true` is yes (§2).
- **The cap.** The largest `max_tokens` the app sends is **2000** (the two invoice readers; the
  other two send 1000 and 1600). 4096 is about twice that.
- **After the gate, a request is served by exactly the code report mode uses.** So an allowed caller
  gets byte-for-byte what report mode gives. Every `/invoice-pdf` check, CORS, and the Anthropic
  "always 200, whatever Anthropic said" behaviour are unchanged.
- **A refusal has the r100 error shape:** `{ ok: false, error, message }` with `Content-Type: application/json`,
  `Access-Control-Allow-Origin: *` and `Cache-Control: no-store`, so the browser can read it. r102 tests
  only `error === 'token_expired'`. A 401 also carries `WWW-Authenticate`.
- **One log line per request** (the token, any part of it, and the key are never logged):

  ```
  [auth] mode=enforce route=<anthropic|invoice-pdf> auth=<ok sub=<uuid>|missing|expired|invalid reason=<word>>
         [check=<is_staff|can_work> member=<yes|no|error>[ cache=<hit|miss>][ why=<word>]]
         status=<http status|threw>[ error=<code>]
  ```

  `why` is one of `not_configured`, `rpc_unreachable`, `rpc_timeout`, `rpc_http_<status>`,
  `rpc_bad_answer`. Report mode logs B2's line, unchanged.

**Choices made while writing B4 (not in the brief):**
- **"The Worker could not check" is not "your token is bad".** An unreachable key set
  (`jwks_unavailable`) or an internal error answers 503 `auth_check_failed`, not 401. A bad
  `SUPABASE_URL` answers 500 `not_configured`. All three still refuse.
- **The `max_tokens` cap applies in enforce mode only.** Report mode must stay B2 exactly, so rolling
  back is one variable.
- **Membership is checked before the cap.** A login that is not allowed gets 403 whatever it sent.
- **`enforce` must be spelled exactly.** Any other value is report mode, named in the log, as in B2.

**Verified** (scratchpad harness `b4/verify-b4.mjs`, **4094 / 4094**; everything external stubbed,
no network):
- **Report mode = B2, byte for byte.** That covers the response, every outbound call and every log
  line, under 8 values of `AUTH_MODE`, with and without the new variable, over 57 requests (3649
  checks). Report mode never calls an RPC.
- **Every bad login is refused.** No token, garbage, `Basic`, HS256, `alg: none`, no or unknown
  `kid`, a bad signature, the wrong issuer, audience or role, a non-UUID `sub`, anonymous, `iat` in
  the future, and expired, on both routes. Each gets the right code and headers. Nothing is
  forwarded, no RPC is called, and the request body is never read.
- **A valid login that is not allowed** gets 403 with exactly one RPC, carrying the caller's own token.
  That covers no membership, a client, and an auditor uploading to another venue.
- **The owner is served byte-identically to report mode and to B2.** That holds for Anthropic 200,
  400 and 529, and for all 16 upload cases.
- **A failing RPC refuses.** Unreachable, a 5-second timeout, 401/404/500, `"true"`, `[true]`,
  `{…}`, `1`, `null`, HTML and empty all answer 503, and the log names why. A missing or wrong key
  answers 500.
- **The cache** hits at 4 m 59 s and misses at 5 m 00 s. A "no" is remembered, failures are not,
  uploads are asked every time, and the 500-user bound evicts the oldest.
- **The cap:** each `max_tokens` the app sends (read from `index.html`) is forwarded unchanged, 4096
  is forwarded, and 4097 or a bad value is refused.
- **The desktop contract,** with the real `workerFetch`: expired → one refresh → retried → served;
  `token_invalid` and `not_a_member` are not retried, and there is no loop.
- **The logs:** no token part, key or secret in any line, and every enforce line fits the grammar
  above.
- **Negative control:** with B2 as the subject, every enforce group fails, so no group is vacuous.
  **16 / 16 mutants caught**, among them fail-open, a truthy RPC answer accepted, the cache at
  50 minutes, membership before `ALLOWED_SLUGS`, the secret key sent to the RPC, the token logged,
  and the cap at 1000.
- **Structural:** 14 of B2's 17 functions and all 18 of its top-level constants are byte-identical
  in B4. The other three differ only by the `gate` lines, and `checkAuth` by also returning the token.
- `node --check` passes.

**Measured live, read-only, 9 Dec 2026:** both RPCs exist. Called with the publishable key and no
login, each answers `401` `42501 permission denied`. So the Worker can get a yes only with a real
user's token. The `true` answer itself needs a login; Jeremy's console pre-check below shows it.

**Deploy (Jeremy), in this order:**
1. **Back up the live Worker.** Cloudflare → Workers & Pages → `auditpro-proxi` → Edit code. Select
   all of the code, copy it, and save it in a file on your computer. Cloudflare also keeps earlier
   versions under Deployments.
2. **Deploy B4 in report mode.** In the same editor, replace everything with the whole of
   `worker/auditpro-proxi.js`. Its first line says "Build B4". Deploy. Leave `AUTH_MODE` as it is
   (unset or `report`).
3. **Add the variable.** Settings → Variables and Secrets → Add. Type: Text; Name:
   `SUPABASE_PUBLISHABLE_KEY`; Value: the project's publishable key (Supabase → Project Settings →
   API Keys; it starts `sb_publishable_`, and the desktop uses the same one). Deploy.
4. **Confirm nothing changed.** Run an AI feature on the desktop; it works. The Cloudflare log shows
   `[auth] mode=report route=anthropic auth=ok sub=…`, as before. Then, in the signed-in desktop's
   console, run the read-only pre-check:

   ```js
   for (const [fn, body] of [['ap_is_staff', {}], ['ap_can_work', { p_slug: 'c_1775024388916' }]]) {
     const r = await sbFetch(SUPABASE_CONFIG.url + '/rest/v1/rpc/' + fn,
       { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });
     console.log(fn, r.status, await r.text());
   }
   ```

   Expect `ap_is_staff 200 true` and `ap_can_work 200 true`. Anything else: stop here.
5. **Switch on.** Settings → Variables and Secrets → `AUTH_MODE` = `enforce` (exactly; add it as
   Text if it is not there). Deploy.
6. **Live checks:**
   - **A request with no token gets 401:** `POST /invoice-pdf` → `auth_required`, where report
     mode answered `415 not_pdf`; `POST /` with `{}` → `auth_required`.
   - **The desktop's AI comments still work.** The log shows `[auth] mode=enforce route=anthropic
     auth=ok sub=… check=is_staff member=yes cache=miss status=200`.
   - **A PDF upload still works.** The app's only upload is inside an invoice import, which is
     refused while no period is open, and `attachInvoicePDF` has no button. So the check calls the
     app's own `uploadInvoicePDF` from the console with a tiny test PDF, under the ref
     `B4-LIVE-CHECK`. It returns a signed link, and the log shows `check=can_work member=yes
     status=200`. It writes one test file, `Invoices/c_1775024388916/B4-LIVE-CHECK.pdf`.

**Roll back in one step:** set `AUTH_MODE` back to `report` (or delete it) and Deploy. The Worker
is then B2 exactly. To go back to the B2 code itself, use Deployments → roll back, or paste the
backup from step 1.

### Deployed, 10 Dec 2026

B4 (`c308c10`) is live, with `AUTH_MODE` = `enforce`. Recorded 14 Dec 2026.

- **The code:** Cloudflare version `6de39e40` of `auditpro-proxi`. Jeremy checked it byte-identical
  to `c308c10` through the Cloudflare content API.
- **The variables** (names only): `AUTH_MODE` = `enforce`, `SUPABASE_URL`,
  `SUPABASE_PUBLISHABLE_KEY`, `SUPABASE_SECRET_KEY`, `ANTHROPIC_KEY`, `ALLOWED_SLUGS`.
- **Jeremy's checks passed (10 Dec 2026):**
  - the step-4 pre-check: `ap_is_staff 200 true` and `ap_can_work 200 true`;
  - the desktop's AI comments work through the Worker, signed in;
  - the step-6 upload: `B4-LIVE-CHECK.pdf` went up through the Worker with Jeremy's sign-in, and came
    back with a signed link.
- **A request with no login is refused** (curl, 14 Dec 2026; nothing reached Anthropic or Storage):
  - `POST /invoice-pdf` with no token and a body that is not a PDF → `401 auth_required`. Report mode
    answered the same request `415 not_pdf` (25 Nov), so the gate is on, and it comes first.
  - The same request with `Authorization: Bearer junk` → `401 token_invalid`.
  - `POST /` with `{}` and no token → `401 auth_required`.
  - The preflight still answers `200` with `Access-Control-Allow-Headers: Content-Type, Authorization`.
- **The upload check left one test file:** `Invoices/c_1775024388916/B4-LIVE-CHECK.pdf`. It was
  uploaded from the console, so no invoice links to it. Deleted 19 Dec 2026 (B6, §4).
- **Roll back:** set `AUTH_MODE` back to `report` and Deploy. The Worker is then B2 exactly.

### B6 — what the AI route accepts (written, deployed live and verified 19 Dec 2026)

The B6 survey found that any signed-in owner or auditor could use the Worker as a general Anthropic
proxy on the venue's credit: any model at any price, server tools billed per use (web search),
system prompts and long multi-turn histories, any size. B6 limits the AI route to what the app sends.
**Enforce mode only**, and only after the login and staff checks, so a caller who is not signed in,
or not staff, still gets B4's refusal first. Report mode is unchanged, so `AUTH_MODE=report` still
rolls back to B2 exactly. The upload route and the preflight are unchanged.

**What the app sends** (all four call sites, derived from the code of desktop r106:
`generateAIQuestions`, `genReportAIComments`, `processDumpFile`, `processInvoiceWithAI`): exactly
`{ model: 'claude-sonnet-4-6', max_tokens: 1000 | 1600 | 2000, messages: [ONE user message] }`, whose
content is the prompt as a string, or `[the invoice file (image or PDF, base64), the prompt as a text
block]`. The longest prompt (the report commentary) lists at most 7 categories, 5 loss leaders and
12 + 12 product names: a few thousand characters.

**The rules, in order** (each refusal answers before Anthropic is called, in the r100 error shape):
| check | refusal |
|---|---|
| the body is over 15 MiB (`Content-Length`, then the bytes read; a 10 MB PDF, the upload cap, is 13.3 MiB as base64) | `413 too_large` |
| the body is not JSON | `400 bad_json` |
| B4's `max_tokens` check, unchanged | `400 bad_max_tokens` / `max_tokens_over_cap` |
| `model` is not in the allowed list (built in: `claude-sonnet-4-6`) | `400 model_not_allowed` |
| any field but `model`, `max_tokens`, `messages` (`tools`, `system`, `stream`, `thinking`, …) | `400 field_not_allowed` |
| not exactly one `user` message whose content is a string, or 1–2 blocks: `text` blocks and at most one `image`/`document` with a `base64` source, and no other keys | `400 bad_messages` |
| all text together over 100,000 characters | `400 text_over_cap` |

- **`ALLOWED_MODELS`** (optional, a plain variable): comma-separated model ids that REPLACE the built-in
  list, so when index.html moves to a new model the Worker can follow without new code. A typo
  refuses every AI call (`400 model_not_allowed`, naming the model): fail closed, and visible.
- **No rate limit.** The Anthropic console's monthly spend limit (set by Jeremy, 18 Dec 2026) is the
  backstop.
- A refused AI call reaches the app as a non-2xx answer, which every call site already reports as
  "API error <status>".

**Tests** (node, both Worker versions side by side, only the network replaced): 109/109 checks passed,
and 12 of 12 deliberately broken copies were caught, each by the check that matches it (two needed
sharper tests first: two files with no text, and a plain-text `document` source that would dodge the
text cap):
- the four app requests, built by index.html's own request code (found by the AST), plus a 10 MiB PDF
  and a photo: allowed, and Anthropic receives byte-for-byte what B4 sends, with the same reply;
- 26 refusals as in the table, nothing sent upstream, each logged with its error;
- a 15 MiB+ body declared, and streamed with no length (cut off while reading); the B4 refusals still
  come first (no login `401`; not staff `403`, the body never read);
- report mode identical to B4 (Opus, tools and a 10 MiB PDF all forwarded, as before); the upload route
  and the preflight identical;
- in the source, only `anthropicProxy` changed, and exactly the B6 pieces were added;
- the two console lines below, exactly as written here, are refused as described.

**To deploy:**
1. Cloudflare → Workers & Pages → `auditpro-proxi` → Edit code → replace everything with
   `worker/auditpro-proxi.js` as committed → Deploy. Change no variable: `ALLOWED_MODELS` is not
   needed. Or, as on 19 Dec 2026, through the Cloudflare API: `PUT
   …/workers/scripts/auditpro-proxi/content`, multipart, the file as module `worker.js`
   (`main_module`); the bindings stayed identical.
2. Check the deployed code is byte-identical to the commit (the Cloudflare content API, as for B4).
3. **W1 (desktop, signed in):** Reports → the AI commentary fills in. That is an allowed request,
   through the new checks.
4. **W2 (desktop console):** a request naming another model. Expect `400 model_not_allowed`; nothing
   reaches Anthropic, so it costs nothing.
<!-- W2 -->
```js
(async () => { const r = await workerFetch(WORKER_URL, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ model: 'claude-opus-4-8', max_tokens: 10, messages: [{ role: 'user', content: 'hi' }] }) }); console.log(r.status, (await r.json()).error); })();
```
5. **W3 (desktop console):** a request asking for web search. Expect `400 field_not_allowed`.
<!-- W3 -->
```js
(async () => { const r = await workerFetch(WORKER_URL, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ model: 'claude-sonnet-4-6', max_tokens: 10, tools: [{ type: 'web_search_20250305', name: 'web_search' }], messages: [{ role: 'user', content: 'hi' }] }) }); console.log(r.status, (await r.json()).error); })();
```
6. **W4 (the next real invoice):** an invoice read by the AI works as before.

**Roll back:** put `c308c10`'s `worker/auditpro-proxi.js` (B4) back, by the dashboard paste or the
same API route (`PUT …/content`, `main_module` `worker.js`), then check the deployed content's
sha256 is `155f4abe…`. Setting `AUTH_MODE` to `report` would also drop B4's login checks, so keep
that for an emergency.

**Deployed live and verified, 19 Dec 2026** (about 09:19 NZDT; by Claude in the claude.ai chat):
- **The route:** the Cloudflare API, `PUT …/workers/scripts/auditpro-proxi/content` (multipart, the
  file as module `worker.js`, `main_module`), instead of the dashboard paste: the dashboard's code
  editor sits in a cross-origin frame that the chat could not drive.
- **Before:** the live code was `c308c10` (B4, sha256 `155f4abe…`), kept as the rollback.
- **The code:** the deployed content, read back through `/content/v2`, has sha256
  `f9c30deea8daf32d949a08bbcdb37e2da6a0e1394601e2e04afc6caaf5de4b9d`: `e00b0a7`'s file byte for byte.
  Claude Code checked both hashes against the commits. Deployment version
  `f44355df-f637-475d-9f04-82cc97dc5532`, at 100%.
- **The variables** (names only), identical before and after: `ALLOWED_SLUGS`, `ANTHROPIC_KEY`,
  `AUTH_MODE` = `enforce`, `SUPABASE_PUBLISHABLE_KEY`, `SUPABASE_SECRET_KEY`, `SUPABASE_URL`. There is
  no `ALLOWED_MODELS`, so the built-in list (`claude-sonnet-4-6`) applies.
- **W1:** a signed-in `workerFetch` from the desktop app, `claude-sonnet-4-6`, `max_tokens` 10 →
  `200` "OK.": an allowed request passes the new checks. The full Reports AI commentary in the app is
  confirmed at its first real use.
- **W2:** `400 model_not_allowed`. **W3:** `400 field_not_allowed`. The Worker gives both answers
  before it calls Anthropic, so neither cost anything.
- **W4 is pending:** the next real invoice read by the AI.
- **The Worker change is done.** Rollback: above.
