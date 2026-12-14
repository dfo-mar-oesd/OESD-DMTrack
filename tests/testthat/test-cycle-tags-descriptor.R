# next_status (click-to-cycle), tags, and descriptor validation.

# ---- next_status ---------------------------------------------------------------

test_that("next_status: every qc transition", {
  root <- local_tracker()
  from <- QC_STATUSES
  expect_identical(next_status(rep("qc", length(from)), from),
                   c("In progress", "Done", NA, "In progress", NA))
  expect_identical(next_status("qc", "Not started"), "In progress")
  expect_identical(next_status("qc", "In progress"), "Done")
  expect_identical(next_status("qc", "Done"), NA_character_)          # terminal (REVIEW V2-B3)
  expect_identical(next_status("qc", "Issue"), "In progress")
  expect_identical(next_status("qc", "N/A"), NA_character_)           # no-op
})

test_that("next_status: every submission transition", {
  root <- local_tracker()
  expect_identical(next_status(rep("submission", 5), SUBMISSION_STATUSES),
                   c("Submitted", "Accepted", NA, "Submitted", NA))
  expect_identical(next_status("submission", "Reload required"), "Submitted")   # resubmission
  expect_identical(next_status("submission", "Accepted"), NA_character_)
})

test_that("next_status recycles a length-1 kind over a status vector", {
  root <- local_tracker()
  expect_identical(next_status("qc", QC_STATUSES), c("In progress", "Done", NA, "In progress", NA))
})

test_that("next_status is vectorised over mixed kinds and never yields an invalid status", {
  root <- local_tracker()
  k <- c("qc", "submission", "qc", "submission")
  s <- c("In progress", "Submitted", "Issue", "Not started")
  expect_identical(next_status(k, s), c("Done", "Accepted", "In progress", "Submitted"))
  for (kind in c("qc", "submission")) {
    voc <- if (kind == "qc") QC_STATUSES else SUBMISSION_STATUSES
    nx <- next_status(kind, voc)
    expect_true(all(is.na(nx) | nx %in% voc))
    # following the cycle from Not started always ends at the complete status
    cur <- "Not started"
    for (i in 1:5) { n <- next_status(kind, cur); if (is.na(n)) break; cur <- n }
    expect_true(cur %in% COMPLETE_STATUSES)
  }
})

# ---- tags ----------------------------------------------------------------------

test_that("merge_tags applies only the user's additions and removals", {
  root <- local_tracker()
  # REVIEW B2 scenario: Marc added HPLC missing while Lindsay's form was open.
  expect_identical(merge_tags(now = c("Waiting for carbonate", "HPLC missing"),
                              snapshot = "Waiting for carbonate", selected = "Waiting for carbonate"),
                   c("Waiting for carbonate", "HPLC missing"))
  # a deliberate removal
  expect_identical(merge_tags(c("A", "B"), c("A", "B"), "B"), "B")
  # an addition
  expect_identical(merge_tags("A", "A", c("A", "C")), c("A", "C"))
  # removal of something someone else already removed
  expect_identical(merge_tags("B", c("A", "B"), "B"), "B")
  # clear all
  expect_identical(merge_tags(c("A", "B", "X"), c("A", "B"), character(0)), "X")
  expect_identical(merge_tags(character(0), character(0), character(0)), character(0))
  # no duplicates
  expect_identical(merge_tags(c("A", "B"), "A", c("A", "B")), c("A", "B"))
})

test_that("split_list / join_list", {
  root <- local_tracker()
  expect_identical(split_list("a; b;;c ;a"), c("a", "b", "c"))
  expect_identical(split_list(""), character(0))
  expect_identical(split_list(NA), character(0))
  expect_identical(split_list(character(0)), character(0))
  expect_identical(join_list(c(" a", "b", "", NA, "a")), "a;b")
  expect_identical(join_list(list(c("a", "b"), character(0), "c")), c("a;b", "", "c"))
  expect_identical(as_flag(c("TRUE", "t", "Yes", "y", "1", "FALSE", "", NA, "no")),
                   c(TRUE, TRUE, TRUE, TRUE, TRUE, FALSE, FALSE, FALSE, FALSE))
  expect_identical(as_flag(c(TRUE, NA, FALSE)), c(TRUE, FALSE, FALSE))
})

ev_rows <- function(...) {
  x <- data.frame(..., stringsAsFactors = FALSE)
  for (cc in c("user", "batch", "step_id", "status", "note")) if (is.null(x[[cc]])) x[[cc]] <- ""
  x[order(x$ts), ]
}

test_that("tag_layers: two layers, latest row wins, same-ts rows combine, empty clears", {
  root <- local_tracker()
  ev <- ev_rows(
    ts = c("2026-01-01T00:00:00Z", "2026-01-02T00:00:00Z", "2026-01-02T00:00:00Z",
           "2026-01-03T00:00:00Z", "2026-01-01T00:00:00Z", "2026-01-04T00:00:00Z"),
    mission = "M1",
    dataset = c("Bottle", "Bottle", "Bottle", "", "CTD", "CTD"),
    tags = c("Old tag", "HPLC missing", "Flags not loaded", "Descriptor check", "CTD depth issue", ""))
  lay <- tag_layers(ev, c("M1", "M1", "M1", "M2"), c("Bottle", "CTD", "", "Bottle"))
  expect_setequal(lay$dataset[[1]], c("HPLC missing", "Flags not loaded"))   # same-ts combined
  expect_identical(lay$mission[[1]], "Descriptor check")
  expect_identical(lay$dataset[[2]], character(0))                           # cleared by empty row
  expect_identical(lay$mission[[2]], "Descriptor check")
  expect_identical(lay$dataset[[3]], character(0))
  expect_identical(lay$mission[[4]], character(0))                           # unknown mission
  dt <- dataset_tags(ev, c("M1", "M1"), c("Bottle", "CTD"))
  expect_setequal(split_list(dt$tags[1]), c("HPLC missing", "Flags not loaded", "Descriptor check"))
  expect_identical(dt$tags[2], "Descriptor check")
  # REVIEW B6: an empty-tag whole-mission row clears the mission layer.
  ev2 <- rbind(ev, ev_rows(ts = "2026-01-05T00:00:00Z", mission = "M1", dataset = "", tags = ""))
  expect_identical(tag_layers(ev2, "M1", "CTD")$mission[[1]], character(0))
  expect_identical(tag_layers(ev[0, ], "M1", "Bottle")$dataset[[1]], character(0))
})

test_that("tags carried through status events in the logs (fixture + new writes)", {
  root <- local_tracker(fixtures = TRUE)
  s <- load_all(root)
  g <- grid_table(s$state, s$config)
  tg <- function(g, d) split_list(g$tags[g$mission == "HUD2026001" & g$dataset == d])
  expect_setequal(tg(g, "Bottle"), c("Flags not loaded", "Descriptor check"))
  expect_identical(tg(g, "CTD"), "Descriptor check")                        # mission layer only
  # A status write that carries the current dataset tags keeps them...
  now <- tag_layers(s$state$events, "HUD2026001", "Bottle")$dataset[[1]]
  append_event(root, "e", "HUD2026001", "Bottle", "", "lead_qc", "In progress", tags = join_list(now))
  g <- grid_table(read_all_logs(root), s$config)
  expect_setequal(tg(g, "Bottle"), c("Flags not loaded", "Descriptor check"))
  # ...an empty-tag dataset row clears the dataset layer but not the mission layer.
  append_event(root, "e", "HUD2026001", "Bottle", "", "note", "", note = "fixed", tags = "")
  g <- grid_table(read_all_logs(root), s$config)
  expect_identical(tg(g, "Bottle"), "Descriptor check")
  # clearing the whole mission: one empty-tag row per dataset plus the whole-mission row
  append_event(root, "e", "HUD2026001", c("", "Bottle", "CTD"), "", "note", "", note = "all clear", tags = "")
  g <- grid_table(read_all_logs(root), s$config)
  expect_true(all(g$tags[g$mission == "HUD2026001"] == ""))
})

test_that("tag pills escape HTML", {
  root <- local_tracker()
  expect_identical(tag_pills_html(""), "")
  expect_identical(tag_pills_html("a<b>;c"),
                   '<span class="tagpill">a&lt;b&gt;</span> <span class="tagpill">c</span>')
  expect_identical(tag_pills_html_v(c("a", "")), c('<span class="tagpill">a</span>', ""))
  expect_true(all(c("Descriptor check", "Waiting for carbonate", "HPLC missing") %in% ISSUE_TAGS))
})

# ---- descriptor validation -------------------------------------------------------

test_that("validate_descriptor accepts good descriptors", {
  root <- local_tracker()
  expect_identical(validate_descriptor(c("EN728", "BCD2026666", "LAT2025146", "JC28302"),
                                       c("32EV25728", "18VA26666", "35A325146", "740H25302"),
                                       c(2025, 2026, 2025, "2025")),
                   c("", "", "", ""))
})

test_that("validate_descriptor flags the 5 legacy descriptor problems", {
  root <- local_tracker()
  w <- validate_descriptor(c("BCD2016669", "HUD2002064", "HUD2000050", "FALL_AZMP_2026", "99022"),
                           c("18VA16696", "18HU03005", "18HU20050", "", "18HU99022"),
                           c(2016, 2002, 2000, 2026, 1999))
  expect_true(all(nzchar(w)))
  expect_match(w[1], "Descriptor ends in '696' but mission ends in '669'.", fixed = TRUE)
  expect_false(grepl("year", w[1]))
  expect_match(w[2], "Descriptor year '03' does not match year 2002.", fixed = TRUE)
  expect_match(w[2], "ends in '005' but mission ends in '064'", fixed = TRUE)
  expect_match(w[3], "Descriptor year '20' does not match year 2000.", fixed = TRUE)
  expect_false(grepl("ends in", w[3]))
  expect_identical(w[4], "Descriptor is missing.")
  expect_match(w[5], "no ship prefix", fixed = TRUE)
})

test_that("validate_descriptor edge cases", {
  root <- local_tracker()
  expect_identical(validate_descriptor("", "18HU26001", 2026), "Mission name is missing.")
  expect_identical(validate_descriptor(NA, "18HU26001", 2026), "Mission name is missing.")
  expect_match(validate_descriptor("HUD2026001", "1801", 2026), "too short")
  expect_identical(validate_descriptor("HUD2026001", " 18HU26001 ", " 2026 "), "")
  expect_identical(validate_descriptor("HUD2026001", "18HU26001", ""), "")           # no year -> no year check
  expect_match(validate_descriptor("99022", "", 1999), "no ship prefix.*missing")
  expect_length(validate_descriptor(c("A1", "B1"), "x", 2026), 2)                  # recycled
  expect_identical(validate_descriptor(character(0), character(0), character(0)), character(0))
})
