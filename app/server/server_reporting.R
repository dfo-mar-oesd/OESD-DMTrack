# server/server_reporting.R -- AZMP Reporting tab (SPEC_v3)
#
# Evaluated inside server(). Products x report years; same event logs
# (mission = AZMP-REPORT-<year>) and same cycle/expand/undo as the Summary.

# ======================= AZMP Reporting =======================
# Products x report years (SPEC_v3). Same event logs (mission =
# AZMP-REPORT-<year>), same click-to-cycle / expand-in-place / undo.

if (!is.null(REP_CFG)) {
  rep_events <- reactive(state()$report_events)
  rep_years <- reactive(reporting_years(rep_events()))
  last_years <- NULL
  observe({
    y <- as.character(rep_years())
    if (identical(y, last_years)) return()
    last_years <<- y
    cur <- isolate(input$r_year)
    updateRadioButtons(session, "r_year", choices = y, inline = TRUE,
                       selected = if (isTRUE(cur %in% y)) cur else max(y))
  })
  r_year <- reactive(as.integer(or_default(input$r_year, max(rep_years()))))
  r_key <- reactive(reporting_key(r_year()))

  rsum <- reactive({
    x <- reporting_summary(rep_events(), REP_CFG, r_year())
    others <- setdiff(rep_years(), r_year())
    x$hint <- ""
    for (y in others) {
      o <- reporting_summary(rep_events(), REP_CFG, y)
      h <- ifelse(o$pushed_done[match(x$product, o$product)], paste0(y, ": pushed \u2713"), paste0(y, ": not pushed"))
      x$hint <- ifelse(nzchar(x$hint), paste(x$hint, h, sep = " \u00b7 "), h)
    }
    x
  })
  rsum_filtered <- reactive({
    x <- rsum()
    if (isTRUE(input$r_notpushed)) x <- x[!x$pushed_done, , drop = FALSE]
    if (isTRUE(input$r_incomplete)) x <- x[!x$complete, , drop = FALSE]
    x
  })

  output$r_summary_line <- renderUI({
    x <- rsum()
    div(class = "summary-line", sprintf(
      "%d products \u00b7 %d run \u00b7 %d plots checked \u00b7 %d pushed to azmpdata",
      nrow(x), sum(x$n_scripts > 0 & x$k_done == x$n_scripts), sum(x$plots %in% COMPLETE_STATUSES),
      sum(x$pushed_done)))
  })

  r_display <- reactive({
    x <- rsum_filtered()
    key <- r_key()
    ms <- reporting_status(rep_events(), REP_CFG, r_year())
    ms <- ms[ms$kind == "milestone", , drop = FALSE]
    mchip <- function(p, sid) {
      r <- ms[ms$product == p & ms$step_id == sid, , drop = FALSE]
      if (!nrow(r)) return("")
      reporting_chip(key, p, sid, r$status, r$ts, r$user)
    }
    note <- ifelse(nchar(x$last_note) > 80, p0(substr(x$last_note, 1, 77), "..."), x$last_note)
    data.frame(
      key = x$product,
      Product = p0('<span class="chev"></span><b>', html_escape(x$product_label), '</b> <span class="sub">',
                   html_escape(x$product), '</span><div class="yearhint">', html_escape(x$hint), "</div>"),
      Scripts = vapply(seq_len(nrow(x)), function(i) scripts_progress_html(x$k_done[i], x$n_scripts[i],
                                                                         x$scripts_category[i]), character(1)),
      `Plots checked` = vapply(x$product, mchip, character(1), sid = "plots_checked", USE.NAMES = FALSE),
      `Pushed to azmpdata` = vapply(x$product, mchip, character(1), sid = "pushed_azmpdata", USE.NAMES = FALSE),
      `Issue tags` = tag_pills_html_v(x$tags),
      `Latest note` = ifelse(nzchar(x$last_note),
                             p0('<span title="', html_escape(x$last_note), '">', html_escape(note),
                                '</span> <span class="sub">', substr(format_ts(x$last_note_ts), 1, 10), "</span>"), ""),
      check.names = FALSE, stringsAsFactors = FALSE
    )
  })

  output$rtable <- renderDT({
    datatable(
      isolate(r_display()), escape = FALSE, rownames = FALSE, selection = "none",
      class = "compact hover", callback = rp_callback,
      options = list(
        pageLength = 50, dom = "t", ordering = FALSE, autoWidth = FALSE,
        columnDefs = list(list(visible = FALSE, targets = 0),
                          list(width = "24%", targets = 1), list(width = "16%", targets = 2),
                          list(width = "13%", targets = 3), list(width = "13%", targets = 4),
                          list(width = "14%", targets = 5), list(width = "20%", targets = 6)),
        language = list(emptyTable = "No products match the filters.")
      )
    )
  })
  outputOptions(output, "rtable", suspendWhenHidden = FALSE)
  rtable_proxy <- dataTableProxy("rtable")
  r_first <- TRUE
  observe({
    d <- r_display()
    if (r_first) { r_first <<- FALSE; return() }
    replaceData(rtable_proxy, d, resetPaging = FALSE, rownames = FALSE)
  })

  push_rdetail <- function(product, s = state(), year = isolate(r_year())) {
    key <- reporting_key(year)
    html <- tryCatch({
      btn <- function(act, label, cls = "btn-outline-primary") {
        sprintf('<button type="button" class="btn btn-sm %s dm-act" data-act="%s" data-m="%s" data-d="%s">%s</button>',
                cls, act, html_escape(key), html_escape(product), label)
      }
      ev <- s$report_events
      ev_p <- ev[ev$mission == key & ev$dataset %in% c(product, ""), , drop = FALSE]
      paste0(reporting_detail_html(ev, REP_CFG, year, product),
             '<div class="sub">Click a script or milestone to advance it. Issue and N/A are set in Edit.</div>',
             "<h6>Latest activity</h6>",
             timeline_html(key, ev_p, empty_df(LOG_COLUMNS$datasets), CONFIG, n = 5),
             btn("rall", "Mark all scripts done&hellip;"), btn("redit", "Edit / add note&hellip;", "btn-primary"),
             btn("rhistory", "History"))
    }, error = function(e) sprintf('<div class="warn-box">%s</div>', html_escape(conditionMessage(e))))
    session$sendCustomMessage("dm_detail", list(store = "rp", key = product, html = html))
  }

  observeEvent(input$r_expand, push_rdetail(input$r_expand$key))
  observeEvent(list(state(), input$r_year), {
    for (p in unlist(isolate(input$open_products))) push_rdetail(p, state())
  }, ignoreInit = TRUE)

  # -- Buttons in the product detail --
  r_pending <- reactiveVal(NULL)
  r_snapshot <- reactiveVal(character(0))

  reporting_act <- function(a) {
    key <- a$m; product <- a$d
    year <- as.integer(sub(REPORT_PREFIX, "", key, fixed = TRUE))
    r_pending(list(key = key, product = product, year = year))
    label <- REP_CFG$product_label[match(product, REP_CFG$product)]
    if (identical(a$act, "rall")) {
      rs <- reporting_status(state()$report_events, REP_CFG, year)
      n <- sum(rs$product == product & rs$kind == "script" & !rs$run_once & !(rs$status %in% COMPLETE_STATUSES))
      showModal(modalDialog(
        title = paste("Mark all scripts done:", label, year), easyClose = TRUE,
        p(sprintf("This marks %d script(s) of %s (%d) as Done. Run-once scripts and milestones are not changed.",
                  n, label, year)),
        footer = tagList(modalButton("Cancel"), actionButton("r_all_go", "Mark done", class = "btn-primary"))
      ))
    } else if (identical(a$act, "redit")) {
      s <- state()
      steps <- REP_CFG[REP_CFG$product == product, , drop = FALSE]
      rs <- reporting_status(s$report_events, REP_CFG, year)
      rs <- rs[rs$product == product, , drop = FALSE]
      lay <- tag_layers(s$report_events, key, product)
      tg <- unique(c(lay$dataset[[1]], lay$mission[[1]]))
      r_snapshot(tg)
      showModal(modalDialog(
        title = paste("Edit", label, year), size = "l", easyClose = TRUE, footer = modalButton("Close"),
        selectInput("r_step", "Step", choices = c("(note only)" = "note", setNames(steps$step_id, steps$step_label)),
                    selected = "note"),
        selectInput("r_status", "New status", choices = QC_STATUSES),
        textAreaInput("r_note", "Note", rows = 3, width = "100%"),
        selectizeInput("r_tags", "Issue tags (remove a tag when it's resolved)", choices = sort(unique(c(ISSUE_TAGS, tg))),
                       selected = tg, multiple = TRUE, width = "100%",
                       options = list(create = TRUE, placeholder = "No issues")),
        actionButton("r_save", "Save", class = "btn-primary")
      ))
    } else if (identical(a$act, "rhistory")) {
      s <- state()
      ev <- s$report_events
      ev <- ev[ev$mission == key & ev$dataset %in% c(product, ""), , drop = FALSE]
      showModal(modalDialog(
        title = paste("History of", label, year), size = "xl", easyClose = TRUE, footer = modalButton("Close"),
        div(style = "max-height:70vh;overflow-y:auto;",
            HTML(timeline_html(key, ev, empty_df(LOG_COLUMNS$datasets), CONFIG)))
      ))
    }
  }

  observeEvent(input$r_step, {
    pd <- r_pending()
    if (is.null(pd) || identical(input$r_step, "note")) return()
    rs <- reporting_status(state()$report_events, REP_CFG, pd$year)
    cur <- rs$status[rs$product == pd$product & rs$step_id == input$r_step]
    updateSelectInput(session, "r_status", selected = or_default(cur, "Not started"))
  })

  observeEvent(input$r_all_go, {
    pd <- r_pending(); removeModal()
    if (is.null(pd)) return()
    s <- read_all_logs(ROOT)
    rs <- reporting_status(s$report_events, REP_CFG, pd$year)
    todo <- rs[rs$product == pd$product & rs$kind == "script" & !rs$run_once &
                 !(rs$status %in% COMPLETE_STATUSES), , drop = FALSE]
    if (!nrow(todo)) return(showNotification("All scripts are already done.", type = "message"))
    ok <- save_and_confirm(function() {
      append_event(ROOT, USER, pd$key, pd$product, "", todo$step_id, "Done",
                   tags = current_dataset_tags(s, pd$key, pd$product))
    }, sprintf("Marked %d script(s) done.", nrow(todo)))
    if (ok) push_rdetail(pd$product, read_all_logs(ROOT), pd$year)
  })

  observeEvent(input$r_save, {
    pd <- r_pending()
    if (is.null(pd)) return()
    step <- or_default(input$r_step, "note")
    note <- trimws(or_default(input$r_note, ""))
    if (step == "note" && !nzchar(note) && setequal(input$r_tags, r_snapshot())) {
      return(warn("Choose a step and status, or write a note."))
    }
    status <- if (step == "note") "" else or_default(input$r_status, "")
    if (step != "note" && !(status %in% QC_STATUSES)) return(warn("Please choose a status."))
    ok <- save_and_confirm(function() {
      plan <- plan_tag_edit(pd$key, pd$product, r_snapshot(), input$r_tags)
      append_event(ROOT, USER, pd$key, pd$product, "", step, status,
                   note = if (step == "note" && !nzchar(note)) "Issue tags updated" else note,
                   tags = plan$dataset_tags)
      mission_tag_row(pd$key, plan)
    }, "Saved.")
    if (ok) {
      updateTextAreaInput(session, "r_note", value = "")
      r_snapshot(split_list(join_list(input$r_tags)))
      push_rdetail(pd$product, read_all_logs(ROOT), pd$year)
    }
  })

  # -- Add report year --
  observeEvent(input$r_add_year, {
    showModal(modalDialog(
      title = "Add report year", easyClose = TRUE,
      numericInput("r_new_year", "Report year", value = max(rep_years()) + 1, min = 2000, max = 2100),
      footer = tagList(modalButton("Cancel"), actionButton("r_add_go", "Add", class = "btn-primary"))
    ))
  })
  observeEvent(input$r_add_go, {
    y <- suppressWarnings(as.integer(input$r_new_year))
    if (is.na(y)) return(warn("Please enter a year."))
    if (y %in% rep_years() && any(rep_events()$mission == reporting_key(y))) {
      removeModal()
      updateRadioButtons(session, "r_year", selected = as.character(y))
      return(warn(sprintf("Report year %d already exists.", y)))
    }
    removeModal()
    ok <- save_and_confirm(function() {
      append_event(ROOT, USER, reporting_key(y), "", "", "note", "", note = "Report year created")
    }, sprintf("Report year %d added.", y))
    if (ok) {
      y_all <- as.character(reporting_years(read_all_logs(ROOT)$report_events))
      last_years <<- y_all
      updateRadioButtons(session, "r_year", choices = y_all, selected = as.character(y), inline = TRUE)
    }
  })

  # Make the reporting detail and buttons reachable from the shared handlers.
  reporting_hooks$push_detail <- push_rdetail
  reporting_hooks$act <- reporting_act
}
