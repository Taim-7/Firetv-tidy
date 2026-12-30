#requires -Version 5.1
# Actual parser, scan entrypoint and resize policy; synthetic package output only.
Set-StrictMode -Version 2.0
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root App/Engine.ps1)
. (Join-Path $root App/Inventory.ps1)
Import-Catalogue (Join-Path $root App/catalogue.json)
$script:n=0
function Check([bool]$OK,[string]$Name){if(-not $OK){throw ('FAIL '+$Name)};$script:n++;"PASS $Name"}
function ExpectRefusal([scriptblock]$action,[string]$name){$blocked=$false;try{$null=& $action}catch{$blocked=$true};Check $blocked $name}
function Make-Package([string]$Package,[string]$UserState='', [string]$OtherState='', [string]$Flag='SYSTEM'){
    return ("  Package [$Package] (fixture):`n    pkgFlags=[ $Flag ]`n    userId=11024`n    versionName=1.0`n    codePath=/system/app/fixture`n    lastUpdateTime=2026-12-01`n"+$(if($UserState){"    User 0: $UserState`n"}else{''})+$(if($OtherState){"    User 10: $OtherState`n"}else{''}))
}
$dump='Packages:'+"`n"+
    (Make-Package 'com.amazon.tv.launcher' 'installed=true hidden=false enabled=0 suspended=false')+
    (Make-Package 'example.active' 'installed=true hidden=false enabled=1' '' '')+
    (Make-Package 'example.disabled' 'installed=true hidden=false enabled=3' '' '')+
    (Make-Package 'example.hidden' 'installed=true hidden=true enabled=1' '' '')+
    (Make-Package 'com.amazon.spiderpork' 'installed=false hidden=false enabled=0')+
    (Make-Package 'example.absent' 'installed=false hidden=false enabled=0' '' '')+
    (Make-Package 'example.omitted' 'hidden=false enabled=0')+
    (Make-Package 'example.otheruser' '' 'installed=false hidden=false enabled=0')+
    (Make-Package 'example.conflict' 'installed=false hidden=false enabled=1')+
    (Make-Package 'example.thirdconflict' 'installed=false hidden=false enabled=1')+
    (Make-Package 'example.disabledconflict' 'installed=false hidden=false enabled=3')+
    (Make-Package 'example.missingstate' 'installed=true hidden=false')+
    (Make-Package 'example.conflictingstate' 'installed=true hidden=false enabled=3')+
    (Make-Package 'example.missinghidden' 'installed=true enabled=1')+
    (Make-Package 'example.pmconfirmed' 'hidden=false enabled=1')+
    "Hidden system packages:`n"+(Make-Package 'example.factorycopy' 'installed=false hidden=false enabled=0')
$script:dump=$dump
$script:all=@('com.amazon.tv.launcher','example.active','example.disabled','example.conflict','example.missingstate','example.conflictingstate','example.missinghidden','example.pmconfirmed')
$script:third=@('example.active','example.disabled','example.thirdconflict')
$script:disabled=@('example.disabled','example.disabledconflict')
$script:tv=[pscustomobject]@{Id=('a'*64);Fingerprint='same';Model='Synthetic Fire TV';SDK=30;Device='fixture';Manufacturer='Amazon'}
$script:commands=[Collections.Generic.List[string]]::new()
function Assert-DeviceReady {}
function Get-DeviceIdentity {$script:tv}
function Get-ActiveAccessibilityPackages {return @{}}
function Get-DataStorage {return [pscustomobject]@{FreePercent=30}}
function Get-KnownPackageRefusals($Identity,$Method,$Root,[ref]$DefinitiveRefusals){$DefinitiveRefusals.Value=@{};return @{}}
function Invoke-Adb {throw 'No ADB process is allowed in fixture'}
function Invoke-TV([string]$Command,[switch]$AllowFailure,[int]$TimeoutSeconds=35){
 $script:commands.Add($Command)
 $out=switch -CaseSensitive ($Command) {
  'pm list packages --user 0' {(@($script:all|ForEach-Object{'package:'+$_}) -join "`n")}
  'pm list packages -3 --user 0' {(@($script:third|ForEach-Object{'package:'+$_}) -join "`n")}
  'pm list packages -d --user 0' {(@($script:disabled|ForEach-Object{'package:'+$_}) -join "`n")}
  'dumpsys package' {$script:dump}
  'cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME' {'com.amazon.tv.launcher/.Home'}
  'cmd package query-activities --brief -a android.intent.action.MAIN -c android.intent.category.HOME' {'com.amazon.tv.launcher/.Home'}
  'cat /proc/meminfo' {'MemTotal: 100'}
  default {throw "Unexpected read or mutation: $Command"}
 }
 return [pscustomobject]@{Code=0;Out=[string]$out;Error=''}
}
$meta=ConvertFrom-PackageDump $dump
Check ($meta['example.absent'].InstalledRead -and -not $meta['example.absent'].Installed) 'explicit User0 installed=false is read, not guessed'
Check (-not $meta['example.omitted'].InstalledRead -and -not $meta['example.otheruser'].InstalledRead) 'missing User0 field and another user cannot be interpreted as uninstalled'
Check (-not $meta.ContainsKey('example.factorycopy')) 'hidden factory package section not considered live'
$scan=Get-DeviceScan
$known=@($scan.UninstalledRows|ForEach-Object Package)
Check ($known.Count -eq 2 -and 'example.absent' -cin $known -and 'com.amazon.spiderpork' -cin $known) 'only explicit absent user0 packages with agreement of all independent installed lists displayed'
Check (@($scan.UninstalledRows|Where-Object {$_.CanChange -or $_.CanUninstall -or $_.TrialEligible -or $_.Checked -or $_.Suggested -or $_.Metadata.Installed -or -not $_.UninstalledForUser -or -not $_.InstalledForUserKnown}).Count -eq 0) 'all uninstalled records view-only with no stage flags'
Check (@($scan.Rows|Where-Object Package -CIn $known).Count -eq 0) 'mutating engine Rows excludes observed uninstalled records'
Check (@($scan.Rows|Where-Object Package -CEQ 'example.hidden')[0].Hidden) 'installed but hidden package correctly remains installed inventory'
$conflict=@($scan.Rows|Where-Object Package -CEQ 'example.conflict')[0]
Check (-not $conflict.InstalledForUserKnown -and -not $conflict.StateVerified -and -not $conflict.CanChange -and -not $conflict.CanUninstall) 'contradictory explicit installed=false/pm installed remains unverified and action-free'
foreach($p in 'example.missingstate','example.conflictingstate','example.missinghidden','example.pmconfirmed'){
 $row=@($scan.Rows|Where-Object Package -CEQ $p)[0]
 Check ($row.InstalledForUserKnown -and -not $row.StateVerified -and -not $row.CanChange -and -not $row.CanUninstall) "actual installed evidence retained but uncertain state action-free: $p"
}
foreach($p in 'example.active','example.disabled','example.hidden'){
 $row=@($scan.Rows|Where-Object Package -CEQ $p)[0]
 Check ($row.InstalledForUserKnown -and $row.StateVerified) "verified user state: $p"
}
Check ($script:commands.Count -eq 7) 'new read-only uninstalled status uses existing scan commands only'
ExpectRefusal {New-ChangePlan $scan @('example.absent')} 'absent app cannot be staged through actual change plan'
ExpectRefusal {New-UninstallPlan $scan @('example.absent')} 'absent app cannot be staged through actual uninstall plan'
$tokens=$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root App/FireTV-Tidy.ps1),[ref]$tokens,[ref]$errors)
if($errors.Count){throw $errors}
foreach($name in 'Get-DwellDisplayInventoryRows','Test-DwellCurrentGridRow'){
 $fn=$ast.Find({param($a)$a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -ceq $name},$true)
 . ([scriptblock]::Create($fn.Extent.Text))
}
$script:Scan=$scan;$script:Rows=$scan.Rows
Check (@(Get-DwellDisplayInventoryRows).Count -eq $scan.Rows.Count+$scan.UninstalledRows.Count) 'display combines observed records, engine selected rows unchanged'
Check (-not (Test-DwellCurrentGridRow $scan.UninstalledRows[0])) 'actual stage event rejects read-only display row identity'
Check (Test-DwellCurrentGridRow $scan.Rows[0]) 'actual current installed identity route remains intact'
$display=@(Get-DwellDisplayInventoryRows)
Check (@(Get-InventoryView $display 'Uninstalled for this user' '' 'State, then name').Count -eq 2) 'actual scan view filter lists verified absent rows only'
Check (@(Get-InventoryView $display 'Installed apps' 'example.pmconfirmed' 'Name').Count -eq 1 -and @(Get-InventoryView $display 'Not verified' 'example.pmconfirmed' 'Name').Count -eq 1) 'known installed but unreadable state belongs to both accurate filters'
Check ((Get-DwellDisplayedAppState @($scan.Rows|Where-Object Package -CEQ 'example.pmconfirmed')[0]) -ceq 'Installed - state not verified') 'known installation and uncertain state explicitly distinguished in table'
$sorted=@(Get-InventoryView $display 'All apps' '' 'Eligible first' -Mode 'Hide/disable')
$eligibleTotal=@($sorted|Where-Object {Test-AppActionable $_ 'Hide/disable'}).Count
Check ($eligibleTotal -gt 0 -and @( $sorted | Select-Object -First $eligibleTotal | Where-Object {-not (Test-AppActionable $_ 'Hide/disable')} ).Count -eq 0) 'eligible-first sort prioritizes actual applicable mode, not lexical status'
Check (@(Get-InventoryView $display 'All apps' 'example.disabled' 'Name' -HideOff).Count -eq 0 -and @(Get-InventoryView $display 'Disabled apps' 'example.disabled' 'Name' -HideOff).Count -eq 1) 'combined search respects hide toggle; explicit disabled state preset deliberately reveals'
Check (@(Get-DwellApplicableActionModes $scan.Rows @($scan.UninstalledRows+$conflict) 'Hide/disable').Count -eq 0) 'actual absent and contradictory selection cannot offer either mode'
$main=[IO.File]::ReadAllText((Join-Path $root App/FireTV-Tidy.ps1))
Check ($main.IndexOf('function Get-DwellDisplayInventoryRows') -lt $main.IndexOf("Write-StartupStage 'Building LauncherPanel.ps1'")) 'display helper defined before construction-time panels'
$show=$ast.Find({param($a)$a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -ceq 'Show-Rows'},$true).Extent.Text
Check (($ast.Find({param($a)$a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -ceq 'Get-DwellVisibleInventoryRows'},$true).Extent.Text.Contains('-SelectionFirst')) -and $show.Contains('Get-DwellVisibleInventoryRows') -and -not $show.Contains('Sync-DwellApplicableActionMode') -and $show.IndexOf('Get-DwellGridEditPlan') -lt $show.IndexOf('Bind-DwellInventoryGridRow')) 'selection-first filtering before row reconciliation/binding without mode coercion'
Check ($show.Contains('$hideVisible=$false') -and $show.Contains('$removeVisible=$false')) 'duplicate row action columns hidden; reviewed action in footer'
$fixtureScan=$scan;$script:Scan=$null;Check (@(Get-DwellDisplayInventoryRows).Count -eq 0) 'disconnection clears installed and observed absent display'
$uiAst=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root App/InterfacePanel.ps1),[ref]$tokens,[ref]$errors)
if($errors.Count){throw $errors}
$fn=$uiAst.Find({param($a)$a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -ceq 'Set-DwellGridSizingPolicy'},$true)
. ([scriptblock]::Create($fn.Extent.Text))
foreach($name in 'Apps','Overview','DNS','Settings','Setup','App picker'){
 $c=[pscustomobject]@{AllowUserToResizeColumns=$true;AllowUserToResizeRows=$true;RowHeadersWidthSizeMode='EnableResizing';ColumnHeadersHeightSizeMode='EnableResizing';RowTemplate=[pscustomobject]@{Resizable='True'};Columns=@([pscustomobject]@{Resizable='True';SortMode='Automatic';Width=100},[pscustomobject]@{Resizable='NotSet';SortMode='NotSortable';Width=60});AutoSizeRowsMode='DisplayedCellsExceptHeaders';AutoSizeColumnsMode='Fill';ScrollBars='Both'}
 Set-DwellGridSizingPolicy $c;Set-DwellGridSizingPolicy $c
 Check (-not $c.AllowUserToResizeColumns -and -not $c.AllowUserToResizeRows -and $c.RowHeadersWidthSizeMode -ceq 'DisableResizing' -and $c.ColumnHeadersHeightSizeMode -ceq 'AutoSize' -and $c.RowTemplate.Resizable -ceq 'False' -and @($c.Columns|Where-Object Resizable -CNE 'False').Count -eq 0) "$name real policy disables every divider"
 Check ($c.Columns[0].SortMode -ceq 'Automatic' -and $c.Columns[0].Width -eq 100 -and $c.AutoSizeColumnsMode -ceq 'Fill' -and $c.ScrollBars -ceq 'Both') "$name preserves sorting, sizes and scrolling"
}
$theme=$uiAst.Find({param($a)$a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -ceq 'Set-TidyTheme'},$true).Extent.Text
Check ([regex]::Matches($theme,'Set-DwellGridTextLayout \$Control').Count -eq 2) 'actual dark and high-contrast theme branches apply same sizing/text policy'
Check ($uiAst.Find({param($a)$a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -ceq 'Set-DwellGridTextLayout'},$true).Extent.Text -match 'Set-DwellGridSizingPolicy \$Control') 'actual theme invokes policy, not a forced cursor or fake hit test'
$refreshFn=$uiAst.Find({param($a)$a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -ceq 'Refresh-AfterDeviceChange'},$true)
$restoreFn=$uiAst.Find({param($a)$a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -ceq 'Restore-DwellManualStage'},$true)
. ([scriptblock]::Create($refreshFn.Extent.Text));. ([scriptblock]::Create($restoreFn.Extent.Text))
$script:ActionMode=[pscustomobject]@{SelectedItem='Uninstall user apps'}
$active=@($fixtureScan.Rows|Where-Object Package -CEQ 'example.active')[0]
$active.CanUninstall=$true
$active.Checked=$true
$snapshot=[pscustomobject]@{Identity=$fixtureScan.Identity;Mode='Uninstall user apps';Rows=@([pscustomobject]@{Package=$active.Package;Checked=$true})}
$freshRow=$active.PSObject.Copy();$freshRow.Checked=$false
$script:freshMock=[pscustomobject]@{Identity=$fixtureScan.Identity;Rows=@($freshRow)}
$script:Rows=$fixtureScan.Rows;$script:Scan=$fixtureScan;$script:DeviceInfo=[pscustomobject]@{Text=''};$script:CancelRequested=$false
$script:boundWithStage=$false
function Reset-DeviceViewScope($identity){}
function Show-Rows{}
function Get-DeviceScan{return $script:freshMock}
function Show-Scan($fresh){$script:Scan=$fresh;$script:boundWithStage=$fresh.Rows[0].Checked}
Check ((Refresh-AfterDeviceChange $fixtureScan.Identity 'fixture' $snapshot) -and $script:boundWithStage -and $freshRow.Checked) 'eligible same-device manual stage restored before refreshed mode binding'
"PASS $script:n total current-user scan, view isolation and grid sizing checks. Real source with local fixtures; Windows cursor render not claimed."
