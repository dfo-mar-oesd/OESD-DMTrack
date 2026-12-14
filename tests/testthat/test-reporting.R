# AZMP Reporting (SPEC_v3): config, pseudo-missions, status, summary, export.

test_that("reporting config loads: 18 products, two milestones each, run-once only in areas", {
  root <- local_tracker()
  p <- read_reporting_config(root)
  expect_s3_class(p, "data.frame")
  expect_identical(names(p), c("product_order", "product", "product_label", "step_order", "step_id",
                               "step_label", "script", "kind", "run_once"))
  expect_type(p$product_order, "double")
  expect_type(p$run_once, "logical")
  prods <- unique(p$product)
  expect_length(prods, 18)
  expect_identical(prods[1:3], c("airTemperature", "wind", "sstSatellite"))
  expect_identical(prods[18], "scorecard")
  for (pr in prods) {
    r <- p[p$product == pr, ]
    expect_identical(tail(r$step_id, 2), c("plots_checked", "pushed_azmpdata"), label = pr)
    expect_identical(tail(r$step_order, 2), c(900, 910), label = pr)
    expect_true(all(r$kind[r$step_id %in% c("plots_checked", "pushed_azmpdata")] == "milestone"))
    expect_false(is.unsorted(r$step_order))
    expect_false(any(duplicated(r$step_id)), label = pr)
  }
  expect_setequal(unique(p$product[p$run_once]), "areas")
  expect_equal(sum(p$run_once), 6)
  expect_true(all(grepl("_runOnce$", p$step_id[p$run_once])))
  expect_false(any(grepl("^99_|00_setupFile|00_howToRun", p$step_id)))
  expect_true(all(p$kind %in% c("script", "milestone")))
})

test_that("reporting config absent -> NULL; missing columns -> error", {
  root <- local_tracker()
  f <- file.path(root, "config", "reporting_products.csv")
  writeLines("product,step_id\nx,y", f)
  expect_error(read_reporting_config(root), "missing column")
  unlink(f)
  expect_null(read_reporting_config(root))
})

test_that("pseudo-mission keys", {
  root <- local_tracker()
  expect_identical(reporting_key(2026), "AZMP-REPORT-2026")
  expect_identical(is_reporting_key(c("AZMP-REPORT-2025", "AZMP-2025", "azmp-report-2025", "HUD2025")),
                   c(TRUE, FALSE, FALSE, FALSE))
  expect_identical(REPORT_DEFAULT_YEARS, c(2025L, 2026L))
})

test_that("report years: defaults 2025/2026 even with no events, plus every year seen", {
  root <- local_tracker()
  expect_identical(reporting_years(empty_df(LOG_COLUMNS$events)), c(2025L, 2026L))
  append_event(root, "emily", reporting_key(2027), "", "", "note", "", note = "Report year created")
  s <- read_all_logs(root)
  expect_identical(reporting_years(s$report_events), c(2025L, 2026L, 2027L))
  root2 <- local_tracker(fixtures = TRUE)
  expect_identical(reporting_years(read_all_logs(root2)$report_events), c(2024L, 2025L, 2026L))
})

test_that("reporting rows live only in report_events, never in mission tables", {
  root <- local_tracker(fixtures = TRUE)
  append_mission(root, "x", "AZMP-REPORT-2030", "", 2030, "AZMP")   # even a mission row is ignored
  append_dataset(root, "x", "AZMP-REPORT-2030", "seaLevel")
  s <- read_all_logs(root)
  expect_true(all(is_reporting_key(s$report_events$mission)))
  expect_false(any(is_reporting_key(s$events$mission)))
  expect_false(any(is_reporting_key(s$missions$mission)))
  expect_false(any(is_reporting_key(s$missions_all$mission)))
  expect_false(any(is_reporting_key(s$datasets$mission)))
  cfg <- read_config(root)
  expect_false(any(is_reporting_key(mission_summary(s, cfg)$mission)))
})

test_that("reporting_status: defaults (Not started, run-once N/A) and latest event wins", {
  root <- local_tracker(fixtures = TRUE)
  p <- read_reporting_config(root)
  rev <- read_all_logs(root)$report_events
  rs <- reporting_status(rev, p, 2026)
  expect_equal(nrow(rs), nrow(p))
  expect_true(all(c("status", "ts", "user") %in% names(rs)))
  expect_identical(rs$status[rs$product == "seaLevel" & rs$step_id == "01_readData"], "Done")
  expect_identical(rs$user[rs$product == "seaLevel" & rs$step_id == "01_readData"], "fixture")
  expect_true(all(rs$status[rs$run_once] == "N/A"))
  expect_true(all(rs$status[!rs$run_once & !(rs$product == "seaLevel" &
                                               rs$step_id %in% c("01_readData", "plots_checked"))] == "Not started"))
  # another year is independent
  expect_identical(reporting_status(rev, p, 2025)$status[rs$product == "seaLevel" & rs$step_id == "01_readData"],
                   "Not started")
  # a run-once script can still be set explicitly, and the latest event wins
  append_event(root, "e", reporting_key(2026), "areas", "", "01a_getAllDataFromClimate_runOnce", "Done")
  append_event(root, "e", reporting_key(2026), "seaLevel", "", "01_readData", "Issue")
  rs <- reporting_status(read_all_logs(root)$report_events, p, 2026)
  expect_identical(rs$status[rs$step_id == "01a_getAllDataFromClimate_runOnce"], "Done")
  expect_identical(rs$status[rs$product == "seaLevel" & rs$step_id == "01_readData"], "Issue")
})

test_that("reporting_summary: k/n run excludes run-once scripts, categories, milestones", {
  root <- local_tracker(fixtures = TRUE)
  p <- read_reporting_config(root)
  rev <- read_all_logs(root)$report_events
  rsum <- reporting_summary(rev, p, 2026)
  expect_identical(names(rsum)[1:2], c("product", "product_label"))
  expect_true(all(c("n_scripts", "k_done", "scripts_category", "plots", "pushed", "tags", "last_note",
                    "last_note_ts", "pushed_done", "complete") %in% names(rsum)))
  expect_equal(nrow(rsum), 18)
  sl <- rsum[rsum$product == "seaLevel", ]
  expect_equal(sl$n_scripts, 6)
  expect_equal(sl$k_done, 1)
  expect_identical(sl$scripts_category, "progress")
  expect_identical(sl$plots, "Done")
  expect_identical(sl$pushed, "Not started")
  expect_false(sl$pushed_done)
  ar <- rsum[rsum$product == "areas", ]
  expect_equal(ar$n_scripts, sum(p$product == "areas" & p$kind == "script") - 6)
  expect_equal(ar$k_done, 0)                      # run-once N/A not counted in k/n
  expect_identical(ar$scripts_category, "notstarted")
  expect_true(all(rsum$scripts_category[!(rsum$product %in% "seaLevel")] == "notstarted"))
  # complete product: all scripts Done (or N/A), plots Done, pushed Done
  gp <- p[p$product == "generalPlots", ]
  append_event(root, "e", reporting_key(2026), "generalPlots", "", gp$step_id[gp$kind == "script"],
               c("Done", "N/A"))
  append_event(root, "e", reporting_key(2026), "generalPlots", "", c("plots_checked", "pushed_azmpdata"), "Done")
  append_event(root, "e", reporting_key(2026), "nao", "", "01_downloadAndRead", "Issue",
               note = "server down", tags = "Flags not loaded")
  rsum <- reporting_summary(read_all_logs(root)$report_events, p, 2026)
  g <- rsum[rsum$product == "generalPlots", ]
  expect_equal(c(g$k_done, g$n_scripts), c(2, 2))
  expect_identical(g$scripts_category, "complete")
  expect_true(g$pushed_done)
  expect_true(g$complete)
  n <- rsum[rsum$product == "nao", ]
  expect_identical(n$scripts_category, "attention")
  expect_identical(n$tags, "Flags not loaded")
  expect_identical(n$last_note, "server down")
  expect_false(n$complete)
})

test_that("reporting HTML helpers", {
  root <- local_tracker(fixtures = TRUE)
  p <- read_reporting_config(root)
  rev <- read_all_logs(root)$report_events
  h <- reporting_detail_html(rev, p, 2026, "areas")
  expect_match(h, "Run-once scripts (6)", fixed = TRUE)
  expect_match(h, "runonce-chip", fixed = TRUE)
  expect_match(h, 'data-m="AZMP-REPORT-2026" data-d="areas" data-b="" data-s="plots_checked"', fixed = TRUE)
  expect_match(h, "use Edit to change N/A", fixed = TRUE)
  h2 <- reporting_detail_html(rev, p, 2026, "seaLevel")
  expect_false(grepl("Run-once", h2))
  expect_match(h2, "Last change: fixture", fixed = TRUE)
  expect_match(scripts_progress_html(1, 4, "progress"), "1/4 run.*width:25%")
  expect_match(scripts_progress_html(0, 0, "complete"), "width:100%")
  ro <- reporting_chip("AZMP-REPORT-2026", "nao", "plots_checked", "Done", "", "", interactive = FALSE)
  expect_false(grepl("cyc|data-m", ro))
})

test_that("reporting_csv_text: one row per year x product, script label columns + milestones", {
  root <- local_tracker(fixtures = TRUE)
  p <- read_reporting_config(root)
  rev <- read_all_logs(root)$report_events
  txt <- reporting_csv_text(rev, p, c(2025L, 2026L))
  df <- utils::read.csv(text = txt, check.names = FALSE, colClasses = "character")
  expect_equal(nrow(df), 2 * 18)
  expect_identical(names(df)[1:3], c("Year", "Product", "Product label"))
  expect_identical(tail(names(df), 2), c("Plots checked", "Pushed to azmpdata"))
  expect_true(all(unique(p$step_label[p$kind == "script"]) %in% names(df)))
  sl <- df[df$Year == "2026" & df$Product == "seaLevel", ]
  expect_identical(sl[["01_readData.R"]], "Done")
  expect_identical(sl[["Plots checked"]], "Done")
  expect_identical(df[df$Year == "2025" & df$Product == "seaLevel", "01_readData.R"], "Not started")
  expect_identical(df[df$Year == "2026" & df$Product == "areas", "01a_getAllDataFromClimate_runOnce.R"], "N/A")
  expect_identical(df[df$Year == "2026" & df$Product == "nao", "01_readData.R"], "")   # not a nao step
  expect_match(txt, "\r\n", fixed = TRUE)
})
