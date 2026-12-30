$Root=Split-Path -Parent $PSScriptRoot
$ErrorActionPreference='Stop'
. (Join-Path $Root 'App/Engine.ps1')
. (Join-Path $Root 'App/Inventory.ps1')
. (Join-Path $Root 'App/RequestedApps.ps1')
$null=Import-Catalogue (Join-Path $Root 'App/catalogue.json');Import-RequestedApps (Join-Path $Root 'App/requested-apps.json')
$tokens=$null;$errs=$null;$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $Root 'App/InterfacePanel.ps1'),[ref]$tokens,[ref]$errs);if($errs.Count){throw $errs}
foreach($name in @('Get-DwellTaskWorkspaceState','Get-DwellTaskLauncherState','Get-DwellTaskGridHeight','Get-DwellRecommendationKey','Get-DwellRecommendedReviewPlan','Get-DwellOperationKey','Get-DwellRecommendedPresentation','Format-DwellRecommendedReview','Get-DwellManualStageSnapshot','Restore-DwellManualStage','Format-DwellCleanupResult','Review-DwellRecommendedCleanup')){
 $node=$ast.Find({param($a) $a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -ceq $name},$true);if($null -eq $node){throw "Missing actual handler $name"};. ([scriptblock]::Create($node.Extent.Text))
}
$script:checks=0
function Check([bool]$Yes,[string]$Case){if(-not $Yes){throw "FAIL $Case"};$script:checks++;"PASS $Case"}
function New-Row([string]$Pkg,[string]$Version='1.0',[int]$State=0,[bool]$CanChange=$true,[bool]$Hidden=$false){[pscustomobject]@{Package=$Pkg;Version=$Version;State=$State;Hidden=$Hidden;HiddenRead=$true;CanChange=$CanChange;CanUninstall=$true;Decision='Optional';InstallType='User app';Label=$Pkg;Description='fixture';Suggested=$false;KnownRefused=$false;TrialEligible=$true;Checked=$true;ThirdParty=$true}}
function New-Scan($Rows,[string]$Fingerprint='firmware-one'){return [pscustomobject]@{Identity=[pscustomobject]@{Id=('a'*64);Fingerprint=$Fingerprint;SDK=30;Model='AFTFIXTURE';Manufacturer='Amazon'};Rows=@($Rows);PackageMethod='Disable';HomeCandidates=@('com.amazon.tv.launcher');AccessibilityPackages=@()}}
$base=@((New-Row 'com.netflix.ninja'),(New-Row 'com.amazon.bueller.music'),(New-Row 'fixture.unrelated.app'),(New-Row 'com.amazon.tv.launcher' '1.0' 0 $false))
$s=New-Scan $base;$p=Get-DwellRecommendedCleanup $s
Check ($p.Packages.Count -eq 2 -and 'fixture.unrelated.app' -cnotin $p.Packages) 'actual recommendation excludes arbitrary pre-ticked app'
$v=Get-DwellTaskWorkspaceState $null $null $false '' 'not checked' $false;Check (-not $v.CanReview -and $v.ConnectLabel -eq 'Set up ADB') 'missing verified ADB has one setup next action'
$v=Get-DwellTaskWorkspaceState $null $null $true '192.0.2.1' 'awaiting approval' $false;Check (-not $v.CanReview -and $v.Phase -eq 'Approval needed') 'pending approval cannot review or imply connected'
$v=Get-DwellTaskWorkspaceState $s $p $false '192.0.2.1' 'identified' $false;Check (-not $v.Connected -and -not $v.CurrentPlan -and -not $v.CanReview) 'stale ADB cannot keep connected preview'
$v=Get-DwellTaskWorkspaceState $s $p $true '192.0.2.1' 'identified' $false;Check ($v.CanReview -and $v.Count -eq 2) 'current exact scan shows actionable recommendation count'
$v=Get-DwellTaskWorkspaceState $s $p $true '192.0.2.1' 'identified' $true;Check (-not $v.CanReview) 'busy scan disables recommendation write affordance'
$v=Get-DwellTaskWorkspaceState (New-Scan $base 'firmware-two') $p $true '192.0.2.1' 'identified' $false;Check (-not $v.CurrentPlan -and -not $v.CanReview) 'stale firmware cannot enable review'
$v=Get-DwellTaskLauncherState (New-Scan @()) '1.4.3';Check ($v.Action -eq 'Install Dwell' -and -not $v.CanHome) 'launcher absent advertises install before Home'
$v=Get-DwellTaskLauncherState (New-Scan @((New-Row 'org.firetvtidy.apps' '1.4.3'))) '1.4.3';Check ($v.Action -eq 'Open Dwell' -and $v.CanHome) 'current launcher advertises open'
$v=Get-DwellTaskLauncherState (New-Scan @((New-Row 'org.firetvtidy.apps' '1.4.1'))) '1.4.3';Check ($v.Action -eq 'Update Dwell') 'recognized old launcher advertises update'
$v=Get-DwellTaskLauncherState (New-Scan @((New-Row 'org.firetvtidy.apps' '1.4.2'))) '1.4.3';Check ($v.Action -ceq 'Update Dwell') '1.4.2 launcher advertises latest update'
$v=Get-DwellTaskLauncherState (New-Scan @((New-Row 'org.firetvtidy.apps' '1.4.3'))) '1.4.4';Check ($v.Action -ceq 'Update Dwell') '1.4.3 launcher advertises latest update'
$v=Get-DwellTaskLauncherState (New-Scan @((New-Row 'org.firetvtidy.apps' '1.4.4'))) '1.4.5';Check ($v.Action -ceq 'Update Dwell') '1.4.4 launcher advertises latest update'
$v=Get-DwellTaskLauncherState (New-Scan @((New-Row 'org.firetvtidy.apps' '1.4.5'))) '1.4.6';Check ($v.Action -ceq 'Update Dwell') '1.4.5 launcher advertises latest update'
$v=Get-DwellTaskLauncherState (New-Scan @((New-Row 'org.firetvtidy.apps' '1.4.12'))) '1.4.13';Check ($v.Action -ceq 'Update Dwell') '1.4.12 launcher advertises latest update'
$v=Get-DwellTaskLauncherState (New-Scan @((New-Row 'org.firetvtidy.apps' '1.4.3' 3))) '1.4.3';Check ($v.Action -eq 'Check Dwell' -and -not $v.CanHome -and -not $v.CanOpen) 'disabled launcher not advertised as working'
$v=Get-DwellTaskLauncherState (New-Scan @((New-Row 'org.firetvtidy.apps' '9.9.9'))) '1.4.3';Check ($v.Action -eq 'Check Dwell' -and -not $v.CanHome -and -not $v.CanOpen) 'unknown/newer launcher not advertised as available'
$script:Scan=$s;$script:Rows=$s.Rows;$script:ActionMode=[pscustomobject]@{SelectedItem='Hide/disable'};$script:DwellRecommendedPlan=$p;$script:BackupRoot='/tmp/fixture';$script:CancelRequested=$false;$script:DeviceInfo=[pscustomobject]@{Text=''}
$script:call=@{};$script:confirm=$false;$script:reviewResults=@($s,$s);$script:which=0;$script:lastOps=@()
function Hit([string]$Name){if(-not $script:call.ContainsKey($Name)){$script:call[$Name]=0};$script:call[$Name]++}
function Count([string]$Name){if($script:call.ContainsKey($Name)){return $script:call[$Name]};return 0}
function Reset-Mock($Scans){$script:call=@{};$script:which=0;$script:reviewResults=@($Scans);$script:DwellRecommendedPlan=$p;$script:Scan=$s;$script:Rows=$s.Rows;$script:CancelRequested=$false}
function Get-ReviewedDeviceScan {$v=$script:reviewResults[$script:which];$script:which++;Hit Fresh;return $v}
function Show-Scan($Scan){Hit Updated;$script:Scan=$Scan;$script:Rows=$Scan.Rows;$script:DwellRecommendedPlan=Get-DwellRecommendedCleanup $Scan}
function Confirm-Plan([string]$Title,[string]$Text,[string]$Button,[switch]$ReadOnly,[ref]$KeepRemoved){Hit Confirm;$script:lastReview=$Text;$script:lastConfirmTitle=$Title;$script:lastConfirmButton=$Button;if($null -ne $KeepRemoved){$KeepRemoved.Value=$false};return $script:confirm}
function Invoke-ChangePlan($Scan,$Ops,[string]$Root){Hit Write;$script:lastOps=$Ops;return '/tmp/fictional-record.json'}
function Clear-StartPreview {$script:DwellRecommendedPlan=$null;Hit Clear}
function Show-Rows {Hit Rows}
function Reset-MediaWatch {Hit ResetWatch}
function Refresh-AfterDeviceChange($Identity,[string]$Context){Hit Refresh;return $true}
function Read-UndoJournal([string]$Path){Hit ReadReceipt;return [pscustomobject]@{Path=$Path;Operations=@($script:lastOps|ForEach-Object {[pscustomobject]@{Status='Done';Kind=$_.Kind}})}}
function Format-RunSummary($Result){return '2 changed, verified (fixture)'}
function Write-TidyLog {}
function Invoke-TV {throw 'Unexpected TV command in pure handler mock'}
function Get-SettingRecord {throw 'Unexpected DNS or animation read in reversible cleanup'}
Reset-Mock @($s,$s);$script:confirm=$false;Review-DwellRecommendedCleanup;Check ((Count Confirm) -eq 1 -and (Count Write) -eq 0) 'cancel recommendation sends no writes'
$changedRows=@((New-Row 'com.netflix.ninja' '2.0'),(New-Row 'com.amazon.bueller.music'),(New-Row 'fixture.unrelated.app'));$changed=New-Scan $changedRows
Reset-Mock @($changed,$changed);$script:confirm=$true;$blocked=$false;try{Review-DwellRecommendedCleanup}catch{$blocked=$_.Exception.Message -match 'changed'};Check ($blocked -and (Count Updated) -eq 1 -and (Count Confirm) -eq 0 -and (Count Write) -eq 0) 'old displayed recommendation changed before confirmation, refreshed and no write'
Reset-Mock @($s,$changed);$blocked=$false;try{Review-DwellRecommendedCleanup}catch{$blocked=$_.Exception.Message -match 'changed'};Check ($blocked -and (Count Confirm) -eq 1 -and (Count Updated) -eq 1 -and (Count Write) -eq 0) 'changed after confirmation still refused'
Reset-Mock @($s,$s);Review-DwellRecommendedCleanup;Check ((Count Write) -eq 1 -and (Count Fresh) -eq 2 -and (Count Refresh) -eq 1 -and (Count ReadReceipt) -eq 1) 'exact verified confirmed recommendation runs once then refreshes and reads result'
Check ($script:lastOps.Count -eq 2 -and @($script:lastOps | Where-Object {$_.Kind -cne 'Package' -or $_.Name -cnotin $p.Packages -or $_.After -ne 3}).Count -eq 0) 'only two exact reversible app changes; no pre-ticked unrelated, DNS, animation, Home, uninstall'
Check ($script:Rows[2].Checked) 'unrelated manual stage preserved without applying it'
Check ($script:lastReview -match 'No apps are uninstalled' -and $script:lastReview -match 'DNS, launcher, animation' -and $script:lastReview -match 'Undo record') 'review explicitly describes exact scope and recovery'
Check ($script:lastConfirmButton -ceq 'Disable these on TV' -and $script:lastConfirmTitle -match 'disabling') 'actual disable-only consent explicitly named'
"PASS $script:checks independent recommendation/workspace/launcher actual-handler mock assertions."

Check ((Get-DwellTaskGridHeight 480 9 36 24 1.0) -eq 104) '1024x600 compact two-row scrollable list'
Check ((Get-DwellTaskGridHeight 610 9 36 24 1.0) -eq 176) 'middle-height four visible rows'
Check ((Get-DwellTaskGridHeight 800 9 36 24 1.0) -eq 248) 'large-height six-row bounded list'
Check ((Get-DwellTaskGridHeight 450 9 54 36 1.5) -eq 152) '150% DPI smaller physical viewport keeps two readable rows'
Check ((Get-DwellTaskGridHeight 800 2 36 24 1.0) -eq 104 -and (Get-DwellTaskGridHeight 800 0 36 24 1.0) -eq 0) 'short/empty lists do not reserve unused grid rows'
$main=[IO.File]::ReadAllText((Join-Path $Root 'App/FireTV-Tidy.ps1'))
$ui=[IO.File]::ReadAllText((Join-Path $Root 'App/InterfacePanel.ps1'))
Check ($main -match '(?s)function Show-Scan\(\$Scan\).*?Set-DwellRecommendedPreview \$Scan' -and $ui -match '\$script:DwellRecommendedPlan=\$null') 'every successful scan regenerates a current local recommendation and invalidation clears it'
Check ($ui -match '\$taskCleanupCard.Visible=\$false;\$taskLauncherCard.Visible=\$false' -and $ui -match '\$script:DwellOverviewGrid.Visible=\(' -and $ui -notmatch '\$sidebar=New-Object') 'actual source has progressive visibility and no sidebar shell'
Check ($ui -match 'Review-ManualAutomaticSetup' -and $ui -match 'Review apps and DNS' -and $ui -match 'Show-HomeOnFireOptions' -and $ui -match 'Restore Home') 'advanced review and Home/recovery routes retained'
Write-Host "Dwell task workspace: $script:checks assertions passed (actual handler functions; modeled geometry; no real TV or Windows Forms)."
# Actual combined controller, retaining engine and write mocks strictly local.
$script:DataRoot='/tmp/fixture'
$luna=New-Row 'com.amazon.spiderpork' '1.0' 3 $false;$luna.InstallType='System app';$luna.TrialEligible=$false;$luna.Checked=$false
$music=New-Row 'com.amazon.bueller.music';$unrelated=New-Row 'fixture.unrelated.app';$s=New-Scan @($luna,$music,$unrelated)
$script:metadataVariant='original'
function New-RetainedOptionalRemovalPlan($scan){
    Hit Metadata
    return @(foreach($row in $scan.Rows | Where-Object Package -CEQ 'com.amazon.spiderpork'){
        [pscustomobject]@{Package=$row.Package;Label=$row.Label;Uid=11001;Version=$row.Version;VersionCode='101';CodePath='/system/app/Luna';ApkPath='/system/app/Luna/base.apk';LastUpdateTime=$script:metadataVariant;Flags='pkgFlags=SYSTEM HAS_CODE';State=[int]$row.State;Installed=$true;Hidden=$false;Suspended=$false}
    })
}
function Assert-DeviceReady {}
function Assert-ScanContinue {if($script:CancelRequested){throw 'cancelled'}}
function Assert-ExpectedDeviceIdentity($i) {}
$script:removeMode='ok';$script:removedMetadata=@()
function Invoke-RetainedOptionalRemoval($Scan,$Ops,[string]$Root,[Collections.Generic.List[string]]$VerifiedRemoved){
    Hit Remove;$script:removedMetadata=@($Ops)
    if($script:removeMode -eq 'refuse'){throw 'Removal was refused or app state is unconfirmed. Remaining removals stopped.'}
    if($script:removeMode -eq 'partial'){$VerifiedRemoved.Add($Ops[0].Package);throw 'Remaining removals stopped.'}
    if($script:removeMode -eq 'cancel'){$script:CancelRequested=$true;return}
    foreach($op in $Ops){$VerifiedRemoved.Add($op.Package)}
}
function Show-Scan($Scan){Hit Updated;$script:Scan=$Scan;$script:Rows=$Scan.Rows;$script:DwellRecommendedPlan=Get-DwellRecommendationSnapshot $Scan}
function Get-ReviewedDeviceScan {$v=$script:reviewResults[$script:which];$script:which++;Hit Fresh;return $v}
$p=Get-DwellRecommendationSnapshot $s
$post=New-Scan @($music,$unrelated)
Check ($p.RemovalPackages -ceq 'com.amazon.spiderpork' -and $p.Packages -ceq 'com.amazon.bueller.music') 'disabled but still-installed Luna exact removal separate from music'
Reset-Mock @($s,$s,$post);$script:confirm=$false;Review-DwellRecommendedCleanup
Check ((Count Confirm) -eq 1 -and (Count Remove) -eq 0 -and (Count Write) -eq 0) 'combined cancel writes neither group'
Reset-Mock @($s,$s,$post);$script:confirm=$true;Review-DwellRecommendedCleanup
Check ((Count Remove) -eq 1 -and $script:removedMetadata[0].Package -ceq 'com.amazon.spiderpork' -and (Count Write) -eq 1 -and $script:lastOps[0].Name -ceq 'com.amazon.bueller.music' -and (Count Fresh) -eq 3) 'combined exact reviewed removal then fresh read and unchanged reversible group only'
Check ($script:lastReview -match 'Data or later recovery is not guaranteed' -and $script:lastReview -match 'Uninstall for this TV user' -and $script:TaskOutcome -match 'Uninstalled 1 app for this TV user') 'combined preview honest about retention and receipt result'
Check ($script:lastConfirmButton -ceq 'Uninstall and disable' -and $script:lastConfirmTitle -match 'uninstall and disable') 'actual mixed confirmation explicitly names both verbs'
Reset-Mock @($s,$s,$post);$script:removeMode='refuse';$blocked=$false;try{Review-DwellRecommendedCleanup}catch{$blocked=$_.Exception.Message -match 'stopped'}
Check ($blocked -and (Count Remove) -eq 1 -and (Count Write) -eq 0 -and (Count Refresh) -eq 1) 'unconfirmed or refused removal stops turn-off group and refreshes recorded state'
$script:removeMode='partial'
Reset-Mock @($s,$s,$post);$blocked=$false;try{Review-DwellRecommendedCleanup}catch{$blocked=$_.Exception.Message -match 'stopped'}
Check ($blocked -and $script:TaskOutcome -match 'Uninstalled 1 app for this TV user' -and (Count Write) -eq 0) 'partial persisted removal count survives failure; no remaining group'
$script:removeMode='ok'
Reset-Mock @($s,$s,$post);$script:removeMode='cancel';Review-DwellRecommendedCleanup
Check ((Count Remove) -eq 1 -and (Count Write) -eq 0) 'cancel after removal blocks remaining group'
$script:removeMode='ok'
$driftMusic=New-Row 'com.amazon.bueller.music' '2.0' 3 $false;$driftPost=New-Scan @($driftMusic,$unrelated)
Reset-Mock @($s,$s,$driftPost);$blocked=$false;try{Review-DwellRecommendedCleanup}catch{$blocked=$_.Exception.Message -match 'stopped'}
Check ($blocked -and (Count Remove) -eq 1 -and (Count Write) -eq 0) 'post-removal drift aborts remaining reversible changes'

$driftMusic=New-Row 'com.amazon.bueller.music' '2.0';$driftPost=New-Scan @($driftMusic,$unrelated)
Reset-Mock @($s,$s,$driftPost);$blocked=$false;try{Review-DwellRecommendedCleanup}catch{$blocked=$_.Exception.Message -match 'stopped'}
Check ($blocked -and (Count Remove) -eq 1 -and (Count Write) -eq 0) 'post-removal version-only drift stops remaining group'
Reset-Mock @($s,$s,$s);$blocked=$false;try{Review-DwellRecommendedCleanup}catch{$blocked=$_.Exception.Message -match 'stopped'}
Check ($blocked -and (Count Remove) -eq 1 -and (Count Write) -eq 0) 'removed package again installed aborts remaining group'
$script:metadataVariant='changed';Reset-Mock @($s,$s,$post);$blocked=$false;try{Review-DwellRecommendedCleanup}catch{$blocked=$_.Exception.Message -match 'changed'}
Check ($blocked -and (Count Confirm) -eq 0 -and (Count Remove) -eq 0 -and (Count Write) -eq 0) 'metadata-only change before confirm aborts all writes'
$script:metadataVariant='original'
function Confirm-Plan([string]$Title,[string]$Text,[string]$Button,[switch]$ReadOnly){Hit Confirm;$script:metadataVariant='changed';return $true}
Reset-Mock @($s,$s,$post);$blocked=$false;try{Review-DwellRecommendedCleanup}catch{$blocked=$_.Exception.Message -match 'changed'}
Check ($blocked -and (Count Confirm) -eq 1 -and (Count Remove) -eq 0 -and (Count Write) -eq 0) 'metadata-only change after confirm aborts all writes'
$script:metadataVariant='original'
$only=New-Scan @($luna,$unrelated);$s=$only;$p=Get-DwellRecommendationSnapshot $only
function Confirm-Plan([string]$Title,[string]$Text,[string]$Button,[switch]$ReadOnly){Hit Confirm;return $true}
Reset-Mock @($only,$only);Review-DwellRecommendedCleanup
Check ((Count Remove) -eq 1 -and (Count Write) -eq 0) 'removal-only eligible scan applies only removal group'
Write-Host "Combined task workspace: $script:checks total assertions passed."
