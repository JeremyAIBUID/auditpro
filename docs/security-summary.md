# Jeremyaibuild: security summary

As of 28 Dec 2026. This is the short version, for the owner. The full design, every decision and every
test are in `docs/auth-design.md`. To check the whole database setup in one go, run
`sql/b6-final-verify.sql` in the Supabase SQL Editor: it changes nothing, and it should end with
"all 47 checks ok" once P3 has run (until then checks 5, 7, 17, 19 and 29 fail). (It last ran live on 28 Dec 2026: 45 of 45 ok.)

## Who can do what

| | Owner (Jeremy) | Auditor of a venue | Client member of a venue | Anyone else |
|---|---|---|---|---|
| Sign in | yes | only with a login the owner made | only with a login the owner made | no: sign-ups are off |
| See and edit a venue: products, periods, invoices, site info | every venue | their own venues only | nothing yet (published reports come later) | nothing |
| Add or delete a venue | yes | no | no | no |
| Sync phone counts, import them on the desktop | every venue | their own venues only | no | no |
| Delete a phone count or an audit period | not through the app or the API: by hand in the Supabase dashboard only | no | no | no |
| Read the master catalogue | yes | yes | no | no |
| Change the master catalogue | yes | no (their change stays in the venue) | no | no |
| Cocktail batches, Download backup | yes | no | no | no |
| AI features: invoice reading, report comments | yes | yes | no | no |
| Invoice PDFs | stored privately; uploaded by a login allowed on that venue; opened through signed links | | | no |

"Anyone else" means: no login, the public key on its own, or a login with no role. Each is refused.
Today the owner's is the only login.

## How it is protected

1. **Logins.** Email and password, through Supabase Auth. Public sign-up is off (since 18 Dec 2026),
   so only the owner can make a login, in the Supabase dashboard. Email confirmation is on. New and
   changed passwords need at least 12 characters (since 19 Dec 2026).
2. **The database checks every request.** All eight tables are locked (B5, 15 to 18 Dec 2026): each
   one says who may read, add and change what, and the public key on its own reaches nothing. Three
   extra rules hold even in the SQL Editor: an audit period cannot move to another venue, a venue
   keeps its id, and the shared master list keeps no prices or suppliers (P1, 28 Dec 2026).
3. **New tables start locked** (B6.1, 19 Dec 2026). A table added later is reachable by nobody until
   it gets its own rules.
4. **The Worker** (the small Cloudflare program between the app and the outside services) holds the
   secret keys, so they are never in the app. It refuses any request without a valid owner or auditor
   login (B4, since 10 Dec 2026). Since 19 Dec 2026 it accepts only the app's own kind of AI request:
   one model, size limits, no web search or other paid extras (B6). A monthly spend limit is set on the
   Anthropic account (18 Dec 2026).
5. **Invoice PDFs** are in a private Storage bucket that only the Worker can reach.
6. **Old doors are shut:** the old API keys are switched off (19 Nov 2026), the public Storage rules are
   gone (19 Nov 2026), an old second Worker was deleted (18 Dec 2026), no GitHub access token is left
   (checked 20 Dec 2026), and of the apps connected to the GitHub account only Cloudflare is left (three
   never-used ones were removed 21 Dec 2026).
7. **The owner's own accounts** (GitHub, Supabase, Cloudflare, Anthropic) can change everything above.
   All four are protected by a second sign-in step: two-factor on GitHub and Supabase (since 20 Dec
   2026) and on Cloudflare (28 Dec 2026). The Anthropic Console has no password or two-factor setting
   of its own (sign-in is via Google or an email link), so Claude two-step verification is on instead
   (claude.ai → Settings → Account; it also applies to Console sign-in), and the account Jeremy signs
   in with is secured (28 Dec 2026).

## What was tested live

| What | When | Result |
|---|---|---|
| The old API keys from the repo's history | 19 Nov 2026 | refused (`401`) |
| The roles and helpers (B1) | 24 Nov 2026 | verify 30 of 30 ok |
| Desktop sign-in (r102), phone sign-in (r104) | 30 Nov, 9 Dec 2026 | all checks passed |
| The Worker's login check (B4) | 10 Dec 2026, probed 14 Dec | refused without a login; works with one |
| Each table's lock (B5.1 to B5.6) | 15, 16, 18 Dec 2026 | each verify all ok; the public key alone refused on all eight tables; the owner's own checks passed |
| Sign-ups off; old Worker deleted | 18 Dec 2026 | done and re-read |
| New objects start locked (B6.1) | 19 Dec 2026 | verify 14 of 14 ok |
| The Worker's AI limits (B6) | 19 Dec 2026 | deployed code identical to the commit; an allowed request works; a wrong model and a web-search request are refused |
| Minimum password 12; B4's test PDF deleted | 19 Dec 2026 | done and re-read |
| The whole database setup in one check (the final verify) | 20 Dec 2026 | 41 of 41 ok; the public key alone refused on all eight tables |
| Two-factor sign-in on GitHub and Supabase; GitHub access tokens | 20 Dec 2026 | on; none left (the old token is revoked) |
| Apps connected to the GitHub account | 21 Dec 2026 | three never-used ones removed; only Cloudflare left |
| Two-factor sign-in on Cloudflare; Claude two-step verification (covers the Anthropic Console) | 28 Dec 2026 | on (reported by Jeremy) |
| The master list keeps no prices or suppliers (P1) | 28 Dec 2026 | verify 10 of 10 ok; only the 17 approved fields left on all 66 products; the final verify 45 of 45 ok; the public key alone refused on all eight tables |
| The desktop after P1 (r107) | 28 Dec 2026 | 1 Up still shows its costs; saving a product unchanged gives no warning; the invoice-import check is still to come |

## Accepted risks (decided by Jeremy)

- **The code is public on GitHub** (16 Dec 2026). GitHub Free hosts the apps only for a public repo.
  The repo's files hold no working keys, and since 28 Dec 2026 no venue data: an old backup, `backup-pre-r18.json`, was removed. **Its history still holds that backup**: real
  costs for 8 products, 69 past prices, one invoice's lines, the venue's address and a manager's name (the
  alarm, safe and WiFi fields were blank). Cleaning the history is still to be decided.
  The history also holds one old invoice link; the file is gone,
  but the link would work again until 2036 if a file were stored at the same place, so **never upload
  invoice 94681023 for 1 Up again**. Plan: GitHub Pro first, then make the repo private.
- **Leaked-password protection needs Supabase Pro** (19 Dec 2026). Instead, passwords need 12
  characters.
- **The public key is public by design.** It is in the app's code, and on its own it reaches nothing.
- **There is no rate limit on AI calls.** The Anthropic spend limit is the backstop.
- **A login allowed on a venue can replace that venue's invoice PDFs** (an upload overwrites).
- **Backup files hold all the venue's data.** Keep them safe, and never put them on GitHub.

## Still to do

Everything else in the security work (B0 to B6) is done, the owner's account jobs included (28 Dec 2026).

- P3 (29 Dec 2026, not live): run `sql/p3-updated-at.sql`, then its verify and the final verify (which then has 47
  checks; until P3 has run, 5 of them fail), then push r109.
- After the next real invoice import on r107: the master sub-categories are still there (P1's L3).
- On next real use: an invoice read by the AI (W4); the first real Reports AI commentary; the phone's
  next Accept & sync (B5.4); the next Close period & roll over (B5.5: the console shows no
  `WRITE DID NOT LAND`, and the new period appears in the table).

## Before inviting an auditor or a client

Not yet. Three jobs come first (the "pre-invite gate" in `docs/auth-design.md` §4): stop two devices
overwriting each other's changes, and one venue's product save changing another venue's tare (written and
tested 29 Dec 2026, not live yet: "P3"); a check of the app for injected text; and decide how clients get their reports. After that, an invite is: the owner makes
the login in Supabase (Authentication → Add user), then two rows give it a role: one in `ap_profiles`
and one in `ap_memberships` (venue and role: `auditor` or `client`). Claude writes that SQL at the time.

## Undoing a piece

Ask Claude first: each undo reopens a door. Undo newest first. Afterwards the final verify shows what
changed.

| Piece | How to undo it |
|---|---|
| The save stamps (P3, once run) | revert the apps to r108 / r106 and reload every device first, then `sql/p3-rollback.sql` |
| The master list's approved fields (P1) | `sql/p1-rollback.sql`. It does not bring removed fields back: they are in the backup taken before P1 |
| The Worker's AI limits (B6) | put back `c308c10`'s `worker/auditpro-proxi.js` (dashboard paste or the API), then check its sha256 is `155f4abe…` |
| The Worker's login check (B4) | set `AUTH_MODE` to `report` and Deploy. Emergency only: it switches the login check off |
| New objects start locked (B6.1) | `sql/b6-1-rollback.sql`; answer Supabase's dialog with "Run without RLS" |
| A table's lock (B5.6 back to B5.1) | that step's `sql/b5-N-rollback.sql`, newest first |
| The roles and helpers (B1) | `sql/b1-rollback.sql`. B5 depends on it, so all of B5 would have to be undone first; that order was never tested, so ask Claude |
| Sign-ups off, minimum password | change the setting back in Supabase → Authentication |
| An app build | revert its commit and push |

## Backup and restore

- **Backup:** Finalise audit → Download backup (owner only). One is also downloaded after every
  rollover. It holds seven tables. It does not hold the invoice PDFs (they stay in Storage), the
  logins, or any key.
- **Restore:** there is no restore button, on purpose. A restore is done by Claude from a terminal,
  with the secret key, after a look at what is being replaced.
