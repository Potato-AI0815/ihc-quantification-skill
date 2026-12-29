# Cross-platform path utilities used by command-line entry points.

current_script_path <- function() {
  args <- commandArgs(trailingOnly = FALSE)
  file_arg <- grep("^--file=", args, value = TRUE)
  if (length(file_arg) != 1L) stop("Run this tool with Rscript so --file is available.")
  normalizePath(path.expand(sub("^--file=", "", file_arg[[1L]])), mustWork = TRUE)
}

is_absolute_path_portable <- function(path) {
  path <- as.character(path)
  grepl("^(?:[A-Za-z]:[/\\\\]|[/\\\\]{2}|/|~(?:[/\\\\]|$))", path, perl = TRUE)
}

normalize_path_portable <- function(path, must_work = FALSE, base_dir = getwd()) {
  if (length(path) != 1L || is.na(path) || !nzchar(path)) stop("Path must be one non-empty value.")
  expanded <- path.expand(as.character(path))
  if (!is_absolute_path_portable(expanded)) expanded <- file.path(base_dir, expanded)
  normalizePath(expanded, mustWork = must_work)
}

resolve_path_portable <- function(path, base_dir, must_work = TRUE) {
  normalize_path_portable(path, must_work = must_work, base_dir = base_dir)
}

normalize_optional_dir <- function(path, create = FALSE, base_dir = getwd()) {
  if (is.null(path) || !nzchar(as.character(path))) return(NULL)
  resolved <- normalize_path_portable(path, must_work = FALSE, base_dir = base_dir)
  if (create) dir.create(resolved, recursive = TRUE, showWarnings = FALSE)
  if (!dir.exists(resolved)) return(NULL)
  normalizePath(resolved, mustWork = TRUE)
}

# Explicit modality alias table shared by run_quantification.R and
# validate_ihc_inputs.R. Markers are matched case-insensitively after
# trimming; anything outside this table is rejected, never guessed.
# Extend the table deliberately when a new alias must be supported.
modality_alias_table <- list(
  brightfield_dab = c("brightfield_dab", "dab", "ihc"),
  immunofluorescence = c("immunofluorescence", "if")
)

resolve_manifest_modality <- function(manifest_path) {
  # Read the complete manifest (every row, not a header preview) and resolve
  # the single canonical modality used to route quantification:
  #   - no modality column (matched case-insensitively) -> legacy "brightfield_dab"
  #   - modality column present but every marker empty   -> legacy "brightfield_dab" (with a message)
  #   - partially empty markers                          -> stop with an explicit error
  #   - unknown marker values                            -> stop with an explicit error
  #   - more than one canonical modality across rows     -> stop with an explicit error
  header <- utils::read.csv(manifest_path, nrows = 0L, check.names = FALSE)
  columns <- trimws(names(header))
  if (sum(tolower(columns) == "modality") > 1L)
    stop("Duplicate modality columns in manifest. Provide exactly one.", call. = FALSE)
  column_index <- match("modality", columns)
  if (is.na(column_index)) column_index <- match("modality", tolower(columns))
  if (is.na(column_index)) return("brightfield_dab")
  col_classes <- rep("NULL", length(columns))
  col_classes[[column_index]] <- "character"
  modality_frame <- utils::read.csv(manifest_path, colClasses = col_classes, check.names = FALSE)
  raw_values <- modality_frame[[1L]]
  norm <- tolower(trimws(as.character(raw_values)))
  is_empty <- is.na(norm) | !nzchar(norm)
  if (all(is_empty)) {
    message("resolve_manifest_modality: modality column is present but all markers are empty; using legacy default 'brightfield_dab'.")
    return("brightfield_dab")
  }
  if (any(is_empty)) {
    stop("Manifest modality column is partially empty (rows: ",
         paste(which(is_empty), collapse = ", "),
         "). Every row must carry a modality marker or the column must be removed; refusing to guess.",
         call. = FALSE)
  }
  lookup <- character(0)
  for (canonical in names(modality_alias_table)) {
    for (alias in modality_alias_table[[canonical]]) lookup[[alias]] <- canonical
  }
  canonical <- unname(lookup[norm])
  unknown <- is.na(canonical)
  if (any(unknown)) {
    stop("Unknown modality marker(s) in manifest (rows: ",
         paste(which(unknown), collapse = ", "), "; values: ",
         paste(unique(norm[unknown]), collapse = ", "),
         "). Supported markers (case-insensitive): ",
         paste(sort(names(lookup)), collapse = ", "),
         ". Refusing to guess the modality.", call. = FALSE)
  }
  modalities <- unique(canonical)
  if (length(modalities) > 1L) {
    detail <- vapply(modalities, function(m) {
      paste0(m, " [rows: ", paste(which(canonical == m), collapse = ", "), "]")
    }, character(1))
    stop("Manifest mixes multiple modalities: ", paste(detail, collapse = "; "),
         ". Split the manifest into one file per modality; refusing to route a mixed manifest.",
         call. = FALSE)
  }
  modalities[[1L]]
}
