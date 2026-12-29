param(
  [Parameter(Mandatory=$true)][string]$Manifest,
  [Parameter(Mandatory=$true)][string]$Outdir,
  [string]$Roi = "",
  [string]$Config = "",
  [string]$LocalLib = "",
  [string]$ConditionOrder = "",
  [string]$RscriptPath = ""
)

$ErrorActionPreference = "Stop"
$Root = $PSScriptRoot
if (-not $Root) { $Root = Split-Path -Parent $MyInvocation.MyCommand.Path }
New-Item -ItemType Directory -Force -Path (Join-Path $Outdir "work") | Out-Null

# Optional -RscriptPath points to a specific Rscript.exe or a local R wrapper
# script; when it is omitted the original PATH-resolved "Rscript" is used.
$RscriptCmd = "Rscript"
if ($RscriptPath) {
  if (-not (Test-Path -LiteralPath $RscriptPath -PathType Leaf)) { throw "RscriptPath not found: $RscriptPath" }
  $RscriptCmd = (Resolve-Path -LiteralPath $RscriptPath).Path
}

$validateArgs = @(
  (Join-Path $Root "scripts/validate_ihc_inputs.R"),
  "--manifest=$Manifest",
  "--out=$(Join-Path $Outdir 'work/input_validation.tsv')"
)
if ($Roi) { $validateArgs += "--roi=$Roi" }
if ($LocalLib) { $validateArgs += "--local-lib=$LocalLib" }
& $RscriptCmd @validateArgs
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$runArgs = @(
  (Join-Path $Root "scripts/run_quantification.R"),
  "--manifest=$Manifest",
  "--outdir=$Outdir"
)
if ($Roi) { $runArgs += "--roi=$Roi" }
if ($Config) { $runArgs += "--config=$Config" }
if ($LocalLib) { $runArgs += "--local-lib=$LocalLib" }
if ($ConditionOrder) { $runArgs += "--condition-order=$ConditionOrder" }
& $RscriptCmd @runArgs
exit $LASTEXITCODE
