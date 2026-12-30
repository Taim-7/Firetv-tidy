#requires -Version 5.1
Set-StrictMode -Version 2.0
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root App/Engine.ps1)
. (Join-Path $root App/Inventory.ps1)
. (Join-Path $root App/Maintenance.ps1)
$script:n=0
function Check([bool]$ok,[string]$Name){if(-not $ok){throw "FAIL $Name"};$script:n++;"PASS $Name"}
function Extract-Source($File,$Name){
 $tokens=$errors=$null;$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root $File),[ref]$tokens,[ref]$errors)
 if($errors.Count){throw $errors}
 $fn=$ast.Find({param($a)$a -is [Management.Automation.Language.FunctionDefinitionAst] -and $a.Name -ceq $Name},$true)
 if($null -eq $fn){throw "Missing actual function $Name"}
 return [scriptblock]::Create($fn.Extent.Text)
}
foreach($name in 'Undo-File','Test-CurrentUndoRecord','Test-DwellRecoveryEntry','Test-DwellRecoveryScopeAvailable'){. (Extract-Source 'App/FireTV-Tidy.ps1' $name)}
. (Extract-Source 'App/InterfacePanel.ps1' 'Test-DwellRetainedRestoreAvailable')
$tv=[pscustomobject]@{Id='fixture';Fingerprint='build';SDK=30;Model='Fire TV fixture';Build='same'}
$script:Scan=[pscustomobject]@{Identity=$tv;Rows=@()}
$script:Target='fixture';$script:DwellRecoveryScope='DNS';$script:Busy=$false
$script:dataRoot='fixture';$script:reads=0;$script:reviews=0
$dns=[pscustomobject]@{Kind='Setting';Name='private_dns_mode';Label='Private DNS';Before=[pscustomobject]@{Exists=$true;Value='off'};After=[pscustomobject]@{Exists=$true;Value='hostname'};Status='Done';UndoStatus=''}
$app=[pscustomobject]@{Kind='Package';Name='example.app';Label='Example';Before=0;After=3;Status='Done';UndoStatus=''}
$setting=[pscustomobject]@{Kind='ScopedSetting';Name='example';Before=[pscustomobject]@{Exists=$false;Value=''};After=[pscustomobject]@{Exists=$true;Value='1'};Status='Done';UndoStatus=''}
Check ((Get-DwellRecoveryClass @($dns)) -ceq 'DNS') 'pure DNS class'
Check ((Get-DwellRecoveryClass @($app)) -ceq 'Apps') 'pure app-state class'
Check ((Get-DwellRecoveryClass @($setting)) -ceq 'Settings') 'settings class'
Check ((Get-DwellRecoveryClass @($dns,$app)) -ceq 'Combined') 'mixed cannot masquerade as DNS-only or app-only'
Check ((Get-DwellRecoveryClass @()) -ceq 'None') 'empty record not offered'
Check ((Test-DwellRecoveryClass TV 'Combined') -and -not (Test-DwellRecoveryClass DNS 'Combined') -and -not (Test-DwellRecoveryClass Apps 'Combined')) 'combined history belongs only to saved TV changes'
function Read-TidyRecord([string]$Path){
 $ops=switch($Path){'dns' {@($dns)};'apps' {@($app)};'mixed' {@($dns,$app)};default {@($setting)}}
 return [pscustomobject]@{Identity=$tv;CreatedUtc='2026-12-30';Operations=@($ops)}
}
function Assert-CurrentScan {$script:reads++}
function Confirm-Plan([string]$title,[string]$text,[string]$button){$script:reviews++;return $false}
function Invoke-TidyUndo {throw 'No writes allowed in fixture'}
function Suspend-AutomaticSetup {throw 'Cancel cannot suspend any watch'}
function Invoke-TV {throw 'No real device allowed'}
function Invoke-Adb {throw 'No external process allowed'}
$blocked=$false;try{Undo-File 'mixed'}catch{$blocked=$_.Exception.Message -match 'outside the selected recovery task'}
Check ($blocked -and $script:reads -eq 0 -and $script:reviews -eq 0) 'actual Undo-File refuses a cross-scope mixed record before any TV read or review'
Undo-File 'dns'
Check ($script:reads -eq 1 -and $script:reviews -eq 1) 'matching DNS-only record opens actual review; cancelling sends no command'
$script:DwellRecoveryScope='Apps';$blocked=$false;try{Undo-File 'dns'}catch{$blocked=$true}
Check ($blocked -and $script:reads -eq 1 -and $script:reviews -eq 1) 'manual file path cannot bypass contextual scope'
$script:DwellRecoveryScope='TV';Undo-File 'mixed'
Check ($script:reads -eq 2 -and $script:reviews -eq 2) 'explicit mixed TV settings recovery available, cancel no writes'
$valid=[pscustomobject]@{Path='apps';DeviceId='fixture';Fingerprint='build';Remaining=1;RecoveryClass='Apps'}
$foreign=[pscustomobject]@{Path='apps';DeviceId='another';Fingerprint='build';Remaining=1;RecoveryClass='Apps'}
$wrongfirm=[pscustomobject]@{Path='apps';DeviceId='fixture';Fingerprint='older';Remaining=1;RecoveryClass='Apps'}
$complete=[pscustomobject]@{Path='apps';DeviceId='fixture';Fingerprint='build';Remaining=0;RecoveryClass='Apps'}
$script:DwellSavedRecordIndex=@($valid,$foreign,$wrongfirm,$complete)
Check ((Test-DwellRecoveryEntry $valid 'Apps') -and -not (Test-DwellRecoveryEntry $foreign 'Apps') -and -not (Test-DwellRecoveryEntry $wrongfirm 'Apps') -and -not (Test-DwellRecoveryEntry $complete 'Apps')) 'same-TV same-firmware pending-only contextual records'
Check ((Test-DwellRecoveryScopeAvailable 'Apps') -and -not (Test-DwellRecoveryScopeAvailable 'DNS')) 'context actions only offered for relevant receipt'
$script:receiptPackage='com.amazon.spiderpork'
function Get-RetainedOwnReceipts($Identity,$Root){[pscustomobject]@{Record=[pscustomobject]@{Before=[pscustomobject]@{Package=$script:receiptPackage}}}}
Check (Test-DwellRetainedRestoreAvailable) 'current own retained record for absent app exposes explicit restore check'
$script:Scan.Rows=@([pscustomobject]@{Package=$script:receiptPackage;InstalledForUserKnown=$true;InstalledForUser=$true})
Check (-not (Test-DwellRetainedRestoreAvailable)) 'known returned installed app does not expose unnecessary restore'
$script:Scan=$null;Check (-not (Test-DwellRetainedRestoreAvailable)) 'no connected TV no retained restore check'
$ui=[IO.File]::ReadAllText((Join-Path $root App/InterfacePanel.ps1))
Check ($ui -notmatch "@\('Restore','Restore'," -and $ui -notmatch "Name='Undo';Keywords" -and $ui -match '\$tabs.Add_Selecting' -and $ui -match '\$script:DwellRecoveryScope -cnotin') 'no visible primary Restore or unscoped keyboard traversal'
Check ($ui -match "New-TidyMenuItem 'TV settings'" -and $ui -match "TabPage\('TV settings'\)" -and $ui -match '\$dialog.Text=\$Page.Text' -and $ui -notmatch "TV settings & tools") 'plain task title and label, no duplicate breadcrumb'
Check ($ui -notmatch "Add-DwellToolCard 'Home & startup'" -and $ui -notmatch "Add-DwellToolCard 'Other launcher apps'" -and $ui -notmatch "Add-DwellToolCard 'Review apps & DNS'") 'duplicate navigation cards removed'
Check ($ui -match "New-TidyMenuItem 'Other launcher apps…" -and $ui -match '\$startActions.Controls.AddRange\(@\(\$startApply,\$viewAllRecommended,\$taskBrowseApps,\$taskAppsDns\)\)') 'actual canonical alternative-launcher and combined-plan entrypoints attached, not orphaned'
Check ($ui -match "New-TidyMenuItem 'Saved app changes…" -and $ui -match "Add-DwellToolCard 'Saved TV changes…" -and $ui -match "New-TidyMenuItem 'Restore removed preinstalled app…" -and $ui -match '\$recoveryBack.Add_Click\(\{Return-DwellRecoveryContext\}\)') 'recovery contexts and Back remain discoverable where relevant'
Check ($ui -match "function Find-DwellDnsRestoreRecord \{Open-DwellSavedChanges 'DNS'\}" -and $ui -match "Turn off filtering is separate") 'DNS recovery exact route and independent turn-off'
Check ($ui -match 'Set-DwellPrimaryPair \$testProviders \$tryDns' -and $ui -match 'Set-DwellPrimaryPair \$simpleApps \$useDwellHome' -and $ui -match 'SystemInformation\]::HighContrast\) \{?return') 'purposeful task-stage primary style, native high contrast protected'
$ico=Join-Path $root Windows/FireTVTidy.ico
$bytes=[IO.File]::ReadAllBytes($ico);$entries=[BitConverter]::ToUInt16($bytes,4)
Check ($entries -eq 10 -and (Get-FileHash $ico).Hash.ToLowerInvariant() -ceq 'aa77a09244df3f5b49c5cbf9ca3b669d61ad24bc4ca04bbb50abbafb0af5c9c7') 'new exact Manager ICO, ten frames'
$widths=@(for($i=0;$i -lt $entries;$i++){if($bytes[6+$i*16] -eq 0){256}else{[int]$bytes[6+$i*16]}})
Check (($widths -join ',') -ceq '16,20,24,32,40,48,64,96,128,256') 'sharp icon frames at Windows sizes'
Check ((Get-FileHash (Join-Path $root App/TidyApps.apk)).Hash.ToLowerInvariant() -ceq 'b86b7366e781fa61a0828f1788015373eb02269465c9f19d6bbd4a674ab1dde4') 'native launcher unchanged byte-for-byte'
$hostSource=[IO.File]::ReadAllText((Join-Path $root Windows/Program.cs))
Check ($hostSource -match 'matchedArt \* 100 < art \* 65' -and $hostSource -match 'referenceIcon = new Icon' -and $hostSource -notmatch 'mint < Math.Max') 'actual native icon verifier uses managed artwork plus new mark, old mint requirement removed'
"PASS $script:n navigation/recovery/icon input assertions. Real source, offline fixture; actual native icon/window rendering not claimed."
