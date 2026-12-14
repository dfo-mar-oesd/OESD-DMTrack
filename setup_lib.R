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
# ROracle is the ONLY BioChem connection (database PTRAN; there is no ODBC fallback). It needs the
# Oracle client on the PC and usually has no CRAN binary, so if it cannot be installed it is
# COPIED from your own R library (e.g. %LOCALAPPDATA%/R/win-library/<version>) into lib/.
optional_pkgs <- c("DBI", "ROracle")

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

cat("\nInstalling optional BioChem packages (DBI, ROracle)...\n")
for (p in optional_pkgs) tryCatch(
  suppressWarnings(install.packages(p, lib = lib, repos = repos,
                   dependencies = c("Depends", "Imports", "LinkingTo"),
                   type = if (.Platform$OS.type == "windows") "binary" else getOption("pkgType"))),
  error = function(e) message("Optional install error: ", conditionMessage(e))
)

# Your own R libraries that contain `pkg`: same R major.minor as this R first, then newest.
own_libs_with <- function(pkg) {
  under <- function(vars, ...) {
    v <- Filter(nzchar, Sys.getenv(vars, ""))
    if (length(v)) file.path(v, ...) else character(0)
  }
  roots <- c(under("LOCALAPPDATA", "R", "win-library"),
             under("USERPROFILE", "Documents", "R", "win-library"),
             under(c("OneDriveCommercial", "OneDrive"), "Documents", "R", "win-library"),
             file.path(path.expand("~"), "R", "win-library"))
  roots <- unique(roots[dir.exists(roots)])
  libs <- character(0)
  vers <- character(0)
  for (r in roots) {
    sub <- list.dirs(r, full.names = FALSE, recursive = FALSE)
    sub <- sub[grepl("^[0-9]+\\.[0-9]+$", sub)]
    libs <- c(libs, file.path(r, sub))
    vers <- c(vers, sub)
  }
  # Other libraries on .libPaths() (not lib/, not R's own library) count as version "this R".
  mine <- paste(R.version$major, strsplit(R.version$minor, ".", fixed = TRUE)[[1]][1], sep = ".")
  extra <- setdiff(normalizePath(.libPaths(), winslash = "/"),
                   normalizePath(c(lib, .Library, .Library.site), winslash = "/", mustWork = FALSE))
  libs <- c(extra, libs)
  vers <- c(rep(mine, length(extra)), vers)
  has <- file.exists(file.path(libs, pkg, "DESCRIPTION"))
  libs <- libs[has]
  vers <- vers[has]
  if (!length(libs)) return(character(0))
  keep <- !duplicated(normalizePath(libs, winslash = "/"))
  libs <- libs[keep]
  vers <- vers[keep]
  libs[order(vers != mine, -xtfrm(as.package_version(vers)))]
}

# ROracle could not be installed: copy it from your own R library into lib/.
if (!requireNamespace("ROracle", lib.loc = lib, quietly = TRUE)) {
  src <- own_libs_with("ROracle")
  copied <- FALSE
  for (s in src) {
    if (dir.exists(file.path(lib, "ROracle"))) unlink(file.path(lib, "ROracle"), recursive = TRUE)
    ok <- file.copy(file.path(s, "ROracle"), lib, recursive = TRUE, copy.date = TRUE)
    if (isTRUE(all(ok)) && requireNamespace("ROracle", lib.loc = c(lib, .libPaths()), quietly = TRUE)) {
      cat("ROracle could not be installed from CRAN, so it was COPIED from", file.path(s, "ROracle"),
          "into", lib, "\n")
      copied <- TRUE
      break
    }
    message("Copied ROracle from ", s, " but it does not load with this R; trying the next library.")
  }
  if (!copied && dir.exists(file.path(lib, "ROracle")) &&
      !requireNamespace("ROracle", lib.loc = c(lib, .libPaths()), quietly = TRUE)) {
    unlink(file.path(lib, "ROracle"), recursive = TRUE)   # do not leave a broken copy behind
  }
}

opt_ok <- vapply(optional_pkgs, function(p) requireNamespace(p, lib.loc = lib, quietly = TRUE), logical(1))
if (all(opt_ok)) {
  cat("Optional packages in ", lib, ": ", paste(optional_pkgs, collapse = ", "), "\n", sep = "")
} else {
  msg <- paste0("Optional package(s) not in lib/: ", paste(optional_pkgs[!opt_ok], collapse = ", "),
                ". The app works without them; only the 'Check BioChem' button needs them.")
  if (!opt_ok[["ROracle"]]) {
    msg <- paste0(msg, "\nROracle needs the Oracle client and a prebuilt binary, and no working copy was ",
                  "found in your own R library. Install ROracle in your own R (same R version as ",
                  "the tracker's R-Portable if possible), then run setup_lib.R again; it copies ",
                  "ROracle into ", lib, ". There is no ODBC fallback: BioChem (PTRAN) is reached ",
                  "only through ROracle.")
  }
  warning(msg, call. = FALSE)
}
