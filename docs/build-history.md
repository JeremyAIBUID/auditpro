# Jeremyaibuild — build history (r79 → r101)

> **Not auto-loaded.** These are the full per-build write-ups, moved verbatim out of `CLAUDE.md`
> on 2026-11-17 when that file passed the 150k-character limit. `CLAUDE.md` keeps the standing
> rules, the data model, the traps and a condensed statement of each build's invariants; this file
> keeps the rest — the rationale, the live-data measurements, the harness results and the
> "deliberately NOT in this build" lists.
>
> The text is unchanged from `CLAUDE.md` as of commit `1e93799`, so every `index.html:NNNN` /
> `:NNNN` reference is as verified **at the build that wrote it** and has drifted since. Re-grep
> by name; never trust a line number from this file. Sections keep the old `CLAUDE.md` order,
> which is not strict build order.

## Contents
- Where a WRITE may land (r80)
- Pack size and case handling — r84, r85, r86, r87
- The matcher matched CONFIDENTLY TO THE WRONG PRODUCT (r88)
- A READ MUST NOT REPRICE THE CATALOGUE (r92)
- AN AGGREGATE PERCENTAGE NEEDS A DENOMINATOR TOO (r93)
- THE REPORT NOW DESCRIBES THE PERIOD IT IS TITLED WITH (r94)
- THE REPORT SELECTOR IS KEYED BY SESSION ID (r95)
- A GATE THAT NAMES AN UNFIXABLE PROBLEM IS NOISE — SO THE GRID CAME FIRST (r96)
- A PASSIVE ALERT NOBODY READS IS NOT A GATE (r97)
- A SILENT FAILURE IS INDISTINGUISHABLE FROM AN EMPTY ACCOUNT (r98)
- A BACKUP IS THE ONLY COPY THAT SURVIVES THE SERVER (r99)
- Mobile add-product schema (r79)
- Invoice Matching Logic (the pre-split text)
- Signed purchases, % floors, stock adjustments, type-ahead (r81 → r83)
- Key Functions — Desktop (the full annotated list as at r99)
- THE SERVICE-ROLE KEY LEAVES THE BROWSER (r100) — written here directly, not moved
- THE APP STOPS USING THE LEGACY ANON KEY (r101) — written here directly

---

## Audit period lifecycle — where a WRITE may land (r80)

### Where a WRITE may land (r80)
`currentSession(c)` deliberately falls back to a **finalised** period so the DISPLAY always has
something to show. For a **write** that fallback is silent data loss: `computeVariances` takes
the FROZEN branch for any closed period and never scans `client.deliveries`, so an invoice
booked there never reaches variance — and the r61 guards then refuse to let the user edit or
delete it back out. The live September 2026 period hit exactly this.

**Every import/adjustment path resolves its target through `importTargetSession(c)`, never
`currentSession()`.** It returns `{session, reason}`:
`'ok'` (an open session) · `'none'` (no sessions at all — callers may bootstrap one) ·
`'closed'` (sessions exist but none open — **REFUSE the write**).

- `refuseWriteNoOpenPeriod(c, what)` alerts and returns `true` when the caller must stop.
  `noOpenPeriodText()` is the ONE wording, shared with the pre-commit banner, so the warning
  and the refusal say the same thing. Wired into `applyInvoiceToProducts`,
  `applyDumpEnrichment`, `addDumpInvoiceToClient` and `saveManualInvoice`.
- `validateInvoiceImport` gained a **`block`**-level "no open period" message (check C), and
  gates its period-containment messages off when there is no target — otherwise it would nag
  about a period the invoice can never reach.
- **`applyInvoiceToProducts` return contract:** `false` means REFUSED and is the ONLY `false`;
  success *and* the other early aborts all return `undefined`. Callers **must** test
  `=== false` — `!applied` would treat a successful import as a failure.
- **`rolloverPeriod()` sets `openDate` from the prior period's `closeDate`,** not from the
  `#fin-next-date` input. That input is the planned NEXT COUNT date (typically a month ahead);
  using it produced a period whose `openDate` was in the future and after its own `closeDate`,
  which made r78's out-of-period check cry wolf on every real invoice and stopped
  `resolveDeliveryPeriod`'s date branch ever picking the period. It is now stored separately as
  `sess.nextDate` — **planning only, nothing computes from it.**
- `invoiceLockedPeriod(c, d)` lifts the r61 resolution into a helper so `editInvoice()` can
  refuse at **open** time (it previously let the user re-type the whole invoice, then rejected
  it on save) and so the three pencil affordances render `🔒 Locked`.
- **Live data fix:** September 2026's `openDate` was corrected `'2026-09-21'` → `'25 Jul 2026'`
  in **both** `ap_clients.data.auditSessions` **and** `ap_audit_sessions` — the latter
  **overwrites** the client copy at `dbLoadAll`, so patching only one lets the stale value win.

---

---

## Pack size and case handling (r84 → r87)

_The closing "Case handling" note still describes the `|| 12` fallback; r87 replaced it with ×1 and a flag (see the r87 section)._

### Case handling — a pack size is CONFIRMED, never decided (r84)
**There were SIX independent `|| 12` fallbacks.** `countToUnits` is only one of them, and for
the count path it never even fires: **`finaliseStocktake` expands `Cases` to base units and
RELABELS the entry to a base unit** before `countToUnits` ever sees it. That is what made the
live corruption invisible — LINDAUER BRUT 200ml (no `caseSize`) counted as "4 cases" was stored
as `{"qty":56,"unit":"Bottles"}`, already 8 + 4×12, with no trace a case was involved, and the
error then propagated into the next period's `opening` through rollover's deep copy.

- **`validPackSize(raw)`** (`index.html:14886`) is the ONE rule: a **whole number, > 0,
  ≤ 500**. Returns the number or **null** — never `''`, never `NaN`, so nothing downstream can
  `|| 12` its way past a blank. **r85 gave mobile a byte-identical twin** (`mobile.html:2270`)
  and routed r75 (barcode link) and r79 (add-product) through it, so the rule now exists in
  exactly two places instead of five hand-written copies.
- The desktop count row has a **Pack cell** (6th column, inserted BEFORE the actions cell so
  `cells[0..3]` keep their indices for `readCountRow` and `buildCombinedTable`). Revealed by
  `stkSyncUnitRow` (`:14926`) exactly when the unit is `Cases` — r82's `saSyncUnitRow` pattern,
  walking the row instead of an id because count rows carry no ids. `visibility`, not
  `display`, so the column never reflows mid-count. Pre-filled from the catalogue; **empty and
  red-bordered when unknown**. `addRow` calls `stkMarkPack` after appending so the initial
  paint and every later edit go through the same rule.
- **`readCountRow` reports `caseSize` ONLY for a `Cases` row.** The cell stays pre-filled behind
  a Bottles row, and reporting that would claim a confirmation the user never made.
- **`resolveRowCaseSize(r, prodByName)`** (`:14959`) — `r.caseSize` first; a **mobile** row falls
  back to the catalogue (the phone only offers `Cases` when `caseSize` is set — r38
  `applyCaseOption` — and labels it `Cases (×24)`, so the stored number IS what the counter
  saw); otherwise **null**. There is no 12.
- **`finaliseStocktake` REFUSES** when any `Cases` row resolves to null, names the offending
  products, and writes nothing. It does not guess and it does not partially save.
- **Provenance (`_caseSize`, `_caseQty`, `_caseMixed`)** is written onto the closing entry.
  **Nothing computes from them.** They exist because the relabel destroys the evidence: "56
  Bottles" with no `_caseQty` is a genuine 56-bottle count; with `_caseQty` 4 / `_caseSize` 4 it
  is four cases of four plus eight singles. `_caseMixed` marks a product counted at two
  different pack sizes across areas, where a single `_caseSize` would be the same quiet lie.
- **`#manual-unit` (`index.html:668`) lost its `Cases` option.** `addStockItem` passes
  `hit.soldAs || manualUnit` and a catalogue product ALWAYS has a `soldAs`, so that dropdown is
  never consulted — offering `Cases` there implied a control that does not exist.

### Closing the last three pack-size holes (r85)
r84 fixed the desktop **count row**. Three ways to create the same corruption remained, all
confirmed by diagnostic, and one of them was the desktop's own scanner.

**FIX 1 — a `Cases` product cannot be saved without a pack size.** `saveProduct` accepted
`soldAs:'Cases'` with `caseSize` null; that is the state LINDAUER BRUT 200ml was in, and it is
what forced every count of it to be a guess. The refusal validates the **resolved** value, so a
legacy row with an unusable stored size must be corrected rather than silently re-saved.
- **r73's snapshot semantics are untouched.** The three branches (untouched → keep stored;
  deliberately emptied → clear; never rendered → preserve) are unchanged; r85 only **refuses**,
  it never writes. `caseSize` stays **optional for every other vessel type** — a bottle-sold
  product can still arrive in a carton.
- `parseInt(csRaw) || null` became `validPackSize(csRaw)`. **`parseInt('12.5')` is 12**, so a
  typed 12.5 was stored as a *confirmed* pack size of 12 — and the truncation happened BEFORE
  the new guard, so the guard would have passed it. Found by the harness, not by reading.
- `pfMarkCaseSize()` marks the label `Units per case *` and red-borders an unusable value while
  the modal is open. Purely presentational — it reads no field into the product.

**FIX 2 — mobile RELAXES the Cases refusal and prompts instead.** This is the counter-intuitive
one. r38 **disabled** the Cases option whenever `caseSize` was unknown; that never stopped
anyone counting cases, it just moved the count to the unguarded desktop, where the missing size
defaulted to 12. `applyCaseOption` now leaves Cases **selectable for every product** and labels
it `Cases (set size)`; `countUnitChanged(which)` (wired to `#scan-unit`/`#search-unit`) opens
`promptPackSize` on selection, and **cancel or an invalid entry reverts to the base unit**.
- A valid entry goes through `savePackSize(product, cs)` — a **minimal patch**, `{n, name,
  caseSize}` and nothing else. `caseSize` is already in `pushProductToSupabase`'s blank-guard
  list (r79), so this can only ever SET a size, never erase one.
- `applyCaseOption` still **never auto-selects** Cases, and still snaps back a selection carried
  over from the previous product.
- Cost: **zero taps when the size is known, one when it isn't.**

**FIX 3 — the 📦 CASE badge is a tap target.** It displayed the pack size read-only and
committed it unshown, which is exactly wrong for a product that arrives in several pack sizes:
scan the 24 carton, tap, type 6. It is now a `<button>` (44px) calling `editScanPackSize()`,
pre-filled with the current size, and it **selects Cases** on a valid entry so the number typed
is the number the line is expanded by. `setScanCaseBadge(caseSize, isCase)` has three states —
confirmed size / no size yet (amber) / hidden. **`isCase` gates it**: without that second
argument a unit scan of any product that merely *has* a `caseSize` would have painted a CASE
badge over a Bottles line. No `casePacks[]` array — that is a schema migration for later.

**FIX 4 — `barcodeMatchKind` desktop parity.** Mobile grew the case/unit discriminator in r74;
`index.html` had **zero** occurrences of it, while `productBarcodes()` folded `caseBarcode` into
the flat match set — so a scanned CARTON matched the product and booked **one base unit**. A
live undercount, failing in the **opposite** direction to the old mobile bug.
- Ported verbatim; it must test `caseBarcode` **explicitly and FIRST** (every merge path unions
  the case code INTO `barcodes[]`, so an "is it in `barcodes[]`?" test reads true for both).
- `processDesktopBarcode` now adds a **Cases row with the pack size pre-filled** into r84's Pack
  cell. Unknown ⇒ the cell stays **empty and red-bordered** and `finaliseStocktake` refuses;
  it is never guessed at 12.
- **`addRow(product, location, qty, unit, caseSize)` gained an optional 5th argument.** A case
  scan can match a **master** product this venue has no `products[]` row for, and `addRow`'s
  catalogue lookup would find nothing and leave the cell blank. Both routes go through
  `validPackSize`.

**The last gate on each side.** `finaliseStocktake` refuses a `Cases` row that resolves to null
(r84, unchanged); mobile's `addItem` refuses a `Cases` line whose product has no confirmed size.
Neither guesses.

**Fast mode was NOT given a prompt** — it is explicitly no-interaction, and warn-and-book-base-
units is correct there. Its validity *rule* was switched to `validPackSize` so a malformed size
books base units instead of being refused downstream by `addItem` and losing the line.

**Verified by a 66-check harness** (34 desktop / 32 mobile) running the **real** scripts in a
node `vm` against a DOM stub built from the real markup — including end-to-end
`addRow → readCountRow → resolveRowCaseSize → finaliseStocktake` arithmetic (4 cases of 4 + 8
singles = **24**, where the live bug stored 56) and every r73 preservation branch.

**The five terminal `|| 12` fallbacks were REMOVED in r87** — `countToUnits`, the live
delivery merge, `fallbackSessionPurchases`, the frozen closed branch and
`sessionOverallVariancePct`. **All five read FROZEN history**, which is exactly why the removal
was gated on a before/after harness over every stored period: changing them can silently
RE-VALUE closed periods. That gate has now been run — see the r87 section below.

### Pack size: one precedence order, and a mandatory field (r86)
Two related invoice defects, both confirmed by diagnostic before the fix and re-measured after.

**FIX 1 — the review modal's pack size is MANDATORY when the split checkbox is ticked.**
"Split into individual units — cost ÷ case size" IS the multiplier and the divisor, but "Units
per case" beside it was optional. Left blank, r57's `caseQty > 1` gate quietly no-oped: the line
stored as raw `Cases` with `caseSize` 0, and the two readers then disagreed about what it meant
— the live merge guessed **12**, the frozen snapshot expanded **×1**. Same invoice, two numbers,
decided by whether the period happened to still be open.
- `validPackSize` is the rule, unchanged (whole, > 0, ≤ 500, returns **null**). The refusal
  **names the offending lines** and writes nothing — the r84 `finaliseStocktake` posture.
- **`invRefuseUnconfirmedPack(id)` is the ONE decision point and the ONE wording** (the r80
  `noOpenPeriodText` pattern), called from two places: the modal's confirm button, **before**
  `closeModal` so the red-bordered fields are still on screen; and `applyInvoiceToProducts`,
  the choke point every import route funnels through. It returns **`false`** on refusal, so
  r80's "`false` is the ONE refusal signal" contract still holds and `applyDumpEnrichment`
  bails on `=== false` exactly as before.
- **"Ticked" means the control was actually OFFERED.** The checkbox is hardcoded-`checked` on
  every rendered row, including hidden plain-bottle lines, so `invSplitLineIsSplitting` tests
  the **wrap's visibility** as well. Unticked ⇒ the field stays optional, as before.
- `invMarkCaseSize` is presentational only (red border + `Units per case *`), and runs on
  first paint, on every keystroke, on the checkbox, and from `updateInvCaseSize` — one helper,
  so the paint can never disagree with the refusal.
- **Not covered, deliberately:** quick import and an un-reviewed dump card have no checkbox to
  honour, so nothing is refused there. A visible-but-UNTICKED `Cases` row can still reach the
  live merge's terminal 12 — narrowing that is a scope change, not this build.

**FIX 2 — the precedence inversion is gone.** All three purchase-expansion sites now read:

> **stamped size on the line/entry → catalogue `caseSize` → parsed from the name → 12**

`:6535` (live merge) used to put **prodMap FIRST**, so r57's carefully-resolved reviewed size
was discarded in favour of the catalogue's; `:6601`/`:6634` have always read the stamped size
first. The reviewed value is a per-invoice fact the user confirmed for THIS line — the same
reasoning that makes a r82 adjustment store its confirmed size. **Total line value is invariant
under the pack size** (`qty × cs` up, `cost ÷ cs` down), so the flip moves UNITS, never money.

**FIX 3 — the terminal `|| 12` was NOT removed** at any of the five history-reading sites. Only
the operand ORDER at `:6535` changed.

**Measured impact on live data: ZERO.** The real `computeVariances` was run from the pre-r86 and
post-r86 builds against the live `ap_clients` + `ap_audit_sessions` rows, for all 3 stored
periods **twice each** — as stored, and with the status forced to `reopened` so the live-merge
branch is exercised — diffing 11 numeric fields across 158 variance rows: **0 fields moved.**
Every stored case line either carries a `line.caseSize` equal to the catalogue's (12=12, 10=10)
or has no catalogue value at all. `CHURCH ROAD CHARDONNAY` on the `TRANSFER` delivery has no
size anywhere and still lands on the terminal 12 — a pre-existing guess, untouched here.

**Verified by a 108-check harness** (`verify-r86.js`) running the **real** desktop script in a
node `vm` against a DOM stub, plus a second context booting the **pre-r86 snapshot** so
"previously 12" is measured rather than asserted: reviewed 6 vs catalogue 12 gives **48 units
pre / 24 post**, and identical numbers in both builds wherever no reviewed size exists. It also
runs import → compute → **finalise** → recompute and asserts the purchase units, expected stock
and cost impact are unchanged by closing, plus r56/r57 expansion, r77 idempotency, r78/r80
guards, r81/r82 signed adjustments and the cost write-back gate, r83's hard catalogue binding,
r84/r85 pack-size rules and the period lifecycle.

### The terminal `|| 12` is gone — ×1 and a flag, never a guess (r87)

The five history-reading sites r84–r86 deliberately left alone now resolve through **one**
helper. `resolvePackSize(stamped, catalogue, nameForParse)` (`index.html:14916`) applies r86's
precedence — **stamped size → catalogue `caseSize` → parsed from the name → ×1** — running every
candidate through `validPackSize`, and returns **`{ cs, unknown }`**.

- **Why ×1 and not 12.** 12 has never once been right in the two real corruptions found:
  LINDAUER BRUT 200ml was a 4-pack (r84), the review-modal case a 6-pack (r86). A guessed 12 on
  a 4-pack overstates purchases by 200% and reads as a *plausible* number, so nobody looks at
  it. ×1 UNDER-states — and an under-count carrying a visible badge is recoverable: the user
  sets the pack size and the number corrects itself. A silent ×12 is not, because nothing ever
  says it happened.
- **`unknown` must never be inferred from `cs === 1`** — a confirmed pack size of 1 is legal.
- **A malformed STORED value falls THROUGH to the next candidate** rather than being coerced.
  Plain `||` would have multiplied by the string `'12.5'`; `parseInt` would have truncated it to
  12 (the r85 `saveProduct` trap). Live-measured: a stored `12.5` produced **12.5 units** pre-r87.
- **`countToUnits(entry, prod, packOut)` gained an OPTIONAL third argument.** Pass `{}` and it
  comes back with `.unknown`. All six existing two-arg call sites are unaffected.
- **An unexpanded case supplies QUANTITY but never a per-unit COST** — the same abstention r81
  applies to an adjustment (`costUnusable = lineIsAdj || packUnknown`). With `cs = 1`,
  `cost / caseSize` is the whole CASE price; asserting that as the per-unit cost would value
  every opening and closing BOTTLE at a case price, and the catalogue write-back would make it
  permanent.
- **The flag is visible without a click.** `packUnknown` / `packUnknownWhere`
  (`purchases` / `opening count` / `closing count`) ride on the variance row →
  an amber `📦 ?` badge on the purchases **cell**, a per-line chip plus an explainer inside the
  popover, and a `Pack ?` badge with a legend on the **PDF report**. `PACK_UNKNOWN_TITLE`
  (`:7424`) is the ONE wording, so the table and the popover can never disagree. The entry flag
  is **sticky** — a later well-formed line does not clear it — and survives the freeze, so a
  period closed while a line was unexpanded keeps saying so.

**Measured impact on live data: ONE product.** The real `computeVariances` was run from the
pre-r87 and post-r87 builds against the live `ap_clients` + `ap_audit_sessions` rows, all 3
stored periods **twice each** (as stored, and forced `reopened` so the live-merge branch is
exercised): **12,324 field comparisons across 316 rows, and every value move is on
`CHURCH ROAD CHARDONNAY`** — the `TRANSFER` delivery line `{qty:1, unit:'Cases'}` with no pack
size on the line, none in the catalogue (`caseSize: null`) and none in the name.
`purUnits 12 → 1`, `expectedNum 14.49 → 3.49`, `varMl −7120 → 1130`, `varPctNum −65.5% → +43.1%`.

- **Only in the REOPENED run.** September's frozen `purchases` already stores
  `{qty: 12, unit: 'Bottles'}` — the old guess was baked in at freeze time as base units, so the
  frozen branch never case-expands and reads identically in both builds. **r87 does not
  retroactively correct stored history**; it changes what that period recomputes to if it is
  ever reopened. The 12 is still sitting in the September snapshot.
- **DOLLAR fields moved: 0.** The money invariant holds on live data.

**The money invariant is NOT universal — know the second regime.** r86's cancel-out
(`qty × cs` up, `cost ÷ cs` down) applies only where the pack size **resolves**. Because r87
abstains from a per-unit cost when it does not, an **unresolvable *priced*** case line moves
`costPrice`, `costImpact` and `varVal`. Measured synthetically: a $120 case → pre-r87
`costPrice 10 / costImpact −120`, post-r87 `0 / 0`, with the row flagged. **No such line exists
in live data today** (the one unresolvable line is priced 0), which is why the live diff shows
zero dollar movement. The abstention is deliberate and protective — section S of the harness
confirms stock is then valued at the **product** cost, not the case price, and that the
catalogue is **not** repriced.

**Verified by `verify-r87.js`** — a four-part suite (scratchpad, not committed; the repo tracks
no harnesses): **161** core regression checks (the resolver rule, r56/r57, r77, r78, r80–r86,
the lifecycle, and `sessionOverallVariancePct`'s newly-added name-parse candidate), the
**live-data dual-build gate** above, the money-invariant measurement across both regimes, and
**32** render-surface checks driving the real `renderVarTable` / `calculateReportData` /
`renderReportDocument` — including a clean-venue **negative control**, because a badge that
always renders means nothing. `node --check` passes on all script blocks; brace balance 0.

**Harness lesson:** the r86 impact script hardcoded 13 field names and the variance row has
**19** numeric fields — it would have missed a move in `varMl`, which is precisely a field a
pack-size change moves. **Auto-derive the field list from the union of keys in both builds.**

### Case handling
`unionBarcodes()` flattens `barcode`, `barcodes[]` **and** `caseBarcode` into one flat match
set — so a case barcode matches but carries no signal on its own. **The discriminator must test
`caseBarcode` explicitly**, or a case scan books 1 bottle (the r74 bug on mobile, the r85 bug on
desktop). `barcodeMatchKind()` now exists in **both** files. `applyCaseOption()` still never
selects the Cases option — but since r85 it no longer **disables** it either: it prompts for the
pack size instead. `countToUnits`' `caseSize || 12` fallback turns an unguarded `Cases`
selection into a silent 12× inflation, which is why every path that can select `Cases` confirms
the size first.

---

---

## The matcher matched CONFIDENTLY TO THE WRONG PRODUCT (r88)

The invoice matcher never failed by refusing to match. It matched the wrong product and
rendered a green **"✓ Matched"** tick, collapsed — which is why four defects rode through a
whole live audit unnoticed. Confirmed by diagnostic against live Supabase rows before the fix
and re-measured after.

- **$1,164.72 of Speight's kegs** (4 × $291.18) matched a **master** product this venue does
  not stock, imported under the master's name, and `computeVariances`' catalogue filter then
  dropped them **in silence**. `SPEIGHTS SUMMIT ULTRA LOW CARB LAGER` read `purUnits −1`.
- Two catalogue typos (`KIRIN HYOKESU` / `HYOJETSU`) dropped two products into a five-way
  0.500 tie that array order handed to Lemon. **Fixed in the catalogue, not in code.**
- `applyInvoiceToProducts` had **four** name-resolution sites and they disagreed.
- **Quick import bypassed the not-matched gate entirely.**

### FIX 1 — SUPPLIER CODE IS THE FIRST MATCH STEP
Every Lion line carries a `productCode` that is stable across invoices even when the
description is not. Live proof: **1022075** appears on five Speight's Summit Ultra lines under
two different wordings ("…Ultra **Lager** 50L Keg" ×4, "…Ultra 50L Keg" ×1); **1000391** covers
"Speight's Mid Gold Medal Ale 12x745ml Bottles Carton" and "Speight's Mid Strength Gold Medal
Ale 12x745ml Bottles **Crate Wrap 17**". `supplierCode` was already on the product schema and
`matchPOSNameToProduct` already matched **sales** on it — it was simply never wired to invoices.

- `invMatchLine(client, item, supplier)` is now the **one** matcher, shared by the card and the
  review modal. Step order: **supplier code → barcode → exact name → normalised → partial →
  word overlap**. It returns `{ prod, kind, score, code }`.
- **`invCodeKey` is NOT `normalizeBarcode`.** A supplier code is an opaque key, so leading
  zeros are significant and must not be stripped; it trims, collapses whitespace, upper-cases.
- **A code is learned from a DECISION, never from a guess.** `applyInvoiceToProducts` stamps
  the code onto a matched product only when the match was **confident** (code/barcode/exact) or
  when a **human bound the row in the review modal**. The live data shows exactly why: Lion's
  `1264145` ("Kirin Hyoketsu Green Apple") word-overlaps onto `KIRIN HYOKETSU LEMON`, and
  stamping it there would promote a wrong answer to a permanent, *confident* mapping — the very
  failure this build exists to end. An unlearned code is logged, not silently skipped.
- **Preservation follows r73/r79:** a blank never overwrites a stored code, and a *different*
  stored code is **kept and reported**, never clobbered. `supplierCodeFrom` records which
  supplier taught us the code, so `invFindByCode` keeps it inside that supplier; an **unstamped**
  code (legacy, or typed into the product form) matches supplier-agnostically.
- `saveProduct` rebuilds the whole product object, so `supplierCodeFrom` is explicitly carried
  over **while the code itself is unchanged**. Editing or clearing the code drops the stamp —
  correct, because we no longer know who taught us the new value.
- **Mobile cannot erase either field.** `saveMobileProduct`'s object has no `supplierCode` key,
  and `pushProductToSupabase` spreads `{...cur, ...prod}` — an absent key preserves.

### FIX 2 — THE MASTER-PRODUCT LEAK
`findMatch` consulted `getMasterProduct(name)` at its **exact-name** step, which ran **before**
the venue's own normalised/partial/fuzzy steps. A line reading "Speight's Summit Ultra Lager
50L Keg" hit the master row of that exact name and never reached the venue's own
`SPEIGHTS SUMMIT ULTRA LOW CARB LAGER`.

- **(a) The master catalogue is no longer consulted for the match at all.** A venue product is
  always the better answer for that venue's invoice. The master row is still read separately as
  **enrichment** (density / vessel data — the r18 behaviour), which is all it was ever good for.
- **(b) A master-only resolution is surfaced as UNMATCHED** — a red "✗ N not stocked here" chip
  on the card, a red explainer in the modal naming the master row it found, and a refusal on
  quick import. The user must map it to a venue product or tick "Create as a new product".
- **READ SIDE — an orphaned `_cleanName` is not a usable purchase key.** The live delivery merge
  read `line._cleanName` FIRST and skipped fuzzy matching entirely. When that stored string names
  nothing the venue stocks, the line is now discarded and falls through to the ordinary fuzzy
  match (whose algorithm is untouched). This is what actually **recovers** the stored data.
- **The discard is no longer silent.** `computeVariances` collects every merged purchase key
  that is not in the catalogue and exposes it as `rows._orphanPurchases` / `rows._orphanLost`;
  `renderVarOrphanBanner` puts it on the Variance page above the table (`#var-orphan-banner`),
  and it runs **before** the empty-state early return, or a period whose only purchases are
  orphaned would show "no variance data yet" and nothing else.
- **Not every orphan is missing money, and a report that cries wolf gets ignored.** Live
  September has three orphan keys and only ONE is real. Two **supersession** tests, neither of
  which guesses at names:
  1. **same ref + same quantity** under a catalogue name — a stale twin left by the FIX 3 name
     split (`Corona Extra 330mL Bottle 24-Pack` 48 beside `CORONA - 330 ml` 48; `Lion Red 50L
     Keg` 1 beside `LION RED` 1);
  2. a catalogue-named entry whose `lines[]` cite **every** invoice the orphan's own `lines[]`
     cite — that entry already accounts for all of this orphan's contributions. This is what
     makes the report **self-healing**: once a reopened period re-derives the kegs from the
     delivery lines, the recovered entry cites those four invoices plus more and the dead key
     stops claiming a loss.
  **An invoice REF alone can never decide this** — one invoice carries several products, so
  "some entry mentions 94774304" is true of the Dashwood wine on the very invoice whose
  Speight's keg is genuinely lost.

### FIX 3 — ONE resolved name (there were FOUR, and they disagreed)
`invResolvedLineName(id, i, item)` is the single reader: the review modal's input when open,
otherwise **`_cleanName || item.name`**. `_cleanName` wins because it is the RESOLVED catalogue
name — the only string every reader agrees on; the raw invoice name is the last resort for a
line with no match at all.

- The divergent one was the **`session.purchases` loop**, which fell back to the raw `item.name`.
  On quick import the product was created/updated under its CATALOGUE name while its purchase
  was filed under the INVOICE name — an orphan key `computeVariances` drops on sight.
- The **master-write loop** was also a raw-name reader. That is how master grew
  `Speight's Summit Ultra Lager 50L Keg` next to the venue's own name — the very row the leaked
  match then resolved to. Writing the resolved name keeps the two converging instead of forking.
- The **delivery-line builder** additionally now stamps `_cleanName: lineName`. `...row` carried
  the name the matcher wrote when the CARD was built, which is not what the user may have just
  corrected in the modal (the modal maps a fresh row array and never writes back to
  `res._invoiceData`). The live merge reads `line._cleanName` first, so a corrected match used
  to reach `session.purchases` but not the merge — **and the merge wins**.

### FIX 4 — the quick-import gate
`invRefuseUnmatchedLines(id, rows)` is the ONE decision point and the ONE wording (the r80
`noOpenPeriodText` / r86 `invRefuseUnconfirmedPack` pattern). It returns **`true` when it
refused**, so `applyInvoiceToProducts` returns `false` and **r80's "`false` is the ONE refusal
signal" contract still holds** — `applyDumpEnrichment` bails on `=== false` exactly as before.

- It works in **both** modes: with the modal open it reads the live binding; on quick import
  (no inputs at all) it reads the row the matcher produced.
- The gate sits with the r80 and r86 refusals, above every write, so a refused import leaves
  nothing behind — no product, no delivery, no session purchase. It also covers the **dump**
  path, which never opens the modal.
- **Quick import now means "everything is already matched — just book it."** A genuinely new
  product goes to the review modal. That is a deliberate narrowing: blind-creating products from
  AI-parsed names is how this catalogue ended up with `CORONA - 330 ml` beside `CORONA - 355ml`.

### FIX 5 — a wrong match is VISIBLE
- **Three states, not two.** `INV_CONFIDENT_KINDS = ['code','barcode','exact']` — an identity,
  so **green and collapsed**. Everything else (`normalised`, `partial`, `fuzzy`) reached its
  answer by discarding volume, pack size or word order, so it is **amber, EXPANDED**, with a
  banner naming what it matched and how (`word overlap 0.50`). **Normalised is amber on
  purpose**: it strips volumes, so `CORONA - 330 ml` and `CORONA - 355ml` collapse to one string.
- **The name field is BOUND, not merely non-empty.** `checkInvoiceReady` tested
  `nameEl.value.trim()` and nothing else, so any text passed — a typo, or the master name a
  leaked match had already filled in. `invNameBinding(id, i)` returns `'catalogue'` (the typed
  name IS a venue product), `'new'` (it is not, and the user ticked "Create as a new product"),
  or `''` (blocks Confirm and refuses quick import); **`null` means there is no input at all**,
  which tells the caller to fall back to the row data.
- **r82/r83's hard binding does not transfer wholesale** — the invoice modal must still be able
  to CREATE products (all 60 of this venue's arrived that way). So the rule is a binding OR an
  explicit consent, and nothing else. `invMarkName` is presentational only and reveals the
  "create new" tick exactly when the typed name is off-catalogue.

### FIX 6 — the fuzzy scorer is NOT touched
The word-overlap scorer and its tie-break (first-past-the-post on a strict `>`, so array order
wins a tie) are copied **verbatim**, including the original spacing, so the harness can compare
them character-for-character. The live delivery merge re-runs fuzzy matching on **every render**,
so changing the scorer silently re-values any reopened period and `freezeSessionSnapshot` bakes
it in. FIX 1 and FIX 2 remove most of the pressure on that path.

**Recommendation for a separate gated build:** the five-way 0.500 tie is decided by
`client.products` array order, which is meaningless. A deterministic tie-break (prefer the
longest shared-token run, then alphabetical) plus a **refusal** when the top two scores are
equal would turn a silent wrong answer into an unmatched line the user decides. That change
moves numbers on every reopened period and needs its own dual-build gate.

### Measured impact on live data (FIX 7)
The real `computeVariances` was run from the pre-r88 and post-r88 builds against the live
`ap_clients` + `ap_audit_sessions` rows, all 3 stored periods **twice each** — as stored, and
forced `reopened` so the live-merge branch is exercised. The field list is **auto-derived** from
the union of keys in both builds' rows (r86's harness hardcoded 13 names against a 19-field row
and would have missed `varMl`). **12,956 field comparisons across 316 rows; 12 fields moved, all
on ONE product:**

`SPEIGHTS SUMMIT ULTRA LOW CARB LAGER`, September 2026, **forced-reopened only**:
`purUnits −1 → 3` · `expectedNum −2.90 → 1.10` · `varMl 245046 → 45046` ·
`costImpact / varVal $1427.05 → $262.33` (a **$1,164.72** recovery, exactly the four kegs) ·
`varPctValid false → true` (the figure was suppressed by r81's one-unit floor at −2.90).

- **Nothing moves in the as-stored runs.** Frozen history is untouched; r88 changes what a
  period recomputes to **if it is reopened**. The orphan key is still sitting in September's
  snapshot, and the Variance page now says so.
- **Rows present in one build only: 0.** No row appeared or vanished.

### Verified by three harnesses (scratchpad, not committed — the repo tracks no harnesses)
- **`verify-r88.js` — 70 checks.** The shared matcher, supplier-code precedence and supplier
  scoping, the master leak, confidence, the name binding, the quick-import gate, and FIX 6:
  the scorer body is compared **character-for-character** against r87 (modulo indentation and
  two renames), and r87's own `findMatch` is **lifted verbatim out of the pre-change file** and
  run against the same catalogue so the tie-break is proven observably identical.
- **`verify-r88-e2e.js` — 68 checks.** Drives the REAL `applyInvoiceToProducts`: quick import
  refuses and writes nothing; the code match makes the master-named line importable and the
  purchase key IS the catalogue name; the code is remembered, never clobbered, never learned
  from an unreviewed weak match; plus r56/r57, r77 idempotency, r78, r80, r81 signed purchases,
  r83–r87 and the lifecycle. Includes a **negative control** — a clean venue must report no
  orphans, or a banner that always renders means nothing.
- **`gate-r88.js`** — the r86/r87 dual-build live-data gate above.

**Harness lesson:** quick import has **no split checkbox**, so r57's `casesplitEl?.checked` gate
is false and a case line is stored RAW (`qty 2, unit 'Cases'`) for the merge to expand at compute
time. Four harness assertions "failed" against that; running the same staging on the **pre-change
build** proved the behaviour byte-identical and the *assertions* wrong. Diff against the old
build before believing a red test.

---

## A READ MUST NOT REPRICE THE CATALOGUE (r92)

`computeVariances` performs a **WRITE inside a READ**: for every product it pushes the period's
resolved purchase cost onto `prodMap[name].costPrice` **and** `client.products[idx].costPrice`
(`index.html:7101`/`:7104`) — permanently, and on into every future period's valuation. r81/r82
gated that write on **PROVENANCE** (a supplier line may write, a stock adjustment may not) but
**never on PERIOD**.

That was harmless only because every caller computed the current period. **Build C will start
computing PAST periods on demand** — at which point simply GENERATING AN OLD REPORT would reprice
the live catalogue from frozen invoices. This had to close before anything computes a past period.

### The gate — identity against `currentSession()`, never `session == null`
```javascript
const activeSess = currentSession(client);
const isActivePeriod = !session
  ? !activeSess
  : (session === activeSess || (!!activeSess && !!session.id && session.id === activeSess.id));
```
Derived once beside the `isLive` classification (`:6617`) and added as **one more condition** on
the existing write — r81/r82's `costIsSupplier` test is untouched and still applies on top:
```javascript
if (purEntry && purEntry.costPrice && costIsSupplier && isActivePeriod && prodMap[name]) {
```

- **It must NOT key off the argument being null.** Build C will pass the current period
  *explicitly*, and that must still write. The decision is IDENTITY against the deterministic
  active-period selector, so `computeVariances(c, currentSession(c))` and `computeVariances(c)`
  reach the same answer.
- **Every other period fails the test for free.** `currentSession()` picks open → highest-seq
  non-`rolledover` → highest-seq, so a `rolledover` period is never chosen while a sibling
  exists, and a `reopened` period always has a higher-seq successor. Note this covers the
  **`reopened`** case, which is `isLive` — it takes the live merge branch, so a period-gate keyed
  off `isClosedSession` would have missed it entirely.
- **No sessions at all** ⇒ `session` and `currentSession()` are both null ⇒ the virtual
  delivery-only period is the only period there is, and keeps writing exactly as before.
- The flag is **per-call**, recomputed on entry, so an interleaved past/active/past sequence
  behaves correctly and never leaks.

### The read path is otherwise PURE (audited, r92 FIX 2)
Those two lines are the **only** mutation of client/catalogue state in `computeVariances` or
anything it calls. Everything else writes to locals: `deliveryPurchases`, `fallbackSessionPurchases`,
`frozen`, `refSets`, `orphanPurchases`, `orphanCounts`, `rows`. Both merge branches build entries
by spread (`{...entry}`), so `session.purchases` is never aliased or mutated.
`buildSalesDepletion`, `deliveriesForSession`, `resolveDeliveryPeriod`, `latestCostPrice`,
`resolvePackSize`, `compareSessions`, `prodDensity`, `matchPOSNameToProduct` and `parseCaseSize`
are all pure. `countToUnits` writes only `packOut.unknown` on the caller's own out-param.
**`backfillAndSortSessions` DOES mutate (`s.seq`) — but `computeVariances` never calls it**;
only `compareSessions` is reached, and that is pure.

### Measured impact on live data: ZERO — and the write is a no-op TODAY
Dual-build gate (`gate-r92.js`, the r86-r91 pattern): the real `computeVariances` from the pre-
and post-r92 builds against live `ap_clients` + `ap_audit_sessions`, all 3 stored periods **twice
each** (as stored, and forced `reopened`), field list **auto-derived** from the union of row keys
— **12,768 field comparisons across 304 rows, 0 moved, 0 rows in one build only.**

The gate also **measures the write itself** rather than trusting the claim: it snapshots every
catalogue `costPrice` around each run. **Neither build mutated the catalogue on any live run** —
confirming the write is reached but currently a **no-op**. This build is therefore purely
preventative on today's data, which is exactly why it must land *before* Build C, not after.

- **Every run starts from a FRESH deep clone.** Not cosmetic: the PRE build mutates the catalogue
  as a side effect of computing, so a shared client would let run N−1 contaminate run N and
  manufacture a diff that is really the old build's own leakage.

### The behavioural proof the field diff cannot give (`verify-r92.js`, 26 checks)
Because today's data makes the write a no-op, "it stopped writing" is **invisible** in a field
diff. Fixtures give a period a `costPrice` that DIFFERS from the catalogue, and assert **both**
directions against **both** builds — so "post blocks it" is measured against "pre allowed it":

| | PRE | POST |
|---|---|---|
| PAST `rolledover`, frozen cost 99 vs catalogue 40 | **40 → 99 REPRICED** | 40 → 40 ✓ |
| `reopened` (live-merge branch), supplier cost 55 | **40 → 55 REPRICED** | 40 → 40 ✓ |
| ACTIVE, session passed EXPLICITLY | 40 → 55 | **40 → 55** ✓ |
| ACTIVE, session auto-picked (null) | 40 → 55 | **40 → 55** ✓ |
| ACTIVE = a FINALISED period (no open session — the live shape) | 66 | **66** ✓ |
| adjustment-only entry (r81/r82) | 20 | **20** ✓ |
| adjustment + `_costFromSupplier` (r82 mixed entry) | 88 | **88** ✓ |
| no sessions at all (virtual period) | 55 | **55** ✓ |

**Deliberately NOT in this build** (Builds B/C/D): passing the session through to
`computeVariances` from `calculateReportData` (`:3799` still calls it without the session), the
trend chart's `_working`, `prevSess` resolution, the report selector, and any aggregate sanity
rule.

---

## AN AGGREGATE PERCENTAGE NEEDS A DENOMINATOR TOO (r93)

r81 suppressed a **per-product** variance % below one whole unit of expected stock; r91 carried
that into the PDF. The **AGGREGATES had no rule at all** — both the category total and the grand
total read `expectedVal > 0 ? (varianceVal / expectedVal) * 100 : 0`, so a **negative** expected
value printed a flat **0.00%** (which reads as "perfect" and RAGs **green** against every
negative threshold) and a positive-but-incommensurate one manufactured a headline. Both land on
the **cover page** and in the **AI commentary**.

Measured on live data, as Build C will compute it: **July's total expected is −$2,914.99 and
prints 0.00%** while carrying a **+$6,298.19** variance, with FOUR categories printing 0.00% and
flagged GREEN; **September's total prints +219.22%**.

### The rule — `aggVarPct(expectedVal, varianceVal)` → `{ valid, pct, reason }`
Two conditions that fail for **different reasons**, and the reason is carried so each surface can
say the right thing:

1. **`expectedVal >= AGG_PCT_MIN_EXPECTED_VAL` ($1)** — a MATERIALITY floor, the dollar analogue
   of r81's one whole unit. Non-positive is the important half: you cannot hold a negative value
   of stock, so there is no quantity to take a percentage OF. The floor is deliberately **low**,
   because it exists only to kill rounding dust. **An aggressive absolute floor was REJECTED** on
   two grounds: it is venue-scale dependent (a small venue's Misc category legitimately expects
   $30, and −5% there is a real finding), and **it cannot catch the live case anyway** —
   September's $1,345.48 is not a small number.
2. **`|pct| <= AGG_PCT_MAX_ABS` (100%)** — the COMMENSURABILITY test, and the one that actually
   catches September. It is the **scale-free** way of saying "expected is too small relative to
   the movement": a variance LARGER than the holding it is measured against has stopped
   describing shrinkage and is reporting that the two figures are not comparable quantities.
   Being a ratio it behaves identically at any venue size, which an absolute dollar floor cannot.

**The bound is INCLUSIVE, and that boundary is load-bearing.** A period that expected $4,295.02
and counted nothing is exactly **−100%** — real, meaningful and catastrophic, and it must still
print. August is that period on live data today.

`variancePct` stays a NUMBER (0 when suppressed) so existing numeric consumers are unaffected;
**`varPctValid`** is the flag, and **`varPctReason`** is `nonpositive` / `immaterial` /
`incommensurate` / `nonfinite`. A suppressed aggregate reuses r91's **`rptPctText` /
`rptPctColor`** verbatim — the objects carry the same `{ variancePct, varPctValid }` shape as a
product row, so an aggregate and a row cannot present suppression differently.

### THREE states, not two — and a $0 is not a pass
r91's per-product rule has only two states (colour by cost impact). Applied unchanged to a
CATEGORY it produced a **false all-clear on live data**: **Spirits holds ~19 products and NOT ONE
carries a `costPrice`**, so every dollar figure is $0.00 while the underlying UNIT variances are
real (15.5 units in August). A $0 cost impact there does not mean "nothing wrong", it means
**"cannot be assessed"** — on the venue's highest-shrinkage category. (Before r93 it read
`Action`, but only because a *fabricated* 0.00% fell below the Spirits +4% threshold: right
colour, invented reason, and the page printed "variance +0.0%".)

| State | Detected by | Presented as |
|---|---|---|
| **(a) genuine zero** | products priced, expected agrees with actual | **green / OK** |
| **(b) % suppressed, dollars real** | `varPctValid false` and abs(varianceVal) >= 1 | **amber / Watch**, coloured by dollars |
| **(c) NO COST DATA** | `pricedCount === 0` on a category that holds products | **grey / "Not assessed"** — never green |

- **(c) is detected on the COST DATA ITSELF** (`pricedCount` / `unpricedCount`, counted from the
  category's products), **not on "are all the dollars zero"**. An all-zero dollar figure is the
  *symptom*, and reading the symptom cannot tell a priced category that genuinely balanced from
  an unpriced one that was never measured.
- **`aggCatRAG` puts (b) before (c)**: real dollars are evidence, and evidence outranks the
  absence of it.
- **`ragClass`/`ragLabel` gained a `grey` state — and the old `ragClass` mapped every
  unrecognised value to `rag-red`**, so a new state had to be handled explicitly or it painted
  red. `ragLabel('grey')` is **"Not assessed"**, deliberately distinct from the pre-existing
  hardcoded **"No data"** badge used for a category that is *absent* from the report entirely.
- **`aggNoCostText(cat)`** is the ONE wording (`no cost price on N of M products`), shared by
  both category tables, the priority action and the AI context.
- **r91's `rptRAGSuppressed` is deliberately NOT modified** — it is the per-product rule, and
  changing it would move product statuses this build has no business touching. The gate proves
  per-product movement is **zero**.

### Every consumer, and what a suppressed value means there
| Surface | Decision |
|---|---|
| Cover / exec-summary **Overall variance** card | value stays the **dollar** figure; the sub-line becomes `% not meaningful — <reason> (expected $X)`, plus a line naming venue-wide unpriced coverage |
| Exec-summary **Variance by category** table | has **no dollar column of its own**, so a suppressed cell shows the **dollar figure**; state (c) shows **"Not assessed"**, never `$0.00`. Footnote names the affected categories and their missing cost data |
| **Variance summary by category** (p6) | already carries a `Variance $` column **immediately to the left**, so the cell shows **"—"** rather than duplicating dollars; footnote explains both suppression and "Not assessed" |
| **Category RAG** | `reportRAG` when valid; otherwise the three-state `aggCatRAG` |
| **Priority issues** | a suppressed category is flagged on **dollars** (`Wine variance $1,630.39 (% n/a)`) — the old test compared a 0 against a negative threshold and silently CLEARED it. State (c) raises **one** combined action naming every affected category (`No cost price on 23 products (Spirits, Sparkling, Misc) — variance cannot be valued`), ranked high because an unpriced category invalidates that slice of the audit rather than merely scoring badly within it |
| **AI commentary context** | state (c) is emitted as `NOT ASSESSABLE - no cost price on N of M products` with an explicit instruction never to call it balanced/clean/within tolerance; a suppressed (a)/(b) figure is emitted as dollars + `variance % N/A - <reason>`; a standing instruction forbids computing, estimating or implying a percentage for any N/A figure |

### FIX 3 — the trend plots a GAP, never a 0
A chart draws a **line** through its points, so a fabricated 0 is the same lie in graphical form
and is strictly **worse** than a gap: a line asserts continuity between the points it joins. So a
period with no meaningful % is **omitted from the line but kept in the table**, marked `% n/a`.
Three sources, one rule:
- the **working** period → `data.totals.varPctValid`;
- a **stored** `overallVariancePct` → re-validated through the commensurability bound (this is
  what catches September's frozen **+219.22%**). **A stored exact 0 is AMBIGUOUS** — the old
  `: 0` fallback wrote 0 for both a real zero variance and a suppressed one (**July is a stored 0
  whose recompute is null**) — so a 0 falls through to the recompute rather than being trusted;
- the **recompute** — `sessionOverallVariancePct` already returned null for a non-positive
  denominator, which is the behaviour this build generalises.

`freezeSessionSnapshot` now stores **null** instead of a fabricated 0, so the ambiguity stops
being created. It does **not** rewrite history. Two empty states: "finalise another stocktake" is
the wrong advice when the periods exist and it is their *percentages* that are unusable.

### Measured impact on live data (FIX 5)
Dual-build gate (`gate-r93.js`): real `computeVariances` **and** real `calculateReportData` from
the pre- and post-r93 builds, all 3 stored periods **twice each** (as stored, forced `reopened`),
field lists **auto-derived** from the union of keys, run in two scenarios — as shipped, and with
the session forced through to simulate Build C.

**44,724 field comparisons · 52 values moved · 0 rows asymmetric · PER-PRODUCT MOVEMENT: 0.**

| Movement | Runs | Cause |
|---|---|---|
| `Spirits.rag` **red → grey** | 6 shipped + 6 BuildC | state (c): 0 of ~19 products priced |
| `Sparkling.rag`, `Misc.rag` **green → grey** | 6 + 6 | state (c) |
| `Wine`, `Beer & Cider`, `RTD` **green → amber** | 2 each, BuildC | July: negative expected, real dollars (state b) |
| `Draught.rag` **green → amber** | 4, BuildC | July + September: negative expected |
| `TOTALS.variancePct` **219.22 → 0** (suppressed) | 1, BuildC | September as-stored, `incommensurate` |
| `Draught.variancePct` **284.47 → 0** (suppressed) | 1, BuildC | September forced-reopened, `incommensurate` |
| `priorityIssues` reordered | 2, BuildC | the fabricated `Spirits variance +0.0%` issue replaced by the dollar-stated and unpriced-cost actions |

New fields: `varPctValid`, `varPctReason`, `pricedCount`, `unpricedCount` on categories; those
plus `count` on totals. **Nothing moves in the as-shipped TOTALS** — August's −100% is valid in
both builds, which is the boundary case working.

**Verified by `verify-r93.js` — 52 checks**, driving the REAL `calculateReportData` and
`renderReportDocument` and comparing against the pre-r93 build so "it used to print 0.00%" is
measured: a negative expected (pre **0.00%** → post suppressed), a tiny positive expected (pre
**+19,900%** → post suppressed), a **healthy aggregate unchanged to the 4th decimal**, the exact
**−100% boundary preserved**, all three RAG states, the "Not assessed" render and its named
cause, the priority action, the AI context in both builds (pre handed the model
`Spirits: variance $0.00 (+0.0%)`; post hands it `NOT ASSESSABLE - no cost price on 2 of 2
products`), the trend gap, and `freezeSessionSnapshot` storing null. r92's 26 checks and its live
gate both still pass.

**Deliberately NOT in this build** (Builds C/D): passing the session through to
`computeVariances` from `calculateReportData` (`:3871` still calls it without one — which is why
all three periods report identically today), the trend chart's `_working` anchoring, `prevSess`
resolution, and the report selector.

---

## THE REPORT NOW DESCRIBES THE PERIOD IT IS TITLED WITH (r94)

`calculateReportData(client, session)` called **`computeVariances(client)` with no session**, and
said so in a comment: *"It targets the open / most-recent-with-purchases session; `session` here
drives period labelling."* So selecting ANY period produced byte-identical variance figures —
always the auto-picked current one — while the Purchase History page below had been
period-scoped since r81. A report headed **"September 2026" listed $2,653.20 of invoices beside
an executive summary reading "Purchases this period: $0.00."**

It stayed hidden because **the selector defaults to the last session, which is exactly what
`currentSession()` picks** — the default is self-consistent, and the contradiction only appears
once the dropdown is changed.

r92 stopped past-period computation from repricing the live catalogue; r93 added aggregate
sanity so the corrected figures can be presented honestly. This build makes the report actually
period-correct.

### FIX 1 — the pass-through, resolved ONCE
```javascript
const _reportSession = session || currentSession(client);
const varRows = computeVariances(client, _reportSession) || [];
```
`_reportSession` drives the variance rows, `periodDays`, `prevSess`, the purchase history AND
the trend anchor, so no two halves of the report can disagree about which period they describe.
`historyDeliveries` moved onto it too — it was already scoped, but off the raw `session`, so a
null session left it reading the global list while variance read the auto-picked period.

**A null `session` resolves to `currentSession()`, which is exactly what `computeVariances`
would have auto-picked** — so behaviour there is unchanged, *including r92's active-period write
gate*, which decides by identity against `currentSession()` and cannot tell the two forms apart
(r92's own check C proved this).

### FIX 2 — the trend anchor, and why it had to be the SAME commit
The trend substitutes `data.totals.variancePct` into whichever period `_working` matches.
`_working` was `currentSession(client)` **deliberately**: before FIX 1, `data.totals` always
described the auto-picked period, so the two agreed. **FIX 1 alone breaks that agreement** —
`data.totals` becomes the SELECTED period's while the anchor still points at the current one,
writing the selected period's total onto a period the report is not even about.

Measured, not asserted, by booting a third build with FIX 2 reverted:

| build | select P1 (−10%), P2 is current (−50%) | trend table |
|---|---|---|
| pre-r94 | totals −50% (P2's), anchor P2 | `P1 −10.0%`, `P2 −50.0%` — internally consistent |
| **FIX 1 only** | totals −10% (P1's), anchor P2 | `P1 −10.0%`, **`P2 −10.0%`** — corrupted |
| r94 | totals −10%, anchor P1 | `P1 −10.0%`, `P2 −50.0%` — correct |

`const _workingId = data.sessionId || null;` — **matched by ID, not object identity**, because
`data` may have been built before a reload rebuilt `client.auditSessions`, and an identity miss
would silently fall through to the stored/recomputed branch. `calculateReportData` returns
`sessionId` for this; it is passed on `data` rather than as a new `renderReportDocument`
argument so the report selector stays untouched (that is Build D).

### FIX 3 — `prevSessionOf(c, sess)`: chain, then seq, never position
`sessions.indexOf(session)` is **identity-based**. Pitfall #2: after a Supabase reload
`client.auditSessions` is rebuilt wholesale, so a session held from before it is a DIFFERENT
OBJECT with the same id — `indexOf` returns −1, `sessIdx > 0` is false, and `prevSess` silently
becomes null. Nothing throws. Every product then reads `noSalesPrev = true`, and
`deadStock = hasStock && noSalesNow && (prevSess ? noSalesPrev : true)` flags on this period
alone. **Measured: September's `noSalesPrev` count jumps 26 → 48 across a simulated reload in
the pre-r94 build; in r94 it is 27 either side.**

1. **`prevId`** — the explicit chain link `rolloverPeriod` writes on both ends. Exact when it
   names a real session, so it wins.
2. **the SEQ-ordered predecessor** — the latest session that sorts strictly before `sess` under
   `compareSessions` (seq → openDate → id), found by **scanning**, never by reading `arr[i-1]`.
   Legacy chains predate `prevId` (r64's own note), so seq is the fallback rather than the
   primary.

Verified order-independent: reversing `auditSessions` and stripping every `prevId` both give
identical answers (`July → null`, `September → July`, `August → September` — note **seq order,
not label order**).

### Measured impact on live data (FIX 4)
Dual-build gate (`gate-r94.js`), all 3 periods twice each (as stored, forced `reopened`), field
lists auto-derived: **22,250 comparisons · 2,093 values moved · 20 rows in one build only.**

| | PRE (always August) | POST (the selected period) |
|---|---|---|
| **July** opening / stock on hand | $4,295.02 / $0.00 | **$0.00 / $3,383.20** |
| **July** variance | −$4,295.02 | **+$6,298.19** |
| **July** report products | 48 | **53** |
| **September** opening / stock | $4,295.02 / $0.00 | **$3,383.20 / $4,295.02** |
| **September** purchases (exec summary) | $0.00 | **$1,576.36** |
| **September** variance | −$4,295.02 | **+$2,949.55** |
| **September** loss leaders | Dashwood SB −746.13 … (August's) | **Kirin Hyoketsu Lemon −158.40 …** |
| **August** — the auto-picked session | | **EXACT NO-OP** |

- **CRITICAL ASSERTION — August: 0 values moved, 0 asymmetric rows, and the whole
  `calculateReportData` payload is byte-identical.** Passing the auto-picked session explicitly
  changes nothing, which is what proves the pass-through only selects a period.
- **r92's invariant re-measured here: no run in either build mutated any product `costPrice`.**
- **Dead stock 0 → 17 on July and September is FIX 1, not FIX 3.** Pre-r94 every period read
  August's rows, where `actual` is 0 for everything, so `hasStock` was false and nothing could
  be flagged. July's `prevSess` is legitimately null (it is the first period), and September's
  resolves to July.
- **The exec summary and Purchase History still differ in DOLLARS, and always will.**
  `totals.purchaseVal` is units × catalogue cost **ex-GST, catalogue products only**;
  `purchaseTotal` sums `d.t`, the invoice total **incl. GST plus freight/levies**. The bug was a
  period with 9 invoices reporting **$0.00**; the invariant that actually holds is that **every
  invoice ref the variance side consumed appears on that period's Purchase History page**, which
  is asserted. (Separately, September's stored `d.t` sum of $2,653.20 is *below* its own line
  sums of $3,671.98 incl-GST — a pre-existing stored-total question, untouched here.)
- **August's $90 is an ADJUSTMENT** (`supplierTotal $0.00 / adjustmentTotal $90.00`), so its
  `purchaseVal` of $0.00 is correct r81/r82 behaviour, not a residual bug.

**Verified by `verify-r94.js` — 33 checks**: a closed period reads its own frozen purchases and
its own deliveries; July's opening is $0 and September's opening equals July's closing (the
chain carries); pre-r94 gave July and September identical figures; the reload test above; the
three-way trend comparison; r93's suppression still holds (no live period plots a fabricated
point, `% n/a` rows intact, infobox intact); and August's payload is byte-identical.

**Regression note:** `gate-r93.js` now reports per-product movement and "fails". That is
expected and correct — its pass condition was `perProduct === 0`, scoped to r93's claim that
*that* build touched aggregates only. r94 deliberately changes which period the rows describe.
r93's rules are regression-tested by `verify-r93.js` (52/52), which passes, as do r92's 26
checks and r92's live gate.

**Deliberately NOT in this build (Build D):** the report selector still seeds from the last
array element and keys options by array INDEX (`meta.sessionIdx`) rather than by id, and does
not follow `viewedSession`. r93's thresholds and r92's gate are untouched.

---

## THE REPORT SELECTOR IS KEYED BY SESSION ID (r95 — Build D)

r94 made the report compute for whichever session the selector names. **The selector itself was
still the last array-position dependency in the report path**: options were emitted by INDEX,
read back with `parseInt`, defaulted to `sessions.length - 1`, and the choice travelled as
`meta.sessionIdx`. Array order is not stable across a Supabase reload (pitfall #2) — and
`backfillAndSortSessions` **re-sorts the array on every load** — so an index captured before a
reload can name a different period after it. Same class of failure as the `indexOf`-based
`prevSess` r94 fixed.

`meta.sessionIdx` also reached `saveReportRecord`, which **WRITES** the report record onto
`sessions[meta.sessionIdx]` — so a shifted index filed the record against the wrong period
permanently.

### FIX 1 — id in, id out
`resolveReportSession(c, id)` is the ONE resolver, in the r80 `{ value, reason }` style:

| reason | meaning |
|---|---|
| `'ok'` | the id named a real session |
| `'fallback'` | it did not (deleted, or stale from before a reload) — the user is **told**, and the picker is re-pointed so the screen agrees with the report |
| `'none'` | this client has no saved sessions at all |

- Options carry `value="<session.id>"`; the read site resolves through the helper;
  `meta.sessionId` replaces `meta.sessionIdx`, **reusing r94's `data.sessionId` convention**
  rather than inventing a second one.
- The fallback is **deterministic** — `currentSession(c)`, else the highest-seq session — and
  never `arr[arr.length - 1]`. It is **announced**, not absorbed: an alert names the period the
  report is actually for.
- `saveReportRecord` resolves through the same helper, so the record lands on the right session.
- The empty-list sentinel changed from `value="-1"` to `value=""`, so a blank is `'none'` rather
  than a number that could be indexed with.

### FIX 2 — seeded from `viewedSession()`, scoped to tab-open
A report is a generated artifact for a **NOMINATED** period: wanting August's report while
browsing September is legitimate, so the report keeps its **own** selector and is **not driven
by `viewedSession` thereafter**. Seeding only removes the "why is it offering August?" surprise.

- The seed lives in `renderFullReportTab`, which is reached **only** from
  `switchRptTab('full')`. That is what scopes it to tab-open: changing the viewed period while
  the Reports tab is already open cannot re-target a report, because **nothing re-renders the
  picker** — `switchAuditPeriod` refreshes Variance / Purchases / Finalise and never Reports.
- Order: an **explicit choice by this user for THIS client** → else `viewedSession(c)` → else
  `currentSession(c)` → else the highest-seq session.
- `_fullRptPickedId` / `_fullRptPickedFor` record the choice, set by the select's `onchange`
  (`fullRptSessionChanged`). That handler records the choice and **nothing else — it must never
  touch `viewedPeriodId`**. Scoped by client id so switching venue starts clean.
- Until the user chooses, re-entry keeps following the viewed period; once they choose, re-entry
  preserves it. A remembered choice that no longer resolves falls through to the same seed.

### FIX 3 — newest first, by `compareSessions`
`reportSessionsNewestFirst(c)` sorts a **copy** descending by `compareSessions`
(seq → openDate → id), so a reload cannot reshuffle the list being chosen from. The `(status)`
annotation is kept. The old `'Period ' + (i + 1)` label fallback was index-derived and
meaningless once sorted; it is now `s.label || formatSessionLabel(s)`.

### Verified (FIX 5)
**`gate-r95.js`** drives the REAL `renderFullReportTab` in **both** builds against the DOM stub,
parses the `<option>` list each actually emits, resolves every option the way that build's own
read site does (pre-r95's expression transcribed verbatim from the snapshot), and diffs the
resulting report payload with **auto-derived** field lists:

**5,002 field comparisons across all 3 periods · 0 values moved · 0 asymmetries.** Every period
reached BY ID is byte-identical to the same period reached BY INDEX. This build re-keys the
selection; it changes no number.

The reorder test is the point of the build:

| chose | after a reload that reverses the array — PRE | POST |
|---|---|---|
| July 2026 | **August 2026** (wrong period) | July 2026 |
| September 2026 | September 2026 | September 2026 |
| August 2026 | **July 2026** (wrong period) | August 2026 |

**`verify-r95.js` — 26 checks**: newest-first ordering, unchanged when the array is reshuffled,
`(status)` kept, values are ids not indices; seeding from `viewedSession` for each period (PRE
always offered August); picking a report leaves `viewedPeriodId` untouched, and
`switchAuditPeriod` leaves the report picker untouched; an explicit choice survives tab re-entry
while an unmade one keeps following the viewed period; a bogus id lands on `currentSession` with
`reason:'fallback'`; `saveReportRecord` files against July after a reorder where PRE filed
against August; and an end-to-end `generateFullReport` drive confirming `meta.sessionId` ===
`data.sessionId`, no alert on a clean pick, and exactly one naming alert on a bogus id.

r94's 33 checks and gate, r93's 52 checks and r92's 26 checks + gate all still pass.
(`gate-r93.js` still reports the per-product movement r94 introduced — expected since r94, and
documented there.)

**Untouched by this build:** every number, r92's write-back gate, r93's suppression, and r94's
pass-through / `prevSessionOf` / trend anchoring. This build changed only WHICH session the
report is pointed at and how that choice is represented.

---

---

## A GATE THAT NAMES AN UNFIXABLE PROBLEM IS NOISE — SO THE GRID CAME FIRST (r96)

**42 of this venue's 60 products carry `costPrice` 0**, and **32 of the 50 products holding
stock in the current period cannot be valued — 64%**. There was **no bulk pricing surface and
no catalogue import anywhere in the app**, so closing that gap meant 42 separate modal
round-trips. A cost-price completeness **gate** is the next build; a gate naming a problem
nobody can efficiently fix just becomes noise, so the grid lands first.

**Products page → `$ Bulk cost pricing`** (`index.html:1215`) opens `#bulkPriceModal`
(`:2274`): every product listed with the context needed to price it — name, sub-category,
vessel/`soldAs` (+ pack size), unit volume, sell price, current cost — one inline box each,
one save. Default filter is **Needs a price** (`costPrice` falsy); **All products** is one
click away so an existing price can be corrected. Grouped by `CAT_ORDER_PROD`, then
`SUBCAT_ORDER`, then name A→Z — the Products page's own ordering.

### FIX 1 — the write footprint is FOUR FIELDS, and it is structural
The grid mutates, **in place**, exactly the four cost fields `applyInvoiceToProducts` already
writes on its existing-product branch:

> `costPrice` · `costPriceExGST` · `cost` (the display mirror) · `costHistory`

**It never rebuilds a product object.** Every other field — `n`/`name`, `cat`, `subcat`,
`soldAs`, `caseSize`, `caseBarcode`, `barcode`, `barcodes`, `unitVol`, `serveVol`, `serves`,
`tareG`, `fullG`, `density`, `sellPrice`, `idealGP`, `par`, `parunit`, `supplier`,
`supplierCode`, `supplierCodeFrom`, `sell`, `pc`, `pcv`, `_userAdded`, `serveVolGuessed` — is
never read into a form and never written back.

- **It deliberately does NOT route through `saveProduct`.** `saveProduct` REBUILDS the whole
  product from the modal DOM; it is safe only because r73's snapshot machinery, r85's Cases
  refusal and r89's uniqueness refusal all guard that rebuild. Driving it from a grid would
  mean populating every one of those inputs for every row, and any field left unpopulated
  would be **erased**. An in-place cost-only mutation is **strictly stronger** than
  reproducing r73's three branches: there is nothing to preserve because there is nothing
  else being written.
- **`pc`/`pcv` are deliberately not rewritten** — pour cost is a function of `sellPrice` and
  `serveVol`, which this grid does not touch, and the cost-only write in
  `applyInvoiceToProducts` leaves them alone for the same reason.
- **`cost` IS written**: it is the display string `renderProducts` prints in the Cost price
  column (`:6303`), a mirror of `costPrice`, not an independent field. Leaving it stale would
  print `—` beside a product that now has a price.
- **r89 and r85 are unaffected structurally, not by assertion**: names and vessel types are
  not editable here, so no edit made on this screen can create a duplicate name or an unsized
  `Cases` product. Every `<input>` the grid emits is a cost box — the harness counts them.
- **No master write, no cross-venue write.** `saveProduct`'s `syncFields` excludes `costPrice`
  on purpose (a price is per-venue) and `addToMasterCatalogue` never assigns a cost onto an
  existing master row. One `dbSaveProducts(c)` PATCH, and nothing else.

### FIX 2 — `costHistory` is appended on a CHANGE, never on a no-op
`applyBulkCostPrice(prod, price)` (`:6481`) is the ONE write, shaped exactly like
`applyInvoiceToProducts`' existing-product branch and **gated on a real change**. Returns true
when it wrote.

- A **no-op edit appends nothing** — typing `$3.5` into a product already stored at `3.50`
  leaves the product **byte-identical**.
- **A price of 0 never reaches it**, so it can never record the `{price: 0, source: 'manual'}`
  non-decision that **56 of the 60 live products already carry** from `saveProduct`'s
  new-product branch (a blank form logged as a pricing decision). That existing bug is
  **measured** by the harness, not assumed — and deliberately **not fixed here**, because
  rewriting `saveProduct`'s history rules is a data change this build has no business making.
- `bpCostFields(price)` (`:6469`) is the projection, derived exactly as `saveProduct` does:
  ex-GST is `price / 1.15` and `cost` is `price > 0 ? '$' + toFixed(2) : '—'`. The harness
  drives the **real `saveProduct`** for the same six prices and compares, so "the same way" is
  measured rather than claimed.
- Source stamp is **`BULK_PRICE_SOURCE = 'bulk price edit'`** (`:6455`) — distinct from
  `manual`, `manual edit`, `invoice` and `barcode scan`, so provenance stays legible.

### FIX 3 — A BLANK BOX IS NOT $0.00, and the UI cannot let you think otherwise
`BP_BLANK_MEANS_TEXT` (`:6460`) is the ONE wording (the r80 `noOpenPeriodText` pattern), used
by the standing note above the grid, the summary, the empty-save message and the refusal — so
the instruction and the refusal can never drift apart.

`bpReadDraft(name)` (`:6529`) returns a state, and **each one fails for a different reason**:

| typed | state | presented as |
|---|---|---|
| empty / whitespace | `blank` | grey `unchanged`; the product is not touched |
| the stored figure (`3.5`, `$3.50`) | `same` | grey `no change`; **no costHistory entry** |
| a new figure | `change` | green `$3.50 → $12.50` on the row |
| `abc`, `12abc` | `bad` | red `not a number` — **refuses the batch** |
| `-5` | `bad` | red `negative` |
| **`0` / `0.00`** | `bad` | red **`blank ≠ $0.00`** |

- **A typed 0 is REFUSED, not accepted as "clear the price."** Blank already means unchanged,
  so 0 would be the one input whose meaning had to be guessed — and writing it would put a
  $0.00 pricing *decision* into `costHistory`, the exact bug above. Refusing is what keeps
  blank-vs-zero unmistakable, which is the whole point.
- **The box is `type="text"`, not `type="number"`.** A number input silently yields `''` for
  unparseable input, which the grid would then read as **"unchanged"** — the silent no-op the
  rule exists to prevent. Text lets `bpReadDraft` see what was actually typed and refuse it
  **by name**. `$`, thousands commas and stray spaces are tolerated because that is what a
  person types off an invoice; everything else fails loudly. `Number('')` is 0, so the
  emptiness test runs **before** the finite test or junk would quietly price at zero.
- **`bpRefuseInvalidPrices`** (`:6744`) is the ONE refusal and the ONE wording, returns `true`
  when it refused. One unreadable row **refuses the whole batch** and writes nothing (the r84
  `finaliseStocktake` / r86 pack-size posture) — never a partial save. It then forces the
  filter to **All products** and clears the search, so the named rows are **on screen** when
  the refusal is read (the r86 posture).
- `bpMarkRow` (`:6696`) is **purely presentational** (the r85 `pfMarkCaseSize` posture): it
  reads no field into a product and writes none.

### FIX 4 — the draft map is the authority, not the DOM
`_bpDraft` is keyed by canonical product **NAME**; `_bpNames` maps row seq → name and is
rebuilt on every render. A value typed and then filtered or searched **off screen still
saves** — otherwise changing the filter would silently discard work the user believes they
entered. The seq is the handler token: a product name is **never** interpolated into an
`oninput` attribute (r71/r83 — a name carrying a quote breaks the dispatch).

**Pitfall #2 throughout:** every read and every write re-resolves by name with `findIndex`,
including a second resolve at write time. A reload that rebuilds and reorders
`client.products` still prices the right product; a product that vanishes between typing and
saving is **refused by name**, not silently skipped.

### Verified — 86 checks + a dual-build live-data gate
**`verify-r96.js` — 86 checks** (scratchpad, not committed; the repo tracks no harnesses),
driving the REAL `openBulkPricing` / `bpRenderList` / `bpInput` / `saveBulkCostPrices` in a
node `vm` against the DOM stub.

**The load-bearing claim of this build is a NEGATIVE one** — "cost price and nothing else" —
so the footprint checks **diff whole product objects and derive the changed-key set**, never
list the keys expected. A hand-listed expectation cannot catch a field nobody thought about.
On the live catalogue, pricing all **23 unpriced spirits in one save** yields a changed-key
set of exactly `[cost, costHistory, costPrice, costPriceExGST]` and leaves the other **37
products byte-identical**. Plus: the r73/r79/r88 field spot-check, ex-GST parity against the
real `saveProduct`, every validation state, one-bad-row-refuses-all, draft survival across
filter/search, list order and per-row context, reload/reorder resolution, the r89 duplicate
refusal, the persistence footprint (**exactly one PATCH**, zero `ap_master_products`, the
other venue byte-identical), and negative controls — including that **pre-r96 has no such
surface at all**.

**`gate-r96.js` — the r86–r95 dual-build live-data gate.** Real `computeVariances` **and**
real `calculateReportData` from the pre- and post-r96 builds, all 3 stored periods **twice
each** (as stored, forced `reopened`), field lists **auto-derived** from the union of row keys:

> **23,666 field comparisons · 0 values moved · 0 new fields · 0 rows in one build only.**

**r92's invariant re-measured here, and it matters more than usual in this build:** no run in
either build mutated any product `costPrice`. r96 is a build *about* writing `costPrice`, so
proving that merely COMPUTING still writes nothing is what separates "the grid writes prices"
from "the app started writing prices."

r95's 26 checks + gate, r94's 33 + gate, r93's 52 and r92's 26 + gate all still pass.
`gate-r93.js` still reports the per-product movement **r94** introduced — and its output is
**byte-identical whether the "post" build is pre-r96 or post-r96**, which is the control
proving r96 contributes nothing to it.

**Deliberately NOT in this build (the next one):** the `noCostPrice` flag, any gate at
finalise or rollover, `needsInfoAlert`'s wording, and r93's `pricedCount`/`unpricedCount`.
`saveProduct`'s own `{price: 0, source: 'manual'}` history bug is measured here and left
alone.

## A PASSIVE ALERT NOBODY READS IS NOT A GATE (r97)

**32 of the 50 products holding stock in the counted period cannot be valued — 64%, of which
18 are Spirits**, the highest-shrinkage category in the building. r93 reports it as a "Not
assessed" RAG state; r96 built the grid that makes it fixable. r97 is the push, placed at the
two moments that are actually decisions.

Three findings shaped the build, and each one changed the design.

**(a) A PASSIVE ALERT ALREADY EXISTED AND WAS ALREADY IGNORED.** `needsInfoAlert` has flagged
`'cost price'` on its **first line** for many revisions — the red `!` nav badge, the
products-page banner and the per-row pill were all already lit, on **43 of 60 products**. A
72% hit rate is wallpaper, not a signal: it names no problem and offers no action. So r97 adds
**no new passive surface**. It makes the existing one specific and countable, and puts its one
new message where a decision is being made.

**(b) THE SCHEMA COULD NOT EXPRESS "GENUINELY FREE".** All 60 products carry `costPrice`
(0 or positive) — **0 are absent, so there was no null to promote** — and 38 carry a single
`{price: 0, source: 'manual'}` `costHistory` entry written by `saveProduct`'s new-product
branch from a blank form. PENGUINS GIN at 0 is **byte-identical** to a comped line. The
distinction therefore has to be **STATED, not inferred**.

**(c) A `qty` TEST WOULD HAVE MISSED EVERY UNPRICED SPIRIT.** 19 of September's closing
entries are weighed spirits stored as `{qty: 0, netWeightG: 798}` — the grams live in
`netWeightG` and `qty` is a literal **0** on every one of them.

> **Measured on live September: `countToUnits` finds 32 unpriced counted products; a
> `entry.qty > 0` test finds 14, missing 18 — and 17 of those 18 are Spirits.**

That number is the whole reason the rule exists. **Stock is resolved through `countToUnits`,
never `entry.qty`,** at every r97 read site.

### FIX 1 — `noCostPrice` is a SILENCER, not a value
One boolean, `noCostPrice: true`, set **only** by a deliberate human tick — `#pf-nocost` on the
product form (`index.html:2480`) and a per-row tick in r96's grid.

- **It is read by this gate and by `needsInfoAlert`, AND BY NOTHING ELSE.** Deliberately NOT
  wired into `latestCostPrice`, into r93's `pricedCount`/`unpricedCount`, into any valuation,
  or into anything that computes a number. Proven structurally: `noCostPrice` occurs at 9
  sites and is **absent from the brace-matched body** of `latestCostPrice`, `computeVariances`,
  `calculateReportData`, `countToUnits`, `aggVarPct`, `aggCatRAG`, `aggNotAssessable`,
  `freezeSessionSnapshot` and `reportRAG`. **The flag cannot reach a number to move it** —
  which is what makes this build safe to land on live periods.
- **Written only when ticked** (`:6155`), so an ordinary product gains no key and the catalogue
  does not widen by 60 rows. Unticking DROPS it, for free, by way of `saveProduct` rebuilding
  the whole object — the same self-clearing r79's `_userAdded` relies on.
- **`applyNoCostFlag(prod, on)` (`:7161`) is SEPARATE from r96's `applyBulkCostPrice`,** which
  stays byte-identical. That function's contract is "cost price and nothing else", and the way
  to keep it true is not to extend it. The flag write touches `costPrice`, `costPriceExGST`,
  `cost` and `costHistory` on **no path**: a free product is not a product priced at zero, and
  must never acquire the `{price: 0}` `costHistory` entry r96 refused to record.
- **Clearing deletes the key rather than storing `false`.** Harness-derived footprint (whole-
  object diff, never a listed expectation): set writes exactly `[noCostPrice]`, clear removes
  exactly `[noCostPrice]`, and clearing restores the product **byte-identically**.
- **Mobile cannot erase it.** `saveMobileProduct`'s object has no `noCostPrice` key and
  `pushProductToSupabase` spreads `{...cur, ...prod}` — an absent key preserves. No mobile
  change was needed or made.

### FIX 2 — WARN at finalise, NEVER block
`renderFinaliseUnpricedWarning(c, rows)` (`:7123`) fills `#fin-unpriced-warn` (`:1816`).

- **The banner is in the FIRST of the two identical `#finaliseModal` divs** (`:1807` and
  `:1834`). `getElementById` returns the first; **the second is dead and can never open**, so
  a banner placed there would never be seen.
- **It warns and never refuses.** It sits beside r84's pack-size refusal in `finaliseStocktake`
  (`:15298`) and is deliberately not one: r84 refuses because an unresolvable pack size makes
  the count itself **wrong**; an unpriced product makes the **valuation of a correct count
  incomplete**, and unit variance remains genuinely useful. A hard block here would corner the
  user on site at the end of a stocktake with no invoices to hand. Harness-proven:
  `finaliseStocktake` commits, the count is written in full, and no alert is raised.
- It is rendered on the **review screen** (`showStocktakeReview`), not at the moment of commit,
  because that is where it is still actionable — `finaliseStocktake`'s first act is
  `closeModal('finaliseModal')`. The commit path computes the same set and **logs** it.
- `unpricedForFinalise` unions the target period's stored closing (via `countToUnits`) with the
  rows staged on screen (whose `qty` IS the gram figure at that stage, pre-merge).
- **`finaliseTargetSession(c)` (`:7097`) was extracted** so the warning and the write can never
  describe two different periods.

### FIX 3 — SOFT-BLOCK at rollover
`rolloverPeriod` (`:15787`) asks a **second** confirm when unpriced counted stock remains.

- This is the **last moment the valuation can still be repaired**: afterwards the period is
  `rolledover`, and correcting it means the reopen → amend → re-close-oldest-first walk, which
  re-runs the live merge and can move unrelated figures.
- **It never refuses.** An unflagged free product would otherwise **strand the entire period
  chain** with no way forward — a far worse failure than an unvalued row.
- The original single confirm is **untouched**, so a fully priced venue sees exactly what it
  always saw. Verified: pre-r97 asks 1, post asks 2, yes rolls over, no stops it.
- **On live data today it is correctly SILENT** — `currentSession()` is August, whose `closing`
  is empty (0 entries), so nothing is counted and nothing is warned about.

### FIX 4 — `needsInfoAlert` reworded, not extended
- `productHasNoCostPrice(p)` (`:7007`) replaces the inline `!p.costPrice || p.costPrice <= 0`,
  so a ticked product stops appearing. The test is otherwise identical.
- The banner gains a **separate, countable** cost-price clause (`:6342`) with an inline
  `$ Price them` button into the r96 grid. "42 products have no cost price — their stock cannot
  be valued" beats "43 products have incomplete info", which is true of 72% of the catalogue.
- Measured: 43 of 60 lit, **42 of them for cost price** — which is why it earns its own line.
  Unflagged behaviour is unchanged from pre-r97 (43 → 43).

### FIX 5 — ONE venue-wide report action, for the residual r93 CANNOT see
`aggNotAssessable` requires `pricedCount === 0` for a **whole category**, so r93's action names
only categories where not one product is priced. Every unpriced product in a **partially priced**
category is invisible to it — **14 / 13 / 12** across the three live periods, silently excluded
from that category's dollar figures while the category itself reads as assessed.

- The line reports **that remainder and nothing else**, so the two can never say the same thing
  twice. It reads `totals.unpricedCount`, which r93 already computes; no new counting rule.
- **Severity uses r93's own shape — `residual * 2 + 8`, not an ad-hoc figure.** This is the same
  KIND of finding (stock counted but not valuable), and ranking two instances of one finding by
  two different formulas is how the weaker one silently loses its place. The `+8` sits just
  under r93's `+10`, so a category with NO priced product always outranks the scattered
  residual — the correct order, since r93's names whole categories.

| period | residual | severity | position |
|---|---|---|---|
| July | 14 | 36 | 3rd (dead stock 57, r93 56) |
| September | 13 | 34 | **3rd** — the tune; at `+6` it was cut 4th by a single `RTD −29.5%` (29) |
| August | 12 | 32 | **cut**, behind three genuine −100% variances (101/100/99) — correct, and must stay so |

### Verified — 81 checks + a dual-build live-data gate
**`gate-r97.js`** (the r86–r96 pattern): real `computeVariances` **and** real
`calculateReportData` from the pre- and post-r97 builds against live `ap_clients` +
`ap_audit_sessions`, all 3 stored periods **twice each** (as stored, forced `reopened`), field
lists **auto-derived** from the union of row keys:

> **23,666 field comparisons · NUMERIC/structural movement 0 · 0 new fields · 0 rows in one
> build only.** r92's invariant re-measured: **neither build repriced the catalogue.**

Movement is **classified**, because this build makes one deliberate presentational change: the
FIX 5 action text is reported separately (4 of 12 runs) so a pass can never quietly absorb a
numeric move that happened to land in the same bucket.

**`verify-r97.js` — 81 checks, all passing**, driving the REAL `finaliseStocktake`,
`rolloverPeriod`, `renderFinaliseUnpricedWarning`, `needsInfoAlert` and `calculateReportData`:
the weighed-Spirit catch **measured against a `qty` test in the same run**; finalise commits
with unpriced stock; rollover asks twice and takes yes; ticking the flag leaves
`computeVariances` and `calculateReportData` **byte-identical** and r93's counts and RAG states
unmoved; the `applyNoCostFlag` footprint **derived** from a whole-object diff; negative controls
on a fully priced venue and on pre-r97 (15 functions absent).

**Two harness lessons, both caught only because the results were checked against reality:**
- **A test can pass VACUOUSLY.** The first rollover trial ran against live data, where
  `currentSession()` is August with an **empty closing** — so the soft-block never fired and
  "ticking the flag removes the second confirm" passed while proving nothing. It now runs
  against a fixture where the current period **has** a closing.
- Three other "failures" were **over-tight thresholds in the harness**, not defects. Diff
  against measured reality before believing a red test — the r88 lesson again.

**Deliberately NOT in this build:** `saveProduct`'s `{price: 0, source: 'manual'}` history bug
(38 products — a data change, still out of scope), r93's counts/RAG/thresholds, r96's write
path, `latestCostPrice`, and any change that moves a valuation.

### `verify-r96.js` after r97 — and a prediction that was wrong
r97 breaks three of r96's 86 checks. **It was predicted that the FOOTPRINT assertion would be
the casualty — it was not.** A2/H3/K4 assert the grid's changed-key set is exactly
`[cost, costHistory, costPrice, costPriceExGST]`, and all three still **pass**: they type
prices without ticking anything, and `openBulkPricing` resets `_bpFree`, so no flag is written
on those paths. The prediction was made by reasoning about the code; the truth came from
running it. **Run the old harness before describing how the new build breaks it.**

What actually broke, and how each was repaired so the CLAIM survives rather than the assertion:

| check | why it broke | repair |
|---|---|---|
| **F15** | the save button reads `✓ Save 1 change`, not `✓ Save 1 price` — r97 widened the noun because the count now covers price changes **and** free ticks | assert the new label; the claim ("the button names the count") is unchanged |
| **H5** | "every input in the grid is a cost box" — there is now also `id="bp-free-N"` | admit the tick **BY NAME**, never by relaxing to "any input is fine" |
| **H6** | 5 rendered rows now emit 9 inputs | count **cost boxes** per row, not inputs |

H5's intent is the load-bearing part: **no name, vessel, volume or barcode input is reachable
from that screen**, which is what makes r89 and r85 structurally safe there. Relaxing it to
"any input" would have kept the harness green while silently retiring the thing it exists to
catch. Two checks were **added** instead — `H7` (a free tick appears ONLY on unpriced rows) and
`H8` (no identity/vessel input is reachable, asserted directly). **88 passing.**

**A harness that fails for the wrong reason trains you to ignore it** — but one loosened until
it passes is worse, because it still looks like cover.

---

## A SILENT FAILURE IS INDISTINGUISHABLE FROM AN EMPTY ACCOUNT (r98)

**This one happened live.** The Supabase project **auto-paused** (free tier pauses a project
after about a week idle) during a two-week absence. Its hostname stopped resolving — NXDOMAIN,
so **no HTTP conversation happened at all**. What the app then did:

1. `DB.get` caught the fetch rejection, retried once, and **returned `null`**.
2. `dbLoadAll`'s `if (dbClients && dbClients.length)` **skipped the block**.
3. Nothing threw, so **`dbLoadAll`'s own `catch` never fired**.
4. It ran to completion and **RETURNED TRUE**, logging `Loaded from Supabase — clients: 0`.
5. `renderDropdown` mapped an empty array to an empty string.

The result was **byte-for-byte what a brand-new account with no venues looks like** — no error,
no banner, no failure state. The owner only realised because he knew 1 Up should be there. **On
site mid-audit, that same silence reads as "my data has vanished."**

### FIX 1 — THREE outcomes, not one `null`
`DB.get` collapsed three genuinely different things into `null`. The distinction is drawn on
**whether an HTTP response was received**, which is exactly the line `fetch` itself draws
between rejecting and resolving:

| outcome | what happened | `reason` |
|---|---|---|
| **never reached** | fetch **REJECTS** — NXDOMAIN (a paused project), offline, TLS, CORS | `unreachable` |
| **answered an error** | fetch **RESOLVES**, `r.ok` false — RLS, 401, 5xx | `http` (+ `status`) |
| **genuinely empty** | `r.ok` true, rows `[]` — **a real answer** | `ok` |

`DB.getResult(table, params)` returns `{ ok, rows, reason, status, error }` in the r80/r95
`{ value, reason }` house style. **`DB.get` is kept as a back-compat wrapper** (`rows | null`)
so no other caller changes — and there were none: all four call sites are inside `dbLoadAll`.
`DB.upsertResult` / `DB.deleteResult` mirror it for the write side.

- **`ap_clients` is the read that DECIDES.** If it did not answer we know nothing about what
  venues exist, so `dbLoadAll` **returns false** instead of running on to `return true`.
- **A PARTIAL load is not a success either.** If `ap_clients` answered but `ap_audit_sessions`
  did not, periods are missing from the view — and a period that looks uncounted is one a user
  would **recount**. `dbLoadAll` returns false and the console says *do not recount on this basis*.
- Master-catalogue and batches failures are logged and tolerated — they degrade, they do not lie.

### FIX 2 — the banner is PERSISTENT, and denies the empty-account reading by name
`showPersistToast` fades after 1.8 s, which is exactly the wrong surface for a condition that
does not go away and that the user may meet mid-count. `renderDbDownBanner` builds on
`showLoadingBanner`'s existing fixed-top pattern rather than inventing a new one: red, `z-index`
10000, **no timeout**, with a **Retry** button (read-only — it re-runs the load and nothing
else, so it is always safe to press) and a *What does this mean?* button carrying the full text.

**`dbDownText(what)` is the ONE wording** (the r80 `noOpenPeriodText` / r86 / r96 pattern),
shared by the banner, every refusal and the sidebar badge, so they can never disagree. It says
in capitals that **THIS IS NOT AN EMPTY ACCOUNT**, and names the actual cause — a paused
Supabase project — and the fix.

### FIX 3 — the app must not LOOK usable
- **`renderDropdown` and `renderOverview` prefix an offline notice** while the backend is down,
  so neither can render as a normal empty state. Anything already in memory is still listed —
  the notice is a prefix, not a replacement.
- **`refuseWriteBackendDown(what)`** is the ONE refusal, returning **TRUE when it refused**
  (the r80 `refuseWriteNoOpenPeriod` / r84 / r89 convention). Wired into **eight** write
  entry points: `addClient`, `saveProduct`, `saveBulkCostPrices`, `applyInvoiceToProducts`,
  `saveStockAdjustment`, `importByCode`, `finaliseStocktake`, `rolloverPeriod`.
- **`applyInvoiceToProducts` returns `false`** — r80's ONE refusal signal — so
  `applyDumpEnrichment`'s `=== false` bail still holds.
- **`finaliseStocktake` refuses BEFORE `closeModal`**, so the review screen stays on the page
  while the refusal is read (the r86/r96 posture).
- **Deliberately left usable:** every READ — navigation, variance, reports, PDF export,
  viewing invoices, search. If the backend dropped *after* a good load, the in-memory data is
  real and the user should still be able to read it.

### FIX 4 — the WRITE side was worse than the read side
| function | before | after |
|---|---|---|
| **`dbSaveClient`** | **no `r.ok` check** and `showPersistToast('✓ Saved')` ran **unconditionally** — fetch only REJECTS on a network failure, so every **HTTP** rejection (RLS/401/5xx) reported **✓ Saved**. **A FALSE SUCCESS on the main persistence path.** No try/catch either, so a network failure **rejected the promise at 25 fire-and-forget call sites**. | resolves in every case, returns `true`/`false`, never claims a save that did not land |
| **`dbSaveSession`** | **ENTIRELY silent** — `DB.upsert` swallowed every failure into `null` and the return value was discarded. This is the **finalise / rollover / amend** path. | checks the result, names the period in the banner |
| **`dbSaveProducts`** | already detected its failures, but reported them in a **1.8 s toast** | same detection, routed to the persistent banner |

`reportWriteFailure(what, reason, status)` is the ONE write-failure surface. **An `http`
failure does NOT flip `_dbDown`** — the server is alive and rejected *this* request, so
refusing later writes would be wrong; only `unreachable` is a reachability claim.

### FIX 6 — the console and the badge stopped lying
`DB.init` printed `[AuditPro] Supabase connected → <url>` **having never contacted the
server** — it only checks that the config literals are non-empty. During the outage the
console and the sidebar both asserted a healthy connection. Now:
- `DB.init` logs `Supabase configured → <url> (not contacted yet)`;
- `dbLoadAll` logs `Supabase REACHABLE — ap_clients answered with N row(s)` **only after a
  read actually comes back**;
- `renderDbStatus` has **three** states — configured/connecting (grey), connected (green,
  earned), unreachable (red, click to retry).

### FIX 5 — MOBILE: same defect on the load path, REPORTED NOT FIXED
- **`loadProductsFromSupabase` (`mobile.html:1255`) is silent in four ways**: two bare
  `return`s (`!res.ok`, no client row), a `catch` that only `console.warn`s, and a success
  toast gated on `added > 0` — so "loaded nothing" and "failed to load" produce **identical**
  UI. It is called **fire-and-forget** at `:1251` (connect) and `:1563` (switch venue),
  **after** `toast('Connected to …')` and `showScreen('screen-areas')`. The phone therefore
  says *Connected* and starts a count against a stale or empty catalogue with no warning.
- **Mobile is less severe than desktop, for two measured reasons:** counts persist to
  `localStorage['auditpro_mobile_v1']`, and **the SYNC path is already loud** —
  `pushCountToSupabase` checks `res.ok`, paints a red persistent `#sync-status-row`, and points
  at the CSV download fallback. Work is not silently lost; it fails loudly at sync.
- **Not fixed here.** It needs a banner surface on the areas/count screen, the three silent
  returns separated, wiring at two call sites, the **byte-identical twin** discipline and its
  own version bump. That is its own build.

### Verified — 109 checks + a dual-build gate
**`verify-r98.js` — 109 checks, all passing** (scratchpad, not committed; the repo tracks no
harnesses), driving the REAL script in a node `vm` against a DOM stub, in **both** builds so
every "it used to be silent" claim is **measured**:

| scenario | PRE-r98 (measured) | POST |
|---|---|---|
| **unreachable** (NXDOMAIN) | `dbLoadAll` **returned TRUE**, no banner, **empty dropdown**, sidebar said **"Supabase connected"** | returns false, persistent banner, offline notice, 8 writes refused |
| **HTTP 503** | **returned TRUE** | returns false, `reason:'http'`, status carried |
| **partial** (sessions fail) | **returned TRUE** | returns false, "do not recount" |
| **genuinely empty account** | renders normally | **renders normally, NO banner** (the negative control) |
| **healthy load** | loads | **byte-identical dropdown markup** |
| **write, HTTP 500** | **"✓ Saved"** — false success | returns false, banner, "NOT saved" |
| **write, network** | **promise REJECTED** (×25 call sites) | never rejects, returns false |
| **`dbSaveSession` failure** | **no banner, no toast** | banner naming the period |
| **recovery** | — | banner clears, writes re-allowed |

**`gate-r98.js` — the r86–r97 dual-build gate, in two parts.**

**PART 1 (structural, corpus-independent):** a **mode-stack scanner** extracts 32 functions
from both builds and compares them byte-for-byte. **27 are IDENTICAL**, including
`computeVariances`, `calculateReportData`, `renderReportDocument`, `countToUnits`,
`resolvePackSize`, `freezeSessionSnapshot`, `sessionOverallVariancePct`, `aggVarPct`,
`aggCatRAG`, `reportRAG`, `buildSalesDepletion` and `latestCostPrice`. **CRITICAL compute
functions changed: NONE.** The 5 that changed are exactly the five this build edits —
`applyInvoiceToProducts`, `finaliseStocktake`, `rolloverPeriod` (one refusal line each) and
`renderDropdown` / `renderOverview` (the offline notice). *If the body is identical, no input
can make it produce a different number* — a stronger guarantee than a field diff.

**PART 2 (behavioural):** real `computeVariances` **and** real `calculateReportData` from both
builds, 3 periods × {as-stored, forced-`reopened`}, field lists **AUTO-DERIVED** from the union
of keys (the r86 lesson), a **fresh deep clone per run** (the r92 lesson — the PRE build
mutates the catalogue as a side effect of computing):

> **23,730 field comparisons · 0 values moved · 0 rows asymmetric · 0 fields in one build only.**
> **r92 invariant re-measured: neither build repriced the catalogue.**

**CORPUS NOTE — stated, not papered over.** The live gate could **not** be run against live
Supabase rows, because the project is paused and its hostname does not resolve — that is the
incident itself. The corpus is the **real production 1 Up Sports Bar client row** from
`backup-pre-r18.json` (54 products, as at 2026-06-13), extended into a three-period chain so
both the live-merge and frozen branches are exercised. Part 1 is corpus-independent and carries
the load here.

**Harness lesson:** the first run failed one check — `importByCode` validates the session code
**before** reaching the reachability gate, so the stub's empty input never got there and the
test passed on the *wrong* alert. Fixed by giving the test a valid code, **not** by loosening
the assertion (the r97 lesson: a harness loosened until it passes still looks like cover).

**Deliberately NOT in this build:** mobile (above), an offline write queue, and any change to
`latestCostPrice`, r93's thresholds, r96's write path or r97's flag.

## A BACKUP IS THE ONLY COPY THAT SURVIVES THE SERVER (r99)

r98 made a silent backend failure **honest**. It did not make the data **recoverable**. The
incident behind both: the Supabase project auto-paused after two weeks idle, its hostname
stopped resolving, and the app loaded nothing at all.

**THE DATA SURVIVED BECAUSE THE PROJECT WAS PAUSED, NOT DELETED — luck, not design.** The three
live audit periods, their invoices and their closing counts existed ONLY on that server. The
only local copy of anything was `backup-pre-r18.json`, taken by hand on 13 June, which predates
all three periods and contains none of them.

### FIX 1 — ONE file that can rebuild a venue from nothing
**Finalise audit → `⬇ Download backup`** (`index.html:1697`) exports **all four tables
`dbLoadAll` reads** — confirmed against `dbLoadAll`, which reads `ap_master_products`,
`ap_clients`, `ap_audit_sessions` and `ap_batches`, in that order, and nothing else.
`BACKUP_TABLES` (`:17739`) is that list, and the harness asserts it IS those four.

- **`ap_audit_sessions` is NOT redundant with `ap_clients.data.auditSessions`.** `dbLoadAll`
  loads the client row FIRST and then **overwrites** each matching session from the table, so
  the **table copy wins**. That is the r80 live-data lesson exactly: September's `openDate` had
  to be corrected in BOTH stores, because patching only the client copy let the stale table
  value win at the next load. A backup holding one copy could not reproduce the venue, so both
  are captured and the header counts them **separately** (`auditSessionsInClient` /
  `auditSessionsInTable`) so a reader can see they may disagree.
- **Whole tables, every venue** — not only the active one. The venue in the *filename* is the
  one the backup was taken from; `_backup.scope` says so in the file.
- **The header block answers "what have I got and is it complete?" without parsing the body:**
  `schemaVersion`, `build`, `takenAt` (ISO) + `takenAtLocal`, `trigger`, `closedPeriod`,
  `source.{supabaseUrl, projectRef}`, `rowCounts`, a per-table `contains` note, a per-venue
  summary, `sensitive`, `restore`, and **`notIncluded`** — invoice PDFs (Supabase **Storage**,
  not a table; `d.pdfUrl` points into the private `Invoices` bucket), `ap_mobile_counts`
  (transient handoff staging), `ap_products` (legacy/unused), and **no API key of any kind**.
  "Whether it is complete" is only answerable against a **stated** definition of complete, so
  the exclusions are a named constant (`BACKUP_NOT_INCLUDED`, `:17749`), not prose.
- **`backup_taken` and `note` are ALSO emitted at the top level**, matching this repo's existing
  `backup-pre-r18.json` byte-for-byte in shape, so anything written against that file reads this
  one.
- **The harness found a real bug in this build's own header code.** `_salesBlacklist` is an
  **OBJECT** on live data — `{cats: [], products: []}` — **not the array CLAUDE.md described**
  (corrected below). A plain `.length` on it returned `undefined` and `JSON.stringify` then
  **dropped the field entirely**. Counted for both shapes now. The first assertion failed for
  the wrong reason, and in failing exposed the right one.

### FIX 2 — read FRESH, and REFUSE rather than write a partial file
`fetchBackupTables()` (`:17836`) deliberately does **not** serialise `clients` /
`masterProducts` / `batches` out of memory. In-memory state can be mid-edit, **half-loaded**
(r98's `dbLoadAll` returns false on exactly that — `ap_clients` answered but
`ap_audit_sessions` did not, so the periods in memory are incomplete), or stale behind another
device's write. A backup is only worth taking from the authority.

- Every read goes through **r98's `DB.getResult`**, so the three outcomes stay distinguishable:
  `unreachable` (fetch REJECTED — no HTTP conversation at all, a paused project), `http` (the
  server answered and refused) and a **genuinely EMPTY** table. **Only reason `'ok'` is
  accepted.**
- **An empty table is a clean READ.** `ap_batches` legitimately holds **0 rows** at this venue
  today and must never refuse. That negative control is what stops the refusal becoming
  wallpaper — the r97 `needsInfoAlert` lesson.
- **Any failing table refuses the WHOLE export and writes nothing**, naming the table (the r84
  `finaliseStocktake` / r86 pack-size posture). `backupRefuseText()` (`:17856`) is the ONE
  wording — the r80 `noOpenPeriodText` / r86 / r96 / r98 `dbDownText` pattern — shared by the
  button and the rollover snapshot, and it says *why*: a file missing `ap_audit_sessions` looks
  complete and would be **trusted**.
- Ordered `?order=id.asc` on every table (all four carry `id SERIAL PRIMARY KEY`), so two
  backups of the same data are byte-comparable.
- **Not gated on `dbIsDown()`.** A backup is a READ, and r98 leaves every read usable —
  attempting it IS the retry, since the project may have been resumed. And a successful backup
  read does **not** clear `_dbDown`: that state belongs to `dbLoadAll`, and the banner would
  otherwise lie about what is *loaded*.

### FIX 3 — AUTOMATIC snapshot at rollover
Rollover is the deliberate, infrequent moment a period stops being editable and becomes locked
history, which makes it the one checkpoint worth taking unprompted.
`backupSnapshotAfterRollover()` (`:18026`) is called from `rolloverPeriod` (`:15975`).

- **It waits on the rollover's three writes, and that is the point.** Those writes were
  fire-and-forget; reading the server first would capture the state **BEFORE** the rollover and
  produce a snapshot missing the very thing it was taken for. The promises are now **captured**
  into `_rollSaves` (`:15961`) purely so `Promise.allSettled` can gate the read. `allSettled`,
  not `all`: a write that failed has already been reported loudly by r98 and must not stop the
  backup from capturing whatever is genuinely on the server. **Measured: the snapshot holds 4
  periods, not 3.**
- **It can never block or undo the rollover.** It is a fully detached chain after
  `navigate('stocktake')`; nothing awaits it and no failure path returns into the rollover.
  Harness-proven with an injected read failure: the closed period is still `rolledover`, the new
  open period is still there, and no file was written.
- **A failed snapshot is loud** — it names the table and states `THE ROLLOVER ITSELF SUCCEEDED
  and stands`, then points at the manual export, so nobody tries to undo a good rollover.
- r97's soft-block and the original single confirm are **untouched**.

### FIX 4 — filenames, and the download mechanism REUSED
`backupFilename()` (`:17785`) is the ONE builder, so the manual export and the automatic
snapshot can never be named by two rules:

```
auditpro-backup_<venue>_<YYYY-MM-DD>[_rollover-<period closed>]_build-<APP_VERSION>.json

auditpro-backup_1-Up-Sports-Bar_2026-09-29_build-2026-06-10-r99.json
auditpro-backup_1-Up-Sports-Bar_2026-09-29_rollover-August-2026_build-2026-06-10-r99.json
```

**Venue** first so one venue's backups group together; the **ISO date** next so they sort
chronologically within that venue; the **closed period** only on a rollover snapshot, where it
is what makes the file self-describing; the **build stamp last**, because it is constant across
a day and must not disturb the sort. The stamp carries its own (build) date, which is why it
sits behind an explicit `build-` label — two bare dates in one filename would be ambiguous.
`backupNamePart()` collapses every run of non-alphanumerics to one dash and degrades an empty
part to `unknown`, never to an empty segment.

**The download mechanism is reused, not invented.** The PDF export path ends at jsPDF's
`pdf.save()`, which can only emit a **PDF**; the generic mechanism underneath it is the one
already in this file, in `viewInvoicePDF`'s popup-blocked fallback — an object URL on a
synthetic `<a download>`, clicked, then revoked. That is precisely what jsPDF's `save()` does
internally, so `downloadTextFile()` (`:17803`) is the same mechanism and not a second one. It
**attaches the anchor to the document** before the click and removes it after: a detached
anchor works in Chromium but has historically not in Firefox, and an export that silently does
nothing is the exact failure mode this build exists to remove.

### FIX 5 — deliberately NOT in this build
- **No restore/import path.** A bad restore is worse than no backup; it is its own, riskier
  build. The header's `restore` field documents the manual route (service-role upsert,
  `on_conflict=slug` / `session_id`, **both** session stores, verify with a GET because a
  PATCH/POST returns 204 even when RLS blocks the write) — documentation, not a code path.
- **No second Supabase table.** It would not survive project deletion, which is the scenario
  this exists for.
- **No compute change, no mobile change.** Mobile is byte-identical and its twin still matches.

### Verified — 117 checks + a two-part dual-build gate
**`verify-r99.js` — 117 checks, all passing** (scratchpad, not committed; the repo tracks no
harnesses), driving the REAL `runBackupExport` / `fetchBackupTables` / `buildBackupBundle` /
`rolloverPeriod` in a node `vm` against a DOM stub and a **mutable** mock of the Supabase REST
endpoint seeded from the actual live rows — writes are APPLIED, which is what makes the FIX 3
ordering claim measurable rather than asserted.

| | measured |
|---|---|
| a live export | **60 products · 3 sessions from BOTH stores · 10 deliveries · 66 master rows**, header counts agreeing with the body |
| fetch-fresh | the in-memory catalogue is poisoned and emptied; the export still carries 60 products and no trace of the poison |
| refusal | each of the four tables refuses individually, on `unreachable` **and** on `http` (503, 401), naming itself, status carried, **zero** files written |
| negative control | `ap_batches` empty (0 rows) ⇒ **no refusal, no alert** |
| rollover | snapshot taken with no user action; stamped `trigger:'rollover'`; names the closed period in the header AND the filename; **holds 4 periods, not 3** |
| failed rollover snapshot | no file; period still `rolledover`; new period still present; alert names the table and says the rollover stands |
| round-trip | parses cleanly (944,229 bytes); all four tables **byte-identical** to the live rows; `KAHLUA` `weights:[491,614]` / `netWeightG:1105` / `qty:0` verbatim; all 27 weighed July entries; the unsized `CHURCH ROAD CHARDONNAY` Cases line and all 9 stamped `caseSize` lines verbatim |
| security | no Supabase JWT (anon or service role) anywhere in the file |
| negative control | **pre-r99 has all 10 of these functions ABSENT and writes NO backup on rollover** |

**A real live run, no mock in the path** (`live-export.js` against the resumed project):
`ap_clients 1, ap_audit_sessions 3, ap_master_products 66, ap_batches 0`, 944,229 bytes, 0
alerts, filename exactly as specified.

**`gate-r99.js` — the r86→r98 dual-build gate, in two parts.**

**PART 1 (structural, corpus-independent):** a **mode-stack scanner** extracts **80** functions
from both builds and compares them **byte-for-byte**. **79 are IDENTICAL**, including
`computeVariances`, `calculateReportData`, `renderReportDocument`, `countToUnits`,
`resolvePackSize`, `freezeSessionSnapshot`, `sessionOverallVariancePct`, `aggVarPct`,
`aggCatRAG`, `aggNotAssessable`, `reportRAG`, `varPctDisplay`, `buildSalesDepletion`,
`latestCostPrice`, `prevSessionOf`, `finaliseStocktake`, `applyInvoiceToProducts`, `dbLoadAll`
and `saveProduct`. **CRITICAL compute functions changed: NONE.** The one change is
`rolloverPeriod` — the one pre-existing function this build edits. *If the body is identical, no
input can make it produce a different number* — a stronger guarantee than a field diff, which is
why it carries the load here.

**PART 2 (behavioural):** real `computeVariances` **and** real `calculateReportData` from both
builds over the live rows, 3 periods × {as stored, forced `reopened`} plus the auto-picked
(null-session) path, field lists **AUTO-DERIVED** by flattening every payload to dotted leaf
paths (the r86 lesson — nothing can be missed because nobody listed it), a **fresh deep clone
per run** (the r92 lesson — the PRE build mutates the catalogue as a side effect of computing):

> **34,790 field comparisons · 0 values moved · 0 rows asymmetric · 0 compute errors.**
> **r92 invariant re-measured: neither build repriced the catalogue on any run.**

**Two stale-doc corrections this gate surfaced**, both fixed in this file:
- **`finalisePeriodAndRollover()` does not exist** — it appears **0 times** in `index.html` in
  both builds. The real function is `rolloverPeriod()`. The gate's "a listed function must be
  found" rule is correct and was kept; the phantom was removed from the LIST rather than the
  rule relaxed (the r97 lesson: a harness loosened until it passes still looks like cover).
- **`_salesBlacklist` is an OBJECT**, `{cats: [], products: []}` — 1 cat + 12 products on live
  data — not the array it was documented as.

**Harness lesson:** the delivery line array is **`d.lines`**, not `d.items`. A diagnostic script
written as `d.items or d.lines` masked that and three round-trip assertions then failed against
the wrong key. **Never let a fallback in a diagnostic decide a field name** — it makes the
harness agree with itself instead of with the data.

---

## Mobile add-product schema (r79)

### Mobile add-product schema (r79)
`saveMobileProduct()` is the phone's product-creation path (3 entry points: the FAB, a
search no-match "＋ Create", a scan no-match). It writes a **full object**, so every field it
emits must be either user-entered or guarded in `pushProductToSupabase`.

- **Case size is the only field worth capturing on the phone.** It is the one gap that yields
  a *wrong* number instead of a missing one — `countToUnits` does `qty × (caseSize || 12)` and
  the delivery expansion falls back to 12 as well. `#mp-casesize` is revealed by the existing
  `updateVesselVisibility()` pattern when `soldAs === 'Cases'`; validation is the r75 link-mode
  rule verbatim (whole, > 0, ≤ 500, else refuse). **Do not add a "more details" accordion** —
  it invites field-creep into the mid-count path.
- **`pushProductToSupabase`'s exists-branch guards are load-bearing.** Blank-guard list is
  `costPrice, density, soldAs, caseSize, costPriceExGST, par` (blank now includes `[]`).
  `parunit` and `costHistory` are **derived defaults that never overwrite a stored value** — a
  blank-guard is not enough for them, because `parunit` is always non-blank and would demote a
  desktop `'Cases'` to `'Bottles'`. A guessed `serveVol` never overwrites a measured one, and a
  name collision never stamps an existing product `_userAdded`.
- **`serveVol` is guessed, never asked for** — the pour spec lives at the desktop, not in a cool
  store. The guess equals desktop's own fallback exactly (`Spirits 30 / Wine 150 / else unitVol`,
  shared via `guessServeVol()`), so there is no numeric delta; it is stamped `serveVolGuessed`
  so a guess stays distinguishable from a measured pour.
- **`needsInfoAlert()` is the review surface.** `_userAdded` / `serveVolGuessed` light up the red
  `!` nav badge, the products-page banner and the per-row click-to-edit pill. It **self-clears**:
  `saveProduct()` rebuilds the whole product object and never rewrites those keys.
- `serves[]` is **not consumed by depletion** (recipe-editor UI only — see the comment at
  `index.html:5349`), which is why mobile does not capture it.
- `vesselDensity(prefix)` is the single density read for both vessel forms. The old inline
  `parseFloat(el.value || '1.00')` put the `||` *inside* `parseFloat`, on the string, so a
  `Custom…` selection became `NaN`. Keep it prefix-safe — the `mb` batch form has no density
  select at all.

---

## Invoice Matching Logic — the CLAUDE.md text as it stood before the split

_The match list below predates r88; the supplier-code step and the venue-only rule are in the r88 section above and in `CLAUDE.md`._

## Invoice Matching Logic
Runs fresh inside `openInvoiceReviewModal()` every time the modal opens (never cached —
`_cleanName` in `_invoiceDataStore` is stale by design).

Match priority:
1. Barcode (exact, strips leading zeros)
2. Exact name (case-insensitive)
3. Normalised name (strips volumes, pack sizes, BTL/KEG/CAN, apostrophes)
4. Partial string includes
5. Word-overlap score (picks the **best** score, not the first above threshold)

Normalisation strips: `'`, pack sizes (24S), BTL/BTLS, CAN/CANS, KEG/KEGS, CASE/CASES, CAR,
RTD, volumes (330ml, 50L).

Unmatched items → blank red-bordered field; Confirm stays disabled until all are matched.

**Invoice totals & extras:** the invoice total is `d.t` — the total **printed on the invoice,
incl. GST** — which can exceed the sum of line items. The gap (fuel surcharge, freight, levies)
is stored as `d.extras = d.t − lineSum`, and `saveEditedInvoice()` preserves it through line
edits. A "wrong invoice total" is almost always a wrong **stored `d.t`** (a write-path/data
problem) — query live Supabase before editing any read logic.

**Review-modal render:** "the fields don't update" means the row template **threw mid-render**
(unguarded `.toFixed` / `.match` on an undefined row field), so the inputs never rendered.

---

---

## Signed purchases, % floors, stock adjustments (r81 → r83)

### Signed purchases — stock going OUT (r81)
A **negative purchase quantity** is stock leaving the venue (transfer out, wastage, breakage).
The arithmetic always handled it: the delivery line keeps the sign, the delivery→purchase merge
accumulates negatively, **case expansion preserves the sign**, `purUnits` keeps it,
`expected = opening + purchases − sales` subtracts correctly, and `costImpact` is signed.
Nothing crashed and nothing flipped sign. What blocked it was **display** — every gate was a
`> 0` that should have been `!== 0`:

| Surface | Was | Now |
|---|---|---|
| Variance "+ Purchases" cell | `purUnits > 0 ? … : '—'` | `purUnits !== 0` |
| Purchase popover (`purDetail`) | `purEntry && purUnits > 0` | `purEntry && purUnits !== 0` |
| Report Purchase History total | `storedTotal > 0 ? storedTotal : lineTotal` | `Number.isFinite(storedRaw)` |

`fmtVol` and `unitLabel` already coped with negatives (both `Math.abs` their thresholds and keep
the sign on the value) — the gates were the only blocker. A −$1,070.60 transfer printed as
**$0.00** because the old `> 0` rejected the negative and fell back to summing `_incGST`, which
manual/adjustment lines do not carry.

**`countToUnits`' `qty > 0` clamp STAYS.** A physical count can never be negative. Verified call
sites are opening/closing only (`computeVariances` ~6515/~6566, `sessionOverallVariancePct`
~4117/~4118, the stock-value sum ~12490, `openAmendClosing` ~12920/~12928) — nothing routes a
purchase through it. **An adjustment must NEVER be modelled as a count entry** — it is a signed
purchase, or it is silently clamped to 0 and vanishes.

### Meaningless variance percentages (r81)
`expected` is in UNITS. Below one whole unit the ratio explodes or inverts — live data showed
Speights Summit at expected `0.10` reading **+1918.6%**, and Steinlager Classic at expected
`−0.65` reading a flat **+0.0%** ("perfect") while carrying a **+$906** cost impact.

`VAR_PCT_MIN_EXPECTED = 1` (one full unit) is the floor, and **`varPctDisplay(expected, actual,
costImpact)` is the ONE decision point**, used by the product row, the subcat subtotal, the
category total and the grand total so all four agree. Below the floor it returns `'—'` — and
colours the pill by **cost impact**, so a row with a real dollar loss is never painted green.

- `varPctNum` stays a NUMBER (0 when suppressed) so existing numeric consumers are unaffected;
  **`varPctValid`** is the flag that says whether the figure is real.
- **Known remaining surface:** the PDF report's per-product `variancePct` (`:3822`,
  `r.varPctNum || 0`) still prints a figure for suppressed rows. Wiring `varPctValid` through
  `reportRAG`/`fmtPct`/the sort at `:4441` is a follow-up.

### Stock adjustments — one-sided stock movements (r82)
The **"⇄ Stock adjustment"** button on Purchases (`index.html:791`) replaces the dead
"⇄ Transfer stock" button, whose four handlers (`openStockTransfer`,
`populateTransferProducts`, `addTransferLine`, `confirmStockTransfer`) **were never defined in
any commit** — it threw on click. Its `#stockTransferModal` markup assumed a **From/To venue
pair**, which is the wrong model: a movement is usually recorded at ONE venue, with no matching
entry at the other end and often no second venue in the system. That markup is **deleted**.

**Why this reaches variance and the manual-invoice workaround did not — two fields:**
- **`_cleanName`** — the delivery→purchase merge reads it FIRST and skips the fuzzy
  word-overlap match entirely. Manual lines had none, so every name ran a matching lottery.
- **`_incGST`** — the field the merge actually reads for cost. Manual lines wrote `price`,
  which nothing reads, so every manual cost silently arrived as **0**.

**Delivery shape** (same `c.deliveries` array, same readers, no migration):
`kind:'adjustment'` · `reason` · `note` · `direction:-1|1` · `mirrorOf:null` ·
`st:'Adjustment'` · `sc:'chip-amber'` · `r:'ADJ-'+Date.now()+'-'+random` (globally unique —
`'AUTO-'+Date.now()` collides within a millisecond) · `periodId` = the **OPEN** session.

- **Direction is a toggle, never a typed minus sign.** The user enters positive quantities and
  the save multiplies by `direction`. Typing negatives into a `min="0"` box is how the live data
  ended up with mixed-sign lines.
- **The product picker is HARD-BOUND to the catalogue.** Not the free-text `<datalist>` the
  manual form uses — a datalist only *suggests*, and accepts a typo that then has to survive the
  fuzzy matcher. `saveStockAdjustment` refuses any unmatched line. (r82 enforced this with a
  `<select>`; **r83 replaced that with a type-ahead** — see below — without weakening it.)
- **Cases require a CONFIRMED pack size** (whole, 1–500), pre-filled from `caseSize` but always
  editable. Quantities are stored **already expanded into base units**, so the live merge, the
  frozen branch and `session.purchases` all agree and **`caseSize || 12` can never fire**.
  (The merge prefers `prodMap[name].caseSize` over `line.caseSize`, so storing un-expanded
  Cases would let the catalogue's pack size override the one the user confirmed.)
- **It ALSO writes `session.purchases`** with the r77 `byRef` ledger. A delivery-only write is
  invisible the moment the period is finalised — that is exactly how the original transfer died.
- **No open period ⇒ refused**, at open time *and* at save time, reusing r80's
  `refuseWriteNoOpenPeriod` / `noOpenPeriodText` so there is ONE wording. It also runs through
  `validateInvoiceImport` (`surface:'manual'`) to inherit the r78 warning surface.
- **Date is always year-stamped** — never `saveManualInvoice`'s `'Today'` sentinel, which
  `parseFlexDate` rejects by design.
- **Display:** an amber `⇄ <reason>` chip in purchase history, an amber reason badge on the
  variance popover row, and a split report footer (`Supplier purchases` / `Stock adjustments` /
  `NET`) so an adjustment is never summed as a purchase. **`purDetail` RE-PROJECTS each merge
  line**, so any field the merge attaches must be copied there explicitly or it never reaches
  the popover.
- **`mirrorOf` is written as null from day one** so optional mirroring to a second venue can
  find and unlink its twin later without a data migration.

### Adjustment product type-ahead (r83)
r82's `<select>` did not scale, and was worst at the case an adjustment most often records: a
product that exists in the catalogue but has **never been on site**. It is now the same
autocomplete the desktop already runs at `#manual-product` (r50) and in the invoice review modal
(`filterInvNameList`) — r42 token match (every whitespace token must appear in the name), <= 8
rows, name + muted category, `getBoundingClientRect` + `position:fixed` so the list escapes the
two scroll containers it sits inside, auto-flip-up under 220px of room, and the **deferred
`setTimeout` document click-away** (`onblur` fires before the click and eats the selection).

- **The hard-match guarantee is structural, not a string comparison.** A row is bound ONLY by
  clicking a result -> `saPickProduct(rowSeq, indexIntoCatalogue)`. The dispatch carries an
  **INDEX**, never the name interpolated into the `onclick` attribute — a name containing a
  quote breaks that (the bug r71 fixed on mobile).
- `_saBound[rowSeq]` holds the product **OBJECT**; hidden `#sa-prodkey-N` holds its canonical
  name purely so `saBoundProduct()` can re-resolve after a Supabase reload swaps
  `client.products` wholesale (pitfall #2). Typing anything other than the bound canonical name
  unbinds the row on the spot (red border), and **`saReadLine` refuses an unbound row** — so
  free text, *including a typed string that exactly equals a catalogue name*, is never savable.
- Searches the **whole** `activeClient.products` — never narrowed by stock on hand or by having
  been counted.
- Per-row ids (`sa-prod-N` / `sa-prodkey-N` / `sa-prodlist-N`) keep multi-line rows independent;
  `saCloseProdLists(exceptN)` keeps one list open at a time. `saRemoveLine(N)` drops the binding
  with the row.
- **Unit cost is re-derived on every pick**, like the pack size. r82's `!cost.value` guard only
  fired on a fresh row, so re-picking left the PREVIOUS product's cost behind — pick a $210 keg,
  correct it to a $2.10 can, and 48 cans were valued at $210 each. A search box makes re-picking
  the normal way to use the form, so that trap had to go.

**Edit/delete (r82 FIX 7):** `d.kind/reason/note/direction/mirrorOf` live on the delivery, which
`saveEditedInvoice` never rewrites, so they survive an edit for free. Two things did not:
`saveEditedInvoice` **hardcoded `unit:'Bottles'`** on every edited line (flattening a 50L keg to
a 750ml bottle and dropping `caseSize`, re-arming the `||12` fallback) — it now carries the
original line's `unit`/`caseSize` through, matched by row index against `d._editLines`. And it
stamped `entry.qty` **directly**, bypassing the byRef ledger — it now rewrites this invoice's
slice, so qty and ledger stay in agreement. A line ADDED during an edit still defaults to
`Bottles`; the edit form has no product-aware unit picker.

### Adjustments must not reprice the catalogue (r81, corrected in r82)
`computeVariances` writes an invoice's unit cost back onto `client.products[idx].costPrice`
(~6521) — permanently, and on into every future period's valuation. A transfer/wastage figure
landing there would silently redefine the product's cost. `isAdjustmentDelivery(d)` returns true
for `d.kind === 'adjustment'` (or `d.adjustment === true`); an adjustment line contributes its
**quantity** but never a cost. **r82 activated this** by stamping `d.kind` — and immediately
exposed that the r81 gate was too broad.

A purchases entry is keyed by **product**, so one entry can be fed by a supplier invoice *and*
an adjustment in the same period. Gating on `!_adjustment` meant a single wastage line silently
suppressed a genuine supplier price. The gate now tests **provenance**:
- `_adjustment` — an adjustment fed this entry (used only to LABEL the popover).
- `_costFromSupplier` — a real invoice supplied the cost. **This** is what licenses the
  write-back: `!_adjustment || _costFromSupplier`.

Entries carrying neither flag are ordinary supplier purchases (every pre-r82 entry and every
frozen snapshot), so they write back exactly as before.

### Report Purchase History is period-scoped (r81)
It read `client.deliveries` **globally**, so every report printed every invoice the venue had
ever received. Now `deliveriesForSession(client, session)`, falling back to the full list when
there is no session. **Note:** `calculateReportData(client, session)` still calls
`computeVariances(client)` **without** the session (`:3799`), so the report's variance numbers
track `currentSession()` rather than the selected period — pre-existing, not fixed here.

---

---

## Key Functions — Desktop (the full list as it stood at r99)

## Key Functions — Desktop

```javascript
// Backend reachability — "loaded nothing" vs "failed to load" (r98)
// DB.getResult / DB.upsertResult / DB.deleteResult — { ok, rows, reason, status, error }.
// reason: 'ok' (answered, rows may be []) | 'unreachable' (fetch REJECTED — no HTTP at all)
//       | 'http' (answered non-2xx; status carried) | 'notready'. DB.get/upsert/delete remain
// as back-compat wrappers returning rows|null.
dbIsDown()                           // TRUE only after a real attempt failed to REACH the server
dbDownText(what) / dbDownShort()     // the ONE wording; denies the empty-account reading by name
renderDbDownBanner()                 // PERSISTENT red banner (#db-down-banner) — never a toast
dbRetryConnect()                     // read-only retry; always safe to press
refuseWriteBackendDown(what)         // TRUE = refused (r80 convention). 8 write entry points.
reportWriteFailure(what, reason, status, detail)   // a write that did not land is LOUD
noteWriteOk()                        // a write reached the server → reachability proven
dbDownNoticeHTML(full)               // the inline notice in the dropdown / overview grid
// NB: _dbDown is NEVER inferred from clients.length === 0 — a genuinely empty account must
// render normally with no banner. That negative control is what stops it becoming wallpaper.

// Backup — the only copy that survives the server (r99). Desktop only.
// Reads FRESH through r98's DB.getResult; only reason 'ok' is accepted, so an EMPTY table is a
// clean read while unreachable/http REFUSE the whole export. Never serialises memory.
BACKUP_TABLES / BACKUP_NOT_INCLUDED / BACKUP_SCHEMA_VERSION  // the four tables dbLoadAll reads
fetchBackupTables()                  // :17836 — { ok, tables, counts, failed }; failed names the table
backupRefuseText(failed, trigger)    // :17856 — the ONE wording (r80/r86/r96/r98 pattern)
buildBackupBundle(fetched, trigger, closedPeriodLabel)   // :17888 — header block + the four tables
runBackupExport(opts)                // :17959 — the ONE export action; NEVER throws
downloadBackupNow(btn)               // :17994 — the Finalise-page button
backupSnapshotAfterRollover(c, sess) // :18026 — FIX 3; detached, waits on _rollSaves, cannot undo
backupFilename(venue, closedPeriod) / backupNamePart(s, max) / backupProjectRef()
downloadTextFile(name, text, mime)   // :17803 — the object-URL + <a download> mechanism, reused
// NB NOT gated on dbIsDown() — a backup is a READ and attempting it IS the retry; and a
// successful backup read does NOT clear _dbDown (that state belongs to dbLoadAll).
// There is deliberately NO restore path (FIX 5) and nothing writes a backup to Supabase.

// Navigation
navigate(page) / renderPage(page)
selectClientOnly(id)        // Set activeClient without navigating
selectClient(id)            // Set activeClient + navigate to dashboard

// Persistence
dbLoadAll()                 // Load clients + master products (+ density merge, seq backfill)
dbSaveProducts(client) / dbSaveClient(client)   // PATCH ap_clients with the full client
dbSaveSession(c, session)   // Upsert one ap_audit_sessions row
uploadInvoicePDF(file, ref, slug)               // Storage upload → signed URL

// Period lifecycle
currentSession(c) / viewedSession(c) / isClosedSession(s)
compareSessions(a,b) / newSessionId() / nextSessionSeq(c) / formatSessionLabel(s)
backfillAndSortSessions(c)  // assign missing seq, sort
resolveReportSession(c, id)  // r95 — report picker: {session, reason} ok|fallback|none
reportSessionsNewestFirst(c) // r95 — picker order, by compareSessions desc (never array order)
fullRptSessionChanged()      // r95 — records the report pick; must NEVER touch viewedPeriodId
prevSessionOf(c, sess)      // r94 — the PREVIOUS period: prevId chain, else seq-ordered
                            // predecessor. NEVER indexOf/array position (identity breaks on reload)
switchAuditPeriod(id)       // Pin viewedPeriodId (null = follow active)
updateAuditPeriodCtx(c)     // Top-bar period selector
rolloverPeriod()            // Close current + open the next (deep-copied opening).
                            // NB there is NO finalisePeriodAndRollover() — 0 occurrences in
                            // index.html (measured r99); the section above uses the old name.
freezeSessionSnapshot(c, s) // Freeze varRows + resolved purchases + overall %
eligibleReopenSession(c) / oldestReopenedSession(c)
reopenPeriod(sessionId) / recloseReopenedPeriod()   // + one-hop forward cascade
openAmendClosing(productName)                        // Amend a closing count (reopened only)
finaliseStocktake()         // Merge staged rows into closing, snapshot, → 'finalised'
clearStagedCount()

// Deliveries / periods
resolveDeliveryPeriod(c, d) / deliveriesForSession(c, sess)

// Count rows / pack size (r84 / r85)
addRow(product, location, qty, unit, caseSize) / readCountRow(tr) / removeRow(btn)
validPackSize(raw) / stkSyncUnitRow(sel) / stkMarkPack(pack) / resolveRowCaseSize(r, prodByName)
barcodeMatchKind(p, scannedCode)   // r85 — desktop parity with r74; test caseBarcode FIRST
pfMarkCaseSize()                   // r85 — 'Units per case *' + red border while the modal is open

// Invoice matching — ONE matcher, with a confidence (r88)
invMatchLine(client, item, supplier)   // → { prod, kind, score, code }; venue catalogue ONLY
invNormName(s) / invCodeKey(raw) / invLineSupplierCode(item) / invProductSupplierCode(prod)
invFindByCode(pool, code, supplier)    // supplierCodeFrom scopes a learned code to its supplier
invMatchIsConfident(kind) / invMatchLabel(kind, score)   // code|barcode|exact = green
invFindCatalogueProduct(name)          // exact case-insensitive venue lookup — the binding test
invResolvedLineName(id, i, item)       // r88 FIX 3 — the ONE name; 4 call sites
invNameBinding(id, i)                  // 'catalogue' | 'new' | '' | null(no input)
invMarkName(id, i) / invNameChanged(id, i, totalRows)
invUnmatchedLines(id, rows) / invRefuseUnmatchedLines(id, rows)  // TRUE = refused
renderVarOrphanBanner(computed)        // purchases with no catalogue row — #var-orphan-banner

// Invoice review — mandatory pack size on a ticked split (r86)
invSplitLineIsSplitting(id, i)     // checked AND the split wrap is actually visible
invReviewRows(id) / invSplitPackErrors(id, rows)     // → [{ i, name }] to NAME the refusal
invRefuseUnconfirmedPack(id)       // the ONE wording; TRUE = refused (callers return false)
invMarkCaseSize(id, i)             // presentational: red border + 'Units per case *'

// Products
renderProducts(c, query) / editProduct(idx) / deleteProduct(idx) / saveProduct()
addToMasterCatalogue(p) / getMasterProduct(name) / masterSlug(name) / syncMasterToClient(c)

// Bulk cost pricing (r96) — edits costPrice / costPriceExGST / cost / costHistory and
// NOTHING else. In place, never a product rebuild, so it never routes through saveProduct.
openBulkPricing() / bpRenderList() / bpRowHtml(p) / bpInput(i, raw) / bpSetFilter(mode)
bpCostFields(price)                  // { costPrice, costPriceExGST, cost } — saveProduct's derivation
applyBulkCostPrice(prod, price)      // the ONE write; change-gated, appends costHistory only on a change
bpReadDraft(name)                    // 'blank' | 'same' | 'change' | 'bad' (+ problem / short)
bpFindProduct(name)                  // findIndex by NAME at read AND write time (pitfall #2)
bpRefuseInvalidPrices(bad)           // TRUE = refused; reveals hidden rows, writes nothing
bpMarkRow(i) / bpUpdateSummary()     // presentational only
saveBulkCostPrices()                 // refuse-then-write, never a partial save
bpFreeState(p) / bpToggleFree(i, on) // r97 — the per-row free tick; ticking CLEARS a typed price

// Cost-price completeness gate (r97) — noCostPrice is read HERE and by needsInfoAlert, and by
// NOTHING that computes a number. Stock is resolved via countToUnits, NEVER entry.qty.
productHasNoCostPrice(p)             // :7007 — the ONE 'cannot be valued' test (honours the flag)
unpricedCountedProducts(c, sess)     // :7029 — stored closing, via countToUnits
unpricedStagedProducts(c, rows)      // :7049 — rows on screen, pre-merge (qty IS the grams there)
unpricedForFinalise(c, rows)         // :7105 — the union of both
finaliseTargetSession(c)             // :7097 — the session finaliseStocktake will EXTEND
unpricedText(list, when) / unpricedNames(list, limit) / unpricedCatSummary(list)  // ONE wording
renderFinaliseUnpricedWarning(c, rows)  // :7123 — the WARNING; #fin-unpriced-warn, FIRST modal
finaliseGoPriceThem()                // :7147 — leave the review modal for the r96 grid
applyNoCostFlag(prod, on)            // :7161 — the ONE flag write; SEPARATE from applyBulkCostPrice
pfMarkNoCost()                       // :7171 — presentational only
countToUnits(entry, prod, packOut)  // Count entry → units. packOut is an OPTIONAL out-param:
                            // pass {} and it returns with .unknown set when a Cases entry had
                            // no resolvable pack size (r87). Two-arg calls still work.
resolvePackSize(stamped, catalogue, nameForParse)  // r87 — the ONE precedence order, → {cs, unknown}

// Variance
computeVariances(client, session=null) / renderVarTable() / downloadVariancePDF()
// r92 — computeVariances WRITES client.products[].costPrice. That write fires ONLY for the
// ACTIVE period (identity vs currentSession), on top of r81/r82's provenance gate.

// Invoices
renderInvoiceResults(id, invoice, filename) / openInvoiceReviewModal(id)
applyInvoiceToProducts(id) / addDumpInvoiceToClient(c, invoice, id)
deleteInvoice(idx) / reimportArchivedInvoice(archiveIdx)
viewInvoice(idx) / editInvoice(idx) / saveEditedInvoice(idx)

// Mobile handoff
importByCode() / markCountImported(code, lines) / renderImportedCountsHint()
rejectMobileCount() / renderMobileCounts()

// Suppliers / Sales
renderSupplierList(q) / openSupplierDetail(name)
confirmZeroSales() / confirmSalesImport(id) / buildSalesDepletion(c, sess, prodMap)

// Stock adjustments (r82 / r83)
openStockAdjustment() / saAddLine() / saRemoveLine(i) / saveStockAdjustment()
saProductSearch(i, q) / saPickProduct(i, catalogueIdx) / saBoundProduct(i)   // r83 type-ahead
saCloseProdLists(exceptI) / saMarkProdBinding(i) / saLineProductChanged(i) / saReadLine(row)
```

**Dead code — do not "wire up":** `finalisePage_lock()` (index.html:3218) and
`currentDeliveries()` (index.html:15346) both have zero call sites.

---

## THE SERVICE-ROLE KEY LEAVES THE BROWSER (r100)

_Written directly into this file at r100 (not moved from `CLAUDE.md`)._

**Key rotation, step 2 of 6.** Supabase is retiring its legacy API keys. The anon key and the
service-role key are switched off together by one setting, and the service-role key's replacement
(a **secret** key, `sb_secret_…`) is refused when sent from a browser — Supabase matches on the
User-Agent and answers 401. The service-role key was used in exactly one place,
`uploadInvoicePDF`, and it shipped in the public page to every visitor. Before r100 `CLAUDE.md`
listed it as security item 1:

> The Supabase SERVICE ROLE key is hard-coded in `index.html` (`SUPABASE_CONFIG.serviceKey`) and
> ships to every browser that loads the public Pages site. It is used for Storage uploads only
> (the anon key gets 403 on Storage), but it grants full DB access. Needs to move behind the
> Worker proxy (or a Storage RLS policy) and then be rotated.

### What was measured before anything changed
- **The live Worker, probed** (OPTIONS, a POST with `{}`, a GET). OPTIONS → 200, empty body,
  `Access-Control-Allow-Origin: *`, `Allow-Headers: Content-Type`, `Allow-Methods: POST, OPTIONS`.
  POST → **HTTP 200 even though Anthropic returned an error** — the Worker re-wraps the JSON, which
  is the "200 with an error envelope" `processInvoiceWithAI` already guards against. GET → an
  uncaught-exception 500 (it calls `request.json()` without checking the method). The Worker's
  source was never in the repo; these observations are what the r100 Anthropic branch reproduces.
- **⚠ The Anthropic account was out of credit** — the probe's reply was "Your credit balance is too
  low to access the Anthropic API". Every AI feature, including invoice parsing, was failing.
- **The bucket, listed read-only with the public anon key** (which the "allow public access"
  SELECT policy permits — the exposure itself): **14 objects, all `application/pdf`, all `.pdf`,
  largest 93,858 bytes.** No photographed invoice has ever been stored. One object sat at
  `c_1775024388916/INV/26-27/0363.pdf` — the raw AI-parsed ref `INV/26-27/0363` had created two
  levels of folder, because `applyInvoiceToProducts` passed the ref unsanitised.
- **All 7 stored `pdfUrl` links opened with no key and no headers** (206, `application/pdf`, body
  `%PDF-`), tokens expiring in 2036. That is the baseline for "old links still work".
- **`attachInvoicePDF` has ZERO callers** — no button, no `onchange`. The prompt named it as one
  of the two callers; it is unreachable code.
- **Re-importing an invoice never re-uploads its PDF.** The upload sits inside
  `applyInvoiceToProducts`' `if(!alreadyAdded)` block, so a duplicate import skips it. With
  `attachInvoicePDF` unreachable, **a failed upload had no recovery path in the app at all.**
- **Both invoice inputs accept `.pdf,image/*`**, and `processInvoiceWithAI` / `processDumpFile` send
  photos to the AI as images. The old upload stored whatever the source file was, under its own
  extension.

### FIX 1 — the Worker is versioned: `worker/auditpro-proxi.js`
No secret values — `env.ANTHROPIC_KEY`, `env.SUPABASE_SECRET_KEY`, `env.SUPABASE_URL`, optional
`env.ALLOWED_SLUGS`. Routing is by exact path: `OPTIONS` (any path) → the unchanged preflight;
`/invoice-pdf` → the new route; **everything else → the Anthropic proxy, unchanged**, so the four AI
call sites (`generateAIQuestions`, `genReportAIComments`, `processDumpFile`,
`processInvoiceWithAI`) keep posting to the root and are byte-identical. The one thing the probe
could not observe is the `anthropic-version` header the old code sent; r100 sends `2023-06-01`, the
only stable version.

### FIX 2 — narrow, not trusted
There is no user auth, so nothing the browser sends can be secret. The route therefore accepts one
thing and writes one place:
- `application/pdf` only, **and** the body must start with `%PDF-` (a GIF or HTML labelled PDF is
  415);
- **10 MB cap** — ~110× the largest real invoice, room for a multi-page phone scan. Checked against
  the declared `Content-Length` and **enforced on the bytes actually read**, so a body with no or a
  lying length is cut off at the cap;
- exactly two query parameters, `slug` and `ref`, each once; slug `[a-z0-9_]{1,64}` (what
  `clientSlug()` produces), ref `[A-Za-z0-9_-]{1,100}` — no dot, slash, backslash, percent or
  space, so there is nothing to traverse with;
- **the Worker builds `Invoices/<slug>/<ref>.pdf` itself**, uploads with `x-upsert: true` (a
  re-attach overwrites, as before) and **signs only the path it just wrote**; there is no
  stand-alone sign, list, read or delete;
- optional `ALLOWED_SLUGS` allow-list; `SUPABASE_URL` must look like `https://<ref>.supabase.co`;
- every refusal is JSON `{ ok:false, error, message }` with 400/403/405/413/415, a misconfiguration
  is 500, an upstream Storage failure is 502 naming the upstream status, and **a refused request
  never reaches Supabase**.

**What an abuser can still do** — the Worker URL is in the public page source:
1. **Overwrite any invoice's stored PDF** whose folder and reference they can guess. The venue
   folder (`c_1775024388916`) is readable through the anon key; invoice numbers are sequential
   supplier numbers. **Every existing link to that path then serves their file** — a signed URL
   names a path, not a version. They never see the original (signing happens only after their own
   bytes are written).
2. **Store arbitrary PDFs ≤10 MB** under any well-formed reference and get a 10-year link back —
   free file hosting on this project's quota, and enough uploads (~100 × 10 MB) fill the free
   tier's 1 GB. There is no rate limit.
3. **Spend the Anthropic credits** through the root route — pre-existing, unchanged, and out of
   r100's scope.
4. **Exhaust the Worker's free request quota**, which takes the AI proxy down with it.

They **cannot**: read or list existing PDFs through the Worker, write outside `Invoices/<slug>/`,
write anything that is not a PDF, touch any database table, delete anything, choose Storage
headers or credentials, or learn the secret key. `ALLOWED_SLUGS` confines writes to real venue
folders; nothing short of user auth confines the caller.

### FIX 3 — headers are built, never copied
Both Storage requests carry exactly `apikey` + `Authorization: Bearer <same value>` (Supabase
accepts a non-JWT key in `Authorization` only when it equals `apikey`) + `Content-Type`
(+ `x-upsert` on the upload). Nothing from `request.headers` is forwarded — not the browser's
User-Agent (which makes Supabase refuse a secret key with 401), not an attacker's
`apikey`/`Authorization`, not `x-upsert: false`.

### FIX 4 — the client
- **`SUPABASE_CONFIG.serviceKey` is deleted**, and with it the `serviceKey || key` fallback, which
  with the key gone would have fallen back to the anon key and failed with 403 behind a 1.8 s toast.
  The removal script decoded the literal first and confirmed `role: service_role`; the key was never
  printed. `index.html` now holds exactly two JWTs, both `role: anon` (r101's job).
- `uploadInvoicePDF(file, ref, slug)` POSTs the raw file to `INVOICE_UPLOAD_URL`
  (`…/invoice-pdf?slug=&ref=`, `Content-Type: application/pdf`) through `fetchWithTimeout` (60 s),
  and accepts the reply only if `url` starts with **this project's**
  `…/storage/v1/object/sign/Invoices/<slug>/<ref>.pdf?`. Return contract unchanged: URL or `null`.
- **`invoiceStorageRef(ref)` is the ONE storage-key rule** — `[^A-Za-z0-9_-]` → `_`, ≤100 chars —
  exactly what `attachInvoicePDF` always did. Every stored ref is already in that alphabet and maps
  to itself (proven for all 13 flat objects plus minted `AUTO-…`/`ADJ-…` refs), **except
  `INV/26-27/0363`**, which would now be written flat as `INV_26-27_0363.pdf`; its existing link
  keeps pointing at the nested object. The old `.<ext from file name>` became a fixed `.pdf`.
- **Photos are refused by name** (`isPdfFile`) before anything is sent: only PDFs are stored. An
  oversize file is refused in the app too, with the same 10 MB number.
- **A failed upload is NOT a database failure.** r98's banner says "your most recent change is not
  stored", its Retry re-runs `dbLoadAll`, and an `unreachable` report flips `_dbDown` — refusing
  every DB write in the app. All three are wrong when a FILE fails to reach the WORKER: the invoice
  saved normally. So the upload has its own state (`_uploadFails`), its own persistent banner
  (`#upload-fail-banner`, placed below `#db-down-banner` when both show), ONE wording
  (`invoiceUploadFailText`), and never touches `_dbDown` / `_dbSaveFail`. Repeat failures for one
  invoice are one entry; Dismiss clears.
- **Retry is the only recovery path**, so it is real: `retryInvoiceUploads()` re-sends the same
  file, then **re-resolves the venue and the invoice by slug + ref at that moment** (pitfall #2 —
  saving a pre-reload client object would overwrite newer work) and stamps `pdfUrl` on the invoice
  with that exact `d.r`. Not offered for photos, oversize files or 400/403/413/415 refusals.
- Before the r100 Worker is deployed, the OLD Worker answers `/invoice-pdf` by throwing, with no
  CORS header, so the browser reports it as unreachable. The wording names that case and says to
  deploy the Worker and press Retry.
- The `applyInvoiceToProducts` and `attachInvoicePDF` failure toasts are gone; their success paths
  are unchanged.

### FIX 5 — Storage policies, proven from the code
- **Nothing in `index.html`, `mobile.html` or `mobile2.html` calls the Storage API with any key
  after r100.** Before r100 the only Storage requests anywhere were `uploadInvoicePDF`'s two
  `fetch`es; they are gone. Mobile has 8 `fetch` calls, all to `/rest/v1/`. (`info.storage` in
  both apps is the venue's storage-area text on Client info — unrelated.)
- The only remaining Storage interaction is **opening a stored `pdfUrl`** with `window.open` — a
  bare navigation carrying no key and no header, authorised by the URL's own token.
- **So the two "allow public access" policies (SELECT and INSERT on `public`) can be deleted.** The
  Worker's secret key bypasses RLS and does not need them.
- **Old links after the change — cannot be proven from the code.** Supabase's docs say Storage
  signs URLs with its **own URL-signing key**, separate from the API keys and the Auth JWT secret,
  and that disabling legacy keys or rotating the JWT secret does not invalidate them. All 7 opened
  keyless before r100. It must still be **tested after each step** (policies deleted, then legacy
  keys disabled) — see the steps below.

### Verified — `verify-r100.mjs`, 186 checks, all passing (scratchpad, not committed)
- **A — the Anthropic path** against the live probe: OPTIONS on three paths (header set exact, empty
  body, no outbound call); the body shape of each of the four call sites forwarded byte-for-byte
  with exactly `content-type` / `x-api-key` / `anthropic-version` and no browser header; upstream
  400 and 529 both returned as HTTP 200 with the envelope verbatim; GET throws; other paths still
  go to Anthropic; `/invoice-pdf/` (trailing slash) is not the upload route.
- **B — a valid upload**: Storage path identical to the pre-r100 client formula; `x-upsert: true`;
  bytes identical; signed for the same path with `expiresIn: 315360000`; returned URL identical in
  shape to the old `pdfUrl`; a pre-prefixed `signedURL` not doubled; trailing-slash
  `SUPABASE_URL`; a PDF of exactly 10 MB accepted.
- **C — 37 refusal / configuration / upstream cases**, every one with its status and error code
  **and zero calls to Supabase** (or exactly the expected calls for upstream failures): non-PDF
  type, no type, GIF and HTML bodies labelled PDF, empty, oversize by one byte, oversize streamed
  with no length, declared 50 MB, GET, extra `path`/`bucket` params, a doubled slug, missing ref,
  traversal (`../c_other/x`, `..`, `a/../b`, `%2e%2e%2f`, backslash, dot, the live nested ref),
  bad slugs; missing secret/URL, a non-supabase URL, `ALLOWED_SLUGS`; Storage refusing or
  unreachable on upload and on sign, and signing a different path. No error reply contains the secret.
- **D — no client header reaches Supabase**: a request carrying a Chrome User-Agent, Origin,
  Referer, Cookie, a hostile `Authorization` and `apikey`, `x-upsert: false`, forwarding headers
  and more produces outbound header NAMES of exactly `apikey/authorization/content-type/x-upsert`
  (upload) and `apikey/authorization/content-type` (sign), no inbound VALUE, and no User-Agent.
- **E — the REAL client functions**, extracted from the post-r100 `index.html` and run in a `vm`,
  **wired end to end to the real Worker**: the happy path (the only header the browser sends is
  `Content-Type`); all 15 live/minted refs at exactly their pre-r100 paths; unreachable, the
  pre-r100 Worker, a 415, a photo, an oversize file and a wrong-project link each reported in the
  persistent banner with the right wording and Retry offered only when it can help; r98 state
  untouched; the banner survives timers; Retry after a simulated reload stamps the FRESH objects
  and saves the fresh client; a vanished invoice is announced; de-duplication and Dismiss; stacking
  under the database banner; `attachInvoicePDF` success and failure.
- **S — structural**: mode-stack scanner over both builds — **461 → 471 functions, 458
  byte-identical; changed exactly `uploadInvoicePDF`, `attachInvoicePDF`,
  `applyInvoiceToProducts`; added exactly the ten upload helpers; none removed.** 43 CRITICAL
  compute functions and all four AI call sites byte-identical; `applyInvoiceToProducts` differs
  only inside its upload `.then/.catch`; every changed line of the file lies in PDF STORAGE,
  `applyInvoiceToProducts`, `SUPABASE_CONFIG` or `APP_VERSION`. **Negative controls**: a
  one-character edit inside `computeVariances`, and a changed AI call-site body, are both detected.
- **F — key hygiene**: zero `serviceKey`; the only JWTs left are `role: anon`; no Storage `fetch`
  in any app file; no secret-shaped value in the Worker; the two 10 MB constants agree.
- `node --check` passes on every script block and on the Worker; brace balance 0; mobile twins
  byte-identical.

**Harness lesson:** the first run passed a check that asserted `true` — E1's "the browser never
sends a key". It was replaced by an assertion on the request actually sent before the run was
trusted. A green check that cannot fail is the r97 vacuous pass in its purest form.

### Deployment steps (Worker first; the app was pushed with r100)
The app went live with the r100 push. That is safe: until the Worker is updated, an upload fails
**loudly** with a Retry and the invoice itself still saves — and invoice parsing needs Anthropic
credit before any import can happen at all.

0. **Back up the current Worker.** Cloudflare → Workers & Pages → `auditpro-proxi` → *Edit code*.
   Select all, copy, save it in a local text file (`auditpro-proxi-pre-r100.js`). To undo
   anything below, paste it back and Deploy. While there, note the `anthropic-version` value (and
   any `anthropic-beta` line); r100 sends `2023-06-01` and nothing else.
1. **Create the Supabase secret key.** Supabase → Project Settings → *API Keys* → create a new
   **secret** key (if the project has no new-style keys yet, create them first). It starts
   `sb_secret_`. Paste it nowhere except step 2.
2. **Add the Worker's settings.** `auditpro-proxi` → Settings → *Variables and Secrets* → add
   `SUPABASE_SECRET_KEY` (type **Secret**) = the `sb_secret_…` key, and `SUPABASE_URL` =
   `https://hjtguzieguogfjbwikwt.supabase.co`. Optional hardening: `ALLOWED_SLUGS` =
   `c_1775024388916`. Leave `ANTHROPIC_KEY` alone. (Settings first means the new code never runs
   unconfigured.)
3. **Deploy the new Worker.** *Edit code* → select all → paste the whole of
   `worker/auditpro-proxi.js` (GitHub → the file → *Raw* → select all) → **Deploy**.
4. **Check it is live** — the upload route answers with JSON instead of the old 500, and nothing is
   written:
   `curl -s -X POST "https://auditpro-proxi.jeremyaibuid.workers.dev/invoice-pdf?slug=x&ref=y" -H "Content-Type: text/plain" --data hi`
   → `{"ok":false,"error":"not_pdf",…}` (or `slug_not_allowed` if `ALLOWED_SLUGS` is set). And the
   AI route is unchanged: `curl -s -X POST https://auditpro-proxi.jeremyaibuid.workers.dev -H "Content-Type: application/json" --data "{}"`
   → the same JSON error envelope as before.
5. **Load the app** — https://jeremyaibuid.github.io/auditpro/index.html, hard refresh
   (Ctrl+Shift+R); F12 console shows `[AuditPro] build 2026-06-10-r100`.
6. **Re-attach an invoice's own PDF** (no AI needed). There is no button for this —
   `attachInvoicePDF` has no caller — so paste into the F12 console with 1 Up selected:

   ```javascript
   (() => {
     const ref = '94774304';   // an invoice that already has its PDF stored
     const idx = activeClient.deliveries.findIndex(d => d.r === ref);
     if (idx < 0) return console.log('No invoice', ref);
     const inp = document.createElement('input');
     inp.type = 'file'; inp.accept = '.pdf';
     inp.style.cssText = 'position:fixed;top:70px;left:20px;z-index:99999;background:#fff;color:#000;padding:10px';
     inp.onchange = () => attachInvoicePDF(idx, inp).then(() => inp.remove());
     document.body.appendChild(inp);
     console.log('Click the file box at the top left and choose the PDF for invoice', ref);
   })();
   ```
   Choose **that same invoice's PDF** — the upload overwrites whatever is at
   `Invoices/c_1775024388916/94774304.pdf`, and every link to that path then shows the new file, so
   a wrong PDF here would replace the right one. Expect `✓ PDF attached to invoice`; its 📄 PDF
   button opens the invoice. A failure shows the red "invoice PDF NOT stored" banner instead —
   *What does this mean?* names the cause.
7. **A brand-new upload end to end** (needs Anthropic credit): import the next real invoice the
   normal way — upload → review → import. Expect `✓ Invoice PDF saved` and a working 📄 PDF.
8. **Old links still work**: open an older invoice's 📄 PDF (e.g. July's `94681023`). Repeat after
   step 9, and again after the legacy keys are switched off. If one stops opening, stop and report
   it — the fix is a re-attach (step 6), not a rollback.
9. **Delete the two "allow public access" policies** on the `Invoices` bucket (Storage → Policies):
   the SELECT and the INSERT on `public`. Leave the four `invoices_full_access` policies. Then
   repeat step 6 (must still work — the secret key bypasses RLS) and step 8.

**Rolling back:** paste the step-0 copy into the Worker and Deploy. Reverting the app commit would
put the service-role key back into the public page — don't, unless the key is about to be
disabled anyway.

### Deliberately NOT in this build
The anon → publishable swap (r101, desktop and mobile together); any mobile change; the four AI
call sites; the compute path; caller auth or rate limiting on the Worker; storing photographed
invoices (a small Worker change — accept `image/jpeg`/`image/png` with their own magic bytes — if
wanted); a UI button for `attachInvoicePDF`; the backup header's `restore` text, which still says
"SERVICE ROLE key" and should say "secret key" once the legacy keys are off.

---

## THE APP STOPS USING THE LEGACY ANON KEY (r101)

_Written directly into this file at r101._

**Key rotation, step 5 of 6.** Supabase switches the two legacy API keys (anon and service-role)
off **together**, with one setting. r100 took the service-role key out of the page. What remained
was the legacy **anon** JWT, so before that switch can be flipped the apps must stop using it. Its
replacement is the **publishable** key (`sb_publishable_…`), which is public by design. Before
r101, `CLAUDE.md` security item 2 read:

> The anon key is hard-coded in several places, including a second literal copy inside
> `importByCode()` — anon is meant to be public, but the duplicate copies drift.

The first r101 prompt arrived with the key left as a `<PASTE …>` placeholder. Every key-independent
step was done and dry-run with a dummy key first; the real key was applied once Jeremy supplied it.

### What was measured before anything changed
- **Every copy of the anon key, compared by hash** (values never printed): four copies — desktop
  `SUPABASE_CONFIG.key`, desktop `importByCode`'s private `SUPA_KEY`, and `SUPABASE_KEY` in each
  mobile twin — all the **same** JWT (`role: anon`). Two more sat in the junk `manifest.json`.
- **`CLAUDE.md` held no key.** The prompt's inventory was stale; history shows it held both the anon
  and the service-role JWT in earlier commits.
- **Every network call site, derived from the source** (a census over every `fetch(` and
  `fetchWithTimeout(`, classified by target — not a hand-listed set). Desktop: **7 Supabase sites**
  (`addToMasterCatalogue`, `importByCode`, the three in `DB`, `dbSaveClient`, `dbSaveProducts`) and
  6 others — the four AI calls and the PDF upload, all to the Worker, plus the `fetchWithTimeout`
  wrapper. Mobile: **8 Supabase sites** (`loadVenuesFromSupabase`, `loadProductsFromSupabase` ×2,
  `pushProductToSupabase` ×2, `showSiteInfo`, `pushCountToSupabase` ×2). Every caller named in the
  prompt — `deleteClient`, the r99 backup, `dbSaveSession` — reaches Supabase through `DB`.
- **Header pairing:** every one of the 15 sites already sent the **same** value in `apikey` and
  `Authorization: Bearer` (`DB.headers` builds both from `SUPABASE_CONFIG.key`). **None needed
  fixing.** `importByCode` was the ONLY function holding its own URL or key.
- **The key itself, probed read-only** before anything was committed, in the exact form the app
  sends it (both headers, identical): `ap_clients` 200 / 1 row, `ap_master_products` 200 / 66,
  `ap_audit_sessions` 200 / 3, `ap_batches` 200 / 0, `ap_mobile_counts` 200 / 2. So RLS lets the
  publishable key's role see the live data. **Negative control:** a wrong publishable key →
  `401 Invalid API key`.
- **`manifest.json` references:** none in any tracked file. The only reference ever was
  `sw.js`'s `FALLBACKS = ['/mobile', '/manifest.json']`, removed 2026-04-28 (`cbaa8c0`). No page
  has ever linked a manifest (`rel="manifest"` never appears in history), and `sw.js` is not
  registered.

### FIX 1 / FIX 3 — the key swap
`SUPABASE_CONFIG.key` (desktop) and `SUPABASE_KEY` (both mobile twins) now hold the publishable
key, applied by one script that refuses anything not shaped `sb_publishable_…`, requires every
replacement to match exactly once, and refuses to write if the twins would differ. Each copy carries
an r101 comment: public by design, sent in both headers, must equal the other app's copy.
Desktop `APP_VERSION` → `2026-06-10-r101`; mobile → `3.8-2026-06-10-r101`, which makes phones
reload. Twins byte-identical (md5 `59fad8a9…`).

### FIX 2 — `importByCode` reads `SUPABASE_CONFIG`
Its private `SUPA_URL` / `SUPA_KEY` are gone; the one fetch now uses `SUPABASE_CONFIG.url` and sends
`SUPABASE_CONFIG.key` in both headers, exactly like `dbSaveClient`. Nothing else in the function
changed — **including its missing `res.ok` check** (a rejected key still reports "Code not found in
cloud"; reported, not fixed — FIX 6).

**Also reworded (text only, no behaviour):** the `HOW TO CONNECT` comment and the
`showSupabaseSetup` prompt both asked for the "anon key"; they now ask for the publishable key.
`showSupabaseSetup` is reachable only when no key is configured.

### FIX 4 / FIX 5 — key values out of every committed file
- **`manifest.json` deleted** (517 KB stale HTML snapshot of the old desktop app, two anon copies).
- **`backup-pre-r18.json`'s one `pdfUrl` token redacted** (`?token=REDACTED_r101`). It was not an
  API key but a Storage signed-URL token for `Invoices/c_1775024388916/94681023.pdf` (iat
  2026-06-08, exp 2036-06-05). Nothing reads the file; the shape is unchanged.
- **Result: no JWT of any kind in any tracked file** — a grep for the three-character prefix every JWT
  starts with (`ey` + `J`) returns nothing. This write-up deliberately never spells the prefix out, so
  the same grep stays a one-line gate for every future build.
- **Git history (276 commits) holds exactly three JWTs:** the anon key (in 275 commit trees), the
  service-role key (159 trees — `index.html` and old `CLAUDE.md`), and that signed-URL token (89
  trees, `backup-pre-r18.json`). Expected. The two API keys die at step 6. **The signed URL does
  not** — only deleting or moving the PDF object in Storage revokes it.

### FIX 6 — untouched
The Worker, the compute path, every behaviour beyond the swap. Proven structurally below.

### Verified — `verify-r101.mjs`, 60 checks, all passing (scratchpad, not committed)
- **K — key hygiene:** no JWT and exactly one publishable literal in each app file; the SAME
  key in all three; it IS `SUPABASE_CONFIG.key` / `SUPABASE_KEY`; `SUPABASE_CONFIG` holds only
  `url` + `key`; no `SUPA_URL`/`SUPA_KEY`; the project hostname in exactly one code literal per app
  (the PRE desktop had two — the check can see a copy); both stamps; twins md5-identical.
- **C — census:** every call site classified; no non-Supabase call carries a key; `PROXY_URL` and
  `INVOICE_UPLOAD_URL` are the Worker.
- **D / M — the REAL functions in a `vm`**, with every Supabase `fetch` token rewritten to a
  per-site recorder, so each request is judged on the headers it **actually sent**. Desktop: 12
  requests from all 7 sites; mobile: 8 requests from all 8 sites — **coverage is checked**, not
  assumed. Every request carries the publishable key in both headers, identical. Non-vacuous: no
  write reported failure, `importByCode` read its response and staged the count, the phone loaded
  its product list and site info, and both pushes reported success.
  - **CONFIG-FOLLOW:** change `SUPABASE_CONFIG.key` at runtime and **every** desktop request
    follows it — so no private copy exists anywhere.
  - **Negative controls:** config-follow on the **PRE** build flags exactly `importByCode`, carrying
    the JWT; a mismatched `Authorization` planted in `dbSaveClient` (desktop) and in
    `pushCountToSupabase` (mobile) is caught; an unexercised Supabase call site is reported as
    uncovered; the PRE mobile build fails on every request.
- **S — structural**, mode-stack scanner, pre vs post: desktop **471 → 471 functions, 469
  byte-identical**; changed exactly `importByCode` (only where its URL/key come from) and
  `showSupabaseSetup` (only its prompt label); none added or removed. **45 CRITICAL compute
  functions and the four AI call sites byte-identical**; the `DB` object byte-identical;
  `SUPABASE_CONFIG` differs only in the key value and comments. Every changed line lies in
  `importByCode`, `showSupabaseSetup`, `SUPABASE_CONFIG`, the setup comment or `APP_VERSION`.
  Mobile: **all 168 functions byte-identical**; changed lines only in the config block and line 8.
  Negative controls: a 1-character edit inside `computeVariances`, and inside a mobile function,
  are both detected.
- `node --check` on every script block; brace balance 0.

**Transcript slip:** one `git diff` of `mobile.html` was masked for the new key but not for JWTs,
so the legacy anon key appeared once in that session's transcript. It is the key that has been in
public page source and git history all along, and step 6 kills it. The rule stands — mask **both**
key shapes in every diff.

### Live checks for Jeremy (after the push — Pages takes ~1 min)
**Desktop**
1. Open https://jeremyaibuid.github.io/auditpro/index.html, press **Ctrl+Shift+R**, then **F12 →
   Console**. Expect `[AuditPro] build 2026-06-10-r101` and
   `[AuditPro] Supabase REACHABLE — ap_clients answered with 1 row(s).`
   Still `r100` → a stale cache; wait a minute and hard-refresh again. Build `r101` but a red
   "Database unreachable" banner, or a 401 in the console → the key is being refused: stop and
   report.
2. **F12 → Network**, type `rest/v1` in the filter box, press Ctrl+Shift+R. Click any request (for
   example `ap_clients`) → **Headers → Request Headers**. Expect `apikey: sb_publishable_…` and
   `authorization: Bearer sb_publishable_…` — the same value twice (the key Jeremy supplied), and no
   long value starting `ey…` (the old JWT shape) anywhere.
3. **A product edit saves and survives a reload:** Products → open one product → change something
   harmless (e.g. its **Par level**) → Save. Expect the "saved" toast and no red banner. Ctrl+Shift+R, reopen
   the product: the change is still there. Change it back and save again.

**Phone**
4. Fully close the app/tab and reopen `mobile.html` (online). Connect to 1 Up Sports Bar.
   **Check the product list explicitly — this path fails silently:** open **🔍 Search** and type a
   product you know is in the catalogue. It must appear. An empty list means the product load
   failed: stop and report, even though no error showed.
5. **A test count, end to end** — only when no real count is in progress on that phone **and none
   is staged on desktop** (importing a code REPLACES the staged count; a real one can be re-imported
   by its code afterwards). Count one item, tap **Accept & sync →**, and note the code. Expect
   `✓ Synced to cloud — enter code AP-#### on desktop`. On desktop, Stocktake → **⬇ Import count by
   code** → enter it. Expect `✓ Count imported — 1 lines from 1 Up Sports Bar`. Then clean up:
   **✕ Reject count**, or just reload — staged rows live only in memory and are never written to
   the period. On the phone, remove the test line (or 🗑 Reset for next audit if nothing else is on
   it).
   "Code not found in cloud" means a mistyped code **or** a refused key (`importByCode` does not
   check `res.ok`) — the Network tab tells you which.

### Step 6 — switch the legacy keys off (Jeremy, in the Supabase dashboard)
Only after checks 1–5 pass, **and** every phone has opened the app online at least once since the
deploy (a phone still running r90 sends the anon key, and starts failing the moment it is
switched off). Then go to Supabase → Project Settings → API Keys → disable the legacy keys, and
repeat checks 1, 4 and 5. Any device that fails after that is on a cached old build: hard-refresh
or reopen it.

### Deliberately NOT in this build
`importByCode`'s missing `res.ok` check, and mobile's silent `loadProductsFromSupabase` failure
(r98) — both make a refused key look like "no data". A visible build stamp on the phone (there is
none, so "has this phone updated?" cannot be answered on the device). The backup header's `restore`
text, which still says "SERVICE ROLE key". The Worker's lack of caller auth. Deleting the
`94681023.pdf` object from Storage (a dashboard decision).

---

## THE DESKTOP SIGNS IN (r102 / B3a)

_Written directly into this file at r102, 25 Nov 2026._

**Auth build B3a** (`docs/auth-design.md` §4; B3 was split: B3a desktop r102, B3b phone r103). B0,
B1 and B2 were live. Jeremy's Auth login existed with an owner profile; public sign-up was believed off (it was ON until B6 turned it off, 18 Dec 2026);
every table still had its allow-all policy. This build makes the desktop sign in and send the
user's token on every request, so B4 (Worker enforce) and B5 (table policies) can later depend on
it. It depends on neither. Desktop only; no SQL, no Worker, no mobile change.

### What was measured before anything changed
- **supabase-js version:** npm `latest` was 2.119.2 (19 Nov, under two weeks old); 2.119.0 needed
  two patches inside a fortnight. Pinned **2.118.0** (15 Oct, never patched). The jsDelivr bytes of
  `dist/umd/supabase.js` were compared with the same file in the npm tarball (equal, 218,252 bytes),
  and the tarball's sha512 with the registry's `integrity` (equal). SRI = sha384 of those bytes.
- **supabase-js sends `Authorization: Bearer <publishable key>`** on its own token requests (read in
  the bundle: `_initSupabaseAuthClient` sets it as a default header). The prompt's rule is that the
  key is never a bearer, so `authFetch` strips it. **Probed first:** the live token endpoint gives the
  same answer with and without it — bogus credentials → `400 invalid_credentials` both ways; a
  bogus refresh token → `400 validation_failed` both ways. Four failed attempts against a
  non-existent email; nothing could sign in.
- **2.118.0's sign-out removes the stored login even when the logout request fails**, and a failed
  refresh **preserves** the session while its access token is still valid, and is **cached for 60 s**
  per refresh token (`lastRefreshFailure`). And a refresh that fails because Supabase Auth is
  unreachable returns no session from `getSession()`, so read naively, offline looks like signed
  out. All three shaped the code below.
- **Grants:** in the B0 baseline, `authenticated` holds exactly `anon`'s privileges on all six tables,
  and every policy is for `public`. Switching every request from the anon role to `authenticated`
  therefore changes nothing at the database today.
- **The live server and FIX 5:** a PATCH of a slug no row has → **`200 []`** with
  `return=representation`; the same PATCH with r101's `return=minimal` → **`204`**, which r101
  reported as "✓ Saved". (Probed with a slug that cannot exist; a GET before and after shows no row.)

### FIX 1 — sign-in
`<head>` loads supabase-js 2.118.0 (exact version, `integrity`, `crossorigin`). `authBoot()` replaces
the old `setTimeout(dbLoadAll, 300)`: a stored login → `authSignedIn` → `dbLoadAll`; none → the
signed-out state and the sign-in card (email + password, `autocomplete` username/current-password,
no sign-up, no reset — the card says the owner sets a new password in Supabase. A recovery email
would not work: r102 ignores sign-in links in the URL, `detectSessionInUrl: false`). The
session is supabase-js's default (`localStorage['sb-hjtguzieguogfjbwikwt-auth-token']`, the
desktop's first localStorage use), persists across reloads and refreshes itself. The sidebar shows
"Signed in as <email>" and **Sign out** (`signOut({scope:'local'})`, remove the stored login,
reload — reloading is the only way to be sure nothing of that login stays in the tab). A
**different** login signing in mid-session reloads; the **same** login carries on with memory intact.

### FIX 2 — one header helper, and no request without a user token
`sbHeaders(extra)`: `apikey` = the publishable key, `Authorization` = `Bearer <user token>`, or
**null**. `sbFetch(url, init)` is the only Supabase fetch; `DB` is its only caller. The old
`DB.headers` getter and the private header blocks in `addToMasterCatalogue`, `importByCode`,
`dbSaveClient` and `dbSaveProducts` are gone. With no session the request is refused locally and
the app enters the signed-out state.

### FIX 3 — one Worker helper
`workerFetch(url, init[, ms])` for the four AI sites and the upload: the user's bearer, no `apikey`.
A 401 whose body is `{"error":"token_expired"}` → one refresh, one retry. (That body is the B4
contract; it is recorded in `auth-design.md` §7 "What r102 (B3a) already expects of B4".) The three
callers that used `fetchWithTimeout` keep their exact timeouts (25 s, 25 s, 60 s); the two that used
plain `fetch` stay untimed. `generateAIQuestions` gained `if (!response.ok) throw …`. Every call
site's handling of Anthropic's 200-with-error envelope is unchanged.

### FIX 4 — the signed-out state
`enterSignedOut(reason)` is the one way in (reasons: `no_session`, `refresh_failed`,
`rejected_after_refresh`, `session_ended`, `library_missing`). It uses the **r98 banner**, which
now puts signed out above everything, with a **Sign in** button, and names any change that did not
save. Mid-session the card also opens by itself. `refuseWriteBackendDown` calls
`refuseWriteSignedOut` first, so all nine guarded entry points (`addClient`, `saveProduct`,
`saveBulkCostPrices`, `applyInvoiceToProducts`, `saveStockAdjustment`, `importByCode`,
`finaliseStocktake`, `rolloverPeriod`, `deleteClient`) refuse before changing anything. Every
other write is refused at the DB layer (reason `'signedout'`, nothing sent, the persistent banner).
**Signed out is never `_dbDown`.** A Supabase 401 → `authRefreshOnce` (one refresh shared by
concurrent requests) → one retry; refresh failed, or still 401 → signed out. **Supabase Auth
unreachable is `'unreachable'`, not signed out.**

The guarded entry points keep their existing return values (`applyInvoiceToProducts` already
returns `false`; the rest are `onclick` handlers whose return nobody reads). Changing `return;` to
`return false;` in them would have touched `finaliseStocktake`, `rolloverPeriod` and `saveProduct`
(CRITICAL functions) for no behavioural effect. `addClient` and `deleteClient`, which changed
anyway, return `false`.

### FIX 5 — writes prove they landed
`DB._write` is the one write path: `return=representation`, `select=<key column>`, zero rows back =
`'norows'` = failure (loud, the persistent banner; not a reachability claim). It covers
`upsertResult`, the new `insertResult` and `patchResult`, and `deleteResult`. Upserts get the same
check: cheap, and a zero-row upsert would be just as false a success. `deleteClient` now deletes on
the server first and drops the venue only when its row came back deleted (it used to remove it
first and never read the answer).

### FIX 6 — `addClient`, and one `clientSlug`
Owner-only (`authCheckOwner`: the user's own `ap_profiles` row with their own token, only exactly one
row with `is_owner === true`), a plain INSERT (`DB.insertResult`, no `on_conflict`: a duplicate is
409, never an overwrite), then READ BACK by slug before it goes on screen. The `_origAddClient`
wrapper — which sent a second no-row PATCH — is gone. The first `clientSlug` (no `c_` prefix, at the
upload helpers) was dead, because the later declaration always wins. Deleted. **Proven on live data:** the
remaining definition reproduces every stored slug (1/1); the deleted one reproduces none (0/1).

### FIX 7 — `importByCode`
`code = X AND (client_slug = <active venue> OR client_slug IS NULL)`, `order=created_at.desc.nullslast`,
`limit=1`, through `DB.getResult`, answer checked (`importByCodeFailText` — never "not found" for
a refused or unreachable lookup). **The `IS NULL` half is a fallback for the r101 phone; remove it
in B3b.** No venue selected → refused by name.

### FIX 8 — the backup
Owner-only (checked before any table is read), and it now carries `ap_profiles` and
`ap_memberships` (schema 2, per-table `order` — those two have no `id`). `BACKUP_NOT_INCLUDED` says
Supabase Auth itself is not in it; the `restore` text now says secret key from a terminal, and that
the two auth tables are restored through the SQL Editor.

### Outside the prompt, and why
- **The dashboard crashed on a brand-new venue** (`c.insightPrev.bdr`, then `c.metrics.map`), from the
  first upload in April 2026. In r101 this threw inside `addClient`'s `selectClient`, after the new
  venue was pushed to memory, which is also why the wrapper's second save never ran. A new venue
  would otherwise show the previous venue's insight card. Jeremy's live check walks straight into it, so the two lines now
  render empty for a venue without those fields. `renderPage` differs by exactly those two lines.
- `renderDbStatus` says "Not signed in — nothing loaded" instead of "connecting…".

### Verified (scratchpad harness `r102/verify-r102.mjs`, 153 / 153; `r102/mutants.mjs`, 13 / 13)
The real page script and the real pinned supabase-js bundle, booted in node `vm` tabs against a stub
server that answers like Auth + PostgREST + the Worker and records every request.
- **Census (static):** exactly four `fetch(` calls in the file, all inside the doors; `sbFetch` only
  in `DB`; `workerFetch` at exactly the five Worker sites; the key read only by `DB.init`,
  `sbHeaders`, `sbAccessToken`, `authFetch`, `authInitClient`, `showSupabaseSetup`; "Bearer " + key
  only in `authFetch` (which removes it). The same scan finds the five key-as-bearer sites in r101.
- **Census (dynamic):** 40 data/Worker requests across boot, sign-in, reload and every call site —
  every Supabase one `apikey` = key + `Bearer <issued user token>`, every Worker one the bearer and
  no `apikey`, none with the key as bearer; token grants with no `Authorization`. **Coverage: all 20
  call sites (15 `DB.*`, 5 `workerFetch`) exercised**, instrumented the r101 way.
- **Behaviour:** no login → card + banner and **zero** requests; sign-in loads; reload reuses the
  login; a forced 401 → one refresh, one retry with the new token; two concurrent 401s → one shared
  refresh; still-401 → signed out; Auth unreachable → `unreachable`, not signed out; signed out →
  **zero** requests from 23 entry points, each refusing correctly; the same login resumes, a different
  one reloads; an auditor's `addClient` and backup are refused with no insert and no table read;
  zero-row PATCH/DELETE → `norows`; a duplicate INSERT → 409; an expired, unrenewable login is loud at
  boot and mid-session; sign-out sends one logout and leaves no stored login; a missing library
  leaves the app signed out and says why.
- **Negative controls on r101:** the ghost PATCH returned `true` and "✓ Saved"; every r101 request
  carried the key as bearer; r101's `addClient` sent PATCHes, no insert, and threw in the dashboard.
- **Structural:** 52 CRITICAL compute and write-entry functions byte-identical; 23 changed (exactly
  the intended set), 29 added (the sign-in section + `importByCodeFailText`), 1 removed (the dead
  `clientSlug`). `dbLoadAll`, `refuseWriteBackendDown`, the four AI sites, `buildBackupBundle` and
  `renderPage` each differ ONLY by their stated change. Mobile files identical to HEAD.
- **Mutants (13 / 13 caught by the check aimed at each):** the key as a fallback bearer, the strip
  removed, zero rows as success, no 401 retry, the venue filter dropped, the owner check always yes,
  the signed-out refusal forgotten, no Worker bearer, signed out as unreachable, `addClient` back to a
  PATCH, a Worker retry on any 401, the backup not owner-gated, sign-out leaving the login behind.

### Deliberately NOT in this build
The phone (B3b / r103), the Worker (B4), any SQL or policy (B5). A password-reset flow — it needs
recovery-link handling, which r102 deliberately does not do. An owner gate on `deleteClient` (B5's
`DELETE = is_owner()` will enforce it server-side, and FIX 5 reports the refusal). The
`finaliseStocktake` wrapper still calls `dbSaveSession`/`dbSaveClient` after a refused finalise
(pre-existing; harmless — they are refused too). `auth-design.md` §6 note 3 (an auditor's master
write is refused under B5 and only `console.warn`s). Mobile's silent `loadProductsFromSupabase`.

---

## DELETE VENUE: OWNER-ONLY, NAME TYPED TO CONFIRM (r103)

_Written directly into this file at r103, 30 Nov 2026._

Desktop only; not a B step. r102 was approved on 25 Nov but not pushed until 30 Nov, and Jeremy's 8
live checks passed the same day (`docs/auth-design.md` §4). Check 8 added a test venue,
"B3A Test", and then found no way to delete it. **B3b is renumbered r104** (it was planned as r103).

### What was measured before anything changed
- **The delete existed but could not be seen.** It was a `×` in the corner of each Overview card,
  styled `opacity:0.4` in `--text3` (`#5a5856` on `#141720`), with no label, and only on the Overview
  page. One click on "Delete client" in a plain confirm deleted the venue.
- **It was not owner-only.** r102's harness kept this deliberately (B5's `DELETE = is_owner()` was
  to enforce it). Measured on the r102 build: an auditor login deletes a venue, with no name typed.
- **`if (DB._ready)` skipped the server.** With the database not configured, r102 dropped the
  venue from the screen without sending anything, and it came back on reload.
- **Client info showed the wrong venue.** `renderClientInfo` returned early for a venue with no
  `info` (every venue `addClient` makes), without clearing the page. So "B3A Test"'s Client info kept
  1 Up's contacts and click-to-reveal site codes from the last render (measured on r102).
- **What a delete reaches, from the schema.** `ap_audit_sessions` has no foreign key (baseline).
  `ap_mobile_counts.client_slug` is `ON DELETE SET NULL` and `ap_memberships.client_slug` is
  `ON DELETE CASCADE` (B1). `dbLoadAll` attaches a period row only to a venue whose slug matches.
- **Live, read-only:** "B3A Test" is `c_1796002583035`, with 0 period rows, 0 phone counts,
  0 products and 0 invoices. Across the live tables, no period row or tagged count names a missing
  venue.

### The change
- **Two clear controls:** a labelled **Delete…** button on each Overview card (`.ov-del-btn`:
  `--text2`, red on hover), and a **Delete venue** card at the bottom of Client info
  (`deleteActiveVenue`).
- **`deleteClient(id)`, now async:** refuses while signed out or with the database down
  (`refuseWriteBackendDown`), or when it is not configured. Then the owner check
  (`authCheckOwner` → `ownerRefuseText('Deleting a venue')`) runs **before** any box opens.
  Returns false when refused, true when the box opened.
- **`openDeleteVenueModal(c)`:** says the delete cannot be undone, what goes, and what stays. The
  name is escaped (`rptEsc`); r102 interpolated it raw. The venue's name must be typed exactly:
  spaces at either end are ignored, capitals count (`venueDeleteNameMatches`). Delete starts
  disabled; the click re-checks the text, and a busy flag stops a double click from sending two
  DELETEs.
- **`confirmDeleteVenue(id, typed)`:** re-checks the typed name and the refusals at the moment of
  the write, then sends ONE `DB.deleteResult('ap_clients', '?slug=eq.<slug>')`
  (return=representation, select=slug, zero rows = `'norows'` = failure). On success it drops the
  venue from memory. If it was the active venue, it also clears the period pin, resets the switcher
  and goes to All clients. On failure, "VENUE NOT DELETED", the r98 banner, and the venue stays.
- **`renderClientInfo`** now clears the page and says "No site information has been recorded for
  this venue" when there is no `info`. Everything from `const info = c.info;` on is unchanged.

### What a venue delete removes, and what it leaves
It removes the `ap_clients` row, with the products, invoices, sales, recipes, suppliers, client
info, notes and its copy of its periods. Its `ap_memberships` rows cascade. It **leaves**:
- the `ap_audit_sessions` rows (invisible to the app, still in backups);
- the `ap_mobile_counts` rows, untagged, so any venue can import them by code through r102's
  `IS NULL` fallback until B3b;
- the PDFs under `Invoices/<slug>/`.

r103 deliberately does not delete these: removing more is a decision for Jeremy, and §3 makes a
session delete owner-only too. For "B3A Test" there is nothing to leave.

### Verified (scratchpad harness `r103/verify-r103.mjs`, 205 / 205, twice; `r103/mutants_r103.py`, 12 / 12)
- **The r102 suite, kept as a regression run** (153 checks): sign-in, census, every call site
  exercised (the delete's `DB.deleteResult` now sits in `confirmDeleteVenue`), 401 refresh, signed-out
  refusals (`deleteClient` included), owner gates, zero-row writes, the Worker, sign-out. Its delete step
  now awaits the owner check and types the name.
  The unmodified r102 harness stops at that step on r103, exactly as intended: it clicks Delete
  without awaiting or typing.
- **Section V (41 checks):** opening the box sends only the owner check. 9 wrong names leave Delete
  disabled; a forced click and Enter still send nothing; the exact name with spaces at the ends
  enables it. Cancel sends nothing. A 403, a zero-row delete and an unreachable database each
  refuse, and the venue stays. Signing out while the box is open, or the database not being
  configured, refuses with nothing sent. A double click sends one DELETE. An auditor is refused
  before any box opens, and a failed owner check is refused too. A name holding HTML is escaped.
  The success path from Client info sends exactly `GET ap_profiles` → `DELETE ap_clients?slug=eq.<slug>&select=slug`
  with the user's bearer. It leaves the other venue's row byte-identical and **every other table
  untouched**, lands on All clients, and a fresh tab finds one venue, with the orphaned period
  row on the server attached to nothing.
- **Negative controls on r102 (4):** an auditor deleted a venue with no name typed; database not
  configured → the venue left the screen with no request; Client info for "B3A Test" showed 1 Up's
  contacts and site info; the only control was the `×` at `opacity:0.4`.
- **Structural, r102 → r103:** changed exactly `deleteClient`, `renderClientInfo`, `renderOverview`
  (so every compute function is byte-identical). Added exactly the five delete helpers, removed
  none. `renderOverview` differs only in the control. Outside functions: only comments,
  `APP_VERSION` and the busy flag. Outside the script: only the CSS and the Client info card.
  Mobile files identical to HEAD.
- **Mutants (12 / 12 caught by the check aimed at each):** owner check skipped, any name matches,
  capitals ignored, the click trusting the button, no click-time refusal, no not-configured guard,
  no busy guard, dropped from screen when refused, staying on the deleted venue's page, Client
  info keeping the last venue, the name unescaped, and also deleting the period rows. Two of them
  (no click-time refusal, no not-configured guard) are second safeguards: without them, nothing is
  sent anyway, and only the wording differs.

### Deliberately NOT in this build
Deleting a venue's period rows, phone counts or PDFs. A way to add site info to a new venue
(`toggleClientInfoEdit` still does nothing without `info`). Escaping venue names elsewhere in the
app: the Overview card, the dropdown and every other template still interpolate `c.name` raw, as
before. Hiding the delete controls from non-owners: they are refused on click, the `addClient`
pattern. The phone (B3b / r104), the Worker (B4), any SQL (B5).

---

## THE PHONE SIGNS IN (r104 / B3b)

_Written directly into this file at r104, 30 Nov 2026._

**Auth build B3b** (`docs/auth-design.md` §4). B0–B3a and r103 were live. The phone (r101) still
called Supabase with only the publishable key, and every table still allowed everything, so nothing
broke yet; but B5.4 cannot lock `ap_mobile_counts` until every phone signs in and tags its counts.
Phone + one desktop line; no Worker, no SQL, no policy.

### What was measured before anything changed
- **8 inline Supabase `fetch` calls**, each building its own headers with the key as the bearer: venue
  list, product load (venue + master), product push (GET + PATCH), site info, count push (DELETE +
  POST).
- **6 name-derived slugs** (`'c_' + name…`): `connectByCode`, `switchMobileVenue`, and the fallbacks
  in the venue loader, the product load, the product push and site info.
  - The venue switcher listed `VENUES`, an always-empty array, so its only working control was a
    typed venue name.
  - `connectByCode` read `#session-code-input`, which does not exist, so it threw on use.
- **`loadProductsFromSupabase` failed silently four ways** (no config, HTTP error, no row, exception),
  plus a fifth (master densities). It also downloaded every venue's full record to use one. "Connected
  to X" was toasted before the load began; measured on r101, it shows with the load answering 500.
- **The count push was DELETE `?code=X` then POST, both unchecked.** Measured on r101: syncing a code
  another venue held deleted that venue's count, and replaced it with an untagged one.
- **`syncWithCode` (sync with the desktop's code) could never send**: it wrote to
  `#export-code-display`, which does not exist, and threw first. It also toasted "synced" whatever
  happened. `acceptAndSync`'s final toast likewise covered any push failure.
- **The desktop's delete box (r103) showed the venue name in CAPITALS.** The global
  `label{text-transform:uppercase}` rule (`index.html:108`) reached the `<strong>` inside the label,
  while the typed match is case-sensitive.
- **Live, read-only:**
  - "B3A Test" is gone and left nothing behind.
  - `ap_mobile_counts` holds only the two July/August rows, so no count from 30 Nov reached the server
    (see `auth-design.md` §4).
- **supabase-js 2.118.0, read in the bundle and measured in the harness:**
  - Renewing an expired token with no signal retries 8 times over ~25 s before giving up.
  - The failure is then cached for 60 s per refresh token (`lastRefreshFailure`): a retry inside the
    window sends nothing.

### The change
- **FIX 1, sign-in:** the same pinned supabase-js and SRI as the desktop, auth only.
  - An email + password card when there is no session. No sign-up, no reset.
  - The session persists (the default `sb-<ref>-auth-token`) and refreshes itself.
  - "Signed in as … · Sign out" on the connect screen, the venue switcher and the sync screen.
  - Sign out is this phone only. It does not reload, and the count stays.
  - A stored login that cannot be renewed for lack of signal is **offline, not signed out**:
    `authBoot` retries itself every 61 s, and on `online`.
- **FIX 2, one door:** `sbHeaders` / `sbFetch` / `sbRequest` replace the 8 inline blocks.
  - No token means no request.
  - A 401 gets one shared refresh and one retry; a refused refresh means signed out.
  - Data requests time out at 20 s.
- **FIX 3, states:** `renderStatusBanners` paints persistent banners into five hosts: signed out ·
  offline · "Signed in but no venues assigned" · venues failed · a venue that did NOT load or is not
  visible (with Retry) · master densities missing · "Checking your sign-in…".
  - `_venueLoad` records every product-load outcome.
  - "Connected" is toasted only after the products are in.
  - The session strip's dot is no longer always green.
  - Site info says when it did not load.
- **FIX 4, slugs from the server:** the venue list reads `slug,name:data->>name,color:data->>color`.
  - The product load reads only this venue's `products`, and site info only `info`.
  - `connectByCode`, `switchMobileVenue`, `switchToCustomVenue`, `VENUES` and the "Or enter manually"
    box are gone. `switchMobileVenueAt(idx)` switches by the server list.
- **FIX 5, tagged counts:** INSERT with `client_slug`, then on 409 (23505) a PATCH filtered on code AND
  slug. If that changes zero rows, the code is another count's: it is never touched, and a phone-made
  code is renewed (`countCSV`, the same template). A desktop-typed code is refused.
  - 409 (23503) means the venue no longer exists.
  - Every write uses return=representation, and zero rows is a failure. Nothing is deleted.
  - The product PATCH proves it landed too.
- **FIX 6, desktop:** `text-transform:none` on the delete box's name, and `APP_VERSION`. Nothing else.
- **Outside the prompt:**
  - `syncWithCode`'s missing-element crash is fixed, and its toast tells the truth.
  - `acceptAndSync` reports the push outcome.
  - The switcher now also repaints the session code.

### Verified (scratchpad harness `r104/verify-r104.mjs`, 132 / 132 on the final files; `r104/mutants_r104.py`, 15 / 15)
- **Static census:**
  - Exactly two `fetch(` in the phone script (`authFetch`, `sbFetch`). `sbFetch` is only in
    `sbRequest`, which has 8 call sites.
  - The key is read only by `authFetch`, `authInitClient`, `sbAccessToken` and `sbHeaders`, and
    "Bearer " + key appears only in `authFetch`, which removes it. r101 had 8.
  - No name-derived slug, no `return=minimal`, no DELETE, no sign-up. r101: 6 slugs, 2, 1.
  - The supabase-js tag is identical to `index.html`'s, and its SRI equals sha384 of the verified bytes.
  - The twins are byte-identical.
- **Dynamic census (39 data, 15 auth, 0 Worker requests):** every data request carries the key in
  `apikey` and an issued user token as the bearer. Token grants carry no Authorization.
- **Behaviour:**
  - No login → card, zero requests. Sign-in → the venue list (slug/name/colour), with server slugs.
  - Connect → "Connected" only after this venue's products and master answered.
  - Each of the five load failures is a named banner. r101 showed "Connected" with a 500.
  - **Counting offline AND signed out: zero requests and zero `getSession` calls**, every line saved
    under the r101 storage key.
  - Signed out: sync refused with nothing sent, the count kept, CSV still works.
  - Sync → one row tagged with the slug. A re-sync updates that row.
  - A code another venue holds is left byte-identical, and the count lands under a new code. r101
    deleted it.
  - A desktop code that is taken is refused. A missing venue says so.
  - 401 → one refresh, one retry; concurrent 401s share one refresh; auth unreachable is offline, not
    signed out; a refused refresh, or still 401, means signed out.
  - "Signed in but no venues assigned"; a venue list 503 named.
  - **Airplane-mode boot with an expired token:** "Offline" + "Checking your sign-in…" at once. After
    supabase-js gives up (8 attempts, 25 s): still not signed out, the login still stored. Signal back
    → the cached failure sends nothing → the 61 s self-retry renews it.
  - Reopen → still signed in, no auth request, the count restored.
  - A different login reloads. The switcher uses server slugs.
  - Site info reads only `info` and reports a failure.
  - A zero-row product PATCH is a failure.
- **r101 vs r104 on the same data:** the loaded `PRODUCTS` are byte-identical, and so is the synced
  `csv_data` (and `countCSV`). r104 adds `client_slug`.
- **Structural:**
  - Changed: exactly 10 network/connect functions. Removed: exactly the 3 name-derived paths. Added:
    the module, `switchMobileVenueAt` and `countCSV`.
  - **The 76 counting / scan / weigh / storage / CSV functions are byte-identical**, and so are the
    top-level wrappers (`processBarcode`, `openArea`, `saveAreaAndBack`).
  - Outside functions: only the module state, the listeners and the start-up check.
  - Desktop vs r103: one function changed, and the whole file differs by exactly the label and the
    stamp. No `worker/` or `sql/` change.
- **The r103 desktop harness on the r104 desktop:** 202 / 205. The 3 failures hard-code r103's stamp,
  or assume the phone files are untouched.
- **Mutants (15 / 15, each caught by the check aimed at it):**
  - the key as a fallback bearer;
  - the authFetch strip removed;
  - no 401 retry;
  - a zero-row write counted as saved;
  - the counting path asking for the session;
  - DELETE before the insert;
  - the re-sync PATCH not scoped to the venue;
  - no `client_slug`;
  - "Connected" before the load;
  - a silent product failure;
  - no signal at boot = signed out;
  - sign-out reloading the page;
  - a name-derived slug in the switcher;
  - the venue list downloading full records;
  - the desktop label uppercased again.

  Two of them first exposed weak spots in the harness, now fixed. The fallback-bearer mutant was
  caught only statically until D6 checked every network path while signed out. The label mutant was
  caught only indirectly until DT checked `text-transform:none` itself.
- **Harness faults found and fixed along the way (rule 6):**
  - The static checks first matched my own comments; they now run on comment-stripped code.
  - One check carried an `|| length === 8` escape hatch; it is now an exact set.
- **Code bugs the harness found:**
  - The banners printed "HTTP ?" (the state objects keep the code in `http`; the wording read
    `status`).
  - A blank connect screen for the ~25 s supabase-js spends retrying offline; it now shows "Checking
    your sign-in…" and, from `navigator.onLine`, "Offline".
  - The 60 s cached failure, now covered by the self-retry and the "try again in a minute" wording.

### Deliberately NOT in this build
- Removing the desktop's `IS NULL` import fallback, or its stale "REMOVE in B3b (r103)" comment: that
  is a B5.4 prerequisite, once every phone runs r104.
- A service worker, so a cold start with no signal still cannot load the page.
- A phone master-catalogue writer.
- `removeItem` saving to storage.
- Retrying a product push made while signed out or offline: it stays on the phone, as in r101.
- The Worker (B4), any SQL or policy (B5).

---

## EVERY COUNT GETS ITS OWN IDENTITY (r105)

_Written directly into this file at r105, 10 Dec 2026._

Not a B step, but it must land before B5.4 locks `ap_mobile_counts`. r104's live check on 9 Dec found
the defect (`docs/auth-design.md` §4). The phone keeps its session code per venue until **Reset for
next audit**, so a 1-line test synced under `AP-3128`, the code this phone had kept since 21 August.
r104's re-sync PATCH (matched on code + venue) then rewrote the 78-line August count's row. The
desktop's re-import replaced that code's `importedCounts` record, and no backup held
`ap_mobile_counts`. The August figures survive only as period seq 1's closing count.

### What was measured before anything changed
- **Live, read-only (10 Dec 2026):**
  - `ap_mobile_counts` holds 2 rows, both tagged `c_1775024388916`: `AP-5723` (24 Jul, 88 lines) and
    `AP-3128` (1 line). 0 untagged, so FIX 4 is safe.
  - `AP-3128`'s `created_at` now reads 2026-12-08 21:16:22 UTC, not the 21:12:34 recorded on 9 Dec, so
    the row was rewritten once more after that read.
  - No `count_id` column yet (a `select=count_id` answers 400 `42703`).
  - The catalogue's six Kirin rows are all 330 ml cans with no tare. None carries `_userAdded` or `vol`,
    the two fields a phone-made product is saved with, so none is a phone-made row as the phone saved
    it. The server therefore cannot show which phone copy raised the 9 Dec Kirin box.
- **In the code (r104):**
  - Every code is drawn from 9,000 values in 5 places. Nothing but the code tells two counts apart.
  - The re-sync PATCH is filtered on code + venue. `markCountImported` overwrites the code's record in
    place. `importByCode` re-stages a known code without a word. `BACKUP_NOT_INCLUDED` names
    `ap_mobile_counts` as "transient".
  - **The false alarm is real.** `saveMobileProduct` keeps its product in the phone's storage flagged
    `_userAdded` after `pushProductToSupabase('create')` has saved it to the catalogue. On the next
    load, `loadProductsFromSupabase` finds that name in the catalogue and reports a clash: the
    product clashes with itself. The r90 box then fires at every sync, whatever the count holds.

### The change
- **FIX 1, SQL** (`sql/r105-count-id.sql`, `r105-verify.sql`, `r105-rollback.sql`, the B1 pattern):
  - `ap_mobile_counts.count_id uuid NOT NULL DEFAULT gen_random_uuid() UNIQUE`; each existing row gets
    its own id. `UNIQUE (code)` stays.
  - It ends with `notify pgrst, 'reload schema'`.
  - The DEFAULT is what keeps the live r104 phone working: its INSERT sends no `count_id`.
- **FIX 2, phone:**
  - `startNewCount()` sets a new code AND a new `newCountId()` (`crypto.randomUUID`, falling back to
    `getRandomValues`) at every venue start, then `loadFromStorage` restores the saved count's own. A
    count saved by r104 has none, so it keeps the new one.
  - `saveToStorage` keeps `countId` beside `code`; that line is its only change.
  - `pushCountToSupabase`: INSERT with `count_id`. On a duplicate, a PATCH filtered on **`count_id` +
    venue**, never on code. One row back = this count's own earlier sync, updated (and moved, for a
    code the desktop typed). Zero rows, or a duplicate on the PATCH = the code is another count's: it
    is never touched, and a phone-made code is renewed while a typed one is refused. `count_id` is
    saved before anything is sent.
  - A server without the column answers PGRST204 / 42703. The phone then refuses as `notready`, names
    the SQL, and writes nothing.
  - Reset: a new code AND a new `count_id`.
  - `syncWithCode` gives the phone its own code back when the typed one is refused.
- **FIX 3, desktop import:**
  - `markCountImported` APPENDS `{ code, at, lines, countId, syncedAt }`.
  - `priorCountImports` matches by code OR count_id. `reimportConfirmText` lists each earlier import
    (when, how many lines, same count / a DIFFERENT count / the same count under another code), says
    what the server holds now, and says what OK and Cancel do. It is asked BEFORE staging.
  - The list shows every import with its time.
- **FIX 4:** `importByCode` filters `client_slug=eq.<venue>` only.
- **FIX 5, phone:**
  - The r90 box is asked only for clashes this count contains (`countedCollisions`). It spells out
    "OK = sync anyway" and "Cancel = do NOT sync now. Nothing is sent", and Cancel toasts "Not synced".
  - The false alarm: `sameVessel` compares `unitVol || vol || 750`, `tareG` and `fullG`. The same
    vessel is adopted silently, at load and in `loadFromStorage`. A different vessel (Penguins
    5 L vs 700 ml, or a tare changed on the desktop since) is still reported.
- **FIX 6, backup:** schema 3. `ap_mobile_counts` is in `BACKUP_TABLES` and out of
  `BACKUP_NOT_INCLUDED`. Each venue's summary has `mobileCounts`. The restore text names
  `on_conflict=count_id`.

### Verified (scratchpad `r105/h/`, all on the final files)
- **`sql-test.mjs`, 38 / 38** (PGlite in the B1 state, 2 rows):
  - Forward → "applied · 2 · 2 · 2 · 0". Every older column of both rows is byte-identical, and the
    verify passes 14 / 14.
  - A second run is refused and changes nothing.
  - r104's INSERT gets a default id, and its PATCH keeps the id.
  - A duplicate code or `count_id` is 23505. A NULL or a malformed id is refused.
  - The rollback keeps every row byte-identical, a second rollback is refused, and re-apply works.
  - The guards: no B1, or no `UNIQUE (code)`, is refused and changes nothing.
  - **13 mutants each fail exactly the verify checks aimed at them.** Two first "failed" on my
    expectations, not the verify: a NULL id also fails the distinct check, and an extra column also
    fails the older-columns list. Both are true positives; the expectations were corrected.
- **`phone-test.mjs`, 63 / 63.** The real phone script (r105, plus r104 as the control) runs in a vm
  against real Postgres behind a PostgREST stand-in. Every "untouched" is a whole-row diff with the
  changed set derived.
  - A re-sync changes one row (its own) and only `csv_data` / `lines` / `created_at`. The PATCH is
    filtered on `count_id` + venue, and the phone says "Re-synced".
  - **Jeremy's exact state** (an r104 count under AP-3128, no id): the AP-3128 row is byte-identical,
    one new row lands under a fresh code, the phone names AP-3128 as left alone, and the next re-sync
    updates the new row only. **r104 rewrites AP-3128 (the defect reproduced).**
  - Reset gives a new id and code. Count 2 drawing count 1's code becomes a new row, and count 1's row
    is byte-identical.
  - **Two phones on AP-7777**, one after the other and concurrently: two rows, each holding its own
    count, and each re-sync touches only its own row. **r104: B overwrites A.**
  - A typed free code moves this count's row. A typed taken code is refused, nothing changes, and the
    phone keeps its code.
  - Before the SQL: `notready`, nothing written, the SQL named. The r104 phone works before and after
    the SQL.
  - 25 lines counted through the real `addItem` sent 0 requests.
  - FIX 5: no box for a clash the count does not contain (r104 asks). The box when it does: Cancel
    sends nothing, OK syncs. **The phone's own saved product, reopened: no clash** (r104 reports it).
    A tare changed since is still reported.
  - Across a mixed session, every write is an INSERT or a PATCH by `count_id`, there is no DELETE, and
    both pre-existing rows stay byte-identical.
- **`desktop-test.mjs`, 31 / 31.** The real import, history and backup functions, extracted byte-exact
  with acorn, against the same server.
  - A first import asks nothing and records `countId` / `syncedAt`.
  - A re-import asks once, naming when, lines, "this same count", the server's count, OK and Cancel.
    Cancel leaves staging, history and the venue byte-identical. OK appends, and the first entry is
    byte-identical.
  - The pre-r105 AP-3128 entry (22 Aug 2026, 9:03 am NZ, 78 lines) is named and kept. A different
    count under the same code is named as one, and so is the same count under another code.
  - FIX 4: the lookup is `client_slug=eq.` only, and neither an untagged nor another venue's count
    imports (r104 imports the untagged one). r104 asks nothing and overwrites the August entry.
  - The backup after and before the SQL holds `ap_mobile_counts` byte-identical to the table: schema
    3, the header and note count it, and the six earlier tables are there. r104 has none. An
    unreadable `ap_mobile_counts` refuses the whole export.
- **`structural.mjs`, 22 / 22** (acorn, every top-level declaration):
  - **Phone:** exactly 10 functions changed (the connect, storage, sync and reset paths), 6 added, none
    removed. 185 of 195 byte-identical, among them all 45 named counting / scan / weigh / BLE /
    CSV / door functions, and 91 by name pattern. `saveToStorage` = r104 + exactly one line.
  - **Desktop:** exactly 4 functions changed (`importByCode`, `markCountImported`,
    `renderImportedCountsHint`, `buildBackupBundle`), 2 added. 500 of 504 byte-identical, among them
    all 38 named compute / report / finalise / door / backup-read functions.
  - Markup is identical in both files, and the Worker has no diff. The twins are byte-identical.
- `node --check` and brace balance pass on all 11 script blocks.
- **The harness caught two whitespace slips of my own:** the edit tool had stripped the trailing space
  from two untouched `saveToStorage` lines and from one blank line. They were restored byte-exact; no
  line now differs by whitespace alone.

### Deliberately NOT in this build
- Restoring the August `importedCounts` entry for AP-3128 (it is in the 19 Nov backup), or recovering
  the 78-line CSV. The CSV cannot be recovered; its figures are period seq 1's closing.
- Moving the key to `(client_slug, code)`, or dropping `UNIQUE (code)`. r104 phones still rely on it.
- Stopping an r104 phone from overwriting by code. Only updating the phone does that: it reloads to
  r105 the first time it opens with signal.
- Showing a phone's count_id on screen. It is not something a person types.
- The duplicate `id="sync-status-row"` on the sync screen (r104 and earlier). The first one is used.
- The Worker, the compute path and the report (FIX 7).

### Live (recorded 11 Dec 2026)
- **SQL first, 10 Dec 2026.** Jeremy ran `sql/r105-count-id.sql` and `r105-verify.sql` (14/14).
  Before the push, a read-only check of the live table found:
  - 2 rows, each with its own uuid `count_id`, and 0 untagged;
  - AP-5723 (88 lines) and AP-3128 (1 line) otherwise unchanged.
- **Then the push, 10 Dec 2026** (`949fa7c..4f5b924`, 18:05 NZDT). It also carried B4's Worker source
  `c308c10`; pushing does not deploy the Worker. GitHub Pages served
  `2026-06-10-r105` / `3.8-2026-06-10-r105` within a minute. The served `index.html`, `mobile.html`
  and `mobile2.html` are byte-identical to the commit.
- **Jeremy's live checks passed (reported 11 Dec 2026):**
  - a sync made a new row, and a re-sync updated that row in place;
  - Reset gave a new code and a new row;
  - a manual sync to `AP-3128` was refused;
  - AP-5723 and AP-3128 were untouched.
- **Confirmed on the server, read-only, 11 Dec 2026:**
  - AP-5723 (`created_at` 2026-07-24 20:36:11 UTC) and AP-3128 (2026-12-08 21:16:22 UTC) have the
    same CSV md5 as before the push.
  - Every row has its own `count_id`; 0 untagged.
  - Jeremy deleted the test rows AP-2779 and AP-6611. AP-4019 (row 34, 1 line, synced 2026-12-10
    20:40:14 UTC) was still on the server at that read. It was the phone re-syncing after the first
    delete: `pushCountToSupabase` INSERTs first, so a count whose row is gone comes back as a new
    row until the phone is Reset. Jeremy deleted it again and Reset the phone (new code AP-1375, not
    synced yet).
- **Read again 14 Dec 2026 (read-only):** AP-4019 is gone. Two rows remain: AP-5723 (88 lines) and
  AP-3128 (1 line), with the `created_at` above, each with its own `count_id`, 0 untagged. CSV md5s,
  for the next comparison: AP-5723 `ee0ec0a7c63d5dbc94adf23d72c79449`, AP-3128
  `c2462875fd8cec7de7a7e2fb2d15f229`. The import list is unchanged (the two entries below).
- **Not yet seen live:** the desktop's re-import question, and a schema-3 backup.
  - The venue's import list holds only AP-5723 and AP-3128.
  - The AP-3128 entry is dated 2026-12-10 06:42:35 UTC, about 1½ hours after the push. It has no
    `syncedAt` and replaced the earlier entry, so a desktop page still running r104 wrote it. r105's
    `markCountImported` is the only writer of that list in r105, and it always appends with
    `syncedAt`.
  - **An open desktop tab keeps its old build until it is reloaded.**

## SAVE BATCH SAVES (r106)

_Written directly into this file at r106, 15 Dec 2026._

Desktop only. Not a B step: B5.2's live check L2 found it (`docs/auth-design.md` §4 "B5.2").

### What was measured before anything changed
- **Live, 15 Dec 2026 (Jeremy, after B5.2 was applied):** L2 ran `dbSaveBatches()` with the empty
  list. It sent `POST /rest/v1/ap_batches?on_conflict=slug` and got `400` `42703` "column slug does
  not exist".
- **In the code (r105):** `DB.upsertResult` looks the conflict column up in a map:
  - `ap_clients` and `ap_master_products`: `slug`;
  - `ap_audit_sessions`: `session_id`;
  - `ap_products` and `ap_batches`: `null`, meaning "send no `on_conflict`", so PostgREST merges on
    the primary key.

  But the lookup ended `}[table] || 'slug'`, and `null || 'slug'` is `'slug'`. `ap_batches` has no
  `slug` column (read live: `id`, `data`, `updated_at`).
- **History:** the same lines are in the repo's first commit of the desktop file (`2733505`,
  8 May 2026). Save batch has never saved, and `ap_batches` is empty live.
- **The other `||` fallbacks:** I grepped every map lookup with a `||` fallback in `index.html`
  (`}[x] ||` and `NAME[x] ||`). They are:
  - `keyCol` (all strings);
  - the file-format labels and the period status badges;
  - the category, colour, icon, density and POS-group maps.

  None holds a `null`, `''`, `0` or `false` that `||` would replace. `mobile.html` has no such lookup.

### The change
- **`DB.upsertResult`:** the map is now named `conflictCols`, and the lookup is
  `Object.prototype.hasOwnProperty.call(conflictCols, table) ? conflictCols[table] : 'slug'`.
  - A table mapped to `null` sends no `on_conflict`.
  - `'slug'` stays the fallback, but only for a table that is not in the map.
  - It uses `hasOwnProperty`, not `in`, so a name like `toString` cannot pick up a prototype member.
    r105 sent such a name the function's source as its `on_conflict`; no table has such a name.
- **`APP_VERSION`** is `2026-06-10-r106`. `mobile.html` / `mobile2.html` are unchanged (still r105).

### Verified (scratchpad `r106/harness.mjs`, 32 / 32)
- **The requests come from the real code of both builds.** `DB`, `dbSaveBatches`, `dbSaveSession`
  and `clientSlug` are lifted out of the r105 snapshot and r106 with `acorn`, and run in a node `vm`.
  Their one door, `sbFetch`, is a small PostgREST translator:
  - it turns each request into the SQL PostgREST runs: `ON CONFLICT` on the URL's `on_conflict`,
    else on the table's primary key;
  - it runs that SQL in PGlite, in the live state (B1, B5.1 and B5.2 applied), as a given login.
- **Negative control:** r105 reproduces the live failure exactly. The owner's `dbSaveBatches()` gets
  400 `42703` "column "slug" does not exist", reported as a failed save, and nothing is written.
- **r106:**
  - `dbSaveBatches()` with the empty list succeeds (live check L2) and creates row 1 with `[]`;
  - a second save, with a real batch, takes the conflict path and updates row 1;
  - a double save (Save batch sends two) leaves one row;
  - an auditor's save is refused `403` by B5.2's policy, and reported as a failed save.
- **Request shapes, derived:** 8 table names were sent through both builds' `upsertResult`. Only
  `ap_batches`, `ap_products` (the same `null` entry; a dead table) and the two prototype-name edge
  cases changed. `ap_clients`, `ap_master_products`, `ap_audit_sessions` and an unmapped table send
  byte-identical requests: URL, method, headers and body.
- **Same outcomes:** under r105 and r106 alike, these give identical results and rows:
  - `dbSaveSession`: an insert, then an update on `session_id`;
  - two master-catalogue upserts;
  - an `ap_clients` upsert.
- **Source diff, derived:**
  - of `DB`'s members, only `upsertResult` changed;
  - of the app script's top-level declarations, only `DB` and `APP_VERSION`;
  - the other four script blocks, and everything outside the app script, are byte-identical.
- **`node --check`** passes on every script block of all three files, and brace balance is 0
  everywhere. A first draft of the new comment quoted `}[table]`, which put the naive brace count at
  −1 (the r105 snapshot is 0); the comment was reworded.

### Deliberately NOT in this build
- `deleteBatch`: the batch card's Delete still throws (CLAUDE.md backlog; item 1 since 19 Dec 2026).
- `DB.keyCol` has the same prototype-name quirk for a name like `toString`. No table has such a
  name, and none of its values is falsy, so it is left as it is.

### Live (recorded 15 Dec 2026)
- **Pushed 15 Dec 2026** (`dbe0e37..537fc6c`, with B5.2's `facab85`). GitHub Pages served
  `2026-06-10-r106` about 20 s later. The served `index.html`, `mobile.html` and `mobile2.html` are
  byte-identical to the commit; the phone stays `3.8-2026-06-10-r105`.
- **B5.2's live check L2 passed on r106** (Jeremy, 16:17 NZDT): `dbSaveBatches()` with the empty list
  printed `saved: true`. A server read then found exactly one `ap_batches` row: id `1`, data `[]`,
  `updated_at` 2026-12-15 03:17:34 UTC. This is the first Save batch that has ever landed, and it is
  also the owner's write through B5.2's policy (`docs/auth-design.md` §4 "B5.2").

---

## NO VENUE'S PRICES LEAVE THAT VENUE (r107 / P1)

Desktop only. Written 28 Dec 2026 with `sql/p1-master-approved-fields.sql`; the SQL was applied and
verified live that day, then r107 was pushed. The decision, the run order
and the test results are in `docs/auth-design.md` §4 "P1".

**Defects, each reproduced on r106's real code first:**
- `addToMasterCatalogue` sent `{ ...prod }` for a product new to master: cost, history, sell, supplier.
  A renamed product is new to master too, so it did the same.
- That copy was shallow: `costHistory` was the same list as the venue's, so later prices followed.
- `saveProduct` pushed `{ ...prod }` into every other venue, and had `supplier` in `syncFields`.
- `applyInvoiceToProducts` ended with a loop that passed `subcat: ''` for every line, which blanked the
  master's sub-category on every import (the venue's own copy was never affected).

**Fix:** one approved list (`MASTER_FIELDS`), one picker (`approvedProductFields`, which copies lists),
one shape for another venue (`productForOtherVenue`). An approved list, not a banned one: r88 and r97
both added commercial fields to products, and a banned list would have missed each.

**Traps:**
- The other venue's copy needs `cost: '—'` and friends, because `renderProducts` prints them as they are:
  approved fields alone would show "undefined".
- The invoice loop reads the sub-category from the venue's product, not the review menu: a menu whose
  options do not include the stored value shows its first option.
- The trigger must drop fields silently. Refusing would break every save from a tab still on r106.
- The trigger function's text must not contain the table's name: the final verify (check 15) flags
  functions that mention a locked table.

**Deliberately not in this build:** the visible message for a refused master save (its own pre-invite
job); the invoice loop taking the category from the invoice's reading rather than the review screen;
cleaning old supplier names or prices already copied between venues (there is one venue today).

## "SAVED" MEANS EVERY PART OF IT LANDED (desktop r108, phone r106 / P2)

Written, pushed and live 29 Dec 2026. Decisions, tests, hashes and live checks: `docs/auth-design.md` §4 "P2". Rules:
`CLAUDE.md` "Saving".

**Traps met while building it:**
- Two refusals close together: the second one's read-back was skipped because the first was still running.
  `saveRunRestores` now looks again.
- A refused finalise or roll over must bring the staged count back, and only at its own venue:
  `stagedCountSnapshot` holds it while another venue's stocktake is open.
- A phone save whose ANSWER was lost is already stored; Retry of a new product must see its own row there
  (same name, same vessel) and not call it a clash.
- `restoreVenue` refills the venue object in place: other code holds references to it.

**Unchanged on purpose:** `saveProduct` still copies tare and full weight into the same-named product of every
other venue the login works on; re-importing sales still adds to the period's totals; the report record is
kept in the venue record, not in the period's own row; a phone or a second desktop can still overwrite. The
next job fixes the overwriting and the tare copy (Jeremy, 29 Dec 2026).

## TWO DEVICES NO LONGER OVERWRITE EACH OTHER (desktop r109, phone r109 / P3)

Written and tested 29 Dec 2026; live 30 Dec 2026 (the SQL first, then the push). Decisions, tests, hashes, run order and live checks: `docs/auth-design.md`
§4 "P3". Rules: `CLAUDE.md` "Two devices".

**Traps met while building it:**
- A conditional PATCH that matches nothing and one that RLS blocks answer the same (`200 []`). Only a re-read of
  the row's `updated_at` tells them apart.
- This app's own save, read back before its answer arrived, looked like another device's and raised a question.
  What was sent is remembered (`_sent`).
- Merging an invoice and its period's purchases separately could keep one side's invoice and the other's lines.
- Two devices could each start a venue's first period: the look before Finalise now covers "no period yet".
- An unexpected error while combining left the save "on its way" for ever. It now counts as not landed.
- The venue record could go out before a period saved by the same click, if the code named it first. No action did,
  but the queue now guarantees the order.
- The form's own serve suggestion (30 / 150 ml) blocked the shared list's serve size: it counted as typed.
- Broken copies that "survived" were mostly a second guard doing its job; the copy has to break both.
