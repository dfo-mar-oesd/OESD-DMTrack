# OESD DMTrack

*Data Management Tracker · Ocean Ecosystem Science Division*

A small Shiny app that tracks the division's datasets (missions and fixed stations): QC
status across reviewers, which databases each dataset must go to (BioChem, CIOOS, OCADS,
SDG, CCHDO), what has been submitted, and resubmissions ("Reload required").

It runs from one folder on the shared drive. There is no server, no database and nothing
for colleagues to install. Everything is plain text files. The design contract is
`docs/SPEC.md`, overridden in order by `docs/SPEC_v2.md`, `docs/SPEC_v3_reporting.md` and
`docs/SPEC_v4.md` (a later file wins where they differ). The code API is in `docs/API.md`.
For the first rollout, work through `docs/PILOT_CHECKLIST.md`.

```
OESD DMTrack.bat     <- double-click this
app/                 the Shiny app
config/              programs, routing (which steps each dataset needs), people,
                     optional biochem_connection.R
log/                 everyone's changes, one set of files per person (append-only)
lib/                 R packages used by the app (created by setup_lib.R)
R-Portable/          optional: R itself, so colleagues need nothing installed
import/              one-off import of the old tracking sheet + import_report.md
status.html          read-only summary page, rebuilt after changes
status.csv           full detail (mission x dataset x step), safe to open in Excel
reporting_status.csv AZMP Reporting status (year x product x step), safe to open in Excel
tests/               automated tests (see "Running the tests")
```

The folder is shipped as `OESD-DMTrack\`, but nothing depends on its name or location.

## Where to put R-Portable

So that colleagues need nothing installed, put R inside the folder:

- Install R-Portable (SourceForge, "R Portable") into `OESD-DMTrack\R-Portable\`, so that
  this file exists: `OESD-DMTrack\R-Portable\App\R-Portable\bin\Rscript.exe`.
- Run `setup_lib.R` **with that Rscript** (see setup step 3), so the packages in `lib\`
  match its R version.
- Fallbacks, in the order the launcher tries them: a plain R folder at `OESD-DMTrack\R\bin\Rscript.exe`,
  then R on the PATH, then a normal install under `C:\Program Files\R\`, then a per-user
  ("install just for me", no admin rights) install under `%LOCALAPPDATA%\Programs\R\`. With a
  fallback, that R must be the same minor version (e.g. 4.4.x) as the one `lib\` was built with.
- **Pilot it on a colleague's PC first** (Marc's or Patrick's). Some IT policies block running
  executables from network drives. If R-Portable is blocked, use a local "just for me" R install
  on that PC instead.

## First-time setup (Emily, once)

1. **Copy the whole `OESD-DMTrack` folder to the shared drive**, e.g. `S:\...\OESD-DMTrack\`.
2. **Add R-Portable** (optional but recommended, see above).
3. **Install the packages into `lib\`.** From the `OESD-DMTrack` folder, using the R that
   colleagues will use:
   ```
   R-Portable\App\R-Portable\bin\Rscript.exe setup_lib.R
   ```
   or, in RStudio, `setwd("S:/.../OESD-DMTrack"); source("setup_lib.R")`.
   This installs shiny, bslib, DT, htmltools and jsonlite. It also tries to install DBI, odbc and
   ROracle for the BioChem check. Those are optional: if they fail you get a warning, and the rest
   of the app still works (see "BioChem check" for ROracle). Re-run it after upgrading R.
4. **Import the old tracking sheet once**, from the `OESD-DMTrack` folder:
   ```
   R-Portable\App\R-Portable\bin\Rscript.exe import/import_legacy.R
   ```
   It writes `log\missions_import.log`, `log\datasets_import.log` and `log\events_import.log`,
   plus `import\import_report.md`. Read the report. It lists descriptor problems (tagged
   `Descriptor check` in the app), and the assumptions made. The script refuses to run twice. `--force` deletes the `*_import.log` files and imports
   again. Only use `--force` before people start editing: corrections made in the app are kept,
   but they would then sit on top of a fresh import.
5. **Fill in Windows logins in `config\people.csv`.** Put each person's Windows login in the
   `login` column (several logins separated by commas). **My queue** only recognises a person
   once their login is there, and the column starts empty.
6. Double-click `OESD DMTrack.bat` to check that it opens.

## Daily use (everyone)

- **Double-click `OESD DMTrack.bat`.** A black window opens, and your browser opens the tracker a
  few seconds later. Keep the black window open while you work. Closing it stops the app.
- **R stops itself about 60 s after the last browser tab closes**, and also if the laptop sleeps or
  the network drops for longer than that. If the page is greyed out, or the address no longer
  loads, just double-click `OESD DMTrack.bat` again. Reopening the old address won't work.
- **Summary** (the default tab) has one row per mission, with chips for QC, submissions, issue tags
  and the latest note. Colours: grey = not started, blue = in progress or submitted,
  green = complete, red = needs attention.
  - Filter with the sidebar (search, year or "Current year only", program, tag, incomplete,
    needs attention).
  - **Click a mission** to expand its detail under the row.
  - **Click a status chip** to move it to the next status: Not started → In progress → Done
    (submissions: Not started → Sent/Submitted → Accepted). Issue → In progress and
    Reload required → Submitted. A complete (green) or N/A chip doesn't change on click; use
    **Edit / add note…** to reopen it. A toast offers **Undo** for your last click (only if
    nobody has changed that step since).
  - Use **Edit / add note…** for Issue, Reload required, N/A, bulk updates, notes, tags,
    datasets/batches and mission details.
- **My queue**: what is waiting on you. It picks you automatically once your Windows login is in
  the `login` column of `config\people.csv`. Until then, choose your name from the list.
- **AZMP Reporting**: tracks the AZMP Reporting products for each report year.
  - Pick the **report year** at the top. 2025 and 2026 are shown by default, and
    **Add report year** adds another.
  - There is one row per product: Scripts (k/n run), **Plots checked** and
    **Pushed to azmpdata**.
  - Click a product to expand its scripts, then click a script or milestone chip to advance it:
    Not started → In progress → Done.
  - Run-once scripts (the `*_runOnce` scripts in areas) start as N/A and are greyed out under
    "Run-once scripts". Change them in **Edit / add note…**.
  - **Mark all scripts done…** marks every regular script of a product as Done after asking you
    to confirm.
  - While you work on a later year, a small grey **2025: pushed ✓ / not pushed** marker shows the
    2025 push backlog.
  - Filters: **Not pushed only** and **Incomplete only**.
  - The products and their scripts come from `config\reporting_products.csv`. Emily edits it by
    hand when the scripts change, and the app reads it at startup.
  - `reporting_status.csv` (year × product × step) and a section of `status.html` are rebuilt
    with the other status files.
- **Add mission**: new cruises, or a new year of a fixed station. From 2026, every mission gets
  `CTD` and `Bottle`. Extra bottle splits are optional.
- People without the app can open `status.html` in a browser for a read-only view.
  `status.csv` has the full detail for Excel.

Several people can use the tracker at the same time. Changes from others appear within about
10 seconds.

## BioChem check

The **Check BioChem** button in a mission's detail asks BioChem (on demand only) for the load
history and the QC-code counts for that mission. It then offers to save the summary as a note.

**Default connection: ROracle to PTRAN**, the same connection as the BioChem Lab QC app.

- Each user keeps their own credentials in **`Desktop\biochem_creds.R`** on their own PC:
  ```r
  biochem.user <- "your_username"
  biochem.password <- "your_password"
  ```
  To keep the file somewhere else, set the `BIOCHEM_CREDS` environment variable (e.g. in your
  personal `.Renviron`) to its full path.
- If there is no creds file, the app asks for them in a dialog. They are kept for that session only
  and never written to disk.
- ROracle needs the **Oracle client** installed on the PC. If `setup_lib.R` can't install ROracle
  (common: it needs a prebuilt binary), copy the `ROracle` folder from Emily's own R library into
  `lib\`. It must be built for the same R minor version.
- **Fallback: ODBC.** Set up an ODBC DSN named `BIOCHEM` (or set `BIOCHEM_DSN`), with
  `BIOCHEM_USER`/`BIOCHEM_PASSWORD` in your personal `.Renviron` if the DSN doesn't store them.
  This needs the DBI and odbc packages (installed by `setup_lib.R`).
- To use different connection code, put it in `config\biochem_connection.R` (template:
  `config\biochem_connection.R.example`). It must define `biochem_connect_custom()` and read
  credentials from each user's own files or environment.

**Credentials never go on the share:** no passwords in `config\`, in the logs or in notes.

## Changing routing (which steps a dataset needs)

Edit `config\routing.csv` in a text editor or Excel, and keep it as CSV. Each row is one step for a
`group` (AZMP, AZOMP, GF, FIXED, BBMP) and a `dataset_type` (CTD or Bottle):

| column | meaning |
|---|---|
| order | display order (10 Data received ... 90 CCHDO) |
| step_id | `received`, `lead_qc`, `dm_qc`, `biochem`, `cioos`, `ocads`, `sdg`, `cchdo` |
| step_label | name shown in the app: Data received, Lead QC, DM QC, BioChem, CIOOS, OCADS, SDG, CCHDO |
| kind | `qc` (Not started / In progress / Done / Issue / N/A) or `submission` (Not started / Submitted / Accepted / Reload required / N/A) |
| scope | `batch` = tracked per batch (fixed stations), `annual` = once per dataset |
| condition | `always`, or `carbonate` = only when the mission has carbonate and the dataset is `Bottle` or a carbonate split |
| owner | key into `config\people.csv` (who the step waits on in "My queue") |

Current routing (`*` = only when the mission has carbonate; CIOOS/OCADS/SDG/CCHDO are annual):

| group | Bottle | CTD |
|---|---|---|
| AZMP | Data received, Lead QC (Lindsay), DM QC, BioChem, OCADS\*, SDG\*, CCHDO\* | Data received, DM QC, BioChem, CIOOS |
| AZOMP | Data received, Lead QC (Marc), DM QC, BioChem, OCADS\*, SDG\*, CCHDO\* | same as AZMP |
| FIXED (HL2, P5, Shediac, GSS) | Data received, Lead QC (Lindsay), DM QC, BioChem, OCADS\*, SDG\* (never CCHDO) | same as AZMP |
| BBMP | Data received, Lead QC (Lindsay), DM QC, BioChem | same as AZMP |
| GF | Data received, DM QC, BioChem | same as AZMP |

- **CIOOS is a CTD-only step.** Bottle data does not go to CIOOS.
- **Fixed stations** go to OCADS and SDG only when the mission has carbonate, and never to CCHDO.
- **"Has carbonate"** is ticked by default for AZOMP and for HL2. Untick it (or tick it for other
  programs) when you add the mission.

To stop a group going to a database, delete those rows. To add a new program (station), add a row
to `config\programs.csv` with its group. Restart the app after editing config. Past events are
never lost: a step removed from routing just stops being shown.

## How the logs work

- Each person writes only to **their own** files, one set **per user per computer**:
  `log\missions_<user>__<computer>.log`, `log\datasets_<user>__<computer>.log` and
  `log\events_<user>__<computer>.log` (user = Windows login, computer = PC name). Using the same
  account on two PCs therefore never writes to the same file. Older `<kind>_<user>.log` and `.csv`
  files (e.g. the import's `*_import.log`) are still read. The files contain CSV text, but are
  named `.log` so Excel doesn't open them on a double-click. Because nobody writes to anyone
  else's file, several people can save at once on a shared drive.
- Files are **append-only**. Nothing is rewritten, and the latest row wins.
- **Never edit or delete someone else's log file**, and never open or save log files in Excel.
  Excel locks them and changes the quoting when it saves. For a spreadsheet, use `status.csv`.
- **To correct a mistake, add a new event**: use Undo, or Edit with the right
  status, plus a note such as "corrected: was entered on the wrong mission". The history keeps
  both rows, and the newer one counts.
- **Issue tags** come in two layers: tags on a dataset (e.g. `Bottle`), and whole-mission tags,
  which show on every dataset of the mission (the import's `Descriptor check` is one). The tag
  boxes are pre-filled with the current tags. Saving changes only what you added or removed, so
  tags someone else added in the meantime are kept.
  - To resolve one issue, remove that tag in **Edit → Update step** or **Add note** and save.
    Removing a whole-mission tag removes it from every dataset.
  - To wipe all tags, use **Edit → Clear issue tags**.
- A mission entered by mistake is hidden by saving it again as inactive (a soft delete). Its
  history stays in the logs.

## Backups

The `log\` folder *is* the database. Back it up:

- Check that the shared drive has nightly backups or "Previous Versions" (ask whoever manages the
  share).
- Every so often, copy `log\` and `config\` somewhere else, e.g. a zip named with the date.
  Always do this before re-running the import or changing routing.

## Troubleshooting

| problem | fix |
|---|---|
| "R could not be found" | Put R-Portable in the folder (see "Where to put R-Portable"), or install R "just for me" (no admin rights). |
| R-Portable is blocked or does nothing on a colleague's PC | The network drive may block executables. Install R locally "just for me" on that PC. |
| "The shiny package was not found" | Run `setup_lib.R` with the same R the launcher found (its path is printed in the black window). |
| Package errors after an R upgrade, or with a different R | Re-run `setup_lib.R`. The packages in `lib\` must match the R minor version. |
| Browser doesn't open | Copy the `http://127.0.0.1:<port>` address printed in the black window into your browser. |
| The window flashes and closes | Run `OESD DMTrack.bat` from a Command Prompt to read the error. |
| Check BioChem says it can't connect | Check `Desktop\biochem_creds.R` and that the Oracle client is installed, or set up the BIOCHEM ODBC DSN (see "BioChem check"). If ROracle/DBI/odbc are missing, re-run `setup_lib.R` or copy ROracle into `lib\`. |
| My change doesn't show for others | They see it within ~10 s. Otherwise press F5, and check that you didn't get an error on save. |
| A mission shows "Unknown program" | Add the program to `config\programs.csv`. |
| `status.html` is out of date | It rebuilds within ~30 s of a change. Otherwise use About → "Rebuild status page". |
| Import says it already ran | This is intended. Use `--force` only if you really want to redo it (see setup step 4). |
| Page greyed out / "disconnected" | R stopped (the tab was closed, the laptop slept or the network dropped). Double-click `OESD DMTrack.bat` again. |
| My queue doesn't pick me | Add your Windows login to the `login` column of `config\people.csv`. |
| Slow on the shared drive / VPN | Normal on first start, while packages load from the share. Later screens are quick. |

## Running the tests

From the tracker folder:

```
Rscript tests/run_tests.R            # whole suite, about 50 s
Rscript tests/run_tests.R import     # only test files whose name matches "import"
```

The tests never touch the real `log\` folder: each test works on a temporary copy of the tracker.
They need testthat, and RSQLite and curl for a few files; tests whose packages are missing are
skipped. Details are in `tests/README.md`. The launcher, `setup_lib.R` and the shared drive are
not covered by the tests, so use `docs/PILOT_CHECKLIST.md` for those.

## Code layout (for maintainers)

```
app/app.R                thin entry point: libraries, globals, sources the files below
app/R/core.R             shared library (read/derive/write logs); also used by import/. API: docs/API.md
app/R/status_page.R      status.html, status.csv, reporting_status.csv
app/R/biochem.R          on-demand BioChem check (optional DBI/odbc/ROracle)
app/R/app_helpers.R      small app helpers (defaults, labels, choices)
app/R/app_lifecycle.R    stops R when the last browser tab closes
app/R/ui.R               page layout (Summary, AZMP Reporting, My queue, Add mission, About)
app/R/_disable_autoload.R  stops Shiny auto-sourcing app/R; app.R sources in a fixed order
app/server/server_*.R    server code by concern (core, summary, biochem, edit, reporting, pages);
                         evaluated inside server(), sharing one environment; cross-tab calls
                         go through reporting_hooks (server_core.R), not file order
app/www/dmtrack.css, dmtrack.js   styles and client JS (expand-in-place rows, chip clicks).
                         Browsers reload them automatically when they change (md5 cache-buster).
```

Everything in `app/` is ASCII. Write non-ASCII characters as `\uXXXX` escapes.
