$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root App/Engine.ps1)
. (Join-Path $root App/Inventory.ps1)
$checks=0
function Check([bool]$Ok,[string]$Name){if(-not $Ok){throw "FAIL $Name"};$script:checks++;"PASS $Name"}
function Row([string]$Package,[int]$State,[bool]$Hidden=$false,[bool]$Installed=$true,[bool]$Known=$true,[bool]$Display=$false){
 [pscustomobject]@{Package=$Package;Label=$Package;State=$State;Hidden=$Hidden;HiddenRead=$true;InstalledForUser=$Installed;InstalledForUserKnown=$Known;UninstalledForUser=$Display;Metadata=[pscustomobject]@{Installed=$Installed};CanChange=$true;CanUninstall=$true;TrialEligible=$true;OemRefused=$false;KnownRefused=$false;Decision='Optional';Checked=$false;Category='Fixture';Description='Fixture';InstallType='User app';StateLabel='Fixture';Suggested=$false}
}
$on=Row 'fixture.enabled' 1;$off=Row 'fixture.disabled' 3;$hidden=Row 'fixture.hidden' 1 $true
$gone=Row 'fixture.uninstalled' -1 $false $false $true $true;$unknown=Row 'fixture.unknown' 1 $false $true $false
$unreadable=Row 'fixture.unreadable' -1;$protected=Row 'com.amazon.tv.launcher' 1
$unknown.Metadata.Installed=$false;$gone.Decision='Unavailable';$gone.Checked=$true
$all=@($on,$off,$hidden,$gone,$unknown,$unreadable,$protected)
Check ((Get-DwellAppState $on) -ceq 'Installed') 'known enabled'
Check ((Get-DwellAppState $off) -ceq 'Disabled') 'known disabled'
Check ((Get-DwellAppState $hidden) -ceq 'Hidden') 'known hidden'
Check ((Get-DwellAppState $gone) -ceq 'Uninstalled for this user') 'verified absent'
Check ((Get-DwellAppState $unknown) -ceq 'Not verified') 'contradictory inventory unknown'
Check ((Get-DwellAppState $unreadable) -ceq 'Not verified' -and (Test-DwellInstalledForUser $unreadable)) 'known install with unreadable enablement distinguished'
foreach($mode in 'Hide/disable','Uninstall user apps'){
 Check (-not (Test-AppActionable $gone $mode) -and -not (Test-AppActionable $unknown $mode)) "forged actionable flags do not permit absent/unknown $mode"
 Check (@(Get-DwellStageSelection $all @($gone.Package,$unknown.Package,$protected.Package) $mode).Count -eq 0) "no staging absent/protected/unknown $mode"
}
function View([string]$Filter,[string]$Mode='Hide/disable',[string]$Query='') {@(Get-InventoryView $all -Filter $Filter -Search $Query -Sort 'State, then name' -HideOff -HideUnavailable -Mode $Mode)}
Check ((@(View 'Installed apps').Package -join ',') -ceq 'com.amazon.tv.launcher,fixture.enabled,fixture.disabled,fixture.hidden,fixture.unreadable') 'installed filter includes disabled/hidden/unreadable known installed, not absent or contradictory'
Check ((@(View 'Enabled apps').Package -join ',') -ceq 'com.amazon.tv.launcher,fixture.enabled') 'enabled filter exact'
Check ((@(View 'Disabled apps').Package -join ',') -ceq 'fixture.disabled') 'disabled filter overrides hide-off'
Check ((@(View 'Hidden apps').Package -join ',') -ceq 'fixture.hidden') 'hidden filter exact'
Check ((@(View 'Uninstalled for this user').Package -join ',') -ceq 'fixture.uninstalled') 'uninstalled filter overrides hide unavailable'
Check ((@(View 'Not verified').Package -join ',') -ceq 'fixture.unknown,fixture.unreadable') 'not verified filter contains both unknown types'
Check ((@(View 'Eligible for selected action').Package -join ',') -ceq 'fixture.enabled') 'disable eligibility excludes off/hidden/protected/unknown'
Check (@(View 'Eligible for selected action' 'Uninstall user apps' | Where-Object Package -eq 'fixture.disabled').Count -eq 1) 'explicit uninstall eligible filter reveals verified disabled user apps'
$off|Add-Member NoteProperty RequestedVisible $true
Check (@(Get-InventoryView $all -Filter 'All apps' -HideUnavailable -Mode 'Hide/disable').Count -eq 1) 'hide ineligible excludes disabled and hidden even with hide-off unchecked and requested marker'
$eligibleRemove=@(Get-InventoryView $all -Filter 'All apps' -HideUnavailable -Mode 'Uninstall user apps')
Check (@($eligibleRemove.Package|Where-Object {$_ -cin @('fixture.enabled','fixture.disabled','fixture.hidden')}).Count -eq 3 -and $eligibleRemove.Count -eq 3) 'hide ineligible uses actual uninstall eligibility, not off/hidden state'
Check (@(Get-InventoryView $all -Filter 'All apps' -HideUnavailable -HideOff -Mode 'Uninstall user apps').Count -eq 1) 'hide-off remains independent in uninstall mode'
Check (@(Get-InventoryView $all -Filter 'All apps' -Search 'fixture.disabled' -HideUnavailable -Mode 'Hide/disable').Count -eq 0 -and @(Get-InventoryView $all -Filter 'Disabled apps' -Search 'fixture.disabled' -HideUnavailable -Mode 'Hide/disable').Count -eq 1) 'search combines hide ineligible; explicit state filter reveals truthful read-only row'
Check (-not (Test-AppActionable $unreadable 'Uninstall user apps')) 'unreadable state cannot manufacture uninstall eligibility'
Check (@(View 'Ticked only').Count -eq 0) 'adversarial tick on absent display row not retained'
Check ((@(View 'Uninstalled for this user' 'Hide/disable' 'fixture.uninstalled').Package -join ',') -ceq 'fixture.uninstalled') 'search exact on status filter'
Check (@(View 'Disabled apps' 'Hide/disable' 'fixture.enabled').Count -eq 0) 'search cannot bypass selected status'
$gone.InstalledForUserKnown=$false;Check ((Get-DwellAppState $gone) -ceq 'Not verified') 'missing absent evidence classified unknown'
$gone.InstalledForUserKnown=$true
$focus=Get-DwellFocusedAppAvailability $gone
Check ($focus.Copy -and -not $focus.AppSettings -and -not $focus.Disable -and -not $focus.Uninstall -and -not $focus.Trial) 'read-only absent focus can copy only'
$focus=Get-DwellFocusedAppAvailability $protected
Check ($focus.Copy -and -not $focus.AppSettings -and -not $focus.Disable -and -not $focus.Uninstall -and -not $focus.Trial) 'protected focus can copy only'
$focus=Get-DwellFocusedAppAvailability $null
Check (-not $focus.Copy -and -not $focus.AppSettings -and -not $focus.Trial) 'cleared focus no stale actions'
$focus=Get-DwellFocusedAppAvailability $on
Check ($focus.AppSettings -and $focus.Disable -and $focus.Uninstall -and $focus.Trial) 'real eligible installed app actions'
$focus=Get-DwellFocusedAppAvailability $off
Check ($focus.AppSettings -and -not $focus.Disable -and $focus.Uninstall -and -not $focus.Trial) 'disabled user app no duplicate disable or trial'
$ui=[IO.File]::ReadAllText((Join-Path $root App/InterfacePanel.ps1))
Check ($ui -match '\$item.Available=\$item.Enabled' -and $ui -match '-Applicable \{Test-DwellSelectedTrial\}' -and $ui -match 'Start-ExperimentalPackageTrial -Package \$row.Package') 'actual menu hides unrelated focus actions; explicit trial scoped to selected package'
Check ($ui -match 'Test-DwellCurrentGridRow \$selected' -and $ui -match '-Applicable \{\(Test-DwellRetainedRemovalAvailable\) -and -not @\(Get-DwellSelectedPreinstalledCandidates\)\.Count\}') 'actual exact installed settings guard and verified retained removal gate'
"PASS $checks app state and focused actions checks"
$unknown|Add-Member NoteProperty StateVerified $false;$on|Add-Member NoteProperty StateVerified $true;$off|Add-Member NoteProperty StateVerified $true
Check (-not (Test-AppActionable $unknown 'Uninstall user apps') -and (Get-DwellAppState $unknown) -ceq 'Not verified') 'explicit StateVerified false blocks changes'
$modeUi=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root App/InventoryPanel.ps1),[ref]$null,[ref]$null)
foreach($fn in 'Sync-DwellApplicableActionMode','Set-DwellInventoryMode'){
 $n=$modeUi.Find({param($node)$node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $fn},$true)
 . ([scriptblock]::Create($n.Extent.Text))
}
Add-Type 'using System;using System.Collections;public class DwellModeItems62:ArrayList{public void AddRange(object[] a){base.AddRange(a);}} public class DwellModeFixture62{public DwellModeItems62 Items=new DwellModeItems62();public object SelectedItem;}'
$script:ActionMode=[DwellModeFixture62]::new()
$script:ActionMode.Items.AddRange(@('Hide/disable','Uninstall user apps'));$script:ActionMode.SelectedItem='Hide/disable'
$script:DwellCommittedActionMode='Hide/disable';$script:DwellFilterBatch=$false
$script:Rows=$all;$gone.Checked=$false
$mode=Sync-DwellApplicableActionMode @($off)
Check ($mode -ceq 'Uninstall user apps' -and $script:DwellCommittedActionMode -ceq $mode -and $script:ActionMode.Items.Count -eq 1 -and -not $off.Checked) 'one visible actual mode auto selected with no stage'
$mode=Sync-DwellApplicableActionMode @($on,$off)
Check ($mode -ceq 'Uninstall user apps' -and $script:ActionMode.Items.Count -eq 2 -and $script:DwellApplicableActionModeCount -eq 2) 'both applicable modes offered and current retained'
$off.Checked=$true;$mode=Sync-DwellApplicableActionMode @($protected)
Check ($mode -ceq 'Uninstall user apps' -and $script:ActionMode.Items.Count -eq 1 -and $off.Checked) 'staged outside current view retains action and tick, single mode'
$off.Checked=$false;$mode=Sync-DwellApplicableActionMode @($protected)
Check ($mode -ceq 'Uninstall user apps' -and $script:DwellApplicableActionModeCount -eq 0) 'no applicable mode stays disabled without repurposing'
$mode=Sync-DwellApplicableActionMode @() $false
Check ($mode -ceq 'Uninstall user apps' -and $script:DwellApplicableActionModeCount -eq 0 -and -not $script:DwellFilterBatch) 'empty explicit mode scope preserves prior mode and restores event guard'
"PASS $checks total app status, context and applicable mode assertions"
Check (@(View 'All apps' 'Hide/disable' 'fixture.disabled').Count -eq 0) 'text search respects hide-off'
Check (@(View 'All apps' 'Hide/disable' 'fixture.uninstalled').Count -eq 0) 'text search respects unavailable toggle'
$unreadable.Metadata.Installed=$false;$unreadable|Add-Member NoteProperty StateVerified $false
Check ((Test-DwellInstalledForUser $unreadable) -and (Get-DwellAppState $unreadable) -ceq 'Not verified' -and -not (Test-AppActionable $unreadable 'Uninstall user apps')) 'pm-confirmed install with missing dump metadata remains installed but state unknown, no write'
$on.Checked=$true
Check ((@(View 'Selected apps').Package -join ',') -ceq 'fixture.enabled') 'canonical Selected apps filter overrides hide flags without granting stale display row action'
"PASS $checks total status, mode, scope and selection checks"
$luna=Row 'com.amazon.spiderpork' 3;$luna.InstallType='System app'
$id=[pscustomobject]@{Id=('a'*64);Fingerprint='fixture';SDK=30;Model='AFTFixture';Manufacturer='Amazon'}
$scan=[pscustomobject]@{Identity=$id;Rows=@($luna);HomeCandidates=@();AccessibilityPackages=@()}
Check (@(Get-DwellRetainedRemovalCandidates $scan).Count -eq 1) 'confirmed optional firmware app offers read-only eligibility check independent of recommended plan'
$luna.OemRefused=$true;Check (@(Get-DwellRetainedRemovalCandidates $scan).Count -eq 0) 'OEM refused app cannot offer retained removal check'
$luna.OemRefused=$false;$scan.HomeCandidates=@($luna.Package)
Check (@(Get-DwellRetainedRemovalCandidates $scan).Count -eq 0) 'home candidate cannot offer removal check'
"PASS $checks total app and retained candidate checks"
