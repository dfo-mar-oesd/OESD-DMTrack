# OESD DMTrack: maintainer guide

For Emily (or whoever looks after the tracker). Everyday use is in the [README](../README.md).

## Contents

- [Where to put R-Portable](#where-to-put-r-portable)
- [First-time setup on the shared drive](#first-time-setup-on-the-shared-drive)
- [Adding a colleague](#adding-a-colleague)
- [Changing routing](#changing-routing)
- [How the logs work](#how-the-logs-work)
- [Backups](#backups)
- [BioChem connection details](#biochem-connection-details)
- [Running the tests](#running-the-tests)
- [Code layout](#code-layout)

## Where to put R-Portable

So that colleagues need nothing installed, put R inside the folder:

- Install R-Portable (SourceForge, "R Portable") into `OESD-DMTrack\R-Portable\`, so that this
  file exists: `OESD-DMTrack\R-Portable\App\R-Portable\bin\Rscript.exe`.
- Run `setup_lib.R` **with that Rscript**, so the packages in `lib\` match its R version.
- The launcher tries, in order:
  1. `R-Portable\App\R-Portable\bin\Rscript.exe` in the folder;
  2. a plain R folder, `R\bin\Rscript.exe`, in the folder;
  3. `Rscript` on the PATH;
  4. the newest R under `C:\Program Files\R\`;
  5. the newest per-user ("install just for me") R under `%LOCALAPPDATA%\Programs\R\`.
- With options 2 to 5, that R must be the same minor version (e.g. 4.4.x) as the one `lib\` was
  built with.
- **Pilot it on a colleague's PC first** (Marc's or Patrick's). Some IT policies block running
  programs from network drives. If R-Portable is blocked, install R "just for me" on that PC.

`R-Portable\` and `lib\` are in `.gitignore`, so they never go to GitHub.

## First-time setup on the shared drive

1. **Copy the whole `OESD-DMTrack` folder to the shared drive**, e.g. `S:\...\OESD-DMTrack\`.
2. **Add R-Portable** (optional but recommended, see above).
3. **Install the packages into `lib\`.** From the tracker folder, with the R colleagues will use:
   ```
   R-Portable\App\R-Portable\bin\Rscript.exe setup_lib.R
   ```
   or, in RStudio: `setwd("S:/.../OESD-DMTrack"); source("setup_lib.R")`.
   - It installs shiny, bslib, DT, htmltools and jsonlite.
   - It also tries DBI and ROracle for the BioChem check. If ROracle won't install, it copies it
     from your own R library into `lib\`. If both fail you get a warning; the rest of the app
     still works.
   - Re-run it after upgrading R.
4. **Import the old tracking sheet once** (skip this if `log\` already holds the
   `*_import.log` files):
   ```
   R-Portable\App\R-Portable\bin\Rscript.exe import/import_legacy.R
   ```
   - It writes `log\missions_import.log`, `log\datasets_import.log` and `log\events_import.log`,
     plus `import\import_report.md`.
   - Read the report. It lists descriptor problems (tagged `Descriptor check` in the app) and the
     assumptions made.
   - The script refuses to run twice. `--force` deletes the `*_import.log` files and imports
     again. Only use `--force` before people start editing: corrections made in the app are kept,
     but they would then sit on top of a fresh import.
   - To start with no data at all, skip the import and leave `log\` empty.
5. **Fill in Windows logins in `config\people.csv`** (see below).
6. Double-click `OESD DMTrack.bat` to check that it opens.
7. Work through `docs/PILOT_CHECKLIST.md`.

## Adding a colleague

- Ask for their Windows login (`echo %USERNAME%` in Command Prompt, or the "Signed in as" text at
  the top right of the app).
- Put it in the `login` column of `config\people.csv`, on their row. Separate several logins with
  commas. Case doesn't matter.
- To add a new person, add a row: `owner` (short key used in routing), `name`, `login`.
- Restart the app (theirs and yours) after editing config.

## Changing routing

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

The current routing table is in the [README](../README.md#which-steps-each-dataset-needs).

- To stop a group going to a database, delete those rows.
- To add a new program (station), add a row to `config\programs.csv` with its group.
- Restart the app after editing config.
- Past events are never lost: a step removed from routing just stops being shown.

The AZMP Reporting products and scripts come from `config\reporting_products.csv`. Edit it by hand
when the scripts change. The app reads it at startup.

## How the logs work

- Each person writes only to **their own** files, one set **per user per computer**:
  `log\missions_<user>__<computer>.log`, `log\datasets_<user>__<computer>.log` and
  `log\events_<user>__<computer>.log` (user = Windows login, computer = PC name).
  - Using the same account on two PCs never writes to the same file.
  - Older `<kind>_<user>.log` and `.csv` files (e.g. the import's `*_import.log`) are still read.
  - The files contain CSV text, but are named `.log` so Excel doesn't open them on a double-click.
  - Because nobody writes to anyone else's file, several people can save at once on a shared
    drive.
- Files are **append-only**. Nothing is rewritten, and the latest row wins.
- **Never edit or delete someone else's log file**, and never open or save log files in Excel.
  Excel locks them and changes the quoting when it saves. For a spreadsheet, use
  `OESD_DM_Missions_Detail.csv`.
- **To correct a mistake, add a new event**: Undo, or Edit with the right status, plus a note. The
  history keeps both rows, and the newer one counts.
- **Issue tags** come in two layers: tags on a dataset (e.g. `Bottle`), and whole-mission tags,
  which show on every dataset of the mission (the import's `Descriptor check` is one).
  - The tag boxes are pre-filled with the current tags. Saving changes only what you added or
    removed, so tags someone else added in the meantime are kept.
  - To resolve one issue, remove that tag in **Edit → Update step** or **Add note** and save.
    Removing a whole-mission tag removes it from every dataset.
  - To wipe all tags, use **Edit → Clear issue tags**.
- A mission entered by mistake is hidden by saving it again as inactive (a soft delete). Its
  history stays in the logs.
- The About tab shows your log file names and any damaged lines that were skipped.

### Status files

After a change the app rebuilds, in the tracker folder:

- `OESD_DM_Status.html`: read-only summary plus AZMP Reporting sections;
- `OESD_DM_Missions_Detail.csv`: mission × dataset × step;
- `OESD_DM_AZMP_Reporting.csv`: year × product × step.

The old names (`status.html`, `status.csv`, `reporting_status.csv`) are deleted on rebuild. If a
CSV is open in Excel it can't be replaced: the app shows a warning and the file is rewritten on the
next rebuild after Excel closes it (or use About → "Rebuild status page now").

## Backups

The `log\` folder *is* the database. Back it up:

- Check that the shared drive has nightly backups or "Previous Versions" (ask whoever manages the
  share).
- Every so often, copy `log\` and `config\` somewhere else, e.g. a zip named with the date.
  Always do this before re-running the import or changing routing.
- The GitHub repository holds the code and a snapshot of `log\`. It is not the backup of the live
  data.

## BioChem connection details

- Connection: `DBI::dbConnect(ROracle::Oracle(), username, password, dbname = "PTRAN")`. Set the
  `BIOCHEM_TNS` environment variable to use another TNS name. There is no ODBC fallback.
- ROracle is looked for in `lib\` first, then in the user's personal R library.
- Credentials: `BIOCHEM_CREDS` env var, then `Desktop\biochem_creds.R`, then the
  OneDrive-redirected Desktop, then `~/biochem_creds.R` (the R home folder), otherwise the login
  dialog (session only).
- ROracle needs the Oracle client with PTRAN in `tnsnames.ora`, and the DFO network or VPN.
- Optional: `config\biochem_connection.R` (template `config\biochem_connection.R.example`) replaces
  the built-in connection for everyone. It must define `biochem_connect_custom()` and read each
  user's own credentials. You normally don't need it.
- **Credentials never go on the share:** no passwords in `config\`, in the logs or in notes.

## Running the tests

From the tracker folder:

```
Rscript tests/run_tests.R            # whole suite, about 50 s
Rscript tests/run_tests.R import     # only test files whose name matches "import"
```

- The tests never touch the real `log\` folder: each test works on a temporary copy of the tracker.
- They need testthat, and RSQLite and curl for a few files. Tests whose packages are missing are
  skipped.
- Details are in `tests/README.md`.
- The launcher, `setup_lib.R` and the shared drive are not covered by the tests. Use
  `docs/PILOT_CHECKLIST.md` for those.

## Code layout

```
app/app.R                thin entry point: libraries, globals, sources the files below
app/R/core.R             shared library (read/derive/write logs); also used by import/. API: docs/API.md
app/R/status_page.R      OESD_DM_Status.html, OESD_DM_Missions_Detail.csv, OESD_DM_AZMP_Reporting.csv
app/R/biochem.R          on-demand BioChem check (optional DBI + ROracle, PTRAN)
app/R/app_helpers.R      small app helpers (defaults, labels, choices)
app/R/app_lifecycle.R    stops R when the last browser tab closes
app/R/ui.R               page layout (Summary, AZMP Reporting, My queue, Add mission, About, Report an issue)
app/R/_disable_autoload.R  stops Shiny auto-sourcing app/R; app.R sources in a fixed order
app/server/server_*.R    server code by concern (core, summary, biochem, edit, reporting, pages);
                         evaluated inside server(), sharing one environment; cross-tab calls
                         go through reporting_hooks (server_core.R), not file order
app/www/dmtrack.css, dmtrack.js   styles and client JS (expand-in-place rows, chip clicks).
                         Browsers reload them automatically when they change (md5 cache-buster).
```

Everything in `app/` is ASCII. Write non-ASCII characters as `\uXXXX` escapes.
