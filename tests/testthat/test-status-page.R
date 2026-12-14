# Status page exports (status_page.R): OESD_DM_Status.html,
# OESD_DM_Missions_Detail.csv, OESD_DM_AZMP_Reporting.csv.

build_page <- function(root, env = parent.frame()) {
  g <- function(n) get(n, envir = env)
  s <- g("read_all_logs")(root)
  cfg <- g("read_config")(root)
  st <- g("status_table")(s, cfg)
  grid <- g("grid_table")(s, cfg, st)
  sm <- g("mission_summary")(s, cfg, st, grid)
  res <- g("write_status_page")(root, grid, cfg, sm, st, s)
  list(res = res, grid = grid, state = s, config = cfg,
       html = paste(read_utf8(file.path(root, "OESD_DM_Status.html")), collapse = "\n"))
}

test_that("OESD_DM_Status.html is written, self-contained and lists the missions", {
  root <- local_tracker(fixtures = TRUE)
  p <- build_page(root)
  expect_identical(p$res$html, file.path(root, "OESD_DM_Status.html"))
  expect_identical(c(STATUS_HTML_FILE, STATUS_CSV_FILE, REPORTING_CSV_FILE),
                   c("OESD_DM_Status.html", "OESD_DM_Missions_Detail.csv", "OESD_DM_AZMP_Reporting.csv"))
  expect_true(p$res$csv_ok)
  expect_identical(p$res$csv_error, "")
  h <- p$html
  expect_match(h, "^<!DOCTYPE html>")
  expect_match(h, "<title>OESD DMTrack - status</title>", fixed = TRUE)
  expect_match(h, "Generated at", fixed = TRUE)
  # "Report an issue" link (new tab) -- the only external link
  expect_match(h, paste0('<a href="', html_escape(ISSUE_REPORT_URL), '" target="_blank" rel="noopener">',
                         "Report an issue or request a change</a>"), fixed = TRUE)
  h_res <- gsub('<a href="https://[^"]*" target="_blank" rel="noopener">', "", h)
  # no external resources (CDNs etc.)
  expect_false(grepl("(src|href)\\s*=\\s*[\"']?(https?:)?//", h_res, ignore.case = TRUE))
  expect_false(grepl("<link[^>]+stylesheet", h, ignore.case = TRUE))
  expect_false(grepl("<script[^>]+src=", h, ignore.case = TRUE))
  expect_false(grepl("@import", h, fixed = TRUE))
  expect_match(h, "<style>", fixed = TRUE)
  expect_match(h, "<script>", fixed = TRUE)
  # mission rows (and only active missions)
  for (m in p$state$missions$mission) expect_match(h, paste0("<b>", m, "</b>"), fixed = TRUE)
  expect_false(grepl("OLD2024001", h, fixed = TRUE))
  expect_false(grepl("AZMP-REPORT-", h, fixed = TRUE))
  expect_equal(lengths(regmatches(h, gregexpr('<tr class="r', h, fixed = TRUE))), nrow(p$state$missions))
  # attention / done flags for the JS filters
  expect_match(h, '<tr class="r attn" onclick="tg(this)"><td><span class="chev"></span><b>HUD2026001</b>', fixed = TRUE)
  expect_match(h, '<tr class="r done" onclick="tg(this)"><td><span class="chev"></span><b>DY2025150</b>', fixed = TRUE)
  # legend, filters and the hidden read-only steps tables
  expect_match(h, "Needs attention (Issue / Reload required)", fixed = TRUE)
  expect_match(h, 'id="q"', fixed = TRUE)
  expect_match(h, 'id="attn"', fixed = TRUE)
  expect_match(h, 'id="open"', fixed = TRUE)
  expect_match(h, '<tr class="d" style="display:none"><td colspan="5"><table class="steps">', fixed = TRUE)
  expect_false(grepl(" cyc\"", h, fixed = TRUE))       # read-only chips
  expect_false(grepl("Emily QC|Lab QC", h))
  expect_match(h, "caf\u00e9", fixed = TRUE)          # UTF-8 kept
})

test_that("OESD_DM_Status.html has the AZMP Reporting section(s)", {
  root <- local_tracker(fixtures = TRUE)
  h <- build_page(root)$html
  expect_match(h, "<h2>AZMP Reporting 2026</h2>", fixed = TRUE)
  # previous year shown because its products aren't pushed
  expect_match(h, "<h2>AZMP Reporting 2025</h2>", fixed = TRUE)
  expect_false(grepl("<h2>AZMP Reporting 2024</h2>", h, fixed = TRUE))
  expect_match(h, "18 products", fixed = TRUE)
  expect_match(h, "Sea level", fixed = TRUE)
  expect_match(h, "1/6 run", fixed = TRUE)
})

test_that("previous report year is hidden once every product is pushed", {
  root <- local_tracker()
  p <- read_reporting_config(root)
  append_event(root, "e", reporting_key(2025), unique(p$product), "", "pushed_azmpdata", "Done")
  add_mission(root, "JC1", "AZMP", datasets = "Bottle")
  h <- build_page(root)$html
  expect_match(h, "<h2>AZMP Reporting 2026</h2>", fixed = TRUE)
  expect_false(grepl("AZMP Reporting 2025", h, fixed = TRUE))
})

test_that("OESD_DM_Missions_Detail.csv: BOM, new step labels, one row per active mission x dataset", {
  root <- local_tracker(fixtures = TRUE)
  p <- build_page(root)
  f <- file.path(root, "OESD_DM_Missions_Detail.csv")
  b <- read_bytes(f)
  expect_identical(b[1:3], as.raw(c(0xef, 0xbb, 0xbf)))
  df <- utils::read.csv(f, check.names = FALSE, colClasses = "character", fileEncoding = "UTF-8-BOM")
  expect_identical(names(df)[1:7], c("Mission", "Dataset", "Batches", "Year", "Program", "Season", "Descriptor"))
  labs <- c("Data received", "Lead QC", "DM QC", "BioChem", "CIOOS", "OCADS", "SDG", "CCHDO")
  expect_identical(names(df)[8:15], labs)
  expect_true(all(c("Current step", "Waiting for", "Issue tags", "Latest note", "Last update") %in% names(df)))
  hdr <- read_utf8(f)[1]
  expect_false(grepl("Emily QC|Lab QC|eo_qc|lab_qc", hdr))
  expect_equal(nrow(df), nrow(p$grid))
  expect_false(any(is_reporting_key(df$Mission)))
  expect_false("OLD2024001" %in% df$Mission)
  r <- df[df$Mission == "BCD2026666" & df$Dataset == "Bottle", ]
  expect_identical(r$Batches, "Jan-Apr; May-Aug; Sep-Dec")
  expect_identical(r[["DM QC"]], "2/3 done")
  expect_identical(r[["Waiting for"]], "Lab")
  expect_identical(df[df$Mission == "HUD2026001" & df$Dataset == "Bottle", "Issue tags"],
                   "Flags not loaded; Descriptor check")
  expect_false(any(grepl("\n", unlist(df))))
})

test_that("OESD_DM_Missions_Detail.csv shows biochem Submitted as 'Sent to Patrick' and Patrick as owner", {
  root <- local_tracker()
  add_mission(root, "JC1", "AZMP", datasets = "Bottle")
  append_event(root, "e", "JC1", "Bottle", "", c("received", "lead_qc", "dm_qc"), "Done")
  append_event(root, "e", "JC1", "Bottle", "", "biochem", "Submitted", note = "line1\nline2")
  build_page(root)
  df <- utils::read.csv(file.path(root, "OESD_DM_Missions_Detail.csv"), check.names = FALSE, colClasses = "character",
                        fileEncoding = "UTF-8-BOM")
  expect_identical(df$BioChem, "Sent to Patrick")
  expect_identical(df[["Waiting for"]], "Patrick (BioChem)")
  expect_identical(df[["Latest note"]], "line1 / line2")
})

test_that("OESD_DM_AZMP_Reporting.csv is written with every report year", {
  root <- local_tracker(fixtures = TRUE)
  build_page(root)
  f <- file.path(root, "OESD_DM_AZMP_Reporting.csv")
  expect_true(file.exists(f))
  expect_identical(read_bytes(f)[1:3], as.raw(c(0xef, 0xbb, 0xbf)))
  df <- utils::read.csv(f, check.names = FALSE, colClasses = "character", fileEncoding = "UTF-8-BOM")
  expect_equal(nrow(df), 3 * 18)
  expect_setequal(df$Year, c("2024", "2025", "2026"))
})

test_that("no reporting config -> no reporting section or CSV, no error", {
  root <- local_tracker(fixtures = TRUE)
  unlink(file.path(root, "config", "reporting_products.csv"))
  p <- build_page(root)
  expect_true(p$res$csv_ok)
  expect_false(grepl("AZMP Reporting", p$html))
  expect_false(file.exists(file.path(root, "OESD_DM_AZMP_Reporting.csv")))
})

test_that("writes are atomic: temp file in the same folder, then rename; no temp left behind", {
  root <- local_tracker(fixtures = TRUE)
  renames <- list()
  # status_page.R was sourced into this test's environment, so this binding
  # shadows base::file.rename for replace_file().
  file.rename <- function(from, to) {
    renames[[length(renames) + 1]] <<- list(from = from, to = to, size = file.size(from),
                                           target_existed = file.exists(to))
    base::file.rename(from, to)
  }
  writeLines("old", file.path(root, "OESD_DM_Status.html"))
  build_page(root)
  to <- vapply(renames, `[[`, "", "to")
  expect_setequal(basename(to), c("OESD_DM_Status.html", "OESD_DM_Missions_Detail.csv", "OESD_DM_AZMP_Reporting.csv"))
  for (r in renames) {
    expect_identical(dirname(r$from), dirname(r$to))
    expect_match(basename(r$from), paste0("^", basename(r$to), "\\.tmp-"))
    expect_gt(r$size, 100)
  }
  expect_true(renames[[which(basename(to) == "OESD_DM_Status.html")]]$target_existed)
  expect_length(list.files(root, pattern = "\\.tmp-"), 0)
  expect_false(identical(read_utf8(file.path(root, "OESD_DM_Status.html")), "old"))
})

test_that("replace_file falls back to copy when rename fails, and errors clearly if both fail", {
  root <- local_tracker()
  f <- file.path(root, "x.txt")
  file.rename <- function(from, to) FALSE
  replace_file(f, "hello", bom = TRUE)
  expect_identical(read_bytes(f), c(as.raw(c(0xef, 0xbb, 0xbf)), charToRaw("hello")))
  expect_length(list.files(root, pattern = "\\.tmp-"), 0)
  file.copy <- function(...) FALSE
  expect_error(replace_file(f, "again"), "Could not write")
  expect_length(list.files(root, pattern = "\\.tmp-"), 0)
})

test_that("a failing CSV write is reported in csv_error without breaking the status page", {
  root <- local_tracker(fixtures = TRUE)
  # the detail CSV locked (e.g. open in Excel): both rename and copy fail for it
  file.rename <- function(from, to) if (grepl("(^|/)OESD_DM_Missions_Detail\\.csv$", to)) FALSE else base::file.rename(from, to)
  file.copy <- function(from, to, ...) if (grepl("(^|/)OESD_DM_Missions_Detail\\.csv$", to)) FALSE else base::file.copy(from, to, ...)
  p <- build_page(root)
  expect_true(file.exists(file.path(root, "OESD_DM_Status.html")))
  expect_false(p$res$csv_ok)
  expect_match(p$res$csv_error, "Could not write")
  expect_true(file.exists(file.path(root, "OESD_DM_AZMP_Reporting.csv")))
})

test_that("mission names and notes are HTML-escaped in the status page", {
  root <- local_tracker()
  add_mission(root, "JC<1>", "AZMP", datasets = "Bottle")
  append_event(root, "e", "JC<1>", "", "", "note", "", note = "<script>alert(1)</script>")
  h <- build_page(root)$html
  expect_false(grepl("<script>alert", h, fixed = TRUE))
  expect_match(h, "JC&lt;1&gt;", fixed = TRUE)
})

test_that("legacy status.html / status.csv / reporting_status.csv are removed after a rebuild", {
  root <- local_tracker(fixtures = TRUE)
  legacy <- file.path(root, c("status.html", "status.csv", "reporting_status.csv"))
  for (f in legacy) writeLines("old", f)
  other <- file.path(root, "status_notes.txt")
  writeLines("keep me", other)
  p <- build_page(root)
  expect_true(p$res$csv_ok)
  for (f in legacy) expect_false(file.exists(f), label = basename(f))
  expect_true(file.exists(other))
  for (f in c("OESD_DM_Status.html", "OESD_DM_Missions_Detail.csv", "OESD_DM_AZMP_Reporting.csv")) {
    expect_true(file.exists(file.path(root, f)), label = f)
  }
})

test_that("a legacy file that cannot be deleted does not break the rebuild", {
  root <- local_tracker(fixtures = TRUE)
  writeLines("old", file.path(root, "status.csv"))
  file.remove <- function(...) stop("locked")
  p <- build_page(root)
  expect_true(p$res$csv_ok)
  expect_true(file.exists(file.path(root, "OESD_DM_Status.html")))
  expect_true(file.exists(file.path(root, "status.csv")))
})

test_that("legacy cleanup never deletes the file just written under a legacy name", {
  root <- local_tracker(fixtures = TRUE)
  s <- read_all_logs(root)
  cfg <- read_config(root)
  st <- status_table(s, cfg)
  grid <- grid_table(s, cfg, st)
  write_status_page(root, grid, cfg, NULL, st, s, file = file.path(root, "status.html"))
  expect_true(file.exists(file.path(root, "status.html")))
  # Same name in another case (one file on Windows): still kept.
  unlink(file.path(root, "status.html"))
  write_status_page(root, grid, cfg, NULL, st, s, file = file.path(root, "Status.HTML"))
  expect_true(file.exists(file.path(root, "Status.HTML")))
})
