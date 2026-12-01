# Builds the Google Play Games Android plugin (android/games_plugin, Java)
# into addons/boomlets_games/bin/boomlets_games.aar, which the game's
# Android export picks up when a Play Games id is set. The .aar is kept in
# git, so this only needs running after the Java code changes.

$project = Split-Path -Parent $PSScriptRoot
$src = Join-Path $project 'android/games_plugin'
$outDir = Join-Path $project 'addons/boomlets_games/bin'
$out = Join-Path $outDir 'boomlets_games.aar'

# Borrow Gradle from Godot's Android build template.
& (Join-Path $PSScriptRoot 'prepare_android_build.ps1')
if ($LASTEXITCODE) { exit 1 }

$env:JAVA_HOME = 'C:\Users\Manpreet\.jdks\jbr-21.0.11'
$env:ANDROID_HOME = Join-Path $env:LOCALAPPDATA 'Android\Sdk'

& (Join-Path $project 'android/build/gradlew.bat') -p $src assembleRelease --console=plain
if ($LASTEXITCODE) {
    Write-Host 'Plugin build failed - see the messages above.' -ForegroundColor Red
    exit 1
}
New-Item -ItemType Directory -Force $outDir | Out-Null
Copy-Item (Join-Path $src 'build/outputs/aar/boomlets_games-release.aar') $out -Force
Write-Host "Ready: $out" -ForegroundColor Green
