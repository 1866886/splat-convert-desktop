param(
    [string]$Asset = "",
    [string]$Resolution = "1520x900",
    [string]$GodotExe = "C:\Tools\godot-4.6.2\Godot_v4.6.2-stable_win64.exe"
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$ProjDir = Join-Path $Root "project"

if (-not (Test-Path $GodotExe)) {
    throw "Godot 4.6.2 executable not found at: $GodotExe"
}

$argsList = @("--path", $ProjDir, "--resolution", $Resolution, "--rendering-driver", "vulkan")
if ($Asset -and $Asset.Trim().Length -gt 0) {
    $argsList += @("--", "--open=$Asset")
}

Write-Host "Launching Splat Convert Studio V2.0 (Godot 4.6.2 + C++ RenderingDevice)..." -ForegroundColor Cyan
Start-Process -FilePath $GodotExe -ArgumentList $argsList
