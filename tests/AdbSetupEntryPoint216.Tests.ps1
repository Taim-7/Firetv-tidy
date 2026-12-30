# Exercise actual manager functions with control/device stubs and genuine local
# Google archive bytes; never execute ADB, start a TV connection or download.
param([string]$OfficialFixtureRoot='')
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
. (Join-Path $root 'App/Engine.ps1')
$tree=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'App/FireTV-Tidy.ps1'),[ref]$null,[ref]$null)
$names=@('Get-AdbPathIssue','Update-AdbSetupLabel','Find-Adb','Use-AdbPath','Test-AdbReadyForScan','Set-AdbUnavailable','ConvertFrom-TVChoiceLabel','Get-TVConnectionInput','Get-AdbSetupSelection','Restore-AdbSetupSelection','Invoke-AdbSetupForScan','Connect-SelectedTV','Set-TVEndpointChoices','Reset-TVEndpointChoices','Remove-TVEndpointChoice','Start-NetworkScan','Run-Task')
foreach($name in $names){$fn=$tree.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq $name},$true);. ([scriptblock]::Create($fn.Extent.Text))}
Add-Type 'using System.Collections;public class AdbSetupCombo{public ArrayList Items=new ArrayList();public int SelectedIndex=-1;public string Text="";public object SelectedItem {get{return null;}}}'
$script:Address=[AdbSetupCombo]::new();$script:DeviceInfo=[pscustomobject]@{Text=''};$script:AdbLabel=[pscustomobject]@{Text=''}
$script:FindingEndpoints=$false;$script:AdbSetupReason='Get ADB to scan your TV.';$script:AdbPath=$null;$script:Busy=$false;$script:CancelRequested=$false;$script:Scan=$null;$script:Target=$null;$script:ScanNetworkKey='';$script:ResolveProfileAdbPath=$null
$script:AutomaticActive=$false;$script:AutomaticWatchIdentity=$null;$script:TaskOutcome='';$script:StatusMessage='';$script:UIHadProblem=$false;$script:TaskTitle='';$script:network='LAN A';$script:trace=@();$script:checks=0
$script:fixtureRoot=Join-Path ([IO.Path]::GetTempPath()) ('dwell-setup216-'+[guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($script:fixtureRoot)
$script:DataRoot=Join-Path $script:fixtureRoot 'profile';[void][IO.Directory]::CreateDirectory($script:DataRoot)
$envs=@{};foreach($n in 'USERPROFILE','LOCALAPPDATA','ANDROID_HOME','ANDROID_SDK_ROOT'){ $envs[$n]=[Environment]::GetEnvironmentVariable($n);[Environment]::SetEnvironmentVariable($n,$null)}
$env:USERPROFILE=Join-Path $script:fixtureRoot 'user';[void][IO.Directory]::CreateDirectory($env:USERPROFILE)
function Check([bool]$OK,[string]$Name){if(-not $OK){throw ('FAIL '+$Name)};$script:checks++}
function Get-TVChoiceNetworkKey([switch]$AllowNoDiscoveryScope){return $script:network}
function Show-DisconnectedView{$script:Scan=$null;$script:Target=$null;$script:trace+=@('disarm')}
function Set-TidyProgress($stage,$app){}
function Write-TidyLog($message){if($message -like '*Error location:*' -or $message -like '*Call path:*'){throw 'Expected ADB setup error should not emit stack trace'}}
function Update-StartWorkspace{}
function Update-AddressScope{}
function Update-TaskIndicator{}
function Set-Busy([bool]$Value){$script:Busy=$Value}
function Reload-Records{}
function Show-Problem($Message){throw ('Unexpected error dialog: '+$Message)}
function Sync-TVEndpointChoices{}
function Connect-NetworkTV($address){$script:trace+=@('connect '+$address);throw (New-AdbPrerequisiteException 'reviewed ADB unavailable')}
function Download-Adb{$script:trace+=@('terms');if($script:setupAction -ceq 'accept') {Use-AdbPath $script:setupPath}elseif($script:setupAction -ceq 'network change'){$script:network='LAN B'}}
function Reset-Choice($age=0){$script:network='LAN A';$script:FoundTVEndpoints=@($endpoint);$script:PendingApprovalEndpoints=@($endpoint);$script:TvChoiceKey='LAN A';$script:TvChoiceTick=[Diagnostics.Stopwatch]::GetTimestamp()-[long]($age*[Diagnostics.Stopwatch]::Frequency);$script:TvChoiceOutcome='awaiting approval';Set-TVEndpointChoices $script:FoundTVEndpoints $endpoint}
$endpoint='192.0.2.128:5555'
$script:setupAction='cancel';$script:setupPath=''
try{
    # Actual central dependency error is classified before ANY process start.
    $thrown=$false
    try{Invoke-Adb -AdbArguments @('version') | Out-Null}catch{$thrown=$true;Check ([bool]$_.Exception.Data['AdbPrerequisite']) 'missing ADB is an expected prerequisite error'}
    Check $thrown 'missing ADB never starts a process'
    # Preserve real local trust verification, stub execution only during later
    # UI simulation. This asserts explicit version is the sole mock command.
    function Invoke-Adb([string[]]$AdbArguments,[int]$TimeoutSeconds=35,[switch]$AllowFailure){Check (($AdbArguments -join ' ') -ceq 'version') 'only explicitly selected verified version check mocked';Assert-ReviewedAdbPath $script:AdbPath;$script:trace+=@('version');return [pscustomobject]@{Code=0;Out='fixture version';Error=''}}
    Find-Adb
    Check (-not $script:AdbPath -and $script:AdbLabel.Text -match 'Get ADB') 'empty setup gives actionable guidance, not blank path'
    Reset-Choice;Connect-SelectedTV -PreviewSetup
    Check (($script:trace -join ',') -ceq 'terms' -and (Get-TVConnectionInput) -ceq $endpoint -and $script:FoundTVEndpoints.Count -eq 1) 'missing ADB opens terms only on click; cancel retains selected endpoint'
    Check (-not $script:Target -and $null -eq $script:Scan -and -not $script:UIHadProblem) 'no TV connection or error dialog on setup cancellation'
    $script:trace=@();Reset-Choice 75;Connect-SelectedTV -PreviewSetup
    Check (($script:trace -join ',') -ceq 'terms' -and (Get-TVConnectionInput) -ceq $endpoint -and $script:FoundTVEndpoints.Count -eq 0 -and $script:Address.Items.Count -eq 0) 'expired responder removed from list but selected IP stays editable'
    $script:trace=@();Reset-Choice;$script:setupAction='network change';Connect-SelectedTV -PreviewSetup
    Check ((Get-TVConnectionInput) -eq '' -and $script:FoundTVEndpoints.Count -eq 0 -and -not $script:Target) 'network change during setup clears stale response and retry address'
    $script:setupAction='cancel';$script:trace=@();Reset-Choice
    # Real UI failed manual chooser case, using a plainly unreviewed local file.
    $bad=Join-Path $script:fixtureRoot 'untrusted';[void][IO.Directory]::CreateDirectory($bad);$badExe=Join-Path $bad 'adb.exe';[IO.File]::WriteAllText($badExe,'bad fixture')
    $selected=Get-AdbSetupSelection;Run-Task {Invoke-AdbSetupForScan $selected -Choose -ChosenPath $badExe} 'Check selected ADB'
    Check (-not $script:AdbPath -and (Get-TVConnectionInput) -ceq $endpoint -and $script:FoundTVEndpoints.Count -eq 1 -and $script:trace.Count -eq 0) 'rejected manual ADB preserves selected TV, no executable or glassy error'
    Check (-not $script:UIHadProblem -and $script:StatusMessage -match 'could not be verified') 'rejected chooser uses actionable inline status, not stack'
    Reset-Choice 75; $selected=Get-AdbSetupSelection;Run-Task {Invoke-AdbSetupForScan $selected -Choose -ChosenPath $badExe} 'Check selected ADB'
    Check ((Get-TVConnectionInput) -ceq $endpoint -and $script:FoundTVEndpoints.Count -eq 0) 'rejected manual chooser preserves input after discovery expiration'
    $script:trace=@();Reset-Choice;Start-NetworkScan -Endpoint $endpoint -DiscoveredTarget -PreviewSetup
    Check (($script:trace -join ',') -ceq ('disarm,connect '+$endpoint) -and (Get-TVConnectionInput) -ceq $endpoint -and $script:FoundTVEndpoints.Count -eq 1) 'prerequisite failure at internal connection retains endpoint, disarms old preview'
    Check ($script:TaskOutcome -match 'ADB is not ready' -and -not $script:Target) 'mid-scan trust failure gives inline remedy rather than stack'
    $script:trace=@();Start-NetworkScan -Endpoint '' -PreviewSetup
    Check ($script:trace.Count -eq 0 -and $script:TaskOutcome -match 'Choose a TV') 'missing address stops cleanly'
    Start-NetworkScan -Endpoint 'bad ip' -PreviewSetup;Check ($script:trace.Count -eq 0 -and $script:TaskOutcome -match 'valid local TV IP') 'invalid address stops cleanly'
    if($OfficialFixtureRoot){
        $historical=Join-Path $OfficialFixtureRoot 'platform-tools_r36.0.0-win.zip'
        $doc=Join-Path $env:USERPROFILE 'Documents';[void][IO.Directory]::CreateDirectory($doc)
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::ExtractToDirectory($historical,$doc)
        $folder=Join-Path $doc 'plat-tools';[IO.Directory]::Move((Join-Path $doc 'platform-tools'),$folder)
        $good=Join-Path $folder 'adb.exe';Assert-ReviewedAdbPath $good -Complete
        $script:setupPath=$good
        Find-Adb;Check ($script:AdbPath -ceq $good) 'authentic old 36.0.0 auto-found under Documents/plat-tools without execution'
        [IO.File]::WriteAllText((Join-Path $script:DataRoot 'adb-path.txt'),$good);[IO.File]::WriteAllText((Join-Path $script:DataRoot 'adb-path-explicit.txt'),'Selected by user')
        $script:AdbPath=$null;Find-Adb;Check ($script:AdbPath -ceq $good) 'saved reviewed exact historical path restored'
        # Manual choose old known build, preserving selection and never auto-scan.
        Reset-Choice;$script:trace=@();$sel=Get-AdbSetupSelection;Run-Task {Invoke-AdbSetupForScan $sel -Choose -ChosenPath $good}
        Check (($script:trace -join ',') -ceq 'version' -and (Get-TVConnectionInput) -ceq $endpoint -and $script:AdbPath -ceq $good) 'exact historical manual choose accepted, no auto-connect, selection retained'
        $script:trace=@();$sel=Get-AdbSetupSelection;Run-Task {Invoke-AdbSetupForScan $sel -Choose -ChosenPath $badExe}
        Check ($script:AdbPath -ceq $good -and (Get-TVConnectionInput) -ceq $endpoint -and $script:trace.Count -eq 0) 'invalid replacement leaves existing verified ADB and TV intact'
        # Simulate corrupted saved/existing old path with no other available copy.
        $dll=Join-Path $folder 'AdbWinApi.dll';$original=[IO.File]::ReadAllBytes($dll);$damage=[byte[]]$original.Clone();$damage[0]=$damage[0] -bxor 1;[IO.File]::WriteAllBytes($dll,$damage)
        Find-Adb;Check (-not $script:AdbPath -and $script:AdbSetupReason -match 'files did not match') 'same-length tampered historical ADB refuses auto-selection'
        Reset-Choice;$script:trace=@();$script:Scan=[pscustomobject]@{Identity='old'};$script:Target=$endpoint;$script:setupAction='cancel';Connect-SelectedTV -PreviewSetup
        Check ($script:trace -contains 'disarm' -and $script:trace -contains 'terms' -and $null -eq $script:Scan -and -not $script:Target) 'stale preview disarmed when prerequisite fails, no silent retry'
        [IO.File]::WriteAllBytes($dll,$original)
        # The preflight finds an authentic copy after it was absent. It updates
        # Get ADB to Scan, and leaves connection until the next explicit click.
        $script:AdbPath=$null;$script:trace=@();Reset-Choice;Connect-SelectedTV -PreviewSetup
        Check ($script:AdbPath -ceq $good -and $script:trace.Count -eq 0 -and (Get-TVConnectionInput) -ceq $endpoint) 'rediscovered ADB after setup does not auto-connect'
        # Test actual successful terms flow through the stub only: remove known
        # folder from startup candidates and place it in a new local path.
        $manual=Join-Path $script:fixtureRoot 'manual-reviewed';[IO.Directory]::Move($folder,$manual);$script:setupPath=Join-Path $manual 'adb.exe';$script:AdbPath=$null;$script:trace=@();Reset-Choice
        $script:setupAction='accept';Connect-SelectedTV -PreviewSetup
        Check (($script:trace -join ',') -ceq 'terms,version' -and $script:AdbPath -ceq $script:setupPath -and (Get-TVConnectionInput) -ceq $endpoint -and -not $script:Target) 'terms accepted: verified tool selected and TV requires separate Scan click'
        # Valid ADB but nothing selected produces inline guidance, no task.
        $script:trace=@();Set-TVEndpointChoices @() '';Connect-SelectedTV -PreviewSetup
        Check ($script:trace.Count -eq 0 -and $script:StatusMessage -match 'Choose a TV') 'valid ADB and no address never throws or connects'
        # Simulate saved path relocation using the exact verified file tree.
        $moved=Join-Path $script:fixtureRoot 'migrated-reviewed';[IO.Directory]::Move($manual,$moved);$script:relocated=Join-Path $moved 'adb.exe';$script:AdbPath=$null
        $script:ResolveProfileAdbPath=[Func[string,string]]{param($previous) $script:relocated}
        Find-Adb;Check ($script:AdbPath -ceq $script:relocated -and (Get-Content -LiteralPath (Join-Path $script:DataRoot 'adb-path.txt') -Raw).Trim() -ceq $script:relocated) 'verified migrated saved ADB path restored, no execution'
        $tools=Join-Path $script:DataRoot 'Tools';[void][IO.Directory]::CreateDirectory($tools)
        $cached=Join-Path $tools ('platform-tools-36.0.0-'+[guid]::NewGuid().ToString('N'));[IO.Directory]::Move($moved,$cached)
        [IO.File]::Delete((Join-Path $script:DataRoot 'adb-path.txt'));$script:ResolveProfileAdbPath=$null;$script:AdbPath=$null
        Find-Adb;Check ($script:AdbPath -ceq (Join-Path $cached 'adb.exe')) 'verified recovery cache auto-found even when saved path is missing'

    }
    $ui=Get-Content (Join-Path $root 'App/InterfacePanel.ps1') -Raw
    $main=Get-Content (Join-Path $root 'App/FireTV-Tidy.ps1') -Raw
    $uitree=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'App/InterfacePanel.ps1'),[ref]$null,[ref]$null)
    $workspaceFn=$uitree.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq 'Get-DwellTaskWorkspaceState'},$true)
    . ([scriptblock]::Create($workspaceFn.Extent.Text))
    $missing=Get-DwellTaskWorkspaceState $null $null $false $endpoint 'awaiting approval' $false
    Check ($missing.ConnectLabel -ceq 'Set up ADB' -and $missing.Phase -ceq 'ADB required' -and -not $missing.CanReview -and $ui -match '\$network.Text=\$state.ConnectLabel') 'actual task primary action shows setup, not connection or review, when ADB is missing'
    Check ($main -match '(?s)function Download-Adb.*?licence.ShowDialog.*?DownloadFileTaskAsync\(\[Uri\]\$release.Url.*?Expand-ReviewedAdbArchive') 'download remains behind explicit Google terms and pinned extraction'
    Check ($main -match 'Invoke-AdbSetupForScan \$choice -Choose -ChosenPath \$chosen' -and $main -match 'Restore-AdbSetupSelection \$choice') 'manual chooser uses actual selection preservation route'
    Check ($main -match 'TV responded. Get ADB first' -and $main -match 'TV selected. Get ADB before scanning') 'missing ADB discovery and chosen-address guidance matches primary action'
    "ADB setup entrypoint: $script:checks checks passed; no real device or executable started."
}finally{
    foreach($n in $envs.Keys){[Environment]::SetEnvironmentVariable($n,$envs[$n])}
    if(Test-Path -LiteralPath $script:fixtureRoot){Remove-Item -LiteralPath $script:fixtureRoot -Recurse -Force}
}
