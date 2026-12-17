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
function Uninstall-SelectedApps {
    $fresh=Get-ReviewedDeviceScan
    $names=@($script:Rows | Where-Object Checked | ForEach-Object {$_.Package})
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
    if (-not (Confirm-Plan 'Uninstall selected user apps' ($lines -join "`r`n") 'Uninstall these apps')) {return}
    try {$null=Invoke-UninstallPlan $fresh $ops (Join-Path $script:DataRoot 'Uninstall-receipts')}
    finally {$script:LastChange=[DateTime]::UtcNow;$null=Refresh-AfterDeviceChange $fresh.Identity 'Uninstall'}
}
function Show-FeatureChoices {
    $dialog=New-Object Windows.Forms.Form
    $dialog.Text='Suggestions based on the features you use';$dialog.Size=New-Object Drawing.Size(860,600)
    $dialog.MinimumSize=New-Object Drawing.Size(740,520);$dialog.StartPosition='CenterParent';$dialog.Font=$script:Form.Font
    $dialog.Add_Shown({param($sender,$event) Fit-WindowToDesktop $sender})
    $panel=New-Object Windows.Forms.TableLayoutPanel;$panel.Dock='Fill';$panel.ColumnCount=1;$panel.RowCount=3
    Add-PixelRow $panel 70;Add-PercentRow $panel 100;Add-PixelRow $panel 48;$dialog.Controls.Add($panel)
    $intro=New-Text "Tick only features you do not use. These choices add suggestions when you choose Add suggested.`r`nSaving these choices changes nothing on the TV. It does not select apps for uninstall."
    $intro.Dock='Fill';$intro.AutoSize=$false;$panel.Controls.Add($intro,0,0)
    $choices=New-Object Windows.Forms.FlowLayoutPanel;$choices.Dock='Fill';$choices.FlowDirection='TopDown';$choices.WrapContents=$false;$choices.AutoScroll=$true
    $boxes=@()
    foreach ($group in $script:SuggestionGroups) {
        $box=New-Object Windows.Forms.CheckBox;$box.Text=$group.label+"`r`n"+$group.note;$box.Width=770;$box.Height=66;$box.Margin='12,5,8,5'
        $box.Tag=$group.id;$box.Checked=($group.id -in $script:FeatureIds);$boxes+=@($box);$choices.Controls.Add($box)
    };$panel.Controls.Add($choices,0,1)
    $footer=New-Flow
    $save=New-Object Windows.Forms.Button;$save.Text='Save feature choices';$save.Width=195;$save.Height=32;$save.DialogResult='OK'
    $cancel=New-Object Windows.Forms.Button;$cancel.Text='Cancel';$cancel.Width=100;$cancel.Height=32;$cancel.DialogResult='Cancel'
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
$script:ActionMode.Add_SelectedIndexChanged({
    foreach ($row in $script:Rows) {$row.Checked=$false}
    $uninstall=([string]$script:ActionMode.SelectedItem -eq 'Uninstall user apps')
    $script:Grid.Columns['Tick'].HeaderText=if ($uninstall) {'Uninstall'} elseif ($script:Scan -and $script:Scan.PackageMethod -eq 'Hide') {'Hide'} else {'Disable'}
    $apply.Text=if ($uninstall) {'Review uninstall...'} else {'Review and apply...'}
    Show-Rows
})
