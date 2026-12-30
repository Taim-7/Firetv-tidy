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
$names+=@('Reset-TVEndpointChoices','Sync-TVEndpointChoices','Remove-TVEndpointChoice');$names+='Sync-TVScanNetwork'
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


$script:ScanNetworkKey='';$script:mockNetwork='LAN A';$script:mode='two';DoCheck;$script:Address.Text=$live
$script:needsApproval=$true
function Show-DisconnectedView {$script:Scan=$null;$script:Target=$null;$script:ScanNetworkKey=''}
function Connect-NetworkTV($requested) {if($script:needsApproval){if($Prior){throw 'ADB reports unauthorized.'};throw (New-AdbAuthorizationException)};$script:Target=$requested;return $requested}
$script:authIdentity=[pscustomobject]@{Id='one';Fingerprint='FW';SDK=28;Model='AFTM';Manufacturer='Amazon'}
function Get-DeviceIdentity {$script:authIdentity}
function Get-DeviceScan {[pscustomobject]@{Identity=$script:authIdentity;Rows=@()}}
function Show-Scan($x){$script:Scan=$x}
function Show-AutomaticSetupPreview($x){}
$err=$false;try{Connect-SelectedTV -PreviewSetup}catch{$err=$true}
if($Prior){
 Assert ($err -and !$script:Address.Text -and $live -cnotin $script:Address.Items) 'old authorization failure clears retry input'
 "Baseline: authorization prompt erases the selected address; manual leading-zero input is $((ConvertTo-NetworkTarget '192.168.001.010:5555')); .NET parses last octet as $(([ipaddress]'192.168.1.010').ToString())."
 return
}
Assert ($err -and $script:Address.Text -ceq $live -and $live -cnotin $script:Address.Items -and $live2 -cin $script:Address.Items -and $script:TvChoiceOutcome -ceq 'awaiting approval' -and !$script:Scan -and !$script:Target) 'authorization retry address remains manual, not falsely confirmed'
$copy=Get-ShareableTidyDiagnostics
Assert ($copy -like '*awaiting approval*' -and $copy -notlike '*192.168*') 'approval diagnostic is privacy-safe'
$script:needsApproval=$false;Connect-SelectedTV -PreviewSetup
Assert ($script:Scan -and $script:Address.Text -ceq $live -and $live -cin $script:Address.Items -and $script:Target -ceq $live) 'same entry retries after approval'
Assert ((ConvertTo-NetworkTarget '192.168.001.010:05555') -ceq '192.168.1.10:5555') 'leading zeros canonicalized as decimal before ADB and TCP'
Assert ((ConvertTo-NetworkTarget '192.168.1.10') -ceq '192.168.1.10:5555') 'ordinary manual input retained'
"Passed $script:TestCount approval retry/address validation cases."
