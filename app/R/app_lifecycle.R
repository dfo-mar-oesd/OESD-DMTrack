# app_lifecycle.R -- stop R when the last browser tab closes
#
# When launched from "OESD DMTrack.bat", stop R once the last browser tab has
# closed, so colleagues aren't left with an orphaned console window. The 60 s
# grace period lets a page refresh, a laptop waking from sleep or a brief
# network drop reconnect without stopping R. Not active in
# interactive sessions (RStudio) or when TRACKER_KEEP_RUNNING is set.
# server() counts sessions in; each session's onSessionEnded calls
# shutdown_when_last_tab_closes().

SHUTDOWN_GRACE_S <- 60
.open_sessions <- 0L
.auto_shutdown <- function() !interactive() && !nzchar(Sys.getenv("TRACKER_KEEP_RUNNING"))

session_opened <- function() {
  if (.auto_shutdown()) .open_sessions <<- .open_sessions + 1L
  invisible()
}

shutdown_when_last_tab_closes <- function() {
  if (!.auto_shutdown()) return(invisible())
  .open_sessions <<- max(0L, .open_sessions - 1L)
  later::later(function() if (.open_sessions <= 0L) shiny::stopApp(), delay = SHUTDOWN_GRACE_S)
}
