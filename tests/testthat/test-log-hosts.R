# Log file names include the PC name, so one login on two PCs never appends to
# the same file on the share. The `user` column stays the login only.

test_that("log_file_name() adds the cleaned host, except for 'none' and the import user", {
  root <- local_tracker()
  local_envvar(TRACKER_HOST = "BIO-PC123.dfo-mpo.gc.ca")
  expect_identical(log_host(), "bio-pc123")
  expect_identical(log_file_name("events", "Emily OGrady"), "events_emily_ogrady__bio-pc123.log")
  expect_identical(log_file_name("missions", "import"), "missions_import.log")
  local_envvar(TRACKER_HOST = "none")
  expect_identical(log_host(), "")
  expect_identical(log_file_name("events", "zed"), "events_zed.log")
})

test_that("log_host() falls back to COMPUTERNAME, then the node name", {
  root <- local_tracker()
  local_envvar(TRACKER_HOST = NA, COMPUTERNAME = "LAPTOP-7")
  expect_identical(log_host(), "laptop-7")
  local_envvar(COMPUTERNAME = NA)
  expect_true(nzchar(log_host()))
})

test_that("the same user on two PCs writes two files and both are read", {
  root <- local_tracker()
  local_envvar(TRACKER_HOST = "desk-pc")
  append_event(root, "emily", "JC1", "Bottle", "", "received", "Done", ts = "2026-01-01T00:00:01Z")
  local_envvar(TRACKER_HOST = "laptop")
  append_event(root, "emily", "JC1", "Bottle", "", "dm_qc", "In progress", ts = "2026-01-01T00:00:02Z")
  files <- sort(basename(log_files(root, "events")))
  expect_identical(files, c("events_emily__desk-pc.log", "events_emily__laptop.log"))
  s <- read_all_logs(root)
  expect_setequal(s$events$step_id, c("received", "dm_qc"))
  expect_identical(unique(s$events$user), "emily")
  expect_identical(nrow(s$problems), 0L)
})

test_that("old single-user files and host files for the same user are read together", {
  root <- local_tracker()
  local_envvar(TRACKER_HOST = "none")
  append_event(root, "emily", "JC1", "Bottle", "", "received", "Done", ts = "2026-01-01T00:00:01Z")
  local_envvar(TRACKER_HOST = "desk-pc")
  append_event(root, "emily", "JC1", "Bottle", "", "received", "In progress")
  expect_setequal(basename(log_files(root, "events")), c("events_emily.log", "events_emily__desk-pc.log"))
  s <- read_all_logs(root)
  expect_equal(nrow(s$events), 2)
  # The new row sorts after the old one, so it wins.
  last <- latest(s$events, c("mission", "dataset", "batch", "step_id"))
  expect_identical(last$status, "In progress")
})

test_that("the import user keeps its classic file names whatever the host", {
  root <- local_tracker()
  local_envvar(TRACKER_HOST = "desk-pc")
  append_mission(root, "import", "JC1", "18JC26001", 2026, "AZMP", ts = "2026-01-01T00:00:00Z")
  expect_true(file.exists(file.path(root, "log", "missions_import.log")))
})
