# Automatic requested setup; its watcher lives only in this PC app.
Set-StrictMode -Version 2.0
# No change mode is armed when the app starts. A reviewed run and a watcher
# opt-in are transient and belong to the selected TV, not every future scan.
$script:AutomaticSetup=$false;$script:AutomaticActive=$false;$script:AutomaticDnsId=''
$script:MediaWatchOn=$false;$script:AutomaticWatchIdentity=$null;$script:AutomaticWatchPackages=@()
$script:AutomaticPreferencesPath='';$script:UpgradeNotice='';$script:LegacyAutoPaused=$false
function Initialize-AutomaticSetup([string]$DataRoot) {
    $script:AutomaticSetup=$false;$script:AutomaticActive=$false;$script:MediaWatchOn=$false
    $script:AutomaticWatchIdentity=$null;$script:AutomaticWatchPackages=@();$script:AutomaticDnsId=''
    $script:UpgradeNotice='';$script:LegacyAutoPaused=$false
    $script:AutomaticPreferencesPath=Join-Path $DataRoot 'automatic-setup.json'
    if (-not (Test-Path -LiteralPath $script:AutomaticPreferencesPath -PathType Leaf)) {return}
    try {
        $p=Get-Content -LiteralPath $script:AutomaticPreferencesPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($p.Schema -notin @(1,2) -or -not $p.PSObject.Properties['DnsId'] -or $p.DnsId -isnot [string]) {throw 'Invalid saved DNS preference.'}
        if ($p.Schema -eq 1 -and (-not $p.PSObject.Properties['On'] -or $p.On -isnot [bool])) {throw 'Invalid older Apps & DNS preference.'}
        if ($p.DnsId) {$null=Get-PublicDnsProvider $p.DnsId -IncludeRetired}
        $script:AutomaticDnsId=$p.DnsId
        $script:LegacyAutoPaused=if ($p.Schema -eq 1) {$p.On} elseif ($p.PSObject.Properties['LegacyAutoPaused']) {$p.LegacyAutoPaused -eq $true} else {$false}
        if ($script:LegacyAutoPaused) {$script:UpgradeNotice='Upgrade: the old setup-on-connect option is paused. Your DNS choice and Undo records stay. Scans only read. Apply a review when you want a change.'}
        if ($p.Schema -eq 1) {
            try {Save-AutomaticSetupPreferences}
            catch {$script:UpgradeNotice+=' The saved file could not be migrated, so older versions may still use its old preference.'}
        }
    } catch {
        $script:UpgradeNotice='The old DNS preference could not be read. No setup is enabled. Check the DNS page before applying a change.'
        Write-TidyLog $script:UpgradeNotice
    }
}
function Save-AutomaticSetupPreferences {
    if ($script:AutomaticPreferencesPath) {
        Write-AtomicJson $script:AutomaticPreferencesPath ([pscustomobject]@{Schema=2;DnsId=$script:AutomaticDnsId;LegacyAutoPaused=[bool]$script:LegacyAutoPaused})
    }
}
function Reset-MediaWatch {
    $script:MediaWatchOn=$false;$script:AutomaticWatchIdentity=$null;$script:AutomaticWatchPackages=@()
}
function Suspend-AutomaticSetup([string]$Reason) {
    $wasOn=$script:AutomaticSetup -or $script:MediaWatchOn;$script:AutomaticSetup=$false
    Reset-MediaWatch
    if ($wasOn) {Write-TidyLog ('Setup stopped. '+$Reason)}
}
function Assert-AutomaticFireTV($Identity) {
    if ($Identity.Manufacturer -inotmatch '^Amazon$' -or $Identity.Model -cnotmatch '^AFT[A-Za-z0-9_.-]+$') {throw 'This setup only runs on an identified Amazon Fire TV.'}
    Assert-ExpectedDeviceIdentity $Identity;Assert-TidyWriteContinue
    if ($script:AutomaticActive -and -not $script:AutomaticSetup) {throw 'Apps & DNS is paused.'}
}
function Get-AutomaticOffPackages($Scan) {
    $names=@('com.amazon.bueller.music','com.amazon.bueller.photos','com.netflix.ninja','com.netflix.mediaclient')
    foreach ($row in $Scan.Rows) {$role=Get-RequestedAppRole $row.Package $Scan.Identity;if ($null -ne $role -and $role.id -ceq 'freeview' -and $row.Package -cin @($role.packages)) {$names+=@($row.Package)}}
    return @($names | Select-Object -Unique)
}
function Get-AutomaticOffCandidates($Scan) {
    $wanted=@(Get-AutomaticOffPackages $Scan)
    return @($Scan.Rows | Where-Object {$_.Package -cin $wanted -and $_.CanChange -and $_.State -in @(0,1) -and -not $_.Hidden})
}
function Get-MediaWatchPackages($Scan) {
    $wanted=@(Get-AutomaticOffPackages $Scan)
    return @($Scan.Rows | Where-Object {$_.Package -cin $wanted -and ($_.State -in @(2,3,4) -or $_.Hidden -or $_.CanChange)} | ForEach-Object Package)
}
function Invoke-AutomaticKeepOff($Scan,[string]$BackupRoot) {
    if (-not $script:AutomaticSetup) {throw 'Apps & DNS is paused.'}
    Assert-AutomaticFireTV $Scan.Identity
    $wanted=@(Get-AutomaticOffPackages $Scan)
    $eligible=@(Get-AutomaticOffCandidates $Scan | ForEach-Object Package)
    if ($eligible.Count) {
        Write-TidyLog ('Keeping requested apps off: '+($eligible -join ', '));$ops=New-ChangePlan $Scan $eligible
        if ($ops.Count) {try {$null=Invoke-ChangePlan $Scan $ops $BackupRoot} finally {$script:LastChange=[DateTime]::UtcNow}}
        Assert-AutomaticFireTV $Scan.Identity;$Scan=Get-DeviceScan
    }
    if ($script:MediaWatchOn) {
        $script:AutomaticWatchIdentity=$Scan.Identity
        $script:AutomaticWatchPackages=@(Get-MediaWatchPackages $Scan)
    }
    foreach ($row in @($Scan.Rows | Where-Object {$_.Package -cin $wanted -and $_.State -in @(0,1) -and -not $_.Hidden -and -not $_.CanChange})) {Write-TidyLog ('Cannot keep '+$row.Label+' off on this build: '+$row.Description)}
    return $Scan
}
function Invoke-AutomaticProjectivy($Scan,[string]$DataRoot,[string]$BackupRoot) {
    Set-TidyProgress 'CheckingProjectivy'
    Assert-AutomaticFireTV $Scan.Identity;$definition=Get-LauncherDefinition 'projectivy'
    if ($Scan.Identity.SDK -lt $definition.MinSdk) {Write-TidyLog 'Your supplied Projectivy APK needs API 23+. No alternative APK was substituted.';return}
    $apk=Get-PinnedApk 'projectivy' (Join-Path $DataRoot 'Downloads');$existing=@($Scan.Rows | Where-Object Package -CEQ $definition.Package)
    if ($existing.Count) {
        Set-TidyProgress 'SavingProjectivy'
        Assert-AutomaticFireTV $Scan.Identity;$before=Get-InstalledProjectivyApk $Scan.Identity (Join-Path $DataRoot 'Projectivy-APK-backups')
        if ($before.Sha256 -ceq $definition.Sha256) {
            $restore=@(New-RequestedRestoreOperations $existing[0])
            if ($restore.Count) {$path=Invoke-MaintenancePlan $Scan $restore $BackupRoot;$r=Read-MaintenanceRecord $path;if (@($r.Operations | Where-Object Status -CNE 'Done').Count) {throw 'Projectivy could not be turned on. Its record is in Undo.'}}
            $script:ProjectivyConflict=$null
            Assert-SuppliedProjectivyInstalled $Scan.Identity $DataRoot
            Write-TidyLog 'Projectivy: exact supplied APK already installed; no reinstall.';return $true
        }
        # Replace while the old copy stays off. Restore only after the installed bytes match.
        try {
            Set-TidyProgress 'CheckingSignature'
            if (Test-KnownProjectivySigningConflict $Scan.Identity $before.Sha256 (Join-Path $DataRoot 'Install-receipts')) {throw (New-ProjectivySigningException)}
            $null=Install-KnownLauncher $Scan 'projectivy' $apk (Join-Path $DataRoot 'Install-receipts') -ReplaceSuppliedProjectivy -ExpectedInstalledSha256 $before.Sha256 -BeforeApkPath $before.Path -RestoreSuppliedProjectivy
        } catch {
            if (-not $_.Exception.Data['ProjectivySigningConflict']) {throw}
            $script:ProjectivyConflict=[pscustomobject]@{Id=$Scan.Identity.Id;Fingerprint=$Scan.Identity.Fingerprint;BeforeHash=$before.Sha256}
            Write-TidyLog 'Projectivy needs replacement because Android refused its signing key. The installed app has been kept. Open Projectivy in Tidy to review Replace & reset; this deletes its saved layout/settings.'
            return $false
        }
        Assert-AutomaticFireTV $Scan.Identity;$fresh=Get-DeviceScan
        $updated=@($fresh.Rows | Where-Object Package -CEQ $definition.Package)
        if ($updated.Count -ne 1) {throw 'The installed Projectivy state is unreadable after replacement.'}
        $restore=@(New-RequestedRestoreOperations $updated[0])
        if ($restore.Count) {$path=Invoke-MaintenancePlan $fresh $restore $BackupRoot;$r=Read-MaintenanceRecord $path;if (@($r.Operations | Where-Object Status -CNE 'Done').Count) {throw 'The exact Projectivy file installed, but turning it on was not verified. See Undo.'}}
    } else {$null=Install-KnownLauncher $Scan 'projectivy' $apk (Join-Path $DataRoot 'Install-receipts') -SkipExisting}
    $script:LastChange=[DateTime]::UtcNow
    $script:ProjectivyConflict=$null
    Assert-SuppliedProjectivyInstalled $Scan.Identity $DataRoot
    return $true
}
function Get-AutomaticDnsChoice($Mode,$HostRecord) {
    if ($script:AutomaticDnsId) {return [pscustomobject]@{Provider=(Get-PublicDnsProvider $script:AutomaticDnsId -IncludeRetired);Source='saved Windows preference'} }
    $p=if ($Mode.Exists -and $Mode.Value -ceq 'hostname' -and $HostRecord.Exists) {Find-PublicDnsProvider $HostRecord.Value -IncludeRetired} else {$null}
    if ($null -ne $p) {return [pscustomobject]@{Provider=$p;Source='recognised strict DNS on this TV'}}
    return [pscustomobject]@{Provider=(Get-PublicDnsProvider 'controld');Source='first-use fallback'}
}
function Get-AutomaticDnsProvider {
    # An old choice must reach the existing recovery checks instead of falling back to Control D.
    if ($script:AutomaticDnsId) {return Get-PublicDnsProvider $script:AutomaticDnsId -IncludeRetired}
    $mode=Get-SettingRecord 'private_dns_mode';$hostRecord=Get-SettingRecord 'private_dns_specifier'
    $p=(Get-AutomaticDnsChoice $mode $hostRecord).Provider
    if ($p.Id -ceq 'mullvad' -or $null -ne (Get-CurrentDnsTest $p.HostName)) {$script:AutomaticDnsId=$p.Id;Save-AutomaticSetupPreferences};return $p
}
function Get-AutomaticSetupPreview($Scan) {
    Assert-AutomaticFireTV $Scan.Identity
    $script:DwellPreviewDns=[pscustomobject]@{Current='Not read';Proposed='Keep current'}
    $script:DwellPreviewApps=New-Object 'System.Collections.Generic.List[object]'
    $lines=New-Object 'System.Collections.Generic.List[string]'
    $lines.Add("$($Scan.Identity.Model) | Android API $($Scan.Identity.SDK) | $($Scan.Identity.Build)")
    $lines.Add('Preview only. No apps, DNS, or Apps & DNS preference are changed by this review.')
    $lines.Add('')
    $willTurnOff=@(Get-AutomaticOffCandidates $Scan)
    $offNames=@($willTurnOff | ForEach-Object Package)
    $offVerb=if ($Scan.PSObject.Properties['PackageMethod'] -and $Scan.PackageMethod -ceq 'Hide') {'Try hiding'} else {'Turn off'}
    foreach ($row in $willTurnOff) {
        $lines.Add(('{0}: {1} [{2}]' -f $offVerb,$row.Label,$row.Package))
        $script:DwellPreviewApps.Add([pscustomobject]@{Package=$row.Package;Label=$row.Label;Current='Installed';Proposed=$(if($offVerb -eq 'Try hiding'){'Hide (trial)'}else{'Disable'})})
    }
    if (-not $willTurnOff.Count) {$lines.Add('No currently eligible requested media apps to turn off.')}
    $wanted=@(Get-AutomaticOffPackages $Scan)
    foreach ($row in @($Scan.Rows | Where-Object {$_.Package -cin $wanted -and $_.Package -cnotin $offNames})) {
        $reason=if ($row.Hidden -or $row.State -in @(2,3,4)) {'already off or hidden'} else {'unavailable or protected'}
        $lines.Add(('Leave {0}: {1}.' -f $row.Label,$reason))
        $state=if($row.Hidden){'Hidden'}elseif($row.State -in @(2,3,4)){'Disabled'}elseif($row.State -in @(0,1)){'Installed'}else{'Not verified'}
        $script:DwellPreviewApps.Add([pscustomobject]@{Package=$row.Package;Label=$row.Label;Current=$state;Proposed='Keep'})
    }
    $lines.Add('')
    # Dwell is independent of Projectivy. Leave any existing launcher and
    # its data alone in ordinary setup; explicit Launcher options retain the
    # separately reviewed install/update, Home and recovery functions.
    $projectivyRow=@($Scan.Rows | Where-Object Package -CEQ 'com.spocky.projengmenu' | Select-Object -First 1)
    if($projectivyRow.Count){
        $projectivyPreview=[pscustomobject]@{Package='com.spocky.projengmenu';Label='Projectivy';Current=$(if($projectivyRow[0].Hidden){'Hidden'}elseif($projectivyRow[0].State -in @(2,3,4)){'Disabled'}elseif($projectivyRow[0].State -in @(0,1)){'Installed'}else{'Not verified'});Proposed='Keep'}
        $script:DwellPreviewApps.Add($projectivyPreview)
    }
    $lines.Add('Projectivy: kept unchanged. Install or update separately under Launcher if wanted.')
    $appPlan=New-RequestedAppSetupPlan $Scan
    foreach ($entry in $appPlan.Entries) {
        $action=if (-not $entry.Available) {'skip: '+$entry.State} elseif (-not $entry.Needed) {'already on; keep the installed version'} elseif ($entry.Kind -ceq 'Restore') {'restore the installed app'} else {'download, check and install if still missing'}
        $lines.Add(($entry.Label+': '+$action+'.'))
        $pkg=if($entry.PSObject.Properties['Package']){[string]$entry.Package}else{''}
        $existing=@($Scan.Rows | Where-Object Package -CEQ $pkg | Select-Object -First 1)
        $current=if($existing.Count){if($existing[0].Hidden){'Hidden'}elseif($existing[0].State -in @(2,3,4)){'Disabled'}elseif($existing[0].State -in @(0,1)){'Installed'}else{'Not verified'}}elseif($pkg){'Not installed'}else{'Not verified'}
        $proposed=if(-not $entry.Available -or -not $entry.Needed){'Keep'}elseif($entry.Kind -ceq 'Restore'){'Restore'}else{'Install if missing'}
        $script:DwellPreviewApps.Add([pscustomobject]@{Package=$pkg;Label=$entry.Label;Current=$current;Proposed=$proposed})
    }
    $lines.Add('')
    if ($Scan.Identity.SDK -lt 28) {$script:DwellPreviewDns.Current='Unavailable';$script:DwellPreviewDns.Proposed='No change';$lines.Add('Private DNS: unavailable on this Android version. No local VPN would be installed.')}
    else {
        try {
            $vpn=Get-LiveVpnObservation $Scan.Identity
            if ($vpn.State -cne 'Reported' -or @($vpn.Networks).Count) {$lines.Add('Private DNS: skip because a VPN is connected or its status is unclear.')}
            else {
                $mode=Get-SettingRecord 'private_dns_mode';$hostRecord=Get-SettingRecord 'private_dns_specifier'
                $script:DwellPreviewDns.Current=if($mode.Value -ceq 'hostname'){if($hostRecord.Value){[string]$hostRecord.Value}else{'Hostname unavailable'}}elseif($mode.Value -ceq 'off'){'Off'}elseif($mode.Value -ceq 'opportunistic' -or -not $mode.Value){'Automatic'}else{'Not verified'}
                $choice=Get-AutomaticDnsChoice $mode $hostRecord;$provider=$choice.Provider
                if ($provider.Id -ceq 'mullvad') {
                    $recorded=Find-PublicDnsProvider $hostRecord.Value -IncludeRetired
                    if ($mode.Value -ceq 'hostname' -and $null -ne $recorded -and $recorded.Id -ceq 'mullvad') {$script:DwellPreviewDns.Proposed='Off';$lines.Add('Private DNS: turn off the exact retired Mullvad Base setting and pause Apps & DNS. No replacement would be tried.')}
                    else {$lines.Add('Private DNS: saved Mullvad Base is retired. Pause Apps & DNS without setting a replacement.')}
                } elseif ($null -eq (Get-CurrentDnsTest $provider.HostName)) {
                    $lines.Add('Private DNS: current settings will be kept. Run Test providers to review '+$provider.Label+'.')
                } else {
                    $currentMode=if ($mode.Exists -and $mode.Value) {$mode.Value} else {'not set'}
                    $currentHost=if ($hostRecord.Exists -and $hostRecord.Value) {$hostRecord.Value} else {'not set'}
                    $script:DwellPreviewDns.Proposed=[string]$provider.Label;$lines.Add('Private DNS: '+$provider.Label+' | '+$provider.HostName+' ('+$choice.Source+').')
                    if ($currentMode -ceq 'hostname' -and $currentHost -ceq $provider.HostName) {$lines.Add('The saved mode and hostname already match; no DNS settings write is planned.')}
                    else {$lines.Add(('Current: {0} | {1}. If reapplied: hostname mode | {2}.' -f $currentMode,$currentHost,$provider.HostName))}
                    if ($mode.Value -ceq 'hostname' -and $hostRecord.Value -and $null -eq (Find-PublicDnsProvider $hostRecord.Value -IncludeRetired)) {
                        $lines.Add('This would replace a custom DNS hostname. Cancel this review if you want to retain it.')
                    }
                }
            }
        } catch {$lines.Add('Private DNS: could not finish reading the settings. No DNS change was made in this preview.')}
    }
    Assert-AutomaticFireTV $Scan.Identity
    $lines.Add('')
    $lines.Add('Later steps are rechecked before use. A missing app or a refused step can leave other work in place. Undo covers recorded settings and app state changes, not new APK installs.')
    return $lines -join [Environment]::NewLine
}
function Stop-AutomaticStrictDns($Scan,[string]$BackupRoot,[string]$ExpectedHost) {
    Assert-AutomaticFireTV $Scan.Identity;$before=Get-SettingRecord 'private_dns_mode';$hostRecord=Get-SettingRecord 'private_dns_specifier'
    if ($before.Value -cne 'hostname') {return}
    if ($hostRecord.Value -cne $ExpectedHost) {throw 'The DNS hostname changed outside this setup. Recovery left that choice alone.'}
    Assert-PublicDnsVpnClear $Scan.Identity
    $off=[pscustomobject]@{Kind='Setting';Name='private_dns_mode';Label='Recover failed Private DNS';Before=$before;After=[pscustomobject]@{Name='private_dns_mode';Exists=$true;Value='off';ExpectedDnsHost=$ExpectedHost};Status='Pending';UndoStatus='';Error=''}
    Assert-AutomaticFireTV $Scan.Identity
    try {$path=Invoke-ChangePlan $Scan @($off) $BackupRoot;$record=Read-UndoJournal $path;if ($record.Operations[0].Status -cne 'Done') {throw 'DNS-off recovery was not verified. Keep its Undo record and check Activity.'}}
    finally {$script:LastChange=[DateTime]::UtcNow}
}
function Invoke-AutomaticDns($Scan,[string]$BackupRoot,[object[]]$ReviewedOperations=$null) {
    Set-TidyProgress 'ReadingDns'
    Assert-AutomaticFireTV $Scan.Identity
    if ($Scan.Identity.SDK -lt 28) {Write-TidyLog 'Private DNS is unavailable on this Android version. No local VPN was installed.';return}
    $vpn=Get-LiveVpnObservation $Scan.Identity
    if ($vpn.State -cne 'Reported' -or @($vpn.Networks).Count) {
        if ($null -ne $ReviewedOperations) {throw 'VPN state is no longer clear. Nothing was changed by this DNS step.'}
        Write-TidyLog 'Private DNS skipped: a connected VPN is present or its state is unreadable. DNS was not layered over it.';return
    }
    $p=Get-AutomaticDnsProvider
    if ($p.Id -cne 'mullvad' -and $null -eq (Get-CurrentDnsTest $p.HostName)) {
        if ($null -ne $ReviewedOperations) {throw 'Provider verification expired. No DNS setting was changed. Run Test providers again.'}
        Write-TidyLog 'Private DNS skipped: no current successful check for the saved provider. Existing DNS settings are unchanged.';return
    }
    $choice=Get-Variable DnsProviderChoice -Scope Script -ErrorAction SilentlyContinue
    if ($null -ne $choice -and $null -ne $choice.Value) {foreach ($item in $choice.Value.Items) {if ($item.Id -ceq $p.Id) {$choice.Value.SelectedItem=$item;break}}}
    try {Assert-PublicDnsProviderAvailable $p} catch {
        if ($p.Id -ceq 'mullvad') {
            $savedHost=Get-SettingRecord 'private_dns_specifier'
            $savedPreset=Find-PublicDnsProvider $savedHost.Value -IncludeRetired
            if ($null -ne $savedPreset -and $savedPreset.Id -ceq $p.Id) {
                # Identify Base regardless of case/final dot, then guard the exact recorded value.
                Stop-AutomaticStrictDns $Scan $BackupRoot $savedHost.Value
            }
            Suspend-AutomaticSetup 'Mullvad public DNS has closed. Its matching strict DNS choice was switched off if present. Choose another provider.'
        }
        throw
    }
    if ($null -ne $ReviewedOperations) {$ops=@($ReviewedOperations)} else {$ops=New-ChangePlan $Scan @() -DnsProviderId $p.Id}
    $path=''
    if ($ops.Count) {
        Set-TidyProgress 'ApplyingDns';Assert-AutomaticFireTV $Scan.Identity
        try {$path=Invoke-ChangePlan $Scan $ops $BackupRoot}
        finally {$script:LastChange=[DateTime]::UtcNow}
        if (@((Read-UndoJournal $path).Operations | Where-Object Status -CNE 'Done').Count) {throw 'The DNS setting change was not verified. See Activity and its Undo record.'}
    }
    Set-TidyProgress 'CheckingDns'
    $observation=$null;$watch=[Diagnostics.Stopwatch]::StartNew()
    do {
        Assert-AutomaticFireTV $Scan.Identity;$network=Invoke-TV 'dumpsys connectivity';$observation=Get-PrivateDnsObservation $network.Out $p.HostName
        if ($observation.State -ceq 'Reported active' -and $observation.ValidationState -ceq 'Validated') {break}
        if ($watch.Elapsed.TotalSeconds -ge 8) {break}
        Update-TidyUI;[Threading.Thread]::Sleep(250)
    } while ($true)
    if ($observation.State -ceq 'Broken') {
        Stop-AutomaticStrictDns $Scan $BackupRoot $p.HostName
        Suspend-AutomaticSetup ('Android reported broken '+$p.Label+' DNS. Private DNS was switched off with an Undo record. Test normal playback.')
        throw 'Private DNS failed: Android reported a broken resolver. No other provider or local VPN was tried.'
    }
    Write-TidyLog ($p.Label+': '+(Get-PrivateDnsStatusText $observation)+'. '+$(if ($path) {'Saved changes have an Undo record.'} else {'Saved values already matched.'}))
    $notice=Get-MullvadDnsNotice $p.HostName;if ($notice) {Write-TidyLog $notice}
}
function Invoke-AutomaticSetup($Scan,[string]$DataRoot,[string]$BackupRoot) {
    foreach ($name in @('Demo','StartupCheck')) {
        $preview=Get-Variable $name -Scope Script -ErrorAction SilentlyContinue
        if ($null -ne $preview -and [bool]$preview.Value) {Write-TidyLog 'Preview mode: automatic TV changes are off.';return $Scan}
    }
    if (-not $script:AutomaticSetup -or $script:CancelRequested) {return $Scan}
    Assert-AutomaticFireTV $Scan.Identity
    if ($script:AutomaticActive) {throw 'Apps & DNS is already running.'}
    $script:AutomaticActive=$true;$failedSteps=New-Object 'System.Collections.Generic.List[string]'
    Write-TidyLog 'Apps & DNS tasks: requested apps off, missing requested apps and selected DNS. Projectivy is kept unchanged.'
    try {
        Set-TidyProgress 'CheckingRequestedApps'
        Set-TidyProgress 'KeepingAppsOff'
        $Scan=Invoke-AutomaticKeepOff $Scan $BackupRoot
        foreach ($id in @('tizentube','sendfiles','filemanager','stremio','dns')) {
            Assert-AutomaticFireTV $Scan.Identity
            try {
                if ($id -ceq 'dns') {Invoke-AutomaticDns $Scan $BackupRoot}
                else {
                    Set-TidyProgress 'CheckingRequestedApps'
                    $plan=New-RequestedAppSetupPlan $Scan;$entry=@($plan.Entries | Where-Object Id -CEQ $id)[0]
                    if (-not $entry.Available) {Write-TidyLog ($entry.Label+': skipped - '+$entry.State+'. '+$entry.Detail);continue}
                    if (-not $entry.Needed) {Write-TidyLog ($entry.Label+': already installed; no reinstall.');continue}
                    $receiptPath=Invoke-RequestedAppSetup $Scan $plan @($id) $DataRoot $BackupRoot
                    $receipt=Get-Content -LiteralPath $receiptPath -Raw -Encoding UTF8 | ConvertFrom-Json
                    if (-not $receipt.Finished) {throw ($entry.Label+' was not fully verified. See '+$receiptPath)}
                    $script:LastChange=[DateTime]::UtcNow
                }
            } catch {
                $failedSteps.Add($id);Write-TidyLog ('Automatic '+$id+' failed: '+$_.Exception.Message+"`r`n"+$_.ScriptStackTrace)
                if (-not $script:AutomaticSetup -or $script:CancelRequested) {throw}
                Assert-AutomaticFireTV $Scan.Identity
            }
        }
        Set-TidyProgress 'FinishingSetup'
        Assert-AutomaticFireTV $Scan.Identity;$Scan=Get-DeviceScan
        if ($failedSteps.Count) {$script:TaskOutcome='Connected. Some app/DNS tasks need attention; see Activity.';Write-TidyLog ('Apps & DNS tasks finished with '+$failedSteps.Count+' failed step(s): '+($failedSteps -join ', ')+'. A failed step is not installed/applied.')}
        else {Write-TidyLog 'Apps & DNS tasks finished. Individual results are above.'}
        Write-TidyLog 'This review ran once. It did not turn on monitoring for future scans.'
        return $Scan
    } catch {Suspend-AutomaticSetup 'The run stopped. Attempted changes keep their records; no interrupted write will be replayed.';throw}
    finally {$script:AutomaticActive=$false}
}
function Test-AutomaticKeepOffNeeded($Identity,[string[]]$Packages) {
    if (-not $script:AutomaticSetup) {return $false}
    Assert-AutomaticFireTV $Identity;$enabled=ConvertFrom-PackageList (Invoke-TV 'pm list packages -e --user 0').Out
    if (-not $enabled.ContainsKey('android')) {throw 'The background app read is incomplete. No change was sent.'}
    Assert-AutomaticFireTV $Identity
    foreach ($pkg in $Packages) {if ($enabled.ContainsKey($pkg)) {return $true}}
    return $false
}
