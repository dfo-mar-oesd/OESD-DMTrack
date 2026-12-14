# OESD DMTrack: v2 changes (Emily's round-1 feedback, 2026-12-08)

This file **overrides SPEC.md** wherever the two conflict. Everything not mentioned here stays as
SPEC.md (and the review fixes already in core.R) describe it.

## 1. Name

- The app is called **OESD DMTrack**, subtitled "Data Management Tracker · Ocean Ecosystem Science Division".
- This name goes in the navbar title, browser tab, status.html title/header, README title and the launcher.
- The launcher is renamed `OESD DMTrack.bat`, replacing `Data Tracker.bat`, which is deleted.
- The folder is shipped as `OESD-DMTrack\`. README examples use `S:\...\OESD-DMTrack\`.
  The code must not depend on the folder name.

## 2. Steps (clearer names, Lab QC removed)

New canonical steps, in order:

| order | step_id | label | kind | owner |
|---|---|---|---|---|
| 10 | received | Data received | qc | lab |
| 30 | lead_qc | Lead QC | qc | lindsay / marc |
| 40 | dm_qc | DM QC | qc | emily |
| 50 | biochem | BioChem | submission | emily→patrick (existing rule) |
| 60 | cioos | CIOOS | submission | emily |
| 70 | ocads | OCADS | submission | emily |
| 80 | sdg | SDG | submission | emily |
| 90 | cchdo | CCHDO | submission | emily |

- **`lab_qc` is removed** from routing. "Data received" means the lab has delivered its QC'd data.
- **`eo_qc` is renamed to `dm_qc`**, labelled "DM QC".
- The reader maps legacy ids: `eo_qc` → `dm_qc` and `lab_qc` → ignored (still shown in history,
  labelled "Lab QC (old step)"). Old .log files then keep working.
- Routing is otherwise unchanged:
  - AZMP: lead_qc owned by lindsay
  - AZOMP: lead_qc owned by marc
  - FIXED: lead_qc owned by lindsay (nutrients)
  - BBMP: as in SPEC
  - GF: no lead_qc

## 3. Datasets

- Every mission from **2026 on** has `CTD` and `Bottle`, plus optional bottle splits as before.
  The Add mission form always creates both, and the CTD/Bottle checkboxes are removed. Extra bottle
  splits are still allowed. A mission may drop CTD later from the edit modal (soft delete),
  for example a groundfish trip with no CTD.
- **Missions before 2026 have Bottle only** (no CTD entries). Emily is responsible for CTD from 2026
  data onward. The import already does this; keep it.

## 4. Historical CIOOS (import)

- Emily: "all the historical AZMP and AZOMP CTD data up until 2026 has been loaded to CIOOS, as well as HL2."
- Pre-2026 missions have only a Bottle dataset. So for every mission with year ≤ 2025 and program
  group AZMP or AZOMP, or program HL2, the import writes `cioos = Accepted` on the `Bottle` dataset
  with note `[import] Historical CTD on CIOOS (confirmed by Emily 2026-12-08)`.
- The report lists how many missions this covered. It also flags this question: "Does bottle data go to CIOOS,
  and is it on CIOOS for these missions? Other programs (P5, BBMP, Shediac, GF) still show CIOOS Not started."

## 5. Summary page (replaces the Status grid)

There is **one row per mission** and **no horizontal scrolling** at 1280 px width. The columns are:

1. **Mission**: the name in bold. Below it, small grey text: `program · year · descriptor`.
   A chevron (▸/▾) shows whether the row is expanded.
2. **QC**: one compact chip per active dataset, e.g. `CTD ✓` or `Bottle · DM QC`. The chip shows the dataset's
   current QC stage, i.e. its first incomplete qc-kind step, or ✓ when all qc steps are complete.
   Chip colour follows that step's status category: grey, blue, red or green. If batches are at
   different stages, show e.g. `Bottle · DM QC 1/3`.
3. **Submission**: one chip per **destination required by any dataset** of the mission, e.g.
   `BioChem`, `CIOOS`, `OCADS`. The colour is the combined status across the datasets that need it:
   red if any need attention; else green if all complete; else blue if any are in progress or
   submitted; else grey. A tooltip (title attr) gives the per-dataset detail.
4. **Issue tags**: small red-outlined pills (the union across datasets plus mission-level tags).
5. **Notes**: the latest note, truncated to about 80 characters, with the full text in a tooltip, and the date in small grey text.

Sidebar filters:
- **Search**
- **Year**: a slider plus a **"Current year only"** checkbox above it. When ticked, the slider is
  disabled and set to the current year.
- **Program**
- **Issue tag**
- **Incomplete only**
- **Needs attention only**
- **Reset filters**

The "Dataset type" filter is dropped. The summary line reads e.g. "229 missions · 180 incomplete · 84 need attention".

Rows are sorted by year (descending), then mission.

## 6. Expand-in-place detail (replaces the separate Mission page)

Clicking a mission row **toggles a detail panel directly under it** (a DT child row). There is no
separate page, and the Mission tab is removed from the navbar. Several missions can be open at once.

Implementation guidance (the app agent decides the details):
- Render the detail HTML on demand. Row click → `Shiny.setInputValue('expand', {mission, nonce})`.
  The server sends a custom message with the HTML, and JS inserts it into the child row.
- JS keeps a set of open missions. When the table is redrawn (filters change, data refreshes, or a
  click updates something) it re-opens those rows and requests their detail again. The page must
  not jump or collapse after a click.
- The detail HTML uses plain `onclick` handlers calling `Shiny.setInputValue(..., {priority: 'event'})`,
  so no Shiny input binding is needed.

Detail panel contents:
- **Steps table**: dataset rows (for batched datasets, one row per batch plus a "Whole year" row for
  annual steps) × the step columns that dataset needs. Each cell is a status chip.
- **Each chip is clickable and cycles the status**, writing one event:
  - qc: Not started → In progress → Done → Not started
  - submission: Not started → Submitted → Accepted → Not started
    (BioChem's "Submitted" is labelled "Sent to Patrick")
  - Issue → In progress, and Reload required → Submitted (resubmission)
  - N/A → no change; show a toast telling the user to use Edit to change it
- **The next status is worked out on the server from a fresh read** of the logs, not from what the
  browser shows. Tags are carried over (tag-merge rules as already implemented).
- After each click, show a toast such as "BioChem → Accepted · Undo". Undo writes the previous status back
  (only for the most recent click in that session).
- The tooltip on each chip shows who/when last changed it, and hints "click to advance".
- **Below the table**: the last 5 timeline entries, then a "Show full history" link that opens a modal.
- **Buttons**: `Edit / add note…` (modal), `Check BioChem` (see 8), `History` (modal).

The **Edit modal** holds the existing forms as tabs:
- **Update step**: for Issue, Reload required and N/A, plus a note and tags
- **Bulk update**
- **Add note**
- **Datasets & batches**
- **Mission details**
- **Clear issue tags**

Keep the existing logic: the fresh-read merges, tag diffs and monotonic timestamps.

The remaining navbar tabs are **Summary** (default), **My queue**, **Add mission** and **About**. Clicking a
queue row switches to Summary, filters to that mission and expands it.

**Status writes:** status.html/status.csv regeneration is throttled. Rebuild at most once every
30 s after a change (using `later`), plus once when the session ends. A click must never wait on it.

## 7. status.html and status.csv

- **status.html** shows the **same simplified mission summary** (Mission, QC, Submission, Issue tags,
  Notes). It has the same chips, the legend, "generated at", a text filter and "incomplete" /
  "needs attention" checkboxes. Clicking a mission in status.html expands a read-only steps table
  under it, precomputed and hidden in the file. It is self-contained and uses vanilla JS.
- **status.csv** keeps full detail: one row per mission × dataset, with one column per step.
  The step columns are named by the new labels: `Data received, Lead QC, DM QC, BioChem, CIOOS, OCADS, SDG,
  CCHDO`. No "Emily QC" and no "Lab QC" remain anywhere in the UI or exports.

## 8. BioChem check (on demand only)

The new file `app/R/biochem.R` is owned by the BioChem agent. It never queries in the background; it runs only when the button is clicked.

- **Connection.** `biochem_connect()` uses the user's default BioChem connection:
  1. If `config/biochem_connection.R` exists, source it. It must define
     `biochem_connect_custom()` returning a DBI connection. This is where Emily pastes the
     connection code she normally uses.
  2. Otherwise, use ODBC with a DSN: `DBI::dbConnect(odbc::odbc(), dsn = Sys.getenv("BIOCHEM_DSN", "BIOCHEM"))`.
     UID/PWD come from `BIOCHEM_USER` and `BIOCHEM_PASSWORD` if set. Otherwise they come from the DSN or Windows auth.
  3. **No credentials ever live on the share.** Each user keeps them in their own `.Renviron` or DSN.
  A template `config/biochem_connection.R.example` shows ODBC and ROracle variants.
- **`biochem_check(mission, descriptor, con = NULL)`** returns
  `list(ok, error, loads, qc, qc_wide, summary_text, checked_at)`. It runs Emily's two queries:
  - **Loads**: by mission NAME. `select distinct dd.PROD_CREATED_DATE, dd.CREATED_DATE, d.NAME, d.DESCRIPTOR, dd.CREATED_BY from biochem.bcdiscrete_mv d, biochem.bcdiscretedtails dd where d.NAME = <name> and d.COLLECTOR_SAMPLE_ID = dd.COLLECTOR_SAMPLE_ID`
  - **QC**: by DESCRIPTOR. `SELECT METHOD, DATA_QC_CODE, COUNT(1) AS data_point_count FROM biochem.discrete_data WHERE DESCRIPTOR = <descriptor> GROUP BY METHOD, DATA_QC_CODE ORDER BY METHOD, DATA_QC_CODE`
  - Values are validated against `^[A-Za-z0-9_-]+$` and then inlined as quoted literals. This avoids
    driver-specific bind syntax and is safe because the characters are restricted.
  - A missing descriptor skips the QC query, with a message.
  - Column names are upper-cased on return, because Oracle drivers vary.
  - `qc_wide`: METHOD rows × DATA_QC_CODE columns, plus a Total column.
  - `summary_text`: one line, e.g. "BioChem check 2026-12-08: last load 2025-03-04 (CREATED_BY x); 1,234 points; QC codes 0: 12, 1: 1,100, 6: 122"
  - Errors (driver missing, no DSN, login failed, timeout) are caught and come back as `ok = FALSE` with a short
    human message that includes the next step ("Ask Emily to set up config/biochem_connection.R or a BIOCHEM ODBC DSN").
  - The connection is always closed (`on.exit`).
- **`biochem_result_ui(res)`** returns a tagList for a modal:
  - the loads table (latest first)
  - the qc_wide table, with cells for codes 0 and 6 highlighted amber
  - the summary line
  - a **"Save as note"** button (`Shiny.setInputValue('bc_save_note', ...)`), which the app turns into a mission note using summary_text
- The app shows a progress indicator while the query runs, with the button disabled to prevent double clicks.
- `setup_lib.R` also installs `DBI` and `odbc`. They are optional: the app runs without them, and the check then
  explains what is missing.
- **Testing** happens without Oracle: use RSQLite with an attached database named `biochem` that holds
  the three tables, through `biochem_connect_custom`.
