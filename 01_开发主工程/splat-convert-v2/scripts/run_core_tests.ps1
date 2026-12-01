<#
.SYNOPSIS
    Sequential core regression runner for Splat Convert Studio V2.0 on single-GPU Windows hosts.
.DESCRIPTION
    Strictly runs Godot 4.6.2 headless & Vulkan GPU verification suites one by one to avoid
    RTX 4080 VRAM contention, verifies zero lingering processes before/after, and prints a
    clean pass/fail summary table.
.PARAMETER Mode
    Quick : M0 headless core + Workbench 8-items + 3D Editor E2E (~20s)
    Core  : Quick + Main Workbench UI + 5-items Outlier/Align + Module 5 Alignment (~60-90s)
.PARAMETER GodotPath
    Path to Godot 4.6.2 console executable.
#>
[CmdletBinding()]
param(
    [ValidateSet("Quick", "Core")]
    [string]$Mode = "Core",
    [string]$GodotPath = "C:\Tools\godot-4.6.2\Godot_v4.6.2-stable_win64_console.exe"
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $PSScriptRoot
$ProjDir = Join-Path $RepoRoot "project"

if (-not (Test-Path $GodotPath)) {
    throw "Godot console executable not found: $GodotPath"
}
if (-not (Test-Path $ProjDir)) {
    throw "Godot project directory not found: $ProjDir"
}

function Assert-NoLingeringProcesses {
    param([string]$Stage)
    $procs = Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match 'Godot|Splat-Convert' }
    if ($procs) {
        Write-Host "[WARN][$Stage] Found lingering Godot/Splat processes:" -ForegroundColor Yellow
        $procs | Select-Object ProcessName, Id, MainWindowTitle | Format-Table -AutoSize
        if ($Stage -eq "PRE") {
            throw "Please close running Godot / Splat-Convert processes before starting single-GPU regression."
        }
    } else {
        Write-Host "[OK][$Stage] 0 lingering Godot/Splat processes." -ForegroundColor Green
    }
}

Assert-NoLingeringProcesses -Stage "PRE"

$Suites = @(
    @{ Name = "M0 Headless Core";          Args = @("--headless", "--path", $ProjDir, "--script", "res://tests/verify_m0_core.gd") },
    @{ Name = "Workbench 8-Items & Bugs";  Args = @("--path", $ProjDir, "res://tests/verify_8items_polish_and_bugs.tscn") },
    @{ Name = "3D Editor & SAM 2.1 E2E";   Args = @("--path", $ProjDir, "res://tests/verify_editor_e2e.tscn") }
)

if ($Mode -eq "Core") {
    $Suites += @(
        @{ Name = "Main Workbench UI";         Args = @("--path", $ProjDir, "res://tests/verify_main_workbench_ui.tscn") },
        @{ Name = "5-Items Outlier & Align";   Args = @("--path", $ProjDir, "res://tests/verify_5items_outlier_align_ui.tscn") },
        @{ Name = "Module 5 Alignment";        Args = @("--path", $ProjDir, "res://tests/verify_module5_alignment.tscn") }
    )
}

Write-Host ""
Write-Host "=== Splat Convert Studio V2.0 Sequential Regression ($Mode | $($Suites.Count) suites) ===" -ForegroundColor Cyan

$Results = @()
$FailedCount = 0

foreach ($s in $Suites) {
    Write-Host ""
    Write-Host ">>> Running: $($s.Name)" -ForegroundColor Yellow
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    & $GodotPath @($s.Args)
    $code = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    $sw.Stop()

    $status = if ($code -eq 0) { "PASS" } else { "FAIL (exit=$code)" }
    if ($code -ne 0) { $FailedCount++ }
    $Results += [PSCustomObject]@{
        Suite    = $s.Name
        Status   = $status
        Duration = "{0:N1}s" -f $sw.Elapsed.TotalSeconds
    }
    Start-Sleep -Milliseconds 600
}

Write-Host ""
Write-Host "=== Regression Summary ($Mode) ===" -ForegroundColor Cyan
$Results | Format-Table -AutoSize

Assert-NoLingeringProcesses -Stage "POST"

if ($FailedCount -gt 0) {
    Write-Host "RESULT: $FailedCount suite(s) FAILED." -ForegroundColor Red
    exit 1
}

Write-Host "RESULT: ALL $($Suites.Count) suites PASSED." -ForegroundColor Green
exit 0
