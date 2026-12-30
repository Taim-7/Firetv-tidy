param($Root,[switch]$Prior)
$Baseline=$false
$ErrorActionPreference='Stop'
$rootPath=(Resolve-Path $Root).Path
. "$rootPath/App/Engine.ps1"
. "$rootPath/App/Discovery.ps1"
$ast=[Management.Automation.Language.Parser]::ParseFile("$rootPath/App/FireTV-Tidy.ps1",[ref]$null,[ref]$null)
function Import-TestFunctions($ast,[string[]]$names) {
    foreach($name in $names) {
        $fn=$ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$false)
        if(!$fn){throw "missing $name"}
        Set-Item -Path "function:script:$name" -Value $fn.Body.GetScriptBlock()
    }
}
$names=@('Get-TVConnectionInput','Set-TVEndpointChoices','Initialize-SavedTVSelection','Start-TVDiscovery','Start-NetworkScan','Get-ShareableTidyDiagnostics','Connect-SelectedTV')
$names+=@('Reset-TVEndpointChoices','Sync-TVEndpointChoices','Remove-TVEndpointChoice');if(!$Prior){$names+='Sync-TVScanNetwork'}
# Load complete definitions so positional parameters and switch declarations remain intact.
foreach($name in $names) {$fn=$ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$false);if(!$fn){throw "missing $name"};Invoke-Expression $fn.Extent.Text}
$script:TestCount=0
function Assert($ok,$m){if(!$ok){throw "FAILED: $m"};$script:TestCount++}
Add-Type 'using System;using System.Collections;public class ComboFixture {public ArrayList Items=new ArrayList(); public int SelectedIndex=-1;public string Text="";public object SelectedItem {get{return SelectedIndex>=0 && SelectedIndex<Items.Count?Items[SelectedIndex]:null;}}}'
$script:Address=[ComboFixture]::new();$script:DeviceInfo=[pscustomobject]@{Text=''};$script:Scan=$null;$script:Target=$null;$script:FindingEndpoints=$false;$script:Busy=$false;$script:FoundTVEndpoints=@();$script:TvChoiceTick=0L;$script:TvChoiceOutcome='not checked';$script:TvChoiceKey='';$script:TvRejected=0;$script:TaskOutcome='';$script:CancelRequested=$false
$script:DataRoot=Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($script:DataRoot)
$old='192.168.40.31:5555';$live='192.168.40.32:5555';$down='192.168.40.33:5555';$live2='192.168.40.34:5555'
$script:old=$old;$script:live=$live;$script:down=$down;$script:live2=$live2
function Set-TidyProgress($p) {}
function Update-TaskIndicator {}
function Update-StartWorkspace {}
function Reset-MediaWatch {}
function Write-TidyLog($s) {}
if(!$Baseline) {
 $i=[Management.Automation.Language.Parser]::ParseFile("$rootPath/App/InterfacePanel.ps1",[ref]$null,[ref]$null)
 $fn=$i.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Update-AddressScope'},$false);Invoke-Expression $fn.Extent.Text
 $retryRefused=[pscustomobject]@{Enabled=$false}
 function Reset-DeviceViewScope($identity) {}
 function Show-Rows {}
 function Update-LauncherStatus {}
 function Update-AdBlockingStatus {}
 function Update-MaintenanceStatus {}
 function Update-AutoSetupStatus {}
 function Update-UndoWorkspace {}
}
function Run-Task($action,$task){$script:TaskOutcome='';$script:CancelRequested=$false;$script:Busy=$true;try{& $action}finally{$script:Busy=$false}}
$script:mode='empty';$script:mockNetwork='LAN A';$script:findCount=0;$script:probeCount=0
function Get-TVChoiceNetworkKey{return $script:mockNetwork}
function Find-NetworkTVEndpoints {
    $script:findCount++
    if($script:mode -eq 'offline'){throw 'Offline'}
    if($script:mode -eq 'cancel'){$script:CancelRequested=$true;return @($live)}
    if($script:mode -eq 'empty'){return @()}
    if($script:mode -eq 'one'){return @($live,$down,$live)}
    if($script:mode -eq 'change'){$script:mockNetwork='LAN B';return @($live)}
    return @($live2,$down,$live)
}
function Test-NetworkEndpoint($Target,$TimeoutMilliseconds){$script:probeCount++;return ($Target -in @($live,$live2))}
function Confirm-NetworkTVEndpoints($Candidates,$ExpectedKey){foreach($item in @($Candidates)){if($script:CancelRequested){return};if(Test-NetworkEndpoint $item 450){$item}}}
function Painted {return (@($script:Address.Items) -join '|')+' / '+$script:Address.Text}
function DoCheck {Run-Task {Start-TVDiscovery} 'Checking'}
$script:LastDnsRead=$null;$script:ProviderTestSnapshot=$null

$script:ScanNetworkKey=''
$script:mockNetwork='LAN A';$script:mode='one';DoCheck
$script:Scan=[pscustomobject]@{Identity=[pscustomobject]@{Id='one';Fingerprint='FW';SDK=28};Rows=@()}
$script:Target=$live;$script:ScanNetworkKey='LAN A'
function Show-DisconnectedView {$script:Scan=$null;$script:Target=$null;$script:ScanNetworkKey=''}
$script:mockNetwork='LAN B';DoCheck
if ($Prior) {Assert ($script:Scan -and $script:Target -ceq $live) 'old same-IP preview stays armed';'Baseline: same IP on changed LAN retains the old preview'}
else {Assert (!$script:Scan -and !$script:Target -and $script:Address.Text -ceq $live) 'same IP on changed network visible only as unscanned response'}
$script:mode='one';DoCheck
$script:failedConnect=$false;$script:phase='normal'
function Connect-NetworkTV($requested) {$script:Target=$requested;return $requested}
$script:testIdentity=[pscustomobject]@{Id='a';Fingerprint='fw';SDK=28;Model='AFTM';Manufacturer='Amazon'}
function Get-DeviceIdentity {$script:testIdentity}
function Get-DeviceScan {
 if($script:phase -eq 'change'){$script:mockNetwork='LAN C'}
 if($script:phase -eq 'stop'){$script:CancelRequested=$true}
 return [pscustomobject]@{Identity=$script:testIdentity;Rows=@()}
}
function Show-Scan($x){$script:Scan=$x}
function Show-AutomaticSetupPreview($x) {$script:previewCount++}
$script:previewCount=0
$script:phase='change';$err=$false;try {Connect-SelectedTV -PreviewSetup}catch{$err=$true}
if($Prior){Assert ($script:Scan -and $script:previewCount -eq 1) 'old midway LAN change arms view';'Baseline: mid-scan network change still publishes preview'}
else {Assert ($err -and !$script:Scan -and !$script:Target -and $script:previewCount -eq 0 -and $script:Address.Items.Count -eq 0) 'changed network cannot publish preview or choices'}
$script:mode='one';DoCheck
$script:phase='stop';$err=$false;try{Connect-SelectedTV -PreviewSetup}catch{$err=$true}
if($Prior){Assert ($script:Scan -and $script:previewCount -eq 2) 'old midway cancel still arms view';'Baseline: stopping after final scan reply still publishes preview'}
else {Assert (!$script:Scan -and !$script:Target -and $script:previewCount -eq 0) 'stopped last reply cannot publish preview'}
if(!$Prior){
 $script:phase='normal';$script:mode='one';DoCheck;Connect-SelectedTV -PreviewSetup
 Assert ($script:Scan -and $script:ScanNetworkKey -ceq $script:mockNetwork -and $script:previewCount -eq 1) 'normal scan remains usable'
 $script:mockNetwork='LAN D';Sync-TVEndpointChoices -NetworkOnly
 Assert (!$script:Target -and !$script:Scan -and !$script:Address.Text) 'idle network change clears preview and choices'
 $script:phase='normal';$script:mode='one';DoCheck;Connect-SelectedTV -PreviewSetup
 $script:TvChoiceTick=[Diagnostics.Stopwatch]::GetTimestamp()-61*[Diagnostics.Stopwatch]::Frequency
 Sync-TVEndpointChoices -NetworkOnly
 Assert ($script:Scan -and $script:Target -ceq $live) 'unchanged network idle timer does not destroy reading workflow'
 $script:mockNetwork='LAN E';$script:Address.Text='192.168.99.2:5555';Sync-TVEndpointChoices -NetworkOnly
 Assert (!$script:Scan -and $script:Address.Text -ceq '192.168.99.2:5555' -and $script:Address.Items.Count -eq 0) 'explicit typed IP retained without old scan'
}
if(!$Prior){
 $script:phase='normal';$script:mode='one';DoCheck;Connect-SelectedTV -PreviewSetup
 $l=[Management.Automation.Language.Parser]::ParseFile("$rootPath/App/LauncherPanel.ps1",[ref]$null,[ref]$null)
 $fn=$l.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Assert-CurrentScan'},$false);Invoke-Expression $fn.Extent.Text
 $script:checkDeviceCalls=0
 function Assert-DeviceReady {$script:checkDeviceCalls++}
 $script:mockNetwork='LAN F'
 $errorBeforeRead=$false;try{Assert-CurrentScan}catch{$errorBeforeRead=$true}
 Assert ($errorBeforeRead -and !$script:Scan -and !$script:Target -and $script:checkDeviceCalls -eq 0) 'action gate invalidates disconnected old scan before any device read'
}
Write-Output "Passed $script:TestCount network-continuity/cancellation checks." 
