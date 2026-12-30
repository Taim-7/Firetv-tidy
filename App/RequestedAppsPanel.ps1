function Show-RequestedApps {
    if (-not $script:Scan) {Show-Problem 'Connect and scan first.';return}
    $dialog=New-DwellDialog;$dialog.Text='Requested apps';$dialog.Size=New-Object Drawing.Size(950,560);$dialog.MinimumSize=New-Object Drawing.Size(850,480);$dialog.StartPosition='CenterParent';$dialog.Font=$script:Form.Font;$dialog.AutoScaleMode='Dpi'
    $dialog.Add_Shown({param($sender,$event) Fit-WindowToDesktop $sender})
    $layout=New-Object Windows.Forms.TableLayoutPanel;$layout.Dock='Fill';$layout.RowCount=5;$layout.ColumnCount=1;$layout.Padding='10,8,10,8'
    Add-PixelRow $layout 60;Add-PercentRow $layout 100;Add-PixelRow $layout 117;Add-PixelRow $layout 94;Add-PixelRow $layout 38;$dialog.Controls.Add($layout)
    $intro=New-Text 'Requested apps appear in the main app list. For Freeview, choose Find installed guide, or open an unrecognised app on the TV and choose Identify open app.'
    $intro.Dock='Fill';$intro.AutoSize=$false;$layout.Controls.Add($intro,0,0)
    $list=New-Object Windows.Forms.ListBox;$list.Dock='Fill';$list.DisplayMember='Label';$list.HorizontalScrollbar=$true;$layout.Controls.Add($list,0,1)
    $note=New-Reader;$layout.Controls.Add($note,0,2)
    $buttons=New-Flow;$layout.Controls.Add($buttons,0,3)
    $refresh=New-Object DwellButton;$refresh.Text='Refresh';$refresh.Width=100;$refresh.Height=32
    $identify=New-Object DwellButton;$identify.Text='Identify open app...';$identify.Width=190;$identify.Height=32
    $findGuide=New-Object DwellButton;$findGuide.Text='Find installed guide...';$findGuide.Width=172;$findGuide.Height=32
    $forget=New-Object DwellButton;$forget.Text='Forget PC match';$forget.Width=155;$forget.Height=32;$forget.Enabled=$false
    $tick=New-Object DwellButton;$tick.Text='Tick found apps';$tick.Width=165;$tick.Height=32
    $close=New-Object DwellButton;$close.Text='Close';$close.Width=100;$close.Height=32;$close.DialogResult='Cancel'
    $stopGuide=New-Object DwellButton;$stopGuide.Text='Stop';$stopGuide.Width=100;$stopGuide.Height=32;$stopGuide.Visible=$false;$stopGuide.Add_Click({$script:CancelRequested=$true});
    $phase=New-Text '';$phase.Dock='Fill';$phase.AutoSize=$false;$phase.Margin='4,2,4,2';$phase.Visible=$false;$layout.Controls.Add($phase,0,4)
    $buttons.Controls.AddRange(@($refresh,$identify,$findGuide,$forget,$tick,$close,$stopGuide));$dialog.CancelButton=$close
    $fill={
        $selected=if ($list.SelectedItem) {$list.SelectedItem.Id} else {''};$list.Items.Clear()
        foreach ($row in @(Get-RequestedAppsStatus $script:Scan)) {$state=$row.Status;$null=$list.Items.Add([pscustomobject]@{Id=$row.Id;Label=$row.Label+'  |  '+$state;Detail=$row.Detail})}
        if ($list.Items.Count) {$list.SelectedIndex=0;for ($i=0;$i -lt $list.Items.Count;$i++) {if ($list.Items[$i].Id -eq $selected) {$list.SelectedIndex=$i}}}
    }
    $list.Add_SelectedIndexChanged({if ($list.SelectedItem) {$note.Text=$list.SelectedItem.Detail+"`r`n`r`n"+(Get-RequestedAppDefinition $list.SelectedItem.Id).note;$forget.Enabled=($list.SelectedItem.Id -cin @($script:RequestBindings.Values))}})
    $refresh.Add_Click({Run-Task {Show-Scan (Get-ReviewedDeviceScan);& $fill}})
    $identify.Add_Click({Run-Task {
        if (-not $list.SelectedItem) {return};$id=$list.SelectedItem.Id;$fresh=Get-ReviewedDeviceScan
        $binding=New-RequestedAppBinding $fresh $id;$definition=Get-RequestedAppDefinition $id
        $text="Match $($definition.label) to the app you opened on the TV?`r`nPackage: $($binding.Package)`r`nActivity: $($binding.Component)`r`n`r`n$($definition.note)`r`n`r`nOnly accept if the TV is showing that app. This saves a match on this PC for this TV/build and makes it a suggestion. It does not disable or uninstall it. Home and protected system components cannot be matched."
        if (-not (Confirm-Plan 'Review requested-app match' $text 'Save this match')) {return}
        Save-RequestedAppBinding $binding $fresh
        Show-Scan (Get-DeviceScan);& $fill
    }})
    $findGuide.Add_Click({
        if($script:Busy){return}
        $controls=@($refresh,$identify,$findGuide,$forget,$tick);$enabled=@($controls|ForEach-Object Enabled)
        foreach($control in $controls){$control.Enabled=$false};$stopGuide.Visible=$true;$phase.Visible=$true;$script:ToolTaskPhase=$phase
        try {Run-Task {
            $fresh=Get-ReviewedDeviceScan
            $null=Find-InstalledFreeview $fresh
            if($script:CancelRequested){return}
            Show-Scan (Get-DeviceScan);& $fill
        } 'Finding installed guide (optional, up to 45 seconds)'}
        finally {$script:ToolTaskPhase=$null;$stopGuide.Visible=$false;$phase.Visible=$false;for($i=0;$i -lt $controls.Count;$i++){$controls[$i].Enabled=$enabled[$i]};if($list.SelectedItem){$forget.Enabled=($list.SelectedItem.Id -cin @($script:RequestBindings.Values))}}
    })
    $forget.Add_Click({Run-Task {
        if (-not $list.SelectedItem) {return};$id=$list.SelectedItem.Id;$fresh=Get-ReviewedDeviceScan
        Remove-RequestedAppBinding $fresh $id;Show-Scan (Get-DeviceScan);& $fill
    } 'Forgetting a PC app match'})
    $tick.Add_Click({
        if ($script:Busy) {return}
        if ([string]$script:ActionMode.SelectedItem -eq 'Uninstall user apps') {Show-Problem 'Choose Hide/disable before selecting requested apps.';return}
        $count=0
        foreach ($row in $script:Rows) {$role=Get-RequestedAppRole $row.Package $script:Scan.Identity;$row.Checked=($null -ne $role -and (Test-AppActionable $row));if ($row.Checked) {$count++}}
        Show-Rows;Write-TidyLog "$count requested app(s) selected for review.";$dialog.Close()
    })
    $dialog.Add_FormClosing({param($sender,$event) if ($script:Busy) {$event.Cancel=$true;$script:CancelRequested=$true}})
    Set-TidyTheme $dialog
    $previousDialog=$script:ToolDialog;$script:ToolDialog=$dialog
    try {& $fill;$null=$dialog.ShowDialog($script:Form)} finally {$script:ToolDialog=$previousDialog;$dialog.Dispose()}
}
