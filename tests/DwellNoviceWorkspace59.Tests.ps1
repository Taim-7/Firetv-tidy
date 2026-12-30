$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root App/Engine.ps1)
. (Join-Path $root App/Inventory.ps1)
$main=[IO.File]::ReadAllText((Join-Path $root App/FireTV-Tidy.ps1))
$ui=[IO.File]::ReadAllText((Join-Path $root App/InterfacePanel.ps1))
$inv=[IO.File]::ReadAllText((Join-Path $root App/InventoryPanel.ps1))
$checks=0
function Check([bool]$Ok,[string]$Name){if(-not $Ok){throw "FAIL $Name"};$script:checks++;"PASS $Name"}
foreach($file in @('FireTV-Tidy.ps1','InterfacePanel.ps1','InventoryPanel.ps1')){
 $t=$null;$e=$null;$a=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root "App/$file"),[ref]$t,[ref]$e);Check ($e.Count -eq 0) "Parse $file"
 foreach($n in $a.FindAll({param($x)$x -is [Management.Automation.Language.FunctionDefinitionAst]},$true)){
 if($n.Name -cin @('Set-DwellInventoryMode','Show-DwellSelectedApps','Update-DwellFocusedAppActions','Get-DwellWrapHeight','Queue-InventorySearch')){. ([scriptblock]::Create($n.Extent.Text))}
 }
}
$script:Busy=$false;$script:Scan=[pscustomobject]@{};$script:Filling=$false;$script:DwellFilterBatch=$false
$script:ActionMode=[pscustomobject]@{SelectedItem='Hide/disable'};$script:DwellCommittedActionMode='Hide/disable'
$script:Grid=[pscustomobject]@{Columns=@{Tick=[pscustomobject]@{HeaderText=''}}}
$script:Rows=@([pscustomobject]@{Package='example.a';Checked=$true;State=1;Hidden=$false;CanChange=$true;CanUninstall=$true;Decision='Optional'},[pscustomobject]@{Package='example.b';Checked=$false;State=1;Hidden=$false;CanChange=$true;CanUninstall=$true;Decision='Optional'})
$script:calls=0;$script:statusCalls=0
function Show-Rows {$script:calls++}
function Update-TaskIndicator {$script:statusCalls++}
$script:ActionMode.SelectedItem='Uninstall user apps';Set-DwellInventoryMode
Check ($script:ActionMode.SelectedItem -ceq 'Hide/disable' -and $script:Rows[0].Checked -and $script:calls -eq 0 -and $script:statusCalls -eq 1) 'changing action preserves existing staging and requests review or clear; no repaint'
$script:Rows[0].Checked=$false;$script:ActionMode.SelectedItem='Uninstall user apps';Set-DwellInventoryMode
Check ($script:ActionMode.SelectedItem -ceq 'Uninstall user apps' -and $script:DwellCommittedActionMode -ceq 'Uninstall user apps' -and $script:calls -eq 1) 'empty stage allows a new mode with one render'
$script:DwellFilterBatch=$true;$script:ActionMode.SelectedItem='Hide/disable';Set-DwellInventoryMode;$script:DwellFilterBatch=$false
Check ($script:DwellCommittedActionMode -ceq 'Hide/disable' -and $script:calls -eq 1) 'owned programmatic action mode staged by controller does not double render'
$script:Rows[0].Checked=$true;$script:Search=[pscustomobject]@{Text='test'};$script:Filter=[pscustomobject]@{SelectedItem='All apps'}
Show-DwellSelectedApps
Check ($script:Search.Text -eq '' -and $script:Filter.SelectedItem -eq 'Selected apps' -and $script:Rows[0].Checked -and $script:calls -eq 2 -and -not $script:DwellFilterBatch) 'selected apps route preserves stage and issues one render; no mutation'
$script:Busy=$true;Show-DwellSelectedApps;Check ($script:calls -eq 2) 'busy selected list does nothing'
$script:Busy=$false;$appSettings=[pscustomobject]@{Enabled=$false};$copyPackage=[pscustomobject]@{Enabled=$false}
function Get-SelectedInventoryRow {return $script:Rows[0]}
function Test-DwellCurrentGridRow($row){return [object]::ReferenceEquals($row,$script:Rows[0])}
Update-DwellFocusedAppActions;Check ($appSettings.Enabled -and $copyPackage.Enabled) 'row focus updates only two contextual actions'
$script:Busy=$true;Update-DwellFocusedAppActions;Check (-not $appSettings.Enabled -and -not $copyPackage.Enabled) 'busy focus cannot enable actions'
Check ($main -match '(?s)Add_SelectionChanged\(\{\s*if.*?Show-SelectedAppDetails;Update-DwellFocusedAppActions\s*\}\)' -and $main -notmatch 'Show-SelectedAppDetails;Update-InventoryActions') 'actual row event avoids complete selection/feature recomputation'
Check ($ui -match '\$modeBar.Controls.AddRange\(@\(\(New-Text ''TV action''\),\$script:ActionMode,\$tickVisible,\$clear,\$suggest,' -and $ui -match '\$actions.Controls.AddRange\(@\(\$apply,\$retainedAppsMenu\)\)') 'selection action above table; sole confirmation entry at footer'
Check ($ui -match '\$filters.Controls.AddRange\(@\(\(New-Text ''Search''\),\$script:Search,\$script:Filter,\$clearSearch,\$showAllApps,\$refreshScan,' -and $ui -match '\$script:Details.Visible=\$false') 'search refresh and details affordance; default dense no detail pane'
Check ($ui -match 'Review-ManualAutomaticSetup' -and $ui -match "New-TidyMenuItem 'Check optional preinstalled removal" -and $ui -match "New-TidyMenuItem 'Keep removed list" -and $ui -match 'Start-DwellRestoreHome' -and $ui -match 'Start-DwellHomeButtonReview') 'all reviewed alternative tools retained'
foreach($spec in @(@(1024,720,1.25),@(1366,850,1.25),@(1920,1080,1.5))){
 $w=$spec[0];$h=$spec[1];$s=$spec[2]
 # Actual layout control widths and 8px margins, using framework-equivalent wrap algorithm.
 $inner=$w-[int](54*$s);$itemH=[int](44*$s)
 $search=@(57,208,164,78,93,128,108,132,114)|ForEach-Object {[pscustomobject]@{Width=[int]($_*$s);Height=$itemH;Visible=$true;BreakAfter=$false}}
 $mode=@(72,226,153,100,146)|ForEach-Object {[pscustomobject]@{Width=[int]($_*$s);Height=$itemH;Visible=$true;BreakAfter=$false}}
 $nav=@(100,136,88,107,136,134,148)|ForEach-Object {[pscustomobject]@{Width=[int]($_*$s);Height=$itemH;Visible=$true;BreakAfter=$false}}
 $used=(Get-DwellWrapHeight $search $inner)+(Get-DwellWrapHeight $mode $inner)+(Get-DwellWrapHeight $nav $inner)+[int](30*$s+50*$s+44*$s+35*$s+30*$s+20*$s)
 Check (($h-$used) -ge [int](96*$s)) "source-modeled minimum app viewport at $w x $h $s scale"
}
"PASS $checks novice workflow and modeled geometry assertions (not WinForms native)"
