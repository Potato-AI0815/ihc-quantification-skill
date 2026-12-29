#!/usr/bin/env Rscript
# Domain-guard regression tests for scripts/ihc_helpers.R.
# Runs without EBImage:  Rscript tests/test_domain_guards.R
#
# Covers the real helper functions:
#   - zero-area / segmentation-failure denominator rules (NA vs 0)
#   - per-domain valid scoring-cell denominators (selected/nuclear/cytoplasm/whole_cell)
#   - multi-field aggregation with unequal valid counts (hand-computed)
#   - DAB threshold validation, boundary semantics, and sensitivity review
#   - condition-order and exact sign-flip test guards

options(stringsAsFactors = FALSE)

script_arg <- grep("^--file=", commandArgs(trailingOnly = FALSE), value = TRUE)
if (length(script_arg) != 1L) stop("Run with Rscript, e.g. Rscript tests/test_domain_guards.R")
test_dir <- dirname(normalizePath(path.expand(sub("^--file=", "", script_arg[[1L]])), mustWork = TRUE))
root_dir <- dirname(test_dir)
# setup-r may reset R_LIBS_USER after the job environment was configured.
local_lib <- file.path(root_dir, "Rlib")
if (dir.exists(local_lib)) .libPaths(c(normalizePath(local_lib), .libPaths()))
source(file.path(root_dir, "scripts", "ihc_helpers.R"))

suppressPackageStartupMessages(library(data.table))

tests_run <- 0L
tests_failed <- 0L
check <- function(label, condition) {
  tests_run <<- tests_run + 1L
  ok <- isTRUE(condition)
  if (ok) {
    cat("PASS:", label, "\n")
  } else {
    tests_failed <<- tests_failed + 1L
    cat("FAIL:", label, "\n")
  }
  invisible(ok)
}
check_equal <- function(label, observed, expected, tolerance = 1e-9) {
  ok <- isTRUE(all.equal(observed, expected, tolerance = tolerance, check.attributes = FALSE))
  if (!ok) {
    cat("  observed:", paste(observed, collapse = ", "), "| expected:", paste(expected, collapse = ", "), "\n")
  }
  check(label, ok)
}
check_error <- function(label, expr) {
  got_error <- tryCatch({
    force(expr)
    FALSE
  }, error = function(e) TRUE)
  check(label, got_error)
}

CLASS_LEVELS <- c("0", "1+", "2+", "3+")
TH <- c(negative = 0.08, weak = 0.18, moderate = 0.35)

# ---------------------------------------------------------------------------
# Synthetic fixtures (plain lists/matrices; no EBImage required)
# ---------------------------------------------------------------------------

# Three cells: cell 1 has no cytoplasm (zero-area domain -> NA),
# cell 2 cytoplasm OD 0.085 (just above the 0.08 negative threshold),
# cell 3 cytoplasm OD 0.01 (negative). Configured scoring domain: cytoplasm.
make_cells_table <- function() {
  data.table(
    cell_id = 1:3,
    nuc_m.cx = c(1, 2, 3),
    nuc_m.cy = c(1, 2, 3),
    local_background_od = c(0.1, 0.1, 0.1),
    nuclear_dab_mean_od = c(0.5, 0.5, 0.5),
    nuclear_intensity_class = factor(c("3+", "3+", "3+"), levels = CLASS_LEVELS),
    nuclear_cell_positive = c(TRUE, TRUE, TRUE),
    cytoplasm_dab_mean_od = c(NA_real_, 0.085, 0.01),
    cytoplasm_intensity_class = factor(c(NA, "1+", "0"), levels = CLASS_LEVELS),
    cytoplasm_cell_positive = c(NA, TRUE, FALSE),
    whole_cell_dab_mean_od = c(0.5, 0.085, 0.01),
    whole_cell_intensity_class = factor(c("3+", "1+", "0"), levels = CLASS_LEVELS),
    whole_cell_positive = c(TRUE, TRUE, FALSE),
    dab_mean_od = c(NA_real_, 0.085, 0.01),
    intensity_class = factor(c(NA, "1+", "0"), levels = CLASS_LEVELS),
    cell_positive = c(NA, TRUE, FALSE)
  )
}

make_fake_result <- function(tissue_mask, dab_od, nuclei_labels, cell_labels, cells, scoring_domain = "cytoplasm") {
  cfg <- ihc_default_config()
  cfg$cell_scoring_domain <- scoring_domain
  list(
    deconv = list(
      tissue_mask = tissue_mask,
      analysis_mask = matrix(TRUE, nrow(tissue_mask), ncol(tissue_mask)),
      dab_od = dab_od
    ),
    nuclei = list(labels = nuclei_labels),
    cell_labels = cell_labels,
    cells = cells,
    config = cfg
  )
}

IMAGE_META <- list(
  image_id = "IMG1", biological_unit_id = "BU1", condition = "control",
  field_id = "F1", batch_id = "B1", marker = "M1", tissue_type = "T1"
)

# 6x6 field with tissue everywhere; three nuclei; cell 1 = nucleus only,
# cell 2 = nucleus + 1 cytoplasm pixel, cell 3 = nucleus + 2 cytoplasm pixels.
# DAB OD: high at (1,1) and (3,3), boundary 0.085 at (2,2), 0.075 at (4,4),
# background 0.01 elsewhere.
make_seg_result <- function() {
  tissue <- matrix(TRUE, 6, 6)
  dab <- matrix(0.01, 6, 6)
  dab[1, 1] <- 0.5
  dab[2, 2] <- 0.085
  dab[3, 3] <- 0.5
  dab[4, 4] <- 0.075
  nuclei <- matrix(0, 6, 6)
  nuclei[1, 1] <- 1
  nuclei[2, 2] <- 2
  nuclei[3, 3] <- 3
  cells_labels <- matrix(0, 6, 6)
  cells_labels[1, 1] <- 1
  cells_labels[2, 2] <- 2
  cells_labels[2, 3] <- 2
  cells_labels[3, 3] <- 3
  cells_labels[3, 4] <- 3
  cells_labels[4, 3] <- 3
  make_fake_result(tissue, dab, nuclei, cells_labels, make_cells_table())
}

# One image-region row with every column aggregate_region_rows() reads.
make_region_row <- function(image_id, overrides = list()) {
  row <- list(
    image_id = image_id,
    marker = "M1", tissue_type = "T1", batch_id = "B1",
    biological_unit_id = "BU1", condition = "control",
    compartment = "global", cell_scoring_domain = "cytoplasm",
    tissue_area_px = 0, tissue_positive_area_px = 0,
    tissue_mean_dab_od = NA_real_, tissue_positive_mean_dab_od = NA_real_, tissue_integrated_dab_od = 0,
    nuclear_area_px = 0, nuclear_positive_area_px = 0,
    nuclear_mean_dab_od = NA_real_, nuclear_positive_mean_dab_od = NA_real_, nuclear_integrated_dab_od = 0,
    cytoplasm_area_px = 0, cytoplasm_positive_area_px = 0,
    cytoplasm_mean_dab_od = NA_real_, cytoplasm_positive_mean_dab_od = NA_real_, cytoplasm_integrated_dab_od = 0,
    extracellular_area_px = 0, extracellular_positive_area_px = 0,
    extracellular_mean_dab_od = NA_real_, extracellular_positive_mean_dab_od = NA_real_, extracellular_integrated_dab_od = 0,
    n_cells = 0L,
    n_cells_selected_valid = 0L, n_cells_nuclear_valid = 0L,
    n_cells_cytoplasm_valid = 0L, n_cells_whole_cell_valid = 0L,
    positive_cell_fraction = NA_real_, h_score = NA_real_,
    mean_cell_dab_od = NA_real_, median_cell_dab_od = NA_real_, mean_local_background_od = NA_real_,
    nuclear_positive_cell_fraction = NA_real_, nuclear_h_score = NA_real_,
    nuclear_mean_cell_dab_od = NA_real_, nuclear_median_cell_dab_od = NA_real_,
    cytoplasm_positive_cell_fraction = NA_real_, cytoplasm_h_score = NA_real_,
    cytoplasm_mean_cell_dab_od = NA_real_, cytoplasm_median_cell_dab_od = NA_real_,
    whole_cell_positive_cell_fraction = NA_real_, whole_cell_h_score = NA_real_,
    whole_cell_mean_cell_dab_od = NA_real_
  )
  for (nm in names(overrides)) row[[nm]] <- overrides[[nm]]
  as.data.table(row)
}

# ---------------------------------------------------------------------------
# A. DAB threshold validation
# ---------------------------------------------------------------------------
cat("== A. threshold validation ==\n")
check("validate_dab_thresholds accepts valid unnamed triple",
      isTRUE(tryCatch({ validate_dab_thresholds(c(0.08, 0.18, 0.35)); TRUE }, error = function(e) FALSE)))
check("validate_dab_thresholds accepts valid named triple",
      isTRUE(tryCatch({ validate_dab_thresholds(TH); TRUE }, error = function(e) FALSE)))
check_error("rejects non-increasing thresholds", validate_dab_thresholds(c(0.18, 0.08, 0.35)))
check_error("rejects equal thresholds", validate_dab_thresholds(c(0.08, 0.08, 0.35)))
check_error("rejects negative threshold", validate_dab_thresholds(c(-0.01, 0.08, 0.35)))
check_error("rejects NA threshold", validate_dab_thresholds(c(NA_real_, 0.18, 0.35)))
check_error("rejects infinite threshold", validate_dab_thresholds(c(0.08, Inf, 0.35)))
check_error("rejects wrong-length thresholds", validate_dab_thresholds(c(0.08, 0.18)))
check_error("rejects named triple missing a level", validate_dab_thresholds(c(negative = 0.08, weak = 0.18)))

cfg0 <- ihc_default_config()
mk_tab <- function(parameter, value) data.table(parameter = parameter, value = value)
check_error("duplicate dab_threshold_* key rejected",
            apply_analysis_parameters(cfg0, mk_tab(c("dab_threshold_negative", "dab_threshold_negative"), c("0.05", "0.06"))))
check_error("unknown dab_threshold_* key rejected",
            apply_analysis_parameters(cfg0, mk_tab("dab_threshold_strong", "0.5")))
check_error("negative dab_threshold_* value rejected",
            apply_analysis_parameters(cfg0, mk_tab("dab_threshold_weak", "-0.1")))
check_error("non-numeric dab_threshold_* value rejected",
            apply_analysis_parameters(cfg0, mk_tab("dab_threshold_weak", "abc")))
check_error("NA dab_threshold_* value rejected",
            apply_analysis_parameters(cfg0, mk_tab("dab_threshold_weak", "NA")))
check_error("override producing non-increasing triple rejected",
            apply_analysis_parameters(cfg0, mk_tab("dab_threshold_weak", "0.5")))
check_error("config table without parameter/value columns rejected",
            apply_analysis_parameters(cfg0, data.table(foo = 1)))
cfg1 <- apply_analysis_parameters(cfg0, mk_tab(
  c("dab_threshold_negative", "dab_threshold_weak", "dab_threshold_moderate"),
  c("0.1", "0.2", "0.4")
))
check_equal("valid threshold override applied",
            unname(cfg1$dab_thresholds[c("negative", "weak", "moderate")]), c(0.1, 0.2, 0.4))
check_equal("caller config not mutated by apply_analysis_parameters",
            unname(cfg0$dab_thresholds[c("negative", "weak", "moderate")]), c(0.08, 0.18, 0.35))
cfg2 <- apply_analysis_parameters(cfg0, mk_tab("threshold_sensitivity_ratios", "0.9;1;1.1"))
check_equal("sensitivity ratios parsed from config", cfg2$threshold_sensitivity_ratios, c(0.9, 1, 1.1))
cfg2b <- apply_analysis_parameters(cfg0, mk_tab("threshold_sensitivity_ratios", "1,0.9,1"))
check_equal("sensitivity ratios sorted and de-duplicated", cfg2b$threshold_sensitivity_ratios, c(0.9, 1))
check_error("non-positive sensitivity ratio rejected",
            apply_analysis_parameters(cfg0, mk_tab("threshold_sensitivity_ratios", "0.9;-1")))
check_error("non-numeric sensitivity ratio rejected",
            apply_analysis_parameters(cfg0, mk_tab("threshold_sensitivity_ratios", "abc")))
cfg3 <- apply_analysis_parameters(cfg0, mk_tab("threshold_sensitivity_ratios", ""))
check("empty sensitivity ratios disable the review", length(cfg3$threshold_sensitivity_ratios) == 0L)
cfg4 <- apply_analysis_parameters(cfg0, mk_tab(c("generate_main_plots", "max_image_pixels"), c("false", "1000")))
check("logical parameter parsed", identical(cfg4$generate_main_plots, FALSE))
check_equal("numeric parameter parsed", cfg4$max_image_pixels, 1000)
cfg5 <- apply_analysis_parameters(cfg0, mk_tab("nonexistent_parameter", "x"))
check("unknown non-threshold parameter still ignored (backward compatible)",
      identical(cfg5$generate_main_plots, cfg0$generate_main_plots))
check_equal("scale_dab_thresholds scales the triple",
            scale_dab_thresholds(TH, 1.1), c(0.088, 0.198, 0.385))
check_error("scale_dab_thresholds rejects zero ratio", scale_dab_thresholds(TH, 0))
check_error("scale_dab_thresholds rejects negative ratio", scale_dab_thresholds(TH, -1))
check_error("scale_dab_thresholds rejects NA ratio", scale_dab_thresholds(TH, NA_real_))

# ---------------------------------------------------------------------------
# B. Threshold boundary semantics of score_cells_at_thresholds()
# ---------------------------------------------------------------------------
cat("== B. threshold boundary semantics ==\n")
s <- score_cells_at_thresholds(c(0.05, 0.08, 0.18, 0.35, 0.50), TH)
check_equal("boundary: valid count", s$n_valid, 5L)
check_equal("boundary: OD == negative threshold is positive", s$positive_cell_fraction, 0.8)
check_equal("boundary: h-score hand calculation", s$h_score, 180)
s2 <- score_cells_at_thresholds(0.0799, TH)
check_equal("just below negative threshold is not positive", s2$positive_cell_fraction, 0)
check_equal("just below negative threshold h-score is 0", s2$h_score, 0)
s3 <- score_cells_at_thresholds(c(0.18, 0.35), TH)
check_equal("OD == weak/moderate thresholds map to 2+/3+", s3$h_score, 250)
check_equal("OD == weak/moderate thresholds are positive", s3$positive_cell_fraction, 1)
s4 <- score_cells_at_thresholds(c(NA_real_, 0.5), TH)
check_equal("NA OD excluded from denominator", s4$n_valid, 1L)
check_equal("NA OD not counted as improper negative", s4$positive_cell_fraction, 1)
check_equal("NA OD excluded from h-score", s4$h_score, 300)
s5 <- score_cells_at_thresholds(c(NA_real_, NA_real_), TH)
check_equal("all-invalid valid count", s5$n_valid, 0L)
check("all-invalid positive fraction is NA", is.na(s5$positive_cell_fraction))
check("all-invalid h-score is NA", is.na(s5$h_score))
s6 <- score_cells_at_thresholds(numeric(), TH)
check("empty input gives NA fraction", is.na(s6$positive_cell_fraction))
check_error("invalid threshold triple rejected", score_cells_at_thresholds(c(0.5), c(0.35, 0.18, 0.08)))

# ---------------------------------------------------------------------------
# C. cell_metrics_for_domain(): per-domain valid denominators
# ---------------------------------------------------------------------------
cat("== C. per-domain valid cell denominators ==\n")
cells <- make_cells_table()
m_cyto <- cell_metrics_for_domain(cells, "cytoplasm")
check_equal("cytoplasm n_cells keeps total meaning", m_cyto$n_cells, 3L)
check_equal("cytoplasm valid count excludes zero-area cell", m_cyto$n_cells_valid, 2L)
check_equal("cytoplasm positive fraction over valid cells only", m_cyto$positive_cell_fraction, 0.5)
check_equal("cytoplasm h-score over valid cells only", m_cyto$h_score, 50)
m_nuc <- cell_metrics_for_domain(cells, "nuclear")
check_equal("nuclear valid count", m_nuc$n_cells_valid, 3L)
check_equal("nuclear positive fraction", m_nuc$positive_cell_fraction, 1)
check_equal("nuclear h-score", m_nuc$h_score, 300)
m_whole <- cell_metrics_for_domain(cells, "whole_cell")
check_equal("whole_cell valid count", m_whole$n_cells_valid, 3L)
check_equal("whole_cell positive fraction", m_whole$positive_cell_fraction, 2 / 3)
check_equal("whole_cell h-score", m_whole$h_score, 400 / 3)
m_sel <- cell_metrics_for_domain(cells, "selected")
check_equal("selected domain mirrors configured domain valid count", m_sel$n_cells_valid, 2L)
check_equal("selected domain positive fraction", m_sel$positive_cell_fraction, 0.5)

# Regression: a zero-area (NA OD) cell must not be counted as negative.
reg_cells <- data.table(
  dab_mean_od = c(NA_real_, 0.5),
  intensity_class = factor(c(NA, "3+"), levels = CLASS_LEVELS),
  cell_positive = c(NA, TRUE),
  local_background_od = c(0.1, 0.1)
)
m_reg <- cell_metrics_for_domain(reg_cells, "selected")
check_equal("regression: NA-OD cell excluded from denominator", m_reg$n_cells_valid, 1L)
check_equal("regression: positive fraction is 1 not 0.5", m_reg$positive_cell_fraction, 1)

# Non-empty domain with no positive cells yields 0, not NA.
neg_cells <- data.table(
  dab_mean_od = c(0.01, 0.02),
  intensity_class = factor(c("0", "0"), levels = CLASS_LEVELS),
  cell_positive = c(FALSE, FALSE),
  local_background_od = c(0.1, 0.1)
)
m_neg <- cell_metrics_for_domain(neg_cells, "selected")
check_equal("non-empty no-positive fraction is 0", m_neg$positive_cell_fraction, 0)
check_equal("non-empty no-positive h-score is 0", m_neg$h_score, 0)

# All-invalid domain yields NA, not 0.
bad_cells <- data.table(
  dab_mean_od = c(NA_real_, NA_real_),
  intensity_class = factor(c(NA, NA), levels = CLASS_LEVELS),
  cell_positive = c(NA, NA),
  local_background_od = c(0.1, 0.1)
)
m_bad <- cell_metrics_for_domain(bad_cells, "selected")
check_equal("all-invalid valid count is 0", m_bad$n_cells_valid, 0L)
check("all-invalid fraction is NA", is.na(m_bad$positive_cell_fraction))
check("all-invalid h-score is NA", is.na(m_bad$h_score))

m_empty <- cell_metrics_for_domain(cells[0], "selected")
check_equal("empty cell table n_cells", m_empty$n_cells, 0L)
check("empty cell table fraction is NA", is.na(m_empty$positive_cell_fraction))

# ---------------------------------------------------------------------------
# D. pixel_metrics(): zero-area NA vs non-empty zero
# ---------------------------------------------------------------------------
cat("== D. pixel-level denominator rules ==\n")
pm_empty <- pixel_metrics(matrix(FALSE, 4, 4), matrix(0.5, 4, 4), 0.08)
check_equal("empty mask area", pm_empty$area_px, 0)
check("empty mask positive fraction is NA", is.na(pm_empty$positive_area_fraction))
pm_zero <- pixel_metrics(matrix(TRUE, 2, 2), matrix(0.01, 2, 2), 0.08)
check_equal("non-empty no-positive fraction is 0", pm_zero$positive_area_fraction, 0)
pm_mix <- pixel_metrics(matrix(TRUE, 2, 2), matrix(c(0.5, 0.01, 0.01, 0.01), 2, 2), 0.08)
check_equal("one positive of four pixels", pm_mix$positive_area_fraction, 0.25)
pm_na <- pixel_metrics(matrix(TRUE, 2, 2), matrix(c(0.5, NA, 0.01, 0.01), 2, 2), 0.08)
check_equal("non-finite OD excluded from area", pm_na$area_px, 3)
check_equal("non-finite OD excluded from fraction", pm_na$positive_area_fraction, 1 / 3)

# ---------------------------------------------------------------------------
# E. summarise_region(): empty tissue, segmentation failure, unequal validity
# ---------------------------------------------------------------------------
cat("== E. region-level denominator rules ==\n")

# E1: empty tissue (no tissue pixels at all).
empty_result <- make_fake_result(
  matrix(FALSE, 4, 4), matrix(0.5, 4, 4),
  matrix(0, 4, 4), matrix(0, 4, 4), make_cells_table()[0]
)
r_empty <- summarise_region(empty_result, matrix(TRUE, 4, 4), IMAGE_META)
check_equal("empty tissue: tissue area 0", r_empty$tissue_area_px, 0)
check("empty tissue: tissue positive fraction NA", is.na(r_empty$tissue_positive_area_fraction))
check("empty tissue: nuclear fraction NA", is.na(r_empty$nuclear_positive_area_fraction))
check("empty tissue: cytoplasm fraction NA", is.na(r_empty$cytoplasm_positive_area_fraction))
check("empty tissue: extracellular fraction NA", is.na(r_empty$extracellular_positive_area_fraction))
check_equal("empty tissue: n_cells 0", r_empty$n_cells, 0L)
check("empty tissue: positive_cell_fraction NA (not 0)", is.na(r_empty$positive_cell_fraction))
check("empty tissue: h_score NA", is.na(r_empty$h_score))
check_equal("empty tissue: selected valid count 0", r_empty$n_cells_selected_valid, 0L)

# E2: tissue present but segmentation failed (no nuclei, no cells).
segfail_result <- make_fake_result(
  matrix(TRUE, 4, 4), matrix(0.5, 4, 4),
  matrix(0, 4, 4), matrix(0, 4, 4), make_cells_table()[0]
)
r_segfail <- summarise_region(segfail_result, matrix(TRUE, 4, 4), IMAGE_META)
check_equal("segmentation failure: tissue fraction computed", r_segfail$tissue_positive_area_fraction, 1)
check_equal("segmentation failure: nuclear area 0", r_segfail$nuclear_area_px, 0)
check("segmentation failure: nuclear fraction NA", is.na(r_segfail$nuclear_positive_area_fraction))
check("segmentation failure: cytoplasm fraction NA", is.na(r_segfail$cytoplasm_positive_area_fraction))
check_equal("segmentation failure: extracellular fraction computed", r_segfail$extracellular_positive_area_fraction, 1)
check_equal("segmentation failure: n_cells 0", r_segfail$n_cells, 0L)
check("segmentation failure: positive_cell_fraction NA (not improper 0)", is.na(r_segfail$positive_cell_fraction))
check("segmentation failure: h_score NA", is.na(r_segfail$h_score))

# E3: segmented field with unequal per-domain valid counts.
seg_result <- make_seg_result()
r_seg <- summarise_region(seg_result, matrix(TRUE, 6, 6), IMAGE_META)
check_equal("E3 tissue area", r_seg$tissue_area_px, 36)
check_equal("E3 tissue positive pixels", r_seg$tissue_positive_area_px, 3)
check_equal("E3 tissue positive fraction", r_seg$tissue_positive_area_fraction, 3 / 36)
check_equal("E3 nuclear area", r_seg$nuclear_area_px, 3)
check_equal("E3 nuclear pixel fraction", r_seg$nuclear_positive_area_fraction, 1)
check_equal("E3 cytoplasm area", r_seg$cytoplasm_area_px, 3)
check_equal("E3 cytoplasm pixel fraction is 0 (non-empty, no positive)", r_seg$cytoplasm_positive_area_fraction, 0)
check_equal("E3 extracellular area", r_seg$extracellular_area_px, 30)
check_equal("E3 extracellular pixel fraction is 0", r_seg$extracellular_positive_area_fraction, 0)
check_equal("E3 n_cells keeps total meaning", r_seg$n_cells, 3L)
check_equal("E3 selected valid count", r_seg$n_cells_selected_valid, 2L)
check_equal("E3 nuclear valid count", r_seg$n_cells_nuclear_valid, 3L)
check_equal("E3 cytoplasm valid count", r_seg$n_cells_cytoplasm_valid, 2L)
check_equal("E3 whole_cell valid count", r_seg$n_cells_whole_cell_valid, 3L)
check_equal("E3 configured positive fraction over own valid cells", r_seg$positive_cell_fraction, 0.5)
check_equal("E3 configured h-score over own valid cells", r_seg$h_score, 50)
check_equal("E3 nuclear positive fraction", r_seg$nuclear_positive_cell_fraction, 1)
check_equal("E3 nuclear h-score", r_seg$nuclear_h_score, 300)
check_equal("E3 cytoplasm positive fraction", r_seg$cytoplasm_positive_cell_fraction, 0.5)
check_equal("E3 cytoplasm h-score", r_seg$cytoplasm_h_score, 50)
check_equal("E3 whole_cell positive fraction", r_seg$whole_cell_positive_cell_fraction, 2 / 3)
check_equal("E3 whole_cell h-score", r_seg$whole_cell_h_score, 400 / 3)
legacy_cols <- c("n_cells", "positive_cell_fraction", "h_score", "nuclear_h_score",
                 "cytoplasm_h_score", "whole_cell_h_score", "tissue_positive_area_fraction",
                 "extracellular_positive_area_fraction")
check("E3 legacy output columns preserved", all(legacy_cols %in% names(r_seg)))
new_cols <- c("n_cells_selected_valid", "n_cells_nuclear_valid",
              "n_cells_cytoplasm_valid", "n_cells_whole_cell_valid")
check("E3 per-domain valid count columns present", all(new_cols %in% names(r_seg)))

# ---------------------------------------------------------------------------
# F. threshold_sensitivity_region(): ratios 0.9/1/1.1, original unchanged
# ---------------------------------------------------------------------------
cat("== F. threshold sensitivity review ==\n")
thresholds_before <- seg_result$config$dab_thresholds
sens <- threshold_sensitivity_region(seg_result, matrix(TRUE, 6, 6), IMAGE_META, ratios = c(0.9, 1, 1.1))
check_equal("sensitivity row count", nrow(sens), 3L)
check_equal("sensitivity ratios", sens$threshold_ratio, c(0.9, 1, 1.1))
check_equal("sensitivity valid count reported per row", sens$n_cells_valid, c(2L, 2L, 2L))
check_equal("sensitivity n_cells reported per row", sens$n_cells, c(3L, 3L, 3L))
check_equal("ratio 0.9 scales negative threshold", sens$dab_threshold_negative[1], 0.072)
check_equal("ratio 1.1 scales negative threshold", sens$dab_threshold_negative[3], 0.088)
check_equal("ratio 0.9 tissue fraction (0.075 pixel turns positive)", sens$tissue_positive_area_fraction[1], 4 / 36)
check_equal("ratio 1 tissue fraction reproduces primary summary", sens$tissue_positive_area_fraction[2], r_seg$tissue_positive_area_fraction)
check_equal("ratio 1.1 tissue fraction (0.085 pixel turns negative)", sens$tissue_positive_area_fraction[3], 2 / 36)
check_equal("ratio 1 h-score reproduces primary summary", sens$h_score[2], r_seg$h_score)
check_equal("ratio 1 positive fraction reproduces primary summary", sens$positive_cell_fraction[2], r_seg$positive_cell_fraction)
check_equal("ratio 0.9 h-score", sens$h_score[1], 50)
check_equal("ratio 1.1 h-score drops to 0", sens$h_score[3], 0)
check_equal("ratio 1.1 positive fraction drops to 0", sens$positive_cell_fraction[3], 0)
check_equal("ratio 1.1 valid count unchanged (validity is threshold-independent)", sens$n_cells_valid[3], 2L)
check("original config thresholds unchanged by sensitivity review",
      identical(seg_result$config$dab_thresholds, thresholds_before))
check_equal("configured domain recorded", unique(sens$cell_scoring_domain), "cytoplasm")
check_error("sensitivity rejects non-positive ratio",
            threshold_sensitivity_region(seg_result, matrix(TRUE, 6, 6), IMAGE_META, ratios = c(0.9, -1)))
check_error("sensitivity rejects NA ratio",
            threshold_sensitivity_region(seg_result, matrix(TRUE, 6, 6), IMAGE_META, ratios = NA_real_))
check_error("sensitivity rejects zero ratio",
            threshold_sensitivity_region(seg_result, matrix(TRUE, 6, 6), IMAGE_META, ratios = 0))

# Sensitivity on the segmentation-failure fixture: NA metrics, not zeros.
sens_segfail <- threshold_sensitivity_region(segfail_result, matrix(TRUE, 4, 4), IMAGE_META, ratios = c(1))
check_equal("segmentation failure sensitivity: n_cells_valid 0", sens_segfail$n_cells_valid, 0L)
check("segmentation failure sensitivity: h_score NA", is.na(sens_segfail$h_score))
check("segmentation failure sensitivity: positive fraction NA", is.na(sens_segfail$positive_cell_fraction))
check_equal("segmentation failure sensitivity: tissue fraction still computed", sens_segfail$tissue_positive_area_fraction, 1)

# ---------------------------------------------------------------------------
# G. aggregate_region_rows(): multi-field hand calculation, unequal valid n
# ---------------------------------------------------------------------------
cat("== G. multi-field aggregation with unequal valid counts ==\n")
region_rows <- rbindlist(list(
  make_region_row("IMG1", list(
    tissue_area_px = 100, tissue_positive_area_px = 10,
    tissue_mean_dab_od = 0.2, tissue_positive_mean_dab_od = 0.3, tissue_integrated_dab_od = 20,
    nuclear_area_px = 40, nuclear_positive_area_px = 4,
    nuclear_mean_dab_od = 0.2, nuclear_positive_mean_dab_od = 0.3, nuclear_integrated_dab_od = 8,
    cytoplasm_area_px = 30, cytoplasm_positive_area_px = 3,
    cytoplasm_mean_dab_od = 0.15, cytoplasm_positive_mean_dab_od = 0.25, cytoplasm_integrated_dab_od = 4.5,
    extracellular_area_px = 30, extracellular_positive_area_px = 3,
    extracellular_mean_dab_od = 0.1, extracellular_positive_mean_dab_od = 0.2, extracellular_integrated_dab_od = 3,
    n_cells = 10L,
    n_cells_selected_valid = 8L, n_cells_nuclear_valid = 10L,
    n_cells_cytoplasm_valid = 6L, n_cells_whole_cell_valid = 10L,
    positive_cell_fraction = 0.5, h_score = 100,
    mean_cell_dab_od = 0.2, median_cell_dab_od = 0.15, mean_local_background_od = 0.05,
    nuclear_positive_cell_fraction = 0.4, nuclear_h_score = 200,
    nuclear_mean_cell_dab_od = 0.25, nuclear_median_cell_dab_od = 0.2,
    cytoplasm_positive_cell_fraction = 0.5, cytoplasm_h_score = 150,
    cytoplasm_mean_cell_dab_od = 0.18, cytoplasm_median_cell_dab_od = 0.12,
    whole_cell_positive_cell_fraction = 0.6, whole_cell_h_score = 180,
    whole_cell_mean_cell_dab_od = 0.22
  )),
  make_region_row("IMG2", list(
    n_cells = 5L,
    n_cells_selected_valid = 5L, n_cells_nuclear_valid = 4L,
    n_cells_cytoplasm_valid = 0L, n_cells_whole_cell_valid = 5L,
    positive_cell_fraction = 0.2, h_score = 300,
    mean_cell_dab_od = 0.4, median_cell_dab_od = 0.35, mean_local_background_od = 0.1,
    nuclear_positive_cell_fraction = 0.25, nuclear_h_score = 100,
    nuclear_mean_cell_dab_od = 0.3, nuclear_median_cell_dab_od = 0.25,
    whole_cell_positive_cell_fraction = 0.4, whole_cell_h_score = 240,
    whole_cell_mean_cell_dab_od = 0.35
  ))
))
pooled <- aggregate_region_rows(region_rows)
check_equal("pooled n_images", pooled$n_images, 2L)
check_equal("pooled n_regions", pooled$n_regions, 2L)
check_equal("pooled n_cells keeps total meaning", pooled$n_cells, 15L)
check_equal("pooled selected valid count", pooled$n_cells_selected_valid, 13L)
check_equal("pooled nuclear valid count", pooled$n_cells_nuclear_valid, 14L)
check_equal("pooled cytoplasm valid count", pooled$n_cells_cytoplasm_valid, 6L)
check_equal("pooled whole_cell valid count", pooled$n_cells_whole_cell_valid, 15L)
check_equal("pooled tissue area", pooled$tissue_area_px, 100)
check_equal("pooled tissue fraction pools summed areas (zero-area field contributes nothing)",
            pooled$tissue_positive_area_fraction, 0.1)
check_equal("pooled nuclear pixel fraction", pooled$nuclear_positive_area_fraction, 0.1)
check_equal("pooled cytoplasm pixel fraction", pooled$cytoplasm_positive_area_fraction, 0.1)
check_equal("pooled extracellular pixel fraction", pooled$extracellular_positive_area_fraction, 0.1)
# Hand calculation: (8*0.5 + 5*0.2) / 13 = 5/13; NOT n_cells-weighted (would be 0.4).
check_equal("pooled selected positive fraction weighted by own valid cells",
            pooled$positive_cell_fraction, 5 / 13)
check_equal("pooled selected h-score weighted by own valid cells",
            pooled$h_score, 2300 / 13)
check_equal("pooled nuclear h-score weighted by nuclear valid cells",
            pooled$nuclear_h_score, 2400 / 14)
check_equal("pooled nuclear positive fraction weighted by nuclear valid cells",
            pooled$nuclear_positive_cell_fraction, 5 / 14)
check_equal("pooled cytoplasm h-score ignores zero-valid field",
            pooled$cytoplasm_h_score, 150)
check_equal("pooled cytoplasm positive fraction ignores zero-valid field",
            pooled$cytoplasm_positive_cell_fraction, 0.5)
check_equal("pooled whole_cell h-score weighted by whole_cell valid cells",
            pooled$whole_cell_h_score, 200)
check_equal("pooled whole_cell positive fraction", pooled$whole_cell_positive_cell_fraction, 8 / 15)
check_equal("pooled mean local background still weighted by n_cells",
            pooled$mean_local_background_od, 1 / 15)

# All-zero-area fields: fractions must be NA, not 0.
zero_rows <- rbindlist(list(make_region_row("IMG1"), make_region_row("IMG2")))
pooled_zero <- aggregate_region_rows(zero_rows)
check("all-zero tissue area gives NA fraction", is.na(pooled_zero$tissue_positive_area_fraction))
check("all-zero nuclear area gives NA fraction", is.na(pooled_zero$nuclear_positive_area_fraction))
check("all-zero cytoplasm area gives NA fraction", is.na(pooled_zero$cytoplasm_positive_area_fraction))
check("all-zero extracellular area gives NA fraction", is.na(pooled_zero$extracellular_positive_area_fraction))
check("all-zero valid cells gives NA h-score", is.na(pooled_zero$h_score))
check("all-zero valid cells gives NA positive fraction", is.na(pooled_zero$positive_cell_fraction))
check_equal("all-zero pooled n_cells", pooled_zero$n_cells, 0L)

# ---------------------------------------------------------------------------
# H. condition order and exact sign-flip guards
# ---------------------------------------------------------------------------
cat("== H. condition-order and exact-test guards ==\n")
check_equal("valid condition order accepted",
            parse_condition_order("control,treatment", c("control", "treatment")), c("control", "treatment"))
check_equal("condition order trimmed",
            parse_condition_order(" control , treatment ", c("control", "treatment")), c("control", "treatment"))
check("NULL condition order returns empty", length(parse_condition_order(NULL, c("a", "b"))) == 0L)
check_error("duplicate condition-order values rejected",
            parse_condition_order("control,control", c("control", "treatment")))
check_error("three conditions rejected",
            parse_condition_order("a,b,c", c("a", "b", "c")))
check_error("empty condition rejected",
            parse_condition_order("a,", c("a", "b")))
check_error("absent condition rejected",
            parse_condition_order("a,x", c("a", "b")))
check_equal("status n=1", paired_inferential_status(1L), "NOT_EVALUABLE_N_LT_2")
check_equal("status n=2", paired_inferential_status(2L), "DESCRIPTIVE_EXACT_SIGNFLIP")
check_equal("status n=20 still exact", paired_inferential_status(20L), "DESCRIPTIVE_EXACT_SIGNFLIP")
check_equal("status n=21 descriptive only (not labeled exact)",
            paired_inferential_status(21L), "DESCRIPTIVE_ONLY_N_GT_20")
check_equal("exact p for two identical differences", exact_signflip_p(c(1, 1)), 0.5)
check_equal("exact p for symmetric differences", exact_signflip_p(c(1, -1)), 1)
check("exact p NA for n=1", is.na(exact_signflip_p(c(1))))
check("exact p NA for n=21", is.na(exact_signflip_p(rep(1, 21))))
check("exact p NA when all differences non-finite", is.na(exact_signflip_p(c(NA_real_, NA_real_))))
check_equal("exact p ignores non-finite differences", exact_signflip_p(c(1, 1, NA_real_)), 0.5)

# ---------------------------------------------------------------------------
# I. domain validity QC flags
# ---------------------------------------------------------------------------
cat("== I. domain validity QC flags ==\n")
qc_row <- data.table(
  n_cells = 3L,
  n_cells_selected_valid = 2L, n_cells_nuclear_valid = 3L,
  n_cells_cytoplasm_valid = 0L, n_cells_whole_cell_valid = 3L
)
flags <- domain_validity_qc_flags(qc_row)
check("zero-valid cytoplasm flagged", "NO_VALID_CYTOPLASM_SCORES" %in% flags)
check("valid nuclear domain not flagged", !("NO_VALID_NUCLEAR_SCORES" %in% flags))
check("valid selected domain not flagged", !("NO_VALID_SELECTED_SCORES" %in% flags))
check("valid whole_cell domain not flagged", !("NO_VALID_WHOLE_CELL_SCORES" %in% flags))
qc_row0 <- data.table(
  n_cells = 0L,
  n_cells_selected_valid = 0L, n_cells_nuclear_valid = 0L,
  n_cells_cytoplasm_valid = 0L, n_cells_whole_cell_valid = 0L
)
check("no segmented cells raises no domain flags (LOW_CELL_COUNT covers it)",
      length(domain_validity_qc_flags(qc_row0)) == 0L)
qc_row_full <- data.table(
  n_cells = 5L,
  n_cells_selected_valid = 5L, n_cells_nuclear_valid = 5L,
  n_cells_cytoplasm_valid = 5L, n_cells_whole_cell_valid = 5L
)
check("all-valid domains raise no flags", length(domain_validity_qc_flags(qc_row_full)) == 0L)

# ---------------------------------------------------------------------------
# J. cell-region membership reuses cells_in_region() (analysis-mask guard)
# ---------------------------------------------------------------------------
cat("== J. cell-region membership consistency ==\n")

# 6x6 field, tissue everywhere; the bottom-right 2x2 corner is excluded from
# the analysis mask. Cell 3's nucleus centroid (6,6) sits inside that excluded
# corner, so it must be absent from every region's membership detail and from
# every region summary n_cells. R_MAIN covers the top-left 3x3 corner (cells
# 1 and 2 qualify); R_EXCL covers only the excluded corner (no qualifying
# cell, so it must contribute no rows at all).
mem_cells <- copy(make_cells_table())
mem_cells[, `:=`(nuc_m.cx = c(1, 2, 6), nuc_m.cy = c(1, 2, 6))]
mem_tissue <- matrix(TRUE, 6, 6)
mem_analysis <- matrix(TRUE, 6, 6)
mem_analysis[5:6, 5:6] <- FALSE
mem_dab <- matrix(0.01, 6, 6)
mem_nuclei <- matrix(0, 6, 6)
mem_nuclei[1, 1] <- 1
mem_nuclei[2, 2] <- 2
mem_nuclei[6, 6] <- 3
mem_result <- make_fake_result(mem_tissue, mem_dab, mem_nuclei, mem_nuclei, mem_cells)
mem_result$deconv$analysis_mask <- mem_analysis
mem_roi_main <- matrix(FALSE, 6, 6)
mem_roi_main[1:3, 1:3] <- TRUE
mem_roi_excl <- matrix(FALSE, 6, 6)
mem_roi_excl[5:6, 5:6] <- TRUE
mem_result$roi_masks <- list(regions = list(
  list(roi_id = "R_MAIN", compartment = "tumor", mask = mem_roi_main),
  list(roi_id = "R_EXCL", compartment = "stroma", mask = mem_roi_excl)
))

mem <- build_cell_region_membership(mem_result, "IMG1")
check_equal("membership columns preserved",
            names(mem), c("image_id", "cell_id", "roi_id", "compartment", "inside_region"))
check("membership has no NA cell_id rows", !any(is.na(mem$cell_id)))
check("membership inside_region all TRUE", all(mem$inside_region))
check_equal("GLOBAL membership excludes analysis-mask-excluded centroid",
            sort(mem[roi_id == "GLOBAL"]$cell_id), c(1L, 2L))
check_equal("GLOBAL membership ids match cells_in_region(analysis_mask)",
            sort(mem[roi_id == "GLOBAL"]$cell_id),
            sort(cells_in_region(mem_result, mem_analysis)$cell_id))
check_equal("ROI membership ids match cells_in_region(region mask)",
            sort(mem[roi_id == "R_MAIN"]$cell_id),
            sort(cells_in_region(mem_result, mem_roi_main)$cell_id))
check_equal("R_MAIN membership ids", sort(mem[roi_id == "R_MAIN"]$cell_id), c(1L, 2L))
check_equal("zero-cell ROI writes no rows (no NA placeholder)",
            nrow(mem[roi_id == "R_EXCL"]), 0L)
check("excluded-centroid cell absent from all membership rows", !(3L %in% mem$cell_id))

# Detail row counts must equal the region summary n_cells for the same mask.
mem_global_summary <- summarise_region(mem_result, mem_analysis, IMAGE_META)
mem_main_summary <- summarise_region(mem_result, mem_roi_main, IMAGE_META, roi_id = "R_MAIN", compartment = "tumor")
mem_excl_summary <- summarise_region(mem_result, mem_roi_excl, IMAGE_META, roi_id = "R_EXCL", compartment = "stroma")
check_equal("GLOBAL summary n_cells excludes masked centroid", mem_global_summary$n_cells, 2L)
check_equal("GLOBAL summary n_cells matches membership row count",
            mem_global_summary$n_cells, nrow(mem[roi_id == "GLOBAL"]))
check_equal("R_MAIN summary n_cells matches membership row count",
            mem_main_summary$n_cells, nrow(mem[roi_id == "R_MAIN"]))
check_equal("R_EXCL summary n_cells is zero", mem_excl_summary$n_cells, 0L)
check_equal("R_EXCL summary n_cells matches (zero) membership row count",
            mem_excl_summary$n_cells, nrow(mem[roi_id == "R_EXCL"]))

# Empty cell table: zero rows, schema kept, no fabricated NA row even when
# include regions exist.
mem_empty_result <- make_fake_result(
  matrix(TRUE, 4, 4), matrix(0.5, 4, 4),
  matrix(0, 4, 4), matrix(0, 4, 4), make_cells_table()[0]
)
mem_empty_result$roi_masks <- list(regions = list(
  list(roi_id = "R_ANY", compartment = "custom", mask = matrix(TRUE, 4, 4))
))
mem_empty <- build_cell_region_membership(mem_empty_result, "IMG1")
check_equal("empty cells: membership has zero rows", nrow(mem_empty), 0L)
check_equal("empty cells: membership schema kept",
            names(mem_empty), c("image_id", "cell_id", "roi_id", "compartment", "inside_region"))

# ---------------------------------------------------------------------------
# K. delivered scripts still parse
# ---------------------------------------------------------------------------
cat("== K. script parse checks ==\n")
check("run_ihc_quantification.R parses",
      isTRUE(tryCatch({ invisible(parse(file.path(root_dir, "scripts", "run_ihc_quantification.R"))); TRUE },
                      error = function(e) FALSE)))
check("ihc_helpers.R parses",
      isTRUE(tryCatch({ invisible(parse(file.path(root_dir, "scripts", "ihc_helpers.R"))); TRUE },
                      error = function(e) FALSE)))

# ---------------------------------------------------------------------------
cat(sprintf("\n%d checks run, %d failed\n", tests_run, tests_failed))
if (tests_failed > 0L) {
  quit(status = 1L)
}
cat("ALL DOMAIN GUARD TESTS PASSED\n")
