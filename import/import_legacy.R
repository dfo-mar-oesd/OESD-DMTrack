# import_legacy.R -- one-off import of the old QC tracking sheet into the tracker logs
#
# Usage (from the tracker folder):
#   Rscript import/import_legacy.R           # refuses if log/events_import.log (or .csv) exists
#   Rscript import/import_legacy.R --force   # deletes log/*_import.log and *_import.csv, then re-imports
#
# Reads  import/legacy_qc_tracking.tsv (bottle data only)
# Writes log/missions_import.*, log/datasets_import.*, log/events_import.* (extension set by core.R)
#        import/import_report.md
#
# Base R only. All writing goes through app/R/core.R (append_mission, append_dataset,
# append_event); see docs/SPEC.md "Legacy import" for the rules implemented here.

IMPORT_USER <- "import"
IMPORT_TS <- "2026-12-08T00:00:00Z"

# ---- Locate the tracker folder and load the shared library ---------------------

find_root <- function() {
  env <- Sys.getenv("TRACKER_ROOT", "")
  if (nzchar(env)) return(normalizePath(env, winslash = "/", mustWork = FALSE))
  f <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE))
  if (length(f) == 1) {
    root <- dirname(dirname(normalizePath(f, winslash = "/", mustWork = FALSE)))
    if (dir.exists(file.path(root, "config"))) return(root)
  }
  wd <- normalizePath(getwd(), winslash = "/", mustWork = FALSE)
  if (dir.exists(file.path(wd, "config"))) return(wd)
  if (basename(wd) == "import") return(dirname(wd))
  stop("Cannot find the tracker folder. Run from the tracker folder: Rscript import/import_legacy.R")
}

root <- find_root()
core <- file.path(root, "app", "R", "core.R")
if (!file.exists(core)) stop("Shared library not found: ", core)
source(core, local = FALSE)

args <- commandArgs(trailingOnly = TRUE)
force <- "--force" %in% args

log_dir <- file.path(root, "log")
# Log files were *.csv in early versions of core.R and are *.log now; handle both.
import_files <- as.vector(outer(c("missions", "datasets", "events"), c(".log", ".csv"),
                                function(k, ext) file.path(log_dir, paste0(k, "_", IMPORT_USER, ext))))
done_marker <- import_files[grepl("events_", basename(import_files))]
if (any(file.exists(done_marker))) {
  if (!force) {
    message("The legacy import has already been run (",
            paste(basename(done_marker[file.exists(done_marker)]), collapse = ", "), " exists in log/).\n",
            "Re-run with --force to delete log/*_import.log / *_import.csv and import again.")
    quit(save = "no", status = 1)
  }
}
if (force) {
  gone <- import_files[file.exists(import_files)]
  if (length(gone)) {
    file.remove(gone)
    message("--force: removed ", paste(basename(gone), collapse = ", "))
  }
}

cfg <- read_config(root)

# ---- Read the legacy sheet -----------------------------------------------------

tsv <- file.path(root, "import", "legacy_qc_tracking.tsv")
raw <- utils::read.delim(tsv, colClasses = "character", na.strings = character(0),
                         check.names = FALSE, quote = "", comment.char = "",
                         fileEncoding = "UTF-8-BOM", stringsAsFactors = FALSE)
raw[] <- lapply(raw, function(x) { x[is.na(x)] <- ""; trimws(x) })
expected <- c("Mission Name", "Descriptor", "Year", "Program", "Current Step", "Data_Available",
              "Quality_Control_LB", "Quality_Control_EO", "QC_Data_Loaded", "OCADS_Submission",
              "CCHDO_Submission", "SDG_Submission", "Notes")
miss <- setdiff(expected, names(raw))
if (length(miss)) stop("legacy_qc_tracking.tsv is missing column(s): ", paste(miss, collapse = ", "))
raw <- raw[nzchar(raw[["Mission Name"]]), , drop = FALSE]
dups <- unique(raw[["Mission Name"]][duplicated(raw[["Mission Name"]])])
n <- nrow(raw)

# ---- Program normalisation -------------------------------------------------------

prog_raw <- raw$Program
program <- prog_raw
season <- rep("", n)
seasonal <- regmatches(prog_raw, regexec("^(AZMP|GF)\\s*-\\s*(spring|summer|fall|winter)$",
                                          prog_raw, ignore.case = TRUE))
for (i in seq_len(n)) {
  if (length(seasonal[[i]]) == 3) {
    program[i] <- toupper(seasonal[[i]][2])
    season[i] <- tolower(seasonal[[i]][3])
  }
}
azo <- prog_raw == "AZ(O)MP"
program[azo] <- "AZMP"
unknown_prog <- !(program %in% cfg$programs$program)
group <- program_group(program, cfg$programs)

# ---- Value maps ------------------------------------------------------------------

maps <- list(
  Data_Available     = c("Yes" = "Done", "Partial" = "In progress", "No" = "Not started"),
  Quality_Control_LB = c("Complete" = "Done", "Not Started" = "Not started",
                         "In Progress" = "In progress", "NA" = "N/A"),
  Quality_Control_EO = c("Complete" = "Done", "In Progress" = "In progress",
                         "Partial" = "In progress", "Not Started" = "Not started"),
  QC_Data_Loaded     = c("Yes" = "Accepted", "No" = "Not started",
                         "Reload Required" = "Reload required"),
  OCADS_Submission   = c("Complete" = "Accepted", "Not Started" = "Not started", "NA" = "N/A"),
  CCHDO_Submission   = c("Complete" = "Accepted", "Not Started" = "Not started", "NA" = "N/A"),
  SDG_Submission     = c("Complete" = "Accepted", "Not Started" = "Not started", "NA" = "N/A")
)
# Legacy column -> step_id (SPEC_v2: Emily QC is now "DM QC" = dm_qc; lab_qc no longer exists)
col_step <- c(Data_Available = "received", Quality_Control_LB = "lead_qc", Quality_Control_EO = "dm_qc",
              QC_Data_Loaded = "biochem", OCADS_Submission = "ocads",
              CCHDO_Submission = "cchdo", SDG_Submission = "sdg")

# LB is the lead review for every group. GF routing has no lead_qc, so GF values are
# written as history only (not shown in the Summary or mission detail).
lb_step <- rep("lead_qc", n)

# ---- has_carbonate ------------------------------------------------------------------

carb_cols <- c("OCADS_Submission", "CCHDO_Submission", "SDG_Submission")
carb_vals <- as.matrix(raw[carb_cols])
waiting_carb <- grepl("waiting for carbonate", raw$Notes, ignore.case = TRUE)
# SPEC_v4: 2026+ HL2 missions have carbonate by default (historical HL2 stays rule-based).
hl2_new <- program == "HL2" & suppressWarnings(as.integer(raw$Year)) >= 2026
hl2_new[is.na(hl2_new)] <- FALSE
has_carbonate <- program == "AZOMP" | hl2_new |
  apply(carb_vals, 1, function(v) any(v %in% c("Complete", "Not Started"))) |
  waiting_carb

# ---- Tags from notes ----------------------------------------------------------------

note_tags <- function(x) {
  t <- character(0)
  has <- function(p) grepl(p, x, ignore.case = TRUE)
  if (has("6 flag")) t <- c(t, "6 flags remaining")
  if ((has("bottle qc") && (has("not loaded") || has("missing"))) ||
      has("no bottle qc|bottle data missing|missing qc")) t <- c(t, "Bottle QC not loaded")
  if (has("flags not loaded|nutrient flags|DM QC flags|silicate flags|nutrient QC missing"))
    t <- c(t, "Flags not loaded")
  if (has("HPLC missing")) t <- c(t, "HPLC missing")
  if (has("duplicat")) t <- c(t, "Duplicates in BioChem")
  if (has("extra .* in BioChem")) t <- c(t, "BioChem count mismatch")
  if (has("waiting for carbonate")) t <- c(t, "Waiting for carbonate")
  if (has("flag review")) t <- c(t, "Awaiting flag review")
  if (has("directly from BioChem")) t <- c(t, "QC from BioChem")
  if (has("value compared")) t <- c(t, "Compare with BioChem before load")
  if (has("CTD issue")) t <- c(t, "CTD depth issue")
  unique(t)
}

# ---- Descriptor validation ------------------------------------------------------------

desc_warn <- validate_descriptor(raw[["Mission Name"]], raw$Descriptor, raw$Year)
desc_bad <- nzchar(desc_warn)

# ---- Build rows ------------------------------------------------------------------------

mission <- raw[["Mission Name"]]
year <- raw$Year

missions_df <- data.frame(mission = mission, descriptor = raw$Descriptor, year = year,
                          program = program, season = season, has_carbonate = has_carbonate,
                          stringsAsFactors = FALSE)

ds_m <- c(mission, mission[year == "2026"])
ds_d <- c(rep("Bottle", n), rep("CTD", sum(year == "2026")))
ord <- order(match(ds_m, mission), ds_d != "CTD")
datasets_df <- data.frame(mission = ds_m[ord], dataset = ds_d[ord], stringsAsFactors = FALSE)

ev <- list()          # list of data.frames, bound at the end
unmapped <- list()    # column / value / missions
dormant <- list()     # events written for steps the current routing does not require
n_lb_na <- 0
add_ev <- function(...) ev[[length(ev) + 1]] <<- data.frame(..., stringsAsFactors = FALSE)

for (i in seq_len(n)) {
  m <- mission[i]
  req <- required_steps(list(program = program[i], has_carbonate = has_carbonate[i]),
                        "Bottle", cfg$routing, cfg$programs)$step_id
  for (col in names(maps)) {
    v <- raw[[col]][i]
    if (!nzchar(v)) {
      # Blank LB on a mission whose later QC/load happened: the review was skipped -> N/A
      if (col == "Quality_Control_LB" && lb_step[i] %in% req &&
          (raw$Quality_Control_EO[i] == "Complete" ||
           raw$QC_Data_Loaded[i] %in% c("Yes", "Reload Required"))) {
        add_ev(mission = m, dataset = "Bottle", step_id = lb_step[i], status = "N/A",
               note = "[import] LB blank in legacy sheet; assumed not applicable", tags = "")
        n_lb_na <- n_lb_na + 1
      }
      next                                    # otherwise blank -> no event
    }
    st <- unname(maps[[col]][v])
    if (is.na(st)) {
      unmapped[[length(unmapped) + 1]] <- data.frame(column = col, value = v, mission = m,
                                                     stringsAsFactors = FALSE)
      next
    }
    step <- if (col == "Quality_Control_LB") lb_step[i] else col_step[[col]]
    if (!(step %in% req)) {
      dormant[[length(dormant) + 1]] <- data.frame(mission = m, program = program[i],
                                                   step_id = step, status = st,
                                                   stringsAsFactors = FALSE)
    }
    add_ev(mission = m, dataset = "Bottle", step_id = step, status = st, note = "", tags = "")
  }

  # Legacy note -> one note row on the Bottle dataset, with auto tags
  nt <- raw$Notes[i]
  if (nzchar(nt)) {
    add_ev(mission = m, dataset = "Bottle", step_id = "note", status = "",
           note = paste0("[legacy sheet] ", nt), tags = join_list(note_tags(nt)))
  }

  # Import checks -> one mission-wide note row tagged "Descriptor check"
  chk <- character(0)
  if (desc_bad[i]) chk <- c(chk, paste("Descriptor check:", desc_warn[i]))
  if (azo[i]) chk <- c(chk, "Program was recorded as 'AZ(O)MP' in the legacy sheet; imported as AZMP. Please confirm the program.")
  if (unknown_prog[i]) chk <- c(chk, sprintf("Program '%s' is not in config/programs.csv.", program[i]))
  if (length(chk)) {
    add_ev(mission = m, dataset = "", step_id = "note", status = "",
           note = paste("[import]", paste(chk, collapse = " ")), tags = "Descriptor check")
  }
}
events_df <- do.call(rbind, ev)
unmapped <- if (length(unmapped)) do.call(rbind, unmapped) else
  data.frame(column = character(0), value = character(0), mission = character(0))
dormant <- if (length(dormant)) do.call(rbind, dormant) else
  data.frame(mission = character(0), program = character(0), step_id = character(0), status = character(0))

# ---- Write via core.R --------------------------------------------------------------------

append_mission(root, IMPORT_USER, mission = missions_df$mission,
               descriptor = missions_df$descriptor, year = missions_df$year,
               program = missions_df$program, season = missions_df$season,
               has_carbonate = missions_df$has_carbonate, active = TRUE, ts = IMPORT_TS)
append_dataset(root, IMPORT_USER, mission = datasets_df$mission, dataset = datasets_df$dataset,
               batches = "", active = TRUE, ts = IMPORT_TS)
append_event(root, IMPORT_USER, mission = events_df$mission, dataset = events_df$dataset,
             batch = "", step_id = events_df$step_id, status = events_df$status,
             note = events_df$note, tags = events_df$tags, ts = IMPORT_TS)

# ---- Report --------------------------------------------------------------------------------

md_table <- function(df) {
  if (nrow(df) == 0) return("_None._")
  esc <- function(x) gsub("|", "\\|", as.character(x), fixed = TRUE)
  c(paste0("| ", paste(names(df), collapse = " | "), " |"),
    paste0("|", paste(rep("---", ncol(df)), collapse = "|"), "|"),
    apply(df, 1, function(r) paste0("| ", paste(esc(r), collapse = " | "), " |")))
}

prog_counts <- as.data.frame(table(program = program, group = group, useNA = "ifany"),
                             stringsAsFactors = FALSE)
prog_counts <- prog_counts[prog_counts$Freq > 0, , drop = FALSE]
names(prog_counts)[3] <- "missions"
prog_counts$has_carbonate <- vapply(seq_len(nrow(prog_counts)), function(k)
  sum(has_carbonate[program == prog_counts$program[k]]), integer(1))
prog_counts <- prog_counts[order(prog_counts$group, prog_counts$program), , drop = FALSE]

raw_prog <- as.data.frame(table(legacy_program = prog_raw), stringsAsFactors = FALSE)
raw_prog$imported_as <- vapply(raw_prog$legacy_program, function(p) {
  k <- which(prog_raw == p)[1]
  if (nzchar(season[k])) paste0(program[k], " (season ", season[k], ")") else program[k]
}, character(1))
names(raw_prog)[2] <- "missions"
raw_prog <- raw_prog[c("legacy_program", "imported_as", "missions")]

step_ev <- events_df[events_df$step_id != "note", , drop = FALSE]
step_order <- c("received", "lead_qc", "dm_qc", "biochem", "cioos", "ocads", "sdg", "cchdo")
status_order <- unique(c(QC_STATUSES, SUBMISSION_STATUSES))
tab <- table(factor(step_ev$step_id, levels = step_order),
             factor(step_ev$status, levels = status_order))
tab <- tab[rowSums(tab) > 0, colSums(tab) > 0, drop = FALSE]
status_counts <- data.frame(step_id = rownames(tab), as.data.frame.matrix(tab),
                            check.names = FALSE, stringsAsFactors = FALSE)

desc_df <- data.frame(mission = mission, descriptor = ifelse(nzchar(raw$Descriptor), raw$Descriptor, "(blank)"),
                      year = year, problem = desc_warn, stringsAsFactors = FALSE)[desc_bad, , drop = FALSE]

note_rows <- events_df[events_df$step_id == "note" & events_df$dataset == "Bottle", , drop = FALSE]
tag_counts <- table(unlist(lapply(note_rows$tags, split_list)))
tag_df <- data.frame(tag = names(tag_counts), missions = as.integer(tag_counts), stringsAsFactors = FALSE)
untagged <- unique(sub("^\\[legacy sheet\\] ", "", note_rows$note[!nzchar(note_rows$tags)]))

unmapped_sum <- if (nrow(unmapped)) aggregate(mission ~ column + value, unmapped,
                                              function(x) paste(x, collapse = ", ")) else unmapped
dormant_sum <- if (nrow(dormant)) {
  d <- aggregate(mission ~ program + step_id + status, dormant, length)
  names(d)[4] <- "events"; d
} else dormant

written_name <- function(kind) {
  f <- list.files(log_dir, pattern = sprintf("^%s_%s\\.(log|csv)$", kind, IMPORT_USER))
  if (length(f)) f[1] else sprintf("%s_%s.log", kind, IMPORT_USER)
}
reload <- raw$QC_Data_Loaded == "Reload Required"
reload_eo <- raw$Quality_Control_EO[reload]
reload_eo[!nzchar(reload_eo)] <- "(blank)"
reload_cnt <- table(reload_eo)
reload_tab <- data.frame(Quality_Control_EO = names(reload_cnt), missions = as.integer(reload_cnt),
                         stringsAsFactors = FALSE)

# The logs are already written: build the report defensively so a failing summary
# section never leaves the import without import_report.md.
report <- tryCatch(c(
  "# Legacy import report",
  "",
  sprintf("Generated %s by `import/import_legacy.R`%s.", now_utc(), if (force) " (--force)" else ""),
  "",
  sprintf("Source: `import/legacy_qc_tracking.tsv`, %d rows. Imported as user `%s`, all timestamps `%s`.",
          n, IMPORT_USER, IMPORT_TS),
  "",
  "## Rows written",
  "",
  sprintf("- `log/%s`: %d missions (%d with has_carbonate = TRUE)", written_name("missions"), nrow(missions_df), sum(has_carbonate)),
  sprintf("- `log/%s`: %d datasets (%d `Bottle`, %d `CTD` for 2026 missions)",
          written_name("datasets"), nrow(datasets_df), sum(datasets_df$dataset == "Bottle"), sum(datasets_df$dataset == "CTD")),
  sprintf("- `log/%s`: %d rows (%d step events, %d legacy notes, %d import-check notes)",
          written_name("events"), nrow(events_df), nrow(step_ev), nrow(note_rows),
          sum(events_df$step_id == "note" & events_df$dataset == "")),
  if (length(dups)) sprintf("- **Duplicate mission names in the sheet** (later row wins): %s", paste(dups, collapse = ", ")) else NULL,
  "",
  "## Missions by program",
  "",
  md_table(prog_counts),
  "",
  "Legacy program values and how they were imported:",
  "",
  md_table(raw_prog),
  "",
  "## Step events by status",
  "",
  "Blank cells in the sheet produce no event (the step shows as `Not started`).",
  "",
  md_table(status_counts),
  "",
  "## BioChem reloads",
  "",
  sprintf("%d missions have `QC_Data_Loaded = Reload Required`; they are imported as biochem `Reload required` (red, needs attention) whatever their DM QC status (legacy column Quality_Control_EO). %d of them already have DM QC `Complete`, so they are ready to resend to BioChem; the rest still need QC first.",
          sum(reload), sum(reload & raw$Quality_Control_EO == "Complete")),
  "",
  md_table(reload_tab),
  "",
  "## Descriptor problems",
  "",
  "Checked with `validate_descriptor()` (descriptor 2-digit year = year, last 3 digits = mission's last 3 digits, mission has a ship prefix).",
  "Each mission below has a mission-wide note tagged `Descriptor check`.",
  "",
  md_table(desc_df),
  "",
  if (any(azo)) c(sprintf("Program `AZ(O)MP` (imported as AZMP, tagged `Descriptor check` with a note to confirm the program): %s",
                          paste(mission[azo], collapse = ", ")), "") else NULL,
  if (any(unknown_prog)) c(sprintf("**Programs not in config/programs.csv**: %s",
                                   paste(unique(program[unknown_prog]), collapse = ", ")), "") else NULL,
  "## Unmapped values",
  "",
  "Values with no mapping rule (no event written):",
  "",
  md_table(unmapped_sum),
  "",
  "## Events for steps the current routing does not require",
  "",
  "These legacy values were still written (history is kept) but are not shown on the Summary page or in the mission detail,",
  "because the mission's group/has_carbonate does not require that step (e.g. GF has no lead QC, BBMP has no OCADS/SDG/CCHDO,",
  "or an `NA` carbonate submission on a mission without carbonate). If has_carbonate is changed later they reappear.",
  "",
  md_table(dormant_sum),
  "",
  "## Issue tags from notes",
  "",
  md_table(tag_df),
  "",
  "Notes that matched no tag rule (imported as plain notes):",
  "",
  if (length(untagged)) paste0("- ", untagged) else "_None._",
  "",
  "## Assumptions",
  "",
  "- **`Quality_Control_LB` is the lead / Lindsay review column.** It is imported as `lead_qc` for every group. GF routing has no lead QC, so GF values are kept as history only (listed in the table of steps not required above).",
  "- `Quality_Control_EO` is imported as `dm_qc` (DM QC). Lab QC is no longer a step; \"Data received\" means the lab has delivered its QC'd data.",
  sprintf("- **Blank `Quality_Control_LB`.** For groups with a lead QC step, where DM QC is `Complete` or QC_Data_Loaded is `Yes`/`Reload Required`, lead_qc was written as `N/A` with the note \"[import] LB blank in legacy sheet; assumed not applicable\" (%d missions). Otherwise a blank LB gives no event (`Not started`).",
          n_lb_na),
  "- CIOOS is a CTD-only step and the sheet covers bottle data only, so no CIOOS events are imported. Before 2026 there are no CTD datasets, so historical missions have no CIOOS step at all; 2026 CTD datasets show CIOOS `Not started`.",
  "- `Current Step` is ignored; the current step is derived from the step statuses.",
  "- The sheet covers bottle data only: every mission gets a `Bottle` dataset with no batches; no CTD events are imported. 2026 missions also get an empty `CTD` dataset.",
  sprintf("- has_carbonate is TRUE for AZOMP and for HL2 missions from 2026 on (%s); otherwise TRUE if any of OCADS/CCHDO/SDG is `Complete` or `Not Started`, or the notes say \"waiting for carbonate\". Historical HL2 missions (2025 and earlier) stay FALSE because the legacy sheet has `NA` for every carbonate submission (%d of %d historical HL2 missions have has_carbonate TRUE). Fixed stations never go to CCHDO.",
          if (any(hl2_new)) paste(mission[hl2_new], collapse = ", ") else "none",
          sum(has_carbonate & program == "HL2" & !hl2_new), sum(program == "HL2" & !hl2_new)),
  "- Legacy notes are imported on the `Bottle` dataset, prefixed `[legacy sheet]`. Descriptor/program checks are separate mission-wide notes prefixed `[import]`.",
  "- All imported rows share one timestamp, so a dataset's current tags are the union of the tags on its imported rows.",
  "- `Partial` in Quality_Control_EO is treated as `In progress`; `NA` in Quality_Control_LB or a submission column becomes `N/A` (complete).",
  "- Tag rules are those in docs/SPEC.md, plus `no bottle qc`, `bottle data missing` and `missing qc` for `Bottle QC not loaded` (review fix). Notes that match no rule (listed above) can be tagged in the app."
), error = function(e) {
  warning("Could not build the full import report: ", conditionMessage(e), call. = FALSE)
  c("# Legacy import report", "",
    sprintf("Generated %s. **The full report failed:** %s", now_utc(), conditionMessage(e)), "",
    sprintf("- missions: %d, datasets: %d, events: %d", nrow(missions_df), nrow(datasets_df), nrow(events_df)),
    sprintf("- descriptor problems: %s", if (any(desc_bad)) paste(mission[desc_bad], collapse = ", ") else "none"))
})
report <- unlist(report)
writeLines(report, file.path(root, "import", "import_report.md"), useBytes = TRUE)

message(sprintf("Imported %d missions, %d datasets, %d events (%d descriptor problems). Report: import/import_report.md",
                nrow(missions_df), nrow(datasets_df), nrow(events_df), sum(desc_bad)))
if (any(desc_bad)) {
  message("Descriptor problems:\n", paste0("  ", mission[desc_bad], " / ",
                                           ifelse(nzchar(raw$Descriptor[desc_bad]), raw$Descriptor[desc_bad], "(blank)"),
                                           ": ", desc_warn[desc_bad], collapse = "\n"))
}
if (nrow(unmapped)) warning(nrow(unmapped), " unmapped value(s); see import/import_report.md")
