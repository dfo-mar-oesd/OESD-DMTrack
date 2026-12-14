# biochem.R -- on-demand BioChem check for OESD DMTrack.
#
# Nothing in this file runs in the background. The app calls biochem_check()
# only when the user clicks the "Check BioChem" button, and shows the result
# with biochem_result_ui() in a modal.
#
# Dependencies: base R, htmltools, jsonlite. DBI, ROracle and odbc are OPTIONAL: if
# they are missing, biochem_check() returns ok = FALSE with a message that
# explains what to install, instead of erroring.
#
# Credentials never live on the shared drive. Each user keeps them in their own
# biochem_creds.R (on their Desktop by default; sets biochem.user and
# biochem.password), types them into the login dialog (kept only in the Shiny
# session), or uses an ODBC DSN / .Renviron. config/biochem_connection.R (if
# present) only reads them from there. Passwords are scrubbed from all error
# text and never printed or logged.
#
# Timeouts: DBI has no portable query/login timeout. If BioChem is slow or
# unreachable the call blocks until the driver gives up. A login timeout can be
# set per driver inside biochem_connect_custom() (e.g. odbc::odbc() accepts
# `timeout = 10`), see config/biochem_connection.R.example.

# ---- Internal helpers --------------------------------------------------------

#' Next-step hint shown with every connection problem.
#' @noRd
.BC_SETUP_HINT <- "Ask Emily to set up config/biochem_connection.R or a BIOCHEM ODBC DSN."

#' Allowed characters for mission names and descriptors (inlined into SQL).
#' @noRd
.BC_VALUE_RE <- "^[A-Za-z0-9_-]+$"

#' Is a package installed? Kept as its own function so tests can override it.
#' @param pkg Package name.
#' @return TRUE/FALSE.
#' @noRd
.bc_has_pkg <- function(pkg) requireNamespace(pkg, quietly = TRUE)

#' Signal an error whose message is already user-friendly (raw text in $detail).
#' @noRd
.bc_stop <- function(msg, detail = msg, kind = "other") {
  stop(structure(class = c("biochem_friendly_error", "error", "condition"),
                 list(message = msg, detail = detail, kind = kind, call = NULL)))
}

#' Tracker root folder: core.R's tracker_root() if loaded, else TRACKER_ROOT.
#' @noRd
.bc_root <- function(root = NULL) {
  if (!is.null(root) && nzchar(root)) return(root)
  if (exists("tracker_root", mode = "function")) {
    r <- tryCatch(get("tracker_root", mode = "function")(), error = function(e) "")
    if (is.character(r) && length(r) == 1 && nzchar(r)) return(r)
  }
  Sys.getenv("TRACKER_ROOT", "")
}

#' Validate a mission name or descriptor before inlining it into SQL.
#' @return Trimmed value, or NA if blank/NULL/invalid.
#' @noRd
.bc_clean_value <- function(x) {
  if (is.null(x) || length(x) == 0 || is.na(x[1])) return(NA_character_)
  x <- trimws(as.character(x[1]))
  if (!nzchar(x) || !grepl(.BC_VALUE_RE, x)) return(NA_character_)
  x
}

#' Quote a validated value as an SQL string literal.
#' @noRd
.bc_lit <- function(x) paste0("'", gsub("'", "''", x, fixed = TRUE), "'")

#' Format numbers with thousands separators ("1,234").
#' @noRd
.bc_num <- function(x) formatC(as.numeric(x), format = "d", big.mark = ",")

#' Convert a date-like column to text ("YYYY-MM-DD HH:MM", or date only at midnight).
#' @noRd
.bc_fmt_date <- function(x) {
  if (inherits(x, "Date")) return(ifelse(is.na(x), "", format(x, "%Y-%m-%d")))
  if (inherits(x, "POSIXt")) {
    out <- format(x, "%Y-%m-%d %H:%M")
    midnight <- !is.na(x) & format(x, "%H:%M:%S") == "00:00:00"
    out[midnight] <- format(x[midnight], "%Y-%m-%d")
    out[is.na(x)] <- ""
    return(out)
  }
  x <- as.character(x)
  x[is.na(x)] <- ""
  # Text dates (e.g. SQLite) like "2025-03-04 00:00:00": drop a zero time part.
  sub("[ T]00:00(:00(\\.0+)?)?$", "", x)
}

#' Sort key for a date-like column (numeric seconds, or text for character input).
#' @noRd
.bc_sort_key <- function(x) {
  if (inherits(x, "Date") || inherits(x, "POSIXt")) return(as.numeric(as.POSIXct(x)))
  as.character(x)
}

#' Upper-case column names and turn integer64/factor columns into plain types.
#' @noRd
.bc_tidy_df <- function(df) {
  df <- as.data.frame(df, stringsAsFactors = FALSE)
  names(df) <- toupper(names(df))
  for (nm in names(df)) {
    v <- df[[nm]]
    if (inherits(v, "integer64")) df[[nm]] <- as.numeric(as.character(v))
    else if (is.factor(v)) df[[nm]] <- as.character(v)
  }
  df
}

#' Turn a raw driver error into a short message with a next step.
#' @param msg Raw error message.
#' @param stage "connect" or "query".
#' @noRd
.bc_friendly <- function(msg, stage = "connect") {
  m <- tolower(msg)
  short <- substr(gsub("\\s+", " ", msg), 1, 200)
  if (grepl("data source name not found|im002|no default driver", m)) {
    return(paste0("No BioChem ODBC data source called '", Sys.getenv("BIOCHEM_DSN", "BIOCHEM"),
                  "' on this computer. ", .BC_SETUP_HINT))
  }
  if (grepl("ora-28001|password has expired", m)) {
    return("Your BioChem password has expired. Change it (e.g. in SQL Developer), update your .Renviron or DSN, and try again.")
  }
  if (grepl("ora-01017|invalid username|login failed|logon denied|password", m)) {
    return(paste0("BioChem rejected the login (wrong username or password). Re-enter them in the ",
                  "dialog, or fix biochem_creds.R on your Desktop, and try again."))
  }
  if (grepl("timeout|timed out|ora-12170|ora-12541|ora-12543|ora-12545|tns|could not resolve|network|unable to connect", m)) {
    return(paste0("Could not reach BioChem (network or timeout). Check you are on the DFO network or VPN, ",
                  "then try again. If it keeps failing: ", .BC_SETUP_HINT))
  }
  if (grepl("ora-00942|no such table|table or view does not exist", m)) {
    return(paste0("Connected to BioChem, but your account cannot see the BioChem tables ",
                  "(biochem.bcdiscrete_mv / bcdiscretedtails / discrete_data). Check your BioChem ",
                  "read access. Driver said: ", short))
  }
  if (stage == "query") {
    return(paste0("Connected to BioChem, but the query failed: ", short,
                  ". Try again later; if it keeps failing, tell Emily."))
  }
  paste0("Could not connect to BioChem: ", short, ". ", .BC_SETUP_HINT)
}

# ---- Connection ---------------------------------------------------------------

#' Replace every occurrence of a password in a piece of text with "****".
#' @param x Text (e.g. an error message).
#' @param password Password(s) to remove; NULL/NA/"" are ignored.
#' @noRd
.bc_scrub <- function(x, password = NULL) {
  if (is.null(x)) return(x)
  for (p in password) {
    if (!is.null(p) && !is.na(p) && nzchar(p)) x <- gsub(p, "****", x, fixed = TRUE)
  }
  x
}

#' Candidate locations of the per-user credentials file, in search order.
#' BIOCHEM_CREDS (if set), then <USERPROFILE or ~>/Desktop/biochem_creds.R,
#' then ~/biochem_creds.R.
#' @noRd
.bc_creds_candidates <- function() {
  home <- Sys.getenv("USERPROFILE", path.expand("~"))
  if (!nzchar(home)) home <- path.expand("~")
  c(Sys.getenv("BIOCHEM_CREDS", ""),
    file.path(home, "Desktop", "biochem_creds.R"),
    path.expand("~/biochem_creds.R"))
}

#' First existing credentials file, or NA.
#' @noRd
.bc_find_creds_file <- function() {
  for (f in .bc_creds_candidates()) if (nzchar(f) && file.exists(f)) return(f)
  NA_character_
}

#' Read biochem.user / biochem.password from a creds file into a private env.
#' The file is never sourced into the global environment, and its error text is
#' never passed on (a syntax error could echo the password line).
#' @return list(user, password); elements are "" if missing.
#' @noRd
.bc_read_creds <- function(file) {
  env <- new.env(parent = baseenv())
  ok <- tryCatch({ sys.source(file, envir = env); TRUE }, error = function(e) FALSE)
  if (!ok) {
    .bc_stop(paste0("Your BioChem credentials file (", file, ") could not be read; it has an R error. ",
                    "Fix it (it should set biochem.user and biochem.password), or enter your ",
                    "username and password in the dialog."), detail = "", kind = "no_creds")
  }
  get_chr <- function(nm) {
    v <- get0(nm, envir = env, inherits = FALSE)
    if (is.character(v) && length(v) == 1 && !is.na(v)) v else ""
  }
  list(user = get_chr("biochem.user"), password = get_chr("biochem.password"))
}

#' Make the ROracle connection. Separate function so tests can replace it.
#' Equivalent to DBI::dbConnect(DBI::dbDriver("Oracle"), user, password, dbname),
#' but uses ROracle::Oracle() so ROracle does not need to be attached.
#' @noRd
.bc_dbconnect_oracle <- function(user, password, dbname) {
  DBI::dbConnect(ROracle::Oracle(), username = user, password = password, dbname = dbname)
}

#' Make the ODBC DSN connection. Separate function so tests can replace it.
#' @noRd
.bc_dbconnect_odbc <- function(dsn, uid = "", pwd = "") {
  args <- list(odbc::odbc(), dsn = dsn)
  if (nzchar(uid)) args$uid <- uid
  if (nzchar(pwd)) args$pwd <- pwd
  do.call(DBI::dbConnect, args)
}

#' Path of the custom connection hook, or "" if there is none.
#' @noRd
.bc_custom_file <- function(root = NULL) {
  root <- .bc_root(root)
  if (!nzchar(root)) return("")
  f <- file.path(root, "config", "biochem_connection.R")
  if (file.exists(f)) f else ""
}

#' Is a saved BioChem login available (so no login form is needed)?
#'
#' TRUE if config/biochem_connection.R exists (the custom hook handles
#' credentials) or a per-user credentials file is found (BIOCHEM_CREDS,
#' Desktop/biochem_creds.R, ~/biochem_creds.R). Does not check that the
#' credentials are correct.
#'
#' @param root Tracker root folder (default as in biochem_connect()).
#' @return TRUE/FALSE.
biochem_has_saved_creds <- function(root = NULL) {
  nzchar(.bc_custom_file(root)) || !is.na(.bc_find_creds_file())
}

#' Open the user's default BioChem connection.
#'
#' Order:
#' 1. `<root>/config/biochem_connection.R`, if it exists: sourced into a
#'    private environment and its `biochem_connect_custom()` is called.
#' 2. ROracle, if installed (needs the Oracle client on the PC, the same setup
#'    as the BioChem Lab QC app). Credentials are `user` / `password` if both
#'    are given; otherwise `biochem.user` / `biochem.password` from the first
#'    existing creds file: `Sys.getenv("BIOCHEM_CREDS")`,
#'    `<USERPROFILE>/Desktop/biochem_creds.R`, `~/biochem_creds.R`. The file
#'    is sourced into a private environment. dbname is
#'    `Sys.getenv("BIOCHEM_TNS", "PTRAN")`.
#' 3. ODBC DSN fallback (only if ROracle is not installed, or no ROracle creds
#'    were found and BIOCHEM_DSN is set): `Sys.getenv("BIOCHEM_DSN", "BIOCHEM")`,
#'    uid/pwd from `user`/`password` or BIOCHEM_USER / BIOCHEM_PASSWORD if set.
#'
#' Problems are signalled as errors of class `biochem_friendly_error` with a
#' user-ready message, a `kind` ("no_package", "no_creds", "login_failed",
#' "config", "connect") and a `detail` with the raw driver text. The password
#' is scrubbed from both and is never printed or logged.
#'
#' @param user,password Optional credentials (e.g. typed into the login form).
#'   They are only held in memory.
#' @param root Tracker root folder. Default: core.R's `tracker_root()` if loaded,
#'   else the `TRACKER_ROOT` environment variable.
#' @return A DBI connection. The caller must disconnect it.
biochem_connect <- function(user = NULL, password = NULL, root = NULL) {
  if (!.bc_has_pkg("DBI")) {
    .bc_stop(paste0("The R package 'DBI' is not installed, so the app cannot talk to BioChem. ",
                    "Run setup_lib.R (or install.packages('DBI')) and restart the app."), kind = "no_package")
  }
  user <- if (is.null(user) || length(user) == 0 || is.na(user[1])) "" else trimws(as.character(user[1]))
  password <- if (is.null(password) || length(password) == 0 || is.na(password[1])) "" else as.character(password[1])
  fail <- function(e, pw) {
    raw <- .bc_scrub(conditionMessage(e), pw)
    msg <- .bc_scrub(.bc_friendly(raw, "connect"), pw)
    kind <- if (grepl("rejected the login|password has expired", msg)) "login_failed" else "connect"
    .bc_stop(msg, detail = raw, kind = kind)
  }

  # 1. Custom hook.
  cfg <- .bc_custom_file(root)
  if (nzchar(cfg)) {
    env <- new.env(parent = globalenv())
    ok <- tryCatch({ sys.source(cfg, envir = env); TRUE },
                   error = function(e) .bc_scrub(conditionMessage(e), password))
    if (!isTRUE(ok)) {
      .bc_stop(paste0("config/biochem_connection.R has an error (", substr(ok, 1, 150),
                      "). Ask Emily to fix it, or compare it with biochem_connection.R.example."),
               kind = "config")
    }
    fn <- get0("biochem_connect_custom", envir = env, mode = "function", inherits = FALSE)
    if (is.null(fn)) {
      .bc_stop(paste0("config/biochem_connection.R does not define biochem_connect_custom(). ",
                      "Ask Emily to fix it (see biochem_connection.R.example)."), kind = "config")
    }
    con <- tryCatch(fn(), error = function(e) fail(e, password))
    if (!inherits(con, "DBIConnection")) {
      .bc_stop(paste0("biochem_connect_custom() in config/biochem_connection.R did not return a ",
                      "database connection. ", .BC_SETUP_HINT), kind = "config")
    }
    return(con)
  }

  # 2. ROracle with explicit or file credentials.
  has_oracle <- .bc_has_pkg("ROracle")
  creds_file <- NA_character_
  if (has_oracle) {
    if (!(nzchar(user) && nzchar(password))) {
      creds_file <- .bc_find_creds_file()
      if (!is.na(creds_file)) {
        cr <- .bc_read_creds(creds_file)
        if (!nzchar(user)) user <- cr$user
        if (!nzchar(password)) password <- cr$password
      }
    }
    if (nzchar(user) && nzchar(password)) {
      dbname <- Sys.getenv("BIOCHEM_TNS", "PTRAN")
      return(tryCatch(.bc_dbconnect_oracle(user, password, dbname), error = function(e) fail(e, password)))
    }
    if (!(.bc_has_pkg("odbc") && nzchar(Sys.getenv("BIOCHEM_DSN", "")))) {
      looked <- paste(Filter(nzchar, .bc_creds_candidates()), collapse = ", ")
      msg <- if (!is.na(creds_file)) {
        paste0("Your BioChem credentials file (", creds_file, ") does not set both biochem.user and ",
               "biochem.password. Fix it, or enter your username and password in the dialog.")
      } else {
        paste0("No saved BioChem login found (looked for ", looked, "). Enter your BioChem username ",
               "and password in the dialog (they are kept only for this session), or create ",
               "biochem_creds.R on your Desktop with biochem.user and biochem.password.")
      }
      .bc_stop(msg, detail = "", kind = "no_creds")
    }
  }

  # 3. ODBC DSN fallback.
  if (!.bc_has_pkg("odbc")) {
    .bc_stop(paste0("Neither ROracle nor odbc is installed on this PC, so the app cannot reach BioChem. ",
                    "ROracle needs the Oracle client installed (the same setup as the BioChem Lab QC app); ",
                    "then run setup_lib.R or install.packages('ROracle') and restart the app. ",
                    .BC_SETUP_HINT), kind = "no_package")
  }
  uid <- if (nzchar(user)) user else Sys.getenv("BIOCHEM_USER", "")
  pwd <- if (nzchar(password)) password else Sys.getenv("BIOCHEM_PASSWORD", "")
  tryCatch(.bc_dbconnect_odbc(Sys.getenv("BIOCHEM_DSN", "BIOCHEM"), uid, pwd),
           error = function(e) fail(e, c(pwd, password)))
}

# ---- Queries --------------------------------------------------------------------

#' SQL for the loads query (by mission NAME). `name` must already be validated.
#' @noRd
.bc_sql_loads <- function(name) {
  paste0("SELECT DISTINCT dd.PROD_CREATED_DATE, dd.CREATED_DATE, d.NAME, d.DESCRIPTOR, dd.CREATED_BY ",
         "FROM biochem.bcdiscrete_mv d, biochem.bcdiscretedtails dd ",
         "WHERE d.NAME = ", .bc_lit(name), " AND d.COLLECTOR_SAMPLE_ID = dd.COLLECTOR_SAMPLE_ID")
}

#' SQL for the QC query (by DESCRIPTOR). `descriptor` must already be validated.
#' @noRd
.bc_sql_qc <- function(descriptor) {
  paste0("SELECT METHOD, DATA_QC_CODE, COUNT(1) AS DATA_POINT_COUNT ",
         "FROM biochem.discrete_data WHERE DESCRIPTOR = ", .bc_lit(descriptor), " ",
         "GROUP BY METHOD, DATA_QC_CODE ORDER BY METHOD, DATA_QC_CODE")
}

#' Pivot the QC counts: METHOD rows x DATA_QC_CODE columns, plus Total (base R).
#' @param qc Data frame with METHOD, DATA_QC_CODE, DATA_POINT_COUNT.
#' @return Data frame with column METHOD, one column per QC code (named by the
#'   code, e.g. "0", "1", "6"), and Total. Zero rows if qc is empty.
#' @noRd
.bc_qc_wide <- function(qc) {
  if (is.null(qc) || nrow(qc) == 0) {
    return(data.frame(METHOD = character(0), Total = numeric(0), stringsAsFactors = FALSE))
  }
  method <- ifelse(is.na(qc$METHOD), "(none)", as.character(qc$METHOD))
  code <- ifelse(is.na(qc$DATA_QC_CODE), "NA", as.character(qc$DATA_QC_CODE))
  codes <- unique(code)
  num <- suppressWarnings(as.numeric(codes))
  codes <- codes[order(is.na(num), num, codes)]
  methods <- sort(unique(method))
  m <- tapply(as.numeric(qc$DATA_POINT_COUNT), list(factor(method, methods), factor(code, codes)), sum)
  m[is.na(m)] <- 0
  out <- data.frame(METHOD = methods, stringsAsFactors = FALSE)
  for (cd in codes) out[[cd]] <- as.numeric(m[, cd])
  out$Total <- rowSums(m)
  rownames(out) <- NULL
  out
}

#' Check one mission in BioChem (on demand).
#'
#' Runs the two BioChem queries: loads by mission NAME (bcdiscrete_mv joined to
#' bcdiscretedtails) and QC counts by DESCRIPTOR (discrete_data). Values must
#' match `^[A-Za-z0-9_-]+$`; they are then inlined as quoted SQL literals. A
#' blank or invalid descriptor skips the QC query with a message. Never errors:
#' every problem comes back as `ok = FALSE` with a friendly `error` message.
#'
#' @param mission Mission name as stored in BioChem NAME (e.g. "EN728").
#' @param descriptor Mission descriptor (e.g. "32EV25728"); may be blank.
#' @param con Optional open DBI connection. If NULL, `biochem_connect()` is used
#'   and the connection is closed before returning. A supplied connection is
#'   left open.
#' @param user,password Optional credentials passed to biochem_connect() (e.g.
#'   from the login form). Never stored in the result.
#' @return list(ok, error, detail, needs_login, mission, descriptor, loads, qc,
#'   qc_wide, messages, summary_text, checked_at). `needs_login` is TRUE when
#'   no saved login was found or the login was rejected: show
#'   biochem_login_ui() (biochem_result_ui() already includes it). `loads` is sorted latest first with
#'   date columns formatted as text; `qc` has METHOD, DATA_QC_CODE,
#'   DATA_POINT_COUNT; `qc_wide` is METHOD x QC-code counts plus Total;
#'   `messages` is a character vector of notes (e.g. QC skipped); `detail` is
#'   the raw driver error (for logs), or "".
biochem_check <- function(mission, descriptor, con = NULL, user = NULL, password = NULL) {
  checked <- Sys.time()
  res <- list(ok = FALSE, error = "", detail = "", needs_login = FALSE,
              mission = if (is.null(mission) || length(mission) == 0) "" else trimws(as.character(mission[1])),
              descriptor = if (missing(descriptor) || is.null(descriptor) || length(descriptor) == 0 ||
                               is.na(descriptor[1])) "" else trimws(as.character(descriptor[1])),
              loads = NULL, qc = NULL, qc_wide = NULL, messages = character(0),
              summary_text = "", checked_at = format(checked, "%Y-%m-%d %H:%M"))
  if (is.na(res$mission)) res$mission <- ""

  name <- .bc_clean_value(res$mission)
  if (is.na(name)) {
    res$error <- if (!nzchar(res$mission)) {
      "No mission name given, so there is nothing to look up in BioChem."
    } else {
      paste0("Mission name '", res$mission, "' has characters BioChem names never contain ",
             "(only letters, digits, '_' and '-' are allowed). Fix the mission name and try again.")
    }
    return(res)
  }
  desc <- .bc_clean_value(res$descriptor)
  if (is.na(desc)) {
    res$messages <- c(res$messages, if (!nzchar(res$descriptor)) {
      "No descriptor recorded for this mission, so the QC-code check was skipped."
    } else {
      paste0("Descriptor '", res$descriptor, "' has invalid characters (only letters, digits, '_' and '-'), ",
             "so the QC-code check was skipped. Fix the descriptor and try again.")
    })
  }

  stage <- "connect"
  out <- tryCatch({
    if (is.null(con)) {
      con <- biochem_connect(user = user, password = password)
      on.exit(try(DBI::dbDisconnect(con), silent = TRUE), add = TRUE)
    } else if (!.bc_has_pkg("DBI")) {
      .bc_stop("The R package 'DBI' is not installed. Run setup_lib.R and restart the app.")
    }
    stage <- "query"
    loads <- .bc_tidy_df(DBI::dbGetQuery(con, .bc_sql_loads(name)))
    qc <- if (!is.na(desc)) .bc_tidy_df(DBI::dbGetQuery(con, .bc_sql_qc(desc))) else NULL
    list(loads = loads, qc = qc)
  }, error = function(e) e)

  if (inherits(out, "error")) {
    res$detail <- .bc_scrub(if (!is.null(out$detail)) out$detail else conditionMessage(out), password)
    res$error <- .bc_scrub(if (inherits(out, "biochem_friendly_error")) conditionMessage(out)
                           else .bc_friendly(conditionMessage(out), stage), password)
    res$needs_login <- isTRUE(out$kind %in% c("no_creds", "login_failed"))
    return(res)
  }

  # Loads: latest first, dates as text.
  loads <- out$loads
  if (nrow(loads) > 0) {
    k1 <- if ("PROD_CREATED_DATE" %in% names(loads)) .bc_sort_key(loads$PROD_CREATED_DATE) else rep(NA, nrow(loads))
    k2 <- if ("CREATED_DATE" %in% names(loads)) .bc_sort_key(loads$CREATED_DATE) else rep(NA, nrow(loads))
    loads <- loads[order(k1, k2, decreasing = TRUE, na.last = TRUE), , drop = FALSE]
    rownames(loads) <- NULL
  }
  for (nm in intersect(c("PROD_CREATED_DATE", "CREATED_DATE"), names(loads))) {
    loads[[nm]] <- .bc_fmt_date(loads[[nm]])
  }
  res$loads <- loads

  if (!is.null(out$qc)) {
    qc <- out$qc
    if ("DATA_POINT_COUNT" %in% names(qc)) qc$DATA_POINT_COUNT <- as.numeric(qc$DATA_POINT_COUNT)
    res$qc <- qc
    res$qc_wide <- .bc_qc_wide(qc)
    if (nrow(qc) == 0) {
      res$messages <- c(res$messages, paste0("No QC data points for descriptor ", desc, " in BioChem."))
    }
  }

  # One-line summary for the "Save as note" button.
  parts <- character(0)
  if (nrow(loads) == 0) {
    parts <- c(parts, paste0("no records for ", name, " in BioChem yet"))
  } else {
    last <- loads$PROD_CREATED_DATE[1]
    if (!nzchar(last) && "CREATED_DATE" %in% names(loads)) last <- loads$CREATED_DATE[1]
    by <- if ("CREATED_BY" %in% names(loads)) loads$CREATED_BY[1] else NA
    parts <- c(parts, paste0("last load ", if (nzchar(last)) last else "(date unknown)",
                             if (!is.na(by) && nzchar(by)) paste0(" (created by ", by, ")") else ""))
  }
  if (is.null(res$qc)) {
    parts <- c(parts, "QC not checked (no valid descriptor)")
  } else if (nrow(res$qc) == 0) {
    parts <- c(parts, paste0("0 points for ", desc))
  } else {
    tot <- tapply(res$qc$DATA_POINT_COUNT, ifelse(is.na(res$qc$DATA_QC_CODE), "NA",
                                                  as.character(res$qc$DATA_QC_CODE)), sum)
    cds <- setdiff(names(res$qc_wide), c("METHOD", "Total"))
    tot <- tot[cds]
    parts <- c(parts, paste0(.bc_num(sum(tot)), " points"),
               paste0("QC codes ", paste0(cds, ": ", .bc_num(tot), collapse = ", ")))
  }
  res$summary_text <- paste0("BioChem check ", format(checked, "%Y-%m-%d"), ": ",
                             paste(parts, collapse = "; "))
  res$ok <- TRUE
  res
}

# ---- UI -------------------------------------------------------------------------

#' Build an HTML table from a data frame (optionally highlighting QC columns).
#' @noRd
.bc_table <- function(df, amber_cols = character(0), number_cols = character(0), total_row = FALSE) {
  td_style <- "padding:3px 8px;border-bottom:1px solid #ddd;"
  amber <- "background:#ffe8a3;font-weight:bold;"
  head <- htmltools::tags$tr(lapply(names(df), function(nm) {
    htmltools::tags$th(nm, style = paste0(td_style, "text-align:left;border-bottom:2px solid #999;",
                                          if (nm %in% amber_cols) amber else ""))
  }))
  cell <- function(nm, v) {
    is_num <- nm %in% number_cols
    txt <- if (is.na(v)) "" else if (is_num) .bc_num(v) else as.character(v)
    hl <- nm %in% amber_cols && is_num && !is.na(v) && as.numeric(v) > 0
    htmltools::tags$td(txt, style = paste0(td_style, if (is_num) "text-align:right;" else "",
                                           if (hl) amber else ""))
  }
  rows <- lapply(seq_len(nrow(df)), function(i) {
    htmltools::tags$tr(lapply(names(df), function(nm) cell(nm, df[[nm]][i])))
  })
  if (total_row && nrow(df) > 0) {
    tr <- lapply(names(df), function(nm) {
      if (nm %in% number_cols) cell(nm, sum(as.numeric(df[[nm]]), na.rm = TRUE)) else htmltools::tags$td("")
    })
    tr[[1]] <- htmltools::tags$td(htmltools::tags$b("Total"), style = td_style)
    rows <- c(rows, list(htmltools::tags$tr(tr, style = "font-weight:bold;border-top:2px solid #999;")))
  }
  htmltools::tags$table(class = "table table-condensed bc-table",
                        style = "border-collapse:collapse;margin-bottom:10px;",
                        htmltools::tags$thead(head), htmltools::tags$tbody(rows))
}

#' Login form for BioChem (shown when no saved login exists or a login failed).
#'
#' A username field (input id `bc_user`), a password field (`bc_pass`) and a
#' "Connect and check" action button (`bc_login_go`). Plain htmltools markup
#' that Shiny's standard text/password/action-button bindings pick up when the
#' modal is shown. The password lives only in the browser and the Shiny
#' session: the app must pass it straight to biochem_check(user, password) and
#' must never write it to disk, a log, or a note.
#'
#' @param prefill_user Username to put in the username field (may be "").
#' @param message Optional short line shown above the fields.
#' @return An htmltools tagList.
biochem_login_ui <- function(prefill_user = "", message = NULL) {
  tags <- htmltools::tags
  if (is.null(prefill_user) || length(prefill_user) == 0 || is.na(prefill_user[1])) prefill_user <- ""
  field <- function(id, label, type, value = "", autocomplete = "off") {
    tags$div(class = "form-group shiny-input-container", style = "margin-bottom:8px;",
             tags$label(class = "control-label", `for` = id, label),
             tags$input(id = id, type = type, class = "form-control", value = value,
                        autocomplete = autocomplete, spellcheck = "false"))
  }
  htmltools::tagList(
    tags$div(class = "bc-login", style = "margin-top:10px;padding:10px;border:1px solid #ddd;background:#fafafa;",
             tags$b("BioChem login"),
             tags$p(style = "color:#777;font-size:90%;margin:4px 0 8px 0;",
                    if (!is.null(message) && nzchar(message)) message else
                      "Your password is used only for this session and is never saved."),
             field("bc_user", "Username", "text", as.character(prefill_user[1])),
             field("bc_pass", "Password", "password", "", autocomplete = "new-password"),
             tags$button(id = "bc_login_go", type = "button", class = "btn btn-primary action-button",
                         "Connect and check"))
  )
}

#' Modal body for a BioChem check result.
#'
#' Shows a status line, the loads table (latest first), the QC table
#' (METHOD x QC code, codes 0 and 6 highlighted amber), the summary line, and a
#' "Save as note" button. Clicking the button sends
#' `input$bc_save_note = list(mission, text, nonce)` to the Shiny server
#' (priority "event"). When `res$ok` is FALSE only the friendly error is shown,
#' followed by biochem_login_ui() if `res$needs_login` is TRUE.
#'
#' @param res Result of biochem_check().
#' @param mission Mission name for the note; defaults to `res$mission`.
#' @param prefill_user Username to prefill in the login form (if shown).
#' @return An htmltools tagList.
biochem_result_ui <- function(res, mission = res$mission, prefill_user = "") {
  tags <- htmltools::tags
  if (is.null(mission) || length(mission) == 0 || is.na(mission[1])) mission <- ""
  mission <- as.character(mission[1])
  checked <- if (!is.null(res$checked_at)) res$checked_at else ""

  if (!isTRUE(res$ok)) {
    return(htmltools::tagList(
      tags$div(class = "alert alert-danger bc-error", role = "alert",
               style = "padding:10px;border:1px solid #e0b4b4;background:#fff6f6;color:#9f3a38;",
               tags$b("BioChem check failed"),
               if (nzchar(mission)) paste0(" (", mission, ")") else NULL,
               tags$br(), res$error),
      if (length(res$messages)) tags$ul(lapply(res$messages, tags$li)) else NULL,
      tags$div(style = "color:#777;font-size:90%;", paste("Tried at", checked)),
      if (isTRUE(res$needs_login)) biochem_login_ui(prefill_user) else NULL
    ))
  }

  loads <- res$loads
  n_loads <- if (is.null(loads)) 0 else nrow(loads)
  loads_ui <- if (n_loads == 0) {
    tags$p(class = "bc-empty", style = "color:#9f6000;",
           paste0("No records for ", mission, " in BioChem yet."))
  } else {
    .bc_table(loads)
  }

  qcw <- res$qc_wide
  qc_ui <- if (is.null(qcw)) {
    tags$p(style = "color:#777;", "QC codes not checked.")
  } else if (nrow(qcw) == 0) {
    tags$p(style = "color:#777;", paste0("No QC data points for descriptor ", res$descriptor, "."))
  } else {
    num_cols <- setdiff(names(qcw), "METHOD")
    .bc_table(qcw, amber_cols = intersect(c("0", "6"), num_cols), number_cols = num_cols, total_row = TRUE)
  }

  payload <- jsonlite::toJSON(list(mission = mission, text = res$summary_text), auto_unbox = TRUE)
  onclick <- paste0("Shiny.setInputValue('bc_save_note', Object.assign(", payload,
                    ", {nonce: Date.now()}), {priority: 'event'});")

  htmltools::tagList(
    tags$div(class = "bc-status", style = "margin-bottom:8px;",
             tags$span(style = "color:#2c662d;font-weight:bold;", "Connected to BioChem"),
             paste0(" - ", mission,
                    if (nzchar(res$descriptor)) paste0(" / ", res$descriptor) else "",
                    " - checked ", checked)),
    if (length(res$messages)) {
      tags$div(class = "bc-messages", style = "color:#9f6000;",
               tags$ul(lapply(res$messages, tags$li)))
    } else NULL,
    tags$h4(paste0("Loads (", n_loads, if (n_loads == 1) " row" else " rows", ", latest first)")),
    loads_ui,
    tags$h4("QC codes by method"),
    tags$p(style = "color:#777;font-size:90%;margin:0 0 4px 0;",
           "Counts of data points. Codes 0 and 6 are highlighted (need attention)."),
    qc_ui,
    tags$p(class = "bc-summary", style = "font-family:monospace;background:#f5f5f5;padding:6px;",
           res$summary_text),
    tags$button(type = "button", class = "btn btn-default bc-save-note", onclick = onclick,
                "Save as note")
  )
}
