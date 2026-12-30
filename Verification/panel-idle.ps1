param($Root)
$ErrorActionPreference='Stop'
$p=(Resolve-Path $Root).Path
. "$p/App/Engine.ps1";. "$p/App/AdBlocking.ps1";Initialize-ProviderTests
$ast=[Management.Automation.Language.Parser]::ParseFile("$p/App/AdBlockingPanel.ps1",[ref]$null,[ref]$null)
foreach($name in 'Get-VerifiedProviderSummary','Sync-TestedDnsChoices','Update-DnsProviderDetails','Update-AdBlockingStatus','Refresh-DwellDnsResultGrid'){
 $fn=$ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$false);Invoke-Expression $fn.Extent.Text
}
Add-Type 'using System.Collections;public class PanelFixtureCombo{public ArrayList Items=new ArrayList();public int SelectedIndex=-1;public object SelectedItem{get{return SelectedIndex>=0&&SelectedIndex<Items.Count?Items[SelectedIndex]:null;}set{SelectedIndex=Items.IndexOf(value);}}}'
$script:DnsProviderChoice=[PanelFixtureCombo]::new();$script:VerifiedChoiceKey=$null;$script:RefreshingDnsChoices=$false;$script:AutomaticDnsId=''
$script:Scan=$null;$script:Busy=$false;$script:LastDnsRead=$null;$script:ProviderSummaryShown=$true
$script:AdBlockStatus=[pscustomobject]@{Text=''};$script:DnsReport=[pscustomobject]@{Text=''};$adText=[pscustomobject]@{Text=''}
foreach($n in 'dnsRecovery','screenControl','installFilter','localMode','filterDisplay','readDns','tryDns','adAuto'){Set-Variable $n ([pscustomobject]@{Enabled=$true;Text=''})}
$r=[TidyCompare.Run]::new();$r.Finished=$true;$r.Progress='Complete';$r.CompletedAt=[Diagnostics.Stopwatch]::GetTimestamp()
$one=$r.Rows[0];$one.Attempts=2;$one.Good=2;$one.RecordContentRound($true,$true);$one.RecordContentRound($true,$true);$one.WorkingIPs.Add('76.76.2.2')
$script:ProviderTestSnapshot=$r
Sync-TestedDnsChoices;$script:DnsProviderChoice.SelectedIndex=1
Update-DnsProviderDetails
if($adText.Text -notlike '*76.76.2.2*' -or $script:DnsReport.Text -notlike '*76.76.2.2*'){throw 'stable valid data not shown'}
$r.CompletedAt=[Diagnostics.Stopwatch]::GetTimestamp()-910*[Diagnostics.Stopwatch]::Frequency
Update-AdBlockingStatus
if($adText.Text -like '*76.76.2.2*' -or $script:DnsReport.Text -like '*76.76.2.2*' -or $script:DnsProviderChoice.Items.Count -ne 1 -or $tryDns.Enabled){throw 'expired panel still has old choices'}
'Passed two full provider status and details UI handler checks: stable and expired.'
