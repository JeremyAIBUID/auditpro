# Jeremyaibuild (repo: `auditpro`) — CLAUDE.md

## Project Overview
A hospitality stock-audit platform for any hospitality venue. Built as single-file HTML/CSS/JS
apps with Supabase persistence. No framework, no build step — pure vanilla JS. 1 Up Sports Bar
(Auckland, NZ) is the first live client.

**Owner:** Jeremy (non-technical, builds entirely through Claude prompting)

**Build history:** the full per-build write-ups (r79–r100 — rationale, live measurements, harness results, deliberately-deferred items) are in `docs/build-history.md`, which is NOT auto-loaded; read the relevant section before changing that area.

**Auth design:** the agreed roles (owner / auditor / client — no others), the `private.*` helpers, the intended B5 table policies and the B0–B6 build plan are in `docs/auth-design.md`, which is NOT auto-loaded and is the **authority**. Read it before any auth, RLS, sign-in or Worker-auth work; never reconstruct the design from SQL or memory. **Status: B0–B6 done as of 20 Dec 2026 (B6 apart from four live checks that wait on real use; the owner's own account jobs were finished 28 Dec 2026). B0, B1, B2 and B3a were done as of 30 Nov 2026 (B1 applied live and verified 24 Nov; B2 Worker deployed live and verified 25 Nov; B3a = r102, desktop sign-in, pushed and live 30 Nov, and Jeremy's 8 live checks all passed). r103 (desktop only: an owner-only, typed-name "Delete venue"; not a B step) was pushed and live 30 Nov, and "B3A Test" is deleted (verified live 30 Nov: nothing left behind). B3b = r104 (phone sign-in, venue-tagged counts, plus the desktop delete-label fix) was pushed and live 30 Nov, and Jeremy's live checks passed 9 Dec, confirmed on the server (AP-3128 rewritten 9 Dec, tagged `c_1775024388916`). The check found that a re-sync under an old code overwrites that code's earlier count (see "Mobile → Desktop handoff"). **r105 (count identity, not a B step) fixes it: its SQL (`sql/r105-count-id.sql`) was applied and verified 10 Dec, r105 was pushed and live the same day, and Jeremy's live checks passed 11 Dec, confirmed on the server (AP-5723 and AP-3128 untouched).** r105 also removes the desktop's `IS NULL` import fallback (B5.4 prerequisite 2). B4 (Worker enforce) is live: deployed 10 Dec 2026 with `AUTH_MODE=enforce` (Cloudflare version `6de39e40`, byte-identical to `c308c10`), and its live checks passed (`docs/auth-design.md` §7, with the one-step rollback). **B5.1 (lock `ap_products`, deny all) is live: applied and verified 15 Dec 2026** (`b837b70`; verify 14/14; the publishable key alone now gets `401` there; `docs/auth-design.md` §4 "B5.1"). **B5.2 (lock `ap_batches`, owner only) is done: applied and verified 15 Dec 2026** (`facab85`; verify 18/18; the publishable key alone now gets `401` there). Its owner-save check (L2) first failed on a pre-existing app bug: Save batch had never saved (it sent `on_conflict=slug`). **r106 (desktop only) fixed that: pushed and live 15 Dec 2026, and L2 then passed** (the owner's save created row 1, `[]`; `docs/auth-design.md` §4 "B5.2"). **B5.3 (lock `ap_master_products`: read `is_staff()`, write `is_owner()`) is live: applied and verified 15 Dec 2026** (`0cef1c8`; verify 21/21; the publishable key alone now gets `401` there; live checks L1–L4 passed; `docs/auth-design.md` §4 "B5.3"). Jeremy decided §6 note 3 the same day: master writes stay owner-only, and a visible "master save refused" message joins the pre-invite gate. **B5.4 (lock `ap_mobile_counts`, per venue: `can_work(client_slug)`; no DELETE; an update must leave the count tagged; §3 as amended by Jeremy 16 Dec 2026) is live: applied and verified 16 Dec 2026** (`2fab406`; verify 21/21; the publishable key alone now gets `401` there; live checks L1–L3 passed; `docs/auth-design.md` §4 "B5.4"). **L4 (the phone's sync through the lock) is pending: Jeremy's next real Accept & sync is the check.** **B5.5 (lock `ap_audit_sessions`, per venue: `can_work(client_slug)`; no DELETE; every save tagged; a trigger keeps each period at its venue; §3 as amended by Jeremy 16 Dec 2026) is live: applied and verified 16 Dec 2026** (`bd3caff`; verify 23/23; the publishable key alone now gets `401` there; live checks L1–L3 passed; `docs/auth-design.md` §4 "B5.5"). **The first new period through the lock is pending: Jeremy's next real Close period & roll over is the check.** **B5.6 (lock `ap_clients`, last: read and save `can_work(slug)`, add and delete `is_owner()`, a client member reads nothing, a trigger keeps each venue's slug; decided by Jeremy 16 Dec 2026) is live: applied and verified 18 Dec 2026** (`38e99b7`; verify 25/25; the publishable key alone now gets `401` on all eight tables; live checks L1–L4 passed; `docs/auth-design.md` §4 "B5.6"). **B5 is complete: every table is locked.** **B6 (close-out) is done (20 Dec 2026)**, apart from the items at the end of this paragraph: Step 1 (the read-only survey) was done 18 Dec 2026, and public sign-ups were turned off, the old `audit-proxy` Worker deleted and an Anthropic spend limit set the same day. **B6.1** (`sql/b6-1-default-privileges.sql`: new tables, counters and functions start locked) **is live: applied and verified 19 Dec 2026** (`e00b0a7`; verify 14/14; the publishable key alone still gets `401` on all eight tables). The Worker's AI-route limits (`e00b0a7`) **are live: deployed and verified 19 Dec 2026** (Cloudflare version `f44355df`, byte-identical to the commit; W1–W3 passed, W4 waits for the next real invoice) (`docs/auth-design.md` §4 "B6", §7 "B6"). The final verify (`sql/b6-final-verify.sql`, 41 checks) and the owner's summary (`docs/security-summary.md`) were written 20 Dec 2026, and **the final verify ran live the same day: all 41 checks ok** (as committed in `4f8be47`; the publishable key alone still gets `401` on all eight tables). **Still open:** four live checks that wait on real use (the Worker's W4, the first real Reports AI commentary, B5.4's L4, B5.5's first new period). The owner's own account jobs are done (28 Dec 2026: a second sign-in step on all four accounts, and the old GitHub token is confirmed revoked: Security items 3 and 9). **P1 (pre-invite job 1: the master list keeps approved fields only; r107 + `sql/p1-master-approved-fields.sql`) is live: SQL applied and verified 28 Dec 2026, r107 pushed the same day** (as committed in `db42d12`; p1-verify 10/10, final verify 45/45; the publishable key alone still gets `401` on all eight tables). r107's live checks L1 and L2 passed the same day; **L3 is pending: after Jeremy's next real invoice import, the master sub-categories must still be there** (`docs/auth-design.md` §4 "P1"). **P2 (pre-invite job 2: a save that did not land is always visible; desktop r108 + phone r106, no SQL) is live: pushed and live 29 Dec 2026 (08:27 NZDT, the three served files byte-identical to `4b23e91`); its live checks 1 (the build) and 2 (Client info) passed the same day; 3 (network off, then Retry) and 4 (the phone) are pending, Jeremy's** (`docs/auth-design.md` §4 "P2"). **P3 (pre-invite job 3: two devices no longer overwrite each other; desktop r109 + phone r109 + `sql/p3-updated-at.sql`) is live: SQL applied and verified 30 Dec 2026, r109 pushed the same day** (as committed in `6ccb45d`; p3-verify 7/7, final verify 47/47; the publishable key alone still gets `401` on all eight tables). **r109's live checks 1, 2, 4 and 5 passed the same day; 3 (the same product changed twice) is pending, Jeremy's** (`docs/auth-design.md` §4 "P3").

**Security summary:** `docs/security-summary.md` is the owner's short version (who can do what, how it is protected, what was tested live, the accepted risks, how to undo each piece). `sql/b6-final-verify.sql` re-checks the whole database end state in one read-only run. Keep both in step with `docs/auth-design.md`, which stays the authority.

---

## ⚠️ NAME SPLIT — display name vs functional identifiers (r69)

The **display name is "Jeremyaibuild"**. The rename in r69 was **display text ONLY**.

| Layer | Name | Notes |
|-------|------|-------|
| **Display / user-facing** | **Jeremyaibuild** | `<title>`, sidebar logo, PWA `apple-mobile-web-app-title`, report footers ("Generated by Jeremyaibuild"), CSV export header, auditor email subject, mobile connect screen + help text |
| **GitHub repo** | `auditpro` | https://github.com/JeremyAIBUID/auditpro |
| **GitHub Pages URL** | `/auditpro/` | https://jeremyaibuid.github.io/auditpro/ |
| **Cloudflare proxy** | `auditpro-proxi` | https://auditpro-proxi.jeremyaibuid.workers.dev |
| **Local folder** | `C:\Users\Sculp\Documents\auditpro` | |
| **localStorage keys** | mobile: `auditpro_mobile_v1`, `auditpro_migrated_v3`, `ap_version`, since r106 `auditpro_mobile_pending_v1` (product changes waiting to be saved), and since r104 `sb-hjtguzieguogfjbwikwt-auth-token` · desktop (r102): `sb-hjtguzieguogfjbwikwt-auth-token` | the `sb-…` key is supabase-js's stored login, the desktop's **only** localStorage use. Desktop and phone share ONE origin (`jeremyaibuid.github.io`), so in the same browser they share that login: signing out of one signs out the other. An iOS home-screen app has storage of its own, separate from Safari. Clearing the key signs that browser out; the phone's counts (`auditpro_mobile_v1_<slug>`) do not depend on it |
| **SW cache name** | `auditpro-v11` | in `sw.js` (see Repo Files — sw.js is not actually registered) |
| **Console prefix** | `[AuditPro]` | ~26 sites in index.html, 6 in mobile.html |
| **Supabase tables** | `ap_*` | `ap_clients`, `ap_master_products`, … |

**DO NOT "helpfully" rename any functional identifier.** Changing a localStorage key orphans
every phone's saved count. Changing the Pages path or worker URL breaks the live deploy.
Changing `[AuditPro]` console prefixes breaks nothing but churns the diff for no reason.
If a rename is ever wanted, it is a separate, deliberate migration — not a side effect.

---

## Claude Code Session Setup

**Planning chat (claude.ai):** Always use Claude Opus for the planning / prompt-drafting chat.
That is where fixes are designed, Claude Code prompts written, and results analysed.

**Claude Code CLI:** `claude --model claude-opus-4-8`, first message `/effort xhigh`.

---

## Deployment
| Asset | URL |
|-------|-----|
| Desktop app | https://jeremyaibuid.github.io/auditpro/index.html |
| Mobile PWA | https://jeremyaibuid.github.io/auditpro/mobile.html |
| GitHub repo | https://github.com/JeremyAIBUID/auditpro |
| Supabase project | https://hjtguzieguogfjbwikwt.supabase.co |
| Cloudflare Worker `auditpro-proxi` (Anthropic proxy + `/invoice-pdf`) | https://auditpro-proxi.jeremyaibuid.workers.dev (source: `worker/auditpro-proxi.js`) |

**Deploy process:** Edit local files in `C:\Users\Sculp\Documents\auditpro` → commit + push
(GitHub Desktop or `git`) → GitHub Pages auto-deploys in ~1 min.

**`.nojekyll` must stay at the repo root.** Without it the legacy Jekyll build runs and can
hang for days, leaving the live site silently stale behind `main`. If a deploy "doesn't land",
check the Pages build status before suspecting the code.

### Build stamps — ONE shared counter, TWO stamps
Desktop and mobile share a **single revision counter** (they diverged historically; aligned
since **r68**). Each file carries the stamp of the **last revision that touched that file**, so
the two stamps are usually different and that is correct — not a bug to "fix".

| File | `APP_VERSION` | Location |
|------|---------------|----------|
| `index.html` | `2026-06-10-r109` (pushed 30 Dec 2026) | `index.html:20369` |
| `mobile.html` / `mobile2.html` | `3.8-2026-06-10-r109` (pushed 30 Dec 2026) | `mobile.html:8` (mobile keeps the `3.8-` app-generation prefix; r102 and r103 were desktop-only; r104 and r105 touched both; r106 and r107 were desktop-only. **Exception, by Jeremy's decision: pre-invite job 2 is desktop r108 and phone r106**; both are r109 since job 3) |

- **Bump `APP_VERSION` on EVERY build** — it is the only way to confirm a deploy landed.
  Desktop logs it on load (`[AuditPro] build …`); mobile compares it against
  `localStorage.ap_version` and force-reloads on mismatch.
- The HTML comment on `mobile.html:2` still reads `build 2026-06-10-r44` — **stale, ignore it**.
  `APP_VERSION` is the only authority.
- A reported "regression" may just be a stale GitHub Pages / browser cache — **verify
  `APP_VERSION` in the console first**. But don't stop there: it can equally be a real
  render-time throw. Test the whole DOM-building path, not just the leaf function.

### mobile.html and mobile2.html MUST stay byte-identical
`mobile2.html` is a straight copy used as a second install target. Every mobile change must be
written to **both** files in the **same commit**, and verified:

```bash
cd /c/Users/Sculp/Documents/auditpro && md5sum mobile.html mobile2.html   # hashes MUST match
# or: cmp mobile.html mobile2.html && echo IDENTICAL
```

---

## Local File Paths & Checks

Work happens **directly in the repo** — there is no build, no zip, no staging folder:

```
C:\Users\Sculp\Documents\auditpro\index.html    ← Desktop app
C:\Users\Sculp\Documents\auditpro\mobile.html   ← Mobile PWA
C:\Users\Sculp\Documents\auditpro\mobile2.html  ← byte-identical copy of mobile.html
```

(The old `/mnt/user-data/outputs/…` + `/home/claude/auditpro-deploy/` + netlify-zip flow is
**dead** — it belonged to the pre-CLI claude.ai workflow.)

**Always check brace balance after edits:**
```bash
cd /c/Users/Sculp/Documents/auditpro && python -c "
import re,io
for f in ['index.html','mobile.html','mobile2.html']:
    c=io.open(f,encoding='utf-8').read()
    s=re.findall(r'<script[^>]*>(.*?)</script>',c,re.DOTALL)
    print(f, [(i, x.count('{')-x.count('}')) for i,x in enumerate(s)])
"
# index.html has 5 <script> blocks since r102 (4 external, incl. supabase-js, + 1 inline); mobile has 3 since r104
# (the version check, supabase-js, the app) — every diff must be 0.
```

### ⚠️ BRACE BALANCE ALONE IS NOT SUFFICIENT — `node --check` IS MANDATORY
Brace balance counts `{` against `}`. It is **blind to every error that does not change that
count**, and it has now passed a genuinely broken file **twice**:

| build | the defect | brace balance | `node --check` |
|---|---|---|---|
| **r84** | an unterminated string literal | **passed** | caught it |
| **r97** | a bash heredoc ate the `\n` escapes in the rollover `confirm`, putting **real newlines inside a string literal** | **passed** | caught it |

Both would have shipped a file that throws on load — and a render-time throw looks exactly
like a stale GitHub Pages cache, which is the single most expensive way to lose an afternoon.

**Run `node --check` on EVERY `<script>` block on EVERY build.** Extract the blocks to files
first; the checker must be given a real path, not a pipe:

```bash
python - <<'PY'
import re, io, os, subprocess
REPO = r'C:\Users\Sculp\Documents\auditpro'
OUT  = os.environ.get('TMP', '.')
ok = True
for f in ['index.html', 'mobile.html', 'mobile2.html']:
    c = io.open(os.path.join(REPO, f), encoding='utf-8').read()
    for i, x in enumerate(re.findall(r'<script[^>]*>(.*?)</script>', c, re.DOTALL)):
        p = os.path.join(OUT, 'chk_%s_%d.js' % (f.replace('.html',''), i))
        io.open(p, 'w', encoding='utf-8').write(x)
        r = subprocess.run(['node','--check',p], capture_output=True, text=True)
        print('%-13s block %d  %s' % (f, i, 'OK' if r.returncode==0 else 'FAIL\n'+r.stderr))
        ok &= r.returncode == 0
print('ALL VALID' if ok else 'BROKEN')
PY
```

**Windows trap that CAUSED the r97 case:** a bash heredoc — even a quoted `<<'PY'` one —
mangled `\n` escapes on the way into Python, so a JS `'\n\n'` reached the file as two literal
newlines. **Write multi-line edit scripts to a real `.py` file** (the `Write` tool) and run
that, instead of piping a heredoc, whenever the content contains backslash escapes.

### Repo files
| File | Status |
|------|--------|
| `index.html`, `mobile.html`, `mobile2.html` | the three live apps |
| `.nojekyll` | required — keeps GitHub Pages from running Jekyll |
| `sw.js` | cache `auditpro-v11`. **Not registered by either app** — legacy, inert |
| `manifest-desktop.json` | name "Jeremyaibuild Stock Count". **Not linked from any page** — inert |
| `backup-pre-r19.json` | an old hand-taken backup: wine density rows only, no commercial data. Its sibling `backup-pre-r18.json` (the shape precedent for r99's export) **was removed from the repo on 28 Dec 2026**, because it held real costs, prices and one invoice; **the repo's history still has it** (cleaning the history is Jeremy's to decide). **Backups r99 writes are NOT committed**: they are ~950 KB of venue data and can carry site codes from Client info, and this repo is public. |
| `worker/auditpro-proxi.js` | the Cloudflare Worker source (r100 + **B2**: the login check, which LOGS `[auth] … auth=ok|missing|expired|invalid` + **B4**: with `AUTH_MODE=enforce` it REFUSES before anything goes upstream: `401 auth_required / token_invalid / token_expired`, `403 not_a_member` (`ap_is_staff()` for AI, remembered 5 min; `ap_can_work(slug)` on every upload, after `ALLOWED_SLUGS`), `503` when it cannot check (fail closed), `400` past `max_tokens` 4096. With `AUTH_MODE` unset/`report` it is B2 byte-for-byte. Rules in `docs/auth-design.md` §7). Holds **no** secrets — only `env.ANTHROPIC_KEY`, `env.SUPABASE_SECRET_KEY`, `env.SUPABASE_URL`, optional `env.ALLOWED_SLUGS`, optional plain `env.AUTH_MODE` (unset/`report`/`enforce`), and (B4, enforce only) plain `env.SUPABASE_PUBLISHABLE_KEY`. **Pushing it does not deploy it** — it is pasted into the Cloudflare editor, or (B6, 19 Dec 2026) sent through the Cloudflare API (`PUT …/workers/scripts/auditpro-proxi/content`, multipart, `main_module` `worker.js`; the bindings stayed identical). **B4 (`c308c10`) was live 10–19 Dec 2026, deployed with `AUTH_MODE=enforce`** (Cloudflare version `6de39e40`, checked byte-identical to the commit; checks in `docs/auth-design.md` §7). It replaced B2 (`271c1d6`, live 25 Nov–10 Dec 2026). Rollback: set `AUTH_MODE` back to `report` and Deploy; the Worker is then B2 exactly. **B6 (`e00b0a7`) is the live version, deployed 19 Dec 2026** (Cloudflare version `f44355df`, sha256 checked byte-identical to the commit, the bindings unchanged; live checks W1–W3 passed, W4 waits for the next real invoice): in enforce mode, after the login and staff checks, the AI route also refuses before Anthropic: a body over 15 MiB (`413 too_large`), a body that is not JSON (`400 bad_json`), a model not in the list (`400 model_not_allowed`: `claude-sonnet-4-6`, or the optional plain variable `env.ALLOWED_MODELS`, comma-separated, which replaces the list), any field but `model`, `max_tokens` and `messages` (`400 field_not_allowed`: `tools`, `system`, `stream`, `thinking`), anything but one user message of the app's shape (`400 bad_messages`), and text over 100,000 characters (`400 text_over_cap`). Report mode is unchanged. Rollback to B4: put `c308c10`'s file back (the dashboard paste, or the same API route) and check the deployed sha256 is `155f4abe…`. Rules, tests and live checks: `docs/auth-design.md` §7 "B6". |
| `docs/build-history.md` | the full per-build write-ups — not auto-loaded |
| `docs/auth-design.md` | the agreed auth design (roles, helpers, B5 policies, B0–B6 plan) — not auto-loaded, and the authority |
| `docs/security-summary.md` | the owner's short security summary (written 20 Dec 2026): who can do what, how it is protected, what was tested live and when, the accepted risks, what is still to do, how to undo each piece, backup and restore. Not auto-loaded; `docs/auth-design.md` is the authority |
| `sql/b1-foundation.sql`, `b1-verify.sql`, `b1-rollback.sql`, `baseline-2026-11-24.json` | B1 auth foundation. **Applied live and verified 24 Nov 2026** (as committed in `a73dc67`): foundation returned "B1 foundation applied" (1 owner, 2 counts tagged, 0 untagged), `b1-verify.sql` all 30 checks ok, and r101 desktop load + phone sync + import-by-code confirmed working afterwards. The superseded `e1b4b70` draft was never run. Do NOT run `b1-foundation.sql` again (its guard refuses anyway); re-check the live state with the read-only `b1-verify.sql`. Run `b1-rollback.sql` only to deliberately undo B1, and only before anything (a B5 policy) depends on it. |
| `sql/r105-count-id.sql`, `r105-verify.sql`, `r105-rollback.sql` | r105: adds `ap_mobile_counts.count_id` (`uuid NOT NULL DEFAULT gen_random_uuid() UNIQUE`; each existing row gets its own id; `UNIQUE (code)` stays). **Applied live and verified 10 Dec 2026, BEFORE r105 was pushed** (verify 14/14; both existing rows got their own id). Do NOT run it again (its guard refuses anyway). Why the order mattered: the r104 apps work the same before and after it (the DEFAULT gives an r104 insert an id), but an r105 phone on a server without the column refuses to sync (naming the SQL, writing nothing). Check with the read-only `r105-verify.sql` (14 checks). Rollback: revert the apps to r104 FIRST, then `r105-rollback.sql`. |
| `sql/b5-1-lock-ap-products.sql`, `b5-1-verify.sql`, `b5-1-rollback.sql` | **B5.1: `ap_products` deny all** (§3). One transaction: drops its one allow-all policy and REVOKEs ALL (TRUNCATE, and MAINTAIN on Postgres 17+, included) from `anon` and `authenticated`. No policy is added, so no login reaches it, the owner's included. RLS stays on, and the 10 stale rows stay. The guard refuses unless the table is exactly as B1 recorded it, which is the state the rollback restores. The file proves the lock before it commits. Written and harness-tested 14 Dec 2026 (117/117, 13/13 mutants). **Applied live and verified 15 Dec 2026** (as committed in `b837b70`): "B5.1 ap_products locked" (10 rows kept, 0 policies, RLS on, no privileges for `anon` or `authenticated`), verify all 14 checks ok, the publishable key alone `401` / `42501` (before: `200` and 10 rows), and the desktop and phone checks passed. Do NOT run it again (its guard refuses anyway). Re-check with the read-only `b5-1-verify.sql`. Rollback: `b5-1-rollback.sql`. `b1-verify.sql` now reports checks 21 and 23 as changed: that is B5.1, by design. No app change: nothing reads or writes the table (census in `docs/auth-design.md` §4 "B5.1"). |
| `sql/b5-2-lock-ap-batches.sql`, `b5-2-verify.sql`, `b5-2-rollback.sql` | **B5.2: `ap_batches` owner only** (§3), the first B5 step that adds a policy. One transaction: drops its allow-all policy, REVOKEs ALL from `anon` (TRUNCATE and MAINTAIN included), leaves `authenticated` only SELECT, INSERT and UPDATE (what the desktop uses; DELETE, TRUNCATE, REFERENCES, TRIGGER and MAINTAIN revoked), and adds one policy, `ap_batches_owner_only` (FOR ALL TO authenticated, `(select private.is_owner())`). A signed-in non-owner sees an empty list and cannot save (403, never a sign-out). The guard refuses unless the table is exactly as B1 recorded it, `private.is_owner()` is there and runnable by `authenticated`, and at least one login is owner. The file proves the result before it commits. Written and harness-tested 15 Dec 2026 (201/201, 24/24 mutants). **Applied live and verified 15 Dec 2026** (as committed in `facab85`): "B5.2 ap_batches locked" (0 rows, the owner-only policy, RLS on, nothing for `anon`), verify all 18 checks ok, the publishable key alone `401` / `42501` (before: `200 []`). Do NOT run it again (its guard refuses anyway). Live check L2 (the owner's save) first found that Save batch had never saved, a pre-existing bug that B5.2 did not cause. r106 fixed it, and L2 passed on r106 the same day (row 1 created, `[]`). Re-check with the read-only `b5-2-verify.sql`; rollback: `b5-2-rollback.sql`. No B5.2 app change: only the desktop uses the table, always signed in (census in `docs/auth-design.md` §4 "B5.2"). |
| `sql/b5-3-lock-ap-master-products.sql`, `b5-3-verify.sql`, `b5-3-rollback.sql` | **B5.3: `ap_master_products` read by staff, written by the owner** (§3). One transaction: drops its allow-all policy, REVOKEs ALL from `anon` (TRUNCATE and MAINTAIN included), leaves `authenticated` only SELECT, INSERT and UPDATE (DELETE, TRUNCATE, REFERENCES, TRIGGER and MAINTAIN revoked), and adds three policies, all TO authenticated: `ap_master_products_staff_read` (SELECT, `(select private.is_staff())`), `ap_master_products_owner_insert` (INSERT, `is_owner()`) and `ap_master_products_owner_update` (UPDATE, `is_owner()`). No DELETE policy. An auditor reads it and every master save is refused (403: a console warning, the change stays venue-only; §6 note 3, decided 15 Dec 2026). A client member or a login with no profile reads an empty list. The guard refuses unless the table is exactly as B1 recorded it, both helpers are there and runnable by `authenticated`, and at least one login is owner. The file proves the result before it commits. Written and harness-tested 15 Dec 2026 (267/267, 33/33 mutants). **Applied live and verified 15 Dec 2026** (as committed in `0cef1c8`): "B5.3 ap_master_products locked" (66 rows, the three policies, RLS on), verify all 21 checks ok, the publishable key alone `401` / `42501` (before: `200`), and live checks L1–L4 passed (L2: the owner's re-save answered `200` and changed nothing). Do NOT run it again (its guard refuses anyway). Re-check with the read-only `b5-3-verify.sql`; rollback: `b5-3-rollback.sql`. `b5-2-verify.sql` now fails checks 22, 23 and 24: that is B5.3, by design. Every app request in the harness came from the real code of desktop r106 and phone r105. No app change (census in `docs/auth-design.md` §4 "B5.3"). |
| `sql/b5-4-lock-ap-mobile-counts.sql`, `b5-4-verify.sql`, `b5-4-rollback.sql` | **B5.4: `ap_mobile_counts` per venue** (§3, as amended by Jeremy 16 Dec 2026: no DELETE, and an update must leave the count tagged). One transaction: drops its allow-all policy `allow all`, REVOKEs ALL from `anon` (TRUNCATE and MAINTAIN included), leaves `authenticated` only SELECT, INSERT and UPDATE (DELETE, TRUNCATE, REFERENCES, TRIGGER and MAINTAIN revoked), and adds three policies, all TO authenticated: `ap_mobile_counts_venue_read` (SELECT, `private.can_work(client_slug)`), `ap_mobile_counts_venue_insert` (INSERT, `client_slug is not null and private.can_work(client_slug)`) and `ap_mobile_counts_venue_update` (UPDATE: USING `can_work`, WITH CHECK `client_slug is not null and can_work`). No DELETE policy. The owner syncs and imports every venue's counts, and an auditor only their own venue's. Anyone else is refused 403 (the phone keeps the count) and their Import by code answers "not found". A venue delete still untags that venue's counts: the foreign key does it, and row security does not apply to it. The guard refuses unless the table is exactly as B1 recorded it, `client_slug` has B1's foreign key, `count_id` is there (r105), `private.can_work` is there and runnable by `authenticated`, and at least one login is owner. The file proves the result before it commits. Written and harness-tested 16 Dec 2026 (357/357, 44/44 mutants), with every request from the real code of phone r105 and desktop r106. **Applied live and verified 16 Dec 2026** (as committed in `2fab406`): "B5.4 ap_mobile_counts locked" (2 rows, 0 untagged, the three policies, RLS on), verify all 21 checks ok, the publishable key alone `401` / `42501` (before: `200`, both rows), and live checks L1–L3 passed (L2: the owner's read and unchanged re-save through the policies answered `200`). **L4 (a phone sync) is pending**, on Jeremy's next real Accept & sync. Do NOT run it again (its guard refuses anyway). Re-check with the read-only `b5-4-verify.sql`. `b5-3-verify.sql` now fails checks 23–25 and `r105-verify.sql` checks 21–22: that is B5.4, by design. Rollback: `b5-4-rollback.sql`. No app change (census in `docs/auth-design.md` §4 "B5.4"). |
| `sql/b5-5-lock-ap-audit-sessions.sql`, `b5-5-verify.sql`, `b5-5-rollback.sql` | **B5.5: `ap_audit_sessions` per venue** (§3, as amended by Jeremy 16 Dec 2026: no DELETE, every save tagged, a period keeps its venue). One transaction: drops its allow-all policy `public_all`, REVOKEs ALL from `anon` (TRUNCATE and MAINTAIN included), leaves `authenticated` only SELECT, INSERT and UPDATE, and adds three policies, all TO authenticated: `ap_audit_sessions_venue_read` (SELECT, `private.can_work(client_slug)`), `ap_audit_sessions_venue_insert` (INSERT, `client_slug is not null and private.can_work(client_slug)`) and `ap_audit_sessions_venue_update` (UPDATE: USING `can_work`, WITH CHECK `client_slug is not null and can_work`). No DELETE policy. Plus a trigger, `ap_audit_sessions_keep_venue` (BEFORE UPDATE, FOR EACH ROW), and its function `private.ap_audit_sessions_keep_venue()` (SECURITY INVOKER, empty `search_path`, callable by no role): any update that changes `client_slug` is refused, **in the Table Editor and SQL Editor too**, so a deliberate move needs the trigger disabled by hand (steps in `docs/auth-design.md` §4 "B5.5"). The owner loads and saves every venue's periods, an auditor only their own venue's; anyone else loads none and every save is refused 403. **Between B5.5 and B5.6 no login but the owner's could be invited** (the pre-invite gate): a refused period save's red banner was usually cleared by the venue save that landed after it, while `ap_clients` was open. B5.6 closed that on 18 Dec 2026, and the item came off the gate. The guard refuses unless the table is exactly as B1 recorded it, has no trigger, `client_slug` is `text`, `UNIQUE (session_id)` is there, `private.can_work` is there and runnable by `authenticated`, and at least one login is owner. The file proves the result before it commits. Written and harness-tested 16 Dec 2026 (1160/1160 checks, 61/61 mutants), with the whole desktop r106 booted and all 17 save sites driven through real code. **Applied live and verified 16 Dec 2026** (as committed in `bd3caff`): "B5.5 ap_audit_sessions locked" (3 rows, 0 untagged, the three policies, the trigger), verify all 23 checks ok, the publishable key alone `401` / `42501` (before: `200`, all 3 periods), and live checks L1–L3 passed (L2: the owner's unchanged re-save through the policies and the trigger answered `200`). **The first new period through the lock is pending**, on Jeremy's next real roll over. Do NOT run it again (its guard refuses anyway). Re-check with the read-only `b5-5-verify.sql`. After it, `b5-4-verify.sql` fails checks 24–26 and `b1-verify.sql` also checks 5, 7 and 31: by design (corrected 16 Dec 2026 in B5.6; this said check 5 only). Rollback: `b5-5-rollback.sql` (the trigger and function go too). No app change. |
| `sql/b5-6-lock-ap-clients.sql`, `b5-6-verify.sql`, `b5-6-rollback.sql` | **B5.6: `ap_clients` per venue, the last B5 step** (§3, with Jeremy's decisions of 16 Dec 2026: a client member reads nothing, an auditor reads and edits the whole record, site info included, and a venue keeps its slug). One transaction: drops its allow-all policy `public_all`, REVOKEs ALL from `anon` (TRUNCATE and MAINTAIN included), leaves `authenticated` SELECT, INSERT, UPDATE and DELETE (TRUNCATE, REFERENCES, TRIGGER and MAINTAIN revoked), and adds four policies, all TO authenticated: `ap_clients_venue_read` (SELECT, `private.can_work(slug)`), `ap_clients_owner_insert` (INSERT, `is_owner()`), `ap_clients_venue_update` (UPDATE: USING and WITH CHECK `can_work(slug)`) and `ap_clients_owner_delete` (DELETE, `is_owner()`). Plus a trigger, `ap_clients_keep_slug` (BEFORE UPDATE, FOR EACH ROW), and its function `private.ap_clients_keep_slug()` (SECURITY INVOKER, empty `search_path`, callable by no role): any update that changes `slug` is refused, **in the Table Editor and SQL Editor too** (a deliberate rename: `docs/auth-design.md` §4 "B5.6"). No app ever sends one. The owner loads, saves, adds and deletes every venue; an auditor loads and saves only their own; a client member or a login with no venue sees no venue on either app; an other-venue auditor's save of 1 Up changes no row. Nine request shapes (desktop r106 and phone r105, derived from the real code); the Worker never touches the table. The guard refuses unless the table is exactly as B1 recorded it, has no trigger, `slug` is `text` with `UNIQUE (slug)`, `can_work` and `is_owner` are there and runnable by `authenticated`, and at least one login is owner. The file proves the result before it commits. Written and harness-tested 16–18 Dec 2026 (619/619 checks, 70/70 mutants; the mutants found a NULL gap in the lock's own proof, fixed before it ran), with the whole desktop r106 booted and the phone's four readers and its product push lifted. **Applied live and verified 18 Dec 2026** (as committed in `38e99b7`): "B5.6 ap_clients locked" (1 row, the four policies, the trigger), verify all 25 checks ok, the publishable key alone `401` / `42501` on all eight tables (before: `200` and the full row on `ap_clients`), the venue's `data` unchanged (sha256 the same before the lock and after L2), and live checks L1–L4 passed. Do NOT run it again (its guard refuses anyway). Re-check with the read-only `b5-6-verify.sql` (25 checks). After it, `b5-5-verify.sql` fails checks 25–27, by design. Rollback: `b5-6-rollback.sql` (the trigger and function go too). No app change. |
| `sql/b6-1-default-privileges.sql`, `b6-1-verify.sql`, `b6-1-rollback.sql` | **B6.1: new tables, counters and functions start locked.** The B6 survey (18 Dec 2026) found that Supabase's default privileges give `anon` and `authenticated` ALL rights on every NEW table, sequence and function in `public`. One transaction, changing only the default privileges of `postgres` (the role the SQL Editor and the Table Editor run as): new tables, sequences and functions in `public` give `anon` and `authenticated` nothing, and new functions `postgres` makes in ANY schema are not runnable by PUBLIC (Postgres can switch that off only for all schemas at once). `service_role` keeps its defaults. `supabase_admin`'s defaults stay: the SQL Editor may not change them, and they cover only objects that role makes. **No existing object changes.** From then on a new table needs explicit grants to `authenticated`, RLS and policies (the B5 pattern) before any app can use it, and a new function that an app or the Worker calls needs `GRANT EXECUTE` to `authenticated`. The guard refuses unless the defaults are exactly what the survey found (printing what it found); the file proves the result before it commits, with a test table and functions it then removes. Written and harness-tested 19 Dec 2026 (114/114 checks, 24/24 mutants). **Applied live and verified 19 Dec 2026** (as committed in `e00b0a7`): "B6.1 new objects start locked" (new tables, sequences and functions: anon none, authenticated none; PUBLIC none on new functions in all schemas), verify all 14 checks ok, the publishable key alone `401` on all eight tables. Supabase now shows a pre-run dialog, "creates a table without enabling RLS" (`b6_1_before`, the file's own temporary table, dropped at commit): choose **Run without RLS**, for the rollback too. Do NOT run it again (its guard refuses anyway). Re-check with the read-only `b6-1-verify.sql`; rollback: `b6-1-rollback.sql`. No older verify file reads default privileges. |
| `sql/p1-master-approved-fields.sql`, `p1-verify.sql`, `p1-rollback.sql` | **P1: `ap_master_products` keeps approved fields only** (pre-invite job 1, decided by Jeremy 28 Dec 2026). A BEFORE INSERT OR UPDATE trigger, `ap_master_products_approved_only`, and its function in `private` silently drop every key of `data` that is not on the list, on every write (the SQL Editor and a restored backup included); then every existing row is re-saved through it. Policies and grants stay B5.3's. The list is the same as `MASTER_FIELDS` in `index.html`: **change index.html, the function, `p1-verify.sql` and `b6-final-verify.sql` together**. Written and harness-tested 28 Dec 2026 (206/206, 46/46 mutants). **Applied live and verified 28 Dec 2026** (as committed in `db42d12`; about 17:05 NZDT, by the claude.ai chat, after Jeremy downloaded a backup): 66 rows, only the 17 approved fields left, their counts unchanged; `p1-verify.sql` all 10 checks ok, `b6-final-verify.sql` all 45. Its result row was not captured (a second Run click replaced it with the guard's "P1 NOT APPLIED … has probably been run already. Nothing was changed."); the live read and both verifies are the proof. Do NOT run it again (its guard refuses anyway). Re-check with the read-only `p1-verify.sql`. The rollback removes the trigger but does not bring the removed fields back: they are only in that backup. Details: `docs/auth-design.md` §4 "P1". |
| `sql/p3-updated-at.sql`, `p3-verify.sql`, `p3-rollback.sql` | **P3: every save stamps its row** (pre-invite job 3). One function, `private.ap_touch_updated_at()` (SECURITY INVOKER, empty `search_path`, callable by no role), and a BEFORE INSERT OR UPDATE trigger `<table>_touch` on `ap_clients`, `ap_audit_sessions`, `ap_batches` and `ap_master_products`: `updated_at` is the time of the save, always later than the stored one, whatever the save sent, in the SQL Editor too. Changes no stored row, policy or grant. The guard refuses unless the triggers are exactly B5.5's, B5.6's and P1's. Written and harness-tested 29 Dec 2026 (61/61). **Applied live and verified 30 Dec 2026, BEFORE r109 was pushed** (as committed in `6ccb45d`; about 04:15 NZDT, by the claude.ai chat): "P3 every save stamps its row" (the four `_touch` triggers, "unchanged"), `p3-verify.sql` all 7 checks ok, `b6-final-verify.sql` all 47. Do NOT run it again. Re-check with the read-only `p3-verify.sql`. r108 / r106 save the same with or without it; r109 without it behaves like r108 (it cannot see another device's save). After it, by design, `b5-5-verify.sql` also fails check 11, `b5-6-verify.sql` 11 and 24, `p1-verify.sql` 1 and 9. Undo: revert the apps to r108 / r106 first, then the rollback. |
| `sql/b6-final-verify.sql` | **Since 29 Dec 2026: 47 checks** (P3 changed or added 5, 7, 17, 19 and 29). **Run live 30 Dec 2026, after P3: all 47 checks ok** (sha256 `d2b471a9…`, by the claude.ai chat). **From 28 Dec 2026: 45 checks** (P1 added 17, 18, 27 and 28). **Run live 28 Dec 2026, after P1: all 45 checks ok** (sha256 `d53d4210…`, by the claude.ai chat). **B6: the whole security end state in one read-only run** (41 checks and a SUMMARY row when first run): the eight tables as B1 and B5.1–B5.6 left them, B1's six functions and the two trigger functions, B6.1's default privileges, Storage (the `Invoices` bucket private, only the four `service_role` policies on `storage.objects`), Realtime, extensions, login roles. Every expected value is copied from the verify file or survey that last confirmed it live; checks 42, 43, 44, 51 and 52 had not been read live by name or value before its first run, which confirmed them. It cannot see Auth's settings or the Worker. Written and harness-tested 20 Dec 2026 (72/72; 54 single changes, each failing exactly its own checks). **Run live 20 Dec 2026: all 41 checks ok** (as committed in `4f8be47`, sha256 `4853f6de…`; by the claude.ai chat, read-only). Afterwards only its comments changed (the not-yet-seen-live markers), no check. It replaces no step's own verify file; re-run it any time, it changes nothing. |
| `icon-512.png`, `README.md` | as named |

---

## Standing rules — every build
Each exists because skipping it once shipped a defect or a false claim.

1. **`node --check` every `<script>` block, plus brace balance** (above).
2. **Verify every line number yourself.** Every `:NNNN` here and in a prompt drifts on every
   build. Re-grep by name and READ the code first; never change anything you have not read.
3. **Snapshot the pre-change file before the first edit**, so the old build can run beside the new.
4. **Dual-build gate for anything near the compute path.** Boot both builds in two node `vm`
   contexts and diff the REAL `computeVariances` + `calculateReportData` over live rows: every
   period twice (as stored, and forced `reopened`), a **fresh deep clone per run**, and the field
   list **auto-derived** from the union of keys (a hand-listed set missed `varMl` in r86). Plus the
   **structural** check: extract the CRITICAL compute functions from both builds with the
   mode-stack scanner and compare byte-for-byte — an identical body cannot produce a different
   number.
5. **Prove negative claims by derivation** — "writes nothing else" is a whole-object diff whose
   changed-key set is derived (r96); a side effect is measured, not assumed (r92). Always include a
   **negative control**: a banner that always renders proves nothing.
6. **A red test may be the harness's fault; a green one may be vacuous.** Run the check against
   the pre-change build before believing a failure (r88); confirm the fixture reaches the path
   (r97). Never loosen an assertion until it passes. Never let a fallback in a diagnostic decide a
   field name (r99: `d.lines`, not `d.items`).
7. **Report before committing.** Every build ends with a report — what changed, what was measured,
   what was deliberately left out. Commit and push only when the prompt says to. Docs-only changes
   say so in the subject and do not bump `APP_VERSION`.
8. **Multi-line edit scripts go in a real `.py` file**, never a heredoc or `sed`, when the content
   holds backslash escapes (the r97 trap).
9. **Harnesses live in the scratchpad, never the repo.** Venue-data backups are never committed
   (public repo). **Never print a key value** into a transcript, doc, commit or artifact.

## Security — open items (Phase 4)
1. ~~Legacy keys still valid~~ — **DEAD, measured 2026-11-19** (key-rotation step 6 complete).
   The service-role key left the page in r100 and the anon key in r101. Both JWTs, taken from git
   history, are now refused by the live REST API: a `GET ap_clients` with the service-role key as
   `apikey` + `Bearer` → **401**; the publishable key as `apikey` with the service-role JWT as
   `Bearer` → **401**; the anon key as `apikey` + `Bearer` → **401**. The copies in git history and
   in cached pages are therefore inert. **Consequence:** any device still running r100 or earlier
   (desktop) or r90 (phone) now gets 401 on every request — a hard refresh or reopen fixes it; it
   is not a bug. Re-run the probe after any key change (statuses only, never a key value).
2. **A Storage signed URL is in git history. The link is dead; its token is not** (probed read-only
   16 Dec 2026). It is `Invoices/c_1775024388916/94681023.pdf`, in the history of
   `backup-pre-r18.json` (89 commits; r101 redacted it, and the file left the repo on 28 Dec 2026). The link answers
   `400` "Object not found" (`NoSuchKey`): the PDF is no longer in Storage. The token itself is still
   accepted (a junk token gets `InvalidJWT` instead) and expires only on 5 Jun 2036.
   **Decided by Jeremy, 16 Dec 2026: NEVER store a file at that exact path again.** The app stores an
   invoice's PDF at `<venue slug>/<invoice ref>.pdf` (`invoiceStorageRef`), so never upload or
   re-import an invoice with ref `94681023` for 1 Up: a file there would reopen the old public link
   until 2036. Revoking the token would mean changing Storage's URL-signing key, which would also
   break every stored invoice link. It was pre-reset test data (see the 2026-07-24 wipe).
3. ~~GitHub token: was the old one REVOKED?~~ — **closed 20 Dec 2026: no personal access token
   exists.** Checked by the claude.ai chat on GitHub (Settings → Developer settings): no classic and
   no fine-grained personal access tokens on `JeremyAIBUID`, so the PAT that once sat in plaintext in
   the remote URL (`https://<token>@github.com/…`, in `.git/config`) is revoked. Measured 2026-11-19:
   the remote is SSH (`git@github.com:JeremyAIBUID/auditpro.git`), the r101 push authenticated over
   SSH, and no token-shaped string remains in `.git/config`, `~/.gitconfig` or any
   `insteadOf`/credential setting (`~/.git-credentials` does not exist; the only helper is Git for
   Windows' default `manager`). Also seen 20 Dec: one SSH key, "Sculp laptop" (in use, keep), and
   four authorized OAuth apps (github.com/settings/applications): Cloudflare, the only one used (within
   the last 2 weeks; keep), and Git Credential Manager, GitHub Desktop and Supabase, all three never
   used. **Those three were revoked 21 Dec 2026** (about 05:30 NZDT, by the claude.ai chat with
   Jeremy's approval; each confirmed "…has been revoked from your account"). Only Cloudflare remains
   ("You have granted 1 application access"). Revoking Supabase removed only GitHub sign-in to
   Supabase; the Supabase account and project are unaffected. The SSH key is unchanged. Still never
   echo a remote URL unredacted into a transcript or an artifact.
4. ~~The Worker has no caller auth~~ — **closed 10 Dec 2026: B4 is live with `AUTH_MODE=enforce`**
   (`docs/auth-design.md` §7). Until then anyone with its URL (in the page source) could spend the
   Anthropic credits and write ≤10 MB PDFs into `Invoices/<slug>/`, including overwriting an
   invoice's PDF. Now only a signed-in owner or auditor (`ap_is_staff()`) reaches Anthropic, and an
   upload needs `ap_can_work` for that venue (`ALLOWED_SLUGS` still narrows the folder). A request
   with no login gets `401 auth_required` (probed 14 Dec 2026; nothing reached Anthropic or Storage).
   An expired token gets `401` + `{"error":"token_expired"}`, the only 401 r102 refreshes and
   retries. The phone never calls the Worker. The upload still upserts, so a login allowed to work
   on a venue can replace that venue's PDFs.
5. ~~Delete the `Invoices` bucket's two "allow public access" policies~~ — **done** (reported by
   Jeremy 2026-11-19, with a real upload and the old links both verified working afterwards).
   The B6 survey (18 Dec 2026) confirmed it: `storage.objects` has only four policies, all for
   `service_role`, so no browser login can list, read, write or delete a file; only the Worker can.
6. ~~Public sign-up was ON~~ — **turned off 18 Dec 2026** (B6, by the claude.ai chat: Authentication
   → "Allow new users to sign up" off; `/auth/v1/settings` now answers `disable_signup: true`, and
   email confirmation stays on). Until then anyone could make a login. It reached nothing (no profile,
   so B5's policies and the Worker refuse it), and the only login is still the owner's. New logins are
   made by the owner in the dashboard.
7. ~~A second Worker, `audit-proxy`, was still deployed~~ — **deleted 18 Dec 2026** (about 06:28 NZDT,
   by the claude.ai chat through the Cloudflare API, `200`). An old relay from April with no login
   check and CORS `*`, never called by anything in the repo; it had no bindings or secrets, so it could
   not spend. The account now holds only `auditpro-proxi`, its bindings intact.
8. **Leaked-password protection is Pro only: warning accepted on Free** (Jeremy, 19 Dec 2026). The
   Security Advisor's WARN stays. Instead the minimum password length was raised from 6 to 12 on
   19 Dec 2026 (by the claude.ai chat, with Jeremy's approval; re-read as 12). It applies to
   passwords set from then on; existing passwords are unaffected.
9. ~~Two-factor sign-in on the owner's accounts~~ — **done for all four, 28 Dec 2026** (by Jeremy):
   GitHub and Supabase since 20 Dec 2026, Cloudflare and Anthropic recorded 28 Dec 2026. The Anthropic
   Console has no password or 2FA setting of its own (sign-in is via Google or an email link), so
   Jeremy turned on Claude two-step verification (claude.ai → Settings → Account; it also applies to
   Console sign-in) and secured the account he signs in with. Keep all four on: these accounts can
   change the code, the database, the Worker and the AI spend, and none of the app's own checks
   protects them.

## Backlog
Small jobs, done by hand. Remove an item once it is done and checked.
1. **Make the repo private, later. No action now.** Jeremy decided on 16 Dec 2026 that the repo
   stays PUBLIC for now. GitHub Free turns off Pages for a private repo, which would take both apps
   offline. The plan is to upgrade to GitHub Pro first, then switch the repo to private; Pages keeps
   working on Pro. Until then every public-repo rule stands: no venue-data backups and no key values
   in the repo. Going private later will not unpublish what was already public: existing clones and
   forks keep the history (Security item 2).
2. **The overwrite job, with `updated_at`: live 30 Dec 2026, live checks pending** (P3; `docs/auth-design.md` §4 "P3").
   Remove this item once r109's last live check (3) has passed.
---

## Supabase Schema
| Table | Purpose | Key columns |
|-------|---------|-------------|
| `ap_clients` | All venue data. 1 row (16 Dec 2026), id 5, 1 Up. Nothing renames a slug, and no app upserts it. **Since B5.6 (live 18 Dec 2026):** read and save `can_work(slug)`, add and delete `is_owner()`, a client member reads nothing, and a trigger refuses any change of `slug`, in the SQL Editor too | `id` (PK), `slug` (unique; every save is `PATCH ?slug=eq.`), `data` (JSONB), `updated_at` (since P3, live 30 Dec 2026, a trigger sets it on every save; before that it had not moved since 8 May 2026) |
| `ap_master_products` | Shared product catalogue (density source of truth). 66 rows (15 Dec 2026). **Since B5.3 (live 15 Dec 2026): read by staff (owner + auditors), written by the owner only**. **Since P1 (live 28 Dec 2026): a trigger keeps approved fields only, so no prices or suppliers** | `id` (PK), `slug` (unique; every save upserts on it), `data` (JSONB), `updated_at` |
| `ap_audit_sessions` | Audit periods, one row per session (3 rows, 16 Dec 2026, all 1 Up's). Desktop only: the load, the backup, and `dbSaveSession`'s insert-or-update from 17 places. **Since B5.5 (live 16 Dec 2026): per venue (`can_work(client_slug)`), no DELETE, every save tagged, and a trigger that refuses any change of `client_slug`, in the SQL Editor too** | `id` (PK), `session_id` (unique; every save upserts on it), `client_slug`, `data` (JSONB), `updated_at` |
| `ap_mobile_counts` | Mobile → desktop count handoff. 2 rows (15 Dec 2026), both 1 Up's. **Since B5.4 (live 16 Dec 2026): per venue (`can_work(client_slug)`), no DELETE through the API, and an update must leave the count tagged** | `code` (unique), `count_id` (r105: uuid, unique, the count's identity), `client_slug`, `client`, `csv_data`, `lines` |
| `ap_batches` | Cocktail batches: ONE row, `id` 1, whose `data` is the whole list (saved whole by `dbSaveBatches`). Desktop only; nothing computes from it. Until r106 no save ever landed (`on_conflict=slug` on a table with no slug: 400 `42703`); since 15 Dec 2026 (B5.2's check L2) row 1 exists, holding `[]`. **Owner only since B5.2 (live 15 Dec 2026)** | `id`, `data` (JSONB), `updated_at` |
| `ap_products` | **legacy/unused**: no live code reads or writes it (the desktop stopped 9 May 2026, the phone 19 May). It appears only in the bootstrap SQL string. Holds 10 stale rows (Apr–May 2026). **Locked by B5.1 (deny all), live 15 Dec 2026:** no API key or login reaches it, the owner's included; the Table Editor still shows it. **Kept locked, not dropped** (decided by Jeremy, 19 Dec 2026, B6) |

Invoice PDFs live in Supabase **Storage**, private bucket `Invoices`, path
`{clientSlug}/{invoiceRef}.pdf`, served via 10-year signed URLs (`uploadInvoicePDF()`).

**Publishable key (r101):** `sb_publishable_…`, public by design — requests made with it run as the
anon role, so RLS is unchanged — but deliberately NOT reproduced in this file, because copies drift.
- **Exactly ONE copy per app:** `SUPABASE_CONFIG.key` in `index.html`, `SUPABASE_KEY` in
  `mobile.html` / `mobile2.html`. The two must be equal.
- **Desktop (r102): the key goes in `apikey` ONLY; the bearer is the signed-in user's token** — see
  "Sign-in (r102 / B3a)" below. The publishable key is never a bearer on desktop, not even on
  supabase-js's own token requests (`authFetch` strips it).
- **Mobile (r104): the same rule as desktop.** The key goes in `apikey` only; the bearer is the
  signed-in login's token (`sbHeaders`), or no request is sent. See "Sign-in on the phone (r104 / B3b)".
  Until r104 the phone sent the key as BOTH `apikey` and `Bearer`. Supabase accepts that only when
  the two are equal (measured r101: a wrong one is `401 Invalid API key`), so a phone still on r101
  keeps working until B5 locks the tables.
- **Never give a function its own copy of the URL or key.** `importByCode` had one until r101, and
  it would have failed on the day the anon key was switched off.
- `importByCode` checks the answer since r102 (a refused lookup says so). Mobile
  `loadProductsFromSupabase` reports every failure since r104 (it was silent four ways).

**RLS note:** no service-role or secret key is in any app file since r100 (the Worker holds
`SUPABASE_SECRET_KEY`). RLS blocks SQL-Editor updates, so a direct write needs a key from the
dashboard sent with curl from a terminal — a `sb_secret_` key is **refused from a browser**. Never
paste a key into docs or scratch files. **PATCH returns 204 even when RLS blocks the write — always
verify with a GET after.**

**Upsert pattern** (`ap_clients` shown; `on_conflict` names each table's OWN key, or is left out for a table that merges on its primary key; pitfall 5):
```javascript
fetch(`${SUPABASE_URL}/rest/v1/ap_clients?on_conflict=slug`, {
  method: 'POST',
  headers: { 'Prefer': 'resolution=merge-duplicates,return=minimal', ... },
  body: JSON.stringify({ slug, data: client })
})
```

**Windows repair-script traps** (hit during the density repair): Python-written shell files get
`\r\n` line endings that break `while read` → curl loops, and Python's default cp1252 chokes on
the UTF-8 product names. Write the JSON body to a file with `encoding='utf-8'` and post it with
`curl --data-binary @file`.

---

## Active Client
| Field | Value |
|-------|-------|
| Name | 1 Up Sports Bar |
| Slug | `c_1775024388916` |
| Supabase row | id = 5 |

All test periods/counts were **wiped on 2026-07-24** (client JSON + `ap_audit_sessions` +
`ap_mobile_counts`) ahead of the first live audit. The catalogue, recipes and
`_salesBlacklist` were preserved.

**Client data structure (`ap_clients.data`):**
```javascript
{
  id, name, city, type, color, initials, contact,
  products: [...],        // Product catalogue — per-venue source of truth
  deliveries: [...],      // FLAT GLOBAL invoice list, each stamped with d.periodId
  invoiceArchive: [...],  // Deleted invoices, available for re-import
  auditSessions: [...],   // Audit PERIODS — see Audit Period Lifecycle below
  suppliers: [...],
  recipes: {...},         // POS item → ingredient recipes (recipe-aware sales depletion)
  sales: {...},           // Sales data by product name
  wasteRows: [...],
  importedCounts: [...],  // { code, at, lines } — mobile codes already imported (r45)
  _salesBlacklist: { cats: [], products: [] },  // POS lines/cats never matched to a product
                          // NB an OBJECT, not an array (measured r99) — `.length` on it is undefined
  lastAudit: '…',
}
```

---

## Architecture

### Desktop (`index.html`)
- Single HTML file, dark theme (`#0d0f12`), 5 `<script>` blocks (4 external — qrcodejs,
  html2canvas, jsPDF, and since r102 supabase-js for sign-in — plus the one inline app script)
- **Sign-in first (r102):** with no stored login, the sign-in card shows and nothing loads
- Fonts: DM Serif Display, Syne, DM Mono
- State: `let clients = []`, `let activeClient = null`, `let viewedPeriodId = null`
- Pages (`#page-*` divs): overview, dashboard, stocktake, purchases, sales, variances,
  insights, products, reports, suppliers, finalise, clientinfo
  (plus `page-waste`, permanently `display:none!important` — dead)
- AI features (invoice parsing, auditor commentary, insights) call the Cloudflare Worker
  proxy with model `claude-sonnet-4-6`. Four call sites; each carries a comment to update the
  model id when deprecated.

### Mobile (`mobile.html` = `mobile2.html`)
- Separate single-file PWA, 3 `<script>` blocks since r104 (the version check, supabase-js for sign-in, the app)
- **Signs in once per device (r104)** — see "Sign-in on the phone (r104 / B3b)". Counting never needs a login or signal.
- State: `let session = { code, countId, client, clientId, counts: {} }` (`countId`: r105), persisted per venue to
  `localStorage['auditpro_mobile_v1_<clientId>']` (`venueStorageKey`; `clientId` is the server slug)
- Counts are keyed by **area**; every capture pushes its **own line**
  (`{ name, cat, qty, unit, method }`) so each can be re-checked or removed individually.
  Desktop sums per product at import.
- PRODUCTS loaded from `ap_clients.data.products` on connect; density merged from
  `ap_master_products`
- Count screen has three **display toggles** (not screens): Scan / Search / Weigh
- BLE scale via `navigator.bluetooth` (Etekcity ENS-L221S protocol decode) → `#scale-reading`

### Mobile → Desktop handoff
Mobile `acceptAndSync()` builds a CSV and pushes it to `ap_mobile_counts` under a session code
(`AP-####`); desktop `importByCode()` fetches it (r105: only THIS venue's counts) and stages the rows.
**Since r104 every count carries `client_slug`** (the server slug). Nothing is ever deleted (r101
deleted any venue's count holding the code, then posted). Desktop Reject only clears the staged rows;
the server row stays.

**The code is what a person types; `count_id` is the count's identity (r105).** A write is never
filtered on code alone.
- The phone gives every count a `count_id` (a uuid, `newCountId`) when it starts (`startNewCount`:
  new code + new id), saved beside the code (`session.countId`) until **Reset for next audit**, which
  starts a new code AND a new id. A count saved by r104 has no id; it gets a new one, so its first
  sync cannot claim the old code's row.
- `pushCountToSupabase`: INSERT with `count_id`. On a duplicate (409 / 23505), a PATCH filtered on
  **`count_id` + this venue's slug**. One row back = this count's own earlier sync, updated. Zero
  rows, or a duplicate on the PATCH = the code belongs to ANOTHER count (an older one, or another
  phone's): it is never touched, a phone-made code is replaced by a fresh one shown on screen, and a
  code typed from the desktop (`syncWithCode`) is refused and the phone's own code restored.
- A server without the column (r105's SQL not run) answers PGRST204 / 42703 → `'notready'`: nothing
  written, the SQL named, the count kept.
- **Fixed by r105:** until then (found live 9 Dec 2026) a reused code overwrote the older count: a
  1-line test replaced AP-3128's 78-line 21 Aug count, already imported into period seq 1, and the
  desktop's re-import replaced that code's `importedCounts` record. The August CSV is gone; its figures
  are period seq 1's closing. An r104 phone can still do this until it reloads onto r105.
- **Desktop import history (r105):** `markCountImported` APPENDS `{ code, at, lines, countId,
  syncedAt }`, never replaces. A code or `count_id` imported before (`priorCountImports`) is imported
  again only after a confirm (`reimportConfirmText`) naming each earlier import (when, lines, same or a
  DIFFERENT count) and what the server holds now. Cancel changes nothing.
- Details: `docs/auth-design.md` §4, `docs/build-history.md` (r105).

```
Client,<venue>
ClientId,<id>
SessionCode,<code>
(blank)
Product,Category,Area,Quantity,Unit,Method
```

**Weighed lines carry NET GRAMS** in `Quantity` (tare already subtracted on the phone), with
`Unit` = `g` and `Method` = `weight`. Variance converts `net_g / density` per product —
**never re-subtract `tareG`.** (Some older spec text says "gross"; the code says net, and the
code is right.)

---

## Audit Period Lifecycle

`c.auditSessions[]` is an ordered chain of **periods**. This is the core domain model — read
this section before touching variance, finalise, invoices, or anything period-shaped.

### Session shape
```javascript
{
  id, seq,                  // seq drives ordering (compareSessions: seq → openDate → id)
  prevId, nextId,           // explicit chain links (legacy chains may lack these)
  label, status,
  openDate, closeDate, periodDays,
  opening: {},              // deep copy of the PRIOR period's closing
  purchases: {},            // FROZEN resolved purchases once closed
  sales: {}, salesRows: [],
  closing: {},              // { productName: { qty, unit, … } } — countToUnits reads this
  varRows: [], overallVariancePct,
  amendments: [],           // audit trail of closing-count edits (r66)
  reclosedAt, _preReopen,
}
```

### Statuses
| Status | Meaning |
|--------|---------|
| `open` | Accepting counts. This is where imports, counts, sales and invoices land. |
| `finalised` | Reviewed, variance frozen — but still the **current** period, so re-runnable. |
| `rolledover` | Closed **and** succeeded by a newer period. **Locked history.** |
| `reopened` | A `rolledover` period temporarily unlocked for amendment (r62). |

`isClosedSession(s)` ⇒ `finalised || rolledover`. **`reopened` deliberately sits OUTSIDE it** —
that single fact is what re-enables the invoice guards and the live-variance branch for the
reopened period, while every other closed period stays locked.

### Active vs viewed period (r60)
- **`currentSession(c)` — the ACTIVE period. All WRITES go here.** Deterministic pick:
  the `open` session → else the highest-seq non-`rolledover` → else the highest-seq.
  (This replaced an old "last array element" heuristic; do not reintroduce it.)
- **`viewedSession(c)` — the period the DISPLAY is showing. Reads only.** Resolves
  `viewedPeriodId`, falling back to `currentSession()` when unpinned or when the pinned id no
  longer resolves. **Nothing in a write path may read `viewedPeriodId`.**
- The top-bar period dropdown pins `viewedPeriodId`; rollover and client-switch reset it to
  `null`. The selector only appears once closed (or reopened) history exists.

### Per-period data isolation
`computeVariances(client, session = null)` takes an **explicit session**; unspecified means
`currentSession()`.
- **LIVE** (`open` / `reopened`) → merges the period's **scoped** deliveries.
- **CLOSED** (`finalised` / `rolledover`) → reads **only** its frozen `sess.purchases`
  snapshot, so a later invoice edit can never retroactively move locked history.

`freezeSessionSnapshot(c, sess)` writes that snapshot: overall variance %, the deep-cloned
resolved `purchases`, and `varRows`. It **must be called while the session still computes
live** (status still `open`/`reopened`), then the status flips — mirror this ordering in any
new close path.

### Rollover chain
`rolloverPeriod()` (the older docs call this `finalisePeriodAndRollover()` — that name has
never existed in the code):
1. Requires a `finalised` current period, and **no** period left in `reopened` state.
2. `cur.status = 'rolledover'`.
3. Creates the new `open` period with `opening = JSON.parse(JSON.stringify(cur.closing))` —
   a **deep** copy, never shared count entries. Sets `newSess.prevId = cur.id` and
   `cur.nextId = newSess.id` so the chain walks both ways.
4. Resets `viewedPeriodId = null`, clears staged counts, lands on Stocktake.

### Period-scoped deliveries (r59)
`c.deliveries` is a **flat global list**. New deliveries are stamped `d.periodId` at three
creation sites. `resolveDeliveryPeriod(c, d)` attributes any delivery deterministically:
1. explicit `d.periodId` naming a real session;
2. **ref-match** — the session whose `purchases[*].invoiceRef` equals `d.r` (most reliable,
   survives rollover);
3. **date** — the latest period opened on/before the invoice date (`parseFlexDate` only
   resolves when a **year** is present);
4. otherwise the **earliest** period — never the current one.

`currentDeliveries(c)` is **dead** (zero call sites). `deliveriesForSession(c, sess)` is the
live one, used by variance, purchase KPIs and the grouped history table.

### Closed-period immutability (r61)
Invoice delete/edit is **blocked** for locked periods; purge and delete touch open sessions
only. One invoice reference (`invRef`) is stamped on both the delivery `r` and the session's
`invoiceRef` so a "ghost purchase" can't survive a delete. `deleteInvoice()` now
`dbSaveSession()`s. To change anything in locked history you must **reopen**.

### Reopen — a contiguous block, oldest-first re-close (r62 / r64)
- `eligibleReopenSession(c)` returns the ONE session reopenable next, walking a **contiguous
  block backwards** from the newest closed period, unlimited depth: nothing reopened → the
  highest-seq `rolledover`; otherwise → the immediate predecessor of the **oldest** reopened.
  Driven by `seq`; `prevId` is a defensive cross-check only (legacy chains may lack it).
- A reopened period is **never** the active period, so new counts/imports/sales are unaffected.
- **Re-close is enforced oldest-first** — gated on three UI surfaces with waiting messages.
- Reopen/re-close live on the **Finalise page** (r63), driven by `viewedSession`.

### Forward cascade on re-close (r65)
`recloseReopenedPeriod()` re-freezes the oldest reopened period, flips it to `rolledover`,
stamps `reclosedAt`, then cascades **exactly one hop**: the successor (`nextId` → seq fallback)
**inherits the corrected closing as its `opening`**, and is re-frozen only if
`isClosedSession(succ)`. It **never touches `succ.closing`** — that is a real physical count.
Deeper periods update as the user unwinds the block oldest-first.

### Amend a closing count (r66 — lifecycle complete)
`openAmendClosing(productName)` — a ✏️ on the variance row — edits one product's closing figure
on a `reopened` period. This is what turns the r65 cascade from a no-op into real forward
propagation.
- **Plain `{qty, unit}` entries ONLY.** Weighed entries (`weights[]` / `netWeightG` /
  `method:'weight'`) are **refused** so their per-vessel trail can't be destroyed by an
  ambiguous back-solve. Weighed amendment is deferred.
- A missing entry is created with a **base unit, never `'Cases'`** (or `countToUnits` would
  multiply by `caseSize` a second time).
- Every edit appends to `sess.amendments` (`{ product, oldUnits, newUnits, oldEntry, newEntry, ts }`).
- Status is re-checked at write time.

### Where a WRITE may land (r80)
`currentSession(c)` falls back to a **finalised** period so the DISPLAY has something to show. For
a WRITE that is silent data loss: a closed period computes from its frozen snapshot, so the write
never reaches variance, and r61 then refuses to let it be removed.

- **Every import/adjustment path targets `importTargetSession(c)`** → `{ session, reason }`:
  `'ok'` · `'none'` (no sessions — may bootstrap one) · `'closed'` (none open — **REFUSE**).
  `refuseWriteNoOpenPeriod(c, what)` (TRUE = stop) + `noOpenPeriodText()` are the ONE refusal.
- **`applyInvoiceToProducts` returns `false` ONLY when it refused** (success returns `undefined`);
  callers test `=== false`. The r86, r88 and r98 refusals all return `false` through it.
- **`rolloverPeriod()` takes `openDate` from the prior period's `closeDate`.** `#fin-next-date` is
  stored as `sess.nextDate` — planning only.
- `invoiceLockedPeriod(c, d)` lets `editInvoice()` refuse at OPEN time (`🔒 Locked`).
- **Patch a session in BOTH `ap_clients.data.auditSessions` and `ap_audit_sessions`** — the table
  copy overwrites the client copy at `dbLoadAll`.

---

## Product Object Structure
```javascript
{
  n: 'APPLETON ESTATE SIGNATURE BLEND',  // Primary name field (always use p.n||p.name)
  name: 'APPLETON ESTATE...',            // Duplicate — ALWAYS set both
  cat: 'Spirits',
  subcat: 'Rum',
  barcode: '5024576001303',
  barcodes: ['…','…'],    // Multi-barcode: any match scans (r44)
  caseBarcode: '…',       // Outer/case barcode — scanning it counts a CASE (r74)
  caseSize: 24,           // Units per case
  unitVol: 1000,          // ml per bottle/unit
  serveVol: 30,           // ml per serve
  tareG: 715,             // Empty vessel weight in grams
  fullG: 1662,            // Full vessel weight in grams
  density: '0.94',        // Liquid density (string) — MASTER is source of truth
  soldAs: 'Bottles',      // 'Bottles' | 'Cans' | 'Kegs' | 'Cases'
  costPrice: 0,
  sellPrice: 0,
  supplier: '',
  idealGP: 72,
  costHistory: [{ date, price, source, priceExGST }],
}
```

**Density values:** Spirits 0.9467 · Wine 0.9805 · Beer/Cider 1.014 · Liqueur 1.06

### Pack size — CONFIRMED, never decided (r84–r87)
Two live corruptions came from a guessed 12 (LINDAUER BRUT 200ml was a 4-pack; a reviewed invoice
line a 6-pack).

- **`validPackSize(raw)` is the ONE rule** — whole, > 0, ≤ 500 → the number, else **null** (never
  `''`/`NaN`). Byte-identical twins in `index.html` and `mobile.html`.
- **`resolvePackSize(stamped, catalogue, nameForParse)` → `{ cs, unknown }`** is the ONE
  precedence everywhere a case expands: **stamped on the line/entry → catalogue `caseSize` →
  parsed from the name → ×1 with `unknown: true`**. A malformed stored value falls THROUGH, never
  coerced (`parseInt('12.5')` is 12). **No `|| 12` remains** (r87): ×1 under-states visibly; 12
  over-stated silently. **Never infer `unknown` from `cs === 1`** — a pack of 1 is legal.
- `countToUnits(entry, prod, packOut)` — pass `{}` to get `.unknown`. An unexpanded case supplies
  QUANTITY but never a per-unit COST. The flag renders as amber `📦 ?` (cell, popover) and
  `Pack ?` (PDF); `PACK_UNKNOWN_TITLE` is the one wording.
- **Every path that can SELECT `Cases` confirms the size first:** the desktop count row's Pack cell
  (`readCountRow` reports `caseSize` only for a `Cases` row); `finaliseStocktake` **refuses** an
  unresolved `Cases` row and writes nothing; `saveProduct` refuses `soldAs:'Cases'` without a size;
  the review modal's size is **mandatory when the split box is ticked and visible**
  (`invRefuseUnconfirmedPack`); mobile **prompts** (`countUnitChanged` → `promptPackSize` →
  minimal-patch `savePackSize`) instead of disabling Cases — refusing on the guarded surface only
  pushes the work to an unguarded one.
- **`finaliseStocktake` expands `Cases` to base units and RELABELS the entry**, leaving provenance
  (`_caseSize` / `_caseQty` / `_caseMixed`) that **nothing computes from**.
- **Case barcodes:** `unionBarcodes()` / `productBarcodes()` flatten `caseBarcode` into the match
  set, so `barcodeMatchKind()` (both files) must test `caseBarcode` **explicitly and FIRST** or a
  carton books one unit.
- Money is invariant under pack size only where the size RESOLVES (`qty × cs` up, `cost ÷ cs`
  down). r87 does not rewrite history: September's frozen `purchases` still holds the old guessed
  12 for `CHURCH ROAD CHARDONNAY`.

---

## Cost pricing — bulk grid and completeness gate (r96 / r97)
- **The bulk grid (Products → `$ Bulk cost pricing`) writes exactly FOUR fields, in place:**
  `costPrice`, `costPriceExGST` (`price / 1.15`), `cost` (display mirror), `costHistory`. It
  **never** rebuilds a product or routes through `saveProduct` (which rebuilds the whole object
  from the modal DOM and erases anything unpopulated). No master write. One PATCH.
- `applyBulkCostPrice(prod, price)` is the ONE write, change-gated (a no-op appends no history),
  stamped `BULK_PRICE_SOURCE = 'bulk price edit'`.
- **A blank box is not $0.00** (`BP_BLANK_MEANS_TEXT`): blank → unchanged; **a typed 0 is
  REFUSED**; junk/negatives refused by name. The box is `type="text"` — a number input turns junk
  into `''`, which reads as "unchanged". One bad row refuses the whole batch. The draft map
  `_bpDraft` (keyed by NAME) is the authority, not the DOM.
- **`noCostPrice: true` is a SILENCER, not a value (r97)** — set only by a deliberate tick
  (`#pf-nocost`, or the grid's tick via `applyNoCostFlag`). Read ONLY by `productHasNoCostPrice`
  (the finalise/rollover prompts and `needsInfoAlert`), never by anything that computes a number.
  Clearing deletes the key.
- **Resolve counted stock through `countToUnits`, NEVER `entry.qty`** — weighed spirits are stored
  `{qty: 0, netWeightG: 798}`; a `qty > 0` test missed 18 of 32 unpriced counted products.
- **Finalise WARNS, never blocks** (`#fin-unpriced-warn`, in the FIRST of the two identical
  `#finaliseModal` divs — the second is dead). **Rollover SOFT-BLOCKS** with a second confirm and
  never refuses.
- **Known, deliberately unfixed:** `saveProduct`'s new-product branch logs a
  `{price: 0, source: 'manual'}` `costHistory` entry from a blank form; most live products carry one.

---

## Backend failure and backup (r98 / r99)
The project auto-paused (free tier, ~a week idle); its hostname went NXDOMAIN and the app rendered
exactly like an empty account.

- **`DB.getResult` / `upsertResult` / `insertResult` / `patchResult` / `deleteResult` →
  `{ ok, rows, reason, status, error }`**; `reason` is `'ok'` (answered, rows may be `[]`) ·
  `'unreachable'` (fetch REJECTED — no HTTP at all) · `'http'` (non-2xx, status carried) ·
  `'notready'` · r102: `'signedout'` (refused LOCALLY, nothing sent) · `'norows'` (a WRITE that
  changed zero rows). `DB.get/upsert/delete` are back-compat wrappers. A failed or PARTIAL load
  makes `dbLoadAll` return false.
- **A write must PROVE it landed (r102).** Every write goes through `DB._write`: `Prefer:
  return=representation`, `select=<key column>` (`DB.keyCol`), and zero rows back = `'norows'` =
  failure. Under RLS a blocked UPDATE/DELETE answers `204`/`[]`, exactly like a success that changed
  nothing (measured live 25 Nov: a PATCH of a slug no row has → `200 []`; with r101's
  `return=minimal` → `204`, which r101 called saved). `insertResult` is a plain INSERT (no
  `on_conflict`): a duplicate key is a 409, never an overwrite.
- **`fetch` only REJECTS on network errors — always check `r.ok`.** Pre-r98 `dbSaveClient` said
  "✓ Saved" on every HTTP rejection.
- **Failures are PERSISTENT, never a 1.8 s toast:** `renderDbDownBanner` (`#db-down-banner`);
  `dbDownText(what)` is the one wording; since r108 the save list
  (`saveAndReport`, see "Saving") is the write-failure surface, and `reportWriteFailure` serves only
  `addClient` and Delete venue. Only `unreachable` flips `_dbDown` — an `http` failure means the
  server is alive. `refuseWriteBackendDown(what)` (TRUE = refused) guards 8 write entry points;
  reads stay usable. `_dbDown` is **never** inferred from `clients.length === 0`.
- **Mobile `loadProductsFromSupabase` reports every failure since r104.** Each outcome is a state in
  `_venueLoad`, shown persistently by `renderStatusBanners`. "Connected" is said only after the
  products are in.
- **Backup** (Finalise audit → `⬇ Download backup`, and automatically after every rollover): the
  four tables `dbLoadAll` reads **plus `ap_profiles` and `ap_memberships` (r102, schema 2)** **and
  `ap_mobile_counts` (r105, schema 3: the only copy of a count as counted)**, read
  FRESH through `DB.getResult` — only `'ok'` accepted, an empty table is clean, any failing table
  refuses the whole export. **BOTH session stores.** **OWNER-ONLY since r102:** `runBackupExport`
  calls `authCheckOwner()` before reading a single table; anything but `is_owner === true` refuses
  (`ownerRefuseText`). The rollover snapshot waits on the rollover's writes (`_rollSaves`), is
  detached and cannot undo it. No restore path (deliberate). Filename:
  `auditpro-backup_<venue>_<YYYY-MM-DD>[_rollover-<period>]_build-<APP_VERSION>.json`.

## Invoice PDF storage — through the Worker (r100)
- `uploadInvoicePDF(file, ref, slug)` POSTs the raw PDF to `INVOICE_UPLOAD_URL`
  (`/invoice-pdf?slug=&ref=`) through `workerFetch` (r102: the user's bearer); the Worker upserts
  `Invoices/<slug>/<ref>.pdf` and returns a 10-year signed link. Still returns URL or `null`. No key
  that bypasses RLS is in the browser. A signed-out upload is reason `'signedout'`, retryable.
- **The route is narrow, not trusted:** PDF only (content type + `%PDF-` bytes), 10 MB enforced on
  the bytes read, slug `[a-z0-9_]{1,64}`, ref `[A-Za-z0-9_-]{1,100}`; it builds and signs only its
  own path. **Headers to Supabase are built, never copied** — a forwarded browser User-Agent makes
  Supabase refuse the secret key (401).
- **`invoiceStorageRef(ref)` is the ONE storage-key rule** — exactly `attachInvoicePDF`'s old
  sanitisation. The raw AI-parsed ref once made `INV/26-27/0363` a nested folder.
- **Only PDFs are stored.** Both invoice inputs accept photos and the AI reads them; a photo is
  refused by name and no copy is kept.
- **An upload failure is NOT a database failure.** Own persistent banner (`#upload-fail-banner`),
  one wording (`invoiceUploadFailText`), never touches `_dbDown` or the save list (r108) — r98's
  `reportWriteFailure` would say the invoice wasn't saved and refuse every DB write.
  **`retryInvoiceUploads()` is the ONLY recovery path:** re-importing an invoice skips the upload,
  and `attachInvoicePDF` has **no caller**. Retry re-resolves the invoice by slug + ref.
- Existing links are signed by Storage's own URL-signing key, not the API keys.

## Saving (r108 / P2) — "✓" means every part of it landed
One click often sends several saves. Until r108 the ✓ came up when one landed (or before any had), and a
later save cleared the message of one that had failed. Details: `docs/auth-design.md` §4 "P2".
- **Every action that saves goes through `saveAndReport(what, issue, onSaved, onNotSaved)`.** `issue` is
  SYNCHRONOUS (no `await` before a save in it), nested calls join the outer action, and **the ✓, and
  anything that must not happen until it is stored (the rollover backup, an invoice going back to the
  review bay), goes in `onSaved`**. Never put a ✓ after a `dbSave…` call.
- Each save is a key in `_saveItems` (`client:<slug>`, `session:<id>`, `master:<slug>`, `batches`). It
  sends the WHOLE stored object, one request at a time per key; a later save that lands covers an earlier
  one of the SAME key only.
- **Refused** (403 or `norows`): the message stays until dismissed and `restoreVenue` reads the venue back,
  filling the same object in place. **No connection / server error / signed out:** the change stays in
  memory, Retry sends exactly what failed, and `onSaved` runs then. `dbLoadAll` refuses to run over unsaved
  work; closing the tab warns; "Discard and reload" is the only way to drop it.
- **`_isOwner`** (true / false / null = not known) comes from `refreshOwnerFlag` at load. Not `true`: no
  master save is sent (a message says the shared list was not changed), **the density box is locked**
  (`applyDensityLock`, `densityToSave`), and no cocktail-batch buttons. Tare is NOT locked: density is the
  only field a load takes from master (measured).
- **Batches** are one row: `dbSaveBatches` refuses unless `_batchesLoaded` (a failed load used to be saved
  over the stored list). Editing keeps the batch in the list (`_editingBatchId`).
- **Client info** is edited on a copy (`_ciDraft`), never in the venue.
- **Sales quantities:** a row of the sales table on screen is not a row of the import (variants are combined,
  categories filtered). Use `_salesTableRows[i]._src`.
- **Phone (r106):** `pushProductToSupabase(prod, intent, before)` first writes the change to
  `auditpro_mobile_pending_v1`, then sends it, one at a time. Kept until it lands (Retry, signal back, next
  venue load); refused → a lasting message and `before` is put back. A change made under another login is
  not sent. The phone's Save batch is gone: it never saved anything.

## Two devices (r109 / P3) — nobody's save is overwritten
Needs `sql/p3-updated-at.sql` (live since 30 Dec 2026). Details, tests and decisions: `docs/auth-design.md` §4 "P3".
- **A save says "only if this row is still the one I loaded".** `saveCond(spec)` is the ONE sender for the four
  savers: PATCH `…&updated_at=eq.<loaded>`, or INSERT for a new row. `_base` holds each row as last read or
  saved (`baseSet`). Zero rows back means "changed" OR "not allowed", so it re-reads the row: same `updated_at` =
  refused; a different one = another device saved, so combine and send again (8 turns, then Retry).
- **Combining is three-way** (as loaded / mine / theirs; `mergeVenue`, `mergeSession`, `mergeProduct`, …).
  Different things: both stay, "Combined with changes made on another device". **The same field changed twice: the
  first save stays and a box shows both values** (`askPicks`); the later save waits. Deleted here, changed there
  (or the reverse): the product is kept and a message says what changed. It cannot say WHO: no save records it.
- **An invoice and its purchase lines always come from the same side** (`invoiceSides`, `withInvoiceOf`), never a mix.
- **A period finalised, closed or rolled over elsewhere refuses the change** (`PERIOD_CLOSED_TEXT`) and refreshes
  the screen. Finalise, roll over, reopen and re-close look at the server first (`phaseCheck`, then `…Now()`).
- **One queue per venue** (`_saveLanes`): periods first, the venue record last, and a period that did not land
  holds the venue record back. Never bypass `dbSaveClient` / `dbSaveSession`.
- **What this app itself sent is never "another device"** (`_sent`, `saveSame`): a lost answer raises no question.
- The ghost purge at load reads the venue again first and leaves a period saved in the last 2 minutes alone: another
  device may be half-way through an import.
- **A form is compared with what it was opened on** (`formMerge`: product form, client info).
- **No product save touches another venue**, except the owner's box `#pf-tareshare`, always unticked when the form opens: it copies
  `tareG` and `fullG` only, to the same name AND the same `unitVol`, and says which venues it skipped. A new
  product is added to this venue only.
- **Add product fills blank size, serve, tare and density from the shared list** (`prefillFromMaster`, on
  leaving the name box). Everything stays editable, except density for a non-owner. Editing never prefills.
- **Phone:** `sendProductChange` re-reads and tries again (8 turns). A pack size or case barcode changed
  elsewhere is asked about (OK = yours, Cancel = the other).
- **A tab still on r108 / r106 can still overwrite.** Reload every device after the push.

## Sign-in (r102 / B3a) — desktop only
The desktop signs in with a Supabase Auth login (email + password; public sign-up is OFF since 18 Dec 2026: it was ON until then, contrary to what this file said, and B6 turned it off; a self-made login got no profile, so it reached nothing; no
password reset in-app — a recovery EMAIL would not work either, because r102 ignores sign-in links in
the URL (`detectSessionInUrl: false`), so a new password is set directly in Supabase, by the owner,
from the SQL Editor or the Auth admin API) and sends **that login's access token** on every request. The Worker depends on it since B4 (live 10 Dec
2026): an AI call or an upload without a valid login is refused. The tables mostly do not yet: B5.1
locked `ap_products` (deny all), B5.2 `ap_batches` (owner only) and B5.3 `ap_master_products` (staff read, owner write) on 15 Dec 2026, B5.4 locked `ap_mobile_counts` (per venue) and B5.5 `ap_audit_sessions` (per venue) on 16 Dec 2026, and B5.6 `ap_clients` (per venue) on 18 Dec 2026: B5 is complete, and every table is locked. The phone got the same in B3b (r104): see the next section.
**Live since 30 Nov 2026**, and all 8 of Jeremy's live checks passed. They are listed in
`docs/auth-design.md` §4; check 5 confirmed the Worker logs `auth=ok` for a real login token.
- **supabase-js 2.118.0 for AUTH ONLY**, from jsDelivr with an SRI hash (bytes checked against the
  npm tarball). Data stays hand-written fetch. Session: supabase-js default (localStorage
  `sb-<ref>-auth-token`), survives reload, refreshes itself. `_sb` is the client; never use it for data.
- **Four doors, and no other `fetch` in the file** (census-proven): `sbFetch` (every `/rest/v1`
  call — `DB` is its only caller), `workerFetch` (the 4 AI sites + the upload), `fetchWithTimeout`
  (only inside `workerFetch`), `authFetch` (supabase-js's own requests — it strips the
  `Bearer <publishable key>` supabase-js adds; measured: the token endpoint answers identically
  without it). **`sbHeaders(extra)` is the ONE header builder**: `apikey` = publishable key,
  `Authorization` = `Bearer <user token>`, or `null` — never the key as a fallback.
- **No token → refused locally**, nothing sent, and `enterSignedOut(reason)` — the ONE way into the
  signed-out state: the r98 banner (`renderDbDownBanner`, signed-out outranks everything) with a
  **Sign in** button; mid-session the sign-in card also opens by itself. `refuseWriteBackendDown`
  now calls `refuseWriteSignedOut` first, so every r98-guarded entry point refuses with
  `signedOutText(what)` before changing anything. Signed out is **never** `_dbDown`.
- **401 from Supabase → `authRefreshOnce` (shared by concurrent requests) → one retry.** Refresh
  failed or retry still 401 → signed out. **Supabase Auth UNREACHABLE is `'unreachable'`, not
  signed out** (`authIsNetFailure` — offline must not send the user for their password). Note
  supabase-js caches a failed refresh for 60 s per refresh token.
- **Worker 401 → refresh + retry ONLY when the body is `{"error":"token_expired"}`** (the B4
  contract, `docs/auth-design.md` §7). Worker requests carry the bearer and **no** `apikey`.
- **The same login signing back in carries on** (memory kept; a refused edit lands with the next
  save of that venue). **A different login mid-session reloads the page.** **Sign out** =
  `signOut({scope:'local'})` (this browser only) + remove the stored login + reload.
- **Owner-only actions** (`addClient`, the backup, and since r103 `deleteClient`) use `authCheckOwner()`:
  the user's own `ap_profiles` row via their own token; only exactly one row with `is_owner === true` is yes.
- **`addClient` is an INSERT** (`DB.insertResult`), owner-only, then READ BACK by slug before it
  goes on screen. It used to PATCH a slug no row had (since May — the venue vanished on reload).
  The `_origAddClient` wrapper is gone.
- **Delete venue (r103):** a labelled **Delete…** button on each Overview card and a **Delete venue**
  card at the bottom of Client info (`deleteActiveVenue`). Until r103 the only control was a bare `×`
  at 40% opacity, which nobody could find.
  - `deleteClient(id)` refuses while signed out, while the database is down, or while it is not
    configured. It then checks the owner **before** the box opens.
  - `openDeleteVenueModal` asks for the venue's name, typed exactly: spaces at either end are
    ignored, capitals count (`venueDeleteNameMatches`). The click re-checks the text; the disabled
    button is not the guard. **r104:** the name sits inside a `<label>`, and the global
    `label{text-transform:uppercase}` rule showed it in CAPITALS, so typing what was shown never
    matched. The name now carries `text-transform:none`, and shows in its real case.
  - `confirmDeleteVenue` re-checks the signed-out and database-down refusals, then sends ONE
    `DB.deleteResult('ap_clients', ?slug=eq.<slug>)` (return=representation; zero rows = `'norows'` =
    failure). The venue leaves the screen only after its row came back deleted. If it was the active
    venue, the app goes to All clients.
  - **It deletes the `ap_clients` row ONLY.** `ap_memberships` rows cascade. **Left behind:** the
    `ap_audit_sessions` rows (no foreign key; `dbLoadAll` never attaches them to anything, but
    backups carry them); the `ap_mobile_counts` rows (`client_slug` cleared to NULL; since r105
    removed the `IS NULL` import fallback, no venue can import them, and backups carry them); and the Storage PDFs
    under `Invoices/<slug>/`. Details: `docs/auth-design.md` §6 note 7.
- **Client info for a venue with no `info`** (every venue `addClient` makes) now says so. Until r103,
  `renderClientInfo` returned without clearing, so the page kept the PREVIOUS venue's contacts and
  site codes. `toggleClientInfoEdit` still does nothing for such a venue; there is no way to add
  site info to a new venue yet.
- **`importByCode`** filters `code` AND `client_slug = active venue`, newest first, one row, and
  checks the answer (`importByCodeFailText`). **r105 removed the `client_slug IS NULL` fallback**
  (B5.4 prerequisite 2; the live table held no untagged count, read 10 Dec 2026). An untagged count
  (an r101 phone's, or one left by a deleted venue) now answers "not found" in every venue. A count
  imported before is asked about first (see "Mobile → Desktop handoff").
- **One `clientSlug()`** (`'c_' + id`, else `'c_' + name…`). A second definition (no `c_`) sat at
  the upload helpers and never ran; deleted in r102. Proven: it reproduces every live slug, the
  deleted one reproduces none.

## Sign-in on the phone (r104 / B3b)
The phone mirrors r102: the same supabase-js 2.118.0 (same `src` and SRI as `index.html`), **auth
only**, with every data request hand-written through ONE door. **Live since 30 Nov 2026**; Jeremy's live
checks passed 9 Dec 2026, and the server showed the synced count, tagged (`docs/auth-design.md` §4).
- **Sign in once per device.** The session is supabase-js's default localStorage entry (the same
  `sb-<ref>-auth-token` key as the desktop: same origin, so one browser shares one login). It survives
  closing the app and refreshes itself. **An iOS home-screen app keeps its own storage, separate
  from Safari**, so it needs its own first sign-in, done inside the home-screen app. No sign-up, no
  password reset.
- **Counting never touches auth or the network.** No function in the scan / search / weigh /
  `addItem` / storage path checks a session or sends a request. The harness proves zero requests and
  zero `getSession` calls while counting, both offline and signed out. The 76 counting-path
  functions are byte-identical to r101.
- **The door:** `sbFetch` is the only data `fetch` (`authFetch` is the other one, for supabase-js),
  and `sbRequest` is its only caller (8 call sites, census-proven).
  - `sbHeaders` sets `apikey` = the key and `Bearer` = the user's token, or `null`: no token means no
    request.
  - A 401 gets one shared refresh (`authRefreshOnce`) and one retry. A refused refresh means signed out.
  - Supabase Auth unreachable is **offline, never signed out**. Data requests time out at 20 s.
  - `sbRequest` → `{ ok, rows, reason: ok|http|unreachable|signedout|norows, status, renew }`. A write
    asks for its rows back, and zero rows is a failure.
- **Offline renewal (measured in the 2.118.0 bundle):** an expired token with no signal makes
  supabase-js retry for ~25 s (8 attempts) before giving up. It then caches that failure for 60 s per
  refresh token (`lastRefreshFailure`): a retry inside that window sends nothing.
  - `authBoot` treats this as offline (not signed out) and retries itself every 61 s.
  - A refused sync says the sign-in may still be renewing: "try again in a minute".
- **Persistent states** (`renderStatusBanners`, five hosts: connect, areas, count, review, sync):
  - signed out: "Counts are safe on this phone; sign in to sync." Sync is refused; Download CSV still
    works.
  - offline.
  - "Signed in but no venues assigned".
  - venue list failed.
  - a venue that did NOT load, or is not visible to this login, with Retry.
  - master densities missing (amber).
  - "Checking your sign-in…" while deciding.
- **Sign out** = `signOut({scope:'local'})` + remove the stored login. It does **not** reload and does
  not touch the count. A different login signing in reloads (the count is saved first).
- **Every slug comes from the server.** `loadVenuesFromSupabase` reads `slug,name,color` only.
  `connectByCode`, `switchMobileVenue` and `switchToCustomVenue` (all name-derived) are gone. So are
  the three loaders' `'c_' + name` fallbacks.
- **Known, deliberately not done:**
  - A cold start with no signal still cannot load the page: no service worker is registered.
  - The phone still has no master-catalogue writer.
  - `removeItem` still does not `saveToStorage` (pre-existing).

## Density Architecture
**`ap_master_products` is the single source of truth for product density.** Venue rows
(`ap_clients.data.products`) hold per-venue copies for counts/stock/prices, but their
**density is merged from master at load time** — the venue's own value is overwritten.

- **Load merge** — `dbLoadAll()` builds a `slug → density` map from `masterProducts` and
  overrides every matching venue product. Venue-specific fields (counts, stock, prices, par)
  are untouched. Logs `[AuditPro] Density merge — X products updated from master.`
  Mobile mirrors this in `loadProductsFromSupabase()`.
- **Density edits write to master** — `saveProduct()` and the "existing product" branch of
  `applyInvoiceToProducts()` both call `addToMasterCatalogue()`, so a correction can't drift back.
  **Since B5.3 (live 15 Dec 2026), only the owner's master saves land** (§6 note 3, decided that day): an
  auditor's is refused 403, logged only as a console warning, and stays in the venue's own products.
  A visible message for that refusal is on the pre-invite gate.
- **Invoice imports inherit density from master** before defaulting to 1.00 (both
  `renderInvoiceResults()` and the master-write loop in `applyInvoiceToProducts()`).
- **What may leave a venue (r107 / P1).** No venue's prices or suppliers reach another venue or master.
  `MASTER_FIELDS` is the approved list; `approvedProductFields(p)` picks it into a copy that shares
  nothing; `addToMasterCatalogue` sends only that; `productForOtherVenue(p)` (approved fields + blank
  prices) is the ONLY shape a product may take into another venue (r109: `saveProduct` no longer pushes any). Never `{ ...prod }` into master or
  another venue, and never put `supplier` or a price in `syncFields`. A blank `subcat` never wipes the
  master's while the category is unchanged.
- **Slug consistency** — `getMasterProduct()` uses the same `masterSlug()` derivation
  (`name → lowercase → non-alphanumerics → '_'`) as the upsert key, so a rename can't create a
  duplicate master row.
- **Mobile has NO master-products writer** — it reads master density but never writes it.
- Beer & Cider = 1.014 (was 1.00). Wine = 0.9805 (was 1.00; repaired r19).
  **RTD is always counted as full units, so RTD density is irrelevant and stays 1.00.**

---

## Mobile Write Discipline
**Mobile writes to `ap_clients` MUST be minimal patches.** `pushProductToSupabase()` spreads
`{...cur, ...prod}`, finds the target by **NAME** (`n`/`name`), and only guards `costPrice`,
`density` and `soldAs`.
- If a product object reaches it **without `n`/`name`, it appends a duplicate** instead of
  updating.
- A full-object mobile save will erase desktop-only fields (this is how `caseSize`/`caseBarcode`
  got wiped before r73).
- For new mobile UI that needs a product picker, **reuse `searchProducts()`'s row renderer**
  rather than building a parallel list.

### Phone-made product vs catalogue name clash (r90 → r105)
A product made on the phone (`_userAdded`, kept in the phone's storage) can share its NAME with a
catalogue product. On load the catalogue row wins, and `noteNameCollision` records the clash.
`acceptAndSync` then asks before syncing, because the count's weighed lines were taken against the
phone's vessel.
- **r105:** the box is asked only for clashes this count actually contains (`countedCollisions`). It
  says "OK = sync anyway, as counted" and "Cancel = do NOT sync now. Nothing is sent".
- **r105:** only a DIFFERENT vessel counts as a clash (`sameVessel`: `unitVol || vol || 750`, `tareG`,
  `fullG`, exact). A product the phone made AND saved to the catalogue (`saveMobileProduct` →
  `pushProductToSupabase('create')`) used to clash with itself on the next load. Now the same vessel
  is adopted silently, and the redundant local copy drops out of storage.

### Mobile add-product schema (r79)
`saveMobileProduct()` writes a **full object**, so every field it emits must be user-entered or
guarded in `pushProductToSupabase`. Blank-guard list: `costPrice, density, soldAs, caseSize,
costPriceExGST, par` (blank includes `[]`). `parunit` and `costHistory` are derived defaults that
**never** overwrite a stored value — a blank-guard can't protect an always-non-blank field. A
guessed `serveVol` (`serveVolGuessed`) never overwrites a measured one. Case size is the only extra
field worth capturing on the phone — no "more details" accordion. `needsInfoAlert()` is the review
surface and self-clears on `saveProduct()`.

### Mobile weigh bridge (r71 / r72)
The weigh UI is an **ID-bound singleton** (BLE writes to `#scale-reading`) — **ARM it, never
clone it**. `armWeigh(product, origin)` + `_weighOrigin` is the one bridge from a Search result
or a Scan result into the weigh panel. `setMethod()` only **hides** panels, so
`clearSearchArm()` / `clearScanArm()` exist to stop a duplicate-line footgun. The count-screen
input panel scrolls with sticky confirm buttons — **never set inline `position` on those
buttons**; numpads are inline-styled so overrides need `!important`; keep taps ≥44px.

---

## Invoice Matching Logic
Runs fresh inside `openInvoiceReviewModal()` every time the modal opens (never cached —
`_cleanName` in `_invoiceDataStore` is stale by design). r88: the matcher used to match
CONFIDENTLY to the wrong product, and $1,164.72 of kegs vanished.

**`invMatchLine(client, item, supplier)` is the ONE matcher** → `{ prod, kind, score, code }`:
1. **Supplier code** (`productCode`; `invCodeKey` is **not** `normalizeBarcode` — leading zeros
   matter; `supplierCodeFrom` scopes a learned code to its supplier)
2. Barcode (exact, strips leading zeros)
3. Exact name (case-insensitive)
4. Normalised name (strips volumes, pack sizes, BTL/KEG/CAN, apostrophes)
5. Partial string includes
6. Word-overlap score (best score; a tie goes to array order). **Do not touch** without its own
   dual-build gate — the live merge re-runs it on every render.

Normalisation strips: `'`, pack sizes (24S), BTL/BTLS, CAN/CANS, KEG/KEGS, CASE/CASES, CAR,
RTD, volumes (330ml, 50L).

- **Venue catalogue ONLY.** Master is enrichment (density/vessel), never the answer; a master-only
  match is UNMATCHED, because `computeVariances` silently drops purchase keys not in
  `client.products`.
- `INV_CONFIDENT_KINDS = ['code','barcode','exact']` → green, collapsed; anything else → **amber,
  expanded**, naming how it matched.
- **A code is learned from a DECISION, never a guess** (a confident match or a human binding); a
  blank never overwrites, a different stored code is kept and reported.
- **The name field must be BOUND:** `invNameBinding(id, i)` → `'catalogue'` | `'new'` (ticked
  "Create as a new product") | `''` (blocks) | `null` (no input). Never validate on non-emptiness.
- **ONE resolved name:** `invResolvedLineName(id, i, item)` (modal input, else
  `_cleanName || item.name`). The live merge discards a `_cleanName` that names no venue product.
- **Quick import means "everything is already matched"** — `invRefuseUnmatchedLines` (TRUE =
  refused) also covers the dump path. Orphan purchase keys show on Variance
  (`renderVarOrphanBanner`); an invoice REF alone never decides an orphan is lost.

Unmatched items → blank red-bordered field; Confirm stays disabled until every row is bound.

**Invoice totals & extras:** the invoice total is `d.t` — the total **printed on the invoice,
incl. GST** — which can exceed the sum of line items. The gap (fuel surcharge, freight, levies)
is stored as `d.extras = d.t − lineSum`, and `saveEditedInvoice()` preserves it through line
edits. A "wrong invoice total" is almost always a wrong **stored `d.t`** (a write-path/data
problem) — query live Supabase before editing any read logic.

**Review-modal render:** "the fields don't update" means the row template **threw mid-render**
(unguarded `.toFixed` / `.match` on an undefined row field), so the inputs never rendered.

---

## Variance Calculation
`computeVariances(client, session = null)` — runs even without a finalised session.

**Purchase sources:** for a LIVE period, `deliveriesForSession()` (period-scoped, fuzzy name
matching) merged with `session.purchases`; for a CLOSED period, the frozen `session.purchases`
**only**.

**Only products in `prodMap`** (the catalogue) are shown — prevents test/stale rows appearing.

**Unit display:** Bottles/Cans/RTD show units ("36 units"); Spirits/Wine/Kegs show volume
(L/ml). `fmtVol` is **neutral**; the signed totals formatter is `fmtVolSigned` — don't mix them.
`unitLabel` / `isPouredProduct` operate directly on variance rows.

**Sales depletion:** recipe-aware via `buildSalesDepletion()` when the session carries per-line
POS rows (so a Pint and a Handle off the same keg deplete correctly); otherwise falls back to
the pre-aggregated `session.sales`. Bottles/Cans/Kegs deplete one full `unitVol` per sale;
spirits use `serveVol`.

**Sub-category breakdown (r70):** categories in `SUBCAT_BREAKDOWN_CATS` (currently just
`Spirits`) render sub-grouped rows via a bucket loop. A running `rowIdx` keeps popover IDs
unique. Breakdown rows use `colspan 16` (the header's 15 is a latent bug that was deliberately
not propagated).

**`downloadVariancePDF()`** works from any page — the hidden `.page` divs plus `renderVarTable()`
fill `#var-body` before capture.

### Signed purchases, % floors and stock adjustments (r81–r83)
- **A negative purchase quantity is stock going OUT.** Display gates are `!== 0`, never `> 0`.
  **`countToUnits`' `qty > 0` clamp STAYS** (a count can't be negative), so an adjustment must
  NEVER be modelled as a count entry — it would be clamped to 0 and vanish.
- **Per-product % floor:** `VAR_PCT_MIN_EXPECTED = 1` unit; `varPctDisplay(expected, actual,
  costImpact)` is the ONE decision point — `'—'` below the floor, coloured by cost impact.
  `varPctNum` stays a number; `varPctValid` says whether it is real.
- **Stock adjustments** (Purchases → `⇄ Stock adjustment`) are deliveries with `kind:'adjustment'`,
  `reason`, `note`, `direction:-1|1`, `mirrorOf:null`, `r:'ADJ-'+Date.now()+'-'+random`, and
  `periodId` = the OPEN session. Direction is a toggle, never a typed minus. Lines carry
  `_cleanName` and `_incGST` (the fields the merge reads), already expanded to base units, and
  ALSO write `session.purchases` via the r77 `byRef` ledger.
- **The picker is HARD-BOUND (r83):** a row binds only by clicking a result —
  `saPickProduct(rowSeq, catalogueIdx)` carries an INDEX, never a name in an `onclick`. Typed text
  is never savable. Cost and pack size re-derive on every pick.
- **Adjustments never reprice the catalogue:** the write-back licence is
  `!_adjustment || _costFromSupplier`.
- `saveEditedInvoice` carries each line's `unit` / `caseSize` through and rewrites this invoice's
  `byRef` slice. Report Purchase History is period-scoped (`deliveriesForSession`).

---

## PDF Audit Report
Full audit-report generator on the **Reports** page — a cover plus 9 content sections, exported
via **html2canvas 1.4.1 + jsPDF 2.5.1** loaded standalone from cdnjs.

**Section order (pages 1 → 10):** Cover · Executive Summary (metric cards + 2 donuts +
variance-by-category) · Variance Trend · GP Analysis · Auditor Comments (AI-generated,
inline-editable) · Loss & Gain Leaders · Variance Summary by Category · Full Product Detail ·
Purchase History · Sign-off

**Category order everywhere in the report:** Spirits, Wine, Sparkling, Draught, Beer & Cider,
RTD, Misc

**Variance thresholds** (`REPORT_CAT_THRESHOLDS`, flag when variance % falls **below**):
Spirits `+4` · Wine `−2` · Sparkling `−2` · Draught `−3` · Beer & Cider `−0.5` · RTD `−0.5` ·
Misc `−0.5`; default `−0.5`; overall `REPORT_OVERALL_VAR_THRESHOLD = −2`.
Spirits are weighed and expected to show a gain, which is why their floor is positive.

**Stock flags:** dead stock = 60+ days no sales; slow mover = 30 days / <2% usage.

**Donut charts use the Canvas 2D API** — conic-gradient and SVG `<path>` wedges both captured as
blank grey circles. Canvases are painted **after** the report HTML is in the DOM
(`drawReportDonuts()`).

**Key functions:**
```javascript
exportReportPDF()        // Clone #report-preview → html2canvas → jsPDF, section-aware slicing
renderReportDocument()   // Build all 10 pages of report HTML
calculateReportData()    // Reuse computeVariances() → totals, categories, leaders, flags
drawReportDonuts(sfx)    // Paint queued donut canvases after HTML insertion
rptDonut()               // Emit a donut <canvas> + legend, queue slice data
fmtMoney()               // Report currency formatter (2 dp — cents always show)
```

### PDF export — the pattern that works (r17)
**html2pdf.js was abandoned** (blank PDFs from valid canvases). **html2canvas + jsPDF IS the
proven pattern** — if a prompt claims otherwise, it's wrong.

`exportReportPDF()` flow:
1. Clone `#report-preview`, append to the report's parent with
   `position:fixed;top:0;left:0;width:720px;z-index:9999;background:white`.
2. Wait 300 ms for layout.
3. Wait up to 10 s for AI commentary (poll 500 ms; proceed with a console warning if not ready).
4. Redraw donuts into the clone with `-pdf` ID suffixes (`drawReportDonuts('-pdf')`).
5. Capture with html2canvas at `scale: 2`.
6. Slice using `.rpt-page` `offsetTop` positions as **forced page breaks**, so each section
   starts a new page (over-long sections spill onto continuation pages).
7. `try/finally` **guarantees clone removal**.

**Key learnings:** html2canvas **cannot capture off-screen elements** — the clone must be
on-screen during capture. `cloneNode(true)` **does not copy canvas pixel data** — charts must be
redrawn into the clone.

---

## Report and variance invariants (r92–r95)
- **A READ must not reprice the catalogue (r92).** `computeVariances` WRITES
  `client.products[idx].costPrice` from the period's purchase cost — gated on provenance
  (`costIsSupplier`) **and** `isActivePeriod`: identity (or id) against `currentSession(client)`,
  **never** `session == null`, so passing the current period explicitly still writes and every
  past or reopened period does not. It is the ONLY mutation on the read path.
- **An aggregate % needs a denominator (r93).** `aggVarPct(expectedVal, varianceVal)` →
  `{ valid, pct, reason }` needs `expectedVal >= AGG_PCT_MIN_EXPECTED_VAL` ($1) and
  `|pct| <= AGG_PCT_MAX_ABS` (100%, **inclusive** — counting nothing is exactly −100% and must
  print). `variancePct` stays a number; `varPctValid` / `varPctReason` say whether it is real.
- **Three category states:** (a) genuine zero → green; (b) % suppressed, dollars real → amber;
  (c) **no cost data** (`pricedCount === 0`) → grey **"Not assessed"**, never green. Detect (c) on
  the CAUSE, never the symptom (all dollars zero). `ragClass` maps unknown values to red — handle
  any new state explicitly. The AI context is told never to call (c) clean.
- **The trend plots a GAP, never a 0.** A stored `overallVariancePct` of exactly 0 is ambiguous and
  falls through to the recompute; `freezeSessionSnapshot` stores null.
- **The report describes the period it is titled with (r94):** `calculateReportData` resolves
  `_reportSession = session || currentSession(client)` ONCE for variance, `periodDays`, `prevSess`,
  purchase history and the trend anchor (`data.sessionId`, by ID). A fix can break a reader that
  was correct *because of* the bug — the anchor had to land in the same commit.
- **`prevSessionOf(c, sess)`** — `prevId`, else the seq-ordered predecessor by scanning. **Never
  `indexOf`, array position or `===`** on sessions: the array is rebuilt and re-sorted on reload.
- **The report selector is keyed by session ID (r95):** `resolveReportSession(c, id)` →
  `{ session, reason: 'ok'|'fallback'|'none' }` (a fallback is announced); `meta.sessionId` reaches
  `saveReportRecord`. Seeded from `viewedSession` at tab-open only; `fullRptSessionChanged` must
  **never** touch `viewedPeriodId`.
- `totals.purchaseVal` (ex-GST, catalogue cost) and Purchase History's `d.t` sum (incl. GST +
  freight) **differ by design**.

---

## Key Functions — Desktop
Names only — re-grep for the line. The area sections above explain the build-specific helpers; the
full annotated list (as at r99) is in `docs/build-history.md`.

```javascript
// Navigation / persistence
navigate(page) / renderPage(page) / selectClientOnly(id) / selectClient(id)
addClient() / deleteClient(id) / deleteActiveVenue() / openDeleteVenueModal(c) / confirmDeleteVenue(id, typed)   // owner-only (r102 / r103)
dbLoadAll()      // master + clients + sessions + batches; density merge; seq backfill
saveAndReport(what, issue, onSaved, onNotSaved)   // r108 — wraps EVERY action that saves; ✓ only in onSaved
dbSaveClient(c) / dbSaveSession(c, sess) / dbSaveBatches() / dbSaveMasterRow(slug, row)   // r108: call them inside `issue`
saveCond(spec) / syncVenue(slug) / phaseCheck(sess, strict) / askPicks(asks) / formMerge(…)   // r109: two devices
prefillFromMaster() / shareTare(c, prod)   // r109
saveRetry() / saveDiscardAndReload() / saveNote(text, tone) / saveRunRestores() / restoreVenue(slug)   // r108
uploadInvoicePDF(file, ref, slug) / invoiceStorageRef(ref) / retryInvoiceUploads()   // r100 — via the Worker

// Period lifecycle — currentSession = ACTIVE (writes); viewedSession = DISPLAY (reads only)
currentSession(c) / viewedSession(c) / isClosedSession(s) / compareSessions(a, b)
importTargetSession(c) / refuseWriteNoOpenPeriod(c, what) / noOpenPeriodText()   // r80
backfillAndSortSessions(c) / prevSessionOf(c, sess) / switchAuditPeriod(id) / updateAuditPeriodCtx(c)
finaliseStocktake() / freezeSessionSnapshot(c, s) / rolloverPeriod() / clearStagedCount()
eligibleReopenSession(c) / oldestReopenedSession(c) / reopenPeriod(id) / recloseReopenedPeriod()
openAmendClosing(productName) / resolveDeliveryPeriod(c, d) / deliveriesForSession(c, sess)

// Counting / pack size
addRow(product, location, qty, unit, caseSize) / readCountRow(tr) / removeRow(btn)
validPackSize(raw) / resolvePackSize(stamped, catalogue, name) / countToUnits(entry, prod, packOut)
stkSyncUnitRow(sel) / stkMarkPack(pack) / resolveRowCaseSize(r, prodByName) / barcodeMatchKind(p, code)

// Products
renderProducts(c, q) / editProduct(idx) / deleteProduct(idx) / saveProduct()
addToMasterCatalogue(p) / getMasterProduct(name) / masterSlug(name) / syncMasterToClient(c)   // syncMasterToClient: no caller
approvedProductFields(p) / productForOtherVenue(p)   // r107: the only shapes that may leave a venue
openBulkPricing() / saveBulkCostPrices() / applyBulkCostPrice(prod, price)       // r96
productHasNoCostPrice(p) / applyNoCostFlag(prod, on)                             // r97

// Invoices / adjustments
renderInvoiceResults(id, invoice, filename) / openInvoiceReviewModal(id) / applyInvoiceToProducts(id)
invMatchLine(client, item, supplier) / invResolvedLineName(id, i, item) / invNameBinding(id, i)
addDumpInvoiceToClient(c, invoice, id) / saveManualInvoice() / invoiceLockedPeriod(c, d)
deleteInvoice(idx) / reimportArchivedInvoice(i) / viewInvoice(idx) / editInvoice(idx) / saveEditedInvoice(idx)
openStockAdjustment() / saveStockAdjustment()                                    // r82 / r83

// Variance / reports
computeVariances(client, session = null) / renderVarTable() / downloadVariancePDF()
calculateReportData(client, session) / renderReportDocument() / exportReportPDF()
resolveReportSession(c, id) / reportSessionsNewestFirst(c)                       // r95

// Backend / backup (r98 / r99; r102 adds insert/patch, 'signedout' + 'norows', owner-only backup)
DB.getResult / DB.upsertResult / DB.insertResult / DB.patchResult / DB.deleteResult / DB._write
dbIsDown() / refuseWriteBackendDown(what) / reportWriteFailure(what, reason, status, detail) / renderDbDownBanner()
writeFailReasonText(res) / writeFailDetail(res)
runBackupExport(opts) / fetchBackupTables() / backupSnapshotAfterRollover(c, sess)

// Sign-in (r102 / B3a) — see "Sign-in (r102 / B3a)"
authBoot() / authInitClient() / authFetch(input, init) / authSignedIn(session) / authSignOut()
sbAccessToken() / sbHeaders(extra) / sbFetch(url, init) / workerFetch(url, init[, ms]) / authRefreshOnce(staleToken)
enterSignedOut(reason) / authIsSignedOut() / refuseWriteSignedOut(what) / signedOutText(what) / signedOutShort()
authCheckOwner() / ownerRefuseText(action, own) / showSignInScreen(note) / authSubmitSignIn(ev) / renderAuthStatus()

// Mobile handoff / suppliers / sales
importByCode() / importByCodeFailText(code, res) / markCountImported(code, lines, record) / rejectMobileCount() / renderMobileCounts()
priorCountImports(c, code, countId) / reimportConfirmText(c, code, record, prior)   // r105 — ask before a re-import; history appended
renderSupplierList(q) / openSupplierDetail(name)
confirmZeroSales() / confirmSalesImport(id) / buildSalesDepletion(c, sess, prodMap)
```

**Dead code — do not "wire up":** `finalisePage_lock()` and `currentDeliveries()` both have zero
call sites.

## Key Functions — Mobile

```javascript
processBarcode(barcode)         // Match barcode → product, case, link mode, or create
unionBarcodes(...prods)         // Flatten barcode + barcodes[] + caseBarcode into a match set
validPackSize(raw) / promptPackSize(product, current) / savePackSize(product, cs)  // r85
countUnitChanged(which) / editScanPackSize()   // r85 — the two Cases capture surfaces
showScanResult(product, kind)   // Scan result card (kind distinguishes unit vs case)
applyCaseOption(selectId, prod) // ENABLE the Cases option (never auto-selects it)
setScanCaseBadge(caseSize)
searchProducts(q)               // Search list — also the reusable row renderer
setMethod(method, btn)          // Toggle Scan/Search/Weigh panels (hide only)
armWeigh(product, origin)       // Bridge a search/scan row into the singleton weigh UI
clearSearchArm() / clearScanArm()
startBarcodeLink() / beginBarcodeLink(kind) / linkBarcodeToProduct(idx)
  / paintLinkBanner() / clearLinkMode() / cancelBarcodeLink()   // r75 link-barcode flow
numpadPress(method, key)        // Numpad (replaces the default 1 on first press)
saveMobileProduct() / pushProductToSupabase(prod, intent)   // MINIMAL patch — see write discipline; r104: PATCH must return its row
loadVenuesFromSupabase()        // r104: the SERVER venue list (slug, name, colour) → window._venueList
loadProductsFromSupabase()      // THIS venue's products + master density merge; r104: every outcome a state (_venueLoad)
switchMobileVenueAt(idx)        // r104: the switcher, by list index — the slug is the server's
acceptAndSync() / pushCountToSupabase(csv, { renewCode }) / countCSV(code)   // r104: tagged, never deletes; r105: by count_id
startNewCount() / newCountId() / validCountId(v)   // r105 — every count's own identity (new code + new id)
countedCollisions() / sameVessel(a, b) / vesselOf(p)   // r105 FIX 5 — the clash box only for counted products; same vessel = no clash
saveToStorage() / resetForNextAudit() / updateCountUI() / editCountItem(idx)
// Sign-in, the door, the states (r104 / B3b)
authBoot() / authInitClient() / authFetch() / authSignedIn(s) / enterSignedOut(reason) / authSignOut()
sbAccessToken() / sbHeaders(extra) / sbFetch(url, init) / sbRequest(path, init, { write }) / authRefreshOnce(stale)
showSignInScreen(note) / authSubmitSignIn(ev) / renderAuthStatus() / renderStatusBanners() / statusBannerItems(host)
netMarkOffline() / netMarkOnline() / netReconnected() / syncReasonText(res)
```

---

## Constants in the Desktop App
```javascript
// Line refs re-grepped at r109. They drift on EVERY build — re-grep, never trust the number.
const MASTER_FIELDS            // :2645 — r107: the ONLY product fields that may leave a venue (= the P1 trigger's list)
const PROD_SUBCATS            // index.html:6210 — { Spirits:[…], Beer:[…], … }
const CAT_ORDER_PROD          // :6688 — ['Spirits','Beer','Wine','RTD','Soft drinks','Food','Cocktails','Other']
const CAT_COLORS_PROD         // :6689 — { Spirits:{bg,text,icon}, … }
const SUBCAT_ORDER            // :6699
const SUBCAT_ICONS            // :6704 — { Gin:'🌿', Vodka:'🫧', … }
const SUBCAT_BREAKDOWN_CATS   // :7918 — new Set(['Spirits'])
const DENSITY                 // :7942 — { spirits:0.9467, wine:0.9805, beer:1.014, liqueur:1.06 }
const REPORT_CAT_THRESHOLDS   // :4102
const VAR_PCT_MIN_EXPECTED    // :9133 — 1 unit; below this no variance % is quoted (r81)
const AGG_PCT_MIN_EXPECTED_VAL // :4224 — r93: $1 of expected holding required to quote an AGGREGATE %
const AGG_PCT_MAX_ABS         // :4225 — r93: 100%; a variance may not exceed the holding it measures
const PACK_UNKNOWN_TITLE      // :9280 — the ONE unexpanded-case wording (r87)
const ADJUSTMENT_REASONS      // :14997 — transfer_in/out, wastage, breakage, staff, promo, sample, other (r82)
const INV_CONFIDENT_KINDS     // :13064 — r88: ['code','barcode','exact']: green + collapsed
const BULK_PRICE_SOURCE       // :6937 — 'bulk price edit' (r96 costHistory provenance)
const BP_BLANK_MEANS_TEXT     // :6942 — the ONE 'a blank box is not $0.00' wording (r96)
const BACKUP_SCHEMA_VERSION   // :19978 — export schema: 1 (r99) → 2 (r102: + ap_profiles, ap_memberships) → 3 (r105: + ap_mobile_counts)
const BACKUP_TABLES           // :20000 — the four tables dbLoadAll reads + the two auth tables (r102) + ap_mobile_counts (r105); per-table `order`
const BACKUP_NOT_INCLUDED     // :20013 — stated exclusions: Storage PDFs, ap_products, keys, Supabase Auth itself
const INVOICE_UPLOAD_URL      // :13863 — r100: the Worker's /invoice-pdf route
const INVOICE_UPLOAD_MAX_BYTES // :13866 — r100: 10 MB; MUST equal MAX_PDF_BYTES in the Worker
const WORKER_URL              // :17980 — r102: the Worker root (the 4 AI call sites)
const APP_VERSION             // :20369
```

---

## Common Pitfalls

1. **`p.n` crashes if undefined** — always `p.n||p.name||''`.
2. **`indexOf` returns −1 after a Supabase reload** — use `findIndex` by name.
3. **`forEach` with async doesn't await** — use `for...of` with `await` for sequential saves.
4. **Supabase PATCH returns 204 even when RLS blocks the write** — verify with a GET.
5. **An upsert's `on_conflict` must name THAT table's own unique key**: `slug` (`ap_clients`,
   `ap_master_products`) or `session_id` (`ap_audit_sessions`). Without it PostgREST merges on the
   primary key, which those bodies do not carry, and the POST 409s. A table that merges on its primary
   key (`ap_batches`: `id`, always 1) sends NO `on_conflict`: `DB.upsertResult` maps it to `null`.
   **r106:** the lookup ended `|| 'slug'`, which turned that `null` back into `slug`, so Save batch sent
   `on_conflict=slug` to a table with no slug column (400 `42703`) and never saved, from at least
   8 May to 15 Dec 2026. Never put a `||` fallback on a map whose values may legitimately be falsy.
6. **GitHub Pages caches aggressively** — check `APP_VERSION`; force a redeploy with a trivial
   commit; keep `.nojekyll`.
7. **`_cleanName` is cached in `_invoiceDataStore`** — `openInvoiceReviewModal()` re-matches fresh.
8. **Writes must use `currentSession()`, reads may use `viewedSession()`** — never the reverse.
9. **Never write to a closed period** — reopen it, amend, re-close (oldest-first).
10. **A `'Cases'` entry with no confirmed pack size now expands ×1 and raises a flag** (r87)
    — it no longer silently 12×'s. Still store base units, never `'Cases'`, when synthesising an
    entry: ×1 UNDER-states, which is visible and recoverable, but it is not correct. Every path
    that can SELECT `Cases` must confirm the pack size first (r84 desktop count row, r85
    everywhere else); `validPackSize` is the one rule and it returns **null**, never a fallback.
    **Never infer "unknown" from `cs === 1`** — a confirmed pack size of 1 is legal.
11. **Mobile product pushes must be minimal patches keyed by name**, or they duplicate rows and
    erase desktop-only fields.
12. **A match is not a match until it names a VENUE product** (r88). The master catalogue is
    enrichment only — never the answer — and `computeVariances` builds rows only for names in
    `client.products`, so a master-named purchase key is money that vanishes without a message.
    `_cleanName` must BE a catalogue name; when it is not, the live merge discards it and
    re-matches. Never validate the review modal's name field on non-emptiness alone.
13. **A backup must capture BOTH session stores** (r99). `ap_audit_sessions` **overwrites**
    `ap_clients.data.auditSessions` at load, so one copy alone cannot reproduce the venue — the
    same reason r80's live `openDate` fix had to be applied twice. And an export must read the
    server, never memory: a half-loaded state (r98) looks complete once serialised.
14. **`clients = []` at boot** — there is no hardcoded demo data; everything loads from Supabase.
15. **Never `fetch()` Supabase or the Worker directly (r102).** Supabase goes through `DB` →
    `sbFetch`, the Worker through `workerFetch`. A bare `fetch` sends no user token: the Worker has
    refused it since B4 (`401 auth_required`), and since B5 (complete 18 Dec 2026) Supabase refuses it too. The census in the r102 harness proves there are exactly four `fetch`
    calls in the file, all inside the doors — keep it that way.
16. **A venue created by `addClient` has no `insightPrev` / `metrics`** — the dashboard render
    crashed on it from April 2026 until r102 guarded those two lines. Any new dashboard field must
    tolerate a brand-new venue.

### Test-harness patterns that have worked
- **Extract-fn-and-diff-vs-HEAD** — pull a single function out of both revisions and diff, to
  prove a change is scoped. The extractor needs a **mode-stack scanner** to survive nested
  template literals and quoted regexes.
- **node `vm` sandbox + DOM stub** — run the real script against a stub DOM. Top-level
  `let`/`const` are **lexical**, so `sandbox.X = …` silently no-ops; drive all state through
  `runInContext`.
- The r66 lifecycle work shipped with a 46-check end-to-end harness calling the **real**
  `computeVariances`.

---

## Saturday Audit Workflow
1. Mobile → sign in (r104; once per device, remembered) → connect to the venue → count all stock (no
   signal needed) → **Accept & sync** with signal (note the code; r105 may hand out a fresh one) →
   once it is imported, **Reset for next audit** (r105: new code and new count id; the synced row stays)
2. Desktop → sign in (r102; the login is remembered) → **Import by code** → rows stage into the open period
   (r105: a code imported before is asked about first, and every import stays in the list)
3. Invoices arrive → upload PDFs → review & match → import
4. End of week → upload the POS sales CSV
5. Variance page updates automatically
6. **Finalise & run variance** → freezes the snapshot (`finalised`)
7. **Close & roll over** → locks the period (`rolledover`) and opens the next with opening
   stock carried over
8. A **backup snapshot downloads automatically** on rollover (r99). Keep it — the three live
   periods only ever existed on the server. Take one any time from Finalise audit →
   **Download backup**.

**To correct locked history:** Finalise page → **Reopen** (newest closed first, contiguous
block) → edit invoices / amend closing counts → **Re-close oldest-first** (cascades the
corrected closing into the successor's opening).

## Full Reset for a New Period (console) — DESTRUCTIVE
This nukes the entire period chain (all history, all lifecycle state) and keeps only products.
Prefer reopen/amend for anything short of a clean slate.
```javascript
// ⚠ OBSOLETE AS WRITTEN: the legacy service-role key is OFF (401, measured 2026-11-19), and its
// replacement, a secret (sb_secret_) key, is refused from a browser. Do this with curl from a
// terminal instead (GET → mutate → PATCH --data-binary @file → GET-verify). Shape kept for reference.
const svcKey = 'SECRET_KEY';         // from the Supabase dashboard — never in any app file.
activeClient.auditSessions  = [];
activeClient.deliveries     = [];
activeClient.invoiceArchive = [];
fetch('https://hjtguzieguogfjbwikwt.supabase.co/rest/v1/ap_clients?slug=eq.c_1775024388916', {
  method: 'PATCH',
  headers: {'Content-Type':'application/json','apikey':svcKey,'Authorization':'Bearer '+svcKey,'Prefer':'return=minimal'},
  body: JSON.stringify({ data: activeClient })
}).then(r => console.log('Status:', r.status));
```
Rows in `ap_audit_sessions` and `ap_mobile_counts` are **separate** — clearing the client JSON
alone leaves them behind.
