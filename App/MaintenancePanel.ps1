$script:HomeSetupTab=New-Object Windows.Forms.TabPage('Projectivy')
$script:SettingsTab=New-Object Windows.Forms.TabPage('Advanced')
$script:MaintenanceControls=New-Object 'System.Collections.Generic.List[object]'
$script:SettingsRows=@()
$homeLayout=New-Object Windows.Forms.TableLayoutPanel;$homeLayout.Dock='Fill';$homeLayout.ColumnCount=1;$homeLayout.RowCount=4;$homeLayout.Padding='12,8,12,8'
Add-PixelRow $homeLayout 105;Add-PixelRow $homeLayout 96;Add-PercentRow $homeLayout 100;Add-PixelRow $homeLayout 52;$script:HomeSetupTab.Controls.Add($homeLayout)
$homeHelp=New-Reader @'
Choose Projectivy on or off, then Set Home. On uses your exact supplied APK and reviews its accessibility service, visible Home override and boot choice. Original values are saved in Undo.

Tidy checks a Home press from outside Projectivy after setup. A saved boot choice still needs a real restart to verify startup. Keep the TV remote idle while the visible settings are read and applied.
'@
$homeLayout.Controls.Add($homeHelp,0,0)
$homeButtons=New-Flow
$settingsTile=New-Button 'Add Fire TV Settings tile...' 215
$homePicker=New-Button 'Try default-home picker' 195
$script:ProjectivyOn=New-Object Windows.Forms.RadioButton;$script:ProjectivyOn.Text='Projectivy on';$script:ProjectivyOn.Width=140;$script:ProjectivyOn.Margin='6,10,4,4'
$script:ProjectivyOff=New-Object Windows.Forms.RadioButton;$script:ProjectivyOff.Text='Projectivy off';$script:ProjectivyOff.Width=140;$script:ProjectivyOff.Margin='6,10,4,4'
$applyProjectivy=New-Button 'Apply Projectivy option...' 220
$script:ControlsWhileBusy.Add($script:ProjectivyOn);$script:ControlsWhileBusy.Add($script:ProjectivyOff)
$readHome=New-Button 'Read Home / startup status' 235
$openAccessibility=New-Button 'Open TV accessibility settings' 260
$testHome=New-Button 'Test Home button' 180
$homeButtons.Controls.AddRange(@($script:ProjectivyOn,$script:ProjectivyOff,$applyProjectivy,$settingsTile,$homePicker,$readHome,$openAccessibility,$testHome));$homeLayout.Controls.Add($homeButtons,0,1)
$script:HomeStatus=New-Reader 'Choose Home on or off, then Set Home. Projectivy controls its own startup options.'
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
$editBar=New-Flow
$script:SettingChoice=New-Object Windows.Forms.ComboBox;$script:SettingChoice.DropDownStyle='DropDownList';$script:SettingChoice.Width=310;$script:SettingChoice.DisplayMember='Label';$script:SettingChoice.Margin='4,6,4,4'
foreach ($d in $script:SettingDefinitions) {if ($d.Editable) {$null=$script:SettingChoice.Items.Add($d)}};$script:SettingChoice.SelectedIndex=0
$script:SettingValue=New-Object Windows.Forms.ComboBox;$script:SettingValue.DropDownStyle='DropDownList';$script:SettingValue.DisplayMember='Label';$script:SettingValue.Width=210;$script:SettingValue.Margin='4,6,4,4'
$reviewSetting=New-Button 'Review selected setting...' 235
$editBar.Controls.AddRange(@($script:SettingChoice,$script:SettingValue,$reviewSetting));$settingsLayout.Controls.Add($editBar,0,3)
$script:SettingNote=New-Text '';$script:SettingNote.Dock='Fill';$script:SettingNote.AutoSize=$false;$settingsLayout.Controls.Add($script:SettingNote,0,4)
foreach ($control in @($settingsTile,$homePicker,$script:ProjectivyOn,$script:ProjectivyOff,$applyProjectivy,$readHome,$testHome,$openAccessibility,$readSettings,$tvSettings,$tvAppSettings,$saveReview,$reviewSetting,$script:SettingChoice,$script:SettingValue)) {$script:MaintenanceControls.Add($control)}
$script:ControlsWhileBusy.Add($script:SettingChoice);$script:ControlsWhileBusy.Add($script:SettingValue)
function Update-MaintenanceStatus {
    $available=($null -ne $script:Scan -and -not $script:Busy)
    foreach ($control in $script:MaintenanceControls) {$control.Enabled=$available}
    $projectivy=Get-ProjectivyAvailability $(if ($null -ne $script:Scan) {$script:Scan.Identity} else {$null})
    $script:ProjectivyOn.Enabled=($available -and $projectivy.Supported)
    $script:ProjectivyOff.Enabled=$available
    $quick=Get-Variable quickProjectivy -Scope Script -ErrorAction SilentlyContinue
    if ($null -ne $quick -and $null -ne $quick.Value) {$quick.Value.Enabled=($available -and $projectivy.Supported)}
    $tileInstalled=($null -ne $script:Scan -and @($script:Scan.Rows | Where-Object Package -CEQ 'org.firetvtidy.settings').Count -gt 0)
    $settingsTile.Text=if ($tileInstalled) {'Open Fire TV Settings tile'} else {'Add Fire TV Settings tile...'}
    $reviewSetting.Enabled=($available -and $script:SettingValue.SelectedIndex -ge 0)
    $applyProjectivy.Enabled=($available -and ($script:ProjectivyOff.Checked -or ($script:ProjectivyOn.Checked -and $projectivy.Supported)))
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
    foreach ($row in $script:SettingsRows) {$null=$script:SettingsGrid.Rows.Add([object[]]@($row.Label,$row.Id,$row.Value,$row.State))}
    Update-SettingChoices
    Write-TidyLog "Read $($script:SettingsRows.Count) editable Android settings. No preference changed."
    foreach ($row in $script:SettingsRows) {Write-TidyLog ($row.Id+' = '+$row.Value+' | '+$row.State)}
}
function Review-HomeSetup([bool]$Off=$false) {
    if (-not $Off -and $null -ne $script:Scan -and -not (Get-ProjectivyAvailability $script:Scan.Identity).Supported) {Show-ProjectivyUnavailable $script:Scan.Identity;return}
    $fresh=Get-ReviewedDeviceScan
    $script:ProjectivyHomeObservation=$null
    if (-not $Off) {
        if (-not (Get-ProjectivyAvailability $fresh.Identity).Supported) {Show-ProjectivyUnavailable $fresh.Identity;return}
        if (-not (Ensure-ReviewedSuppliedProjectivy $fresh)) {return}
        $fresh=Get-ReviewedDeviceScan
    }
    Set-TidyProgress 'ReadingHomePreferences'
    $secure=@(New-ProjectivyHomePlan -Off:$Off);$preferences=@()
    if (-not $Off) {$preferences=@(New-ProjectivyPreferencePlan $fresh.Identity)}
    elseif ((Get-ProjectivyAvailability $fresh.Identity).Supported -and @($fresh.Rows | Where-Object Package -CEQ 'com.spocky.projengmenu').Count) {
        $status=Read-SuppliedProjectivyStatus $fresh.Identity $script:DataRoot
        if ($status.Exact) {$preferences=@(New-ProjectivyPreferencePlan $fresh.Identity -Off)}
    }
    $ops=@(if ($Off) {@($preferences)+@($secure)} else {@($secure)+@($preferences)})
    if ($ops.Count) {
        $text=if ($Off) {'Turn off the reviewed Projectivy Home/boot preferences and remove its own accessibility service. Other services stay.'} else {'Use your exact supplied Projectivy APK for Home. This sets its accessibility service, visible Home override and boot choice. Tidy then checks a real Home press. Amazon Home remains available.'}
        $text+="`r`n`r`nOriginal values are saved in Undo. Keep the TV remote idle while this runs.`r`n`r`n"
        foreach ($op in $ops) {$text+=$op.Label+': '+$op.Before.Value+' -> '+$op.After.Value+"`r`n"}
        if (-not (Confirm-Plan 'Review Projectivy Home' $text 'Set Home')) {return}
        try {Set-TidyProgress 'ApplyingHomePreferences';$path=Invoke-MaintenancePlan $fresh $ops $script:BackupRoot;$record=Read-MaintenanceRecord $path;if (@($record.Operations | Where-Object Status -CNE 'Done').Count) {throw 'Some Home preferences were not verified. Their record is in Undo.'}}
        finally {$script:LastChange=[DateTime]::UtcNow}
    }
    if ($script:CancelRequested) {$script:HomeStatus.Text='Home setup stopped. Read Activity; attempted changes remain in Undo.';return}
    if ($Off) {$script:ProjectivyHomeObservation=[pscustomobject]@{Identity=$fresh.Identity;Off=$true;HomeConfirmed=$false};$script:HomeStatus.Text='Projectivy Home redirect is off. Recorded preferences are in Undo.';return}
    $result=Confirm-ProjectivyHome $fresh.Identity
    if ($result.HomeConfirmed) {$script:HomeStatus.Text='Home button: Projectivy launcher confirmed. Projectivy boot choice is saved; a real restart checks startup.';$script:TaskOutcome='Home button reached Projectivy.'}
    else {$script:HomeStatus.Text='Home setup is incomplete: the Home button did not reach Projectivy. Read Activity for the observed screen.';$script:TaskOutcome='Projectivy Home is not confirmed. Read Activity.'}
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
$homeHelp.Text='Choose Projectivy on or off, then Set Home. Your supplied APK is checked first. Home setup reviews its visible override and boot controls, then verifies a Home press. Original preferences are saved in Undo.'
$script:SettingsGrid.Add_SelectionChanged({
    if ($script:SettingsGrid.SelectedRows.Count) {
        $id=[string]$script:SettingsGrid.SelectedRows[0].Cells['Id'].Value
        for ($i=0;$i -lt $script:SettingChoice.Items.Count;$i++) {if ($script:SettingChoice.Items[$i].Id -ceq $id) {$script:SettingChoice.SelectedIndex=$i;break}}
    }
})

$settingsButtons.Controls.Clear();$settingsButtons.Controls.AddRange(@($readSettings,$tvSettings,$saveReview))
