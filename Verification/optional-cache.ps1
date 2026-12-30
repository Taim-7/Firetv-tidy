param($Root,[switch]$Prior)
$ErrorActionPreference='Stop'
. "$Root/App/Engine.ps1";. "$Root/App/Discovery.ps1"
$script:AdbPath='fixture';$script:CancelRequested=$false;$script:mode='fail'
function Set-TidyProgress($x){}
function Write-TidyLog($x){}
function Get-LocalDiscoveryScopes {New-DiscoveryScope '192.168.40.1' 24}
function Find-NmapProgram {return ''}
function Invoke-TcpDiscovery($scopes){return @('192.168.40.10:5555')}
function Invoke-Adb {
 param($AdbArguments,$TimeoutSeconds,[switch]$AllowFailure)
 switch($script:mode){
 'fail' {throw 'fixture: ADB server timed out'}
 'cancel' {$script:CancelRequested=$true;throw 'fixture: cancelled ADB lookup'}
 default {
  $out=switch($AdbArguments[-1]){'get-state'{'device'} 'ro.product.model'{'AFTSS'} 'ro.product.manufacturer'{'Amazon'} default{'192.168.40.11:5777 device model:AFTSS'}}
  return [pscustomobject]@{Code=0;Out=$out;Error=''}
 }
 }
}
$first=@();$err=$false;try {$first=@(Find-NetworkTVEndpoints)}catch {$err=$true}
if($Prior){
 if(!$err -or $first.Count){throw 'baseline expected ADB failure to suppress TCP result'}
 'Baseline: optional ADB inventory fault hides a responding TCP endpoint.'
}
else{
 if($err -or $first.Count -ne 1 -or $first[0] -cne '192.168.40.10:5555'){throw 'valid TCP result lost due to optional ADB'}
 $script:mode='normal';$next=@(Find-NetworkTVEndpoints)
 if($next.Count -ne 2 -or '192.168.40.11:5777' -cnotin $next){throw 'non-default port ADB result lost'}
 $script:mode='cancel';$err=$false;try{$null=Find-NetworkTVEndpoints}catch{$err=$true}
 if(!$err){throw 'cancellation should suppress findings'}
 'Passed three optional-cache failure, valid nondefault-port and cancellation checks.'
}
