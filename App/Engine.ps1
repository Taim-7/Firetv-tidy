# Fire TV Tidy 2.14.5. Windows PowerShell 5.1 and PowerShell 7 compatible.
Set-StrictMode -Version 2.0
$script:AppVersion = '2.16.0'
$script:AdbPath = $null
$script:AdbDiagnostics=New-Object 'System.Collections.Generic.List[object]'
$script:Target = $null
$script:LogHandler = $null
$script:ProgressHandler = $null
$script:PumpHandler = $null
$script:CancelRequested = $false
$script:Catalogue = @{}
$script:DefaultSuggestions = @{}
$script:DefaultMinimumSdk = @{}
$script:LastDnsRead = $null
$script:HideHistoryRoot = $null

function Write-TidyLog([string]$Message) {
    if ($script:LogHandler) { & $script:LogHandler $Message }
}

function Set-TidyProgress([string]$Stage,[string]$App='') {
    # Only these authored phases reach the status bar. Raw process output stays in Activity.
    $apps=@{projectivy='Projectivy';tizentube='TizenTube TV';'tizentube-arm'='TizenTube TV';'tizentube-arm64'='TizenTube TV';sendfiles='Send Files to TV';filemanager='Material Files';materialfiles='Material Files';stremio='Stremio';'stremio-arm'='Stremio';'stremio-arm64'='Stremio';personaldnsfilter='local DNS filter';homeonfire='Home on Fire';'firetv-settings'='Fire TV Settings'}
    $label=if ($apps.ContainsKey($App)) {$apps[$App]} else {'app'}
    $message=switch -CaseSensitive ($Stage) {
        'CheckingAdb' {'Checking ADB...'}
        'CheckingConnection' {'Checking the selected TV connection...'}
        'Connecting' {'Connecting to the selected TV...'}
        'Authorising' {'Waiting for the TV debugging connection...'}
        'Reconnecting' {'Retrying the selected TV connection...'}
        'IdentifyingTV' {'Checking the TV identity...'}
        'IdentifyingFreeview' {'Identifying Freeview Programme Guide...'}
        'ReadingApps' {'Reading installed apps...'}
        'ReadingAppDetails' {'Reading app details and saved states...'}
        'CheckingStorage' {'Checking memory and storage...'}
        'FindingTVs' {'Finding TVs on your local network...'}
        'CheckingProjectivy' {'Checking the installed Projectivy...'}
        'SavingProjectivy' {'Saving a copy of the installed Projectivy APK...'}
        'CheckingSignature' {'Checking Projectivy signing compatibility...'}
        'CheckingRequestedApps' {'Checking requested apps...'}
        'KeepingAppsOff' {'Turning off unwanted apps...'}
        'DownloadingApp' {'Downloading '+$label+'...'}
        'CheckingDownload' {'Checking the '+$label+' download...'}
        'InstallingApp' {'Installing '+$label+'...'}
        'VerifyingInstall' {'Verifying the installed '+$label+'...'}
        'RestoringApp' {'Turning on '+$label+'...'}
        'ReadingDns' {'Reading DNS and VPN status...'}
        'ApplyingDns' {'Applying your selected DNS provider...'}
        'CheckingDns' {'Checking DNS connectivity...'}
        'OpeningApp' {'Opening '+$label+' on the TV...'}
        'CheckingHome' {'Checking Amazon Home is available...'}
        'ReadingHomePreferences' {'Reading Projectivy Home and startup preferences...'}
        'ApplyingHomePreferences' {'Applying the reviewed Home and startup preferences...'}
        'CheckingHomeButton' {'Checking where the Home button opens...'}
        'RemovingProjectivy' {'Removing the old Projectivy after your approval...'}
        'FinishingSetup' {'Refreshing apps after setup...'}
        default {return}
    }
    if ($script:ProgressHandler) {& $script:ProgressHandler $message}
}

function Update-TidyUI {
    if ($script:PumpHandler) { & $script:PumpHandler }
}

function Assert-TidyWriteContinue {
    Update-TidyUI
    if ($script:CancelRequested) {throw 'Stopped before the next TV write. Any earlier attempted changes remain in their saved records.'}
}

function Assert-PackageName([string]$Name) {
    if ($Name -ne 'android' -and $Name -notmatch '^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$') {
        throw "Invalid package name: $Name"
    }
}

function Import-Catalogue([string]$Path) {
    $data = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($data.schema -ne 1) { throw 'Unsupported app catalogue.' }
    $script:Catalogue = @{}
    foreach ($entry in $data.packages) {
        Assert-PackageName $entry.package
        if ($script:Catalogue.ContainsKey($entry.package)) { throw 'Duplicate catalogue entry.' }
        if ($entry.decision -notin @('Suggested','Optional','Review','Protected')) { throw 'Unknown decision.' }
        $script:Catalogue[$entry.package] = $entry
    }
    $script:DefaultSuggestions=@{};$script:DefaultMinimumSdk=@{}
    $defaultPath=Join-Path (Split-Path -Parent $Path) 'default-suggestions.json'
    if (Test-Path -LiteralPath $defaultPath) {
        $defaults=Get-Content -LiteralPath $defaultPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($defaults.schema -ne 1) {throw 'Unsupported default suggestions.'}
        foreach ($name in $defaults.packages) {
            Assert-PackageName $name
            if (-not $script:Catalogue.ContainsKey($name) -or $script:DefaultSuggestions.ContainsKey($name)) {throw 'A default suggestion is missing its description or appears twice.'}
            $script:DefaultSuggestions[$name]=$true
        }
        if ($defaults.PSObject.Properties['minimum_sdk']) {
            if ($null -eq $defaults.minimum_sdk -or $defaults.minimum_sdk -isnot [pscustomobject]) {throw 'Invalid default SDK rules.'}
            foreach ($rule in $defaults.minimum_sdk.PSObject.Properties) {
                Assert-PackageName $rule.Name
                if (-not $script:DefaultSuggestions.ContainsKey($rule.Name) -or ($rule.Value -isnot [int] -and $rule.Value -isnot [long]) -or $rule.Value -lt 22 -or $rule.Value -gt 36) {throw 'Invalid default SDK rule.'}
                $script:DefaultMinimumSdk[$rule.Name]=[int]$rule.Value
            }
        }
    }
    return $data
}


function ConvertTo-ProcessArgument([string]$Value) {
    # Windows argv quoting, including paths ending in a backslash.
    if ($Value.Length -gt 0 -and $Value -notmatch '[\s"]') { return $Value }
    $escaped = [regex]::Replace($Value, '(\\*)"', '$1$1\"')
    $escaped = [regex]::Replace($escaped, '(\\+)$', '$1$1')
    return '"' + $escaped + '"'
}

function New-AdbTimeoutException([string[]]$Arguments,[int]$Seconds) {
    $command=($Arguments | ForEach-Object {ConvertTo-ProcessArgument $_}) -join ' '
    $message="ADB timed out after $Seconds seconds. Command: $command. Check Activity for the ADB path and saved records for any earlier attempted changes."
    $connection=$false
    if ($Arguments.Count -eq 2 -and $Arguments[0] -ceq 'connect') {
        $message="ADB timed out connecting to $($Arguments[1]). Check the TV's current IP address, Wi-Fi and debugging prompt, then connect again. This connection attempt sent no TV app or settings change.";$connection=$true
    } elseif ($Arguments.Count -eq 3 -and $Arguments[0] -ceq '-s' -and $Arguments[2] -ceq 'get-state') {
        $message="ADB timed out checking $($Arguments[1]). Connect again after checking the TV's current IP and debugging prompt. No TV write was replayed.";$connection=$true
    }
    $exception=New-Object TimeoutException($message)
    if ($connection) {$exception.Data['AdbConnectionFailure']=$true}
    return $exception
}

function Invoke-Adb {
    param([string[]]$AdbArguments, [int]$TimeoutSeconds = 35, [switch]$AllowFailure)
    if ($AdbArguments.Count -gt 0 -and $AdbArguments[0] -in @('-d','-e','-t')) { throw 'Only an explicit network TV address is supported.' }
    if ($AdbArguments.Count -gt 0 -and $AdbArguments[0] -eq '-s') {
        if ($AdbArguments.Count -lt 3) { throw 'Missing network target.' }
        $null=ConvertTo-NetworkTarget $AdbArguments[1] -RequirePort
    }
    if (-not $script:AdbPath -or -not (Test-Path -LiteralPath $script:AdbPath -PathType Leaf)) {
        throw 'ADB is missing. Use Get ADB or Choose adb.exe.'
    }
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = $script:AdbPath
    $info.Arguments = ($AdbArguments | ForEach-Object { ConvertTo-ProcessArgument $_ }) -join ' '
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    # Android shell/UI XML is UTF-8, independent of the Windows OEM code page.
    $info.StandardOutputEncoding = New-Object Text.UTF8Encoding($false)
    $info.StandardErrorEncoding = New-Object Text.UTF8Encoding($false)
    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $info
    try {
        $null = $process.Start()
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        $watch = [Diagnostics.Stopwatch]::StartNew()
        while (-not $process.WaitForExit(80)) {
            Update-TidyUI
            if ($watch.Elapsed.TotalSeconds -gt $TimeoutSeconds) {
                $process.Kill()
                $null = $process.WaitForExit(3000)
                throw (New-AdbTimeoutException $AdbArguments $TimeoutSeconds)
            }
        }
        $process.WaitForExit()
        $out = $stdout.GetAwaiter().GetResult().Replace("`r",'').Trim()
        $err = $stderr.GetAwaiter().GetResult().Replace("`r",'').Trim()
        $result = [pscustomobject]@{ Code=$process.ExitCode; Out=$out; Error=$err }
        Add-AdbDiagnostic $AdbArguments $result
        if ($result.Code -ne 0 -and -not $AllowFailure) { throw "ADB failed: $out $err" }
        return $result
    } catch {Add-AdbDiagnostic $AdbArguments $null $_.Exception.Message;throw}
    finally { $process.Dispose() }
}

function Invoke-TV([string]$Command, [switch]$AllowFailure, [int]$TimeoutSeconds = 35) {
    if (-not $script:Target) { throw 'Choose a TV and scan it first.' }
    $null=ConvertTo-NetworkTarget $script:Target -RequirePort
    return Invoke-Adb -AdbArguments @('-s',$script:Target,'shell',$Command) -AllowFailure:$AllowFailure -TimeoutSeconds $TimeoutSeconds
}

function Assert-DeviceReady {
    $null=ConvertTo-NetworkTarget $script:Target -RequirePort
    $result = Invoke-Adb -AdbArguments @('-s',$script:Target,'get-state') -AllowFailure
    if ($result.Code -ne 0 -or (Get-AdbReportedState $result) -cne 'device') {
        throw 'The selected TV is offline or unauthorised. Accept the debugging prompt on the TV, then scan again.'
    }
}

function ConvertTo-NetworkTarget([string]$Address,[switch]$RequirePort) {
    # Deliberately only accepts an IP, never a shell expression or a network scan.
    if ($Address -notmatch '^(\d{1,3}(?:\.\d{1,3}){3})(?::(\d{1,5}))?$') {
        throw 'Enter the TV IPv4 address, such as 192.0.2.10 or 192.0.2.10:5555.'
    }
    $ip = $Matches[1]
    if ($RequirePort -and -not $Matches[2]) { throw 'A network target needs an explicit port.' }
    $port = if ($Matches[2]) { [int]$Matches[2] } else { 5555 }
    if (@($ip.Split('.') | Where-Object { [int]$_ -gt 255 }).Count -gt 0 -or $port -lt 1 -or $port -gt 65535) {
        throw 'That IP address or port is invalid.'
    }
    return "${ip}:$port"
}

function Get-AdbReportedState($Result) {
    if ($Result.Code -ne 0) {
        if (($Result.Out+' '+$Result.Error) -match '(?i)unauthori[sz]ed') {return 'unauthorized'}
        return 'unknown'
    }
    $lines=@($Result.Out -split "`r?`n" | ForEach-Object {$_.Trim()} | Where-Object {$_ -and $_ -notmatch '^\* daemon (?:not running|started successfully)'} )
    if ($lines.Count -eq 1 -and $lines[0] -cin @('device','offline','unauthorized','bootloader','recovery')) {return $lines[0]}
    return 'unknown'
}
function Get-AdbListedState([string]$Text,[string]$Target) {
    $null=ConvertTo-NetworkTarget $Target -RequirePort
    $states=@(foreach ($line in $Text -split "`r?`n") {
        if ($line -cmatch ('^'+[regex]::Escape($Target)+'[\t ]+(device|offline|unauthorized|recovery|bootloader)(?:[\t ]|$)')) {$Matches[1]}
    })
    if ($states.Count -eq 1) {return $states[0]};return 'unknown'
}
function Add-AdbDiagnostic([string[]]$Arguments,$Result,[string]$Failure='') {
    if (-not $script:AdbDiagnostics) {$script:AdbDiagnostics=New-Object 'System.Collections.Generic.List[object]'}
    $command=($Arguments | ForEach-Object {ConvertTo-ProcessArgument $_}) -join ' '
    $hostCommand=($Arguments[0] -in @('version','devices','connect','disconnect')) -or ('get-state' -cin $Arguments)
    if (-not $hostCommand -and -not $Failure -and $null -ne $Result -and $Result.Code -eq 0) {return}
    $out=if ($null -ne $Result) {[string]$Result.Out} else {''};$err=if ($null -ne $Result) {[string]$Result.Error} else {''}
    if ($Arguments[0] -ceq 'devices') {$out=(@($out -split "`r?`n" | Where-Object {$_ -notmatch '^\S+\s+(?:device|offline|unauthorized)\b' -or $_ -match '^\d{1,3}(?:\.\d{1,3}){3}:\d+\s'}) -join "`r`n")}
    foreach ($name in @('out','err')) {if ((Get-Variable $name -ValueOnly).Length -gt 4096) {Set-Variable $name ((Get-Variable $name -ValueOnly).Substring(0,4096)+' [truncated]')}}
    $now=[DateTime]::Now.ToString('HH:mm:ss')
    if ($Arguments.Count -eq 3 -and $Arguments[0] -ceq '-s' -and $Arguments[2] -ceq 'get-state' -and $null -ne $Result -and $Result.Code -eq 0 -and $out -ceq 'device' -and -not $err -and -not $Failure -and $script:AdbDiagnostics.Count) {
        $last=$script:AdbDiagnostics[$script:AdbDiagnostics.Count-1]
        if ($last.Command -ceq $command -and $last.Path -ceq $script:AdbPath -and $last.Code -eq 0 -and $last.Out -ceq 'device' -and -not $last.Error -and -not $last.Failure) {$last.RepeatCount++;$last.LastSeen=$now;return}
    }
    $script:AdbDiagnostics.Add([pscustomobject]@{Time=$now;LastSeen=$now;RepeatCount=1;Path=$script:AdbPath;Command=$command;Code=$(if ($null -ne $Result) {$Result.Code} else {'exception'});Out=$out;Error=$err;Failure=$Failure})
    while ($script:AdbDiagnostics.Count -gt 24) {$script:AdbDiagnostics.RemoveAt(0)}
}
function Wait-AdbNetworkReady([string]$Target,[int]$Seconds=4) {
    $watch=[Diagnostics.Stopwatch]::StartNew();$last=$null
    do {
        Update-TidyUI;if ($script:CancelRequested) {throw 'Connection check stopped. No TV change was sent.'}
        $last=Invoke-Adb -AdbArguments @('-s',$Target,'get-state') -TimeoutSeconds 3 -AllowFailure
        if ($script:CancelRequested) {throw 'Connection check stopped after the current ADB reply.'}
        $state=Get-AdbReportedState $last
        if ($state -cin @('device','unauthorized','bootloader','recovery')) {return [pscustomobject]@{State=$state;Result=$last}}
        if ($watch.Elapsed.TotalSeconds -ge $Seconds) {break}
        [Threading.Thread]::Sleep(180)
    } while ($true)
    return [pscustomobject]@{State=$state;Result=$last}
}
function Connect-NetworkTV([string]$Address) {
    $networkTarget=ConvertTo-NetworkTarget $Address;$script:Target=$null
    try {
        if ($script:CancelRequested) {throw 'Connection stopped before contacting ADB.'}
        Set-TidyProgress 'CheckingAdb'
        Write-TidyLog ('ADB program: '+$script:AdbPath+' | TV: '+$networkTarget)
        $version=Invoke-Adb -AdbArguments @('version') -TimeoutSeconds 5 -AllowFailure
        Write-TidyLog ('ADB version: '+(($version.Out -split "`r?`n" | Select-Object -First 2) -join ' | '))
        if ($script:CancelRequested) {throw 'Connection stopped after reading the ADB version.'}
        Set-TidyProgress 'CheckingConnection'
        $listing=Invoke-Adb -AdbArguments @('devices','-l') -TimeoutSeconds 5 -AllowFailure
        if ($script:CancelRequested) {throw 'Connection stopped after reading connected devices.'}
        $listed=if ($listing.Code -eq 0) {Get-AdbListedState $listing.Out $networkTarget} else {'unknown'}
        if ($listed -ceq 'device') {
            $ready=Wait-AdbNetworkReady $networkTarget
            if ($ready.State -ceq 'device') {$script:Target=$networkTarget;Write-TidyLog 'Using the existing ADB connection. No disconnect or reconnect was needed.';return $networkTarget}
        } else {$ready=[pscustomobject]@{State=$listed;Result=$listing}}
        if ($ready.State -ceq 'unauthorized') {throw 'ADB reports unauthorized. Accept the debugging request on the TV, then connect again.'}
        if ($ready.State -cin @('bootloader','recovery')) {throw ('ADB reports '+$ready.State+'. Wait for normal Fire TV Home before connecting.')}
        if ($script:CancelRequested) {throw 'Connection stopped.'}
        if ((Get-Command Test-NetworkEndpoint -ErrorAction SilentlyContinue) -and -not (Test-NetworkEndpoint $networkTarget)) {
            $errorObject=New-Object InvalidOperationException('No TCP response at '+$networkTarget+'. The TV may have moved address, be asleep, or have ADB debugging off. Find TVs checks this local network; no TV change was sent.')
            $errorObject.Data['AdbConnectionFailure']=$true;throw $errorObject
        }
        Set-TidyProgress 'Connecting'
        $result=Invoke-Adb -AdbArguments @('connect',$networkTarget) -TimeoutSeconds 12 -AllowFailure
        Set-TidyProgress 'Authorising'
        $ready=Wait-AdbNetworkReady $networkTarget
        if ($ready.State -cnotin @('device','unauthorized','bootloader','recovery')) {
            Set-TidyProgress 'Reconnecting'
            Write-TidyLog 'ADB has not reported ready after a short wait. Resetting only this TV connection once.'
            $null=Invoke-Adb -AdbArguments @('disconnect',$networkTarget) -TimeoutSeconds 5 -AllowFailure
            if ($script:CancelRequested) {throw 'Connection retry stopped.'}
            $result=Invoke-Adb -AdbArguments @('connect',$networkTarget) -TimeoutSeconds 12 -AllowFailure
            $ready=Wait-AdbNetworkReady $networkTarget -Seconds 6
        }
        if ($ready.State -ceq 'unauthorized') {throw 'ADB reports unauthorized. Accept the debugging request on the TV, then connect again.'}
        if ($ready.State -cne 'device') {
            $message='ADB could not confirm a ready connection to '+$networkTarget+'. Last state: '+$ready.State+'. Open Activity for the ADB path and raw replies. If manual ADB works, choose that same adb.exe under Setup. No TV write was retried.'
            $errorObject=New-Object InvalidOperationException($message);$errorObject.Data['AdbConnectionFailure']=$true;throw $errorObject
        }
        $script:Target=$networkTarget;return $networkTarget
    } catch {$script:Target=$null;throw}
}

function Get-Sha256([string]$Text) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text)))).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}

function Get-DeviceIdentity {
    $result = Invoke-TV 'getprop'
    $props = @{}
    foreach ($line in ($result.Out -split "`n")) {
        if ($line -match '^\[([^\]]+)\]: \[(.*)\]$') { $props[$Matches[1]] = $Matches[2] }
    }
    $sdk = 0
    $null = [int]::TryParse([string]$props['ro.build.version.sdk'], [ref]$sdk)
    if ($sdk -lt 22 -or $sdk -gt 36) {
        throw 'This is not a supported Android-based Fire TV. Vega OS uses different tools; no changes were made.'
    }
    $hardware = [string]$props['ro.serialno']
    if (-not $hardware -or $hardware -in @('unknown','null','0')) { $hardware = [string]$props['ro.boot.serialno'] }
    $kind = 'Hardware serial'
    if (-not $hardware -or $hardware -in @('unknown','null','0')) {
        $hardware = (Invoke-TV 'settings get secure android_id').Out
        $kind = 'Android ID'
    }
    if (-not $hardware -or $hardware -in @('unknown','null','0') -or $hardware -notmatch '^[A-Za-z0-9_.:-]{4,128}$') {
        throw 'Could not read a stable device ID. Cleanup is blocked so an undo record cannot target the wrong TV.'
    }
    $model = [string]$props['ro.product.model']
    $device = [string]$props['ro.product.device']
    $fingerprint = [string]$props['ro.build.fingerprint']
    if (-not $model -or -not $device -or -not $fingerprint) { throw 'The device identity read was incomplete. Scan again.' }
    [pscustomobject]@{
        Id=(Get-Sha256 "$kind|$hardware|$model|$device"); Model=$model; Device=$device
        Manufacturer=[string]$props['ro.product.manufacturer']; Hardware=$hardware; IdKind=$kind
        SDK=$sdk; Android=[string]$props['ro.build.version.release']; Build=[string]$props['ro.build.display.id']
        Fingerprint=$fingerprint; Transport=$script:Target
    }
}

function Assert-ExpectedDeviceIdentity($Expected) {
    $current=Get-DeviceIdentity
    if ($current.Id -cne $Expected.Id -or $current.Fingerprint -cne $Expected.Fingerprint) {
        throw 'The TV identity or firmware changed during this action. Reconnect to the intended TV and scan again. No further changes will be sent.'
    }
}

function ConvertFrom-PackageDump([string]$Text) {
    $Text=$Text.Replace("`r`n","`n")
    $packages = @{}
    # Only the Packages section is live app state. Shared users, hidden factory copies and all later top-level sections stay outside each package block.
    $section = [regex]::Match($Text, '(?ms)^Packages:[ \t]*\r?\n(.*?)(?=^[^ \t\r\n]|\z)')
    if (-not $section.Success) { throw 'Cannot read package details. Cleanup is blocked.' }
    foreach ($match in [regex]::Matches($section.Groups[1].Value, '(?ms)^  Package \[([^\]]+)\][^\n]*\n(.*?)(?=^  Package \[|\z)')) {
        $name = $match.Groups[1].Value
        Assert-PackageName $name
        if ($packages.ContainsKey($name)) {throw 'The package dump contains duplicate live app entries. Scan again.'}
        $body = $match.Groups[2].Value
        if ([regex]::Matches($body,'(?m)^[ \t]*User 0:[ \t]*[^\r\n]*$').Count -gt 1) {throw ("Live package $name contains conflicting or duplicate user 0 rows. App state could not be verified; reconnect and scan.")}
        $user = [regex]::Match($body, '(?m)^[ \t]*User 0:[ \t]*([^\r\n]*)$')
        $state = [regex]::Match($user.Groups[1].Value, '\benabled=([0-4])\b')
        $hidden = [regex]::Match($user.Groups[1].Value, '\bhidden=(true|false)\b')
        $suspended = [regex]::Match($user.Groups[1].Value, '\bsuspended=(true|false)\b')
        foreach ($field in @('enabled=[0-4]','installed=(?:true|false)','hidden=(?:true|false)','suspended=(?:true|false)')) {
            if ([regex]::Matches($user.Groups[1].Value,'\b'+$field+'\b').Count -gt 1) {throw 'The app user state contains duplicate fields. Scan again.'}
        }
        $flags = [regex]::Match($body, '(?m)^\s*(?:pkgFlags|flags)=\[([^\]]*)\]')
        $uid=[regex]::Match($body,'(?m)^\s*(?:userId|sharedUserId)=(\d+)\b')
        $version=[regex]::Match($body,'(?m)^\s*versionName=([^\r\n]+)')
        $codePaths=[regex]::Matches($body,'(?m)^\s*codePath=([^\r\n]+)')
        $updatedTimes=[regex]::Matches($body,'(?m)^\s*lastUpdateTime=([^\r\n]+)')
        $packages[$name] = [pscustomobject]@{
            Package=$name; State= $(if ($state.Success) { [int]$state.Groups[1].Value } else { -1 })
            Installed=($user.Success -and $user.Groups[1].Value -match '\binstalled=true\b')
            HiddenRead=$hidden.Success; Hidden=($hidden.Success -and $hidden.Groups[1].Value -eq 'true')
            SuspendedRead=$suspended.Success;Suspended=($suspended.Success -and $suspended.Groups[1].Value -eq 'true')
            Flags=$flags.Groups[1].Value; DetailsRead=$flags.Success
            Uid=$(if ($uid.Success) {[int]$uid.Groups[1].Value} else {-1});Version=$version.Groups[1].Value.Trim()
            Persistent=($flags.Success -and $flags.Groups[1].Value -match '\bPERSISTENT\b')
            CodePath=$(if ($codePaths.Count -eq 1) {$codePaths[0].Groups[1].Value.Trim()} else {''})
            LastUpdateTime=$(if ($updatedTimes.Count -eq 1) {$updatedTimes[0].Groups[1].Value.Trim()} else {''})
            InputHardware=($body -match 'android\.permission\.TV_INPUT_HARDWARE')
            SystemUid=($body -match '(?m)^\s*(?:userId|sharedUserId)=1000\b' -or $body -match 'SharedUserSetting[^\n]*android\.uid\.system')
            SecureSettingsDeclared=($body -match 'android\.permission\.WRITE_SECURE_SETTINGS')
            SecureSettingsGranted=($body -match 'android\.permission\.WRITE_SECURE_SETTINGS:\s*granted=true\b')
        }
    }
    return $packages
}

function ConvertFrom-PackageList([string]$Text, [switch]$AllowEmpty) {
    $names = @{}
    foreach ($line in ($Text -split "`n")) {
        $line = $line.Trim()
        if (-not $line) { continue }
        if ($line -notmatch '^package:(android|[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)+)$') { throw "Cannot read the app list: $line" }
        $names[$Matches[1]] = $true
    }
    if (-not $AllowEmpty -and $names.Count -eq 0) { throw 'The TV returned an empty app list.' }
    return $names
}

function Get-HardProtection([string]$Package) {
    if ($Package -eq 'dnsfilter.android') { return 'Local DNS filter. Keep it available while testing ad blocking.' }
    if ($Package -in @('com.spocky.projengmenu','me.efesser.flauncher','com.gathin.tvhome','com.ansub.tvhome','io.github.toolicious.homeonfire') -or $Package -match '^com\.wolf\.') {
        return 'Custom home screen or Home-button manager. Keep it on during cleanup.'
    }
    if ($Package -eq 'android' -or $Package -match '^com\.android\.' -or $Package -match '^com\.ivona\.') { return 'Android, accessibility, input or speech system component.' }
    if ($Package -match '^com\.amazon\.(tv\.(launcher|settings|quicksettings|ime|oobe|ooberesource|ottssocompanionapp|support|forcedotaupdater|notificationcenter|legal|channelscan|conditionalaccess)|firehomestarter|device\.software\.ota|venezia|tigris|vizzini(?!\.ftvcds$)|aria$|cardinal$|tcomm|alexa\.datastore|alexadirectivebrokerservice|logan$|ftv\.screensaver|tv\.ftvambient|tv\.livetv|franktvinput|device\.sync|sync\.|securitysync|device_remote_config|platform\.|adep$|imp$|dpcclient$|fireos\.|csm\.htmlruntime|neodelegate|neopactservice|recess$|systemnotices$|privacypassservice$|audiolatencymeasurer$)' -or $Package -match '^uk\.co\.freeview\.(tifbridge|systemdistributor|fvpconfigauth|mdsclient)(?:\.|$)') {
        return 'Home, updates, account, security, TV input, screensaver, accessibility or voice system feature.'
    }
    if ($Package -match '^com\.google\.android\.(gms$|gsf$|webview$|packageinstaller$|permissioncontroller$|inputmethod\.|tungsten\.setupwraith$|partnersetup$|onetimeinitializer$|apps\.tv\.launcherx$)' -or $Package -match '(?i)(bluetooth|remotecontrol|inputmethod|packageinstaller|permissioncontroller|networkstack|drm|webview|\.tvinput(?:\.|$))') {
        return 'Input, playback, network, installer or Android system feature.'
    }
    if ($script:Catalogue.ContainsKey($Package) -and $script:Catalogue[$Package].decision -eq 'Protected') {
        return $script:Catalogue[$Package].description
    }
    return ''
}

function Test-DefaultSuggestionCompatibility([string]$Package,$Identity) {
    if (-not $script:DefaultSuggestions.ContainsKey($Package)) {return $false}
    if (-not $script:DefaultMinimumSdk.ContainsKey($Package)) {return $true}
    if ($null -eq $Identity -or -not $Identity.PSObject.Properties['SDK'] -or ($Identity.SDK -isnot [int] -and $Identity.SDK -isnot [long])) {return $false}
    return ($Identity.SDK -ge $script:DefaultMinimumSdk[$Package])
}

function Get-PackageDecision {
    param([string]$Package, $Metadata, [bool]$ThirdParty = $false, [bool]$IsHome = $false, [bool]$ActiveAccessibility = $false, $Identity=$null)
    $decision = 'Review'; $category = 'Unknown system app'; $label = $Package
    $description = 'No reviewed description. Leave this system app on.'; $sources = @(); $suggested = $false
    if ($script:Catalogue.ContainsKey($Package)) {
        $entry = $script:Catalogue[$Package]
        $decision=$entry.decision; $category=$entry.category; $label=$entry.label
        $description=$entry.description; $sources=@($entry.sources); $suggested=($decision -eq 'Suggested')
    } elseif ($ThirdParty) {
        $decision='Optional'; $category='Other installed app'
        $description='Installed app. Turn it off if you do not use it; saved data stays.'
    }
    if ((Test-DefaultSuggestionCompatibility $Package $Identity) -and $decision -ne 'Protected') {
        $decision='Suggested';$suggested=$true
        $sources+=@('Version-specific telemetry suggestions')
    }
    if (Get-Command Get-RequestedAppRole -ErrorAction SilentlyContinue) {
        $requested=Get-RequestedAppRole $Package $Identity
        if ($null -ne $requested) {
            $label=$requested.label;$category='Optional TV apps';$sources+=@('Fire TV Tidy app rules')
            if ($decision -ne 'Protected') {$decision='Suggested';$suggested=$true;$description=$requested.note}
        }
    }
    if (Get-Command Get-InstalledFreeviewDisplayName -ErrorAction SilentlyContinue) {
        $installedName=Get-InstalledFreeviewDisplayName $Package $Identity
        if ($installedName) {$label=$installedName}
    }
    if (Get-Command Get-FreeviewSharedReview -ErrorAction SilentlyContinue) {
        $sharedReview=Get-FreeviewSharedReview $Package $Identity
        if ($sharedReview) {$decision='Optional';$suggested=$false;$category='Optional TV apps';$label='Freeview Programme Guide (shared app)';$description=$sharedReview;$sources+=@('Installed APK launcher labels; manual whole-app review')}
    }
    $reason = Get-HardProtection $Package
    if (Get-Command Get-FreeviewReadOnlyReason -ErrorAction SilentlyContinue) {$freeviewReason=Get-FreeviewReadOnlyReason $Package $Identity;if ($freeviewReason) {$reason=$freeviewReason}}
    if ($IsHome) { $reason = 'This app currently owns Home.' }
    if ($ActiveAccessibility) { $reason = 'This app supplies an active accessibility service. Keep it on during cleanup.' }
    if ($null -eq $Metadata -or -not $Metadata.DetailsRead -or $Metadata.State -lt 0 -or -not $Metadata.Installed) {
        $reason = 'Package details or user 0 state could not be read reliably.'
    } elseif ($Metadata.Persistent) { $reason = 'The device marks this app PERSISTENT. Leave it on.' }
    elseif ($Metadata.InputHardware) { $reason = 'This app requests TV_INPUT_HARDWARE and may drive HDMI or the tuner.' }
    elseif ($Metadata.SystemUid) { $reason = 'This app uses the system user ID.' }
    if ($reason) { $decision='Protected'; $suggested=$false; $description="$reason $description" }
    [pscustomobject]@{
        Package=$Package; Label=$label; Category=$category; Decision=$decision; Description=$description
        Sources=$sources; Suggested=$suggested; CanChange=($decision -in @('Suggested','Optional'))
    }
}

function Get-StateLabel([int]$State) {
    switch ($State) { 0 {'On (default)'} 1 {'On'} 2 {'Off'} 3 {'Off for user 0'} 4 {'Off until used'} default {'Unreadable'} }
}

function Assert-ScanContinue {
    Update-TidyUI
    if ($script:CancelRequested) {throw 'App scan stopped. No app or setting changed during the scan; the previous inventory is not a fresh result.'}
}
function Get-DeviceScan {
    param([Alias('RetryPackageRefusals')][switch]$RetryHideRefusals)
    Assert-ScanContinue
    Assert-DeviceReady
    Set-TidyProgress 'IdentifyingTV'
    Write-TidyLog 'Reading device identity and installed apps...'
    Assert-ScanContinue
    $identity = Get-DeviceIdentity
    if (Get-Command Read-RequestedBindings -ErrorAction SilentlyContinue) {Read-RequestedBindings $identity}
    $method=if ($identity.SDK -eq 22) {'Hide'} else {'Disable'}
    $capability=if ($method -eq 'Hide') { Get-LegacyHideCapability } else { [pscustomobject]@{State='Not needed';Description='Package disabling is used on this Android version.'} }
    $refusals=if (-not $RetryHideRefusals) { Get-KnownPackageRefusals $identity $method $script:HideHistoryRoot } else { @{} }
    Assert-ScanContinue
    Set-TidyProgress 'ReadingApps'
    $all = ConvertFrom-PackageList (Invoke-TV 'pm list packages --user 0').Out
    if (-not $all.ContainsKey('com.amazon.tv.launcher')) {
        throw 'The Amazon Fire TV home package was not found. This app only changes Android-based Fire TVs.'
    }
    Assert-ScanContinue
    $third = ConvertFrom-PackageList (Invoke-TV 'pm list packages -3 --user 0').Out -AllowEmpty
    Assert-ScanContinue
    $disabled = ConvertFrom-PackageList (Invoke-TV 'pm list packages -d --user 0').Out -AllowEmpty
    Assert-ScanContinue
    Set-TidyProgress 'ReadingAppDetails'
    $dump = (Invoke-TV 'dumpsys package' -TimeoutSeconds 90).Out
    $details = ConvertFrom-PackageDump $dump
    # Hidden apps can disappear from pm list packages but still have installed=true in dumpsys.
    foreach ($name in $details.Keys) {if ($details[$name].Installed) {$all[$name]=$true}}
    Assert-ScanContinue
    $homePackage = (Invoke-TV 'cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME' -AllowFailure).Out
    if ($homePackage -notmatch '(?m)^\s*([A-Za-z0-9_.]+)/[A-Za-z0-9_.$]+\s*$') {
        # Fire OS 5 does not have cmd package; the stock Fire TV home remains hard protected.
        $homePackage = 'com.amazon.tv.launcher'
    } else { $homePackage=$Matches[1] }
    $homeCandidates=@{ $homePackage=$true }
    Assert-ScanContinue
    $homeQuery=(Invoke-TV 'cmd package query-activities --brief -a android.intent.action.MAIN -c android.intent.category.HOME' -AllowFailure).Out
    foreach ($line in ($homeQuery -split "`n")) {
        if ($line.Trim() -match '^([A-Za-z0-9_.]+)/[A-Za-z0-9_.$]+$') { $homeCandidates[$Matches[1]]=$true }
    }
    Assert-ScanContinue
    $accessibility=Get-ActiveAccessibilityPackages
    if (Get-Command Find-InstalledFreeview -ErrorAction SilentlyContinue) {
        $nameContext=[pscustomobject]@{Identity=$identity;HomeCandidates=@($homeCandidates.Keys);Rows=@(foreach ($name in $all.Keys) {[pscustomobject]@{Package=$name;Metadata=$details[$name];Label=$name;StateLabel=$(if ($details[$name]) {Get-StateLabel $details[$name].State} else {'Unreadable'})}})}
        $null=Find-InstalledFreeview $nameContext
        Assert-ScanContinue;Set-TidyProgress 'ReadingAppDetails'
    }
    $rows = @()
    foreach ($package in @($all.Keys | Sort-Object)) {
        $meta = $details[$package]
        $decision = Get-PackageDecision $package $meta ($third.ContainsKey($package)) ($homeCandidates.ContainsKey($package)) ($accessibility.ContainsKey($package)) $identity
        $state = if ($meta) { $meta.State } else { -1 }
        # Cross-check independently, rather than trusting a partial dumpsys response.
        if ($meta -and (($state -in @(2,3)) -ne $disabled.ContainsKey($package))) {
            $decision.CanChange=$false; $decision.Decision='Protected'
            $decision.Description='The two package state reads disagree. Scan again. ' + $decision.Description
        }
        $stateLabel=Get-StateLabel $state
        $protectedContext=[bool]((Get-HardProtection $package) -or $homeCandidates.ContainsKey($package) -or $accessibility.ContainsKey($package) -or $decision.Decision -eq 'Protected')
        $canUninstall=if (Get-Command Get-UninstallEligibility -ErrorAction SilentlyContinue) {Get-UninstallEligibility $meta $protectedContext} else {$false}
        $installType=if (-not $meta -or -not $meta.DetailsRead) {'Unknown'} elseif ($meta.Flags -match '\b(SYSTEM|UPDATED_SYSTEM_APP)\b') {'System app'} else {'User app'}
        $trialEligible=($decision.CanChange -and $state -in @(0,1) -and $meta.HiddenRead -and -not $meta.Hidden -and -not ($meta.SuspendedRead -and $meta.Suspended))
        if ($meta -and $meta.HiddenRead -and $meta.Hidden) { $stateLabel='Hidden for user 0';$decision.CanChange=$false }
        elseif ($method -eq 'Hide' -and $decision.CanChange -and ($capability.State -eq 'Denied' -or -not $meta.HiddenRead)) {
            $decision.CanChange=$false;$decision.Decision='Unavailable'
            $decision.Description=$(if ($capability.State -eq 'Denied') {'The shell permission needed for legacy hiding is not granted. '} else {'The original hidden flag could not be read. '}) + $decision.Description
        }
        elseif ($decision.CanChange -and $state -in @(0,1) -and $refusals.ContainsKey($package)) {
            $decision.CanChange=$false;$decision.Decision='Unavailable'
            $what=if ($method -eq 'Hide') {'hiding'} else {'disabling'}
            $decision.Description="A saved $what attempt on this same TV and firmware was refused. Recheck refused apps permits an explicit new review. " + $decision.Description
        }
        $requestedVisible=$false
        if (Get-Command Get-RequestedAppRole -ErrorAction SilentlyContinue) {$requestedVisible=($null -ne (Get-RequestedAppRole $package $identity))}
        if (Get-Command Get-InstalledFreeviewDisplayName -ErrorAction SilentlyContinue) {
            $requestedVisible=($requestedVisible -or [bool](Get-InstalledFreeviewDisplayName $package $identity))
        }
        $rows += [pscustomobject]@{
            Package=$package; Label=$decision.Label; Category=$decision.Category; Decision=$decision.Decision
            Description=$decision.Description; Sources=$decision.Sources; Suggested=$decision.Suggested
            CanChange=$decision.CanChange; State=$state; StateLabel=$stateLabel;KnownRefused=$refusals.ContainsKey($package)
            CanUninstall=[bool]$canUninstall;InstallType=$installType;Version=$(if ($meta) {$meta.Version} else {''})
            HiddenRead=($null -ne $meta -and $meta.HiddenRead);Hidden=($null -ne $meta -and $meta.Hidden)
            Checked=$false; ThirdParty=($third.ContainsKey($package) -or $installType -eq 'User app');TrialEligible=[bool]$trialEligible;RequestedVisible=[bool]$requestedVisible
        }
    }
    Assert-ScanContinue
    Set-TidyProgress 'CheckingStorage'
    $memory = (Invoke-TV 'cat /proc/meminfo' -AllowFailure).Out
    Assert-ScanContinue
    $storage = Get-DataStorage
    Assert-ScanContinue
    $identityAfter = Get-DeviceIdentity
    if ($identity.Id -ne $identityAfter.Id -or $identity.Fingerprint -ne $identityAfter.Fingerprint) {
        throw 'The device changed during the scan. Scan again.'
    }
    Assert-ScanContinue
    Write-TidyLog ("Read {0} installed apps." -f $rows.Count)
    foreach ($app in @($rows | Where-Object RequestedVisible)) {
        $result=if ($app.Hidden -or $app.State -in @(2,3,4)) {'Off; hidden while Hide disabled is ticked.'} elseif ($app.CanChange) {'Ready to review.'} else {$app.Description}
        Write-TidyLog ($app.Label+': '+$app.Package+' | '+$app.StateLabel+' | '+$result)
    }
    if ($method -eq 'Hide') { Write-TidyLog ('API 22 app method: legacy hiding trial. ' + $capability.Description) }
    if ($refusals.Count) {Write-TidyLog "$($refusals.Count) recorded $($method.ToLowerInvariant()) refusal(s) excluded for this TV and firmware. Use Recheck refused apps only for an explicit retry."}
    [pscustomobject]@{ Identity=$identity; Rows=$rows; Home=$homePackage; HomeCandidates=@($homeCandidates.Keys); AccessibilityPackages=@($accessibility.Keys); Memory=$memory; Storage=$storage; PackageMethod=$method;HideCapability=$capability;RetryHideRefusals=[bool]$RetryHideRefusals;RetryPackageRefusals=[bool]$RetryHideRefusals;KnownHideRefusals=$(if ($method -eq 'Hide') {$refusals.Count} else {0});KnownPackageRefusals=$refusals.Count;ScannedAt=[DateTime]::UtcNow.ToString('o') }
}

function Get-KnownHideRefusals($Identity,[string]$Root) {
    return Get-KnownPackageRefusals $Identity 'Hide' $Root
}

function Get-KnownPackageRefusals($Identity,[ValidateSet('Hide','Disable')][string]$Method,[string]$Root) {
    $refused=@{}
    if (-not $Root) { return $refused }
    $folder=Join-Path $Root $Identity.Id.Substring(0,16)
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) { return $refused }
    $records=New-Object 'System.Collections.Generic.List[object]'
    foreach ($file in @(Get-ChildItem -LiteralPath $folder -Filter changes.json -Recurse -File)) {
        try {
            $record=Read-UndoJournal $file.FullName
            if ($record.Identity.Id -ceq $Identity.Id -and $record.Identity.Fingerprint -ceq $Identity.Fingerprint) { $records.Add($record) }
        } catch { Write-TidyLog 'An unreadable old record was excluded from refusal history. It was left untouched.' }
    }
    $seen=@{}
    foreach ($record in @($records | Sort-Object CreatedUtc -Descending)) {
        foreach ($op in $record.Operations) {
            # Hiding/disabling use different permissions. Keep their histories separate.
            $kind=if ($Method -eq 'Hide') {'HiddenPackage'} else {'Package'}
            $sameMethod=($op.Kind -eq $kind -or ($Method -eq 'Disable' -and $op.Kind -ceq 'ExperimentalPackage' -and $op.Method -ceq 'DisableUser'))
            if (-not $sameMethod -or $op.Status -notin @('Done','Refused','Unconfirmed','Attempting') -or $seen.ContainsKey($op.Name)) { continue }
            $seen[$op.Name]=$true
            if ($op.Status -eq 'Refused') { $refused[$op.Name]=$true }
        }
    }
    return $refused
}

function Get-ConcisePackageRefusal([string]$Message) {
    if ($Message -match '(?i)Cannot disable a protected package') {return 'Fire OS protects this package on this build. It stays on; the next normal scan excludes another attempt.'}
    if ($Message -match '(?i)(SecurityException|Permission Denial|permission denied|not granted|MANAGE_USERS)') {return 'Fire OS refused the required permission. The app stays unchanged; no bypass is attempted.'}
    if ($Message -match '(?i)new hidden state:\s*false') {return 'The hide was not applied: hidden=false. The app remains visible on this firmware. A permission grant or a hide that worked for another app does not prove this package can be hidden.'}
    if ($Message -match '(?i)(unknown command|unknown option|invalid option|usage:|not found)') {return 'This firmware refused the package command. The original app state was retained.'}
    return 'Fire OS retained the original app state. Details are kept in the saved change record.'
}

function Format-PackageRefusalReply([string]$Package,[string]$Message) {
    Assert-PackageName $Package
    $body=(@($Message -split "`r?`n" | Where-Object {$_.Trim() -and $_ -notmatch '^\s*at\s'} | Select-Object -First 4) -join "`r`n").Trim()
    if (-not $body) {$body='No textual reply was returned; live state verification found no change.'}
    if ($body.Length -gt 1600) {$body=$body.Substring(0,1600)+' [truncated; full reply remains in Undo]'}
    return ('Package refusal reply ['+$Package+']:'+"`r`n"+$body)
}

function Get-HideFailureScope([string]$Message) {
    if ($Message -match '(?i)(MANAGE_USERS|INTERACT_ACROSS_USERS)' -and $Message -match '(?i)(SecurityException|Permission Denial|permission denied|Neither user|not granted)') { return 'Permission' }
    if ($Message -match '(?i)(unknown command|unknown option|invalid option|usage:|pm: not found|can.t find service)') { return 'Unsupported' }
    return 'Package'
}

function ConvertFrom-HidePermissionDump([string]$Text) {
    $state='Unknown'
    # A requested permission is not a grant. Only explicit grant sections/entries count.
    if ($Text -match 'Package \[com\.android\.shell\]') {
        $explicit=[regex]::Matches($Text,'(?m)^\s*android\.permission\.MANAGE_USERS:\s*granted=(true|false)\b')
        if ($explicit.Count -eq 1) { $state=if ($explicit[0].Groups[1].Value -eq 'true') {'Granted'} else {'Denied'} }
        elseif ($explicit.Count -eq 0) {
            $lines=@($Text.Replace("`r",'') -split "`n");$readable=$false;$granted=$false
            for ($i=0;$i -lt $lines.Count;$i++) {
                if ($lines[$i] -notmatch '^([ \t]*)grantedPermissions:[ \t]*$') { continue }
                $indent=$Matches[1].Length
                for ($j=$i+1;$j -lt $lines.Count;$j++) {
                    if (-not $lines[$j].Trim()) { continue }
                    $space=[regex]::Match($lines[$j],'^[ \t]*').Length
                    if ($space -le $indent) { break }
                    $value=$lines[$j].Trim()
                    if ($value -match '^[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)+$') {
                        $readable=$true
                        if ($value -ceq 'android.permission.MANAGE_USERS') { $granted=$true }
                    }
                }
            }
            if ($granted) { $state='Granted' } elseif ($readable) { $state='Denied' }
        }
    }
    $description=switch ($state) {
        'Granted' {'MANAGE_USERS is reported granted. This does not prove Fire OS permits hiding; each result is checked.'}
        'Denied' {'MANAGE_USERS is reported not granted. Legacy hiding is unavailable; no permission grant is attempted.'}
        default {'The hiding permission could not be established. Each app is checked; a shared permission or command error stops later hides. No permission grant is attempted.'}
    }
    return [pscustomobject]@{State=$state;Description=$description}
}

function Get-LegacyHideCapability {
    $result=Invoke-TV 'dumpsys package com.android.shell' -AllowFailure
    if ($result.Code -ne 0) { return ConvertFrom-HidePermissionDump '' }
    return ConvertFrom-HidePermissionDump $result.Out
}

function Assert-HiddenOperation($Operation) {
    Assert-PackageName $Operation.Name
    if ($Operation.Before -isnot [bool] -or $Operation.After -isnot [bool] -or $Operation.Before -ne $false -or $Operation.After -ne $true -or ($Operation.EnabledBefore -isnot [int] -and $Operation.EnabledBefore -isnot [long]) -or $Operation.EnabledBefore -notin @(0,1)) { throw 'Invalid or edited hiding operation.' }
}

function Restore-HiddenState($Operation) {
    Assert-HiddenOperation $Operation
    $meta=Get-LivePackageMetadata $Operation.Name
    if (-not $meta.HiddenRead -or $meta.State -ne $Operation.EnabledBefore) { throw 'The app state changed outside this hiding record. Left for review.' }
    if (-not $meta.Hidden) { return }
    Assert-TidyWriteContinue
    $result=Invoke-TV "pm unhide --user 0 $($Operation.Name)" -AllowFailure
    $after=Get-LivePackageMetadata $Operation.Name
    if (-not $after.HiddenRead -or $after.Hidden -or $after.State -ne $Operation.EnabledBefore) { throw "Could not restore the original visible state. $($result.Out) $($result.Error)" }
}

function Get-DataStorage {
    $result=Invoke-TV 'df -k /data' -AllowFailure
    if ($result.Code -eq 0 -and ($result.Out+' '+$result.Error) -notmatch '(?i)(No such file|unknown option|invalid option|not found|usage:|permission denied)') { return $result.Out }
    # Android 5 toolbox df treats -k as a filename. Its plain output already shows readable units.
    $fallback=Invoke-TV 'df /data' -AllowFailure
    if ($fallback.Code -ne 0 -or ($fallback.Out+' '+$fallback.Error) -match '(?i)(No such file|not found|usage:|permission denied)') { return 'Storage reading unavailable.' }
    return $fallback.Out
}

function Get-ActiveAccessibilityPackages {
    $result=Invoke-TV 'settings get secure enabled_accessibility_services'
    $value=$result.Out.Trim()
    $packages=@{}
    if (-not $value -or $value -eq 'null') { return $packages }
    foreach ($component in ($value -split ':')) {
        if ($component -notmatch '\A([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)+)/[A-Za-z0-9_.$]+\z') { throw 'Could not read active accessibility services reliably. Scan again.' }
        $packages[$Matches[1]]=$true
    }
    return $packages
}

function Write-AtomicJson([string]$Path, $Value) {
    $folder = Split-Path -Parent $Path
    $null = [IO.Directory]::CreateDirectory($folder)
    $temp = $Path + '.' + [Guid]::NewGuid().ToString('N') + '.tmp'
    try {
        $json = $Value | ConvertTo-Json -Depth 18
        $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes($json)
        $stream = [IO.File]::Open($temp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        try { $stream.Write($bytes,0,$bytes.Length); $stream.Flush($true) } finally { $stream.Dispose() }
        if ([IO.File]::Exists($Path)) { [IO.File]::Replace($temp,$Path,[NullString]::Value) }
        else { [IO.File]::Move($temp,$Path) }
    } finally { if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force } }
}

function Get-SettingRecord([string]$Name) {
    if ($Name -notin @('window_animation_scale','transition_animation_scale','animator_duration_scale','private_dns_mode','private_dns_specifier')) { throw 'Unknown setting.' }
    # Lollipop SettingsCmd supports get/put/delete, but not list. Never use list here.
    $result=Invoke-TV "settings get global $Name" -AllowFailure
    if ($result.Code -ne 0 -or ($result.Out+' '+$result.Error) -match '(?i)(exception|permission denial|permission denied|error:|invalid command|usage:|unable to run)') { throw "Could not read setting $Name. App cleanup can still be used without this option." }
    $value=$result.Out.Trim()
    if ($value -eq 'null') {
        # get returns null for absence and SQL NULL. Query the named row to distinguish them for Undo.
        $query="content query --uri content://settings/global --projection name:value --where `"name='$Name'`""
        $answer=Invoke-TV $query -AllowFailure
        $body=$answer.Out.Trim()
        if ($answer.Code -ne 0 -or ($body+' '+$answer.Error) -match '(?i)(exception|permission denial|permission denied|error:|usage:)') { throw "Could not establish whether $Name exists. This option is blocked to preserve Undo." }
        if ($body -eq 'No result found.') { $record=[pscustomobject]@{Name=$Name;Exists=$false;Value=''} }
        else { throw "The setting $Name has an ambiguous null value. This option is blocked to preserve Undo." }
    } else {
        # Empty stdout is ambiguous; a query confirms a genuinely stored empty DNS value.
        if ($value.Length -eq 0) {
            $answer=Invoke-TV "content query --uri content://settings/global --projection name:value --where `"name='$Name'`"" -AllowFailure
            if ($answer.Code -ne 0 -or $answer.Error -or $answer.Out.Trim() -cne "Row: 0 name=$Name, value=") { throw "Could not read setting $Name reliably." }
        }
        $record=[pscustomobject]@{Name=$Name;Exists=$true;Value=$value}
    }
    Assert-SettingRecord $record
    return $record
}

function Assert-SettingRecord($Record) {
    if ($Record.Name -notin @('window_animation_scale','transition_animation_scale','animator_duration_scale','private_dns_mode','private_dns_specifier')) { throw 'Unknown setting in undo record.' }
    if ($Record.Exists -isnot [bool]) { throw 'Invalid setting existence field.' }
    $value = [string]$Record.Value
    if ($Record.Name -like '*animation_scale' -or $Record.Name -eq 'animator_duration_scale') {
        if ($Record.Exists -and $value -notmatch '^\d{1,3}(?:\.\d{1,8})?$') { throw 'Unexpected animation value. No changes made.' }
    } elseif ($Record.Name -eq 'private_dns_mode') {
        if ($Record.Exists -and $value -notin @('','off','opportunistic','hostname')) { throw 'Unexpected DNS mode. No changes made.' }
    } elseif ($Record.Exists -and $value -notmatch '^(?:[A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)*\.?)?$') { throw 'Unexpected DNS hostname. No changes made.' }
}

function Assert-DnsModeSnapshot($Record) {
    if ($null -eq $Record -or -not $Record.PSObject.Properties['Name'] -or -not $Record.PSObject.Properties['Exists'] -or -not $Record.PSObject.Properties['Value'] -or $Record.Name -cne 'private_dns_mode' -or $Record.Value -isnot [string]) {throw 'The reviewed DNS mode record is invalid.'}
    Assert-SettingRecord $Record
    if (-not $Record.Exists -and $Record.Value -cne '') {throw 'An absent DNS mode cannot have a saved value.'}
}
function Assert-ExpectedDnsMode($Expected) {
    Assert-DnsModeSnapshot $Expected
    $now=Get-SettingRecord 'private_dns_mode'
    if ($now.Exists -ne $Expected.Exists -or $now.Value -cne $Expected.Value) {
        throw 'The DNS mode changed after review. The hostname was left alone. Check Private DNS before trying again.'
    }
}

function Set-SettingRecord($Record,[string]$ExpectedDnsHost='',$ExpectedDnsMode=$null) {
    Assert-SettingRecord $Record
    if ($Record.Name -ceq 'private_dns_mode') {
        $strict=($Record.Exists -and $Record.Value -ceq 'hostname')
        if (-not $ExpectedDnsHost -and $Record.PSObject.Properties['ExpectedDnsHost']) {$ExpectedDnsHost=$Record.ExpectedDnsHost}
        if ($strict -or $ExpectedDnsHost) {
            $provider=Get-SettingRecord 'private_dns_specifier'
            if ($strict -and (-not $provider.Exists -or -not $provider.Value)) {throw 'Strict Private DNS cannot be turned on with no DNS hostname stored.'}
            if ($strict -and (Test-MullvadPublicDnsHost $provider.Value)) {Assert-MullvadDnsAvailable}
            if ($ExpectedDnsHost -and $provider.Value -cne $ExpectedDnsHost) {
                throw 'The DNS hostname changed after review. The DNS mode was left alone. Check the current provider before trying again.'
            }
        }
    }
    if ($Record.Name -ceq 'private_dns_specifier') {
        if ($null -eq $ExpectedDnsMode -and $Record.PSObject.Properties['ExpectedDnsMode']) {$ExpectedDnsMode=$Record.ExpectedDnsMode}
        if ($null -ne $ExpectedDnsMode) {Assert-ExpectedDnsMode $ExpectedDnsMode}
        if ($Record.Exists -and (Test-MullvadPublicDnsHost $Record.Value) -and (Get-SettingRecord 'private_dns_mode').Value -ceq 'hostname') {Assert-MullvadDnsAvailable}
    }
    Assert-TidyWriteContinue
    if (-not $Record.Exists) { $result = Invoke-TV "settings delete global $($Record.Name)" -AllowFailure }
    else {
        $quoted = "'" + [string]$Record.Value + "'" # Only the validated characters above can reach here.
        $result = Invoke-TV "settings put global $($Record.Name) $quoted" -AllowFailure
    }
    if ($result.Code -ne 0 -or ($result.Out + $result.Error) -match '(?i)(SecurityException|permission denial|error:|exception)') { throw "Setting change was refused: $($result.Out) $($result.Error)" }
    $read = Get-SettingRecord $Record.Name
    if ($read.Exists -ne $Record.Exists -or ($Record.Exists -and $read.Value -cne $Record.Value)) { throw "Read-back failed for $($Record.Name)." }
}

function Get-LivePackageMetadata([string]$Package) {
    Assert-PackageName $Package
    $dump = (Invoke-TV "dumpsys package $Package").Out
    try {$parsed=ConvertFrom-PackageDump $dump}
    catch {
        Write-TidyLog ('App-specific package state for '+$Package+' was unreadable: '+$_.Exception.Message+' Reading the full live package inventory once. This fallback only reads state.')
        $identity=Get-DeviceIdentity
        $full=Invoke-TV 'dumpsys package' -TimeoutSeconds 90 -AllowFailure
        Assert-ExpectedDeviceIdentity $identity
        if ($full.Code -ne 0 -or $full.Error) {throw 'Could not read the full package inventory. No guessed app state will be used.'}
        $parsed=ConvertFrom-PackageDump $full.Out
        if (-not $parsed.ContainsKey('android') -or -not $parsed['android'].Installed) {throw 'The full package inventory is incomplete. No guessed app state will be used.'}
    }
    if (-not $parsed.ContainsKey($Package) -or $parsed[$Package].State -lt 0 -or -not $parsed[$Package].Installed) { throw "Cannot read the current state of $Package." }
    return $parsed[$Package]
}

function Get-LivePackageState([string]$Package) {
    return (Get-LivePackageMetadata $Package).State
}

function Restore-PackageState([string]$Package, [int]$State) {
    Assert-PackageName $Package
    Assert-TidyWriteContinue
    $verb = switch ($State) { 0 {'default-state'} 1 {'enable'} 2 {'disable'} 3 {'disable-user'} 4 {'disable-until-used'} default {throw 'Invalid app state.'} }
    $result = Invoke-TV "pm $verb --user 0 $Package" -AllowFailure
    $after = Get-LivePackageState $Package
    if ($after -ne $State) { throw "Could not restore $Package to state $State. $($result.Out) $($result.Error)" }
}

# Recognise retired settings and Undo records without offering a new installation.
# https://github.com/mullvad/dns-blocklists confirms the public service has closed.
$script:RetiredMullvadDns=[pscustomobject]@{Id='mullvad';Label='Mullvad - Base (retired)';HostName='base.dns.mullvad.net'}
function Assert-MullvadDnsAvailable {
    throw 'Mullvad public encrypted DNS ended on 2 November 2026. No new Mullvad setting was sent. Choose another provider or use Turn off in Ad blocking.'
}
function Test-MullvadPublicDnsHost([string]$HostName) {
    $value=$HostName.TrimEnd('.').ToLowerInvariant()
    return ($value -ceq 'dns.mullvad.net' -or $value.EndsWith('.dns.mullvad.net',[StringComparison]::Ordinal))
}
function Get-MullvadDnsNotice([string]$HostName) {
    if (-not (Test-MullvadPublicDnsHost $HostName)) {return ''}
    return 'Mullvad public encrypted DNS ended on 2 November 2026. Choose a different provider or use Turn off to start DNS recovery.'
}

# Public filtering presets. These are DNS-over-TLS hostnames, not DoH URLs.
$script:PublicDnsProviders=@(
    [pscustomobject]@{Id='controld';Label='Control D - Ads & Tracking';HostName='p2.freedns.controld.com';Summary='Free public preset for malware, ads and trackers. No account required. Public presets do not support your own domain exceptions.';Page='https://docs.controld.com/docs/free-dns'},
    [pscustomobject]@{Id='dns4eu';Label='DNS4EU - Protective + ad blocking';HostName='noads.joindns4.eu';Summary='Free public European resolver for security threats, advertising and tracking domains. Some apps can reject ad blocking.';Page='https://joindns4.eu/for-public'},
    [pscustomobject]@{Id='dnsforge';Label='dnsforge - Normal';HostName='dnsforge.de';Summary='Public German resolver with balanced ads, trackers and malware lists. This is Normal, without the extra Clean or Hard filters.';Page='https://dnsforge.de/'},
    [pscustomobject]@{Id='libredns';Label='LibreDNS - No ads';HostName='noads.libredns.gr';Summary='Public LibreOps resolver using a community list for advertising and tracking domains. No account required.';Page='https://libredns.gr/'},
    [pscustomobject]@{Id='adguard';Label='AdGuard - Default';HostName='dns.adguard-dns.com';Summary='Public ads and trackers preset. Some streaming apps may not work with filtering enabled.';Page='https://adguard-dns.io/en/public-dns.html'}
)
function Get-PublicDnsProvider([string]$Id,[switch]$IncludeRetired) {
    if ($Id -ceq $script:RetiredMullvadDns.Id) {
        if ($IncludeRetired) {return $script:RetiredMullvadDns}
        Assert-MullvadDnsAvailable
    }
    $found=@($script:PublicDnsProviders | Where-Object Id -CEQ $Id)
    if ($found.Count -ne 1) {throw 'Choose a public DNS provider from the list. No DNS change was sent.'}
    return $found[0]
}
function Find-PublicDnsProvider([string]$HostName,[switch]$IncludeRetired) {
    $name=$HostName.TrimEnd('.').ToLowerInvariant()
    if ($IncludeRetired -and $name -ceq $script:RetiredMullvadDns.HostName) {return $script:RetiredMullvadDns}
    $found=@($script:PublicDnsProviders | Where-Object HostName -CEQ $name)
    if ($found.Count -eq 1) {return $found[0]};return $null
}
function Assert-PublicDnsProviderAvailable($Provider) {
    $known=Get-PublicDnsProvider $Provider.Id
    if ($known.HostName -cne $Provider.HostName) {throw 'The selected DNS provider does not match its fixed hostname.'}
}
function Test-PublicDnsOperation($Operation) {
    return ($Operation.Kind -ceq 'Setting' -and ($Operation.Name -ceq 'private_dns_specifier' -or ($Operation.Name -ceq 'private_dns_mode' -and $Operation.After.Value -ceq 'hostname')))
}
function Assert-ProposedDnsOperations($Operations) {
    $dns=@($Operations | Where-Object {$_.Kind -ceq 'Setting' -and $_.Name -like 'private_dns*'})
    $hostOps=@($dns | Where-Object Name -CEQ 'private_dns_specifier')
    $strict=@($dns | Where-Object {$_.Name -ceq 'private_dns_mode' -and $_.After.Value -ceq 'hostname'})
    if ($hostOps.Count -gt 1 -or $strict.Count -gt 1) {throw 'Duplicate DNS setup fields.'}
    if ($hostOps.Count) {
        $after=$hostOps[0].After
        if (-not $after.PSObject.Properties['ExpectedDnsMode']) {throw 'The reviewed DNS mode is missing. Create a fresh plan.'}
        $expectedMode=$after.ExpectedDnsMode
        Assert-ExpectedDnsMode $expectedMode
        if ($strict.Count) {
            $modeBefore=$strict[0].Before
            if ($modeBefore.Exists -ne $expectedMode.Exists -or $modeBefore.Value -cne $expectedMode.Value) {throw 'The reviewed DNS mode records disagree.'}
        } elseif (-not $expectedMode.Exists -or $expectedMode.Value -cne 'hostname') {throw 'A hostname-only plan needs an existing strict DNS mode.'}
    }
    if ($hostOps.Count -or $strict.Count) {
        $name=if ($hostOps.Count) {$hostOps[0].After.Value} else {(Get-SettingRecord 'private_dns_specifier').Value}
        if ($strict.Count -and (-not $strict[0].After.PSObject.Properties['ExpectedDnsHost'] -or $strict[0].After.ExpectedDnsHost -cne $name)) {
            throw 'The DNS hostname differs from the reviewed provider. Review DNS again before enabling strict mode.'
        }
        $provider=Find-PublicDnsProvider $name
        if ($null -eq $provider -or $provider.HostName -cne $name) {throw 'This new DNS setup is not one of the reviewed public presets.'}
        Assert-PublicDnsProviderAvailable $provider
    }
}

function New-ChangePlan {
    param($Scan, [string[]]$Packages, [switch]$HalfAnimations, [Alias('AdGuardDns')][switch]$MullvadDns,[string]$DnsProviderId='')
    $byName = @{}; foreach ($row in $Scan.Rows) { $byName[$row.Package] = $row }
    $method=if ($Scan.PSObject.Properties['PackageMethod']) {$Scan.PackageMethod} else {'Disable'}
    if ($method -notin @('Hide','Disable') -or ($method -eq 'Hide' -and $Scan.Identity.SDK -ne 22)) { throw 'Invalid app-change method.' }
    $operations = New-Object 'System.Collections.Generic.List[object]'
    $selection=@($Packages | Select-Object -Unique)
    if ($method -eq 'Hide') {
        # Keep selection order within each group, but try user apps before system packages.
        $ordered=New-Object 'System.Collections.Generic.List[object]';$index=0
        foreach ($name in $selection) {
            $priority=if ($byName.ContainsKey($name) -and $byName[$name].ThirdParty) {0} else {1}
            $ordered.Add([pscustomobject]@{Name=$name;Priority=$priority;Index=$index});$index++
        }
        $selection=@($ordered | Sort-Object Priority,Index | ForEach-Object {$_.Name})
    }
    foreach ($package in $selection) {
        Assert-PackageName $package
        if (-not $byName.ContainsKey($package) -or -not $byName[$package].CanChange -or (Get-HardProtection $package)) {
            throw "Blocked app in selection: $package. Scan again."
        }
        $row = $byName[$package]
        if ($row.State -in @(2,3,4)) { continue }
        if ($row.State -notin @(0,1)) { throw 'Unreadable original app state.' }
        if ($row.PSObject.Properties['Hidden'] -and $row.Hidden) { continue }
        if ($method -eq 'Hide') {
            if (-not $row.HiddenRead -or $Scan.HideCapability.State -eq 'Denied') { throw 'The original hidden state or hiding permission does not allow this trial.' }
            $operations.Add([pscustomobject]@{ Kind='HiddenPackage';Name=$package;Label=$row.Label;Before=$false;After=$true;EnabledBefore=[int]$row.State;Status='Pending';UndoStatus='';Error='' })
        } else { $operations.Add([pscustomobject]@{ Kind='Package'; Name=$package; Label=$row.Label; Before=$row.State; After=3; Status='Pending'; UndoStatus=''; Error='' }) }
    }
    if ($HalfAnimations) {
        foreach ($name in @('window_animation_scale','transition_animation_scale','animator_duration_scale')) {
            $before = Get-SettingRecord $name
            $after = [pscustomobject]@{ Name=$name; Exists=$true; Value='0.5' }
            if (-not $before.Exists -or $before.Value -cne $after.Value) {
                $operations.Add([pscustomobject]@{ Kind='Setting'; Name=$name; Label="Shorter animations (0.5x): $name"; Before=$before; After=$after; Status='Pending'; UndoStatus=''; Error='' })
            }
        }
    }
    if ($MullvadDns -and $DnsProviderId) {throw 'Choose one DNS provider per review.'}
    if ($MullvadDns -or $DnsProviderId) {
        $provider=Get-PublicDnsProvider $(if ($DnsProviderId) {$DnsProviderId} else {'mullvad'})
        Assert-PublicDnsProviderAvailable $provider
        if ($Scan.Identity.SDK -lt 28) { throw 'Private DNS needs Android 9 or newer. Use the router guidance instead.' }
        $beforeMode=Get-SettingRecord 'private_dns_mode'
        foreach ($item in @(@('private_dns_specifier',$provider.HostName),@('private_dns_mode','hostname'))) {
            $before=if ($item[0] -ceq 'private_dns_mode') {$beforeMode} else {Get-SettingRecord 'private_dns_specifier'}
            $after=[pscustomobject]@{Name=$item[0];Exists=$true;Value=$item[1]}
            if ($item[0] -ceq 'private_dns_mode') {
                $after | Add-Member -NotePropertyName ExpectedDnsHost -NotePropertyValue $provider.HostName
            } else {
                $after | Add-Member -NotePropertyName ExpectedDnsMode -NotePropertyValue $beforeMode
            }
            if (-not $before.Exists -or $before.Value -cne $after.Value) {
                $operations.Add([pscustomobject]@{ Kind='Setting'; Name=$item[0]; Label="$($provider.Label): $($item[0])"; Before=$before; After=$after; Status='Pending'; UndoStatus=''; Error='' })
            }
        }
    }
    return ,$operations.ToArray()
}

function Save-Journal([string]$Path, $Journal) { Write-AtomicJson $Path $Journal }

function New-ReviewPlan {
    param($Scan,[string[]]$Packages,[switch]$HalfAnimations,[Alias('AdGuardDns')][switch]$MullvadDns,[string]$DnsProviderId='')
    $operations=New-Object 'System.Collections.Generic.List[object]'
    foreach ($op in (New-ChangePlan $Scan $Packages)) { $operations.Add($op) }
    $skipped=New-Object 'System.Collections.Generic.List[string]'
    if ($HalfAnimations) {
        try { foreach ($op in (New-ChangePlan $Scan @() -HalfAnimations)) { $operations.Add($op) } }
        catch { $skipped.Add('Animation option skipped: ' + $_.Exception.Message) }
    }
    if ($MullvadDns -or $DnsProviderId) {
        try { foreach ($op in (New-ChangePlan $Scan @() -MullvadDns:$MullvadDns -DnsProviderId $DnsProviderId)) { $operations.Add($op) } }
        catch { $skipped.Add('Private DNS option skipped: ' + $_.Exception.Message) }
    }
    return [pscustomobject]@{Operations=@($operations.ToArray());SkippedSettings=@($skipped.ToArray())}
}

function Invoke-ChangePlan {
    param($Scan, [object[]]$Operations, [string]$BackupRoot,[switch]$RequireLocalVpn)
    Assert-DeviceReady
    $identity = Get-DeviceIdentity
    if ($identity.Id -ne $Scan.Identity.Id -or $identity.Fingerprint -ne $Scan.Identity.Fingerprint) { throw 'The selected TV or firmware changed. Scan again.' }
    if ($Operations.Count -eq 0) { throw 'There are no new changes to apply.' }
    $scanRows=@{}; foreach ($row in $Scan.Rows) { $scanRows[$row.Package]=$row }
    $operationNames=@{}
    foreach ($operation in $Operations) {
        if ($null -eq $operation -or $operation -is [array]) {throw 'Invalid nested app plan. Read the TV and create a fresh review.'}
        $unique="$($operation.Kind):$($operation.Name)"
        if ($operationNames.ContainsKey($unique)) { throw 'Duplicate proposed change.' }
        $operationNames[$unique]=$true
        if ($operation.Status -ne 'Pending') { throw 'An old plan cannot be applied again. Scan and create a new plan.' }
        if ($operation.Kind -in @('Package','HiddenPackage')) {
            Assert-PackageName $operation.Name
            if (-not $scanRows.ContainsKey($operation.Name) -or -not $scanRows[$operation.Name].CanChange -or (Get-HardProtection $operation.Name)) { throw 'A proposed app change is not allowed.' }
            if ($operation.Kind -eq 'HiddenPackage') {
                Assert-HiddenOperation $operation
                if ($identity.SDK -ne 22 -or $Scan.PackageMethod -ne 'Hide' -or $Scan.HideCapability.State -eq 'Denied' -or -not $scanRows[$operation.Name].HiddenRead -or $scanRows[$operation.Name].Hidden -or $scanRows[$operation.Name].State -ne $operation.EnabledBefore) { throw 'A proposed legacy hiding change is not allowed.' }
            } elseif ($operation.Before -notin @(0,1) -or $operation.After -ne 3 -or ($Scan.PSObject.Properties['PackageMethod'] -and $Scan.PackageMethod -ne 'Disable')) { throw 'Invalid package-state plan.' }
        } elseif ($operation.Kind -eq 'Setting') {
            Assert-SettingRecord $operation.Before; Assert-SettingRecord $operation.After
            $expected=switch ($operation.Name) { 'private_dns_mode' {if ($operation.After.Value -ceq 'off') {'off'} else {'hostname'}} 'private_dns_specifier' {if ($null -eq (Find-PublicDnsProvider $operation.After.Value)) {throw 'Unknown proposed DNS provider.'};$operation.After.Value} 'window_animation_scale' {'0.5'} 'transition_animation_scale' {'0.5'} 'animator_duration_scale' {'0.5'} default {throw 'Unknown proposed setting.'} }
            if ($operation.Before.Name -ne $operation.Name -or $operation.After.Name -ne $operation.Name -or -not $operation.After.Exists -or $operation.After.Value -cne $expected) { throw 'A proposed setting change is not allowed.' }
            if ($operation.Name -like 'private_dns*' -and $identity.SDK -lt 28) { throw 'Private DNS is unsupported on this Android version.' }
        } elseif ($operation.Kind -eq 'Permission') {
            Assert-HomeOnFirePermissionOperation $operation
            if ($identity.SDK -notin @(28,29,30)) { throw 'Home on Fire permission setup is offered only for documented Fire OS 7/8 builds.' }
        } else { throw 'Unknown proposed change.' }
    }
    Assert-ProposedDnsOperations $Operations
    if (@($Operations | Where-Object {Test-PublicDnsOperation $_}).Count) {Assert-PublicDnsVpnClear $identity}
    if ($RequireLocalVpn) {
        if ($Operations.Count -ne 1 -or $Operations[0].Kind -cne 'Setting' -or $Operations[0].Name -cne 'private_dns_mode' -or $Operations[0].After.Value -cne 'off') {throw 'The local VPN check applies only to the reviewed DNS-off change.'}
        if ((Get-LocalFilterVpnState $identity) -cne 'Local VPN connected') {throw 'The local VPN is no longer connected. Private DNS was not changed.'}
    }
    $run = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss') + '-' + [Guid]::NewGuid().ToString('N').Substring(0,8)
    $folder = Join-Path (Join-Path $BackupRoot $identity.Id.Substring(0,16)) $run
    $path = Join-Path $folder 'changes.json'
    $journal = [pscustomobject]@{ Schema=3; AppVersion=$script:AppVersion; CreatedUtc=[DateTime]::UtcNow.ToString('o'); Identity=$identity; Operations=$Operations; Finished=$false }
    # Both records have to reach disk before the first mutation.
    Write-AtomicJson (Join-Path $folder 'before.json') $Scan
    Save-Journal $path $journal
    Write-TidyLog "Undo record saved: $folder"
    $hideStopReason=''
    try {
        foreach ($operation in $journal.Operations) {
            Update-TidyUI
            if ($script:CancelRequested) { Write-TidyLog 'Stopped before the next change. Earlier changes can be undone.'; break }
            if ($operation.Kind -eq 'HiddenPackage' -and $hideStopReason) {
                $operation.Status='Skipped';$operation.Error='No command sent: ' + $hideStopReason
                Save-Journal $path $journal
                continue
            }
            Assert-DeviceReady
            if ($operation.Kind -in @('Package','HiddenPackage')) {
                $metadata=Get-LivePackageMetadata $operation.Name
                $row=$scanRows[$operation.Name]
                $liveAccess=Get-ActiveAccessibilityPackages
                $homeProtected=($Scan.Home -eq $operation.Name)
                if ($Scan.PSObject.Properties['HomeCandidates']) { $homeProtected=($homeProtected -or $operation.Name -in $Scan.HomeCandidates) }
                $decision=Get-PackageDecision $operation.Name $metadata $row.ThirdParty $homeProtected ($liveAccess.ContainsKey($operation.Name)) $identity
                if (-not $decision.CanChange) { throw "The live safety checks now protect $($operation.Name). Scan again." }
                if ($operation.Kind -eq 'HiddenPackage') {
                    if (-not $metadata.HiddenRead -or $metadata.Hidden -ne $operation.Before -or $metadata.State -ne $operation.EnabledBefore) { throw 'The hidden or enabled state changed since the scan. Scan again.' }
                } elseif ($metadata.State -ne $operation.Before) { throw "The state of $($operation.Name) changed since the scan. Scan again." }
            } elseif ($operation.Kind -eq 'Permission') {
                if ((Get-HomeOnFirePermission) -ne $operation.Before) { throw 'The Home on Fire permission changed since review. Create a fresh plan.' }
            } else {
                if (Test-PublicDnsOperation $operation) {Assert-PublicDnsVpnClear $identity}
                if ($RequireLocalVpn -and (Get-LocalFilterVpnState $identity) -cne 'Local VPN connected') {throw 'The local VPN is no longer connected. Private DNS was not changed.'}
                $current = Get-SettingRecord $operation.Name
                if ($current.Exists -ne $operation.Before.Exists -or $current.Value -cne $operation.Before.Value) { throw "The setting $($operation.Name) changed since the plan. Scan again." }
            }
            Assert-ExpectedDeviceIdentity $identity
            Update-TidyUI
            if ($script:CancelRequested) {Write-TidyLog 'Stopped before the reviewed command began. No further change was sent.';break}
            $operation.Status='Attempting'; Save-Journal $path $journal
            $action=if ($operation.Kind -eq 'HiddenPackage') {'Hiding (trial)'} elseif ($operation.Kind -eq 'Package') {'Disabling'} else {'Changing'}
            Write-TidyLog "${action}: $($operation.Label) [$($operation.Name)]"
            try {
                if ($operation.Kind -eq 'Package') {
                    $result = Invoke-TV "pm disable-user --user 0 $($operation.Name)" -AllowFailure
                    $after = Get-LivePackageState $operation.Name
                    Assert-ExpectedDeviceIdentity $identity
                    if ($after -eq $operation.Before) {
                        $operation.Status='Refused'
                        $operation.Error="Fire OS kept the original state. $($result.Out) $($result.Error)"
                        Save-Journal $path $journal
                        Write-TidyLog ("Left unchanged: $($operation.Label). " + (Get-ConcisePackageRefusal $operation.Error))
                        Write-TidyLog (Format-PackageRefusalReply $operation.Name $operation.Error)
                        continue
                    }
                    if ($after -ne 3) { throw "Fire OS did not keep the requested state. $($result.Out) $($result.Error)" }
                } elseif ($operation.Kind -eq 'HiddenPackage') {
                    $result=Invoke-TV "pm hide --user 0 $($operation.Name)" -AllowFailure
                    $after=Get-LivePackageMetadata $operation.Name
                    Assert-ExpectedDeviceIdentity $identity
                    if (-not $after.HiddenRead -or $after.State -ne $operation.EnabledBefore) { throw 'Could not verify the original enabled state and new hidden flag after the attempt.' }
                    if ($after.Hidden -eq $operation.Before) {
                        $operation.Status='Refused';$operation.Error="Fire OS kept the app visible. $($result.Out) $($result.Error)"
                        $scope=Get-HideFailureScope ($result.Out+' '+$result.Error)
                        if ($scope -ne 'Package') { $hideStopReason='A shared hiding permission or command error stopped further hides.' }
                        Save-Journal $path $journal
                        Write-TidyLog ("Hiding refused: $($operation.Label). " + (Get-ConcisePackageRefusal $operation.Error))
                        Write-TidyLog (Format-PackageRefusalReply $operation.Name $operation.Error)
                        if ($hideStopReason) { Write-TidyLog 'Remaining hides will be skipped because the error affects the shared permission or command. Separately reviewed settings can still run.' }
                        else { Write-TidyLog 'This refusal applies to this app. Continuing with the other selected apps; each result is checked.' }
                        continue
                    }
                } elseif ($operation.Kind -eq 'Permission') { Set-HomeOnFirePermission $true }
                else { Set-SettingRecord $operation.After }
                if ($operation.Kind -notin @('Package','HiddenPackage')) {Assert-ExpectedDeviceIdentity $identity}
                $operation.Status='Done'; Write-TidyLog "Verified: $($operation.Label) [$($operation.Name)]"
            } catch {
                $operation.Status='Unconfirmed'; $operation.Error=$_.Exception.Message
                Save-Journal $path $journal
                Write-TidyLog "Stopped: $($operation.Error)"
                throw
            }
            Save-Journal $path $journal
        }
        $journal.Finished = (@($journal.Operations | Where-Object { $_.Status -notin @('Done','Refused','Skipped') }).Count -eq 0)
    } finally {
        Save-Journal $path $journal;Write-TidyLog (Format-RunSummary $journal)
        if (@($journal.Operations | Where-Object Status -NotIn @('Pending','Skipped')).Count -eq 0) {Write-TidyLog 'Stopped before the first app/settings command. The saved Undo record contains an unapplied plan; no TV change was sent.'}
    }
    if (@($journal.Operations | Where-Object { $_.Name -like 'private_dns*' -and $_.Status -eq 'Done' }).Count -gt 0) {
        Write-TidyLog 'DNS settings saved. Checking reported network activity separately; the saved values alone do not prove filtering.'
        if (Get-Command Get-NetworkDnsReport -ErrorAction SilentlyContinue) {
            try {Write-TidyLog (Get-NetworkDnsReport)} catch {Write-TidyLog 'DNS network verification is unavailable. Saved settings are recorded, but no active resolver or filtering result is claimed.'}
        }
    }
    if (@($journal.Operations | Where-Object Status -eq 'Done').Count) { Write-TidyLog 'Wait 30 seconds before restarting, then check Home, Settings, the remote and playback. Scan again to check the recorded states.' }
    return $path
}

function Format-RunSummary($Journal) {
    $disabled=@($Journal.Operations | Where-Object {$_.Kind -in @('Package','ExperimentalPackage') -and $_.Status -eq 'Done'}).Count
    $hidden=@($Journal.Operations | Where-Object {$_.Kind -eq 'HiddenPackage' -and $_.Status -eq 'Done'}).Count
    $settings=@($Journal.Operations | Where-Object {$_.Kind -eq 'Setting' -and $_.Status -eq 'Done'}).Count
    $permissions=@($Journal.Operations | Where-Object {$_.Kind -eq 'Permission' -and $_.Status -eq 'Done'}).Count
    $refused=@($Journal.Operations | Where-Object Status -eq 'Refused').Count
    $skipped=@($Journal.Operations | Where-Object Status -eq 'Skipped').Count
    $pending=@($Journal.Operations | Where-Object Status -in @('Pending','Attempting','Unconfirmed')).Count
    return "Run result: $disabled apps disabled; $hidden apps hidden; $settings settings verified; $permissions permissions changed; $refused refused; $skipped skipped; $pending pending/unconfirmed."
}

function Read-UndoJournal([string]$Path) {
    $journal = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($journal.Schema -notin @(1,2,3,4) -or $journal.Identity.Id -notmatch '^[a-f0-9]{64}$') { throw 'Invalid undo record.' }
    if ($journal.Schema -eq 4 -and (@($journal.Operations).Count -ne 1 -or $journal.Operations[0].Kind -cne 'ExperimentalPackage')) {throw 'An experimental record contains exactly one app trial.'}
    $seen=@{}
    foreach ($op in $journal.Operations) {
        if ($op.Status -notin @('Pending','Attempting','Done','Unconfirmed','Refused','Skipped') -or $op.Kind -notin @('Package','HiddenPackage','Setting','Permission','ExperimentalPackage')) { throw 'Unknown undo operation.' }
        $unique="$($op.Kind):$($op.Name)"
        if ($seen.ContainsKey($unique)) { throw 'Duplicate undo operation.' }; $seen[$unique]=$true
        if ($op.Kind -ceq 'ExperimentalPackage') {
            if ($journal.Schema -ne 4) {throw 'An experimental trial needs a version 4 change record.'}
            Assert-ExperimentalPackageOperation $op
        } elseif ($op.Kind -eq 'Package') {
            Assert-PackageName $op.Name
            # Undo only returns an app to on/default. A newer catalogue may now protect an app
            # that an older version let the owner disable; that should not block bringing it back.
            if ($op.Before -notin @(0,1) -or $op.After -ne 3) { throw 'Invalid package undo operation.' }
        } elseif ($op.Kind -eq 'HiddenPackage') {
            if ($journal.Schema -ne 3) { throw 'Hiding needs a version 3 change record.' }
            Assert-HiddenOperation $op
        } elseif ($op.Kind -eq 'Permission') {
            if ($journal.Schema -notin @(2,3)) { throw 'Permissions need a version 2 or 3 change record.' }
            Assert-HomeOnFirePermissionOperation $op
        } else {
            Assert-SettingRecord $op.Before; Assert-SettingRecord $op.After
            if ($op.Before.Name -ne $op.Name -or $op.After.Name -ne $op.Name -or -not $op.After.Exists) { throw 'Inconsistent setting undo operation.' }
            $expected = switch ($op.Name) { 'private_dns_mode' {if ($journal.Schema -eq 3 -and $op.After.Value -ceq 'off') {'off'} else {'hostname'}} 'private_dns_specifier' {if ($null -eq (Find-PublicDnsProvider $op.After.Value -IncludeRetired)) {throw 'Unknown DNS provider in restore record.'};$op.After.Value} default {'0.5'} }
            if ($op.After.Value -cne $expected) { throw 'Unexpected target setting in undo record.' }
            if ($op.Name -ceq 'private_dns_specifier' -and $op.After.PSObject.Properties['ExpectedDnsMode']) {Assert-DnsModeSnapshot $op.After.ExpectedDnsMode}
        }
    }
    return $journal
}

function Invoke-UndoJournal([string]$Path) {
    $journal = Read-UndoJournal $Path
    Assert-DeviceReady
    $identity = Get-DeviceIdentity
    if ($identity.Id -ne $journal.Identity.Id) { throw 'This undo record belongs to a different TV.' }
    if ($identity.Fingerprint -ne $journal.Identity.Fingerprint) { throw 'The firmware changed since this record. Automatic undo is blocked; use the saved app list to review the changes for the new build.' }
    $operations = @($journal.Operations); [array]::Reverse($operations)
    foreach ($op in $operations) {
        Update-TidyUI
        if ($script:CancelRequested) { break }
        if ($op.Status -in @('Pending','Refused','Skipped') -or $op.UndoStatus -eq 'Restored') { continue }
        Assert-DeviceReady
        try {
            Assert-ExpectedDeviceIdentity $identity
            if ($op.Kind -ceq 'ExperimentalPackage') {
                Restore-ExperimentalPackageState $op $identity;$op.UndoStatus='Restored'
            } elseif ($op.Kind -eq 'Package') {
                $now = Get-LivePackageState $op.Name
                if ($now -eq $op.Before) { $op.UndoStatus='Restored' }
                elseif ($now -ne $op.After) { throw 'The app changed outside this run. Left as it is.' }
                else { Restore-PackageState $op.Name $op.Before; $op.UndoStatus='Restored' }
            } elseif ($op.Kind -eq 'HiddenPackage') {
                Restore-HiddenState $op;$op.UndoStatus='Restored'
            } elseif ($op.Kind -eq 'Permission') {
                $now=Get-HomeOnFirePermission -AbsentIsDenied
                if ($now -eq $op.Before) { $op.UndoStatus='Restored' }
                else {
                    $active=Get-ActiveAccessibilityPackages
                    if ($active.ContainsKey('io.github.toolicious.homeonfire')) { throw 'Turn off the Accessibility service switch inside Home on Fire first, then retry this undo record. Other accessibility services are kept.' }
                    Set-HomeOnFirePermission $false
                    $op.UndoStatus='Restored'
                }
            } else {
                $now = Get-SettingRecord $op.Name
                if ($now.Exists -eq $op.Before.Exists -and $now.Value -ceq $op.Before.Value) { $op.UndoStatus='Restored' }
                elseif ($now.Exists -ne $op.After.Exists -or $now.Value -cne $op.After.Value) { throw 'The setting changed outside this run. Left as it is.' }
                else {
                    # Undo visits mode before hostname. Never switch off another provider first.
                    $expectedHost='';$expectedMode=$null
                    if ($op.Name -ceq 'private_dns_mode') {
                        if ($op.After.PSObject.Properties['ExpectedDnsHost']) {$expectedHost=$op.After.ExpectedDnsHost}
                        elseif ($op.After.Value -ceq 'hostname') {
                            # Older paired records carry the reviewed host in the other operation.
                            $paired=@($journal.Operations | Where-Object Name -CEQ 'private_dns_specifier')
                            if ($paired.Count -eq 1) {$expectedHost=$paired[0].After.Value}
                        }
                    } elseif ($op.Name -ceq 'private_dns_specifier') {
                        if ($op.After.PSObject.Properties['ExpectedDnsMode']) {$expectedMode=$op.After.ExpectedDnsMode}
                        else {
                            $paired=@($journal.Operations | Where-Object Name -CEQ 'private_dns_mode')
                            # Old paired journals recorded the original mode. Old hostname-only
                            # setup plans omitted mode only when it was already strict.
                            $expectedMode=if ($paired.Count -eq 1) {$paired[0].Before} else {[pscustomobject]@{Name='private_dns_mode';Exists=$true;Value='hostname'}}
                        }
                    }
                    if ($op.Name -ceq 'private_dns_mode' -and -not $expectedHost -and ('hostname' -cin @($op.Before.Value,$op.After.Value))) {
                        throw 'This Undo record does not identify the reviewed DNS hostname. Review the current provider before restoring it manually.'
                    }
                    if (($op.Name -ceq 'private_dns_mode' -and $op.Before.Value -ceq 'hostname') -or
                        ($op.Name -ceq 'private_dns_specifier' -and $null -ne $expectedMode -and $expectedMode.Value -ceq 'hostname')) {
                        Assert-PublicDnsVpnClear $identity
                    }
                    Set-SettingRecord $op.Before -ExpectedDnsHost $expectedHost -ExpectedDnsMode $expectedMode
                    $op.UndoStatus='Restored'
                }
            }
            Assert-ExpectedDeviceIdentity $identity
            $op.Error=''; Write-TidyLog "Restored: $($op.Label)"
        } catch {
            $op.UndoStatus='Needs review'; $op.Error=$_.Exception.Message
            Save-Journal $Path $journal
            Write-TidyLog "Undo stopped: $($op.Label): $($op.Error)"
            throw
        }
        Save-Journal $Path $journal
    }
    $remaining=@($journal.Operations | Where-Object {$_.Status -notin @('Pending','Refused','Skipped') -and $_.UndoStatus -ne 'Restored'}).Count
    if ($remaining) {Write-TidyLog "Undo stopped: $remaining attempted change(s) still need checking or restoring. Retry this same record."}
    else {Write-TidyLog 'Undo finished for this record. Scan again to see the current app states.'}
}

function Get-ScanReport($Scan) {
    $lines = New-Object 'System.Collections.Generic.List[string]'
    $lines.Add('Fire TV Tidy ' + $script:AppVersion + ' - read-only scan')
    $lines.Add('Scanned: ' + $Scan.ScannedAt)
    foreach ($name in @('Model','Device','Build','Android','SDK','Fingerprint','IdKind','Hardware','Transport')) { $lines.Add($name + ': ' + [string]$Scan.Identity.$name) }
    if ($Scan.PSObject.Properties['PackageMethod']) { $lines.Add('App method: ' + $Scan.PackageMethod);$lines.Add('Legacy hiding permission: ' + $Scan.HideCapability.Description) }
    $lines.Add(''); $lines.Add('Memory (kB; available memory is not a speed benchmark):'); $lines.Add($Scan.Memory)
    $lines.Add(''); $lines.Add('Storage:'); $lines.Add($Scan.Storage)
    $lines.Add(''); $lines.Add("State`tDecision`tApp`tPackage")
    foreach ($row in $Scan.Rows) { $lines.Add("$($row.StateLabel)`t$($row.Decision)`t$($row.Label)`t$($row.Package)") }
    return $lines -join [Environment]::NewLine
}

function Assert-HomeOnFirePermissionOperation($Operation) {
    if ($Operation.Name -cne 'HomeOnFireSecureSettings' -or $Operation.Before -isnot [bool] -or $Operation.After -isnot [bool] -or $Operation.Before -ne $false -or $Operation.After -ne $true) {
        throw 'Unknown or edited permission operation.'
    }
}

function Get-HomeOnFirePermission([switch]$AbsentIsDenied) {
    $installed=ConvertFrom-PackageList (Invoke-TV 'pm list packages --user 0').Out
    if (-not $installed.ContainsKey('io.github.toolicious.homeonfire')) {
        if ($AbsentIsDenied) { return $false }
        throw 'Home on Fire is not installed. Install it before preparing its toggle.'
    }
    $meta=Get-LivePackageMetadata 'io.github.toolicious.homeonfire'
    if (-not $meta.DetailsRead -or -not $meta.SecureSettingsDeclared) { throw 'Cannot verify the declared Home on Fire toggle permission.' }
    return [bool]$meta.SecureSettingsGranted
}

function New-HomeOnFirePermissionPlan($Scan) {
    if ($Scan.Identity.SDK -notin @(28,29,30)) { throw 'Home on Fire documents Fire OS 7/8 support. This build needs a separate compatibility check.' }
    if (Get-HomeOnFirePermission) { return ,@() }
    return ,@([pscustomobject]@{Kind='Permission';Name='HomeOnFireSecureSettings';Label='Home on Fire in-app accessibility toggle permission';Before=$false;After=$true;Status='Pending';UndoStatus='';Error=''})
}

function Set-HomeOnFirePermission([bool]$Granted) {
    Assert-TidyWriteContinue
    $verb=if ($Granted) {'grant'} else {'revoke'}
    $result=Invoke-TV "pm $verb --user 0 io.github.toolicious.homeonfire android.permission.WRITE_SECURE_SETTINGS" -AllowFailure
    if ((Get-HomeOnFirePermission -AbsentIsDenied:(-not $Granted)) -ne $Granted) { throw "Fire OS refused the Home on Fire permission change. $($result.Out) $($result.Error)" }
}

# Explicit, one-app trials. These use documented package commands, not privilege changes.
function Get-ExperimentalPackageMethods {
    return @(
        [pscustomobject]@{Id='DisableUser';Label='Experimental: disable for user 0';Verb='disable-user';State=3},
        [pscustomobject]@{Id='Disable';Label='Experimental: disable app';Verb='disable';State=2}
    )
}
function Get-ExperimentalMethod([string]$Method) {
    $found=@(Get-ExperimentalPackageMethods | Where-Object Id -CEQ $Method)
    if ($found.Count -ne 1) {throw 'Unknown experimental method.'};return $found[0]
}
function ConvertFrom-PackageCommandHelp([string]$Text) {
    $commands=@{}
    if ($Text -match '(?i)(permission denial|permission denied|SecurityException|cannot find service)') {return $commands}
    foreach ($verb in @('enable','default-state','disable-user','disable')) {
        if ($Text -match ('(?mi)^\s*(?:pm\s+)?'+[regex]::Escape($verb)+'\s+(?:\[--user\s+[^\r\n]+?\]\s+)?PACKAGE(?:_OR_COMPONENT)?\s*$')) {$commands[$verb]=$true}
    }
    return $commands
}
function Get-PackageCommandSupport {
    # Calling pm without an operation only prints help, including on API 22.
    $answer=Invoke-TV 'pm' -AllowFailure
    return ConvertFrom-PackageCommandHelp ($answer.Out+"`n"+$answer.Error)
}
function Get-ExperimentalPackageCandidates($Scan) {
    if ($null -eq $Scan) {return @()}
    return @($Scan.Rows | Where-Object {$_.PSObject.Properties['TrialEligible'] -and $_.TrialEligible} | Sort-Object Label,Package)
}
function Assert-ExperimentalContinue {
    Update-TidyUI
    if ($script:CancelRequested) {throw 'Experimental trial stopped before the next command. Any attempted change is kept in Undo.'}
}
function Get-ExperimentalLiveMetadata($Scan,[string]$Package) {
    Assert-PackageName $Package
    $rows=@($Scan.Rows | Where-Object Package -CEQ $Package)
    if ($rows.Count -ne 1 -or -not $rows[0].PSObject.Properties['TrialEligible'] -or -not $rows[0].TrialEligible) {throw 'The experimental app is outside the eligible choices in this scan.'}
    $meta=Get-LivePackageMetadata $Package
    $active=Get-ActiveAccessibilityPackages
    $trialHomeProtected=($Scan.Home -ceq $Package -or ($Scan.PSObject.Properties['HomeCandidates'] -and $Package -cin $Scan.HomeCandidates))
    $decision=Get-PackageDecision $Package $meta $rows[0].ThirdParty $trialHomeProtected ($active.ContainsKey($Package)) $Scan.Identity
    if (-not $decision.CanChange -or (Get-HardProtection $Package)) {throw 'This app is protected or has no reviewed cleanup choice. Experimental methods do not change that.'}
    if (-not $meta.HiddenRead -or $meta.Hidden -or $meta.State -notin @(0,1) -or ($meta.SuspendedRead -and $meta.Suspended)) {throw 'This trial needs an installed, visible, active app with a readable original state.'}
    return $meta
}
function New-ExperimentalPackagePlan($Scan,[string]$Package,[string]$Method) {
    $choice=Get-ExperimentalMethod $Method
    Assert-ExperimentalContinue;Assert-ExpectedDeviceIdentity $Scan.Identity
    $meta=Get-ExperimentalLiveMetadata $Scan $Package
    Assert-ExperimentalContinue
    $support=Get-PackageCommandSupport
    if (-not $support.ContainsKey($choice.Verb) -or -not $support.ContainsKey('enable')) {throw 'This firmware did not list the trial and its restore command in package-manager help. Nothing was changed.'}
    $restore=if ($meta.State -eq 0 -and -not $support.ContainsKey('default-state')) {1} else {$meta.State}
    Assert-ExpectedDeviceIdentity $Scan.Identity;Assert-ExperimentalContinue
    $row=@($Scan.Rows | Where-Object Package -CEQ $Package)[0]
    return [pscustomobject]@{Kind='ExperimentalPackage';Name=$Package;Label=$row.Label;Method=$choice.Id;Before=[int]$meta.State;After=[int]$choice.State;RestoreState=[int]$restore;RestoreDefaultSupported=[bool]$support.ContainsKey('default-state');Version=[string]$meta.Version;Status='Pending';UndoStatus='';Error=''}
}
function Assert-ExperimentalPackageOperation($Operation) {
    foreach ($name in @('Kind','Name','Label','Method','Before','After','RestoreState','RestoreDefaultSupported','Version','Status','UndoStatus','Error')) {
        if (-not $Operation.PSObject.Properties[$name]) {throw 'Incomplete experimental record.'}
    }
    Assert-PackageName $Operation.Name
    $choice=Get-ExperimentalMethod $Operation.Method
    if ($Operation.Kind -cne 'ExperimentalPackage' -or ($Operation.Before -isnot [int] -and $Operation.Before -isnot [long]) -or ($Operation.After -isnot [int] -and $Operation.After -isnot [long]) -or ($Operation.RestoreState -isnot [int] -and $Operation.RestoreState -isnot [long]) -or $Operation.RestoreDefaultSupported -isnot [bool] -or $Operation.Before -notin @(0,1) -or $Operation.After -ne $choice.State -or $Operation.Version -isnot [string]) {throw 'Invalid experimental package record.'}
    $expected=if ($Operation.Before -eq 0 -and -not $Operation.RestoreDefaultSupported) {1} else {$Operation.Before}
    if ($Operation.RestoreState -ne $expected) {throw 'The experimental restore target was changed.'}
}
function Format-ExperimentalPackageReview($Scan,$Operation) {
    Assert-ExperimentalPackageOperation $Operation
    $choice=Get-ExperimentalMethod $Operation.Method
    $restoreVerb=if ($Operation.RestoreState -eq 0) {'default-state'} else {'enable'}
    $lines=@(
        "Device: $($Scan.Identity.Model) | $($Scan.Identity.Build) | API $($Scan.Identity.SDK)",
        "App: $($Operation.Label) [$($Operation.Name)]",
        "Original: $(Get-StateLabel $Operation.Before)",
        ('Effect: '+[string]@($Scan.Rows | Where-Object Package -CEQ $Operation.Name)[0].Description),
        '',
        "EXPERIMENTAL: pm $($choice.Verb) --user 0 $($Operation.Name)",
        'Tests one app and one method. App data stays. Firmware can refuse it; this is not a verified fix for protected-package errors.',
        'A saved Undo record comes before the command. A refused command has no automatic fallback or retry.',
        '',
        "UNDO: pm $restoreVerb --user 0 $($Operation.Name)"
    )
    if ($Operation.Before -ne $Operation.RestoreState) {$lines+=@('This firmware has no listed default-state command. Undo turns the app explicitly ON (state 1); it cannot restore the original DEFAULT flag (state 0). The original flag stays recorded.')}
    if ($Scan.Identity.SDK -eq 22) {$lines+=@('Older versions of Fire OS can refuse disable-user requests. A hide refusal does not prove either disabling method will work.')}
    $lines+=@('', 'This trial does not remove the APK, bypass system protection or change permissions. Test Home, Settings, remote control and playback afterwards. Undo can also be refused by firmware; a record is not a guarantee that Fire OS will accept restoration.')
    return $lines -join "`r`n"
}
function Invoke-ExperimentalPackagePlan($Scan,$Operation,[string]$BackupRoot) {
    Assert-ExperimentalPackageOperation $Operation
    if ($Operation.Status -cne 'Pending' -or $Operation.UndoStatus) {throw 'An experimental plan cannot be replayed.'}
    Assert-DeviceReady;Assert-ExperimentalContinue;Assert-ExpectedDeviceIdentity $Scan.Identity
    $current=Get-ExperimentalLiveMetadata $Scan $Operation.Name
    if ($current.State -ne $Operation.Before -or $current.Version -cne $Operation.Version) {throw 'The app changed since review. Create a new experimental review.'}
    $support=Get-PackageCommandSupport;$choice=Get-ExperimentalMethod $Operation.Method
    $restoreVerb=if ($Operation.RestoreState -eq 0) {'default-state'} else {'enable'}
    if (-not $support.ContainsKey($choice.Verb) -or -not $support.ContainsKey($restoreVerb)) {throw 'The reviewed package commands are no longer available. Nothing was changed.'}
    Assert-ExpectedDeviceIdentity $Scan.Identity;Assert-ExperimentalContinue
    $run=[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')+'-'+[Guid]::NewGuid().ToString('N').Substring(0,8)
    $folder=Join-Path (Join-Path $BackupRoot $Scan.Identity.Id.Substring(0,16)) $run
    $path=Join-Path $folder 'changes.json'
    $journal=[pscustomobject]@{Schema=4;CreatedUtc=[DateTime]::UtcNow.ToString('o');Identity=$Scan.Identity;Finished=$false;Operations=@($Operation)}
    Save-Journal $path $journal;Write-TidyLog ('Experimental Undo record saved: '+$path)
    $commandSent=$false
    try {
        Assert-ExperimentalContinue
        $Operation.Status='Attempting';Save-Journal $path $journal
        Write-TidyLog ("Experimental command: pm $($choice.Verb) --user 0 $($Operation.Name)")
        # A Stop press while logging/pumping still blocks a command that has not begun.
        Assert-ExperimentalContinue
        $commandSent=$true
        $answer=Invoke-TV "pm $($choice.Verb) --user 0 $($Operation.Name)" -AllowFailure
        $after=Get-LivePackageMetadata $Operation.Name
        Assert-ExpectedDeviceIdentity $Scan.Identity
        if (-not $after.HiddenRead -or $after.Hidden -or $after.Version -cne $Operation.Version -or ($after.SuspendedRead -and $after.Suspended)) {throw 'The app identity, visible flag or suspension changed during the trial. Check this record before further work.'}
        if ($after.State -eq $Operation.Before) {
            $Operation.Status='Refused';$Operation.Error="Fire OS kept the original app state. $($answer.Out) $($answer.Error)"
            Write-TidyLog (Format-PackageRefusalReply $Operation.Name $Operation.Error)
            Write-TidyLog 'Experimental trial refused. The app is unchanged; no other method was sent.'
        } elseif ($after.State -eq $Operation.After) {
            $Operation.Status='Done';Write-TidyLog ("Experimental result verified: $($Operation.Name) -> $(Get-StateLabel $after.State). Use Undo to turn it back on.")
        } else {throw ("Unexpected live app state $($after.State). $($answer.Out) $($answer.Error)")}
        $journal.Finished=$true
    } catch {
        if ($Operation.Status -eq 'Attempting') {$Operation.Status=if ($commandSent) {'Unconfirmed'} else {'Skipped'}}
        $Operation.Error=$_.Exception.Message
        Write-TidyLog ('Experimental trial stopped: '+$Operation.Error);throw
    } finally {Save-Journal $path $journal;Write-TidyLog (Format-RunSummary $journal)}
    return $path
}
function Restore-ExperimentalPackageState($Operation,$Identity) {
    Assert-ExperimentalPackageOperation $Operation
    $now=Get-LivePackageMetadata $Operation.Name
    if (-not $now.HiddenRead -or $now.Hidden -or $now.Version -cne $Operation.Version -or ($now.SuspendedRead -and $now.Suspended)) {throw 'This app changed outside the experimental run. Left as it is.'}
    if ($now.State -in @($Operation.Before,$Operation.RestoreState)) {return}
    if ($now.State -ne $Operation.After) {throw 'The app enabled state changed outside the experimental run. Left as it is.'}
    $support=Get-PackageCommandSupport
    $verb=if ($Operation.RestoreState -eq 0) {'default-state'} else {'enable'}
    if (-not $support.ContainsKey($verb)) {throw 'The experimental restore command is not listed by this firmware. Nothing was sent.'}
    Assert-ExpectedDeviceIdentity $Identity;Assert-ExperimentalContinue
    Restore-PackageState $Operation.Name $Operation.RestoreState
    $checked=Get-LivePackageMetadata $Operation.Name
    if (-not $checked.HiddenRead -or $checked.Hidden -or $checked.State -ne $Operation.RestoreState -or $checked.Version -cne $Operation.Version -or ($checked.SuspendedRead -and $checked.Suspended)) {throw 'The restored app identity or visibility could not be verified.'}
    if ($Operation.Before -ne $Operation.RestoreState) {Write-TidyLog 'Experimental Undo turned the app explicitly ON. Its original DEFAULT flag could not be restored on this firmware.'}
}
