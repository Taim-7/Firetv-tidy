param($Root,[switch]$Prior)
$ErrorActionPreference='Stop'
. "$Root/App/Engine.ps1"
$main=[Management.Automation.Language.Parser]::ParseFile("$Root/App/FireTV-Tidy.ps1",[ref]$null,[ref]$null)
$fn=$main.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Request-TVRestart'},$false);Invoke-Expression $fn.Extent.Text
$script:stage='normal';$script:writes=0;$script:readyCalls=0;$script:identityCalls=0;$script:network='A';$script:ScanNetworkKey='A';$script:CancelRequested=$false
$script:DeviceInfo=[pscustomobject]@{Text=''};$script:LastChange=[DateTime]::MinValue
function Run-Task($a){& $a}
function Assert-DeviceReady {$script:readyCalls++}
function Assert-CurrentScan {if($script:ScanNetworkKey -cne $script:network){throw 'Network changed'};Assert-DeviceReady; $i=Get-DeviceIdentity;if($i.Id -cne $script:Scan.Identity.Id -or $i.Fingerprint -cne $script:Scan.Identity.Fingerprint){throw 'Scan changed'}}
function Get-DeviceIdentity {$script:identityCalls++;return $script:current}
function Assert-ExpectedDeviceIdentity($expected) {$i=Get-DeviceIdentity;if($i.Id -cne $expected.Id -or $i.Fingerprint -cne $expected.Fingerprint){throw 'TV changed'}}
function Assert-TidyWriteContinue {if($script:CancelRequested){throw 'Stopped'}}
function Confirm-Plan {
 switch($script:stage){
  'drift' {$script:current=[pscustomobject]@{Id='A';Fingerprint='FW2';Model='AFTX'}}
  'network' {$script:network='B'}
  'stop' {$script:CancelRequested=$true}
  'wrong-id' {$script:current=[pscustomobject]@{Id='B';Fingerprint='FW1';Model='AFTX'}}
  'decline' {return $false}
 }
 return $true
}
function Invoke-Adb {param($AdbArguments);if('reboot' -in $AdbArguments){$script:writes++}}
function Write-TidyLog($x){}
function Show-Rows {}
function Show-DisconnectedView {$script:Scan=$null;$script:Target=$null}
function Remove-TVEndpointChoice($x){}
function Sync-TVScanNetwork {}
function Run-One($mode){
 $script:current=[pscustomobject]@{Id='A';Fingerprint='FW1';Model='AFTX'}
 $script:Scan=[pscustomobject]@{Identity=$script:current}
 $script:Target='192.168.40.10:5555';$script:stage=$mode;$script:writes=0;$script:network='A';$script:ScanNetworkKey='A';$script:CancelRequested=$false
 $err=$false;try {Request-TVRestart}catch{$err=$true}
 return [pscustomobject]@{Writes=$script:writes;Error=$err}
}
$drift=Run-One 'drift';$net=Run-One 'network';$stopped=Run-One 'stop';$different=Run-One 'wrong-id'
if($Prior){
 if($drift.Writes -ne 1 -or $net.Writes -ne 1 -or $stopped.Writes -ne 1 -or $different.Writes -ne 1){throw 'old restart fixture unexpected'}
 'Baseline: restart still dispatched after firmware/identity/network/Stop change in confirmation.'
}
else{
 foreach($x in $drift,$net,$stopped,$different){if($x.Writes){throw 'changed review dispatches reboot'}}
 $one=Run-One 'normal';$no=Run-One 'decline'
 if($one.Writes -ne 1 -or $no.Writes -ne 0){throw 'normal or declined restart regression'}
 'Passed six actual Restart-handler checks using only mocked ADB (no device contacted).'
}
