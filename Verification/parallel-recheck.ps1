param($Root,[switch]$Prior)
$ErrorActionPreference='Stop'
. "$Root/App/Engine.ps1";. "$Root/App/Discovery.ps1"
$ast=[Management.Automation.Language.Parser]::ParseFile("$Root/App/FireTV-Tidy.ps1",[ref]$null,[ref]$null)
$names=@('Get-TVConnectionInput','Set-TVEndpointChoices','Reset-TVEndpointChoices','Start-TVDiscovery','Sync-TVScanNetwork')
foreach($name in $names){$fn=$ast.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$false);Invoke-Expression $fn.Extent.Text}
Add-Type 'using System.Collections;public class MockCombo165{public ArrayList Items=new ArrayList();public int SelectedIndex=-1;public string Text="";public object SelectedItem{get{return SelectedIndex>=0&&SelectedIndex<Items.Count?Items[SelectedIndex]:null;}}}
public class MockPending165{public bool IsCompleted;}
public class MockClient165{public static int Active,Peak,Launched,Closed;public bool Connected;bool open;public MockPending165 BeginConnect(string ip,int port,object x,object y){open=true;Launched++;Active++;Peak=System.Math.Max(Active,Peak);Connected=ip.EndsWith(".39")||ip.EndsWith(".40");return new MockPending165{IsCompleted=Connected};}public void EndConnect(MockPending165 p){}public void Close(){if(open){Active--;Closed++;open=false;}}}'
$script:Address=[MockCombo165]::new();$script:FindingEndpoints=$false;$script:FoundTVEndpoints=@();$script:Scan=$null;$script:Target=$null;$script:TvChoiceOutcome='';$script:TvRejected=0;$script:CancelRequested=$false;$script:DeviceInfo=[pscustomobject]@{Text=''};$script:TaskOutcome='';$script:Scope='LAN A'
function Get-TVChoiceNetworkKey {return $script:Scope}
function Set-TidyProgress($x){}
function Reset-MediaWatch {}
function Write-TidyLog($x){}
function Update-AddressScope {}
function Update-TidyUI {}
function Find-NetworkTVEndpoints {for($i=1;$i -le 40;$i++){"192.168.40.${i}:5555"}}
function New-DiscoveryTcpClient {[MockClient165]::new()}
$w=[Diagnostics.Stopwatch]::StartNew();Start-TVDiscovery;$w.Stop()
$ms=$w.ElapsedMilliseconds
if($Prior){
 if($script:FoundTVEndpoints.Count -ne 0 -or [MockClient165]::Launched -ge 39){throw 'serial baseline did not demonstrate starvation'}
 "Serial 2.16.4: ${ms}ms; attempted $([MockClient165]::Launched)/40; found 0/2 late responders; peak $([MockClient165]::Peak)."
}
else{
 if($script:FoundTVEndpoints.Count -ne 2 -or $script:TvRejected -ne 38 -or [MockClient165]::Launched -ne 40 -or [MockClient165]::Active -ne 0 -or [MockClient165]::Closed -ne 40 -or [MockClient165]::Peak -gt 64){throw 'parallel confirmation missed expected results or leaked sockets'}
 "Parallel 2.16.5: ${ms}ms; attempted $([MockClient165]::Launched)/40; found 2/2 late responders; peak $([MockClient165]::Peak); all sockets closed."
 # A network change after scanner candidates but before confirmation must not connect to them.
 function Find-NetworkTVEndpoints {$script:Scope='LAN B';return @('192.168.40.39:5555')}
 $priorCount=[MockClient165]::Launched;$failure=$false;try{Start-TVDiscovery}catch{$failure=$true}
 if(!$failure -or $script:Address.Items.Count -or [MockClient165]::Launched -ne $priorCount){throw 'network switch allowed old candidate probing'}
 'Changed network before confirmation contacted no candidates.'
 $script:Scope='LAN C';$script:CancelRequested=$false;$script:pumps=0
 function Find-NetworkTVEndpoints {for($i=1;$i -le 40;$i++){"192.168.40.${i}:5555"}}
 function Update-TidyUI {$script:pumps++;if($script:pumps -ge 2){$script:CancelRequested=$true}}
 $stopped=$false;try{Start-TVDiscovery}catch{$stopped=$true}
 if(!$stopped -or $script:Address.Items.Count -or [MockClient165]::Active -ne 0 -or [MockClient165]::Closed -ne [MockClient165]::Launched){throw 'mid-batch Stop failed to close sockets or suppress results'}
 'Cancelled in-flight batch: all sockets closed and no results published.'

}
