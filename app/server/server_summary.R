# server/server_summary.R -- Summary tab: table, expand-in-place detail, click-to-cycle, Undo
#
# Evaluated inside server() after server_core.R.

# ======================= Summary =======================

last_year_range <- NULL
observe({
  yrs <- state()$missions$year
  yrs <- yrs[!is.na(yrs)]
  if (!length(yrs)) return()
  r <- c(min(yrs), max(c(yrs, year_now)))
  if (identical(r, last_year_range)) return()
  last_year_range <<- r
  updateSliderInput(session, "f_year", min = r[1], max = r[2],
                    value = if (isTRUE(isolate(input$f_curyear))) c(year_now, year_now) else r)
})

observeEvent(input$f_curyear, {
  on <- isTRUE(input$f_curyear)
  if (on) updateSliderInput(session, "f_year", value = c(year_now, year_now))
  else if (!is.null(last_year_range)) updateSliderInput(session, "f_year", value = last_year_range)
  session$sendCustomMessage("dm_year_disable", list(disable = on))
}, ignoreInit = TRUE)

reset_filters <- function() {
  updateTextInput(session, "f_search", value = "")
  updateCheckboxInput(session, "f_curyear", value = FALSE)
  if (!is.null(last_year_range)) updateSliderInput(session, "f_year", value = last_year_range)
  updateSelectizeInput(session, "f_program", selected = character(0))
  updateSelectizeInput(session, "f_tag", selected = "")
  updateCheckboxInput(session, "f_incomplete", value = FALSE)
  updateCheckboxInput(session, "f_attention", value = FALSE)
}
observeEvent(input$f_reset, reset_filters())

observe({
  updateSelectizeInput(session, "f_tag", choices = c("Any tag" = "", tag_choices(state()$events)),
                       selected = isolate(input$f_tag))
})

summ_filtered <- reactive({
  s <- summ()
  if (!nrow(s)) return(s)
  keep <- rep(TRUE, nrow(s))
  yr <- if (isTRUE(input$f_curyear)) c(year_now, year_now) else input$f_year
  if (length(yr) == 2) keep <- keep & (is.na(s$year) | (s$year >= yr[1] & s$year <= yr[2]))
  if (length(input$f_program)) keep <- keep & s$program %in% input$f_program
  if (isTRUE(input$f_incomplete)) keep <- keep & !s$complete
  if (isTRUE(input$f_attention)) keep <- keep & s$needs_attention
  if (nzchar(or_default(input$f_tag, ""))) {
    keep <- keep & vapply(s$tags, function(t) input$f_tag %in% split_list(t), logical(1))
  }
  q <- trimws(or_default(input$f_search, ""))
  if (nzchar(q)) {
    for (w in strsplit(tolower(q), "\\s+")[[1]]) keep <- keep & grepl(w, s$search_text, fixed = TRUE)
  }
  s[keep, , drop = FALSE]
})

output$summary_line <- renderUI({
  s <- summ_filtered()
  div(class = "summary-line",
      sprintf("%d missions \u00b7 %d incomplete \u00b7 %d need attention",
              nrow(s), sum(!s$complete), sum(s$needs_attention)))
})

summary_display <- reactive({
  s <- summ_filtered()
  meta <- vapply(seq_len(nrow(s)), function(i) {
    x <- c(s$program[i], if (is.na(s$year[i])) "" else as.character(s$year[i]), s$descriptor[i])
    paste(x[nzchar(x)], collapse = " \u00b7 ")
  }, character(1))
  data.frame(
    key = s$mission,
    Mission = p0('<span class="chev"></span><b>', html_escape(s$mission), '</b><div class="sub">',
                 html_escape(meta), "</div>"),
    QC = s$qc_html, Submission = s$sub_html, `Issue tags` = s$tags_html, Notes = s$note_html,
    check.names = FALSE, stringsAsFactors = FALSE
  )
})

output$summary <- renderDT({
  datatable(
    isolate(summary_display()), escape = FALSE, rownames = FALSE, selection = "none",
    class = "compact hover", callback = dt_callback,
    options = list(
      pageLength = 50, lengthMenu = c(25, 50, 100, 500), dom = "tlip", ordering = FALSE,
      autoWidth = FALSE,
      columnDefs = list(list(visible = FALSE, targets = 0),
                        list(width = "20%", targets = 1), list(width = "29%", targets = 2),
                        list(width = "22%", targets = 3), list(width = "13%", targets = 4),
                        list(width = "16%", targets = 5)),
      language = list(emptyTable = "No missions match. Try 'Reset filters', or add one on the 'Add mission' tab.")
    )
  )
})
summary_proxy <- dataTableProxy("summary")
first_display <- TRUE
observe({
  d <- summary_display()
  if (first_display) { first_display <<- FALSE; return() }
  replaceData(summary_proxy, d, resetPaging = FALSE, rownames = FALSE)
})

# -- Detail panel (child row) --
detail_html <- function(m, s) {
  sub <- subset_state(s, m)
  if (!nrow(sub$missions)) return('<div class="sub">This mission is no longer in the tracker.</div>')
  st_m <- status_table(sub, CONFIG)
  g_m <- grid_table(sub, CONFIG, st_m)
  n_ev <- sum(sub$events$mission == m)
  btn <- function(act, label, cls = "btn-outline-primary") {
    sprintf('<button type="button" class="btn btn-sm %s dm-act" data-act="%s" data-m="%s">%s</button>',
            cls, act, html_escape(m), label)
  }
  paste0(
    mission_steps_html(m, st_m, sub$datasets, g_m, CONFIG, interactive = TRUE),
    '<div class="sub">Click a status to advance it. Issue, Reload required and N/A are set in Edit.</div>',
    "<h6>Latest activity</h6>", timeline_html(m, sub$events, sub$datasets, CONFIG, n = 5),
    if (n_ev > 5) sprintf('<a href="#" class="dm-act" data-act="history" data-m="%s">Show full history (%d entries)</a><br>',
                          html_escape(m), n_ev) else "",
    btn("edit", "Edit / add note&hellip;", "btn-primary"), btn("biochem", "Check BioChem"),
    btn("history", "History")
  )
}
push_detail <- function(m, s = state()) {
  html <- tryCatch(detail_html(m, s), error = function(e) {
    sprintf('<div class="warn-box">Could not show this mission: %s</div>', html_escape(conditionMessage(e)))
  })
  session$sendCustomMessage("dm_detail", list(store = "dm", key = m, html = html))
}

observeEvent(input$expand, push_detail(input$expand$key))

# Keep open details current when the data changes (others' saves, our saves).
observeEvent(state(), {
  for (m in unlist(isolate(input$open_missions))) push_detail(m, state())
}, ignoreInit = TRUE)

# -- Click-to-cycle --
last_click <- reactiveVal(NULL)

# Event rows of a mission or of an AZMP Reporting year.
events_for <- function(s, m) if (is_reporting_key(m)) s$report_events else s$events

# Fresh status of one cell (from the logs on disk, not from what the browser shows).
fresh_cell <- function(m, d, b, s_id) {
  s <- read_all_logs(ROOT)
  if (is_reporting_key(m)) {
    year <- sub(REPORT_PREFIX, "", m, fixed = TRUE)
    rs <- reporting_status(s$report_events, REP_CFG, year)
    row <- rs[rs$product == d & rs$step_id == s_id, , drop = FALSE]
    row$kind <- rep("qc", nrow(row))
    return(list(state = s, row = row))
  }
  sub <- subset_state(s, m)
  stm <- status_table(sub, CONFIG)
  row <- stm[stm$dataset == d & stm$batch == b & stm$step_id == s_id, , drop = FALSE]
  list(state = s, row = row)
}
# Dataset-level tags as they are now (carried onto a status row).
current_dataset_tags <- function(s, m, d) {
  lay <- tag_layers(events_for(s, m), m, d)
  join_list(setdiff(lay$dataset[[1]], lay$mission[[1]]))
}

write_cell <- function(m, d, b, s_id, status, note, s) {
  append_event(ROOT, USER, m, d, b, s_id, status, note = note,
               tags = current_dataset_tags(s, m, d))
}

# Refresh whichever detail view shows this mission / report year.
push_any <- function(m, d = "", s = state()) {
  if (is_reporting_key(m)) reporting_hooks$push_detail(d, s) else push_detail(m, s)
}

observeEvent(input$cycle, {
  a <- input$cycle
  m <- a$m; d <- a$d; b <- or_default(a$b, ""); s_id <- a$s
  f <- tryCatch(fresh_cell(m, d, b, s_id), error = function(e) NULL)
  if (is.null(f) || nrow(f$row) != 1) {
    warn("That step could not be found any more. The view has been refreshed.")
    push_any(m, d)
    return()
  }
  r <- f$row
  nxt <- next_status(r$kind, r$status)
  if (is.na(nxt)) {
    msg <- if (r$status == "N/A") sprintf("%s %s is N/A. Use 'Edit / add note' to change it.", d, r$step_label)
           else sprintf("%s %s is already complete (%s). Use 'Edit / add note' to reopen it.",
                        d, r$step_label, status_label(r$status, s_id))
    showNotification(msg, type = "warning")
    push_any(m, d, f$state)
    return()
  }
  ok <- save_and_confirm(function() write_cell(m, d, b, s_id, nxt, "", f$state), NULL)
  if (!ok) { push_any(m, d); return() }
  last_click(list(m = m, d = d, b = b, s = s_id, prev = r$status, new = nxt, label = r$step_label))
  # (undo checks that this click is still the latest change before reverting it)
  push_any(m, d, read_all_logs(ROOT))
  where <- paste0(d, if (nzchar(b)) paste0(" ", b) else "")
  if (is_reporting_key(m)) m <- paste("AZMP Reporting", sub(REPORT_PREFIX, "", m, fixed = TRUE))
  showNotification(
    HTML(sprintf('%s &middot; %s %s &rarr; %s &middot; <a href="#" onclick="Shiny.setInputValue(\'undo\', Math.random(), {priority: \'event\'}); return false;">Undo</a>',
                 html_escape(m), html_escape(where), html_escape(r$step_label),
                 html_escape(status_label(nxt, s_id)))),
    id = "dm_cycle", duration = 8, type = "message")
})

observeEvent(input$undo, {
  lc <- last_click()
  if (is.null(lc)) return(warn("Nothing to undo."))
  last_click(NULL)
  # Only undo if nobody has changed the step since this click.
  f <- tryCatch(fresh_cell(lc$m, lc$d, lc$b, lc$s), error = function(e) NULL)
  if (is.null(f) || nrow(f$row) != 1) return(warn("That step could not be found any more; not undone."))
  if (f$row$status != lc$new || f$row$user != USER) {
    removeNotification("dm_cycle")
    return(warn(sprintf("%s was changed since by %s (now '%s'); not undone.", lc$label,
                        or_default(f$row$user, "someone"), status_label(f$row$status, lc$s))))
  }
  s <- f$state
  ok <- save_and_confirm(function() write_cell(lc$m, lc$d, lc$b, lc$s, lc$prev, "", s),
                         sprintf("Undone: %s %s is back to '%s'.", lc$d, lc$label,
                                 status_label(lc$prev, lc$s)))
  if (ok) {
    removeNotification("dm_cycle")
    push_any(lc$m, lc$d, read_all_logs(ROOT))
  }
})

# -- Detail buttons: edit modal, history, BioChem --
cur_mission <- reactiveVal("")
bc_last <- reactiveVal(NULL)

observeEvent(input$act, {
  a <- input$act
  m <- a$m
  if (is_reporting_key(m)) return(reporting_hooks$act(a))
  if (identical(a$act, "edit")) open_edit(m)
  else if (identical(a$act, "history")) {
    s <- state()
    showModal(modalDialog(
      title = paste("History of", m), size = "xl", easyClose = TRUE, footer = modalButton("Close"),
      div(style = "max-height:70vh;overflow-y:auto;",
          HTML(timeline_html(m, s$events, s$datasets, CONFIG)))
    ))
  } else if (identical(a$act, "biochem")) run_biochem(m)
})
