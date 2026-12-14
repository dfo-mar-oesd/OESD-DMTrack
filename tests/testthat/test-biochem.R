# BioChem on-demand check (app/R/biochem.R), fully offline.
# Ported from docs/test_biochem.R. A temporary SQLite database with a second
# database ATTACHed AS "biochem" holds fake bcdiscrete_mv / bcdiscretedtails /
# discrete_data tables; biochem_connect() reaches it through
# config/biochem_connection.R in the temp tracker root. The ROracle / ODBC paths
# are tested by replacing the internal .bc_dbconnect_oracle(), .bc_dbconnect_odbc()
# and .bc_has_pkg() helpers (biochem.R is sourced into each test's environment,
# so assigning them in the test replaces them), with HOME/USERPROFILE pointed at
# a temp folder.

skip_if_no_bc_pkgs <- function() {
  for (p in c("DBI", "RSQLite", "htmltools", "jsonlite")) testthat::skip_if_not_installed(p)
}

render <- function(x) as.character(htmltools::renderTags(x)$html)

GOOD_CFG <- c(
  "biochem_connect_custom <- function() {",
  "  if (nzchar(Sys.getenv('BC_TEST_FAIL'))) stop(Sys.getenv('BC_TEST_FAIL'))",
  "  con <- DBI::dbConnect(RSQLite::SQLite(), Sys.getenv('BC_TEST_MAIN'))",
  "  DBI::dbExecute(con, paste0(\"ATTACH DATABASE '\", Sys.getenv('BC_TEST_BC'), \"' AS biochem\"))",
  "  assign('last_con', con, envir = .GlobalEnv)",
  "  con",
  "}")

# Build the fake BioChem, a tracker root with the custom hook, and an isolated
# HOME. Returns paths; everything is removed when the test ends.
local_fake_biochem <- function(env = parent.frame()) {
  root <- local_tracker(env = env)
  tmp <- file.path(root, "bc")
  dir.create(tmp)
  main_db <- file.path(tmp, "main.sqlite")
  bc_db <- file.path(tmp, "biochem.sqlite")
  bc <- DBI::dbConnect(RSQLite::SQLite(), bc_db)
  samples <- 380001:380040
  DBI::dbWriteTable(bc, "bcdiscrete_mv", data.frame(
    NAME = c(rep("EN728", 40), rep("HUD2024001", 3)),
    DESCRIPTOR = c(rep("32EV25728", 40), rep("18HU24001", 3)),
    COLLECTOR_SAMPLE_ID = c(samples, 1:3)))
  # Two loads of EN728: an initial load in Feb 2025 and a reload in Mar 2025.
  DBI::dbWriteTable(bc, "bcdiscretedtails", data.frame(
    COLLECTOR_SAMPLE_ID = c(samples, samples[1:10], 1:3),
    PROD_CREATED_DATE = c(rep("2025-02-11 00:00:00", 40), rep("2025-03-04 00:00:00", 10),
                          rep("2024-06-01 00:00:00", 3)),
    CREATED_DATE = c(rep("2025-02-10 14:22:05", 40), rep("2025-03-03 09:15:00", 10),
                     rep("2024-05-30 10:00:00", 3)),
    CREATED_BY = c(rep("SMITHJ", 40), rep("O'NEILP", 10), rep("SMITHJ", 3))))
  qc_rows <- function(method, code, n) data.frame(DESCRIPTOR = "32EV25728", METHOD = method,
                                                   DATA_QC_CODE = code)[rep(1, n), ]
  DBI::dbWriteTable(bc, "discrete_data", rbind(
    qc_rows("Chl_a_Holm-Hansen_F", 1, 520), qc_rows("Chl_a_Holm-Hansen_F", 3, 12),
    qc_rows("Chl_a_Holm-Hansen_F", 6, 4),
    qc_rows("NO2NO3_Tech_F", 1, 610), qc_rows("NO2NO3_Tech_F", 0, 30),
    qc_rows("O2_Winkler_Auto", 1, 300), qc_rows("O2_Winkler_Auto", 3, 7),
    qc_rows("O2_Winkler_Auto", 6, 118),
    qc_rows("Salinity_Sal_PSS", 0, 1), qc_rows("Salinity_Sal_PSS", 1, 299),
    data.frame(DESCRIPTOR = "18HU24001", METHOD = "O2_Winkler_Auto", DATA_QC_CODE = 1)))
  DBI::dbDisconnect(bc)

  cfg <- file.path(root, "config", "biochem_connection.R")
  writeLines(GOOD_CFG, cfg)
  fake_home <- file.path(tmp, "home")
  dir.create(file.path(fake_home, "Desktop"), recursive = TRUE)
  local_envvar(BC_TEST_MAIN = main_db, BC_TEST_BC = bc_db, BC_TEST_FAIL = "",
               HOME = fake_home, USERPROFILE = fake_home, BIOCHEM_CREDS = "",
               BIOCHEM_TNS = NA, BIOCHEM_DSN = NA, BIOCHEM_USER = NA, BIOCHEM_PASSWORD = NA,
               env = env)
  defer({
    lc <- get0("last_con", envir = .GlobalEnv)
    if (!is.null(lc) && DBI::dbIsValid(lc)) DBI::dbDisconnect(lc)
    if (exists("last_con", envir = .GlobalEnv)) rm("last_con", envir = .GlobalEnv)
  }, envir = env)
  list(root = root, tmp = tmp, main_db = main_db, bc_db = bc_db, cfg = cfg, home = fake_home,
       desk = file.path(fake_home, "Desktop", "biochem_creds.R"),
       homef = file.path(fake_home, "biochem_creds.R"),
       alt = file.path(tmp, "elsewhere_creds.R"))
}

last_con <- function() get("last_con", envir = .GlobalEnv)

write_creds <- function(f, user = "ogradye", pw = "Right#Pass1") {
  writeLines(c(paste0("biochem.user <- \"", user, "\""), paste0("biochem.password <- \"", pw, "\"")), f)
}

# ---- 1. Happy path ------------------------------------------------------------

test_that("happy path: loads and QC codes for EN728 / 32EV25728", {
  skip_if_no_bc_pkgs()
  bc <- local_fake_biochem()
  r <- biochem_check("EN728", "32EV25728")
  expect_true(r$ok)
  expect_true(all(c("ok", "error", "detail", "needs_login", "mission", "descriptor", "loads", "qc",
                    "qc_wide", "messages", "summary_text", "checked_at") %in% names(r)))
  expect_false(DBI::dbIsValid(last_con()))                    # connection closed afterwards
  expect_equal(nrow(r$loads), 2)
  expect_identical(names(r$loads), c("PROD_CREATED_DATE", "CREATED_DATE", "NAME", "DESCRIPTOR", "CREATED_BY"))
  expect_identical(r$loads$PROD_CREATED_DATE[1], "2025-03-04")   # latest first
  expect_identical(r$loads$PROD_CREATED_DATE[2], "2025-02-11")   # midnight time dropped
  expect_equal(nrow(r$qc), 10)
  expect_identical(names(r$qc_wide), c("METHOD", "0", "1", "3", "6", "Total"))
  expect_equal(nrow(r$qc_wide), 4)
  expect_equal(r$qc_wide[r$qc_wide$METHOD == "O2_Winkler_Auto", "6"], 118)
  expect_equal(sum(r$qc_wide$Total), 1901)
  expect_identical(r$summary_text,
                   paste0("BioChem check ", format(Sys.Date()), ": last load 2025-03-04 (created by O'NEILP); ",
                          "1,901 points; QC codes 0: 31, 1: 1,729, 3: 19, 6: 122"))
})

test_that("happy path UI: tables, amber cells, Save-as-note payload", {
  skip_if_no_bc_pkgs()
  bc <- local_fake_biochem()
  r <- biochem_check("EN728", "32EV25728")
  html <- render(biochem_result_ui(r, "EN728"))
  expect_length(gregexpr("<table", html)[[1]], 2)
  expect_match(html, "#ffe8a3", fixed = TRUE)
  # amber = 2 headers + 4 nonzero cells (0/6 cols) + 2 total cells
  expect_length(gregexpr("#ffe8a3", html)[[1]], 8)
  expect_match(html, "Save as note", fixed = TRUE)
  expect_match(html, "bc_save_note", fixed = TRUE)
  expect_match(html, "priority: &#39;event&#39;", fixed = TRUE)
  expect_match(html, "Date.now()", fixed = TRUE)
  # The onclick attribute, once HTML-unescaped, holds valid JSON with the exact text.
  oc <- regmatches(html, regexpr("onclick=\"[^\"]*\"", html))
  oc <- gsub("&quot;", "\"", gsub("&#39;", "'", gsub("&amp;", "&", gsub("&lt;", "<", gsub("&gt;", ">",
          sub("^onclick=\"", "", sub("\"$", "", oc)))))))
  js <- sub("^.*Object.assign\\((\\{.*\\}), \\{nonce.*$", "\\1", oc)
  pl <- jsonlite::fromJSON(js)
  expect_identical(pl$mission, "EN728")
  expect_identical(pl$text, r$summary_text)                   # with apostrophe
  expect_false(grepl("[^\x01-\x7f]", html, perl = TRUE))      # ASCII-only HTML
})

test_that("an explicit connection is used and left open", {
  skip_if_no_bc_pkgs()
  bc <- local_fake_biochem()
  con <- DBI::dbConnect(RSQLite::SQLite(), bc$main_db)
  on.exit(DBI::dbDisconnect(con))
  invisible(DBI::dbExecute(con, paste0("ATTACH DATABASE '", bc$bc_db, "' AS biochem")))
  r2 <- biochem_check("EN728", "32EV25728", con = con)
  expect_true(r2$ok)
  expect_true(DBI::dbIsValid(con))
})

# ---- 2. Mission not in BioChem ------------------------------------------------------

test_that("a mission that is not in BioChem yet", {
  skip_if_no_bc_pkgs()
  bc <- local_fake_biochem()
  r <- biochem_check("DY18402", "18DL24402")
  expect_true(r$ok)
  expect_equal(nrow(r$loads), 0)
  expect_equal(nrow(r$qc_wide), 0)
  expect_match(r$summary_text, "no records for DY18402 in BioChem yet; 0 points for 18DL24402", fixed = TRUE)
  expect_match(render(biochem_result_ui(r)), "No records for DY18402 in BioChem yet", fixed = TRUE)
})

# ---- 3. Blank descriptor -----------------------------------------------------------

test_that("a blank descriptor skips the QC query with a message", {
  skip_if_no_bc_pkgs()
  bc <- local_fake_biochem()
  for (d in list("", NA, NULL, "  ")) {
    r <- biochem_check("EN728", d)
    expect_true(r$ok, label = deparse(d))
    expect_equal(nrow(r$loads), 2)
    expect_null(r$qc)
    expect_null(r$qc_wide)
    expect_true(any(grepl("QC-code check was skipped", r$messages)))
  }
  expect_match(r$summary_text, "QC not checked")
  html <- render(biochem_result_ui(r))
  expect_match(html, "was skipped")
  expect_length(gregexpr("<table", html)[[1]], 1)
})

# ---- 4. Invalid characters ------------------------------------------------------------

test_that("values with unsafe characters never reach SQL", {
  skip_if_no_bc_pkgs()
  bc <- local_fake_biochem()
  r <- biochem_check("EN728' OR '1'='1", "32EV25728")
  expect_false(r$ok)
  expect_match(r$error, "characters")
  expect_null(r$loads)
  r <- biochem_check("EN728", "32EV25728; DROP TABLE x")
  expect_true(r$ok)
  expect_null(r$qc)
  expect_true(any(grepl("invalid characters", r$messages)))
  for (m in c("EN 728", "EN728;", "EN\"728")) expect_false(biochem_check(m, "32EV25728")$ok, label = m)
  r <- biochem_check("", "32EV25728")
  expect_false(r$ok)
  expect_match(r$error, "No mission name")
  html <- render(biochem_result_ui(r))
  expect_match(html, "BioChem check failed")
  expect_false(grepl("Save as note", html))
})

# ---- 5. Connection failures ----------------------------------------------------------------

test_that("connection failures give friendly messages with the next step", {
  skip_if_no_bc_pkgs()
  bc <- local_fake_biochem()
  Sys.setenv(BC_TEST_FAIL = "[unixODBC][Driver Manager]Data source name not found and no default driver specified")
  r <- biochem_check("EN728", "32EV25728")
  expect_false(r$ok)
  expect_match(r$error, "No BioChem ODBC data source")
  expect_match(r$error, "Ask Emily")
  Sys.setenv(BC_TEST_FAIL = "ORA-01017: invalid username/password; logon denied")
  r <- biochem_check("EN728", "32EV25728")
  expect_false(r$ok)
  expect_match(r$error, "rejected the login")
  expect_match(r$detail, "ORA-01017")
  Sys.setenv(BC_TEST_FAIL = "ORA-12170: TNS:Connect timeout occurred")
  r <- biochem_check("EN728", "32EV25728")
  expect_false(r$ok)
  expect_match(r$error, "network or timeout")
  Sys.setenv(BC_TEST_FAIL = "something odd")
  r <- biochem_check("EN728", "32EV25728")
  expect_false(r$ok)
  expect_match(r$error, "Ask Emily to set up")
  html <- render(biochem_result_ui(r, "EN728"))
  expect_match(html, "BioChem check failed")
  expect_match(html, "something odd")
})

test_that("a broken connection hook gives friendly messages", {
  skip_if_no_bc_pkgs()
  bc <- local_fake_biochem()
  writeLines("biochem_connect_custom <- function( {", bc$cfg)
  r <- biochem_check("EN728", "32EV25728")
  expect_false(r$ok)
  expect_match(r$error, "has an error")
  writeLines("x <- 1", bc$cfg)
  r <- biochem_check("EN728", "32EV25728")
  expect_false(r$ok)
  expect_match(r$error, "does not define")
  writeLines("biochem_connect_custom <- function() 'not a connection'", bc$cfg)
  r <- biochem_check("EN728", "32EV25728")
  expect_false(r$ok)
  expect_match(r$error, "did not return")
})

test_that("missing tables after connecting: friendly, connection still closed", {
  skip_if_no_bc_pkgs()
  bc <- local_fake_biochem()
  writeLines(c("biochem_connect_custom <- function() {",
               "  con <- DBI::dbConnect(RSQLite::SQLite(), ':memory:')",
               "  assign('last_con', con, envir = .GlobalEnv); con }"), bc$cfg)
  r <- biochem_check("EN728", "32EV25728")
  expect_false(r$ok)
  expect_match(r$error, "cannot see the BioChem tables")
  expect_false(DBI::dbIsValid(last_con()))
})

# ---- 6. Missing packages (simulated) ------------------------------------------------------

test_that("missing driver packages give a clear message", {
  skip_if_no_bc_pkgs()
  bc <- local_fake_biochem()
  unlink(bc$cfg)                                  # no custom hook
  real_has <- .bc_has_pkg
  .bc_has_pkg <- function(pkg) if (pkg %in% c("odbc", "ROracle")) FALSE else real_has(pkg)
  r <- biochem_check("EN728", "32EV25728")
  expect_false(r$ok)
  expect_match(r$error, "Neither ROracle nor odbc")
  expect_match(r$error, "Oracle client")
  expect_match(r$error, "setup_lib.R", fixed = TRUE)
  expect_false(r$needs_login)
  .bc_has_pkg <- function(pkg) if (pkg == "DBI") FALSE else real_has(pkg)
  r <- biochem_check("EN728", "32EV25728")
  expect_false(r$ok)
  expect_match(r$error, "'DBI' is not installed", fixed = TRUE)
  .bc_has_pkg <- real_has
  if (!requireNamespace("odbc", quietly = TRUE) && !requireNamespace("ROracle", quietly = TRUE)) {
    r <- biochem_check("EN728", "32EV25728")
    expect_false(r$ok)
    expect_match(r$error, "Neither ROracle")
  }
})

test_that("no tracker root: still returns ok = FALSE cleanly", {
  skip_if_no_bc_pkgs()
  bc <- local_fake_biochem()
  unlink(bc$cfg)
  Sys.setenv(TRACKER_ROOT = "")
  r <- biochem_check("EN728", "32EV25728")
  expect_false(r$ok)
  expect_true(nzchar(r$error))
})

# ---- 7. ROracle path (mocked driver) ---------------------------------------------------------

# Install the mocked ROracle connector into the test env; returns a getter for the calls.
mock_oracle <- function(bc, env = parent.frame()) {
  calls <- list()
  real_has <- get(".bc_has_pkg", envir = env)
  assign(".bc_has_pkg", function(pkg) if (pkg == "ROracle") TRUE else if (pkg == "odbc") FALSE else real_has(pkg),
         envir = env)
  assign(".bc_dbconnect_oracle", function(user, password, dbname) {
    calls[[length(calls) + 1]] <<- list(user = user, password = password, dbname = dbname)
    if (password != "Right#Pass1") {
      stop("ORA-01017: invalid username/password; logon denied (user ", user, ", password ", password, ")")
    }
    con <- DBI::dbConnect(RSQLite::SQLite(), bc$main_db)
    DBI::dbExecute(con, paste0("ATTACH DATABASE '", bc$bc_db, "' AS biochem"))
    assign("last_con", con, envir = .GlobalEnv)
    con
  }, envir = env)
  list(calls = function() calls, real_has = real_has)
}

test_that("ROracle: no saved creds -> login form", {
  skip_if_no_bc_pkgs()
  bc <- local_fake_biochem()
  unlink(bc$cfg)
  m <- mock_oracle(bc)
  expect_false(biochem_has_saved_creds())
  r <- biochem_check("EN728", "32EV25728")
  expect_false(r$ok)
  expect_true(r$needs_login)
  expect_match(r$error, "No saved BioChem login")
  expect_match(r$error, bc$desk, fixed = TRUE)
  expect_length(m$calls(), 0)
  html <- render(biochem_result_ui(r, prefill_user = "ogradye"))
  for (p in c("id=\"bc_user\"", "id=\"bc_pass\"", "type=\"password\"", "id=\"bc_login_go\"", "action-button",
              "value=\"ogradye\"", "Connect and check")) expect_match(html, p, fixed = TRUE)
})

test_that("ROracle: creds file search order, BIOCHEM_TNS, explicit creds", {
  skip_if_no_bc_pkgs()
  bc <- local_fake_biochem()
  unlink(bc$cfg)
  m <- mock_oracle(bc)
  last <- function() m$calls()[[length(m$calls())]]
  # ~/biochem_creds.R (last fallback)
  write_creds(bc$homef)
  expect_true(biochem_has_saved_creds())
  r <- biochem_check("EN728", "32EV25728")
  expect_true(r$ok)
  expect_identical(last()$dbname, "PTRAN")
  expect_identical(last()$user, "ogradye")
  expect_false(DBI::dbIsValid(last_con()))
  expect_false(exists("biochem.password", envir = .GlobalEnv, inherits = FALSE))
  expect_false(exists("biochem.user", envir = .GlobalEnv, inherits = FALSE))
  # Desktop beats ~
  write_creds(bc$desk, user = "desktopuser")
  expect_true(biochem_check("EN728", "32EV25728")$ok)
  expect_identical(last()$user, "desktopuser")
  # BIOCHEM_CREDS beats both; BIOCHEM_TNS honoured
  write_creds(bc$alt, user = "envuser")
  Sys.setenv(BIOCHEM_CREDS = bc$alt, BIOCHEM_TNS = "OTHERDB")
  expect_true(biochem_check("EN728", "32EV25728")$ok)
  expect_identical(last()$user, "envuser")
  expect_identical(last()$dbname, "OTHERDB")
  Sys.unsetenv("BIOCHEM_TNS")
  # explicit creds override the file
  expect_true(biochem_check("EN728", "32EV25728", user = "typeduser", password = "Right#Pass1")$ok)
  expect_identical(last()$user, "typeduser")
})

test_that("ROracle: a wrong password is scrubbed everywhere", {
  skip_if_no_bc_pkgs()
  bc <- local_fake_biochem()
  unlink(bc$cfg)
  m <- mock_oracle(bc)
  out <- capture.output(r <- biochem_check("EN728", "32EV25728", user = "typeduser", password = "S3cret!xyz"),
                        type = "output")
  expect_false(r$ok)
  expect_true(r$needs_login)
  expect_match(r$error, "rejected the login")
  expect_match(r$detail, "ORA-01017")
  dump <- paste(c(out, capture.output(str(r)), r$error, r$detail, render(biochem_result_ui(r))), collapse = "\n")
  expect_false(grepl("S3cret!xyz", dump, fixed = TRUE))
  expect_match(r$detail, "****", fixed = TRUE)
  expect_match(render(biochem_result_ui(r)), "bc_login_go")
  # from a creds file, too
  write_creds(bc$alt, user = "envuser", pw = "FileBad#99")
  Sys.setenv(BIOCHEM_CREDS = bc$alt)
  r <- biochem_check("EN728", "32EV25728")
  expect_false(r$ok)
  expect_true(r$needs_login)
  expect_false(grepl("FileBad#99", paste(r$error, r$detail), fixed = TRUE))
})

test_that("ROracle: broken or incomplete creds files", {
  skip_if_no_bc_pkgs()
  bc <- local_fake_biochem()
  unlink(bc$cfg)
  m <- mock_oracle(bc)
  Sys.setenv(BIOCHEM_CREDS = bc$alt)
  writeLines(c("biochem.user <- \"envuser\"", "biochem.password <- \"Leak#Me\" +"), bc$alt)
  r <- biochem_check("EN728", "32EV25728")
  expect_false(r$ok)
  expect_true(r$needs_login)
  expect_match(r$error, "could not be read")
  expect_false(grepl("Leak#Me", paste(r$error, r$detail), fixed = TRUE))
  writeLines("biochem.user <- \"envuser\"", bc$alt)
  r <- biochem_check("EN728", "32EV25728")
  expect_false(r$ok)
  expect_true(r$needs_login)
  expect_match(r$error, "does not set both")
  expect_match(r$error, bc$alt, fixed = TRUE)
})

test_that("the custom hook counts as saved creds and wins over ROracle", {
  skip_if_no_bc_pkgs()
  bc <- local_fake_biochem()
  m <- mock_oracle(bc)
  expect_true(biochem_has_saved_creds())
  r <- biochem_check("EN728", "32EV25728")
  expect_true(r$ok)
  expect_length(m$calls(), 0)
})

test_that("ODBC fallback: typed creds, default DSN, scrubbed failure; BIOCHEM_DSN without creds", {
  skip_if_no_bc_pkgs()
  bc <- local_fake_biochem()
  unlink(bc$cfg)
  real_has <- .bc_has_pkg
  .bc_has_pkg <- function(pkg) if (pkg == "ROracle") FALSE else if (pkg == "odbc") TRUE else real_has(pkg)
  odbc_calls <- list()
  .bc_dbconnect_odbc <- function(dsn, uid = "", pwd = "") {
    odbc_calls[[length(odbc_calls) + 1]] <<- list(dsn = dsn, uid = uid)
    stop("[Oracle][ODBC][Ora]ORA-01017: invalid username/password; logon denied PWD=", pwd)
  }
  r <- biochem_check("EN728", "32EV25728", user = "typeduser", password = "Odbc#Pw")
  expect_length(odbc_calls, 1)
  expect_identical(odbc_calls[[1]]$uid, "typeduser")
  expect_identical(odbc_calls[[1]]$dsn, "BIOCHEM")
  expect_false(r$ok)
  expect_true(r$needs_login)
  expect_false(grepl("Odbc#Pw", paste(r$error, r$detail), fixed = TRUE))
  # ROracle installed, no creds, BIOCHEM_DSN set -> tries ODBC instead of asking
  .bc_has_pkg <- function(pkg) if (pkg %in% c("ROracle", "odbc")) TRUE else real_has(pkg)
  Sys.setenv(BIOCHEM_DSN = "MYDSN")
  r <- biochem_check("EN728", "32EV25728")
  expect_length(odbc_calls, 2)
  expect_identical(odbc_calls[[2]]$dsn, "MYDSN")
})

test_that("biochem_login_ui on its own", {
  skip_if_no_bc_pkgs()
  root <- local_tracker()
  html <- render(biochem_login_ui("me", message = "Login failed, try again."))
  expect_match(html, "Login failed, try again.", fixed = TRUE)
  expect_match(html, "value=\"me\"", fixed = TRUE)
  expect_match(html, "id=\"bc_pass\" type=\"password\" class=\"form-control\" value=\"\"", fixed = TRUE)
})

# ---- 8. Source files are ASCII-only ------------------------------------------------------

test_that("biochem.R and the connection template are ASCII-only", {
  root <- local_tracker()
  for (f in c(file.path(root, "app", "R", "biochem.R"), file.path(root, "config", "biochem_connection.R.example"))) {
    txt <- readLines(f, warn = FALSE)
    expect_false(any(grepl("[^\x01-\x7f]", txt, perl = TRUE)), label = basename(f))
  }
})
