# Scope behavior against the actual pure functions, not a fake GUI or invented TV.
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '../App/Engine.ps1')
. (Join-Path $PSScriptRoot '../App/Inventory.ps1')
function Check($ok,[string]$message){if(-not $ok){throw $message};Write-Output "PASS: $message"}
function Row($package,$type='User app',$decision='Optional',$change=$true,$uninstall=$true,$installed=$true,$requested=$false){
    [pscustomobject]@{Package=$package;Label=$package;InstallType=$type;Decision=$decision;CanChange=$change;CanUninstall=$uninstall;State=0;Hidden=$false;HiddenRead=$true;StateLabel='Enabled';StateVerified=$true;InstalledForUserKnown=$true;InstalledForUser=$installed;UninstalledForUser=(-not $installed);Metadata=[pscustomobject]@{Installed=$installed};Checked=$false;RequestedVisible=$requested;Suggested=$false;Category='Fixture';Description='';Sources=@()}
}
$stock=Row 'com.amazon.tv.launcher' 'System app' 'Protected' $false $false
$dwell=Row 'org.firetvtidy.apps' 'User app' 'Protected' $false $false
$project=Row 'com.spocky.projengmenu' 'User app' 'Protected' $false $false
$actual=Row 'org.example.home' 'User app' 'Protected' $false $false
$system=Row 'com.android.systemui' 'System app' 'Protected' $false $false
$web=Row 'com.amazon.tv.website_launcher' 'System app' 'Optional' $true $false
$unknown=Row 'org.example.launcher' 'User app' 'Optional' $true $true
$requested=Row 'com.android.settings' 'System app' 'Protected' $false $false $true $true
$unread=Row 'org.example.unknownsys' 'System app' 'Protected' $false $false
$gone=Row 'me.efesser.flauncher' 'User app' 'Protected' $false $false $false
$apps=@($stock,$dwell,$project,$actual,$system,$web,$unknown,$requested,$unread,$gone)
$scan=[pscustomobject]@{Rows=$apps;HomeResolverComponent='org.example.home/.Home';ReportedHomeComponents=@('org.example.home/.Home','org.example.bad;cmd/.Home','android/com.android.internal.app.ResolverActivity','org.example.MISTAKE/no spaces')}
$reported=Get-DwellReportedLauncherPackages $scan
Check ($reported.Count -eq 1 -and $reported.ContainsKey('org.example.home')) 'only a valid actual system HOME component becomes a recognised launcher'
$ordinary=@(Get-DwellScopedInventory $apps 'Apps' $reported)
Check (($ordinary.Package -join '|') -ceq 'com.amazon.tv.website_launcher|org.example.launcher|com.android.settings|org.example.unknownsys') 'ordinary apps excludes 4 launchers and protected background system, keeps ordinary web/app, requested and unknown system'
Check (@(Get-DwellScopedInventory $apps 'Installed apps' $reported).Count -eq 4) 'routine installed-state view remains ordinary'
Check (@(Get-DwellScopedInventory $apps 'All apps' $reported).Count -eq $apps.Count) 'all apps remains a complete opt-in inventory'
$launchers=@(Get-DwellScopedInventory $apps 'Launchers' $reported)
Check (($launchers.Package -join '|') -ceq 'com.amazon.tv.launcher|org.firetvtidy.apps|com.spocky.projengmenu|org.example.home') 'only present installed launcher entries shown; no uninstalled or guessed launcher'
Check (@($launchers | Where-Object {Test-AppActionable $_ 'Hide/disable'}).Count -eq 0 -and @($launchers|Where-Object {Test-AppActionable $_ 'Uninstall user apps'}).Count -eq 0) 'all recognised installed HOME candidates remain protected against staging'
Check ((Test-DwellHasOtherLaunchers $scan) -and -not (Test-DwellHasOtherLaunchers ([pscustomobject]@{Rows=@($stock,$dwell,$gone)})) -and -not(Test-DwellHasOtherLaunchers $null)) 'contextual launcher category exists only for verified other installed launcher'
Check ((Test-DwellHasInstalledPackage $scan 'com.spocky.projengmenu') -and -not(Test-DwellHasInstalledPackage $scan 'me.efesser.flauncher')) 'contextual Projectivy/helper menus see only actual installed packages'
Check (@(Get-InventoryView $ordinary 'Apps' 'org.example.launcher').Count -eq 1) 'ordinary search never infers an app is launcher merely from package suffix'
$unknown.Checked=$true
Check (@(Get-DwellScopedInventory $apps 'Selected apps' $reported).Count -eq $apps.Count -and @(Get-InventoryView $apps 'Selected apps').Count -eq 1) 'selected state stays accessible across scopes'
Check ((Get-InventoryViewScope 'Launchers' '').RevealUnavailable -and (Get-InventoryViewScope 'Launchers' '').RevealOff) 'explicit protected launcher view is not hidden by ordinary hide-off/eligible filters'
$ui=Get-Content (Join-Path $PSScriptRoot '../App/InterfacePanel.ps1') -Raw
$app=Get-Content (Join-Path $PSScriptRoot '../App/FireTV-Tidy.ps1') -Raw
Check ($app -match "Filter.Items.AddRange\(@\('Apps','All apps'" -and $ui -match "Filter.SelectedItem='Apps'" -and $app -match 'Update-DwellInventoryScopeChoices') 'default and Reset filters return to ordinary Apps, all apps reachable'
Check ($ui -match "New-TidyMenuItem 'Show installed launchers'.*Test-DwellHasOtherLaunchers" -and $ui -match "New-TidyMenuItem 'Open installed Projectivy'.*Test-DwellHasOpenablePackage" -and $ui -notmatch "New-TidyMenuItem 'Other launcher apps") 'normal launcher menu only exposes verified installed alternatives, not a catalogue of uninstalled apps'
Check ($ui -match 'New-TidyMenuItem ''Open Amazon Home once''' -and $ui -match '\$homeButtons.Controls.AddRange\(@\(\$useDwellHome,\$verifyDwellHome,\$simpleApps,\$restoreStock,\$projectMenu\)\)') 'stock recovery and standard Home verification remain direct'
Check ($ui -notmatch "New-TidyMenuItem 'Install or update supplied Projectivy" -and $ui -match "New-TidyMenuItem 'Open installed Home on Fire'.*Test-DwellHasOpenablePackage") 'no normal-menu offer to install alternatives or enable redirect'
$project.State=2
Check ((Test-DwellHasInstalledPackage $scan 'com.spocky.projengmenu') -and -not(Test-DwellHasOpenablePackage $scan 'com.spocky.projengmenu')) 'disabled launcher remains visible for status, but is not offered an open action'
$base=@(Get-DwellInventoryFilterChoices $false $false)
$context=@(Get-DwellInventoryFilterChoices $false $true)
$advanced=@(Get-DwellInventoryFilterChoices $true $false)
Check ($base.Count -eq 11 -and $context.Count -eq 12 -and $context[2] -ceq 'Launchers' -and $advanced.Count -eq 21) '11 ordinary filters plus installed launcher when relevant; advanced choices still accessible'
Check (@(Get-DwellInventoryFilterChoices $false $false 'Protected').Count -eq 12 -and (Get-DwellInventoryFilterChoices $false $false 'Protected') -ccontains 'Protected') 'collapsing filters retains the currently selected advanced view'
Check ($ui.Contains('-not @(Get-DwellSelectedPreinstalledCandidates).Count') -and $ui.Contains('Start-DwellSelectedPreinstalledReview')) 'general preinstalled picker is suppressed when selected direct route available'
Write-Output '19 Manager scope and menu checks passed.'
