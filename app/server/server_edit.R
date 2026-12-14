# server/server_edit.R -- the mission Edit modal and its forms
#
# Evaluated inside server(). The modal is built with initial values in
# open_edit(); observers below react to changes in its inputs.

# ======================= Edit modal =======================

m_row <- reactive({
  ms <- state()$missions
  ms[ms$mission == cur_mission(), , drop = FALSE]
})
m_ds <- reactive({
  ds <- state()$datasets
  ds <- ds[ds$mission == cur_mission(), , drop = FALSE]
  ds[order(dataset_type(ds$dataset) != "CTD", ds$dataset), , drop = FALSE]
})
m_st <- reactive({ s <- st(); s[s$mission == cur_mission(), , drop = FALSE] })
m_grid <- reactive({ g <- grid(); g[g$mission == cur_mission(), , drop = FALSE] })

tag_snapshot <- reactiveValues(u = character(0), n = character(0))
e_snapshot <- reactiveVal(NULL)

open_edit <- function(m) {
  s <- state()
  d <- derive_tables(s, CONFIG, last_derived)
  mrow <- s$missions[s$missions$mission == m, , drop = FALSE]
  if (!nrow(mrow)) return(warn("This mission is no longer in the tracker."))
  cur_mission(m)
  ds <- s$datasets[s$datasets$mission == m, , drop = FALSE]
  ds <- ds[order(dataset_type(ds$dataset) != "CTD", ds$dataset), , drop = FALSE]
  dsn <- ds$dataset
  g <- d$grid[d$grid$mission == m, , drop = FALSE]
  d1 <- or_default(dsn[1], "")
  steps1 <- steps_for(mrow, d1, dsn)
  step1 <- or_default(g$current_step_id[g$dataset == d1], or_default(steps1$step_id[1], ""))
  tags1 <- split_list(g$tags[g$dataset == d1])
  m_tags <- tag_layers(s$events, m, "")$mission[[1]]
  tchoices <- tag_choices(s$events)
  # Seed the form-state memory so the first input values don't reset anything.
  for (k in ls(last_key)) rm(list = k, envir = last_key)
  last_key[["u_tags"]] <- paste(c(m, d1), collapse = KEY_SEP)
  last_key[["n_tags"]] <- paste(c(m, ""), collapse = KEY_SEP)
  last_key[["e_form"]] <- m
  tag_snapshot$u <- tags1
  tag_snapshot$n <- m_tags
  e_snapshot(mrow)

  showModal(modalDialog(
    title = paste("Edit", m), size = "l", easyClose = TRUE, footer = modalButton("Close"),
    navset_tab(
      id = "m_forms",
      nav_panel(
        "Update step",
        helpText("Use this for Issue, Reload required and N/A (other changes: click the status chip),",
                 "or to save a status together with a note and tags."),
        selectInput("u_dataset", "Dataset", choices = dsn, selected = d1),
        selectInput("u_step", "Step", choices = setNames(steps1$step_id, steps1$step_label),
                    selected = step1),
        uiOutput("u_batch_ui"),
        uiOutput("u_current"),
        selectInput("u_status", "New status", choices = NULL),
        textAreaInput("u_note", "Note (optional)", rows = 2, width = "100%"),
        selectizeInput("u_tags", "Issue tags (remove a tag when it's resolved)", choices = tchoices,
                       selected = tags1, multiple = TRUE, width = "100%",
                       options = list(create = TRUE, placeholder = "No issues")),
        actionButton("u_save", "Save update", class = "btn-primary")
      ),
      nav_panel(
        "Bulk update",
        helpText("Set one status on several datasets/steps at once, e.g. CTD + Bottle DM QC = Done."),
        checkboxGroupInput("b_datasets", "Datasets", choices = dsn, selected = dsn, inline = TRUE),
        checkboxGroupInput("b_steps", "Steps", choices = NULL, inline = TRUE),
        uiOutput("b_batch_ui"),
        selectInput("b_status", "New status", choices = NULL),
        textAreaInput("b_note", "Note (optional)", rows = 2, width = "100%"),
        selectizeInput("b_tags", "Add issue tags (optional)", choices = tchoices, multiple = TRUE,
                       width = "100%", options = list(create = TRUE, placeholder = "Keep current tags")),
        uiOutput("b_preview"),
        actionButton("b_save", "Apply bulk update", class = "btn-primary")
      ),
      nav_panel(
        "Add note",
        selectInput("n_dataset", "About", choices = c("Whole mission" = "", dsn), selected = ""),
        textAreaInput("n_note", "Note", rows = 4, width = "100%"),
        selectizeInput("n_tags", "Issue tags", choices = tchoices, selected = m_tags, multiple = TRUE,
                       width = "100%", options = list(create = TRUE, placeholder = "No issues")),
        uiOutput("n_help"),
        actionButton("n_save", "Save note", class = "btn-primary")
      ),
      nav_panel(
        "Datasets & batches",
        selectInput("d_dataset", "Dataset", choices = c(dsn, "Add a new dataset..." = "__new__"),
                    selected = or_default(dsn[1], "__new__")),
        conditionalPanel(
          "input.d_dataset == '__new__'",
          textInput("d_new_name", "New dataset name", placeholder = "e.g. Bottle - nutrients"),
          helpText("Names starting with 'CTD' are CTD datasets; anything else is a bottle dataset.")
        ),
        textInput("d_batches", "Batches (separate with ;)", width = "100%",
                  value = gsub(";", "; ", or_default(ds$batches[1], "")),
                  placeholder = "e.g. Jan-Apr;May-Aug;Sep-Dec"),
        helpText("Leave empty if the dataset isn't split into batches. Status recorded before",
                 "batches were defined still counts for every batch until a batch gets its own update."),
        conditionalPanel(
          "input.d_dataset != '__new__'",
          checkboxInput("d_remove", "Remove this dataset from the tracker (e.g. no CTD on this trip; history is kept)", FALSE)
        ),
        actionButton("d_save", "Save dataset", class = "btn-primary")
      ),
      nav_panel(
        "Mission details",
        textInput("e_descriptor", "Descriptor", value = mrow$descriptor),
        numericInput("e_year", "Year", value = mrow$year, min = 1950, max = 2100),
        selectInput("e_program", "Program", choices = CONFIG$programs$program, selected = mrow$program),
        selectizeInput("e_season", "Season (optional)",
                       choices = unique(c("", "spring", "summer", "fall", "winter", mrow$season)),
                       selected = mrow$season, options = list(create = TRUE)),
        checkboxInput("e_carb", "Has carbonate data", mrow$has_carbonate),
        uiOutput("e_warning"),
        checkboxInput("e_hide", "Hide this mission (soft delete; history is kept)", FALSE),
        actionButton("e_save", "Save mission details", class = "btn-primary")
      ),
      nav_panel(
        "Clear issue tags",
        helpText("Removes all issue tags. 'Whole mission' clears the whole-mission tags and every",
                 "dataset's tags; one dataset clears that dataset's own tags. History is kept."),
        selectInput("c_dataset", "Clear tags on", choices = c("Whole mission" = "", dsn), selected = ""),
        textAreaInput("c_note", "Note (optional)", rows = 2, width = "100%",
                      placeholder = "e.g. resolved after reload"),
        checkboxInput("c_confirm", "Yes, clear the issue tags", FALSE),
        actionButton("c_save", "Clear tags", class = "btn-danger")
      )
    )
  ))
}

# ---- Update step ----
u_steps <- reactive(steps_for(m_row(), input$u_dataset, m_ds()$dataset))

observeEvent(input$u_dataset, {
  d <- or_default(input$u_dataset, "")
  if (!key_changed("u_tags", c(cur_mission(), d))) return()
  steps <- u_steps()
  g <- m_grid()
  sel <- or_default(g$current_step_id[g$dataset == d], or_default(steps$step_id[1], character(0)))
  updateSelectInput(session, "u_step", choices = setNames(steps$step_id, steps$step_label), selected = sel)
  cur <- split_list(g$tags[g$dataset == d])
  tag_snapshot$u <- cur
  updateSelectizeInput(session, "u_tags", selected = cur)
})

u_step_row <- reactive({
  s <- u_steps()
  s[s$step_id == or_default(input$u_step, ""), , drop = FALSE]
})
u_batches <- reactive({
  ds <- m_ds()
  split_list(ds$batches[ds$dataset == or_default(input$u_dataset, "")])
})
u_has_batch <- reactive(nrow(u_step_row()) == 1 && u_step_row()$scope == "batch" && length(u_batches()) > 0)

output$u_batch_ui <- renderUI({
  if (!u_has_batch()) return(NULL)
  b <- u_batches()
  s <- isolate(m_st())
  open <- s$batch[s$dataset == input$u_dataset & s$step_id == input$u_step &
                    !(s$status %in% COMPLETE_STATUSES)]
  cur <- isolate(input$u_batch)
  sel <- if (isTRUE(cur %in% c(b, "__all__"))) cur else or_default(open[1], b[1])
  selectInput("u_batch", "Batch", choices = c(b, "All batches" = "__all__"), selected = sel)
})

u_target_batches <- reactive({
  if (!u_has_batch()) return("")
  b <- or_default(input$u_batch, "")
  if (b == "__all__") u_batches() else if (b %in% u_batches()) b else character(0)
})

output$u_current <- renderUI({
  s <- m_st()
  tb <- u_target_batches()
  hit <- s[s$dataset == or_default(input$u_dataset, "") & s$step_id == or_default(input$u_step, "") &
             s$batch %in% tb, , drop = FALSE]
  if (!nrow(hit)) return(NULL)
  items <- lapply(seq_len(nrow(hit)), function(i) {
    who <- if (nzchar(hit$ts[i])) paste0(" (", hit$user[i], ", ", format_ts(hit$ts[i]), ")") else ""
    div(if (nzchar(hit$batch[i])) paste0(hit$batch[i], ": "),
        HTML(chip(status_label(hit$status[i], hit$step_id[i]), status_category(hit$status[i]))),
        span(class = "sub", who))
  })
  div(style = "margin-bottom:10px;", tags$label("Current status"), items)
})

observe({
  r <- u_step_row()
  if (nrow(r) != 1) return()
  s <- m_st()
  tb <- u_target_batches()
  cur_status <- s$status[s$dataset == input$u_dataset & s$step_id == r$step_id & s$batch %in% tb]
  key <- c(cur_mission(), input$u_dataset, r$step_id, tb)
  sel <- isolate(input$u_status)
  if (key_changed("u_status", key) || !isTRUE(sel %in% status_choices(r$kind))) sel <- cur_status[1]
  if (is.na(or_default(sel, NA))) sel <- "Not started"
  updateSelectInput(session, "u_status", choices = status_choices(r$kind, r$step_id), selected = sel)
})

# Rows needed to apply a tag edit on one dataset: the dataset-level tags to
# write, plus (if the user removed a whole-mission tag) a whole-mission note
# row that drops it. Reads the logs fresh.
plan_tag_edit <- function(mission, dataset, snapshot, selected) {
  s <- read_all_logs(ROOT)
  lay <- tag_layers(events_for(s, mission), mission, dataset)
  m_now <- lay$mission[[1]]; d_now <- lay$dataset[[1]]
  removed <- setdiff(snapshot, selected)
  new_d <- setdiff(merge_tags(d_now, snapshot, selected), m_now)
  drop_m <- intersect(removed, m_now)
  list(dataset_tags = join_list(new_d),
       mission_tags = if (length(drop_m)) join_list(setdiff(m_now, drop_m)) else NULL,
       dropped_mission = drop_m)
}
mission_tag_row <- function(mission, plan) {
  if (is.null(plan$mission_tags)) return(invisible())
  append_event(ROOT, USER, mission, "", "", "note", "",
               note = paste("Removed mission-wide issue tag(s):", paste(plan$dropped_mission, collapse = ", ")),
               tags = plan$mission_tags)
}
after_modal_save <- function(m) {
  last_key[["u_tags"]] <- NULL; last_key[["n_tags"]] <- NULL
  push_detail(m, read_all_logs(ROOT))
}

observeEvent(input$u_save, {
  m <- m_row(); r <- u_step_row(); tb <- u_target_batches()
  if (!nrow(m)) return(warn("Please open a mission first."))
  if (nrow(r) != 1) return(warn("Please choose a dataset and a step."))
  if (!length(tb)) return(warn("Please choose a batch."))
  status <- or_default(input$u_status, "")
  if (!(status %in% status_choices(r$kind))) return(warn("Please choose a status."))
  ok <- save_and_confirm(function() {
    plan <- plan_tag_edit(m$mission, input$u_dataset, tag_snapshot$u, input$u_tags)
    append_event(ROOT, USER, m$mission, input$u_dataset, tb, r$step_id, status,
                 note = trimws(or_default(input$u_note, "")), tags = plan$dataset_tags)
    mission_tag_row(m$mission, plan)
  }, sprintf("Saved: %s %s - %s is now '%s'%s.", m$mission, input$u_dataset, r$step_label,
             status_label(status, r$step_id),
             if (length(tb) > 1 || nzchar(tb[1])) paste0(" (", paste(tb, collapse = ", "), ")") else ""))
  if (ok) {
    updateTextAreaInput(session, "u_note", value = "")
    after_modal_save(m$mission)
    last_key[["u_tags"]] <- paste(c(m$mission, input$u_dataset), collapse = KEY_SEP)
    tag_snapshot$u <- split_list(join_list(input$u_tags))
  }
})

# ---- Bulk update ----
b_union_steps <- reactive({
  m <- m_row()
  parts <- lapply(input$b_datasets, function(d) steps_for(m, d, m_ds()$dataset))
  s <- do.call(rbind, c(list(CONFIG$routing[0, , drop = FALSE]), parts))
  s <- s[order(s$order), , drop = FALSE]
  s[!duplicated(s$step_id), , drop = FALSE]
})

observe({
  s <- b_union_steps()
  labs <- step_columns(CONFIG$routing)[s$step_id]
  updateCheckboxGroupInput(session, "b_steps", choices = setNames(s$step_id, labs),
                           selected = intersect(isolate(input$b_steps), s$step_id), inline = TRUE)
})

observe({
  s <- b_union_steps()
  kinds <- unique(s$kind[s$step_id %in% input$b_steps])
  v <- if (length(kinds) == 1 && kinds == "qc") QC_STATUSES
       else if (length(kinds) == 1 && kinds == "submission") SUBMISSION_STATUSES
       else ALL_STATUSES
  labs <- ifelse(v == "Submitted" & "biochem" %in% input$b_steps, "Submitted (Sent to Patrick)", v)
  cur <- isolate(input$b_status)
  updateSelectInput(session, "b_status", choices = setNames(v, labs),
                    selected = if (isTRUE(cur %in% v)) cur else v[1])
})

b_all_batches <- reactive({
  ds <- m_ds()
  unique(unlist(lapply(ds$batches[ds$dataset %in% input$b_datasets], split_list)))
})

output$b_batch_ui <- renderUI({
  b <- b_all_batches()
  if (!length(b)) return(NULL)
  cur <- isolate(input$b_batch)
  selectInput("b_batch", "Batch (for batch-tracked steps)", choices = c("All batches" = "__all__", b),
              selected = if (isTRUE(cur %in% c("__all__", b))) cur else "__all__")
})

b_plan <- reactive({
  m <- m_row(); ds <- m_ds()
  rows <- list(); skipped <- character(0)
  status <- or_default(input$b_status, "")
  for (d in input$b_datasets) {
    req_s <- steps_for(m, d, ds$dataset)
    batches <- split_list(ds$batches[ds$dataset == d])
    for (sid in input$b_steps) {
      r <- req_s[req_s$step_id == sid, , drop = FALSE]
      lab <- step_columns(CONFIG$routing)[[sid]]
      if (!nrow(r)) { skipped <- c(skipped, sprintf("%s: %s is not required", d, lab)); next }
      if (!(status %in% status_choices(r$kind))) {
        skipped <- c(skipped, sprintf("%s: '%s' is not a valid status for %s", d, status, lab)); next
      }
      b <- ""
      if (r$scope == "batch" && length(batches)) {
        want <- or_default(input$b_batch, "__all__")
        if (want == "__all__") b <- batches
        else if (want %in% batches) b <- want
        else { skipped <- c(skipped, sprintf("%s has no batch '%s'", d, want)); next }
      }
      rows[[length(rows) + 1]] <- data.frame(dataset = d, batch = b, step_id = sid,
                                             stringsAsFactors = FALSE)
    }
  }
  list(rows = do.call(rbind, c(list(data.frame(dataset = character(0), batch = character(0),
                                               step_id = character(0))), rows)),
       skipped = skipped)
})

output$b_preview <- renderUI({
  p <- b_plan()
  if (!length(input$b_datasets) || !length(input$b_steps)) {
    return(div(class = "sub", "Tick at least one dataset and one step."))
  }
  div(style = "margin-bottom:10px;",
      div(class = "ok-box", sprintf("This will record %d update(s).", nrow(p$rows))),
      if (length(p$skipped)) div(class = "sub", "Skipped: ", paste(p$skipped, collapse = "; ")))
})

observeEvent(input$b_save, {
  m <- m_row(); p <- b_plan()
  if (!nrow(m)) return(warn("Please open a mission first."))
  if (!nrow(p$rows)) return(warn("Nothing to update - tick datasets and steps that apply."))
  status <- input$b_status
  ok <- save_and_confirm(function() {
    s <- read_all_logs(ROOT)
    lay <- tag_layers(s$events, rep(m$mission, nrow(p$rows)), p$rows$dataset)
    new_tags <- vapply(seq_len(nrow(p$rows)), function(i) {
      join_list(setdiff(c(lay$dataset[[i]], input$b_tags), lay$mission[[i]]))
    }, character(1))
    append_event(ROOT, USER, m$mission, p$rows$dataset, p$rows$batch, p$rows$step_id, status,
                 note = trimws(or_default(input$b_note, "")), tags = new_tags)
  }, sprintf("Saved %d update(s) on %s as '%s'.", nrow(p$rows), m$mission, status))
  if (ok) {
    updateTextAreaInput(session, "b_note", value = "")
    updateSelectizeInput(session, "b_tags", selected = character(0))
    after_modal_save(m$mission)
  }
})

# ---- Add note ----
observeEvent(input$n_dataset, {
  d <- or_default(input$n_dataset, "")
  if (!key_changed("n_tags", c(cur_mission(), d))) return()
  g <- m_grid()
  cur <- if (nzchar(d)) split_list(g$tags[g$dataset == d])
         else tag_layers(state()$events, cur_mission(), "")$mission[[1]]
  tag_snapshot$n <- cur
  updateSelectizeInput(session, "n_tags", selected = cur)
}, ignoreNULL = FALSE)

output$n_help <- renderUI({
  if (nzchar(or_default(input$n_dataset, ""))) {
    helpText("Remove a tag to mark it resolved; add one to flag a problem.",
             "Tags shared by the whole mission are removed for every dataset.")
  } else {
    helpText("These are the whole-mission tags: they show on every dataset of the mission.",
             "Remove a tag to mark it resolved.")
  }
})

observeEvent(input$n_save, {
  m <- m_row()
  note <- trimws(or_default(input$n_note, ""))
  if (!nrow(m)) return(warn("Please open a mission first."))
  if (!nzchar(note) && !length(input$n_tags)) return(warn("Please write a note (or set tags)."))
  if (!nzchar(note)) note <- "Issue tags updated"
  d <- or_default(input$n_dataset, "")
  ok <- save_and_confirm(function() {
    if (nzchar(d)) {
      plan <- plan_tag_edit(m$mission, d, tag_snapshot$n, input$n_tags)
      append_event(ROOT, USER, m$mission, d, "", "note", "", note = note, tags = plan$dataset_tags)
      mission_tag_row(m$mission, plan)
    } else {
      m_now <- tag_layers(read_all_logs(ROOT)$events, m$mission, "")$mission[[1]]
      append_event(ROOT, USER, m$mission, "", "", "note", "", note = note,
                   tags = join_list(merge_tags(m_now, tag_snapshot$n, input$n_tags)))
    }
  }, sprintf("Note saved on %s.", m$mission))
  if (ok) {
    updateTextAreaInput(session, "n_note", value = "")
    after_modal_save(m$mission)
    last_key[["n_tags"]] <- paste(c(m$mission, d), collapse = KEY_SEP)
    tag_snapshot$n <- split_list(join_list(input$n_tags))
  }
})

# ---- Clear issue tags ----
observeEvent(input$c_save, {
  m <- m_row(); d <- or_default(input$c_dataset, "")
  if (!nrow(m)) return(warn("Please open a mission first."))
  if (!isTRUE(input$c_confirm)) return(warn("Tick 'Yes, clear the issue tags' first."))
  note <- trimws(or_default(input$c_note, ""))
  if (!nzchar(note)) note <- "Issue tags cleared"
  m_left <- character(0)
  ok <- save_and_confirm(function() {
    if (nzchar(d)) {
      append_event(ROOT, USER, m$mission, d, "", "note", "", note = note, tags = "")
      m_left <<- tag_layers(read_all_logs(ROOT)$events, m$mission, "")$mission[[1]]
    } else {
      append_event(ROOT, USER, m$mission, c("", m_ds()$dataset), "", "note", "", note = note, tags = "")
    }
  }, sprintf("Issue tags cleared on %s.", if (nzchar(d)) paste(m$mission, d) else m$mission))
  if (ok) {
    updateTextAreaInput(session, "c_note", value = "")
    updateCheckboxInput(session, "c_confirm", value = FALSE)
    after_modal_save(m$mission)
    if (length(m_left)) {
      showNotification(paste("Whole-mission tags still apply:", paste(m_left, collapse = ", "),
                             "- choose 'Whole mission' to clear them."), type = "warning", duration = 10)
    }
  }
})

# ---- Datasets & batches ----
observeEvent(input$d_dataset, {
  d <- or_default(input$d_dataset, "")
  if (!key_changed("d_form", c(cur_mission(), d))) return()
  ds <- m_ds()
  updateTextInput(session, "d_batches", value = if (d == "__new__") "" else gsub(";", "; ", ds$batches[ds$dataset == d]))
  updateCheckboxInput(session, "d_remove", value = FALSE)
})

observeEvent(input$d_save, {
  m <- m_row()
  if (!nrow(m)) return(warn("Please open a mission first."))
  is_new <- identical(input$d_dataset, "__new__")
  name <- if (is_new) trimws(or_default(input$d_new_name, "")) else input$d_dataset
  if (!nzchar(name)) return(warn("Please type a name for the new dataset."))
  if (is_new && tolower(name) %in% tolower(m_ds()$dataset)) {
    return(warn(sprintf("%s already has a dataset called '%s'.", m$mission, name)))
  }
  remove <- !is_new && isTRUE(input$d_remove)
  batches <- join_list(split_list(or_default(input$d_batches, "")))
  ok <- save_and_confirm(function() {
    append_dataset(ROOT, USER, m$mission, name, batches, active = !remove)
  }, if (remove) sprintf("Removed %s from %s.", name, m$mission)
     else sprintf("Saved dataset %s on %s.", name, m$mission))
  if (ok) {
    ds <- read_all_logs(ROOT)$datasets
    dsn <- ds$dataset[ds$mission == m$mission]
    sel <- if (remove) or_default(dsn[1], "__new__") else name
    updateSelectInput(session, "d_dataset", choices = c(dsn, "Add a new dataset..." = "__new__"), selected = sel)
    for (id in c("u_dataset")) updateSelectInput(session, id, choices = dsn)
    updateSelectInput(session, "n_dataset", choices = c("Whole mission" = "", dsn))
    updateSelectInput(session, "c_dataset", choices = c("Whole mission" = "", dsn))
    updateCheckboxGroupInput(session, "b_datasets", choices = dsn, selected = dsn, inline = TRUE)
    if (is_new) updateTextInput(session, "d_new_name", value = "")
    after_modal_save(m$mission)
  }
})

# ---- Mission details ----
output$e_warning <- renderUI({
  m <- m_row()
  if (!nrow(m)) return(NULL)
  w <- validate_descriptor(m$mission, or_default(input$e_descriptor, ""), or_default(input$e_year, ""))
  if (nzchar(w)) div(class = "warn-box", w)
})

observeEvent(input$e_save, {
  m <- m_row()
  if (!nrow(m)) return(warn("Please open a mission first."))
  if (is.na(or_default(input$e_year, NA))) return(warn("Please enter a year."))
  hide <- isTRUE(input$e_hide)
  snap <- e_snapshot()
  if (is.null(snap) || snap$mission != m$mission) snap <- m
  edits <- list(descriptor = trimws(or_default(input$e_descriptor, "")),
                year = as.integer(input$e_year), program = or_default(input$e_program, ""),
                season = or_default(input$e_season, ""), has_carbonate = isTRUE(input$e_carb))
  changed <- names(edits)[!mapply(function(a, b) identical(as.character(a), as.character(b)),
                                  edits, snap[names(edits)])]
  if (!length(changed) && !hide) return(warn("Nothing has changed."))
  ok <- save_and_confirm(function() {
    fresh <- read_all_logs(ROOT)$missions_all
    cur <- as.list(fresh[fresh$mission == m$mission, , drop = FALSE])
    if (!length(cur$mission)) cur <- as.list(m)
    for (f in changed) cur[[f]] <- edits[[f]]
    append_mission(ROOT, USER, m$mission, cur$descriptor, cur$year, cur$program, cur$season,
                   cur$has_carbonate, active = if (hide) FALSE else cur$active)
  }, if (hide) sprintf("%s is now hidden.", m$mission) else sprintf("Saved details for %s.", m$mission))
  if (ok) {
    ms <- read_all_logs(ROOT)$missions_all
    e_snapshot(ms[ms$mission == m$mission, , drop = FALSE])
    if (hide) removeModal() else after_modal_save(m$mission)
  }
})
