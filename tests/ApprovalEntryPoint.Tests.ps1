$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
. (Join-Path $root 'App/Engine.ps1')
$tree=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'App/FireTV-Tidy.ps1'),[ref]$null,[ref]$null)
foreach($name in @('ConvertFrom-TVChoiceLabel','Get-TVConnectionInput','Set-TVEndpointChoices','Reset-TVEndpointChoices','Remove-TVEndpointChoice','Start-NetworkScan','Run-Task')){
 $fn=$tree.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq $name},$true)
 . ([scriptblock]::Create($fn.Extent.Text))
}
# Execute the actual new pending task route from InterfacePanel, with real source initialization.
$panelTree=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'App/InterfacePanel.ps1'),[ref]$null,[ref]$null)
$pendingInit=@($panelTree.EndBlock.Statements | Where-Object {$_ -is [Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -ceq '$script:DwellPendingTask'})
if($pendingInit.Count -ne 1){throw 'Missing actual pending-task startup initializer'}
. ([scriptblock]::Create($pendingInit[0].Extent.Text))
foreach($name in @('Get-DwellTaskDestination','Complete-DwellPendingTask')){
 $fn=$panelTree.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq $name},$true)
 if($null -eq $fn){throw ('Missing actual task-route function '+$name)}
 . ([scriptblock]::Create($fn.Extent.Text))
}
$script:AdBlockTab='DNS page'
function Select-TidyPage($page){$script:trace+=@('navigate '+$page)}
Add-Type 'using System.Collections;public class ApprovalCombo{public ArrayList Items=new ArrayList();public int SelectedIndex=-1;public string Text="";public object SelectedItem {get{return null;}}}'
$script:Address=[ApprovalCombo]::new();$script:DeviceInfo=[pscustomobject]@{Text=''};$script:FindingEndpoints=$false
$script:network='LAN A';$script:checks=0;$script:trace=@();$script:mode='success';$script:DataRoot=Join-Path ([IO.Path]::GetTempPath()) ('dwell-approval-'+[guid]::NewGuid().ToString())
$null=[IO.Directory]::CreateDirectory($script:DataRoot)
$endpoint='192.168.40.128:5555'
function Check([bool]$OK,[string]$Name){if(-not $OK){throw $Name};$script:checks++}
function Get-TVChoiceNetworkKey([switch]$AllowNoDiscoveryScope){return $script:network}
function Show-DisconnectedView{$script:Scan=$null;$script:Target=$null}
function Set-TidyProgress($stage,$app){}
function Write-TidyLog($message){}
function Update-StartWorkspace{}
function Connect-NetworkTV($address){$script:trace+=@('connect '+$address);throw (New-AdbAuthorizationException '1')}
function Wait-SelectedAdbApproval($address,$key,$id){
 Check ($address -ceq $endpoint -and $key -ceq 'LAN A' -and $id -ceq '1') 'only exact transport is waited on'
 Check ($script:DeviceInfo.Text -like '*Allow on the USB debugging prompt*' -and $script:TvChoiceOutcome -ceq 'awaiting approval' -and -not $script:Target) 'inline visible approval status, target unarmed'
 $script:trace+=@('wait')
 if($script:mode -ceq 'cancelled'){$script:CancelRequested=$true}
 if($script:mode -ceq 'network changed'){$script:network='LAN B'}
 return [pscustomobject]@{State=$(if($script:mode -ceq 'success'){'device'}else{$script:mode});Polls=2}
}
function Get-DeviceIdentity {$script:trace+=@('identity');Check ($script:Target -ceq $endpoint) 'only selected authorized target read';[pscustomobject]@{Model='AFTSS';Manufacturer='Amazon';Id='test';Fingerprint='test'}}
function Get-DeviceScan {$script:trace+=@('scan');[pscustomobject]@{Identity=[pscustomobject]@{Model='AFTSS';Manufacturer='Amazon';Id='test';Fingerprint='test'}}}
function Show-Scan($value){$script:Scan=$value;$script:trace+=@('show')}
function Save-TVEndpoints($path,$choices,$selected){Check ($selected -ceq $endpoint) 'save exact approved selected endpoint';$script:trace+=@('save')}
function Show-AutomaticSetupPreview($scan){$script:trace+=@('preview')}
try{
 foreach($case in @('success','timed out','cancelled','offline','network changed','transport changed')){
    $script:trace=@();$script:mode=$case;$script:network='LAN A';$script:Scan=$null;$script:Target=$null;$script:CancelRequested=$false;$script:ScanNetworkKey='';$script:FoundTVEndpoints=@($endpoint);$script:PendingApprovalEndpoints=@($endpoint);$script:TvChoiceKey='LAN A';$script:TvChoiceTick=[Diagnostics.Stopwatch]::GetTimestamp();$script:TvChoiceOutcome='awaiting approval';$script:TaskOutcome=''
    $script:DwellPendingTask='DNS'
    Start-NetworkScan -Endpoint $endpoint -DiscoveredTarget -PreviewSetup
    if($case -ceq 'success'){
       Check (($script:trace -join ',') -ceq ('connect '+$endpoint+',wait,identity,scan,show,save,preview,navigate DNS page')) 'exact selected read-only path then queued task navigation after physical approval; no rescan, repair or write'
       Check ($script:Scan.Identity.Model -ceq 'AFTSS' -and $script:PendingApprovalEndpoints.Count -eq 0 -and $script:TvChoiceOutcome -ceq 'identified') 'approval status removed only after verified preview'
       Check (-not $script:DwellPendingTask) 'successful verified scan consumes pending task exactly once'
    }else{
       Check (($script:trace -join ',') -ceq ('connect '+$endpoint+',wait')) ($case+' no shell/read/preview/save')
       Check (-not $script:Target -and $null -eq $script:Scan -and $script:TaskOutcome) ($case+' clean non-error state with no armed TV')
       Check ($script:DwellPendingTask -ceq 'DNS') ($case+' pending task retained without navigation')
    }
 }
 # A stopped same-network scan keeps only unverified manual text, never a listed responding endpoint.
 function Connect-NetworkTV($address){$script:trace+=@('connect '+$address);$script:Target=$address;return $address}
 function Get-DeviceIdentity {
   $script:trace+=@('identity')
   if($script:mode -ceq 'cancel-before'){$script:CancelRequested=$true}
   if($script:mode -ceq 'cancel-network'){$script:CancelRequested=$true;$script:network='LAN B'}
   [pscustomobject]@{Model='AFTSS';Manufacturer='Amazon';Id='test';Fingerprint='test'}
 }
 function Get-DeviceScan {
   $script:trace+=@('scan')
   if($script:mode -ceq 'cancel-after'){$script:CancelRequested=$true}
   if($script:mode -ceq 'failure'){throw 'Lost selected TV read'}
   [pscustomobject]@{Identity=[pscustomobject]@{Model='AFTSS';Manufacturer='Amazon';Id='test';Fingerprint='test'}}
 }
 function Show-Scan($value){$script:Scan=$value;$script:trace+=@('show');if($script:mode -ceq 'cancel-preview'){$script:CancelRequested=$true}}
 foreach($case in @('cancel-before','cancel-after','cancel-preview','failure','cancel-network')){
    $script:mode=$case;$script:trace=@();$script:network='LAN A';$script:Scan=$null;$script:Target=$null;$script:CancelRequested=$false;$script:ScanNetworkKey='';$script:FoundTVEndpoints=@($endpoint,'192.168.40.130:5555');$script:PendingApprovalEndpoints=@();$script:TvChoiceKey='LAN A';$script:TvChoiceTick=[Diagnostics.Stopwatch]::GetTimestamp();$script:TvChoiceOutcome='responded';$script:TaskOutcome=''
    Set-TVEndpointChoices $script:FoundTVEndpoints $endpoint
    try{Start-NetworkScan -Endpoint $endpoint -DiscoveredTarget -PreviewSetup}catch{if($case -cne 'failure'){throw}}
    Check (-not $script:Target -and $null -eq $script:Scan -and $endpoint -cnotin @($script:FoundTVEndpoints) -and $endpoint -cnotin @($script:Address.Items)) ($case+' unarmed, old result removed')
    if($case -ceq 'cancel-network'){Check (-not (Get-TVConnectionInput)) 'changed network clears selection'}
    else{Check ((Get-TVConnectionInput) -ceq $endpoint) ($case+' retains manual retry address only')}
    Check ('save' -cnotin $script:trace -and 'preview' -cnotin $script:trace) ($case+' no saved or armed preview')
 }
 function Set-Busy([bool]$v){$script:Busy=$v}
 function Reload-Records{}
 function Show-Problem($message){}
 function Reset-TaskFixture {
   $script:Busy=$false;$script:AutomaticActive=$false;$script:AutomaticWatchIdentity=$null;$script:network='LAN A';$script:Scan=$null;$script:Target=$endpoint;$script:FoundTVEndpoints=@($endpoint);$script:PendingApprovalEndpoints=@();$script:TvChoiceKey='LAN A';Set-TVEndpointChoices $script:FoundTVEndpoints $endpoint
 }
 Reset-TaskFixture
 Run-Task {$e=[InvalidOperationException]::new('offline');$e.Data['AdbConnectionFailure']=$true;throw $e} 'Connection read'
 Check ((Get-TVConnectionInput) -ceq $endpoint -and $endpoint -cnotin @($script:Address.Items) -and -not $script:Target) 'genuine same-network connection loss keeps manual retry only'
 Reset-TaskFixture
 Run-Task {$script:network='LAN B';$e=[InvalidOperationException]::new('offline');$e.Data['AdbConnectionFailure']=$true;throw $e} 'Connection read'
 Check (-not (Get-TVConnectionInput) -and -not $script:Target) 'genuine changed-network loss clears retry input'
 "Dwell approval entrypoint: $script:checks checks passed" 
}finally{Remove-Item -LiteralPath $script:DataRoot -Recurse -Force}
