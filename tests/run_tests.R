# run_tests.R -- run the OESD DMTrack test suite.
#
# From the tracker folder (Windows or Linux):
#   Rscript tests/run_tests.R              # whole suite
#   Rscript tests/run_tests.R core         # only test files whose name matches "core"
#
# Exits with status 1 if any test fails or errors, 0 otherwise.
# Tests never touch the real log/ folder: each test works on a temp copy.

if (!requireNamespace("testthat", quietly = TRUE)) {
  message("The 'testthat' package is needed: install.packages('testthat')")
  quit(save = "no", status = 2)
}

# Locate tests/ from this script's path (falls back to the working directory).
script <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE))
tests_dir <- if (length(script) == 1) dirname(normalizePath(script, winslash = "/", mustWork = FALSE)) else
  normalizePath(if (dir.exists("tests")) "tests" else ".", winslash = "/")
root <- dirname(tests_dir)
lib <- file.path(root, "lib")
if (dir.exists(lib)) .libPaths(c(lib, .libPaths()))   # packages shipped on the share

# Keep a launched app alive when the last browser tab closes (app.R auto-shutdown).
Sys.setenv(TRACKER_KEEP_RUNNING = "1")
# Subprocess / app tests use skip_on_cran(); this suite is never run on CRAN.
if (!nzchar(Sys.getenv("NOT_CRAN"))) Sys.setenv(NOT_CRAN = "true")
# UTF-8 text handling as on Windows R >= 4.2.
if (.Platform$OS.type != "windows" && !isTRUE(l10n_info()[["UTF-8"]])) {
  for (loc in c("C.UTF-8", "C.utf8", "en_US.UTF-8")) {
    if (nzchar(suppressWarnings(Sys.setlocale("LC_CTYPE", loc)))) break
  }
}

# Byte-compiling every closure the app defines per test session costs more than
# it saves in these short runs.
invisible(compiler::enableJIT(0))
Sys.setenv(R_ENABLE_JIT = "0")   # same for Rscript subprocesses (import, app smoke test)

filter <- commandArgs(trailingOnly = TRUE)
filter <- if (length(filter)) filter[1] else NULL

t0 <- Sys.time()
res <- testthat::test_dir(
  file.path(tests_dir, "testthat"),
  filter = filter,
  reporter = testthat::SummaryReporter$new(show_praise = FALSE),
  stop_on_failure = FALSE,
  load_package = "none"
)
df <- as.data.frame(res)
elapsed <- as.numeric(difftime(Sys.time(), t0, units = "secs"))
n_fail <- sum(df$failed) + sum(df$error)
cat(sprintf("\n%d test files, %d tests, %d expectations, %d failed, %d skipped, %.1f s\n",
            length(unique(df$file)), nrow(df), sum(df$nb), n_fail, sum(df$skipped), elapsed))
quit(save = "no", status = if (n_fail > 0) 1 else 0)
