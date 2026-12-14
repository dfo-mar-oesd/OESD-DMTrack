# Design review: SPEC.md (phase 1)

Reviewed against Emily's stated requirements and `import/legacy_qc_tracking.tsv`
(229 missions, 1999-2026, CRLF line endings, 13 columns). Ranked by severity.

## High

**H1. Any ordinary status update wipes a dataset's issue tags.**
Spec: "tags on the latest note or event ... are the current issue tags. Clearing = a row with empty tags."
So when Patrick marks biochem `Accepted` with the tags box left empty, `6 flags remaining` silently disappears.
Imported note rows and event rows also share one timestamp (`2026-12-08T00:00:00Z`), so whether the imported tags
survive depends on row order.
*Fix:* make tags change only on purpose. Either (a) give `tags` an explicit "unchanged" meaning: rows where step_id != `note`
never affect tags, and tags come from the latest `note` row only. Or (b) have the Update form pre-fill the current tags
and always write them back. (a) is simpler and harder to get wrong. Also say in the spec whether a note row with an
empty `dataset` applies to all datasets of the mission (recommended) or to none.

**H2. The import leaves almost every historical mission "incomplete" with the wrong current step.**
- There is no legacy column for `lab_qc` (AZMP/AZOMP/FIXED/BBMP) or for `cioos` (all groups). All 229 missions
  would show Lab QC = Not started, `current_step` = "Lab QC", and the "lab" queue would list them all.
- `Quality_Control_LB` is blank on 38 rows whose Current Step = `Completed` (12 AZMP, 4 AZOMP, 4 BBMP, 8 HL2,
  10 GF). With "blank → no event", lead_qc stays Not started, so these sit in Lindsay's and Marc's queues.

*Fix:* infer instead of leaving gaps. If `Quality_Control_EO` is Complete, or `QC_Data_Loaded` is Yes/Reload Required, write
`received`/`lab_qc` = Done and blank LB = `N/A`, each with note "inferred at import". For `cioos`, write no event but
add one bulk step: Emily marks the historical CIOOS state (Accepted/N/A by year range) right after import. Until then,
have the "incomplete only" filter optionally ignore cioos. List the inference counts in import_report.md.

**H3. "Latest wins" uses client clocks at 1-second resolution with no defined tie-break.**
Two edits in the same second, or a laptop clock running a few minutes slow (VPN, never synced), make a correction lose to the
older value without any warning. Import rows all share one timestamp.
*Fix:* (1) Before appending, set `ts = max(now_utc, latest_ts_for_that_key + 1s)`. The user saw that state, so their
edit must sort after it. (2) Tie-break by `ts`, then file name, then row number within the file (stable `order()`).
(3) Generate ts with `format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")`, never local time.

**H4. Append-only CSV on SMB: partial writes, Excel locks, Excel re-saves.**
- `write.table(append=TRUE)` interrupted by a network drop can leave a half line. The next append then joins it,
  and `read.csv` on the whole file fails or misaligns columns. That breaks the app for everyone.
- When someone double-clicks `events_emily.csv`, Excel takes a write lock. Emily's next save then fails with "cannot open file".
- If they save from Excel, the file is rewritten in ANSI with reformatted timestamps, `Jan-Apr` turned into a date,
  `99022` turned into a number, and quoting dropped. That is the end of append-only.

*Fix:* (a) Build each row in memory and write it with one `cat(..., sep="", file=f, append=TRUE)` that includes its
own `\n`. Before writing, if the file is non-empty and doesn't end in `\n`, write a `\n` first. (b) Make the reader
tolerant: parse each file inside `tryCatch`, drop rows with the wrong field count or an unparseable ts, and show
"N bad rows skipped in <file>" on the About tab instead of crashing. (c) Wrap every append in `tryCatch`. On
failure, show a red modal ("Could not save: <file> may be open in Excel"), keep the form contents, and do not refresh as if saved.
(d) Give the logs a non-Excel extension (`.log`, still CSV inside) in a `log/` folder, with a README warning. Also write
`status.csv` next to `status.html` on each rebuild, so people have a safe file to open in Excel.

**H5. Deployment may be blocked before anything else matters.**
Government of Canada workstations often block `.exe` launched from network shares (AppLocker/SRP), so
`R-Portable` on S: may not start for Marc or Patrick. The fallback to installed R then loads `lib/` packages built
for a different R minor version, which fails with "package was built under R x.y" or a namespace load error.
*Fix:* before building more features, pilot the .bat on Marc's and Patrick's PCs. In the .bat (or at the top of app.R),
check that `R.version` major.minor equals the version `lib/` was built with (store it in `lib/R_VERSION.txt`). On a
mismatch, show a plain message telling the user to use the `status.html` page. Keep `status.html` as the always-works read-only view.

**H6. Fixed-station events in batch "" are orphaned once batches are defined.**
The import writes 2026 HL2/P5/BBMP events (Data_Available = `Partial`) with batch `""` and no batches. When Emily later
sets `Jan-Apr;May-Aug;...`, `status_table` looks for those batch labels, and the imported history drops out of the grid.
The same thing happens on any batch rename.
*Fix:* define in core that for batch-scope steps, an event with batch `""` is the default for every batch that has
no event of its own. Show events whose batch label is no longer defined in the timeline, marked "(old batch)".
Also ask Emily to supply the 2026 batch labels, so the import can use them.

## Medium

**M1. Full-row latest-wins on missions/datasets loses concurrent edits.** Emily fixes a descriptor. Lindsay, whose form
is a minute old, ticks has_carbonate. Lindsay's row puts the old descriptor back. *Fix:* re-read the current row at save time
and write only the changed fields on top of it (merge on save). Or show "changed by X since you opened this" and abort.

**M2. No way to rename a mission.** `FALL_AZMP_2026` is a placeholder, and the real cruise ID will replace it. All events
are keyed by name. *Fix:* add an optional `renamed_to` column to the missions log. The reader maps old → new
before reducing. Alternatively, document "create new + set old active=FALSE + note" and accept that history stays on the old name.

**M3. Carbonate routing by dataset-name match is fragile and attaches whole-bottle submissions to one split.**
A split named `Bottle - DIC/TA` or `Bottle - alkalinity` does not match "carbonate". CCHDO/SDG also expect the full
bottle file, not just the carbonate split. *Fix:* add a `carbonate` TRUE/FALSE column to the datasets log (an Add-dataset checkbox,
defaulting to TRUE for the name `Bottle` and for names matching `carbonate|dic|tic|alk|pco2|ph\b`). Carbonate steps attach
only to datasets with carbonate = TRUE.

**M4. Fixed-station carbonate handling: the spec's interpretation is sensible, but its defaults contradict her statement.**
She gave two statements: "fixed stations → BioChem + CIOOS" and "when the year is complete, submitted to OCADS, CCHDO,
SDG and CIOOS". The spec's `annual` scope plus `carbonate` condition reconciles them correctly. However, `has_carbonate`
defaults to TRUE only for AZOMP, and the import rule gives FALSE for every HL2/P5 mission, including 2026, because the
history is all `NA` or blank. As a result, the year-end OCADS/SDG/CCHDO steps never appear for fixed stations. *Fix:*
default has_carbonate = TRUE for FIXED in Add mission, and set it TRUE for 2026 FIXED missions at import. Ask Emily which
stations and years actually had carbonate (Shediac? GSS?) and whether CCHDO really takes HL2/P5.

**M5. Legacy history for steps that are no longer routed disappears.** BBMP has OCADS `Complete` ×7 (SDG ×2) and
`Not Started` ×2 (e.g. BCD2023667). GF has OCADS `Complete` ×1. Routing has no such steps, so the events never display.
*Fix:* write these as text in the import note ("Legacy: OCADS Complete, SDG Complete"), not as step events. Count them in the report.

**M6. Lead QC scope and the meaning of the LB column.** The data supports "LB = lead review" generally: LAT2025146 (AZOMP)
has LB = Complete and the note "nutrients QC'd by Marc". So for GF, mapping LB → `lab_qc` mixes two meanings (9 GF
rows are Complete). Lindsay reviews fixed-station **nutrients** only, but the spec puts lead_qc on every FIXED bottle
split (chl/HPLC, carbonate). It is also unstated whether anyone does lead QC for BBMP. *Fix:* GF LB → note text, not
lab_qc. For FIXED, require lead_qc only for datasets named `Bottle` or matching `nutrient`. Put the BBMP lead-QC question
to Emily.

**M7. Gaps in the import tag regex and descriptor checks.**
- `no bottle QC loaded` (EN606, BCD2014667) matches neither `not loaded` nor `missing`, so it gets no tag.
- `some bottle data missing QC?` (HUD2021127) has no `bottle qc` substring, so it gets no tag.
- The spec lists `flags not loaded` twice (typo).
- `validate_descriptor` as specified passes `99022`/`18HU99022`: yy=99 and the last 3 digits match. On an empty
  descriptor (`FALL_AZMP_2026`) it fails at `substr` with a negative start.

*Fix:* add the patterns `no bottle qc`, `missing qc`, and `bottle data missing`. Add explicit checks to
`validate_descriptor`: an empty descriptor gives "missing descriptor", and a mission not matching `^[A-Z]` gives "no ship prefix".

**M8. 84 of 229 rows (37%) are `Reload Required`, so the grid turns red.** 42 of them have EO In Progress or Not Started
(Current Step `Quality_Control_EO`). That pattern means "raw data is in BioChem, the QC'd reload is pending", not
"a mistake was found". *Fix:* keep the status `Reload required`, but auto-tag those 42 `QC reload pending`. Let
the "needs attention" filter exclude that tag, so real problems stand out.

**M9. "My queue" assigns the wrong person and can't detect the user.** biochem's owner is `patrick`, but
`Not started` is Emily's action (send). Only `Submitted` is Patrick's. The people.csv keys (`lindsay`) will never equal
Windows `USERNAME`s, which look like `ogradye`. *Fix:* use the owner `emily` when biochem is Not started or Reload
required, and `patrick` when it is Submitted. Add a `username` column to people.csv. Or drop the screen (see L1).

**M10. Everyone overwrites one `status.html`.** Concurrent saves from two PCs can leave a truncated page. This is also the
only place the design writes a shared file in place. *Fix:* write to `status.html.<user>.tmp`, then
`file.rename()` over the target (replaces on Windows). Keep it in `tryCatch`.

**M11. Header bug in the spec's write call.** `col.names = !file.exists(f)` writes no header when the file exists but is
empty (0 bytes after a failed first write), and from then on every read is misaligned. *Fix:*
`!file.exists(f) || file.size(f) == 0`.

**M12. Encoding.** On R < 4.2 for Windows the native encoding is CP1252, so a note with é/è (common in Halifax names)
is written in ANSI and read back garbled. *Fix:* use `fileEncoding = "UTF-8"` (or `useBytes`/`enc2utf8` with `cat`)
on every write, `encoding = "UTF-8"` / `fileEncoding` on every read, and the same for config and the TSV.

**M13. Same user on two PCs writes the same file.** Emily on her desktop and laptop at once would interleave appends.
*Fix:* name files `events_<user>@<COMPUTERNAME>.csv`. The reader already globs `events_*`.

**M14. Annual steps become "current" too early.** If batches are added one at a time (only `Jan-Apr` defined), all batch
steps finish after the first batch, and CIOOS/OCADS show as the next action in January. *Fix:* add a `year_complete`
TRUE/FALSE to the datasets log. Annual steps are not actionable (they show as grey "waiting for year") until it is TRUE.

## Low

**L1. Over-engineering relative to "bare bones".** Candidates to cut or defer:
- the My queue screen: replace with an "owner of current step" filter on Status
- the live descriptor warning on Add mission: she said she doesn't want metadata work, so keep it in the import report only
- bulk update across steps: keep it CTD + Bottle for one step only

Keep: status.html (the only view for people R won't run for), notes, tags, batches.

**L2.** The CTD `received` owner is `lab`. CTD comes from the ship/Emily, so set the owner to `emily` for CTD rows in routing.

**L3.** The grid summary is ambiguous when batches mix `Done` and `N/A`. Define it: all complete → `Done` if any Done, else `N/A`.

**L4.** The program `GSS` (1 row, CAR2024400, note "Only HL2 data") is mapped to FIXED without confirmation. Ask Emily.

**L5.** Closing the browser leaves an `Rscript` running per launch. Add `session$onSessionEnded(stopApp)`.

**L6.** Notes containing newlines are legal quoted CSV but defeat any line-based recovery. Replace `\r?\n` with ` / `
on save.

**L7.** TSV reading: the file is CRLF, with leading spaces in Notes. `NA` vs blank matters: `NA` → N/A, blank → no event.
Read with `colClasses="character", na.strings=character(0), quote="", strip.white=TRUE`, otherwise `NA` and
blank collapse together.

**L8.** There is no place to record an accession or expocode per submission. The note field covers it, so mention that in the README rather than
adding a column.

## v2 (SPEC_v2.md against Emily's round-1 comments)

Ranked by severity. Most of SPEC_v2 reads her comments correctly: the name, the current-year box, the three QC steps,
the 4–5 column summary, expand-in-place, CTD from 2026 only, on-demand BioChem, and the status.html/status.csv split.

**V1 (High). Click-to-cycle wraps a completed step back to "Not started" in one click.** She asked for
"rotate in progress → completed", not a loop. With the wrap, an accidental click on a green chip silently reopens a finished
step. Undo only covers the last click, and a stray click is often unnoticed.
*Fix:* stop the cycle at the complete state:
- qc: Not started → In progress → Done
- submission: Not started → Submitted → Accepted
Clicking a complete chip shows the toast "Already complete. Use Edit to reopen". Reopening happens only in the Edit modal.
Also ignore a second click on the same chip until the server has answered (set a `pending` class on the chip and
clear it when the custom message comes back). This avoids double-advancing on a double-click.

**V2 (High). Undo can overwrite someone else's later change.** "Undo writes the previous status back" is blind. If Lindsay
advanced the same step after your click, Undo reverts her change.
*Fix:* Undo does a fresh read. It writes the previous status only if the step's latest row is still the one this session
wrote (compare ts and user). Otherwise it shows "Changed since by X; not undone".

**V3 (Medium). The historical CIOOS state is recorded on the wrong dataset.** Emily said the CTD data is on CIOOS. SPEC_v2
writes `cioos = Accepted` on the **Bottle** dataset, which asserts that the bottle data is on CIOOS, and the grid and
status.csv will show that as fact. The spec does flag the question, but the data is written as if it were confirmed.
*Fix (pick one, ask Emily):*
- (a) Write the CTD fact as a mission-level note only, and leave Bottle CIOOS untouched until she answers.
- (b) Keep the event, but use the note "[import] CTD on CIOOS per Emily; bottle CIOOS assumed, unconfirmed", and add the tag
  `CIOOS assumption` so the assumption can be filtered and cleared in bulk.

Option (b) keeps the summary green, as she probably expects. Also confirm the year boundary: "up until 2026" is read as ≤ 2025.
And confirm which HL2 years she meant (all of them?).

**V4 (Medium). DT child rows and the 10 s poll.** Any `renderDT` re-render (the poll, a filter change, a chip click) destroys
the child rows and resets scroll and paging. "Re-open from a JS set" works, but it flickers and re-requests every open detail on every
poll.
*Fix (simpler, fewer moving parts):*
- Render the data once, then update it with `DT::replaceData(proxy, data, resetPaging = FALSE, rownames = FALSE)`.
- Re-open child rows in a `drawCallback`.
- Refresh an open detail only when its mission's log rows changed (send `last_ts` per mission).

*Alternative:* drop DT for the summary. Use a plain HTML table, one `<tbody>` per mission with a hidden detail `<tr>`, filtered
server-side. At about 250 rows that is enough and avoids DT's redraw lifecycle entirely. It also matches status.html.

**V5 (Medium). A throttled rebuild can leave status.html stale.** "At most once every 30 s plus on session end": closing the
black window kills R, so `onSessionEnded` and any pending `later` callback never run. The last ≤30 s of changes then don't
reach status.html until someone else saves.
*Fix:* rebuild on the leading edge (immediately, if more than 30 s have passed since the last rebuild) and on the trailing
edge (`later` 30 s after the last change if another change came in). The page's "generated at" makes staleness visible.

**V6 (Low). Reader mapping of `eo_qc` → `dm_qc`.** The mapping must happen before `latest()` runs. Otherwise an old `eo_qc` row
and a newer `dm_qc` row for the same key are reduced separately, and either could show. `lab_qc` rows must also be
excluded from `current_step` and completeness. They should only appear in history, as "Lab QC (old step)".

**V7 (Low). Dropping Lab QC is consistent with what she said.** She listed "data received, lead QC, DM QC" and defined received as the
lab having delivered QC'd data. One consequence to state in the README: there is no longer any way to record "lab QC in progress".
Labs use the note field for that.

**V8 (Low). The "Current year only" checkbox in January.** On 2027-01-05 it hides all of 2026, while the 2026 data is still
mid-QC. *Fix:* use the latest year that has missions, or label the box "This year (2026)", with the year computed at startup.

**V9 (Low). Add mission for a backfilled year below 2026 creates a CTD entry**, which contradicts "historical doesn't need CTD dummy
entries". *Fix:* pre-tick CTD only when year ≥ 2026, and show a one-line hint.

**V10 (Low). BioChem check.**
- The spec is otherwise sound: on demand, no credentials on the share, whitelisted literals.
- Add a query timeout so a hung Oracle doesn't freeze the session: odbc `timeout = 20`, or `DBI::dbExecute(con, "ALTER SESSION ...")`.
  Each user has their own R process, so a hang only blocks that user. Still, show "Checking… (up to 20 s)".
- Note that BioChem `NAME` may not equal the tracker's mission id. With 0 rows, the summary should say "no loads found for
  NAME = 'X' (check the BioChem mission name)", not imply that nothing was loaded.
