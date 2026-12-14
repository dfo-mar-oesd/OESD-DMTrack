# setup_lib.R - install the packages OESD DMTrack needs into <tracker>/lib
#
# Run ONCE (and again after upgrading R) from the tracker folder, using the same
# R that colleagues will use (ideally the R-Portable inside the tracker folder):
#   Rscript setup_lib.R
# or in RStudio: setwd("S:/.../OESD-DMTrack"); source("setup_lib.R")
#
# Packages land in <tracker>/lib, so people who double-click OESD DMTrack.bat
# do not need to install anything.

pkgs <- c("shiny", "bslib", "DT", "htmltools", "jsonlite")
# Optional: only needed for the "Check BioChem" button. Failure is a warning, not an error.
# ROracle (default BioChem connection, PTRAN) needs the Oracle client on the PC and often has no
# CRAN binary; odbc is the fallback (ODBC DSN).
optional_pkgs <- c("DBI", "odbc", "ROracle")

find_root <- function() {
  env <- Sys.getenv("TRACKER_ROOT")
  if (nzchar(env)) return(normalizePath(env, winslash = "/"))
  f <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE))
  if (length(f) == 1) return(normalizePath(dirname(f), winslash = "/"))
  if (!is.null(sys.frame(1)$ofile)) return(normalizePath(dirname(sys.frame(1)$ofile), winslash = "/"))
  normalizePath(getwd(), winslash = "/")
}
root <- find_root()
if (!dir.exists(file.path(root, "config"))) {
  stop("Could not find the tracker folder (no config/ under ", root,
       "). Run this script from the tracker folder.", call. = FALSE)
}
lib <- file.path(root, "lib")
dir.create(lib, showWarnings = FALSE, recursive = TRUE)
.libPaths(c(lib, .libPaths()))

repos <- getOption("repos")
if (is.null(repos) || identical(unname(repos["CRAN"]), "@CRAN@")) repos <- c(CRAN = "https://cloud.r-project.org")

cat("Installing into:", lib, "\nR version:", R.version.string, "\n\n")
# Install the packages and all their dependencies into lib/ so the folder is self-contained
# (even if some are already present in this machine's personal library).
install.packages(pkgs, lib = lib, repos = repos, dependencies = c("Depends", "Imports", "LinkingTo"),
                 type = if (.Platform$OS.type == "windows") "binary" else getOption("pkgType"))

ok <- vapply(pkgs, function(p) requireNamespace(p, lib.loc = lib, quietly = TRUE), logical(1))
if (!all(ok)) {
  stop("These packages failed to install: ", paste(pkgs[!ok], collapse = ", "), call. = FALSE)
}
cat("\nRequired packages installed in", lib, "\n")

cat("\nInstalling optional BioChem packages (DBI, odbc, ROracle)...\n")
for (p in optional_pkgs) tryCatch(
  install.packages(p, lib = lib, repos = repos,
                   dependencies = c("Depends", "Imports", "LinkingTo"),
                   type = if (.Platform$OS.type == "windows") "binary" else getOption("pkgType")),
  error = function(e) message("Optional install error: ", conditionMessage(e))
)
opt_ok <- vapply(optional_pkgs, function(p) requireNamespace(p, lib.loc = lib, quietly = TRUE), logical(1))
if (all(opt_ok)) {
  cat("Optional packages installed: ", paste(optional_pkgs, collapse = ", "), "\n", sep = "")
} else {
  msg <- paste0("Optional package(s) not installed: ", paste(optional_pkgs[!opt_ok], collapse = ", "),
                ". The app works without them; only the 'Check BioChem' button needs them.")
  if (!opt_ok[["ROracle"]]) {
    own <- find.package("ROracle", lib.loc = setdiff(.libPaths(), lib), quiet = TRUE)
    msg <- paste0(msg, "\nROracle usually needs the Oracle client and a prebuilt binary. ",
                  if (length(own)) paste0("Copy ", own[1], " into ", lib)
                  else paste0("Copy the ROracle folder from your own R library (see .libPaths()) into ", lib),
                  " (same R minor version). ODBC (a BIOCHEM DSN) is the fallback.")
  }
  warning(msg, call. = FALSE)
}
