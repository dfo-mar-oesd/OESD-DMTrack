# helper-setup.R -- shared test harness for OESD DMTrack (loaded by testthat
# before every test file).
#
# Every test works on a throw-away copy of the tracker: local_tracker() copies
# config/ and app/ (never log/) into a temp folder, optionally adds the
# hand-written fixture logs from tests/fixtures/log, sets TRACKER_ROOT, sources
# app/R/core.R, status_page.R and biochem.R from the copy into the calling test's
# environment, and removes everything again when the test ends (testthat::defer,
# no withr).

# Real tracker folder (tests/testthat -> tracker root).
TRACKER_SRC <- normalizePath(file.path(testthat::test_path(), "..", ".."), winslash = "/", mustWork = TRUE)
FIXTURES <- file.path(TRACKER_SRC, "tests", "fixtures")

# Run `expr` when `envir` (a test or function frame) ends, last-in first-out.
# Uses defer() when this testthat has it (>= 3.2.2), else the base R
# on.exit() trick (no withr).
defer <- function(expr, envir = parent.frame()) {
  if ("defer" %in% getNamespaceExports("testthat")) {
    return(getExportedValue("testthat", "defer")(expr, envir = envir))
  }
  thunk <- as.call(list(function() expr))
  do.call(base::on.exit, list(thunk, TRUE, FALSE), envir = envir)
  invisible(NULL)
}

# Set (or unset, when value is NA) environment variables until `env` ends.
local_envvar <- function(..., env = parent.frame()) {
  new <- list(...)
  old <- Sys.getenv(names(new), unset = NA, names = TRUE)
  for (nm in names(new)) {
    if (is.na(new[[nm]])) Sys.unsetenv(nm) else do.call(Sys.setenv, setNames(list(new[[nm]]), nm))
  }
  defer({
    for (nm in names(old)) {
      if (is.na(old[[nm]])) Sys.unsetenv(nm) else do.call(Sys.setenv, setNames(list(old[[nm]]), nm))
    }
  }, envir = env)
  invisible(old)
}

# Copy one folder (recursively) into `to`.
copy_dir <- function(from, to) {
  if (!dir.exists(from)) return(invisible(FALSE))
  ok <- file.copy(from, to, recursive = TRUE, copy.date = TRUE)
  if (!isTRUE(all(ok))) stop("Could not copy ", from, " to ", to)
  invisible(TRUE)
}

#' Create a temporary tracker root for one test.
#' fixtures: copy tests/fixtures/log/* into <root>/log.
#' import:   also copy import/import_legacy.R and put the fixture TSV at
#'           <root>/import/legacy_qc_tracking.tsv.
#' code:     source core.R, status_page.R and biochem.R (from the copy) into `env`.
#' log_dir:  create an empty log/ folder (FALSE = no log folder at all).
local_tracker <- function(fixtures = FALSE, import = FALSE, code = TRUE, log_dir = TRUE,
                          env = parent.frame()) {
  root <- tempfile("dmtrack_")
  dir.create(root)
  root <- normalizePath(root, winslash = "/")
  copy_dir(file.path(TRACKER_SRC, "config"), root)
  copy_dir(file.path(TRACKER_SRC, "app"), root)
  # A real connection hook must never be used by the tests.
  unlink(file.path(root, "config", "biochem_connection.R"))
  if (log_dir || fixtures) dir.create(file.path(root, "log"))
  if (fixtures) {
    fx <- list.files(file.path(FIXTURES, "log"), full.names = TRUE)
    stopifnot(all(file.copy(fx, file.path(root, "log"))))
  }
  if (import) {
    dir.create(file.path(root, "import"))
    file.copy(file.path(TRACKER_SRC, "import", "import_legacy.R"), file.path(root, "import"))
    file.copy(file.path(FIXTURES, "legacy_sample.tsv"),
              file.path(root, "import", "legacy_qc_tracking.tsv"))
  }
  local_envvar(TRACKER_ROOT = root, env = env)
  if (code) source_tracker_code(root, env)
  defer(unlink(root, recursive = TRUE, force = TRUE), envir = env)
  root
}

#' Source the shared R files of a tracker copy into env.
source_tracker_code <- function(root, env) {
  for (f in c("core.R", "status_page.R", "biochem.R")) {
    p <- file.path(root, "app", "R", f)
    if (file.exists(p)) source(p, local = env, encoding = "UTF-8")
  }
  invisible(env)
}

# ---- Small helpers used across test files ------------------------------------

log_path <- function(root, kind, user, ext = "log") file.path(root, "log", sprintf("%s_%s.%s", kind, user, ext))

# Raw bytes / lines of a file.
read_bytes <- function(f) readBin(f, "raw", file.size(f))
read_utf8 <- function(f) {
  x <- readLines(f, encoding = "UTF-8", warn = FALSE)
  Encoding(x) <- "UTF-8"
  x
}

# Append raw text (no newline added) to a file -- used to simulate damage.
append_raw <- function(f, text) {
  con <- file(f, open = "ab")
  on.exit(close(con))
  writeBin(charToRaw(enc2utf8(text)), con)
}

# ISO timestamp n seconds from now (UTC).
ts_in <- function(secs) format(Sys.time() + secs, "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
ts_num <- function(ts) as.numeric(as.POSIXct(ts, format = "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"))

# Shortcut: state + config of a root (run in the env where core.R was sourced).
load_all <- function(root, env = parent.frame()) {
  state <- get("read_all_logs", envir = env)(root)
  config <- get("read_config", envir = env)(root)
  list(state = state, config = config)
}

# One status lookup from a status_table.
st_get <- function(st, mission, dataset, step_id, batch = NULL) {
  r <- st[st$mission == mission & st$dataset == dataset & st$step_id == step_id, , drop = FALSE]
  if (!is.null(batch)) r <- r[r$batch == batch, , drop = FALSE]
  r$status
}

# Minimal mission + dataset definition in a root (uses the sourced core.R).
add_mission <- function(root, mission, program, year = 2026, datasets = c("CTD", "Bottle"),
                        has_carbonate = FALSE, batches = "", descriptor = "", user = "tester",
                        env = parent.frame()) {
  get("append_mission", envir = env)(root, user, mission, descriptor, year, program,
                                     has_carbonate = has_carbonate, ts = "2026-01-01T00:00:00Z")
  get("append_dataset", envir = env)(root, user, mission, datasets, batches = batches,
                                     ts = "2026-01-01T00:00:00Z")
  invisible(mission)
}

# Skip helper for subprocess tests.
rscript_bin <- function() {
  exe <- if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript"
  file.path(R.home("bin"), exe)
}

# Mark a test that documents a verified bug. It is skipped so the suite stays
# green; set DMTRACK_RUN_KNOWN_BUGS=1 to run (and see) the failing assertions.
skip_known_bug <- function(msg) {
  if (!identical(Sys.getenv("DMTRACK_RUN_KNOWN_BUGS"), "1")) testthat::skip(paste("KNOWN BUG:", msg))
}
