# Read-only network observations. DNS addresses alone do not prove filtering.
function Get-CurrentConnectivityText([string]$Text) {
    # AOSP puts live agents in Current Networks; later request/log sections can mention old VPNs.
    $section=[regex]::Match($Text,'(?ms)^[ \t]*Current Networks:[ \t]*\r?\n(.*?)(?=^[^ \t\r\n]|\z)')
    if ($section.Success) {return $section.Groups[1].Value}
    return $Text
}
$script:VpnNetworkMarker='(?im)(?:\btype:\s*VPN(?=\[|[\s,\]}])|\bni\{\s*VPN\[|\bTransports:[ \t]*(?:[A-Z0-9_]+\s*[|&,]\s*)*VPN\b|^\s*NetworkAgentInfo\s*\[\s*VPN\b)'
function ConvertFrom-NetworkAgentLine([string]$Line) {
    $id=if ($Line -match '^\s*NetworkAgentInfo\{.*?\bnetwork\{(\d+)\}') {$Matches[1]} else {''}
    $state=if ($Line -match '\bstate:\s*([A-Z_]+(?:/[A-Z_]+)?)(?=[,\s\]}])') {$Matches[1]}
        elseif ($Line -match '\bni\{\s*[A-Z0-9_]+\[[^\]]*\]\s+([A-Z_]+)\b') {$Matches[1]} else {''}
    $state=switch -CaseSensitive -Regex ($state) {
        '^CONNECTED(?:/CONNECTED)?$' {'Connected';break}
        '^DISCONNECTED(?:/(?:DISCONNECTED|IDLE|FAILED|BLOCKED))?$' {'Disconnected';break}
        default {'Unknown'}
    }
    $vpn=($Line -match $script:VpnNetworkMarker)
    $typeKnown=($vpn -or $Line -match '\b(?:type:\s*(?:WIFI|ETHERNET|MOBILE|CELLULAR|BLUETOOTH)\b|ni\{\s*(?:WIFI|ETHERNET|MOBILE|CELLULAR|BLUETOOTH)\[|Transports:[ \t]*[A-Z0-9_]+\b)')
    return [pscustomobject]@{Id=$id;State=$state;IsVpn=$vpn;TypeKnown=$typeKnown;Text=$Line}
}
function Get-PrivateDnsObservation([string]$Connectivity,[string]$ExpectedHost='') {
    $result=[pscustomobject]@{State='Unknown';Scope='Unknown';NetworkId='';UsePrivateDns=$null;ServerName='';BrokenReported=$false;ValidationState='Unknown';SignalDbm=$null;Reason='No readable current network record reports Private DNS activity.'}
    if ($Connectivity -match '(?im)^\s*(?:Error:|Permission Denial:|java\.lang\.)') {return $result}
    $defaultIds=@([regex]::Matches($Connectivity,'(?im)^\s*Active default network:\s*(\d+)\s*$') | ForEach-Object {$_.Groups[1].Value} | Select-Object -Unique)
    if ($defaultIds.Count -gt 1) {$result.Reason='Conflicting default-network records; no active resolver is assumed.';return $result}
    if ($Connectivity -match '(?im)^\s*Active default network:\s*(?:none|null|unset)\s*$') {$result.Reason='Android reports no active default network.';return $result}
    $current=Get-CurrentConnectivityText $Connectivity
    $records=@(foreach ($line in @($current -split '\r?\n' | Where-Object {$_ -match '^\s*NetworkAgentInfo\{' } | Select-Object -Unique)) {
        $agent=ConvertFrom-NetworkAgentLine $line
        if ($agent.Id -and $agent.State -ceq 'Connected') {$agent}
    })
    if ($defaultIds.Count -eq 1) {
        $selected=@($records | Where-Object Id -eq $defaultIds[0]);$result.Scope='Default';$result.NetworkId=$defaultIds[0]
    } else {$selected=@($records);$result.Scope='Connected'}
    if ($selected.Count -ne 1) {$result.Reason='The connected/default network could not be identified uniquely. No active resolver is assumed.';return $result}
    $result.NetworkId=$selected[0].Id;$text=$selected[0].Text
    # Failure and validation belong to this selected record, never a historical network.
    $capability=[regex]::Match($text,'\bnc\{\[([^\r\n]*)\]\}')
    if ($capability.Success) {
        $capText=$capability.Groups[1].Value
        $result.BrokenReported=($capText -match '\bPrivate DNS is broken\b|\bPrivateDnsBroken:\s*true\b')
        if ($capText -match '\bCapabilities:\s*([A-Z0-9_&]+)') {
            $names=@($Matches[1] -split '&')
            if ('VALIDATED' -cin $names) {$result.ValidationState=if ($result.BrokenReported) {'Conflicting'} else {'Validated'}}
            elseif ('INTERNET' -cin $names) {$result.ValidationState='Not validated'}
        }
        if ($capText -match '\bTransports:\s*WIFI\b' -and $capText -match '\bSignalStrength:\s*(-\d+)\b') {
            $signal=0;if ([int]::TryParse($Matches[1],[ref]$signal) -and $signal -ge -127 -and $signal -lt 0) {$result.SignalDbm=$signal}
        }
    }
    $flags=@([regex]::Matches($text,'\b(?:UsePrivateDns|PrivateDnsActive):\s*(true|false)\b') | ForEach-Object {$_.Groups[1].Value.ToLowerInvariant()} | Select-Object -Unique)
    if ($flags.Count -ne 1 -and -not $result.BrokenReported) {$result.Reason='The network does not report one unambiguous Private DNS activity flag.';return $result}
    $hosts=@([regex]::Matches($text,'\bPrivateDnsServerName:\s*([A-Za-z0-9.-]+)') | ForEach-Object {$_.Groups[1].Value.ToLowerInvariant()} | Select-Object -Unique)
    if ($hosts.Count -gt 1 -and -not $result.BrokenReported) {$result.Reason='The network reports conflicting Private DNS hostnames.';return $result}
    if ($hosts.Count -eq 1 -and $hosts[0] -ne 'null') {$result.ServerName=$hosts[0]}
    if ($flags.Count -eq 1) {$result.UsePrivateDns=($flags[0] -eq 'true')}
    if ($result.BrokenReported) {
        $result.State='Broken';$result.Reason='Android reports Private DNS is broken on this network. UsePrivateDns=true can describe strict DNS configuration even while the resolver fails. A saved hostname is not a working connection.'
    } elseif (-not $result.UsePrivateDns) {
        $result.State='Inactive';$result.Reason='This network reports UsePrivateDns=false. A saved hostname is separate from the DNS state of a VPN.'
    } elseif ($ExpectedHost -and $result.ServerName -and -not $result.ServerName.Equals($ExpectedHost,[StringComparison]::OrdinalIgnoreCase)) {
        $result.State='Host mismatch';$result.Reason='Private DNS is reported active, but its hostname differs from the saved hostname.'
    } else {
        $result.State='Reported active'
        $result.Reason=if ($result.ServerName) {'Android reports Private DNS in use with the reported hostname. This does not prove advert blocking.'} else {'Android reports Private DNS in use without a hostname; the chosen provider is not confirmed.'}
    }
    return $result
}
function Get-PrivateDnsStatusText($Observation) {
    if ($null -eq $Observation -or $Observation.State -ceq 'Unknown') {return 'Private DNS: NOT CONFIRMED'}
    $scope=if ($Observation.Scope -ceq 'Default') {'active network'} else {'observed connected network; default route not confirmed'}
    switch ($Observation.State) {
        'Broken' {return ('Private DNS: BROKEN on the '+$scope+' (reported)')}
        'Inactive' {return ('Private DNS: OFF on the '+$scope)}
        'Host mismatch' {return ('Private DNS: ON with a different resolver ('+$scope+')')}
        'Reported active' {return ('Private DNS: ON ('+$scope+'; advert blocking not verified)')}
        default {return 'Private DNS: NOT CONFIRMED'}
    }
}
function Format-PrivateDnsObservation($Observation,[switch]$Underlying) {
    $context=if ($Observation.Scope -eq 'Default') {'Active default network'} elseif ($Observation.Scope -eq 'Connected') {'Connected network (default not identified)'} else {'Network status'}
    $id=if ($Observation.NetworkId) {' '+$Observation.NetworkId} else {''}
    $lines=@();if (-not $Underlying) {$lines+=@(Get-PrivateDnsStatusText $Observation)}
    $networkLabel=if ($Underlying) {'Underlying/default network'} else {$context}
    $stateLabel=if ($Underlying) {"Private DNS $($Observation.State)"} else {$Observation.State}
    $lines+=@("${networkLabel}${id}: ${stateLabel}.",$Observation.Reason)
    if ($Observation.PSObject.Properties['ValidationState']) {
        if ($Observation.ValidationState -ceq 'Conflicting') {$lines+=@('Internet validation on this network: CONFLICTING. Android reports both VALIDATED and broken Private DNS; a working connection is not confirmed.')}
        elseif ($Observation.ValidationState -ceq 'Not validated') {$lines+=@('Internet validation on this network: NOT VALIDATED. Android has not confirmed internet access; test a normal TV app.')}
        elseif ($Observation.ValidationState -ceq 'Validated') {$lines+=@('Internet validation on this network: VALIDATED by Android. Playback and advert blocking still need testing.')}
    }
    if ($Observation.PSObject.Properties['SignalDbm'] -and $null -ne $Observation.SignalDbm) {$lines+=@('Reported Wi-Fi/network signal: '+$Observation.SignalDbm+' dBm.')}
    if ($Observation.State -ceq 'Broken') {$lines+=@('Use Turn off DNS filters to review switching Android Private DNS off for a connection test. This does not reset Wi-Fi or change the router.')}
    if ($Observation.ServerName) {$lines+=@('Reported Private DNS hostname: '+$Observation.ServerName)}
    if ($Observation.Scope -eq 'Connected') {$lines+=@('The dump did not identify the default network; this observation does not establish the route used by every app.')}
    if ($Observation.State -eq 'Inactive' -and -not $Underlying) {$lines+=@('Use router DNS or the optional local filter if this Fire OS build keeps Private DNS inactive. Router/VPN filtering may still work even when Android Private DNS is off.')}
    $lines+=@('Check filter/query logs and normal playback. A saved setting or an active encrypted resolver does not prove that adverts were blocked.')
    return $lines -join "`r`n"
}
# A device-default network and a VPN applying to an app can be different networks.
function Get-VpnNetworkObservation([string]$Connectivity,[string]$ExpectedHost='', $PackageMetadata=@{},[int]$Sdk=0) {
    $current=Get-CurrentConnectivityText $Connectivity
    $result=[pscustomobject]@{State='Unknown';Networks=@();SeenVpn=($current -match $script:VpnNetworkMarker);Reason='VPN status could not be read.'}
    if ($Connectivity -match '(?im)^\s*(?:Error:|Permission Denial:|java\.lang\.)') {return $result}
    if ($Connectivity -match '(?im)^[ \t]*Active default network:[ \t]*(?:none|null|unset)[ \t]*\r?$') {$result.Reason='Android reports no active default network.';return $result}
    $lines=@($current -split '\r?\n' | Where-Object {$_.Trim()} | Select-Object -Unique)
    $records=@($lines | Where-Object {$_ -match '^\s*NetworkAgentInfo(?:\{|\s*\[)'})
    if (-not $records.Count) {return $result}
    if (@($lines | Where-Object {$_ -match $script:VpnNetworkMarker -and $_ -notmatch '^\s*NetworkAgentInfo(?:\{|\s*\[)'}).Count) {
        $result.Reason='A VPN is mentioned without a complete live network-agent record.';return $result
    }
    $ids=@{};$networks=@();$connected=0
    foreach ($line in $records) {
        $agent=ConvertFrom-NetworkAgentLine $line
        if (-not $agent.Id -or -not $agent.TypeKnown -or $agent.State -ceq 'Unknown') {$result.Reason='One or more live network-agent records could not be verified; VPN absence is not assumed.';return $result}
        $id=$agent.Id
        if ($ids.ContainsKey($id)) {$result.Reason='Conflicting network records; VPN status is not assumed.';return $result};$ids[$id]=$true
        if ($agent.State -cne 'Connected') {continue}
        $connected++
        if (-not $agent.IsVpn) {continue}
        $owner=$null;$ownerPackage='';$ownerNames=@()
        $uids=@([regex]::Matches($line,'\b(?:EstablishingAppUid|OwnerUid):\s*(\d+)\b') | ForEach-Object {$_.Groups[1].Value} | Select-Object -Unique)
        $number=0
        if ($uids.Count -eq 1 -and [int]::TryParse($uids[0],[ref]$number)) {
            $owner=$number
            $ownerNames=@($PackageMetadata.Values | Where-Object {$_.Installed -and $_.Uid -eq $owner} | ForEach-Object {$_.Package} | Select-Object -Unique)
            if ($ownerNames.Count -eq 1) {$ownerPackage=$ownerNames[0]}
        }
        $iface=if ($line -match '\bInterfaceName:\s*([A-Za-z0-9_.-]+)\b') {$Matches[1]} else {''}
        $dns=Get-PrivateDnsObservation ("Active default network: $id`n"+$line) $ExpectedHost;$dns.Scope='VPN'
        if ($Sdk -gt 0 -and $Sdk -lt 28) {$dns.State='Unsupported';$dns.UsePrivateDns=$null;$dns.ServerName='';$dns.Reason='Android Private DNS is unavailable on this Android API level.'}
        $validated=($line -match '\bCapabilities:[^\]]*\bVALIDATED\b')
        $lastChecks=@([regex]::Matches($line,'\blastValidated\{(true|false)\}') | ForEach-Object {$_.Groups[1].Value} | Select-Object -Unique)
        $lastValidation=if ($lastChecks.Count -eq 1) {if ($lastChecks[0] -ceq 'true') {'Passed'} else {'Not passed'}} else {'Unknown'}
        $ranges=if ($line -match '\bUids:\s*<\{([0-9, -]+)\}>') {$Matches[1]} else {''}
        $networks+=@([pscustomobject]@{NetworkId=$id;Interface=$iface;OwnerUid=$owner;OwnerPackage=$ownerPackage;OwnerCandidates=$ownerNames;PrivateDns=$dns;Validated=$validated;LastValidationState=$lastValidation;UidRanges=$ranges})
    }
    if (-not $connected) {$result.Reason='No connected network record could be verified.';return $result}
    $result.State='Reported';$result.Networks=$networks;$result.Reason='Connected VPN records are observations, not a filtering test.';return $result
}
function Get-LiveVpnObservation($Identity,[switch]$ResolveOwners) {
    Assert-ExpectedDeviceIdentity $Identity
    $reply=Invoke-TV 'dumpsys connectivity' -AllowFailure
    $text=if ($reply.Code -eq 0 -and -not $reply.Error) {$reply.Out} else {''}
    $vpn=Get-VpnNetworkObservation $text -Sdk $Identity.SDK
    if ($ResolveOwners -and $vpn.State -ceq 'Reported' -and @($vpn.Networks).Count) {
        try {
            $packageReply=Invoke-TV 'dumpsys package' -TimeoutSeconds 90 -AllowFailure
            if ($packageReply.Code -ne 0 -or $packageReply.Error) {throw 'Package owner inventory unreadable.'}
            $packages=ConvertFrom-PackageDump $packageReply.Out
            if (-not $packages.ContainsKey('android') -or -not $packages['android'].Installed) {throw 'Package owner inventory incomplete.'}
            $vpn=Get-VpnNetworkObservation $text -PackageMetadata $packages -Sdk $Identity.SDK
        } catch {
            Write-TidyLog 'The connected VPN owner could not be verified from installed packages.'
        }
    }
    Assert-ExpectedDeviceIdentity $Identity
    return $vpn
}
function Assert-PublicDnsVpnClear($Identity) {
    $vpn=Get-LiveVpnObservation $Identity
    if ($vpn.State -cne 'Reported' -or @($vpn.Networks).Count) {throw 'A connected VPN is present or VPN status is unclear. Private DNS was not changed by this step.'}
}
function Get-NetworkDnsStatusText($Observation,$Vpn=$null,[int]$Sdk=0) {
    if ($Sdk -gt 0 -and $Sdk -lt 28) {
        if ($null -eq $Vpn -or $Vpn.State -cne 'Reported') {return 'Android Private DNS: unavailable | VPN: NOT CONFIRMED'}
        if (@($Vpn.Networks).Count) {return 'VPN: CONNECTED | Android Private DNS: unavailable | blocking not verified'}
        return 'Android Private DNS: unavailable | VPN: no connected VPN reported'
    }
    if ($null -ne $Vpn -and $Vpn.State -ceq 'Unknown') {return 'VPN: NOT CONFIRMED | network DNS shown separately; blocking not verified'}
    if ($null -ne $Vpn -and $Vpn.State -ceq 'Reported' -and @($Vpn.Networks).Count) {
        if (@($Vpn.Networks).Count -gt 1) {return 'VPN: multiple connected networks; app route and blocking not verified'}
        $dns=$Vpn.Networks[0].PrivateDns
        $state=switch ($dns.State) {'Broken' {'BROKEN (reported)'} 'Inactive' {'OFF'} 'Reported active' {'ON (reported)'} 'Host mismatch' {'ON with another resolver'} default {'NOT CONFIRMED'}}
        return ('VPN: CONNECTED | Private DNS on VPN: '+$state+' | blocking not verified')
    }
    return Get-PrivateDnsStatusText $Observation
}
function Format-VpnNetworkObservation($Vpn) {
    if ($Vpn.State -cne 'Reported') {return ('VPN: NOT CONFIRMED. '+$Vpn.Reason)}
    if (-not @($Vpn.Networks).Count) {return 'VPN: no connected VPN reported.'}
    $lines=@()
    foreach ($n in $Vpn.Networks) {
        $owner=if ($n.OwnerPackage) {$n.OwnerPackage+' (UID '+$n.OwnerUid+')'} elseif ($null -ne $n.OwnerUid) {'UID '+$n.OwnerUid+'; package not uniquely identified'} else {'not identified'}
        $iface=if ($n.Interface) {' on '+$n.Interface} else {''}
        $lines+=@('Connected VPN '+$n.NetworkId+$iface+' | owner: '+$owner)
        if ($n.PrivateDns.State -ceq 'Unsupported') {$lines+=@('Android Private DNS: unavailable on this Android version. The local VPN uses its own DNS configuration.')}
        else {$lines+=@('Private DNS on VPN '+$n.NetworkId+': '+$n.PrivateDns.State+$(if ($n.PrivateDns.ServerName) {' ('+$n.PrivateDns.ServerName+')'} else {''})+'.')}
        if ($n.UidRanges) {$lines+=@('VPN reports UID ranges: '+$n.UidRanges+'. Individual apps can use another route or their own resolver.')}
        if (-not $n.Validated) {
            if ($n.PSObject.Properties['LastValidationState'] -and $n.LastValidationState -ceq 'Passed') {$lines+=@('Last reported VPN network validation: passed. This is a past check; it does not prove current playback or advert blocking.')}
            elseif ($n.PSObject.Properties['LastValidationState'] -and $n.LastValidationState -ceq 'Not passed') {$lines+=@('Last reported VPN network validation: not passed. A DNS-only VPN may not support this validation; test current playback.')}
            else {$lines+=@('Android internet validation is not reported for this VPN. This alone does not prove a DNS-only VPN has failed.')}
        }
    }
    $lines+=@('VPN connected does not prove DNS requests are filtered. Check the filter counter/query log while using a normal TV app.')
    return $lines -join "`r`n"
}
function New-LocalFilterDnsPlan($Scan) {
    Assert-ExpectedDeviceIdentity $Scan.Identity
    if ($Scan.Identity.SDK -lt 28) {return ,@()}
    $before=Get-SettingRecord 'private_dns_mode'
    $after=[pscustomobject]@{Name='private_dns_mode';Exists=$true;Value='off'}
    if ($before.Value -ceq 'hostname') {
        # Local mode leaves the hostname in place. Check it again on apply and Undo.
        $savedHost=Get-SettingRecord 'private_dns_specifier'
        if ($savedHost.Value) {$after | Add-Member -NotePropertyName ExpectedDnsHost -NotePropertyValue $savedHost.Value}
    }
    Assert-ExpectedDeviceIdentity $Scan.Identity
    if ($before.Exists -and $before.Value -ceq 'off') {return ,@()}
    return ,@([pscustomobject]@{Kind='Setting';Name='private_dns_mode';Label='Local filter mode: Android Private DNS off';Before=$before;After=$after;Status='Pending';UndoStatus='';Error=''})
}
function Get-LocalFilterVpnState($Identity) {
    Assert-ExpectedDeviceIdentity $Identity
    if ($Identity.SDK -ge 24) {
        $owner=Get-ScopedSetting 'secure/always_on_vpn_app'
        $lock=Get-ScopedSetting 'secure/always_on_vpn_lockdown'
        if ($owner.Value -and $owner.Value -cne 'dnsfilter.android') {throw 'Another app is configured as the always-on VPN. Local DNS left that VPN policy and Private DNS alone.'}
        if ($lock.Exists -and $lock.Value -cnotin @('0','1')) {throw 'The VPN blocking policy is unreadable. No DNS change was sent.'}
        if ($lock.Value -ceq '1' -and $owner.Value -cne 'dnsfilter.android') {throw 'Block-without-VPN is on without the local filter as its owner. No DNS change was sent.'}
    }
    $vpn=Get-LiveVpnObservation $Identity -ResolveOwners
    if ($vpn.State -cne 'Reported') {throw 'Could not confirm the VPN state. Local DNS did not change Private DNS. Check the active VPN on the TV.'}
    if (@($vpn.Networks).Count -eq 0) {return 'No connected VPN'}
    if (@($vpn.Networks).Count -ne 1 -or $vpn.Networks[0].OwnerPackage -cne 'dnsfilter.android') {
        throw 'Another or unverified VPN is active. Local DNS did not change Private DNS. Check the active VPN on the TV.'
    }
    return 'Local VPN connected'
}
function Invoke-LocalFilterSetup($Scan,[string]$DataRoot,[string]$BackupRoot) {
    Assert-AutomaticFireTV $Scan.Identity
    $null=Get-LocalFilterVpnState $Scan.Identity
    $dnsOps=New-LocalFilterDnsPlan $Scan
    $installed=@($Scan.Rows | Where-Object Package -CEQ 'dnsfilter.android')
    if ($installed.Count -gt 1) {throw 'The installed Local DNS app state is unclear. Scan the TV again.'}
    if (-not $installed.Count) {
        # Download/validate and finish installation while the old DNS still works.
        $apk=Get-PinnedApk 'personaldnsfilter' (Join-Path $DataRoot 'Downloads')
        Assert-AutomaticFireTV $Scan.Identity
        $null=Get-LocalFilterVpnState $Scan.Identity
        $null=Install-KnownLauncher $Scan 'personaldnsfilter' $apk (Join-Path $DataRoot 'Install-receipts') -SkipExisting
        $script:LastChange=[DateTime]::UtcNow
    } else {
        $restore=@(New-RequestedRestoreOperations $installed[0])
        if ($restore.Count) {
            Assert-AutomaticFireTV $Scan.Identity
            $null=Get-LocalFilterVpnState $Scan.Identity
            $record=Invoke-MaintenancePlan $Scan $restore $BackupRoot
            $script:LastChange=[DateTime]::UtcNow
            $saved=Read-MaintenanceRecord $record
            if (@($saved.Operations | Where-Object Status -CNE 'Done').Count) {throw 'Local DNS app could not be turned on. See Activity and Undo. Private DNS was not changed.'}
        }
    }
    Assert-AutomaticFireTV $Scan.Identity
    $null=Get-LocalFilterVpnState $Scan.Identity
    Assert-TidyWriteContinue
    Open-KnownHomeApp 'dnsfilter.android'
    Assert-ExpectedDeviceIdentity $Scan.Identity
    # The app may be waiting for Android VPN consent or unable to start its service.
    # Do not disable working Private DNS before the local service is confirmed.
    $state=Get-LocalFilterVpnState $Scan.Identity
    Suspend-AutomaticSetup 'Local DNS was opened. Automatic Private DNS will not overwrite this setup choice.'
    if ($state -cne 'Local VPN connected') {
        Write-TidyLog 'Local DNS is open, but its VPN is not connected. Approve/start it on the TV, then choose Local DNS again. Private DNS was not changed.'
        return 'Local DNS is open. Start its VPN on the TV, then choose Local DNS again.'
    }
    if ($dnsOps.Count) {
        Assert-TidyWriteContinue
        $path=Invoke-ChangePlan $Scan $dnsOps $BackupRoot -RequireLocalVpn
        $script:LastChange=[DateTime]::UtcNow
        if (@((Read-UndoJournal $path).Operations | Where-Object Status -CNE 'Done').Count) {throw 'The Private DNS change was not verified. Check its Undo record and Activity.'}
    }
    Write-TidyLog 'Android reports the local VPN connected. Check the app counter and normal playback; filtering is not verified.'
    return 'Local VPN connected. Filtering is not verified.'
}
# This fixed lookup checks the TV resolver, not a PC resolver. ICMP replies are
# irrelevant: the PING header alone shows whether a public address was resolved.
function ConvertFrom-TizenTubeDnsReply($Reply) {
    $text=$Reply.Out+' '+$Reply.Error
    if ($text -match '(?im)^PING[^\r\n]*?\(([^)]+)\)') {
        $address=$null;$literal=$Matches[1].Trim('[',']')
        if ([Net.IPAddress]::TryParse($literal,[ref]$address)) {
            $blocked=([Net.IPAddress]::IsLoopback($address) -or $address.Equals([Net.IPAddress]::Any) -or $address.Equals([Net.IPAddress]::IPv6Any))
            return [pscustomobject]@{State=$(if ($blocked) {'Sinkhole address'} else {'Resolved'});Text=$(if ($blocked) {'cdn.jsdelivr.net resolved to a loopback/zero address. This can indicate DNS filtering; it does not identify who blocked it.'} else {'cdn.jsdelivr.net resolved to an address on the TV. This does not test HTTPS, every CDN dependency or TizenTube playback.'});Reply=$text.Trim()}
        }
    }
    if ($text -match '(?i)(unknown host|bad address|name or service not known|no address associated|temporary failure in name resolution)') {
        return [pscustomobject]@{State='Could not resolve';Text='The TV could not resolve cdn.jsdelivr.net. Filtering, the network or the resolver may be responsible; this does not prove an AdGuard block.';Reply=$text.Trim()}
    }
    return [pscustomobject]@{State='Not confirmed';Text='The TV did not return a readable CDN lookup result. A missing ping command or blocked ICMP is not proof that DNS or TizenTube failed.';Reply=$text.Trim()}
}
function Get-TizenTubeDnsObservation($Identity) {
    Assert-ExpectedDeviceIdentity $Identity
    try {$reply=Invoke-TV 'ping -c 1 -W 2 cdn.jsdelivr.net' -TimeoutSeconds 6 -AllowFailure}
    catch {
        if ($_.Exception -isnot [TimeoutException] -and $_.Exception.GetBaseException() -isnot [TimeoutException]) {throw}
        $failure=$_
        # The hostname lookup can outlast ping's ICMP timeout. It is optional,
        # and must not discard the already-read DNS/VPN observations.
        if ($script:CancelRequested) {throw 'DNS check stopped. No network setting was changed.'}
        Assert-DeviceReady;Assert-ExpectedDeviceIdentity $Identity
        Write-TidyLog 'The optional TizenTube CDN lookup timed out. DNS/VPN status is still available; no DNS choice was changed.'
        return [pscustomobject]@{State='Timed out';Text='The optional CDN lookup did not finish. This does not prove DNS filtering or an internet failure. Test TizenTube playback separately.';Reply=$failure.Exception.Message}
    }
    Assert-ExpectedDeviceIdentity $Identity
    return ConvertFrom-TizenTubeDnsReply $reply
}
function Get-NetworkDnsReport([switch]$Detailed,[switch]$CheckTizenTube) {
    Assert-DeviceReady
    $identity=Get-DeviceIdentity
    $lines=New-Object 'System.Collections.Generic.List[string]'
    $lines.Add("DNS / network observations: $($identity.Model), Android API $($identity.SDK)")
    $expectedHost=''
    if ($identity.SDK -lt 28) { $lines.Add('Android Private DNS is unavailable. Use router DNS or the optional local VPN filter.') }
    else {
        foreach ($name in @('private_dns_mode','private_dns_specifier')) {
            try {
                $record=Get-SettingRecord $name
                $lines.Add("Saved $name = " + $(if ($record.Exists) {$record.Value} else {'not stored'}))
                if ($name -eq 'private_dns_specifier' -and $record.Exists) {$expectedHost=$record.Value}
            } catch {$lines.Add("Saved $name = unreadable")}
        }
    }
    $provider=Find-PublicDnsProvider $expectedHost
    if ($null -ne $provider) {$lines.Add('Saved provider preset: '+$provider.Label+' (saved choice, not proof of active filtering).')}
    $mullvadNotice=Get-MullvadDnsNotice $expectedHost;if ($mullvadNotice) {$lines.Add($mullvadNotice)}
    if ($Detailed -or $identity.SDK -lt 28) {
    foreach ($name in @('net.dns1','net.dns2','net.dns3','net.dns4')) {
        $result=Invoke-TV "getprop $name" -AllowFailure
        $value=if ($result.Code -eq 0 -and $result.Out.Trim()) {$result.Out.Trim()} else {'not reported'}
        $lines.Add("$name = $value")
    }
    $routes=Invoke-TV 'ip route' -AllowFailure
    foreach ($line in ($routes.Out -split "`n" | Where-Object {$_ -match '^default via [0-9.]+ '} | Select-Object -First 2)) { $lines.Add($line.Trim()) }
    }
    $connectivity=Invoke-TV 'dumpsys connectivity' -AllowFailure
    $observation=$null
    $text=if ($connectivity.Code -eq 0 -and -not $connectivity.Error) {$connectivity.Out} else {''}
    $vpn=Get-VpnNetworkObservation $text $expectedHost -Sdk $identity.SDK
    if (@($vpn.Networks).Count) {
        try {$metadata=ConvertFrom-PackageDump (Invoke-TV 'dumpsys package' -TimeoutSeconds 90).Out;$vpn=Get-VpnNetworkObservation $text $expectedHost $metadata -Sdk $identity.SDK}
        catch {Assert-ExpectedDeviceIdentity $identity;Write-TidyLog 'The VPN owner could not be mapped to an installed package. No owner was assumed.'}
    }
    if ($identity.SDK -ge 28) {
        $observation=Get-PrivateDnsObservation $text $expectedHost
        if ($vpn.SeenVpn) {$lines.Add((Get-NetworkDnsStatusText $observation $vpn))}
        $lines.Add((Format-PrivateDnsObservation $observation -Underlying:([bool]$vpn.SeenVpn)))
    }
    $lines.Add((Format-VpnNetworkObservation $vpn))
    $observations=@($connectivity.Out -split "`n" | Where-Object {$_ -match '(?i)DnsAddresses|DNS servers|PrivateDns|ValidatedPrivateDns|NetworkAgentInfo.*VPN|VpnInfo|VPN.*NetworkInfo'} | Select-Object -First 16)
    $details=@('System-reported network fields (can include inactive connections):')+@($observations | ForEach-Object {$_.Trim()})
    $installed=ConvertFrom-PackageList (Invoke-TV 'pm list packages --user 0').Out
    $lines.Add($(if ($installed.ContainsKey('dnsfilter.android')) {'Local DNS filter: installed; filtering activity not verified.'} else {'Local DNS filter: NOT INSTALLED (off).'}))
    if ($installed.ContainsKey('dnsfilter.android')) {
        $owned=@($vpn.Networks | Where-Object OwnerPackage -CEQ 'dnsfilter.android')
        if ($owned.Count) {$lines.Add('personalDNSfilter owns a connected local VPN; blocked requests are not verified.')}
        if (@($vpn.Networks | Where-Object {$_.PrivateDns.UsePrivateDns -eq $true}).Count) {$lines.Add('Mode conflict: Android Private DNS is reported on a VPN. personalDNSfilter can be bypassed by Private DNS. Choose Prepare local filter mode to review switching Android Private DNS off, then check the filter counter.')}
    }
    $cdn=$null
    if ($CheckTizenTube) {
        $cdn=Get-TizenTubeDnsObservation $identity
        $lines.Add('TizenTube CDN DNS check: '+$cdn.State+'. '+$cdn.Text)
        $details+=@('TV CDN lookup reply:', $cdn.Reply)
    }
    $lines.Add('Router ad blocking: not checked by this app.')
    if ($identity.SDK -lt 28) {$lines.Add('These DNS observations do not prove that adverts were blocked. Check filter/query counters and normal playback.')}
    $after=Get-DeviceIdentity
    if ($after.Id -ne $identity.Id -or $after.Fingerprint -ne $identity.Fingerprint) { throw 'The TV changed during the network read. Scan again.' }
    $report=$lines -join "`r`n"
    $script:LastDnsRead=[pscustomobject]@{Identity=$identity;CheckedUtc=[DateTime]::UtcNow;Report=$report;Details=($report+"`r`n`r`n"+($details -join "`r`n"));Observation=$observation;Vpn=$vpn;TizenTubeDns=$cdn}
    if ($Detailed) {return $script:LastDnsRead.Details};return $report

}

function Write-PrivateDnsSetupOutcome {
    if ($null -eq $script:LastDnsRead -or $null -eq $script:LastDnsRead.Observation) {return}
    $o=$script:LastDnsRead.Observation
    if ($script:LastDnsRead.PSObject.Properties['Vpn'] -and $script:LastDnsRead.Vpn.SeenVpn) {Write-TidyLog ((Get-NetworkDnsStatusText $o $script:LastDnsRead.Vpn)+'. Wi-Fi and VPN DNS results are separate; check the filter counter.');return}
    if ($o.State -ceq 'Broken') {Write-TidyLog 'Selected DNS choice SAVED, but Android reports Private DNS is BROKEN. Use Turn off DNS filters for a connection test; no working connection or ad blocking is claimed.'}
    elseif ($o.State -ceq 'Inactive') {Write-TidyLog 'Selected DNS choice SAVED, but Private DNS is OFF on the observed network. This trial has not activated ad blocking. Set up local ad filter is the alternative; approve its VPN request on the TV.'}
    elseif ($o.State -ceq 'Unknown') {Write-TidyLog 'DNS choice saved; active Private DNS is NOT CONFIRMED. No working ad filter is claimed.'}
}


# App-only display preference, in the developer-documented public config folder.
# No system density/resolution/rotation setting is changed.
function ConvertFrom-LocalFilterConfig([byte[]]$Bytes) {
    if (-not $Bytes.Length -or $Bytes.Length -gt 131072) {throw 'The local filter configuration is empty or too large to edit safely.'}
    $text=[Text.Encoding]::GetEncoding(28591).GetString($Bytes)
    if ($text.IndexOf([char]0) -ge 0) {throw 'The local filter configuration is not a recognised text file.'}
    $keys=@([regex]::Matches($text,'(?m)^[ \t]*forceAndroidDisplayMode\b[^\r\n]*'))
    if ($keys.Count -ne 1 -or $keys[0].Value -cnotmatch '^[ \t]*forceAndroidDisplayMode[ \t]*=[ \t]*(none|portrait|landscape)[ \t]*$') {throw 'The filter does not have one recognised forceAndroidDisplayMode preference. No config file was changed.'}
    $mode=$Matches[1]
    return [pscustomobject]@{Text=$text;Mode=$mode;Base64=[Convert]::ToBase64String($Bytes)}
}
function Set-LocalFilterConfigText([string]$Text,[string]$Mode) {
    if ($Mode -cnotin @('none','portrait','landscape')) {throw 'Unknown local filter display mode.'}
    $null=ConvertFrom-LocalFilterConfig ([Text.Encoding]::GetEncoding(28591).GetBytes($Text))
    return [regex]::Replace($Text,'(?m)^([ \t]*forceAndroidDisplayMode[ \t]*=[ \t]*)(?:none|portrait|landscape)([ \t]*\r?$)',('${1}'+$Mode+'${2}'))
}
function Get-LocalFilterConfig($Identity,[switch]$Staged) {
    Assert-ExpectedDeviceIdentity $Identity
    $meta=Get-LivePackageMetadata 'dnsfilter.android'
    if (-not $meta.Installed -or $meta.State -notin @(0,1) -or -not $meta.HiddenRead -or $meta.Hidden) {throw 'Install and open the visible personalDNSfilter app first. Its configuration is not available for this display change.'}
    $remote='/storage/emulated/0/Android/data/dnsfilter.android/files/PersonalDNSFilter/dnsfilter.conf'
    if ($Staged) {$remote+='.firetv-tidy-display.tmp'}
    $folder=Join-Path ([IO.Path]::GetTempPath()) ('firetv-tidy-filter-'+[guid]::NewGuid().ToString('N'));$null=[IO.Directory]::CreateDirectory($folder);$path=Join-Path $folder 'dnsfilter.conf'
    try {
        Assert-ExpectedDeviceIdentity $Identity
        $r=Invoke-Adb -AdbArguments @('-s',$script:Target,'pull',$remote,$path) -AllowFailure
        Assert-ExpectedDeviceIdentity $Identity
        if ($r.Code -ne 0 -or -not (Test-Path -LiteralPath $path -PathType Leaf)) {throw 'Fire OS did not allow reading the personalDNSfilter config. This display repair cannot run on this build; no system display settings were changed.'}
        return ConvertFrom-LocalFilterConfig ([IO.File]::ReadAllBytes($path))
    } finally {if (Test-Path -LiteralPath $path) {Remove-Item -LiteralPath $path -Force};[IO.Directory]::Delete($folder)}
}
function Set-LocalFilterDisplayValue($Record,$Identity,[string]$ExpectedMode) {
    if ($Record.Id -cne 'localfilter/forceAndroidDisplayMode' -or $Record.Exists -isnot [bool] -or -not $Record.Exists -or $Record.Value -cnotin @('none','portrait','landscape')) {throw 'Invalid local filter display value.'}
    $before=Get-LocalFilterConfig $Identity
    if ($before.Mode -cne $ExpectedMode) {throw 'The local filter display preference changed outside this review.'}
    if ($before.Mode -ceq $Record.Value) {return}
    Assert-ExpectedDeviceIdentity $Identity
    if ($script:CancelRequested) {throw 'Display change stopped before the local filter was closed.'}
    # Recovery leaves the filter/VPN running. The config is checked again before replacement.
    $now=Get-LocalFilterConfig $Identity
    if ($now.Base64 -cne $before.Base64) {throw 'The filter config changed during recovery. Nothing was overwritten; read the current preference before retrying.'}
    $updated=Set-LocalFilterConfigText $now.Text $Record.Value
    $bytes=[Text.Encoding]::GetEncoding(28591).GetBytes($updated)
    $folder=Join-Path ([IO.Path]::GetTempPath()) ('firetv-tidy-filter-'+[guid]::NewGuid().ToString('N'));$null=[IO.Directory]::CreateDirectory($folder);$path=Join-Path $folder 'dnsfilter.conf'
    $staged='/storage/emulated/0/Android/data/dnsfilter.android/files/PersonalDNSFilter/dnsfilter.conf.firetv-tidy-display.tmp';$pushed=$false
    try {
        [IO.File]::WriteAllBytes($path,$bytes)
        Assert-ExpectedDeviceIdentity $Identity
        if ($script:CancelRequested) {throw 'Recovery stopped before replacing the configuration. The filter was not closed by this action.'}
        Write-TidyLog 'Recovery: staging the original display preference; the filter stays running.'
        $pushed=$true;$r=Invoke-Adb -AdbArguments @('-s',$script:Target,'push',$path,$staged) -AllowFailure
        Assert-ExpectedDeviceIdentity $Identity
        if ($r.Code -ne 0 -or (Get-LocalFilterConfig $Identity -Staged).Base64 -cne [Convert]::ToBase64String($bytes)) {throw 'The staged filter display config did not verify. The original config was not replaced.'}
        # The app is closed; recheck before replacing even the one reviewed preference.
        if ((Get-LocalFilterConfig $Identity).Base64 -cne $now.Base64) {throw 'The filter config changed before the display write. It was left untouched.'}
        Assert-ExpectedDeviceIdentity $Identity
        if ($script:CancelRequested) {throw 'Display write stopped before replacing the config. Reopen the local filter.'}
        Write-TidyLog 'Recovery: saving the checked preference, then reading it back.'
        $r=Invoke-TV 'mv -f /storage/emulated/0/Android/data/dnsfilter.android/files/PersonalDNSFilter/dnsfilter.conf.firetv-tidy-display.tmp /storage/emulated/0/Android/data/dnsfilter.android/files/PersonalDNSFilter/dnsfilter.conf' -AllowFailure
        Assert-ExpectedDeviceIdentity $Identity
        if ($r.Code -ne 0 -or (Get-LocalFilterConfig $Identity).Base64 -cne [Convert]::ToBase64String($bytes)) {throw 'The saved filter display config did not verify. Use its Undo record after reconnecting.'}
    } finally {
        if ($pushed) {try {Assert-ExpectedDeviceIdentity $Identity;$null=Invoke-TV ('rm -f '+$staged) -AllowFailure} catch {Write-TidyLog 'A staged display config may remain in the filter folder. No cleanup was sent to an unverified TV.'}}
        if (Test-Path -LiteralPath $path) {Remove-Item -LiteralPath $path -Force};[IO.Directory]::Delete($folder)
    }
}
function New-LocalFilterDisplayPlan($Scan) {
    throw 'The display trial has been withdrawn after a reported ADB disconnection. Use Recover local filter for an earlier attempt.'
}
function Get-MaintenanceValue($Operation,$Identity) {
    if ($Operation.Kind -ceq 'ProjectivyPreference') {Assert-ProjectivyPreferenceOperation $Operation;return (Read-ProjectivyPreference $Identity $Operation.Name).Record}
    if ($Operation.Kind -cin @('AppEnabled','AppHidden')) {return Get-RequestedRestoreValue $Operation $Identity}
    if ($Operation.Kind -ceq 'FilterDisplay') {return [pscustomobject]@{Id=$Operation.Name;Exists=$true;Value=(Get-LocalFilterConfig $Identity).Mode}}
    return Get-ScopedSetting $Operation.Name
}
function Set-MaintenanceValue($Operation,$Value,$Identity,[string]$ExpectedMode='') {
    if ($Operation.Kind -ceq 'ProjectivyPreference') {Set-ProjectivyPreference $Operation $Value $Identity $ExpectedMode;return}
    if ($Operation.Kind -cin @('AppEnabled','AppHidden')) {Set-RequestedRestoreValue $Operation $Value $Identity $ExpectedMode;return}
    if ($Operation.Kind -ceq 'FilterDisplay') {Set-LocalFilterDisplayValue $Value $Identity $ExpectedMode;return}
    Set-ScopedSetting $Value
}


function Get-FilterRecoveryMetadata($Identity) {
    Assert-ExpectedDeviceIdentity $Identity
    # A package-specific dump of an absent app can contain no Packages section.
    # Read the full user-state inventory; do not weaken the cleanup parser.
    $reply=Invoke-TV 'dumpsys package' -TimeoutSeconds 90 -AllowFailure
    Assert-ExpectedDeviceIdentity $Identity
    if ($reply.Code -ne 0 -or $reply.Error) {throw 'Could not read installed app state for DNS recovery. No local-filter stop was planned.'}
    $details=ConvertFrom-PackageDump $reply.Out
    if (-not $details.ContainsKey('android') -or -not $details['android'].Installed) {throw 'The installed app inventory is incomplete. No local-filter stop was planned.'}
    if (-not $details.ContainsKey('dnsfilter.android') -or -not $details['dnsfilter.android'].Installed) {return $null}
    return $details['dnsfilter.android']
}
function New-FilterNetworkRecoveryPlan($Scan) {
    Assert-ExpectedDeviceIdentity $Scan.Identity
    $owner=[pscustomobject]@{Id='secure/always_on_vpn_app';Exists=$false;Value=''};$ops=@()
    if ($Scan.Identity.SDK -ge 24) {
        $owner=Get-ScopedSetting 'secure/always_on_vpn_app'
        $lock=Get-ScopedSetting 'secure/always_on_vpn_lockdown'
        if ($owner.Value -and $owner.Value -cne 'dnsfilter.android') {throw 'Another app owns the always-on VPN setting. DNS recovery left that VPN policy alone. Review its VPN options on the TV.'}
        if ($lock.Exists -and $lock.Value -cnotin @('0','1')) {throw 'The VPN blocking policy is unreadable. No recovery changes were sent.'}
        if ($lock.Value -ceq '1' -and $owner.Value -cne 'dnsfilter.android') {throw 'Block-without-VPN is on without an identified local-filter owner. No VPN policy was changed.'}
        if ($owner.Value -ceq 'dnsfilter.android') {
            foreach ($pair in @(@('secure/always_on_vpn_lockdown','0'),@('secure/always_on_vpn_app',''))) {
                $before=if ($pair[0] -like '*lockdown') {$lock} else {$owner};$after=[pscustomobject]@{Id=$pair[0];Exists=$true;Value=$pair[1]}
                if (Test-ScopedMatch $before $after) {continue}
                $ops+=@([pscustomobject]@{Kind='FilterVpnSetting';Name=$pair[0];Label=(Get-ScopedDefinition $pair[0]).Label;Before=$before;After=$after;Status='Pending';UndoStatus='';Error=''})
            }
        }
    }
    $dns=New-LocalFilterDnsPlan $Scan
    $meta=Get-FilterRecoveryMetadata $Scan.Identity
    Assert-ExpectedDeviceIdentity $Scan.Identity
    $filterState=if ($null -eq $meta) {'Not installed for user 0'} elseif ($meta.State -in @(0,1) -and $meta.HiddenRead -and -not $meta.Hidden) {'Installed and visible'} else {'Installed; off, hidden or visibility not confirmed'}
    return [pscustomobject]@{Identity=$Scan.Identity;VpnOwner=$owner;VpnOperations=$ops;DnsOperations=$dns;FilterAppState=$filterState;StopFilter=($null -ne $meta -and $meta.State -in @(0,1) -and $meta.HiddenRead -and -not $meta.Hidden)}
}
function Assert-FilterVpnOwner($Identity,[switch]$RequireLocal) {
    Assert-ExpectedDeviceIdentity $Identity
    $owner=Get-ScopedSetting 'secure/always_on_vpn_app'
    if ($RequireLocal -and $owner.Value -cne 'dnsfilter.android') {throw 'The local filter no longer owns the always-on policy. No VPN policy write was sent.'}
    if ($owner.Value -and $owner.Value -cne 'dnsfilter.android') {throw 'Another always-on VPN was selected outside this review. No VPN policy write was sent.'}
}
function Invoke-FilterNetworkRecovery($Scan,$Plan,[string]$DataRoot,[string]$BackupRoot) {
    if ($Plan.Identity.Id -cne $Scan.Identity.Id -or $Plan.Identity.Fingerprint -cne $Scan.Identity.Fingerprint) {throw 'The DNS recovery review belongs to another TV.'}
    Assert-ExpectedDeviceIdentity $Scan.Identity
    # Re-read the whole review before the first write, including the VPN owner.
    $current=New-FilterNetworkRecoveryPlan $Scan
    if (($current.VpnOperations | ConvertTo-Json -Depth 8 -Compress) -cne ($Plan.VpnOperations | ConvertTo-Json -Depth 8 -Compress) -or
        ($current.DnsOperations | ConvertTo-Json -Depth 8 -Compress) -cne ($Plan.DnsOperations | ConvertTo-Json -Depth 8 -Compress) -or
        -not (Test-ScopedMatch $current.VpnOwner $Plan.VpnOwner) -or $current.StopFilter -ne $Plan.StopFilter) {throw 'DNS or VPN settings changed during review. Read them again; nothing was sent.'}
    if ($script:CancelRequested) {return}
    $receipt=[pscustomobject]@{Schema=1;Kind='FilterNetworkRecovery';CreatedUtc=[DateTime]::UtcNow.ToString('o');Identity=$Scan.Identity;Status='Prepared';VpnRecord='';DnsRecord='';FilterStop='Not requested';Error='';Note='Android setting changes have separate Undo records. Stopping the local filter is intentional and not an uninstall. To resume, open its app and approve/start the local VPN. No internet or advert-blocking result is assumed.'}
    $path=Join-Path $DataRoot ('Diagnostics/Network-recovery/'+[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N')+'.json')
    Write-AtomicJson $path $receipt;Write-TidyLog ('DNS recovery record: '+$path)
    try {
        if (@($Plan.VpnOperations).Count) {$receipt.VpnRecord=Invoke-MaintenancePlan $Scan $Plan.VpnOperations $BackupRoot;Write-AtomicJson $path $receipt}
        if ($script:CancelRequested) {Write-TidyLog 'DNS recovery stopped. Its saved Undo records cover settings already attempted.';return}
        if (@($Plan.DnsOperations).Count) {$receipt.DnsRecord=Invoke-ChangePlan $Scan $Plan.DnsOperations $BackupRoot;Write-AtomicJson $path $receipt}
        if ($script:CancelRequested) {return}
        if ($Scan.Identity.SDK -ge 28 -and (Get-SettingRecord 'private_dns_mode').Value -cne 'off') {throw 'Private DNS off did not verify. The local filter was not stopped.'}
        if ($Scan.Identity.SDK -ge 24) {
            Assert-FilterVpnOwner $Scan.Identity
            $owner=Get-ScopedSetting 'secure/always_on_vpn_app';$lock=Get-ScopedSetting 'secure/always_on_vpn_lockdown'
            if ($owner.Value -or $lock.Value -ceq '1') {throw 'Always-on VPN or its blocking policy is still set. The local filter was not stopped.'}
        }
        Assert-ExpectedDeviceIdentity $Scan.Identity
        if ($script:CancelRequested) {return}
        if ($Plan.StopFilter) {
            $meta=Get-LivePackageMetadata 'dnsfilter.android'
            if (-not $meta.Installed -or $meta.State -notin @(0,1) -or -not $meta.HiddenRead -or $meta.Hidden) {throw 'The local filter app changed before the stop request.'}
            Assert-ExpectedDeviceIdentity $Scan.Identity
            $receipt.FilterStop='Attempting';Write-AtomicJson $path $receipt
            Assert-TidyWriteContinue
            $r=Invoke-TV 'am force-stop --user 0 dnsfilter.android' -AllowFailure
            Assert-ExpectedDeviceIdentity $Scan.Identity
            if ($r.Code -ne 0 -or ($r.Out+' '+$r.Error) -match '(?i)(exception|permission deni|error:)') {throw 'Fire OS refused the local-filter stop. Read its recovery record.'}
            $receipt.FilterStop='Requested';Write-AtomicJson $path $receipt
        }
        $report=Get-NetworkDnsReport
        Write-TidyLog $report
        $dnsSettled=($Scan.Identity.SDK -lt 28 -or ($null -ne $script:LastDnsRead.Observation -and $script:LastDnsRead.Observation.State -ceq 'Inactive'))
        if ($script:LastDnsRead.Vpn.State -ceq 'Reported' -and @($script:LastDnsRead.Vpn.Networks).Count -eq 0 -and $dnsSettled) {
            $receipt.Status='No connected VPN reported'
            Write-TidyLog 'DNS recovery settings verified; no connected VPN is reported. Test normal playback. This check does not prove internet access or remove router filtering. Opening an installed filter again can start its VPN.'
        } else {
            $receipt.Status='Needs network check'
            Write-TidyLog 'DNS recovery settings were saved, but the active DNS/VPN result is not settled. Android can still report broken or active Private DNS while updating. Check DNS / VPN again and test a normal app; internet recovery is not confirmed.'
        }
        Write-AtomicJson $path $receipt
    } catch {$receipt.Status='Unconfirmed';$receipt.Error=$_.Exception.Message;Write-AtomicJson $path $receipt;throw}
}

$script:ProviderTestSnapshot=$null
function Initialize-ProviderTests {
    if ('TidyCompare.Run' -as [type]) {return}
    $refs=@{};if ($PSVersionTable.PSEdition -eq 'Desktop') {$refs=@{ReferencedAssemblies=@('System.dll','System.Core.dll')}}
    Add-Type @refs -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
namespace TidyCompare {
 public sealed class Result {
  public string Name,Host,Status="Waiting",Youtube="Not tested"; public int Attempts,Good; public List<int> Query=new List<int>(),Setup=new List<int>(); public List<double> Speed=new List<double>();
  public readonly List<string> WorkingIPs=new List<string>();public int IpTried;public int ContentRounds,YoutubePasses,CdnPasses;public bool CdnOk;
  public bool Selectable {get{return Attempts==2 && Good==2 && ContentRounds==2 && YoutubePasses==2 && CdnPasses==2 && CdnOk && Youtube=="Both names resolved";}}
  public Result(string n,string h){Name=n;Host=h;}
  public void RecordContentRound(bool youtube,bool cdn){ContentRounds++;if(youtube)YoutubePasses++;if(cdn)CdnPasses++;Youtube=YoutubePasses==ContentRounds?"Both names resolved":"Missing or unconfirmed address";CdnOk=CdnPasses==ContentRounds;}
  public string AddressSummary(){if(Host=="noads.libredns.gr")return "Encrypted hostname only (no plain IPv4 filter).";if(!Selectable)return "Plain IPv4 checks skipped: encrypted provider did not qualify.";return WorkingIPs.Count==0?"No verified plain IPv4 addresses.":("Plain IPv4 replies: "+String.Join(", ",WorkingIPs));}
  public static double Median(IEnumerable<double> src){var a=src.OrderBy(x=>x).ToArray();return a.Length==0?-1:(a[(a.Length-1)/2]+a[a.Length/2])/2;}
  public string Row(){return String.Format(CultureInfo.InvariantCulture,"{0}: {1}/{2} replies | lookup {3} | TLS + connect {4} | sample {5} | YouTube DNS: {6} ({8}/2 rounds) | {7}",Name,Good,Attempts,Format(Median(Query.Select(i=>(double)i)),"ms"),Format(Median(Setup.Select(i=>(double)i)),"ms"),Format(Median(Speed),"Mbps"),Youtube,Status,YoutubePasses);}
  static string Format(double v,string unit){return v<0?"--":v.ToString("0.#",CultureInfo.InvariantCulture)+" "+unit;}
 }
 public sealed class DnsWire {
  static int Word(byte[] b, int i){if(i<0||i+1>=b.Length)throw new InvalidDataException();return (b[i]<<8)|b[i+1];}
  static string Name(byte[] b, ref int pos){var labels=new List<string>();int p=pos,step=0,end=-1,total=0;var seen=new HashSet<int>();for(;;){if(p<0||p>=b.Length||++step>128||!seen.Add(p))throw new InvalidDataException();int n=b[p++];if((n&192)==192){if(p>=b.Length)throw new InvalidDataException();if(end<0)end=p+1;p=((n&63)<<8)|b[p];continue;}if(n>63||p+n>b.Length||(total+=n+1)>255)throw new InvalidDataException();if(n==0){pos=end<0?p:end;return String.Join(".",labels);}labels.Add(Encoding.ASCII.GetString(b,p,n).ToLowerInvariant());p+=n;}}
  public static byte[] Ask(string h,int id){var q=new List<byte>(new byte[]{(byte)(id>>8),(byte)id,1,0,0,1,0,0,0,0,0,0});foreach(var s in h.Split('.')){q.Add((byte)s.Length);q.AddRange(Encoding.ASCII.GetBytes(s));}q.AddRange(new byte[]{0,0,1,0,1});return q.ToArray();}
  public static bool Public(byte[] a){return a.Length==4&&a[0]!=0&&a[0]!=10&&a[0]!=127&&a[0]<224&&!(a[0]==100&&a[1]>=64&&a[1]<=127)&&!(a[0]==169&&a[1]==254)&&!(a[0]==172&&a[1]>=16&&a[1]<=31)&&!(a[0]==192&&(a[1]==168||a[1]==0||a[1]==2))&&!(a[0]==198&&(a[1]==18||a[1]==19||a[1]==51&&a[2]==100))&&!(a[0]==203&&a[1]==0&&a[2]==113);}
  public static IPAddress Parse(byte[] b,string h,int id){if(b.Length<12||Word(b,0)!=id||(Word(b,2)&0xFA0F)!=0x8000||Word(b,4)!=1)throw new InvalidDataException();int p=12;if(Name(b,ref p)!=h||Word(b,p)!=1||Word(b,p+2)!=1)throw new InvalidDataException();p+=4;var alias=new Dictionary<string,string>();var ips=new Dictionary<string,IPAddress>();int count=Word(b,6);if(count>1024)throw new InvalidDataException();for(int j=0;j<count;j++){string owner=Name(b,ref p);int t=Word(b,p),c=Word(b,p+2),len=Word(b,p+8);p+=10;if(p+len>b.Length)throw new InvalidDataException();if(c==1&&t==5){int k=p;string v=Name(b,ref k);if(k!=p+len)throw new InvalidDataException();alias[owner]=v;}if(c==1&&t==1&&len==4){byte[] a=new byte[4];Array.Copy(b,p,a,0,4);if(Public(a))ips[owner]=new IPAddress(a);}p+=len;}for(int j=0;j<16;j++){IPAddress ip;if(ips.TryGetValue(h,out ip))return ip;string n;if(!alias.TryGetValue(h,out n))break;h=n;}return null;}
  public static byte[] Read(Stream stream,int n){if(n<1||n>65535)throw new InvalidDataException();byte[] b=new byte[n];for(int k=0;k<n;){int r=stream.Read(b,k,n-k);if(r<1)throw new EndOfStreamException();k+=r;}return b;}
 }
 public sealed class Run {
  const string TestHost="fsn1-speed.hetzner.com";
  public Result[] Rows={new Result("Control D","p2.freedns.controld.com"),new Result("DNS4EU","noads.joindns4.eu"),new Result("dnsforge","dnsforge.de"),new Result("LibreDNS","noads.libredns.gr"),new Result("AdGuard","dns.adguard-dns.com")};
  volatile bool stopped; public volatile bool Finished; public volatile string Progress="Starting",Report=""; public volatile string Baseline="Not tested"; TcpClient live;Process curl;object gate=new object();
  public static string Recommend(Result[] r){var complete=r.Where(x=>x.Selectable&&x.Query.Count==2&&x.Speed.Count==2).OrderBy(x=>Result.Median(x.Query.Select(n=>(double)n))).ToArray();if(complete.Length<2)return "No ranking: fewer than two providers completed both rounds and the compatibility checks.";var a=complete[0];var b=complete[1];double x1=Result.Median(a.Query.Select(n=>(double)n)),x2=Result.Median(b.Query.Select(n=>(double)n));if(x2-x1<Math.Max(5,x1*0.15)||a.Query.Max()>=b.Query.Min())return "No clear lookup winner among the providers that completed both rounds.";return "Quickest repeatable DNS lookups here: "+a.Name+". This does not make the broadband line faster.";}
  public static string[] TestIPv4(string host){switch(host){
   case "p2.freedns.controld.com":return new[]{"76.76.2.2","76.76.10.2"};
   case "noads.joindns4.eu":return new[]{"86.54.11.13","86.54.11.213"};
   case "dnsforge.de":return new[]{"49.12.67.122","91.99.154.175","176.9.93.198","176.9.1.117"};
   case "dns.adguard-dns.com":return new[]{"94.140.14.14","94.140.15.15"};default:return new string[0];}}
  static int networkVersion;static Run(){try{System.Net.NetworkInformation.NetworkChange.NetworkAddressChanged+=(s,e)=>Interlocked.Increment(ref networkVersion);System.Net.NetworkInformation.NetworkChange.NetworkAvailabilityChanged+=(s,e)=>Interlocked.Increment(ref networkVersion);}catch{}}
  int checkedNetwork;public long CompletedAt;static long Tick(){return Stopwatch.GetTimestamp();}
  public static bool Fresh(bool complete,long ageMs,bool networkSame){return complete && networkSame && ageMs>=0 && ageMs<900000;}
  public bool IsCurrent(){return Fresh(Finished && Progress=="Complete" && CompletedAt>0,(Tick()-CompletedAt)*1000/Stopwatch.Frequency,checkedNetwork==Volatile.Read(ref networkVersion));}
  public bool ProbePlain(string address,string hostName){Check();try{var ip=IPAddress.Parse(address);if(!DnsWire.Public(ip.GetAddressBytes()))return false;
    using(var udp=new UdpClient(AddressFamily.InterNetwork)){udp.Connect(ip,53);int id=Guid.NewGuid().GetHashCode()&65535;var request=DnsWire.Ask(hostName,id);udp.Send(request,request.Length);var timer=Stopwatch.StartNew();while(timer.ElapsedMilliseconds<1000){Check();if(!udp.Client.Poll(75000,SelectMode.SelectRead))continue;
    IPEndPoint peer=null;var data=udp.Receive(ref peer);if(peer==null||!peer.Address.Equals(ip)||peer.Port!=53||data.Length>4096)continue;return DnsWire.Parse(data,hostName,id)!=null;}return false;}}
    catch(OperationCanceledException){throw;}catch(NetworkChangedException){throw;}catch{return false;}}
  public void LimitTo(string[] hosts){if(Finished || hosts==null)throw new InvalidOperationException();Rows=Rows.Where(r=>hosts.Contains(r.Host)).ToArray();}
  public void Cancel(){stopped=true;lock(gate){try{if(live!=null)live.Close();}catch{}try{if(curl!=null&&!curl.HasExited)curl.Kill();}catch{}}}
  sealed class NetworkChangedException:Exception{}
  void Check(){if(stopped)throw new OperationCanceledException();if(checkedNetwork!=Volatile.Read(ref networkVersion))throw new NetworkChangedException();}
  void Wait(IAsyncResult a,int ms){var w=Stopwatch.StartNew();while(!a.AsyncWaitHandle.WaitOne(75)){Check();if(w.ElapsedMilliseconds>=ms)throw new TimeoutException();}Check();}
  public void Start(){checkedNetwork=Volatile.Read(ref networkVersion);Task.Run((Action)Worker);}
  IPAddress Query(string host,string q,out int setup,out int lookup){setup=lookup=0;Check();using(var c=new TcpClient()){lock(gate){Check();live=c;}try{c.SendTimeout=2800;c.ReceiveTimeout=2800;var w=Stopwatch.StartNew();var ar=c.BeginConnect(host,853,null,null);Wait(ar,3500);c.EndConnect(ar);using(var tls=new SslStream(c.GetStream(),false)){var auth=tls.BeginAuthenticateAsClient(host,null,SslProtocols.Tls12,true,null,null);Wait(auth,3500);tls.EndAuthenticateAsClient(auth);setup=(int)w.ElapsedMilliseconds;int id=Guid.NewGuid().GetHashCode()&65535;var bytes=DnsWire.Ask(q,id);w.Restart();tls.WriteByte((byte)(bytes.Length>>8));tls.WriteByte((byte)bytes.Length);tls.Write(bytes,0,bytes.Length);var sz=DnsWire.Read(tls,2);var data=DnsWire.Read(tls,(sz[0]<<8)|sz[1]);lookup=(int)w.ElapsedMilliseconds;return DnsWire.Parse(data,q,id);}}finally{lock(gate){live=null;}}}}
  public static double SpeedResult(string text,int exit){var a=text.Trim().Split(' ');int bytes,code;double total,first;if(exit!=0||a.Length!=4||!Int32.TryParse(a[0],out code)||code!=206||!Int32.TryParse(a[1],out bytes)||bytes!=1048576||!Double.TryParse(a[2],NumberStyles.Float,CultureInfo.InvariantCulture,out first)||!Double.TryParse(a[3],NumberStyles.Float,CultureInfo.InvariantCulture,out total)||Double.IsNaN(first)||Double.IsInfinity(first)||Double.IsNaN(total)||Double.IsInfinity(total)||first<0||total-first<0.001)return -1;return Math.Round(bytes*8/1e6/(total-first),1);}
  double Download(IPAddress ip){Check();if(ip!=null&&!DnsWire.Public(ip.GetAddressBytes()))return -1;bool win=Environment.OSVersion.Platform==PlatformID.Win32NT;string binary=win?Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System),"curl.exe"):"/usr/bin/curl";if(!File.Exists(binary))return -1;var psi=new ProcessStartInfo(binary,"--disable --silent --noproxy * --proto =https --connect-timeout 3 --max-time 8 --max-filesize 1048576 --range 0-1048575 --output "+(win?"NUL":"/dev/null")+" --write-out \"%{http_code} %{size_download} %{time_starttransfer} %{time_total}\" "+(ip==null?"":"--resolve "+TestHost+":443:"+ip+" ")+"https://"+TestHost+"/100MB.bin"){UseShellExecute=false,CreateNoWindow=true,RedirectStandardOutput=true};using(var p=new Process()){p.StartInfo=psi;try{lock(gate){Check();p.Start();curl=p;}while(!p.WaitForExit(80))Check();Check();return SpeedResult(p.StandardOutput.ReadToEnd(),p.ExitCode);}finally{lock(gate){try{if(!p.HasExited)p.Kill();}catch{}curl=null;}}}}
  public static string Error(Exception e){if(e is TimeoutException)return "Timed out";if(e is AuthenticationException)return "TLS verification failed";if(e is SocketException||e is IOException)return "Connection or DNS reply unavailable";return "Test unavailable";}
  void Worker(){try{Progress="Checking PC download";double baseline=Download(null);Baseline=baseline<0?"Unavailable":baseline.ToString("0.#",CultureInfo.InvariantCulture)+" Mbps";if(Rows.Length==0)throw new InvalidOperationException();int offset=(int)((uint)Guid.NewGuid().GetHashCode()%(uint)Rows.Length);for(int round=0;round<2;round++){for(int j=0;j<Rows.Length;j++){Check();var p=Rows[(offset+(round==0?j:Rows.Length-1-j))%Rows.Length];Progress=p.Name+", round "+(round+1)+" of 2";int s,l;p.Attempts++;try{var ip=Query(p.Host,TestHost,out s,out l);if(ip==null){p.Status="No usable test-server address";continue;}p.Good++;p.Setup.Add(s);p.Query.Add(l);bool a=false,b=false,cdn=false;
       try{a=Query(p.Host,"www.youtube.com",out s,out l)!=null;}catch(OperationCanceledException){throw;}catch(NetworkChangedException){throw;}catch{Check();}
       try{b=Query(p.Host,"youtubei.googleapis.com",out s,out l)!=null;}catch(OperationCanceledException){throw;}catch(NetworkChangedException){throw;}catch{Check();}
       try{cdn=Query(p.Host,"cdn.jsdelivr.net",out s,out l)!=null;}catch(OperationCanceledException){throw;}catch(NetworkChangedException){throw;}catch{Check();}
       p.RecordContentRound(a&&b,cdn);double speed=Download(ip);if(speed>=0)p.Speed.Add(speed);p.Status=speed<0?"Download unavailable":"Completed";}catch(OperationCanceledException){throw;}catch(Exception e){Check();p.Status=Error(e);}}}
  foreach(var p in Rows){if(!p.Selectable)continue;foreach(string addr in TestIPv4(p.Host)){Check();Progress=p.Name+", checking router addresses";p.IpTried++;if(ProbePlain(addr,"example.com") && ProbePlain(addr,"www.youtube.com") && ProbePlain(addr,"youtubei.googleapis.com") && ProbePlain(addr,"cdn.jsdelivr.net"))p.WorkingIPs.Add(addr);}}
  Check();Progress=checkedNetwork==Volatile.Read(ref networkVersion)?"Complete":"Network changed; test again";CompletedAt=Tick();}catch(OperationCanceledException){Progress="Stopped";}catch(NetworkChangedException){Progress="Network changed; test again";}catch(Exception){Progress="Incomplete";}finally{var sb=new StringBuilder();sb.AppendLine("PC network test | "+Progress+" | baseline download: "+Baseline);foreach(var p in Rows){sb.AppendLine(p.Row());if(Progress=="Complete")sb.AppendLine("  TizenTube CDN: "+(p.CdnPasses+"/2 rounds confirmed")+". "+p.AddressSummary());}sb.AppendLine(Progress=="Complete"?Recommend(Rows):"No recommendation from an incomplete test.");sb.Append("Lookup is measured after TLS connects. Download is a short HTTPS sample, not line capacity or Fire TV speed. Repeated DNS checks do not prove video playback or which video adverts will play. No settings changed.");Report=sb.ToString();Finished=true;}}
 }
}
'@
}

function Get-CurrentDnsTest([string]$HostName) {
    if ($HostName -cin $script:PlaybackExcludedHosts) {return}
    $snapshot=Get-Variable ProviderTestSnapshot -Scope Script -ErrorAction SilentlyContinue
    if ($null -eq $snapshot -or $null -eq $snapshot.Value -or -not $snapshot.Value.IsCurrent()) {return}
    foreach ($row in $snapshot.Value.Rows) {if ($row.Host -ceq $HostName -and $row.Selectable) {return $row}}
}
