# OESD DMTrack -- Data Management Tracker, Ocean Ecosystem Science Division
#
# Started by "OESD DMTrack.bat" (shiny::runApp on this folder). All data lives
# in ../log/*.log (append-only CSV, one set of files per user) and
# ../config/*.csv. Specs: ../docs/SPEC*.md; frozen API: ../docs/API.md.
#
# Code layout (see also README "Code layout"):
#   R/core.R           shared library: read/derive/write logs (also used by import/)
#   R/status_page.R    OESD_DM_Status.html, OESD_DM_Missions_Detail.csv,
#                      OESD_DM_AZMP_Reporting.csv (names: STATUS_*_FILE);
#                      also ISSUE_REPORT_URL ("Report an issue" form)
#   R/biochem.R        on-demand BioChem check (optional)
#   R/app_helpers.R    small app helpers
#   R/app_lifecycle.R  stop R when the last browser tab closes
#   R/ui.R             page layout (tabs)
#   server/*.R         server code, evaluated inside server() in the order of
#                      SERVER_FILES; each file only uses what earlier files
#                      define (server_core.R first). Cross-tab calls go through
#                      reporting_hooks (server_core.R), not file order.
#   www/               dmtrack.css, dmtrack.js (expand-in-place, chip clicks)

library(shiny)
library(bslib)
library(DT)

source(file.path("R", "core.R"), local = FALSE)
source(file.path("R", "status_page.R"), local = FALSE)
if (file.exists(file.path("R", "biochem.R"))) source(file.path("R", "biochem.R"), local = FALSE)

options(shiny.sanitize.errors = TRUE)

ROOT <- tracker_root()
USER <- current_user()
CONFIG <- tryCatch(read_config(ROOT), error = function(e) e)
CONFIG_OK <- !inherits(CONFIG, "error")
REP_CFG <- if (CONFIG_OK) tryCatch(read_reporting_config(ROOT), error = function(e) NULL) else NULL
POLL_MS <- 10000          # how often to check the log files for others' changes
REBUILD_DELAY_S <- 30     # the status page is rebuilt at most this often
# Cache-buster for www/ files: changes whenever their content changes.
ASSET_VERSION <- paste(substr(tools::md5sum(file.path("www", c("dmtrack.js", "dmtrack.css"))), 1, 8),
                       collapse = "")
year_now <- as.integer(format(Sys.Date(), "%Y"))

# App-only code is sourced into this file's environment (local = TRUE), next
# to the globals above that it uses.
source(file.path("R", "app_helpers.R"), local = TRUE)
source(file.path("R", "app_lifecycle.R"), local = TRUE)
source(file.path("R", "ui.R"), local = TRUE)

# Server code is split by concern but runs in ONE environment per session (so
# the parts share reactives, and testServer() sees them all). The files are
# parsed once here and evaluated inside server().
SERVER_FILES <- file.path("server", c("server_core.R", "server_summary.R", "server_biochem.R",
                                      "server_edit.R", "server_reporting.R", "server_pages.R"))
SERVER_CODE <- lapply(SERVER_FILES, function(f) parse(f, keep.source = TRUE, encoding = "UTF-8"))

server <- function(input, output, session) {
  session_opened()
  if (!CONFIG_OK) {
    session$onSessionEnded(shutdown_when_last_tab_closes)
    return(invisible())
  }
  env <- environment()
  for (code in SERVER_CODE) for (e in code) eval(e, envir = env)
}

shinyApp(ui, server)
