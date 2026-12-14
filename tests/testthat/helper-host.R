# Log file names include the PC name (log_host()). The existing tests expect
# the classic single-user names (e.g. events_zed.log), so switch the host part
# off for the suite; test-log-hosts.R sets TRACKER_HOST itself.
Sys.setenv(TRACKER_HOST = "none")
