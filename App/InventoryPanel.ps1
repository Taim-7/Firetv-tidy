# Extra inventory controls; imported after the main app controls exist.
$featureFile=Join-Path $script:DataRoot 'feature-choices.json'
if (Test-Path -LiteralPath $featureFile) {
    try {$saved=Get-Content -LiteralPath $featureFile -Raw | ConvertFrom-Json;$script:FeatureIds=@($saved.ids | Where-Object {$_ -in @($script:SuggestionGroups.id)})} catch {$script:FeatureIds=@()}
}
function Get-ReviewedDeviceScan {
    Assert-CurrentScan;$fresh=Get-DeviceScan
    if ($fresh.Identity.Id -ne $script:Scan.Identity.Id -or $fresh.Identity.Fingerprint -ne $script:Scan.Identity.Fingerprint) {throw 'The TV changed. Reconnect and scan before reviewing changes.'}
    return $fresh
}
function Uninstall-SelectedApps([string[]]$Packages) {
    $fresh=Get-ReviewedDeviceScan
    $names=@(if($PSBoundParameters.ContainsKey('Packages')){$Packages}else{$script:Rows | Where-Object Checked | ForEach-Object {$_.Package}})
    $ops=@(New-UninstallPlan $fresh $names)
    $lines=New-Object 'System.Collections.Generic.List[string]'
    $lines.Add("UNINSTALL $($ops.Count) user app(s) from $($fresh.Identity.Model).")
    $lines.Add('This deletes their app data for user 0. Reinstalling may not recover it. Cleanup Undo does not restore an uninstalled APK or deleted data. There is no automatic APK/data backup.')
    $lines.Add('System apps, protected launchers, active accessibility providers and system features are excluded. Hidden or disabled user apps can still be uninstalled if otherwise eligible. No subscription is cancelled.')
    $lines.Add('')
    foreach ($op in $ops) {
        $version=if ($op.BeforeVersion) {' | Version '+$op.BeforeVersion} else {''}
        $lines.Add("UNINSTALL: $($op.Label) [$($op.Package)]$version")
    }
    $lines.Add('');$lines.Add('Only this reviewed uninstall list runs. Animation and DNS checkboxes do not run with this action. A separate receipt is saved before deletion; each package is checked afterwards.')
    if (-not (Confirm-Plan 'Uninstall selected user apps' ($lines -join "`r`n") 'Uninstall these apps') -or $script:CancelRequested) {return}
    try {$null=Invoke-UninstallPlan $fresh $ops (Join-Path $script:DataRoot 'Uninstall-receipts')}
    finally {$script:LastChange=[DateTime]::UtcNow;$null=Refresh-AfterDeviceChange $fresh.Identity 'Uninstall'}
}
function Show-FeatureChoices {
    $dialog=New-DwellDialog
    $dialog.Text='Suggestions based on the features you use';$dialog.Size=New-Object Drawing.Size(860,600)
    $dialog.MinimumSize=New-Object Drawing.Size(740,520);$dialog.StartPosition='CenterParent';$dialog.Font=$script:Form.Font;$dialog.AutoScaleMode='Dpi'
    $dialog.Add_Shown({param($sender,$event) Fit-WindowToDesktop $sender})
    $panel=New-Object Windows.Forms.TableLayoutPanel;$panel.Dock='Fill';$panel.ColumnCount=1;$panel.RowCount=3
    Add-PixelRow $panel 70;Add-PercentRow $panel 100;Add-PixelRow $panel 48;$dialog.Controls.Add($panel)
    $intro=New-Text "Tick only features you do not use. These choices add suggestions when you choose Add suggested.`r`nSaving these choices changes nothing on the TV. It does not select apps for uninstall."
    $intro.Dock='Fill';$intro.AutoSize=$false;$panel.Controls.Add($intro,0,0)
    $choices=New-Object Windows.Forms.FlowLayoutPanel;$choices.Dock='Fill';$choices.FlowDirection='TopDown';$choices.WrapContents=$false;$choices.AutoScroll=$true
    $boxes=@()
    foreach ($group in $script:SuggestionGroups) {
        $box=New-Object DwellCheckBox;$box.Text=$group.label+"`r`n"+$group.note;$box.Width=770;$box.Height=66;$box.Margin='12,5,8,5'
        $box.Tag=$group.id;$box.Checked=($group.id -in $script:FeatureIds);$boxes+=@($box);$choices.Controls.Add($box)
    };$panel.Controls.Add($choices,0,1)
    $footer=New-Flow
    $save=New-Object DwellButton;$save.Text='Save feature choices';$save.Width=195;$save.Height=32;$save.DialogResult='OK'
    $cancel=New-Object DwellButton;$cancel.Text='Cancel';$cancel.Width=100;$cancel.Height=32;$cancel.DialogResult='Cancel'
    $footer.Controls.AddRange(@($save,$cancel));$panel.Controls.Add($footer,0,2);$dialog.CancelButton=$cancel
    Set-TidyTheme $dialog
    try {
        if ($dialog.ShowDialog($script:Form) -eq 'OK') {
            $script:FeatureIds=@($boxes | Where-Object Checked | ForEach-Object {[string]$_.Tag})
            Write-AtomicJson $featureFile ([pscustomobject]@{schema=1;ids=$script:FeatureIds})
            Show-Rows;Write-TidyLog 'Feature choices saved on this PC. Choose Add suggested to tick the currently eligible apps, then review the plan.'
        }
    } finally {$dialog.Dispose()}
}
$featureChoices.Add_Click({Show-FeatureChoices})
$completeReview.Add_Click({Show-RequestedApps})
$script:SortApps.Add_SelectedIndexChanged({Show-Rows})
$script:DwellCommittedActionMode=[string]$script:ActionMode.SelectedItem
$script:DwellApplicableActionModeCount=0
function Sync-DwellApplicableActionMode($VisibleRows,[bool]$AllowAutomatic=$true) {
    $current=[string]$script:DwellCommittedActionMode
    if($current -cnotin @('Hide/disable','Uninstall user apps')){$current='Hide/disable'}
    $modes=@(Get-DwellApplicableActionModes $script:Rows $VisibleRows $current)
    if(-not $AllowAutomatic -and $current -cnotin $modes){$modes=@()}
    $script:DwellApplicableActionModeCount=$modes.Count
    # One actual mode is a read-only value, zero keeps the internal prior mode
    # disabled. Never offer an ineligible option or reinterpret an existing stage.
    $choices=@(if($modes.Count){$modes}else{$current})
    $target=if($current -cin $choices){$current}else{[string]$choices[0]}
    $oldChoices=@($script:ActionMode.Items | ForEach-Object {[string]$_})
    if(($oldChoices -join '|') -cne ($choices -join '|') -or [string]$script:ActionMode.SelectedItem -cne $target){
        $wasBatch=$script:DwellFilterBatch
        $script:DwellFilterBatch=$true
        try{
            $null=$script:ActionMode.Items.Clear()
            $null=$script:ActionMode.Items.AddRange([object[]]$choices)
            $script:ActionMode.SelectedItem=$target
            $script:DwellCommittedActionMode=$target
        }finally{$script:DwellFilterBatch=$wasBatch}
    }
    return $target
}
function Set-DwellInventoryMode {
    $next=[string]$script:ActionMode.SelectedItem
    # Programmatic mode switches are authorized by their owning staging/reset route.
    if($script:DwellFilterBatch){if($next -cin @('Hide/disable','Uninstall user apps')){$script:DwellCommittedActionMode=$next};return}
    if($next -ceq $script:DwellCommittedActionMode){return}
    if(@($script:Rows|Where-Object Checked).Count){
        $script:DwellFilterBatch=$true
        try{$script:ActionMode.SelectedItem=$script:DwellCommittedActionMode}
        finally{$script:DwellFilterBatch=$false}
        $script:StatusMessage='Review or clear selected apps before choosing a different TV action.'
        Update-TaskIndicator
        return
    }
    $script:DwellCommittedActionMode=$next
    $script:Grid.Columns['Tick'].HeaderText='Select'
    Show-Rows
}
$script:ActionMode.Add_SelectedIndexChanged({Set-DwellInventoryMode})

function Show-RetainedOptionalPicker($Items,[bool]$Restore=$false) {
    $dialog=New-DwellDialog
    $dialog.Text=if($Restore){'Restore a preinstalled app'}else{'Uninstall optional preinstalled apps for this TV user'}
    $dialog.Size=New-Object Drawing.Size(850,530);$dialog.MinimumSize=New-Object Drawing.Size(650,410)
    $dialog.StartPosition='CenterParent';$dialog.Font=$script:Form.Font;$dialog.AutoScaleMode='Dpi'
    $dialog.Add_Shown({param($sender,$event) Fit-WindowToDesktop $sender})
    $panel=New-Object Windows.Forms.TableLayoutPanel;$panel.Dock='Fill';$panel.Padding='12,10,12,10';$panel.ColumnCount=1;$panel.RowCount=3
    Add-PixelRow $panel 80;Add-PercentRow $panel 100;Add-PixelRow $panel 52
    $intro=New-Text $(if($Restore){'Select one saved removal record from this TV and firmware. An exact retained firmware APK must be verified again before review.'}else{'These exact optional apps were verified as retained firmware APKs. Unticked by default. Removal stops an app for user 0; app data retention is requested, not guaranteed.'})
    $intro.AutoSize=$false;$intro.Dock='Fill';$panel.Controls.Add($intro,0,0)
    $list=New-Object Windows.Forms.CheckedListBox;$list.Dock='Fill';$list.CheckOnClick=$true;$list.HorizontalScrollbar=$true
    foreach($item in $Items){
        $label=if($Restore){$item.Label}else{$item.Label+' ['+$item.Package+']'}
        $null=$list.Items.Add($label,$false)
    }
    $panel.Controls.Add($list,0,1)
    $footer=New-Flow
    $review=New-Object DwellButton;$review.Text=if($Restore){'Review restore…'}else{'Review uninstall…'};$review.Width=178;$review.Height=36;$review.DialogResult='OK'
    $cancel=New-Object DwellButton;$cancel.Text='Cancel';$cancel.Width=115;$cancel.Height=36;$cancel.DialogResult='Cancel'
    $footer.Controls.AddRange(@($review,$cancel));$panel.Controls.Add($footer,0,2);$dialog.CancelButton=$cancel;$dialog.Controls.Add($panel);Set-TidyTheme $dialog
    try {
        if($dialog.ShowDialog($script:Form) -ne 'OK'){return @()}
        return @(foreach($index in $list.CheckedIndices){$Items[[int]$index]})
    }finally{$dialog.Dispose()}
}
function Start-RetainedOptionalRemoval([string[]]$Packages) {
    if($script:Busy -or $null -eq $script:Scan){return}
    $explicit=$PSBoundParameters.ContainsKey('Packages')
    $requested=@($Packages)
    Run-Task {
        $fresh=Get-ReviewedDeviceScan
        $eligible=@(New-RetainedOptionalRemovalPlan $fresh)
        if(-not $eligible.Count){Show-Problem 'No reviewed optional preinstalled app met the current firmware, UID, protection and restore checks. Normal hide/disable remains a separate choice.';return}
        if($explicit){
            # Current fresh firmware proof must cover every selected package.
            # Never reduce a mixed selection to a destructive subset.
            if(-not $requested.Count){return}
            $selection=@($eligible|Where-Object {$_.Package -cin $requested})
            if($selection.Count -ne @($requested|Select-Object -Unique).Count){Show-Problem 'One or more selected preinstalled apps did not pass the live removal and restore checks. Nothing was removed.';return}
        }else{$selection=@(Show-RetainedOptionalPicker $eligible $false)}
        if(-not $selection.Count){return}
        $lines=@('Remove only these reviewed preinstalled apps for user 0. The firmware APK must remain. This uses pm uninstall -k --user 0, requesting data retention; actual data or later recovery is not guaranteed.',
            'Expect these app launches and linked features or playback to stop. Subscriptions are not cancelled. A separate saved removal record can be used to review restoring the exact retained firmware APK.',
            'No normal cleanup ticks, DNS changes, or fallback commands run with this action. Refusal or an unconfirmed read stops the remaining list.','')
        foreach($item in $selection){$lines+=@($item.Label+' ['+$item.Package+'] | '+$item.Version+' | '+$item.CodePath)}
        $keepRemoved=$false
        if(-not (Confirm-Plan 'Review optional preinstalled app removal' ($lines -join "`r`n") 'Uninstall for this TV user' -KeepRemoved ([ref]$keepRemoved)) -or $script:CancelRequested){return}
        try{if($keepRemoved){Invoke-RetainedOptionalRemoval $fresh $selection (Join-Path $script:DataRoot 'Retained-removal-receipts') -KeepRemovedRoot $script:DataRoot}else{Invoke-RetainedOptionalRemoval $fresh $selection (Join-Path $script:DataRoot 'Retained-removal-receipts')}}
        finally{$script:LastChange=[DateTime]::UtcNow;$null=Refresh-AfterDeviceChange $fresh.Identity 'Optional preinstalled removal'}
    } 'Reviewing optional preinstalled apps'
}
function Start-RetainedOptionalRestore {
    if($script:Busy -or $null -eq $script:Scan){return}
    Run-Task {
        $fresh=Get-ReviewedDeviceScan;$root=Join-Path $script:DataRoot 'Retained-removal-receipts'
        $receipts=@(Get-RetainedOwnReceipts $fresh.Identity $root)
        if(-not $receipts.Count){Show-Problem 'No matching removal record for this TV and firmware.';return}
        $selected=@(Show-RetainedOptionalPicker $receipts $true)
        if(-not $selected.Count){return}
        if($selected.Count -ne 1){Show-Problem 'Select exactly one removal record to restore.';return}
        $plan=Get-RetainedRestorePlan $fresh $selected[0].Path $root
        $lines=@('Restore this existing firmware APK for user 0 using pm install-existing --user 0. Only the same exact APK from your original removal record can be used.',
            'This does not reinstall from the internet or guarantee recovery of data. The installed state will be checked; if enabled state differs, report it without making an extra change.','',
            $plan.Before.Label+' ['+$plan.Before.Package+'] | '+$plan.Before.Version+' | '+$plan.Before.CodePath,
            ('Original enabled state: '+(Get-StateLabel $plan.Before.State)))
        $forget=$false;$saved=Get-DwellKeepRemoved $fresh.Identity $script:DataRoot
        $accepted=if($saved.ContainsKey([string]$plan.Before.Package)){Confirm-Plan 'Review preinstalled app restore' ($lines -join "`r`n") 'Restore this app' -ForgetRemoved ([ref]$forget)}else{Confirm-Plan 'Review preinstalled app restore' ($lines -join "`r`n") 'Restore this app'}
        if(-not $accepted -or $script:CancelRequested){return}
        try{$status=Invoke-RetainedOptionalRestore $fresh $plan $root;if($forget -and $status -cin @('Restored','StateMismatch')){$null=Set-DwellKeepRemoved $fresh.Identity $plan.Before.Package $script:DataRoot $false};if($status -ceq 'StateMismatch'){Show-Problem 'App restored, but the enabled state differs from its original state. No more changes were made.'}}
        finally{$script:LastChange=[DateTime]::UtcNow;$null=Refresh-AfterDeviceChange $fresh.Identity 'Optional preinstalled restore'}
    } 'Reviewing retained app restore'
}

# A reminder is local only. An installed row indicates a returned package; no auto-removal occurs.
function Show-DwellKeepRemovedList {
    if($script:Busy -or $null -eq $script:Scan){return}
    $identity=$script:Scan.Identity
    $records=Get-DwellKeepRemoved $identity $script:DataRoot
    $keys=@($records.Keys | Sort-Object)
    if(-not $keys.Count){Show-Problem 'No saved Keep removed reminders for this TV. Choose the optional checkbox when reviewing an eligible uninstall.';return}
    $dialog=New-DwellDialog
    $dialog.Text='Keep removed';$dialog.Size=New-Object Drawing.Size(790,485);$dialog.MinimumSize=New-Object Drawing.Size(610,390)
    $dialog.StartPosition='CenterParent';$dialog.Font=$script:Form.Font;$dialog.AutoScaleMode='Dpi'
    $dialog.Add_Shown({param($sender,$event) Fit-WindowToDesktop $sender})
    $panel=New-Object Windows.Forms.TableLayoutPanel;$panel.Dock='Fill';$panel.Padding='12,10,12,10';$panel.ColumnCount=1;$panel.RowCount=3
    Add-PixelRow $panel 94;Add-PercentRow $panel 100;Add-PixelRow $panel 58
    $intro=New-Text 'Fire OS updates can restore system apps. Dwell remembers your verified removals and flags a return in a later scan of the same TV. After firmware updates, eligibility is checked again. Nothing is removed automatically. Tick a reminder to stop tracking it; this does not install or change the TV.'
    $intro.Dock='Fill';$intro.AutoSize=$false;$panel.Controls.Add($intro,0,0)
    $list=New-Object Windows.Forms.CheckedListBox;$list.Dock='Fill';$list.CheckOnClick=$true;$list.HorizontalScrollbar=$true;$list.AccessibleName='Saved optional app removal reminders'
    foreach($package in $keys){
        $row=@($script:Scan.Rows | Where-Object {$_.Package -ceq $package -and (Test-DwellInstalledForUser $_)} | Select-Object -First 1)
        $absent=@(if($script:Scan.PSObject.Properties['UninstalledRows']){$script:Scan.UninstalledRows | Where-Object {$_.Package -ceq $package -and (Get-DwellAppState $_) -ceq 'Uninstalled for this user'}})
        $state=if($row.Count){'Returned · '+(Get-DwellAppState $row[0])}elseif($absent.Count -eq 1){'Uninstalled for this user'}else{'Not verified in this scan'}
        $label=if($script:RetainedOptionalApps.Contains($package)){[string]$script:RetainedOptionalApps[$package]}else{$package}
        $firmware=if($records[$package].FirmwareChanged){'  |  Firmware changed; recheck'}else{''}
        $null=$list.Items.Add(($label+' ['+$package+']  |  '+$state+$firmware),$false)
    }
    $panel.Controls.Add($list,0,1)
    $footer=New-Flow;$forget=New-Object DwellButton;$forget.Text='Remove selected reminders';$forget.Width=220;$forget.Height=36;$forget.DialogResult='OK'
    $close=New-Object DwellButton;$close.Text='Close';$close.Width=100;$close.Height=36;$close.DialogResult='Cancel'
    $footer.Controls.AddRange(@($forget,$close));$panel.Controls.Add($footer,0,2);$dialog.CancelButton=$close;$dialog.Controls.Add($panel);Set-TidyTheme $dialog
    try {
        if($dialog.ShowDialog($script:Form) -ne 'OK'){return}
        if($null -eq $script:Scan -or $script:Scan.Identity.Id -cne $identity.Id -or $script:Scan.Identity.Fingerprint -cne $identity.Fingerprint){Show-Problem 'The selected TV changed. No reminders were removed.';return}
        $chosen=@(foreach($i in $list.CheckedIndices){$keys[[int]$i]})
        if(-not $chosen.Count){return}
        foreach($package in $chosen){$null=Set-DwellKeepRemoved $identity $package $script:DataRoot $false}
        Set-DwellRecommendedPreview $script:Scan
        Write-TidyLog ('Removed '+$chosen.Count+' local reminder(s). Nothing changed on TV.')
    }finally{$dialog.Dispose()}
}
