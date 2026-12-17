$script:AdBlockTab=New-Object Windows.Forms.TabPage('Ad blocking')
$adLayout=New-Object Windows.Forms.TableLayoutPanel
$adLayout.Dock='Fill';$adLayout.ColumnCount=1;$adLayout.RowCount=5;$adLayout.Padding='12,8,12,8'
Add-PixelRow $adLayout 62;Add-PixelRow $adLayout 170;Add-PixelRow $adLayout 125;Add-PixelRow $adLayout 42;Add-PercentRow $adLayout 100
$script:AdBlockTab.Controls.Add($adLayout)
$script:AdBlockStatus=New-Text 'Connect to check DNS and VPN status.'
$script:AdBlockStatus.Dock='Fill';$script:AdBlockStatus.AutoSize=$false;$adLayout.Controls.Add($script:AdBlockStatus,0,0)
$adButtons=New-Flow
$adAuto=New-Button 'Suggested ads / privacy setup' 245
$installFilter=New-Button 'Set up local ad filter...' 215
$tryDns=New-Button 'Apply selected DNS...' 210
$script:DnsProviderChoice=New-Object Windows.Forms.ComboBox
$script:DnsProviderChoice.DropDownStyle='DropDownList';$script:DnsProviderChoice.DisplayMember='Label';$script:DnsProviderChoice.Width=395;$script:DnsProviderChoice.DropDownWidth=490;$script:DnsProviderChoice.Margin='4,6,4,4'
$null=$script:DnsProviderChoice.Items.Add([pscustomobject]@{Id='';Label='Choose a public ad-blocking DNS provider'})
foreach ($provider in $script:PublicDnsProviders) {$null=$script:DnsProviderChoice.Items.Add($provider)}
$script:DnsProviderChoice.SelectedIndex=0;$script:ControlsWhileBusy.Add($script:DnsProviderChoice)
function Get-SelectedDnsProviderId {
    if ($null -eq $script:DnsProviderChoice.SelectedItem -or -not $script:DnsProviderChoice.SelectedItem.Id) {throw 'Choose a public DNS provider in the Ad blocking tab first.'}
    return [string]$script:DnsProviderChoice.SelectedItem.Id
}
function Update-DnsProviderDetails {
    $selected=$script:DnsProviderChoice.SelectedItem
    $common='Check DNS / VPN only reads. The other buttons show what would change before asking you to apply. Choosing a provider here saves only the PC preference. DNS filtering cannot remove every advert.'
    if ($null -eq $selected -or -not $selected.Id) {
        $adText.Text=$common
        if ($script:AutomaticDnsId -ceq $script:RetiredMullvadDns.Id) {
            $adText.Text="The saved Mullvad Base service has closed. Choose a new provider before running Apps & DNS.`r`n"+$common
        } elseif ($script:AutomaticDnsId) {
            $savedProvider=Get-PublicDnsProvider $script:AutomaticDnsId
            $adText.Text='A future Apps & DNS review still uses '+$savedProvider.Label+".`r`n"+$common
        }
    }
    else {
        $p=Get-PublicDnsProvider $selected.Id
        $notice=Get-MullvadDnsNotice $p.HostName
        $adText.Text=$p.Label+' | '+$p.HostName+"`r`n"+$p.Summary+$(if ($notice) {"`r`n"+$notice} else {''})+"`r`n"+$common
    }
    Update-AdBlockingStatus
}
$script:DnsProviderChoice.Add_SelectedIndexChanged({Update-DnsProviderDetails})
$script:DnsProviderChoice.Add_SelectionChangeCommitted({if ($script:DnsProviderChoice.SelectedItem.Id) {$script:AutomaticDnsId=$script:DnsProviderChoice.SelectedItem.Id;Save-AutomaticSetupPreferences;Write-TidyLog ('Saved DNS choice: '+$script:DnsProviderChoice.SelectedItem.Label)}})
$readDns=New-Button 'Check actual DNS / network' 230
$localMode=New-Button 'Prepare local filter mode...' 230
$filterDisplay=New-Button 'Recover local filter...' 230
$dnsRecovery=New-Button 'Turn off DNS filters...' 230
$screenControl=New-Button 'TV screen controls (scrcpy)...' 245
$copyDns=New-Button 'Copy router DNS addresses' 230
$script:DnsShowDetails=New-Object Windows.Forms.CheckBox;$script:DnsShowDetails.Text='Show network details';$script:DnsShowDetails.AutoSize=$true;$script:DnsShowDetails.Margin='7,9,6,4';$script:ControlsWhileBusy.Add($script:DnsShowDetails)
$adButtons.Controls.AddRange(@($dnsRecovery,$readDns,$localMode,$installFilter,$screenControl,$filterDisplay,$tryDns,$copyDns,$script:DnsShowDetails));$adLayout.Controls.Add($adButtons,0,1)
$adText=New-Reader @'
The main Settings page applies supported autoplay and privacy changes. The DNS options here work separately.

Prepare local filter mode reviews turning Android Private DNS off because it can bypass personalDNSfilter. Set up local ad filter installs the checked release if missing and opens it for VPN consent on the TV. Existing filter configuration stays. It uses one background service and the VPN slot. Recover local filter checks an older display attempt and offers its saved original preference. The display trial has been withdrawn after an ADB disconnection report. Recovery does not force-close the filter. TV screen controls downloads optional scrcpy for mouse control from the PC. It mirrors the current picture; it does not fix app scaling or change TV resolution. Turn off DNS filters offers a connection test with Android Private DNS and this local VPN off. Android TV support is not promised by the filter developer.

The selected public Private DNS provider is a separate mode without an extra TV app. A saved setting, connected VPN and verified blocking are different results.
'@
$adLayout.Controls.Add($adText,0,2)
$adFooter=New-Text 'DNS filtering can block separate advert/tracker domains. Home promotions and streaming video adverts can remain.'
$adFooter.Dock='Fill';$adFooter.AutoSize=$false;$adLayout.Controls.Add($adFooter,0,3)
$script:DnsReport=New-Reader 'Check actual DNS / network reads this connection. Use a filter/query log to confirm blocked requests; test normal playback.'
$script:DnsReport.Font=New-Object Drawing.Font('Consolas',9);$adLayout.Controls.Add($script:DnsReport,0,4)
function Update-AdBlockingStatus {
    $available=($null -ne $script:Scan -and -not $script:Busy)
    $dnsRecovery.Enabled=$available;$screenControl.Enabled=$available;$installFilter.Enabled=$available;$localMode.Enabled=$available;$filterDisplay.Enabled=$available;$readDns.Enabled=$available;$tryDns.Enabled=($available -and $script:Scan.Identity.SDK -ge 28 -and $null -ne $script:DnsProviderChoice.SelectedItem -and [bool]$script:DnsProviderChoice.SelectedItem.Id);if ($tryDns.Enabled) {try {Assert-PublicDnsProviderAvailable (Get-PublicDnsProvider (Get-SelectedDnsProviderId))} catch {$tryDns.Enabled=$false}};$adAuto.Enabled=$available
    if (-not $script:Scan) {
        $script:AdBlockStatus.Text='Connect to check DNS and VPN status.'
        $script:LastDnsRead=$null
        $script:DnsReport.Text='Connect to a TV, then use Check DNS / VPN to read this connection. Checking does not change network settings.'
        return
    }
    $installed=@($script:Scan.Rows | Where-Object Package -eq 'dnsfilter.android')
    $state=if (-not $installed.Count) {'NOT INSTALLED (off)'} elseif ($installed[0].Hidden -or $installed[0].State -notin @(0,1)) {'App off/hidden; filtering not active'} else {'Installed; filtering not verified'}
    $script:AdBlockStatus.Text="Android API $($script:Scan.Identity.SDK) | Local filter: $state"
    if ($null -ne $script:LastDnsRead -and $script:LastDnsRead.Identity.Id -ceq $script:Scan.Identity.Id -and $script:LastDnsRead.Identity.Fingerprint -ceq $script:Scan.Identity.Fingerprint -and ($null -ne $script:LastDnsRead.Observation -or $script:LastDnsRead.PSObject.Properties['Vpn'])) {
        $o=$script:LastDnsRead.Observation;$vpn=if ($script:LastDnsRead.PSObject.Properties['Vpn']) {$script:LastDnsRead.Vpn} else {$null};$script:AdBlockStatus.Text=(Get-NetworkDnsStatusText $o $vpn -Sdk $script:Scan.Identity.SDK)+"`r`nLocal filter: $state | Last check: $($script:LastDnsRead.CheckedUtc.ToLocalTime().ToString('HH:mm:ss'))"
    }
    $installFilter.Text='Set up Local DNS...'
}
function Show-NetworkDnsStatus([switch]$UseRecent) {
    Set-TidyProgress 'ReadingDns'
    Assert-CurrentScan
    $cached=($UseRecent -and $null -ne $script:LastDnsRead -and $script:LastDnsRead.Identity.Id -ceq $script:Scan.Identity.Id -and $script:LastDnsRead.Identity.Fingerprint -ceq $script:Scan.Identity.Fingerprint -and ([DateTime]::UtcNow-$script:LastDnsRead.CheckedUtc).TotalSeconds -lt 10 -and $script:LastDnsRead.PSObject.Properties['TizenTubeDns'] -and $null -ne $script:LastDnsRead.TizenTubeDns)
    if ($cached) {$report=$script:LastDnsRead.Report} else {$report=Get-NetworkDnsReport -CheckTizenTube;Write-TidyLog $script:LastDnsRead.Details}
    $script:DnsReport.Text=if ($script:DnsShowDetails.Checked -and $null -ne $script:LastDnsRead) {$script:LastDnsRead.Details} else {$report}
}
function Start-LocalFilterDisplay {
    throw 'The old display trial is withdrawn. Choose Recover local filter to check its saved attempt.'
}
function Start-LocalFilterRecovery {
    $fresh=Get-ReviewedDeviceScan
    $candidates=@(foreach ($entry in @(Get-SavedRecordIndex $script:BackupRoot)) {
        if ([IO.Path]::GetFileName($entry.Path) -cne 'maintenance.json') {continue}
        $r=Read-MaintenanceRecord $entry.Path
        if ($r.Identity.Id -cne $fresh.Identity.Id -or $r.Identity.Fingerprint -cne $fresh.Identity.Fingerprint) {continue}
        $pending=@($r.Operations | Where-Object {$_.Kind -ceq 'FilterDisplay' -and $_.Status -in @('Attempting','Unconfirmed','Done') -and $_.UndoStatus -cne 'Restored'})
        if ($pending.Count -eq 1 -and @($r.Operations).Count -eq 1) {[pscustomobject]@{Path=$entry.Path;Record=$r;Operation=$pending[0]}}
    })
    if (-not $candidates.Count) {Write-TidyLog 'No outstanding display attempt was found for this TV and firmware. Use Open local ad filter to open the installed app. No config was changed.';return}
    $selected=$candidates[0];$op=$selected.Operation;$current=Get-LocalFilterConfig $fresh.Identity
    if ($current.Mode -cne $op.Before.Value -and $current.Mode -cne $op.After.Value) {throw 'The display preference changed outside the old attempt. Recovery left it for review rather than overwriting it.'}
    $effect=if ($current.Mode -ceq $op.Before.Value) {'The display preference already matches its original value. Recovery will record that result without writing the config.'} else {'Recovery will restore only the original display preference, preserving other current filter settings.'}
    $text="Check the interrupted personalDNSfilter display attempt on $($fresh.Identity.Model)?`r`n`r`nRecord: $($selected.Record.CreatedUtc)`r`nCurrent display value: $($current.Mode)`r`nOriginal value: $($op.Before.Value)`r`n`r`n$effect`r`nThe filter/VPN stays running during recovery; there is no forced close, reboot or network-setting change. The old record stays available. Afterwards the tool requests opening the installed filter app so you can check its counter. An open request is not proof of filtering."
    if (-not (Confirm-Plan 'Review interrupted filter recovery' $text 'Recover and open filter')) {return}
    if ($script:CancelRequested) {return}
    $script:LastDnsRead=$null
    try {
        Invoke-MaintenanceUndo $selected.Path
        if (-not $script:CancelRequested) {Assert-ExpectedDeviceIdentity $fresh.Identity;Open-KnownHomeApp 'dnsfilter.android';Write-TidyLog 'Original display preference checked/restored; filter open requested. Check its VPN/filter counter on the TV.'}
    } finally {$script:LastChange=[DateTime]::UtcNow}
}
function Start-LocalFilterMode {
    $fresh=Get-ReviewedDeviceScan
    $ops=New-LocalFilterDnsPlan $fresh
    if (-not $ops.Count) {Write-TidyLog 'Android Private DNS needs no change for local filter mode. The local app still needs its VPN consent and a working filter counter.';Show-NetworkDnsStatus;return}
    $before=if ($ops[0].Before.Exists) {$ops[0].Before.Value} else {'not stored'}
    $text="Prepare local DNS filtering on $($fresh.Identity.Model)?`r`n`r`nAndroid private_dns_mode: $before -> off`r`nThe saved hostname stays stored but is inactive in off mode. personalDNSfilter warns that Android Private DNS can bypass its local filter.`r`n`r`nThis turns off Android's encrypted Private DNS mode. The local app controls its own upstream encryption. The exact previous mode or absence is saved in Undo. No filter is installed or started by this action; no router or Wi-Fi address is changed. Check normal playback and the filter counter afterwards."
    if (-not (Confirm-Plan 'Review local filter mode' $text 'Turn off Android Private DNS')) {return}
    if ($script:CancelRequested) {return}
    $script:LastDnsRead=$null
    try {$path=Invoke-ChangePlan $fresh $ops $script:BackupRoot;$r=Read-UndoJournal $path;if (@($r.Operations | Where-Object Status -cne 'Done').Count) {throw 'Local filter mode was not verified. Read Activity and its Undo record.'}}
    finally {$script:LastChange=[DateTime]::UtcNow}
    Show-NetworkDnsStatus -UseRecent
    Write-TidyLog 'Local filter mode saved and read back. This does not prove the VPN/filter is running; check its counter on the TV.'
}
function Start-LocalFilterSetup {
    $fresh=Get-ReviewedDeviceScan
    $null=Get-LocalFilterVpnState $fresh.Identity
    $installed=@($fresh.Rows | Where-Object Package -CEQ 'dnsfilter.android').Count -gt 0
    $prep=if ($installed) {'Keep the installed personalDNSfilter app. Restore it if disabled and open it.'} else {'Download and verify the optional personalDNSfilter APK. Install it only if still missing.'}
    $text=@("Local DNS on $($fresh.Identity.Model)?",'',$prep,'If you see a VPN consent prompt, approve it on the TV. Private DNS stays as it was until this app can confirm the local VPN is connected. Then it can switch off Android Private DNS and save that setting in Undo.','Another or unconfirmed VPN is left alone.') -join [Environment]::NewLine
    $yes=Confirm-Plan 'Review Local DNS setup' $text 'Set up Local DNS'
    if ($yes -isnot [bool] -or -not $yes -or $script:CancelRequested) {return}
    Reset-MediaWatch
    $outcome=Invoke-LocalFilterSetup $fresh $script:DataRoot $script:BackupRoot
    $script:TaskOutcome=$outcome
    if (Refresh-AfterDeviceChange $fresh.Identity 'Local DNS') {Show-NetworkDnsStatus}
}
function Start-FilterNetworkRecovery {
    $fresh=Get-ReviewedDeviceScan;$plan=New-FilterNetworkRecoveryPlan $fresh
    if ($script:CancelRequested) {return}
    $lines=@("Turn off these DNS filter settings on $($fresh.Identity.Model)?",'')
    if (@($plan.DnsOperations).Count) {$lines+=@('Turn Android Private DNS off. Keep its saved hostname for review.')}
    if (@($plan.VpnOperations).Count) {$lines+=@('Remove the recorded personalDNSfilter always-on / blocking settings only.')}
    if ($plan.StopFilter) {$lines+=@('Stop the local filter app without uninstalling it.')}
    if (-not @($plan.DnsOperations).Count -and -not @($plan.VpnOperations).Count -and -not $plan.StopFilter) {
        $script:TaskOutcome='Neither of these filters needs switching off.';Show-NetworkDnsStatus;return
    }
    $lines+=@('','This does not change your router. The settings Tidy changes are recorded in Undo.')
    $yes=Confirm-Plan 'Review turning off DNS filters' ($lines -join [Environment]::NewLine) 'Turn off these filters'
    if ($yes -isnot [bool] -or -not $yes -or $script:CancelRequested) {return}
    Suspend-AutomaticSetup 'You chose to turn DNS filters off.'
    $script:LastDnsRead=$null
    try {Invoke-FilterNetworkRecovery $fresh $plan $script:DataRoot $script:BackupRoot}
    finally {$script:LastChange=[DateTime]::UtcNow}
    Show-NetworkDnsStatus -UseRecent
}
function Start-TvScreenControls {
    $fresh=Get-ReviewedDeviceScan
    if (Get-LocalScrcpyFolder $script:AdbPath) {Start-CheckedScrcpy $fresh $script:DataRoot $null;return}
    $release=Get-ScrcpyRelease
    $text="Open TV controls using scrcpy $($release.Version)?`r`n`r`nThe first use downloads about 11 MB from Genymobile's official release to this PC and checks its size and SHA-256. Later uses check the saved archive and all extracted files.`r`n`r`nIt connects only to the selected network TV, using your chosen ADB. It shows the TV screen and sends your mouse/keyboard input. A temporary capture/control process runs on the TV while its window is open. Close it after setup to stop that work.`r`n`r`nIt does not change TV resolution or density. It can help operate the local filter, but a cropped layout may stay cropped. Mouse-wheel scrolling depends on the app. No audio or clipboard sharing is requested. Fire OS capture support can vary. This session cannot give the AI direct access to your PC or TV."
    if (-not (Confirm-Plan 'Review optional TV screen controls' $text 'Download / open TV controls')) {return}
    if ($script:CancelRequested) {return}
    Start-CheckedScrcpy $fresh $script:DataRoot $release
}

function Start-PrivateDnsSetup {
    $fresh=Get-ReviewedDeviceScan;$provider=Get-PublicDnsProvider (Get-SelectedDnsProviderId)
    Assert-PublicDnsVpnClear $fresh.Identity
    $mode=Get-SettingRecord 'private_dns_mode';$dnsHost=Get-SettingRecord 'private_dns_specifier'
    $ops=New-ChangePlan $fresh @() -DnsProviderId $provider.Id
    if (-not $ops.Count) {$script:TaskOutcome='The selected DNS settings are already saved. No settings changed.';Show-NetworkDnsStatus;return}
    $before=if ($mode.Value -ceq 'hostname') {'Private DNS: '+$dnsHost.Value} elseif ($mode.Exists -and $mode.Value) {'Private DNS mode: '+$mode.Value} else {'No mode saved'}
    $text=@("DNS on $($fresh.Identity.Model)?",'',$before,('Use: '+$provider.Label+' ('+$provider.HostName+')'),'This sets Android Private DNS on this TV, not the router. Undo records the previous setting. If a VPN appears or the DNS changes during review, this step stops.') -join [Environment]::NewLine
    $yes=Confirm-Plan 'Review selected DNS change' $text 'Apply this DNS'
    if ($yes -isnot [bool] -or -not $yes -or $script:CancelRequested) {return}
    Assert-ExpectedDeviceIdentity $fresh.Identity
    $currentMode=Get-SettingRecord 'private_dns_mode';$currentHost=Get-SettingRecord 'private_dns_specifier'
    if ($currentMode.Value -cne $mode.Value -or $currentMode.Exists -ne $mode.Exists -or $currentHost.Value -cne $dnsHost.Value -or $currentHost.Exists -ne $dnsHost.Exists) {throw 'The saved DNS setting changed during review. Nothing was applied.'}
    Reset-MediaWatch
    $script:AutomaticDnsId=$provider.Id;Save-AutomaticSetupPreferences
    try {Invoke-AutomaticDns $fresh $script:BackupRoot -ReviewedOperations $ops}
    finally {$script:LastChange=[DateTime]::UtcNow}
    Show-NetworkDnsStatus
}
$adAuto.Add_Click({Select-TidyPage $script:AutoSetupTab;Run-Task {Read-AutoSetupUI} 'Finding ads and privacy setup'})
$copyDns.Text='Copy selected DNS hostname';$copyDns.Add_Click({$p=Get-PublicDnsProvider (Get-SelectedDnsProviderId);[Windows.Forms.Clipboard]::SetText($p.HostName);Write-TidyLog ('Copied encrypted DNS hostname for '+$p.Label+'. Router configuration stays unchanged.')})
$readDns.Add_Click({Run-Task {Show-NetworkDnsStatus}})
$installFilter.Add_Click({Run-Task {Start-LocalFilterSetup} 'Setting up local ad filtering'})
$localMode.Add_Click({Run-Task {Start-LocalFilterMode} 'Preparing local filter mode'})
$filterDisplay.Add_Click({Run-Task {Start-LocalFilterRecovery} 'Recovering interrupted filter setup'})
$tryDns.Add_Click({Run-Task {Start-PrivateDnsSetup} 'Trying Private DNS'})

$script:DnsShowDetails.Add_CheckedChanged({
    if ($null -ne $script:LastDnsRead -and $null -ne $script:Scan -and $script:LastDnsRead.Identity.Id -ceq $script:Scan.Identity.Id -and $script:LastDnsRead.Identity.Fingerprint -ceq $script:Scan.Identity.Fingerprint) {
        $script:DnsReport.Text=if ($script:DnsShowDetails.Checked) {$script:LastDnsRead.Details} else {$script:LastDnsRead.Report}
    }
})

$dnsRecovery.Add_Click({Run-Task {Start-FilterNetworkRecovery} 'Turning off DNS filters'})
$screenControl.Add_Click({Run-Task {Start-TvScreenControls} 'Opening PC screen controls'})
if ($script:AutomaticDnsId) {foreach ($item in $script:DnsProviderChoice.Items) {if ($item.Id -ceq $script:AutomaticDnsId) {$script:DnsProviderChoice.SelectedItem=$item;break}}}
