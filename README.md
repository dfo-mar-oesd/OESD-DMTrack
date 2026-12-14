# OESD DMTrack

*Data Management Tracker · Ocean Ecosystem Science Division*

## What this is

A small web app that tracks the division's datasets (missions and fixed stations). It shows QC
status, which databases each dataset must go to (BioChem, CIOOS, OCADS, SDG, CCHDO), what has been
submitted, and what needs a reload. It runs from one folder on the shared drive. There is no
server and no database to install: everything is plain text files.

## Contents

1. [Getting started (colleagues, from the shared drive)](#getting-started-colleagues-from-the-shared-drive)
2. [Signing in](#signing-in)
3. [Getting started from GitHub (first time)](#getting-started-from-github-first-time)
4. [Daily use](#daily-use)
5. [BioChem check](#biochem-check)
6. [Troubleshooting](#troubleshooting)
7. [What is in the folder](#what-is-in-the-folder)
8. [For maintainers](#for-maintainers)

## Getting started (colleagues, from the shared drive)

You do not need to install anything.

1. Open the tracker folder on the shared drive (ask Emily for the path, e.g.
   `S:\...\OESD-DMTrack\`).
2. Double-click **`OESD DMTrack.bat`**.
3. A black window opens. It shows which R it found and the folder it runs from.
4. A few seconds later your web browser opens the tracker on the **Summary** tab.
5. **Keep the black window open** while you work. Closing it stops the app.

When you close the browser tab, the black window closes by itself after about a minute. To use the
tracker again, double-click `OESD DMTrack.bat` again.

The first start can be slow on the shared drive or VPN. Later screens are quick.

## Signing in

**There is no password for the tracker itself.** The app knows who you are from your Windows
login. It shows it at the top right: **Signed in as `<login>`**. Every change you make is saved
under that name.

### Get your own "My queue"

**My queue** lists the datasets waiting on you. For it to pick you automatically:

1. Find your Windows login. Either read it at the top right of the app, or open **Command Prompt**
   and type:
   ```
   echo %USERNAME%
   ```
2. Send it to Emily. She adds it to the `login` column of `config\people.csv`.

Until then, open **My queue** and choose your name from the list.

### BioChem sign-in (only for the Check BioChem button)

The **Check BioChem** button needs your own BioChem (PTRAN) username and password. You have two
options:

- **Type them in.** The first time you click Check BioChem, a login dialog asks for them. They are
  kept for that session only and never saved.
- **Save them on your own PC.** Create a file called `biochem_creds.R` on your Desktop:
  ```r
  biochem.user <- "your_username"
  biochem.password <- "your_password"
  ```

This needs the DFO network (or VPN) and the Oracle client on your PC. See [BioChem
check](#biochem-check). Never put your password in the tracker folder.

## Getting started from GitHub (first time)

The repository is https://github.com/dfo-mar-oesd/OESD-DMTrack.

1. **Get the code.** Clone it (`git clone https://github.com/dfo-mar-oesd/OESD-DMTrack.git`), or
   use **Code → Download ZIP** and unzip it.
2. **Get R.** The repository does **not** include `R-Portable\` or `lib\` (both are in
   `.gitignore`). Either:
   - install R from https://cran.r-project.org/ ("install just for me" needs no admin rights), or
   - put R-Portable in the folder (see [docs/MAINTAINER.md](docs/MAINTAINER.md#where-to-put-r-portable)).
3. **Build `lib\`.** From the tracker folder, run `setup_lib.R` with that R:
   ```
   Rscript setup_lib.R
   ```
   (if `Rscript` is not on your PATH, give its full path, e.g.
   `"C:\Users\<you>\AppData\Local\Programs\R\R-4.4.1\bin\Rscript.exe" setup_lib.R`),
   or, in RStudio: `setwd("C:/.../OESD-DMTrack"); source("setup_lib.R")`.
   It installs shiny, bslib, DT, htmltools and jsonlite into `lib\`, and tries DBI and ROracle for
   the BioChem check.
4. **Decide what to do with `log\`.** The `log\` folder *is* the database. The clone already
   contains a snapshot of it (the legacy import plus some edits).
   - **To try the app or work on the code:** use the snapshot as it is. Your edits go into your
     own `log\*_<you>__<pc>.log` files. Don't commit them.
   - **To start a fresh tracker:** empty `log\`. Then either start with no missions, or import the
     old tracking sheet once with `Rscript import/import_legacy.R` (see
     [docs/MAINTAINER.md](docs/MAINTAINER.md#first-time-setup-on-the-shared-drive)).
   - The live data for the division is the `log\` folder **on the shared drive**, not GitHub.
5. **Start it.** Double-click `OESD DMTrack.bat`.

If you will change the code, run the tests first: `Rscript tests/run_tests.R` (see
[tests/README.md](tests/README.md)).

## Daily use

Several people can use the tracker at the same time. Changes from others appear within about
10 seconds.

### Summary (the default tab)

- One row per mission, with chips for QC, submissions, issue tags and the latest note.
- Colours: grey = not started, blue = in progress or submitted, green = complete,
  red = needs attention.
- **Filter** with the sidebar: search, year or "Current year only", program, issue tag,
  incomplete only, needs attention only.
- **Click a mission** to open its steps under the row.
- **Click a status chip** to move it to the next status:
  - QC: Not started → In progress → Done. Issue → In progress.
  - Submissions: Not started → Sent/Submitted → Accepted. Reload required → Submitted.
  - A green or N/A chip doesn't change on click. Use **Edit / add note…** to reopen it.
  - A message offers **Undo** for your last click (only if nobody changed that step since).
- Use **Edit / add note…** for Issue, Reload required, N/A, bulk updates, notes, tags,
  datasets/batches and mission details.

### My queue

- Shows the datasets whose next step is yours, waiting longest first. Click a row to open the
  mission.
- It picks you automatically once your login is in `config\people.csv` (see
  [Signing in](#signing-in)). Until then, choose your name.
- Tick **Current year only** to see only this year's missions.

### AZMP Reporting

- Pick the **report year** at the top. 2025 and 2026 are shown by default. **Add report year**
  adds another.
- One row per product: Scripts (k/n run), **Plots checked** and **Pushed to azmpdata**.
- Click a product to see its scripts. Click a script or milestone chip to advance it:
  Not started → In progress → Done.
- Run-once scripts (`*_runOnce`) start as N/A and are greyed out. Change them in
  **Edit / add note…**.
- **Mark all scripts done…** marks every regular script of a product as Done, after you confirm.
- While you work on a later year, a small grey **2025: pushed ✓ / not pushed** marker shows the
  2025 push backlog.
- Filters: **Not pushed only** and **Incomplete only**.

### Add mission

For new cruises, or a new year of a fixed station. Every mission gets `CTD` and `Bottle`. Extra
bottle splits (e.g. nutrients, carbonate) are optional.

### Report an issue

The **Report an issue** link in the top bar (also on the About tab) opens the BioChem team's
SharePoint issue form. The same link is on `OESD_DM_Status.html`:
https://086gc.sharepoint.com/sites/BioChem/_layouts/15/listforms.aspx?cid=MDFhZDljMjItMjQwNy00YjUyLWIyZWUtZTNkMDIxNDUyY2Jk&nav=ZTIwZjc2NGYtMmM1MC00YTFiLTkwMzgtYzY4NTgzNTllOTQz

### Files for people without the app

The app rebuilds these files in the tracker folder within about 30 s of a change:

| file | what it is |
|---|---|
| `OESD_DM_Status.html` | Read-only status page. Open it in a browser. |
| `OESD_DM_Missions_Detail.csv` | Full detail (mission × dataset × step), for Excel. |
| `OESD_DM_AZMP_Reporting.csv` | AZMP Reporting status (year × product × step), for Excel. |

They are copies: editing them changes nothing. Older `status.html`, `status.csv` and
`reporting_status.csv` files are deleted automatically on the next rebuild. To rebuild now, use
**About → Rebuild status page now**.

### Which steps each dataset needs

`*` = only when the mission has carbonate. CIOOS, OCADS, SDG and CCHDO are done once a year.

| group | Bottle | CTD |
|---|---|---|
| AZMP | Data received, Lead QC (Lindsay), DM QC, BioChem, OCADS\*, SDG\*, CCHDO\* | Data received, DM QC, BioChem, CIOOS |
| AZOMP | Data received, Lead QC (Marc), DM QC, BioChem, OCADS\*, SDG\*, CCHDO\* | same as AZMP |
| FIXED (HL2, P5, Shediac, GSS) | Data received, Lead QC (Lindsay), DM QC, BioChem, OCADS\*, SDG\* (never CCHDO) | same as AZMP |
| BBMP | Data received, Lead QC (Lindsay), DM QC, BioChem | same as AZMP |
| GF | Data received, Lead QC (Lindsay), DM QC, BioChem | same as AZMP |

- **CIOOS is CTD only.** Bottle data does not go to CIOOS.
- **"Has carbonate"** is ticked by default for AZOMP and HL2. Untick it (or tick it for other
  programs) when you add the mission.

### Golden rules

- **Never edit, move or delete files in `log\`**, and never open them in Excel. Use
  `OESD_DM_Missions_Detail.csv` for a spreadsheet.
- **To fix a mistake, add a new change** (Undo, or Edit with the right status and a note such as
  "corrected: entered on the wrong mission"). The newest change wins.
- **No passwords in the tracker folder**, in notes or in tags.

## BioChem check

The **Check BioChem** button in a mission's detail asks BioChem (only when you click it) for the
load history and the QC-code counts of that mission. It then offers to save the summary as a note.

**How it connects:** ROracle to **PTRAN** only, the same as the BioChem Lab QC app. There is no
other connection method.

**What your PC needs:**

- The DFO network, or VPN.
- The **Oracle client**, with PTRAN in its `tnsnames.ora`.
- The **ROracle** R package. `setup_lib.R` tries to install it into `lib\`. If that fails, it
  copies ROracle from your own R library into `lib\`. If ROracle is not in `lib\`, the app also
  looks in your personal R library.

**Your credentials**, checked in this order:

1. The file named by the `BIOCHEM_CREDS` environment variable, if you set one (e.g. in your
   personal `.Renviron`).
2. `biochem_creds.R` on your Desktop. A Desktop redirected to OneDrive is checked too.
   ```r
   biochem.user <- "your_username"
   biochem.password <- "your_password"
   ```
3. `biochem_creds.R` in your R home folder (`~`, usually `Documents`).
4. Otherwise, the login dialog. What you type is kept for that session only and never written to
   disk.

**Credentials never go on the share:** no passwords in `config\`, in the logs or in notes.

## Troubleshooting

| problem | fix |
|---|---|
| "R could not be found" | Ask Emily. Or install R from CRAN with "install just for me" (no admin rights). |
| The window flashes and closes | Open Command Prompt, go to the tracker folder and run `"OESD DMTrack.bat"` to read the error. Send Emily a screenshot. |
| "The shiny package was not found" | `lib\` is missing or built for another R. Run `setup_lib.R` with the R shown in the black window. |
| Browser doesn't open | Copy the `http://127.0.0.1:<port>` address from the black window into your browser. |
| Page greyed out / "disconnected" | R stopped (tab closed, laptop slept, network dropped). Double-click `OESD DMTrack.bat` again. Reopening the old address won't work. |
| My queue doesn't pick me | Send Emily your Windows login for `config\people.csv` (see [Signing in](#signing-in)). Meanwhile, choose your name. |
| My change doesn't show for others | They see it within ~10 s. Otherwise press F5, and check you didn't get an error when saving. |
| `OESD_DM_Status.html` is out of date | It rebuilds within ~30 s of a change. Otherwise use About → "Rebuild status page now". |
| Check BioChem: ORA-12545 or "could not reach" | You are not on the DFO network. Connect to VPN and try again. Also check PTRAN is in your Oracle client's `tnsnames.ora`. |
| Check BioChem: login rejected or password expired | Fix `biochem_creds.R`, or retype your credentials in the dialog. Change an expired password in SQL Developer first. |
| Check BioChem: ROracle or DBI not installed | Install the Oracle client, then re-run `setup_lib.R` (or ask Emily to copy ROracle into `lib\`). |
| A mission shows "Unknown program" | Ask Emily to add the program to `config\programs.csv`. |
| Slow on the shared drive / VPN | Normal on first start, while packages load from the share. |

## What is in the folder

```
OESD DMTrack.bat              <- double-click this
app/                          the Shiny app
config/                       programs, routing (which steps each dataset needs), people
log/                          everyone's changes, one set of files per person (the database)
lib/                          R packages for the app (built by setup_lib.R; not in GitHub)
R-Portable/                   optional: R itself, so colleagues need nothing installed (not in GitHub)
import/                       one-off import of the old tracking sheet + import_report.md
OESD_DM_Status.html           read-only status page (open in a browser)
OESD_DM_Missions_Detail.csv   mission x dataset x step, for Excel
OESD_DM_AZMP_Reporting.csv    AZMP Reporting, year x product x step, for Excel
docs/                         specs, API, pilot checklist, maintainer guide
tests/                        automated tests
```

The folder is shipped as `OESD-DMTrack\`, but nothing depends on its name or location.

## For maintainers

Setup on the shared drive, R-Portable, editing routing, how the logs work, backups, tests and the
code layout are in **[docs/MAINTAINER.md](docs/MAINTAINER.md)**.

Other documents:

- `docs/SPEC.md` is the design contract, overridden in order by `docs/SPEC_v2.md`,
  `docs/SPEC_v3_reporting.md` and `docs/SPEC_v4.md` (a later file wins where they differ).
- `docs/API.md` is the frozen code API.
- `docs/PILOT_CHECKLIST.md` is the checklist for the first rollout.
- `tests/README.md` explains the tests.
