# Changelog

## Unreleased

- DAB only. Report per-domain scoring denominators, preserve missing area fractions and expose fixed-mask threshold sensitivity. Reject invalid DAB cutoffs and repeated condition labels. Mark paired comparisons beyond the exact enumeration range as untested.


## 2.3.2 — 2026-09-01

- Scientific-contract hotfix for the IF modality.
- Fixed physical-unit reporting when pixel-size calibration is unavailable:
  pixel-domain measurements (`area_px2`, `puncta_density_per_px2`) remain
  available while `*_um2` / `*_per_um2` metrics are now `NA` in
  `pixel_fallback` mode rather than assuming `1 px = 1 um`. Added
  `scale_mode`, `pixel_size_um`, and `MISSING_PIXEL_SIZE_CALIBRATION`
  provenance.
- Enforced production colocalization QC for channel registration and
  dynamic range before Pearson/Manders interpretation; blocked rows now
  report `NOT_EVALUABLE_LOW_DYNAMIC_RANGE` or
  `NOT_EVALUABLE_REGISTRATION_SUSPECT` and emit `NA` metrics.
- Fixed the cross-correlation registration helper to update only on positive
  normalized correlation, preventing biologically anti-correlated but aligned
  channels from being misclassified as shifted.
- Added deterministic regressions for missing calibration, aligned/low
  colocalization, channel misregistration, low dynamic range, and low pixel
  count. These run locally and in CI on Ubuntu and Windows.
- No DAB analytical behavior change; the full 11-table v2.2.2 compatibility
  contract remains preserved.
- Existing external-validation limitations and `PASS_WITH_WARNINGS` findings
  remain explicitly disclosed.

## 2.3.1 — 2026-08-31

- Canonical stable release following v2.3.0 release-identity correction.
- No analytical behavior change relative to v2.3.0-rc3.
- Internal version metadata normalized to 2.3.1.
- Added tag-to-package-version CI contract.
- Full 11-table DAB compatibility retained.
- External validation metrics unchanged.
- v2.3.0 remains preserved but is withdrawn because its tagged commit
  internally identified as 2.3.0-rc3.

## 2.3.0-rc3 post-release stable-preparation cleanup — 2026-08-29

Non-algorithmic hardening of the validation infrastructure; the frozen analysis core carries no analytical behavior change relative to the `v2.3.0-rc3` tag (differences are limited to non-executable version-neutral header comments).
- Fixed the HPA checkpoint/resume contract: an interrupted-then-resumed run previously dropped the rows checkpointed before the interruption from the final results. Resume now loads and validates previously checkpointed rows (required schema, unique image_ids, manifest membership, numeric sanity), merges them explicitly with newly computed rows in manifest order, refuses duplicate or foreign image_ids instead of silently overwriting, writes checkpoints via temporary-file replacement (atomic on POSIX; on Windows replacement is failure-safe with clean-restart semantics because the remove/rename window is not atomic), and fails the final merge unless the result covers the manifest exactly. Resume additionally requires the checkpoint file itself to be present: a surviving mode marker with a missing checkpoint (the Windows replacement crash window) now restarts cleanly instead of attempting an invalid resume, and no phantom checkpoint is created.
- Extracted the checkpoint semantics into `external_validation/scripts/hpa_checkpoint_helpers.R` and added `tests/verify_hpa_checkpoint_resume.R` (clean run vs interrupted+resumed equality, byte-identical checkpoints, duplicate/foreign-id/malformed/mode-change/incomplete-coverage failure paths), wired into CI.
- Terminology fix: IF fluorescence puncta metrics are labelled "integrated puncta intensity" everywhere (matrix, comprehensive report, checker); "OD" remains reserved for brightfield DAB transmittance-derived metrics. BBBC016 values are unchanged.
- `external_validation/scripts/build_summary_reports.py` is now deterministic: the report date and release milestone come from `external_validation/VALIDATION_METADATA.json` instead of the wall clock; `tests/verify_summary_generator_determinism.py` enforces byte-identical rebuilds and is wired into CI.
- HPA wording calibrated: overall moderate-to-strong ordinal concordance with substantial marker-specific heterogeneity (weak ESR1 result kept visible), no "scale-invariant" over-claim, explicit pixel-fallback and non-diagnostic scoping. Consistency gate now bans the withdrawn over-claims and verifies README release badges match `VERSION`.
- README/README_EN: release badge updated to `v2.3.0-rc3` with a direct tag link, external real-data validation overview added, validation entry points repointed to `RELEASE_STATUS.md` / `EXTERNAL_REALDATA_VALIDATION_REPORT.md` / `EXTERNAL_VALIDATION_MATRIX.csv` with rc1-era gate matrices marked as archived history.
- `CI_PROVENANCE_REPORT.md` and `RELEASE_STATUS.md` updated to the released rc3 provenance (tag commit `b025b380`, exact tag/main CI runs re-verified via the GitHub API); `CITATION.cff` release date corrected to the actual GitHub publish date (2026-08-29).

## 2.3.0-rc3 release candidate — 2026-08-28

- Corrected the BBBC013 external validation to the official plate semantics: the LY294002 positive control is column 1 (80 µM, rows E–H); E12–H12 are no-drug wells and are no longer mislabeled as LY294002 positive controls. Dose units follow the official per-drug platemaps (nM for Wortmannin, µM for LY294002). Both drugs recover the expected cytoplasm-to-nucleus translocation direction (Wortmannin rho = 0.884, LY294002 rho = 0.903; gate PASS).
- Reclassified the BBBC007 zero-overlap and one-nucleus-per-cell results as structural invariants by construction of the mutually exclusive label image, kept separate from the external accuracy metrics (Nucleus F1 = 0.7781, 58.8% boundary within 2 px, median boundary distance 2.73 px; gate unchanged at PASS_WITH_WARNINGS).
- Recalibrated the BBBC016 narrative to a positive dose association (puncta per cell rho = 0.372, integrated intensity rho = 0.625) instead of a strict monotonic-recovery claim; gate unchanged at PASS_WITH_WARNINGS.
- HPA DAB-IHC validation now runs in the pipeline's explicit pixel-fallback mode (`pixel_size_um = NA`) because HPA metadata carries no pixel-size calibration, replacing the unproven 0.5 µm/px assumption; provenance updated to the official CC BY 4.0 license with canonical HPA citation and portal-URL attribution requirements; selection wording changed to deterministic pre-analysis selection without outcome-based cherry-picking; tier concordance framed as qualitative cross-tissue/antibody grading agreement.
- Added `scripts/verify_report_consistency.py`: CI gate that fails when `EXTERNAL_VALIDATION_MATRIX.csv` or `EXTERNAL_REALDATA_VALIDATION_REPORT.md` drift from the underlying result CSVs; both summary artifacts are now generated by `external_validation/scripts/build_summary_reports.py` instead of being hand-filled, and `scripts/build_package_manifest.py` regenerates the release manifest with the verifier's exact exclusion rules.
- Frozen core unchanged: all six core R scripts are byte-identical except the release version constant; DAB backward compatibility against v2.2.2 re-verified at zero deviation (tolerance 1e-6).

## 2.3.0-rc2 release candidate — 2026-08-22

- Guarded IF cytoplasm propagation with a hard `max_cytoplasm_expansion_radius = 10 px` cap and a distance-transform cap derived from the closest neighboring nuclear boundary pair, retaining a `cytoplasm_boundary_gap_px = 1` gap so adjacent cell territories can no longer merge.
- Set dense-field nuclear splitting defaults to watershed `tolerance = 1.0`, `ext = 1`, with dense-nuclei refinement enabled by default.
- Rerendered QC Panel F from the labelled cell image instead of a binary re-labelling, preserving one boundary per nucleus and eliminating merged polygons.
- Repaired the release package manifest: removed a stale generated `scripts/__pycache__` entry and hashed the four public demo assets, restoring the static manifest verification on `main`.
- Aligned validation report versioning with the rc lineage (`IF_VALIDATION_REPORT.md` now records rc-level provenance).

## 2.3.0-rc1 release candidate — 2026-08-22

- Promoted dual-modality workflow to Release Candidate (v2.3.0-rc1).
- Formally calibrated BBBC039 instance segmentation benchmark with instance RGB color decoding, deterministic greedy 1-to-1 IoU matching at IoU >= 0.5, and standard 12-column result schema.
- Standardized OME-TIFF metadata workflow support statement and documented known experimental status without blocking core TIFF/ImageJ hyperstack execution.
- Standardized colocalization disclaimer ("colocalization does not establish molecular binding") and puncta counting workflow ("validated synthetic puncta counting workflow").
- Validated cross-platform CI matrix on Ubuntu and Windows with 100% DAB backward compatibility confirmed against clean v2.2.2 baseline.

## 2.3.0-alpha.2 validation hotfix — 2026-08-21

- Recomputed the BBBC039 segmentation benchmark on the official validation
  split, decoding color-coded touching-nucleus instances and using one-to-one
  IoU matching.
- Downgraded OME-TIFF metadata-aware ingestion and packed native-12-bit TIFF to
  experimental status; validated 12-bit detector-range values in a 16-bit
  container instead.
- Added the IF bit-depth/projection contract to the cross-platform CI matrix.
- Reclassified puncta validation as synthetic aggregate-count validation, not
  full object-detector validation.
- Exact `main@ec0902d` Ubuntu/Windows CI, including the IF I/O contract, passed
  in Actions run `32555682952`.
- Final merged `main@ec0902d` rerun passed static, synthetic, and independent
  IF I/O jobs in Actions run `32555682952`.

## 2.3.0-alpha.1 release closeout — 2026-08-20

- Ignored generated IF synthetic-output directories so release staging cannot
  accidentally include rendered results.
- Unified the documented colocalization and puncta metrics with the current
  deterministic regression fixtures.
- Recorded successful Ubuntu/Windows GitHub dual-modality CI for the
  v2.3.0-alpha.1 candidate (Actions run `32331513608`).
- Updated smoke-test and upload instructions to describe the dual-modality
  v2.3.0-alpha.1 package.

## 2.3.0-alpha.1 runtime repair — 2026-08-18

- Fixed ImageJ C/Z page mapping and non-square uncompressed TIFF row
  orientation.
- Added reviewed IF include/exclude polygon masks; public FluorescentCells
  annotation pixels are excluded from segmentation without rewriting the raw
  TIFF.
- Added ROI audit output and neutral-gray exclusion rendering in the IF QC
  overview.
- Fixed optional structural/cytoplasm reference handling and empty-channel
  non-evaluable behavior.
- Re-ran the public FluorescentCells and confocal-series smoke tests and the
  complete dual-modality synthetic regression suite.

## 2.3.0-alpha.1 — 2026-08-17

### Added (Immunofluorescence Quantification Modality)
- **Modality Router**: Unified entry point (`run_quantification.R` / `run_one_click.sh`) that automatically dispatches to `run_ihc_quantification.R` or `run_if_quantification.R` based on manifest `modality`.
- **Multi-channel & Z-Stack IF Reader**: Full support for single-plane, multi-channel composite, and Z-stack TIFF/OME-TIFF formats (`X x Y`, `X x Y x C`, `X x Y x Z`, `X x Y x C x Z`). Supports max, mean, and sum projections.
- **Dynamic Range Preservation**: Preserves native 8/12/16/32-bit linear intensities with automated saturation fraction and dynamic range quality control flags (`HIGH_SATURATION`, `LOW_DYNAMIC_RANGE`).
- **Four-Compartment IF Quantification**: Outputs linear Mean Fluorescence Intensity (MFI), median intensity, integrated fluorescence intensity, and positive area fractions across `GLOBAL`, `NUCLEUS`, `CYTOPLASM`, and `EXTRACELLULAR` domains.
- **Single-Cell Scoring**: Measures cell-level nuclear MFI, cytoplasmic MFI, whole-cell MFI, and nuclear-to-cytoplasmic (N/C) ratios.
- **Dual-Channel Colocalization**: Optional module computing Pearson's correlation coefficient ($r$) and Manders' overlap coefficients ($M_1, M_2$) with spatial association disclaimer.
- **Puncta / Foci Quantification**: Optional Difference of Gaussians (DoG) filter module for counting subcellular foci ($\gamma\text{H2AX}$, LC3, FISH) per cell and per compartment.
- **Standard 8-Panel IF QC Overview**: Generates composite, raw channel, background-corrected, nuclear mask, cell propagation, positivity mask, and 4-compartment overlays.
- **Dual-Modality Synthetic Test Fixtures**: Direction-validated synthetic IF fixtures, colocalization fixtures, and puncta detection fixtures.

### Maintained (100% Backward Compatibility)
- **DAB-IHC v2.2.2 Workflow**: Preserved completely untouched with exact numerical match ($0.000000\text{e}+00$ difference against baseline v2.2.2 results).
- **Strict Modality Isolation**: Zero cross-pollution of DAB OD/H-score terminology into IF tables.

### Documentation Suite
- Added `docs/immunofluorescence_methodology.md`, `docs/if_input_guide.md`, `docs/if_channel_mapping.md`, `docs/if_segmentation_guide.md`, `docs/if_colocalization_guide.md`, `docs/if_puncta_guide.md`, `docs/if_qc_guide.md`, and `docs/if_validation_datasets.md`.
- Added configuration and manifest templates in `references/templates/`.

## v2.2.2 CI hotfix 3 — 2026-08-05

- Expose the repository-local `Rlib` to subsequent Windows R sessions in GitHub Actions.
- Invoke Linux launch scripts through `bash` so CI does not depend on a Windows-preserved executable bit.
- Make release-manifest verification robust to Git LF/CRLF normalization while keeping binary files byte-exact.
- No IHC quantification formulas, thresholds, segmentation rules, or result schemas were changed.


## 2.2.2 — 2026-08-05

### Fixed

- Removed working-directory and locally patched absolute-path assumptions from tests and entry points.
- Added portable handling for Windows drive paths, UNC paths, Unix/macOS paths, tilde expansion, relative paths, spaces, and repository execution from arbitrary directories.
- Made the plot-contract caption test robust to automatic line wrapping.
- Replaced the unqualified `copy()` call in the plot test with `data.table::copy()`.

### Public-release hygiene

- Removed embedded private specimen-token examples from committed preflight code.
- Restricted public images to approved synthetic directories and added filename, path, raw-image, large-file, and optional private-token checks.
- Added `.private_tokens.example`, `.gitattributes`, `PUBLIC_RELEASE_AUDIT.md`, and stricter `.gitignore` rules.
- Converted documentation examples to repository-relative paths.
- Retained runtime evidence only as an aggregate, de-identified software-validation summary.

### Release status

- Static validation: PASS.
- Public-release preflight: PASS.
- Package manifest verification: PASS.
- GitHub Actions Windows/Linux synthetic validation: pending upload.

## 2.2.2 — 2026-08-05

### Fixed

- Fixed publication y-axes at 0–100% for fraction metrics and 0–300 for H-scores.
- Corrected `n=1` captions so they report observed values and do not claim an SE.
- Strengthened subtitle/caption wrapping and plot margins to prevent clipping.
- Corrected release documentation to incorporate the completed v2.2 real-image and synthetic runtime evidence.

### Added

- Optional `_zoomed` data-scaled QC figures without replacing fixed-scale main figures.
- Eight-panel QC overview with OD display ranges, a thresholded DAB-positive mask, analysis/exclusion panel, and physical-scale/pixel-fallback note.
- DAB-positive binary mask output.
- Figure-manifest fields for axis range, biological-unit counts, repeated-unit counts, and error-bar status.
- Dedicated plot-contract test.
- GitHub CI for Windows/Linux, MIT license, citation metadata, contribution/security files, privacy preflight, release checklist, and a direct-dependency renv baseline.

### Release status

- v2.2 runtime baseline: PASS with documented limitations.
- v2.2.2 static and privacy checks: PASS.
- v2.2.2 synthetic retest: required before stable tag.

## 2.2.0 — 2026-08-05

### Added

- Four explicit measurement domains inside every analyzed ROI: global tissue, nucleus, cytoplasm, and extracellular tissue.
- Separate nuclear, cytoplasmic, and whole-cell intensity classes and H-scores.
- Pixel-level positive area, positive mean OD, and integrated OD for all four spatial domains.
- H-DAB reconstruction, six-panel image QC, RGB/H-DAB domain overlays, binary masks, fixed semantic colors, and a QC color-legend table.
- Per-ROI RGB, H-DAB, and color-overlay evidence crops plus RGB/H-DAB overview proofs.
- Four automatic main figures with neutral summary bars, biological-unit points, repeated-unit connecting lines, conditional error bars, source CSV files, and a figure manifest.
- `ihc_primary_domain_summary_long.csv`, `ihc_design_summary.csv`, `ihc_manual_qc_template.csv`, `ihc_metric_dictionary.csv`, and `ihc_qc_color_legend.csv`.
- Explicit low-n paired status: `NOT_EVALUABLE_N_LT_2`.
- Configurable plot summary (`mean`/`median`) and error bars (`se`/`sd`/`iqr`/`none`).
- Non-fatal empty-domain plotting: no finite values produce a labeled placeholder and `plot_status=NO_FINITE_VALUES_PLACEHOLDER` instead of terminating the numeric run.
- Expanded synthetic output verifier for four-domain metrics, QC assets, figures, and paired status.

### Changed

- Global and extracellular main figures use pixel-based DAB burden rather than an inappropriate generic H-score.
- Nuclear and cytoplasmic H-scores are calculated independently of the configured backward-compatible scoring domain.
- Condition order defaults to manifest order when exactly two conditions are present.
- Stain-channel, QC-overview, ROI-triplet, and main-plot generation are enabled by default.
- One-click wrappers accept optional condition order and local R library arguments.
- The interactive annotation tool uses the same fixed semantic colors as downstream QC and requires a reviewer for tumor/stroma/interface labels.
- Local R library paths are passed through input validation, quantification, plotting, and annotation entry points.

### Fixed

- Removed collision-prone `data.table` `..image_id` and `..compartment` lookups from core scripts for compatibility with the tested R 4.5.3/data.table 1.18.2.1 environment.
- Removed project-specific IMM/EMM and plasma-cell assumptions from the generic package.
- Exact sign-flip P values are no longer reported for a single paired biological unit.
- Multi-condition datasets no longer silently select the first two labels for paired-effect calculations.

### Validation status

- Static package validation: PASS.
- v2.1 core runtime was previously exercised under R 4.5.3 + EBImage 4.52.0 on real and synthetic images.
- v2.2 requires a fresh runtime smoke test because it adds new QC rendering, domain-specific metrics, and automatic figures.

## 2.1.0 — 2026-08-05

- Rebuilt the original project-specific workflow as a generic whole-tissue-first IHC quantification framework.
