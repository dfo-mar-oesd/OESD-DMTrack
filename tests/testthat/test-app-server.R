# Shiny server tests (shiny::testServer on app/, against a temp copy with the
# fixture logs). Input ids and reactives are those frozen in docs/API.md.
#
# Inside testServer(), `srv <- environment(warn)` is the session's server
# environment (where server/*.R defined everything); showNotification is
# replaced there so the toasts can be checked.

skip_if_no_shiny <- function() {
  for (p in c("shiny", "bslib", "DT", "htmltools", "jsonlite", "later")) testthat::skip_if_not_installed(p)
}

# Fresh app root (fixtures) and the user running the app.
app_root <- function(user = "emily", env = parent.frame()) {
  root <- local_tracker(fixtures = TRUE, env = env)
  local_envvar(USERNAME = user, USER = user, TRACKER_KEEP_RUNNING = "1", env = env)
  root
}

# Record notifications shown by the server code.
capture_notes <- function(srv) {
  rec <- new.env()
  rec$msgs <- character(0)
  assign("showNotification", function(ui, ...) {
    rec$msgs <- c(rec$msgs, paste(as.character(ui), collapse = " "))
    invisible("note")
  }, envir = srv)
  rec
}

# The status page rebuild after each save is throttled with later() (30 s);
# testServer() waits for pending later() callbacks when it ends, and a rebuild
# after every save is slow. Tests that don't check the rebuild stub it out
# (it is tested on its own below).
fast_rebuild <- function(srv) assign("schedule_rebuild", function() invisible(), envir = srv)

# Event rows (fresh from disk), optionally filtered.
events_now <- function(root, env = parent.frame()) get("read_all_logs", envir = env)(root)$events
cell_now <- function(root, m, d, s, b = "", env = parent.frame()) {
  rs <- get("read_all_logs", envir = env)(root)
  cfg <- get("read_config", envir = env)(root)
  st <- get("status_table", envir = env)(rs, cfg)
  r <- st[st$mission == m & st$dataset == d & st$step_id == s & st$batch == b, , drop = FALSE]
  list(status = r$status, user = r$user, tags = r$tags)
}

year_now <- as.integer(format(Sys.Date(), "%Y"))

test_that("app loads the fixture state; summary has missions only (no reporting rows)", {
  skip_if_no_shiny()
  root <- app_root()
  shiny::testServer(file.path(root, "app"), {
    fast_rebuild(environment(warn))
    srv <- environment(warn)
    expect_identical(get("ROOT", srv), root)
    expect_identical(get("USER", srv), "emily")
    session$flushReact()
    s <- summ()
    expect_setequal(s$mission, c("BCD2026666", "BCD2026667", "CAR2026010", "HUD2026001", "LAT2026146",
                                 "DY2025150"))
    expect_false(any(is_reporting_key(s$mission)))
    expect_false(any(is_reporting_key(grid()$mission)))
    expect_false(any(is_reporting_key(st()$mission)))
    expect_equal(nrow(state()$problems), 0)
    expect_named(derived(), c("st", "grid", "summary", "sig"))
  })
})

test_that("summary filters: current year, program, attention, incomplete, tag, search, reset", {
  skip_if_no_shiny()
  root <- app_root()
  shiny::testServer(file.path(root, "app"), {
    fast_rebuild(environment(warn))
    session$setInputs(f_year = c(2000, 2030), f_curyear = FALSE, f_tag = "", f_search = "")
    expect_equal(nrow(summ_filtered()), 6)
    session$setInputs(f_curyear = TRUE)
    exp_cur <- summ()$mission[summ()$year == year_now]
    expect_setequal(summ_filtered()$mission, exp_cur)
    session$setInputs(f_curyear = FALSE, f_year = c(2025, 2025))
    expect_identical(summ_filtered()$mission, "DY2025150")
    session$setInputs(f_year = c(2000, 2030), f_program = c("GF", "HL2"))
    expect_setequal(summ_filtered()$mission, c("CAR2026010", "BCD2026666"))
    session$setInputs(f_program = character(0), f_attention = TRUE)
    expect_identical(summ_filtered()$mission, "HUD2026001")
    session$setInputs(f_attention = FALSE, f_incomplete = TRUE)
    expect_false("DY2025150" %in% summ_filtered()$mission)
    expect_equal(nrow(summ_filtered()), 5)
    session$setInputs(f_incomplete = FALSE, f_tag = "Descriptor check")
    expect_identical(summ_filtered()$mission, "HUD2026001")
    session$setInputs(f_tag = "", f_search = "hud 2026")
    expect_identical(summ_filtered()$mission, "HUD2026001")
    session$setInputs(f_search = "café")
    expect_identical(summ_filtered()$mission, "LAT2026146")
    session$setInputs(f_search = "")
    expect_match(output$summary_line$html, "6 missions · 5 incomplete · 1 need attention",
                 fixed = TRUE)
  })
})

test_that("chip click cycles (fresh read), toasts, and Undo reverts the last click", {
  skip_if_no_shiny()
  root <- app_root()
  shiny::testServer(file.path(root, "app"), {
    fast_rebuild(environment(warn))
    srv <- environment(warn)
    notes <- capture_notes(srv)
    n0 <- nrow(events_now(root))
    session$setInputs(cycle = list(m = "CAR2026010", d = "CTD", b = "", s = "received", nonce = 1))
    expect_identical(cell_now(root, "CAR2026010", "CTD", "received")$status, "In progress")
    expect_identical(cell_now(root, "CAR2026010", "CTD", "received")$user, "emily")
    expect_match(tail(notes$msgs, 1), "CTD Data received &rarr; In progress", fixed = TRUE)
    expect_match(tail(notes$msgs, 1), "Undo", fixed = TRUE)
    expect_identical(last_click()[c("prev", "new")], list(prev = "Not started", new = "In progress"))
    session$setInputs(cycle = list(m = "CAR2026010", d = "CTD", b = "", s = "received", nonce = 2))
    expect_identical(cell_now(root, "CAR2026010", "CTD", "received")$status, "Done")
    # Done is terminal: a click writes nothing and says how to reopen
    session$setInputs(cycle = list(m = "CAR2026010", d = "CTD", b = "", s = "received", nonce = 3))
    expect_equal(nrow(events_now(root)), n0 + 2)
    expect_match(tail(notes$msgs, 1), "already complete", fixed = TRUE)
    # Undo the last click (In progress -> Done)
    session$setInputs(undo = 1)
    expect_identical(cell_now(root, "CAR2026010", "CTD", "received")$status, "In progress")
    expect_equal(nrow(events_now(root)), n0 + 3)
    expect_match(tail(notes$msgs, 1), "Undone", fixed = TRUE)
    expect_null(last_click())
    # only the most recent click can be undone
    session$setInputs(undo = 2)
    expect_equal(nrow(events_now(root)), n0 + 3)
    expect_match(tail(notes$msgs, 1), "Nothing to undo", fixed = TRUE)
  })
})

test_that("REVIEW V2-B2: Undo is refused when another user changed the step since", {
  skip_if_no_shiny()
  root <- app_root()
  shiny::testServer(file.path(root, "app"), {
    fast_rebuild(environment(warn))
    srv <- environment(warn)
    notes <- capture_notes(srv)
    session$setInputs(cycle = list(m = "LAT2026146", d = "CTD", b = "", s = "biochem", nonce = 1))
    expect_identical(cell_now(root, "LAT2026146", "CTD", "biochem")$status, "Submitted")
    append_event(root, "lindsay", "LAT2026146", "CTD", "", "biochem", "Reload required")
    n <- nrow(events_now(root))
    session$setInputs(undo = 1)
    expect_equal(nrow(events_now(root)), n)
    expect_identical(cell_now(root, "LAT2026146", "CTD", "biochem")$status, "Reload required")
    expect_match(tail(notes$msgs, 1), "changed since by lindsay", fixed = TRUE)
  })
})

test_that("cycle rules on real cells: N/A no-op, Issue -> In progress, Reload required -> Submitted, tags kept, batches", {
  skip_if_no_shiny()
  root <- app_root()
  shiny::testServer(file.path(root, "app"), {
    fast_rebuild(environment(warn))
    srv <- environment(warn)
    notes <- capture_notes(srv)
    n0 <- nrow(events_now(root))
    # N/A -> no write, a hint toast
    session$setInputs(cycle = list(m = "BCD2026667", d = "Bottle", b = "Jul-Dec", s = "biochem", nonce = 1))
    expect_equal(nrow(events_now(root)), n0)
    expect_match(tail(notes$msgs, 1), "is N/A", fixed = TRUE)
    expect_null(last_click())
    # Issue -> In progress; dataset tags carried, whole-mission tags not copied down
    session$setInputs(cycle = list(m = "HUD2026001", d = "Bottle", b = "", s = "lead_qc", nonce = 2))
    c1 <- cell_now(root, "HUD2026001", "Bottle", "lead_qc")
    expect_identical(c1$status, "In progress")
    expect_identical(c1$tags, "Flags not loaded")
    # Reload required -> Submitted (resubmission); history kept
    session$setInputs(cycle = list(m = "HUD2026001", d = "Bottle - DIC/TA", b = "", s = "ocads", nonce = 3))
    expect_identical(cell_now(root, "HUD2026001", "Bottle - DIC/TA", "ocads")$status, "Submitted")
    ev <- events_now(root)
    expect_identical(ev$status[ev$mission == "HUD2026001" & ev$step_id == "ocads"], c("Reload required", "Submitted"))
    # BioChem toast says "Sent to Patrick"
    session$setInputs(cycle = list(m = "HUD2026001", d = "CTD", b = "", s = "biochem", nonce = 4))
    expect_match(tail(notes$msgs, 1), "Sent to Patrick", fixed = TRUE)
    # A batch cell: only that batch changes (others keep the batch-"" fallback)
    session$setInputs(cycle = list(m = "BCD2026666", d = "Bottle", b = "May-Aug", s = "received", nonce = 5))
    expect_identical(cell_now(root, "BCD2026666", "Bottle", "received", "May-Aug")$status, "Done")
    expect_identical(cell_now(root, "BCD2026666", "Bottle", "received", "Sep-Dec")$status, "In progress")
    ev <- events_now(root)
    ev <- ev[ev$mission == "BCD2026666" & ev$user == "emily", ]
    expect_identical(ev$batch, "May-Aug")
    # An unknown cell -> warning, no write
    n1 <- nrow(events_now(root))
    session$setInputs(cycle = list(m = "HUD2026001", d = "Bottle", b = "", s = "cioos", nonce = 6))
    expect_equal(nrow(events_now(root)), n1)
    expect_match(tail(notes$msgs, 1), "could not be found", fixed = TRUE)
  })
})

test_that("double submission: each click event advances exactly one step from the fresh state", {
  skip_if_no_shiny()
  root <- app_root()
  # There is no server-side de-duplication (every click carries a new nonce, so a
  # double-click and two deliberate clicks look the same to the server); the
  # protection is the client-side busy guard (REVIEW V2-B1), checked below.
  shiny::testServer(file.path(root, "app"), {
    fast_rebuild(environment(warn))
    n0 <- nrow(events_now(root))
    session$setInputs(cycle = list(m = "CAR2026010", d = "Bottle", b = "", s = "received", nonce = 0.1))
    session$setInputs(cycle = list(m = "CAR2026010", d = "Bottle", b = "", s = "received", nonce = 0.2))
    session$setInputs(cycle = list(m = "CAR2026010", d = "Bottle", b = "", s = "received", nonce = 0.3))
    ev <- events_now(root)
    expect_equal(nrow(ev), n0 + 2)                              # 3rd click: Done is terminal
    expect_identical(ev$status[ev$user == "emily"], c("In progress", "Done"))
    expect_true(all(diff(ts_num(ev$ts[ev$user == "emily"])) >= 1))
  })
  js <- paste(readLines(file.path(root, "app", "www", "dmtrack.js"), warn = FALSE), collapse = "\n")
  expect_match(js, "if (t.hasClass('busy')) return;", fixed = TRUE)       # REVIEW V2-B1
})

test_that("a click reads the step fresh from disk, not from what the browser showed", {
  skip_if_no_shiny()
  root <- app_root()
  shiny::testServer(file.path(root, "app"), {
    fast_rebuild(environment(warn))
    session$flushReact()
    # Lindsay advances CIOOS on another PC; Emily's page still shows Not started.
    append_event(root, "lindsay", "HUD2026001", "CTD", "", "cioos", "Submitted")
    session$setInputs(cycle = list(m = "HUD2026001", d = "CTD", b = "", s = "cioos", nonce = 1))
    expect_identical(cell_now(root, "HUD2026001", "CTD", "cioos")$status, "Accepted")
  })
})

test_that("edit modal: update step with note and tags (REVIEW B2 tag merge, mission tag removal)", {
  skip_if_no_shiny()
  root <- app_root()
  shiny::testServer(file.path(root, "app"), {
    fast_rebuild(environment(warn))
    srv <- environment(warn)
    notes <- capture_notes(srv)
    session$setInputs(act = list(act = "edit", m = "HUD2026001", d = "", nonce = 1))
    expect_identical(cur_mission(), "HUD2026001")
    session$setInputs(u_dataset = "Bottle")
    # Marc adds a tag while the form is open
    append_event(root, "marc", "HUD2026001", "Bottle", "", "note", "", note = "HPLC too",
                 tags = "Flags not loaded;HPLC missing")
    session$setInputs(u_step = "lead_qc", u_status = "N/A", u_note = "not needed",
                      u_tags = c("Flags not loaded", "Descriptor check"))
    session$setInputs(u_save = 1)
    c1 <- cell_now(root, "HUD2026001", "Bottle", "lead_qc")
    expect_identical(c1$status, "N/A")
    expect_setequal(split_list(c1$tags), c("Flags not loaded", "HPLC missing"))
    ev <- events_now(root)
    expect_identical(tail(ev$note, 1), "not needed")
    expect_match(tail(notes$msgs, 1), "is now 'N/A'", fixed = TRUE)
    # Remove the whole-mission tag and one dataset tag
    session$setInputs(u_status = "Done", u_note = "", u_tags = "HPLC missing")
    session$setInputs(u_save = 2)
    s <- read_all_logs(root)
    lay <- tag_layers(s$events, "HUD2026001", "Bottle")
    expect_identical(lay$dataset[[1]], "HPLC missing")
    expect_identical(lay$mission[[1]], character(0))
    expect_true(any(grepl("Removed mission-wide issue tag", s$events$note)))
  })
})

test_that("edit modal: batch choice, bulk update, add note, clear tags, datasets", {
  skip_if_no_shiny()
  root <- app_root()
  shiny::testServer(file.path(root, "app"), {
    fast_rebuild(environment(warn))
    session$setInputs(act = list(act = "edit", m = "BCD2026666", d = "", nonce = 1))
    session$setInputs(u_dataset = "Bottle", u_step = "lead_qc", u_batch = "__all__", u_status = "Done",
                      u_note = "", u_tags = character(0))
    session$setInputs(u_save = 1)
    for (b in c("Jan-Apr", "May-Aug", "Sep-Dec")) {
      expect_identical(cell_now(root, "BCD2026666", "Bottle", "lead_qc", b)$status, "Done")
    }
    # Bulk: CTD + Bottle dm_qc Done for one batch
    session$setInputs(b_datasets = c("CTD", "Bottle"), b_steps = "dm_qc", b_batch = "Sep-Dec", b_status = "Done",
                      b_note = "bulk", b_tags = character(0))
    session$setInputs(b_save = 1)
    expect_identical(cell_now(root, "BCD2026666", "CTD", "dm_qc", "Sep-Dec")$status, "Done")
    expect_identical(cell_now(root, "BCD2026666", "Bottle", "dm_qc", "Sep-Dec")$status, "Done")
    expect_identical(cell_now(root, "BCD2026666", "CTD", "dm_qc", "Jan-Apr")$status, "Not started")
    # Add a whole-mission note with a tag
    session$setInputs(n_dataset = "", n_note = "salts rerun", n_tags = "Awaiting flag review")
    session$setInputs(n_save = 1)
    ev <- events_now(root)
    r <- ev[nrow(ev), ]
    expect_identical(c(r$dataset, r$step_id, r$note, r$tags), c("", "note", "salts rerun", "Awaiting flag review"))
    # Clear all tags (whole mission): one empty-tag row per dataset plus the mission row
    session$setInputs(c_dataset = "", c_note = "", c_confirm = TRUE)
    session$setInputs(c_save = 1)
    g <- grid_table(read_all_logs(root), read_config(root))
    expect_true(all(g$tags[g$mission == "BCD2026666"] == ""))
    # Datasets & batches: add a split, then remove it
    session$setInputs(d_dataset = "__new__", d_new_name = "Bottle - pH", d_batches = "", d_remove = FALSE)
    session$setInputs(d_save = 1)
    expect_true("Bottle - pH" %in% read_all_logs(root)$datasets$dataset)
    session$setInputs(d_dataset = "Bottle - pH", d_remove = TRUE)
    session$setInputs(d_save = 2)
    expect_false("Bottle - pH" %in% read_all_logs(root)$datasets$dataset)
  })
})

test_that("REVIEW R1: mission details save writes only the changed fields", {
  skip_if_no_shiny()
  root <- app_root()
  shiny::testServer(file.path(root, "app"), {
    fast_rebuild(environment(warn))
    srv <- environment(warn)
    notes <- capture_notes(srv)
    session$setInputs(act = list(act = "edit", m = "HUD2026001", d = "", nonce = 1))
    session$setInputs(e_descriptor = "18HU26001", e_year = 2026, e_program = "AZMP", e_season = "fall",
                      e_carb = TRUE, e_hide = FALSE)
    session$setInputs(e_save = 1)
    expect_match(tail(notes$msgs, 1), "Nothing has changed", fixed = TRUE)
    # Marc corrects the descriptor meanwhile; Emily only unticks carbonate
    append_mission(root, "marc", "HUD2026001", "18HU26999", 2026, "AZMP", "fall", has_carbonate = TRUE)
    session$setInputs(e_carb = FALSE)
    session$setInputs(e_save = 2)
    m <- read_all_logs(root)$missions
    m <- m[m$mission == "HUD2026001", ]
    expect_identical(m$descriptor, "18HU26999")
    expect_false(m$has_carbonate)
    expect_identical(m$user, "emily")
  })
})

test_that("hiding a mission from the edit modal removes it from the summary", {
  skip_if_no_shiny()
  root <- app_root()
  shiny::testServer(file.path(root, "app"), {
    fast_rebuild(environment(warn))
    session$flushReact()
    expect_true("CAR2026010" %in% summ()$mission)
    session$setInputs(act = list(act = "edit", m = "CAR2026010", d = "", nonce = 1))
    session$setInputs(e_descriptor = "18QL26010", e_year = 2026, e_program = "GF", e_season = "summer",
                      e_carb = FALSE, e_hide = TRUE)
    session$setInputs(e_save = 1)
    expect_false("CAR2026010" %in% read_all_logs(root)$missions$mission)
    expect_false("CAR2026010" %in% summ()$mission)
  })
})

test_that("add mission: CTD + Bottle + extras, carbonate default (v4), reserved and duplicate names", {
  skip_if_no_shiny()
  root <- app_root()
  shiny::testServer(file.path(root, "app"), {
    fast_rebuild(environment(warn))
    srv <- environment(warn)
    notes <- capture_notes(srv)
    dhc <- get("default_has_carbonate", srv)
    expect_true(dhc("HL2"))
    expect_true(dhc("AZOMP"))
    for (p in c("AZMP", "P5", "Shediac", "GSS", "BBMP", "GF")) expect_false(dhc(p), label = p)
    session$setInputs(a_mission = "NEW2026001", a_descriptor = "18NE26001", a_year = 2026, a_program = "AZMP",
                      a_season = "fall", a_carb = FALSE, a_extra = "nutrients, Bottle - DIC/TA")
    session$setInputs(a_save = 1)
    s <- read_all_logs(root)
    expect_true("NEW2026001" %in% s$missions$mission)
    expect_setequal(s$datasets$dataset[s$datasets$mission == "NEW2026001"],
                    c("CTD", "Bottle", "Bottle - nutrients", "Bottle - DIC/TA"))
    expect_identical(s$missions$season[s$missions$mission == "NEW2026001"], "fall")
    expect_true("NEW2026001" %in% summ()$mission)
    # Fixed station: batches on every dataset, carbonate as ticked
    session$setInputs(a_mission = "BCD2027666", a_descriptor = "18VA27666", a_year = 2027, a_program = "HL2",
                      a_season = "", a_carb = TRUE, a_extra = "", a_batches = "Q1; Q2")
    session$setInputs(a_save = 2)
    s <- read_all_logs(root)
    expect_true(s$missions$has_carbonate[s$missions$mission == "BCD2027666"])
    expect_identical(s$datasets$batches[s$datasets$mission == "BCD2027666"], c("Q1;Q2", "Q1;Q2"))
    n_m <- nrow(s$missions_all)
    # reserved pseudo-mission names and duplicates are rejected
    for (nm in c("AZMP-REPORT-2030", "azmp-report-2031")) {
      session$setInputs(a_mission = nm, a_save = 3 + match(nm, c("AZMP-REPORT-2030", "azmp-report-2031")))
      expect_match(tail(notes$msgs, 1), "reserved", fixed = TRUE)
    }
    session$setInputs(a_mission = "hud2026001", a_save = 10)
    expect_match(tail(notes$msgs, 1), "already exists", fixed = TRUE)
    session$setInputs(a_mission = "", a_save = 11)
    expect_match(tail(notes$msgs, 1), "enter a mission name", fixed = TRUE)
    expect_equal(nrow(read_all_logs(root)$missions_all), n_m)
    expect_false(any(grepl("AZMP-REPORT", read_all_logs(root)$events$mission)))
  })
})

test_that("my queue: next actionable step per person, no reporting rows", {
  skip_if_no_shiny()
  root <- app_root()
  shiny::testServer(file.path(root, "app"), {
    fast_rebuild(environment(warn))
    session$setInputs(q_person = "lindsay")
    q <- queue_rows()
    expect_identical(paste(q$mission, q$dataset), "HUD2026001 Bottle")
    session$setInputs(q_person = "emily")
    q <- queue_rows()
    expect_true("HUD2026001 CTD" %in% paste(q$mission, q$dataset))
    expect_true(all(grepl("emily", q$current_owner)))
    session$setInputs(q_person = "lab")
    q <- queue_rows()
    expect_true(all(c("BCD2026666 Bottle", "CAR2026010 Bottle") %in% paste(q$mission, q$dataset)))
    expect_false(any(is_reporting_key(q$mission)))
    expect_false("DY2025150" %in% q$mission)                 # complete
    expect_false(is.unsorted(q$last_update))                  # oldest first
    session$setInputs(q_person = "")
    expect_equal(nrow(queue_rows()), 0)
    session$setInputs(q_person = "patrick")
    expect_equal(nrow(queue_rows()), 0)
  })
})

test_that("my queue: current year only (q_curyear) limits to missions of year_now", {
  skip_if_no_shiny()
  root <- app_root()
  add_mission(root, "OLD2019001", "AZMP", year = year_now - 3, datasets = "Bottle")
  add_mission(root, "CUR0001", "AZMP", year = year_now, datasets = "Bottle")
  shiny::testServer(file.path(root, "app"), {
    fast_rebuild(environment(warn))
    session$setInputs(q_person = "lab", q_curyear = FALSE)
    all_q <- queue_rows()
    expect_true(all(c("OLD2019001", "CUR0001") %in% all_q$mission))
    session$setInputs(q_curyear = TRUE)
    q <- queue_rows()
    expect_true(nrow(q) > 0)
    expect_true(all(!is.na(q$year) & q$year == year_now))
    expect_false("OLD2019001" %in% q$mission)
    expect_true("CUR0001" %in% q$mission)
    expect_setequal(paste(q$mission, q$dataset),
                    paste(all_q$mission, all_q$dataset)[!is.na(all_q$year) & all_q$year == year_now])
    expect_false(is.unsorted(q$last_update))
    expect_match(output$q_summary$html, sprintf("from %d missions waiting for", year_now), fixed = TRUE)
    # empty state mentions the filter
    session$setInputs(q_person = "lindsay")
    if (!nrow(queue_rows())) {
      expect_match(output$q_summary$html, "Current year only", fixed = TRUE)
    }
    session$setInputs(q_person = "patrick")
    expect_equal(nrow(queue_rows()), 0)
    expect_match(output$q_summary$html, "Current year only", fixed = TRUE)
    session$setInputs(q_curyear = FALSE)
    expect_match(output$q_summary$html, "Nothing is waiting for", fixed = TRUE)
    session$setInputs(q_person = "lab")
    expect_true("OLD2019001" %in% queue_rows()$mission)
  })
})

test_that("AZMP Reporting: chip cycle, run-once N/A no-op, milestone, Undo, mark all, add year", {
  skip_if_no_shiny()
  root <- app_root()
  shiny::testServer(file.path(root, "app"), {
    fast_rebuild(environment(warn))
    srv <- environment(warn)
    notes <- capture_notes(srv)
    p <- read_reporting_config(root)
    rstat <- function(prod, step, y = 2026) {
      rs <- reporting_status(read_all_logs(root)$report_events, p, y)
      rs$status[rs$product == prod & rs$step_id == step]
    }
    session$flushReact()
    expect_identical(rep_years(), c(2024L, 2025L, 2026L))
    expect_identical(r_year(), 2026L)
    key <- "AZMP-REPORT-2026"
    session$setInputs(cycle = list(m = key, d = "seaLevel", b = "", s = "02_doCalculations", nonce = 1))
    expect_identical(rstat("seaLevel", "02_doCalculations"), "In progress")
    expect_match(tail(notes$msgs, 1), "AZMP Reporting 2026", fixed = TRUE)
    session$setInputs(undo = 1)
    expect_identical(rstat("seaLevel", "02_doCalculations"), "Not started")
    # run-once default N/A: no write
    n <- nrow(read_all_logs(root)$report_events)
    session$setInputs(cycle = list(m = key, d = "areas", b = "", s = "01a_getAllDataFromClimate_runOnce", nonce = 2))
    expect_equal(nrow(read_all_logs(root)$report_events), n)
    # milestones cycle; Done is terminal
    session$setInputs(cycle = list(m = key, d = "seaLevel", b = "", s = "pushed_azmpdata", nonce = 3))
    expect_identical(rstat("seaLevel", "pushed_azmpdata"), "In progress")
    session$setInputs(cycle = list(m = key, d = "seaLevel", b = "", s = "plots_checked", nonce = 4))
    expect_identical(rstat("seaLevel", "plots_checked"), "Done")
    # rows never leak into mission tables
    expect_false(any(is_reporting_key(summ()$mission)))
    expect_false(any(is_reporting_key(state()$events$mission)))
    # Mark all scripts done (run-once untouched)
    session$setInputs(act = list(act = "rall", m = key, d = "seaLevel", nonce = 5))
    session$setInputs(r_all_go = 1)
    rs <- reporting_status(read_all_logs(root)$report_events, p, 2026)
    sl <- rs[rs$product == "seaLevel" & rs$kind == "script", ]
    expect_true(all(sl$status == "Done"))
    expect_equal(rsum()$k_done[rsum()$product == "seaLevel"], 6)
    # Edit modal: set Issue with a note and tag
    session$setInputs(act = list(act = "redit", m = key, d = "nao", nonce = 6))
    session$setInputs(r_step = "03_plot", r_status = "Issue", r_note = "axis wrong", r_tags = "Awaiting flag review")
    session$setInputs(r_save = 1)
    expect_identical(rstat("nao", "03_plot"), "Issue")
    r <- rsum()[rsum()$product == "nao", ]
    expect_identical(r$scripts_category, "attention")
    expect_identical(r$tags, "Awaiting flag review")
    # Filters
    session$setInputs(r_notpushed = TRUE)
    expect_equal(nrow(rsum_filtered()), 18)
    session$setInputs(r_notpushed = FALSE, r_incomplete = TRUE)
    expect_equal(nrow(rsum_filtered()), 18)
    expect_match(output$r_summary_line$html, "18 products · 1 run · 1 plots checked", fixed = TRUE)
    # Add a report year
    session$setInputs(r_add_year = 1)
    session$setInputs(r_new_year = 2027, r_add_go = 1)
    expect_true(2027L %in% rep_years())
    ev <- read_all_logs(root)$report_events
    expect_true(any(ev$mission == "AZMP-REPORT-2027" & ev$note == "Report year created"))
    expect_false("AZMP-REPORT-2027" %in% read_all_logs(root)$missions_all$mission)
  })
})

test_that("saves schedule one throttled status rebuild (leading edge), written via later()", {
  skip_if_no_shiny()
  root <- app_root()
  shiny::testServer(file.path(root, "app"), {
    srv <- environment(warn)
    assign("REBUILD_DELAY_S", 0.2, envir = parent.env(srv))
    unlink(file.path(root, c("OESD_DM_Status.html", "OESD_DM_Missions_Detail.csv", "OESD_DM_AZMP_Reporting.csv")))
    session$setInputs(cycle = list(m = "CAR2026010", d = "CTD", b = "", s = "received", nonce = 1))
    session$setInputs(cycle = list(m = "CAR2026010", d = "CTD", b = "", s = "received", nonce = 2))
    t0 <- Sys.time()
    while (get("rebuild_pending", srv) && Sys.time() - t0 < 5) later::run_now(0.1)
    expect_false(get("rebuild_pending", srv))
    expect_true(file.exists(file.path(root, "OESD_DM_Status.html")))
    expect_true(file.exists(file.path(root, "OESD_DM_Missions_Detail.csv")))
    expect_true(file.exists(file.path(root, "OESD_DM_AZMP_Reporting.csv")))
    df <- utils::read.csv(file.path(root, "OESD_DM_Missions_Detail.csv"), check.names = FALSE, colClasses = "character",
                          fileEncoding = "UTF-8-BOM")
    expect_identical(df[["Data received"]][df$Mission == "CAR2026010" & df$Dataset == "CTD"], "Done")
  })
})

test_that("BioChem 'Save as note' keeps whole-mission tags; About and rebuild work", {
  skip_if_no_shiny()
  root <- app_root()
  shiny::testServer(file.path(root, "app"), {
    fast_rebuild(environment(warn))
    srv <- environment(warn)
    notes <- capture_notes(srv)
    session$setInputs(bc_save_note = list(mission = "HUD2026001", text = "BioChem check 2026-12-11: 0 points",
                                          nonce = 1))
    ev <- read_all_logs(root)$events
    r <- ev[nrow(ev), ]
    expect_identical(c(r$mission, r$dataset, r$step_id, r$note, r$tags),
                     c("HUD2026001", "", "note", "BioChem check 2026-12-11: 0 points", "Descriptor check"))
    expect_match(output$about$html, "emily", fixed = TRUE)
    expect_match(output$about$html, "Damaged log lines skipped", fixed = TRUE)
    expect_match(output$about$html, "OESD_DM_Status.html", fixed = TRUE)
    expect_match(output$about$html, "OESD_DM_AZMP_Reporting.csv", fixed = TRUE)
    expect_match(output$about$html, "Report an issue or request a change", fixed = TRUE)
    expect_match(output$about$html, 'target="_blank"', fixed = TRUE)
    unlink(file.path(root, c("OESD_DM_Status.html", "OESD_DM_Missions_Detail.csv")))
    writeLines("old", file.path(root, "status.csv"))           # legacy name: removed by the rebuild
    session$setInputs(rebuild = 1)
    expect_true(file.exists(file.path(root, "OESD_DM_Status.html")))
    expect_true(file.exists(file.path(root, "OESD_DM_Missions_Detail.csv")))
    expect_false(file.exists(file.path(root, "status.csv")))
    expect_match(tail(notes$msgs, 1), "rebuilt", fixed = TRUE)
  })
})
