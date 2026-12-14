# Legacy import report

Generated 2026-12-11T13:04:53Z by `import/import_legacy.R` (--force).

Source: `import/legacy_qc_tracking.tsv`, 229 rows. Imported as user `import`, all timestamps `2026-12-08T00:00:00Z`.

## Rows written

- `log/missions_import.log`: 229 missions (56 with has_carbonate = TRUE)
- `log/datasets_import.log`: 237 datasets (229 `Bottle`, 8 `CTD` for 2026 missions)
- `log/events_import.log`: 1196 rows (1107 step events, 83 legacy notes, 6 import-check notes)

## Missions by program

| program | group | missions | has_carbonate |
|---|---|---|---|
| AZMP | AZMP | 50 | 20 |
| AZOMP | AZOMP | 25 | 25 |
| BBMP | BBMP | 28 |  9 |
| GSS | FIXED |  1 |  0 |
| HL2 | FIXED | 28 |  1 |
| P5 | FIXED | 28 |  0 |
| Shediac | FIXED | 11 |  0 |
| GF | GF | 58 |  1 |

Legacy program values and how they were imported:

| legacy_program | imported_as | missions |
|---|---|---|
| AZ(O)MP | AZMP |  1 |
| AZMP | AZMP | 47 |
| AZMP- fall | AZMP (season fall) |  1 |
| AZMP- spring | AZMP (season spring) |  1 |
| AZOMP | AZOMP | 25 |
| BBMP | BBMP | 28 |
| GF | GF | 56 |
| GF - summer | GF (season summer) |  1 |
| GF - winter | GF (season winter) |  1 |
| GSS | GSS |  1 |
| HL2 | HL2 | 28 |
| P5 | P5 | 28 |
| Shediac | Shediac | 11 |

## Step events by status

Blank cells in the sheet produce no event (the step shows as `Not started`).

| step_id | Not started | In progress | Done | N/A | Accepted | Reload required |
|---|---|---|---|---|---|---|
| received |  3 |  5 | 221 |   0 |   0 |  0 |
| lead_qc | 11 |  0 |  30 | 174 |   0 |  0 |
| dm_qc | 25 | 26 | 178 |   0 |   0 |  0 |
| biochem | 23 |  0 |   0 |   0 | 122 | 84 |
| ocads |  5 |  0 |   0 |  46 |  35 |  0 |
| sdg |  5 |  0 |   0 |  45 |  11 |  0 |
| cchdo |  5 |  0 |   0 |  45 |   8 |  0 |

## BioChem reloads

84 missions have `QC_Data_Loaded = Reload Required`; they are imported as biochem `Reload required` (red, needs attention) whatever their DM QC status (legacy column Quality_Control_EO). 42 of them already have DM QC `Complete`, so they are ready to resend to BioChem; the rest still need QC first.

| Quality_Control_EO | missions |
|---|---|
| Complete | 42 |
| In Progress | 25 |
| Not Started | 17 |

## Descriptor problems

Checked with `validate_descriptor()` (descriptor 2-digit year = year, last 3 digits = mission's last 3 digits, mission has a ship prefix).
Each mission below has a mission-wide note tagged `Descriptor check`.

| mission | descriptor | year | problem |
|---|---|---|---|
| FALL_AZMP_2026 | (blank) | 2026 | Descriptor is missing. |
| BCD2016669 | 18VA16696 | 2016 | Descriptor ends in '696' but mission ends in '669'. |
| HUD2002064 | 18HU03005 | 2002 | Descriptor year '03' does not match year 2002. Descriptor ends in '005' but mission ends in '064'. |
| HUD2000050 | 18HU20050 | 2000 | Descriptor year '20' does not match year 2000. |
| 99022 | 18HU99022 | 1999 | Mission name has no ship prefix. |

Program `AZ(O)MP` (imported as AZMP, tagged `Descriptor check` with a note to confirm the program): HUD2021127

## Unmapped values

Values with no mapping rule (no event written):

_None._

## Events for steps the current routing does not require

These legacy values were still written (history is kept) but are not shown on the Summary page or in the mission detail,
because the mission's group/has_carbonate does not require that step (e.g. GF has no lead QC, BBMP has no OCADS/SDG/CCHDO,
or an `NA` carbonate submission on a mission without carbonate). If has_carbonate is changed later they reappear.

| program | step_id | status | events |
|---|---|---|---|
| BBMP | ocads | Accepted |  7 |
| GF | ocads | Accepted |  1 |
| BBMP | sdg | Accepted |  2 |
| GF | lead_qc | Done |  9 |
| BBMP | cchdo | N/A |  1 |
| GF | cchdo | N/A | 21 |
| GSS | cchdo | N/A |  1 |
| HL2 | cchdo | N/A | 11 |
| P5 | cchdo | N/A | 11 |
| GF | lead_qc | N/A | 32 |
| BBMP | ocads | N/A |  2 |
| GF | ocads | N/A | 21 |
| GSS | ocads | N/A |  1 |
| HL2 | ocads | N/A | 11 |
| P5 | ocads | N/A | 11 |
| BBMP | sdg | N/A |  1 |
| GF | sdg | N/A | 21 |
| GSS | sdg | N/A |  1 |
| HL2 | sdg | N/A | 11 |
| P5 | sdg | N/A | 11 |
| BBMP | cchdo | Not started |  2 |
| GF | lead_qc | Not started |  3 |
| BBMP | ocads | Not started |  2 |
| BBMP | sdg | Not started |  2 |

## Issue tags from notes

| tag | missions |
|---|---|
| 6 flags remaining |  5 |
| Awaiting flag review | 22 |
| BioChem count mismatch |  2 |
| Bottle QC not loaded |  9 |
| CTD depth issue |  1 |
| Compare with BioChem before load | 14 |
| Duplicates in BioChem |  2 |
| Flags not loaded |  4 |
| HPLC missing |  2 |
| QC from BioChem | 15 |
| Waiting for carbonate |  4 |

Notes that matched no tag rule (imported as plain notes):

- [nutrients QC'd by Marc]
- no carbonate sampling
- Only HL2 data
- TIC data issue
- Mixed up salinty/silicate

## Assumptions

- **`Quality_Control_LB` is the lead / Lindsay review column.** It is imported as `lead_qc` for every group. GF routing has no lead QC, so GF values are kept as history only (listed in the table of steps not required above).
- `Quality_Control_EO` is imported as `dm_qc` (DM QC). Lab QC is no longer a step; "Data received" means the lab has delivered its QC'd data.
- **Blank `Quality_Control_LB`.** For groups with a lead QC step, where DM QC is `Complete` or QC_Data_Loaded is `Yes`/`Reload Required`, lead_qc was written as `N/A` with the note "[import] LB blank in legacy sheet; assumed not applicable" (45 missions). Otherwise a blank LB gives no event (`Not started`).
- CIOOS is a CTD-only step and the sheet covers bottle data only, so no CIOOS events are imported. Before 2026 there are no CTD datasets, so historical missions have no CIOOS step at all; 2026 CTD datasets show CIOOS `Not started`.
- `Current Step` is ignored; the current step is derived from the step statuses.
- The sheet covers bottle data only: every mission gets a `Bottle` dataset with no batches; no CTD events are imported. 2026 missions also get an empty `CTD` dataset.
- has_carbonate is TRUE for AZOMP and for HL2 missions from 2026 on (BCD2026666); otherwise TRUE if any of OCADS/CCHDO/SDG is `Complete` or `Not Started`, or the notes say "waiting for carbonate". Historical HL2 missions (2025 and earlier) stay FALSE because the legacy sheet has `NA` for every carbonate submission (0 of 27 historical HL2 missions have has_carbonate TRUE). Fixed stations never go to CCHDO.
- Legacy notes are imported on the `Bottle` dataset, prefixed `[legacy sheet]`. Descriptor/program checks are separate mission-wide notes prefixed `[import]`.
- All imported rows share one timestamp, so a dataset's current tags are the union of the tags on its imported rows.
- `Partial` in Quality_Control_EO is treated as `In progress`; `NA` in Quality_Control_LB or a submission column becomes `N/A` (complete).
- Tag rules are those in docs/SPEC.md, plus `no bottle qc`, `bottle data missing` and `missing qc` for `Bottle QC not loaded` (review fix). Notes that match no rule (listed above) can be tagged in the app.
