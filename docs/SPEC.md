# Data Submission Tracker: design spec (shared contract)

This is the contract all components build against. Change it only with care: the
app, the import script and the config must agree on every column name below.

## Context

Emily O'Grady runs data management for DFO's Ocean Ecosystem Science Division (BIO, Halifax).
She tracks missions (ship surveys) and fixed stations (sampled through the year). The tracker records:
QC status through several reviewers, which databases each dataset must go to,
where it has been submitted, and resubmissions ("reload required").

Hard constraints:
- **There is no server and no IT support.** Everything lives in one folder on a Windows network
  shared drive (e.g. `S:\...\data-tracker\`).
- **Non-R users only ever see a GUI.** Marc doesn't use R and Patrick prefers Python.
  They double-click `Data Tracker.bat`, which starts Shiny with Rscript and opens the browser.
- **Several people may write at the same time.** The rule is that **each user appends only to their
  own files**. Nothing is ever rewritten in place, and the shared drive holds no SQLite or Excel file.
- **The design is bare bones.** Base R + shiny + bslib + DT + htmltools + jsonlite only. No
  tidyverse, no database packages, no pandoc dependency.

## Folder layout

```
data-tracker/
├── Data Tracker.bat          # Windows launcher (finds R-Portable on share, else installed R)
├── app/app.R                 # Shiny app (may source app/R/*.R helpers)
├── app/R/                    # shared helpers: core.R (read/derive/write), status_page.R
├── config/programs.csv       # program -> group
├── config/routing.csv        # which steps each group/dataset type needs
├── config/people.csv         # step owner -> display name
├── log/                      # append-only per-user logs (see below)
├── import/import_legacy.R    # one-off import of the existing tracking sheet
├── import/legacy_qc_tracking.tsv
├── status.html               # read-only status page, regenerated after every save
└── README.md
```

`app/R/core.R` is the **single shared library** used by both the app and the import script.
It is owned by the app agent. The import agent may call its functions but must not redefine them.

## Concepts

- **Mission**: a cruise, or for fixed stations one mission per station per year (e.g. BCD2025666 = HL2 2025).
  Key = `mission` (e.g. `JC291`, `BCD2025666`).
- **Dataset**: a data stream within a mission, e.g. `CTD`, `Bottle`, or split bottle streams when
  they come from different labs at different times (`Bottle - nutrients`, `Bottle - chl/HPLC`,
  `Bottle - carbonate`, ...). The dataset **type** is `CTD` if the name starts with "CTD", otherwise
  `Bottle`. Key = (mission, dataset).
- **Batch**: fixed stations are QC'd and loaded to BioChem in batches (e.g. "Jan-Apr") before the
  year is complete. Batch is a free-text label. An empty string means the whole dataset (missions
  are normally a single batch).
- **Step**: one stage from routing.csv. Each step has a **scope**:
  - `batch`: tracked separately per batch (data received, lab QC, lead QC, Emily QC, BioChem load)
  - `annual`: tracked once per dataset, after the full dataset is complete (CIOOS, OCADS, SDG, CCHDO
    for fixed stations). For non-fixed programs every step is effectively single-batch, so scope
    makes no difference.
  For `annual` steps the event's `batch` is always `""`.

## Config files (CSV, UTF-8, header row)

### config/programs.csv
`program,group,description`
- group is one of `AZMP`, `AZOMP`, `GF`, `FIXED`, `BBMP`
- Rows: AZMP→AZMP, AZOMP→AZOMP, GF→GF, HL2→FIXED, P5→FIXED, Shediac→FIXED, GSS→FIXED,
  BBMP→BBMP (BBMP no longer goes to OCADS/SDG/CCHDO).

### config/routing.csv
`group,dataset_type,order,step_id,step_label,kind,scope,condition,owner`
- kind is `qc` or `submission` and sets the status vocabulary (below)
- condition is `always` or `carbonate`. A `carbonate` step is required only if the mission has
  `has_carbonate = TRUE` **and** the dataset is a Bottle-type dataset whose name is exactly
  `Bottle` or contains "carbonate" (case-insensitive)
- owner is a key into people.csv (`lab`, `lindsay`, `marc`, `emily`, `patrick`, `ext`)

Canonical step ids, in display order:
| order | step_id | label | kind | owner |
|---|---|---|---|---|
| 10 | received | Data received | qc | lab |
| 20 | lab_qc | Lab QC | qc | lab |
| 30 | lead_qc | Lead QC (Lindsay or Marc) | qc | lindsay or marc |
| 40 | eo_qc | Emily QC | qc | emily |
| 50 | biochem | BioChem load | submission | patrick |
| 60 | cioos | CIOOS | submission | emily |
| 70 | ocads | OCADS | submission | emily |
| 80 | sdg | SDG | submission | emily |
| 90 | cchdo | CCHDO | submission | emily |

Routing rules:
- **Bottle**, AZMP: received, lab_qc, lead_qc(lindsay), eo_qc, biochem, cioos; plus ocads/sdg/cchdo (carbonate)
- **Bottle**, AZOMP: received, lab_qc, lead_qc(marc), eo_qc, biochem, cioos, ocads, sdg, cchdo
  (all with condition `carbonate`; AZOMP missions default to has_carbonate=TRUE)
- **Bottle**, FIXED: received, lab_qc, lead_qc(lindsay, nutrients review), eo_qc, biochem are `batch`
  scope. cioos is `annual`. ocads/sdg/cchdo are `annual` + `carbonate`.
- **Bottle**, BBMP: same as FIXED but without ocads/sdg/cchdo
- **Bottle**, GF: received, lab_qc, eo_qc, biochem, cioos (no lead QC, no carbonate)
- **CTD**, all groups: received, eo_qc, biochem, cioos. For FIXED/BBMP, received/eo_qc/biochem are
  `batch` scope and cioos is `annual`.

### config/people.csv
`owner,name`: lab=Lab, lindsay=Lindsay, marc=Marc, emily=Emily, patrick=Patrick (BioChem), ext=External

## Status vocabularies

- qc: `Not started`, `In progress`, `Done`, `Issue`, `N/A`
- submission: `Not started`, `Submitted`, `Accepted`, `Reload required`, `N/A`
  (for biochem, `Submitted` is shown as "Sent to Patrick")

A step counts as **complete** when its status is `Done`, `Accepted` or `N/A`.
A step with no event yet is `Not started`.
**Needs attention** = `Issue` or `Reload required`.

## Log files (append-only, one set per user)

User id = `Sys.getenv("USERNAME")` on Windows (fallback `Sys.info()[["user"]]`), lowercased, with
non `[a-z0-9._-]` characters replaced by `_`. Legacy import uses user `import`.

All three files are CSV with a header, UTF-8, every field double-quoted (`""` escapes a quote),
`\n` line endings, one record per line. They are named **`<kind>_<user>.log`** (CSV content, but
not an Excel-associated extension, so a double-click doesn't open and lock them). Older
`<kind>_<user>.csv` files are still read, so both extensions coexist. Writers (`write_log()` in core.R):
- write the header if the file is new **or empty**;
- if the file doesn't end in a newline (an interrupted write), write `\n` first;
- replace line breaks inside fields with ` / `.

Readers skip any line that does not parse into the header's number of fields with a valid `ts`
(a damaged line), keep every other line, and report the count (`read_all_logs()$problems`, shown on
the About tab).

Timestamps are ISO 8601 UTC strings `YYYY-MM-DDTHH:MM:SSZ`. When a save doesn't pass an explicit ts,
`ts = max(now, newest existing ts of that log kind for the same mission + 1 s)`, so a save always
sorts after the state the user saw, even with a slow PC clock. Ties (equal ts) are broken by file
name, then by row order within the file.

A read-only `status.csv` (UTF-8 with BOM, for Excel) is written next to `status.html` on every rebuild.
Nothing reads it back.

### log/missions_<user>.log: mission definitions (latest row per mission wins)
`ts,user,mission,descriptor,year,program,season,has_carbonate,active`
- has_carbonate and active are `TRUE`/`FALSE`. active=FALSE hides a mission (soft delete).

### log/datasets_<user>.log: dataset definitions (latest row per (mission,dataset) wins)
`ts,user,mission,dataset,batches,active`
- batches is a `;`-separated list of batch labels (e.g. `Jan-Apr;May-Aug;Sep-Dec`), or empty
  for a single unbatched dataset

### log/events_<user>.log: step status changes and notes
`ts,user,mission,dataset,batch,step_id,status,note,tags`
- One row per change. The latest row per (mission,dataset,batch,step_id) gives the current status.
  For a batch-scope step with no row for its batch, the latest row with batch `""` applies
  (e.g. status recorded before the batches were defined).
- **The note-only row**: step_id=`note`, status empty. These are general comments on a mission
  (dataset may be empty) and appear in the timeline only.
- tags is a `;`-separated list of issue tags (vocabulary below, free additions allowed). Tags have
  two layers:
  - **dataset tags** = tags on the latest note or event row for that (mission, dataset);
  - **whole-mission tags** = tags on the latest row with dataset `""` for the mission.
  A dataset's current issue tags are the union of both layers. When several rows share the latest
  ts (an import, a bulk update), their tags are combined. A row with an empty tags field clears its
  layer. The app pre-fills tag boxes and, on save, applies only the user's additions/removals to
  the tags as they are at save time, so a status update never silently drops tags.
- A resubmission is just more rows: `Reload required` → `Submitted` → `Accepted`. History is never lost.

Standard issue tags: `6 flags remaining`, `Bottle QC not loaded`, `Flags not loaded`, `HPLC missing`,
`Duplicates in BioChem`, `BioChem count mismatch`, `Waiting for carbonate`, `Awaiting flag review`,
`QC from BioChem`, `Compare with BioChem before load`, `CTD depth issue`, `Descriptor check`.

## Derived values (functions in app/R/core.R)

- `tracker_root()`: folder containing `config/`. Defaults to the parent of the `app/` dir, overridable
  with env var `TRACKER_ROOT`.
- `read_all_logs(root)` → list(missions, datasets, events) built by row-binding every per-user file
  (`^missions_.*\\.(log|csv)$` etc.), then `latest()` reduction for missions/datasets.
  All values are read as character. Tolerate a missing or empty log dir and damaged lines (see above).
- `required_steps(mission_row, dataset_name, routing, programs, mission_datasets = NULL)` → data.frame
  of steps for that dataset. A Bottle dataset gets the `carbonate` steps (if the mission has
  has_carbonate = TRUE) when its name matches `\b(carbonate|dic|tic|alkalinity|ta|ph|pco2)\b`
  (case-insensitive), or when it is exactly `Bottle` and the mission has no such carbonate split,
  so the carbonate submissions are never tracked twice.
- Next owner of a step: the routing owner, except `biochem`, where Emily sends the data (owner `emily`
  unless the status is `Submitted`) and Patrick acts on `Submitted` (owner `patrick`).
- people.csv may have an optional `login` column (comma-separated Windows logins) used to recognise the
  person running the app (My queue default).
- `status_table(state, config)` → one row per (mission, dataset, batch-or-"" , step_id) required, with
  current status, last ts, last user. Annual steps use batch "".
- `grid_table(...)` → one row per (mission, dataset) with columns per step_id holding a summary:
  for batch-scope steps across several batches, a combined status: all complete → the complete status;
  any needs-attention → that; otherwise `k/n done`. Also columns: year, program, group, descriptor,
  current_step (label of the first incomplete step in order), tags, last_update.
- `append_event(root, user, ...)`, `append_mission(...)`, `append_dataset(...)`: the write helpers.
- `validate_descriptor(mission, descriptor, year)` → warning string or "". Expect the descriptor's
  2-digit year (chars n-4..n-3) to equal the year's last 2 digits, and its last 3 digits to equal the
  mission name's last 3 digits.

## App screens (bslib page_navbar)

1. **Status**: DT grid (from grid_table) with coloured cells: grey = not started, blue = in progress
   or submitted, green = complete, red = needs attention, light/white = N/A. Filters: year range,
   program, dataset type, "incomplete only", "needs attention only", issue tag, free-text search.
   Clicking a row opens the mission panel.
2. **Mission**: choose a mission. Shows datasets × steps with status (per batch for batch-scope steps),
   tags, and a reverse-chronological timeline of every event and note. An **Update** form chooses
   dataset, batch (if any), step (required steps only) and status, plus note and tags (selectize with
   creation allowed), then Save. A **bulk update** option applies one status to several
   datasets/steps of the mission at once (e.g. mark CTD + Bottle eo_qc Done). There's also an
   "Add note" form and "Add dataset / edit batches".
3. **My queue**: pick a person (default inferred from user id if it matches people.csv, else
   none). Lists the next actionable step for each dataset whose current step's owner is that
   person, oldest first.
4. **Add mission**: fields mission, descriptor, year, program (from programs.csv), season (optional),
   has_carbonate (default TRUE for AZOMP), datasets (checkboxes CTD, Bottle, plus a text box for extra
   bottle splits), batches for fixed stations. Shows a descriptor validation warning live.
   Saving writes mission + dataset rows.
5. **About**: who you're logged in as, the log folder, the count of log files, and a "Rebuild status page" button.

After every save: re-read the logs, and regenerate `status.html` (best effort, wrapped in tryCatch).
`status.html` is a single self-contained file (inline CSS plus a tiny vanilla-JS text filter, no CDN)
with the same colour-coded grid, a "generated at" timestamp and a legend.

Use `reactivePoll` (every ~10 s, checking log file mtimes) so others' changes appear without a restart.

## Legacy import (import/import_legacy.R)

Input: tab-separated `legacy_qc_tracking.tsv` with columns
`Mission Name, Descriptor, Year, Program, Current Step, Data_Available, Quality_Control_LB,
Quality_Control_EO, QC_Data_Loaded, OCADS_Submission, CCHDO_Submission, SDG_Submission, Notes`.
It covers **bottle** data only (no CTD, no CIOOS).

- Program normalisation: `AZMP- spring` → AZMP + season spring; `AZMP- fall` → AZMP + fall;
  `GF - winter`/`GF - summer` → GF + season; `AZ(O)MP` → AZMP with tag `Descriptor check`, plus a
  note to confirm the program; others unchanged.
- has_carbonate: TRUE for AZOMP; for others TRUE if any of OCADS/CCHDO/SDG is `Complete` or
  `Not Started`, or the notes mention "waiting for carbonate"; else FALSE. BBMP routing has no
  carbonate steps anyway.
- Creates dataset `Bottle` (no batches) for every mission. Does **not** create CTD datasets for
  historical missions. It does create `CTD` datasets for 2026 missions.
- Value mapping (ignore Current Step, which is derived now):
  - Data_Available: Yes→received Done; Partial→received In progress; No→received Not started
  - Quality_Control_LB → `lead_qc` if the group routing has lead_qc, else `lab_qc`.
    Complete→Done, Not Started→Not started, In Progress→In progress, NA→N/A, blank→no event.
    **Assumption to flag:** "LB" is the lead/Lindsay review column.
  - Quality_Control_EO → eo_qc: Complete→Done, In Progress/Partial→In progress, Not Started→Not started
  - QC_Data_Loaded → biochem: Yes→Accepted, No→Not started, Reload Required→Reload required
  - OCADS/CCHDO/SDG: Complete→Accepted, Not Started→Not started, NA→N/A, blank→no event
- Notes → one note row (step_id=note) with auto tags from regex:
  `6 flag`→6 flags remaining; `bottle qc` + (`not loaded`|`missing`)→Bottle QC not loaded;
  `flags not loaded`|`flags not loaded`|`nutrient flags`|`DM QC flags`|`silicate flags`→Flags not loaded;
  `HPLC missing`→HPLC missing; `duplicat`→Duplicates in BioChem; `extra .* in BioChem`→BioChem count mismatch;
  `waiting for carbonate`→Waiting for carbonate; `flag review`→Awaiting flag review;
  `directly from BioChem`→QC from BioChem; `value compared`→Compare with BioChem before load;
  `CTD issue`→CTD depth issue; `nutrient QC missing`→Flags not loaded. Case-insensitive.
- Descriptor validation failures (expected: BCD2016669/18VA16696, HUD2002064/18HU03005,
  HUD2000050/18HU20050; missing descriptor FALL_AZMP_2026; mission "99022" with no ship prefix) get the
  `Descriptor check` tag and are listed in `import/import_report.md`.
- Event timestamps: `2026-12-08T00:00:00Z` for all imported rows, user `import`.
- Idempotent: refuse to run if `log/events_import.log` (or the older `.csv`) exists, unless `--force`,
  which deletes the three `*_import.log` / `*_import.csv` files first.
- Writes `import/import_report.md`: counts by program and status, the descriptor problems, unmapped
  values, and the assumptions.

## Launcher (`Data Tracker.bat`)

- Looks for Rscript in this order: `%~dp0R-Portable\App\R-Portable\bin\Rscript.exe`,
  `%~dp0R\bin\Rscript.exe`, then `where Rscript`, then the newest `C:\Program Files\R\R-*\bin\Rscript.exe`,
  then `%LOCALAPPDATA%\Programs\R\R-*\bin\Rscript.exe`.
- Runs: `.libPaths(c('<root>/lib', .libPaths())); shiny::runApp('<root>/app', launch.browser=TRUE, port=<random free>)`
- `lib/` on the share holds the packages, so colleagues install nothing. `setup_lib.R` installs
  shiny, bslib, DT, htmltools and jsonlite into `lib/` (run once by Emily).
- Shows a friendly message if R isn't found.
