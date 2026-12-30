param($Root='fire-private')
$ErrorActionPreference='Stop'
. "$(Resolve-Path $Root)/App/Engine.ps1"
. "$(Resolve-Path $Root)/App/AdBlocking.ps1"
Initialize-ProviderTests
function check($ok,$msg){if(!$ok){throw $msg};$script:checks++}
$script:checks=0
$ast=[Management.Automation.Language.Parser]::ParseFile("$(Resolve-Path $Root)/App/AdBlockingPanel.ps1",[ref]$null,[ref]$null)
foreach($name in 'Sync-TestedDnsChoices','Get-SelectedDnsProviderId'){
 $fn=$ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$false);Invoke-Expression $fn.Extent.Text
}
Add-Type 'using System; using System.Collections; public class FixtureCombo{public ArrayList Items=new ArrayList();int k=-1;public int SelectedIndex{get{return k;}set{k=value;}}public object SelectedItem{get{return k>=0&&k<Items.Count?Items[k]:null;}set{k=Items.IndexOf(value);}}}'
$script:DnsProviderChoice=[FixtureCombo]::new();$script:VerifiedChoiceKey=$null;$script:RefreshingDnsChoices=$false
$script:AutomaticDnsId='adguard';$script:ProviderTestSnapshot=$null
Sync-TestedDnsChoices
check ($script:DnsProviderChoice.Items.Count -eq 1 -and !$script:DnsProviderChoice.SelectedItem.Id) 'before-test options must be empty'
$returns=$false;try {Get-SelectedDnsProviderId|Out-Null;$returns=$true}catch{};check (!$returns) 'no untested selection'
$run=[TidyCompare.Run]::new()
$run.LimitTo([string[]]@($script:PublicDnsProviders | Where-Object {$_.HostName -cnotin $script:PlaybackExcludedHosts} | ForEach-Object {$_.HostName}))
$expected=if ((Test-Path "$(Resolve-Path $Root)/App/your-profile.json")){4}else{5}
check ($run.Rows.Count -eq $expected) 'wrong profile provider set'
if ((Test-Path "$(Resolve-Path $Root)/App/your-profile.json")){check ('dns.adguard-dns.com' -notin $run.Rows.Host) 'user reported playback issue offered'}
$run.Progress='Complete';$run.Finished=$true;$run.CompletedAt=[Diagnostics.Stopwatch]::GetTimestamp()
foreach($r in $run.Rows){$r.Attempts=2;$r.Good=2;$r.Youtube='Both names resolved';$r.CdnOk=$true;$r.ContentRounds=2;$r.YoutubePasses=2;$r.CdnPasses=2}
$run.Rows[1].Good=1;$run.Rows[2].CdnOk=$false
$run.Rows[0].WorkingIPs.Add('76.76.2.2')
check ($run.Rows[0].AddressSummary() -like '*76.76.2.2*' -and $run.Rows[0].AddressSummary() -notlike '*76.76.10.2*') 'untested address shown'
check ($run.Rows[1].AddressSummary() -like 'Plain IPv4 checks skipped*') 'no IP not reported'
$lib=$run.Rows|Where-Object Host -ceq noads.libredns.gr
check ([TidyCompare.Run]::TestIPv4($lib.Host).Count -eq 0 -and $lib.AddressSummary() -like 'Encrypted hostname only*') 'LibreDNS plain IP incorrectly included'
$script:ProviderTestSnapshot=$run;Sync-TestedDnsChoices
check (@($script:DnsProviderChoice.Items.Id | Where-Object {$_}).Count -eq ($expected-2)) 'one-round/failed-CDN leaked into list'
check ('dnsforge' -notin $script:DnsProviderChoice.Items.Id -and 'dns4eu' -notin $script:DnsProviderChoice.Items.Id) 'nonworking offered'
$script:DnsProviderChoice.SelectedIndex=1
check ((Get-SelectedDnsProviderId) -ceq 'controld') 'valid selection lost'
check ($script:AutomaticDnsId -ceq 'adguard') 'picker persisted temporary selection'
$run.CompletedAt=[Diagnostics.Stopwatch]::GetTimestamp()-[Diagnostics.Stopwatch]::Frequency*910
Sync-TestedDnsChoices
check ($script:DnsProviderChoice.Items.Count -eq 1) 'stale rows usable'
check (![TidyCompare.Run]::Fresh($true,0,$false)) 'network change ignored'
check (![TidyCompare.Run]::Fresh($false,0,$true)) 'cancelled run accepted'
check (![TidyCompare.Run]::Fresh($true,-10,$true)) 'negative age'
check (![TidyCompare.Run]::Fresh($true,900000,$true)) 'expiry boundary'
check ([TidyCompare.Run]::Fresh($true,899999,$true)) 'premature expiry'
check ($script:AutomaticDnsId -ceq 'adguard') 'existing preference changed on stale/failed test'
Write-Output "Passed $script:checks independent picker + exclusion checks."
