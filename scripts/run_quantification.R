#!/usr/bin/env Rscript
# run_quantification.R
# Modality Router for the IHC / IF Quantification Skill

options(stringsAsFactors = FALSE, scipen = 999)

parse_cli <- function(x) {
  out <- list()
  for (arg in x) {
    if (!grepl("^--[^=]+=", arg)) stop("Arguments must use --key=value: ", arg)
    pair <- strsplit(sub("^--", "", arg), "=", fixed = TRUE)[[1L]]
    out[[pair[[1L]]]] <- paste(pair[-1L], collapse = "=")
  }
  out
}

raw_args <- commandArgs(trailingOnly = TRUE)
cli <- parse_cli(raw_args)
required_cli <- c("manifest", "outdir")
missing_cli <- required_cli[!required_cli %in% names(cli)]
if (length(missing_cli)) stop("Required arguments missing: ", paste0("--", missing_cli, collapse = ", "))

script_arg <- grep("^--file=", commandArgs(trailingOnly = FALSE), value = TRUE)
if (length(script_arg) != 1L) stop("Run this tool with Rscript.")
script_path <- path.expand(sub("^--file=", "", script_arg[[1L]]))
# The Unix R front-end (scripts/R.sh) encodes spaces in --file= as ~+~ and
# commandArgs() does not decode them. Restore the spaces (fixed mode) before
# normalizePath(), but only when the literal path does not exist, so a real
# file whose name contains ~+~ is preserved untouched.
if (!file.exists(script_path) && grepl("~+~", script_path, fixed = TRUE)) {
  script_path <- gsub("~+~", " ", script_path, fixed = TRUE)
}
script_dir <- dirname(normalizePath(script_path, mustWork = TRUE))
source(file.path(script_dir, "path_utils.R"))

manifest_path <- normalize_path_portable(cli$manifest, must_work = TRUE)

# Read the complete manifest (every row) and resolve the routing modality with
# the same shared rule used by validate_ihc_inputs.R. Missing modality column
# defaults to legacy DAB; mixed, unknown or partially empty markers stop here
# with an explicit error before any algorithm is started.
modality <- resolve_manifest_modality(manifest_path)

cat(sprintf("Routing quantification task to modality handler: [%s]\n", modality))

if (modality == "immunofluorescence") {
  target_script <- file.path(script_dir, "run_if_quantification.R")
} else {
  target_script <- file.path(script_dir, "run_ihc_quantification.R")
}
if (!file.exists(target_script)) stop("Modality runner not found: ", target_script)

# Prefer the Rscript executable of the R session running this router
# (R.home("bin")); fall back to whatever "Rscript" resolves to on PATH.
# system2 quotes the command itself, so the command is passed bare while every
# forwarded argument is shQuote-d to keep paths with spaces intact on both
# Windows and Unix.
rscript_bin <- file.path(R.home("bin"), if (.Platform$OS.type == "windows") "Rscript.exe" else "Rscript")
if (!file.exists(rscript_bin)) rscript_bin <- "Rscript"

# The frozen downstream runners still locate themselves through their own
# --file=, which the Unix R front-end mangles (~+~) when the install directory
# contains spaces. Without touching those runners, work around it here, and
# only on Unix with a spaced script_dir: resolve the path-valued options
# against the caller's cwd, enter script_dir and hand Rscript just the
# basename of the target so the child's --file= stays space-free. Every other
# argument is forwarded unchanged, and shQuote plus the exit code are kept.
# Windows and ordinary Unix installs keep their original behavior.
child_script <- target_script
forward_args <- raw_args
if (.Platform$OS.type == "unix" &&
    (grepl(" ", script_dir, fixed = TRUE) || grepl("~+~", script_dir, fixed = TRUE))) {
  caller_cwd <- getwd()
  for (key in c("manifest", "config", "roi", "outdir", "local-lib")) {
    prefix <- paste0("--", key, "=")
    for (i in which(startsWith(forward_args, prefix))) {
      value <- substring(forward_args[[i]], nchar(prefix) + 1L)
      if (nzchar(value)) {
        expanded <- path.expand(value)
        if (!is_absolute_path_portable(expanded)) {
          forward_args[[i]] <- paste0(prefix, file.path(caller_cwd, expanded))
        }
      }
    }
  }
  setwd(script_dir)
  child_script <- basename(target_script)
}

status <- system2(rscript_bin, args = shQuote(c(child_script, forward_args)), stdout = "", stderr = "")
if (!is.numeric(status) || length(status) != 1L || is.na(status)) status <- 1L
quit(save = "no", status = as.integer(status))
