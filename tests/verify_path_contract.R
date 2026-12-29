#!/usr/bin/env Rscript
# Offline contract tests for the IHC / IF quantification entry points.
# Run with: Rscript tests/verify_path_contract.R
#
# Coverage:
#   A. cross-platform absolute-path detection
#   B. relative paths containing spaces
#   C. shared modality resolution (resolve_manifest_modality): legacy default,
#      case-insensitive aliases, and explicit stops for mixing (including
#      mixing that only appears after the first 5 rows), unknown markers and
#      partially empty markers
#   D. router end-to-end against pure synthetic runner scripts created in a
#      tempdir subdirectory (no real images are read): dispatch target,
#      argument quoting for paths with spaces, and exit-code propagation
#   E. validate_ihc_inputs.R integration with the same shared modality rule
#
# All fixtures are synthetic files created under tempdir(); no network, no
# user data and no hardcoded host paths are used.

script_arg <- grep("^--file=", commandArgs(trailingOnly = FALSE), value = TRUE)
if (length(script_arg) != 1L) stop("Run this test with Rscript.")
script_dir <- dirname(normalizePath(path.expand(sub("^--file=", "", script_arg[[1L]])), mustWork = TRUE))
root <- dirname(script_dir)
local_lib <- file.path(root, "Rlib")
if (dir.exists(local_lib)) .libPaths(c(normalizePath(local_lib), .libPaths()))
source(file.path(root, "scripts", "path_utils.R"))

rscript_bin <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
if (!file.exists(rscript_bin)) rscript_bin <- "Rscript"

failures <- 0L
check <- function(ok, label) {
  if (isTRUE(ok)) {
    cat("PASS:", label, "\n")
  } else {
    cat("FAIL:", label, "\n")
    failures <<- failures + 1L
  }
}

## A. cross-platform absolute-path detection ---------------------------------
check(is_absolute_path_portable("/tmp/example"), "A1: POSIX absolute path detected")
check(is_absolute_path_portable("C:/example/file.csv"), "A2: Windows drive absolute path detected")
check(is_absolute_path_portable("C:\\example\\file.csv"), "A3: Windows backslash absolute path detected")
check(is_absolute_path_portable("\\\\server\\share\\file.csv"), "A4: UNC path detected")
check(is_absolute_path_portable("~/example/file.csv"), "A5: tilde path detected")
check(!is_absolute_path_portable("relative/path.csv"), "A6: relative path not detected as absolute")

## B. relative paths with spaces ----------------------------------------------
base <- file.path(tempdir(), "ihc path contract with spaces")
dir.create(base, recursive = TRUE, showWarnings = FALSE)
probe <- file.path(base, "probe file.txt")
writeLines("synthetic", probe)
resolved <- resolve_path_portable("probe file.txt", base_dir = base, must_work = TRUE)
check(file.exists(resolved) && identical(basename(resolved), "probe file.txt"),
      "B1: relative path with spaces resolves inside a spaced base dir")

## C. shared modality resolution ----------------------------------------------
mod_dir <- file.path(tempdir(), "modality unit dir with spaces")
dir.create(mod_dir, recursive = TRUE, showWarnings = FALSE)
write_mod_manifest <- function(name, header, rows) {
  path <- file.path(mod_dir, name)
  writeLines(c(header, rows), path)
  path
}
expect_modality <- function(path, expected, label) {
  got <- tryCatch(resolve_manifest_modality(path), error = function(e) paste("ERROR:", conditionMessage(e)))
  check(identical(got, expected), sprintf("%s [got: %s]", label, got))
}
expect_modality_error <- function(path, label, pattern) {
  err <- tryCatch({ resolve_manifest_modality(path); NULL }, error = function(e) e)
  ok <- !is.null(err) && grepl(pattern, conditionMessage(err), ignore.case = TRUE)
  check(ok, label)
  if (!ok) cat("  detail:", if (is.null(err)) "no error raised" else conditionMessage(err), "\n")
}

m_no_col <- write_mod_manifest("no modality column.csv", "image_id,file_path",
                               sprintf("S%d,img%d.png", 1:6, 1:6))
expect_modality(m_no_col, "brightfield_dab", "C1: missing modality column defaults to legacy DAB")

m_dab <- write_mod_manifest("dab aliases.csv", "image_id,modality,file_path",
                            sprintf("S%d,%s,img%d.png", 1:6, c("DAB", "ihc", "Brightfield_DAB", "dab", "IHC", "dab"), 1:6))
expect_modality(m_dab, "brightfield_dab", "C2: DAB aliases accepted case-insensitively")

m_if <- write_mod_manifest("if aliases.csv", "image_id,modality,file_path",
                           sprintf("S%d,%s,img%d.png", 1:6, c("IF", "Immunofluorescence", "if", "IF", "if", "Immunofluorescence"), 1:6))
expect_modality(m_if, "immunofluorescence", "C3: IF aliases accepted case-insensitively")

m_col_case <- write_mod_manifest("column case.csv", "image_id,Modality,file_path",
                                 sprintf("S%d,IF,img%d.png", 1:6, 1:6))
expect_modality(m_col_case, "immunofluorescence", "C4: modality column name matched case-insensitively")

m_padded <- write_mod_manifest("padded values.csv", "image_id,modality,file_path",
                               sprintf("S%d,  IF  ,img%d.png", 1:6, 1:6))
expect_modality(m_padded, "immunofluorescence", "C5: whitespace-padded markers trimmed")

m_dup <- write_mod_manifest("ambiguous.csv", "image_id,modality,Modality,file_path",
                            c("X1,dab,if,a.png"))
expect_modality_error(m_dup, "duplicate modality columns stop", "Duplicate modality")
m_all_empty <- write_mod_manifest("all empty.csv", "image_id,modality,file_path",
                                  sprintf("S%d,,img%d.png", 1:6, 1:6))
expect_modality(m_all_empty, "brightfield_dab", "C6: fully empty modality column defaults to legacy DAB")

m_mix_row6 <- write_mod_manifest("mix after five rows.csv", "image_id,modality,file_path",
                                 c(sprintf("S%d,dab,img%d.png", 1:5, 1:5), "S6,if,img6.png"))
expect_modality_error(m_mix_row6, "C7: mixing that only appears at row 6 stops with an explicit error",
                      "mixes multiple modalities")

m_mix_early <- write_mod_manifest("mix early.csv", "image_id,modality,file_path",
                                  c("S1,dab,img1.png", "S2,if,img2.png", sprintf("S%d,dab,img%d.png", 3:6, 3:6)))
expect_modality_error(m_mix_early, "C8: mixing within the first rows stops with an explicit error",
                      "mixes multiple modalities")

m_unknown <- write_mod_manifest("unknown marker.csv", "image_id,modality,file_path",
                                sprintf("S%d,%s,img%d.png", 1:6, c("dab", "dab", "xyz", "dab", "dab", "dab"), 1:6))
expect_modality_error(m_unknown, "C9: unknown marker stops with an explicit error (never guessed)",
                      "Unknown modality")

m_partial <- write_mod_manifest("partial empty.csv", "image_id,modality,file_path",
                                c("S1,dab,img1.png", "S2,,img2.png", sprintf("S%d,dab,img%d.png", 3:6, 3:6)))
expect_modality_error(m_partial, "C10: partially empty markers stop with an explicit error",
                      "partially empty")

## D. router end-to-end with pure synthetic runners ---------------------------
sandbox <- file.path(tempdir(), "router sandbox with spaces")
dir.create(sandbox, recursive = TRUE, showWarnings = FALSE)
invisible(file.copy(file.path(root, "scripts", "run_quantification.R"), file.path(sandbox, "run_quantification.R"), overwrite = TRUE))
invisible(file.copy(file.path(root, "scripts", "path_utils.R"), file.path(sandbox, "path_utils.R"), overwrite = TRUE))

make_synthetic_runner <- function(path, tag) {
  writeLines(c(
    "#!/usr/bin/env Rscript",
    "# Pure synthetic stand-in for a frozen modality runner: it only records",
    "# which target the router dispatched to and exits with the requested code.",
    "args <- commandArgs(trailingOnly = TRUE)",
    "get_arg <- function(key) {",
    "  hit <- grep(paste0('^--', key, '='), args, value = TRUE)",
    "  if (length(hit)) sub(paste0('^--', key, '='), '', hit[[1L]]) else ''",
    "}",
    "outdir <- get_arg('outdir')",
    "if (!nzchar(outdir)) outdir <- getwd()",
    "dir.create(outdir, recursive = TRUE, showWarnings = FALSE)",
    sprintf("writeLines('%s', file.path(outdir, 'dispatched_marker.txt'))", tag),
    "exit_code <- suppressWarnings(as.integer(get_arg('synth-exit')))",
    "if (is.na(exit_code)) exit_code <- 0L",
    "quit(save = 'no', status = exit_code)"
  ), path)
}
make_synthetic_runner(file.path(sandbox, "run_ihc_quantification.R"), "ihc")
make_synthetic_runner(file.path(sandbox, "run_if_quantification.R"), "if")

manifest_dir <- file.path(sandbox, "manifest dir with spaces")
dir.create(manifest_dir, recursive = TRUE, showWarnings = FALSE)
write_router_manifest <- function(name, modality_values) {
  path <- file.path(manifest_dir, name)
  if (is.null(modality_values)) {
    writeLines(c("image_id,file_path", sprintf("IMG%d,img%d.png", 1:6, 1:6)), path)
  } else {
    n <- length(modality_values)
    writeLines(c("image_id,modality,file_path",
                 sprintf("IMG%d,%s,img%d.png", seq_len(n), modality_values, seq_len(n))), path)
  }
  path
}

run_router <- function(manifest, outdir, extra_args = character()) {
  dir.create(outdir, recursive = TRUE, showWarnings = FALSE)
  args <- c(file.path(sandbox, "run_quantification.R"),
            sprintf("--manifest=%s", manifest),
            sprintf("--outdir=%s", outdir),
            extra_args)
  out <- tryCatch(
    suppressWarnings(system2(rscript_bin, args = shQuote(args), stdout = TRUE, stderr = TRUE)),
    error = function(e) structure(conditionMessage(e), status = 127L)
  )
  status <- attr(out, "status")
  if (is.null(status)) status <- 0L
  marker_path <- file.path(outdir, "dispatched_marker.txt")
  list(status = as.integer(status),
       output = paste(out, collapse = "\n"),
       marker = if (file.exists(marker_path)) paste(readLines(marker_path, warn = FALSE), collapse = "") else NULL)
}

r_legacy <- run_router(write_router_manifest("legacy no modality column.csv", NULL),
                       file.path(sandbox, "out dir legacy"))
check(r_legacy$status == 0L && identical(r_legacy$marker, "ihc"),
      "D1: legacy manifest (no modality column) routes to the IHC runner, exit 0, paths with spaces intact")

r_dab_exit3 <- run_router(write_router_manifest("dab aliases.csv", c("DAB", "ihc", "Brightfield_DAB", "dab", "IHC", "dab")),
                          file.path(sandbox, "out dir dab exit3"),
                          extra_args = "--synth-exit=3")
check(r_dab_exit3$status == 3L && identical(r_dab_exit3$marker, "ihc"),
      sprintf("D2: child exit code 3 propagates through the router (got %s), alias markers route to IHC", r_dab_exit3$status))

r_if <- run_router(write_router_manifest("if manifest.csv", rep(c("IF", "Immunofluorescence"), 3)),
                   file.path(sandbox, "out dir if"))
check(r_if$status == 0L && identical(r_if$marker, "if"),
      "D3: IF manifest routes to the IF runner, exit 0")

r_mix6 <- run_router(write_router_manifest("mix after five rows.csv", c(rep("dab", 5), "if")),
                     file.path(sandbox, "out dir mix6"))
check(r_mix6$status != 0L && is.null(r_mix6$marker) &&
        grepl("mixes multiple modalities", r_mix6$output, ignore.case = TRUE) &&
        !grepl("Routing quantification task", r_mix6$output, fixed = TRUE),
      "D4: mixing that only appears at row 6 stops the router before any runner starts")

r_unknown <- run_router(write_router_manifest("unknown marker.csv", c(rep("dab", 5), "xyz")),
                        file.path(sandbox, "out dir unknown"))
check(r_unknown$status != 0L && is.null(r_unknown$marker) &&
        grepl("Unknown modality", r_unknown$output, ignore.case = TRUE),
      "D5: unknown marker stops the router before any runner starts")

r_partial <- run_router(write_router_manifest("partial empty.csv", c("dab", "", rep("dab", 4))),
                        file.path(sandbox, "out dir partial"))
check(r_partial$status != 0L && is.null(r_partial$marker) &&
        grepl("partially empty", r_partial$output, ignore.case = TRUE),
      "D6: partially empty markers stop the router before any runner starts")

## E. validate_ihc_inputs.R shares the same modality rule ---------------------
if (requireNamespace("data.table", quietly = TRUE)) {
  validate_script <- file.path(root, "scripts", "validate_ihc_inputs.R")
  run_validate <- function(manifest, out) {
    args <- c(validate_script, sprintf("--manifest=%s", manifest), sprintf("--out=%s", out))
    if (dir.exists(local_lib)) args <- c(args, paste0("--local-lib=", local_lib))
    res <- tryCatch(
      suppressWarnings(system2(rscript_bin, args = shQuote(args), stdout = TRUE, stderr = TRUE)),
      error = function(e) structure(conditionMessage(e), status = 127L)
    )
    status <- attr(res, "status")
    if (is.null(status)) status <- 0L
    list(status = as.integer(status), output = paste(res, collapse = "\n"))
  }
  report_has <- function(path, pattern) {
    file.exists(path) && any(grepl(pattern, readLines(path, warn = FALSE), fixed = TRUE))
  }

  vdir <- file.path(sandbox, "validate dir with spaces")
  dir.create(vdir, recursive = TRUE, showWarnings = FALSE)
  img_dir <- file.path(vdir, "dab images")
  dir.create(img_dir, recursive = TRUE, showWarnings = FALSE)

  v_mix <- file.path(vdir, "mixed manifest.csv")
  writeLines(c("image_id,biological_unit_id,condition,field_id,file_path,modality",
               sprintf("V%d,B1,control,1,v%d.png,%s", 1:6, 1:6, c(rep("dab", 5), "if"))), v_mix)
  v_out_mix <- file.path(vdir, "report mixed.tsv")
  rv_mix <- run_validate(v_mix, v_out_mix)
  check(rv_mix$status == 2L, sprintf("E1: validate exits 2 on a mixed-modality manifest (got %s)", rv_mix$status))
  check(report_has(v_out_mix, "INVALID_MODALITY_MARKERS"),
        "E2: validate records INVALID_MODALITY_MARKERS in the report")

  for (i in 1:2) file.create(file.path(img_dir, sprintf("dab%d.png", i)))
  v_dab <- file.path(vdir, "clean dab manifest.csv")
  writeLines(c("image_id,biological_unit_id,condition,field_id,file_path,pixel_size_um",
               sprintf("D%d,B1,control,1,dab images/dab%d.png,0.5", 1:2, 1:2)), v_dab)
  v_out_dab <- file.path(vdir, "report dab.tsv")
  rv_dab <- run_validate(v_dab, v_out_dab)
  check(rv_dab$status == 0L && report_has(v_out_dab, "INPUT_VALIDATION_PASS"),
        sprintf("E3: clean legacy DAB manifest (dummy synthetic images) passes, exit 0 (got %s)", rv_dab$status))

  for (f in c("if_dapi.png", "if_target.png")) file.create(file.path(img_dir, f))
  v_if <- file.path(vdir, "clean if manifest.csv")
  writeLines(c("image_id,biological_unit_id,condition,marker,channel_name,channel_role,file_path,channel_index,modality",
               "I1,B1,control,MarkerA,DAPI,nucleus,dab images/if_dapi.png,1,if",
               "I1,B1,control,MarkerA,Target,target,dab images/if_target.png,2,IF"), v_if)
  v_out_if <- file.path(vdir, "report if.tsv")
  rv_if <- run_validate(v_if, v_out_if)
  check(rv_if$status == 0L && report_has(v_out_if, "INPUT_VALIDATION_PASS"),
        sprintf("E4: clean IF manifest (dummy synthetic images) passes, exit 0 (got %s)", rv_if$status))
} else {
  cat("SKIP: data.table is not available; validate_ihc_inputs.R integration checks skipped.\n")
}

## Summary --------------------------------------------------------------------
if (failures > 0L) {
  cat(sprintf("FAILED: %d check(s) failed.\n", failures))
  quit(save = "no", status = 1L)
}
cat("ALL CHECKS PASSED\n")
