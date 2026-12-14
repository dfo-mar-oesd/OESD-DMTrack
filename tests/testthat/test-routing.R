# Routing: required_steps per group x dataset type (SPEC + v2 + v4).

steps_of <- function(program, dataset, carb, cfg, mission_datasets = NULL, env = parent.frame()) {
  rs <- get("required_steps", envir = env)
  rs(list(program = program, has_carbonate = carb), dataset, cfg$routing, cfg$programs,
     mission_datasets)
}

test_that("config loads with the expected shape", {
  root <- local_tracker()
  cfg <- read_config(root)
  expect_named(cfg, c("programs", "routing", "people"))
  expect_type(cfg$routing$order, "double")
  expect_true("login" %in% names(cfg$people))
  expect_setequal(cfg$programs$group, c("AZMP", "AZOMP", "GF", "FIXED", "BBMP"))
  expect_identical(program_group(c("HL2", "P5", "Shediac", "GSS", "BBMP", "NOPE"), cfg$programs),
                   c("FIXED", "FIXED", "FIXED", "FIXED", "BBMP", NA))
  expect_true(all(cfg$routing$step_id %in% names(STEP_LABELS)))
  expect_identical(unname(cfg$routing$step_label), unname(STEP_LABELS[cfg$routing$step_id]))
  expect_false(any(c("lab_qc", "eo_qc") %in% cfg$routing$step_id))
})

test_that("read_config fails readably on a missing file or column", {
  root <- local_tracker()
  unlink(file.path(root, "config", "people.csv"))
  expect_error(read_config(root), "people.csv")
  writeLines("program,description\nAZMP,x", file.path(root, "config", "programs.csv"))
  writeLines("owner,name\nemily,Emily", file.path(root, "config", "people.csv"))
  expect_error(read_config(root), "group")
})

test_that("v4: Bottle has no CIOOS in any group; CTD always has CIOOS (annual)", {
  root <- local_tracker()
  cfg <- read_config(root)
  expect_false(any(cfg$routing$dataset_type == "Bottle" & cfg$routing$step_id == "cioos"))
  for (p in cfg$programs$program) {
    for (carb in c(TRUE, FALSE)) {
      b <- steps_of(p, "Bottle", carb, cfg)
      expect_false("cioos" %in% b$step_id, label = paste(p, "Bottle cioos"))
      ctd <- steps_of(p, "CTD", carb, cfg)
      expect_identical(ctd$step_id, c("received", "dm_qc", "biochem", "cioos"), label = paste(p, "CTD"))
      expect_identical(ctd$scope, c("batch", "batch", "batch", "annual"))
    }
  }
})

test_that("Bottle routing per group, with and without carbonate", {
  root <- local_tracker()
  cfg <- read_config(root)
  base <- c("received", "lead_qc", "dm_qc", "biochem")
  carb3 <- c("ocads", "sdg", "cchdo")
  expect_identical(steps_of("AZMP", "Bottle", FALSE, cfg)$step_id, base)
  expect_identical(steps_of("AZMP", "Bottle", TRUE, cfg)$step_id, c(base, carb3))
  expect_identical(steps_of("AZOMP", "Bottle", TRUE, cfg)$step_id, c(base, carb3))
  expect_identical(steps_of("AZOMP", "Bottle", FALSE, cfg)$step_id, base)
  # v4: FIXED carbonate -> OCADS + SDG only (CCHDO doesn't take fixed-station data)
  for (p in c("HL2", "P5", "Shediac", "GSS")) {
    s <- steps_of(p, "Bottle", TRUE, cfg)
    expect_identical(s$step_id, c(base, "ocads", "sdg"), label = p)
    expect_identical(s$scope, c("batch", "batch", "batch", "batch", "annual", "annual"))
    expect_identical(steps_of(p, "Bottle", FALSE, cfg)$step_id, base, label = p)
  }
  # BBMP: no OCADS/SDG/CCHDO even with carbonate
  expect_identical(steps_of("BBMP", "Bottle", TRUE, cfg)$step_id, base)
  # GF: lead QC (Lindsay) on Bottle, no carbonate
  expect_identical(steps_of("GF", "Bottle", TRUE, cfg)$step_id, base)
  # unknown program -> nothing
  expect_equal(nrow(steps_of("NOPE", "Bottle", TRUE, cfg)), 0)
})

test_that("step kinds, owners and order", {
  root <- local_tracker()
  cfg <- read_config(root)
  owner <- function(p, s) { r <- steps_of(p, "Bottle", TRUE, cfg); r$owner[r$step_id == s] }
  expect_identical(owner("AZMP", "lead_qc"), "lindsay")
  expect_identical(owner("AZOMP", "lead_qc"), "marc")
  expect_identical(owner("HL2", "lead_qc"), "lindsay")
  expect_identical(owner("AZMP", "dm_qc"), "emily")
  expect_identical(owner("AZMP", "ocads"), "emily")
  s <- steps_of("AZOMP", "Bottle", TRUE, cfg)
  expect_false(is.unsorted(s$order))
  expect_identical(s$kind, c("qc", "qc", "qc", "submission", "submission", "submission", "submission"))
  # AZMP/AZOMP steps are batch scope except the carbonate submissions (annual)
  expect_identical(s$scope[s$step_id %in% c("ocads", "sdg", "cchdo")], rep("annual", 3))
  expect_identical(step_owner(c("biochem", "biochem", "biochem", "biochem", "dm_qc"),
                              c("Not started", "Submitted", "Reload required", "Accepted", "Submitted"),
                              c("patrick", "patrick", "patrick", "patrick", "emily")),
                   c("emily", "patrick", "emily", "emily", "emily"))
})

test_that("dataset_type: CTD prefix (any case), everything else is Bottle", {
  root <- local_tracker()
  expect_identical(dataset_type(c("CTD", "ctd - rosette", " CTD2", "Bottle", "Bottle - CTD salts", "Nutrients")),
                   c("CTD", "CTD", "CTD", "Bottle", "Bottle", "Bottle"))
})

test_that("REVIEW R3: carbonate split detection", {
  root <- local_tracker()
  yes <- c("Bottle - carbonate", "Bottle - DIC/TA", "Bottle - pH", "Bottle - TIC", "Bottle - alkalinity",
           "Bottle - pCO2", "Carbonate", "Bottle - Carbonate (DIC)")
  no <- c("Bottle", "Bottle - nutrients", "Bottle - chl/HPLC", "Bottle - Phytoplankton", "Bottle - salts",
          "Bottle - oxygen", "CTD - pH", "CTD", "Bottle - Total alkaline phosphatase", "Bottle - phyto")
  expect_true(all(is_carbonate_split(yes)), info = paste(yes[!is_carbonate_split(yes)], collapse = ", "))
  expect_false(any(is_carbonate_split(no)), info = paste(no[is_carbonate_split(no)], collapse = ", "))
})

test_that("carbonate steps are never tracked twice (Bottle vs a carbonate split)", {
  root <- local_tracker()
  cfg <- read_config(root)
  ds <- c("CTD", "Bottle", "Bottle - nutrients", "Bottle - DIC/TA")
  expect_false("ocads" %in% steps_of("AZMP", "Bottle", TRUE, cfg, ds)$step_id)
  expect_true("ocads" %in% steps_of("AZMP", "Bottle - DIC/TA", TRUE, cfg, ds)$step_id)
  expect_false("ocads" %in% steps_of("AZMP", "Bottle - nutrients", TRUE, cfg, ds)$step_id)
  # A nutrients split alone doesn't take carbonate away from Bottle.
  expect_true("ocads" %in% steps_of("AZMP", "Bottle", TRUE, cfg, c("Bottle", "Bottle - nutrients"))$step_id)
  # Unknown mission datasets -> Bottle qualifies.
  expect_true("ocads" %in% steps_of("AZMP", "Bottle", TRUE, cfg, NULL)$step_id)
  # Carbonate split on a mission without carbonate gets nothing.
  expect_false("ocads" %in% steps_of("AZMP", "Bottle - DIC/TA", FALSE, cfg, ds)$step_id)
  md <- c("Bottle", "Bottle - pH")
  expect_false(carbonate_applies(TRUE, "Bottle", md))
  expect_true(carbonate_applies(TRUE, "Bottle - pH", md))
  expect_false(carbonate_applies(FALSE, "Bottle - pH", md))
  expect_false(carbonate_applies(TRUE, "bottle", "bottle"))      # exact name only
  expect_identical(carbonate_applies("TRUE", "Bottle"), TRUE)
})

test_that("status_table: batch-scope steps per batch, annual steps once with batch ''", {
  root <- local_tracker()
  add_mission(root, "BCD2026666", "HL2", has_carbonate = TRUE, batches = "Jan-Apr;May-Aug;Sep-Dec")
  s <- load_all(root)
  st <- status_table(s$state, s$config)
  b <- st[st$dataset == "Bottle", ]
  expect_equal(sum(b$step_id == "dm_qc"), 3)
  expect_setequal(b$batch[b$step_id == "dm_qc"], c("Jan-Apr", "May-Aug", "Sep-Dec"))
  expect_identical(b$batch[b$step_id == "ocads"], "")
  expect_identical(b$batch[b$step_id == "sdg"], "")
  expect_false("cchdo" %in% b$step_id)
  ctd <- st[st$dataset == "CTD", ]
  expect_identical(ctd$batch[ctd$step_id == "cioos"], "")
  expect_equal(sum(ctd$step_id == "received"), 3)
  expect_equal(nrow(st), 4 * 3 + 2 + 3 * 3 + 1)
  expect_identical(names(st), c("mission", "dataset", "dataset_type", "batch", "step_id", "step_label",
                                "kind", "scope", "owner", "order", "status", "ts", "user", "note", "tags"))
  expect_true(all(st$status == "Not started"))
})

test_that("non-fixed programs with no batches: one row per step", {
  root <- local_tracker()
  add_mission(root, "LAT2026146", "AZOMP", has_carbonate = TRUE)
  s <- load_all(root)
  st <- status_table(s$state, s$config)
  expect_false(any(duplicated(st[c("dataset", "step_id")])))
  expect_true(all(st$batch == ""))
  expect_setequal(st$step_id[st$dataset == "Bottle"],
                  c("received", "lead_qc", "dm_qc", "biochem", "ocads", "sdg", "cchdo"))
})

test_that("SPEC_v2: legacy eo_qc maps to dm_qc, lab_qc is ignored but kept in history", {
  root <- local_tracker()
  add_mission(root, "JC1", "AZMP", datasets = "Bottle")
  append_event(root, "old", "JC1", "Bottle", "", "eo_qc", "Done", ts = "2026-01-02T00:00:00Z")
  append_event(root, "old", "JC1", "Bottle", "", "lab_qc", "Issue", ts = "2026-01-02T00:00:00Z")
  s <- load_all(root)
  expect_true("dm_qc" %in% s$state$events$step_id)
  expect_false("eo_qc" %in% s$state$events$step_id)
  expect_true("lab_qc" %in% s$state$events$step_id)          # history kept
  st <- status_table(s$state, s$config)
  expect_identical(st_get(st, "JC1", "Bottle", "dm_qc"), "Done")
  expect_false("lab_qc" %in% st$step_id)
  g <- grid_table(s$state, s$config, st)
  expect_false(g$needs_attention)                            # the lab_qc Issue doesn't count
  expect_identical(step_label_of(c("lab_qc", "dm_qc", "note", "weird"), s$config),
                   c("Lab QC (old step)", "DM QC", "Note", "weird"))
  expect_match(timeline_html("JC1", s$state$events, s$state$datasets, s$config), "Lab QC (old step)", fixed = TRUE)
})

test_that("SPEC_v2: an old routing.csv with eo_qc/lab_qc rows still loads", {
  root <- local_tracker()
  f <- file.path(root, "config", "routing.csv")
  r <- utils::read.csv(f, colClasses = "character")
  r$step_id[r$step_id == "dm_qc"] <- "eo_qc"
  r$step_label[r$step_id == "eo_qc"] <- "Emily QC"
  extra <- r[r$group == "AZMP" & r$dataset_type == "Bottle" & r$step_id == "received", ]
  extra$step_id <- "lab_qc"; extra$order <- "20"; extra$step_label <- "Lab QC"
  utils::write.csv(rbind(r, extra), f, row.names = FALSE)
  cfg <- read_config(root)
  expect_false(any(c("eo_qc", "lab_qc") %in% cfg$routing$step_id))
  expect_true(all(cfg$routing$step_label[cfg$routing$step_id == "dm_qc"] == "DM QC"))
  expect_false(any(grepl("Emily|Lab QC", cfg$routing$step_label)))
})

test_that("step_columns gives the canonical order and labels", {
  root <- local_tracker()
  cfg <- read_config(root)
  expect_identical(step_columns(cfg$routing),
                   c(received = "Data received", lead_qc = "Lead QC", dm_qc = "DM QC", biochem = "BioChem",
                     cioos = "CIOOS", ocads = "OCADS", sdg = "SDG", cchdo = "CCHDO"))
})

test_that("GF Bottle requires Lead QC (Lindsay); GF CTD does not", {
  root <- local_tracker()
  cfg <- read_config(root)
  b <- steps_of("GF", "Bottle", FALSE, cfg)
  expect_true("lead_qc" %in% b$step_id)
  expect_identical(b$owner[b$step_id == "lead_qc"], "lindsay")
  expect_identical(b$kind[b$step_id == "lead_qc"], "qc")
  expect_identical(b$scope[b$step_id == "lead_qc"], "batch")
  expect_identical(b$step_id, c("received", "lead_qc", "dm_qc", "biochem"))
  ctd <- steps_of("GF", "CTD", FALSE, cfg)
  expect_false("lead_qc" %in% ctd$step_id)
  expect_identical(ctd$step_id, c("received", "dm_qc", "biochem", "cioos"))
})
