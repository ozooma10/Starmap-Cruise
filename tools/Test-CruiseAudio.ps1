#requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$HarnessRoot,
    [Parameter(Mandatory)][string]$ExpectedHash,
    [switch]$Interactive,
    [switch]$Engage
)

$ErrorActionPreference = 'Stop'
if (!$Interactive) { throw 'Cruise audio testing requires explicit -Interactive permission on the isolated runner.' }
$project = Split-Path $PSScriptRoot -Parent
$payload = Join-Path $project 'build\audio-verification\live'
. (Join-Path $HarnessRoot 'scripts\Common.ps1')
. (Join-Path $HarnessRoot 'scripts\Environment.ps1')
. (Join-Path $HarnessRoot 'scripts\Reports.ps1')
$script:ArtifactRoot = Join-Path $project 'artifacts\game-tests'
$script:StateRoot = Join-Path $project 'build\audio-session'
$script:FixtureRoot = Join-Path $script:StateRoot 'fixture'
$script:Config.TestProfile = 'OSF Cruise Audio'
$script:ProfileRoot = Join-Path $script:Config.MO2 'profiles\OSF Cruise Audio'
$script:HarnessModName = 'OSF Cruise Audio - Harness'
$script:AutoLoadModName = 'OSF Cruise Audio - Load'
$script:Config.LoadTimeoutSeconds = 80
$target = 'OSF Cruise Audio - Plugin'
$output = 'OSF Cruise Audio - Output'
$lock = $null
$outcome = 'blocked'
$message = 'No measurements'
$code = 2

function Get-CruiseLog {
    Get-Content -LiteralPath (Join-Path $script:Run.logs 'Starmap Cruise.log') -Raw
}

function Save-FlightAudio([string]$Name) {
    $id = Get-ProcessIdentity (Get-OwnedGame)
    $dir = Join-Path $script:Run.path $Name
    $receipt = & "$payload\OSFTestInput.exe" record-audio --pid $id.pid --start-filetime $id.processStartFileTime --path $dir --duration-ms 6000 --background
    if ($LASTEXITCODE -ne 0) { throw "[blocked] Process audio capture failed $receipt" }
    $meta = Read-JsonFile "$dir\recording.json"
    if (!$meta.completed -or $meta.pid -ne $id.pid -or $meta.audio.frames -lt 275000) { throw '[blocked] Incomplete process audio' }
    Copy-Item -LiteralPath "$dir\audio.pcm" -Destination "$dir\stereo-s16le-48000.bin"
    Add-Evidence 'audio' $Name $meta
}

function Invoke-CruiseTrial([int]$Trial, [switch]$Hold) {
    $gesture = if ($Hold) { 'hold' } else { 'tap' }
    $previous = (Get-CruiseLog).Length
    Send-Key 77
    Start-Sleep -Milliseconds 2400
    $log = (Get-CruiseLog).Substring($previous)
    if ($log -notmatch 'map open session=.*shipboard=true.*piloting=true.*in-space=true.*cruise-state=inactive.*accepted=true') {
        throw '[blocked] Expected the pilot seat in space with Cruise inactive'
    }
    if ($Hold -and $log -notmatch 'engage=true') { throw '[blocked] Cruise not ready to engage' }
    # M opens Tau Ceti II. Back once shows the system and enables body selection.
    Send-Key 9
    Start-Sleep -Milliseconds 2000
    # Tau Ceti's planet immediately left of the star is level with map center.
    # Correct relative motion from actual cursor receipts in case of acceleration.
    $dx = -120
    $dy = 0
    foreach ($step in 1..6) {
        $mouse = Invoke-Input move @('--dx', "$dx", '--dy', "$dy")
        Start-Sleep -Milliseconds 650
        $selection = @((Get-CruiseLog).Substring($previous) -split "\r?\n" | Where-Object { $_ -match 'selection session=' } | Select-Object -Last 1)
        if ($selection.Count -and $selection[0] -match 'availability=eligible .*target=0005E09F ') { break }
        $dx = [int](($mouse.clientScreenX + 0.391 * $mouse.clientWidth - $mouse.cursorAfterScreenX) / 3.5)
        $dy = [int](($mouse.clientScreenY + 0.50 * $mouse.clientHeight - $mouse.cursorAfterScreenY) / 3.5)
        if (!$dx -and !$dy) { $dx = 1 }
    }
    if (!$selection.Count -or $selection[0] -notmatch 'availability=eligible .*target=0005E09F ') { throw '[blocked] Could not select Tau Ceti I' }
    if ($Trial -eq 1) { $null = Save-Capture 'target' }
    Add-Evidence 'selection' "$gesture-$Trial" $selection
    $before = (Get-CruiseLog).Length
    if ($Hold) { Send-Key 84 980 } else { Send-Key 84 }
    Start-Sleep -Milliseconds $(if ($Hold) { 7000 } else { 3600 })
    $log = (Get-CruiseLog).Substring($before)
    Assert-Test (([regex]::Matches($log,"accepted map $gesture target=0005E09F ")).Count -eq 1 -and
                 ([regex]::Matches($log,'dispatched stock map close')).Count -eq 1 -and
                 $log -match 'selection session=0 generation=0 availability=hidden' -and
                 $log -notmatch 'timed out|failed') "Cruise $gesture $Trial accepted and closed"
    $state = Get-GameState
    Assert-Test ($state.loaded -and !$state.snapshotStale -and $state.foreground) "Gameplay resumed after Cruise $gesture $Trial" $state
    if ($Hold) {
        Assert-Test ($log -match 'confirmed exact (Autopilot )?course 0005E09F') "Cruise $Trial locked Autopilot"
        if ($Trial -eq 1) { $null = Save-Capture 'engaged' }
        Send-Key 84 980
        Start-Sleep -Seconds 12
    }
}

try {
    $lock = [IO.File]::Open((Join-Path $script:HarnessRoot 'state\runner.lock'),'OpenOrCreate','ReadWrite','None')
    if (@(Get-GameProcess).Count) { throw '[blocked] Existing game session' }
    $runPath = Start-RunArtifacts 'CruiseAudio'
    $script:SaveRoot = Assert-ChildPath (Join-Path $script:GameDocuments 'OSFTestingFixture') (Join-Path $script:GameDocuments ('OSFTestingFixture\' + $script:Run.id))
    $script:Run.saveDirectory = $script:SaveRoot
    $source = Join-Path $script:Config.MO2 ('profiles\' + $script:Config.SourceProfile)
    New-TemporaryMO2Directory profiles $script:ProfileRoot
    foreach ($file in Get-ChildItem -LiteralPath $source -File | Where-Object Extension -in '.ini','.txt') {
        Copy-Item -LiteralPath $file.FullName -Destination $script:ProfileRoot
    }
    $mods = @($output, $target, $script:HarnessModName, $script:AutoLoadModName)
    foreach ($name in $mods) { New-TemporaryMO2Directory mods (Join-Path $script:ModRoot $name) }
    $libraries = @(Get-Content "$source\modlist.txt" | Where-Object {
        $_.StartsWith('+') -and (Test-Path (Join-Path $script:ModRoot ($_.Substring(1)+'\SFSE\Plugins\versionlib-1-16-244-0.bin')))
    })
    if ($libraries.Count -ne 1) { throw '[blocked] Cannot identify Address Library' }
    $entries = @($mods | ForEach-Object { '+' + $_ }) + $libraries
    if (Test-Path "$script:ModRoot\Trainwreck - A Crash Logger") { $entries += '+Trainwreck - A Crash Logger' }
    [IO.File]::WriteAllLines("$script:ProfileRoot\modlist.txt", [string[]]$entries)
    $plugins = @('sfta01','sfta02','sfta03','sfta04','sfta05','sfta06') |
        ForEach-Object { "*$_.esm" }
    [IO.File]::WriteAllLines("$script:ProfileRoot\plugins.txt", [string[]]$plugins)
    $auto = Join-Path $script:ModRoot 'Auto Load'
    if (!(Test-Path $auto)) { $auto = Join-Path $script:ModRoot 'OSF Testing - Auto Load' }
    Copy-Tree $auto (Join-Path $script:ModRoot $script:AutoLoadModName)
    foreach ($name in @($target, $script:HarnessModName)) {
        [IO.Directory]::CreateDirectory("$script:ModRoot\$name\SFSE\Plugins") | Out-Null
    }
    Copy-Item -LiteralPath "$script:HarnessRoot\build\bin\OSFTestHarness.dll" -Destination "$script:ModRoot\$script:HarnessModName\SFSE\Plugins"
    Copy-Item -LiteralPath "$payload\Starmap Cruise.dll" -Destination "$script:ModRoot\$target\SFSE\Plugins"
    $settings = "$script:ProfileRoot\settings.ini"
    Set-IniValue $settings General LocalSaves false
    Set-IniValue $settings General LocalSettings true
    Set-IniValue $settings custom_overwrites ($script:Config.Executable.Replace(' ', '%20')) $output
    $saveRel = [IO.Path]::GetRelativePath($script:GameDocuments,$script:SaveRoot) + '\'
    foreach ($ini in @('StarfieldCustom.ini','Starfield.ini')) {
        Set-IniValue "$script:ProfileRoot\$ini" General sLocalSavePath $saveRel
    }
    foreach ($key in @('bSaveOnPause','bSaveOnTravel','bSaveOnRest','bSaveOnWait')) {
        Set-IniValue "$script:ProfileRoot\StarfieldPrefs.ini" GamePlay $key 0
    }
    # A changing music track masks changes in cockpit ambience.
    Set-IniValue "$script:ProfileRoot\StarfieldPrefs.ini" Audio fAudioVolumeMusic '0.0000'
    Write-JsonFile "$script:SaveRoot\.osf-test-harness.json" @{harnessRoot=$script:HarnessRoot}
    [IO.Directory]::CreateDirectory("$script:FixtureRoot\saves") | Out-Null
    Copy-Item -LiteralPath "$payload\pilot.sfs" -Destination "$script:FixtureRoot\saves"
    Write-JsonFile "$script:FixtureRoot\fixture.json" @{
        files=@(@{name='pilot.sfs';sha256=(Get-FileHash "$payload\pilot.sfs").Hash})
        validated=$false;sourceSave='pilot.sfs'
    }

    $null = Start-TestGame -RequiredTestMods $mods -RefocusAfterLoad
    $module = @((Get-OwnedGame).Modules | Where-Object ModuleName -eq 'Starmap Cruise.dll')
    Assert-Test ($module.Count -eq 1 -and (Get-FileHash -LiteralPath $module[0].FileName).Hash -eq $ExpectedHash) 'Loaded deployed Cruise DLL' $ExpectedHash
    Write-JsonFile "$runPath\cruise-build.json" @{dll=$module[0].FileName;sha256=$ExpectedHash;capture=(Get-FileHash "$payload\OSFTestInput.exe").Hash}
    Start-Sleep -Seconds 6
    $null = Save-Capture 'flight'
    Save-FlightAudio 'baseline'
    foreach ($trial in 1..3) {
        # A second selection of a marked destination clears it, even on hold.
        if ($Engage -and $trial -gt 1) { Invoke-CruiseTrial $trial }
        Invoke-CruiseTrial $trial -Hold:$Engage
        Save-FlightAudio "after-$trial"
        if ($trial -eq 3) { $null = Save-Capture "flight-$trial" }
    }
    $score = & "$PSScriptRoot\Measure-CruiseAudio.ps1" $runPath
    Write-JsonFile "$runPath\volume.json" $score
    Assert-Test $score.passed 'All three cockpit recordings within 1.5 dB of baseline' $score
    $outcome = 'passed'
    $message = if ($Engage) { 'Stable audio after three Cruise and Autopilot cycles.' } else { 'Stable audio after three Starmap Cruise taps.' }
    $code = 0
} catch {
    $message = "$($_.Exception.Message) at $($_.ScriptStackTrace)"
    Write-Warning $message
    if ($message.StartsWith('[failed]')) { $outcome='failed'; $code=1 }
    try { if ($script:Session -and !(Test-Path "$runPath\flight-3.png")) { $null = Save-Capture 'failure' } } catch { Write-Warning $_ }
} finally {
    try {
        if ($script:Session) { Stop-TestGame }
        if ($script:Run) {
            if ($script:Run.ContainsKey('saveDirectory') -and !@(Get-GameProcess).Count) {
                $folder = Assert-ChildPath (Join-Path $script:GameDocuments 'OSFTestingFixture') $script:Run.saveDirectory
                $owner = Read-JsonFile "$folder\.osf-test-harness.json"
                if ($owner -and $owner.harnessRoot -eq $script:HarnessRoot -and
                    (Split-Path $folder -Leaf) -eq $script:Run.id -and !(Test-IsRedirectedPathItem (Get-Item -LiteralPath $folder))) {
                    Remove-Item -LiteralPath $folder -Recurse -Force
                    $script:Run.fixtureRemoved = !(Test-Path -LiteralPath $folder)
                }
            }
            $null = Finish-RunArtifacts $outcome $message
            if (!$script:Run.ContainsKey('temporaryCleanup') -or $script:Run.temporaryCleanup.status -ne 'removed') { $code = 2 }
        }
    } finally { if ($lock) { $lock.Dispose() } }
}
exit $code
