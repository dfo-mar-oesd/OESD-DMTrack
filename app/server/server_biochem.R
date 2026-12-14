# server/server_biochem.R -- on-demand BioChem check (uses R/biochem.R if present)
#
# Evaluated inside server(). Credentials typed into the login form live only in
# this session's memory. BioChem is reached only via ROracle (database PTRAN);
# when no saved login is found (no config/biochem_connection.R and no
# biochem_creds.R on the Desktop / OneDrive Desktop / BIOCHEM_CREDS / ~), the
# login dialog is shown before the check runs.

# BioChem check: on demand only. Credentials typed into the login modal are
# kept only in this session's memory (never written to disk or logged), so
# repeated checks in the same session don't prompt again.
bc_creds <- NULL
bc_login_mission <- ""
bc_login_error <- function(res) {
  isTRUE(res$needs_login) ||
    grepl("login|logon|credential|password|ORA-01017|ORA-01005|denied",
          paste(res$error, collapse = " "), ignore.case = TRUE)
}
show_bc_login <- function(m, msg = NULL) {
  bc_login_mission <<- m
  session$sendCustomMessage("dm_enable", list())
  if (!exists("biochem_login_ui", mode = "function")) return(FALSE)
  prefill <- if (!is.null(bc_creds$user)) bc_creds$user else ""
  showModal(modalDialog(
    title = "Log in to BioChem", easyClose = TRUE, footer = modalButton("Cancel"),
    biochem_login_ui(prefill, message = msg)
  ))
  TRUE
}
do_biochem_check <- function(m, creds = bc_creds) {
  on.exit(session$sendCustomMessage("dm_enable", list()))
  bc_login_mission <<- m   # the result modal may offer a login form (bc_login_go)
  mrow <- state()$missions
  mrow <- mrow[mrow$mission == m, , drop = FALSE]
  desc <- if (nrow(mrow)) mrow$descriptor else ""
  takes_creds <- all(c("user", "password") %in% names(formals(biochem_check)))
  res <- withProgress(message = paste("Checking BioChem for", m, "..."), value = 0.3, {
    tryCatch({
      if (takes_creds && !is.null(creds)) {
        biochem_check(m, desc, user = creds$user, password = creds$password)
      } else biochem_check(m, desc)
    }, error = function(e) list(ok = FALSE, error = conditionMessage(e), mission = m))
  })
  if (!isTRUE(res$ok) && takes_creds && bc_login_error(res)) {
    if (!is.null(bc_creds)) bc_creds <<- list(user = bc_creds$user)   # keep the user name, drop the password
    if (show_bc_login(m, paste("BioChem login failed:", or_default(res$error, ""), "Please try again."))) {
      return(invisible(FALSE))
    }
  }
  if (isTRUE(res$ok) && !is.null(creds$password)) bc_creds <<- creds
  bc_last(list(mission = m, res = res))
  ui <- tryCatch(biochem_result_ui(res, m, or_default(creds$user, "")), error = function(e) {
    div(class = "warn-box", "The BioChem result could not be shown: ", conditionMessage(e))
  })
  showModal(modalDialog(title = paste("BioChem check:", m), size = "l", easyClose = TRUE,
                        footer = modalButton("Close"), ui))
  invisible(TRUE)
}
run_biochem <- function(m) {
  if (!exists("biochem_check", mode = "function")) {
    session$sendCustomMessage("dm_enable", list())
    showModal(modalDialog(title = "BioChem check not available", easyClose = TRUE,
                          "The BioChem check (app/R/biochem.R) is not installed. Ask Emily."))
    return()
  }
  saved <- !exists("biochem_has_saved_creds", mode = "function") ||
    isTRUE(tryCatch(biochem_has_saved_creds(), error = function(e) FALSE))
  if (saved || !is.null(bc_creds$password) || !exists("biochem_login_ui", mode = "function")) {
    do_biochem_check(m)
  } else {
    show_bc_login(m)
  }
}
observeEvent(input$bc_login_go, {
  m <- bc_login_mission
  if (!nzchar(m)) return()
  user <- trimws(or_default(input$bc_user, ""))
  pass <- or_default(input$bc_pass, "")
  if (!nzchar(user) || !nzchar(pass)) return(warn("Please enter your BioChem user name and password."))
  removeModal()
  do_biochem_check(m, list(user = user, password = pass))
})

observeEvent(input$bc_save_note, {
  x <- input$bc_save_note
  m <- or_default(x$mission, or_default(bc_last()$mission, ""))
  text <- or_default(x$text, or_default(bc_last()$res$summary_text, ""))
  if (!nzchar(m) || !nzchar(text)) return(warn("There is no BioChem result to save."))
  ok <- save_and_confirm(function() {
    m_now <- tag_layers(read_all_logs(ROOT)$events, m, "")$mission[[1]]
    append_event(ROOT, USER, m, "", "", "note", "", note = text, tags = join_list(m_now))
  }, sprintf("BioChem result saved as a note on %s.", m))
  if (ok) push_detail(m, read_all_logs(ROOT))
})
