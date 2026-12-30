param($Root='fire-public',[switch]$Baseline,[switch]$BoundedLoopback)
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
if (!$Baseline) {$names+=@('Reset-TVEndpointChoices','Sync-TVEndpointChoices','Remove-TVEndpointChoice','Sync-TVScanNetwork')}
# Load complete definitions so positional parameters and switch declarations remain intact.
foreach($name in $names) {$fn=$ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$false);if(!$fn){throw "missing $name"};Invoke-Expression $fn.Extent.Text}
$script:TestCount=0
function Assert($ok,$m){if(!$ok){throw "FAILED: $m"};$script:TestCount++}
Add-Type 'using System;using System.Collections;public class ComboFixture {public ArrayList Items=new ArrayList(); public int SelectedIndex=-1;public string Text="";public object SelectedItem {get{return SelectedIndex>=0 && SelectedIndex<Items.Count?Items[SelectedIndex]:null;}}}'
$script:Address=[ComboFixture]::new();$script:DeviceInfo=[pscustomobject]@{Text=''};$script:Scan=$null;$script:Target=$null;$script:FindingEndpoints=$false;$script:Busy=$false;$script:FoundTVEndpoints=@();$script:TvChoiceTick=0L;$script:TvChoiceOutcome='not checked';$script:TvChoiceKey='';$script:ScanNetworkKey='';$script:TvRejected=0;$script:TaskOutcome='';$script:CancelRequested=$false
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
try {
    [IO.File]::WriteAllText((Join-Path $script:DataRoot 'saved-tvs.json'),(@{Schema=1;Endpoints=@($old,$down);LastSelected=$old}|ConvertTo-Json))
    [IO.File]::WriteAllText((Join-Path $script:DataRoot 'network-address.txt'),$old)
    Initialize-SavedTVSelection
    if ($Baseline) {
        Write-Output "2.16.2 old entries at startup: $($script:Address.Items.Count); nonempty selection=$([bool]$script:Address.Text)"
        Assert ($script:Address.Items.Count -eq 2 -and $script:Address.Text -eq $old) 'baseline startup'
        DoCheck
        Write-Output "2.16.2 after zero responses: $($script:Address.Items.Count); old selection retained=$($script:Address.Text -eq $old)"
        Assert ($script:Address.Items.Count -eq 2 -and $script:Address.Text -eq $old) 'baseline empty'
        $script:mode='one';DoCheck;Assert ($old -in $script:Address.Items -and $down -in $script:Address.Items) 'baseline mixed'
        Write-Output "Reproduced: $script:TestCount failures of the desired behavior in old release"
        return
    }
    Assert ($script:Address.Items.Count -eq 0 -and !$script:Address.Text -and $script:findCount -eq 0 -and $script:probeCount -eq 0) 'startup restores no addresses or network probes'
    DoCheck;Assert ($script:Address.Items.Count -eq 0 -and !$script:Address.Text -and $script:TvChoiceOutcome -eq 'none') 'none means none'
    $script:mode='one';DoCheck
    Assert ($script:Address.Items.Count -eq 1 -and $script:Address.Text -ceq $live -and $script:TvRejected -eq 1) 'mixed cached/down+live yields live only, deduped'
    $script:mode='two';DoCheck
    Assert ($script:Address.Items.Count -eq 2 -and $script:Address.Text -ceq $live -and $old -notin $script:Address.Items) 'two hosts retain only a freshly reconfirmed selection'
    $script:Address.Text=$old;DoCheck
    Assert (!$script:Address.Text -and $script:Address.SelectedIndex -eq -1 -and $old -notin $script:Address.Items) 'stale typed selection not shown if no longer responded'
    $script:mode='one';DoCheck;$script:Scan=@{Identity=@{SDK=25};Rows=@()};$script:Target=$live
    $script:mode='empty';DoCheck
    Assert ($script:Address.Items.Count -eq 0 -and !$script:Address.Text -and $null -eq $script:Scan) 'old active preview disarmed when address disappears'
    $script:mode='two';DoCheck;$script:Scan=@{Identity=@{SDK=25};Rows=@()};$script:Target=$live;$script:Address.Text=$live
    DoCheck;Assert ($script:Scan -and $script:Target -ceq $live -and $script:Address.Text -ceq $live) 'active preview kept if still responsive'
    $script:Scan=$null;$script:Target=$null
    $script:mode='one';DoCheck;$script:mode='offline';$failed=$false;try{DoCheck}catch{$failed=$true}
    Assert ($failed -and $script:Address.Items.Count -eq 0 -and !$script:Address.Text -and $script:TvChoiceOutcome -eq 'failed') 'failure never retains rows'
    $script:mode='one';DoCheck;$script:mode='cancel';DoCheck
    Assert ($script:Address.Items.Count -eq 0 -and !$script:Address.Text -and $script:TvChoiceOutcome -eq 'stopped') 'cancel never restores results'
    $script:mode='change';DoCheck 2>$null
} catch {if($Baseline -or $_.Exception.Message -ne 'The network changed. Check TVs again.'){throw}}
if($Baseline){return}
Assert ($script:Address.Items.Count -eq 0 -and $script:TvChoiceOutcome -eq 'network changed') 'mid-check network switch discards response'
$script:mode='one';DoCheck;$script:mockNetwork='LAN C';Sync-TVEndpointChoices
Assert (!$script:Address.Text -and $script:Address.Items.Count -eq 0 -and $script:TvChoiceOutcome -eq 'network changed') 'different network clears selection on dropdown'
DoCheck;$script:TvChoiceTick=[Diagnostics.Stopwatch]::GetTimestamp()-61*[Diagnostics.Stopwatch]::Frequency;Sync-TVEndpointChoices
Assert (!$script:Address.Text -and $script:Address.Items.Count -eq 0) 'age limit clears old entries'
DoCheck;$script:Address.Text='192.168.40.69:5777';$script:TvChoiceTick=1;Sync-TVEndpointChoices
Assert ($script:Address.Text -ceq '192.168.40.69:5777' -and $script:Address.Items.Count -eq 0) 'explicit manual input remains editable without presenting as found'
$script:mode='two';DoCheck;$script:Address.Text=$live
$script:failedConnect=$true
function Show-DisconnectedView {$script:Scan=$null;$script:ScanNetworkKey='';$script:Target=$null}
function Connect-NetworkTV($requested) {if($script:failedConnect){throw 'not responding'};return $requested}
$script:testIdentity=[pscustomobject]@{Id='a';Fingerprint='b';SDK=28;Model='AFTM';Manufacturer='Amazon'}
function Get-DeviceIdentity {$script:testIdentity}
function Get-DeviceScan {return [pscustomobject]@{Identity=$script:testIdentity;Rows=@()}}
function Show-Scan($x) {$script:Scan=$x}
function Show-AutomaticSetupPreview($x) {}
$failed=$false;try{Connect-SelectedTV -PreviewSetup}catch{$failed=$true}
Assert ($failed -and $live -notin $script:Address.Items -and $live2 -in $script:Address.Items -and !$script:Address.Text) 'failed connect removes just that candidate'
$script:mode='two';DoCheck
$script:Address.Text=$live2;$script:failedConnect=$false;$previousTick=$script:TvChoiceTick;Connect-SelectedTV -PreviewSetup
Assert ($live -in $script:Address.Items -and $script:TvChoiceTick -eq $previousTick) 'other fresh respondents retained without extending old lease'
Assert ($live2 -in $script:Address.Items -and $old -notin $script:Address.Items -and $down -notin $script:Address.Items -and $script:Address.Text -ceq $live2) 'successful scan does not re-add saved history'
$script:testIdentity.Manufacturer='other';$failed=$false;try{Connect-SelectedTV -PreviewSetup}catch{$failed=$true}
Assert ($failed -and $live2 -notin $script:Address.Items -and !$script:Address.Text) 'wrong device identity rejects responder'
$txt=Get-ShareableTidyDiagnostics
Assert ($txt -match 'TV address check: scan failed \| listed=1' -and $txt -notmatch '192\.168|LAN C|network-address\.txt|AFTM') 'private data absent from clipboard diagnostics'
$saved=Read-SavedTVEndpoints $script:DataRoot;Assert ($old -in $saved.Endpoints -and $live2 -in $saved.Endpoints) 'old data kept but never listed as evidence'
$script:Address.Text='';Initialize-SavedTVSelection;Assert ($script:Address.Items.Count -eq 0 -and !$script:Address.Text) 'fresh start after verified save remains empty'
# Static and event wiring checks exercise production script and verify reachable path.
$src=$ast.Extent.Text
Assert ($src -cmatch '\$findTVs\.Add_Click\(\{Run-Task \{Start-TVDiscovery\}') 'Start button calls tested handler'
Assert ($src -cmatch '\$script:Address\.Add_DropDown\(\{Sync-TVEndpointChoices\}') 'dropdown calls tested expiry handler'
Assert ($src -notmatch 'Read-SavedTVEndpoints|\$savedTVs\s*=') 'no pre-show history injection'
Assert ($src -match 'Remove-TVEndpointChoice \$lost;Show-DisconnectedView') 'runtime lost connection invalidates address'
Write-Output "Passed $script:TestCount TV-picker checks."
