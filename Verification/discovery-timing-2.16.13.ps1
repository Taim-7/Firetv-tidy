param([string]$Root)
$ErrorActionPreference='Stop'
. (Join-Path $Root 'App/Engine.ps1')
. (Join-Path $Root 'App/Discovery.ps1')
Add-Type @'
using System;
using System.Diagnostics;
using System.Net.Sockets;
public class TidyPickerEpoch { public static int Current {get{return 0;}} }
public class ScanFixtureResult { Stopwatch sw=Stopwatch.StartNew(); int ms; public ScanFixtureResult(int m){ms=m;} public bool IsCompleted {get{return sw.ElapsedMilliseconds>=ms;}} }
public class ScanFixtureClient {
  public static int Created=0,Closed=0,Max=0,Open=0;
  public ScanFixtureClient(){Created++;Open++;Max=Math.Max(Max,Open);}
  public ScanFixtureResult BeginConnect(object ip,int port,object x,object y){var s=ip.ToString();int n=int.Parse(s.Substring(s.LastIndexOf('.')+1));return new ScanFixtureResult(n%5==0?70:2000);}
  public void EndConnect(object p){throw new SocketException(10061);}
  public bool Connected {get{return false;}}
  public void Close(){Closed++;Open--;}
}
'@
$script:checks=0;$script:logs=@();$script:CancelRequested=$false;$script:AdbPath='fixture'
function Update-TidyUI{}
function Set-TidyProgress($p){}
function Write-TidyLog($x){$script:logs+=@($x)}
function Get-LocalDiscoveryScopes {New-DiscoveryScope '192.168.40.1' 24}
function Get-TVChoiceNetworkKey([switch]$AllowNoDiscoveryScope){$script:checks++;Start-Sleep -Milliseconds 120;return '0:fixture'}
function New-DiscoveryTcpClient($LocalAddress='') {[ScanFixtureClient]::new()}
function Invoke-Adb($AdbArguments,$TimeoutSeconds,[switch]$AllowFailure){Start-Sleep -Milliseconds 650;return [pscustomobject]@{Code=0;Out='List of devices attached';Error=''}}
$sw=[Diagnostics.Stopwatch]::StartNew()
$scope=New-DiscoveryScope '192.168.40.1' 24
$candidates=@(Find-NetworkTVEndpoints -ExpectedKey '0:fixture' -SelectedScope $scope)
$r=@(Confirm-NetworkTVEndpoints $candidates -ExpectedKey '0:fixture')
[pscustomobject]@{Count=$r.Count;Scanned=[ScanFixtureClient]::Created;Closed=[ScanFixtureClient]::Closed;MaxConcurrency=[ScanFixtureClient]::Max;ScopeChecks=$script:checks;ElapsedMs=$sw.ElapsedMilliseconds;Phases=$script:logs} | ConvertTo-Json -Compress
