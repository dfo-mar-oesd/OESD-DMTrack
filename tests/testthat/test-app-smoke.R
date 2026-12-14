# Smoke test: the app starts headless (Rscript + shiny::runApp) on a free port
# against a temp root and serves the page. Then the process is killed.

free_port <- function() {
  if (requireNamespace("httpuv", quietly = TRUE)) return(httpuv::randomPort())
  sample(20000:40000, 1)
}

test_that("the app starts and GET / returns 200 with the app title", {
  skip_on_cran()
  for (p in c("shiny", "bslib", "DT", "curl")) skip_if_not_installed(p)
  root <- local_tracker(fixtures = TRUE, code = FALSE)
  local_envvar(TRACKER_KEEP_RUNNING = "1", USERNAME = "smoketest")
  port <- free_port()
  pidfile <- file.path(root, "app.pid")
  logfile <- file.path(root, "app.log")
  script <- file.path(root, "run_app.R")
  writeLines(c(
    sprintf("writeLines(as.character(Sys.getpid()), %s)", deparse(pidfile)),
    sprintf("shiny::runApp(%s, port = %d, host = '127.0.0.1', launch.browser = FALSE)",
            deparse(file.path(root, "app")), port)
  ), script)
  system2(rscript_bin(), shQuote(script), wait = FALSE, stdout = logfile, stderr = logfile)
  defer({
    if (file.exists(pidfile)) {
      pid <- as.integer(readLines(pidfile, warn = FALSE)[1])
      if (!is.na(pid)) {
        tools::pskill(pid)
        Sys.sleep(0.3)
        tools::pskill(pid, tools::SIGKILL)
      }
    }
  })
  url <- sprintf("http://127.0.0.1:%d/", port)
  res <- NULL
  t0 <- Sys.time()
  while (as.numeric(difftime(Sys.time(), t0, units = "secs")) < 40) {
    res <- tryCatch(curl::curl_fetch_memory(url), error = function(e) NULL)
    if (!is.null(res)) break
    Sys.sleep(0.25)
  }
  log <- if (file.exists(logfile)) paste(readLines(logfile, warn = FALSE), collapse = "\n") else ""
  expect_false(is.null(res), info = log)
  skip_if(is.null(res), "app did not start")
  expect_equal(res$status_code, 200)
  body <- rawToChar(res$content)
  Encoding(body) <- "UTF-8"
  expect_match(body, "<title>OESD DMTrack", fixed = TRUE)
  expect_match(body, "dmtrack.js", fixed = TRUE)
  expect_false(grepl("Error|error in", log), info = log)
  js <- tryCatch(curl::curl_fetch_memory(paste0(url, "dmtrack.js")), error = function(e) NULL)
  expect_equal(js$status_code, 200)
})
