# Status derivation on the hand-written fixtures (tests/fixtures/log).

fixture_tables <- function(env = parent.frame()) {
  root <- local_tracker(fixtures = TRUE, env = env)
  s <- get("load_all")(root, env = env)
  st <- get("status_table", envir = env)(s$state, s$config)
  g <- get("grid_table", envir = env)(s$state, s$config, st)
  sm <- get("mission_summary", envir = env)(s$state, s$config, st, g)
  list(root = root, state = s$state, config = s$config, st = st, grid = g, summary = sm)
}

grow <- function(g, m, d) g[g$mission == m & g$dataset == d, , drop = FALSE]

test_that("combine_status rules", {
  root <- local_tracker()
  expect_identical(combine_status(character(0)), "")
  expect_identical(combine_status("In progress"), "In progress")
  expect_identical(combine_status(c("Done", "Done", "Done")), "Done")
  expect_identical(combine_status(c("Done", "N/A", "Done")), "Done")       # Done wins over N/A
  expect_identical(combine_status(c("N/A", "Accepted")), "Accepted")
  expect_identical(combine_status(c("N/A", "N/A")), "N/A")
  expect_identical(combine_status(c("Done", "Issue", "Not started")), "Issue")
  expect_identical(combine_status(c("Submitted", "Reload required")), "Reload required")
  expect_identical(combine_status(c("Not started", "Not started")), "Not started")
  expect_identical(combine_status(c("Done", "In progress", "Not started")), "1/3 done")
  expect_identical(combine_status(c("In progress", "Not started")), "0/2 done")
  expect_identical(combine_status(c("Done", "N/A", "Submitted")), "2/3 done")
})

test_that("status_category / combined_category / status_label", {
  root <- local_tracker()
  expect_identical(status_category(c("Not started", "In progress", "Submitted", "2/3 done", "Done", "Accepted",
                                     "N/A", "Issue", "Reload required", "", NA)),
                   c("notstarted", "progress", "progress", "progress", "complete", "complete", "na",
                     "attention", "attention", "none", "none"))
  expect_identical(combined_category(character(0)), "none")
  expect_identical(combined_category(c("Accepted", "Issue")), "attention")
  expect_identical(combined_category(c("Accepted", "N/A")), "complete")
  expect_identical(combined_category(c("N/A", "N/A")), "na")
  expect_identical(combined_category(c("Not started", "Submitted")), "progress")
  expect_identical(combined_category(c("Not started", "Not started")), "notstarted")
  expect_identical(status_label(c("Submitted", "Submitted", "Accepted"), c("biochem", "cioos", "biochem")),
                   c("Sent to Patrick", "Submitted", "Accepted"))
  expect_identical(status_cell_html("", "x"), "")
  expect_match(status_cell_html("Submitted", "biochem"), 'class="st st-progress">Sent to Patrick<', fixed = TRUE)
})

test_that("REVIEW B4: batch steps fall back to the batch '' row; k/n done", {
  f <- fixture_tables()
  st <- f$st
  expect_identical(st_get(st, "BCD2026666", "Bottle", "received", "Jan-Apr"), "Done")
  expect_identical(st_get(st, "BCD2026666", "Bottle", "received", "May-Aug"), "In progress")   # fallback
  expect_identical(st_get(st, "BCD2026666", "Bottle", "received", "Sep-Dec"), "In progress")
  expect_identical(st$note[st$mission == "BCD2026666" & st$dataset == "Bottle" & st$step_id == "received" &
                             st$batch == "May-Aug"], "before batches")
  g <- grow(f$grid, "BCD2026666", "Bottle")
  expect_identical(g$received, "1/3 done")
  expect_identical(g$dm_qc, "2/3 done")
  expect_identical(g$lead_qc, "Not started")
  expect_identical(g$ocads, "Submitted")            # annual
  expect_identical(g$sdg, "Not started")
  expect_identical(g$cchdo, "")                     # not required for FIXED (v4)
  expect_identical(g$cioos, "")                     # Bottle never on CIOOS (v4)
  expect_identical(g$current_step, "Data received")
  expect_identical(g$current_step_id, "received")
  expect_identical(g$current_owner, "lab")
  expect_identical(g$current_batches, "May-Aug; Sep-Dec")
  expect_false(g$complete)
  expect_false(g$needs_attention)
})

test_that("mixed Accepted/N/A across batches counts as complete; BBMP has no carbonate steps", {
  f <- fixture_tables()
  g <- grow(f$grid, "BCD2026667", "Bottle")
  expect_identical(g$biochem, "Accepted")
  expect_identical(c(g$ocads, g$sdg, g$cchdo, g$cioos), c("", "", "", ""))
})

test_that("a fully complete dataset and mission", {
  f <- fixture_tables()
  g <- grow(f$grid, "DY2025150", "Bottle")
  expect_true(g$complete)
  expect_identical(g$current_step, "Complete")
  expect_identical(g$current_step_id, "")
  sm <- f$summary[f$summary$mission == "DY2025150", ]
  expect_true(sm$complete)
  expect_false(sm$needs_attention)
  expect_match(sm$qc_html, "Bottle ✓", fixed = TRUE)
  expect_match(sm$qc_html, "st-complete", fixed = TRUE)
})

test_that("needs attention, current step and carbonate split routing on an AZMP mission", {
  f <- fixture_tables()
  b <- grow(f$grid, "HUD2026001", "Bottle")
  expect_identical(b$lead_qc, "Issue")
  expect_true(b$needs_attention)
  expect_identical(b$current_step, "Lead QC")
  expect_identical(b$current_owner, "lindsay")
  expect_identical(b$ocads, "")                          # the DIC/TA split carries carbonate
  expect_identical(grow(f$grid, "HUD2026001", "Bottle - nutrients")$ocads, "")
  dic <- grow(f$grid, "HUD2026001", "Bottle - DIC/TA")
  expect_identical(c(dic$ocads, dic$sdg, dic$cchdo), c("Reload required", "Not started", "Not started"))
  expect_true(dic$needs_attention)
  ctd <- grow(f$grid, "HUD2026001", "CTD")
  expect_identical(ctd$dm_qc, "In progress")
  expect_identical(ctd$cioos, "Not started")
  expect_identical(ctd$current_step, "DM QC")
  expect_identical(ctd$current_owner, "emily")
})

test_that("biochem owner follows status (REVIEW R4)", {
  root <- local_tracker()
  add_mission(root, "JC1", "AZMP", datasets = "Bottle")
  append_event(root, "e", "JC1", "Bottle", "", c("received", "lead_qc", "dm_qc"), "Done",
               ts = "2026-01-02T00:00:00Z")
  s <- load_all(root)
  g <- grid_table(s$state, s$config)
  expect_identical(g$current_step_id, "biochem")
  expect_identical(g$current_owner, "emily")
  append_event(root, "e", "JC1", "Bottle", "", "biochem", "Submitted", ts = "2026-01-03T00:00:00Z")
  s <- load_all(root)
  expect_identical(grid_table(s$state, s$config)$current_owner, "patrick")
})

test_that("soft-deleted datasets and missions are hidden everywhere", {
  f <- fixture_tables()
  expect_false("Bottle - chl/HPLC" %in% f$state$datasets$dataset)
  expect_false("Bottle - chl/HPLC" %in% f$grid$dataset)
  expect_false("OLD2024001" %in% f$st$mission)
  expect_false("OLD2024001" %in% f$grid$mission)
  expect_false("OLD2024001" %in% f$summary$mission)
  expect_false(any(f$state$datasets$mission == "OLD2024001"))
  expect_identical(f$summary$n_datasets[f$summary$mission == "HUD2026001"], 4L)
})

test_that("grid has the documented columns, sorted by year desc, mission, CTD first", {
  f <- fixture_tables()
  g <- f$grid
  expect_true(all(c("mission", "dataset", "dataset_type", "year", "program", "group", "season", "descriptor",
                    "batches", names(STEP_LABELS), "current_step", "current_step_id", "current_owner",
                    "current_batches", "complete", "needs_attention", "tags", "last_note",
                    "last_update") %in% names(g)))
  expect_equal(nrow(g), 12)
  expect_false(is.unsorted(-g$year))
  expect_identical(g$dataset[g$mission == "HUD2026001"],
                   c("CTD", "Bottle", "Bottle - DIC/TA", "Bottle - nutrients"))
  expect_identical(g$group[g$mission == "BCD2026666"][1], "FIXED")
  expect_identical(g$last_update[g$mission == "HUD2026001" & g$dataset == "CTD"], "2026-01-04T00:00:00Z")
})

test_that("legacy .csv events (eo_qc) count, lab_qc doesn't; GF Bottle has lead QC", {
  f <- fixture_tables()
  b <- grow(f$grid, "CAR2026010", "Bottle")
  expect_identical(b$dm_qc, "Done")
  expect_identical(b$lead_qc, "Not started")
  expect_identical(grow(f$grid, "CAR2026010", "CTD")$lead_qc, "")
  expect_identical(b$current_step, "Data received")
})

test_that("mission summary: one row per mission, counts, chips", {
  f <- fixture_tables()
  sm <- f$summary
  expect_identical(sm$mission,
                   c("BCD2026666", "BCD2026667", "CAR2026010", "HUD2026001", "LAT2026146", "DY2025150"))
  expect_true(all(c("mission", "program", "group", "year", "descriptor", "season", "n_datasets", "qc_html",
                    "sub_html", "tags", "tags_html", "last_note", "last_note_ts", "note_html", "complete",
                    "needs_attention", "search_text") %in% names(sm)))
  expect_equal(sum(sm$complete), 1)
  expect_equal(sum(sm$needs_attention), 1)
  expect_identical(sm$mission[sm$needs_attention], "HUD2026001")
  hud <- sm[sm$mission == "HUD2026001", ]
  # Submission chips: one per destination needed by any dataset; OCADS red (Reload required)
  expect_match(hud$sub_html, 'st-attention chip" title="Bottle - DIC/TA: Reload required">OCADS<', fixed = TRUE)
  for (lab in c("BioChem", "CIOOS", "OCADS", "SDG", "CCHDO")) expect_match(hud$sub_html, paste0(">", lab, "<"))
  # QC chips: one per dataset; Bottle sits at Lead QC (red)
  expect_match(hud$qc_html, "st-attention chip\" title=\"Lead QC: Issue\">Bottle · Lead QC<", fixed = TRUE)
  # Batched dataset shows k/n of its current stage
  hl2 <- sm[sm$mission == "BCD2026666", ]
  expect_match(hl2$qc_html, "Bottle · Data received 1/3", fixed = TRUE)
  lat <- sm[sm$mission == "LAT2026146", ]
  expect_match(lat$sub_html, 'st-notstarted chip" title="CTD: Not started; Bottle: Not started">BioChem<', fixed = TRUE)
  expect_match(lat$sub_html, 'st-complete chip" title="CTD: Accepted">CIOOS<', fixed = TRUE)
})

test_that("mission summary: notes, tags and search text", {
  f <- fixture_tables()
  sm <- f$summary
  hud <- sm[sm$mission == "HUD2026001", ]
  expect_identical(hud$last_note, "Check the descriptor with the chief scientist")
  expect_identical(hud$last_note_ts, "2026-01-04T00:00:00Z")
  expect_setequal(split_list(hud$tags), c("Flags not loaded", "Descriptor check"))
  expect_match(hud$tags_html, '<span class="tagpill">Descriptor check</span>', fixed = TRUE)
  expect_match(hud$search_text, "hud2026001")
  expect_match(hud$search_text, "descriptor check")
  lat <- sm[sm$mission == "LAT2026146", ]
  expect_match(lat$note_html, "café", fixed = TRUE)
  expect_match(lat$note_html, "Nutrients QC&#39;d|Nutrients QC'd")
})

test_that("long notes are truncated to ~80 chars with the full text in the tooltip; HTML is escaped", {
  root <- local_tracker()
  add_mission(root, "JC1", "AZMP", datasets = "Bottle")
  long <- paste0("<b>bold</b> ", strrep("x", 120))
  append_event(root, "e", "JC1", "", "", "note", "", note = long, ts = "2026-01-02T00:00:00Z")
  s <- load_all(root)
  sm <- mission_summary(s$state, s$config)
  expect_match(sm$note_html, "...</span>", fixed = TRUE)
  expect_match(sm$note_html, paste0('title="&lt;b&gt;bold&lt;/b&gt; ', strrep("x", 120), '"'), fixed = TRUE)
  expect_false(grepl("<b>bold", sm$note_html, fixed = TRUE))
})

test_that("no reporting pseudo-missions in mission tables", {
  f <- fixture_tables()
  expect_gt(nrow(f$state$report_events), 0)
  for (x in list(f$state$missions$mission, f$state$events$mission, f$st$mission, f$grid$mission,
                 f$summary$mission)) {
    expect_false(any(is_reporting_key(x)))
  }
})

test_that("derive_tables equals a full computation and updates incrementally", {
  f <- fixture_tables()
  d <- derive_tables(f$state, f$config)
  expect_identical(d$summary$mission, f$summary$mission)
  expect_equal(nrow(d$grid), nrow(f$grid))
  expect_equal(nrow(d$st), nrow(f$st))
  # change one mission
  append_event(f$root, "e", "DY2025150", "Bottle", "", "biochem", "Reload required")
  s2 <- read_all_logs(f$root)
  d2 <- derive_tables(s2, f$config, d)
  expect_true(d2$summary$needs_attention[d2$summary$mission == "DY2025150"])
  full <- mission_summary(s2, f$config)
  expect_identical(d2$summary$needs_attention, full$needs_attention)
  expect_identical(d2$summary$mission, full$mission)
  # nothing changed -> same object
  expect_identical(derive_tables(s2, f$config, d2), d2)
})

test_that("derive_tables drops a mission that was hidden", {
  f <- fixture_tables()
  d <- derive_tables(f$state, f$config)
  append_mission(f$root, "e", "CAR2026010", "18QL26010", 2026, "GF", active = FALSE)
  d2 <- derive_tables(read_all_logs(f$root), f$config, d)
  expect_false("CAR2026010" %in% d2$summary$mission)
})

test_that("mission_steps_html: interactive chips carry data-* attributes; batches + Whole year rows", {
  f <- fixture_tables()
  h <- mission_steps_html("BCD2026666", f$st, f$state$datasets, f$grid, f$config, interactive = TRUE)
  expect_match(h, 'class="st st-[a-z]+ chip cyc"')
  expect_match(h, 'data-m="BCD2026666" data-d="Bottle" data-b="May-Aug" data-s="dm_qc"', fixed = TRUE)
  expect_match(h, 'data-b="" data-s="ocads"', fixed = TRUE)
  expect_match(h, "Whole year", fixed = TRUE)
  expect_match(h, "Jan-Apr", fixed = TRUE)
  ro <- mission_steps_html("BCD2026666", f$st, f$state$datasets, f$grid, f$config, interactive = FALSE)
  expect_false(grepl("cyc|data-m=", ro))
  bb <- mission_steps_html("BCD2026667", f$st, f$state$datasets, f$grid, f$config)
  expect_match(bb, "Sent to Patrick|Accepted")
  expect_match(mission_steps_html("NOPE", f$st, f$state$datasets, f$grid, f$config), "no datasets")
})

test_that("timeline_html: newest first, old batches flagged, n limit", {
  root <- local_tracker(fixtures = TRUE)
  append_dataset(root, "e", "BCD2026666", "Bottle", batches = "Q1;Q2")
  s <- load_all(root)
  h <- timeline_html("BCD2026666", s$state$events, s$state$datasets, s$config)
  expect_match(h, "Jan-Apr (old batch)", fixed = TRUE)
  expect_match(h, "(whole mission)|Bottle")
  h2 <- timeline_html("BCD2026666", s$state$events, s$state$datasets, s$config, n = 2)
  expect_equal(lengths(regmatches(h2, gregexpr("<tr><td>", h2))), 2)
  expect_match(timeline_html("NOPE", s$state$events, s$state$datasets, s$config), "No updates")
})
