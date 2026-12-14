# OESD DMTrack: public API (frozen 2026-12-11)

This file freezes the interface that tests, the import script and the app rely on.
- Function names, signatures, return shapes and Shiny input/output ids listed here **will not change**.
- New functions, arguments with defaults, list elements and ids may be **added**.
- Anything not listed here is internal and may change.

All code is base R plus shiny, bslib, DT, htmltools, jsonlite and later. `biochem.R` optionally uses DBI with ROracle (PTRAN).

---------------------------------------------------------------------------------------------------

## 1. `app/R/core.R`

### Constants
| name | value / meaning |
|---|---|
| `QC_STATUSES` | `"Not started","In progress","Done","Issue","N/A"` |
| `SUBMISSION_STATUSES` | `"Not started","Submitted","Accepted","Reload required","N/A"` |
| `ALL_STATUSES` | union of the two |
| `COMPLETE_STATUSES` | `"Done","Accepted","N/A"` |
| `ATTENTION_STATUSES` | `"Issue","Reload required"` |
| `ISSUE_TAGS` | the standard issue-tag vocabulary (character) |
| `LOG_COLUMNS` | `list(missions=, datasets=, events=)` column names of the three log kinds |
| `KEY_SEP` | `"\x1f"`, the separator used by `make_key()` |
| `LEGACY_STEP_MAP` | `c(eo_qc = "dm_qc")`, applied when config and logs are read |
| `DROPPED_STEPS` | `c(lab_qc = "Lab QC (old step)")`: shown in history, never counted |
| `STEP_LABELS` | canonical labels: received, lead_qc, dm_qc, biochem, cioos, ocads, sdg, cchdo |
| `REPORT_PREFIX` | `"AZMP-REPORT-"` |
| `REPORT_DEFAULT_YEARS` | `c(2025L, 2026L)` |
| `TS_PATTERN` | regex for `YYYY-MM-DDTHH:MM:SSZ` |
| `STATUS_LEGEND` | named character: category -> legend text |

### Paths, users, small helpers
- `tracker_root()` -> character path. Order of precedence:
  1. the `TRACKER_ROOT` env var;
  2. else the folder 3 levels up from `core.R` if it has `config/`;
  3. else `getwd()` (or its parent when that is `app/`).
- `clean_user_id(x)` -> lowercase, with characters outside `[a-z0-9._-]` replaced by `_`. Empty input gives `"unknown"`. Vectorised.
- `current_user()` -> `clean_user_id(USERNAME or Sys.info user)`.
- `now_utc()` -> `"YYYY-MM-DDTHH:MM:SSZ"`.
- `format_ts(ts)` -> local `"YYYY-MM-DD HH:MM"`, or `""` if the input is unparseable.
- `split_list(x)` -> unique trimmed non-empty pieces of a `;`-list. Takes a scalar.
- `join_list(x)` -> `";"`-joined unique non-empty values. A list input gives one string per element.
- `as_flag(x)` -> logical. Accepts TRUE/T/YES/Y/1 in any case.
- `empty_df(cols)`, `make_key(...)`, `dataset_type(dataset)` -> `"CTD"` if the name starts with CTD, else `"Bottle"`.
- `html_escape(x)`, `csv_quote(x)`.

### Config
- `read_config(root)` -> `list(programs, routing, people)`, all columns character except `routing$order`, which is numeric.
  - `routing`: legacy step ids are mapped, dropped steps are removed, and the canonical labels are applied.
  - `people`: always has a `login` column (empty if the CSV has none).
  - A missing file or missing columns stops with a readable message.
- `read_reporting_config(root)` -> data.frame of `config/reporting_products.csv`, or `NULL` if the file is absent.
  - Columns: `product_order` (num), `product`, `product_label`, `step_order` (num), `step_id`, `step_label`, `script`, `kind`, `run_once` (logical).
  - Sorted by product_order, then step_order.

### Log file names (added 2026-12-11)
- `log_host()` -> the cleaned PC name: `TRACKER_HOST` if that env var is set (`"none"` or `""` = no host part), else
  `COMPUTERNAME`, else `Sys.info()["nodename"]`. Any domain part is dropped.
- `log_file_name(kind, user)` -> `"<kind>_<user>__<host>.log"`. It is `"<kind>_<user>.log"` when the host is `""`, and for the
  system user `import`. Readers accept every `<kind>_*.log` / `.csv` name (old single-user names included). The user
  always comes from the `user` column, never from the file name.

### Reading logs
- `log_files(root, kind = c("missions","datasets","events"))` -> sorted full paths of
  `log/<kind>_*.log` and `log/<kind>_*.csv`.
- `read_log_file(file, cols)` -> `list(df, bad)`. It is damage-tolerant: unparseable lines are skipped and counted in `bad`.
- `read_log_kind(root, kind)` -> data.frame with `attr(, "problems")` = `data.frame(file, bad_lines)`.
- `latest(df, keys)` -> the last row per key, by `ts`, then file name, then row order.
- `read_all_logs(root)` -> list with these elements:

| element | content |
|---|---|
| `missions` | latest row per mission, active only, reporting keys excluded. `year` integer, `has_carbonate`/`active` logical. Sorted by year desc, mission |
| `missions_all` | as above, including inactive rows |
| `datasets` | latest row per (mission, dataset), active only, belonging to an active mission |
| `events` | all mission event rows, ordered by ts; `step_id` legacy-mapped; reporting keys excluded |
| `report_events` | all rows whose mission starts with `AZMP-REPORT-`, ordered by ts |
| `problems` | `data.frame(file, bad_lines)` |

### Writing logs (vectorised: give equal-length vectors, length-1 values are recycled; one write per call)
- `append_mission(root, user, mission, descriptor, year, program, season = "", has_carbonate = FALSE, active = TRUE, ts = NULL)`
- `append_dataset(root, user, mission, dataset, batches = "", active = TRUE, ts = NULL)`
  - `batches` may be a `;`-string or a list of character vectors.
- `append_event(root, user, mission, dataset, batch = "", step_id, status, note = "", tags = "", ts = NULL)`
  - Notes use `step_id = "note"` and `status = ""`.
  - An invalid status stops before anything is written.
  - `tags` may be a `;`-string or a list.
- Common behaviour of all three:
  - They write to `log/<log_file_name(kind, user)>`, i.e. `<kind>_<clean user>__<host>.log`, where `host` is
    this PC's name (see `log_host()`). The `user` column holds only the login. UTF-8, every field quoted, `\n` line endings.
  - The header is written if the file is new or empty, and a missing final newline is repaired before appending.
  - Line breaks inside fields become `" / "`.
  - `ts = NULL` means `max(now, newest existing ts of that kind for the same mission(s) + 1 s)`. An explicit `ts` is used as given.
  - Each returns the written data.frame invisibly.

### Validation
- `validate_descriptor(mission, descriptor, year)` -> character, vectorised. `""` means OK.
  - Otherwise it returns messages such as "Descriptor is missing.", "Mission name has no ship prefix.",
    "Descriptor year 'yy' does not match year YYYY." or "Descriptor ends in 'xxx' but mission ends in 'yyy'."

### Routing and derived tables
- `program_group(program, programs)` -> the group, or NA.
- `is_carbonate_split(dataset)` -> TRUE for a Bottle-type name matching `\b(carbonate|dic|tic|alkalinity|ta|ph|pco2)\b`, ignoring case.
- `carbonate_applies(has_carbonate, dataset, mission_datasets = NULL)` -> TRUE if has_carbonate is set and either:
  - the dataset is a carbonate split; or
  - it is exactly `"Bottle"` and no other dataset of the mission is a carbonate split.
- `required_steps(mission_row, dataset_name, routing, programs, mission_datasets = NULL)` -> routing rows, in order.
- `step_owner(step_id, status, routing_owner)` -> the next actor. For `biochem` it is `"patrick"` if the status is `Submitted`, else `"emily"`. Otherwise it is the routing owner.
- `status_table(state, config)` -> one row per required (mission, dataset, batch, step).
  - Columns: `mission, dataset, dataset_type, batch, step_id, step_label, kind, scope, owner, order, status, ts, user, note, tags`.
  - A step with no event is `"Not started"`.
  - A batch-scope step with no row for its batch falls back to the row with batch `""`.
- `combine_status(s)` combines one step across batches:
  - all complete -> that status (Done wins over N/A);
  - any attention -> that status;
  - all Not started -> `"Not started"`;
  - otherwise `"k/n done"`.
- `grid_table(state, config, st = status_table(...))` -> one row per (mission, dataset).
  - Columns: `mission, dataset, dataset_type, year, program, group, season, descriptor, batches`, then one column per step_id (`""` = not required), then `current_step, current_step_id, current_owner` (`;`-joined), `current_batches, complete, needs_attention, tags, last_note, last_update`.
- `step_columns(routing)` -> named character: step_id -> short label, in order.
- `mission_summary(state, config, st, grid)` -> one row per mission.
  - Columns: `mission, program, group, year, descriptor, season, n_datasets, qc_html, sub_html, tags, tags_html, last_note, last_note_ts, note_html, complete, needs_attention, search_text`.
  - Sorted by year desc, then mission.
- `subset_state(state, missions)` -> the same list, restricted to those missions.
- `derive_tables(state, config, prev = NULL)` -> `list(st, grid, summary, sig)`. It recomputes only missions whose signature changed since `prev`.

### Tags
- `tag_layers(events, mission, dataset)` -> `list(mission = list of chr, dataset = list of chr)`, vectorised.
  - The mission layer is the tags of the latest whole-mission row(s) (dataset `""`).
  - The dataset layer is the tags of the latest row(s) for that dataset.
  - Rows sharing the latest ts are combined.
  - An empty-tags row clears its layer.
  - The displayed tags are the union of both layers.
- `merge_tags(now, snapshot, selected)` -> `unique(c(setdiff(now, setdiff(snapshot, selected)), setdiff(selected, snapshot)))`.
  This applies only the user's additions and removals to the current tags.

### Click-to-cycle
- `next_status(kind, status)`, vectorised, `kind` = `"qc"` or `"submission"`. `NA` means no change.
  - qc: Not started -> In progress -> Done. Issue -> In progress. Done -> NA. N/A -> NA.
  - submission: Not started -> Submitted -> Accepted. Reload required -> Submitted. Accepted -> NA. N/A -> NA.

### Display helpers (return HTML strings)
- `status_category(status)` -> `notstarted | progress | complete | attention | na | none`.
- `status_label(status, step_id = "")` -> `"Sent to Patrick"` for biochem Submitted; otherwise the status unchanged.
- `status_cell_html`, `chip(text, category, title, extra_class, attrs)`, `tag_pills_html`, `tag_pills_html_v`,
  `mission_steps_html(mission, st, datasets, grid, config, interactive = TRUE)`,
  `timeline_html(mission, events, datasets, config, n = Inf)`, `step_label_of(step_id, config)`.
- `status_css()`, `summary_css()`, `reporting_css()`.
- Clickable chips carry `class="... cyc"` and the attributes `data-m`, `data-d`, `data-b` and `data-s`.

### AZMP Reporting
- `is_reporting_key(x)` -> `startsWith(x, "AZMP-REPORT-")`. `reporting_key(year)` -> `"AZMP-REPORT-<year>"`.
- `reporting_years(report_events)` -> sorted integer: 2025 and 2026 plus every year seen.
- `reporting_status(report_events, products, year)` -> `products` with added columns `status, ts, user`.
  A step with no event is `"N/A"` for run-once scripts and `"Not started"` otherwise.
- `reporting_summary(report_events, products, year)` -> one row per product.
  - Columns: `product, product_label, n_scripts, k_done, scripts_category, plots, pushed, tags, last_note, last_note_ts, pushed_done, complete`.
  - `n_scripts` and `k_done` exclude run-once scripts; `k_done` counts Done or N/A.
- `reporting_detail_html(report_events, products, year, product)`, `reporting_chip(...)`, `scripts_progress_html(k, n, category)`.
- `reporting_csv_text(report_events, products, years)` -> CSV text with one row per year x product.
  - Columns: `Year, Product, Product label`, then every script step_label, then `Plots checked, Pushed to azmpdata`.

## 2. `app/R/status_page.R`
- `APP_NAME` = `"OESD DMTrack"`, `APP_SUBTITLE`.
- File-name constants (added 2026-12-14): `STATUS_HTML_FILE` = `"OESD_DM_Status.html"`, `STATUS_CSV_FILE` =
  `"OESD_DM_Missions_Detail.csv"`, `REPORTING_CSV_FILE` = `"OESD_DM_AZMP_Reporting.csv"`, `LEGACY_STATUS_FILES` =
  `c("status.html", "status.csv", "reporting_status.csv")`.
- `ISSUE_REPORT_URL`: the BioChem SharePoint issue form, linked from the navbar (`id = "report_issue"`), the About tab
  and the status page.
- `write_status_page(root, grid, config = read_config(root), summary = NULL, st = NULL, state = NULL, file = file.path(root, STATUS_HTML_FILE))`
  -> invisible `list(html = path, csv_ok = logical, csv_error = character)`. It writes:
  - `OESD_DM_Status.html`: the mission summary plus AZMP Reporting sections;
  - `OESD_DM_Missions_Detail.csv`: missions x datasets x steps, with the new step labels and a UTF-8 BOM;
  - `OESD_DM_AZMP_Reporting.csv`, if the reporting config exists.
  Each file is written to a temp file and then renamed. The old `LEGACY_STATUS_FILES` are deleted if present
  (`remove_legacy_status_files(dir, keep)`; renamed 2026-12-14).
- `status_csv_text(grid, steps, config)`, `replace_file(file, text, bom = FALSE)`, `reporting_section_html(report_events, products, year)`.

## 3. `app/R/biochem.R`
- `biochem_has_saved_creds(root = NULL)` -> logical.
- `biochem_connect(user = NULL, password = NULL, root = NULL)` -> a DBI connection, or an error. Order:
  1. `config/biochem_connection.R`, if it exists (`biochem_connect_custom()`);
  2. ROracle to PTRAN (TNS name; `BIOCHEM_TNS` overrides it) with `user`/`password` if given, else the first creds file found:
     `BIOCHEM_CREDS`, then `<USERPROFILE>/Desktop/biochem_creds.R`, then `<OneDrive>/Desktop/biochem_creds.R`, then `~/biochem_creds.R`;
  3. otherwise an error with `needs_login`, so the app shows the login dialog.
  There is no ODBC fallback. ROracle is loaded from `lib/` or, failing that, the user's personal R library.
- `biochem_check(mission, descriptor, con = NULL, user = NULL, password = NULL)` never throws. It returns
  `list(ok, error, detail, needs_login, mission, descriptor, loads, qc, qc_wide, messages, summary_text, checked_at)`.
- `biochem_login_ui(prefill_user = "", message = NULL)`: inputs `bc_user` and `bc_pass`, button `bc_login_go`.
- `biochem_result_ui(res, mission = res$mission, prefill_user = "")`. Its "Save as note" button sets
  `input$bc_save_note = list(mission, text, nonce)`.

## 4. Shiny app: ids for `testServer("app", ...)`

Run with `TRACKER_ROOT` pointing at a temp copy and `USERNAME` set.

### Reactives and objects visible in the server environment
`state()`, `derived()`, `st()`, `grid()`, `summ()`, `summ_filtered()`, `queue_rows()`, `last_click()`,
`cur_mission()`, `m_row()`, `m_ds()`, `rep_years()`, `r_year()`, `rsum()`, `rsum_filtered()`, `refresh` (reactiveVal),
`bc_last()`, plus the functions `do_rebuild()`, `push_detail(m)` and `open_edit(m)`, and the flag `rebuild_pending`.

### Event inputs (send `session$setInputs(x = list(...))`; include a changing `nonce`)

| input | payload | effect |
|---|---|---|
| `cycle` | `list(m, d, b, s, nonce)`: mission (or `AZMP-REPORT-<year>`), dataset/product, batch (`""` if none), step_id | Reads the step's status fresh from disk and writes `next_status()`, carrying the tags. NA means no write, only a toast. |
| `undo` | any changing value | Reverts this session's last click, but only if the step still has that click's status and its latest change is still by this user. |
| `expand` | `list(key = mission, nonce)` | Pushes the detail HTML (custom message `dm_detail`). |
| `r_expand` | `list(key = product, nonce)` | Pushes the reporting detail. |
| `act` | `list(act, m, d, nonce)` | act is one of `edit`, `history` or `biochem` (missions), or `rall`, `redit` or `rhistory` (reporting; `m` = report key, `d` = product). |
| `open_missions` / `open_products` | character vector | Keys of the rows currently expanded (sent by JS). |
| `bc_save_note` | `list(mission, text, nonce)` | Writes a whole-mission note and keeps the whole-mission tags. |
| `bc_login_go` (+ `bc_user`, `bc_pass`) | button | Runs the BioChem check with the typed credentials. |

### Summary filters
`f_search` (text), `f_curyear` (logical), `f_year` (length-2 numeric), `f_program` (character vector),
`f_tag` (`""` = any), `f_incomplete`, `f_attention`, `f_reset` (button).
Outputs: `summary` (DT), `summary_line`.

### Edit modal (open it with `act = list(act = "edit", m = <mission>)`)
- **Update step:** `u_dataset`, `u_step`, `u_batch` (a batch label or `"__all__"`), `u_status`, `u_note`, `u_tags`, `u_save`.
- **Bulk update:** `b_datasets`, `b_steps`, `b_batch`, `b_status`, `b_note`, `b_tags`, `b_save`.
- **Add note:** `n_dataset` (`""` = whole mission), `n_note`, `n_tags`, `n_save`.
- **Datasets & batches:** `d_dataset` (`"__new__"` for a new dataset), `d_new_name`, `d_batches`, `d_remove`, `d_save`.
- **Mission details:** `e_descriptor`, `e_year`, `e_program`, `e_season`, `e_carb`, `e_hide`, `e_save`.
- **Clear issue tags:** `c_dataset` (`""` = whole mission), `c_note`, `c_confirm`, `c_save`.

### Add mission
`a_mission`, `a_descriptor`, `a_year`, `a_program`, `a_season`, `a_carb`, `a_extra` (comma-separated extra bottle splits),
`a_batches` (FIXED/BBMP only), `a_save`.
- It always creates `CTD`, `Bottle` and the extra splits.
- `a_carb` defaults to TRUE when the program is HL2 or the group is AZOMP.
- Names starting with `AZMP-REPORT-` are rejected.

### My queue / About
`q_person` (an owner key), `q_curyear` (logical, "Current year only"), `queue_rows_selected`. `rebuild` (button). Outputs: `queue`, `q_summary`, `about`.

### AZMP Reporting
`r_year` (character year), `r_notpushed`, `r_incomplete`, `r_add_year` (button), then `r_new_year` + `r_add_go`, and `r_all_go`
(after `act = rall`).
Edit modal (after `act = redit`): `r_step` (`"note"` or a step_id), `r_status`, `r_note`, `r_tags`, `r_save`.
Outputs: `rtable` (DT), `r_summary_line`.
