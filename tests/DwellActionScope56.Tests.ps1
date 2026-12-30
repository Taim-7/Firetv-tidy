# Actual Manager scope wording and reviewed Apps-only route without a TV or WinForms.
$ErrorActionPreference='Stop';$root=Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'App/Engine.ps1')
. (Join-Path $root 'App/Inventory.ps1')
$script:n=0
function Check($v,[string]$msg){if(-not $v){throw $msg};$script:n++}
function SourceFunction($file,$name){$t=$e=$null;$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root $file),[ref]$t,[ref]$e);if($e.Count){throw ($e -join ';')};$where=$ast.Find({param($node)$node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $name},$true);return $where.Extent.Text}
$disable=Get-DwellActionPresentation 'Hide/disable' 'Disable' 1
$hide=Get-DwellActionPresentation 'Hide/disable' 'Hide' 2
$remove=Get-DwellActionPresentation 'Uninstall user apps' 'Disable' 3
$unknown=Get-DwellActionPresentation 'Hide/disable' '' 0
Check ($disable.ModeText -ceq 'Disable on TV' -and $disable.Review -ceq 'Review disabling 1 app…' -and $disable.Effect -match 'Data stays' -and $disable.HomeOnly -match 'Hide from Home') 'Modern system disable precisely scoped'
Check ($hide.ModeText -ceq 'Hide on TV lists (legacy)' -and $hide.Review -ceq 'Review hiding 2 apps…' -and $hide.Effect -match 'not just Dwell') 'Legacy system visibility differs from launcher tile hiding'
Check ($remove.ModeText -ceq 'Uninstall for this user' -and $remove.Review -ceq 'Review uninstalling 3 apps…' -and $remove.Effect -match 'Undo cannot restore') 'Uninstall data deletion and non-reversible normal Undo stated'
Check ($unknown.Review -ceq 'Review selected apps…' -and -not $unknown.CellText -and $unknown.Effect -match 'scan first') 'No assumed device capability before scan'
$row=[pscustomobject]@{Package='com.fixture.app';Label='Fixture';State=1;Hidden=$false;CanChange=$true;CanUninstall=$true;Checked=$true;Decision='Optional';Description='Fixture optional app'}
Check ((Get-DwellDisplayedProposedAction $row 'Hide/disable' 'Disable') -ceq 'Disable on TV') 'Proposed column actual modern action'
Check ((Get-DwellDisplayedProposedAction $row 'Hide/disable' 'Hide') -ceq 'Hide on TV lists') 'Proposed column actual legacy action'
Check ((Get-DwellDisplayedProposedAction $row 'Uninstall user apps' 'Disable') -ceq 'Uninstall for this user') 'Proposed column actual per-user uninstall'
$row.Hidden=$true;Check ((Get-DwellDisplayedAppState $row) -ceq 'Hidden on TV lists') 'Accurate TV hidden state';$row.Hidden=$false;$row.State=3;Check ((Get-DwellDisplayedAppState $row) -ceq 'Disabled on TV') 'Accurate disabled state';$row.State=1
$row.Decision='Protected';Check ((Get-DwellDisplayedProposedAction $row 'Uninstall user apps' 'Disable') -ceq 'Keep on') 'No protected removal even with stale checked/eligible flags';$row.Decision='Optional'
# Actual Apply-Selection function: explicit Apps-only scope cannot stage hidden settings ticks.
. ([scriptblock]::Create((SourceFunction 'App/FireTV-Tidy.ps1' 'Apply-Selection')))
$script:Rows=@($row);$script:Scan=[pscustomobject]@{Identity=[pscustomobject]@{Id='fixture';Fingerprint='fixture';Model='Fixture TV';Build='Fixture'};RetryHideRefusals=$false;PackageMethod='Disable';Rows=$script:Rows}
$script:ActionMode=[pscustomobject]@{SelectedItem='Hide/disable'};$script:Half=[pscustomobject]@{Checked=$true};$script:Dns=[pscustomobject]@{Checked=$true};$script:reads=0;$script:reviews=0;$script:write=0;$script:Captured=$null
function Get-DeviceScan([switch]$RetryHideRefusals){$script:reads++;return $script:Scan}
function New-ReviewPlan($fresh,$pkgs,[switch]$HalfAnimations,[string]$DnsProviderId){$script:Captured=[pscustomobject]@{Packages=$pkgs;Half=$HalfAnimations.IsPresent;Dns=$DnsProviderId};[pscustomobject]@{Operations=@([pscustomobject]@{Kind='Package';Label='Fixture';Name='com.fixture.app'});SkippedSettings=@()}}
function Get-SelectedDnsProviderId{throw 'Apps-only review must not read staged DNS selection'}
function Confirm-Plan($Title,$Text,$Button){$script:reviews++;$script:ReviewTitle=$Title;$script:ReviewText=$Text;$script:ReviewButton=$Button;return $false}
function Invoke-ChangePlan{$script:write++;throw 'Cancel must not write'}
function Invoke-TV{throw 'No TV calls expected'}
Apply-Selection -AppsOnly
Check ($script:reads -eq 1 -and $script:reviews -eq 1 -and $script:write -eq 0 -and -not $script:Captured.Half -and -not $script:Captured.Dns -and @($script:Captured.Packages).Count -eq 1) 'One actual Apps-only preview, no unrelated settings, cancel no writes'
Check ($script:ReviewTitle -ceq 'Review disabling 1 app' -and $script:ReviewButton -ceq 'Disable these on TV' -and $script:ReviewText -match 'does not alter DNS, animation' -and $script:ReviewText -match 'Undo reviews restoring') 'Actual confirmation names effects and matching restoration'
$row.Checked=$false;$failed=$false;try{Apply-Selection -AppsOnly}catch{$failed=$_.Exception.Message -match 'Select an eligible app'};Check ($failed -and $script:reads -eq 1 -and $script:reviews -eq 1 -and $script:write -eq 0) 'No eligible selection cannot review or apply legacy settings'
$main=Get-Content (Join-Path $root 'App/FireTV-Tidy.ps1') -Raw;$ui=Get-Content (Join-Path $root 'App/InterfacePanel.ps1') -Raw;$panel=Get-Content (Join-Path $root 'App/InventoryPanel.ps1') -Raw
Check ($ui.Contains('Apply-Selection -AppsOnly -RequestedMode') -and $main.Contains('Get-DwellReviewChoiceText')) 'Real GUI binds specific scoped action'
Check ($main.Contains('$script:ActionMode.FormattingEnabled=$true') -and $main.Contains('$script:ActionMode.Add_Format') -and $ui.Contains('$script:ActionMode.AccessibleDescription=$presentation.Effect')) 'Real combo display and accessibility effects'
Check ($ui.Contains('$apply.Enabled=($available -and $off.CanReview)') -and $ui.Contains('$tickVisible.Enabled=($available -and $pick.SelectRemaining -gt 0)')) 'No selected protected-only view review or select enabled'
Check ($ui.Contains('Set-TidyActionMenu $retainedAppsMenu @(') -and $ui.Contains('New-TidyMenuItem ''Check optional preinstalled removal…'' {Start-RetainedOptionalRemoval} $null $true -Applicable {(Test-DwellRetainedRemovalAvailable) -and -not @(Get-DwellSelectedPreinstalledCandidates).Count}') -and $ui.Contains('$actions.Controls.AddRange(@($apply,$reviewUninstall,$reviewPreinstalled,$retainedAppsMenu))') -and -not $ui.Contains('$actions.Controls.AddRange(@($script:ActionMode,$tickVisible,$clear,$suggest,$apply,$removeRetained))') -and $panel.Contains('$fresh=Get-ReviewedDeviceScan') -and $panel.Contains('$eligible=@(New-RetainedOptionalRemovalPlan $fresh)') -and $panel.Contains('if(-not $eligible.Count){Show-Problem') -and $panel.Contains("Confirm-Plan 'Review optional preinstalled app removal'")) 'Optional system uninstall is a distinct eligibility-checked Preinstalled apps menu, never a protected-row direct action'
Check ($ui.Contains('$appEffectHint.AccessibleName') -and $ui.Contains('$presentation.HomeOnly')) 'Dwell tile-local scope described at selection'
Check ($main.Contains('IsUsableImage($grid.Rows[$i].Cells[''Icon''].Value)') -and $main.Contains('$on=([bool]$Row.Checked -and (Test-DwellReviewSelectable $Row))')) 'Invalid artwork repaired and stale protected checked state not rendered'
Check ($panel.Contains('DwellFilterBatch') -and $panel.Contains('Review uninstall…')) 'Batch mode change and retained confirmation scoped'
"Dwell action scope: $script:n checks passed (actual source/offline fixture; not native WinForms or live TV)."
