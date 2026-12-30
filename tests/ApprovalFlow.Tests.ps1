$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
. (Join-Path $root 'App/Engine.ps1')
$script:checks=0;$script:AdbPath='fixture';$script:queries=@();$script:network='LAN A';$script:mode='success';$script:n=0
function Check([bool]$OK,[string]$Name){if(-not $OK){throw $Name};$script:checks++}
function Get-TVChoiceNetworkKey([switch]$AllowNoDiscoveryScope){return $script:network}
function Update-TidyUI{}
function Set-TidyProgress($stage,$app){}
function Write-TidyLog($message){}
function Invoke-Adb($AdbArguments,$TimeoutSeconds,[switch]$AllowFailure){
    $script:queries+=@($AdbArguments -join ' ')
    if($AdbArguments[0] -ceq 'version'){return [pscustomobject]@{Code=0;Out='ADB 1.0.41';Error=''}}
    if($AdbArguments[0] -ceq 'devices'){
      $script:n++;$state='unauthorized';$id='1'
      switch($script:mode){
        'success'{if($script:n -ge 3){$state='device'}}
        'other'{if($script:n -ge 2){$state='device';$id='2'}}
        'offline'{$state='offline'}
        'cancel'{$script:CancelRequested=$true}
        'drift'{$script:network='LAN B'}
      }
      return [pscustomobject]@{Code=0;Out=("List of devices attached`n192.168.40.128:5555 $state transport_id:$id`n192.168.40.99:5555 device transport_id:5");Error=''}
    }
    if(($AdbArguments -join ' ') -ceq '-t 1 get-state'){return [pscustomobject]@{Code=0;Out='device';Error=''}}
    throw ('Unexpected command: '+($AdbArguments -join ' '))
}
$endpoint='192.168.40.128:5555'
$recognized=Get-SelectedAdbTransport "192.168.40.128:5555 unauthorized transport_id:1" $endpoint
Check ($recognized.State -ceq 'unauthorized' -and $recognized.TransportId -ceq '1') 'exact user diagnostic shape captured'
$id='';try{Connect-NetworkTV $endpoint}catch{Check ([bool]$_.Exception.Data['AdbNeedsApproval']) 'expected approval exception';$id=[string]$_.Exception.Data['AdbApprovalTransportId']}
Check ($id -ceq '1' -and -not $script:Target) 'transport identity retained and no target armed'
$r=Wait-SelectedAdbApproval $endpoint 'LAN A' $id -Seconds 5 -IntervalMilliseconds 0
Check ($r.State -ceq 'device' -and $r.Polls -eq 2) 'same transport approved and ready after two polls'
Check (($script:queries -join ';') -ceq 'version;devices -l;devices -l;devices -l;-t 1 get-state') 'no retry connect/disconnect/shell or subnet scan'
Check (-not $script:Target) 'approval helper does not arm target or scan'
foreach($case in @('other','offline','cancel','drift','timeout')){
 $script:queries=@();$script:n=1;$script:mode=$case;$script:network='LAN A';$script:CancelRequested=$false
 $r=Wait-SelectedAdbApproval $endpoint 'LAN A' '1' -Seconds 1 -IntervalMilliseconds 50
 $want=switch($case){other{'transport changed'}offline{'offline'}cancel{'cancelled'}drift{'network changed'}timeout{'timed out'}}
 Check ($r.State -ceq $want) ($case+' terminates safely')
 Check (-not ($script:queries -match 'shell|connect|disconnect|get-state') -and -not $script:Target) ($case+' no device reads/writes')
}
$tree=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'App/FireTV-Tidy.ps1'),[ref]$null,[ref]$null)
$fn=$tree.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq 'Start-NetworkScan'},$true)
Check ($fn.Extent.Text -match 'Wait-SelectedAdbApproval' -and $fn.Extent.Text -match 'if\(\$approval.State -cne ''device''\)') 'entrypoint gates preview on approved state'
$task=$tree.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq 'Run-Task'},$true)
Check ($task.Extent.Text -match "Data\['AdbNeedsApproval'\]" -and $task.Extent.Text -match "else \{Write-TidyLog \('Error location:") 'expected state suppressed, unexpected stack retained'
"Dwell approval: $script:checks checks passed"
