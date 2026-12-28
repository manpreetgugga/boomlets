# Builds the signed release APK (export/Boomlets.apk, for GitHub Releases)
# and app bundle (export/Boomlets.aab, for Google Play).
# Takes the keystore password from keystore.properties, or asks for it once, and passes
# it to Godot only for this run.
# Pass -ApkOnly or -AabOnly to build just one of them.

$godot = 'C:\Users\Manpreet\Downloads\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe'
$project = Split-Path -Parent $PSScriptRoot
$builds = @(
    @{ Preset = 'Android Release'; File = 'export/Boomlets.apk' },
    @{ Preset = 'Android Play'; File = 'export/Boomlets.aab' }
)
if ($args -contains '-ApkOnly') { $builds = @($builds[0]) }
if ($args -contains '-AabOnly') { $builds = @($builds[1]) }

# Firebase and AdMob need Godot's Gradle build template in android/build.
& (Join-Path $PSScriptRoot 'prepare_android_build.ps1')
if ($LASTEXITCODE) { exit 1 }

# Google Play Games: each preset's Play Games project id (export_presets.cfg,
# play_games/app_id; Play Console > Play Games Services > Configuration) goes
# into the build. A malformed id would fail deep inside Gradle, so it stops
# here with the reason; an empty one builds without Play Games.
$section = ''
$names = @{}
$gamesIds = @{}
foreach ($line in Get-Content (Join-Path $project 'export_presets.cfg')) {
    if ($line -match '^\[(preset\.\d+)(\.options)?\]$') { $section = $Matches[1]; continue }
    if ($section -and $line -match '^name="(.*)"$') { $names[$section] = $Matches[1] }
    if ($section -and $line -match '^play_games/app_id="(.*)"$') { $gamesIds[$section] = $Matches[1] }
}
foreach ($b in $builds) {
    $sec = $names.Keys | Where-Object { $names[$_] -eq $b.Preset } | Select-Object -First 1
    $id = if ($sec) { $gamesIds[$sec] } else { '' }
    if (-not $id) {
        Write-Host "Note: '$($b.Preset)' has no Play Games id - it builds without Play Games." -ForegroundColor Yellow
    } elseif ($id -notmatch '^\d{6,20}$') {
        Write-Host "Stopped: '$($b.Preset)' has Play Games id '$id'. It must be the project's number, digits only." -ForegroundColor Red
        exit 1
    } elseif (-not (Test-Path (Join-Path $project 'addons/boomlets_games/bin/boomlets_games.aar'))) {
        Write-Host 'Stopped: the Play Games plugin is missing - run tools/build_games_plugin.ps1 first.' -ForegroundColor Red
        exit 1
    } else {
        Write-Host "'$($b.Preset)': Play Games id $id"
    }
}

# A Windows pop-up asks for the password (typing and pasting both work there,
# unlike some embedded terminals). Pass -Console to be asked in the terminal.
$secure = $null
# keystore.properties in the project folder (git ignores it): the password after
# "password=" is used. Left empty: as below.
$fromFile = $false
$signing = Join-Path $project 'keystore.properties'
if (Test-Path $signing) {
    $line = Get-Content $signing -Encoding UTF8 | Where-Object { $_ -match '^\s*password\s*=' } | Select-Object -First 1
    $typed = "$line" -replace '^\s*password\s*=', ''
    if ($typed.Trim()) {
        $secure = ConvertTo-SecureString $typed.Trim() -AsPlainText -Force
        $fromFile = $true
        Write-Host 'Using the password in keystore.properties.'
    }
    $typed = $null; $line = $null
}
if ($secure) {
} elseif ($args -contains '-Console') {
    $secure = Read-Host -AsSecureString 'Keystore password'
} else {
    $cred = Get-Credential -UserName 'boomlets' -Message 'Boomlets release keystore password'
    $secure = if ($cred) { $cred.Password } else { New-Object System.Security.SecureString }
}
if ($secure.Length -eq 0) {
    Write-Host 'No password typed - nothing was built. Run the script again.' -ForegroundColor Red
    exit 1
}

# Remove previous builds so an old file is never mistaken for a new one.
New-Item -ItemType Directory -Force (Join-Path $project 'export') | Out-Null
foreach ($b in $builds) {
    $out = Join-Path $project $b.File
    Remove-Item $out, "$out.idsig" -ErrorAction SilentlyContinue
}

$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
try {
    $env:GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    foreach ($b in $builds) {
        Write-Host ''
        Write-Host "Building $($b.File)..." -ForegroundColor Cyan
        & $godot --headless --path $project --export-release $b.Preset $b.File
    }
}
finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    Remove-Item Env:GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD -ErrorAction SilentlyContinue
}

Write-Host ''
foreach ($b in $builds) {
    if (Test-Path (Join-Path $project $b.File)) {
        Write-Host "Ready: $($b.File)" -ForegroundColor Green
    } else {
        Write-Host "Failed: $($b.File) - see the messages above." -ForegroundColor Red
    }
}
