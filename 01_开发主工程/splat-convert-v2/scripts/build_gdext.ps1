param(
    [ValidateSet("template_debug", "template_release")]
    [string]$Target = "template_debug",
    [switch]$ShadersOnly,
    [switch]$Clean
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$GdextDir = Join-Path $Root "gdext"
$ShaderSrcDir = Join-Path $GdextDir "shaders"
$ShaderOutDir = Join-Path $Root "project\bin\shaders"
$FullBuildDir = Join-Path $GdextDir "build-win64-$Target"
$FastBuildDir = Join-Path $GdextDir "build-fast-$Target"

New-Item -ItemType Directory -Force -Path $ShaderOutDir | Out-Null

$glslc = (Get-Command glslc -ErrorAction SilentlyContinue).Source
if (-not $glslc -and $env:VULKAN_SDK) { $glslc = Join-Path $env:VULKAN_SDK "Bin\glslc.exe" }
if (-not $glslc -or -not (Test-Path $glslc)) { throw "glslc not found." }

Write-Host "=== Compiling Vulkan 1.1 SPIR-V Shaders ===" -ForegroundColor Cyan
$shaders = Get-ChildItem $ShaderSrcDir -File | Where-Object { $_.Extension -in ".comp", ".vert", ".frag" }
foreach ($s in $shaders) {
    $outSpv = Join-Path $ShaderOutDir ($s.Name + ".spv")
    & $glslc --target-env=vulkan1.1 $s.FullName -o $outSpv
    if ($LASTEXITCODE -ne 0) { throw "Shader compile failed: $($s.Name)" }
    Write-Host ("  OK  {0} ({1} bytes)" -f $s.Name, (Get-Item $outSpv).Length)
}
if ($ShadersOnly) { exit 0 }

$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$vsPath = (& $vswhere -latest -property installationPath).Trim()
$vcvars = Join-Path $vsPath "VC\Auxiliary\Build\vcvars64.bat"
$cmakeCfg = if ($Target -eq "template_release") { "Release" } else { "RelWithDebInfo" }

$prebuiltLib = Join-Path $FullBuildDir "bin\libgodot-cpp.windows.$Target.x86_64.lib"
if (-not $Clean -and (Test-Path $prebuiltLib)) {
    Write-Host "=== Fast 2s Build (linking prebuilt godot-cpp) ===" -ForegroundColor Cyan
    $ninja = Join-Path $FastBuildDir "build.ninja"
    if (-not (Test-Path $ninja)) {
        $cmd = "`"$vcvars`" >nul && cmake -S `"$GdextDir`" -B `"$FastBuildDir`" -G Ninja -DCMAKE_BUILD_TYPE=$cmakeCfg -DGODOTCPP_TARGET=$Target -DUSE_PREBUILT_GODOTCPP=ON -DPREBUILT_GODOTCPP_DIR=`"$FullBuildDir`" && cmake --build `"$FastBuildDir`" --parallel"
    } else {
        $cmd = "`"$vcvars`" >nul && cmake --build `"$FastBuildDir`" --parallel"
    }
    cmd.exe /c $cmd
} else {
    if ($Clean -and (Test-Path $FullBuildDir)) { Remove-Item -Recurse -Force $FullBuildDir }
    Write-Host "=== Full Build (godot-cpp + splat_core) ===" -ForegroundColor Cyan
    $cmd = "`"$vcvars`" >nul && cmake -S `"$GdextDir`" -B `"$FullBuildDir`" -G Ninja -DCMAKE_BUILD_TYPE=$cmakeCfg -DGODOTCPP_TARGET=$Target && cmake --build `"$FullBuildDir`" --parallel"
    cmd.exe /c $cmd
}
if ($LASTEXITCODE -ne 0) { throw "Build failed ($LASTEXITCODE)" }
Get-ChildItem (Join-Path $Root "project\bin\windows\*.dll") | Select-Object Name, Length | Format-Table -AutoSize
