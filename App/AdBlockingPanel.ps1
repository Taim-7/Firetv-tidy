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
$script:DnsProviderChoice=New-Object DwellComboBox
$script:DnsProviderChoice.DropDownStyle='DropDownList';$script:DnsProviderChoice.DisplayMember='Label';$script:DnsProviderChoice.Width=395;$script:DnsProviderChoice.DropDownWidth=490;$script:DnsProviderChoice.Margin='4,6,4,4'
$script:VerifiedChoiceKey=$null;$script:RefreshingDnsChoices=$false
$script:ProviderSummaryShown=$false
function Get-VerifiedProviderSummary {
    $run=$script:ProviderTestSnapshot
    if ($null -eq $run) {return 'Test the providers on this PC.'}
    if (-not $run.IsCurrent()) {return 'No current results. Test providers again.'}
    $valid=@(foreach ($provider in $script:PublicDnsProviders) {Get-CurrentDnsTest $provider.HostName})
    if (-not $valid.Count) {return 'No providers passed on this network.'}
    $lines=@('Verified on this PC | baseline download: '+$run.Baseline)
    foreach ($r in $valid) {$lines+=@($r.Row(),$r.AddressSummary())}
    $lines+=@([TidyCompare.Run]::Recommend([TidyCompare.Result[]]$valid))
    return ($lines -join "`r`n")
}
function Sync-TestedDnsChoices {
    if ($script:RefreshingDnsChoices) {return}
    $items=@($script:PublicDnsProviders | Where-Object { $null -ne (Get-CurrentDnsTest $_.HostName) })
    $key=(@($items | ForEach-Object {$_.Id}) -join ',')
    if ($null -ne $script:VerifiedChoiceKey -and $key -ceq $script:VerifiedChoiceKey) {return}
    $script:RefreshingDnsChoices=$true
    try {
        $prev=$script:DnsProviderChoice.SelectedItem
        $previousId=if ($null -ne $prev) {$prev.Id} else {''}
        $script:DnsProviderChoice.Items.Clear()
        $label=if ($items.Count) {'Choose a tested provider'} elseif ($script:ProviderTestSnapshot -and $script:ProviderTestSnapshot.Progress -ceq 'Complete') {'No current verified providers. Test again.'} else {'Test providers to see working options'}
        $null=$script:DnsProviderChoice.Items.Add([pscustomobject]@{Id='';Label=$label})
        foreach ($item in $items) {$null=$script:DnsProviderChoice.Items.Add($item)}
        $script:DnsProviderChoice.SelectedIndex=0
        for($i=0;$i -lt $items.Count;$i++){
            $item=$items[$i]
            if($item.Id -ceq $previousId -or (!$previousId -and $item.Id -ceq $script:AutomaticDnsId)){$script:DnsProviderChoice.SelectedIndex=$i+1;break}
        }
        $script:VerifiedChoiceKey=$key
    } finally {$script:RefreshingDnsChoices=$false}
}
Sync-TestedDnsChoices
$script:ControlsWhileBusy.Add($script:DnsProviderChoice)
$script:DnsProviderChoice.Add_DropDown({Sync-TestedDnsChoices;Update-DnsProviderDetails})
# The results themselves are the chooser. No native combo popup or placeholder can
# swallow a click. Retain the existing internal provider choice for reviewed routes.
function Get-DwellDnsResultRows {
    $run=$script:ProviderTestSnapshot
    if($null -eq $run -or -not $run.IsCurrent()){return @()}
    foreach($r in $run.Rows){
        $providers=@($script:PublicDnsProviders|Where-Object HostName -CEQ $r.Host)
        if($providers.Count -ne 1 -or $r.Host -cin $script:PlaybackExcludedHosts){continue}
        $p=$providers[0]
        $eligible=($null -ne (Get-CurrentDnsTest $p.HostName))
        $query=[TidyCompare.Result]::Median([double[]]@($r.Query))
        $tls=[TidyCompare.Result]::Median([double[]]@($r.Setup))
        $speed=[TidyCompare.Result]::Median([double[]]@($r.Speed))
        $reason=if($eligible){'Available'}elseif($r.Attempts -lt 2){'Incomplete test'}elseif($r.Good -ne 2){'DNS test failed'}elseif($r.YoutubePasses -ne 2 -or $r.CdnPasses -ne 2 -or -not $r.CdnOk){'Compatibility not confirmed'}else{'Not verified'}
        [pscustomobject]@{Id=$p.Id;Name=$r.Name;Host=$r.Host;Eligible=$eligible;Status=$reason;Lookup=$(if($query -ge 0){'{0:g} ms' -f $query}else{'Not measured'});Tls=$(if($tls -ge 0){'{0:g} ms' -f $tls}else{'Not measured'});Speed=$(if($speed -ge 0){'{0:g} Mbps' -f $speed}else{'Not measured'});Replies=([string]$r.Good+'/'+[string]$r.Attempts)}
    }
}
function Select-DwellTestedDns([string]$Id) {
    if($script:RefreshingDnsChoices -or $script:Busy){return $false}
    Sync-TestedDnsChoices
    if(-not $Id){$script:DnsProviderChoice.SelectedIndex=0;return $false}
    $provider=@($script:PublicDnsProviders|Where-Object Id -CEQ $Id)
    if($provider.Count -ne 1 -or $null -eq (Get-CurrentDnsTest $provider[0].HostName)){$script:DnsProviderChoice.SelectedIndex=0;return $false}
    # Use an index in the actual Items collection (not a PSCustomObject reference).
    for($i=1;$i -lt $script:DnsProviderChoice.Items.Count;$i++){
        if($script:DnsProviderChoice.Items[$i].Id -ceq $Id){
            $script:DnsProviderChoice.SelectedIndex=$i
            $script:AutomaticDnsId=$Id;Save-AutomaticSetupPreferences
            return $true
        }
    }
    $script:DnsProviderChoice.SelectedIndex=0
    return $false
}
function Refresh-DwellDnsResultGrid {
    if(-not(Get-Variable DwellDnsGrid -Scope Script -ErrorAction SilentlyContinue) -or $script:DwellDnsGridFilling){return}
    $results=@(Get-DwellDnsResultRows)
    $key=if($null -ne $script:ProviderTestSnapshot -and $script:ProviderTestSnapshot.IsCurrent()){[string]$script:ProviderTestSnapshot.CompletedAt+'|'+(@($results|ForEach-Object {$_.Id+':'+$_.Status})-join ',')}else{'none'}
    if($script:DwellDnsGridKey -ceq $key){return}
    $script:DwellDnsGridFilling=$true
    try{
        $script:DwellDnsGrid.Rows.Clear()
        $index=-1;$id=if($null -ne $script:DnsProviderChoice.SelectedItem){$script:DnsProviderChoice.SelectedItem.Id}else{''}
        foreach($r in $results){
            $i=$script:DwellDnsGrid.Rows.Add()
            $row=$script:DwellDnsGrid.Rows[$i];$row.Tag=$r
            $values=@($r.Name,$r.Replies,$r.Lookup,$r.Tls,$r.Speed,$r.Status)
            for($j=0;$j -lt $values.Count;$j++){[DwellGridCellBridge]::SetText($row.Cells[$j],[string]$values[$j])}
            $definition=Get-PublicDnsProvider $r.Id
            $row.Cells[0].ToolTipText=$definition.HostName+"`r`n"+$definition.Summary+"`r`n"+$definition.Page
            if(-not $r.Eligible -and -not [Windows.Forms.SystemInformation]::HighContrast){$row.DefaultCellStyle.ForeColor=[DwellPalette]::DisabledInk}
            if($r.Eligible -and $r.Id -ceq $id){$index=$i}
        }
        $script:DwellDnsGrid.ClearSelection();$script:DwellDnsGrid.CurrentCell=$null
        if($index -ge 0){$script:DwellDnsGrid.CurrentCell=$script:DwellDnsGrid.Rows[$index].Cells[0];$script:DwellDnsGrid.Rows[$index].Selected=$true}
        $script:DwellDnsGridKey=$key
    }finally{$script:DwellDnsGridFilling=$false}
    $script:DwellDnsResultTitle.Text=if($results.Count){
        $count=@($results|Where-Object Eligible).Count
        $eligible=@($script:ProviderTestSnapshot.Rows | Where-Object { $_.Host -cin @($results|Where-Object Eligible|ForEach-Object Host) })
        $winner=[TidyCompare.Run]::Recommend([TidyCompare.Result[]]$eligible)
        $summary='PC results · '+$count+' of '+$results.Count+' available · Baseline '+$script:ProviderTestSnapshot.Baseline
        if($winner -match '^Quickest repeatable DNS lookups here: ([^.]+)\.'){$summary+=' · Fastest lookups: '+$Matches[1]}
        elseif($count -gt 1){$summary+=' · No clear lookup winner'}
        '2 Choose an available result · '+$summary
    }elseif($null -ne $script:ProviderTestSnapshot){'No current results. Test providers again.'}else{'2 Choose a provider after testing.'}
}
function Get-SelectedDnsProviderId {
    if ($null -eq $script:DnsProviderChoice.SelectedItem -or -not $script:DnsProviderChoice.SelectedItem.Id) {throw 'Choose a public DNS provider in the Ad blocking tab first.'}
    $p=Get-PublicDnsProvider $script:DnsProviderChoice.SelectedItem.Id
    if ($null -eq (Get-CurrentDnsTest $p.HostName)) {Sync-TestedDnsChoices;throw 'This provider has no current successful test. Run Test providers again.'}
    return [string]$p.Id
}
function Update-DnsProviderDetails([switch]$NoStatusUpdate) {
    if ($script:RefreshingDnsChoices) {return};$selected=$script:DnsProviderChoice.SelectedItem
    $common='Select an available result, then Review & apply DNS. PC tests expire after 15 minutes or a network change.'
    if ($null -eq $selected -or -not $selected.Id) {
        $adText.Text=$common
        if ($script:AutomaticDnsId -ceq $script:RetiredMullvadDns.Id) {
            $adText.Text="The saved Mullvad Base service has closed. Choose a new provider before running Apps & DNS.`r`n"+$common
        }
    }
    else {
        $p=Get-PublicDnsProvider $selected.Id
        $notice=Get-MullvadDnsNotice $p.HostName
        $result=Get-CurrentDnsTest $p.HostName
        $address=if ($null -ne $result) {$result.AddressSummary()} else {'Test again before applying.'}
        $adText.Text='Selected: '+$p.Label+' | '+$p.HostName+"`r`n"+$address+$(if ($notice) {"`r`n"+$notice} else {''})+"`r`n"+$common
    }
    if (-not $NoStatusUpdate) {Update-AdBlockingStatus}
}
$script:DnsProviderChoice.Add_SelectedIndexChanged({Update-DnsProviderDetails})
$script:DnsProviderChoice.Add_SelectionChangeCommitted({if ($script:DnsProviderChoice.SelectedItem.Id -and $null -ne (Get-CurrentDnsTest (Get-PublicDnsProvider $script:DnsProviderChoice.SelectedItem.Id).HostName)) {$script:AutomaticDnsId=$script:DnsProviderChoice.SelectedItem.Id;Save-AutomaticSetupPreferences;Write-TidyLog ('Saved DNS choice: '+$script:DnsProviderChoice.SelectedItem.Label)}})
$readDns=New-Button 'Check actual DNS / network' 230
$localMode=New-Button 'Prepare local filter mode...' 230
$filterDisplay=New-Button 'Recover local filter...' 230
$dnsRecovery=New-Button 'Turn off DNS filters...' 230
$screenControl=New-Button 'TV screen controls (scrcpy)...' 245
$copyDns=New-Button 'Copy router DNS addresses' 230
$script:DnsShowDetails=New-Object DwellCheckBox;$script:DnsShowDetails.Text='Show network details';$script:DnsShowDetails.AutoSize=$true;$script:DnsShowDetails.Margin='7,9,6,4';$script:ControlsWhileBusy.Add($script:DnsShowDetails)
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
function Get-DwellTvDnsSummary($Scan,$Read) {
    if($null -eq $Scan){return 'Connect to check DNS and VPN status.'}
    if($null -eq $Read -or -not $Read.PSObject.Properties['Identity'] -or $null -eq $Read.Identity -or
       $Read.Identity.Id -cne $Scan.Identity.Id -or $Read.Identity.Fingerprint -cne $Scan.Identity.Fingerprint -or
       -not $Read.PSObject.Properties['CheckedUtc'] -or $null -eq $Read.CheckedUtc){return 'TV DNS: Not checked'}
    $o=if($Read.PSObject.Properties['Observation']){$Read.Observation}else{$null}
    $vpn=if($Read.PSObject.Properties['Vpn']){$Read.Vpn}else{$null}
    $result=Get-NetworkDnsStatusText $o $vpn -Sdk $Scan.Identity.SDK
    $hostname=if($null -ne $o -and $o.PSObject.Properties['ServerName'] -and $o.ServerName){'Observed network hostname: '+$o.ServerName+' | '}else{''}
    return $result+"`r`n"+$hostname+'Last check: '+$Read.CheckedUtc.ToLocalTime().ToString('HH:mm:ss')
}
function Update-AdBlockingStatus {
    Sync-TestedDnsChoices
    Refresh-DwellDnsResultGrid
    Update-DnsProviderDetails -NoStatusUpdate
    $available=($null -ne $script:Scan -and -not $script:Busy)
    $dnsRecovery.Enabled=$available;$screenControl.Enabled=$available;$installFilter.Enabled=$available;$localMode.Enabled=$available;$filterDisplay.Enabled=$available;$readDns.Enabled=$available;$tryDns.Enabled=($available -and $script:Scan.Identity.SDK -ge 28 -and $null -ne $script:DnsProviderChoice.SelectedItem -and [bool]$script:DnsProviderChoice.SelectedItem.Id);if ($tryDns.Enabled) {try {Assert-PublicDnsProviderAvailable (Get-PublicDnsProvider (Get-SelectedDnsProviderId))} catch {$tryDns.Enabled=$false}};$adAuto.Enabled=$available
    if(Get-Command Update-DwellDnsPrimary -ErrorAction SilentlyContinue){Update-DwellDnsPrimary}
    if ($script:ProviderSummaryShown -and $null -ne $script:ProviderTestSnapshot) {$script:DnsReport.Text=Get-VerifiedProviderSummary}
    if (-not $script:Scan) {
        $script:AdBlockStatus.Text='Connect to check DNS and VPN status.'
        $script:LastDnsRead=$null
        $script:DnsReport.Text=if ($null -ne $script:ProviderTestSnapshot) {Get-VerifiedProviderSummary} else {'Test the providers from this PC, or connect a TV to check its DNS and VPN.'}
        return
    }
    # Installed VPN/filter application state is in network details, never a proxy for current TV DNS.
    $script:AdBlockStatus.Text=Get-DwellTvDnsSummary $script:Scan $script:LastDnsRead
    $installFilter.Text='Set up Local DNS...'
    $tryDns.Text=if($tryDns.Enabled){'3 Review & apply '+$script:DnsProviderChoice.SelectedItem.Label+'…'}else{'3 Review & apply DNS…'}
}
function Show-NetworkDnsStatus([switch]$UseRecent) {
    $script:ProviderSummaryShown=$false
    Set-TidyProgress 'ReadingDns'
    Assert-CurrentScan
    $cached=($UseRecent -and $null -ne $script:LastDnsRead -and $script:LastDnsRead.Identity.Id -ceq $script:Scan.Identity.Id -and $script:LastDnsRead.Identity.Fingerprint -ceq $script:Scan.Identity.Fingerprint -and ([DateTime]::UtcNow-$script:LastDnsRead.CheckedUtc).TotalSeconds -lt 10 -and $script:LastDnsRead.PSObject.Properties['TizenTubeDns'] -and $null -ne $script:LastDnsRead.TizenTubeDns)
    if ($cached) {$report=$script:LastDnsRead.Report} else {$report=Get-NetworkDnsReport -CheckTizenTube;Write-TidyLog $script:LastDnsRead.Details}
    $script:DnsReport.Text=if ($script:DnsShowDetails.Checked -and $null -ne $script:LastDnsRead) {$script:LastDnsRead.Details} else {$report}
    Update-AdBlockingStatus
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
    $release=Get-ScrcpyRelease
    $text="Open TV controls using scrcpy $($release.Version)?`r`n`r`nOnly the reviewed Genymobile release is used. An exact installed copy is reused, otherwise the first use downloads about 11 MB. Every executable and dependency is checked before opening.`r`n`r`nIt connects only to the selected network TV, using your chosen ADB. It shows the TV screen and sends your mouse/keyboard input. A temporary capture/control process runs on the TV while its window is open. Close it or Dwell Manager to stop that work.`r`n`r`nIt does not change TV resolution or density. It can help operate the local filter, but a cropped layout may stay cropped. Mouse-wheel scrolling depends on the app. No audio or clipboard sharing is requested. Fire OS capture support can vary. This session cannot give the AI direct access to your PC or TV."
    $reviewed=Confirm-Plan 'Review optional TV screen controls' $text 'Open TV controls'
    if ($reviewed -isnot [bool] -or -not $reviewed -or $script:CancelRequested) {return}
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
    if ($null -eq (Get-CurrentDnsTest $provider.HostName)) {throw 'The network or test changed during review. Run Test providers again. No settings were changed.'}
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

$testProviders=New-Button 'Test providers' 150
$testProviders.AccessibleName='Test the providers on this PC'
function Start-ProviderComparison {
    Initialize-ProviderTests
    $run=[TidyCompare.Run]::new();$run.LimitTo([string[]]@($script:PublicDnsProviders | Where-Object {$_.HostName -cnotin $script:PlaybackExcludedHosts} | ForEach-Object {$_.HostName}))
    $script:ProviderTestSnapshot=$null;$script:VerifiedChoiceKey=$null;Sync-TestedDnsChoices;Refresh-DwellDnsResultGrid
    try {
        $run.Start()
        while (-not $run.Finished) {
            Update-TidyUI
            if ($script:CancelRequested) {$run.Cancel()}
            $script:DnsReport.Text='Testing from this PC: '+$run.Progress
            if(Get-Variable DwellDnsResultTitle -Scope Script -ErrorAction SilentlyContinue){$script:DwellDnsResultTitle.Text='Testing from this PC: '+$run.Progress}
            Start-Sleep -Milliseconds 100
        }
        if ($script:CancelRequested) {
            # A finished worker may have raced the Stop click; never offer its results.
            $run.CompletedAt=0;$run.Progress='Stopped';$run.Report='PC network test | Stopped by user. Results discarded; no settings changed.'
            $script:ProviderTestSnapshot=$run;$script:VerifiedChoiceKey=$null;Sync-TestedDnsChoices;Update-DnsProviderDetails
            $script:ProviderSummaryShown=$true;$script:DnsReport.Text=Get-VerifiedProviderSummary
            $script:TaskOutcome='Provider comparison stopped.';return
        }
        $script:ProviderTestSnapshot=$run;$script:VerifiedChoiceKey=$null;Sync-TestedDnsChoices;Update-DnsProviderDetails
        $script:ProviderSummaryShown=$true;$script:DnsReport.Text=Get-VerifiedProviderSummary
        $script:TaskOutcome=if($run.IsCurrent()){'Provider tests complete. Choose an available result.'}else{'Provider test incomplete; test again.'}
    } finally {if (-not $run.Finished) {$run.Cancel()}}
}
$testProviders.Add_Click({Run-Task {Start-ProviderComparison} 'Testing providers on this PC'})
