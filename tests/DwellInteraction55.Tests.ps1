# Actual source functions with offline WinForms-independent fixtures. No TV or network.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'App/Engine.ps1')
. (Join-Path $root 'App/Inventory.ps1')
. (Join-Path $root 'App/AdBlocking.ps1')
Initialize-ProviderTests
$script:n=0
function Check([bool]$Value,[string]$Message){if(-not $Value){throw $Message};$script:n++}
function FunctionText($file,$name){$t=$null;$e=$null;$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root $file),[ref]$t,[ref]$e);if($e.Count){throw ($e -join ' ')};return $ast.Find({param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $name},$true).Extent.Text}
function Row([string]$p,[int]$state,[bool]$hide,[bool]$remove,[bool]$refused=$false){[pscustomobject]@{Package=$p;Label=$p;State=$state;Hidden=$false;CanChange=$hide;CanUninstall=$remove;OemRefused=$refused;KnownRefused=$refused;Decision=if($refused){'Unavailable'}else{'Optional'};Checked=$false}}
$ref=@('com.amazon.device.crashmanager','com.amazon.device.metrics','com.amazon.ftvads.deeplinking','com.fireos.usagestats.proxy')|ForEach-Object {Row $_ 1 $true $true $true}
$all=@($ref)+@(Row 'com.example.active' 1 $true $true)+(Row 'com.example.disabled' 3 $true $true)+(Row 'com.amazon.tv.launcher' 1 $true $true)
$v=Get-DwellAppSelectionView $all $ref
Check ($v.Protected -eq 4 -and $v.Eligible -eq 0 -and $v.SelectRemaining -eq 0 -and $v.Selected -eq 0) 'four actual-style OEM refusal rows cannot tick or bulk select despite malicious flags'
Check (@($ref|Where-Object { (Get-DwellProposedAction $_ 'Hide/disable') -ceq 'Protected by Fire OS' }).Count -eq 4) 'explicit protected label'
Check (@(Get-DwellStageSelection $all @($ref.Package) 'Uninstall user apps').Count -eq 0) 'refused rows cannot bypass via uninstall'
$v=Get-DwellAppSelectionView $all $all
Check ($v.Eligible -eq 1 -and $v.SelectRemaining -eq 1) 'only eligible on app actionable'
$all[4].Checked=$true;$v=Get-DwellAppSelectionView $all $ref
Check ($v.Selected -eq 1 -and $v.OutsideView -eq 1 -and $v.Eligible -eq 0) 'hidden selection count honestly reported when viewing protected filter'
$all[0].Checked=$true;$v=Get-DwellAppSelectionView $all $all
Check ($v.Selected -eq 1 -and $v.SelectRemaining -eq 0) 'invalid selected flag cannot inflate action count'
Check ((Get-DwellDisplayedAppState $all[4]) -ceq 'Installed · On' -and (Get-DwellDisplayedAppState $all[5]) -ceq 'Disabled on TV') 'actual on/off label'
$v=Get-DwellAppSelectionView $all $all 'Uninstall user apps'
Check ($v.Eligible -eq 2 -and $v.Verb -ceq 'uninstall') 'explicit uninstall mode distinct; stock protected'
$main=Get-Content (Join-Path $root 'App/FireTV-Tidy.ps1') -Raw;$ui=Get-Content (Join-Path $root 'App/InterfacePanel.ps1') -Raw;$cs=Get-Content (Join-Path $root 'Windows/GridCellBridge.cs') -Raw
Check ($main -match 'protected apps · No changes available' -and $main.Contains('@(''Tick'',$tickVisibleNow)') -and $main.Contains('$grid.Columns[$entry[0]].Visible=$entry[1]')) 'actual protected-only route removes false selection affordance'
Check ($cs -match 'DataGridViewCheckBoxColumn' -and $cs -match 'Cells\[e.ColumnIndex\].ReadOnly' -and $cs -match 'if\(!eligible\)\{e.PaintBackground') 'true disabled checkbox / cell paint guarded'
Check ($ui -match '\$tickVisible.Enabled=\(\$available -and \$pick.SelectRemaining -gt 0\)' -and $ui -match 'Get-DwellActionPresentation' -and (Get-DwellActionPresentation 'Uninstall user apps' 'Disable' 2).Review -match 'Review uninstalling 2' -and (Get-DwellActionPresentation 'Hide/disable' 'Disable' 2).Review -match 'Review disabling 2') 'actual bulk gate and specific review labels'
Check ($ui -match 'App tools…' -and $ui -match 'Check optional preinstalled removal…' -and $ui -match 'Saved removal reminders') 'explicit uninstall and recovery preserved'
Check ($ui -match 'Add-DwellToolCard' -and $ui -notmatch 'Hide advanced actions' -and $ui -match '\$script:TaskPage -ne \$visiblePage') 'clear real tools navigation, no unrelated stale result'
foreach($name in @('Sync-TestedDnsChoices','Get-DwellDnsResultRows','Select-DwellTestedDns','Get-SelectedDnsProviderId')){
 . ([scriptblock]::Create((FunctionText 'App/AdBlockingPanel.ps1' $name)))
}
Add-Type 'using System; using System.Collections; public class DwellDnsFixture55 { public ArrayList Items=new ArrayList(); public int SelectedIndex=-1; public object SelectedItem{get{return SelectedIndex>=0&&SelectedIndex<Items.Count?Items[SelectedIndex]:null;}set{SelectedIndex=Items.IndexOf(value);}}}'
$script:DnsProviderChoice=[DwellDnsFixture55]::new();$script:VerifiedChoiceKey=$null;$script:RefreshingDnsChoices=$false;$script:Busy=$false;$script:AutomaticDnsId='';$script:saves=0
function Save-AutomaticSetupPreferences {$script:saves++}
function Invoke-TV {throw 'No TV operations allowed'}
function Invoke-Adb {throw 'No external process allowed'}
$script:ProviderTestSnapshot=$null;Sync-TestedDnsChoices
Check (@(Get-DwellDnsResultRows).Count -eq 0 -and -not (Select-DwellTestedDns 'controld')) 'no fake DNS choice before test'
$run=[TidyCompare.Run]::new()
$run.LimitTo([string[]]@($script:PublicDnsProviders|Where-Object {$_.HostName -cnotin $script:PlaybackExcludedHosts}|ForEach-Object HostName))
$run.Finished=$true;$run.Progress='Complete';$run.CompletedAt=[Diagnostics.Stopwatch]::GetTimestamp()
foreach($r in $run.Rows){$r.Attempts=2;$r.Good=2;$r.RecordContentRound($true,$true);$r.RecordContentRound($true,$true);$r.Query.Add(50);$r.Query.Add(52);$r.Setup.Add(40);$r.Setup.Add(42);$r.Speed.Add(20);$r.Speed.Add(22)}
$run.Rows[1].Good=1;$run.Rows[2].CdnOk=$false
$script:ProviderTestSnapshot=$run;Sync-TestedDnsChoices
$results=@(Get-DwellDnsResultRows)
Check ($results.Count -eq $run.Rows.Count -and @($results|Where-Object Eligible).Count -eq ($run.Rows.Count-2)) 'mixed tested results visible, failures not selectable'
Check ($results[0].Lookup -ceq '51 ms' -and $results[0].Tls -ceq '41 ms' -and $results[0].Speed -ceq '21 Mbps') 'measured medians correct'
Check (Select-DwellTestedDns 'controld') 'direct eligible row selection'
Check ((Get-SelectedDnsProviderId) -ceq 'controld' -and $script:saves -eq 1) 'actual internal apply choice set by index; local only'
Check (-not (Select-DwellTestedDns 'dns4eu') -and -not $script:DnsProviderChoice.SelectedItem.Id -and $script:saves -eq 1) 'failed row cannot stage or save'
Check (-not (Select-DwellTestedDns 'dnsforge') -and $script:saves -eq 1) 'failed compatibility cannot stage'
Check (Select-DwellTestedDns 'libredns') 'second valid tested result directly selectable'
$script:Busy=$true;Check (-not (Select-DwellTestedDns 'controld')) 'cannot select during operation';$script:Busy=$false
$run.Progress='Network changed; test again'
Check (@(Get-DwellDnsResultRows).Count -eq 0 -and -not (Select-DwellTestedDns 'libredns')) 'network change expires results and selected provider'
$run.Progress='Complete';$run.CompletedAt=1
Check (@(Get-DwellDnsResultRows).Count -eq 0 -and -not (Select-DwellTestedDns 'controld')) 'time-expired result rejected'
$panel=Get-Content (Join-Path $root 'App/AdBlockingPanel.ps1') -Raw
Check ($ui -match 'DwellDnsGrid.Add_SelectionChanged' -and $ui -match 'Select-DwellTestedDns \$r.Id' -and $ui -match '\$script:DnsProviderChoice.Visible=\$false') 'real result table routes mouse and keyboard selection instead of popup'
Check ($ui -match '\$script:DnsReport.Visible=\$false' -and $ui -match 'Show test / network details' -and $ui -match 'Copy test log') 'details collapsed initially and copy accessible'
$apply=FunctionText 'App/AdBlockingPanel.ps1' 'Start-PrivateDnsSetup'
Check ($apply.IndexOf('Confirm-Plan') -lt $apply.IndexOf('Invoke-AutomaticDns') -and $apply -match 'Get-CurrentDnsTest' -and $apply -match 'Assert-PublicDnsVpnClear') 'apply retains explicit review/current test/VPN guards'
Check ((FunctionText 'App/FireTV-Tidy.ps1' 'New-Button') -match '\$b.UseMnemonic=\$false') 'literal ampersand in Home & startup and DNS buttons remains visible'
"Manager interaction: $script:n checks passed; synthetic state, no Windows/TV/network testing."
