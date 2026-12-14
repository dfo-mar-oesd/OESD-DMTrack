# Code review and end-to-end test (phase 2)

All tests ran on copies (`/tmp/review_copy`, `/tmp/rt2`). The original folder was not modified. R 4.3.3.
The test scripts are in `/tmp/review_tests/` (t1–t6).

**Ran OK:**
- The app starts headless: `GET /` returns 200, title "Data Submission Tracker", no errors in the log.
- One grid build (read logs + status_table + grid_table) on 229 missions takes 0.55 s.
- Behaviour confirmed:
  - latest-wins for normal ordering
  - resubmission history (Submitted → Reload required → Submitted, all 3 rows kept in the timeline)
  - `k/n done` (`2/3 done`), and `Issue` beats progress
  - mixed Done/N/A → `Done`
  - annual CIOOS row for a batched fixed station
  - carbonate routing: AZMP+carb → ocads/sdg/cchdo, AZMP−carb none, BBMP none, AZOMP all
  - `validate_descriptor` (catches 18VA16696, 99022 "no ship prefix", blank descriptor, HUD2002064)
  - `status.html` written (154 KB, 253 rows) through a temp file plus rename
  - writing a header into a 0-byte file
  - UTF-8 and newlines in notes round-trip (in a UTF-8 locale)
  - .bat quoting: no bugs found (see N1).

## Verified bugs

### B1. One broken line silently drops ALL of that user's history (core.R `read_csv_chr`, `write_log`)
`read_csv_chr()` wraps `read.csv` in `tryCatch(..., error = function(e) NULL)`, and the caller turns NULL into an
empty data.frame. `write_log()` appends without checking that the file ends in `\n`. If a write is interrupted
(VPN or SMB drop, PC sleeps), the next append is glued onto the half line, `read.csv` fails with "more columns than column
names", and every row from that user disappears from the grid. No message is shown anywhere.
*Repro (t4):*
1. Write 1 good event.
2. `cat('"2026-12-08T10:00:02Z","emily","JC1",', file=f, append=TRUE)`.
3. Write another event.
4. `read_all_logs()` now returns 0 events.

An unterminated quote (`..."Accep`) gives the same result.
*Fix:*
1. In `write_log`, before appending, if `file.size(f) > 0` and the last byte isn't `0x0a`, write `"\n"` first.
   (`con <- file(f,"rb"); seek(con, file.size(f)-1); last <- readBin(con,"raw",1); close(con)`.)
2. In `write_log`, replace `\r?\n` in every field with `" / "`, so one record is always one line.
3. Replace `read_csv_chr` for log files with a line-tolerant reader: run `readLines(encoding="UTF-8")`, keep the lines where
   `scan(text=l, what="", sep=",", quote="\"")` gives exactly `length(cols)` fields without warning, then
   `read.csv(text=good_lines, colClasses="character", na.strings=character(0))`. Return the number of dropped lines
   and show it on the About tab and as a notification.

A tested version of this reader is in `/tmp/review_tests/fix.R`. On the two broken files above it keeps 1 of 2 and 2 of 3 rows,
where the current reader keeps 0.

### B2. The Update form overwrites tags other people added since it was opened (app.R 663–669, 671–685)
`u_tags` is pre-filled only when `(mission, dataset)` changes (`key_changed("u_tags", ...)`). On save the form writes
`tags = input$u_tags`, which replaces the dataset's tags (`dataset_tags` takes the latest row).
*Repro (t6, shiny::testServer):*
1. Lindsay opens EN728/Bottle (pre-filled `Waiting for carbonate`).
2. Marc saves a note with `Waiting for carbonate;HPLC missing`.
3. The grid shows both tags.
4. Lindsay saves CIOOS = Submitted.
5. The tags are now `Waiting for carbonate`: Marc's `HPLC missing` is silently gone.

The same happens with the Add-note form (793–799). At the core level, any `append_event(..., tags="")` clears the tags. Example (t2):
an event from Patrick wiped BCD2023667's `Duplicates in BioChem`.
*Fix:* when the form is pre-filled, keep that snapshot (`reactiveVal`). On save, re-read the logs and write
`union(setdiff(current_tags_now, removed_by_user), added_by_user)`, where `removed = setdiff(snapshot, input$u_tags)`
and `added = setdiff(input$u_tags, snapshot)`. Bulk update already merges (773–779), so it is fine.

### B3. Latest-wins: same-second ties are broken by file name, and a slow clock loses corrections (core.R 225, 248)
`order(ts, seq_len(nrow(df)))`: the read order is the alphabetical order of the log files, not the order rows were written.
*Repro (t2):*
- Tie: `zed` writes sdg=Submitted, then `amy` writes sdg=Accepted, both at 15:20:00Z. The result is `Submitted`, because `events_zed.csv` is read last.
- Skew: Emily writes cchdo=Accepted at 16:00:00Z. Lindsay's PC runs 8 minutes slow and writes the correction at 15:52:00Z. The result is `Accepted`, so the correction is ignored.

*Fix:* in `append_event` (and in `append_mission` and `append_dataset`), if `ts` was not supplied, read the current latest ts for those keys and
use `ts <- max(now_utc(), format(as.POSIXct(latest_ts, tz="UTC", format="%Y-%m-%dT%H:%M:%SZ") + 1, "%Y-%m-%dT%H:%M:%SZ", tz="UTC"))`.
The user acted on the state they saw, so their row must sort after it. That fixes both cases. Optionally also show
"your PC clock is N min off" on About when `now_utc()` is behind the newest ts in the logs.

### B4. Events with batch "" disappear when batches are defined later (core.R 401–402)
`status_table` matches events on the exact `(mission, dataset, batch, step_id)`.
*Repro (t2):* BCD2026666/Bottle `received` = `In progress` (from the import, batch ""). After
`append_dataset(..., batches="Jan-Apr;May-Aug;Sep-Dec")`, the step shows `Not started` for all 3 batches, and every imported step on the
in-progress 2026 fixed stations (HL2, P5, BBMP) is reset in the grid.
*Fix:* after the exact match, for rows with `scope=="batch"` and `is.na(hit)`, fall back to the key with `batch=""`:
```r
miss <- is.na(hit) & st$scope == "batch" & nzchar(st$batch)
hit[miss] <- match(make_key(st$mission, st$dataset, "", st$step_id)[miss],
                   make_key(ev$mission, ev$dataset, ev$batch, ev$step_id))
```
In the mission panel, show events whose batch is no longer in the list as "(old batch)".

### B5. The imported grid has 0 of 237 datasets complete, and 47 are stuck at "Lead QC"
`complete = 0` because CIOOS has no legacy column, so it is `Not started` everywhere. As a result "Incomplete only" filters nothing.
Excluding CIOOS, 88 datasets would be complete.
47 datasets have current step "Lead QC" (Lindsay's queue has 40, Marc's 7) because a blank `Quality_Control_LB` writes no event. That includes
28 with eo_qc Done and biochem Accepted, for example HUD2021127 and BCD2016669.
*Fix (import_legacy.R, around lines 193–204):* write `lead_qc = N/A`, with the note "[import] blank in legacy sheet", when LB
is blank and EO is Complete. For CIOOS, after import, have Emily bulk-mark historical CIOOS state by year range,
or add an `--cioos-before YEAR=Accepted` option. Until then, list the count in import_report.md.

### B6. README tells users to clear an issue tag with a note that has no tags, but that doesn't work for the default "Whole mission" note
`dataset_tags` (core.R 449) ignores mission-wide rows that have no tags, and the Add-note form defaults to "Whole mission".
The import puts `Descriptor check` on mission-wide notes, so it can only be cleared one dataset at a time.
*Repro:* a mission-wide note "resolved" with empty tags on BCD2016669 leaves the tags as `Descriptor check`.
*Fix:* add a "Clear issue tags on all datasets" checkbox to the Add-note form for mission-wide notes. It writes one empty-tag note row
per dataset. Correct the README sentence.

## Risks (exact locations, not bugs against the spec)

- **R1. Mission details save is a full-row lost update** (app.R 854–887). The form is filled once per mission. If someone else
  changes has_carbonate or the descriptor in the meantime, saving puts back the stale values. Fix: re-read `m_row()` from disk on save
  and write only the fields that differ from the snapshot taken when the form was filled.
- **R2. FIXED missions default to has_carbonate = FALSE** (app.R 940: only `AZOMP` gets TRUE), and the import gave all 68 HL2/P5/
  Shediac/GSS missions FALSE. As a result, the year-end OCADS/SDG/CCHDO steps Emily described for fixed stations never appear unless someone ticks the box.
  Fix: `value = a_group() %in% c("AZOMP","FIXED")`, and set 2026 FIXED missions to TRUE after Emily confirms.
- **R3. Carbonate detection by dataset name** (core.R 350–353). `Bottle - DIC/TA` gets no OCADS/SDG/CCHDO (t2: TSTA). A
  mission with both `Bottle` and `Bottle - carbonate` tracks OCADS/SDG/CCHDO twice. Fix: match
  `carbonate|dic|tic|alk|\\bta\\b|pco2`, or add a per-dataset flag.
- **R4. Queue owner for biochem is always `patrick`** (core.R 513 uses `rows$owner[1]`). Patrick's queue has 37 items, but 3 are
  `Not started`, which is Emily's "send" action. Fix: if step is `biochem` and status is `Not started`, owner = `emily`.
  `default_person()` (app.R 34–39) only matches if the Windows login equals `lindsay` or `marc`. Add a `username` column to people.csv.
- **R5. No check that the R version matches `lib/`.** The .bat falls back to any installed R, while `setup_lib.R` builds `lib/` for one R
  minor version, so compiled deps (httpuv, later) fail to load on a different minor version. Fix: `setup_lib.R` writes
  `lib/R_VERSION`. The `-e` code in the .bat compares it with `paste(R.version$major, sub("\\..*","",R.version$minor))` and stops with a friendly
  message on a mismatch.
- **R6. A 2nd PC with the same login appends to the same file at once.** Use `<kind>_<user>@<COMPUTERNAME>.csv` in `write_log`. The
  reader's `^events_.*\\.csv$` glob already picks these up.
- **R7. `append_event` does not check** that the step_id exists, that the status suits the step kind (e.g. `Accepted` on
  `eo_qc` is accepted), or that annual steps have batch "". A cioos event with batch `Jan-Apr` is silently ignored (t2). The
  app enforces these rules, but import and scripts do not.

## Import spot-checks (all match the tsv)

| mission | tsv | imported |
|---|---|---|
| EN728 | AZMP; LB/EO Complete; Loaded Yes; OCADS/CCHDO/SDG Not Started; "waiting for carbonate" | has_carbonate TRUE; lead_qc, eo_qc Done; biochem Accepted; ocads/sdg/cchdo Not started; tag `Waiting for carbonate` |
| JC28302 | AZMP; carbonate cols blank; "no carbonate sampling" | has_carbonate FALSE; no carbonate steps; biochem Accepted |
| BCD2023667 | BBMP; Reload Required; OCADS etc. Not Started; "duplicated" note | biochem Reload required; OCADS rows kept as dormant (not shown); tag `Duplicates in BioChem` |
| LAT2025146 | AZOMP; all Complete | lead_qc Done; ocads/sdg/cchdo Accepted. The note "[nutrients QC'd by Marc]" confirms LB = lead review |
| BCD2016669 | P5; descriptor 18VA16696; LB blank; Loaded No | `Descriptor check` (696 vs 669); lead_qc Not started (see B5); biochem Not started |
| HUD2021127 | AZ(O)MP; LB blank; OCADS/SDG Complete; CCHDO blank | AZMP + note to confirm the program, tag `Descriptor check`; ocads/sdg Accepted; cchdo Not started; the note "some bottle data missing QC?" gets no tag |

The import report's counts and dormant-event table are consistent with the tsv. The report also flags the blank-LB and CIOOS
limitations honestly.

## Nits

- **N1** (.bat line 31/35): `dir /o:n` sorts by name, so `R-4.10.0` would sort before `R-4.9.x`. This is theoretical for now. No quoting bugs:
  paths go through `TRACKER_ROOT`, every `%...%` expansion is inside quotes, delayed expansion is off (so `!requireNamespace` is safe),
  `2^>nul` is escaped, and no parentheses sit inside the one `( )` block. A UNC launch only prints the harmless "UNC paths are not supported" line.
- **N2** (app.R 348–357): `rebuild_status_page` re-reads every log after each save, although `state()` already has them. Reuse `grid()`.
- **N3**: there is no `session$onSessionEnded(stopApp)`. Closing the browser leaves R running until the black window is closed. This is acceptable
  because the README says to close the window. Adding it avoids orphan R processes.
- **N4** (import_legacy.R 132): the tag rules miss "no bottle QC loaded" (EN606, BCD2014667) and "bottle data missing QC"
  (HUD2021127). Add `no bottle qc|missing qc`.
- **N5**: when run in a C/POSIX locale, `write.table` warns "invalid char string in output conversion" for "é". This is fine on Windows
  R ≥ 4.2 (UTF-8). If R-Portable is older than 4.2, require 4.2+ in the README.

## Re-review (after builder fixes)

Tested on a fresh copy (`/tmp/rr`, `/tmp/rr2`). Scripts: `/tmp/review_tests/r1.R` (core) and `r2.R` (shiny::testServer).
Timestamps used the default `ts=NULL` path throughout.

| finding | result | evidence |
|---|---|---|
| B1 broken line drops the file | **FIXED** | Repro: good row, then a half line `..."Accep`, then another good row. Both good rows are kept, and `problems` reports `events_pw.log: 1 bad line`. |
| B2 stale tags overwritten | **FIXED** | testServer: Marc adds `HPLC missing` while Lindsay's form is open. Her save keeps `Waiting for carbonate;HPLC missing`. A deliberate removal on the next save works. |
| B3 tie / clock skew | **FIXED** | zed then amy in the same second gives `Accepted` (amy). A row dated 10 min ahead, then a later correction: the correction is written at +1 s and wins (`Not started`). |
| B4 batch "" orphaned | **FIXED** | After batches are set, imported `In progress` falls back per batch (`0/3 done`). Jan-Apr Done gives `1/3 done`. |
| B5 import "Lead QC" / CIOOS | **PARTLY FIXED** | 2 datasets now at Lead QC (was 47; blank LB → N/A with a note, 45 lead + 14 GF). Still **0/237 complete**, because CIOOS has no source. The report states this; it needs Emily's bulk CIOOS decision. |
| B6 clearing mission-wide tags | **FIXED** | A plain whole-mission comment keeps `Descriptor check`. "Clear all issue tags" (whole mission) gives `''`. |
| R1 mission-details lost update | **FIXED** | Another user set has_carbonate=TRUE; a stale form saving only the descriptor keeps TRUE and applies the new descriptor. |
| R3 carbonate split detection | **FIXED** | `Bottle - DIC/TA` and `Bottle - pH` get OCADS/SDG/CCHDO. `Bottle` then does not (no double tracking). `Bottle` alone does. `chl/HPLC`, `nutrients` and `Phytoplankton` do not. BBMP gets none. |
| R4 biochem owner | **FIXED** | `step_owner`: Submitted → patrick; Not started / Reload required / Accepted → emily. The queue now has patrick 0, emily 201. |
| status.csv export | **OK** | Written next to status.html with a UTF-8 BOM and a "Waiting for" column; `csv_ok=TRUE`. |
| App headless start | **OK** | `GET /` returns 200 and the log shows no errors. Full grid build takes 1.0 s, read_all_logs 0.11 s. |
| R2 FIXED default carbonate | **NOT FIXED** (needs Emily) | app.R 1085 still sets TRUE only for `AZOMP`, so fixed stations never show the year-end OCADS/SDG/CCHDO steps unless the box is ticked. |
| R5 R/lib version check | **NOT FIXED** | No `R_VERSION` check in the .bat, setup_lib.R or app. |

No new verified bugs found.

Behaviour note: in core, a whole-mission row with empty tags now **clears** the mission-wide tags. The app's note form always merges, so this is safe from the GUI. However, scripts calling `append_event(..., dataset="", step_id="note", tags="")` will wipe mission tags. Document this in core.R's API header.

## v2 review (v2 + AZMP Reporting v3)

Tested on fresh copies (`/tmp/v3`, `/tmp/v3b`).
- Playwright scripts: `/tmp/review_tests/pw1.py`, `pw2.py`, `pw3.py`. Screenshots are in `/tmp/review_tests/shots/`.
- testServer script: `v3s.R`. BioChem script: `bc.R`, plus `docs/test_biochem.R` (75/75 pass).

### Verified bugs

**V2-B1. A double-click advances a chip two steps** (app.R `app_js`, the `$(document).on('click', '.cyc', ...)` handler).
The handler adds `.busy` but never checks it. A double-click sends two `cycle` events, and each one does its own fresh read.
*Repro (pw1.py):* `dblclick()` on a `Not started` chip writes 2 log rows, and the chip ends at `Done`.
*Fix:* first line of the handler: `if (t.hasClass('busy')) return;`. The re-rendered detail replaces the chip and so clears `busy`.
Also add `.chip.busy{pointer-events:none}`.

**V2-B2. Undo overwrites another user's later change** (app.R `observeEvent(input$undo)`, around lines 631–643).
*Repro (v3s.R):*
1. Emily cycles EN728/Bottle CIOOS to `Accepted`.
2. Lindsay sets it to `Reload required`.
3. Emily clicks Undo.
4. The step is now `Submitted`, and Lindsay's change is silently reverted.

*Fix:* in the undo handler, take the fresh state `s` and the current row. Write the old status only if
`row$status == lc$new && row$user == USER`. Otherwise call `warn(sprintf("%s was changed since by %s; not undone.", lc$label, row$user))`.

**V2-B3. A click on a completed chip reopens it** (core.R `next_status`). `Done → Not started` and `Accepted → Not started`.
This is per SPEC_v2/v3, but Emily asked to "rotate in progress → completed" (see REVIEW_design V1).
*Repro (v3s.R):* clicking EN728 Bottle DM QC (`Done`) gives `Not started`, and the only signal is a toast.
*Fix:* map `"Done" = NA` and `"Accepted" = NA`. Have the N/A branch in `input$cycle` say "already complete; use Edit to reopen".
This also covers the reporting chips, which use the same `next_status`.

### Risks
- **status.html can stay stale after the window is closed.** The rebuild is trailing-only (`schedule_rebuild`, 30 s), plus `onSessionEnded`.
  Both were verified: the final state appears after 30 s, and on session end. But closing the black window kills R before either runs,
  so the last ≤30 s of changes don't reach status.html until someone else saves. Add a leading-edge rebuild (when more than 30 s have passed since
  the last one). See REVIEW_design V5.
- **Historical CIOOS on the Bottle dataset (99 missions).** The note says "Historical CTD on CIOOS" while the step is Bottle CIOOS.
  The report asks Emily the question, so this is acceptable as long as she answers it (REVIEW_design V3).
- **The BioChem check is synchronous** (`withProgress` around `biochem_check`). A hung Oracle blocks that user's app until the driver
  times out. Only that user is affected.
- **Two DT assets return 404 here** (`strftime-min.js`, `dataTables.bootstrap5.min.css`). This is probably a DT/bslib version mismatch in this
  container's library. Confirm that `setup_lib.R` installs matching versions into `lib/` on the share.

### Verified OK
- **No horizontal scroll at 1280×900.** Checked on the Summary (doc 1280/1280, table wrapper 912), with a row expanded, on the AZMP Reporting tab (1222)
  with a product expanded, and in status.html.
- **Expand/collapse persists:**
  - the row stays open after a chip click
  - it stays open after the 10 s poll refresh
  - it stays open through a search filter change
- **Cycle rules:**
  - Not started → In progress
  - Issue → In progress
  - Reload required → Submitted
  - an N/A click writes 0 rows and shows a toast
  - tags are carried over (BCD2023667 keeps `Duplicates in BioChem`)
  - Undo works when nothing intervened (summary and reporting)
- **Concurrency:** Lindsay advances CIOOS first, then Emily clicks a stale chip. The server reads fresh and advances from Lindsay's value.
- **Throttle:** status.html, status.csv and reporting_status.csv are not written immediately, are written after 30 s, and the final click is flushed on session end.
- **status.html:** a mission click expands a read-only steps table. The filter also hides open detail rows. The reporting sections for 2026 and 2025 are present.
- **status.csv:** headers are `Data received, Lead QC, DM QC, BioChem, CIOOS, OCADS, SDG, CCHDO`. It has no "Emily QC" or "Lab QC" and 0 AZMP-REPORT rows.
- **Current year only:** shows 8 missions and disables the slider; unticking restores 229.
- **Add mission:** always creates `CTD`, `Bottle` and any extras. `AZMP-REPORT-*` names are rejected.
- **AZMP Reporting:**
  - 18 products
  - the run-once scripts (6 in areas) default to `N/A`, appear greyed and collapsed, and are excluded from k/n
  - milestone and script chips cycle and Undo
  - the "2025: not pushed" hint shows
  - pseudo-missions are absent from missions, events, the summary, the grid (and so the queue) and status.csv
- **BioChem:**
  - it is called only from the `act == "biochem"` button path
  - names and descriptors with a quote, space or `;` are rejected before any SQL is built
  - an invalid descriptor skips the QC query with a message
  - a missing driver gives a friendly `ok=FALSE`
  - the test suite passes 75/75, including password scrubbing and login failure
- `eo_qc → dm_qc` is mapped before `latest()`, and the import has no `lab_qc` rows.

## Final review (v4 + tidy-up + test suite)

Tested on fresh copies (`/tmp/fin`, `/tmp/fin2`, `/tmp/conc`). Scripts: `/tmp/review_tests/pw4.py` (Playwright, 1280×900) and
`conc_writer.R` (4 concurrent processes). The suite ran twice: **149 tests, 1127 expectations, 0 failed, 0 skipped, 48 s and 49 s**.
The counts were identical both times; there was no flakiness, and the real `log/` was untouched.

### Verified bugs
No code bugs found. All earlier REVIEW bugs are fixed and each has a regression test:
- B1, B3, B4, B5
- R1, R3, R4
- V2-B2
- V2-B1 (server side, plus a JS string check)
- V2-B3 (`Done` and `Accepted` are terminal; the toast says "already complete … use Edit to reopen")

**README is out of date in four places** (doc bugs, verified against the code):
1. Line 10–11: "The design contract is `docs/SPEC.md` plus `docs/SPEC_v2.md`". This omits SPEC_v3_reporting and SPEC_v4, which change
   routing. *Fix:* "… `SPEC.md`, overridden in order by `SPEC_v2.md`, `SPEC_v3_reporting.md` and `SPEC_v4.md`; the code API is in `docs/API.md`."
2. **The AZMP Reporting tab is not described** in "Daily use". It appears only in Code layout. *Fix:* add a bullet:
   - one row per product and report year
   - click a product to see its scripts
   - click a chip to advance Not started → In progress → Done
   - run-once scripts are N/A (change them in Edit)
   - Plots checked / Pushed to azmpdata
   - "Add report year"
   - `reporting_status.csv`
   - products come from `config/reporting_products.csv` (edit by hand)
3. **There is no "Running the tests" section.** *Fix:* add `Rscript tests/run_tests.R` (about 50 s; needs testthat, plus RSQLite/curl for some files)
   and point to `tests/README.md`.
4. **Two pieces of behaviour are not mentioned:**
   - (a) R now stops itself 10 s after the last browser tab closes (`app_lifecycle.R`). Users must re-run the .bat rather than reopen the URL.
   - (b) `config/people.csv` has a `login` column. My queue only recognises the person if Emily fills in Windows logins there, and they are all empty now.

   *Fix:* add one line for each, under Daily use and First-time setup.

### Risks
- **The laptop sleeps, or the network drops for more than 10 s.** The session then ends and the auto-shutdown stops R. The user comes back to a greyed-out
  page and must re-launch. That is acceptable, but say so in the README (see doc bug 4a), or raise the grace period to about 60 s.
- **One user on two PCs still writes to the same file** (open since R6). Four concurrent writers on local disk gave 800/800 rows and 0 bad lines.
  On SMB with client caching, concurrent appends to the same file aren't guaranteed. *Fix:* name files `<kind>_<user>@<COMPUTERNAME>.log`.
  The reader's glob already accepts that.
- **The timestamp +1 s rule drifts into the future under rapid writes on one mission.** In the 4-process stress test, 800 single writes left the newest
  ts 247 s ahead of the clock. In real use this is bounded by click speed (seconds), and ordering stays correct; only the displayed "Last change" times run ahead.
  *Fix if wanted:* bump only past the latest ts of the same `(mission, dataset, batch, step_id)` key, not the whole mission.
- **The test suite has no coverage for:**
  - concurrency between two OS processes (the in-process "Lindsay then Emily" tests cover the logic, not the file system)
  - the launcher `.bat`
  - `setup_lib.R`

  These need a Windows/SMB pilot; that is the right place for them, so list them as a manual checklist in tests/README.md.
- **R/lib version check (R5) is still open.** Mismatches are only caught by the README text.

### Verified OK (v4, Playwright 1280×900, no horizontal scroll)
- **BCD2026666 (HL2 2026):**
  - Bottle row: Data received / Lead QC / DM QC / BioChem / **OCADS / SDG**, with CIOOS blank and **no CCHDO column**
  - CTD row: **CIOOS** present, OCADS/SDG blank
  - summary submission chips: BioChem, CIOOS, OCADS, SDG
- **Add mission "Has carbonate" default:** ticked for **HL2 and AZOMP**; unticked for P5, AZMP, Shediac, BBMP and GF.
- **Hiding via Edit → Mission details:**
  - the modal closes
  - JC28302 disappears from the Summary (229 → 228)
  - the row is written as `active=FALSE` with all other fields kept
- **README routing table** matches `config/routing.csv` exactly. Click rules, BioChem setup, R-Portable order and the log rules all match the code.

### Code quality
- **The layout is clear for a maintainer:**
  - a thin `app.R` with a commented file map
  - `_disable_autoload.R` is correct for Shiny ≥ 1.5
  - server files are evaluated in one env in a documented order
  - no functions are unused
  - no TODOs
  - all of `app/` is ASCII
  - no `setwd`
  - paths use `normalizePath(winslash = "/")`, so UNC roots work
  - JS/CSS have an md5 cache-buster
- **Tests are meaningful:** they assert on log contents and on derived state, not on mocks of themselves. The fixtures are small and realistic, and every
  test uses a temp root. There is one weak spot: the V2-B1 guard is only checked by string-matching `dmtrack.js`.

### Nits
- `core.R` header still says "Data Submission Tracker … See docs/SPEC.md". In the API header, the `read_all_logs` return list omits `report_events`.
- The `setup_lib.R` comment uses `setwd("S:/.../data-tracker")`; it should be `OESD-DMTrack`.
- The import report text says "the status grid", which is now the Summary.
- `skip_known_bug()` in `tests/testthat/helper-setup.R` is defined but never used.
- The README folder tree omits `reporting_status.csv` and `tests/`.
- In the JS busy guard, the 5 s auto-release means that on a very slow share, a second click after 5 s can still advance twice. This is harmless because Undo exists.
