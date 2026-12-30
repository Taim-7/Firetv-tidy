$ErrorActionPreference='Stop'
$code=[IO.File]::ReadAllText((Join-Path (Split-Path -Parent $PSScriptRoot) 'Windows/ProfileMigration.cs'))
Add-Type -TypeDefinition ($code+@'

public static class DwellProfileMigrationFixture
{
    public static DwellProfileMigration.Outcome MutateDuringCopy(string root, string file)
    {
        return DwellProfileMigration.PrepareCore(root, phase =>
        { if (phase == "copied") File.AppendAllText(file, " external change"); });
    }
    public static DwellProfileMigration.Outcome CollideDuringCopy(string root)
    {
        return DwellProfileMigration.PrepareCore(root, phase =>
        { if (phase == "verified") { Directory.CreateDirectory(Path.Combine(root,"Dwell")); File.WriteAllText(Path.Combine(root,"Dwell","foreign.txt"), "keep foreign"); } });
    }
    public static DwellProfileMigration.Outcome Interrupt(string root)
    {
        return DwellProfileMigration.PrepareCore(root, phase =>
        { if (phase == "copied") throw new IOException("simulated interruption"); });
    }
}
'@)
$script:n=0
function Assert($Condition,[string]$Label) {
    if (-not $Condition) {throw ('FAIL: '+$Label)}
    $script:n++
    Write-Host ('PASS '+$Label)
}
function Expect-Error([scriptblock]$Action,[string]$Pattern) {
    $problem=$null
    try { $null=&$Action } catch { $problem=$_.Exception.GetBaseException().Message }
    Assert ($problem -match $Pattern) ('reject '+$Pattern)
}
function Put([string]$Root,[string]$Path,[string]$Value) {
    $target=Join-Path $Root $Path
    [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))|Out-Null
    [IO.File]::WriteAllText($target,$Value)
    $target
}
function Digest([string]$Root,[string]$Path) { (Get-FileHash -LiteralPath (Join-Path $Root $Path) -Algorithm SHA256).Hash }
$root=Join-Path ([IO.Path]::GetTempPath()) ('dwell-profile-fixtures-'+[guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($root)|Out-Null
try {
    # Fresh profile and later rerun.
    $case=Join-Path $root 'fresh';[IO.Directory]::CreateDirectory($case)|Out-Null
    $fresh=[DwellProfileMigration]::Prepare($case)
    Assert ($fresh.Status -eq 'Fresh' -and $fresh.Files -eq 0 -and $fresh.DataRoot -eq (Join-Path $case 'Dwell')) 'fresh uses Dwell only'
    Assert (-not (Test-Path (Join-Path $case 'FireTV-Tidy'))) 'fresh does not create old folder'
    $null=Put $fresh.DataRoot 'saved-tvs.json' '{"new":1}'
    $again=[DwellProfileMigration]::Prepare($case)
    Assert ($again.Status -eq 'Existing' -and (Get-Content (Join-Path $fresh.DataRoot 'saved-tvs.json') -Raw) -eq '{"new":1}') 'fresh repeated run preserves new data'
    $null=Put $case 'FireTV-Tidy/old.txt' 'older copy used after fresh'
    $warn=[DwellProfileMigration]::Prepare($case)
    Assert ($warn.LegacyChanged -and $warn.Status -eq 'LegacyChanged' -and -not (Test-Path (Join-Path $fresh.DataRoot 'old.txt'))) 'later legacy profile detected without copying'

    # Representative 2.16.13 full data, including Unicode and older unfamiliar files.
    $case=Join-Path $root 'existing';$old=Join-Path $case 'FireTV-Tidy'
    $values=[ordered]@{
        'saved-tvs.json'='{"Schema":1,"Endpoints":[],"LastSelected":""}'
        'network-address.txt'='192.0.2.10'
        'automatic-setup.json'='{"Schema":2,"DnsId":"example","LegacyAutoPaused":false}'
        'feature-choices.json'='{"choices":["a"]}'
        'adb-path-explicit.txt'='Selected by user'
        'adb-path.txt'=(Join-Path $old 'Tools/platform-tools/adb.exe')
        'Tools/platform-tools/adb.exe'='synthetic adb exe'
        'Tools/platform-tools/AdbWinApi.dll'='synthetic vendor 1'
        'Tools/platform-tools/AdbWinUsbApi.dll'='synthetic vendor 2'
        'Tools/scrcpy/scrcpy.exe'='synthetic scrcpy'
        'Private-apps/supplied.apk'='private sample only'
        'Downloads/pinned.apk'='synthetic downloaded'
        'Backups/TV/changes.json'='{"Kind":"Change","Identity":{"Id":"fictional"}}'
        'Backups/TV/maintenance.json'='{"Kind":"Maintenance","Identity":{"Id":"fictional"}}'
        'Backups/TV/setup.json'='{"Kind":"Setup","Identity":{"Id":"fictional"}}'
        'Install-receipts/receipt.json'='{"BeforeApk":"historical"}'
        'Uninstall-receipts/receipt.json'='{"Status":"Done"}'
        'Projectivy-APK-backups/before.apk'='old apk bytes'
        'Projectivy-replacements/record.json'='{"Status":"Prepared","HomeRecord":"original"}'
        'Requested-apps/labels.json'='{"info":"fictional"}'
        'Diagnostics/App-setup/test.json'='{"report":"historical"}'
        'startup.log'='old startup log'
        'User files/كتاب.txt'='retained unfamiliar file'
        'User files/zero length'=''
    }
    foreach($entry in $values.GetEnumerator()) { $null=Put $old $entry.Key $entry.Value }
    [IO.Directory]::CreateDirectory((Join-Path $old 'User files/empty folder'))|Out-Null
    $null=Put $old 'Runtime/running/asset.ps1' 'temporary'
    $null=Put $old 'Installed/FireTV-Tidy.exe' 'old installed app'
    $null=Put $old 'start-menu-owner' 'legacy ownership'
    $before=@{};foreach($name in $values.Keys){$before[$name]=Digest $old $name}
    $migration=[DwellProfileMigration]::Prepare($case)
    $current=$migration.DataRoot
    Assert ($migration.Status -eq 'Migrated' -and $migration.Files -eq $values.Count -and $migration.LegacyRetained) 'existing profile migrates all data counts'
    foreach($name in $values.Keys) {
        Assert ((Digest $current $name) -eq $before[$name] -and (Digest $old $name) -eq $before[$name]) ('old+new content SHA matches '+$name)
    }
    Assert (Test-Path (Join-Path $current 'User files/empty folder')) 'empty folder retained'
    foreach($name in 'Runtime','Installed','start-menu-owner'){Assert ((Test-Path (Join-Path $old $name)) -and -not (Test-Path (Join-Path $current $name))) ('exclude derived only '+$name)}
    $source=Join-Path $old 'Tools/platform-tools/adb.exe'
    $target=Join-Path $current 'Tools/platform-tools/adb.exe'
    Assert ([DwellProfileMigration]::ResolveMigratedAdbPath($case,$source) -eq $target) 'saved internal ADB path maps when EXE and both DLLs match'
    $other=Put $case 'external/adb.exe' 'external selected ADB'
    Assert ([DwellProfileMigration]::ResolveMigratedAdbPath($case,$other) -eq $other) 'external ADB preference preserved'
    $bad=Put $case 'FireTV-Tidy-other/Tools/platform-tools/adb.exe' 'lookalike path'
    Assert ([DwellProfileMigration]::ResolveMigratedAdbPath($case,$bad) -eq $bad) 'similar prefix excluded'
    $null=Put $current 'Tools/platform-tools/AdbWinApi.dll' 'changed dll'
    Assert ([DwellProfileMigration]::ResolveMigratedAdbPath($case,$source) -eq $source) 'changed vendor file prevents remap'
    $null=Put $current 'Tools/platform-tools/AdbWinApi.dll' 'synthetic vendor 1'
    $null=Put $current 'feature-choices.json' '{"newer":true}'
    $again=[DwellProfileMigration]::Prepare($case)
    Assert ($again.Status -eq 'Existing' -and -not $again.LegacyChanged -and (Get-Content (Join-Path $current 'feature-choices.json') -Raw) -eq '{"newer":true}') 'rerun never recopies older preferences'
    $null=Put $old 'startup.log' 'old startup alone'
    Assert (([DwellProfileMigration]::Prepare($case)).Status -eq 'Existing') 'old startup log alone is not divergence'
    $null=Put $old 'feature-choices.json' '{"changed by rollback":1}'
    Assert (([DwellProfileMigration]::Prepare($case)).Status -eq 'LegacyChanged') 'old rollback preference change detected'
    Assert ((Get-Content (Join-Path $current 'feature-choices.json') -Raw) -eq '{"newer":true}') 'rollback divergence preserves new preference too'

    $case=Join-Path $root 'collision'
    $null=Put $case 'FireTV-Tidy/settings.json' 'old settings'
    $null=Put $case 'Dwell/settings.json' 'foreign settings'
    Expect-Error {[DwellProfileMigration]::Prepare($case)} 'not a verified app profile'
    Assert ((Get-Content (Join-Path $case 'Dwell/settings.json') -Raw) -eq 'foreign settings') 'existing unrelated destination unchanged'
    Assert ((Get-Content (Join-Path $case 'FireTV-Tidy/settings.json') -Raw) -eq 'old settings') 'source unchanged on collision'

    $case=Join-Path $root 'reserved'
    $null=Put $case 'FireTV-Tidy/.dwell-profile-v1' 'unrelated original'
    Expect-Error {[DwellProfileMigration]::Prepare($case)} 'reserved Dwell migration file'
    Assert (-not (Test-Path (Join-Path $case 'Dwell'))) 'reserved name no active migration'

    $case=Join-Path $root 'file-collision'
    $null=Put $case 'Dwell' 'unrelated file'
    Expect-Error {[DwellProfileMigration]::Prepare($case)} 'file already uses'

    $case=Join-Path $root 'invalid-marker'
    $null=Put $case 'Dwell/.dwell-profile-v1' 'corrupt marker'
    Expect-Error {[DwellProfileMigration]::Prepare($case)} 'not recognized'

    $case=Join-Path $root 'interrupt'
    $null=Put $case 'FireTV-Tidy/Backups/changes.json' 'undo kept'
    Expect-Error {[DwellProfileMigrationFixture]::Interrupt($case)} 'simulated interruption'
    Assert (-not (Test-Path (Join-Path $case 'Dwell')) -and (Get-Content (Join-Path $case 'FireTV-Tidy/Backups/changes.json') -Raw) -eq 'undo kept') 'interruption keeps original and does not publish stage'
    Assert (@(Get-ChildItem -LiteralPath $case -Directory -Filter 'Dwell-migration-*').Count -eq 0) 'owned interrupted stage cleaned'
    Assert (([DwellProfileMigration]::Prepare($case)).Status -eq 'Migrated') 'retry succeeds after interruption'

    $case=Join-Path $root 'source-race'
    $changed=Put $case 'FireTV-Tidy/settings.json' 'original'
    Expect-Error {[DwellProfileMigrationFixture]::MutateDuringCopy($case,$changed)} 'changed during migration'
    Assert (-not (Test-Path (Join-Path $case 'Dwell')) -and (Get-Content $changed -Raw) -eq 'original external change') 'concurrent old edit preserved; no migration partially active'

    $case=Join-Path $root 'commit-race'
    $null=Put $case 'FireTV-Tidy/settings.json' 'original'
    Expect-Error {[DwellProfileMigrationFixture]::CollideDuringCopy($case)} 'appeared during migration'
    Assert ((Get-Content (Join-Path $case 'Dwell/foreign.txt') -Raw) -eq 'keep foreign') 'concurrent Dwell destination preserved'
    Assert ((Get-Content (Join-Path $case 'FireTV-Tidy/settings.json') -Raw) -eq 'original') 'race source preserved too'

    # Linux filesystem supports a symbolic link and case-only collision fixture.
    if (-not $IsWindows) {
        $case=Join-Path $root 'linked'
        $external=Put $case 'outside.txt' 'do not copy'
        [IO.Directory]::CreateDirectory((Join-Path $case 'FireTV-Tidy'))|Out-Null
        New-Item -ItemType SymbolicLink -Path (Join-Path $case 'FireTV-Tidy/linked.txt') -Target $external |Out-Null
        Expect-Error {[DwellProfileMigration]::Prepare($case)} 'linked or redirected'
        Assert (-not (Test-Path (Join-Path $case 'Dwell'))) 'linked file no copied profile'
        $case=Join-Path $root 'linked-dest'
        $null=Put $case 'foreign/keep.txt' 'unrelated'
        New-Item -ItemType SymbolicLink -Path (Join-Path $case 'Dwell') -Target (Join-Path $case 'foreign') |Out-Null
        Expect-Error {[DwellProfileMigration]::Prepare($case)} 'linked or redirected'
        Assert ((Get-Content (Join-Path $case 'foreign/keep.txt') -Raw) -eq 'unrelated') 'linked destination target untouched'
        $case=Join-Path $root 'case-collision'
        $null=Put $case 'FireTV-Tidy/record.json' 'first'
        $null=Put $case 'FireTV-Tidy/RECORD.JSON' 'second'
        Expect-Error {[DwellProfileMigration]::Prepare($case)} 'conflicting file names'
    }
    Write-Host ('Migration fixtures passed: '+$script:n)
}
finally {Remove-Item -LiteralPath $root -Force -Recurse}
