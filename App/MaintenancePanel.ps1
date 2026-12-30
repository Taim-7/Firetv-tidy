$script:HomeSetupTab=New-Object Windows.Forms.TabPage('Projectivy')
$script:SettingsTab=New-Object Windows.Forms.TabPage('Advanced')
$script:MaintenanceControls=New-Object 'System.Collections.Generic.List[object]'
$script:SettingsRows=@()
$homeLayout=New-Object Windows.Forms.TableLayoutPanel;$homeLayout.Dock='Fill';$homeLayout.ColumnCount=1;$homeLayout.RowCount=4;$homeLayout.Padding='12,8,12,8'
Add-PixelRow $homeLayout 105;Add-PixelRow $homeLayout 96;Add-PercentRow $homeLayout 100;Add-PixelRow $homeLayout 52;$script:HomeSetupTab.Controls.Add($homeLayout)
$homeHelp=New-Reader @'
Choose Home & startup to read available options. Make changes yourself in normal TV settings.

Verify Home checks one Home press; startup still needs a real restart.
'@
$homeLayout.Controls.Add($homeHelp,0,0)
$homeButtons=New-Flow
$settingsTile=New-Button 'Add Fire TV Settings tile...' 215
$homePicker=New-Button 'Try default-home picker' 195
$script:ProjectivyOn=New-Object DwellRadioButton;$script:ProjectivyOn.Text='Projectivy on';$script:ProjectivyOn.Width=140;$script:ProjectivyOn.Margin='6,10,4,4'
$script:ProjectivyOff=New-Object DwellRadioButton;$script:ProjectivyOff.Text='Projectivy off';$script:ProjectivyOff.Width=140;$script:ProjectivyOff.Margin='6,10,4,4'
$applyProjectivy=New-Button 'Apply Projectivy option...' 220
$script:ControlsWhileBusy.Add($script:ProjectivyOn);$script:ControlsWhileBusy.Add($script:ProjectivyOff)
$readHome=New-Button 'Read Home / startup status' 235
$openAccessibility=New-Button 'Open TV accessibility settings' 260
$testHome=New-Button 'Test Home button' 180
$homeButtons.Controls.AddRange(@($script:ProjectivyOn,$script:ProjectivyOff,$applyProjectivy,$settingsTile,$homePicker,$readHome,$openAccessibility,$testHome));$homeLayout.Controls.Add($homeButtons,0,1)
$script:HomeStatus=New-Reader 'Connect a TV first to check Home & startup.'
$homeLayout.Controls.Add($script:HomeStatus,0,2)
$remote=New-Flow;$remote.Controls.Add((New-Text 'TV remote:'))
foreach ($name in @('Up','Down','Left','Right','OK','Back','Home','Menu')) {
    $button=New-Button $name 75;$button.Tag=$name
    $button.Add_Click({param($sender,$event) $selected=[string]$sender.Tag;Run-Task {Assert-CurrentScan;Send-TVButton $selected}})
    $remote.Controls.Add($button);$script:MaintenanceControls.Add($button)
};$homeLayout.Controls.Add($remote,0,3)

$settingsLayout=New-Object Windows.Forms.TableLayoutPanel;$settingsLayout.Dock='Fill';$settingsLayout.ColumnCount=1;$settingsLayout.RowCount=5;$settingsLayout.Padding='12,8,12,8'
Add-PixelRow $settingsLayout 65;Add-PixelRow $settingsLayout 50;Add-PercentRow $settingsLayout 100;Add-PixelRow $settingsLayout 55;Add-PixelRow $settingsLayout 50;$script:SettingsTab.Controls.Add($settingsLayout)
$settingsIntro=New-Text "Select a row, choose a value, then review it. Only the selected setting runs after its review; every write has a restore record.`r`nThe Settings tab has suggested changes for Amazon menu switches and supported Android values. Unreadable values are shown without a guessed original."
$settingsIntro.Dock='Fill';$settingsIntro.AutoSize=$false;$settingsLayout.Controls.Add($settingsIntro,0,0)
$settingsButtons=New-Flow
$readSettings=New-Button 'Read current settings' 185
$tvSettings=New-Button 'Open TV Settings' 145
$tvAppSettings=New-Button 'Open TV app settings' 175
$saveReview=New-Button 'Save full device review' 185
$receiptFolder=New-Button 'Uninstall receipts' 155
$settingsButtons.Controls.AddRange(@($readSettings,$tvSettings,$tvAppSettings,$saveReview,$receiptFolder));$settingsLayout.Controls.Add($settingsButtons,0,1)
$script:SettingsGrid=New-Object Windows.Forms.DataGridView;$script:SettingsGrid.Dock='Fill';$script:SettingsGrid.ReadOnly=$true;$script:SettingsGrid.MultiSelect=$false;$script:SettingsGrid.SelectionMode='FullRowSelect';$script:SettingsGrid.AutoGenerateColumns=$false
$script:SettingsGrid.AllowUserToAddRows=$false;$script:SettingsGrid.RowHeadersVisible=$false;$script:SettingsGrid.AutoSizeColumnsMode='Fill';$script:SettingsGrid.BackgroundColor=[Drawing.Color]::White
foreach ($column in @(@('Label','Setting',30),@('Id','Namespace / field',30),@('Value','Current value',18),@('State','Read result',15))) {
    $c=New-Object Windows.Forms.DataGridViewTextBoxColumn;$c.Name=$column[0];$c.HeaderText=$column[1];$c.FillWeight=$column[2];$null=$script:SettingsGrid.Columns.Add($c)
};$settingsLayout.Controls.Add($script:SettingsGrid,0,2)
Register-DwellGridDataErrors $script:SettingsGrid 'DeviceSettingsGrid'
$editBar=New-Flow
$script:SettingChoice=New-Object DwellComboBox;$script:SettingChoice.DropDownStyle='DropDownList';$script:SettingChoice.Width=310;$script:SettingChoice.DisplayMember='Label';$script:SettingChoice.Margin='4,6,4,4'
foreach ($d in $script:SettingDefinitions) {if ($d.Editable) {$null=$script:SettingChoice.Items.Add($d)}};$script:SettingChoice.SelectedIndex=0
$script:SettingValue=New-Object DwellComboBox;$script:SettingValue.DropDownStyle='DropDownList';$script:SettingValue.DisplayMember='Label';$script:SettingValue.Width=210;$script:SettingValue.Margin='4,6,4,4'
$reviewSetting=New-Button 'Review selected setting...' 235
$editBar.Controls.AddRange(@($script:SettingChoice,$script:SettingValue,$reviewSetting));$settingsLayout.Controls.Add($editBar,0,3)
$script:SettingNote=New-Text '';$script:SettingNote.Dock='Fill';$script:SettingNote.AutoSize=$false;$settingsLayout.Controls.Add($script:SettingNote,0,4)
foreach ($control in @($settingsTile,$homePicker,$script:ProjectivyOn,$script:ProjectivyOff,$applyProjectivy,$readHome,$testHome,$openAccessibility,$readSettings,$tvSettings,$tvAppSettings,$saveReview,$reviewSetting,$script:SettingChoice,$script:SettingValue)) {$script:MaintenanceControls.Add($control)}
$script:ControlsWhileBusy.Add($script:SettingChoice);$script:ControlsWhileBusy.Add($script:SettingValue)
function Update-MaintenanceStatus {
    $available=($null -ne $script:Scan -and -not $script:Busy)
    foreach ($control in $script:MaintenanceControls) {$control.Enabled=$available}
    $helper=Get-Variable helperHome -Scope Script -ErrorAction SilentlyContinue
    if($null -ne $helper -and $null -ne $helper.Value){$eligible=$null -ne $script:Scan -and $script:Scan.Identity.SDK -in @(28,29,30);$helper.Value.Visible=$eligible;$helper.Value.Enabled=($eligible -and $available)}
    $projectivy=Get-ProjectivyAvailability $(if ($null -ne $script:Scan) {$script:Scan.Identity} else {$null})
    $script:ProjectivyOn.Enabled=($available -and $projectivy.Supported)
    $script:ProjectivyOff.Enabled=$available
    $quick=Get-Variable quickProjectivy -Scope Script -ErrorAction SilentlyContinue
    if ($null -ne $quick -and $null -ne $quick.Value) {$quick.Value.Enabled=($available -and $projectivy.Supported)}
    $tileInstalled=($null -ne $script:Scan -and @($script:Scan.Rows | Where-Object Package -CEQ 'org.firetvtidy.settings').Count -gt 0)
    $settingsTile.Text=if ($tileInstalled) {'Open Fire TV Settings tile'} else {'Add Fire TV Settings tile...'}
    $reviewSetting.Enabled=($available -and $script:SettingValue.SelectedIndex -ge 0)
    $applyProjectivy.Enabled=($available -and ($script:ProjectivyOff.Checked -or ($script:ProjectivyOn.Checked -and $projectivy.Supported)))
    if(Get-Command Update-DwellLauncherPrimary -ErrorAction SilentlyContinue){Update-DwellLauncherPrimary}
}
function Update-SettingChoices {
    $d=$script:SettingChoice.SelectedItem;$script:SettingValue.Items.Clear()
    if ($null -ne $d) {$script:SettingValue.Items.AddRange([object[]]@(Get-SettingChoiceOptions $d.Id));$script:SettingNote.Text=$d.Note}
    $script:SettingValue.SelectedIndex=-1
    Update-MaintenanceStatus
}
function Show-SettingsObservations {
    $editable=@{};foreach ($d in $script:SettingDefinitions) {if ($d.Editable) {$editable[$d.Id]=$true}}
    $script:SettingsRows=@(Get-SettingsObservations -EditableOnly | Where-Object {$editable.ContainsKey($_.Id)})
    $script:SettingsGrid.Rows.Clear()
    foreach ($row in $script:SettingsRows) {
        $i=$script:SettingsGrid.Rows.Add();$view=$script:SettingsGrid.Rows[$i]
        foreach($name in @('Label','Id','Value','State')){[DwellGridCellBridge]::SetText($view.Cells[$name],[string]$row.$name)}
    }
    Update-SettingChoices
    Write-TidyLog "Read $($script:SettingsRows.Count) editable Android settings. No preference changed."
    foreach ($row in $script:SettingsRows) {Write-TidyLog ($row.Id+' = '+$row.Value+' | '+$row.State)}
}
function Review-HomeSetup([bool]$Off=$false) {
    Assert-CurrentScan
    $identity=$script:Scan.Identity
    if (-not (Get-ProjectivyAvailability $identity).Supported) {Show-ProjectivyUnavailable $identity;return}
    $installed=@($script:Scan.Rows | Where-Object Package -CEQ 'com.spocky.projengmenu')
    if ($installed.Count -ne 1 -or $installed[0].Hidden -or $installed[0].State -notin @(0,1)) {
        $script:HomeStatus.Text='Projectivy is not confirmed available. Check Apps or use Fire TV Settings; no launcher settings were changed.';return
    }
    $script:ProjectivyHomeObservation=$null
    $guide=if ($Off) {'In Projectivy, turn off General > Override current launcher and Power > Autostart on boot. If its Accessibility service is enabled, turn it off in normal TV settings. Keep Amazon Home installed. Return here and Verify Home button.'} else {'In Projectivy, review its own Home and startup options. Keep Amazon Home available, and make any changes yourself in normal TV settings. Do not run two redirects. Verify Home button afterwards; a restart is needed to check startup.'}
    $script:HomeStatus.Text=$guide
    if (-not (Confirm-Plan 'Open Projectivy settings on TV?' ($guide+"`r`n`r`nDwell Manager only opens Projectivy. No service or startup setting will be changed.") 'Open Projectivy') -or $script:CancelRequested) {return}
    Assert-CurrentScan
    Open-KnownHomeApp 'com.spocky.projengmenu'
    $script:TaskOutcome='Projectivy opened. Make any changes yourself on the TV.'
}

function Start-FireTVSettingsTile {
    Assert-CurrentScan
    $fresh=$script:Scan
    if (-not @($fresh.Rows | Where-Object Package -CEQ 'org.firetvtidy.settings').Count) {
        $path=Get-PinnedApk 'firetv-settings' (Join-Path $script:DataRoot 'Downloads')
        if ($script:CancelRequested) {return}
        $definition=Get-LauncherDefinition 'firetv-settings'
        $text="Device: $($fresh.Identity.Model) | Android API $($fresh.Identity.SDK)`r`nInstall: Fire TV Settings shortcut 1.0.0`r`nPackage: org.firetvtidy.settings`r`nImported APK: $($definition.Bytes) bytes, checked against its recorded SHA-256.`r`n`r`nThis adds a Fire TV Settings app tile to the TV app list used by Projectivy. It opens Amazon's dedicated Settings activity, the same route as the working PC button. It does not replace Projectivy's built-in Android settings item or pin a favourite; Projectivy controls app categories and visibility.`r`n`r`nThe shortcut requests no permissions and has no network access, service, boot receiver or background polling. No Home, accessibility, resolution or display preference is changed. Some Fire OS builds can refuse launches from an app even when ADB works; Tidy tests the installed tile itself after installation and keeps any failure in Activity.`r`n`r`nAn existing copy is never replaced. A separate install receipt is saved first. To remove the shortcut later, uninstall Fire TV Settings in the TV app settings or Tidy's user-app uninstall action. Cleanup Undo does not uninstall new apps."
        if (-not (Confirm-Plan 'Add a Settings tile inside Projectivy' $text 'Install Settings tile')) {return}
        $refreshed=$false
        try {$null=Install-KnownLauncher $fresh 'firetv-settings' $path (Join-Path $script:DataRoot 'Install-receipts')}
        finally {$script:LastChange=[DateTime]::UtcNow;$refreshed=Refresh-AfterDeviceChange $fresh.Identity 'Settings tile install'}
        if (-not $refreshed -or $script:CancelRequested) {return}
    }
    $script:HomeStatus.Text='Fire TV Settings tile installed. Testing its own open action. Look for Fire TV Settings in Projectivy TV apps or All apps; the built-in Android settings item is separate.'
    Open-FireTVSettingsTile $fresh.Identity
}
$script:SettingChoice.Add_SelectedIndexChanged({Update-SettingChoices});Update-SettingChoices
$script:SettingValue.Add_SelectedIndexChanged({Update-MaintenanceStatus})
$settingsTile.Add_Click({Run-Task {Start-FireTVSettingsTile} 'Adding or opening Settings tile'})
$homePicker.Add_Click({Run-Task {Assert-CurrentScan;Open-TVSettings 'Home picker'}})
$openAccessibility.Add_Click({Run-Task {Assert-CurrentScan;Open-TVSettings 'Accessibility'}})
$script:ProjectivyOn.Add_CheckedChanged({Update-MaintenanceStatus})
$script:ProjectivyOff.Add_CheckedChanged({Update-MaintenanceStatus})
$applyProjectivy.Add_Click({
    if (-not $script:ProjectivyOn.Checked -and -not $script:ProjectivyOff.Checked) {return}
    $turnOff=[bool]$script:ProjectivyOff.Checked
    Run-Task {Review-HomeSetup $turnOff}
})
$readHome.Add_Click({Run-Task {Assert-CurrentScan;$homeReport=Get-ProjectivyHomeReport;Write-TidyLog $homeReport;$script:HomeStatus.Text='Home status read. Details are in Activity; no preference was changed.'}})
$testHome.Add_Click({Run-Task {
    Assert-CurrentScan
    Write-TidyLog 'Testing one Home press. Wait eight seconds without pressing another TV button.'
    $script:HomeStatus.Text=Test-ProjectivyHomeButton $script:Scan.Identity
}})
$readSettings.Add_Click({Run-Task {Assert-CurrentScan;Show-SettingsObservations}})
$tvSettings.Add_Click({Run-Task {Assert-CurrentScan;Open-TVSettings 'Settings'} 'Opening Fire TV Settings'})
$tvAppSettings.Add_Click({Run-Task {Assert-CurrentScan;Open-TVSettings 'Applications'}})
$receiptFolder.Add_Click({$p=Join-Path $script:DataRoot 'Uninstall-receipts';$null=[IO.Directory]::CreateDirectory($p);Open-LocalFile $p})
$reviewSetting.Add_Click({Run-Task {
    if ($script:SettingValue.SelectedIndex -lt 0) {throw 'Choose the value you want before reviewing a setting.'}
    $d=$script:SettingChoice.SelectedItem;$value=[string]$script:SettingValue.SelectedItem.Value
    $fresh=Get-ReviewedDeviceScan
    $ops=@(New-ScopedPlan @(@{Id=$d.Id;Value=$value}));if (-not $ops.Count) {Write-TidyLog 'This setting already matches. Nothing changed.';return}
    $before=if ($ops[0].Before.Exists) {$ops[0].Before.Value} else {'not stored'}
    $text="$($d.Label)`r`n$($d.Id)`r`nCurrent: $before`r`nRequested: $value`r`n`r`n$($d.Note)`r`n`r`nOnly this setting runs. Its exact original value or absence is saved in Undo first. A read-back proves the saved value, not that every Fire OS component follows it."
    if (Confirm-Plan 'Review one setting' $text 'Apply this setting') {try {$null=Invoke-MaintenancePlan $fresh $ops $script:BackupRoot} finally {$script:LastChange=[DateTime]::UtcNow;Reset-AutoSetupView;$script:SettingsRows=@();$script:SettingsGrid.Rows.Clear();Update-SettingChoices};if (-not $script:CancelRequested) {Show-SettingsObservations}}
}})
$saveReview.Add_Click({
    $dialog=New-Object Windows.Forms.SaveFileDialog;$dialog.Filter='Device review (*.json)|*.json';$dialog.FileName='FireTV-full-review.json'
    try {if ($dialog.ShowDialog() -eq 'OK') {$path=$dialog.FileName;Run-Task {
        $fresh=Get-ReviewedDeviceScan
        $report=[pscustomobject]@{AppVersion=$script:AppVersion;CreatedUtc=[DateTime]::UtcNow.ToString('o');Model=$fresh.Identity.Model;Android=$fresh.Identity.Android;SDK=$fresh.Identity.SDK;Firmware=$fresh.Identity.Fingerprint;Apps=$fresh.Rows;Settings=@(Get-SettingsObservations);DiscoveredSettingNames=@(Get-SettingsNameInventory);SetupRead=@($script:AutoSetupRows | Select-Object Id,Label,State,Current,Target,Note);HomeAndStartup=Get-ProjectivyHomeReport;FeatureChoices=$script:FeatureIds;Activity=$script:Activity.Text;Note='Point-in-time review. It does not prove a performance gain or every Home/boot preference. Activity can contain local Windows record paths; review before sharing.'}
        Assert-ExpectedDeviceIdentity $fresh.Identity
        Write-AtomicJson $path $report;Write-TidyLog 'Saved the full app/settings/Home review. Review it before sharing.'
    }}} finally {$dialog.Dispose()}
})
Update-MaintenanceStatus

$homeButtons.Controls.Clear()
$quickProjectivy=New-Button 'Install / open Projectivy' 210
$quickProjectivy.Add_Click({Run-Task {Start-ProjectivyTrial} 'Opening Projectivy'})
$homeButtons.Controls.AddRange(@($script:ProjectivyOn,$script:ProjectivyOff,$applyProjectivy,$quickProjectivy,$settingsTile,$testHome))
$homeHelp.Text='Choose Home & startup to read available options. Make changes yourself in normal TV settings.'
$script:SettingsGrid.Add_SelectionChanged({
    if ($script:SettingsGrid.SelectedRows.Count) {
        $id=[string]$script:SettingsGrid.SelectedRows[0].Cells['Id'].Value
        for ($i=0;$i -lt $script:SettingChoice.Items.Count;$i++) {if ($script:SettingChoice.Items[$i].Id -ceq $id) {$script:SettingChoice.SelectedIndex=$i;break}}
    }
})

$settingsButtons.Controls.Clear();$settingsButtons.Controls.AddRange(@($readSettings,$tvSettings,$saveReview))
