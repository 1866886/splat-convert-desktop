param(
    [switch]$Bench,
    [string]$GodotConsole = "C:\Tools\godot-4.6.2\Godot_v4.6.2-stable_win64_console.exe"
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$ProjDir = Join-Path $Root "project"

if (-not (Test-Path $GodotConsole)) {
    throw "Godot 4.6.2 console executable not found at: $GodotConsole"
}

Write-Host "`n=== [1/2] Running M0 Core & Safety Suite (Headless, 38 checks) ===" -ForegroundColor Cyan
& $GodotConsole --headless --path $ProjDir --script res://tests/verify_m0_core.gd
if ($LASTEXITCODE -ne 0) { throw "M0 Core Suite FAILED ($LASTEXITCODE)" }

Write-Host "`n=== [2/2] Running Full 3D Editor E2E Suite (Vulkan Forward+, 40 checks) ===" -ForegroundColor Cyan
& $GodotConsole --path $ProjDir --resolution 1520x900 --rendering-driver vulkan res://tests/verify_editor_e2e.tscn
if ($LASTEXITCODE -ne 0) { throw "Editor E2E Suite FAILED ($LASTEXITCODE)" }

if ($Bench) {
    Write-Host "`n=== [Bonus] Running Real Vulkan GPU 14.6M / 34.87M Benchmark Suite ===" -ForegroundColor Cyan
    & $GodotConsole --path $ProjDir --resolution 1520x900 --rendering-driver vulkan res://tests/bench_real_gpu.tscn
    if ($LASTEXITCODE -ne 0) { throw "GPU Benchmark FAILED ($LASTEXITCODE)" }
}

Write-Host "`nALL V2.0 VERIFICATION SUITES PASSED!" -ForegroundColor Green
