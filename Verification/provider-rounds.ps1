param($Root,[switch]$Prior)
$ErrorActionPreference='Stop'
$source=Get-Content "$Root/App/AdBlocking.ps1" -Raw
# Replace only external transports in the shipped engine; call its actual Worker, Check, recommendation and result code.
$code=([regex]::Match($source,"(?s)Add-Type @refs -TypeDefinition @'\r?\n(.*?)\r?\n'@")).Groups[1].Value
if(!$code){throw 'could not load compiled provider engine'}
$code=$code.Replace('const string TestHost=', 'public int MockCase=0, MockRounds=0, MockContent=0, MockPlain=0, MockDownloads=0; const string TestHost=')
$code=[regex]::Replace($code,'(?s)IPAddress Query\(string host,string q,out int setup,out int lookup\)\{.*?(?=\s*public static double SpeedResult)','IPAddress Query(string host,string q,out int setup,out int lookup){Check();setup=5;lookup=8;if(q==TestHost){MockRounds++;if(MockCase==3&&MockRounds==2){Interlocked.Increment(ref networkVersion);Check();}return MockCase==4?null:IPAddress.Parse("1.1.1.1");}MockContent++;if(MockCase==1&&MockRounds==2&&q=="www.youtube.com")return null;if(MockCase==2&&MockRounds==2&&q=="cdn.jsdelivr.net")return null;return IPAddress.Parse("1.1.1.1");}'+[Environment]::NewLine+'  ')
$code=[regex]::Replace($code,'(?s)double Download\(IPAddress ip\)\{.*?(?=\s*public static string Error)','double Download(IPAddress ip){Check();MockDownloads++;return 8.5;}'+[Environment]::NewLine+'  ')
$code=[regex]::Replace($code,'(?s)public bool ProbePlain\(string address,string hostName\)\{.*?(?=\s*public void LimitTo)','public bool ProbePlain(string address,string hostName){Check();MockPlain++;return true;}'+[Environment]::NewLine+'  ')
$code=$code.Replace('TcpClient live;Process curl;','TcpClient live=null;Process curl=null;')
Add-Type -TypeDefinition $code
function Test-One($n){
 $r=[TidyCompare.Run]::new();$r.MockCase=$n;$r.LimitTo([string[]]@('p2.freedns.controld.com'));$r.Start()
 $w=[Diagnostics.Stopwatch]::StartNew();while(!$r.Finished -and $w.Elapsed.TotalSeconds -lt 7){Start-Sleep -Milliseconds 10}
 if(!$r.Finished){throw 'worker timed out'}
 return $r
}
function Assert($ok,$name){if(!$ok){throw "FAIL $name"}}
$good=Test-One 0;$yt=Test-One 1;$cdn=Test-One 2;$switch=Test-One 3;$bad=Test-One 4
Assert ($good.Rows[0].Selectable -and $good.Progress -eq 'Complete') 'stable provider accepted'
if($Prior){
 Assert ($yt.Rows[0].Selectable -and $cdn.Rows[0].Selectable -and $yt.MockContent -eq 3) 'baseline misses second-round failures'
 Assert ($bad.MockPlain -gt 0) 'baseline plain probes after unusable encrypted provider'
 'Baseline: second-round YouTube and CDN outage are both overlooked; failed encrypted provider still checked separately for unusable plain IPs.'
}
else {
 Assert (!$yt.Rows[0].Selectable -and $yt.MockContent -eq 6 -and $yt.MockPlain -eq 0) 'second-round YouTube outage excludes provider and skips plain probes'
 Assert (!$cdn.Rows[0].Selectable -and $cdn.MockContent -eq 6 -and $cdn.MockPlain -eq 0) 'second-round CDN outage excludes provider'
 Assert ($good.MockContent -eq 6 -and $good.MockPlain -eq 8 -and $good.MockDownloads -eq 3) 'two complete content checks, bounded download and ordinary IP check'
 Assert ($switch.Progress -eq 'Network changed; test again' -and !$switch.IsCurrent() -and $switch.MockPlain -eq 0) 'changed network aborts before new probes'
 Assert ($bad.MockPlain -eq 0 -and !$bad.Rows[0].Selectable) 'failed encrypted provider does not waste time probing displayed-only plain addresses'
 'Passed 6 provider-worker checks with deterministic transport failure fixtures, no external traffic.'
}
if(!$Prior){
 # Also execute the actual Click-handler body with a Stop already queued when
 # the (mocked) worker completes: the handler must retain the stopped status,
 # not present stale results even when the worker completed normally first.
 . "$Root/App/Engine.ps1";. "$Root/App/AdBlocking.ps1"
 $panel=[Management.Automation.Language.Parser]::ParseFile("$Root/App/AdBlockingPanel.ps1",[ref]$null,[ref]$null)
 foreach($name in 'Start-ProviderComparison','Get-VerifiedProviderSummary'){
  $fn=$panel.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$false);Invoke-Expression $fn.Extent.Text
 }
 function Sync-TestedDnsChoices {}
 function Update-DnsProviderDetails {}
 function Update-TidyUI {}
 $script:DnsReport=[pscustomobject]@{Text=''};$script:ProviderSummaryShown=$false;$script:CancelRequested=$true;$script:VerifiedChoiceKey=$null
 Start-ProviderComparison
 Assert ($null -ne $script:ProviderTestSnapshot -and !$script:ProviderTestSnapshot.IsCurrent() -and $script:ProviderTestSnapshot.Report -like '*Stopped by user*' -and $script:DnsReport.Text -like '*No current results*') 'stop race preserves diagnostic and invalidates result'
 'Passed provider Stop-handler diagnostic and late completion guard.'
}
