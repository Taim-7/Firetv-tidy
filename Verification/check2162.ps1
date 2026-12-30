param($Root='fire-public')
$ErrorActionPreference='Stop'
. "$(Resolve-Path $Root)/App/Engine.ps1"
. "$(Resolve-Path $Root)/App/AdBlocking.ps1"
Initialize-ProviderTests
$err=$null;$tok=$null;$ast=[Management.Automation.Language.Parser]::ParseFile("$(Resolve-Path $Root)/App/FireTV-Tidy.ps1",[ref]$tok,[ref]$err)
if ($err.Count) {throw $err[0]}
$fn=$ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-ShareableTidyDiagnostics'},$false)
Invoke-Expression $fn.Extent.Text
$secret='xxSecret-EMAIL-and-local-path-C-123'
$script:Scan=[pscustomobject]@{Identity=[pscustomobject]@{SDK=31;Model=$secret;Fingerprint=$secret};Rows=@($secret,$secret)}
$script:LastDnsRead=[pscustomobject]@{Observation=[pscustomobject]@{State=$secret;ServerName=$secret};Vpn=[pscustomobject]@{State='Reported';Networks=@($secret)}}
$script:AdbDiagnostics.Add([pscustomobject]@{Command="shell settings get $secret";Code=0;Out=$secret;Path=$secret})
$script:AdbDiagnostics.Add([pscustomobject]@{Command="uninstall $secret";Code=1;Error=$secret})
$script:AdbPath=$secret;$script:Target=$secret;$script:ActivityLog=$secret
function assert($ok,$msg){if (!$ok){throw $msg}}
$out=Get-ShareableTidyDiagnostics
assert (!$out.Contains($secret)) 'Private information in copy';assert ($out.Length -le 4096) 'unbounded';assert ($out -like '*Android API 31*' -and $out -like '*errors=1*' -and $out -like '*settings=1*') 'lost state';Write-Output $out
$a=[TidyCompare.DnsWire]::Ask('www.youtube.com',4128)
$a[2]=129;$a[3]=128;$a[7]=1
[byte[]]$r=$a+[byte[]]@(192,12,0,1,0,1,0,0,0,60,0,4,1,1,1,1)
assert ([TidyCompare.DnsWire]::Parse($r,'www.youtube.com',4128).ToString() -eq '1.1.1.1') 'parse A'
$r[-4]=127;assert ($null -eq [TidyCompare.DnsWire]::Parse($r,'www.youtube.com',4128)) 'private address'
$bad=$false;try {[TidyCompare.DnsWire]::Parse($r,'other.name',4128)}catch{$bad=$true};assert $bad 'mismatched question'
$r[13]=12;$r[12]=192;$bad=$false;try {[TidyCompare.DnsWire]::Parse($r,'www.youtube.com',4128)}catch{$bad=$true};assert $bad 'pointer loop'
assert ([TidyCompare.Run]::SpeedResult('206 1048576 0.2 1.2',0) -eq 8.4) 'measured rate'
foreach ($s in '200 1048576 0.2 1.2','206 100 0.2 1.2','206 1048576 0.2 NaN','206 1048576 2.0 1.2') {assert ([TidyCompare.Run]::SpeedResult($s,0) -eq -1) 'invalid throughput'}
$run=[TidyCompare.Run]::new()
assert (($script:PublicDnsProviders.HostName -join ',') -ceq ($run.Rows.Host -join ',')) 'catalogue drift'
assert ([TidyCompare.Run]::Recommend($run.Rows) -like 'No ranking*') 'empty ranks'
$a=$run.Rows[0];$b=$run.Rows[1];foreach ($row in @($a,$b)) {$row.Attempts=2;$row.Good=2;$row.Youtube='Both names resolved';$row.CdnOk=$true;$row.ContentRounds=2;$row.YoutubePasses=2;$row.CdnPasses=2;$row.Speed.Add(1);$row.Speed.Add(2)}
$a.Query.Add(10);$a.Query.Add(11);$b.Query.Add(31);$b.Query.Add(32)
assert ([TidyCompare.Run]::Recommend($run.Rows) -like 'Quickest*Control D*') 'qualified'
$b.Youtube='Not confirmed';assert ([TidyCompare.Run]::Recommend($run.Rows) -like 'No ranking*') 'unconfirmed ranking'
$b.Youtube='Both names resolved';$a.Query[0]=33;assert ([TidyCompare.Run]::Recommend($run.Rows) -like 'No clear*') 'unstable performance'
$cancel=[TidyCompare.Run]::new();$cancel.Cancel();$cancel.Start();while(!$cancel.Finished){Start-Sleep -Milliseconds 10};assert ($cancel.Progress -eq 'Stopped' -and $cancel.Report -like '*No recommendation*') 'cancel pre-start'
$null=$script:AdbDiagnostics.Clear();$script:Scan=$null;$script:LastDnsRead=$null;$script:ProviderTestSnapshot=$cancel;assert ((Get-ShareableTidyDiagnostics) -like '*PC network test*Stopped*') 'test not shared'
'Checks passed.'
