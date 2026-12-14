# server/server_core.R -- data, status-page rebuild, save helpers
#
# Evaluated inside server() (see app.R), so everything defined here lives in
# the session's server environment and is visible to testServer().

# -- Data: re-read logs when any log file changes (or after our own saves) --
refresh <- reactiveVal(0)
log_signature <- function() {
  f <- log_files(ROOT)
  if (!length(f)) return("")
  i <- file.info(f)
  paste(basename(f), as.numeric(i$mtime), i$size, collapse = "|")
}
log_poll <- reactivePoll(POLL_MS, session, checkFunc = log_signature, valueFunc = log_signature)

empty_logs <- function() {
  list(missions = latest(empty_df(LOG_COLUMNS$missions), "mission"),
       missions_all = empty_df(LOG_COLUMNS$missions),
       datasets = empty_df(LOG_COLUMNS$datasets), events = empty_df(LOG_COLUMNS$events),
       problems = data.frame(file = character(0), bad_lines = integer(0)))
}
state <- reactive({
  log_poll(); refresh()
  tryCatch(read_all_logs(ROOT), error = function(e) {
    showNotification(paste("Could not read the log files:", conditionMessage(e)), type = "error")
    empty_logs()
  })
})

# Derived tables are recomputed only for missions that changed.
last_derived <- NULL
derived <- reactive({
  d <- derive_tables(state(), CONFIG, last_derived)
  last_derived <<- d
  d
})
st <- reactive(derived()$st)
grid <- reactive(derived()$grid)
summ <- reactive(derived()$summary)

# -- status page + CSV exports (STATUS_*_FILE): throttled rebuild, never blocks a click --
rebuild_pending <- FALSE
do_rebuild <- function(notify = FALSE) {
  rebuild_pending <<- FALSE
  last_rebuild <<- Sys.time()
  tryCatch({
    s <- read_all_logs(ROOT)
    d <- derive_tables(s, CONFIG, last_derived)
    res <- write_status_page(ROOT, d$grid, CONFIG, d$summary, d$st, s)
    if (!res$csv_ok) {
      showNotification(paste("A CSV export could not be updated (is it open in Excel?).", res$csv_error),
                       type = "warning", session = session)
    }
    if (notify) showNotification(sprintf("Status page (%s, %s, %s) rebuilt.", STATUS_HTML_FILE, STATUS_CSV_FILE,
                                         REPORTING_CSV_FILE), type = "message",
                                 session = session)
  }, error = function(e) {
    try(showNotification(paste("The status page could not be updated:", conditionMessage(e)),
                         type = "warning", session = session), silent = TRUE)
  })
}
# Leading and trailing edge: if no rebuild ran in the last 30 s, rebuild
# right after this response is sent; otherwise once, 30 s after the last
# rebuild. So closing the window loses at most ~30 s of changes in
# the status page (the logs themselves are always complete).
last_rebuild <- as.POSIXct(0, origin = "1970-01-01")
schedule_rebuild <- function() {
  if (rebuild_pending) return(invisible())
  rebuild_pending <<- TRUE
  since <- as.numeric(difftime(Sys.time(), last_rebuild, units = "secs"))
  delay <- if (since >= REBUILD_DELAY_S) 0.05 else REBUILD_DELAY_S - since
  later::later(function() if (rebuild_pending) do_rebuild(), delay)
}
session$onSessionEnded(function() {
  if (rebuild_pending) do_rebuild()
  shutdown_when_last_tab_closes()
})

# Run a write; on success refresh data, schedule a status rebuild and confirm.
save_and_confirm <- function(write_fn, success_msg) {
  ok <- tryCatch({ write_fn(); TRUE }, error = function(e) {
    showNotification(paste("Sorry, nothing was saved.", friendly_error(e)), type = "error",
                     duration = 15)
    FALSE
  })
  if (!ok) return(FALSE)
  refresh(refresh() + 1)
  schedule_rebuild()
  if (!is.null(success_msg)) showNotification(success_msg, type = "message")
  TRUE
}
warn <- function(msg) showNotification(msg, type = "warning")

# Remembers what a form was last filled for, so background refreshes don't
# overwrite what the user is typing.
last_key <- new.env()
key_changed <- function(name, key) {
  key <- paste(key, collapse = KEY_SEP)
  changed <- !identical(last_key[[name]], key)
  last_key[[name]] <- key
  changed
}

observeEvent(state(), once = TRUE, {
  pr <- state()$problems
  if (NROW(pr) && sum(pr$bad_lines) > 0) {
    showNotification(sprintf("%d damaged line(s) in the log files were skipped. See the About tab.",
                             sum(pr$bad_lines)), type = "warning", duration = 20)
  }
})

# Hooks into the AZMP Reporting tab, used by the shared click/undo/button
# handlers in server_summary.R. They are looked up when an event fires, so the
# order of the server files does not matter. server_reporting.R registers the
# real functions; without config/reporting_products.csv they stay no-ops.
reporting_hooks <- new.env(parent = emptyenv())
reporting_hooks$push_detail <- function(product, s = NULL, year = NULL) invisible()   # refresh a product's detail
reporting_hooks$act <- function(a) invisible()                                       # detail button (rall/redit/rhistory)
