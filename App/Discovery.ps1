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
    if (-not (Test-PrivateIPv4 $Address) -or $Prefix -lt 24 -or $Prefix -gt 30) {throw 'Discovery accepts only a private local /24 to /30 network.'}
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
            # A large LAN is capped to the 256-address block containing this PC.
            $scope=New-DiscoveryScope $u.Address.ToString() ([Math]::Max(24,$prefix))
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
    Assert-DiscoveryScopes $Scopes;$seen=@{}
    foreach ($s in $Scopes) {for ($i=[uint64]$s.First;$i -le $s.Last;$i++) {$ip=ConvertFrom-IPv4Number $i;if (Test-InDiscoveryScope $ip $Scopes) {$seen[$ip]=$true}}}
    return @($seen.Keys | Sort-Object {ConvertTo-IPv4Number $_})
}
function New-DiscoveryTcpClient {return New-Object Net.Sockets.TcpClient}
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
function Invoke-TcpDiscovery($Scopes,[int]$TimeoutMilliseconds=800) {
    $targets=@(Get-DiscoveryTargets $Scopes);$active=New-Object 'System.Collections.Generic.List[object]';$open=New-Object 'System.Collections.Generic.List[string]'
    $index=0;$done=0;$watch=[Diagnostics.Stopwatch]::StartNew();$nextLog=3.0
    try {
        while ($index -lt $targets.Count -or $active.Count) {
            Update-TidyUI
            if ($script:CancelRequested) {throw 'Discovery stopped. No device was connected and no TV setting changed.'}
            if ($watch.Elapsed.TotalSeconds -gt 45) {throw 'Discovery reached its time limit. Type the TV IP or use Find TVs again.'}
            while ($index -lt $targets.Count -and $active.Count -lt 48) {
                $client=New-DiscoveryTcpClient;$ip=$targets[$index];$index++
                try {$pending=$client.BeginConnect($ip,5555,$null,$null);$active.Add([pscustomobject]@{Client=$client;Pending=$pending;Address=$ip;Started=$watch.ElapsedMilliseconds})}
                catch {$client.Close();$done++}
            }
            for ($i=$active.Count-1;$i -ge 0;$i--) {
                $job=$active[$i]
                if ($job.Pending.IsCompleted -or $watch.ElapsedMilliseconds-$job.Started -ge $TimeoutMilliseconds) {
                    try {if ($job.Pending.IsCompleted) {$job.Client.EndConnect($job.Pending);if ($job.Client.Connected) {$open.Add($job.Address+':5555')}}} catch {} finally {$job.Client.Close();$active.RemoveAt($i);$done++}
                }
            }
            if ($watch.Elapsed.TotalSeconds -ge $nextLog) {Write-TidyLog ('Discovery: '+$done+'/'+$targets.Count+' addresses checked; '+$open.Count+' open ADB port(s).');$nextLog=$watch.Elapsed.TotalSeconds+3}
            if ($active.Count) {[Threading.Thread]::Sleep(25)}
        }
        return @($open.ToArray())
    } finally {foreach ($job in $active) {$job.Client.Close()}}
}
function Find-NmapProgram {
    foreach ($name in @('nmap.exe','nmap')) {
        $cmd=Get-Command $name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $cmd -and (Test-Path -LiteralPath $cmd.Source -PathType Leaf)) {return $cmd.Source}
    }
    foreach ($folder in @([Environment]::GetFolderPath('ProgramFiles'),[Environment]::GetFolderPath('ProgramFilesX86'))) {
        if (-not $folder) {continue};$path=Join-Path $folder 'Nmap/nmap.exe';if (Test-Path -LiteralPath $path -PathType Leaf) {return $path}
    }
    return ''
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
function Invoke-NmapDiscovery([string]$Path,$Scopes) {
    Assert-DiscoveryScopes $Scopes
    $cidrs=@($Scopes.Cidr | Select-Object -Unique)
    $scanArguments=@('--unprivileged','-sT','-Pn','-n','-p','5555','--open','--max-retries','1','--host-timeout','4s','--initial-rtt-timeout','300ms','--max-rtt-timeout','800ms','--max-parallelism','64','-oX','-')+$cidrs
    $info=New-Object Diagnostics.ProcessStartInfo;$info.FileName=$Path;$info.Arguments=($scanArguments | ForEach-Object {ConvertTo-ProcessArgument $_}) -join ' ';$info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
    $process=New-Object Diagnostics.Process;$process.StartInfo=$info
    Write-TidyLog ('Nmap: '+$Path+' | '+$info.Arguments)
    try {
        $null=$process.Start();$stdout=$process.StandardOutput.ReadToEndAsync();$stderr=$process.StandardError.ReadToEndAsync();$watch=[Diagnostics.Stopwatch]::StartNew()
        while (-not $process.WaitForExit(60)) {
            Update-TidyUI
            if ($script:CancelRequested -or $watch.Elapsed.TotalSeconds -gt 30) {$process.Kill();$null=$process.WaitForExit(2000);throw 'Nmap stopped or reached its 30-second limit.'}
        }
        $process.WaitForExit();$output=$stdout.GetAwaiter().GetResult();$errorText=$stderr.GetAwaiter().GetResult()
        if ($process.ExitCode -ne 0) {throw ('Nmap failed: '+$errorText.Substring(0,[Math]::Min(2000,$errorText.Length)))}
        if ($errorText.Trim()) {Write-TidyLog ('Nmap note: '+$errorText.Substring(0,[Math]::Min(2000,$errorText.Length)).Trim())}
        return @(ConvertFrom-NmapDiscovery $output $Scopes)
    } finally {$process.Dispose()}
}
function Get-ReadyDiscoveryEndpoints([string]$Text,$Scopes) {
    $found=@{}
    foreach ($line in $Text -split "`r?`n") {
        if ($line -cmatch '^(\d{1,3}(?:\.\d{1,3}){3}:\d{1,5})[\t ]+device(?:[\t ]|$)') {
            try {$endpoint=ConvertTo-NetworkTarget $Matches[1] -RequirePort;$ip=($endpoint -split ':')[0];if (Test-InDiscoveryScope $ip $Scopes) {$found[$endpoint]=$true}} catch {}
        }
    };return @($found.Keys)
}
function Find-NetworkTVEndpoints {
    Set-TidyProgress 'FindingTVs'
    $script:LastDiscovery=$null;$scopes=@(Get-LocalDiscoveryScopes);Assert-DiscoveryScopes $scopes
    Write-TidyLog ('Finding TVs on '+(($scopes.Cidr | Select-Object -Unique) -join ', ')+'. Port scan checks TCP 5555 only; an open port does not prove a Fire TV or ADB authorisation.')
    $found=@{};$scanner=Find-NmapProgram;$method='Built-in TCP';$failure=''
    if ($scanner) {
        try {foreach ($endpoint in @(Invoke-NmapDiscovery $scanner $scopes)) {$found[$endpoint]=$true};$method='Nmap TCP connect'}
        catch {if ($script:CancelRequested) {throw};$failure=$_.Exception.Message;Write-TidyLog ($failure+' Falling back to the built-in TCP check.')}
    } else {Write-TidyLog 'Nmap is not installed. Using the built-in TCP check; no scanner or driver installation is needed.'}
    if ($method -ceq 'Built-in TCP') {foreach ($endpoint in @(Invoke-TcpDiscovery $scopes)) {$found[$endpoint]=$true}}
    if ($script:CancelRequested) {throw 'Discovery stopped before selecting a device.'}
    if ($script:AdbPath) {
        $listed=Invoke-Adb -AdbArguments @('devices','-l') -TimeoutSeconds 5 -AllowFailure
        if ($listed.Code -eq 0) {foreach ($endpoint in @(Get-ReadyDiscoveryEndpoints $listed.Out $scopes)) {$found[$endpoint]=$true}}
    }
    if ($script:CancelRequested) {throw 'Discovery stopped before selecting a device.'}
    $endpoints=@($found.Keys | Sort-Object {ConvertTo-IPv4Number ($_ -split ':')[0]})
    $script:LastDiscovery=[pscustomobject]@{CheckedUtc=[DateTime]::UtcNow;Method=$method;Networks=@($scopes.Cidr | Select-Object -Unique);Endpoints=$endpoints;NmapError=$failure}
    Write-TidyLog ('Discovery completed using '+$method+': '+$endpoints.Count+' available candidate(s). '+($endpoints -join ', '))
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
        } catch {Write-TidyLog 'The old saved TV address could not be read. Enter the TV IP or use Find TVs.'}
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
