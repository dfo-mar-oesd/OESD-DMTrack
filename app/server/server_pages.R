# server/server_pages.R -- My queue, Add mission and About tabs
#
# Evaluated inside server().

# ======================= My queue =======================

queue_rows <- reactive({
  who <- or_default(input$q_person, "")
  g <- grid()
  if (!nzchar(who)) return(g[0, , drop = FALSE])
  mine <- vapply(g$current_owner, function(o) who %in% split_list(o), logical(1), USE.NAMES = FALSE)
  keep <- !g$complete & mine
  if (isTRUE(input$q_curyear)) keep <- keep & !is.na(g$year) & g$year == year_now
  q <- g[keep, , drop = FALSE]
  q[order(q$last_update, q$mission), , drop = FALSE]
})

output$q_summary <- renderUI({
  who <- or_default(input$q_person, "")
  if (!nzchar(who)) return(empty_state("Choose a person above to see what's waiting for them."))
  n <- nrow(queue_rows())
  cur <- isTRUE(input$q_curyear)
  if (!n) {
    return(empty_state(if (cur) {
      sprintf("Nothing from %d missions is waiting for %s right now. Untick \"Current year only\" to see older missions.",
              year_now, owner_name(who))
    } else sprintf("Nothing is waiting for %s right now.", owner_name(who))))
  }
  div(class = "summary-line", sprintf("%d dataset(s)%s waiting for %s.", n,
                                      if (cur) sprintf(" from %d missions", year_now) else "", owner_name(who)))
})

output$queue <- renderDT({
  q <- queue_rows()
  status <- vapply(seq_len(nrow(q)), function(i) q[[q$current_step_id[i]]][i], character(1))
  d <- data.frame(
    Mission = p0("<b>", html_escape(q$mission), "</b>"),
    Dataset = html_escape(q$dataset),
    `Next step` = html_escape(q$current_step),
    Batches = html_escape(q$current_batches),
    Status = status_cell_html(status, q$current_step_id),
    `Waiting since` = format_ts(q$last_update),
    Program = html_escape(q$program), Year = q$year,
    `Issue tags` = tag_pills_html_v(q$tags),
    check.names = FALSE, stringsAsFactors = FALSE
  )
  datatable(d, escape = FALSE, rownames = FALSE, selection = "single", class = "compact stripe hover",
            options = list(pageLength = 50, dom = "tip", ordering = FALSE,
                           language = list(emptyTable = "Nothing in this queue.")))
})
queue_proxy <- dataTableProxy("queue")

# Open a mission on the Summary page: filter to it and expand it.
show_in_summary <- function(m) {
  reset_filters()
  updateTextInput(session, "f_search", value = m)
  session$sendCustomMessage("dm_open", list(store = "dm", key = m))
  nav_select("nav", "summary")
  push_detail(m)
}

observeEvent(input$queue_rows_selected, {
  i <- input$queue_rows_selected
  q <- isolate(queue_rows())
  req(length(i) == 1, i <= nrow(q))
  show_in_summary(q$mission[i])
  selectRows(queue_proxy, NULL)
})

# ======================= Add mission =======================

a_group <- reactive(program_group(or_default(input$a_program, ""), CONFIG$programs))

observeEvent(input$a_program, {
  updateCheckboxInput(session, "a_carb", value = default_has_carbonate(input$a_program))
})

output$a_warning <- renderUI({
  m <- trimws(or_default(input$a_mission, ""))
  if (!nzchar(m)) return(NULL)
  w <- validate_descriptor(m, trimws(or_default(input$a_descriptor, "")), or_default(input$a_year, ""))
  exists <- toupper(m) %in% toupper(state()$missions_all$mission)
  tagList(
    if (exists) div(class = "warn-box", sprintf("A mission called %s already exists.", m)),
    if (nzchar(w)) div(class = "warn-box", "Descriptor check: ", w)
    else if (nzchar(or_default(input$a_descriptor, ""))) div(class = "ok-box", "Descriptor looks right.")
  )
})

output$a_batches_ui <- renderUI({
  if (!isTRUE(a_group() %in% c("FIXED", "BBMP"))) return(NULL)
  tagList(
    textInput("a_batches", "Batches for fixed-station data (separate with ;)",
              value = isolate(or_default(input$a_batches, "")), width = "100%",
              placeholder = "e.g. Jan-Apr;May-Aug;Sep-Dec"),
    helpText("Leave empty if the whole year is QC'd and loaded at once. You can change batches later.")
  )
})

a_dataset_names <- reactive({
  extra <- trimws(strsplit(or_default(input$a_extra, ""), "[,;]")[[1]])
  extra <- extra[nzchar(extra)]
  extra <- ifelse(grepl("^(bottle|ctd)", extra, ignore.case = TRUE), extra, paste("Bottle -", extra))
  unique(c("CTD", "Bottle", extra))
})

output$a_preview <- renderUI({
  div(style = "margin:8px 0;", tags$label("Datasets to create:"), paste(a_dataset_names(), collapse = ", "))
})

observeEvent(input$a_save, {
  m <- trimws(or_default(input$a_mission, ""))
  if (!nzchar(m)) return(warn("Please enter a mission name."))
  if (is_reporting_key(toupper(m))) return(warn("Names starting with AZMP-REPORT- are reserved for the AZMP Reporting tab."))
  if (toupper(m) %in% toupper(state()$missions_all$mission)) {
    return(warn(sprintf("%s already exists. Find it on the Summary page to change it.", m)))
  }
  if (is.na(or_default(input$a_year, NA))) return(warn("Please enter a year."))
  ds <- a_dataset_names()
  # Fixed stations: every dataset (CTD and bottle) gets the same batches.
  batches <- if (isTRUE(a_group() %in% c("FIXED", "BBMP"))) or_default(input$a_batches, "") else ""
  ok <- save_and_confirm(function() {
    append_mission(ROOT, USER, m, trimws(or_default(input$a_descriptor, "")), input$a_year,
                   input$a_program, or_default(input$a_season, ""), isTRUE(input$a_carb))
    append_dataset(ROOT, USER, m, ds, batches)
  }, sprintf("Mission %s saved with %d dataset(s).", m, length(ds)))
  if (ok) {
    for (id in c("a_mission", "a_descriptor", "a_extra")) updateTextInput(session, id, value = "")
    show_in_summary(m)
  }
})

# ======================= About =======================

output$about <- renderUI({
  f <- log_files(ROOT)
  me <- CONFIG$people$name[CONFIG$people$owner == default_person()]
  pr <- state()$problems
  ts <- state()$events$ts
  ts <- ts[grepl(TS_PATTERN, ts)]
  skew <- if (length(ts)) {
    as.numeric(difftime(as.POSIXct(max(ts), format = "%Y-%m-%dT%H:%M:%SZ", tz = "UTC"),
                        Sys.time(), units = "mins"))
  } else NA
  tags$dl(
    tags$dt("Signed in as"), tags$dd(USER, if (length(me)) paste0(" (", me, ")")),
    tags$dt("Tracker folder"), tags$dd(tags$code(ROOT)),
    tags$dt("Log folder"), tags$dd(tags$code(file.path(ROOT, "log"))),
    tags$dt("Log files"), tags$dd(sprintf("%d file(s): %d missions, %d datasets, %d events",
                                          length(f), sum(grepl("^missions_", basename(f))),
                                          sum(grepl("^datasets_", basename(f))),
                                          sum(grepl("^events_", basename(f))))),
    tags$dt("Your files"), tags$dd(paste0("log/", vapply(c("missions", "datasets", "events"), log_file_name,
                                                        character(1), user = USER), collapse = ", ")),
    tags$dt("Damaged log lines skipped"), tags$dd(
      if (!NROW(pr) || sum(pr$bad_lines) == 0) "None"
      else div(class = "warn-box", sprintf(
        "%d line(s) could not be read and were skipped: %s. All other lines were read normally.",
        sum(pr$bad_lines), paste(sprintf("%s (%d)", pr$file, pr$bad_lines), collapse = ", ")),
        " This usually means a save was interrupted (network drop). Tell Emily.")),
    if (!is.na(skew) && skew > 1) tagList(
      tags$dt("PC clock"),
      tags$dd(div(class = "warn-box", sprintf(
        "Your PC clock seems to be about %d minute(s) behind the newest saved update. Saves still work.",
        round(skew))))),
    tags$dt("Status page"), tags$dd(tags$code(file.path(ROOT, STATUS_HTML_FILE)),
                                    " (open it in a browser for a read-only view); ",
                                    tags$code(file.path(ROOT, STATUS_CSV_FILE)),
                                    " (one row per mission x dataset, for Excel); ",
                                    tags$code(file.path(ROOT, REPORTING_CSV_FILE)),
                                    " (AZMP Reporting products, for Excel)"),
    tags$dt("Report an issue or request a change"),
    tags$dd(tags$a(href = ISSUE_REPORT_URL, target = "_blank", rel = "noopener", "SharePoint form"),
            " (opens in a new tab)"),
    tags$dt("Missions / datasets tracked"), tags$dd(sprintf("%d / %d", nrow(state()$missions),
                                                           nrow(state()$datasets)))
  )
})

observeEvent(input$rebuild, do_rebuild(notify = TRUE))
