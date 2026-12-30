# Bounded discovery of the default ADB TCP port on directly attached private LANs.
Set-StrictMode -Version 2.0
$script:LastDiscovery=$null
function ConvertTo-IPv4Number([string]$Address) {
    if ($Address -cnotmatch '^\d{1,3}(?:\.\d{1,3}){3}$') {throw 'Expected a numeric IPv4 address.'}
    $value=[uint64]0
    foreach ($part in $Address.Split('.')) {if ([int]$part -gt 255) {throw 'Invalid IPv4 octet.'};$value=($value -shl 8) -bor [uint64][int]$part}
    return $value
}
function ConvertFrom-IPv4Number([uint64]$Number) {
    if ($Number -gt 4294967295) {throw 'Invalid IPv4 number.'}
    return ((@(24,16,8,0) | ForEach-Object {[string](($Number -shr $_) -band 255)}) -join '.')
}
function Test-PrivateIPv4([string]$Address) {
    try {$n=ConvertTo-IPv4Number $Address} catch {return $false}
    return (($n -ge 167772160 -and $n -le 184549375) -or ($n -ge 2886729728 -and $n -le 2887778303) -or ($n -ge 3232235520 -and $n -le 3232301055))
}
function New-DiscoveryScope([string]$Address,[int]$Prefix) {
    $n=ConvertTo-IPv4Number $Address
    if (-not (Test-PrivateIPv4 $Address) -or $Prefix -lt 23 -or $Prefix -gt 30) {throw 'Discovery accepts only a private local /23 to /30 network.'}
    $size=[uint64][Math]::Pow(2,32-$Prefix);$first=[uint64]([Math]::Floor($n/$size)*$size)
    return [pscustomobject]@{Address=(ConvertFrom-IPv4Number $n);Prefix=$Prefix;Cidr=((ConvertFrom-IPv4Number $first)+'/'+$Prefix);First=($first+1);Last=($first+$size-2)}
}
function Assert-DiscoveryScopes($Scopes) {
    if (@($Scopes).Count -lt 1 -or @($Scopes).Count -gt 4) {throw 'Discovery needs one to four attached private LANs.'}
    foreach ($scope in $Scopes) {
        $check=New-DiscoveryScope $scope.Address $scope.Prefix
        if ($check.Cidr -cne $scope.Cidr -or $check.First -ne $scope.First -or $check.Last -ne $scope.Last) {throw 'Invalid discovery subnet.'}
    }
}
function Get-LocalDiscoveryScopes {
    $scopes=New-Object 'System.Collections.Generic.List[object]'
    foreach ($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ($nic.OperationalStatus -ne [Net.NetworkInformation.OperationalStatus]::Up -or [int]$nic.NetworkInterfaceType -notin @(6,71,117)) {continue}
        if (($nic.Name+' '+$nic.Description) -match '(?i)(VPN|WireGuard|Tailscale|ZeroTier|OpenVPN|TAP-|Tunnel|VirtualBox|Hyper-V|VMware|vEthernet|Docker|Loopback)') {continue}
        $props=$nic.GetIPProperties()
        foreach ($u in $props.UnicastAddresses) {
            if ($u.Address.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork -or -not (Test-PrivateIPv4 $u.Address.ToString()) -or $null -eq $u.IPv4Mask) {continue}
            $bits=(@($u.IPv4Mask.GetAddressBytes() | ForEach-Object {[Convert]::ToString($_,2).PadLeft(8,'0')}) -join '')
            if ($bits -cnotmatch '^1{1,30}0{2,31}$') {continue}
            $prefix=$bits.IndexOf('0');$raw=ConvertTo-IPv4Number $u.Address.ToString();$mask=ConvertTo-IPv4Number $u.IPv4Mask.ToString()
            $gateways=@($props.GatewayAddresses | Where-Object {$_.Address.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork -and (Test-PrivateIPv4 $_.Address.ToString()) -and ((ConvertTo-IPv4Number $_.Address.ToString()) -band $mask) -eq ($raw -band $mask)})
            if (-not $gateways.Count) {continue}
            # A large LAN is capped to the 512-address block containing this PC.
            $scope=New-DiscoveryScope $u.Address.ToString() ([Math]::Max(23,$prefix))
            if (@($scopes | Where-Object Address -CEQ $scope.Address).Count) {continue}
            $scopes.Add($scope)
            if ($scopes.Count -ge 4) {break}
        }
        if ($scopes.Count -ge 4) {break}
    }
    if (-not $scopes.Count) {throw 'No directly attached private Wi-Fi/Ethernet LAN was found. Type the TV IP manually. Discovery skips VPN/tunnel routes and public networks.'}
    return @($scopes.ToArray())
}
function Test-InDiscoveryScope([string]$Address,$Scopes) {
    if (-not (Test-PrivateIPv4 $Address)) {return $false};$n=ConvertTo-IPv4Number $Address
    if (@($Scopes | Where-Object { $_.Address -ceq (ConvertFrom-IPv4Number $n) }).Count) {return $false}
    return (@($Scopes | Where-Object {$n -ge $_.First -and $n -le $_.Last}).Count -gt 0)
}
function Get-DiscoveryTargets($Scopes) {
    Assert-DiscoveryScopes $Scopes;$seen=@{};$self=@{}
    foreach($scope in $Scopes){$self[(ConvertTo-IPv4Number $scope.Address)]=$true}
    foreach ($s in $Scopes) {for ($i=[uint64]$s.First;$i -le $s.Last;$i++) {if(-not $self.ContainsKey($i)){$seen[$i]=$true}}}
    return @(foreach($n in ($seen.Keys | Sort-Object)){ConvertFrom-IPv4Number $n})
}
function New-DiscoveryTcpClient([string]$LocalAddress='') {
    if ($LocalAddress) {return [Net.Sockets.TcpClient]::new([Net.IPEndPoint]::new([Net.IPAddress]::Parse($LocalAddress),0))}
    return New-Object Net.Sockets.TcpClient
}
function Test-NetworkEndpoint([string]$Target,[int]$TimeoutMilliseconds=800) {
    if ($script:CancelRequested) {throw 'Connection probe stopped before contacting the endpoint.'}
    $endpoint=ConvertTo-NetworkTarget $Target -RequirePort;$ip,$port=$endpoint -split ':'
    $client=New-DiscoveryTcpClient;$watch=[Diagnostics.Stopwatch]::StartNew()
    try {
        $pending=$client.BeginConnect($ip,[int]$port,$null,$null)
        while (-not $pending.IsCompleted) {
            Update-TidyUI
            if ($script:CancelRequested) {throw 'Connection probe stopped.'}
            if ($watch.ElapsedMilliseconds -ge $TimeoutMilliseconds) {return $false}
            [Threading.Thread]::Sleep(25)
        }
        try {$client.EndConnect($pending);return [bool]$client.Connected} catch {return $false}
    } finally {$client.Close()}
}
# This is the same bounded list produced by discovery, not another LAN scan.
function Assert-TVDiscoveryContext([string]$ExpectedKey) {
    if ($ExpectedKey -and (Get-TVChoiceNetworkKey) -cne $ExpectedKey) {
        $problem=New-Object InvalidOperationException('The network changed. Check TVs again.')
        $problem.Data['TVNetworkChanged']=$true
        throw $problem
    }
}
# A single legacy ADB CNXN request, without an ADB key, pairing, shell, or service request.
# https://android.googlesource.com/platform/packages/modules/adb/+/refs/heads/android14-release/protocol.txt
function Assert-TVDiscoveryEpoch([string]$ExpectedKey) {
    if(-not $ExpectedKey){return}
    if(('TidyPickerEpoch' -as [type]) -and $ExpectedKey -match '^(\d+):'){
        if([TidyPickerEpoch]::Current -ne [int]$Matches[1]){
            $e=New-Object InvalidOperationException('The network changed. Check TVs again.');$e.Data['TVNetworkChanged']=$true;throw $e
        }
    }else{Assert-TVDiscoveryContext $ExpectedKey}
}
function New-DiscoveryAdbHello {
    $payload=[Text.Encoding]::ASCII.GetBytes("host::`0")
    $bytes=New-Object byte[] (24+$payload.Length)
    $command=[uint32]0x4e584e43
    $sum=[uint32]0;foreach($byte in $payload){$sum+=$byte}
    $fields=@($command,[uint32]0x01000000,[uint32]4096,[uint32]$payload.Length,$sum,($command -bxor [uint32]::MaxValue))
    for($i=0;$i -lt 6;$i++){[BitConverter]::GetBytes([uint32]$fields[$i]).CopyTo($bytes,4*$i)}
    $payload.CopyTo($bytes,24)
    return ,$bytes
}
function Read-DiscoveryAdbHeader([byte[]]$Header) {
    if ($Header.Length -ne 24) {return $null}
    $cmd=[BitConverter]::ToUInt32($Header,0);$arg0=[BitConverter]::ToUInt32($Header,4);$arg1=[BitConverter]::ToUInt32($Header,8)
    $length=[BitConverter]::ToUInt32($Header,12);$check=[BitConverter]::ToUInt32($Header,16);$magic=[BitConverter]::ToUInt32($Header,20)
    if (($cmd -bxor [uint32]::MaxValue) -ne $magic -or $length -lt 1 -or $length -gt 4096) {return $null}
    if ($cmd -eq [uint32]0x48545541) {
        if ($arg0 -ne 1 -or $arg1 -ne 0 -or $length -ne 20) {return $null}
        $kind='AUTH'
    } elseif($cmd -eq [uint32]0x4e584e43) {
        if ($arg0 -notin @([uint32]0x01000000,[uint32]0x01000001) -or $arg1 -lt 4096 -or $arg1 -gt 1048576) {return $null}
        $kind='CNXN'
    } else {return $null}
    return [pscustomobject]@{Kind=$kind;Length=[int]$length;Checksum=$check;Version=$arg0}
}
function Read-DiscoveryAdbReply($Header,[byte[]]$Payload) {
    if ($null -eq $Header -or $Payload.Length -ne $Header.Length) {return 'Invalid'}
    $sum=[uint32]0;foreach($byte in $Payload){$sum+=$byte}
    if ($sum -ne $Header.Checksum -and -not ($Header.Kind -ceq 'CNXN' -and $Header.Version -eq [uint32]0x01000001 -and $Header.Checksum -eq 0)) {return 'Invalid'}
    if ($Header.Kind -ceq 'AUTH') {return 'Approval required'}
    $length=$Payload.Length;if ($Payload[-1] -eq 0) {$length--}
    if ($length -lt 8) {return 'Invalid'}
    for($i=0;$i -lt $length;$i++){if ($Payload[$i] -lt 32 -or $Payload[$i] -gt 126) {return 'Invalid'}}
    $text=[Text.Encoding]::ASCII.GetString($Payload,0,$length)
    if ($text -cnotmatch '^device::[ -~]+$') {return 'Other ADB'}
    $props=@{}
    foreach($part in ($text.Substring(8) -split ';')){
        if ($part -cmatch '^([A-Za-z0-9_.-]+)=(.*)$') {
            if ($props.ContainsKey($Matches[1])) {return 'Invalid'}
            $props[$Matches[1]]=$Matches[2]
        }
    }
    if ([string]$props['ro.product.model'] -cmatch '^AFT[A-Za-z0-9_.-]+$' -and (-not $props.ContainsKey('ro.product.manufacturer') -or [string]$props['ro.product.manufacturer'] -ieq 'Amazon')) {return 'Fire TV reported'}
    return 'Other ADB'
}
function Confirm-NetworkTVEndpoints([string[]]$Candidates,[string]$ExpectedKey='', [int]$TimeoutMilliseconds=1200, [int]$BudgetMilliseconds=12000,[switch]$ScanAll,[int]$ConnectTimeoutMilliseconds=800) {
    $unique=New-Object 'System.Collections.Generic.List[string]'
    foreach ($item in @($Candidates)) {
        try {$address=ConvertTo-NetworkTarget $item -RequirePort;if (-not $unique.Contains($address)) {$unique.Add($address)}} catch { }
    }
    if(-not $ScanAll -and $null -ne $script:LastDiscovery -and $script:LastDiscovery.PSObject.Properties['ProbeComplete'] -and $script:LastDiscovery.ProbeComplete){
        Assert-TVDiscoveryContext $ExpectedKey; if($script:CancelRequested){throw 'Discovery stopped.'}
        return @($unique | Where-Object {$_ -cin $script:LastDiscovery.ProtocolConfirmed -or $_ -cin $script:LastDiscovery.VerifiedAdb})
    }
    $active=New-Object 'System.Collections.Generic.List[object]'
    $confirmed=@{};$approval=@{};$index=0;$watch=[Diagnostics.Stopwatch]::StartNew();$nextContext=0;$nextLog=3000
    $hello=New-DiscoveryAdbHello
    $already=@();$sourceAddress='';$selectedScope=$null
    $discovery=Get-Variable LastDiscovery -Scope Script -ErrorAction SilentlyContinue
    if ($null -ne $discovery -and $null -ne $discovery.Value -and $discovery.Value.PSObject.Properties['VerifiedAdb']) {$already=@($discovery.Value.VerifiedAdb);if ($discovery.Value.PSObject.Properties['SourceAddress']) {$sourceAddress=$discovery.Value.SourceAddress};if ($discovery.Value.PSObject.Properties['SelectedScope']) {$selectedScope=$discovery.Value.SelectedScope}}
    if ($null -ne $selectedScope) {for($i=$unique.Count-1;$i -ge 0;$i--){if (-not (Test-InDiscoveryScope ($unique[$i] -split ':')[0] @($selectedScope))) {$unique.RemoveAt($i)}}}
    try {
        while ($index -lt $unique.Count -or $active.Count) {
            Update-TidyUI
            if ($script:CancelRequested) {throw 'Address confirmation stopped before publishing results.'}
            if ($watch.ElapsedMilliseconds -ge $BudgetMilliseconds) {break}
            if ($watch.ElapsedMilliseconds -ge $nextContext) {Assert-TVDiscoveryEpoch $ExpectedKey;$nextContext=$watch.ElapsedMilliseconds+250}
            while ($index -lt $unique.Count -and $active.Count -lt 64 -and $watch.ElapsedMilliseconds -lt $BudgetMilliseconds) {
                $address=$unique[$index];$index++
                if ($address -cin $already) {$confirmed[$address]=$true;continue}
                $ip,$port=$address -split ':';$client=$null
                try {
                    $client=New-DiscoveryTcpClient $sourceAddress
                    $pending=$client.BeginConnect([Net.IPAddress]::Parse($ip),[int]$port,$null,$null)
                    $active.Add([pscustomobject]@{Client=$client;Pending=$pending;Address=$address;Started=$watch.ElapsedMilliseconds;Stage='Connect';Stream=$null;Buffer=$null;Offset=0;Header=$null})
                } catch {if ($null -ne $client) {$client.Close()}}
            }
            for ($i=$active.Count-1;$i -ge 0;$i--) {
                $job=$active[$i];$close=$false
                try {
                    if ($watch.ElapsedMilliseconds-$job.Started -ge $(if($job.Stage -ceq 'Connect'){$ConnectTimeoutMilliseconds}else{$TimeoutMilliseconds})) {$close=$true}
                    elseif ($job.Pending.IsCompleted) {
                        switch ($job.Stage) {
                            'Connect' {$job.Client.EndConnect($job.Pending);$job.Started=$watch.ElapsedMilliseconds;$job.Stream=$job.Client.GetStream();$job.Stage='Write';$job.Pending=$job.Stream.BeginWrite($hello,0,$hello.Length,$null,$null)}
                            'Write' {$job.Stream.EndWrite($job.Pending);$job.Stage='Header';$job.Buffer=New-Object byte[] 24;$job.Offset=0;$job.Pending=$job.Stream.BeginRead($job.Buffer,0,24,$null,$null)}
                            default {
                                $read=$job.Stream.EndRead($job.Pending)
                                if ($read -le 0) {$close=$true}
                                else {
                                    $job.Offset+=$read
                                    if ($job.Offset -lt $job.Buffer.Length) {$job.Pending=$job.Stream.BeginRead($job.Buffer,$job.Offset,$job.Buffer.Length-$job.Offset,$null,$null)}
                                    elseif ($job.Stage -ceq 'Header') {
                                        $job.Header=Read-DiscoveryAdbHeader $job.Buffer
                                        if ($null -eq $job.Header) {$close=$true}
                                        else {$job.Stage='Payload';$job.Buffer=New-Object byte[] $job.Header.Length;$job.Offset=0;$job.Pending=$job.Stream.BeginRead($job.Buffer,0,$job.Buffer.Length,$null,$null)}
                                    } else {
                                        $reply=Read-DiscoveryAdbReply $job.Header $job.Buffer
                                        if ($reply -ceq 'Fire TV reported') {$confirmed[$job.Address]=$true}
                                        elseif ($reply -ceq 'Approval required') {$approval[$job.Address]=$true}
                                        $close=$true
                                    }
                                }
                            }
                        }
                    }
                } catch {$close=$true}
                if ($close) {$job.Client.Close();$active.RemoveAt($i)}
            }
            if($ScanAll -and $watch.ElapsedMilliseconds -ge $nextLog){Write-TidyLog ('Discovery: '+($index-$active.Count)+'/'+$unique.Count+' addresses checked; '+($confirmed.Count+$approval.Count)+' ADB responses.');$nextLog=$watch.ElapsedMilliseconds+3000}
            if ($active.Count) {[Threading.Thread]::Sleep(15)}
        }
        if ($script:CancelRequested) {throw 'Address confirmation stopped before publishing results.'}
        Assert-TVDiscoveryContext $ExpectedKey
        if ($null -ne $script:LastDiscovery) {
            $script:LastDiscovery | Add-Member -NotePropertyName PendingApproval -NotePropertyValue @($unique | Where-Object {$approval.ContainsKey($_)}) -Force
            if($ScanAll){$script:LastDiscovery | Add-Member -NotePropertyName ProbeChecked -NotePropertyValue ($index-$active.Count) -Force;$script:LastDiscovery | Add-Member -NotePropertyName ProbeTotal -NotePropertyValue $unique.Count -Force}
        }
        return @($unique | Where-Object {$confirmed.ContainsKey($_)})
    } finally {foreach ($job in $active) {$job.Client.Close()}}
}
function Invoke-TcpDiscovery($Scopes,[int]$TimeoutMilliseconds=800,[string]$ExpectedKey='') {
    # One source-bound TCP/ADB pass. Keep the legacy function name for test harnesses.
    $sw=[Diagnostics.Stopwatch]::StartNew()
    $targets=@(Get-DiscoveryTargets $Scopes | ForEach-Object {$_+':5555'})
    $script:LastDiscovery=[pscustomobject]@{VerifiedAdb=@();SourceAddress=$Scopes[0].Address;SelectedScope=$Scopes[0];PendingApproval=@()}
    $confirmed=@(Confirm-NetworkTVEndpoints $targets -ExpectedKey $ExpectedKey -TimeoutMilliseconds 1200 -ConnectTimeoutMilliseconds $TimeoutMilliseconds -BudgetMilliseconds 22000 -ScanAll)
    $script:LastDiscovery | Add-Member -NotePropertyName ProtocolConfirmed -NotePropertyValue $confirmed -Force
    $script:LastDiscovery | Add-Member -NotePropertyName ProbeComplete -NotePropertyValue $true -Force
    Write-TidyLog ('Discovery protocol phase: '+$script:LastDiscovery.ProbeChecked+'/'+$script:LastDiscovery.ProbeTotal+' addresses checked, '+$confirmed.Count+' Fire TV reports, '+$script:LastDiscovery.PendingApproval.Count+' approval-needed, '+$sw.ElapsedMilliseconds+' ms.')
    if($script:LastDiscovery.ProbeChecked -lt $script:LastDiscovery.ProbeTotal){Write-TidyLog 'Discovery time limit reached; only completed responses are shown. Type the TV IP or check again if necessary.'}
    return @($confirmed+@($script:LastDiscovery.PendingApproval))
}
function ConvertFrom-NmapDiscovery([string]$Text,$Scopes) {
    Assert-DiscoveryScopes $Scopes
    if ($Text.Length -gt 4194304 -or $Text -match '(?is)<!ENTITY|<!DOCTYPE[^>]*\[') {throw 'Unexpected Nmap XML content.'}
    $settings=New-Object Xml.XmlReaderSettings;$settings.DtdProcessing=[Xml.DtdProcessing]::Ignore;$settings.XmlResolver=$null;$settings.MaxCharactersInDocument=4194304
    $reader=[Xml.XmlReader]::Create((New-Object IO.StringReader($Text)),$settings)
    try {$doc=New-Object Xml.XmlDocument;$doc.XmlResolver=$null;$doc.Load($reader)} finally {$reader.Dispose()}
    if ($null -eq $doc.SelectSingleNode('/nmaprun/runstats/finished[@exit="success"]')) {throw 'Nmap did not report a complete successful scan.'}
    $found=@{}
    foreach ($hostNode in $doc.SelectNodes('/nmaprun/host')) {
        if ($null -eq $hostNode.SelectSingleNode('status[@state="up"]') -or $null -eq $hostNode.SelectSingleNode('ports/port[@protocol="tcp" and @portid="5555"]/state[@state="open"]')) {continue}
        foreach ($address in $hostNode.SelectNodes('address[@addrtype="ipv4"]')) {$ip=$address.GetAttribute('addr');if (Test-InDiscoveryScope $ip $Scopes) {$found[(ConvertFrom-IPv4Number (ConvertTo-IPv4Number $ip))+':5555']=$true}}
    }
    return @($found.Keys | Sort-Object {ConvertTo-IPv4Number ($_ -split ':')[0]})
}
# State is local to this PC and is never included in clipboard diagnostics.
function Get-TVChoiceNetworkKey([switch]$AllowNoDiscoveryScope) {
    try {
        if (-not ('TidyPickerEpoch' -as [type])) {
            Add-Type -TypeDefinition @'
using System.Net.NetworkInformation;
using System.Threading;
public static class TidyPickerEpoch {
    static int sequence;
    static TidyPickerEpoch() {
        NetworkChange.NetworkAddressChanged += (s,e) => Interlocked.Increment(ref sequence);
        NetworkChange.NetworkAvailabilityChanged += (s,e) => Interlocked.Increment(ref sequence);
    }
    public static int Current { get { return Volatile.Read(ref sequence); } }
}
'@
        }
        $epoch=[TidyPickerEpoch]::Current
        try {$keys=@(Get-LocalDiscoveryScopes | ForEach-Object {$_.Cidr+'/'+$_.Address} | Sort-Object -Unique)}
        catch {$keys=@()}
        if (-not $keys.Count) {if ($AllowNoDiscoveryScope) {return ([string]$epoch+':manual')};return ''}
        return ([string]$epoch+':'+($keys -join ';'))
    } catch {return ''}
}
function Get-ReadyDiscoveryEndpoints([string]$Text,$Scopes) {
    $found=@{}
    foreach ($line in $Text -split "`r?`n") {
        if ($line -cmatch '^(\d{1,3}(?:\.\d{1,3}){3}:\d{1,5})[\t ]+device(?:[\t ]|$)') {
            try {$endpoint=ConvertTo-NetworkTarget $Matches[1] -RequirePort;$ip=($endpoint -split ':')[0];if (Test-InDiscoveryScope $ip $Scopes) {$found[$endpoint]=$true}} catch {}
        }
    };return @($found.Keys)
}
function Get-VerifiedFireTVAdbEndpoints([string]$Text,$Scopes,[string]$ExpectedKey) {
    $verified=@();$eligible=@{}
    foreach ($line in $Text -split "`r?`n") {
        if ($line -cmatch '^(\d{1,3}(?:\.\d{1,3}){3}:\d{1,5})[	 ]+device(?:[	 ]|$)' -and $line -cmatch '[	 ]model:AFT[A-Za-z0-9_.-]+(?:[	 ]|$)') {
            try {$ep=ConvertTo-NetworkTarget (($line -split '[	 ]+')[0]) -RequirePort;if (Test-InDiscoveryScope ($ep -split ':')[0] $Scopes) {$eligible[$ep]=$true}} catch {}
        }
    }
    $watch=[Diagnostics.Stopwatch]::StartNew()
    foreach ($ep in @($eligible.Keys | Sort-Object | Select-Object -First 8)) {
        if ($script:CancelRequested) {throw 'Discovery stopped.'}
        Assert-TVDiscoveryContext $ExpectedKey
        if ($watch.Elapsed.TotalSeconds -gt 10) {break}
        try {
            $state=Invoke-Adb -AdbArguments @('-s',$ep,'get-state') -TimeoutSeconds 2 -AllowFailure
            if ($state.Code -ne 0 -or $state.Out.Trim() -cne 'device') {continue}
            if ($script:CancelRequested) {throw 'Discovery stopped.'}
            Assert-TVDiscoveryContext $ExpectedKey
            $model=Invoke-Adb -AdbArguments @('-s',$ep,'shell','getprop','ro.product.model') -TimeoutSeconds 2 -AllowFailure
            if ($model.Code -ne 0 -or $model.Out.Trim() -cnotmatch '^AFT[A-Za-z0-9_.-]+$') {continue}
            if ($script:CancelRequested) {throw 'Discovery stopped.'}
            Assert-TVDiscoveryContext $ExpectedKey
            $maker=Invoke-Adb -AdbArguments @('-s',$ep,'shell','getprop','ro.product.manufacturer') -TimeoutSeconds 2 -AllowFailure
            if ($maker.Code -eq 0 -and $maker.Out.Trim() -ieq 'Amazon') {$verified+=@($ep)}
        } catch {if ($script:CancelRequested -or $_.Exception.Data['TVNetworkChanged']) {throw}}
    }
    return @($verified)
}
function Find-NetworkTVEndpoints([string]$ExpectedKey='',$SelectedScope=$null,[switch]$ProbeOnly) {
    Set-TidyProgress 'FindingTVs'
    $script:LastDiscovery=$null;$available=@(Get-LocalDiscoveryScopes);Assert-DiscoveryScopes $available;Assert-TVDiscoveryContext $ExpectedKey
    if ($null -eq $SelectedScope) {if ($available.Count -ne 1) {throw 'Choose one attached LAN before discovery.'};$SelectedScope=$available[0]}
    $scopes=@($available | Where-Object {$_.Address -ceq $SelectedScope.Address -and $_.Cidr -ceq $SelectedScope.Cidr})
    if ($scopes.Count -ne 1) {throw 'The selected local network changed. Check TVs again.'}
    Write-TidyLog ('Selected network: '+$scopes[0].Cidr+'. Broader networks are limited to this local /23 block; enter a known TV address manually if outside it.')
    Write-TidyLog ('Checking attached private networks for responding Fire TV ADB endpoints.')
    $found=@{};$verified=@();$method='Single-pass TCP/ADB discovery';$failure='';$watch=[Diagnostics.Stopwatch]::StartNew()
    foreach ($endpoint in @(Invoke-TcpDiscovery $scopes -ExpectedKey $ExpectedKey)) {$found[$endpoint]=$true}
    if ($script:CancelRequested) {throw 'Discovery stopped before selecting a device.'}
    Assert-TVDiscoveryContext $ExpectedKey
    $probe=$script:LastDiscovery;$adbWatch=[Diagnostics.Stopwatch]::StartNew()
    $adbCheck='not configured'
    if (-not $ProbeOnly -and $script:AdbPath) {
        $adbCheck='unavailable'
        try {
            $listed=Invoke-Adb -AdbArguments @('devices','-l') -TimeoutSeconds 5 -AllowFailure
            if ($listed.Code -eq 0) {
                $adbCheck='read'
                $verified=@(Get-VerifiedFireTVAdbEndpoints $listed.Out $scopes $ExpectedKey)
                foreach ($endpoint in $verified) {$found[$endpoint]=$true}
            }
        } catch {if ($script:CancelRequested -or $_.Exception.Data['TVNetworkChanged']) {throw};Write-TidyLog 'The optional ADB list could not be read; continuing with responding network addresses.'}
    }
    Assert-TVDiscoveryContext $ExpectedKey
    if ($script:CancelRequested) {throw 'Discovery stopped before selecting a device.'}
    $endpoints=@($found.Keys | Sort-Object {ConvertTo-IPv4Number ($_ -split ':')[0]})
    $completed=($null -ne $probe -and $probe.PSObject.Properties['ProbeComplete'] -and $probe.ProbeComplete)
    $protocol=if($completed){@($probe.ProtocolConfirmed)}else{@()}
    $pending=if($completed){@($probe.PendingApproval | Where-Object {$_ -cnotin $verified})}else{@()}
    $script:LastDiscovery=[pscustomobject]@{CheckedUtc=[DateTime]::UtcNow;Method=$method;Networks=@($scopes.Cidr | Select-Object -Unique);SourceAddress=$scopes[0].Address;SelectedScope=$scopes[0];Endpoints=$endpoints;NmapError=$failure;AdbCache=$adbCheck;VerifiedAdb=$verified;PendingApproval=@($pending);ProtocolConfirmed=@($protocol);ProbeComplete=[bool]$completed}
    Write-TidyLog ('Existing authorised ADB check: '+$adbWatch.ElapsedMilliseconds+' ms; total discovery '+$watch.ElapsedMilliseconds+' ms.')
    return $endpoints
}

function Read-SavedTVEndpoints([string]$DataRoot) {
    $found=New-Object 'System.Collections.Generic.List[string]';$last=''
    $path=Join-Path $DataRoot 'saved-tvs.json'
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        try {
            if ((Get-Item -LiteralPath $path).Length -gt 32768) {throw 'Saved TV list is too large.'}
            $saved=Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($saved.Schema -ne 1 -or @($saved.Endpoints).Count -gt 64) {throw 'Invalid saved TV list.'}
            foreach ($value in $saved.Endpoints) {
                try {$endpoint=ConvertTo-NetworkTarget ([string]$value);if (-not $found.Contains($endpoint)) {$found.Add($endpoint)}} catch { }
            }
            if ($saved.LastSelected) {$last=ConvertTo-NetworkTarget ([string]$saved.LastSelected)}
        } catch {Write-TidyLog ('Saved TV list could not be fully read. '+$_.Exception.Message)}
    }
    $legacy=Join-Path $DataRoot 'network-address.txt'
    if (Test-Path -LiteralPath $legacy -PathType Leaf) {
        try {
            if ((Get-Item -LiteralPath $legacy).Length -gt 256) {throw 'Invalid saved address.'}
            $old=ConvertTo-NetworkTarget (Get-Content -LiteralPath $legacy -Raw).Trim()
            if (-not $found.Contains($old)) {$found.Add($old)}
            if (-not $last) {$last=$old}
        } catch {Write-TidyLog 'The old saved TV address could not be read. Enter the TV IP or use Check TVs.'}
    }
    if ($last -and -not $found.Contains($last)) {$found.Insert(0,$last)}
    return [pscustomobject]@{Endpoints=@($found | Select-Object -First 64);LastSelected=$last}
}

function Save-TVEndpoints([string]$DataRoot,[string[]]$Endpoints,[string]$LastSelected='') {
    # This is PC-only history, not evidence that an endpoint is currently reachable.
    $old=Read-SavedTVEndpoints $DataRoot;$found=New-Object 'System.Collections.Generic.List[string]'
    foreach ($value in @($Endpoints)+@($old.Endpoints)) {
        $endpoint=ConvertTo-NetworkTarget $value
        if (-not $found.Contains($endpoint) -and $found.Count -lt 64) {$found.Add($endpoint)}
    }
    $last=if ($LastSelected) {ConvertTo-NetworkTarget $LastSelected} else {$old.LastSelected}
    if ($last -and -not $found.Contains($last)) {$found.Insert(0,$last)}
    Write-AtomicJson (Join-Path $DataRoot 'saved-tvs.json') ([pscustomobject]@{Schema=1;Endpoints=@($found | Select-Object -First 64);LastSelected=$last})
}
