# OESD DMTrack v4: Emily's answers (2026-12-11), plus tidy-up and tests

This file overrides the earlier specs where they conflict.

## Routing answers (config/routing.csv is already updated)
- **Bottle data is not on CIOOS.** CIOOS is a CTD-only step, so it is removed from every Bottle routing row.
- **CCHDO does not take fixed-station data.** The cchdo step is removed for FIXED.
  FIXED Bottle with carbonate therefore gets OCADS + SDG (annual).
- **"Has carbonate" defaults to ticked only for HL2** among the fixed stations.
  AZOMP still defaults to ticked, because Emily said earlier that AZOMP always has carbonate.
  - Add mission: the carbonate checkbox defaults to TRUE when the program is HL2 or the group is AZOMP,
    and FALSE otherwise.
  - Import: the 2026 HL2 mission (BCD2026666) gets has_carbonate = TRUE. Historical HL2 missions
    (2025 and earlier) stay FALSE, because the legacy sheet has NA for every carbonate submission.
    The report notes this.
- **The historical CIOOS import rule is removed.** It wrote CIOOS onto Bottle datasets, and Bottle is not on CIOOS.
  Before 2026 there are no CTD datasets, so the history has no CIOOS rows at all.

## Tidy-up rules
- Behaviour stays the same, except for the carbonate default above.
- **The public core API is frozen.** It is listed in docs/API.md, which the tidy agent writes first.
  The tests and the import code against it.
- The tidy agent writes docs/TIDY_DONE when finished. App-level (testServer and Playwright) tests start after that.

## Tests
- testthat suite in `tests/testthat/` with fixtures in `tests/fixtures/`.
- `tests/run_tests.R` is the runner: `Rscript tests/run_tests.R` from the tracker root.
- Tests never touch the real `log/`. Each test works on a temp copy of the tracker root.
- `docs/test_biochem.R` moves into the suite as `tests/testthat/test-biochem.R` and is deleted from docs/.
