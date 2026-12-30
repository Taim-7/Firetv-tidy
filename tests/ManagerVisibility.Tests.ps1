#requires -Version 5.1
param([string]$SourceRoot=(Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference='Stop'
. (Join-Path $SourceRoot 'App/Engine.ps1')
. (Join-Path $SourceRoot 'App/RequestedApps.ps1')
. (Join-Path $SourceRoot 'App/Inventory.ps1')
Import-Catalogue (Join-Path $SourceRoot 'App/catalogue.json') | Out-Null
Import-RequestedApps (Join-Path $SourceRoot 'App/requested-apps.json')
Import-SuggestionGroups (Join-Path $SourceRoot 'App/suggestion-groups.json')
$script:Target='192.0.2.10:5555'
$script:fixtureIdentity=[pscustomobject]@{Id=('a'*64);Fingerprint='fixture-not-live';SDK=30;Manufacturer='Amazon';Model='AFTEXAMPLE';Device='fixture';Transport=$script:Target}
$script:visibleExpected=@('io.gh.reisxd.tizentube.cobalt','com.amazon.firetv.youtube','com.stremio.one','com.amazon.cloud9','com.esaba.downloader','me.zhanghai.android.files','com.yablio.sendfilestotv','com.lonelycatgames.Xplore')
$script:unwantedKnown=@('com.amazon.spiderpork','com.amazon.firebat','com.amazon.smarthomemapviewapp','com.amazon.tv.earlyaccess','com.amazon.hedwig','uk.co.uktv.dave','com.amazon.ssm','com.amazon.ftv.screensaver','info.t4w.vp','com.spocky.projengmenu')
$script:coreNames=@('com.amazon.tv.launcher','org.firetvtidy.apps','fixture.unknown.launchable','fixture.disabled.app','fixture.hidden.app')+$script:visibleExpected+$script:unwantedKnown
$script:names=@($script:coreNames)+@(1..(305-$script:coreNames.Count) | ForEach-Object {"fixture.app.p$_"})
$script:off='fixture.disabled.app'
$script:hidden='fixture.hidden.app'
$script:details=@{}
foreach($name in $script:names){
 $system=($name -cmatch '^com\.amazon\.')
 $script:details[$name]=[pscustomobject]@{Package=$name;State=$(if($name -ceq $script:off){3}else{0});Installed=$true;InstalledRead=$true;DetailsRead=$true;HiddenRead=$true;Hidden=($name -ceq $script:hidden);SuspendedRead=$true;Suspended=$false;Flags=$(if($system){'SYSTEM'}else{'HAS_CODE'});Uid=10301;Version='1.0';VersionRead=$true;Persistent=$false;InputHardware=$false;SystemUid=$false;CodePath=('/data/app/'+$name);LastUpdateTime='2026-12-29 12:00:00'}
}
$script:trace=New-Object 'System.Collections.Generic.List[string]'
function Assert-DeviceReady {$script:trace.Add('get-state')}
function Get-DeviceIdentity {$script:trace.Add('getprop');return $script:fixtureIdentity}
function Get-ActiveAccessibilityPackages {$script:trace.Add('access');return @{'com.spocky.projengmenu'=$true}}
function ConvertFrom-PackageDump([string]$Text){ if($Text -cne 'fixture details'){throw 'unexpected dump'};return $script:details }
function Invoke-Adb {throw 'Unmocked ADB prohibited in this test'}
function Invoke-TV([string]$Command,[switch]$AllowFailure,[int]$TimeoutSeconds=35){
 $script:trace.Add($Command)
 $out=switch -CaseSensitive ($Command) {
   'pm list packages --user 0' {($script:names|Where-Object {$_ -cne $script:hidden}|ForEach-Object {'package:'+$_}) -join "`n"}
   'pm list packages -3 --user 0' {($script:names|Where-Object {$_ -cnotmatch '^com\.amazon\.'}|ForEach-Object {'package:'+$_}) -join "`n"}
   'pm list packages -d --user 0' {'package:'+$script:off}
   'dumpsys package' {'fixture details'}
   'cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME' {'com.amazon.tv.launcher/.Home'}
   'cmd package query-activities --brief -a android.intent.action.MAIN -c android.intent.category.HOME' {'com.amazon.tv.launcher/.Home';'com.spocky.projengmenu/.Home'}
   'cat /proc/meminfo' {'MemTotal: 2000 kB'}
   'df -k /data' {'Filesystem 1K-blocks Used Available Mounted on';'/dev/test 4096 1024 3072 /data'}
   default {throw "Unexpected command $Command"}
 }
 return [pscustomobject]@{Code=0;Out=($out -join "`n");Error=''}
}
function Find-InstalledFreeview($Scan){throw 'Optional guide lookup must not block the normal installed inventory'}
$script:checks=0
function Check([bool]$Condition,[string]$Case){if(-not $Condition){throw "FAIL $Case"};$script:checks++;Write-Host "PASS $Case"}
$watch=[Diagnostics.Stopwatch]::StartNew()
$scan=Get-DeviceScan
$watch.Stop()
Check ($scan.Rows.Count -eq 305) '305 exact installed identities incl hidden dump row'
Check (@(Compare-Object (@($scan.Rows.Package|Sort-Object)) (@($script:names|Sort-Object))).Count -eq 0) 'no invented or omitted package IDs'
$all=@(Get-InventoryView $scan.Rows 'All apps' '' 'Package')
Check ($all.Count -eq 305) 'all apps includes all actual packages regardless protection or off state'
foreach($name in $script:visibleExpected){Check (@($all|Where-Object Package -CEQ $name).Count -eq 1) "installed example visible: $name"}
foreach($name in $script:unwantedKnown){Check (@($all|Where-Object Package -CEQ $name).Count -eq 1) "manager lists unwanted actual app: $name"}
$unknown=@($scan.Rows|Where-Object Package -CEQ 'fixture.unknown.launchable')[0]
Check ($unknown.Label -ceq $unknown.Package) 'unknown label is exact package fallback, not invented name'
Check (($scan.Rows|Where-Object Package -CEQ $script:off).State -eq 3) 'disabled status stays'
Check (($scan.Rows|Where-Object Package -CEQ $script:hidden).Hidden) 'hidden app from installed dump stays'
Check (($scan.Rows|Where-Object Package -CEQ 'com.amazon.tv.launcher').Decision -ceq 'Protected') 'stock Home protected'
Check (($scan.Rows|Where-Object Package -CEQ 'com.spocky.projengmenu').Decision -ceq 'Protected') 'actual Home/accessibility candidate protected'
Check (($scan.Rows|Where-Object Package -CEQ 'com.amazon.ftv.screensaver').Decision -ceq 'Protected') 'system screensaver protected'
$ssm=($scan.Rows|Where-Object Package -CEQ 'com.amazon.ssm');Check (-not $ssm.CanChange -and -not $ssm.CanUninstall -and -not $ssm.Suggested) 'system status monitor is not offered for cleanup/removal'
Check (@($all|Where-Object Package -CEQ 'org.smarttube.stable').Count -eq 0) 'absent SmartTube not invented'
Check (@($all|Where-Object Package -CEQ 'com.netflix.ninja').Count -eq 0) 'absent Netflix not invented by catalogue'
Check (@(Get-InventoryView $scan.Rows 'All apps' 'fixture.unknown.launchable' 'Package' -HideOff -HideUnavailable).Count -eq 1) 'search finds installed unknown-label app within current visibility filters'
Check (@(Get-InventoryView $scan.Rows 'Not verified' 'fixture.unknown.launchable' 'Package' -HideOff -HideUnavailable).Count -eq 0) 'unknown label does not imply unverified installed app state'
Check (@(Get-InventoryView $scan.Rows 'Off / hidden' '' 'Package' -HideOff).Count -eq 2) 'off/hidden preset exposes both disabled and hidden'
Check (@($script:trace|Where-Object {$_ -match 'pull|sha256sum|pm path'}).Count -eq 0) 'normal scan no optional APK read/digest'
$script:names=@($script:names|Where-Object {$_ -cne 'com.stremio.one'})+@('fixture.new.launchable')
$script:details['com.stremio.one'].Installed=$false
$script:details['fixture.new.launchable']=[pscustomobject]@{Package='fixture.new.launchable';State=0;Installed=$true;InstalledRead=$true;DetailsRead=$true;HiddenRead=$true;Hidden=$false;SuspendedRead=$true;Suspended=$false;Flags='HAS_CODE';Uid=10800;Version='2.0';VersionRead=$true;Persistent=$false;InputHardware=$false;SystemUid=$false;CodePath='/data/app/fixture.new.launchable';LastUpdateTime='2026-12-29 13:00:00'}
$script:fixtureIdentity.Id='b'*64;$script:fixtureIdentity.Fingerprint='another-synthetic-device'
$fresh=Get-DeviceScan
Check ($fresh.Rows.Count -eq 305) 'new synthetic TV inventory exact count'
Check (@($fresh.Rows|Where-Object Package -CEQ 'com.stremio.one').Count -eq 0) 'removed app absent from new device actionable rows'
Check (@($fresh.UninstalledRows|Where-Object Package -CEQ 'com.stremio.one').Count -eq 1) 'explicitly absent User0 app remains a view-only observation on new device'
Check (($fresh.Rows|Where-Object Package -CEQ 'fixture.new.launchable').Label -ceq 'fixture.new.launchable') 'new unknown app visible exact ID'
Write-Host ("PASS $script:checks visibility checks; 305-row synthetic actual engine inventory in "+[Math]::Round($watch.Elapsed.TotalMilliseconds,1)+" ms; not physical timing")
