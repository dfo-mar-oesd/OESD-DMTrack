# status_page.R -- writes the read-only status page and CSV exports
#
# write_status_page(root, grid, config, summary, st, state) writes:
#  - <root>/OESD_DM_Status.html (STATUS_HTML_FILE): the same one-row-per-mission summary as the app
#    (Mission, QC, Submission, Issue tags, Notes) with a legend, a "generated
#    at" stamp, a text filter and incomplete / needs-attention checkboxes.
#    Clicking a mission expands its read-only steps table (precomputed, hidden
#    in the file). Self-contained: inline CSS and vanilla JS, no CDN.
#  - <root>/OESD_DM_Missions_Detail.csv (STATUS_CSV_FILE): full detail, one
#    row per mission x dataset with one column per step (UTF-8 with BOM for
#    Excel). Nothing reads it back.
#  - <root>/OESD_DM_AZMP_Reporting.csv (REPORTING_CSV_FILE): AZMP Reporting
#    products x report years (only with config/reporting_products.csv).
# The files written by older versions (status.html, status.csv,
# reporting_status.csv; LEGACY_STATUS_FILES) are deleted from the same folder
# afterwards, so the shared folder doesn't keep stale copies.
# Returns invisibly list(html = path, csv_ok = TRUE/FALSE, csv_error = "").
# Requires core.R to be sourced first.

APP_NAME <- "OESD DMTrack"
APP_SUBTITLE <- "Data Management Tracker \u00b7 Ocean Ecosystem Science Division"

# Output file names (in the tracker root).
STATUS_HTML_FILE <- "OESD_DM_Status.html"
STATUS_CSV_FILE <- "OESD_DM_Missions_Detail.csv"
REPORTING_CSV_FILE <- "OESD_DM_AZMP_Reporting.csv"
LEGACY_STATUS_FILES <- c("status.html", "status.csv", "reporting_status.csv")

# Where to report a problem or request a change (SharePoint form).
ISSUE_REPORT_URL <- paste0(
  "https://086gc.sharepoint.com/sites/BioChem/_layouts/15/listforms.aspx",
  "?cid=MDFhZDljMjItMjQwNy00YjUyLWIyZWUtZTNkMDIxNDUyY2Jk",
  "&nav=ZTIwZjc2NGYtMmM1MC00YTFiLTkwMzgtYzY4NTgzNTllOTQz")

write_status_page <- function(root, grid, config = read_config(root), summary = NULL,
                              st = NULL, state = NULL, file = file.path(root, STATUS_HTML_FILE)) {
  if (is.null(state)) state <- read_all_logs(root)
  if (is.null(st)) st <- status_table(state, config)
  if (is.null(summary)) summary <- mission_summary(state, config, st, grid)
  steps <- step_columns(config$routing)
  generated <- format(Sys.time(), "%Y-%m-%d %H:%M %Z")

  rows <- character(nrow(summary))
  for (i in seq_len(nrow(summary))) {
    s <- summary[i, ]
    flags <- paste0(if (isTRUE(s$needs_attention)) " attn" else "", if (isTRUE(s$complete)) " done" else "")
    meta <- paste(c(s$program, ifelse(is.na(s$year), "", s$year), s$descriptor)[
      nzchar(c(s$program, ifelse(is.na(s$year), "", s$year), s$descriptor))], collapse = " \u00b7 ")
    detail <- mission_steps_html(s$mission, st, state$datasets, grid, config, interactive = FALSE)
    rows[i] <- paste0(
      '<tr class="r', flags, '" onclick="tg(this)">',
      '<td><span class="chev"></span><b>', html_escape(s$mission), '</b><div class="sub">',
      html_escape(meta), "</div></td>",
      "<td>", s$qc_html, "</td><td>", s$sub_html, "</td><td>", s$tags_html, "</td><td>",
      s$note_html, "</td></tr>\n",
      '<tr class="d" style="display:none"><td colspan="5">', detail, "</td></tr>"
    )
  }
  if (!length(rows)) rows <- '<tr><td colspan="5" class="empty">No missions recorded yet.</td></tr>'

  # AZMP Reporting section(s) and the reporting CSV (SPEC_v3).
  rep_cfg <- tryCatch(read_reporting_config(root), error = function(e) NULL)
  rep_html <- ""
  if (!is.null(rep_cfg) && nrow(rep_cfg)) {
    rev <- if (is.null(state$report_events)) empty_df(LOG_COLUMNS$events) else state$report_events
    years <- reporting_years(rev)
    latest_y <- max(years)
    show_years <- latest_y
    prev <- years[years < latest_y]
    if (length(prev)) {
      py <- max(prev)
      if (!all(reporting_summary(rev, rep_cfg, py)$pushed_done)) show_years <- c(latest_y, py)
    }
    rep_html <- paste(vapply(show_years, function(y) reporting_section_html(rev, rep_cfg, y), character(1)),
                      collapse = "\n")
  }

  legend <- paste0('<span class="st st-', names(STATUS_LEGEND), ' leg">', html_escape(STATUS_LEGEND),
                   "</span>", collapse = " ")
  css <- paste0(
    "body{font-family:Segoe UI,Arial,sans-serif;margin:16px;color:#212529;}\n",
    "h1{font-size:1.4em;margin:0;}\n.subtitle{color:#6c757d;margin-bottom:4px;}\n",
    ".meta{color:#6c757d;font-size:0.9em;margin-bottom:10px;}\n",
    ".controls{margin:8px 0;display:flex;gap:16px;align-items:center;flex-wrap:wrap;}\n",
    ".controls input[type=text]{padding:4px 8px;width:280px;}\n",
    "table.sum{border-collapse:collapse;font-size:0.9em;width:100%;table-layout:fixed;}\n",
    "table.sum>tbody>tr>td,table.sum>thead>tr>th{border-bottom:1px solid #dee2e6;padding:5px 6px;",
    "vertical-align:top;word-wrap:break-word;}\n",
    "table.sum>thead>tr>th{background:#343a40;color:#fff;text-align:left;position:sticky;top:0;}\n",
    "tr.r{cursor:pointer;}\ntr.r:hover{background:#f8f9fa;}\ntr.d>td{background:#fafbfc;padding:8px 12px;}\n",
    ".chev::before{content:'\\25B8';color:#6c757d;margin-right:4px;}\n",
    "tr.open .chev::before{content:'\\25BE';}\n",
    ".sub{color:#6c757d;font-size:0.85em;}\n.leg{display:inline-block;margin-right:6px;width:auto;}\n",
    ".empty{text-align:center;color:#6c757d;padding:20px;}\n",
    "h2{font-size:1.15em;margin:28px 0 6px 0;}\n",
    "table.rep{border-collapse:collapse;font-size:0.9em;width:100%;max-width:900px;}\n",
    "table.rep td,table.rep th{border-bottom:1px solid #dee2e6;padding:4px 6px;text-align:left;vertical-align:top;}\n",
    "table.rep th{background:#343a40;color:#fff;}\n",
    summary_css(), reporting_css()
  )
  js <- paste0(
    "function tg(r){var d=r.nextElementSibling;var o=d.style.display==='none';",
    "d.style.display=o?'':'none';r.classList.toggle('open',o);}\n",
    "function f(){var q=document.getElementById('q').value.toLowerCase().split(/\\s+/).filter(Boolean);",
    "var a=document.getElementById('attn').checked,o=document.getElementById('open').checked,n=0;",
    "var rs=document.querySelectorAll('tbody tr.r');",
    "for(var i=0;i<rs.length;i++){var r=rs[i],t=r.textContent.toLowerCase(),s=true;",
    "for(var j=0;j<q.length;j++){if(t.indexOf(q[j])<0){s=false;break;}}",
    "if(a&&!r.classList.contains('attn'))s=false;if(o&&r.classList.contains('done'))s=false;",
    "r.style.display=s?'':'none';var d=r.nextElementSibling;",
    "d.style.display=(s&&r.classList.contains('open'))?'':'none';if(s)n++;}",
    "document.getElementById('n').textContent=n+' of '+rs.length+' missions shown';}\n",
    "document.addEventListener('DOMContentLoaded',f);"
  )
  html <- paste0(
    "<!DOCTYPE html>\n<html lang=\"en\"><head><meta charset=\"utf-8\">\n",
    "<title>", APP_NAME, " - status</title>\n<style>\n", css, "</style></head><body>\n",
    "<h1>", APP_NAME, "</h1>\n<div class=\"subtitle\">", html_escape(APP_SUBTITLE), "</div>\n",
    "<div class=\"meta\">Generated at ", html_escape(generated),
    ". Read-only snapshot; open ", APP_NAME, " to make changes. Click a mission to see its steps. ",
    "<a href=\"", html_escape(ISSUE_REPORT_URL), "\" target=\"_blank\" rel=\"noopener\">",
    "Report an issue or request a change</a></div>\n",
    "<div>", legend, "</div>\n",
    "<div class=\"controls\"><input type=\"text\" id=\"q\" placeholder=\"Filter (e.g. AZMP 2025)\" oninput=\"f()\">",
    "<label><input type=\"checkbox\" id=\"open\" onchange=\"f()\"> Incomplete only</label>",
    "<label><input type=\"checkbox\" id=\"attn\" onchange=\"f()\"> Needs attention only</label>",
    "<span id=\"n\" class=\"sub\"></span></div>\n",
    "<table class=\"sum\"><colgroup><col style=\"width:20%\"><col style=\"width:28%\">",
    "<col style=\"width:22%\"><col style=\"width:13%\"><col style=\"width:17%\"></colgroup>",
    "<thead><tr><th>Mission</th><th>QC</th><th>Submission</th><th>Issue tags</th><th>Notes</th></tr></thead>",
    "<tbody>\n", paste(rows, collapse = "\n"), "\n</tbody></table>\n", rep_html,
    "<script>", js, "</script>\n</body></html>\n"
  )
  replace_file(file, html, bom = FALSE)

  csv_file <- file.path(dirname(file), STATUS_CSV_FILE)
  csv_error <- tryCatch({
    replace_file(csv_file, status_csv_text(grid, steps, config), bom = TRUE)
    ""
  }, error = function(e) conditionMessage(e))
  if (!is.null(rep_cfg) && nrow(rep_cfg)) {
    rep_err <- tryCatch({
      replace_file(file.path(dirname(file), REPORTING_CSV_FILE),
                   reporting_csv_text(rev, rep_cfg, reporting_years(rev)), bom = TRUE)
      ""
    }, error = function(e) conditionMessage(e))
    if (nzchar(rep_err)) csv_error <- paste(c(csv_error[nzchar(csv_error)], rep_err), collapse = "; ")
  }
  remove_legacy_status_files(dirname(file),
                             keep = c(file, csv_file, file.path(dirname(file), REPORTING_CSV_FILE)))
  invisible(list(html = file, csv_ok = !nzchar(csv_error), csv_error = csv_error))
}

# Delete the output files of older versions (status.html, status.csv,
# reporting_status.csv) from `dir`; failures (locked, no permission) are
# ignored. Never deletes a file in `keep` (compared case-insensitively, as
# Windows file names are).
remove_legacy_status_files <- function(dir, keep = character(0)) {
  keep <- tolower(normalizePath(keep, winslash = "/", mustWork = FALSE))
  for (f in file.path(dir, LEGACY_STATUS_FILES)) {
    if (tolower(normalizePath(f, winslash = "/", mustWork = FALSE)) %in% keep) next
    tryCatch(if (file.exists(f)) suppressWarnings(file.remove(f)), error = function(e) NULL)
  }
  invisible()
}

# Read-only product table for one report year (the status page).
reporting_section_html <- function(report_events, products, year) {
  rsum <- reporting_summary(report_events, products, year)
  rows <- vapply(seq_len(nrow(rsum)), function(i) {
    r <- rsum[i, ]
    paste0("<tr><td><b>", html_escape(r$product_label), '</b> <span class="sub">', html_escape(r$product),
           "</span></td><td>", scripts_progress_html(r$k_done, r$n_scripts, r$scripts_category),
           "</td><td>", chip(r$plots, status_category(r$plots)), "</td><td>",
           chip(r$pushed, status_category(r$pushed)), "</td><td>", tag_pills_html(r$tags), "</td></tr>")
  }, character(1))
  paste0("<h2>AZMP Reporting ", year, "</h2>",
         sprintf('<div class="sub">%d products \u00b7 %d with all scripts run \u00b7 %d plots checked \u00b7 %d pushed to azmpdata</div>',
                 nrow(rsum), sum(rsum$k_done == rsum$n_scripts), sum(rsum$plots %in% COMPLETE_STATUSES),
                 sum(rsum$pushed_done)),
         '<table class="rep"><tr><th>Product</th><th>Scripts</th><th>Plots checked</th>',
         "<th>Pushed to azmpdata</th><th>Issue tags</th></tr>", paste(rows, collapse = ""), "</table>")
}

# CSV text of the grid for Excel (status labels as shown in the app).
status_csv_text <- function(grid, steps, config) {
  people <- config$people
  who <- vapply(grid$current_owner, function(o) {
    k <- split_list(o)
    nm <- people$name[match(k, people$owner)]
    paste(ifelse(is.na(nm), k, nm), collapse = "; ")
  }, character(1), USE.NAMES = FALSE)
  out <- data.frame(Mission = grid$mission, Dataset = grid$dataset,
                    Batches = gsub(";", "; ", grid$batches),
                    Year = ifelse(is.na(grid$year), "", grid$year), Program = grid$program,
                    Season = grid$season, Descriptor = grid$descriptor,
                    check.names = FALSE, stringsAsFactors = FALSE)
  for (s in names(steps)) out[[steps[[s]]]] <- status_label(grid[[s]], s)
  out[["Current step"]] <- grid$current_step
  out[["Waiting for"]] <- who
  out[["Issue tags"]] <- gsub(";", "; ", grid$tags)
  out[["Latest note"]] <- grid$last_note
  out[["Last update"]] <- format_ts(grid$last_update)
  out[] <- lapply(out, function(x) gsub("(\r\n|\r|\n)", " / ", as.character(x)))
  rows <- c(paste(csv_quote(names(out)), collapse = ","),
            if (nrow(out)) do.call(paste, c(lapply(out, csv_quote), sep = ",")))
  paste0(rows, "\r\n", collapse = "")
}

# Write text to a temp file in the same folder, then swap it in, so a reader
# never sees a half-written file. bom = TRUE adds a UTF-8 BOM (for Excel).
replace_file <- function(file, text, bom = FALSE) {
  tmp <- paste0(file, ".tmp-", clean_user_id(current_user()))
  con <- file(tmp, open = "wb")
  if (bom) writeBin(as.raw(c(0xef, 0xbb, 0xbf)), con)
  writeBin(charToRaw(enc2utf8(text)), con)
  close(con)
  if (!isTRUE(file.rename(tmp, file))) {
    ok <- suppressWarnings(file.copy(tmp, file, overwrite = TRUE))
    unlink(tmp)
    if (!ok) stop("Could not write ", file, " (is it open in another program?)")
  }
  invisible(file)
}
