$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
. (Join-Path $root 'App/Engine.ps1')
. (Join-Path $root 'App/Discovery.ps1')
$tree=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'App/FireTV-Tidy.ps1'),[ref]$null,[ref]$null)
foreach($name in @('ConvertFrom-TVChoiceLabel','Get-TVConnectionInput','Set-TVEndpointChoices','Reset-TVEndpointChoices','Start-TVDiscovery')){
 $fn=$tree.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq $name},$true)
 . ([scriptblock]::Create($fn.Extent.Text))
}
Add-Type 'using System.Collections;public class DwellDiscoveryCombo{public ArrayList Items=new ArrayList();public int SelectedIndex=-1;public string Text="";public object SelectedItem {get{return SelectedIndex>=0&&SelectedIndex<Items.Count?Items[SelectedIndex]:null;}}}'
$script:Address=[DwellDiscoveryCombo]::new();$script:DeviceInfo=[pscustomobject]@{Text=''};$script:Scan=$null;$script:Target=$null;$script:FindingEndpoints=$false;$script:FoundTVEndpoints=@();$script:PendingApprovalEndpoints=@();$script:TvChoiceTick=0L;$script:CancelRequested=$false
$script:network='LAN A';$script:TaskOutcome='';$script:mode='none';$script:count=0
function Check([bool]$OK,[string]$Name){if(-not $OK){throw $Name};$script:count++}
function Set-TidyProgress($p){}
function Sync-TVScanNetwork {}
function Reset-MediaWatch {}
function Write-TidyLog($s){}
function Update-AddressScope {}
function Get-TVChoiceNetworkKey {return $script:network}
function Get-LocalDiscoveryScopes {New-DiscoveryScope '192.168.40.1' 24}
function Select-DiscoveryScope($scopes) {if($script:mode -ceq 'cancel-scope'){return $null};return $scopes[0]}
function Find-NetworkTVEndpoints($ExpectedKey,$SelectedScope) {
 if($SelectedScope.Address -cne '192.168.40.1'){throw 'wrong selected LAN'}
 $script:LastDiscovery=[pscustomobject]@{PendingApproval=@('192.168.40.4:5555')}
 return @('192.168.40.3:5555','192.168.40.4:5555')
}
function Confirm-NetworkTVEndpoints($Candidates,$ExpectedKey){if($script:mode -ceq 'none'){return @('192.168.40.3:5555')};return @()}
function Select-PendingDiscoveryAddress {throw 'Pending approvals must never open a modal'}
Start-TVDiscovery
Check ($script:Address.Items.Count -eq 2 -and $script:Address.Items[0] -ceq '192.168.40.3:5555' -and $script:Address.Items[1] -like '*Needs approval' -and -not $script:Address.Text) 'both confirmed and approval responses are listed distinctly'
$script:Address.Text=$script:Address.Items[1]
Check ((Get-TVConnectionInput) -ceq '192.168.40.4:5555') 'status label is removed from connection input'
$script:mode='choose';Start-TVDiscovery
Check ($script:Address.Items.Count -eq 1 -and $script:Address.Text -ceq '192.168.40.4:5555' -and $script:TvChoiceOutcome -ceq 'awaiting approval') 'sole pending address selected inline'
Check ($script:DeviceInfo.Text -like '*Get ADB first*' -and $script:DeviceInfo.Text -like '*approve debugging*') 'inline prerequisite guidance when no reviewed ADB exists'
# A stubbed, ready ADB path must still show the original explicit TV approval guidance.
$script:AdbPath='reviewed ADB fixture';Start-TVDiscovery
Check ($script:DeviceInfo.Text -like '*allow debugging*' -and $script:Address.Text -ceq '192.168.40.4:5555') 'inline approval instructions once ADB is ready'
$script:mode='cancel-scope';Start-TVDiscovery
Check ($script:Address.Items.Count -eq 0 -and -not $script:Address.Text) 'network selection cancellation clears results'
$fn=$tree.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq 'Select-PendingDiscoveryAddress'},$true)
Check ($null -eq $fn) 'no separate approval modal'
$fn=$tree.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq 'Select-DiscoveryScope'},$true)
Check ($fn.Extent.Text -notmatch '\bNew-Button\b' -and $fn.Extent.Text -match 'Dispose\(\)') 'temporary buttons not registered persistent busy controls'
"Dwell discovery UI: $script:count checks passed"
