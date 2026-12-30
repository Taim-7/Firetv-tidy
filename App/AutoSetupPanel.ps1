$script:AutoSetupTab=New-Object Windows.Forms.TabPage('Settings')
$script:AutoSetupRows=@();$script:AutoSetupIdentity=$null;$script:SetupFilling=$false
$setupLayout=New-Object Windows.Forms.TableLayoutPanel;$setupLayout.Dock='Fill';$setupLayout.ColumnCount=1;$setupLayout.RowCount=6;$setupLayout.Padding='12,8,12,8'
Add-PixelRow $setupLayout 56;Add-PixelRow $setupLayout 50;Add-PercentRow $setupLayout 100;Add-PixelRow $setupLayout 78;Add-PixelRow $setupLayout 32;Add-PixelRow $setupLayout 50
$script:AutoSetupTab.Controls.Add($setupLayout)
$setupIntro=New-Text "Read settings to select suggested privacy, system and performance changes.`r`nAmazon menu checks open Settings on the TV. Keep playback paused and leave its remote alone while they run."
$setupIntro.Dock='Fill';$setupIntro.AutoSize=$false;$setupLayout.Controls.Add($setupIntro,0,0)
$setupButtons=New-Flow
$findSetup=New-Button 'Read settings' 150
$readAndroidOnly=New-Button 'Read Android settings only' 220
$script:IncludeTvMenus=New-Object DwellCheckBox;$script:IncludeTvMenus.Text='Include TV preferences';$script:IncludeTvMenus.AutoSize=$true;$script:IncludeTvMenus.Checked=$true;$script:IncludeTvMenus.Margin='7,9,6,4'
$script:ShowSetupOther=New-Object DwellCheckBox;$script:ShowSetupOther.Text='Show other results';$script:ShowSetupOther.AutoSize=$true;$script:ShowSetupOther.Checked=$false;$script:ShowSetupOther.Margin='7,9,6,4'
$script:ControlsWhileBusy.Add($script:IncludeTvMenus);$script:ControlsWhileBusy.Add($script:ShowSetupOther)
$tickSetup=New-Button 'Tick suggested' 145
$clearSetup=New-Button 'Untick all' 105
$setupButtons.Controls.AddRange(@($findSetup,$tickSetup,$clearSetup,$script:IncludeTvMenus,$script:ShowSetupOther));$setupLayout.Controls.Add($setupButtons,0,1)
$script:SetupGrid=New-Object Windows.Forms.DataGridView;$script:SetupGrid.Dock='Fill';$script:SetupGrid.AutoGenerateColumns=$false;$script:SetupGrid.AllowUserToAddRows=$false;$script:SetupGrid.AllowUserToDeleteRows=$false;$script:SetupGrid.RowHeadersVisible=$false;$script:SetupGrid.MultiSelect=$false;$script:SetupGrid.SelectionMode='FullRowSelect';$script:SetupGrid.AutoSizeColumnsMode='Fill'
$c=New-Object Windows.Forms.DataGridViewCheckBoxColumn;$c.Name='Tick';$c.HeaderText='Apply';$c.FillWeight=10;$null=$script:SetupGrid.Columns.Add($c)
foreach ($spec in @(@('Label','Suggested change',42),@('Group','Area',18),@('Current','Current',12),@('Target','Set to',10),@('State','Read result',18))) {
    $c=New-Object Windows.Forms.DataGridViewTextBoxColumn;$c.Name=$spec[0];$c.HeaderText=$spec[1];$c.FillWeight=$spec[2];$c.ReadOnly=$true;$c.SortMode='NotSortable';$null=$script:SetupGrid.Columns.Add($c)
};$script:SetupGrid.RowTemplate.Height=34;$setupLayout.Controls.Add($script:SetupGrid,0,2);$script:ControlsWhileBusy.Add($script:SetupGrid)
Register-DwellGridDataErrors $script:SetupGrid 'AutoSetupGrid'
$script:SetupDetails=New-Reader 'Click Read settings to load the available changes.';$setupLayout.Controls.Add($script:SetupDetails,0,3)
$script:SetupCount=New-Text '';$script:SetupCount.Margin='6,3,6,3';$setupLayout.Controls.Add($script:SetupCount,0,4)
$setupActions=New-Flow;$applySetup=New-Button 'Review and apply...' 190
$setupApps=New-Button 'App cleanup' 130;$setupProjectivy=New-Button 'Projectivy...' 140;$setupAds=New-Button 'Ad blocking...' 145
$setupMore=New-Button 'More settings...' 150
$setupActions.Controls.AddRange(@($applySetup,$setupProjectivy,$setupAds,$setupMore));$setupLayout.Controls.Add($setupActions,0,5)
function Update-AutoSetupStatus {
    $available=($null -ne $script:Scan -and -not $script:Busy)
    $findSetup.Enabled=$available;$readAndroidOnly.Enabled=$available
    $same=($available -and $null -ne $script:AutoSetupIdentity -and $script:AutoSetupIdentity.Id -ceq $script:Scan.Identity.Id -and $script:AutoSetupIdentity.Fingerprint -ceq $script:Scan.Identity.Fingerprint)
    $tickSetup.Enabled=($same -and $script:AutoSetupRows.Count -gt 0);$clearSetup.Enabled=$tickSetup.Enabled
    $selected=@($script:AutoSetupRows | Where-Object {$_.Checked -and $_.State -eq 'Ready'}).Count
    $applySetup.Enabled=($same -and $selected -gt 0)
    $ready=@($script:AutoSetupRows | Where-Object State -eq 'Ready').Count;$done=@($script:AutoSetupRows | Where-Object State -eq 'Already set').Count;$unavailable=@($script:AutoSetupRows | Where-Object State -eq 'Unavailable').Count;$notChecked=@($script:AutoSetupRows | Where-Object State -eq 'Not checked').Count
    $script:SetupCount.Text="$selected ticked  |  $ready ready  |  $done already set  |  $unavailable unavailable  |  $notChecked not checked"
    if (-not [Windows.Forms.SystemInformation]::HighContrast) {$applySetup.BackColor=[Drawing.Color]::FromArgb(37,84,166);$applySetup.ForeColor=[Drawing.Color]::White}
}
function Reset-AutoSetupView {
    $script:AutoSetupRows=@();$script:AutoSetupIdentity=$null;$script:SetupGrid.Rows.Clear()
    $script:SetupDetails.Text='Click Read settings to refresh this TV.'
    Update-AutoSetupStatus
}
function Show-AutoSetupRows {
    $script:SetupFilling=$true
    try {
        $script:SetupGrid.Rows.Clear()
        foreach ($row in @(Get-SetupRowsView $script:AutoSetupRows -ShowOtherResults:$script:ShowSetupOther.Checked)) {
            $i=$script:SetupGrid.Rows.Add();$view=$script:SetupGrid.Rows[$i];$view.Tag=$row
            [DwellGridCellBridge]::SetChecked($view.Cells['Tick'],[bool]$row.Checked)
            foreach($name in @('Label','Group','Current','Target','State')){[DwellGridCellBridge]::SetText($view.Cells[$name],[string]$row.$name)}
            $view.Cells['Label'].ToolTipText=$row.Note
            if ($row.State -ne 'Ready') {$view.Cells['Tick'].ReadOnly=$true;$view.Cells['Tick'].ToolTipText=$row.Note}
        }
    } finally {$script:SetupFilling=$false};Update-AutoSetupStatus
}
function Read-AutoSetupUI([bool]$SkipMenus=$false) {
    Assert-CurrentScan;$fresh=$script:Scan;Assert-ExpectedDeviceIdentity $fresh.Identity
    $script:AutoSetupRows=@();$script:AutoSetupIdentity=$null;Show-AutoSetupRows
    $rows=@(Get-AutoSetupRows $fresh -SkipMenus:$SkipMenus)
    Assert-ExpectedDeviceIdentity $fresh.Identity
    $script:AutoSetupRows=$rows;$script:AutoSetupIdentity=$fresh.Identity;Show-AutoSetupRows
    $script:SetupDetails.Text='Ready suggestions are ticked. Show other results reveals settings already applied, skipped menu checks, and failures with their reasons. Select a row for details.'
    if (-not @($rows | Where-Object State -eq 'Ready').Count) {$script:SetupDetails.Text='No changes are ready. Show other results displays what already matches and the exact reason for any unreadable setting.'}
    if ($SkipMenus) {$script:SetupDetails.Text='Android settings have been read. Click Read settings with Include TV preferences ticked to inspect autoplay and privacy switches too.'}
    if ($script:CancelRequested) {$script:SetupDetails.Text='Settings check stopped. Only the rows already read are shown. No preference changed.'}
    foreach ($row in @($rows | Where-Object State -EQ 'Unavailable')) {Write-TidyLog ($row.Label+': '+$row.State+'. '+$row.Note)}
    Write-TidyLog $script:SetupDetails.Text
}
function Apply-AutoSetupUI {
    Assert-CurrentScan
    if ($null -eq $script:AutoSetupIdentity -or $script:AutoSetupIdentity.Id -cne $script:Scan.Identity.Id -or $script:AutoSetupIdentity.Fingerprint -cne $script:Scan.Identity.Fingerprint) {throw 'Read settings for the current TV first.'}
    $ids=@($script:AutoSetupRows | Where-Object {$_.Checked -and $_.State -eq 'Ready'} | ForEach-Object Id)
    if (-not $ids.Count) {throw 'Tick a supported settings change first.'}
    $fresh=Get-ReviewedDeviceScan;$ops=@(New-AutoSetupPlan $fresh $ids)
    if (-not $ops.Count) {Write-TidyLog 'Selected settings choices already match. Nothing changed.';Read-AutoSetupUI $true;return}
    $lines=@("Device: $($fresh.Identity.Model) | $($fresh.Identity.Build)","Exact changes: $($ops.Count). Original values are saved in Undo before the first change.",'','Menu switches are changed through visible Amazon TV Settings controls. They can affect account preferences. Keep the remote idle while settings changes run. Unreadable controls stop that run; no guessed settings or blind toggle is used.','')
    foreach ($op in $ops) {
        $before=if ($op.Kind -eq 'MenuToggle') {$op.Before} else {if ($op.Before.Exists) {Format-SetupSettingValue $op.Name $op.Before.Value} else {'System default (not stored)'}}
        $after=if ($op.Kind -eq 'MenuToggle') {$op.After} else {Format-SetupSettingValue $op.Name $op.After.Value}
        $lines+=@($op.Label+': '+$before+' -> '+$after,'')
    }
    $lines+=@('Only these settings run. App cleanup, uninstall, Projectivy and VPN installation are separate choices. This does not remove every Home or video advert or promise a speed increase.')
    if (-not (Confirm-Plan 'Review selected settings' ($lines -join "`r`n") 'Apply these settings')) {return}
    try {
        $path=Invoke-AutoSetupPlan $fresh $ops $script:BackupRoot
        $record=Read-AutoSetupRecord $path
        foreach ($op in $record.Operations) {
            if ($op.Status -ne 'Done') {continue}
            foreach ($row in $script:AutoSetupRows) {
                $d=Get-SetupDefinition $row.Id
                if ($row.Id -ceq $op.Name -or ($row.Kind -eq 'ScopedSetting' -and $d.Field -ceq $op.Name)) {$row.Checked=$false;$row.Current=$row.Target;$row.State='Already set'}
            }
        }
        Show-AutoSetupRows
        $done=@($record.Operations | Where-Object Status -eq 'Done').Count;$pending=@($record.Operations | Where-Object Status -ne 'Done').Count
        $script:SetupDetails.Text="$done setting changes verified; $pending pending. The saved settings record is in Undo. Details are in Activity."
        foreach ($row in @($rows | Where-Object State -EQ 'Unavailable')) {Write-TidyLog ($row.Label+': '+$row.State+'. '+$row.Note)}
    Write-TidyLog $script:SetupDetails.Text
    } catch {Reset-AutoSetupView;throw} finally {$script:LastChange=[DateTime]::UtcNow;$script:SettingsRows=@();$script:SettingsGrid.Rows.Clear();Update-SettingChoices}
}
$script:SetupGrid.Add_CurrentCellDirtyStateChanged({if ($script:SetupGrid.IsCurrentCellDirty) {$script:SetupGrid.CommitEdit([Windows.Forms.DataGridViewDataErrorContexts]::Commit)}})
$script:SetupGrid.Add_CellValueChanged({param($sender,$event)
    if ($script:SetupFilling -or $event.RowIndex -lt 0 -or $event.ColumnIndex -ne 0) {return}
    $view=$script:SetupGrid.Rows[$event.RowIndex];$row=$view.Tag
    if ($null -ne $row) {$row.Checked=($row.State -eq 'Ready' -and [bool]$view.Cells['Tick'].Value);Update-AutoSetupStatus}
})
$script:SetupGrid.Add_SelectionChanged({if ($script:SetupGrid.SelectedRows.Count -and $null -ne $script:SetupGrid.SelectedRows[0].Tag) {$r=$script:SetupGrid.SelectedRows[0].Tag;$script:SetupDetails.Text=$r.Label+"`r`n"+$r.Note}})
$findSetup.Add_Click({$skip=-not $script:IncludeTvMenus.Checked;Run-Task {Read-AutoSetupUI $skip} 'Reading settings'})
$script:ShowSetupOther.Add_CheckedChanged({Show-AutoSetupRows})
$readAndroidOnly.Add_Click({Run-Task {Read-AutoSetupUI $true} 'Reading Android settings choices'})
$tickSetup.Add_Click({foreach ($row in $script:AutoSetupRows) {$row.Checked=($row.Suggested -and $row.State -eq 'Ready')};Show-AutoSetupRows})
$clearSetup.Add_Click({foreach ($row in $script:AutoSetupRows) {$row.Checked=$false};Show-AutoSetupRows})
$applySetup.Add_Click({Run-Task {Apply-AutoSetupUI} 'Applying suggested setup'})
$setupMore.Add_Click({Select-TidyPage $script:SettingsTab})
$setupApps.Add_Click({Select-TidyPage $appsTab});$setupProjectivy.Add_Click({Select-TidyPage $script:HomeSetupTab});$setupAds.Add_Click({Select-TidyPage $script:AdBlockTab})
Update-AutoSetupStatus
