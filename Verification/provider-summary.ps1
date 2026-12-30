param($Root)
$ErrorActionPreference='Stop'
$p=(Resolve-Path $Root).Path
. "$p/App/Engine.ps1";. "$p/App/AdBlocking.ps1";Initialize-ProviderTests
$ast=[Management.Automation.Language.Parser]::ParseFile("$p/App/AdBlockingPanel.ps1",[ref]$null,[ref]$null)
$fn=$ast.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-VerifiedProviderSummary'},$false);Invoke-Expression $fn.Extent.Text
$script:ProviderTestSnapshot=$null
if((Get-VerifiedProviderSummary) -ne 'Test the providers on this PC.'){throw 'unrun incorrect'}
$run=[TidyCompare.Run]::new();$script:ProviderTestSnapshot=$run;$run.Progress='Complete';$run.Finished=$true;$run.CompletedAt=[Diagnostics.Stopwatch]::GetTimestamp();$run.Baseline='20 Mbps'
if((Get-VerifiedProviderSummary) -ne 'No providers passed on this network.'){throw 'zero misleading'}
$r=$run.Rows[0];$r.Attempts=2;$r.Good=2;$r.Youtube='Both names resolved';$r.CdnOk=$true;$r.ContentRounds=2;$r.YoutubePasses=2;$r.CdnPasses=2;$r.WorkingIPs.Add('76.76.2.2')
$bad=$run.Rows[1];$bad.Good=1;$bad.Attempts=2;$bad.WorkingIPs.Add('192.0.2.66')
$out=Get-VerifiedProviderSummary
if($out -notmatch 'Control D:' -or $out -notmatch '76\.76\.2\.2' -or $out -match 'DNS4EU|192\.0\.2\.66|AdGuard|dnsforge|LibreDNS'){throw 'mixed list leaked unconfirmed result'}
$run.Progress='Stopped';if((Get-VerifiedProviderSummary) -ne 'No current results. Test providers again.'){throw 'stopped leaked cached result'}
$run.Progress='Complete';$run.CompletedAt=1;if((Get-VerifiedProviderSummary) -ne 'No current results. Test providers again.'){throw 'expired leaked old results'}
if($ast.Extent.Text -match '\$script:DnsReport\.Text=\$run.Report'){throw 'main control still publishes all attempted hosts'}
'Passed 6 provider-screen cases. Unrun, empty, mixed, cancelled and expired result lists; correct UI binding.'
