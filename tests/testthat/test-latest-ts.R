# latest-wins reduction and timestamp rules.

test_that("now_utc and format_ts formats", {
  root <- local_tracker()
  expect_match(now_utc(), TS_PATTERN)
  expect_true(grepl(TS_PATTERN, "2026-12-08T00:00:00Z"))
  expect_false(grepl(TS_PATTERN, "2026-12-08 00:00:00"))
  expect_match(format_ts("2026-12-08T15:04:00Z"), "^2026-12-0[78] [0-9]{2}:04$")
  expect_identical(format_ts(c("garbage", "")), c("", ""))
})

test_that("default ts is now (not in the past) for a new mission", {
  root <- local_tracker()
  before <- ts_num(now_utc())
  out <- append_event(root, "emily", "JC1", "Bottle", "", "received", "Done")
  after <- ts_num(now_utc())
  expect_match(out$ts, TS_PATTERN)
  expect_gte(ts_num(out$ts), before)
  expect_lte(ts_num(out$ts), after)
})

test_that("REVIEW B3: default ts sorts after a future-dated row (clock skew) and wins", {
  root <- local_tracker()
  future <- ts_in(600)                       # another PC's clock is 10 min ahead
  append_event(root, "lindsay", "JC1", "Bottle", "", "cchdo", "Accepted", ts = future)
  out <- append_event(root, "emily", "JC1", "Bottle", "", "cchdo", "Not started")
  expect_equal(ts_num(out$ts), ts_num(future) + 1)
  ev <- latest(read_all_logs(root)$events, c("mission", "dataset", "batch", "step_id"))
  expect_identical(ev$status, "Not started")
})

test_that("the +1 s rule only looks at the same mission", {
  root <- local_tracker()
  append_event(root, "lindsay", "OTHER", "Bottle", "", "cchdo", "Accepted", ts = ts_in(3600))
  out <- append_event(root, "emily", "JC1", "Bottle", "", "cchdo", "Submitted")
  expect_lt(ts_num(out$ts), ts_num(now_utc()) + 5)
})

test_that("the +1 s rule applies per log kind for missions and datasets too", {
  root <- local_tracker()
  future <- ts_in(900)
  append_mission(root, "marc", "JC1", "18JC26001", 2026, "AZMP", ts = future)
  m <- append_mission(root, "emily", "JC1", "18JC26001", 2026, "AZMP", active = FALSE)
  expect_equal(ts_num(m$ts), ts_num(future) + 1)
  expect_equal(nrow(read_all_logs(root)$missions), 0)             # the soft delete won
  append_mission(root, "emily", "JC1", "18JC26001", 2026, "AZMP", ts = "2026-01-01T00:00:00Z")
  append_dataset(root, "marc", "JC1", "Bottle", ts = future)
  d <- append_dataset(root, "emily", "JC1", "Bottle", active = FALSE)
  expect_equal(ts_num(d$ts), ts_num(future) + 1)
})

test_that("REVIEW B3: rapid default-ts writes are strictly increasing and the last one wins", {
  root <- local_tracker()
  users <- c("zed", "amy", "zed", "bob", "amy")
  statuses <- c("Submitted", "Accepted", "Reload required", "Submitted", "Accepted")
  ts <- character(0)
  for (i in seq_along(users)) {
    ts[i] <- append_event(root, users[i], "JC1", "Bottle", "", "sdg", statuses[i])$ts
  }
  expect_true(all(diff(ts_num(ts)) >= 1))
  ev <- read_all_logs(root)$events
  expect_identical(latest(ev, c("mission", "dataset", "batch", "step_id"))$status, "Accepted")
  expect_identical(latest(ev, c("mission", "dataset", "batch", "step_id"))$user, "amy")
})

test_that("an explicit ts is honoured as given, even if older", {
  root <- local_tracker()
  append_event(root, "emily", "JC1", "Bottle", "", "sdg", "Accepted", ts = "2026-06-01T00:00:00Z")
  out <- append_event(root, "import", "JC1", "Bottle", "", "sdg", "Not started", ts = "2020-01-01T00:00:00Z")
  expect_identical(out$ts, "2020-01-01T00:00:00Z")
  ev <- read_all_logs(root)$events
  expect_identical(ev$ts, c("2020-01-01T00:00:00Z", "2026-06-01T00:00:00Z"))   # ordered by ts
  expect_identical(latest(ev, c("mission", "dataset", "batch", "step_id"))$status, "Accepted")
})

test_that("ties on ts are broken by file name, then row order (deterministic)", {
  root <- local_tracker()
  t <- "2026-03-01T15:20:00Z"
  append_event(root, "zed", "JC1", "Bottle", "", "sdg", "Submitted", ts = t)
  append_event(root, "amy", "JC1", "Bottle", "", "sdg", "Accepted", ts = t)
  for (i in 1:3) {           # repeated reads give the same answer
    ev <- read_all_logs(root)$events
    expect_identical(latest(ev, c("mission", "dataset", "batch", "step_id"))$user, "zed")
  }
  # Within one file, the later row wins.
  append_event(root, "amy", "JC2", "Bottle", "", "sdg", c("Submitted", "Accepted"), ts = t)
  ev <- read_all_logs(root)$events
  expect_identical(latest(ev[ev$mission == "JC2", ], c("mission", "step_id"))$status, "Accepted")
})

test_that("latest() on an empty or single-row frame", {
  root <- local_tracker()
  e <- empty_df(LOG_COLUMNS$events)
  expect_equal(nrow(latest(e, "mission")), 0)
  one <- e[1, ]; one[] <- "x"; one$ts <- "2026-01-01T00:00:00Z"
  expect_equal(nrow(latest(one, "mission")), 1)
})

test_that("latest mission definition wins (descriptor correction, soft delete, restore)", {
  root <- local_tracker(fixtures = TRUE)
  s <- read_all_logs(root)
  expect_identical(s$missions$descriptor[s$missions$mission == "DY2025150"], "18DY25150")
  expect_false("OLD2024001" %in% s$missions$mission)
  expect_false(s$missions_all$active[s$missions_all$mission == "OLD2024001"])
  append_mission(root, "emily", "OLD2024001", "18OL24001", 2024, "AZMP", active = TRUE)
  expect_true("OLD2024001" %in% read_all_logs(root)$missions$mission)
})

test_that("missions are sorted by year desc then mission; events by ts", {
  root <- local_tracker(fixtures = TRUE)
  s <- read_all_logs(root)
  expect_identical(s$missions$mission,
                   c("BCD2026666", "BCD2026667", "CAR2026010", "HUD2026001", "LAT2026146", "DY2025150"))
  expect_false(is.unsorted(s$events$ts))
  expect_false(is.unsorted(s$report_events$ts))
})
