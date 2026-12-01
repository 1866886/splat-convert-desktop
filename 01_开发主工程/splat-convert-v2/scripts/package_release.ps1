param(
    [string]$GodotConsole = "C:\Tools\godot-4.6.2\Godot_v4.6.2-stable_win64_console.exe",
    [string]$Rcedit = "C:\Tools\godot-4.6.2\rcedit-x64.exe",
    [string]$OutDir = "",
    [switch]$RebuildGdext
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$ProjDir = Join-Path $Root "project"
$WorkspaceRoot = Split-Path -Parent (Split-Path -Parent $Root)
if (-not $OutDir) {
    $OutDir = Join-Path $WorkspaceRoot "03_发布成品\Splat-Convert-Studio-V2.0-win-x64"
}
$OutExe = Join-Path $OutDir "Splat-Convert-Studio-V2.0.exe"

if (-not (Test-Path $GodotConsole)) { throw "Godot console binary not found: $GodotConsole" }

if ($RebuildGdext) {
    Write-Host "=== Rebuilding C++ GDExtension (template_release) ===" -ForegroundColor Cyan
    & pwsh -File (Join-Path $PSScriptRoot "build_gdext.ps1") -Target template_release
    if ($LASTEXITCODE -ne 0) { throw "GDExtension build failed" }
}

$relDll = Join-Path $ProjDir "bin\windows\libsplat_core.windows.template_release.x86_64.dll"
if (-not (Test-Path $relDll)) {
    throw "Release GDExtension DLL missing: $relDll (run with -RebuildGdext)"
}

# Ensure Godot editor settings points to rcedit so custom icon + version info embed cleanly before PCK append
$esPath = Join-Path $env:APPDATA "Godot\editor_settings-4.6.tres"
if ((Test-Path $Rcedit) -and (Test-Path $esPath)) {
    $rcNorm = $Rcedit.Replace('\', '/')
    $esText = Get-Content -Path $esPath -Raw -Encoding UTF8
    if ($esText -match 'export/windows/rcedit\s*=') {
        $esText = [regex]::Replace($esText, 'export/windows/rcedit\s*=\s*"[^"]*"', "export/windows/rcedit = `"$rcNorm`"")
    } else {
        $esText = $esText.TrimEnd() + "`nexport/windows/rcedit = `"$rcNorm`"`n"
    }
    Set-Content -Path $esPath -Value $esText -Encoding UTF8 -NoNewline
}

Write-Host "=== Bundling Workbench SVG Icons for PCK Export ===" -ForegroundColor Cyan
$wbIconsDir = Join-Path $ProjDir "assets\icons\workbench"
$svgMap = [ordered]@{}
Get-ChildItem -Path $wbIconsDir -Filter "*.svg" | Sort-Object Name | ForEach-Object {
    $svgMap[$_.BaseName] = (Get-Content -Path $_.FullName -Raw -Encoding UTF8).Trim()
}
$bundlePath = Join-Path $wbIconsDir "icons_bundle.json"
$svgMap | ConvertTo-Json -Compress | Set-Content -Path $bundlePath -Encoding UTF8 -NoNewline
Write-Host ("  OK  Bundled {0} SVG icons -> {1} ({2} bytes)" -f $svgMap.Count, $bundlePath, (Get-Item $bundlePath).Length)

Write-Host "=== Preparing Output Directory: $OutDir ===" -ForegroundColor Cyan
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
# Clean previous exe/pck/dlls without deleting user's portable data/
Get-ChildItem -Path $OutDir -File | Where-Object { $_.Extension -in ".exe", ".pck", ".dll", ".console.exe" } | Remove-Item -Force -ErrorAction SilentlyContinue

Write-Host "=== Refreshing Godot Resource Imports ===" -ForegroundColor Cyan
& $GodotConsole --headless --path $ProjDir --import --quit
if ($LASTEXITCODE -ne 0) { Write-Warning "Import pass returned code $LASTEXITCODE (continuing to export)" }

Write-Host "=== Exporting Standalone Windows x64 Release EXE ===" -ForegroundColor Cyan
& $GodotConsole --headless --path $ProjDir --export-release "Windows Desktop" $OutExe
if ($LASTEXITCODE -ne 0 -or -not (Test-Path $OutExe)) {
    throw "Godot export failed (exit=$LASTEXITCODE)"
}

Write-Host "=== Copying Native Runtime Dependencies & Offline AI Models ===" -ForegroundColor Cyan
$binWin = Join-Path $ProjDir "bin\windows"
foreach ($dll in @("onnxruntime.dll", "onnxruntime_providers_shared.dll")) {
    $src = Join-Path $binWin $dll
    if (Test-Path $src) {
        Copy-Item -Path $src -Destination (Join-Path $OutDir $dll) -Force
    }
}

foreach ($doc in @("LICENSE", "NOTICE", "THIRD_PARTY_LICENSES.md")) {
    $src = Join-Path $Root $doc
    if (Test-Path $src) {
        Copy-Item -Path $src -Destination (Join-Path $OutDir $doc) -Force
    }
}

$wsModels = Join-Path $WorkspaceRoot "05_离线AI模型"
$dstModels = Join-Path $OutDir "models"
if (Test-Path $wsModels) {
    robocopy $wsModels $dstModels /E /R:2 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "robocopy models failed ($LASTEXITCODE)" }
    $global:LASTEXITCODE = 0
}

Write-Host "=== Exported Release Artifact Summary ===" -ForegroundColor Green
$fvi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($OutExe)
Write-Host ("  EXE            : {0}" -f $OutExe)
Write-Host ("  Size           : {0:N2} MB" -f ((Get-Item $OutExe).Length / 1MB))
Write-Host ("  ProductName    : {0}" -f $fvi.ProductName)
Write-Host ("  FileVersion    : {0}" -f $fvi.FileVersion)
Write-Host ("  Description    : {0}" -f $fvi.FileDescription)
Write-Host ("  Copyright      : {0}" -f $fvi.LegalCopyright)
Get-ChildItem -Path $OutDir | Select-Object Name, Length, LastWriteTime | Format-Table -AutoSize

Write-Host "=== Live Packaged EXE Launch Smoke Test ===" -ForegroundColor Cyan
$smokeProc = Start-Process -FilePath $OutExe -ArgumentList "--quit-after", "15" -WorkingDirectory $OutDir -PassThru
$smokeDone = $smokeProc.WaitForExit(15000)
if (-not $smokeDone) {
    Stop-Process -Id $smokeProc.Id -Force -ErrorAction SilentlyContinue
    throw "Packaged EXE hung during launch smoke test!"
}
if ($smokeProc.ExitCode -ne 0) {
    throw ("Packaged EXE crashed during launch smoke test! ExitCode={0}" -f $smokeProc.ExitCode)
}
Write-Host ("  OK  Packaged EXE launched & rendered cleanly (ExitCode=0)") -ForegroundColor Green
