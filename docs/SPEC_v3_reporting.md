# OESD DMTrack v3: AZMP Reporting tab

This file adds to SPEC.md and SPEC_v2.md.

## What Emily asked for

Add a secondary tab that tracks the status of the AZMP Reporting products. There are 18 products
(airTemperature, wind, sstSatellite, nao, globalAirTemperature, seaLevel, ctdTransects, station2,
prince5, summerGroundfish, winterGroundfish, areas, generalPlots, nscmCtd, nscmFull, sstInSitu,
gliderNew, scorecard). Each product goes through three stages:
1. its workflow scripts are run, each checked off as it runs;
2. its plots are checked;
3. it is pushed to azmpdata.

The 2025 products were never pushed to azmpdata, and the 2026 products will need pushing too. So
several **report years** are tracked side by side.

## Config: `config/reporting_products.csv` (already written; don't regenerate it)

Columns: `product_order, product, product_label, step_order, step_id, step_label, script, kind, run_once`
- It was built from the numbered scripts in `C:\Users\ogradye\Documents\GitHub\AZMPreporting\2020\<product>\`.
  The `99_` ad-hoc scripts and the `00_setupFile`, `00_howToRun` and helper files are excluded. `00_addTo*`
  scripts are kept, because new missions get added to them each year.
- `kind` is `script` (one numbered script) or `milestone` (`plots_checked`, `pushed_azmpdata`, at
  step_order 900 and 910 for every product).
- `run_once = TRUE` marks the areas `*_runOnce` scripts, which aren't rerun each year. Default them
  to N/A: show them greyed out, collapsed under "Run-once scripts", still clickable.
- Emily edits this CSV by hand when scripts change. It is read at startup.

## Data: reuse the existing log machinery

Do not build a second storage system. Reporting status lives in the **same per-user
`events_<user>.log` files**, through the same `append_event`, which gives the same robustness,
monotonic timestamps and fresh-read rules:
- `mission` = `AZMP-REPORT-<year>`, e.g. `AZMP-REPORT-2025`. These pseudo-missions **must be excluded**
  from the mission Summary, queues, status.html/status.csv mission sections and Add-mission duplicate
  checks. Use a helper `is_reporting_key()` (prefix `AZMP-REPORT-`).
- `dataset` = product folder name, e.g. `seaLevel`
- `batch` = ""
- `step_id` = step_id from the CSV, e.g. `03_plot` or `plots_checked`
- `status` uses the qc vocabulary (`Not started, In progress, Done, Issue, N/A`)
- notes and tags work as for missions. A product-level note is `step_id = note`.
- Report years are known from the events, plus a config-free "Add report year" action that writes a
  single note event (`step_id = note`, note "Report year created") on `AZMP-REPORT-<year>`.
  The defaults shown are 2025 and 2026, even before any events exist.

## UI: new navbar tab "AZMP Reporting" (after Summary)

- **Top:** report-year selector (radio buttons or segmented control; defaults to the latest year),
  "Add report year" and a summary line, e.g. "18 products · 5 run · 3 plots checked · 0 pushed to azmpdata".
- **Main table:** one row per product, in product_order. No horizontal scroll at 1280 px.
  Columns:
  1. **Product**: the label in bold, with the folder name in small grey text.
  2. **Scripts**: a progress chip "k/n run" (blue while partial, green when all non-run-once scripts are Done or N/A,
     red if any are Issue) plus a thin progress bar.
  3. **Plots checked**: a clickable status chip.
  4. **Pushed to azmpdata**: a clickable status chip.
  5. **Issue tags**
  6. **Latest note**
- **Expand in place:** clicking a row opens a checklist of its scripts, the same DT child-row
  mechanism as the Summary page.
  - Each script is a chip with the filename, clickable to cycle Not started → In progress → Done → Not started.
    Issue → In progress, and N/A → no-op with a hint.
  - The tooltip shows who and when.
  - Buttons: "Mark all scripts done" (confirm dialog), "Edit / add note…" (modal with a step + status
    selector including Issue/N/A, a note, tags) and "History".
  - Undo toast, as on the Summary page.
- **Cross-year hint:** for a product, show a small grey "2025: pushed ✓ / not pushed" marker so
  Emily sees the 2025 push backlog while working on 2026.
- **Filter checkboxes:** "Not pushed only" and "Incomplete only".

## Exports

- **status.html:** add a second section, "AZMP Reporting <latest year>" (and the previous year if any
  product there isn't pushed). It is a product table with Scripts k/n, Plots checked and Pushed to azmpdata.
  It is read-only and self-contained.
- **status.csv:** leave it unchanged (missions only). Also write `reporting_status.csv`: one row per
  year × product, with columns for every step label plus Plots checked and Pushed to azmpdata.

## Testing

- **testServer:**
  - cycling a script chip, the milestones and Undo
  - the run-once default of N/A
  - adding a report year
  - pseudo-missions absent from the Summary, queues and status.csv
- **Playwright at 1280×900:**
  - the tab renders with no horizontal scroll
  - expanding a product, clicking a script, the row stays open
- **Screenshot** of the reporting tab with a product expanded.
