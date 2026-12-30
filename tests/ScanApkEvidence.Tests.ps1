#requires -Version 5.1
param([string]$SourceRoot='', [switch]$Baseline)
$ErrorActionPreference='Stop'
$root=if($SourceRoot){$SourceRoot}else{Split-Path -Parent $PSScriptRoot}
. (Join-Path $root 'App/Engine.ps1')
. (Join-Path $root 'App/RequestedApps.ps1')
Import-RequestedApps (Join-Path $root 'App/requested-apps.json')
$script:assertions=0
function Check([bool]$Condition,[string]$Case){if(-not $Condition){throw "FAIL $Case"};$script:assertions++;"PASS $Case"}
$script:counts=@{identity=0;path=0;pathBatch=0;hashBatch=0;hashItems=0;pull=0;query=0;stat=0}
$script:target='192.0.2.10:5555';$script:fixtureIdentity=[pscustomobject]@{Id=('i'*64);Fingerprint='fictional/android/fixture:11';SDK=30}
$script:apps=@{};$script:launchables=@{};$script:badBatch='';$script:noHash=$false;$script:stopAfterBatch=$false;$script:identityMismatch=$false;$script:huge=$false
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
        $script:counts.stat++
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
    $app=@($script:apps.Values|Where-Object Path -CEQ $AdbArguments[3])[0]
    [IO.File]::WriteAllBytes($AdbArguments[4],[Text.Encoding]::UTF8.GetBytes($app.Payload));return [pscustomobject]@{Code=0;Out='fixture';Error=''}
}
function Read-ApkNames([string]$Path){$fields=([IO.File]::ReadAllText($Path)).Split('|');return [pscustomobject]@{Package=$fields[0];Version=$fields[1];ApplicationLabels=@($fields[2]);Entries=@()}}
function Reset-Counts {foreach($k in @($script:counts.Keys)){$script:counts[$k]=0}}
function Measure-Scan($Scan,[string]$Name){
    Reset-Counts;$w=[Diagnostics.Stopwatch]::StartNew();$null=Find-InstalledFreeview $Scan;$w.Stop();$c=$script:counts.Clone();$ms=[math]::Round($w.Elapsed.TotalMilliseconds,1)
    $x=[pscustomobject]@{Name=$Name;Ms=$ms;Counts=$c;Subprocesses=$c.identity+$c.path+$c.pathBatch+$c.hashBatch+$c.pull+$c.query+$c.stat}
    Write-Host ('MEASURE '+(ConvertTo-Json -InputObject $x -Compress));return $x
}
$Temp=Join-Path ([IO.Path]::GetTempPath()) ('dwell-scan-test-'+[guid]::NewGuid().ToString('N'));$null=[IO.Directory]::CreateDirectory($Temp);$script:RequestBindingRoot=$Temp
try{
    $rows=@(1..305 | ForEach-Object {New-FixtureRow ('fixture.app.p'+$_) ($_ -le 27)})
    $scan=[pscustomobject]@{Identity=$script:fixtureIdentity;HomeCandidates=@('com.amazon.tv.launcher');Rows=$rows}
    $cold=Measure-Scan $scan 'cold-305/27-launchable';Check ($cold.Counts.pull -eq 27) 'all 27 initial launchable names read, no feature removed'
    if(-not $Baseline){
        Check ($cold.Counts.stat -eq 27) 'bounded explicit APK lookup checks each exact synthetic byte length before pull'
        $script:TidyReadOnlyWatch=[Diagnostics.Stopwatch]::StartNew();$script:TidyReadOnlyLimitSeconds=10;$script:huge=$true;$before=$script:counts.pull;$blocked=$false
        try{$null=Get-InstalledApkNamesFromPath $scan.Identity $rows[0].Package $script:apps[$rows[0].Package].Path}catch{$blocked=$_.Exception.Message -match 'too large'}
        finally{$script:huge=$false;$script:TidyReadOnlyWatch=$null}
        Check ($blocked -and $script:counts.pull -eq $before) 'oversized APK stat rejected before pull'
    }
    $repeat=Measure-Scan $scan 'unchanged';Check ($repeat.Counts.pull -eq 0) 'unchanged normal inventory needs no APK pulls'
    $scan.Rows+=@(New-FixtureRow 'fixture.app.newone' $true)
    $added=Measure-Scan $scan 'one-added-306/28-launchable'
    if($Baseline){Check ($added.Counts.pull -eq 28) 'baseline full repeated APK pulls reproduced';return}
    Check ($added.Counts.pull -eq 1 -and $added.Counts.hashItems -eq 27) 'one new install reads only new APK, verifies all 27 cached bytes'
    Check ($script:LastRequestedNameRead.Checked -eq 28 -and $script:LastRequestedNameRead.ReusedVerified -eq 27 -and $script:LastRequestedNameRead.Names.Count -eq 28) 'all names remain present and current in report'
    $changedIndex=0;$scan.Rows[$changedIndex]=New-FixtureRow 'fixture.app.p1' $true '2.0' 'Changed label'
    $upd=Measure-Scan $scan 'one-updated';Check ($upd.Counts.pull -eq 1 -and $upd.Counts.hashItems -eq 27) 'one version changed reads only changed APK'
    Check (@($script:LastRequestedNameRead.Names | Where-Object {$_.Package -ceq 'fixture.app.p1' -and $_.ApplicationLabels -contains 'Changed label'}).Count -eq 1) 'fresh label replaces old immediately'
    # Same version/path/update metadata, but content differs; force a broad recheck
    # via another install. Digest—not metadata alone—must reject stale labels.
    $scan.Rows[1]=New-FixtureRow 'fixture.app.p2' $true '1.0' 'Content changed same metadata'
    $scan.Rows+=@(New-FixtureRow 'fixture.app.newtwo' $true)
    $drift=Measure-Scan $scan 'content-drift';Check ($drift.Counts.pull -eq 2) 'same-metadata content drift rejected by digest, plus new app pulled'
    Check (@($script:LastRequestedNameRead.Names|Where-Object {$_.Package -ceq 'fixture.app.p2' -and $_.ApplicationLabels -contains 'Content changed same metadata'}).Count -eq 1) 'stale content label never reused during changed scan'
    $scan.Rows[2].Metadata.VersionRead=$false
    $evidence=Get-ScanApkNameEvidence $scan @($scan.Rows[2]);Check (-not $evidence.Cached.ContainsKey('fixture.app.p3')) 'unreadable revision metadata never reuses cache'
    $script:noHash=$true;$evidence=Get-ScanApkNameEvidence $scan @($scan.Rows[3]);Check (-not $evidence.Cached.ContainsKey('fixture.app.p4')) 'unsupported remote hash never reuses cached label';$script:noHash=$false
    $script:badBatch='truncated';$evidence=Get-ScanApkNameEvidence $scan @($scan.Rows[4]);Check (-not $evidence.Paths.Count -and -not $evidence.Cached.Count) 'malformed partial envelope discarded';Reset-Counts;$null=Read-ScanApkName $scan $scan.Rows[4] $evidence;Check ($script:counts.path -eq 1 -and $script:counts.pull -eq 1) 'read-only individual old fallback still works';$script:badBatch=''
    $script:stopAfterBatch=$true;$cancelled=$false;try{$null=Get-ScanApkNameEvidence $scan @($scan.Rows[5])}catch{$cancelled=$_.Exception.Message -match 'stopped'};Check $cancelled 'cancel after batch stops before another pull';$script:CancelRequested=$false;$script:stopAfterBatch=$false
    $script:identityMismatch=$true;$wrong=$false;try{$null=Get-ScanApkNameEvidence $scan @($scan.Rows[6])}catch{$wrong=$_.Exception.Message -match 'identity changed'};Check $wrong 'different TV aborts cache and batch';$script:identityMismatch=$false
    Check ((ConvertFrom-ScanApkBatchReply "N_B_0`npackage:/data/app/x/base.apk`nN_E_0 0`nN_B_1`nN_E_1 1" N 2).Count -eq 1) 'failed per-item command not trusted'
    Check ((ConvertFrom-ScanApkBatchReply "N_B_0`npackage:/data/app/x/base.apk`nN_E_0 0`nN_B_0`nN_E_0 0" N 2).Count -eq 0) 'duplicate marker invalidates entire batch'
    $badPath=$false;try{$null=ConvertFrom-InstalledApkPathReply 'package:/data/app/../x.apk'}catch{$badPath=$true};Check $badPath 'path traversal rejected by same fallback parser'
    "PASS: $script:assertions scan evidence assertions; no real device traffic or binary execution."
}finally{Remove-Item -LiteralPath $Temp -Recurse -Force}
