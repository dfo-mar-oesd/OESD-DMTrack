# OESD DMTrack tests

Automated tests for the tracker (testthat 3rd edition; otherwise base R).

## Running

From the tracker folder, on Windows or Linux:

```
Rscript tests/run_tests.R            # whole suite (about 45 s)
Rscript tests/run_tests.R import     # only test files whose name matches "import"
```

The runner prints a summary and exits with status 1 if anything fails. It sets
`TRACKER_KEEP_RUNNING=1` (so a launched app doesn't stop itself), `NOT_CRAN=true`,
a UTF-8 locale where one exists, and turns off R's byte-code JIT, which only slows
these short runs down. If a `lib/` folder exists next to `app/`, its packages are used first.

You need: testthat, shiny, bslib, DT, htmltools, jsonlite and later. The BioChem tests also need DBI and
RSQLite, and the app smoke test needs curl. A test whose package is missing is skipped.

## Safety

Tests never touch the real `log/` folder. Each test gets its own temp copy of the
tracker. `local_tracker()` in `testthat/helper-setup.R` does this:

1. It copies `config/` and `app/` into a temp folder. It never copies `log/`, and it never copies a real
   `config/biochem_connection.R`.
2. It optionally adds the fixture logs, or the import script plus the fixture TSV.
3. It sets `TRACKER_ROOT`.
4. It sources `core.R`, `status_page.R` and `biochem.R` from the copy into the test's environment.
5. It removes everything when the test ends.

## Files

| file | covers |
|---|---|
| `testthat/helper-setup.R` | the harness: `local_tracker()`, `local_envvar()`, `defer()`, `skip_known_bug()`, small helpers |
| `testthat/test-log-io.R` | log writing and reading. Covers quoting, commas and line breaks (written as ` / `), UTF-8, repair of a missing final newline, half-written lines and broken quotes (skipped and counted), a missing or empty log folder, header-only and 0-byte files, BOM and CRLF, legacy `.csv` logs, per-user file names, and validation |
| `testthat/test-latest-ts.R` | latest-wins: a default ts that rises by 1 s for clock skew, an explicit ts, and deterministic tie-breaks |
| `testthat/test-routing.R` | `required_steps` for each group and dataset type, including the v4 rules, carbonate split detection, batch vs annual scope, and the `eo_qc`/`lab_qc` legacy mapping |
| `testthat/test-status.R` | `status_table`, `grid_table` and `mission_summary` on the fixtures. Covers the batch fallback, `k/n done`, colours, current step and owner, counts, and hidden datasets and missions |
| `testthat/test-cycle-tags-descriptor.R` | `next_status`, tag layers and `merge_tags`, and `validate_descriptor` (the 5 legacy problems) |
| `testthat/test-reporting.R` | AZMP Reporting: config, pseudo-missions, run-once N/A, k/n, years, and the CSV |
| `testthat/test-status-page.R` | `OESD_DM_Status.html` (self-contained, rows and reporting section), `OESD_DM_Missions_Detail.csv` labels, `OESD_DM_AZMP_Reporting.csv`, removal of the old `status.*` / `reporting_status.csv` files, and atomic writes |
| `testthat/test-import.R` | runs `import/import_legacy.R` with Rscript on the fixture TSV. Covers mappings, the report, v4 rules and idempotency (`--force`) |
| `testthat/test-biochem.R` | the BioChem check against a fake SQLite BioChem (ported from the old `docs/test_biochem.R`); credentials lookup and the ROracle-only (PTRAN) connection |
| `testthat/test-app-server.R` | `shiny::testServer` on `app/`. Covers chip cycling and Undo, edit forms, add mission, queue (including "Current year only"), filters, AZMP Reporting and the rebuild |
| `testthat/test-app-smoke.R` | starts the app with Rscript on a free port, checks that `GET /` returns 200, then kills it |
| `fixtures/log/*` | hand-written logs: 6 active missions plus 1 hidden mission (AZMP, AZOMP, HL2 with batches, BBMP, GF), a hidden dataset, reporting events and a legacy `events_old.csv` |
| `fixtures/legacy_sample.tsv` | 17 real rows of `import/legacy_qc_tracking.tsv`. They cover every value mapping in the sheet and all 5 descriptor problems |

## Known bugs

A test for a verified bug that is not fixed yet starts with
`skip_known_bug("...")`. It is reported as skipped, so the suite stays green. To see these tests fail, run:

```
DMTRACK_RUN_KNOWN_BUGS=1 Rscript tests/run_tests.R
```

When a bug is fixed, delete its `skip_known_bug()` line.

## Writing tests

- Start each test with `root <- local_tracker()` (add `fixtures = TRUE` for the fixture logs). Then call the
  core functions directly, for example `append_event(root, ...)` or `read_all_logs(root)`.
- Inside `shiny::testServer(file.path(root, "app"), { ... })`, `environment(warn)` is the session's
  server environment. `capture_notes()` and `fast_rebuild()` in `test-app-server.R` use it.
- Use only the functions and ids listed in `docs/API.md`. Anything else may change.
