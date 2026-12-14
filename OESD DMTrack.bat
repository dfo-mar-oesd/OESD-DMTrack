@echo off
setlocal EnableExtensions DisableDelayedExpansion
title OESD DMTrack

rem ---------------------------------------------------------------------------
rem  OESD DMTrack launcher (Data Management Tracker, Ocean Ecosystem Science Division).
rem  Double-click this file. It finds R, then starts the Shiny app and opens
rem  your web browser. Keep this window open while you use the tracker;
rem  closing it stops the app.
rem ---------------------------------------------------------------------------

rem Folder this .bat lives in, without the trailing backslash.
set "TRACKER_ROOT=%~dp0"
if "%TRACKER_ROOT:~-1%"=="\" set "TRACKER_ROOT=%TRACKER_ROOT:~0,-1%"

set "RSCRIPT="

rem 1. R-Portable copied into the tracker folder (colleagues need nothing installed)
if exist "%~dp0R-Portable\App\R-Portable\bin\Rscript.exe" set "RSCRIPT=%~dp0R-Portable\App\R-Portable\bin\Rscript.exe"
if defined RSCRIPT goto :found

rem 2. A plain R folder copied into the tracker folder
if exist "%~dp0R\bin\Rscript.exe" set "RSCRIPT=%~dp0R\bin\Rscript.exe"
if defined RSCRIPT goto :found

rem 3. Rscript on the PATH
for /f "delims=" %%P in ('where Rscript 2^>nul') do if not defined RSCRIPT set "RSCRIPT=%%P"
if defined RSCRIPT goto :found

rem 4. Newest R under Program Files (machine-wide install)
for /f "delims=" %%D in ('dir /b /ad /o:n "%ProgramFiles%\R\R-*" 2^>nul') do if exist "%ProgramFiles%\R\%%D\bin\Rscript.exe" set "RSCRIPT=%ProgramFiles%\R\%%D\bin\Rscript.exe"
if defined RSCRIPT goto :found

rem 5. Newest R installed per-user (no admin rights)
for /f "delims=" %%D in ('dir /b /ad /o:n "%LOCALAPPDATA%\Programs\R\R-*" 2^>nul') do if exist "%LOCALAPPDATA%\Programs\R\%%D\bin\Rscript.exe" set "RSCRIPT=%LOCALAPPDATA%\Programs\R\%%D\bin\Rscript.exe"
if defined RSCRIPT goto :found

echo.
echo  ============================================================
echo   Sorry - R could not be found on this computer.
echo.
echo   OESD DMTrack needs R to run. Please ask Emily to put
echo   R-Portable into the tracker folder:
echo     "%TRACKER_ROOT%"
echo   or install R from https://cran.r-project.org/ (no admin
echo   rights needed if you choose "install just for me").
echo  ============================================================
echo.
pause
exit /b 1

:found
echo.
echo  Starting OESD DMTrack...
echo    R:       "%RSCRIPT%"
echo    Folder:  "%TRACKER_ROOT%"
echo.
echo  Your browser will open in a few seconds.
echo  Keep this window open while you use the tracker. Close it to stop.
echo.

rem The R code reads the folder from the TRACKER_ROOT environment variable,
rem so paths with spaces, brackets or apostrophes never need quoting in R.
"%RSCRIPT%" --vanilla -e "r <- Sys.getenv('TRACKER_ROOT'); lib <- file.path(r, 'lib'); if (dir.exists(lib)) .libPaths(c(lib, .libPaths())); if (!requireNamespace('shiny', quietly = TRUE)) stop('The shiny package was not found. Ask Emily to run setup_lib.R.', call. = FALSE); p <- tryCatch(httpuv::randomPort(), error = function(e) NULL); shiny::runApp(file.path(r, 'app'), launch.browser = TRUE, port = p)"
set "RC=%ERRORLEVEL%"

if not "%RC%"=="0" (
  echo.
  echo  ============================================================
  echo   OESD DMTrack stopped with an error - see the messages
  echo   above. Take a screenshot of this window and send it to Emily.
  echo  ============================================================
  echo.
  pause
)
exit /b %RC%
