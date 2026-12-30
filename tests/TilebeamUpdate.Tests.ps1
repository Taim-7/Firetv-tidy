# Run the actual package installer and package-state parser against read/write fixtures.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
. (Join-Path $root 'App/Engine.ps1')
. (Join-Path $root 'App/Launchers.ps1')
$script:count=0
function Check([bool]$v,[string]$m) {if(-not $v){throw $m};$script:count++}
function Refuse([scriptblock]$b,[string]$m) {try { & $b | Out-Null } catch {Check ($_.Exception.Message -like "*$m*") ("unexpected exception: "+$_.Exception.Message);return};throw "Expected refusal: $m"}
$script:identity=[pscustomobject]@{Id='0123456789abcdef0123456789abcdef';Fingerprint='F';SDK=22}
$scan=[pscustomobject]@{Identity=$script:identity}
$script:Target='test-only'
$script:CancelRequested=$false
$script:version='1.0.0';$script:enabled=0;$script:hidden=$false;$script:suspended=$false
$script:present=$true;$script:second='';$script:countMeta=0;$script:lateChange='';$script:signatureFail=$false;$script:postVersion='1.4.13';$script:writes=@();$script:receipts=@();$script:targetedMode='unsupported';$script:queries=@()
function Assert-PinnedApk($p,$id) {}
function Assert-DeviceReady {}
function Get-DeviceIdentity {return $script:identity}
function Assert-ExpectedDeviceIdentity($id) {if($id.Id -cne $script:identity.Id -or $id.Fingerprint -cne $script:identity.Fingerprint){throw 'Device changed'}}
function Assert-TidyWriteContinue {if($script:CancelRequested){throw 'cancelled'}}
function Write-TidyLog($t) {}
function Set-TidyProgress($s,$i) {}
function Write-AtomicJson($p,$data) {$script:receipts+=@($data.Status)}
function Invoke-TV($cmd,[int]$TimeoutSeconds,[switch]$AllowFailure) {
    $script:queries+=@($cmd)
    $lines=@('Packages:','  Package [android] (root):','    pkgFlags=[ SYSTEM ]','    versionName=5.1','    User 0: installed=true hidden=false enabled=0')
    if($script:present) {
        $lines+=@('  Package [org.firetvtidy.apps] (fixture):','    pkgFlags=[ HAS_CODE ]',('    versionName='+$script:version))
        if($script:second){$lines+='    versionName='+$script:second}
        $lines+='    User 0: installed=true hidden='+$script:hidden.ToString().ToLowerInvariant()+' enabled='+$script:enabled+' suspended='+$script:suspended.ToString().ToLowerInvariant()
    }
    if($cmd -ceq 'pm list packages --user 0 org.firetvtidy.apps') {
        if($script:targetedMode -ceq 'unsupported'){return [pscustomobject]@{Code=1;Out='';Error='unsupported'}}
        $out=if($script:targetedMode -ceq 'ambiguous'){'package:org.firetvtidy.apps.extra'}elseif($script:present){'package:org.firetvtidy.apps'}else{''}
        return [pscustomobject]@{Code=0;Out=$out;Error=''}
    }
    if($cmd -ceq 'dumpsys package org.firetvtidy.apps' -and $script:targetedMode -cne 'unsupported') {
        if($script:targetedMode -ceq 'badMetadata'){return [pscustomobject]@{Code=0;Out='malformed';Error=''}}
        return [pscustomobject]@{Code=0;Out=@('Packages:')+@($lines|Select-Object -Skip 5) -join "`n";Error=''}
    }
    if($cmd -ceq 'pm list packages --user 0') {
        $script:countMeta++
        if($script:lateChange -and $script:countMeta -ge 3) {
            $script:version=$script:lateChange;$script:lateChange=''
        }
        return [pscustomobject]@{Code=0;Out=(@('package:android')+@($(if($script:present){'package:org.firetvtidy.apps'}))) -join "`n";Error=''}
    }
    if($cmd -like 'dumpsys package*'){return [pscustomobject]@{Code=0;Out=$lines -join "`n";Error=''}}
    throw "Unexpected ADB query $cmd"
}
function Invoke-Adb($AdbArguments,[int]$TimeoutSeconds,[switch]$AllowFailure) {
    $script:writes+=,($AdbArguments -join ' ')
    if($script:signatureFail){return [pscustomobject]@{Code=1;Out='Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE]';Error=''}}
    $script:version=$script:postVersion;$script:present=$true
    return [pscustomobject]@{Code=0;Out='Success';Error=''}
}
# Direct state test on a known version, unknown/new/malformed versions, blocked state.
Check ((Get-TidyAppsInstallState $script:identity).State -ceq 'Upgrade') 'valid 1.0.0 upgrade state'
$script:version='1.1.0';Check ((Get-TidyAppsInstallState $script:identity).State -ceq 'Upgrade') 'valid 1.1.0 upgrade state'
$script:version='1.2.0';Check ((Get-TidyAppsInstallState $script:identity).State -ceq 'Upgrade') 'valid 1.2.0 upgrade state'
foreach($old in @('1.2.1','1.2.2','1.3.0','1.3.1','1.4.0','1.4.1','1.4.2','1.4.3','1.4.4','1.4.5','1.4.6','1.4.7','1.4.8','1.4.9','1.4.10','1.4.11','1.4.12')) {$script:version=$old; Check ((Get-TidyAppsInstallState $script:identity).State -ceq 'Upgrade') ('valid '+$old+' upgrade state')}
$script:version='1.4.13';Check ((Get-TidyAppsInstallState $script:identity).State -ceq 'Current') 'valid current state'
foreach ($v in @('1.1.1','2.0.0','1.0','1.0.0-beta')) {
    $script:version=$v;Refuse {Get-TidyAppsInstallState $script:identity} 'unknown or newer'
}
$script:version='';Refuse {Get-TidyAppsInstallState $script:identity} 'unreadable'
$script:version='1.0.0';$script:second='1.0.0';Refuse {Get-TidyAppsInstallState $script:identity} 'unreadable';$script:second=''
$script:hidden=$true;Refuse {Get-TidyAppsInstallState $script:identity} 'hidden';$script:hidden=$false
$script:enabled=3;Refuse {Get-TidyAppsInstallState $script:identity} 'disabled';$script:enabled=0
$script:suspended=$true;Refuse {Get-TidyAppsInstallState $script:identity} 'suspended';$script:suspended=$false
$script:present=$false;Check ((Get-TidyAppsInstallState $script:identity).State -ceq 'Absent') 'absence'
$script:present=$true
$script:countMeta=0;Refuse {Install-KnownLauncher $scan 'projectivy' 'fixture.apk' 'receipt' -UpgradeTidyApps -ExpectedTidyAppsVersion '1.0.0'} 'Only the reviewed Dwell'
$script:version='1.0.0';$script:countMeta=0;Refuse {Install-KnownLauncher $scan 'tidy-apps' 'fixture.apk' 'receipt'} 'appeared after';Check ($script:writes.Count -eq 0) 'unchecked replacement'
$script:version='1.4.13';$script:countMeta=0;Refuse {Install-KnownLauncher $scan 'tidy-apps' 'fixture.apk' 'receipt' -UpgradeTidyApps -ExpectedTidyAppsVersion '1.0.0'} 'no longer installed';Check ($script:writes.Count -eq 0) 'same-version replacement'
$script:version='1.0.0';$script:lateChange='1.1.0';$script:countMeta=0;Refuse {Install-KnownLauncher $scan 'tidy-apps' 'fixture.apk' 'receipt' -UpgradeTidyApps -ExpectedTidyAppsVersion '1.0.0'} 'changed after review';Check ($script:writes.Count -eq 0) 'late switch to different allowed version wrote'
$script:version='1.1.0';$script:countMeta=0;Refuse {Install-KnownLauncher $scan 'tidy-apps' 'fixture.apk' 'receipt' -UpgradeTidyApps -ExpectedTidyAppsVersion '1.0.0'} 'no longer installed';Check ($script:writes.Count -eq 0) 'pre-review version mismatch wrote'
$script:version='1.1.0';$script:lateChange='1.2.0';$script:countMeta=0;Refuse {Install-KnownLauncher $scan 'tidy-apps' 'fixture.apk' 'receipt' -UpgradeTidyApps -ExpectedTidyAppsVersion '1.1.0'} 'changed after review';Check ($script:writes.Count -eq 0) 'late switch to 1.2.0 wrote'
$script:version='1.2.1';$script:lateChange='1.2.2';$script:countMeta=0;Refuse {Install-KnownLauncher $scan 'tidy-apps' 'fixture.apk' 'receipt' -UpgradeTidyApps -ExpectedTidyAppsVersion '1.2.1'} 'changed after review';Check ($script:writes.Count -eq 0) 'late 1.2.2 switch wrote'
$script:version='1.3.0';$script:lateChange='1.3.1';$script:countMeta=0;Refuse {Install-KnownLauncher $scan 'tidy-apps' 'fixture.apk' 'receipt' -UpgradeTidyApps -ExpectedTidyAppsVersion '1.3.0'} 'changed after review';Check ($script:writes.Count -eq 0) 'late 1.3.1 switch wrote'
$script:version='1.3.1';$script:lateChange='1.4.0';$script:countMeta=0;Refuse {Install-KnownLauncher $scan 'tidy-apps' 'fixture.apk' 'receipt' -UpgradeTidyApps -ExpectedTidyAppsVersion '1.3.1'} 'changed after review';Check ($script:writes.Count -eq 0) 'late 1.4.0 switch wrote'
$script:version='1.0.0';$script:lateChange='2.0.0';$script:countMeta=0;Refuse {Install-KnownLauncher $scan 'tidy-apps' 'fixture.apk' 'receipt' -UpgradeTidyApps -ExpectedTidyAppsVersion '1.0.0'} 'unknown or newer';Check ($script:writes.Count -eq 0) 'late version change wrote'
$script:version='1.0.0';$script:signatureFail=$true;$script:countMeta=0;Refuse {Install-KnownLauncher $scan 'tidy-apps' 'fixture.apk' 'receipt' -UpgradeTidyApps -ExpectedTidyAppsVersion '1.0.0'} 'UPDATE_INCOMPATIBLE'
Check ($script:writes.Count -eq 1 -and $script:writes[0] -ceq '-s test-only install -r --user 0 fixture.apk') 'signature failure did more than one in-place attempt'
$script:writes=@();$script:signatureFail=$false;$script:version='1.0.0';$script:countMeta=0;$script:postVersion='1.0.0';Refuse {Install-KnownLauncher $scan 'tidy-apps' 'fixture.apk' 'receipt' -UpgradeTidyApps -ExpectedTidyAppsVersion '1.0.0'} 'could not be verified'
$script:writes=@();$script:version='1.0.0';$script:countMeta=0;$script:postVersion='1.4.13';$null=Install-KnownLauncher $scan 'tidy-apps' 'fixture.apk' 'receipt' -UpgradeTidyApps -ExpectedTidyAppsVersion '1.0.0'
Check ($script:writes.Count -eq 1 -and $script:writes[0] -ceq '-s test-only install -r --user 0 fixture.apk' -and $script:receipts[-1] -eq 'Installed') 'verified update'
$script:writes=@();$script:version='1.1.0';$script:countMeta=0;$script:postVersion='1.4.13';$null=Install-KnownLauncher $scan 'tidy-apps' 'fixture.apk' 'receipt' -UpgradeTidyApps -ExpectedTidyAppsVersion '1.1.0'
Check ($script:writes.Count -eq 1 -and $script:writes[0] -ceq '-s test-only install -r --user 0 fixture.apk' -and $script:receipts[-1] -eq 'Installed') 'verified 1.1.0 upgrade'
$script:writes=@();$script:version='1.2.0';$script:countMeta=0;$script:postVersion='1.4.13';$null=Install-KnownLauncher $scan 'tidy-apps' 'fixture.apk' 'receipt' -UpgradeTidyApps -ExpectedTidyAppsVersion '1.2.0'
Check ($script:writes.Count -eq 1 -and $script:writes[0] -ceq '-s test-only install -r --user 0 fixture.apk' -and $script:receipts[-1] -eq 'Installed') 'verified 1.2.0 upgrade'
foreach($old in @('1.2.1','1.2.2','1.3.0','1.3.1','1.4.0','1.4.1','1.4.2','1.4.3','1.4.4','1.4.5','1.4.6','1.4.7','1.4.8','1.4.9','1.4.10','1.4.11','1.4.12')) {
    $script:writes=@();$script:version=$old;$script:countMeta=0;$script:postVersion='1.4.13';$null=Install-KnownLauncher $scan 'tidy-apps' 'fixture.apk' 'receipt' -UpgradeTidyApps -ExpectedTidyAppsVersion $old
    Check ($script:writes.Count -eq 1 -and $script:writes[0] -ceq '-s test-only install -r --user 0 fixture.apk' -and $script:receipts[-1] -eq 'Installed') ('verified '+$old+' upgrade')
}
$script:present=$false;$script:writes=@();$script:countMeta=0;$null=Install-KnownLauncher $scan 'tidy-apps' 'fixture.apk' 'receipt';Check ($script:writes.Count -eq 1 -and $script:writes[0] -ceq '-s test-only install --user 0 fixture.apk') 'fresh install uses no -r'
$script:writes=@();Refuse {Install-KnownLauncher $scan 'tidy-apps' 'fixture.apk' 'receipt' -ExpectedTidyAppsVersion '1.1.0'} 'only valid for a reviewed update';Check ($script:writes.Count -eq 0) 'expected version without explicit upgrade wrote'
$script:writes=@();Refuse {Install-KnownLauncher $scan 'tidy-apps' 'fixture.apk' 'receipt' -UpgradeTidyApps -ExpectedTidyAppsVersion '1.4.13'} 'Only the reviewed Dwell';Check ($script:writes.Count -eq 0) 'unsupported expected version wrote'
$script:writes=@();Refuse {Install-KnownLauncher $scan 'tidy-apps' 'fixture.apk' 'receipt' -UpgradeTidyApps} 'Only the reviewed Dwell';Check ($script:writes.Count -eq 0) 'no expected version wrote'
$script:CancelRequested=$true;$script:writes=@();Refuse {Install-KnownLauncher $scan 'tidy-apps' 'fixture.apk' 'receipt' -UpgradeTidyApps -ExpectedTidyAppsVersion '1.0.0'} 'cancelled';Check ($script:writes.Count -eq 0) 'cancelled update wrote'
$script:CancelRequested=$false;$script:present=$true;$script:version='1.4.13';$script:targetedMode='supported';$script:queries=@()
Check ((Get-TidyAppsInstallState $script:identity).State -ceq 'Current') 'targeted current read'
Check (($script:queries -join ';') -ceq 'pm list packages --user 0 org.firetvtidy.apps;dumpsys package org.firetvtidy.apps') 'current unnecessarily dumped full inventory'
foreach($mode in @('ambiguous','badMetadata')) {
    $script:targetedMode=$mode;$script:queries=@()
    Check ((Get-TidyAppsInstallState $script:identity).State -ceq 'Current') ('fallback '+$mode)
    Check ($script:queries -contains 'dumpsys package') ('missing complete fallback '+$mode)
}
$script:targetedMode='supported';$script:present=$false;$script:queries=@()
Check ((Get-TidyAppsInstallState $script:identity).State -ceq 'Absent') 'targeted empty requires full absence'
Check ($script:queries -contains 'dumpsys package') 'targeted empty result guessed absence'
"Dwell updater: $script:count checks passed"
