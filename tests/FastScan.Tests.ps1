#requires -Version 5.1
param([string]$SourceRoot='', [switch]$Baseline)
$ErrorActionPreference='Stop'
$root=if($SourceRoot){$SourceRoot}else{Split-Path -Parent $PSScriptRoot}
. (Join-Path $root 'App/Engine.ps1')
. (Join-Path $root 'App/RequestedApps.ps1')
Import-RequestedApps (Join-Path $root 'App/requested-apps.json')
$script:assertions=0
function Check([bool]$Condition,[string]$Case){if(-not $Condition){throw "FAIL $Case"};$script:assertions++;"PASS $Case"}
$script:counts=@{identity=0;path=0;pathBatch=0;hashBatch=0;hashItems=0;pull=0;query=0}
$script:target='192.0.2.10:5555';$script:fixtureIdentity=[pscustomobject]@{Id=('i'*64);Fingerprint='fictional/android/fixture:11';SDK=30}
$script:apps=@{};$script:launchables=@{};$script:badBatch='';$script:noHash=$false;$script:stopAfterBatch=$false;$script:identityMismatch=$false;$script:huge=$false;$script:slowPull=$true
function Initialize-ApkNameReader {}
function Assert-ExpectedDeviceIdentity($Identity){$script:counts.identity++;Start-Sleep -Milliseconds 6;if($script:identityMismatch){throw 'TV identity changed'};if($Identity.Id -cne $script:fixtureIdentity.Id){throw 'Wrong synthetic TV'}}
function New-FixtureRow([string]$Package,[bool]$Launchable,[string]$Version='1.0',[string]$Label='Sample app'){
    $payload=[string]($Package+'|'+$Version+'|'+$Label);$path='/data/app/'+$Package+'/base.apk'
    $script:apps[$Package]=[pscustomobject]@{Path=$path;Payload=$payload;Digest=(Get-Sha256 $payload)}
    if($Launchable){$script:launchables[$Package]=$true}
    return [pscustomobject]@{Package=$Package;Label=$Package;StateLabel='On';Metadata=[pscustomobject]@{Installed=$true;VersionRead=$true;Version=$Version;CodePath=('/data/app/'+$Package);LastUpdateTime='2026-12-29 17:55:00'}}
}
function Invoke-TV([string]$Command,[switch]$AllowFailure,[int]$TimeoutSeconds=35){
    Start-Sleep -Milliseconds 6
    if($Command -match "^stat -c %s '([^']+)'$"){
        $app=@($script:apps.Values|Where-Object Path -CEQ $Matches[1])[0]
        return [pscustomobject]@{Code=0;Out=$(if($script:huge){'100000000'}else{[string][Text.Encoding]::UTF8.GetByteCount($app.Payload)});Error=''}
    }
    if($Command -match '^cmd package query-activities'){$script:counts.query++;return [pscustomobject]@{Code=0;Out=(@($script:launchables.Keys|Sort-Object|ForEach-Object {$_+'/.Main'}) -join "`n");Error=''}}
    if($Command -match '^pm path(?: --user 0)? ([A-Za-z0-9_.]+)$'){$script:counts.path++;return [pscustomobject]@{Code=0;Out=('package:'+$script:apps[$Matches[1]].Path);Error=''}}
    if($Command -match '^printf.+DWELLAPK_'){
        $nonce=[regex]::Match($Command,'DWELLAPK_[a-f0-9]{32}').Value
        if($Command -match 'pm path'){
            $script:counts.pathBatch++;$matches=[regex]::Matches($Command,"pm path --user 0 '([^']+)'");$lines=@()
            for($i=0;$i -lt $matches.Count;$i++){$pkg=$matches[$i].Groups[1].Value;$lines+=@(($nonce+'_B_'+$i),('package:'+$script:apps[$pkg].Path),($nonce+'_E_'+$i+' 0'))}
        }elseif($Command -match 'sha256sum'){
            $script:counts.hashBatch++;$matches=[regex]::Matches($Command,"sha256sum '([^']+)'");$script:counts.hashItems+=$matches.Count;$lines=@()
            for($i=0;$i -lt $matches.Count;$i++){
                $path=$matches[$i].Groups[1].Value;$app=@($script:apps.Values|Where-Object Path -CEQ $path)[0];Start-Sleep -Milliseconds 3
                if($script:noHash){$lines+=@(($nonce+'_B_'+$i),($nonce+'_E_'+$i+' 127'))}
                else{$lines+=@(($nonce+'_B_'+$i),($app.Digest+'  '+$path),($nonce+'_E_'+$i+' 0'))}
            }
        }else{throw 'Unexpected synthetic command'}
        if($script:badBatch -ceq 'truncated'){$lines=@($lines | Select-Object -SkipLast 1)}
        elseif($script:badBatch -ceq 'wrong-marker'){$lines[0]='invalid'}
        if($script:stopAfterBatch){$script:CancelRequested=$true}
        return [pscustomobject]@{Code=0;Out=($lines -join "`n");Error=''}
    }
    throw ('Unexpected synthetic TV command: '+$Command)
}
function Invoke-Adb([string[]]$AdbArguments,[switch]$AllowFailure,[int]$TimeoutSeconds=35){
    if($AdbArguments.Count -ne 5 -or $AdbArguments[2] -cne 'pull'){throw 'Unexpected synthetic ADB write/device action'}
    $script:counts.pull++
    Start-Sleep -Milliseconds 36
    if($script:slowPull -and $script:counts.pull -eq 1){Start-Sleep -Milliseconds 500}
    $app=@($script:apps.Values|Where-Object Path -CEQ $AdbArguments[3])[0]
    [IO.File]::WriteAllBytes($AdbArguments[4],[Text.Encoding]::UTF8.GetBytes($app.Payload));return [pscustomobject]@{Code=0;Out='fixture';Error=''}
}
function Read-ApkNames([string]$Path){$fields=([IO.File]::ReadAllText($Path)).Split('|');return [pscustomobject]@{Package=$fields[0];Version=$fields[1];ApplicationLabels=@($fields[2]);Entries=@()}}
function Reset-Counts {foreach($k in @($script:counts.Keys)){$script:counts[$k]=0}}
function Measure-Scan($Scan,[string]$Name){
    Reset-Counts;$w=[Diagnostics.Stopwatch]::StartNew();$null=Find-InstalledFreeview $Scan;$w.Stop();$c=$script:counts.Clone();$ms=[math]::Round($w.Elapsed.TotalMilliseconds,1)
    $x=[pscustomobject]@{Name=$Name;Ms=$ms;Counts=$c;Subprocesses=$c.identity+$c.path+$c.pathBatch+$c.hashBatch+$c.pull+$c.query}
    Write-Host ('MEASURE '+(ConvertTo-Json -InputObject $x -Compress));return $x
}
$Temp=Join-Path ([IO.Path]::GetTempPath()) ('dwell-scan-test-'+[guid]::NewGuid().ToString('N'));$null=[IO.Directory]::CreateDirectory($Temp);$script:RequestBindingRoot=$Temp

try {
    $rows=@(1..305 | ForEach-Object {New-FixtureRow ('fixture.app.p'+$_) ($_ -le 27)})
    $scan=[pscustomobject]@{Identity=$script:fixtureIdentity;HomeCandidates=@('com.amazon.tv.launcher');Rows=$rows}
    if($Baseline){
        $cold=Measure-Scan $scan 'old mandatory cold optional lookup 305/27'
        Check ($cold.Counts.pull -eq 27 -and $cold.Counts.query -eq 2) 'old core optional phase calls 27 APK pulls'
        return
    }
    Reset-Counts;$w=[Diagnostics.Stopwatch]::StartNew();Sync-FreeviewScanObservations $scan;$w.Stop()
    Write-Host ('MEASURE '+(ConvertTo-Json -InputObject ([pscustomobject]@{Name='new core optional phase 305/27';Ms=[math]::Round($w.Elapsed.TotalMilliseconds,1);Counts=$script:counts.Clone()}) -Compress))
    Check ($script:counts.pull -eq 0 -and $script:counts.pathBatch -eq 0 -and $script:counts.hashBatch -eq 0 -and $script:counts.query -eq 0 -and $script:counts.identity -eq 0) 'new core optional phase zero subprocesses'
    $pkg=$rows[0].Package;$row=$rows[0];$script:RequestBindings=@{$pkg='freeview'};$script:RequestBindingIdentity=$scan.Identity
    Check ($null -eq (Get-RequestedAppRole $pkg $scan.Identity) -and [bool](Get-FreeviewReadOnlyReason $pkg $scan.Identity)) 'legacy persistent dynamic binding protected on fresh session'
    $script:TidyReadOnlyWatch=[Diagnostics.Stopwatch]::StartNew();$script:TidyReadOnlyLimitSeconds=45
    $script:huge=$true;$before=$script:counts.pull;$blocked=$false
    try{$null=Get-InstalledApkNamesFromPath $scan.Identity $pkg $script:apps[$pkg].Path}catch{$blocked=$_.Exception.Message -match 'too large'}
    Check ($blocked -and $script:counts.pull -eq $before) 'large APK rejected before pull'
    $script:huge=$false;$read=Get-InstalledApkNamesFromPath $scan.Identity $pkg $script:apps[$pkg].Path
    Check ($read.Package -ceq $pkg -and $read.Info.Version -ceq $row.Metadata.Version) 'bounded explicit read still works'
    $script:TidyReadOnlyWatch=$null
    $key=Get-ScanApkObservationKey $scan.Identity $row
    $script:FreeviewNameCache[$pkg]=[pscustomobject]@{Key=$key;Read=$read};$script:FreeviewDisplayNames[$pkg]='Freeview Programme Guide';$script:FreeviewDisplayKeys[$pkg]=$key
    Check ((Test-FreeviewObservationReady $pkg $scan.Identity) -and (Get-RequestedAppRole $pkg $scan.Identity).id -ceq 'freeview') 'explicit observed matching metadata readable'
    Assert-FreeviewObservationForWrite $scan.Identity $pkg $row.Metadata
    Check ($script:counts.hashBatch -gt 0) 'before actual write verifies exact live APK digest'
    $script:apps[$pkg].Digest=('f'*64);$blocked=$false
    try{Assert-FreeviewObservationForWrite $scan.Identity $pkg $row.Metadata}catch{$blocked=$_.Exception.Message -match 'identity changed or cannot'}
    Check $blocked 'same-metadata content drift blocked before change'
    $row.Metadata.Version='2.0';Sync-FreeviewScanObservations $scan
    Check ($null -eq (Get-RequestedAppRole $pkg $scan.Identity) -and [bool](Get-FreeviewReadOnlyReason $pkg $scan.Identity)) 'version drift invalidates cached display and dynamic request remains protected'
    $script:TidyReadOnlyWatch=[Diagnostics.Stopwatch]::StartNew();$script:TidyReadOnlyLimitSeconds=1;$script:CancelRequested=$true
    $blocked=$false;try{Assert-ScanContinue}catch{$blocked=$true};Check $blocked 'cancellation stops bounded lookup before another read'
    $script:CancelRequested=$false;$script:TidyReadOnlyWatch=$null
    Write-Host "PASS $script:assertions focused scan regression checks"
}finally{Remove-Item -LiteralPath $Temp -Recurse -Force}
