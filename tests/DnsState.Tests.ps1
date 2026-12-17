#requires -Version 5.1
# Device-free DNS mode, hostname and interrupted Undo regressions.
param([string]$Root=(Split-Path -Parent $PSScriptRoot),[switch]$ObserveBaseline)
$ErrorActionPreference='Stop'
$root=(Resolve-Path -LiteralPath $Root).Path
foreach($file in 'Engine','AdBlocking','Provisioning'){. (Join-Path $root ('App/'+$file+'.ps1'))}
function Invoke-Adb {throw 'No ADB process is allowed in these fixtures.'}
function Assert-DeviceReady {}
function Get-DeviceIdentity {return $script:tv}
$script:tv=[pscustomobject]@{Id=('c'*64);Fingerprint='fixture';Manufacturer='Amazon';Model='AFT-FIXTURE-1';Device='fixture';SDK=30;Build='fixture'}
$scan=[pscustomobject]@{Identity=$script:tv;Rows=@()}
$script:network='Active default network: 71'+[char]10+'NetworkAgentInfo{ network{71} state: CONNECTED/CONNECTED, UsePrivateDns: true PrivateDnsServerName: dns.adguard-dns.com nc{[Transports: WIFI Capabilities: INTERNET&VALIDATED]}}'
$script:settings=@{}
$script:timerReads=0
$script:written=[Collections.Generic.List[string]]::new()
$script:modeOnHostRead=''
$script:stopAfterHost=$false
$old='custom.example';$adguard='dns.adguard-dns.com';$mullvad='BASE.DNS.MULLVAD.NET.'
$script:outcomes=[ordered]@{}
$temp=Join-Path ([IO.Path]::GetTempPath()) ('firetv-followup-'+[guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($temp)
function Reset-TV([string]$Mode,[string]$HostName) {
    $script:CancelRequested=$false;$script:AutomaticSetup=$true;$script:AutomaticDnsId=''
    $script:AutomaticPreferencesPath=''
    $script:modeOnHostRead='';$script:stopAfterHost=$false;$script:timerReads=0
    $script:settings=@{}
    if($Mode -cne '[absent]'){$script:settings.private_dns_mode=$Mode}
    if($HostName -cne '[absent]'){$script:settings.private_dns_specifier=$HostName}
    $script:written.Clear();$script:AutomaticActive=$false
}
function Invoke-TV([string]$Command,[switch]$AllowFailure,[int]$TimeoutSeconds=35) {
    if ($Command -cmatch '^settings get global (private_dns_mode|private_dns_specifier)$') {
        $key=$Matches[1]
        if($key -ceq 'private_dns_specifier' -and $script:modeOnHostRead){$script:settings.private_dns_mode=$script:modeOnHostRead;$script:modeOnHostRead=''}
        if ($key -ceq 'private_dns_mode'){$script:timerReads++}
        $out=if($script:settings.ContainsKey($key)){$script:settings[$key]}else{'null'}
    } elseif ($Command -cmatch '^content query .*(private_dns_mode|private_dns_specifier)') {
        $key=$Matches[1];$out=if($script:settings.ContainsKey($key)){"Row: 0 name=$key, value=$($script:settings[$key])"}else{'No result found.'}
    } elseif ($Command -cmatch "^settings put global (private_dns_mode|private_dns_specifier) '([A-Za-z0-9.-]*)'$") {
        $key=$Matches[1];$script:settings[$key]=$Matches[2];$script:written.Add($Command);$out=''
        if($key -ceq 'private_dns_specifier' -and $script:stopAfterHost){$script:CancelRequested=$true}
    } elseif ($Command -cmatch '^settings delete global (private_dns_mode|private_dns_specifier)$') {
        $script:settings.Remove($Matches[1]);$script:written.Add($Command);$out=''
    } elseif ($Command -ceq 'dumpsys connectivity') {$out=$script:network}
    elseif ($Command -ceq 'pm list packages --user 0') {$out='package:android'}
    else {throw "Unexpected simulated request: $Command"}
    return [pscustomobject]@{Out=[string]$out;Code=0;Error=''}
}
function Outcome([string]$Name,[scriptblock]$Action,[string]$ErrorContains,[int]$ExpectedWrites) {
    $problem=''
    try {$null=& $Action} catch {$problem=$_.Exception.Message}
    $count=$script:written.Count
    $script:outcomes[$Name]=[pscustomobject]@{Writes=$count;Problem=$problem;Mode=$script:settings['private_dns_mode'];DnsHost=$script:settings['private_dns_specifier']}
    if((-not $ObserveBaseline) -and ($count -ne $ExpectedWrites -or ($ErrorContains -and $problem -notlike "*$ErrorContains*") -or (-not $ErrorContains -and $problem))){throw ("Fixture failed: $Name; "+($script:outcomes[$Name]|ConvertTo-Json -Compress))}
}
try {
    Reset-TV 'hostname' $old
    $ops=New-ChangePlan $scan @() -DnsProviderId adguard
    if($ops.Count -ne 1){throw 'host-only fixture was not constructed'}
    $script:settings.private_dns_mode='off'
    Outcome 'Host-only apply: mode changed before preflight' {Invoke-ChangePlan $scan $ops $temp} 'DNS mode changed' 0

    Reset-TV 'off' $old
    $ops=New-ChangePlan $scan @() -DnsProviderId adguard
    if($ops.Count -ne 2){throw 'paired fixture was not constructed'}
    $script:settings.private_dns_mode='hostname'
    Outcome 'Paired apply: outside strict mode before preflight' {Invoke-ChangePlan $scan $ops $temp} 'DNS mode changed' 0

    Reset-TV 'off' $old
    $ops=New-ChangePlan $scan @() -DnsProviderId adguard
    $script:modeOnHostRead='hostname'
    Outcome 'Paired apply: outside strict mode after preflight' {Invoke-ChangePlan $scan $ops $temp} 'DNS mode changed' 0

    foreach($historic in $false,$true){
        Reset-TV 'hostname' $old
        $ops=New-ChangePlan $scan @() -DnsProviderId adguard
        $saved=Invoke-ChangePlan $scan $ops $temp
        if($historic){
            $record=Read-UndoJournal $saved
            $record.Operations[0].After.PSObject.Properties.Remove('ExpectedDnsMode')
            Write-AtomicJson $saved $record
        }
        $script:written.Clear()
        $script:settings.private_dns_mode='off'
        Outcome "Host-only Undo: outside mode, historic=$historic" {Invoke-UndoJournal $saved} 'DNS mode changed' 0
        $script:settings.private_dns_mode='hostname'
        $script:written.Clear()
        Outcome "Host-only Undo: retry with reviewed mode, historic=$historic" {Invoke-UndoJournal $saved} '' 1
    }

    Reset-TV 'off' $old
    $ops=New-ChangePlan $scan @() -DnsProviderId adguard
    $script:stopAfterHost=$true
    $saved=Invoke-ChangePlan $scan $ops $temp
    $record=Read-UndoJournal $saved
    if($record.Operations[0].Status -cne 'Done' -or $record.Operations[1].Status -cne 'Pending'){throw 'partial fixture was not constructed'}
    $script:CancelRequested=$false;$script:stopAfterHost=$false;$script:written.Clear()
    $script:settings.private_dns_mode='hostname'
    Outcome 'Interrupted apply Undo: outside strict mode' {Invoke-UndoJournal $saved} 'DNS mode changed' 0
    $script:written.Clear();$script:settings.private_dns_mode='off'
    Outcome 'Interrupted apply Undo: retry with reviewed mode' {Invoke-UndoJournal $saved} '' 1

    foreach($mode in 'off','opportunistic','[absent]'){
        Reset-TV $mode '[absent]'
        $ops=New-ChangePlan $scan @() -DnsProviderId adguard
        $saved=Invoke-ChangePlan $scan $ops $temp
        $current=Read-UndoJournal $saved
        if(-not $current.Finished -or $script:written.Count -ne 2){throw "clean apply failed for $mode"}
        $script:written.Clear()
        Outcome "Clean paired Undo restores original mode/absence: $mode" {Invoke-UndoJournal $saved} '' 2
        if($script:settings.ContainsKey('private_dns_specifier') -or ($mode -eq '[absent]' -and $script:settings.ContainsKey('private_dns_mode')) -or ($mode -ne '[absent]' -and $script:settings.private_dns_mode -cne $mode)){throw "wrong original setting for $mode"}
    }

    Reset-TV 'hostname' $mullvad
    Outcome 'Retired Base: stored hostname upper-case with final dot' {Invoke-AutomaticDns $scan $temp} 'ended on 2 November' 1
    if((-not $ObserveBaseline) -and ($script:settings.private_dns_mode -cne 'off' -or $script:settings.private_dns_specifier -cne $mullvad -or $script:AutomaticSetup)){throw 'Retired recovery should change only mode and pause automation.'}
    Reset-TV 'off' '[absent]'
    $modeRecord=[pscustomobject]@{Name='private_dns_mode';Exists=$true;Value='hostname'}
    Outcome 'Refuse strict mode when its hostname is absent' {Set-SettingRecord $modeRecord} 'no DNS hostname' 0

    if ($ObserveBaseline) {$script:outcomes|ConvertTo-Json -Depth 5}
    else {Write-Output ("Passed "+$script:outcomes.Count+" DNS regression cases using local fixtures only.")}
} finally {
    [IO.Directory]::Delete($temp,$true)
}

