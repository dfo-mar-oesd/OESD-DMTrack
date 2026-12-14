# app_helpers.R -- small helpers used by the UI and server code of the app
#
# Depends on core.R and on the globals set in app.R (CONFIG, USER).

# x, or `default` when x is NULL, empty or "".
or_default <- function(x, default) if (is.null(x) || length(x) == 0 || identical(x, "")) default else x

# paste0() that returns character(0) for zero-row input (paste0 would give "").
p0 <- function(...) {
  if (any(lengths(list(...)) == 0)) character(0) else paste0(...)
}

# Display name of an owner key ("patrick" -> "Patrick (BioChem)").
owner_name <- function(owner) {
  nm <- CONFIG$people$name[match(owner, CONFIG$people$owner)]
  ifelse(is.na(nm), owner, nm)
}

# Owner key matching the logged-in user, if any (used as the queue default).
# Uses the optional `login` column of people.csv (comma-separated Windows
# logins), then falls back to matching the owner key or the name.
default_person <- function() {
  p <- CONFIG$people
  by_login <- vapply(p$login, function(l) USER %in% clean_user_id(trimws(strsplit(l, ",")[[1]])),
                     logical(1), USE.NAMES = FALSE)
  hit <- which(by_login)
  if (!length(hit)) {
    hit <- which(p$owner == USER | clean_user_id(p$name) == USER |
                   clean_user_id(sub("\\s.*$", "", p$name)) == USER)
  }
  if (length(hit)) p$owner[hit[1]] else ""
}

# Status vocabulary for a step kind, named by display label.
status_choices <- function(kind, step_id = "") {
  v <- if (identical(kind, "submission")) SUBMISSION_STATUSES else QC_STATUSES
  setNames(v, status_label(v, step_id))
}

# Steps required for one dataset (mission_datasets: all dataset names of the mission).
steps_for <- function(mission_row, dataset, mission_datasets) {
  if (is.null(mission_row) || !nrow(mission_row) || !nzchar(or_default(dataset, ""))) {
    return(CONFIG$routing[0, , drop = FALSE])
  }
  required_steps(mission_row, dataset, CONFIG$routing, CONFIG$programs, mission_datasets)
}

# Error message for the user, with a hint for file-access problems.
friendly_error <- function(e) {
  msg <- conditionMessage(e)
  if (grepl("cannot open|permission|No such file", msg, ignore.case = TRUE)) {
    msg <- paste0(msg, " -- check that the shared drive is connected and you can write to the log folder.")
  }
  msg
}

empty_state <- function(...) div(class = "empty-state", ...)

legend_html <- function() {
  HTML(paste0('<span class="st st-', names(STATUS_LEGEND), ' leg">', html_escape(STATUS_LEGEND),
              "</span>", collapse = " "))
}

# Standard issue tags plus any tag already used in the events.
tag_choices <- function(events) {
  used <- unlist(lapply(unique(events$tags), split_list))
  sort(unique(c(ISSUE_TAGS, used)))
}

# Carbonate default for a new mission (SPEC_v4): HL2 or the AZOMP group.
default_has_carbonate <- function(program) {
  identical(program, "HL2") || identical(program_group(program, CONFIG$programs), "AZOMP")
}
