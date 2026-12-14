# core.R -- shared library for OESD DMTrack
#
# Used by the Shiny app (app/app.R) and by import/import_legacy.R. Base R only.
# Specs: docs/SPEC.md, overridden in order by SPEC_v2.md, SPEC_v3_reporting.md
# and SPEC_v4.md. The frozen public API (with return shapes) is docs/API.md.
#
# ---------------------------------------------------------------------------
# PUBLIC API (stable signatures -- the import script depends on these)
# ---------------------------------------------------------------------------
#
#' tracker_root()
#'   Folder that contains config/ and log/. Uses env var TRACKER_ROOT if set,
#'   otherwise the parent of the app/ folder this file lives in.
#'
#' current_user()            -> cleaned user id of the person running R
#' clean_user_id(x)          -> lowercase, non [a-z0-9._-] replaced by "_"
#' now_utc()                 -> "YYYY-MM-DDTHH:MM:SSZ"
#'
#' read_config(root)         -> list(programs, routing, people)
#'   people.csv may have an optional `login` column (comma-separated Windows
#'   logins) used to recognise the person running the app.
#' read_all_logs(root)       -> list(missions, missions_all, datasets, events,
#'                                  report_events, problems)
#'   missions/datasets are reduced with latest() and filtered to active rows.
#'   `problems` = data.frame(file, bad_lines) for log lines that could not be
#'   parsed (they are skipped; every good line is kept).
#' latest(df, keys)          -> last row per key (by ts, then file name, then row)
#'
#' Log files are log/<kind>_<user>__<host>.log (CSV content; .log so Excel doesn't
#' open/lock them). Older log/<kind>_<user>.csv files are still read.
#'
#' append_mission(root, user, mission, descriptor, year, program,
#'                season = "", has_carbonate = FALSE, active = TRUE, ts = NULL)
#' append_dataset(root, user, mission, dataset, batches = "", active = TRUE,
#'                ts = NULL)
#' append_event(root, user, mission, dataset, batch = "", step_id, status,
#'              note = "", tags = "", ts = NULL)
#'   All three are vectorised: pass equal-length vectors (length-1 values are
#'   recycled) and ONE write appends every row to log/<log_file_name(kind, user)>.
#'   `batches` and `tags` may be ";"-joined strings or a list of character
#'   vectors (joined for you). Notes: step_id = "note", status = "".
#'   Line breaks in text are replaced by " / " so one record = one line.
#'   ts = NULL (the default) means "now, but at least 1 s after the newest
#'   existing row for the same mission", so a save always sorts after the
#'   state the user saw, even with a slow PC clock. Pass an explicit ts (e.g.
#'   the import) to use it as-is. Invalid status values raise an error before
#'   anything is written. Each returns the written data.frame invisibly.
#'
#' validate_descriptor(mission, descriptor, year)
#'   Vectorised. Returns "" when fine, otherwise a human-readable warning.
#'
#' required_steps(mission_row, dataset_name, routing, programs, mission_datasets = NULL)
#' status_table(state, config)   -> one row per required (mission, dataset, batch, step)
#' grid_table(state, config)     -> one row per (mission, dataset), a column per step_id
#' tag_layers(events, mission, dataset) -> list(mission = , dataset = ) current tags
#' step_owner(step_id, status, routing_owner) -> who acts next on a step
#'
#' Status vocab: QC_STATUSES, SUBMISSION_STATUSES, COMPLETE_STATUSES,
#'   ATTENTION_STATUSES, ISSUE_TAGS. Colour helpers: status_category(),
#'   status_label(), status_cell_html(), status_css().
# ---------------------------------------------------------------------------


# ---- Vocabularies ----------------------------------------------------------

QC_STATUSES <- c("Not started", "In progress", "Done", "Issue", "N/A")
SUBMISSION_STATUSES <- c("Not started", "Submitted", "Accepted", "Reload required", "N/A")
ALL_STATUSES <- unique(c(QC_STATUSES, SUBMISSION_STATUSES))
COMPLETE_STATUSES <- c("Done", "Accepted", "N/A")
ATTENTION_STATUSES <- c("Issue", "Reload required")

ISSUE_TAGS <- c(
  "6 flags remaining", "Bottle QC not loaded", "Flags not loaded", "HPLC missing",
  "Duplicates in BioChem", "BioChem count mismatch", "Waiting for carbonate",
  "Awaiting flag review", "QC from BioChem", "Compare with BioChem before load",
  "CTD depth issue", "Descriptor check"
)

LOG_COLUMNS <- list(
  missions = c("ts", "user", "mission", "descriptor", "year", "program", "season",
               "has_carbonate", "active"),
  datasets = c("ts", "user", "mission", "dataset", "batches", "active"),
  events   = c("ts", "user", "mission", "dataset", "batch", "step_id", "status",
               "note", "tags")
)

# Key separator for pasted composite keys (never appears in user text).
KEY_SEP <- "\x1f"

# v2 step ids: eo_qc was renamed dm_qc; lab_qc was dropped (old rows stay in
# the history but no longer count). Applied when reading config and logs, so
# old .log files and an old routing.csv keep working.
LEGACY_STEP_MAP <- c(eo_qc = "dm_qc")
DROPPED_STEPS <- c(lab_qc = "Lab QC (old step)")
# Display labels for the canonical steps (used instead of older config labels).
STEP_LABELS <- c(received = "Data received", lead_qc = "Lead QC", dm_qc = "DM QC",
                 biochem = "BioChem", cioos = "CIOOS", ocads = "OCADS", sdg = "SDG",
                 cchdo = "CCHDO")

# AZMP Reporting (SPEC_v3): report years are stored as pseudo-missions.
REPORT_PREFIX <- "AZMP-REPORT-"
is_reporting_key <- function(x) startsWith(as.character(x), REPORT_PREFIX)
reporting_key <- function(year) paste0(REPORT_PREFIX, year)

map_step_ids <- function(x) {
  hit <- x %in% names(LEGACY_STEP_MAP)
  x[hit] <- LEGACY_STEP_MAP[x[hit]]
  x
}


# ---- Small utilities ---------------------------------------------------------

# Remember where this file was sourced from, so tracker_root() works no matter
# what the working directory is (e.g. when the import script sources it).
.tracker_core_file <- (function() {
  for (fr in rev(sys.frames())) {
    f <- tryCatch(get0("ofile", envir = fr, inherits = FALSE), error = function(e) NULL)
    if (is.character(f) && length(f) == 1) {
      return(normalizePath(f, winslash = "/", mustWork = FALSE))
    }
  }
  NA_character_
})()

tracker_root <- function() {
  env <- Sys.getenv("TRACKER_ROOT", "")
  if (nzchar(env)) return(normalizePath(env, winslash = "/", mustWork = FALSE))
  if (!is.na(.tracker_core_file)) {
    root <- dirname(dirname(dirname(.tracker_core_file)))   # app/R/core.R -> root
    if (dir.exists(file.path(root, "config"))) return(root)
  }
  wd <- normalizePath(getwd(), winslash = "/", mustWork = FALSE)
  if (basename(wd) == "app") return(dirname(wd))
  wd
}

clean_user_id <- function(x) {
  x <- tolower(trimws(as.character(x)))
  x <- gsub("[^a-z0-9._-]", "_", x)
  ifelse(nzchar(x), x, "unknown")
}

current_user <- function() {
  u <- Sys.getenv("USERNAME", "")
  if (!nzchar(u)) u <- tryCatch(Sys.info()[["user"]], error = function(e) "")
  clean_user_id(u)
}

now_utc <- function() format(Sys.time(), "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")

# Format a stored UTC timestamp for display in local time ("2026-12-08 14:03").
format_ts <- function(ts) {
  p <- as.POSIXct(ts, format = "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  out <- format(p, "%Y-%m-%d %H:%M", tz = "")
  out[is.na(p)] <- ""
  out
}

# "a; b;;c" -> c("a", "b", "c")
split_list <- function(x) {
  if (length(x) == 0 || is.na(x) || !nzchar(x)) return(character(0))
  out <- trimws(strsplit(x, ";", fixed = TRUE)[[1]])
  unique(out[nzchar(out)])
}

# c("a","b") -> "a;b". A list gives one joined string per element.
join_list <- function(x) {
  if (is.list(x)) return(vapply(x, join_list, character(1)))
  x <- trimws(as.character(x))
  paste(unique(x[!is.na(x) & nzchar(x)]), collapse = ";")
}

as_flag <- function(x) {
  if (is.logical(x)) return(!is.na(x) & x)
  toupper(trimws(as.character(x))) %in% c("TRUE", "T", "YES", "Y", "1")
}

flag_chr <- function(x) ifelse(as_flag(x), "TRUE", "FALSE")

empty_df <- function(cols) {
  as.data.frame(setNames(replicate(length(cols), character(0), simplify = FALSE), cols),
                stringsAsFactors = FALSE)
}

make_key <- function(...) paste(..., sep = KEY_SEP)

# "CTD" if the dataset name starts with CTD, otherwise "Bottle".
dataset_type <- function(dataset) {
  ifelse(grepl("^\\s*CTD", dataset, ignore.case = TRUE), "CTD", "Bottle")
}

html_escape <- function(x) {
  x <- gsub("&", "&amp;", as.character(x), fixed = TRUE)
  x <- gsub("<", "&lt;", x, fixed = TRUE)
  x <- gsub(">", "&gt;", x, fixed = TRUE)
  gsub("\"", "&quot;", x, fixed = TRUE)
}


# ---- Reading -----------------------------------------------------------------

read_csv_chr <- function(file, cols = NULL) {
  df <- tryCatch(
    utils::read.csv(file, colClasses = "character", na.strings = character(0),
                    check.names = FALSE, fileEncoding = "UTF-8-BOM",
                    stringsAsFactors = FALSE),
    error = function(e) NULL
  )
  if (is.null(cols)) return(df)
  if (is.null(df) || nrow(df) == 0) return(empty_df(cols))
  for (cc in setdiff(cols, names(df))) df[[cc]] <- rep("", nrow(df))
  df <- df[cols]
  df[is.na(df)] <- ""
  df
}

read_config <- function(root = tracker_root()) {
  cfg <- file.path(root, "config")
  need <- list(
    programs = c("program", "group", "description"),
    routing  = c("group", "dataset_type", "order", "step_id", "step_label", "kind",
                 "scope", "condition", "owner"),
    people   = c("owner", "name")
  )
  out <- lapply(names(need), function(nm) {
    f <- file.path(cfg, paste0(nm, ".csv"))
    if (!file.exists(f)) stop("Config file not found: ", f)
    df <- read_csv_chr(f)
    if (is.null(df)) stop("Could not read config file: ", f)
    miss <- setdiff(need[[nm]], names(df))
    if (length(miss)) stop("Config file ", f, " is missing column(s): ", paste(miss, collapse = ", "))
    df[] <- lapply(df, trimws)
    df
  })
  names(out) <- names(need)
  if (!("login" %in% names(out$people))) out$people$login <- rep("", nrow(out$people))
  r <- out$routing
  r$step_id <- map_step_ids(r$step_id)
  r <- r[!(r$step_id %in% names(DROPPED_STEPS)), , drop = FALSE]
  known <- r$step_id %in% names(STEP_LABELS)
  r$step_label[known] <- STEP_LABELS[r$step_id[known]]
  out$routing <- r
  out$routing$order <- as.numeric(out$routing$order)
  out$routing <- out$routing[order(out$routing$group, out$routing$dataset_type,
                                   out$routing$order), , drop = FALSE]
  out
}

log_files <- function(root, kind = c("missions", "datasets", "events")) {
  dir <- file.path(root, "log")
  if (!dir.exists(dir)) return(character(0))
  pat <- sprintf("^(%s)_.*\\.(log|csv)$", paste(kind, collapse = "|"))
  sort(list.files(dir, pattern = pat, full.names = TRUE))
}

TS_PATTERN <- "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$"

# Parse one CSV record into fields; NULL if it can't be parsed cleanly.
parse_record <- function(x) {
  tryCatch(
    scan(text = x, what = "", sep = ",", quote = "\"", quiet = TRUE,
         na.strings = character(0), strip.white = FALSE, encoding = "UTF-8",
         blank.lines.skip = FALSE),
    warning = function(w) NULL, error = function(e) NULL
  )
}

#' Read one log file, tolerating damage.
#' Every line that parses into the right number of fields with a valid
#' timestamp is kept; anything else (a half-written line after a network drop,
#' a line glued onto it, an unterminated quote) is skipped and counted.
#' Lines that don't start with a timestamp are treated as the continuation of
#' the previous record (old notes that contained line breaks).
#' Returns list(df, bad) where bad is the number of skipped records.
read_log_file <- function(file, cols) {
  lines <- tryCatch(readLines(file, encoding = "UTF-8", warn = FALSE), error = function(e) NULL)
  if (is.null(lines)) return(list(df = empty_df(cols), bad = 1L))
  lines <- sub("\r$", "", lines)
  if (length(lines)) lines[1] <- sub("^\xef\xbb\xbf", "", lines[1], useBytes = TRUE)
  if (!length(lines)) return(list(df = empty_df(cols), bad = 0L))
  rec_start <- grepl("^\"?[0-9]{4}-[0-9]{2}-[0-9]{2}T", lines)
  if (rec_start[1]) {
    header <- cols                      # header-less file
  } else {
    header <- parse_record(lines[1])
    if (is.null(header) || !("ts" %in% header)) header <- cols
    lines <- lines[-1]; rec_start <- rec_start[-1]
  }
  keep <- nzchar(trimws(lines))
  lines <- lines[keep]; rec_start <- rec_start[keep]
  if (!length(lines)) return(list(df = empty_df(cols), bad = 0L))
  grp <- cumsum(rec_start)
  orphan <- sum(grp == 0)               # continuation lines with no record before them
  groups <- split(lines[grp > 0], grp[grp > 0])
  records <- vapply(groups, paste, character(1), collapse = "\n")
  fields <- lapply(records, parse_record)
  ts_col <- match("ts", header)
  valid <- function(v) length(v) == length(header) && grepl(TS_PATTERN, v[ts_col])
  ok <- vapply(fields, valid, logical(1))
  # A group of several lines that fails to parse is usually a good record
  # followed by a damaged line (e.g. a write cut inside its timestamp). Retry
  # the first line alone; if it parses, only the extra lines count as bad.
  extra_bad <- 0L
  for (i in which(!ok & lengths(groups) > 1)) {
    v <- parse_record(groups[[i]][1])
    if (valid(v)) {
      fields[[i]] <- v
      ok[i] <- TRUE
      extra_bad <- extra_bad + length(groups[[i]]) - 1L
    }
  }
  bad <- as.integer(sum(!ok) + extra_bad + (orphan > 0))
  if (!any(ok)) return(list(df = empty_df(cols), bad = bad))
  m <- matrix(unlist(fields[ok], use.names = FALSE), ncol = length(header), byrow = TRUE)
  df <- as.data.frame(m, stringsAsFactors = FALSE)
  names(df) <- header
  for (cc in setdiff(cols, names(df))) df[[cc]] <- rep("", nrow(df))
  df <- df[cols]
  df[is.na(df)] <- ""
  rownames(df) <- NULL
  list(df = df, bad = bad)
}

# Parsed log files are cached by (path, size, mtime): only files that changed
# since the last read are parsed again (one user's small file after a click).
.log_cache <- new.env(parent = emptyenv())

read_log_file_cached <- function(file, cols) {
  info <- file.info(file, extra_cols = FALSE)
  sig <- paste(info$size, as.numeric(info$mtime))
  hit <- .log_cache[[file]]
  if (!is.null(hit) && identical(hit$sig, sig)) return(hit$value)
  value <- read_log_file(file, cols)
  assign(file, list(sig = sig, value = value), envir = .log_cache)
  value
}

#' All rows of one log kind. attr(, "problems") = data.frame(file, bad_lines).
read_log_kind <- function(root, kind) {
  cols <- LOG_COLUMNS[[kind]]
  files <- log_files(root, kind)
  parts <- lapply(files, read_log_file_cached, cols = cols)
  df <- do.call(rbind, c(list(empty_df(cols)), lapply(parts, `[[`, "df")))
  rownames(df) <- NULL
  bad <- vapply(parts, `[[`, integer(1), "bad")
  attr(df, "problems") <- data.frame(file = basename(files)[bad > 0], bad_lines = bad[bad > 0],
                                     stringsAsFactors = FALSE)
  df
}

#' Keep the latest row per key. Order: ts, then file name, then row in file
#' (rows arrive from read_log_kind in file-name/row order).
latest <- function(df, keys) {
  if (nrow(df) == 0) return(df)
  df <- df[order(df$ts, seq_len(nrow(df)), method = "radix"), , drop = FALSE]
  k <- do.call(make_key, unname(as.list(df[keys])))
  df <- df[!duplicated(k, fromLast = TRUE), , drop = FALSE]
  rownames(df) <- NULL
  df
}

read_all_logs <- function(root = tracker_root()) {
  m_raw <- read_log_kind(root, "missions")
  m_all <- latest(m_raw, "mission")
  m_all$has_carbonate <- as_flag(m_all$has_carbonate)
  m_all$active <- as_flag(m_all$active)
  m_all$year <- suppressWarnings(as.integer(m_all$year))
  m_all <- m_all[nzchar(m_all$mission) & !is_reporting_key(m_all$mission), , drop = FALSE]
  missions <- m_all[m_all$active, , drop = FALSE]
  missions <- missions[order(-missions$year, missions$mission), , drop = FALSE]
  rownames(missions) <- NULL

  d_raw <- read_log_kind(root, "datasets")
  ds <- latest(d_raw, c("mission", "dataset"))
  ds$active <- as_flag(ds$active)
  ds <- ds[ds$active & nzchar(ds$dataset) & ds$mission %in% missions$mission, , drop = FALSE]
  rownames(ds) <- NULL

  ev <- read_log_kind(root, "events")
  # AZMP Reporting rows (pseudo-missions AZMP-REPORT-<year>) are kept apart so
  # nothing mission-related ever sees them.
  rep_ev <- ev[is_reporting_key(ev$mission), , drop = FALSE]
  ev <- ev[!is_reporting_key(ev$mission), , drop = FALSE]
  ev$step_id <- map_step_ids(ev$step_id)
  problems <- rbind(attr(m_raw, "problems"), attr(d_raw, "problems"), attr(ev, "problems"))
  ev <- ev[order(ev$ts, seq_len(nrow(ev)), method = "radix"), , drop = FALSE]
  rownames(ev) <- NULL
  rep_ev <- rep_ev[order(rep_ev$ts, seq_len(nrow(rep_ev)), method = "radix"), , drop = FALSE]
  rownames(rep_ev) <- NULL

  list(missions = missions, missions_all = m_all, datasets = ds, events = ev,
       report_events = rep_ev, problems = problems)
}


# ---- Writing -----------------------------------------------------------------

csv_quote <- function(x) paste0("\"", gsub("\"", "\"\"", x, fixed = TRUE), "\"")

# Text as UTF-8 without mangling: strings that are already valid UTF-8 are only
# marked as such; anything else (e.g. latin1/CP1252 native text) is converted.
to_utf8 <- function(x) {
  x <- as.character(x)
  x[is.na(x)] <- ""
  conv <- Encoding(x) == "latin1" | !validUTF8(x)
  x[conv] <- enc2utf8(x[conv])
  Encoding(x[!conv]) <- "UTF-8"
  x
}

# Does the file end with a newline? (FALSE for a half-written last line.)
ends_with_newline <- function(f) {
  n <- file.size(f)
  if (is.na(n) || n == 0) return(TRUE)
  con <- file(f, "rb")
  on.exit(close(con))
  seek(con, n - 1)
  identical(readBin(con, "raw", 1), as.raw(0x0a))
}

# Name of this PC, cleaned like a user id, used in log file names so the same
# login on two PCs writes two files (no two machines append to one file on
# the share). COMPUTERNAME on Windows, else the node name. Set the env var
# TRACKER_HOST to override it ("none" or "" = no computer part, as in older
# versions; use "none" on Windows, where an empty variable counts as unset).
log_host <- function() {
  h <- Sys.getenv("TRACKER_HOST", unset = NA)
  if (!is.na(h) && tolower(trimws(h)) == "none") return("")
  if (is.na(h)) {
    h <- Sys.getenv("COMPUTERNAME", "")
    if (!nzchar(h)) h <- tryCatch(Sys.info()[["nodename"]], error = function(e) "")
  }
  if (!nzchar(trimws(h))) return("")
  clean_user_id(sub("\\..*$", "", h))   # drop any domain part (pc.dfo-mpo.gc.ca)
}

#' File name the given user writes for a log kind on this PC:
#' "<kind>_<user>__<host>.log", or "<kind>_<user>.log" when log_host() is ""
#' and for the system user "import" (one writer; the import checks that name).
#' Readers take every <kind>_*.log/.csv file, so old names keep working; the
#' user always comes from the `user` column, never from the file name.
log_file_name <- function(kind, user) {
  user <- clean_user_id(user)
  host <- if (identical(user, "import")) "" else log_host()
  if (nzchar(host)) sprintf("%s_%s__%s.log", kind, user, host) else sprintf("%s_%s.log", kind, user)
}

#' Append rows to log/<kind>_<user>__<host>.log (see log_file_name()) as
#' quoted UTF-8 CSV with "\n" endings.
#' Writes the header if the file is new or empty, repairs a missing final
#' newline first, and flattens line breaks inside fields to " / ".
write_log <- function(root, kind, user, df) {
  dir <- file.path(root, "log")
  if (!dir.exists(dir)) dir.create(dir, recursive = TRUE)
  f <- file.path(dir, log_file_name(kind, user))
  cols <- LOG_COLUMNS[[kind]]
  df <- df[cols]
  df[] <- lapply(df, function(x) gsub("[ \t]*(\r\n|\r|\n)[ \t]*", " / ", to_utf8(x), useBytes = FALSE))
  txt <- paste0(do.call(paste, c(lapply(df, csv_quote), sep = ",")), "\n", collapse = "")
  new_file <- !file.exists(f) || isTRUE(file.size(f) == 0)
  if (new_file) {
    txt <- paste0(paste(csv_quote(cols), collapse = ","), "\n", txt)
  } else if (!ends_with_newline(f)) {
    txt <- paste0("\n", txt)
  }
  con <- file(f, open = "ab")
  on.exit(close(con))
  writeBin(charToRaw(txt), con)
  invisible(df)
}

# Timestamp for a new write: now, but at least 1 s after the newest existing
# row of this kind for any of the given missions (see append_event docs).
next_ts <- function(root, kind, missions) {
  now <- now_utc()
  old <- read_log_kind(root, kind)
  ts <- old$ts[old$mission %in% missions]
  ts <- ts[grepl(TS_PATTERN, ts)]
  if (!length(ts)) return(now)
  after <- format(as.POSIXct(max(ts), format = "%Y-%m-%dT%H:%M:%SZ", tz = "UTC") + 1,
                  "%Y-%m-%dT%H:%M:%SZ", tz = "UTC")
  max(now, after)
}

# Build a data.frame from equal-length (or length-1) vectors, failing clearly.
recycle_df <- function(...) {
  args <- list(...)
  n <- max(lengths(args))
  bad <- names(args)[!(lengths(args) %in% c(1, n))]
  if (length(bad)) stop("Arguments must have length 1 or ", n, ": ", paste(bad, collapse = ", "))
  as.data.frame(lapply(args, function(x) rep_len(as.character(x), n)), stringsAsFactors = FALSE)
}

append_mission <- function(root, user, mission, descriptor, year, program, season = "",
                           has_carbonate = FALSE, active = TRUE, ts = NULL) {
  mission <- trimws(mission)
  if (any(!nzchar(mission))) stop("Mission name is required.")
  if (is.null(ts)) ts <- next_ts(root, "missions", mission)
  df <- recycle_df(ts = ts, user = clean_user_id(user), mission = mission,
                   descriptor = trimws(descriptor), year = year, program = program,
                   season = season, has_carbonate = flag_chr(has_carbonate),
                   active = flag_chr(active))
  write_log(root, "missions", user, df)
}

append_dataset <- function(root, user, mission, dataset, batches = "", active = TRUE,
                           ts = NULL) {
  if (is.list(batches)) batches <- join_list(batches)
  batches <- vapply(as.character(batches), function(b) join_list(split_list(b)), character(1),
                    USE.NAMES = FALSE)
  mission <- trimws(mission)
  if (any(!nzchar(mission) | !nzchar(trimws(dataset)))) stop("Mission and dataset names are required.")
  if (is.null(ts)) ts <- next_ts(root, "datasets", mission)
  df <- recycle_df(ts = ts, user = clean_user_id(user), mission = mission,
                   dataset = trimws(dataset), batches = batches, active = flag_chr(active))
  write_log(root, "datasets", user, df)
}

append_event <- function(root, user, mission, dataset, batch = "", step_id, status,
                         note = "", tags = "", ts = NULL) {
  if (is.list(tags)) tags <- join_list(tags)
  mission <- trimws(mission)
  if (any(!nzchar(mission))) stop("Mission name is required.")
  df <- recycle_df(ts = "", user = clean_user_id(user), mission = mission,
                   dataset = dataset, batch = batch, step_id = step_id, status = status,
                   note = note, tags = tags)
  is_note <- df$step_id == "note"
  bad <- (is_note & nzchar(df$status)) | (!is_note & !(df$status %in% ALL_STATUSES))
  if (any(bad)) {
    stop("Invalid status value(s): ", paste(unique(df$status[bad]), collapse = ", "),
         ". Allowed: ", paste(ALL_STATUSES, collapse = ", "), " (empty for notes).")
  }
  if (is.null(ts)) ts <- next_ts(root, "events", unique(mission))
  df$ts <- rep_len(as.character(ts), nrow(df))
  write_log(root, "events", user, df)
}


# ---- Validation ----------------------------------------------------------------

validate_descriptor <- function(mission, descriptor, year) {
  n <- max(length(mission), length(descriptor), length(year))
  mission <- rep_len(trimws(as.character(mission)), n)
  descriptor <- rep_len(trimws(as.character(descriptor)), n)
  year <- rep_len(trimws(as.character(year)), n)
  vapply(seq_len(n), function(i) {
    m <- mission[i]; d <- descriptor[i]; y <- year[i]
    msgs <- character(0)
    if (is.na(m) || !nzchar(m)) return("Mission name is missing.")
    if (!grepl("^[A-Za-z]", m)) msgs <- c(msgs, "Mission name has no ship prefix.")
    if (is.na(d) || !nzchar(d)) return(paste(c(msgs, "Descriptor is missing."), collapse = " "))
    nd <- nchar(d)
    if (nd < 5) return(paste(c(msgs, "Descriptor is too short."), collapse = " "))
    d_yy <- substr(d, nd - 4, nd - 3)
    d_last3 <- substr(d, nd - 2, nd)
    m_last3 <- substr(m, max(1, nchar(m) - 2), nchar(m))
    if (!is.na(y) && nzchar(y) && d_yy != substr(y, nchar(y) - 1, nchar(y))) {
      msgs <- c(msgs, sprintf("Descriptor year '%s' does not match year %s.", d_yy, y))
    }
    if (d_last3 != m_last3) {
      msgs <- c(msgs, sprintf("Descriptor ends in '%s' but mission ends in '%s'.", d_last3, m_last3))
    }
    paste(msgs, collapse = " ")
  }, character(1))
}


# ---- Routing and derived tables ------------------------------------------------

program_group <- function(program, programs) programs$group[match(program, programs$program)]

# A bottle split carries carbonate data if its name says so.
CARBONATE_PATTERN <- "\\b(carbonate|dic|tic|alkalinity|ta|ph|pco2)\\b"

is_carbonate_split <- function(dataset) {
  dataset_type(dataset) == "Bottle" & grepl(CARBONATE_PATTERN, dataset, ignore.case = TRUE, perl = TRUE)
}

#' Do the carbonate-conditional steps (OCADS/SDG/CCHDO) apply to this dataset?
#' Needs has_carbonate = TRUE on the mission, and the dataset must be either a
#' carbonate split (name matches CARBONATE_PATTERN) or exactly "Bottle" when
#' the mission has no carbonate split -- so the submissions are never tracked
#' twice. mission_datasets = all dataset names of the mission (NULL = unknown,
#' in which case "Bottle" qualifies).
carbonate_applies <- function(has_carbonate, dataset, mission_datasets = NULL) {
  other_split <- any(is_carbonate_split(setdiff(mission_datasets, dataset)))
  as_flag(has_carbonate) &
    (is_carbonate_split(dataset) | (trimws(dataset) == "Bottle" & !other_split))
}

#' Steps required for one dataset of one mission (rows of routing.csv, in order).
#' mission_row: one-row data.frame or list with program and has_carbonate.
#' mission_datasets: all dataset names of the mission (for carbonate routing).
required_steps <- function(mission_row, dataset_name, routing, programs, mission_datasets = NULL) {
  group <- program_group(mission_row$program, programs)
  if (length(group) != 1 || is.na(group)) return(routing[0, , drop = FALSE])
  r <- routing[routing$group == group & routing$dataset_type == dataset_type(dataset_name), ,
               drop = FALSE]
  if (!carbonate_applies(mission_row$has_carbonate, dataset_name, mission_datasets)) {
    r <- r[r$condition != "carbonate", , drop = FALSE]
  }
  r <- r[order(r$order), , drop = FALSE]
  rownames(r) <- NULL
  r
}

#' Who acts next on a step, given its current status (vectorised).
#' The routing owner applies, except BioChem: Emily sends the data (Not
#' started / In progress / Reload required) and Patrick acts once it has been
#' "Submitted" (shown as "Sent to Patrick").
step_owner <- function(step_id, status, routing_owner) {
  ifelse(step_id == "biochem", ifelse(status == "Submitted", "patrick", "emily"), routing_owner)
}

#' Current status of every required (mission, dataset, batch, step).
#' Columns: mission, dataset, dataset_type, batch, step_id, step_label, kind,
#' scope, owner, order, status, ts, user, note, tags.
#' owner is the person who acts next (see step_owner()).
#' For a batch-scope step with no event for its batch, an event recorded with
#' batch "" (e.g. from before batches were defined) is used as the fallback.
status_table <- function(state, config) {
  ms <- state$missions
  ds <- state$datasets
  cols <- c("mission", "dataset", "dataset_type", "batch", "step_id", "step_label", "kind",
            "scope", "owner", "order", "status", "ts", "user", "note", "tags")
  if (nrow(ds) == 0) {
    out <- empty_df(cols); out$order <- numeric(0); return(out)
  }
  ds_by_m <- split(ds$dataset, ds$mission)
  memo <- new.env(parent = emptyenv())   # routing rows per (group, type, carbonate)
  parts <- lapply(seq_len(nrow(ds)), function(i) {
    m <- ms[match(ds$mission[i], ms$mission), , drop = FALSE]
    mk <- paste(program_group(m$program, config$programs), dataset_type(ds$dataset[i]),
                carbonate_applies(m$has_carbonate, ds$dataset[i], ds_by_m[[ds$mission[i]]]))
    steps <- memo[[mk]]
    if (is.null(steps)) {
      steps <- required_steps(m, ds$dataset[i], config$routing, config$programs,
                              ds_by_m[[ds$mission[i]]])
      assign(mk, steps, envir = memo)
    }
    if (nrow(steps) == 0) return(NULL)
    b <- split_list(ds$batches[i])
    if (length(b) == 0) b <- ""
    batch_list <- lapply(steps$scope, function(s) if (s == "batch") b else "")
    idx <- rep(seq_len(nrow(steps)), lengths(batch_list))
    data.frame(mission = ds$mission[i], dataset = ds$dataset[i],
               dataset_type = dataset_type(ds$dataset[i]),
               batch = unlist(batch_list),
               steps[idx, c("step_id", "step_label", "kind", "scope", "owner", "order")],
               stringsAsFactors = FALSE)
  })
  st <- do.call(rbind, parts)
  if (is.null(st)) {
    out <- empty_df(cols); out$order <- numeric(0); return(out)
  }
  ev <- state$events[state$events$step_id != "note", , drop = FALSE]
  ev <- latest(ev, c("mission", "dataset", "batch", "step_id"))
  ev_key <- make_key(ev$mission, ev$dataset, ev$batch, ev$step_id)
  hit <- match(make_key(st$mission, st$dataset, st$batch, st$step_id), ev_key)
  miss <- is.na(hit) & st$scope == "batch" & nzchar(st$batch)
  hit[miss] <- match(make_key(st$mission, st$dataset, "", st$step_id)[miss], ev_key)
  pick <- function(col, default) ifelse(is.na(hit), default, ev[[col]][hit])
  st$status <- pick("status", "Not started")
  st$status[!nzchar(st$status)] <- "Not started"
  st$ts <- pick("ts", "")
  st$user <- pick("user", "")
  st$note <- pick("note", "")
  st$tags <- pick("tags", "")
  st$owner <- step_owner(st$step_id, st$status, st$owner)
  rownames(st) <- NULL
  st[cols]
}

#' Combine one step's statuses across batches into a single summary.
combine_status <- function(s) {
  if (length(s) == 0) return("")
  if (length(s) == 1) return(s)
  done <- s %in% COMPLETE_STATUSES
  if (all(done)) {
    u <- unique(s)
    return(if (length(u) == 1) u else setdiff(u, "N/A")[1])
  }
  att <- s[s %in% ATTENTION_STATUSES]
  if (length(att)) return(att[1])
  if (all(s == "Not started")) return("Not started")
  sprintf("%d/%d done", sum(done), length(s))
}

# Tags of the latest row(s) in e (rows sharing the latest ts are combined).
top_tags <- function(e) {
  if (!nrow(e)) return(character(0))
  top <- e$ts == e$ts[nrow(e)]
  unique(unlist(lapply(e$tags[top], split_list)))
}

#' Current issue tags, in two layers (vectorised over mission/dataset):
#'  - mission: tags of the latest whole-mission row(s) (dataset ""). They apply
#'    to every dataset; a whole-mission row with empty tags clears them.
#'  - dataset: tags of the latest row(s) for that dataset (events or notes);
#'    a row with empty tags clears them.
#' Rows sharing the latest timestamp (import, bulk update) are combined.
#' A dataset's displayed tags = union of both layers.
#' `events` must be ordered by ts (as read_all_logs returns them).
#' Returns list(mission = list of character vectors, dataset = list of ...).
tag_layers <- function(events, mission, dataset) {
  n <- length(mission)
  out <- list(mission = vector("list", n), dataset = vector("list", n))
  out$mission[] <- list(character(0)); out$dataset[] <- list(character(0))
  if (n == 0 || nrow(events) == 0) return(out)
  by_m <- split(seq_len(nrow(events)), events$mission)
  for (i in seq_len(n)) {
    idx <- by_m[[mission[i]]]
    if (is.null(idx)) next
    out$mission[[i]] <- top_tags(events[idx[events$dataset[idx] == ""], , drop = FALSE])
    if (nzchar(dataset[i])) {
      out$dataset[[i]] <- top_tags(events[idx[events$dataset[idx] == dataset[i]], , drop = FALSE])
    }
  }
  out
}

#' Merge a user's tag edits onto the tags as they are now (vectorised over now).
#' snapshot = tags the form showed; selected = tags the user left/added.
#' Keeps tags others added meanwhile; drops only what the user removed.
merge_tags <- function(now, snapshot, selected) {
  removed <- setdiff(snapshot, selected)
  added <- setdiff(selected, snapshot)
  unique(c(setdiff(now, removed), added))
}

# Displayed tags, latest note and last update per (mission, dataset).
# The latest note and last update consider mission-wide rows too.
dataset_tags <- function(events, mission, dataset) {
  n <- length(mission)
  out <- data.frame(tags = character(n), last_note = character(n), last_ts = character(n),
                    stringsAsFactors = FALSE)
  if (n == 0 || nrow(events) == 0) return(out)
  layers <- tag_layers(events, mission, dataset)
  by_m <- split(seq_len(nrow(events)), events$mission)
  for (i in seq_len(n)) {
    out$tags[i] <- join_list(c(layers$dataset[[i]], layers$mission[[i]]))
    idx <- by_m[[mission[i]]]
    if (is.null(idx)) next
    idx <- idx[events$dataset[idx] %in% c(dataset[i], "")]
    if (!length(idx)) next
    e <- events[idx, , drop = FALSE]
    out$last_ts[i] <- e$ts[nrow(e)]
    notes <- e$note[nzchar(e$note)]
    if (length(notes)) out$last_note[i] <- notes[length(notes)]
  }
  out
}

#' Ordered step ids and short labels across all routing (for grid columns).
step_columns <- function(routing) {
  r <- routing[order(routing$order), , drop = FALSE]
  r <- r[!duplicated(r$step_id), , drop = FALSE]
  setNames(sub("\\s*\\(.*\\)\\s*$", "", r$step_label), r$step_id)
}

#' One row per (mission, dataset) with a summary column per step_id.
#' Extra columns: dataset_type, year, program, group, season, descriptor,
#' current_step (label), current_step_id, current_owner (";"-joined owner
#' keys of the open batches), current_batches,
#' tags, last_note, last_update, complete, needs_attention.
#' Step cells are "" when the step is not required for that dataset.
grid_table <- function(state, config, st = status_table(state, config)) {
  steps <- names(step_columns(config$routing))
  ds <- state$datasets
  ms <- state$missions
  n <- nrow(ds)
  mi <- match(ds$mission, ms$mission)
  g <- data.frame(
    mission = ds$mission, dataset = ds$dataset, dataset_type = dataset_type(ds$dataset),
    year = ms$year[mi], program = ms$program[mi],
    group = program_group(ms$program[mi], config$programs),
    season = ms$season[mi], descriptor = ms$descriptor[mi], batches = ds$batches,
    stringsAsFactors = FALSE
  )
  for (s in steps) g[[s]] <- rep("", n)
  g$current_step <- rep("", n); g$current_step_id <- rep("", n)
  g$current_owner <- rep("", n); g$current_batches <- rep("", n)
  g$complete <- rep(FALSE, n); g$needs_attention <- rep(FALSE, n)
  if (n == 0) {
    g$tags <- character(0); g$last_note <- character(0); g$last_update <- character(0)
    return(g)
  }

  keys <- make_key(g$mission, g$dataset)
  if (nrow(st)) {
    # One entry per (dataset, step): combined status across batches.
    ds_key <- make_key(st$mission, st$dataset)
    step_key <- make_key(ds_key, st$step_id)
    grp <- split(seq_len(nrow(st)), factor(step_key, levels = unique(step_key)))
    first <- vapply(grp, `[`, integer(1), 1L)
    sl <- data.frame(ds_key = ds_key[first], step_id = st$step_id[first],
                     order = st$order[first], label = st$step_label[first],
                     comb = vapply(grp, function(ix) combine_status(st$status[ix]), ""),
                     done = vapply(grp, function(ix) all(st$status[ix] %in% COMPLETE_STATUSES), NA),
                     stringsAsFactors = FALSE)
    sl$row <- match(sl$ds_key, keys)
    for (s in steps) {
      j <- sl$step_id == s
      g[[s]][sl$row[j]] <- sl$comb[j]
    }
    # Current step = first incomplete step (in order) per dataset.
    open <- which(!sl$done)
    open <- open[order(sl$row[open], sl$order[open])]
    open <- open[!duplicated(sl$row[open])]
    for (k in open) {
      i <- sl$row[k]
      ix <- grp[[k]]
      o <- ix[!(st$status[ix] %in% COMPLETE_STATUSES)]
      g$current_step[i] <- sl$label[k]
      g$current_step_id[i] <- sl$step_id[k]
      g$current_owner[i] <- join_list(st$owner[o])   # ";"-joined if batches differ
      ob <- st$batch[o]
      g$current_batches[i] <- paste(ob[nzchar(ob)], collapse = "; ")
    }
    att <- tapply(st$status %in% ATTENTION_STATUSES, ds_key, any)
    g$needs_attention <- as.vector(!is.na(att[keys]) & att[keys])
    has_steps <- keys %in% ds_key
    g$complete <- has_steps & !nzchar(g$current_step_id)
    g$current_step[g$complete] <- "Complete"
  } else {
    has_steps <- rep(FALSE, n)
  }
  g$current_step[!has_steps] <- ifelse(is.na(g$group[!has_steps]), "Unknown program",
                                       "No steps required")
  tg <- dataset_tags(state$events, g$mission, g$dataset)
  g$tags <- tg$tags
  g$last_note <- tg$last_note
  g$last_update <- pmax(tg$last_ts, ds$ts)
  g <- g[order(-g$year, g$mission, g$dataset_type != "CTD", g$dataset), , drop = FALSE]
  rownames(g) <- NULL
  g
}


# ---- Status display helpers ----------------------------------------------------

STATUS_COLOURS <- c(
  notstarted = "#e9ecef",  # grey
  progress   = "#cfe2ff",  # blue
  complete   = "#c7e9d0",  # green
  attention  = "#f5c2c7",  # red
  na         = "#ffffff",  # white
  none       = "#ffffff"   # step not required
)

#' Map a status (or "k/n done" summary) to a colour category.
status_category <- function(status) {
  status <- ifelse(is.na(status), "", status)
  ifelse(!nzchar(status), "none",
  ifelse(status == "N/A", "na",
  ifelse(status %in% COMPLETE_STATUSES, "complete",
  ifelse(status %in% ATTENTION_STATUSES, "attention",
  ifelse(status == "Not started", "notstarted", "progress")))))
}

#' Display label: biochem "Submitted" is shown as "Sent to Patrick".
status_label <- function(status, step_id = "") {
  ifelse(step_id == "biochem" & status == "Submitted", "Sent to Patrick", status)
}

#' HTML span for a status cell (empty string when the step is not required).
status_cell_html <- function(status, step_id = "") {
  cat <- status_category(status)
  ifelse(cat == "none", "",
         sprintf('<span class="st st-%s">%s</span>', cat,
                 html_escape(status_label(status, step_id))))
}

#' CSS for .st status chips, shared by the app and the status page.
status_css <- function() {
  paste0(
    ".st{display:block;padding:2px 6px;border-radius:4px;white-space:nowrap;",
    "font-size:0.85em;text-align:center;}\n",
    ".st-notstarted{background:", STATUS_COLOURS[["notstarted"]], ";color:#495057;}\n",
    ".st-progress{background:", STATUS_COLOURS[["progress"]], ";color:#084298;}\n",
    ".st-complete{background:", STATUS_COLOURS[["complete"]], ";color:#0f5132;}\n",
    ".st-attention{background:", STATUS_COLOURS[["attention"]], ";color:#842029;font-weight:600;}\n",
    ".st-na{background:", STATUS_COLOURS[["na"]], ";color:#adb5bd;border:1px solid #e9ecef;}\n"
  )
}

#' Legend entries (category -> description) for the UI and status page.
STATUS_LEGEND <- c(
  notstarted = "Not started",
  progress   = "In progress / Submitted",
  complete   = "Complete (Done / Accepted)",
  attention  = "Needs attention (Issue / Reload required)",
  na         = "N/A"
)


# ---- v2: click-to-cycle, mission summary, detail HTML ------------------------

#' Next status when a chip is clicked (vectorised). NA = no change: N/A, and
#' the complete statuses Done / Accepted (reopening a step is done in Edit).
#' qc:         Not started -> In progress -> Done; Issue -> In progress
#' submission: Not started -> Submitted -> Accepted; Reload required -> Submitted
next_status <- function(kind, status) {
  qc <- c("Not started" = "In progress", "In progress" = "Done", "Done" = NA,
          "Issue" = "In progress", "N/A" = NA)
  sub <- c("Not started" = "Submitted", "Submitted" = "Accepted", "Accepted" = NA,
           "Reload required" = "Submitted", "N/A" = NA)
  kind <- rep_len(kind, length(status))
  out <- ifelse(kind == "submission", sub[status], qc[status])
  unname(out)
}

#' Restrict a read_all_logs() state to some missions (fast per-mission work).
subset_state <- function(state, missions) {
  state$missions <- state$missions[state$missions$mission %in% missions, , drop = FALSE]
  state$datasets <- state$datasets[state$datasets$mission %in% missions, , drop = FALSE]
  state$events <- state$events[state$events$mission %in% missions, , drop = FALSE]
  state
}

#' Display label of any step id, including retired ones.
step_label_of <- function(step_id, config) {
  lab <- step_columns(config$routing)[step_id]
  lab[is.na(lab) & step_id %in% names(DROPPED_STEPS)] <- DROPPED_STEPS[step_id[is.na(lab) & step_id %in% names(DROPPED_STEPS)]]
  lab[step_id == "note"] <- "Note"
  lab[is.na(lab)] <- step_id[is.na(lab)]
  unname(lab)
}

chip <- function(text, category, title = "", extra_class = "", attrs = "") {
  sprintf('<span class="st st-%s chip%s" title="%s"%s>%s</span>', category,
          if (nzchar(extra_class)) paste0(" ", extra_class) else "", html_escape(title), attrs,
          html_escape(text))
}

# Category for several statuses combined (submission rule in SPEC_v2 5.3).
combined_category <- function(s) {
  if (!length(s)) return("none")
  if (any(s %in% ATTENTION_STATUSES)) return("attention")
  if (all(s %in% COMPLETE_STATUSES)) return(if (all(s == "N/A")) "na" else "complete")
  if (any(s != "Not started")) return("progress")
  "notstarted"
}

tag_pills_html <- function(tags) {
  t <- split_list(tags)
  if (!length(t)) return("")
  paste0('<span class="tagpill">', html_escape(t), "</span>", collapse = " ")
}

#' One row per mission for the summary page (and the status page).
#' Columns: mission, program, group, year, descriptor, season, n_datasets,
#' qc_html, sub_html, tags, tags_html, last_note, last_note_ts, note_html,
#' complete, needs_attention, search_text. Sorted by year desc, mission.
mission_summary <- function(state, config, st = status_table(state, config),
                            grid = grid_table(state, config, st)) {
  ms <- state$missions
  n <- nrow(ms)
  out <- data.frame(mission = ms$mission, program = ms$program,
                    group = as.character(program_group(ms$program, config$programs)), year = ms$year,
                    descriptor = ms$descriptor, season = ms$season, stringsAsFactors = FALSE)
  # rep(..., n): length-safe, also for a 0-row tracker / empty changed-set.
  out$n_datasets <- rep(0L, n)
  for (cc in c("qc_html", "sub_html", "tags", "tags_html", "last_note", "last_note_ts",
               "note_html", "search_text")) out[[cc]] <- rep("", n)
  out$complete <- rep(FALSE, n); out$needs_attention <- rep(FALSE, n)
  if (!n) return(out)
  labels <- step_columns(config$routing)
  st_by_m <- split(seq_len(nrow(st)), st$mission)
  g_by_m <- split(seq_len(nrow(grid)), grid$mission)
  ev <- state$events
  ev_by_m <- split(seq_len(nrow(ev)), ev$mission)
  m_tags <- tag_layers(ev, ms$mission, rep("", n))$mission
  for (i in seq_len(n)) {
    m <- ms$mission[i]
    gi <- g_by_m[[m]]; si <- st_by_m[[m]]
    gm <- if (is.null(gi)) grid[0, , drop = FALSE] else grid[gi, , drop = FALSE]
    sm <- if (is.null(si)) st[0, , drop = FALSE] else st[si, , drop = FALSE]
    out$n_datasets[i] <- nrow(gm)
    # QC chips: one per dataset, its first incomplete qc step.
    qc <- character(0)
    for (d in gm$dataset) {
      r <- sm[sm$dataset == d & sm$kind == "qc", , drop = FALSE]
      if (!nrow(r)) next
      done <- r$status %in% COMPLETE_STATUSES
      if (all(done)) { qc <- c(qc, chip(paste(d, "\u2713"), "complete", "All QC steps complete")); next }
      sid <- r$step_id[!done][order(r$order[!done])][1]
      rs <- r[r$step_id == sid, , drop = FALSE]
      txt <- paste(d, "\u00b7", labels[[sid]])
      if (nrow(rs) > 1 && any(rs$status %in% COMPLETE_STATUSES)) {
        txt <- sprintf("%s %d/%d", txt, sum(rs$status %in% COMPLETE_STATUSES), nrow(rs))
      }
      tip <- paste0(labels[[sid]], ": ", paste0(ifelse(nzchar(rs$batch), paste0(rs$batch, " "), ""),
                                               status_label(rs$status, sid), collapse = "; "))
      qc <- c(qc, chip(txt, status_category(combine_status(rs$status)), tip))
    }
    out$qc_html[i] <- if (length(qc)) paste(qc, collapse = " ")
                      else '<span class="sub">No datasets</span>'
    # Submission chips: one per destination needed by any dataset.
    sb <- sm[sm$kind == "submission", , drop = FALSE]
    subs <- character(0)
    for (sid in unique(sb$step_id[order(sb$order)])) {
      r <- sb[sb$step_id == sid, , drop = FALSE]
      per_ds <- vapply(unique(r$dataset), function(d) {
        paste0(d, ": ", status_label(combine_status(r$status[r$dataset == d]), sid))
      }, character(1))
      subs <- c(subs, chip(labels[[sid]], combined_category(r$status), paste(per_ds, collapse = "; ")))
    }
    out$sub_html[i] <- paste(subs, collapse = " ")
    tg <- join_list(c(unlist(lapply(gm$tags, split_list)), m_tags[[i]]))
    out$tags[i] <- tg
    out$tags_html[i] <- tag_pills_html(tg)
    ei <- ev_by_m[[m]]
    if (!is.null(ei)) {
      e <- ev[ei, , drop = FALSE]
      e <- e[nzchar(e$note), , drop = FALSE]
      if (nrow(e)) {
        out$last_note[i] <- e$note[nrow(e)]
        out$last_note_ts[i] <- e$ts[nrow(e)]
      }
    }
    note <- out$last_note[i]
    short <- if (nchar(note) > 80) paste0(substr(note, 1, 77), "...") else note
    out$note_html[i] <- if (nzchar(note)) {
      sprintf('<span title="%s">%s</span> <span class="sub">%s</span>', html_escape(note),
              html_escape(short), html_escape(substr(format_ts(out$last_note_ts[i]), 1, 10)))
    } else ""
    out$complete[i] <- nrow(gm) > 0 && all(gm$complete)
    out$needs_attention[i] <- any(gm$needs_attention)
    out$search_text[i] <- tolower(paste(m, ms$descriptor[i], ms$program[i], ms$season[i], tg,
                                        note, paste(gm$dataset, collapse = " ")))
  }
  out <- out[order(-out$year, out$mission), , drop = FALSE]
  rownames(out) <- NULL
  out
}

#' Steps table (datasets x steps) for one mission as an HTML string.
#' Batched datasets get one row per batch plus a "Whole year" row for annual
#' steps. interactive = TRUE makes chips clickable (class "cyc" + data-*
#' attributes read by the app's JS); FALSE gives a read-only table.
mission_steps_html <- function(mission, st, datasets, grid, config, interactive = TRUE) {
  ds <- datasets[datasets$mission == mission, , drop = FALSE]
  ds <- ds[order(dataset_type(ds$dataset) != "CTD", ds$dataset), , drop = FALSE]
  s_all <- st[st$mission == mission, , drop = FALSE]
  if (!nrow(ds)) return('<div class="sub">This mission has no datasets yet.</div>')
  if (!nrow(s_all)) return('<div class="sub">No steps are required (check the program in config/programs.csv).</div>')
  steps <- step_columns(config$routing)
  steps <- steps[names(steps) %in% s_all$step_id]
  head <- paste0("<tr><th>Dataset</th>", paste0("<th>", html_escape(steps), "</th>", collapse = ""),
                 "<th>Issue tags</th></tr>")
  body <- character(0)
  for (i in seq_len(nrow(ds))) {
    d <- ds$dataset[i]
    s <- s_all[s_all$dataset == d, , drop = FALSE]
    b <- split_list(ds$batches[i])
    row_sets <- if (length(b)) c(b, if (any(s$scope == "annual")) "__annual__") else ""
    tg <- grid$tags[grid$mission == mission & grid$dataset == d]
    for (j in seq_along(row_sets)) {
      rb <- row_sets[j]
      cells <- vapply(names(steps), function(sid) {
        hit <- if (identical(rb, "__annual__")) s[s$step_id == sid & s$scope == "annual", , drop = FALSE]
               else if (identical(rb, "")) s[s$step_id == sid, , drop = FALSE]
               else s[s$step_id == sid & s$scope == "batch" & s$batch == rb, , drop = FALSE]
        if (!nrow(hit)) return("<td></td>")
        h <- hit[1, ]
        who <- if (nzchar(h$ts)) paste0("Last change: ", h$user, ", ", format_ts(h$ts)) else "No update yet"
        if (interactive) {
          tip <- paste0(who, if (h$status == "N/A") " (use Edit to change N/A)" else " - click to advance")
          attrs <- sprintf(' data-m="%s" data-d="%s" data-b="%s" data-s="%s"', html_escape(mission),
                           html_escape(d), html_escape(h$batch), html_escape(sid))
          paste0("<td>", chip(status_label(h$status, sid), status_category(h$status), tip, "cyc", attrs), "</td>")
        } else {
          paste0("<td>", chip(status_label(h$status, sid), status_category(h$status), who), "</td>")
        }
      }, character(1))
      first <- j == 1
      label <- if (identical(rb, "")) paste0("<b>", html_escape(d), "</b>")
               else paste0(if (first) paste0("<b>", html_escape(d), "</b><br>") else "",
                           '<span class="sub">', html_escape(if (rb == "__annual__") "Whole year" else rb),
                           "</span>")
      body <- c(body, paste0("<tr><td>", label, "</td>", paste(cells, collapse = ""), "<td>",
                             if (first && length(tg)) tag_pills_html(tg) else "", "</td></tr>"))
    }
  }
  paste0('<table class="steps">', head, paste(body, collapse = ""), "</table>")
}

#' Timeline rows for one mission (newest first) as an HTML table.
timeline_html <- function(mission, events, datasets, config, n = Inf) {
  ev <- events[events$mission == mission, , drop = FALSE]
  if (!nrow(ev)) return('<div class="sub">No updates or notes yet.</div>')
  ev <- ev[rev(seq_len(nrow(ev))), , drop = FALSE]
  if (is.finite(n)) ev <- head(ev, n)
  ds <- datasets[datasets$mission == mission, , drop = FALSE]
  cur_b <- lapply(ds$batches[match(ev$dataset, ds$dataset)], split_list)
  batch <- ifelse(nzchar(ev$batch),
                  ifelse(mapply(function(b, cb) b %in% cb, ev$batch, cur_b), ev$batch,
                         paste(ev$batch, "(old batch)")), "")
  st_html <- ifelse(ev$step_id == "note", "", status_cell_html(ev$status, ev$step_id))
  rows <- paste0("<tr><td>", format_ts(ev$ts), "</td><td>", html_escape(ev$user), "</td><td>",
                 html_escape(ifelse(nzchar(ev$dataset), ev$dataset, "(whole mission)")),
                 ifelse(nzchar(batch), paste0(" <span class=\"sub\">", html_escape(batch), "</span>"), ""),
                 "</td><td>", html_escape(step_label_of(ev$step_id, config)), "</td><td>", st_html,
                 "</td><td>", html_escape(ev$note), "</td><td>", tag_pills_html_v(ev$tags), "</td></tr>")
  paste0('<table class="timeline"><tr><th>When</th><th>Who</th><th>Dataset</th><th>Step</th>',
         '<th>Status</th><th>Note</th><th>Tags</th></tr>', paste(rows, collapse = ""), "</table>")
}

tag_pills_html_v <- function(x) vapply(x, tag_pills_html, character(1), USE.NAMES = FALSE)

#' CSS shared by the app and the status page (chips, pills, steps/timeline tables).
summary_css <- function() {
  paste0(status_css(),
    ".chip{display:inline-block;margin:1px 2px;white-space:nowrap;width:auto;}\n",
    ".chip.cyc{cursor:pointer;}\n.chip.cyc:hover{outline:2px solid #6c757d;}\n",
    ".tagpill{display:inline-block;border:1px solid #dc3545;color:#b02a37;border-radius:10px;",
    "padding:0 6px;margin:1px;font-size:0.78em;white-space:nowrap;}\n",
    "table.steps,table.timeline{border-collapse:collapse;font-size:0.85em;margin:4px 0;}\n",
    "table.steps th,table.steps td,table.timeline th,table.timeline td{border:1px solid #dee2e6;",
    "padding:3px 5px;vertical-align:top;}\n",
    "table.steps th,table.timeline th{background:#f1f3f5;font-weight:600;}\n")
}


#' Per-mission change signature (vectorised over state$missions$mission).
mission_signatures <- function(state) {
  m <- state$missions
  ev <- state$events; ds <- state$datasets
  ev_sig <- tapply(paste(ev$ts, ev$step_id, ev$status, ev$tags), ev$mission,
                   function(x) paste(length(x), x[length(x)]))
  ds_sig <- tapply(paste(ds$dataset, ds$batches, ds$ts), ds$mission, paste, collapse = "|")
  setNames(paste(m$descriptor, m$year, m$program, m$season, m$has_carbonate,
                 ev_sig[m$mission], ds_sig[m$mission], sep = "#"), m$mission)
}

#' Derived tables (status_table, grid_table, mission_summary) recomputed only
#' for missions whose rows changed since `prev` (an earlier result, or NULL).
#' Returns list(st, grid, summary, sig).
derive_tables <- function(state, config, prev = NULL) {
  sig <- mission_signatures(state)
  if (is.null(prev)) {
    changed <- names(sig)
  } else {
    changed <- names(sig)[is.na(prev$sig[names(sig)]) | prev$sig[names(sig)] != sig]
  }
  gone <- if (is.null(prev)) character(0) else setdiff(names(prev$sig), names(sig))
  if (!is.null(prev) && !length(changed) && !length(gone)) return(prev)
  sub <- subset_state(state, changed)
  st_c <- status_table(sub, config)
  g_c <- grid_table(sub, config, st_c)
  sm_c <- mission_summary(sub, config, st_c, g_c)
  if (is.null(prev)) {
    st <- st_c; g <- g_c; sm <- sm_c
  } else {
    drop <- c(changed, gone)
    st <- rbind(prev$st[!(prev$st$mission %in% drop), , drop = FALSE], st_c)
    g <- rbind(prev$grid[!(prev$grid$mission %in% drop), , drop = FALSE], g_c)
    sm <- rbind(prev$summary[!(prev$summary$mission %in% drop), , drop = FALSE], sm_c)
  }
  g <- g[order(-g$year, g$mission, g$dataset_type != "CTD", g$dataset), , drop = FALSE]
  sm <- sm[order(-sm$year, sm$mission), , drop = FALSE]
  rownames(st) <- NULL; rownames(g) <- NULL; rownames(sm) <- NULL
  list(st = st, grid = g, summary = sm, sig = sig)
}


# ---- v3: AZMP Reporting ------------------------------------------------------
#
# config/reporting_products.csv lists products x steps (scripts, then the two
# milestones plots_checked and pushed_azmpdata). Status lives in the normal
# event logs: mission = AZMP-REPORT-<year>, dataset = product, batch = "",
# step_id = the CSV step_id, qc status vocabulary.

REPORT_DEFAULT_YEARS <- c(2025L, 2026L)

#' Read config/reporting_products.csv (NULL if the file doesn't exist).
read_reporting_config <- function(root = tracker_root()) {
  f <- file.path(root, "config", "reporting_products.csv")
  if (!file.exists(f)) return(NULL)
  x <- read_csv_chr(f)
  need <- c("product_order", "product", "product_label", "step_order", "step_id", "step_label",
            "script", "kind", "run_once")
  miss <- setdiff(need, names(x))
  if (length(miss)) stop("config/reporting_products.csv is missing column(s): ", paste(miss, collapse = ", "))
  x[] <- lapply(x, trimws)
  x$product_order <- as.numeric(x$product_order)
  x$step_order <- as.numeric(x$step_order)
  x$run_once <- as_flag(x$run_once)
  x <- x[order(x$product_order, x$step_order), , drop = FALSE]
  rownames(x) <- NULL
  x
}

#' Report years: defaults (2025, 2026) plus any year seen in the events.
reporting_years <- function(report_events) {
  y <- suppressWarnings(as.integer(sub(REPORT_PREFIX, "", unique(report_events$mission), fixed = TRUE)))
  sort(unique(c(REPORT_DEFAULT_YEARS, y[!is.na(y)])))
}

#' Current status of every product x step for one report year.
#' Steps with no event are "Not started", except run-once scripts ("N/A").
reporting_status <- function(report_events, products, year) {
  key <- reporting_key(year)
  ev <- report_events[report_events$mission == key & report_events$step_id != "note", , drop = FALSE]
  ev <- latest(ev, c("dataset", "step_id"))
  hit <- match(make_key(products$product, products$step_id), make_key(ev$dataset, ev$step_id))
  out <- products
  out$status <- ifelse(is.na(hit), ifelse(products$run_once, "N/A", "Not started"), ev$status[hit])
  out$status[!nzchar(out$status)] <- "Not started"
  out$ts <- ifelse(is.na(hit), "", ev$ts[hit])
  out$user <- ifelse(is.na(hit), "", ev$user[hit])
  out
}

#' One row per product for a report year (main reporting table).
#' Columns: product, product_label, n_scripts, k_done, scripts_category,
#' plots, pushed, tags, last_note, last_note_ts, complete, pushed_done.
reporting_summary <- function(report_events, products, year) {
  rs <- reporting_status(report_events, products, year)
  key <- reporting_key(year)
  prods <- unique(products$product)
  ev <- report_events[report_events$mission == key, , drop = FALSE]
  lay <- tag_layers(ev, rep(key, length(prods)), prods)
  out <- data.frame(product = prods,
                    product_label = products$product_label[match(prods, products$product)],
                    stringsAsFactors = FALSE)
  for (i in seq_along(prods)) {
    r <- rs[rs$product == prods[i], , drop = FALSE]
    sc <- r[r$kind == "script" & !r$run_once, , drop = FALSE]
    done <- sc$status %in% COMPLETE_STATUSES
    out$n_scripts[i] <- nrow(sc)
    out$k_done[i] <- sum(done)
    out$scripts_category[i] <- if (any(sc$status %in% ATTENTION_STATUSES)) "attention"
                               else if (nrow(sc) && all(done)) "complete"
                               else if (any(sc$status != "Not started")) "progress" else "notstarted"
    out$plots[i] <- or_blank(r$status[r$step_id == "plots_checked"], "Not started")
    out$pushed[i] <- or_blank(r$status[r$step_id == "pushed_azmpdata"], "Not started")
    out$tags[i] <- join_list(c(lay$dataset[[i]], lay$mission[[i]]))
    e <- ev[ev$dataset == prods[i] & nzchar(ev$note), , drop = FALSE]
    out$last_note[i] <- if (nrow(e)) e$note[nrow(e)] else ""
    out$last_note_ts[i] <- if (nrow(e)) e$ts[nrow(e)] else ""
  }
  out$pushed_done <- out$pushed %in% COMPLETE_STATUSES
  out$complete <- out$k_done == out$n_scripts & out$plots %in% COMPLETE_STATUSES & out$pushed_done
  out
}

or_blank <- function(x, default) if (length(x) && !is.na(x[1]) && nzchar(x[1])) x[1] else default

#' HTML for the Scripts column: "k/n run" chip plus a thin progress bar.
scripts_progress_html <- function(k, n, category) {
  pct <- if (n > 0) round(100 * k / n) else 100
  sprintf('<span class="st st-%s chip">%d/%d run</span><div class="pbar"><div class="pbar-in pbar-%s" style="width:%d%%"></div></div>',
          category, k, n, category, pct)
}

#' Clickable (or read-only) chip for one product step.
reporting_chip <- function(key, product, step_id, status, ts, user, text = NULL, interactive = TRUE,
                           extra_class = "") {
  who <- if (nzchar(ts)) paste0("Last change: ", user, ", ", format_ts(ts)) else "No update yet"
  if (is.null(text)) text <- status
  if (!interactive) return(chip(text, status_category(status), paste0(status, ". ", who), extra_class))
  tip <- paste0(status, ". ", who, if (status == "N/A") " (use Edit to change N/A)" else " - click to advance")
  attrs <- sprintf(' data-m="%s" data-d="%s" data-b="" data-s="%s"', html_escape(key),
                   html_escape(product), html_escape(step_id))
  chip(text, status_category(status), tip, paste(c("cyc", extra_class[nzchar(extra_class)]), collapse = " "), attrs)
}

#' Script checklist for one product and year (the expand-in-place detail).
reporting_detail_html <- function(report_events, products, year, product) {
  key <- reporting_key(year)
  rs <- reporting_status(report_events, products, year)
  r <- rs[rs$product == product, , drop = FALSE]
  sc <- r[r$kind == "script" & !r$run_once, , drop = FALSE]
  ro <- r[r$kind == "script" & r$run_once, , drop = FALSE]
  ms <- r[r$kind == "milestone", , drop = FALSE]
  chips <- function(x, cls = "") {
    if (!nrow(x)) return('<span class="sub">None</span>')
    paste(vapply(seq_len(nrow(x)), function(i) {
      paste0('<div class="script-item">', reporting_chip(key, product, x$step_id[i], x$status[i], x$ts[i],
             x$user[i], text = paste0(x$step_label[i], " \u00b7 ", x$status[i]), extra_class = cls), "</div>")
    }, character(1)), collapse = "")
  }
  paste0(
    "<h6>Scripts</h6>", '<div class="script-list">', chips(sc), "</div>",
    if (nrow(ro)) paste0('<details class="runonce"><summary>Run-once scripts (', nrow(ro),
                         ")</summary>", '<div class="script-list">', chips(ro, "runonce-chip"),
                         "</div></details>") else "",
    "<h6>Milestones</h6>", '<div class="script-list">', chips(ms), "</div>"
  )
}

#' Long-to-wide reporting export: one row per year x product, one column per
#' step label (blank where a product has no such step).
reporting_csv_text <- function(report_events, products, years) {
  labels <- unique(products$step_label[products$kind == "script"])
  rows <- list()
  for (y in years) {
    rs <- reporting_status(report_events, products, y)
    for (p in unique(products$product)) {
      r <- rs[rs$product == p, , drop = FALSE]
      row <- c(Year = as.character(y), Product = p, `Product label` = r$product_label[1])
      vals <- setNames(rep("", length(labels)), labels)
      sc <- r[r$kind == "script", , drop = FALSE]
      vals[sc$step_label] <- sc$status
      row <- c(row, vals, `Plots checked` = or_blank(r$status[r$step_id == "plots_checked"], ""),
               `Pushed to azmpdata` = or_blank(r$status[r$step_id == "pushed_azmpdata"], ""))
      rows[[length(rows) + 1]] <- row
    }
  }
  hdr <- c("Year", "Product", "Product label", labels, "Plots checked", "Pushed to azmpdata")
  body <- vapply(rows, function(r) paste(csv_quote(r[hdr]), collapse = ","), character(1))
  paste0(c(paste(csv_quote(hdr), collapse = ","), body), "\r\n", collapse = "")
}

reporting_css <- function() {
  paste0(
    ".pbar{height:4px;background:#e9ecef;border-radius:2px;margin-top:3px;max-width:140px;}\n",
    ".pbar-in{height:4px;border-radius:2px;}\n.pbar-complete{background:#198754;}\n",
    ".pbar-progress,.pbar-notstarted{background:#0d6efd;}\n.pbar-attention{background:#dc3545;}\n",
    ".script-list{display:flex;flex-wrap:wrap;gap:2px 6px;}\n.script-item{display:inline-block;}\n",
    ".runonce-chip{opacity:0.6;}\ndetails.runonce{margin:4px 0;}\n",
    "details.runonce summary{cursor:pointer;color:#6c757d;font-size:0.85em;}\n",
    ".yearhint{color:#6c757d;font-size:0.8em;}\n"
  )
}
