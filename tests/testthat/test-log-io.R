# Log I/O robustness: writing, reading, damage tolerance, file naming.

test_that("fields with commas, quotes and line breaks round-trip on one line", {
  root <- local_tracker()
  note <- "a, \"b\"\nc\r\nd"
  append_event(root, "emily", "JC1", "Bottle", "", "note", "", note = note, tags = "x;y",
               ts = "2026-01-01T00:00:00Z")
  f <- log_path(root, "events", "emily")
  lines <- read_utf8(f)
  expect_length(lines, 2)                                        # header + one record
  expect_identical(lines[1], paste(csv_quote(LOG_COLUMNS$events), collapse = ","))
  expect_match(lines[2], '^"2026-01-01T00:00:00Z","emily","JC1","Bottle","","note","",')
  expect_false(any(read_bytes(f) == as.raw(0x0d)))               # \n endings only
  ev <- read_all_logs(root)$events
  expect_equal(nrow(ev), 1)
  expect_identical(ev$note, "a, \"b\" / c / d")
  expect_identical(ev$tags, "x;y")
})

test_that("UTF-8 accents round-trip and are stored as UTF-8 bytes", {
  root <- local_tracker()
  note <- "Café à Montréal – ça marche"
  append_event(root, "emily", "JC1", "Bottle", "", "note", "", note = note)
  bytes <- read_bytes(log_path(root, "events", "emily"))
  expect_true(any(bytes == as.raw(0xc3)) && any(bytes == as.raw(0xa9)))   # e-acute as c3 a9
  ev <- read_all_logs(root)$events
  expect_identical(enc2utf8(ev$note), enc2utf8(note))
})

test_that("latin1-encoded input is converted to UTF-8 when written", {
  root <- local_tracker()
  x <- "Montr\xe9al"
  Encoding(x) <- "latin1"
  append_event(root, "emily", "JC1", "Bottle", "", "note", "", note = x)
  ev <- read_all_logs(root)$events
  expect_identical(enc2utf8(ev$note), "Montréal")
})

test_that("a missing final newline is repaired before appending", {
  root <- local_tracker()
  f <- log_path(root, "events", "emily")
  writeBin(charToRaw(paste0(paste(csv_quote(LOG_COLUMNS$events), collapse = ","), "\n",
                            '"2026-01-01T00:00:00Z","emily","JC1","Bottle","","received","Done","",""')), f)
  append_event(root, "emily", "JC1", "Bottle", "", "dm_qc", "Done", ts = "2026-01-02T00:00:00Z")
  lines <- read_utf8(f)
  expect_length(lines, 3)
  s <- read_all_logs(root)
  expect_equal(nrow(s$events), 2)
  expect_equal(nrow(s$problems), 0)
  bytes <- read_bytes(f)
  expect_identical(bytes[length(bytes)], as.raw(0x0a))
})

test_that("REVIEW B1: a half-written line is skipped and counted, other rows are kept", {
  root <- local_tracker()
  append_event(root, "pw", "JC1", "Bottle", "", "received", "Done", ts = "2026-01-01T00:00:01Z")
  f <- log_path(root, "events", "pw")
  append_raw(f, '"2026-12-08T10:00:02Z","pw","JC1",')               # interrupted write
  append_event(root, "pw", "JC1", "Bottle", "", "dm_qc", "Done", ts = "2026-01-01T00:00:03Z")
  s <- read_all_logs(root)
  expect_setequal(s$events$step_id, c("received", "dm_qc"))
  expect_equal(nrow(s$problems), 1)
  expect_identical(s$problems$file, "events_pw.log")
  expect_identical(as.integer(s$problems$bad_lines), 1L)
})

test_that("REVIEW B1: an unterminated quote does not swallow the rest of the file", {
  root <- local_tracker()
  append_event(root, "pw", "JC1", "Bottle", "", "received", "Done", ts = "2026-01-01T00:00:01Z")
  f <- log_path(root, "events", "pw")
  append_raw(f, '"2026-01-01T00:00:02Z","pw","JC1","Bottle","","biochem","Accep')
  append_event(root, "pw", "JC1", "Bottle", "", "dm_qc", "Done", ts = "2026-01-01T00:00:03Z")
  append_event(root, "pw", "JC1", "Bottle", "", "lead_qc", "Done", ts = "2026-01-01T00:00:04Z")
  s <- read_all_logs(root)
  expect_setequal(s$events$step_id, c("received", "dm_qc", "lead_qc"))
  expect_false("biochem" %in% s$events$step_id)
  expect_identical(sum(s$problems$bad_lines), 1L)
})

test_that("damage in one user's file does not affect other users' files", {
  root <- local_tracker()
  append_event(root, "amy", "JC1", "Bottle", "", "received", "Done", ts = "2026-01-01T00:00:01Z")
  append_event(root, "zed", "JC1", "Bottle", "", "dm_qc", "Done", ts = "2026-01-01T00:00:02Z")
  append_raw(log_path(root, "events", "zed"), '"2026-01-01T00:00:03Z","zed","JC1","Bott')
  append_event(root, "zed", "JC1", "Bottle", "", "lead_qc", "Done", ts = "2026-01-01T00:00:04Z")
  s <- read_all_logs(root)
  expect_setequal(s$events$user, c("amy", "zed"))
  expect_equal(nrow(s$events), 3)
  expect_identical(s$problems$file, "events_zed.log")
})

test_that("a damaged line that does not start with a timestamp does not drop the good line before it", {
  root <- local_tracker()
  append_event(root, "zed", "JC1", "Bottle", "", "received", "Done", ts = "2026-01-01T00:00:01Z")
  f <- log_path(root, "events", "zed")
  append_raw(f, '"2026-01')                                      # cut inside the timestamp
  append_event(root, "zed", "JC1", "Bottle", "", "dm_qc", "Done", ts = "2026-01-01T00:00:02Z")
  s <- read_all_logs(root)
  expect_setequal(s$events$step_id, c("received", "dm_qc"))
  expect_identical(sum(s$problems$bad_lines), 1L)
})

test_that("rows with a bad timestamp or wrong field count are skipped", {
  root <- local_tracker()
  f <- log_path(root, "events", "x")
  hdr <- paste(csv_quote(LOG_COLUMNS$events), collapse = ",")
  writeLines(c(hdr,
               '"2026-01-01T00:00:00Z","x","JC1","Bottle","","received","Done","",""',
               '"2026-01-01T00:00Z","x","JC1","Bottle","","dm_qc","Done","",""',          # bad ts
               '"2026-01-01T00:00:00Z","x","JC1","Bottle","","dm_qc","Done",""'),         # 8 fields
             f, useBytes = TRUE)
  s <- read_all_logs(root)
  expect_equal(nrow(s$events), 1)
  expect_identical(sum(s$problems$bad_lines), 2L)
})

test_that("a quoted field spanning two lines (old notes) is read as one record", {
  root <- local_tracker()
  f <- log_path(root, "events", "x")
  writeLines(c(paste(csv_quote(LOG_COLUMNS$events), collapse = ","),
               '"2026-01-01T00:00:00Z","x","JC1","Bottle","","note","","line one',
               'line two",""'), f, useBytes = TRUE)
  s <- read_all_logs(root)
  expect_equal(nrow(s$events), 1)
  expect_identical(s$events$note, "line one\nline two")
  expect_equal(nrow(s$problems), 0)
})

test_that("a missing or empty log folder gives empty tables and no problems", {
  root <- local_tracker(log_dir = FALSE)
  expect_false(dir.exists(file.path(root, "log")))
  s <- read_all_logs(root)
  expect_equal(nrow(s$missions), 0)
  expect_equal(nrow(s$datasets), 0)
  expect_equal(nrow(s$events), 0)
  expect_equal(nrow(s$report_events), 0)
  expect_equal(nrow(s$problems), 0)
  expect_identical(names(s$events), LOG_COLUMNS$events)
  # status tables on an empty state do not fail
  cfg <- read_config(root)
  expect_equal(nrow(status_table(s, cfg)), 0)
  expect_equal(nrow(grid_table(s, cfg)), 0)
  # the first write creates the folder
  append_event(root, "emily", "JC1", "Bottle", "", "received", "Done")
  expect_true(file.exists(log_path(root, "events", "emily")))
  dir.create(file.path(root, "empty_check"))
  expect_equal(nrow(read_all_logs(root)$events), 1)
})

test_that("header-only and 0-byte files read as empty; a 0-byte file gets a header", {
  root <- local_tracker()
  writeLines(paste(csv_quote(LOG_COLUMNS$missions), collapse = ","), log_path(root, "missions", "a"))
  file.create(log_path(root, "events", "b"))
  s <- read_all_logs(root)
  expect_equal(nrow(s$missions), 0)
  expect_equal(nrow(s$events), 0)
  expect_equal(nrow(s$problems), 0)
  append_event(root, "b", "JC1", "Bottle", "", "received", "Done")
  lines <- read_utf8(log_path(root, "events", "b"))
  expect_length(lines, 2)
  expect_match(lines[1], '^"ts","user"')
})

test_that("the header is written only once per file", {
  root <- local_tracker()
  for (i in 1:3) append_event(root, "emily", "JC1", "Bottle", "", "note", "", note = paste("n", i))
  lines <- read_utf8(log_path(root, "events", "emily"))
  expect_length(lines, 4)
  expect_equal(sum(grepl('^"ts"', lines)), 1)
})

test_that("legacy .csv logs are still read alongside .log files", {
  root <- local_tracker(fixtures = TRUE)
  expect_true(any(grepl("events_old\\.csv$", log_files(root, "events"))))
  ev <- read_all_logs(root)$events
  expect_true(any(ev$user == "old"))
})

test_that("files with a UTF-8 BOM and CRLF endings are read", {
  root <- local_tracker()
  f <- log_path(root, "events", "win", ext = "csv")
  txt <- paste0("\xef\xbb\xbf", paste(csv_quote(LOG_COLUMNS$events), collapse = ","), "\r\n",
                '"2026-01-01T00:00:00Z","win","JC1","Bottle","","received","Done","",""', "\r\n")
  writeBin(charToRaw(txt), f)
  s <- read_all_logs(root)
  expect_equal(nrow(s$events), 1)
  expect_identical(s$events$status, "Done")
  expect_equal(nrow(s$problems), 0)
})

test_that("a header-less file is read with the standard columns", {
  root <- local_tracker()
  writeLines('"2026-01-01T00:00:00Z","x","JC1","Bottle","","received","Done","",""',
             log_path(root, "events", "x"))
  ev <- read_all_logs(root)$events
  expect_equal(nrow(ev), 1)
  expect_identical(ev$status, "Done")
})

test_that("a file whose header has extra or missing columns is aligned to the standard columns", {
  root <- local_tracker()
  writeLines(c('"ts","user","mission","dataset","batch","step_id","status","note"',
               '"2026-01-01T00:00:01Z","y","JC1","Bottle","","dm_qc","Done","n"'),
             log_path(root, "events", "y"))
  ev <- read_all_logs(root)$events
  expect_equal(nrow(ev), 1)
  expect_identical(names(ev), LOG_COLUMNS$events)
  expect_identical(ev$tags, "")
})

test_that("files of other kinds or names are ignored", {
  root <- local_tracker()
  append_event(root, "emily", "JC1", "Bottle", "", "received", "Done")
  writeLines("junk", file.path(root, "log", "notes.txt"))
  writeLines("junk", file.path(root, "log", "events_backup.bak"))
  expect_length(log_files(root, "events"), 1)
  expect_length(log_files(root, "missions"), 0)
})

test_that("per-user files are named <kind>_<clean user>.log", {
  root <- local_tracker()
  append_event(root, "Emily O'Grady", "JC1", "Bottle", "", "received", "Done")
  append_mission(root, "DOMAIN\\Marc", "JC1", "18JC26001", 2026, "AZMP")
  append_dataset(root, "lindsay.b-2", "JC1", "Bottle")
  expect_true(file.exists(log_path(root, "events", "emily_o_grady")))
  expect_true(file.exists(log_path(root, "missions", "domain_marc")))
  expect_true(file.exists(log_path(root, "datasets", "lindsay.b-2")))
  s <- read_all_logs(root)
  expect_identical(s$events$user, "emily_o_grady")
})

test_that("clean_user_id and current_user", {
  root <- local_tracker()
  expect_identical(clean_user_id(c("Emily", " OGradyE ", "a b", "x@y.ca", "", "élève")),
                   c("emily", "ogradye", "a_b", "x_y.ca", "unknown", "_l_ve"))
  local_envvar(USERNAME = "Some User")
  expect_identical(current_user(), "some_user")
})

test_that("an invalid status stops before anything is written", {
  root <- local_tracker()
  expect_error(append_event(root, "emily", "JC1", "Bottle", "", c("received", "dm_qc"),
                            c("Done", "Finished")), "Invalid status")
  expect_error(append_event(root, "emily", "JC1", "Bottle", "", "note", "Done"), "Invalid status")
  expect_error(append_event(root, "emily", "", "Bottle", "", "received", "Done"), "Mission")
  expect_false(file.exists(log_path(root, "events", "emily")))
})

test_that("append_* are vectorised (one call, many rows) and return the rows", {
  root <- local_tracker()
  out <- append_event(root, "emily", "JC1", c("CTD", "Bottle"), "", "dm_qc", "Done",
                      tags = list(c("a", "b"), character(0)))
  expect_equal(nrow(out), 2)
  expect_identical(out$tags, c("a;b", ""))
  expect_length(unique(out$ts), 1)
  expect_error(append_event(root, "emily", "JC1", c("CTD", "Bottle", "X"), "", c("a", "b"), "Done"),
               "length 1 or 3")
  d <- append_dataset(root, "emily", "JC1", "Bottle", batches = list(c("Jan-Apr", " May-Aug ", "")))
  expect_identical(d$batches, "Jan-Apr;May-Aug")
  m <- append_mission(root, "emily", " JC1 ", "18JC26001", 2026, "AZMP", has_carbonate = "yes")
  expect_identical(m$mission, "JC1")
  expect_identical(m$has_carbonate, "TRUE")
  expect_identical(m$active, "TRUE")
})

test_that("missions and datasets logs round-trip types (year, flags)", {
  root <- local_tracker()
  append_mission(root, "emily", "JC1", "18JC26001", 2026, "AZMP", "fall", has_carbonate = TRUE)
  append_dataset(root, "emily", "JC1", c("CTD", "Bottle"))
  s <- read_all_logs(root)
  expect_type(s$missions$year, "integer")
  expect_identical(s$missions$has_carbonate, TRUE)
  expect_identical(s$missions$active, TRUE)
  expect_setequal(s$datasets$dataset, c("CTD", "Bottle"))
})

test_that("read_log_file reports an unreadable file as bad", {
  root <- local_tracker()
  r <- suppressWarnings(read_log_file(file.path(root, "log", "does_not_exist.log"), LOG_COLUMNS$events))
  expect_equal(nrow(r$df), 0)
  expect_identical(r$bad, 1L)
})

test_that("mission_summary / derive_tables work with no missions at all (fresh install)", {
  root <- local_tracker(log_dir = FALSE)
  s <- read_all_logs(root)
  cfg <- read_config(root)
  expect_equal(nrow(mission_summary(s, cfg)), 0)
  expect_equal(nrow(derive_tables(s, cfg)$summary), 0)
})
