# OESD DMTrack: pilot checklist (first Windows / shared-drive rollout)

Manual checks that the automated tests can't do. Tick each one and write down anything odd
(take screenshots of errors in the black window).

## Install

- [ ] **Back up first.** Copy the existing tracking sheet somewhere safe.
- [ ] **Copy the whole folder** to the share, e.g. `S:\...\OESD-DMTrack\`. Check that `log\` holds the three
      `*_import.log` files.
- [ ] **Place R-Portable** so that `OESD-DMTrack\R-Portable\App\R-Portable\bin\Rscript.exe` exists.
- [ ] **Run `setup_lib.R` with that Rscript** (`R-Portable\App\R-Portable\bin\Rscript.exe setup_lib.R`).
      `lib\` should fill with packages. Note whether DBI and ROracle installed, or whether ROracle was
      copied from your own R library into `lib\`.
- [ ] **Fill in `config\people.csv` logins.** Put each person's Windows login in the `login` column.

## Launch

- [ ] **Emily's PC.** Double-click `OESD DMTrack.bat`. The black window shows the R path and folder, and the
      browser opens the Summary page with 229 missions. Check that the top right says "Signed in as <your login>"
      and that My queue picks you automatically.
- [ ] **Marc's PC.** Same check, with nothing installed locally. If the .bat does nothing, or R-Portable is
      blocked (network-drive executables can be blocked by IT policy), install R "just for me" locally and
      try again. Note which route worked.
- [ ] **Patrick's PC.** Same as Marc's.
- [ ] **Path with spaces.** The share path contains spaces and the launcher still works.

## Using it together

- [ ] **Two people, same mission, at once.** Both expand the same mission and click different chips (then
      the same chip). Within about 10 s both see both changes, and neither change is lost. Undo works only for
      your own last click.
- [ ] **Two different saves.** Both save notes or tags at the same time. Afterwards `log\` has one file set per
      person per computer, and the About tab shows no unreadable lines.
- [ ] **New colleague sign-in.** A colleague follows the README "Getting started" and "Signing in" steps alone.
      Their login is added to `config\people.csv` and, after a restart, My queue picks them.
- [ ] **My queue "Current year only".** Tick it and check that only this year's missions remain.
- [ ] **Report an issue.** The link in the top bar (and on the About tab) opens the BioChem SharePoint issue form.
- [ ] **`OESD_DM_Status.html` from another PC.** Open it in a browser on a PC that isn't running the app. Check that it
      is up to date (within about 30 s of the last change), and that the filter and expand work.
- [ ] **Renamed status files.** After a rebuild the folder has `OESD_DM_Status.html`, `OESD_DM_Missions_Detail.csv`
      and `OESD_DM_AZMP_Reporting.csv`, and the old `status.html`, `status.csv` and `reporting_status.csv` are gone.
- [ ] **`OESD_DM_Missions_Detail.csv` open in Excel while someone saves.** The save still succeeds, and the status files are
      rebuilt when Excel releases the file (or via About → "Rebuild status page").
- [ ] **AZMP Reporting.** Click a script chip, use "Mark all scripts done…" and Undo, and check
      `OESD_DM_AZMP_Reporting.csv`.

## BioChem check

- [ ] **With a creds file.** Put `Desktop\biochem_creds.R` (`biochem.user`, `biochem.password`) on the PC.
      Check BioChem on a known mission returns loads and QC counts. Save as note.
- [ ] **With typed creds.** Remove or rename the creds file. The dialog asks for credentials, the check works,
      and nothing is written to disk. After a relaunch it asks again.
- [ ] **Without the Oracle client** (e.g. Marc's PC). Check that the message is friendly and says what to do.
- [ ] **Off VPN.** Disconnect from VPN and click Check BioChem. The message says to connect to VPN (ORA-12545).
- [ ] **ROracle from your own library.** On a PC where `lib\` has no ROracle but the personal R library has it,
      Check BioChem still connects.
- [ ] **OneDrive Desktop.** On a PC whose Desktop is redirected to OneDrive, `biochem_creds.R` there is found.
- [ ] **No credentials on the share.** Search the folder for passwords.

## Robustness

- [ ] **Closing the tab.** Close the browser tab. The black window closes by itself after about 60 s.
      Double-clicking the .bat again works.
- [ ] **Laptop sleep / VPN drop.** Leave the app open, sleep the laptop for a few minutes, then wake it. The page
      greys out. Relaunching from the .bat works, and no saved changes were lost.
- [ ] **Two copies at once.** Double-click the .bat twice. Both open on different ports, and saves from both
      appear.

## After the pilot

- [ ] **Backups of `log\`.** Confirm that the share has nightly backups or "Previous Versions". Set a reminder
      to zip `log\` and `config\` regularly.
- [ ] **Tell colleagues:** send them the README link. In short: double-click `OESD DMTrack.bat`, keep the black
      window open, send Emily your Windows login, and never edit `log\` files.
