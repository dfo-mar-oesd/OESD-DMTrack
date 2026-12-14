# Legacy import (import/import_legacy.R), run as a subprocess against the
# fixture TSV (tests/fixtures/legacy_sample.tsv, 17 real rows) in a temp root.

run_import <- function(root, ...) {
  out <- suppressWarnings(system2(rscript_bin(), c(shQuote(file.path(root, "import", "import_legacy.R")), ...),
                                  stdout = TRUE, stderr = TRUE))
  status <- attr(out, "status")
  list(status = if (is.null(status)) 0L else as.integer(status), output = paste(out, collapse = "\n"))
}

# Run the import once in a fresh root and load the result (in the test env).
imported <- function(env = parent.frame()) {
  root <- local_tracker(import = TRUE, env = env)
  res <- run_import(root)
  if (res$status != 0) stop("import failed:\n", res$output)
  s <- get("read_all_logs", envir = env)(root)
  ev <- s$events
  list(root = root, res = res, state = s, ev = ev,
       step = function(m, step) ev$status[ev$mission == m & ev$step_id == step & ev$dataset == "Bottle"])
}

test_that("import runs, writes the three import logs and the report", {
  skip_on_cran()
  im <- imported()
  expect_identical(im$res$status, 0L)
  for (k in c("missions", "datasets", "events")) expect_true(file.exists(log_path(im$root, k, "import")))
  expect_true(file.exists(file.path(im$root, "import", "import_report.md")))
  expect_length(list.files(file.path(im$root, "log")), 3)
  s <- im$state
  expect_equal(nrow(s$missions), 17)
  expect_equal(nrow(s$problems), 0)
  expect_true(all(s$events$user == "import"))
  expect_true(all(s$events$ts == "2026-12-08T00:00:00Z"))
  expect_true(all(s$missions$user == "import"))
})

test_that("program normalisation and seasons", {
  skip_on_cran()
  m <- imported()$state$missions
  p <- function(x) m$program[m$mission == x]
  ssn <- function(x) m$season[m$mission == x]
  expect_identical(c(p("JC290"), ssn("JC290")), c("AZMP", "spring"))
  expect_identical(c(p("FALL_AZMP_2026"), ssn("FALL_AZMP_2026")), c("AZMP", "fall"))
  expect_identical(c(p("CAR2026010"), ssn("CAR2026010")), c("GF", "summer"))
  expect_identical(p("HUD2021127"), "AZMP")                  # AZ(O)MP
  expect_identical(p("BCD2016669"), "P5")
  expect_identical(p("NED2019030"), "GF")
  expect_identical(ssn("NED2019030"), "")
})

test_that("v4: has_carbonate rules (2026 HL2 TRUE, historical HL2 FALSE)", {
  skip_on_cran()
  m <- imported()$state$missions
  hc <- setNames(m$has_carbonate, m$mission)
  expect_true(hc[["BCD2026666"]])                 # HL2 2026
  expect_false(hc[["BCD2025666"]])                # historical HL2
  expect_true(hc[["LAT2025146"]])                 # AZOMP
  expect_true(hc[["99022"]])                      # AZOMP, all carbonate cells blank
  expect_true(hc[["EN728"]])                      # Not Started carbonate submissions
  expect_false(hc[["JC28302"]])                   # blanks
  expect_true(hc[["HUD2021127"]])                 # Complete OCADS
  expect_false(hc[["BCD2016669"]])                # NA only
  expect_true(hc[["BCD2024667"]])                 # "waiting for carbonate" (and Not Started)
  expect_false(hc[["CAR2026010"]])
})

test_that("datasets: Bottle for every mission, CTD only for 2026 missions", {
  skip_on_cran()
  s <- imported()$state
  ds <- s$datasets
  expect_setequal(ds$mission[ds$dataset == "Bottle"], s$missions$mission)
  expect_setequal(ds$mission[ds$dataset == "CTD"], s$missions$mission[s$missions$year == 2026])
  expect_setequal(ds$mission[ds$dataset == "CTD"], c("BCD2026666", "FALL_AZMP_2026", "JC290", "CAR2026010"))
  expect_true(all(ds$batches == ""))
  expect_true(all(ds$dataset %in% c("CTD", "Bottle")))
})

test_that("value mappings for every legacy column", {
  skip_on_cran()
  im <- imported()
  st <- im$step
  # Data_Available
  expect_identical(st("EN728", "received"), "Done")             # Yes
  expect_identical(st("BCD2026666", "received"), "In progress") # Partial
  expect_identical(st("CAR2026010", "received"), "Not started") # No
  # Quality_Control_LB -> lead_qc
  expect_identical(st("EN728", "lead_qc"), "Done")              # Complete
  expect_identical(st("BCD2026666", "lead_qc"), "Not started")  # Not Started
  expect_identical(st("HUD2002064", "lead_qc"), "N/A")          # NA
  # Quality_Control_EO -> dm_qc
  expect_identical(st("EN728", "dm_qc"), "Done")                # Complete
  expect_identical(st("NED2019030", "dm_qc"), "In progress")    # In Progress
  expect_identical(st("BCD2024667", "dm_qc"), "In progress")    # Partial
  expect_identical(st("JC290", "dm_qc"), "Not started")         # Not Started
  # QC_Data_Loaded -> biochem
  expect_identical(st("EN728", "biochem"), "Accepted")          # Yes
  expect_identical(st("BCD2016669", "biochem"), "Not started")  # No
  expect_identical(st("BCD2023667", "biochem"), "Reload required")
  # OCADS / CCHDO / SDG
  expect_identical(st("LAT2025146", "ocads"), "Accepted")       # Complete
  expect_identical(st("LAT2025146", "cchdo"), "Accepted")
  expect_identical(st("LAT2025146", "sdg"), "Accepted")
  expect_identical(st("EN728", "ocads"), "Not started")         # Not Started
  expect_identical(st("BCD2016669", "ocads"), "N/A")            # NA
  expect_identical(st("JC28302", "ocads"), character(0))        # blank -> no event
  expect_identical(st("HUD2021127", "cchdo"), character(0))
  expect_identical(st("HUD2021127", "sdg"), "Accepted")
})

test_that("REVIEW B5: blank LB with later QC/load done -> lead_qc N/A with a note", {
  skip_on_cran()
  im <- imported()
  ev <- im$ev
  for (m in c("HUD2021127", "BCD2016669")) {
    r <- ev[ev$mission == m & ev$step_id == "lead_qc", ]
    expect_identical(r$status, "N/A", label = m)
    expect_match(r$note, "^\\[import\\]")
  }
})

test_that("v4 + v2: no CIOOS rows, no legacy step ids, notes and step rows only on Bottle or whole mission", {
  skip_on_cran()
  ev <- imported()$ev
  expect_false(any(ev$step_id == "cioos"))
  expect_false(any(ev$step_id %in% c("eo_qc", "lab_qc")))
  expect_true(all(ev$dataset[ev$step_id != "note"] == "Bottle"))
  expect_true(all(ev$dataset %in% c("Bottle", "")))
  expect_true(all(ev$batch == ""))
  expect_true(all(ev$status[ev$step_id == "note"] == ""))
  expect_true(all(ev$status[ev$step_id != "note"] %in% ALL_STATUSES))
})

test_that("issue tags from legacy notes", {
  skip_on_cran()
  ev <- imported()$ev
  tags <- function(m) split_list(ev$tags[ev$mission == m & ev$step_id == "note" & ev$dataset == "Bottle"])
  expect_identical(tags("EN728"), "Waiting for carbonate")
  expect_identical(tags("BCD2023667"), "Duplicates in BioChem")
  expect_identical(tags("99022"), "Compare with BioChem before load")
  expect_setequal(tags("TEL2022010"), c("Flags not loaded", "HPLC missing"))
  expect_identical(tags("BCD2024667"), "Waiting for carbonate")
  expect_identical(tags("HUD2021127"), "Bottle QC not loaded")          # REVIEW N4
  expect_identical(tags("JC28302"), character(0))                        # "no carbonate sampling"
  expect_identical(tags("LAT2025146"), character(0))
  n <- ev$note[ev$mission == "EN728" & ev$step_id == "note" & ev$dataset == "Bottle"]
  expect_identical(n, "[legacy sheet] waiting for carbonate")
})

test_that("descriptor problems get a whole-mission 'Descriptor check' note and are in the report", {
  skip_on_cran()
  im <- imported()
  ev <- im$ev
  chk <- ev[ev$dataset == "" & ev$step_id == "note", ]
  expect_true(all(chk$tags == "Descriptor check"))
  expect_setequal(chk$mission, c("BCD2016669", "HUD2002064", "HUD2000050", "FALL_AZMP_2026", "99022",
                                 "HUD2021127"))
  expect_match(chk$note[chk$mission == "HUD2021127"], "AZ(O)MP", fixed = TRUE)
  expect_match(chk$note[chk$mission == "BCD2016669"], "696", fixed = TRUE)
  expect_match(chk$note[chk$mission == "99022"], "ship prefix", fixed = TRUE)
  # grid shows the tag on the mission's datasets
  cfg <- read_config(im$root)
  g <- grid_table(im$state, cfg)
  expect_match(g$tags[g$mission == "HUD2000050"], "Descriptor check", fixed = TRUE)
  rep <- paste(read_utf8(file.path(im$root, "import", "import_report.md")), collapse = "\n")
  for (m in c("BCD2016669", "HUD2002064", "HUD2000050", "FALL_AZMP_2026", "99022")) {
    expect_match(rep, paste0("| ", m, " |"), fixed = TRUE)
  }
  expect_match(rep, "Descriptor problems", fixed = TRUE)
  expect_match(rep, "Assumptions", fixed = TRUE)
  expect_match(rep, "17 rows", fixed = TRUE)
  expect_match(rep, "BCD2026666", fixed = TRUE)                       # the HL2 carbonate note
  expect_false(grepl("Emily QC", rep, fixed = TRUE))
})

test_that("imported state derives cleanly (routing v4 on imported missions)", {
  skip_on_cran()
  im <- imported()
  cfg <- read_config(im$root)
  st <- status_table(im$state, cfg)
  g <- grid_table(im$state, cfg, st)
  expect_equal(nrow(g), 21)
  hl2 <- g[g$mission == "BCD2026666" & g$dataset == "Bottle", ]
  expect_identical(c(hl2$ocads, hl2$sdg, hl2$cchdo), c("Not started", "Not started", ""))
  expect_identical(g$cioos[g$mission == "BCD2026666" & g$dataset == "CTD"], "Not started")
  expect_true(all(g$cioos[g$dataset == "Bottle"] == ""))
  expect_identical(g$cchdo[g$mission == "LAT2025146"], "Accepted")
  lat <- g[g$mission == "LAT2025146", ]
  expect_true(lat$complete)
  expect_equal(nrow(mission_summary(im$state, cfg, st, g)), 17)
})

test_that("idempotent: refuses a second run without --force; --force replaces the import", {
  skip_on_cran()
  im <- imported()
  f <- log_path(im$root, "events", "import")
  before <- tools::md5sum(f)
  n_before <- nrow(im$state$events)
  again <- run_import(im$root)
  expect_identical(again$status, 1L)
  expect_match(again$output, "already been run")
  expect_match(again$output, "--force", fixed = TRUE)
  expect_identical(unname(tools::md5sum(f)), unname(before))
  # someone else's log is never touched by --force
  append_event(im$root, "emily", "EN728", "Bottle", "", "ocads", "Submitted")
  forced <- run_import(im$root, "--force")
  expect_identical(forced$status, 0L)
  expect_match(forced$output, "removed")
  s <- read_all_logs(im$root)
  expect_equal(sum(s$events$user == "import"), n_before)              # replaced, not doubled
  expect_equal(nrow(s$missions), 17)
  expect_true(file.exists(log_path(im$root, "events", "emily")))
  ev <- latest(s$events, c("mission", "dataset", "batch", "step_id"))
  expect_identical(ev$status[ev$mission == "EN728" & ev$step_id == "ocads"], "Submitted")
})

test_that("an old events_import.csv also blocks a re-run, and --force removes the .csv files", {
  skip_on_cran()
  root <- local_tracker(import = TRUE)
  writeLines(paste(csv_quote(LOG_COLUMNS$events), collapse = ","), log_path(root, "events", "import", "csv"))
  writeLines(paste(csv_quote(LOG_COLUMNS$missions), collapse = ","), log_path(root, "missions", "import", "csv"))
  r <- run_import(root)
  expect_identical(r$status, 1L)
  expect_match(r$output, "events_import.csv", fixed = TRUE)
  r <- run_import(root, "--force")
  expect_identical(r$status, 0L)
  expect_false(file.exists(log_path(root, "events", "import", "csv")))
  expect_false(file.exists(log_path(root, "missions", "import", "csv")))
  expect_true(file.exists(log_path(root, "events", "import")))
})

test_that("values not in the real sheet: LB In Progress, unmapped values, unknown program", {
  skip_on_cran()
  root <- local_tracker(import = TRUE)
  tsv <- file.path(root, "import", "legacy_qc_tracking.tsv")
  writeLines(c(readLines(tsv),
               paste("SYN2026001", "18SY26001", "2026", "AZMP", "x", "Yes", "In Progress", "Not Started", "No",
                     "", "", "", "synthetic: LB in progress", sep = "\t"),
               paste("SYN2026002", "18SY26002", "2026", "AZMP", "x", "Maybe", "Complete", "Done?", "No",
                     "Sent", "", "", "", sep = "\t"),
               paste("SYN2026003", "18SY26003", "2026", "XYZ", "x", "Yes", "", "", "", "", "", "", "", sep = "\t")),
             tsv)
  res <- run_import(root)
  expect_identical(res$status, 0L)
  s <- read_all_logs(root)
  ev <- s$events
  expect_identical(ev$status[ev$mission == "SYN2026001" & ev$step_id == "lead_qc"], "In progress")
  # unmapped values write no event and are listed in the report
  expect_false(any(ev$mission == "SYN2026002" & ev$step_id %in% c("received", "dm_qc", "ocads")))
  expect_identical(ev$status[ev$mission == "SYN2026002" & ev$step_id == "lead_qc"], "Done")
  rep <- paste(read_utf8(file.path(root, "import", "import_report.md")), collapse = "\n")
  expect_match(rep, "| Data_Available | Maybe | SYN2026002 |", fixed = TRUE)
  expect_match(rep, "| Quality_Control_EO | Done? | SYN2026002 |", fixed = TRUE)
  expect_match(rep, "| OCADS_Submission | Sent | SYN2026002 |", fixed = TRUE)
  # unknown program: imported as-is, flagged with Descriptor check and in the report
  expect_identical(s$missions$program[s$missions$mission == "SYN2026003"], "XYZ")
  chk <- ev[ev$mission == "SYN2026003" & ev$dataset == "", ]
  expect_identical(chk$tags, "Descriptor check")
  expect_match(chk$note, "not in config/programs.csv", fixed = TRUE)
  expect_match(rep, "Programs not in config/programs.csv", fixed = TRUE)
  g <- grid_table(s, read_config(root))
  expect_identical(g$current_step[g$mission == "SYN2026003"], c("Unknown program", "Unknown program"))
})

test_that("a sheet with no 'Reload Required' rows imports", {
  skip_on_cran()
  root <- local_tracker(import = TRUE)
  tsv <- file.path(root, "import", "legacy_qc_tracking.tsv")
  x <- readLines(tsv)
  writeLines(x[!grepl("Reload Required", x)], tsv)
  res <- run_import(root)
  expect_identical(res$status, 0L, info = res$output)
  expect_true(file.exists(file.path(root, "import", "import_report.md")))
})
