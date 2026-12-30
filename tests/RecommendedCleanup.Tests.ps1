$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App/Engine.ps1')
. (Join-Path $root 'App/Inventory.ps1')
. (Join-Path $root 'App/RequestedApps.ps1')
$null=Import-Catalogue (Join-Path $root 'App/catalogue.json')
Import-RequestedApps (Join-Path $root 'App/requested-apps.json')
$script:checks=0
function Assert($condition,[string]$msg){if(-not $condition){throw $msg};$script:checks++}
function Invoke-TV {throw 'Recommendation tried to contact TV'}
function New-Row([string]$p){[pscustomobject]@{Package=$p;Label=$p;Version='1';Decision='Optional';Suggested=$false;CanChange=$true;CanUninstall=$true;State=0;Hidden=$false;HiddenRead=$true;KnownRefused=$false;TrialEligible=$true;Description='Test';InstallType='System app';Checked=$false}}
function New-Scan([string[]]$names){[pscustomobject]@{Identity=[pscustomobject]@{Id=('b'*64);Fingerprint='firmware';SDK=30};Rows=@($names|ForEach-Object {New-Row $_});HomeCandidates=@('com.amazon.tv.launcher');AccessibilityPackages=@();PackageMethod='Disable'}}
$known=@('com.amazon.smarthomemapviewapp','com.amazon.spiderpork','com.amazon.tv.earlyaccess','com.amazon.hedwig','com.amazon.firebat','com.amazon.bueller.music','com.amazon.bueller.photos','com.amazon.tahoe','com.netflix.ninja','com.netflix.mediaclient','uk.co.uktv.dave')
$keep=@('com.amazon.ftv.screensaver','com.amazon.ssm','com.amazon.ssmsys','org.firetvtidy.apps','com.spocky.projengmenu','com.amazon.cloud9','com.google.android.youtube.tv','org.smarttube.stable','com.stremio.one','me.zhanghai.android.files','com.yablio.sendfilestotv','com.esaba.downloader','io.gh.reisxd.tizentube.cobalt','com.acb.nvplayer','com.player.bear','info.t4w.vp','com.amazon.tv.launcher','com.android.settings','com.unknown.app')
$scan=New-Scan ($known+$keep)
$scan.Rows[-1].Label='Prime Video';$scan.Rows[-1].Suggested=$true
$before=$scan|ConvertTo-Json -Depth 8 -Compress
$plan=Get-DwellRecommendedCleanup $scan
Assert ($plan.Items.Count -eq 11) 'Eleven actual known optional rows expected'
foreach($p in $known){Assert ($p -cin $plan.Packages) "Requested $p missing"}
foreach($p in $keep){Assert ($p -cnotin $plan.Packages) "Unsafe $p offered"}
Assert (@($plan.Items|Where-Object Action -cne 'Turn off').Count -eq 0) 'Unexpected removal action'
Assert (($scan|ConvertTo-Json -Depth 8 -Compress) -ceq $before) 'Scan mutated'
Assert ($plan.Method -ceq 'Disable') 'Method wrong'
$scan=New-Scan $known
$scan.Rows[0].Hidden=$true;$scan.Rows[1].State=3;$scan.Rows[2].State=2;$scan.Rows[3].State=4;$scan.Rows[4].Decision='Protected';$scan.Rows[5].KnownRefused=$true;$scan.Rows[6].TrialEligible=$false;$scan.Rows[7].HiddenRead=$false;$scan.Rows[8].InstallType='Unknown';$scan.HomeCandidates+=@($known[9]);$scan.AccessibilityPackages=@($known[10])
$plan=Get-DwellRecommendedCleanup $scan
Assert ($plan.Items.Count -eq 0) 'Unsafe statuses offered'
Assert ($plan.Unavailable.Count -eq 6) 'Unavailable statuses not accurately represented'
$scan=New-Scan @('com.amazon.spiderpork','com.amazon.spiderpork','COM.AMAZON.FIREBAT')
Assert ((Get-DwellRecommendedCleanup $scan).Items.Count -eq 0) 'Duplicate/incorrect case accepted'
$scan=New-Scan @('com.amazon.device.telemetry.emitter','com.amazon.device.sale.service','com.amazon.cloud9')
foreach($r in $scan.Rows){$r.Suggested=$true}
Assert ((Get-DwellRecommendedCleanup $scan).Items.Count -eq 2) 'Reviewed default suggestions missing'
$scan.Identity.SDK=25;Assert ((Get-DwellRecommendedCleanup $scan).Items.Count -eq 1) 'SDK incompatible telemetry accepted'
$scan=New-Scan @('com.amazon.spiderpork');$scan.PackageMethod='Hide';$scan|Add-Member NoteProperty HideCapability ([pscustomobject]@{State='Unknown'})
Assert ((Get-DwellRecommendedCleanup $scan).Items.Count -eq 0) 'Unknown legacy permission allowed'
$scan.HideCapability.State='Granted';Assert ((Get-DwellRecommendedCleanup $scan).Items.Count -eq 1) 'Granted legacy permission excluded'
$scan=New-Scan @('uk.co.freeview.explore');function Get-FreeviewSharedReview {return 'Shared frontend; manual review'}
Assert ((Get-DwellRecommendedCleanup $scan).Items.Count -eq 0) 'Ambiguous shared frontend included'
$scan=New-Scan @();Assert ((Get-DwellRecommendedCleanup $scan).Items.Count -eq 0) 'Uninstalled apps invented'
Write-Host "Recommended cleanup: $script:checks safety checks passed (read-only actual-scan fixture)."
# Verified retained recommendations remain distinct from reversible turn-off actions.
function New-RemovalScan([string[]]$names){$s=New-Scan $names;$s.Identity|Add-Member NoteProperty Manufacturer 'Amazon';$s.Identity|Add-Member NoteProperty Model 'AFT-FIXTURE';return $s}
function New-Metadata($Row){$p=$Row.Package;[pscustomobject]@{Package=$p;Label=$Row.Label;Uid=11001;Version=$Row.Version;VersionCode='101';CodePath="/system/app/$p";ApkPath="/system/app/$p/base.apk";LastUpdateTime='2026-01-01';Flags='pkgFlags=SYSTEM HAS_CODE';State=[int]$Row.State;Installed=$true;Hidden=$false;Suspended=$false}}
function New-Wrapped($s,$items){[pscustomobject]@{Identity=$s.Identity;Items=@($items)}}
function Get-FreeviewSharedReview {return ''}
$script:knownFirmware=@('com.amazon.smarthomemapviewapp','com.amazon.spiderpork','com.amazon.tv.earlyaccess','com.amazon.hedwig','com.amazon.firebat','uk.co.uktv.dave')
$scan=New-RemovalScan ($script:knownFirmware+@('com.amazon.bueller.photos','com.amazon.ssm'))
$meta=@($scan.Rows[0..5]|ForEach-Object {New-Metadata $_});$plan=Get-DwellRecommendedCleanup $scan (New-Wrapped $scan $meta)
Assert ($plan.Items.Count -eq 7) 'Seven total wanted changes'
Assert ($plan.RemovalItems.Count -eq 6) 'Six verified removals expected'
Assert ($plan.Packages.Count -eq 1 -and $plan.Packages[0] -ceq 'com.amazon.bueller.photos') 'Reversible overlap'
foreach($p in $script:knownFirmware){Assert ($p -cin $plan.RemovalPackages -and $p -cnotin $plan.Packages) 'Remove must not overlap turn off'}
Assert ($plan.RetainedPlan.Items.Count -eq 6) 'Missing exact retained records'
Assert (@($plan.RemovalItems|Where-Object Action -cne 'Remove for user').Count -eq 0) 'Wrong action label'
$scan=New-RemovalScan @('com.amazon.spiderpork');$scan.Rows[0].State=3;$scan.Rows[0].TrialEligible=$false;$scan.Rows[0].CanChange=$false
$meta=New-Metadata $scan.Rows[0];$plan=Get-DwellRecommendedCleanup $scan (New-Wrapped $scan @($meta))
Assert ($plan.RemovalPackages.Count -eq 1 -and $plan.Packages.Count -eq 0) 'Already disabled Luna still installed, qualifies removal'
Assert ((Get-DwellRecommendedCleanup $scan).Items.Count -eq 0) 'Disabled Luna without metadata offered'
Assert ((Get-DwellRecommendedCleanup $scan).Unavailable[0].Reason -match 'app remains installed') 'Disabled Luna without verified removal honestly unavailable'
$scan=New-RemovalScan @('com.amazon.spiderpork');$meta=New-Metadata $scan.Rows[0]
$badFields=@(@('Installed',$false),@('Installed','true'),@('Hidden',$true),@('Suspended',$true),@('State',3),@('State','0'),@('Uid',1000),@('Uid',100000),@('Uid','11001'),@('Flags','UPDATED_SYSTEM_APP SYSTEM'),@('Flags','PERSISTENT SYSTEM'),@('Flags','HAS_CODE'),@('Version','wrong'),@('VersionCode','???'),@('CodePath','/data/app/a'),@('ApkPath','/data/app/a/base.apk'),@('ApkPath','/system/app/other/base.apk'),@('LastUpdateTime',''))
foreach($bad in $badFields){$m=New-Metadata $scan.Rows[0];$m.($bad[0])=$bad[1];$plan=Get-DwellRecommendedCleanup $scan (New-Wrapped $scan @($m));Assert ($plan.RemovalItems.Count -eq 0 -and $plan.Packages.Count -eq 1) ('Malformed metadata must fall back safely: '+$bad[0])}
foreach($name in @('Uid','Installed','Flags','Version','CodePath')){$m=New-Metadata $scan.Rows[0];$m.PSObject.Properties.Remove($name);Assert ((Get-DwellRecommendedCleanup $scan (New-Wrapped $scan @($m))).RemovalItems.Count -eq 0) ('Missing metadata '+$name)}
Assert ((Get-DwellRecommendedCleanup $scan (New-Wrapped $scan @($meta,$meta))).RemovalItems.Count -eq 0) 'Duplicate retained data accepted'
$m=New-Metadata (New-Row 'com.amazon.ssm');Assert ((Get-DwellRecommendedCleanup $scan (New-Wrapped $scan @($meta,$m))).RemovalItems.Count -eq 0) 'Foreign metadata accepted'
Assert ((Get-DwellRecommendedCleanup $scan (New-Wrapped $scan @())).RemovalItems.Count -eq 0) 'Empty verification invented removal'
$wrong=New-RemovalScan @('com.amazon.spiderpork');$wrong.Identity.Fingerprint='different'
try{$null=Get-DwellRecommendedCleanup $scan (New-Wrapped $wrong @($meta));throw 'stale identity accepted'}catch{Assert ($_.Exception.Message -match 'another TV or firmware') 'Stale identity not aborted'}
$scan=New-RemovalScan @('com.amazon.spiderpork');$scan.Rows[0].Decision='Protected';Assert ((Get-DwellRecommendedCleanup $scan (New-Wrapped $scan @($meta))).Items.Count -eq 0) 'Protected row offered'
$scan=New-RemovalScan @('com.amazon.spiderpork');$scan.Rows[0].Hidden=$true;Assert ((Get-DwellRecommendedCleanup $scan (New-Wrapped $scan @($meta))).Items.Count -eq 0) 'Hidden row offered'
$scan=New-RemovalScan @('com.amazon.spiderpork');$scan.Rows[0].KnownRefused=$true;Assert ((Get-DwellRecommendedCleanup $scan (New-Wrapped $scan @($meta))).Items.Count -eq 0) 'Refused row offered'
$scan=New-RemovalScan @('com.amazon.spiderpork');$scan.Rows[0].InstallType='User app';Assert ((Get-DwellRecommendedCleanup $scan (New-Wrapped $scan @($meta))).RemovalItems.Count -eq 0) 'Data-deleting user app removal inferred'
# Mock only verified read snapshot boundaries; actual retained parser tested independently in its 67-case suite.
$script:reads=0;$script:cancelTest=$false;$script:identityTest=$false;$script:mode='ok'
function Assert-DeviceReady {}
function Assert-ScanContinue {if($script:cancelTest){throw 'Scan cancelled'}}
function Assert-ExpectedDeviceIdentity($i){if($script:identityTest){throw 'Identity changed'}}
function New-RetainedOptionalRemovalPlan($scan){$script:reads++;switch($script:mode){'unavailable'{throw 'The TV does not advertise both keep-data user removal and install-existing. This method is unavailable.'};'cancel'{$script:cancelTest=$true;throw 'Cancelled'};'identity'{$script:identityTest=$true;throw 'Identity changed'};'unexpected'{throw 'Unexpected error'};default{return @(New-Metadata $scan.Rows[0])}}}
function Write-TidyLog {}
$scan=New-RemovalScan @();$plan=Get-DwellRecommendationSnapshot $scan;Assert ($script:reads -eq 0 -and $plan.Items.Count -eq 0) 'Empty scan invoked verifier'
$scan=New-RemovalScan @('com.amazon.bueller.photos');$plan=Get-DwellRecommendationSnapshot $scan;Assert ($script:reads -eq 0 -and $plan.Packages.Count -eq 1) 'Non-removable candidate caused extra read'
$scan=New-RemovalScan @('com.amazon.spiderpork');$scan.Identity.SDK=28;$plan=Get-DwellRecommendationSnapshot $scan;Assert ($script:reads -eq 0 -and $plan.Packages.Count -eq 1) 'Unsupported SDK contacted retained verifier'
$scan=New-RemovalScan @('com.amazon.spiderpork');$plan=Get-DwellRecommendationSnapshot $scan;Assert ($script:reads -eq 1 -and $plan.RemovalPackages.Count -eq 1) 'Verified snapshot not removal'
$script:mode='unavailable';$plan=Get-DwellRecommendationSnapshot $scan;Assert ($plan.RemovalPackages.Count -eq 0 -and $plan.Packages.Count -eq 1) 'Unsupported read not reversible fallback'
foreach($mode in @('cancel','identity','unexpected')){$script:mode=$mode;$script:cancelTest=$false;$script:identityTest=$false;try{$null=Get-DwellRecommendationSnapshot $scan;throw 'wrongly swallowed'}catch{Assert ($_.Exception.Message -notmatch 'wrongly swallowed') ('Failure not propagated: '+$mode)}}
Write-Host "Combined recommendation: $script:checks total synthetic safety checks passed."
$scan=New-RemovalScan @('com.amazon.spiderpork');$m=New-Metadata $scan.Rows[0]
$keep=@{'com.amazon.spiderpork'=[pscustomobject]@{Identity=[pscustomobject]@{Id=$scan.Identity.Id;Fingerprint='historical firmware'};Package='com.amazon.spiderpork';Desired=$true;User=0}}
$p=Get-DwellRecommendedCleanup $scan $null $keep
Assert ($p.Returned.Count -eq 1 -and $p.Packages.Count -eq 1 -and $p.RemovalPackages.Count -eq 0) 'Returned after firmware change flagged; fresh removal not assumed'
Assert ($p.Items[0].Reason -match 'Firmware changed') 'Historical wish surfaced'
$p=Get-DwellRecommendedCleanup $scan (New-Wrapped $scan @($m)) $keep
Assert ($p.Returned.Count -eq 1 -and $p.RemovalPackages.Count -eq 1) 'Current fresh verified metadata permits reviewed removal only'
$scan.Rows[0].Decision='Protected';$p=Get-DwellRecommendedCleanup $scan (New-Wrapped $scan @($m)) $keep
Assert ($p.Returned.Count -eq 1 -and $p.Items.Count -eq 0) 'Returned protected app no action'
$scan=New-RemovalScan @();$p=Get-DwellRecommendedCleanup $scan $null $keep;Assert ($p.Returned.Count -eq 0 -and $p.Items.Count -eq 0) 'Absent keep app no action'
$scan=New-RemovalScan @('com.amazon.spiderpork');$scan.Identity.Id=('c'*64);$p=Get-DwellRecommendedCleanup $scan $null $keep;Assert ($p.Returned.Count -eq 0) 'Different TV no returned claim'
Write-Host "Recommended cleanup incl returned-app preference: $script:checks synthetic checks passed."
