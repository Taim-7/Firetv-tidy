Set-StrictMode -Version 2.0
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$tokens=$null;$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root App/InterfacePanel.ps1),[ref]$tokens,[ref]$errors)
if($errors.Count){throw $errors}
$checks=0
function Check([bool]$Ok,[string]$Name){if(-not $Ok){throw "FAIL $Name"};$script:checks++;"PASS $Name"}
$init=@($ast.EndBlock.Statements|Where-Object {$_ -is [Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -cin @('$script:AppOptionsExpanded','$script:DwellAppliedFilterExpansion')})
Check ($init.Count -eq 2) 'actual source top-level assignments'
$func=$ast.Find({param($a)$a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -ceq 'Update-AppOptionsView'},$true)
$firstCall=@($ast.EndBlock.Statements |Where-Object {$_.Extent.Text -ceq 'Update-AppOptionsView'})[0]
Check (@($init | Where-Object {$_.Extent.StartOffset -gt $firstCall.Extent.StartOffset}).Count -eq 0) 'initialization precedes construction call'
. ([scriptblock]::Create($func.Extent.Text))
$script:ActionMode=[pscustomobject]@{SelectedItem='Hide/disable'}
$script:appSortLabel=[pscustomobject]@{Visible=$true}
$script:SortApps=[pscustomobject]@{Visible=$true}
$script:HideOff=[pscustomobject]@{Visible=$true}
$script:HideUnavailable=[pscustomobject]@{Visible=$true}
$appOptions=[pscustomobject]@{Enabled=$false;Text=''}
$script:Busy=$false;$script:Form=[pscustomobject]@{}
$script:queues=0
function Queue-DwellResponsiveForm($Window){$script:queues++}
foreach($initial in @($false,$true)){
 Remove-Variable DwellAppliedFilterExpansion,AppOptionsExpanded -Scope Script -ErrorAction SilentlyContinue
 foreach($assignment in $init){. ([scriptblock]::Create($assignment.Extent.Text))}
 Check ($null -eq $script:DwellAppliedFilterExpansion) 'fresh source init preserves first-application sentinel'
 if($initial){$script:AppOptionsExpanded=$true}
 $script:queues=0
 Update-AppOptionsView
 Check ($script:SortApps.Visible -eq $initial -and $script:HideOff.Visible -eq $initial -and $script:HideUnavailable.Visible -eq $initial -and $script:queues -eq 1) "first state $initial applies every filter and queues once"
 Update-AppOptionsView;Check ($script:queues -eq 1) 'repeat same state queues nothing'
 $script:AppOptionsExpanded=-not $initial;Update-AppOptionsView
 Check ($script:SortApps.Visible -ne $initial -and $script:queues -eq 2) 'toggle state applies and queues once'
 Update-AppOptionsView;Check ($script:queues -eq 2) 'repeat toggle does not queue'
}
$script:Busy=$true;Update-AppOptionsView;Check (-not $appOptions.Enabled) 'busy controls stay disabled'
$hostText=[IO.File]::ReadAllText((Join-Path $root Windows/Program.cs))
$m=[regex]::Match($hostText,'(?s)    private static string FormatStartupFailure\(.*?\n    \}\s*(?=\n    private static byte\[\] ReadPackagedAssets)')
Check ($m.Success) 'actual host formatter extracted'
$code="using System; using System.IO; public static class DwellHostFixture {"+$m.Value.Replace('private static string','public static string')+"}"
Add-Type -TypeDefinition $code
$bad=[DwellHostFixture]::FormatStartupFailure('starting the Windows PowerShell GUI',[InvalidOperationException]::new('The variable cannot be retrieved because it has not been set.'))
Check ($bad.Contains('Stage: starting') -and $bad.Contains('variable cannot') -and -not $bad.Contains('Framework 4.8')) 'script fault is not prerequisite speculation'
$missing=[DwellHostFixture]::FormatStartupFailure('loading host',[IO.FileNotFoundException]::new('Could not load host','System.Management.Automation'))
Check ($missing.Contains('PowerShell 5.1') -and $missing.Contains('Framework 4.8')) 'actual PowerShell missing assembly suggests host prerequisites'
$other=[DwellHostFixture]::FormatStartupFailure('extracting package',[IO.FileNotFoundException]::new('missing payload','App/Engine.ps1'))
Check (-not $other.Contains('Framework 4.8') -and $other.Contains('missing payload')) 'unrelated missing payload not misdiagnosed'
foreach($name in 'Get-DwellTaskDestination','Get-DwellTaskLabel','Select-DwellTask','Complete-DwellPendingTask','Find-DwellDnsRestoreRecord','Open-DwellSavedChanges','Clear-DwellRecoveryContext','Return-DwellRecoveryContext'){
 $n=$ast.Find({param($a)$a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -ceq $name},$true)
 . ([scriptblock]::Create($n.Extent.Text))
}
$pendingInit=$ast.EndBlock.Statements|Where-Object {$_ -is [Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -ceq '$script:DwellPendingTask'}
. ([scriptblock]::Create($pendingInit.Extent.Text))
$script:Busy=$false;$script:Scan=$null;$script:CancelRequested=$false
$appsTab='AppsPage';$script:AdBlockTab='DnsPage';$script:HomeSetupTab='LauncherPage';$script:StartTab='StartPage';$undoTab='RecoveryPage';$script:TvToolsTab='TvSettingsPage'
$script:Address=[pscustomobject]@{};$script:Address|Add-Member ScriptMethod Focus {return $true}
$script:lastPage='';$script:navCount=0
function Select-TidyPage($Page){$script:lastPage=$Page;$script:navCount++}
function Update-TaskIndicator{}
function Update-StartWorkspace{}
Select-DwellTask DNS
Check ($script:DwellPendingTask -ceq 'DNS' -and $script:lastPage -ceq 'StartPage') 'DNS chosen disconnected routes to connect and remembers task without write'
Complete-DwellPendingTask
Check ($script:DwellPendingTask -ceq 'DNS' -and $script:navCount -eq 1) 'no verified scan: task not entered'
$script:Scan=[pscustomobject]@{Identity=[pscustomobject]@{Id='a';Fingerprint='b'}};$script:CancelRequested=$true
Complete-DwellPendingTask
Check ($script:navCount -eq 1) 'cancelled scan cannot redirect'
$script:CancelRequested=$false;Complete-DwellPendingTask
Check ($script:lastPage -ceq 'DnsPage' -and $script:DwellPendingTask -ceq '') 'fresh completed scan navigates once without apply'
Select-DwellTask Apps
Check ($script:lastPage -ceq 'AppsPage' -and $script:DwellPendingTask -eq '') 'already connected task direct navigation'
$script:Busy=$true;Select-DwellTask Launcher
Check ($script:lastPage -ceq 'AppsPage') 'busy task chooser cannot reenter'
$script:Busy=$false
$mainAst=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root App/FireTV-Tidy.ps1),[ref]$tokens,[ref]$errors)
if($errors.Count){throw $errors}
foreach($name in 'Test-CurrentUndoRecord','Test-DwellRecoveryEntry','Test-DwellRecoveryScopeAvailable','Update-UndoWorkspace','Reload-Records'){
 $n=$mainAst.Find({param($a)$a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -ceq $name},$true)
 . ([scriptblock]::Create($n.Extent.Text))
}
$maintenanceAst=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root App/Maintenance.ps1),[ref]$tokens,[ref]$errors)
foreach($name in 'Get-DwellRecoveryClass','Test-DwellRecoveryClass'){
 $n=$maintenanceAst.Find({param($a)$a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -ceq $name},$true)
 . ([scriptblock]::Create($n.Extent.Text))
}
$restore=[pscustomobject]@{Enabled=$false};$undoExplanation=[pscustomobject]@{Text=''};$undoHeading=[pscustomobject]@{Text=''};$recoveryBack=[pscustomobject]@{Text=''}
$script:DwellRecoveryScope='TV';$script:DwellRecoveryOrigin=$script:TvToolsTab;$script:DwellRecoveryEntered=$false;$script:DwellSavedRecordIndex=@()
function Read-TidyRecord([string]$Path){
 $ops=switch($Path){
  'mixed' {@([pscustomobject]@{Kind='Setting';Name='private_dns_mode'},[pscustomobject]@{Kind='Package';Name='example'})}
  'apps' {@([pscustomobject]@{Kind='Package';Name='example'})}
  'settings' {@([pscustomobject]@{Kind='ScopedSetting';Name='menu'})}
  default {@([pscustomobject]@{Kind='Setting';Name='private_dns_mode'})}
 }
 return [pscustomobject]@{Identity=[pscustomobject]@{Id='a';Fingerprint='b'};Operations=@($ops)}
}
function Get-RestorableTidyOperations($r){return $r.Operations}
$matching=[pscustomobject]@{Path='dns';DeviceId='a';Fingerprint='b';Remaining=1;RecoveryClass='DNS'}
$mixed=[pscustomobject]@{Path='mixed';DeviceId='a';Fingerprint='b';Remaining=2;RecoveryClass='Combined'}
$appRecord=[pscustomobject]@{Path='apps';DeviceId='a';Fingerprint='b';Remaining=1;RecoveryClass='Apps'}
$settingRecord=[pscustomobject]@{Path='settings';DeviceId='a';Fingerprint='b';Remaining=1;RecoveryClass='Settings'}
$foreign=[pscustomobject]@{Path='other';DeviceId='different';Fingerprint='b';Remaining=1;RecoveryClass='DNS'}
$wrongFirm=[pscustomobject]@{Path='old';DeviceId='a';Fingerprint='old';Remaining=1;RecoveryClass='Apps'}
$script:records=@($foreign,$mixed,$matching,$appRecord,$settingRecord,$wrongFirm)
$script:BackupRoot='fixture';function Get-SavedRecordIndex($path){$script:records}
$script:Backups=[pscustomobject]@{Items=[Collections.Generic.List[object]]::new();SelectedItem=$mixed;SelectedIndex=1}
$script:Backups.Items.AddRange([object[]]@($mixed,$settingRecord))
Update-UndoWorkspace
Check ($restore.Enabled) 'preselected valid mixed record genuinely armed only in TV scope before DNS route'
function Select-TidyPage($Page){$script:lastPage=$Page;$script:navCount++;if($Page -eq $undoTab){$script:scopeAtNavigation=$script:DwellRecoveryScope;$script:selectionAtNavigation=$script:Backups.SelectedItem}}
Find-DwellDnsRestoreRecord
Check ($script:lastPage -ceq 'RecoveryPage' -and $script:scopeAtNavigation -ceq 'DNS' -and [object]::ReferenceEquals($script:selectionAtNavigation,$matching) -and $restore.Enabled -and $script:Backups.Items.Count -eq 1) 'DNS-only record filtered and selected BEFORE contextual navigation; other TV and mixed excluded'
$script:DwellRecoveryScope='TV';$script:Backups.Items.Clear();$script:Backups.Items.Add($mixed);$script:Backups.SelectedItem=$mixed;$script:Backups.SelectedIndex=0
Update-UndoWorkspace
Check ($restore.Enabled) 'mixed record valid in TV scope before no-match case'
$script:records=@($mixed,$appRecord,$settingRecord)
Find-DwellDnsRestoreRecord
Check ($null -eq $script:selectionAtNavigation -and $script:Backups.Items.Count -eq 0 -and $script:Backups.SelectedIndex -eq -1 -and -not $restore.Enabled -and $script:StatusMessage -match 'No matching DNS-only' -and $undoExplanation.Text -match 'Turn off filtering is a separate action') 'no DNS-only record clears previous mixed selection before navigation; context-only empty list and separate off route'
Reload-Records
Check ($null -eq $script:Backups.SelectedItem -and -not $restore.Enabled) 'later reload does not re-arm mixed record after explicit no-match'
$script:records=@($foreign,$mixed,$matching,$appRecord,$settingRecord,$wrongFirm)
Open-DwellSavedChanges Apps
Check ($script:scopeAtNavigation -ceq 'Apps' -and $script:Backups.Items.Count -eq 1 -and $script:Backups.Items[0].Path -ceq 'apps' -and -not $restore.Enabled -and $recoveryBack.Text -ceq 'Back to Apps') 'app-only current records, no auto selection or wrong firmware, obvious Back'
Return-DwellRecoveryContext
Check ($script:lastPage -ceq 'AppsPage' -and -not $script:DwellRecoveryScope -and $script:Backups.Items.Count -eq 0 -and -not $restore.Enabled) 'Back clears contextual selection and returns to Apps'
Open-DwellSavedChanges TV
Check ($script:Backups.Items.Count -eq 2 -and @($script:Backups.Items|Where-Object Path -cin @('mixed','settings')).Count -eq 2 -and $null -eq $script:Backups.SelectedItem -and $undoHeading.Text -ceq 'Saved TV changes' -and $recoveryBack.Text -ceq 'Back to TV settings') 'mixed/settings recovery retains actual records, never selects one automatically'
Return-DwellRecoveryContext
Check ($script:lastPage -ceq 'TvSettingsPage' -and $script:Backups.Items.Count -eq 0 -and -not $restore.Enabled) 'Back returns to originating settings and clears record selection'
Check ((Get-DwellRecoveryClass @((Read-TidyRecord mixed).Operations)) -ceq 'Combined' -and (Get-DwellRecoveryClass @()) -ceq 'None') 'record class based on actual remaining operations'
"PASS $checks StrictMode, host and novice task handler assertions, actual source with local fixtures; no native Windows."
$ui=[IO.File]::ReadAllText((Join-Path $root App/InterfacePanel.ps1))
Check ($ui -match '\$adButtons.Controls.Add\(\$testProviders\)' -and $ui -match '\$dnsCommitActions.Controls.AddRange\(@\(\$tryDns,\$readDns,\$dnsRecovery,\$dnsSavedRestore,\$dnsTools\)\)') 'DNS test alone precedes selectable results; review/recovery separate'
Check ($ui -match '\$adLayout.Controls.Add\(\$script:DwellDnsGrid,0,3\)' -and $ui -match '\$adLayout.Controls.Add\(\$dnsCommitActions,0,5\)' -and $ui -match '\$adLayout.RowStyles\[8\].Height=if\(\$script:DnsShowDetails.Checked\)') 'DNS review below grid and details report exact row'
$dnsAst=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root App/AdBlockingPanel.ps1),[ref]$tokens,[ref]$errors)
$dnsCore=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root App/AdBlocking.ps1),[ref]$tokens,[ref]$errors)
foreach($name in 'Get-NetworkDnsStatusText','Get-PrivateDnsStatusText'){
 $n=$dnsCore.Find({param($a)$a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -ceq $name},$true)
 . ([scriptblock]::Create($n.Extent.Text))
}
$n=$dnsAst.Find({param($a)$a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -ceq 'Get-DwellTvDnsSummary'},$true)
. ([scriptblock]::Create($n.Extent.Text))
$scan=[pscustomobject]@{Identity=[pscustomobject]@{Id='a';Fingerprint='b';SDK=30};Rows=@()}
Check ((Get-DwellTvDnsSummary $scan $null) -ceq 'TV DNS: Not checked') 'scan alone with no DNS read cannot imply filter off or active'
$read=[pscustomobject]@{Identity=$scan.Identity;CheckedUtc=[datetime]::UtcNow;Observation=[pscustomobject]@{State='Reported active';Scope='Default';ServerName='dns.example.com'};Vpn=[pscustomobject]@{State='Reported';Networks=@()}}
$txt=Get-DwellTvDnsSummary $scan $read
Check ($txt -match 'Private DNS: ON' -and $txt -match 'dns.example.com' -and $txt -match 'Last check:' -and $txt -match 'advert blocking not verified') 'verified same-TV actual observation reports resolver, checked time and no ad efficacy'
$read.Observation.State='Host mismatch';Check ((Get-DwellTvDnsSummary $scan $read) -match 'different resolver') 'actual mismatching resolver clearly labeled'
$read.Vpn.State='Unknown';Check ((Get-DwellTvDnsSummary $scan $read) -match 'VPN: NOT CONFIRMED') 'actual uncertain VPN never claims known app route'
$foreignId=[pscustomobject]@{Id='foreign';Fingerprint='b';SDK=30};$read.Identity=$foreignId
Check ((Get-DwellTvDnsSummary $scan $read) -ceq 'TV DNS: Not checked') 'foreign cached DNS result is not shown'
Check ((Get-DwellTvDnsSummary $null $read) -match 'Connect to check') 'no connected TV no observation shown'
Check ($ui -match "@\('Ad blocking','Ad blocking',") 'visible nav uses actual task name'
"PASS $checks total strict and sequenced workflow assertions" 
