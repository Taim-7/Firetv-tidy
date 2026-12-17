#requires -Version 5.1
param([switch]$Demo,[switch]$StartupCheck,[switch]$Packaged,[string]$StartupDataRoot='',[object]$WindowIcon=$null,[object]$VerifyWindowIcon=$null,[object]$ManageStartMenu=$null)
$ErrorActionPreference = 'Stop'
function Assert-TidyScriptBundle([string]$Root) {
    $names=@('AdBlocking.ps1','AdBlockingPanel.ps1','AppSetup.ps1','AutoSetup.ps1','AutoSetupPanel.ps1','DeviceReview.ps1','Discovery.ps1','Engine.ps1','FireTV-Tidy.ps1','InterfacePanel.ps1','Inventory.ps1','InventoryPanel.ps1','LauncherPanel.ps1','Launchers.ps1','Maintenance.ps1','MaintenancePanel.ps1','RequestedApps.ps1','RequestedAppsPanel.ps1','Provisioning.ps1','catalogue.json','default-suggestions.json','requested-apps.json','suggestion-groups.json')
    foreach ($name in $names) {
        $path=Join-Path $Root $name
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {throw ('Missing app file: '+$name+'. Use a complete copy of FireTV-Tidy.exe or the source checkout.')}
    }
}
Assert-TidyScriptBundle $PSScriptRoot
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
. (Join-Path $PSScriptRoot 'Engine.ps1')
. (Join-Path $PSScriptRoot 'Discovery.ps1')
. (Join-Path $PSScriptRoot 'Launchers.ps1')
. (Join-Path $PSScriptRoot 'AdBlocking.ps1')
. (Join-Path $PSScriptRoot 'Inventory.ps1')
. (Join-Path $PSScriptRoot 'Maintenance.ps1')
. (Join-Path $PSScriptRoot 'AutoSetup.ps1')
. (Join-Path $PSScriptRoot 'DeviceReview.ps1')
. (Join-Path $PSScriptRoot 'RequestedApps.ps1')
. (Join-Path $PSScriptRoot 'AppSetup.ps1')
. (Join-Path $PSScriptRoot 'Provisioning.ps1')
$null = Import-Catalogue (Join-Path $PSScriptRoot 'catalogue.json')
Import-SuggestionGroups (Join-Path $PSScriptRoot 'suggestion-groups.json')
Import-RequestedApps (Join-Path $PSScriptRoot 'requested-apps.json')
$script:FeatureIds=@()

$localData=[Environment]::GetFolderPath('LocalApplicationData')
if (-not $localData -or -not [IO.Path]::IsPathRooted($localData)) {throw 'Windows did not supply a local app data folder.'}
if ($StartupDataRoot -and (-not $StartupCheck -or -not [IO.Path]::IsPathRooted($StartupDataRoot))) {throw 'An isolated data folder is only allowed for the startup check.'}
$script:DataRoot=if ($StartupDataRoot) {$StartupDataRoot} else {Join-Path $localData 'FireTV-Tidy'}
$script:Packaged=[bool]$Packaged;$script:ManageStartMenu=$ManageStartMenu
$script:UserApkRoot=Join-Path $script:DataRoot 'Private-apps'
if ($Packaged) {$script:LauncherBundleRoot=$script:UserApkRoot}
$script:BackupRoot = Join-Path $script:DataRoot 'Backups'
$script:HideHistoryRoot = $script:BackupRoot
$script:RequestBindingRoot=Join-Path $script:DataRoot 'Requested-apps'
Initialize-AutomaticSetup $script:DataRoot
$script:Busy = $false
$script:Scan = $null
$script:Rows = @()
$script:Filling = $false
$script:LastChange = [DateTime]::MinValue
$script:ControlsWhileBusy = New-Object 'System.Collections.Generic.List[object]'
$null = [IO.Directory]::CreateDirectory($script:DataRoot)
$script:StartupLog=Join-Path $script:DataRoot 'startup.log'
$script:StartupWatch=[Diagnostics.Stopwatch]::StartNew()
try {[IO.File]::WriteAllText($script:StartupLog,'Fire TV Tidy '+$script:AppVersion+" startup`r`n",(New-Object Text.UTF8Encoding($false)))} catch { }
function Write-StartupStage([string]$Stage) {
    try {[IO.File]::AppendAllText($script:StartupLog,('['+$script:StartupWatch.ElapsedMilliseconds+' ms] '+$Stage+"`r`n"),(New-Object Text.UTF8Encoding($false)))} catch { }
}
Write-StartupStage 'Building window controls'

function New-Button([string]$Text, [int]$Width = 120) {
    $b = New-Object Windows.Forms.Button
    $b.Text=$Text; $b.Width=$Width; $b.Height=36; $b.Margin='4,4,4,4'
    $b.FlatStyle='Flat';$b.FlatAppearance.BorderSize=1;$b.FlatAppearance.BorderColor=[Drawing.Color]::FromArgb(207,216,228)
    $b.BackColor=[Drawing.Color]::White;$b.ForeColor=[Drawing.Color]::FromArgb(31,45,65)
    $script:ControlsWhileBusy.Add($b)
    return $b
}
function New-Flow {
    $p=New-Object Windows.Forms.FlowLayoutPanel
    $p.Dock='Fill'; $p.WrapContents=$true; $p.AutoScroll=$true; $p.Padding='4,2,4,2'
    return $p
}
function New-Text([string]$Text) {
    $t=New-Object Windows.Forms.Label
    $t.Text=$Text; $t.AutoSize=$true; $t.Margin='6,10,6,4'
    return $t
}
function New-Reader([string]$Text='') {
    $r=New-Object Windows.Forms.TextBox
    $r.Multiline=$true; $r.ReadOnly=$true; $r.ScrollBars='Vertical'; $r.Dock='Fill'
    $r.BackColor=[Drawing.Color]::White; $r.Text=$Text; $r.BorderStyle='FixedSingle'
    return $r
}
function Add-PercentRow($Table,[int]$Height) {
    $null=$Table.RowStyles.Add((New-Object Windows.Forms.RowStyle([Windows.Forms.SizeType]::Percent,$Height)))
}
function Add-PixelRow($Table,[int]$Height) {
    $null=$Table.RowStyles.Add((New-Object Windows.Forms.RowStyle([Windows.Forms.SizeType]::Absolute,$Height)))
}
function Open-LocalFile([string]$Path) {
    Start-Process -FilePath $Path
}
function Show-Problem([string]$Message) {
    $script:UIHadProblem=$true;Write-TidyLog $Message
    # Keep the current page; Activity is available without losing the user's place.
}
function Fit-WindowToDesktop($Window) {
    $area=[Windows.Forms.Screen]::FromControl($Window).WorkingArea
    $Window.MinimumSize=New-Object Drawing.Size([Math]::Min($Window.MinimumSize.Width,$area.Width),[Math]::Min($Window.MinimumSize.Height,$area.Height))
    $Window.Size=New-Object Drawing.Size([Math]::Min($Window.Width,$area.Width),[Math]::Min($Window.Height,$area.Height))
    $x=[Math]::Max($area.Left,[Math]::Min($Window.Left,$area.Right-$Window.Width))
    $y=[Math]::Max($area.Top,[Math]::Min($Window.Top,$area.Bottom-$Window.Height))
    $Window.Location=New-Object Drawing.Point($x,$y)
}

$script:Form=New-Object Windows.Forms.Form
$script:Form.Text='Fire TV Tidy '+$script:AppVersion
if ($Packaged) {
    if ($WindowIcon -isnot [Drawing.Icon]) {throw 'The executable did not provide the Fire TV Tidy window icon.'}
    $script:Form.Icon=$WindowIcon
    $script:Form.ShowIcon=$true
    $script:Form.ShowInTaskbar=$true
}
$script:Form.Size=New-Object Drawing.Size(1200,850)
$script:Form.MinimumSize=New-Object Drawing.Size(1020,720)
$script:Form.StartPosition='CenterScreen'
$script:Form.AutoScaleMode='Dpi'
$script:Form.AutoScaleDimensions=New-Object Drawing.SizeF(96,96)
$script:Form.Font=New-Object Drawing.Font('Segoe UI',10)
$script:Form.BackColor=[Drawing.Color]::FromArgb(245,247,250)
$script:Form.Add_Shown({Write-StartupStage 'Window Shown entered';Fit-WindowToDesktop $script:Form;Write-StartupStage 'Window fitted to desktop'})

$layout=New-Object Windows.Forms.TableLayoutPanel
$layout.Dock='Fill'; $layout.ColumnCount=1; $layout.RowCount=5
Add-PixelRow $layout 52; Add-PixelRow $layout 48; Add-PixelRow $layout 48; Add-PixelRow $layout 58; Add-PercentRow $layout 100
$script:Form.Controls.Add($layout)

$heading=New-Text 'Fire TV Tidy'
$heading.Font=New-Object Drawing.Font('Segoe UI',19,[Drawing.FontStyle]::Bold)
$heading.Margin='12,5,24,0'
$headingBar=New-Flow
$headingBar.Controls.Add($heading)
$script:ProjectivyShortcut=New-Button 'Projectivy on/off...' 210
$script:ProjectivyShortcut.Margin='4,8,4,4'
$script:ProjectivyShortcut.Enabled=$false
$headingBar.Controls.Add($script:ProjectivyShortcut)
$layout.Controls.Add($headingBar,0,0)

$adbbar=New-Flow
$adbbar.Controls.Add((New-Text 'ADB:'))
$script:AdbLabel=New-Text 'Not found'
$script:AdbLabel.AutoSize=$false; $script:AdbLabel.Width=580; $script:AdbLabel.AutoEllipsis=$true
$adbbar.Controls.Add($script:AdbLabel)
$getAdb=New-Button 'Get ADB' 100; $chooseAdb=New-Button 'Choose adb.exe' 145
$adbbar.Controls.AddRange(@($getAdb,$chooseAdb)); $layout.Controls.Add($adbbar,0,1)

$connection=New-Flow
$connection.Controls.Add((New-Text 'TV IP (same network):'))
$script:Address=New-Object Windows.Forms.ComboBox
$script:Address.DropDownStyle='DropDown';$script:Address.DropDownWidth=250
$script:Address.Width=190; $script:Address.Margin='4,6,4,4'; $script:ControlsWhileBusy.Add($script:Address)
$savedTVs=Read-SavedTVEndpoints $script:DataRoot
if ($savedTVs.Endpoints.Count) {$script:Address.Items.AddRange([object[]]$savedTVs.Endpoints)}
$script:Address.Text=$savedTVs.LastSelected
$network=New-Button 'Connect & scan' 140
$findTVs=New-Button 'Find TVs' 110
$script:FindingEndpoints=$false;$script:FoundTVEndpoints=@()
$connection.Controls.AddRange(@($script:Address,$network,(New-Text 'Network connection only | port 5555 by default'))); $layout.Controls.Add($connection,0,2)

$script:DeviceInfo=New-Text 'Choose a TV, then Connect.'
$script:DeviceInfo.Dock='Fill'; $script:DeviceInfo.AutoSize=$false; $script:DeviceInfo.Margin='12,5,12,2'
$layout.Controls.Add($script:DeviceInfo,0,3)

$tabs=New-Object Windows.Forms.TabControl
$tabs.Dock='Fill'; $tabs.Margin='10,0,10,10'
$tabs.Multiline=$true
$layout.Controls.Add($tabs,0,4)
$appsTab=New-Object Windows.Forms.TabPage('Apps')
$optionsTab=New-Object Windows.Forms.TabPage('Options')
$undoTab=New-Object Windows.Forms.TabPage('Undo')
$logTab=New-Object Windows.Forms.TabPage('Activity')
# Keep secondary views detached. InterfacePanel builds the three main pages once.

$appLayout=New-Object Windows.Forms.TableLayoutPanel
$appLayout.Dock='Fill'; $appLayout.ColumnCount=1; $appLayout.RowCount=6
Add-PixelRow $appLayout 50;Add-PixelRow $appLayout 48; Add-PercentRow $appLayout 100; Add-PixelRow $appLayout 105; Add-PixelRow $appLayout 28; Add-PixelRow $appLayout 48
$appsTab.Controls.Add($appLayout)
$filters=New-Flow
$filters.Controls.Add((New-Text 'Find:'))
$script:Search=New-Object Windows.Forms.TextBox
$script:Search.Width=230; $script:Search.Margin='4,6,4,4'
$script:Filter=New-Object Windows.Forms.ComboBox
$script:Filter.DropDownStyle='DropDownList'; $script:Filter.Width=180; $script:Filter.Margin='4,6,4,4'
$script:Filter.Items.AddRange(@('All apps','User apps','System apps','Hidden apps','Uninstall candidates','Suggested','Optional','Review','Protected','Unavailable','Ticked only'))
$script:Filter.SelectedIndex=0
$suggest=New-Button 'Suggested cleanup' 155; $clear=New-Button 'Untick all' 100; $tickVisible=New-Button 'Tick visible' 110
$filters.Controls.AddRange(@($script:Search,$script:Filter,$suggest,$clear,$tickVisible)); $appLayout.Controls.Add($filters,0,0)
$script:ControlsWhileBusy.Add($script:Search); $script:ControlsWhileBusy.Add($script:Filter)
$modeBar=New-Flow
$modeBar.Controls.Add((New-Text 'Action:'))
$script:ActionMode=New-Object Windows.Forms.ComboBox
$script:ActionMode.DropDownStyle='DropDownList';$script:ActionMode.Width=200;$script:ActionMode.Margin='4,6,4,4'
$script:ActionMode.Items.AddRange(@('Hide/disable','Uninstall user apps'));$script:ActionMode.SelectedIndex=0
$modeBar.Controls.Add($script:ActionMode);$script:ControlsWhileBusy.Add($script:ActionMode)
$modeBar.Controls.Add((New-Text 'Sort:'))
$script:SortApps=New-Object Windows.Forms.ComboBox
$script:SortApps.DropDownStyle='DropDownList';$script:SortApps.Width=210;$script:SortApps.Margin='4,6,4,4'
$script:SortApps.Items.AddRange(@('Category, then name','Name','Package','State, then name','User/system, then name'));$script:SortApps.SelectedIndex=0
$modeBar.Controls.Add($script:SortApps);$script:ControlsWhileBusy.Add($script:SortApps)
$featureChoices=New-Button 'Feature choices...' 165
$completeReview=New-Button 'Requested apps...' 175
$modeBar.Controls.AddRange(@($featureChoices,$completeReview));$appLayout.Controls.Add($modeBar,0,1)

$script:Grid=New-Object Windows.Forms.DataGridView
$script:Grid.Dock='Fill'; $script:Grid.AllowUserToAddRows=$false; $script:Grid.AllowUserToDeleteRows=$false
$script:Grid.AllowUserToResizeRows=$false; $script:Grid.RowHeadersVisible=$false
$script:Grid.AutoSizeColumnsMode='Fill'; $script:Grid.SelectionMode='FullRowSelect'; $script:Grid.MultiSelect=$false
$script:Grid.BackgroundColor=[Drawing.Color]::White; $script:Grid.BorderStyle='FixedSingle'
$script:Grid.AutoGenerateColumns=$false; $script:Grid.EditMode='EditOnEnter'
$script:Grid.RowTemplate.Height=30
$checkColumn=New-Object Windows.Forms.DataGridViewCheckBoxColumn
$checkColumn.Name='Tick'; $checkColumn.HeaderText='Disable'; $checkColumn.FillWeight=9
$null=$script:Grid.Columns.Add($checkColumn)
foreach ($column in @(@('App','App',28),@('Group','Group',18),@('State','State',16),@('Decision','Choice',14),@('Package','Package',42))) {
    $c=New-Object Windows.Forms.DataGridViewTextBoxColumn
    $c.Name=$column[0]; $c.HeaderText=$column[1]; $c.FillWeight=[single]$column[2]; $c.ReadOnly=$true
    $null=$script:Grid.Columns.Add($c)
}
$script:ControlsWhileBusy.Add($script:Grid)
$appLayout.Controls.Add($script:Grid,0,2)
$script:Details=New-Reader 'Select an app for details. Tick the apps you want to turn off, then Review changes.'
$script:Details.Margin='6,8,6,4'; $appLayout.Controls.Add($script:Details,0,3)
$script:Count=New-Text ''; $script:Count.Margin='7,2,0,0'; $appLayout.Controls.Add($script:Count,0,4)
$actions=New-Flow
$apply=New-Button 'Review and apply...' 180
$apply.BackColor=[Drawing.Color]::FromArgb(217,232,251)
$export=New-Button 'Save scan report' 150
$reboot=New-Button 'Restart TV...' 125
$retryRefused=New-Button 'Recheck refused apps' 185
$script:Stop=New-Button 'Stop after this step' 170; $script:Stop.Enabled=$false
$actions.Controls.AddRange(@($apply,$export,$reboot,$retryRefused,$script:Stop)); $appLayout.Controls.Add($actions,0,5)

$optionLayout=New-Object Windows.Forms.TableLayoutPanel
$optionLayout.Dock='Fill'; $optionLayout.ColumnCount=1; $optionLayout.RowCount=3; $optionLayout.Padding='14,8,14,8'
Add-PixelRow $optionLayout 90; Add-PixelRow $optionLayout 120; Add-PercentRow $optionLayout 100
$optionsTab.Controls.Add($optionLayout)
$script:Half=New-Object Windows.Forms.CheckBox
$script:Half.Text="Try shorter animations at 0.5x (optional)`r`nChanges three animation durations. A supplied Fire OS 8 report says this broke menu navigation.`r`nLeave unticked for the first cleanup. Undo restores the previous values."
$script:Half.Dock='Fill'; $script:Half.AutoSize=$false
$optionLayout.Controls.Add($script:Half,0,0); $script:ControlsWhileBusy.Add($script:Half)
$script:Dns=New-Object Windows.Forms.CheckBox
$script:Dns.Text="Use the DNS provider selected in the Ad blocking tab (Android 9+; optional).`r`nA saved hostname does not prove active filtering. Test playback and use Undo or Turn off DNS filters if an app stops working."
$script:Dns.Dock='Fill'; $script:Dns.AutoSize=$false
$optionLayout.Controls.Add($script:Dns,0,1); $script:ControlsWhileBusy.Add($script:Dns)
$manual=New-Reader 'The Settings tab lists suggested privacy and system preferences. These legacy animation and Private DNS trials remain optional.'
$optionLayout.Controls.Add($manual,0,2)

$undoLayout=New-Object Windows.Forms.TableLayoutPanel
$undoLayout.Dock='Fill'; $undoLayout.ColumnCount=1; $undoLayout.RowCount=3; $undoLayout.Padding='10,8,10,8'
Add-PixelRow $undoLayout 82; Add-PercentRow $undoLayout 100; Add-PixelRow $undoLayout 50
$undoTab.Controls.Add($undoLayout)
$undoExplanation=New-Text 'Choose a saved change, then Review Undo. Restore the newest changes first. Undo checks this TV and firmware before restoring recorded values.'
$undoExplanation.Dock='Fill'; $undoExplanation.AutoSize=$false; $undoLayout.Controls.Add($undoExplanation,0,0)
$script:Backups=New-Object Windows.Forms.ListBox
$script:Backups.Dock='Fill'; $script:Backups.HorizontalScrollbar=$true; $script:Backups.DisplayMember='Label'
$undoLayout.Controls.Add($script:Backups,0,1); $script:ControlsWhileBusy.Add($script:Backups)
$undoButtons=New-Flow
$restore=New-Button 'Review and undo...' 170; $loadBackup=New-Button 'Open undo file...' 150; $openBackups=New-Button 'Open records folder' 170; $reloadBackups=New-Button 'Refresh records' 135
$undoButtons.Controls.AddRange(@($restore,$loadBackup,$openBackups,$reloadBackups)); $undoLayout.Controls.Add($undoButtons,0,2)

$activityLayout=New-Object Windows.Forms.TableLayoutPanel
$activityLayout.Dock='Fill'; $activityLayout.ColumnCount=1; $activityLayout.RowCount=2
Add-PercentRow $activityLayout 100; Add-PixelRow $activityLayout 48; $logTab.Controls.Add($activityLayout)
$script:Activity=New-Reader
$script:Activity.Font=New-Object Drawing.Font('Consolas',9)
$activityLayout.Controls.Add($script:Activity,0,0)
$activityButtons=New-Flow
$dnsCheck=New-Button 'Check DNS status' 155; $activityButtons.Controls.Add($dnsCheck)
$saveLog=New-Button 'Save activity log' 150; $activityButtons.Controls.Add($saveLog)
$activityLayout.Controls.Add($activityButtons,0,1)

Write-StartupStage 'Building LauncherPanel.ps1'
. (Join-Path $PSScriptRoot 'LauncherPanel.ps1')
Write-StartupStage 'Building AdBlockingPanel.ps1'
. (Join-Path $PSScriptRoot 'AdBlockingPanel.ps1')
Write-StartupStage 'Building InventoryPanel.ps1'
. (Join-Path $PSScriptRoot 'InventoryPanel.ps1')
Write-StartupStage 'Building RequestedAppsPanel.ps1'
. (Join-Path $PSScriptRoot 'RequestedAppsPanel.ps1')
Write-StartupStage 'Building MaintenancePanel.ps1'
. (Join-Path $PSScriptRoot 'MaintenancePanel.ps1')
Write-StartupStage 'Building AutoSetupPanel.ps1'
. (Join-Path $PSScriptRoot 'AutoSetupPanel.ps1')
Write-StartupStage 'Building InterfacePanel.ps1'
. (Join-Path $PSScriptRoot 'InterfacePanel.ps1')

$script:ActivityLog=''
function Get-TidyDiagnosticText([string]$ActivityText) {
    $target=if ($script:Target) {$script:Target} else {'Not confirmed'}
    $identity=if ($null -ne $script:Scan) {$script:Scan.Identity.Model+' | API '+$script:Scan.Identity.SDK+' | '+$script:Scan.Identity.Fingerprint} else {'No current scan'}
    $lines=New-Object 'System.Collections.Generic.List[string]'
    $lines.Add('=== FIRE TV TIDY DIAGNOSTICS ===');$lines.Add('Version: '+$script:AppVersion);$lines.Add('ADB: '+$script:AdbPath);$lines.Add('TV connection: '+$target);$lines.Add('Device: '+$identity)
    foreach ($name in @('ADB_SERVER_SOCKET','ANDROID_ADB_SERVER_PORT','ANDROID_SERIAL')) {$value=[Environment]::GetEnvironmentVariable($name);if ($value) {$lines.Add($name+': '+$value)}}
    $lines.Add('');$lines.Add('=== ACTIVITY ===');$lines.Add($ActivityText.TrimEnd());$lines.Add('');$lines.Add('=== RECENT ADB REPLIES ===')
    foreach ($item in $script:AdbDiagnostics) {
        $repeats=if ($item.PSObject.Properties['RepeatCount'] -and $item.RepeatCount -gt 1) {' | '+$item.RepeatCount+' identical ready checks; latest '+$item.LastSeen} else {''}
        $lines.Add('['+$item.Time+'] '+$item.Path+' '+$item.Command+' | exit '+$item.Code+$repeats)
        if ($item.Out) {$lines.Add('stdout: '+$item.Out)};if ($item.Error) {$lines.Add('stderr: '+$item.Error)};if ($item.Failure) {$lines.Add('exception: '+$item.Failure)}
    }
    $lines.Add('=== END DIAGNOSTICS ===')
    return $lines -join "`r`n"
}
function Refresh-DiagnosticBox {
    # Logging reads no device state. The report uses only already-recorded results.
    $script:Activity.Text=Get-TidyDiagnosticText $script:ActivityLog
    $script:Activity.SelectionStart=$script:Activity.TextLength;$script:Activity.ScrollToCaret()
}
function Add-ActivityMessage([string]$Message) {
    $script:ActivityLog+=('['+[DateTime]::Now.ToString('HH:mm:ss')+'] '+$Message+"`r`n")
    if ($script:ActivityLog.Length -gt 160000) {$cut=$script:ActivityLog.IndexOf("`n",$script:ActivityLog.Length-140000);if ($cut -ge 0) {$script:ActivityLog='[Earlier activity omitted from this box]'+"`r`n"+$script:ActivityLog.Substring($cut+1)}}
    Refresh-DiagnosticBox
}
function Copy-TidyDiagnostics {
    Refresh-DiagnosticBox
    try {[Windows.Forms.Clipboard]::SetText($script:Activity.Text);$script:StatusMessage='Diagnostics copied. Review addresses, paths and app names before sharing.';Update-TaskIndicator}
    catch {$script:UIHadProblem=$true;Write-TidyLog 'Clipboard is busy. Select the Activity box and press Ctrl+A, Ctrl+C.'}
}
function Clear-TidyActivity {
    if ($script:Busy) {return}
    $script:ActivityLog='';$script:AdbDiagnostics.Clear();$script:UIHadProblem=$false;$script:StatusMessage='Activity cleared. Saved Undo records stay intact.'
    Refresh-DiagnosticBox;Update-TaskIndicator
}

$script:ProgressHandler = {
    param($message)
    $script:StatusMessage=$message
    Update-TaskIndicator
}
$script:LogHandler = {
    param($message)
    Add-ActivityMessage $message
    # Detailed output belongs in Activity, never in the connection/status strip.
    Update-TaskIndicator
}
$script:PumpHandler = { [Windows.Forms.Application]::DoEvents() }
$script:UiExceptionHandler=[Threading.ThreadExceptionEventHandler]{param($sender,$event)
    if ($script:Busy) {$script:CancelRequested=$true}
    try {Write-TidyLog ('UI error details: '+$event.Exception.ToString());Show-Problem 'An interface action stopped. Copy diagnostics from the Activity box; saved Undo records were kept.'}
    catch {[Console]::Error.WriteLine($event.Exception.ToString())}
}
[Windows.Forms.Application]::add_ThreadException($script:UiExceptionHandler)

function Update-Count {
    $visible=@(foreach ($view in $script:Grid.Rows) {$view.Tag})
    $rows=@(if ($null -ne $script:Scan) {$script:Rows})
    $summary=Get-InventorySelectionSummary $rows $visible
    $outside=if ($summary.OutsideView) {" ($($summary.OutsideView) outside this view)"} else {''}
    $searched=($script:Search.Text.Trim().Length -gt 0)
    $scopeHint=if ($searched) {'  |  Search includes all states in this view'} else {''}
    $script:Count.Text=if ($null -eq $script:Scan) {'Scan a TV to search its apps.'}
        else {"$($summary.Shown) of $($summary.Total) apps shown  |  $($summary.Selected) ticked$outside$scopeHint"}
    Update-InventoryActions
}
function Show-Rows {
    $script:SearchTimer.Stop()
    $selected=Get-SelectedInventoryRow;$selectedPackage=if ($selected) {$selected.Package} else {''}
    $script:Filling=$true
    $script:Grid.SuspendLayout()
    try {
        $script:Grid.Rows.Clear()
        $query=$script:Search.Text.Trim()
        $filter=[string]$script:Filter.SelectedItem
        $rows=@(if ($null -ne $script:Scan) {$script:Rows})
        foreach ($row in @(Get-InventoryView $rows $filter $query ([string]$script:SortApps.SelectedItem) $script:FeatureIds -HideUnavailable:$script:HideUnavailable.Checked -HideOff:$script:HideOff.Checked -Mode ([string]$script:ActionMode.SelectedItem))) {
            $index=$script:Grid.Rows.Add([object[]]@([bool]$row.Checked,$row.Label,$row.Category,$row.StateLabel,(Get-InventoryChoiceText $row),$row.Package))
            $gridRow=$script:Grid.Rows[$index]; $gridRow.Tag=$row
            $gridRow.Cells['Decision'].ToolTipText=$row.Description
            if ($row.Checked -and -not [Windows.Forms.SystemInformation]::HighContrast) {$gridRow.DefaultCellStyle.BackColor=[Drawing.Color]::FromArgb(231,241,255)}
            if (-not (Test-AppActionable $row ([string]$script:ActionMode.SelectedItem))) {
                $gridRow.Cells[0].ReadOnly=$true
                $gridRow.DefaultCellStyle.ForeColor=if ([Windows.Forms.SystemInformation]::HighContrast) {[Drawing.SystemColors]::GrayText} else {[Drawing.Color]::FromArgb(105,111,120)}
                $gridRow.Cells[0].Style.BackColor=if ([Windows.Forms.SystemInformation]::HighContrast) {[Drawing.SystemColors]::Control} else {[Drawing.Color]::FromArgb(235,238,242)}
            }
            if ($row.Package -ceq $selectedPackage) {$script:Grid.ClearSelection();$gridRow.Selected=$true;$script:Grid.CurrentCell=$gridRow.Cells['App']}
        }
    } finally { $script:Filling=$false;$script:Grid.ResumeLayout() }
    Show-SelectedAppDetails
    Update-Count
}
function Show-Scan($Scan) {
    Reset-DeviceViewScope $Scan.Identity -InvalidateObservations
    Reset-AutoSetupView
    $script:Scan=$Scan; $script:Rows=@($Scan.Rows)
    $script:DeviceInfo.Text=Format-ScanSummary $Scan
    $script:ConnectionBadge.Text='Scanned  |  API '+$Scan.Identity.SDK
    $script:Grid.Columns['Tick'].HeaderText=if ([string]$script:ActionMode.SelectedItem -eq 'Uninstall user apps') {'Uninstall'} elseif ($Scan.PackageMethod -eq 'Hide') {'Hide'} else {'Disable'}
    if ($Scan.PackageMethod -eq 'Hide') {
        $script:ConnectionBadge.Text=if ($Scan.KnownPackageRefusals) {'API 22  |  App hiding limited'} else {'API 22  |  Hiding trial'}
        if ($Scan.HideCapability.State -eq 'Denied') { $script:ConnectionBadge.Text='API 22  |  Hiding unavailable' }
    }
    if ($Scan.KnownPackageRefusals) {$script:DeviceInfo.Text+="  |  $($Scan.KnownPackageRefusals) previous refusal(s) excluded"}
    $script:Dns.Enabled=($Scan.Identity.SDK -ge 28)
    if ($Scan.Identity.SDK -lt 28) { $script:Dns.Checked=$false }
    Show-Rows
    $retryRefused.Enabled=(-not $script:Busy)
    Update-LauncherStatus
    Update-AdBlockingStatus
    Update-MaintenanceStatus
    Update-AutoSetupStatus
}
function Show-DisconnectedView {
    Reset-MediaWatch
    $retryRefused.Enabled=$false
    $script:Scan=$null; $script:Half.Checked=$false; $script:Dns.Checked=$false
    $script:Rows=@()
    $script:DeviceInfo.Text='Choose a saved TV or use Find TVs, then Scan and preview.'
    $script:ConnectionBadge.Text='Not connected'
    Clear-StartPreview
    Show-Rows
    Update-LauncherStatus
    Update-AdBlockingStatus
    Update-StartWorkspace
    $script:SettingsRows=@();$script:SettingsGrid.Rows.Clear();Update-SettingChoices
    $script:HomeStatus.Text='Choose Home on or off, then Set Home.'
    Update-MaintenanceStatus
    Update-AutoSetupStatus
}
function Get-AdbPathIssue([string]$Path) {
    try {
        if (-not $Path -or -not [IO.Path]::IsPathRooted($Path) -or [IO.Path]::GetFileName($Path) -ine 'adb.exe' -or -not (Test-Path -LiteralPath $Path -PathType Leaf -ErrorAction Stop)) {return 'Select adb.exe from the official Platform Tools folder.'}
        $folder=Split-Path -Parent $Path
        foreach ($dll in @('AdbWinApi.dll','AdbWinUsbApi.dll')) {
            if (-not (Test-Path -LiteralPath (Join-Path $folder $dll) -PathType Leaf -ErrorAction Stop)) {return "Keep $dll beside adb.exe. Extract the whole Platform Tools folder."}
        }
    } catch {return 'The ADB path could not be read. Select adb.exe from the official Platform Tools folder.'}
    return ''
}
function Find-Adb {
    $candidates=New-Object 'System.Collections.Generic.List[string]'
    $saved=Join-Path $script:DataRoot 'adb-path.txt'
    $explicit=Join-Path $script:DataRoot 'adb-path-explicit.txt'
    # WriteAllText saves UTF-8 without a BOM. Windows PowerShell otherwise assumes ANSI.
    $savedPath=''
    if (Test-Path -LiteralPath $saved -PathType Leaf) {
        try {$savedPath=([string](Get-Content -LiteralPath $saved -Raw -Encoding UTF8)).Trim()}
        catch {Write-TidyLog 'The saved ADB path could not be read. Checking the usual folders.'}
    }
    if ($savedPath -and (Test-Path -LiteralPath $explicit -PathType Leaf)) {$candidates.Add($savedPath)}
    $documents=[Environment]::GetFolderPath('MyDocuments')
    foreach ($pair in @(@($documents,'plat-tools\adb.exe'),@($env:USERPROFILE,'Documents\plat-tools\adb.exe'))) {
        if ($pair[0]) {try {$candidates.Add((Join-Path $pair[0] $pair[1] -ErrorAction Stop))} catch { }}
    }
    if ($savedPath) {$candidates.Add($savedPath)}
    $localSdk=if ($env:LOCALAPPDATA) {try {Join-Path $env:LOCALAPPDATA 'Android\Sdk' -ErrorAction Stop} catch { }}
    foreach ($base in @($PSScriptRoot,(Join-Path $script:DataRoot 'Tools'),$env:ANDROID_SDK_ROOT,$env:ANDROID_HOME,$localSdk)) {
        if ($base) {
            try {$candidates.Add((Join-Path $base 'adb.exe' -ErrorAction Stop));$candidates.Add((Join-Path $base 'platform-tools\adb.exe' -ErrorAction Stop))} catch { }
        }
    }
    $pathCommand=Get-Command adb.exe -CommandType Application -ErrorAction SilentlyContinue
    if ($pathCommand) { $candidates.Add($pathCommand.Source) }
    $script:AdbPath=$null
    foreach ($path in $candidates) {
        if (-not (Get-AdbPathIssue $path)) {$script:AdbPath=$path;break}
    }
    $script:AdbLabel.Text=if ($script:AdbPath) { $script:AdbPath } else { 'Not found. Choose adb.exe or download ADB here.' }
}
function Use-AdbPath([string]$Path) {
    $issue=Get-AdbPathIssue $Path
    if ($issue) {throw $issue}
    $oldPath=$script:AdbPath;$script:AdbPath=$Path
    try {$null=Invoke-Adb -AdbArguments @('version')} catch {$script:AdbPath=$oldPath;throw}
    if ($oldPath -cne $Path -and $null -ne $script:Scan) {Show-DisconnectedView;Write-TidyLog 'ADB program changed. Connect and scan again before reviewing device changes.'}
    [IO.File]::WriteAllText((Join-Path $script:DataRoot 'adb-path.txt'),$Path)
    [IO.File]::WriteAllText((Join-Path $script:DataRoot 'adb-path-explicit.txt'),'Selected by user')
    $script:AdbLabel.Text=$Path
    Update-StartWorkspace
}
function Set-Busy([bool]$Value) {
    $script:Busy=$Value
    foreach ($control in $script:ControlsWhileBusy) { $control.Enabled=-not $Value }
    $script:Stop.Enabled=$Value
    $script:Form.UseWaitCursor=$Value
    if ($null -ne $script:ToolDialog) {$script:ToolDialog.UseWaitCursor=$Value}
    Set-TaskIndicator $Value
    if (-not $Value -and $script:Scan -and $script:Scan.Identity.SDK -lt 28) { $script:Dns.Enabled=$false }
    if (-not $Value) { $retryRefused.Enabled=($null -ne $script:Scan);Update-LauncherStatus;Update-AdBlockingStatus;Update-MaintenanceStatus;Update-InventoryActions;Update-AutoSetupStatus }
    Update-StartWorkspace;Update-UndoWorkspace;Update-TvToolActions
}
function Run-Task([scriptblock]$Action,[string]$Task='Working') {
    if ($script:Busy) { return }
    $script:TaskTitle=$Task;$script:StatusMessage=$Task;$script:TaskOutcome='';$script:UIHadProblem=$false
    Set-Busy $true; $script:CancelRequested=$false
    try {
        & $Action
        if (-not $script:UIHadProblem) {$script:StatusMessage=if ($script:CancelRequested) {'Stopped.'} elseif ($script:TaskOutcome) {$script:TaskOutcome} elseif ($null -ne $script:Scan) {'Connected.'} else {'Ready.'}}
    }
    catch {
        $problem=$_.Exception.Message;$script:UIHadProblem=$true
        if ($_.Exception.Data['AdbConnectionFailure'] -or $problem -match '(?i)(device offline|device.*not found|no devices/emulators found|still offline|selected TV is offline|transport.*(?:closed|error))') {
            $connectionNote=if ($null -ne $script:Scan -or $script:Target) {'ADB connection lost.'} else {'ADB connection was not confirmed.'}
            if ($script:AutomaticActive -or $null -ne $script:AutomaticWatchIdentity) {Suspend-AutomaticSetup 'The connection was lost. No automatic write will be replayed.'}
            Show-DisconnectedView
            Write-TidyLog ($connectionNote+' The old scan and selected changes were cleared. Connect & scan checks an existing connection before retrying this TV. It does not resume writes or erase Undo records.')
        }
        Write-TidyLog ('Error location: '+$_.InvocationInfo.PositionMessage+"`r`n"+'Call path: '+$_.ScriptStackTrace)
        Show-Problem $problem
    }
    finally {
        try {Reload-Records}
        catch {$script:UIHadProblem=$true;Write-TidyLog ('Could not refresh the Undo list. Existing records were kept. '+$_.Exception.Message)}
        finally {Set-Busy $false}
    }
}
function Test-CurrentUndoRecord($Record) {
    return ($null -ne $Record -and $null -ne $script:Scan -and
        $Record.DeviceId -ceq $script:Scan.Identity.Id -and $Record.Fingerprint -ceq $script:Scan.Identity.Fingerprint -and $Record.Remaining -gt 0)
}
function Update-UndoWorkspace {
    $choice=$script:Backups.SelectedItem
    $restore.Enabled=(-not $script:Busy -and (Test-CurrentUndoRecord $choice))
    $note=if ($null -eq $script:Scan) {'Scan a TV to see which records can be restored.'}
        elseif ($null -eq $choice) {'No Undo records are available yet.'}
        elseif ($choice.DeviceId -cne $script:Scan.Identity.Id) {'This record belongs to a different TV.'}
        elseif ($choice.Fingerprint -cne $script:Scan.Identity.Fingerprint) {'This record is for different firmware. Restore is blocked.'}
        elseif ($choice.Remaining -eq 0) {'There is nothing left to restore in this record.'}
        else {'This matches the selected TV and firmware. Review each proposed restore before applying.'}
    $undoExplanation.Text=$note+[Environment]::NewLine+'Undo covers recorded app states and settings, not installed APKs, app data or resets.'
}
function Reload-Records {
    $selected=$script:Backups.SelectedItem
    $script:Backups.Items.Clear()
    $records=@(Get-SavedRecordIndex $script:BackupRoot)
    $matching=@($records | Where-Object {Test-CurrentUndoRecord $_})
    $other=@($records | Where-Object {-not (Test-CurrentUndoRecord $_)})
    foreach ($record in $matching+$other) {$null=$script:Backups.Items.Add($record)}
    if ($script:Backups.Items.Count) {
        $pool=if ($matching.Count) {$matching} else {$other}
        $keep=if ($null -ne $selected) {@($pool | Where-Object Path -CEQ $selected.Path | Select-Object -First 1)} else {@()}
        if ($keep) {$script:Backups.SelectedItem=$keep[0]} else {$script:Backups.SelectedIndex=0}
    }
    Update-UndoWorkspace
}
function Confirm-Plan([string]$Title,[string]$Text,[string]$ButtonText,[switch]$ReadOnly) {
    $dialog=New-Object Windows.Forms.Form
    $dialog.Text=$Title; $dialog.Size=New-Object Drawing.Size(880,630); $dialog.MinimumSize=New-Object Drawing.Size(700,480)
    $dialog.StartPosition='CenterParent'; $dialog.Font=$script:Form.Font
    $dialog.ShowInTaskbar=$false
    if ($script:Packaged) {$dialog.Icon=$script:Form.Icon}
    $dialog.Add_Shown({param($sender,$event) Fit-WindowToDesktop $sender})
    $panel=New-Object Windows.Forms.TableLayoutPanel
    $panel.Dock='Fill'; $panel.RowCount=2; Add-PercentRow $panel 100; Add-PixelRow $panel 48
    $null=$dialog.Controls.Add($panel)
    $read=New-Reader $Text; $null=$panel.Controls.Add($read,0,0)
    $buttons=New-Flow
    if (-not $ReadOnly) {
        $yes=New-Object Windows.Forms.Button; $yes.Text=$ButtonText; $yes.Width=180; $yes.Height=32; $yes.DialogResult='OK'
        $null=$buttons.Controls.Add($yes)
    }
    $no=New-Object Windows.Forms.Button; $no.Text=if ($ReadOnly) {'Close'} else {'Cancel'}
    $no.Width=100; $no.Height=32; $no.DialogResult='Cancel'
    $null=$buttons.Controls.Add($no); $null=$panel.Controls.Add($buttons,0,1)
    $dialog.AcceptButton=$no; $dialog.CancelButton=$no
    $null=Set-TidyTheme $dialog
    try {$owner=if ($null -ne $script:ToolDialog) {$script:ToolDialog} else {$script:Form};return ($dialog.ShowDialog($owner) -eq 'OK') } finally { $dialog.Dispose() }
}
function Apply-Selection {
    if ([string]$script:ActionMode.SelectedItem -eq 'Uninstall user apps') {Uninstall-SelectedApps;return}
    if (-not $script:Scan) { throw 'Connect and scan your TV first.' }
    $packages=@($script:Rows | Where-Object { $_.Checked } | ForEach-Object { $_.Package })
    if ($packages.Count -eq 0 -and -not $script:Half.Checked -and -not $script:Dns.Checked) { throw 'Tick an app or an optional setting first.' }
    $old=$script:Scan
    $fresh=Get-DeviceScan -RetryHideRefusals:$old.RetryHideRefusals
    if ($fresh.Identity.Id -ne $old.Identity.Id -or $fresh.Identity.Fingerprint -ne $old.Identity.Fingerprint) { throw 'The device changed since your selection. Scan and choose again.' }
    $dnsId=if ($script:Dns.Checked) {Get-SelectedDnsProviderId} else {''}
    $review=New-ReviewPlan $fresh $packages -HalfAnimations:$script:Half.Checked -DnsProviderId $dnsId
    $ops=@($review.Operations)
    foreach ($message in $review.SkippedSettings) { Write-TidyLog $message }
    if ($ops.Count -eq 0) {
        if ($review.SkippedSettings.Count) { throw ($review.SkippedSettings -join "`r`n") }
        throw 'Those apps or settings already match the requested state. Nothing needs changing.'
    }
    $lines=New-Object 'System.Collections.Generic.List[string]'
    $lines.Add("Device: $($fresh.Identity.Model) | $($fresh.Identity.Build)")
    $lines.Add("Exact changes: $($ops.Count). App data stays. A local undo record is saved before the first change.")
    $lines.Add('')
    if ($fresh.PackageMethod -eq 'Hide' -and @($ops | Where-Object Kind -eq 'HiddenPackage').Count) {
        $lines.Add('LEGACY HIDING TRIAL: your API 22 build refused ordinary disabling in the supplied log. This uses the separate Android 5 hiding command for user 0. App data stays, but the hidden app becomes unavailable from normal app lists. Fire OS may refuse this method too.')
        $lines.Add($fresh.HideCapability.Description)
        $lines.Add('The tool tries selected user-installed apps first, then other selected apps. A refusal for one app does not cancel other apps. A shared permission/command error or lost read-back stops later attempts. Undo restores the recorded visible flag with unhide; no uninstall, root or permission grant is used.')
        $lines.Add('')
    }
    foreach ($message in $review.SkippedSettings) { $lines.Add($message);$lines.Add('') }
    foreach ($op in $ops) {
        if ($op.Kind -in @('Package','HiddenPackage')) {
            $verb=if ($op.Kind -eq 'HiddenPackage') {'HIDE (trial)'} else {'DISABLE'}
            $lines.Add("${verb}: $($op.Label) [$($op.Name)]")
            $info=$fresh.Rows | Where-Object { $_.Package -eq $op.Name } | Select-Object -First 1
            $lines.Add($info.Description)
        } else { $lines.Add("SETTING: $($op.Name) -> $($op.After.Value)") }
        $lines.Add('')
    }
    $lines.Add('Some Fire OS builds refuse protected changes. A refused app stays as it was. A lost connection stops the run; keep the undo record and reconnect.')
    $lines.Add('DNS filters cannot remove every Home or video advert.')
    if (-not (Confirm-Plan 'Review the proposed changes' ($lines -join "`r`n") 'Apply these changes')) { return }
    $resultPath=$null
    try { $resultPath=Invoke-ChangePlan $fresh $ops $script:BackupRoot }
    catch {
        $script:Scan=$null
        $script:DeviceInfo.Text='Apply stopped. Review Activity and Undo, then scan again. Any attempted changes remain in the saved record.'
        Show-Rows
        throw
    } finally { $script:LastChange=[DateTime]::UtcNow }
    $script:Half.Checked=$false; $script:Dns.Checked=$false
    $refreshed=Refresh-AfterDeviceChange $fresh.Identity 'Cleanup'
    $result=Read-UndoJournal $resultPath
    if ($refreshed) {$script:DeviceInfo.Text="$($fresh.Identity.Model) | $(Format-RunSummary $result)"}
    $script:TaskOutcome='App changes recorded. Details are in Activity; restore from Undo.'
}
function Undo-File([string]$Path) {
    $record=Read-TidyRecord $Path
    $restorable=@(Get-RestorableTidyOperations $record)
    if (-not $restorable.Count) {
        $script:TaskOutcome='Nothing left to restore in this record. No TV changes were sent.'
        Write-TidyLog $script:TaskOutcome
        return
    }
    if (-not $script:Target) {throw 'Scan the correct TV before restoring this record.'}
    Assert-CurrentScan
    if ($record.Identity.Id -cne $script:Scan.Identity.Id) {throw 'This Undo record belongs to another TV. Nothing was changed.'}
    if ($record.Identity.Fingerprint -cne $script:Scan.Identity.Fingerprint) {throw 'This Undo record was saved on another firmware version. Nothing was changed.'}
    $lines=New-Object 'System.Collections.Generic.List[string]'
    $lines.Add("Undo record: $($record.CreatedUtc)"); $lines.Add("Device: $($record.Identity.Model) | $($record.Identity.Build)")
    $lines.Add('Only attempted changes from this record are considered. Outside changes stay for review. Restore newer runs first.'); $lines.Add('')
    foreach ($op in $restorable) {
        if ($op.Kind -eq 'Package') { $lines.Add("RESTORE: $($op.Label) [$($op.Name)] -> $(Get-StateLabel $op.Before)") }
        elseif ($op.Kind -ceq 'ExperimentalPackage') {
            $lines.Add("RESTORE EXPERIMENT: $($op.Label) [$($op.Name)] -> $(Get-StateLabel $op.RestoreState)")
            if ($op.Before -ne $op.RestoreState) {$lines.Add('Undo turns this app explicitly ON. This firmware cannot restore its original DEFAULT flag.') }
        }
        elseif ($op.Kind -eq 'HiddenPackage') { $lines.Add("UNHIDE: $($op.Label) [$($op.Name)] -> originally visible; preserve original enabled state $($op.EnabledBefore)") }
        elseif ($op.Kind -eq 'MenuToggle') { $lines.Add("RESTORE: $($op.Label) -> $($op.Before)") }
        elseif ($op.Kind -eq 'Permission') { $lines.Add('RESTORE: revoke the Home on Fire secure-settings grant made by this run. Turn off its Accessibility service switch in the app before undoing the grant. Other services stay as they are.') }
        else {
            $value=if ($op.Before.Exists) { $op.Before.Value } else { '(setting was absent; delete it)' }
            $lines.Add("RESTORE: $($op.Name) -> $value")
        }
    }
    if (Confirm-Plan 'Review undo' ($lines -join "`r`n") 'Restore these changes') {
        Suspend-AutomaticSetup 'Undo was requested, so automatic changes will not overwrite restored values.'
        try { Invoke-TidyUndo $Path }
        catch {
            $script:Scan=$null
            $script:DeviceInfo.Text='Undo stopped. Read Activity, reconnect if needed and retry the same record. Scan again before making more changes.'
            Show-Rows
            throw
        } finally { $script:LastChange=[DateTime]::UtcNow }
        $null=Refresh-AfterDeviceChange $record.Identity 'Undo'
        $script:TaskOutcome='Restore check complete. See Activity for the result.'
    }
}
function Download-Adb {
    $licence=New-Object Windows.Forms.Form
    $licence.Text='Google Platform Tools'; $licence.Size=New-Object Drawing.Size(650,290); $licence.StartPosition='CenterParent'; $licence.Font=$script:Form.Font
    $p=New-Object Windows.Forms.FlowLayoutPanel
    $p.Dock='Fill'; $p.FlowDirection='TopDown'; $p.Padding='16,12,16,12'; $p.WrapContents=$false
    $licence.Controls.Add($p)
    $explain=New-Text "ADB comes from Google's official SDK Platform Tools download.`r`nRead Google's SDK terms at the link before accepting them."
    $explain.MaximumSize=New-Object Drawing.Size(590,0); $p.Controls.Add($explain)
    $link=New-Object Windows.Forms.LinkLabel
    $link.Text='Read the SDK licence and download details'; $link.AutoSize=$true; $link.Margin='6,12,6,8'
    $link.Add_LinkClicked({ Start-Process 'https://developer.android.com/tools/releases/platform-tools' }); $p.Controls.Add($link)
    $agree=New-Object Windows.Forms.CheckBox
    $agree.Text="I have read and accept Google's Android SDK terms."; $agree.Width=590; $agree.Height=35; $p.Controls.Add($agree)
    $download=New-Object Windows.Forms.Button
    $download.Text='Download Platform Tools'; $download.Width=240; $download.Height=34; $download.Enabled=$false; $download.DialogResult='OK'; $p.Controls.Add($download)
    $agree.Add_CheckedChanged({ $download.Enabled=$agree.Checked })
    $licence.CancelButton=$null
    Set-TidyTheme $licence
    try { if ($licence.ShowDialog($script:Form) -ne 'OK') { return } } finally { $licence.Dispose() }
    $folder=Join-Path $script:DataRoot 'Tools'
    $null=[IO.Directory]::CreateDirectory($folder)
    $temporary=Join-Path $folder ('download-'+[Guid]::NewGuid().ToString('N'))
    $null=[IO.Directory]::CreateDirectory($temporary)
    $zip=Join-Path $temporary 'platform-tools.zip'
    $client=New-Object Net.WebClient
    try {
        [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Write-TidyLog 'Downloading SDK Platform Tools over HTTPS from dl.google.com...'
        $task=$client.DownloadFileTaskAsync([Uri]'https://dl.google.com/android/repository/platform-tools-latest-windows.zip',$zip)
        $watch=[Diagnostics.Stopwatch]::StartNew()
        while (-not $task.IsCompleted) {
            [Windows.Forms.Application]::DoEvents()
            if ($script:CancelRequested -or $watch.Elapsed.TotalSeconds -gt 180) { $client.CancelAsync(); throw 'ADB download cancelled or timed out. You can download it in your browser and choose adb.exe.' }
            [Threading.Thread]::Sleep(80)
        }
        $task.GetAwaiter().GetResult()
        Expand-Archive -LiteralPath $zip -DestinationPath $temporary -Force
        $source=Join-Path $temporary 'platform-tools'
        foreach ($name in @('adb.exe','AdbWinApi.dll','AdbWinUsbApi.dll')) {
            if (-not (Test-Path -LiteralPath (Join-Path $source $name))) { throw 'The Google download did not contain the expected files.' }
        }
        $destination=Join-Path $folder 'platform-tools'
        if (Test-Path -LiteralPath $destination) { throw 'An existing Platform Tools folder was kept. Choose its adb.exe, or remove it yourself before downloading a replacement.' }
        Move-Item -LiteralPath $source -Destination $destination
        Use-AdbPath (Join-Path $destination 'adb.exe')
        Write-TidyLog 'ADB is ready. Enter the TV IP address and choose Connect & scan.'
    } finally { $client.Dispose(); if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Recurse -Force } }
}

$script:Grid.Add_CurrentCellDirtyStateChanged({
    if ($script:Grid.IsCurrentCellDirty) { $null=$script:Grid.CommitEdit([Windows.Forms.DataGridViewDataErrorContexts]::Commit) }
})
$script:Grid.Add_CellValueChanged({
    param($sender,$event)
    if ($script:Filling -or $event.RowIndex -lt 0 -or $event.ColumnIndex -ne 0) { return }
    $gridRow=$script:Grid.Rows[$event.RowIndex]; $row=$gridRow.Tag
    if (-not $row) { return }
    $row.Checked=([bool]$gridRow.Cells[0].Value -and (Test-AppActionable $row ([string]$script:ActionMode.SelectedItem)) -and $null -ne $script:Scan)
    if ([bool]$gridRow.Cells[0].Value -ne $row.Checked) { $gridRow.Cells[0].Value=$row.Checked }
    Update-Count
})
$script:Grid.Add_SelectionChanged({
    if ($script:Filling -or $script:Grid.SelectedRows.Count -eq 0) { return }
    Show-SelectedAppDetails;Update-InventoryActions
})
$script:Search.Add_TextChanged({Queue-InventorySearch})
$script:Filter.Add_SelectedIndexChanged({Show-Rows})
$suggest.Add_Click({
    if ($null -eq $script:Scan) {return}
    if ([string]$script:ActionMode.SelectedItem -eq 'Uninstall user apps') {Show-Problem 'Choose user apps manually for uninstall. Suggested cleanup keeps app data.';return}
    $set=Get-SuggestedPackageSet $script:Rows $script:FeatureIds;$added=0
    foreach ($row in $script:Rows) {
        if (-not $row.Checked -and $set.ContainsKey($row.Package) -and (Test-AppActionable $row)) {$row.Checked=$true;$added++}
    }
    Show-Rows
    $script:StatusMessage=if ($added) {"Added $added suggested apps to the ticks on this TV. Existing ticks kept."} else {'No new suggested apps were added. Existing ticks kept.'}
    Update-TaskIndicator
})
$clear.Add_Click({ foreach ($row in $script:Rows) { $row.Checked=$false }; Show-Rows })
$tickVisible.Add_Click({
    if (-not $script:Scan) { Show-Problem 'Scan the connected TV first.'; return }
    Show-Rows
    foreach ($view in $script:Grid.Rows) { $row=$view.Tag; if (Test-AppActionable $row ([string]$script:ActionMode.SelectedItem)) { $row.Checked=$true } }
    Show-Rows
})
$script:Stop.Add_Click({ if ($script:AutomaticActive) {Suspend-AutomaticSetup 'You stopped the automatic run.'}; $script:CancelRequested=$true; $script:Stop.Enabled=$false; Write-TidyLog 'Stop requested. The current command will finish and be recorded first.' })
function Get-TVConnectionInput {
    $text=([string]$script:Address.Text).Trim()
    if ($text) {return $text}
    # Windows may commit SelectedItem before updating the editable text field.
    if ($null -ne $script:Address.SelectedItem) {return ([string]$script:Address.SelectedItem).Trim()}
    return ''
}
function Select-TVEndpoint([string]$Endpoint) {
    if ($script:Busy -or $script:FindingEndpoints -or -not $Endpoint) {return}
    $chosen=ConvertTo-NetworkTarget $Endpoint
    $script:Address.Text=$chosen
    if ($script:Scan -and $script:Target -ceq $chosen) {return}
    $script:DeviceInfo.Text='Selected '+$chosen+'. Choose Scan and preview to read it.'
    $script:StatusMessage='Ready to scan. No TV changes have been sent.';Update-TaskIndicator
}
function Connect-SelectedTV([switch]$PreviewSetup) {
    if ($script:Busy) {return}
    # Capture the address before Run-Task disables the ComboBox or pumps UI events.
    $chosenEndpoint=Get-TVConnectionInput
    $task=if ($PreviewSetup) {'Scanning for a read-only setup preview'} else {'Connecting'}
    Run-Task {Start-NetworkScan -Endpoint $chosenEndpoint -DiscoveredTarget -PreviewSetup:$PreviewSetup} $task
}
function Set-TVEndpointChoices([string[]]$Choices,[string]$SelectedAddress) {
    $wasFilling=$script:FindingEndpoints;$script:FindingEndpoints=$true
    try {
        $script:Address.Items.Clear()
        $choicesToShow=@($Choices | Select-Object -Unique)
        if ($choicesToShow.Count) {$script:Address.Items.AddRange([object[]]$choicesToShow)}
        $script:Address.SelectedIndex=-1
        $script:Address.Text=$SelectedAddress
    } finally {$script:FindingEndpoints=$wasFilling}
}
function Initialize-SavedTVSelection {
    # Startup reads only PC files. A saved address waits for an explicit scan.
    $saved=Read-SavedTVEndpoints $script:DataRoot
    Set-TVEndpointChoices $saved.Endpoints $saved.LastSelected
    Update-StartWorkspace
    $script:StatusMessage=if ($saved.Endpoints.Count) {'Saved TVs loaded. Choose one, then Scan and preview.'} else {'Enter a TV IP or use Find TVs.'}
    $script:DeviceInfo.Text=$script:StatusMessage
    Update-TaskIndicator
}
function Start-TVDiscovery {
    Set-TidyProgress 'FindingTVs'
    $before=Get-TVConnectionInput
    Reset-MediaWatch
    $endpoints=@(Find-NetworkTVEndpoints)
    if ($script:CancelRequested) {return}
    # Discovery offers unverified addresses for this session. Only a verified scan can save one.
    $script:FoundTVEndpoints=$endpoints
    $saved=Read-SavedTVEndpoints $script:DataRoot
    $next=if (-not $before -and $endpoints.Count -eq 1) {$endpoints[0]} else {$before}
    Set-TVEndpointChoices (@($endpoints)+@($saved.Endpoints)) $next
    $note=if ($endpoints.Count -eq 1 -and -not $before) {'One unverified address selected. Choose Scan and preview to identify it. No TV connection was started.'}
          elseif ($endpoints.Count) {'Found '+$endpoints.Count+' unverified address(es), shown first in the address list. Choose one, then Scan and preview.'}
          else {'No new address was found. You can still use the current, saved or manually entered address.'}
    if ($script:Scan) {$note+=' Current scan kept.'}
    $script:DeviceInfo.Text=$note;$script:TaskOutcome=$note
    Write-TidyLog $note
}
function Start-NetworkScan([string]$Endpoint='', [switch]$ExactTarget,[switch]$DiscoveredTarget,[switch]$PreviewSetup) {
    if (-not $Endpoint.Trim()) {throw 'Choose a TV or enter its IP, then click Connect. Find TVs searches for devices.'}
    $requested=ConvertTo-NetworkTarget $Endpoint.Trim()
    Show-DisconnectedView;$script:Target=$null
    $wasFilling=$script:FindingEndpoints;$script:FindingEndpoints=$true
    try {$script:Address.Text=$requested} finally {$script:FindingEndpoints=$wasFilling}
    $script:DeviceInfo.Text='Checking the selected TV connection...'
    Set-TidyProgress 'CheckingConnection'
    $connectedEndpoint=Connect-NetworkTV $requested
    Set-TidyProgress 'IdentifyingTV'
    $identity=$null
    if ($DiscoveredTarget) {
        $identity=Get-DeviceIdentity
        if ($identity.Model -cnotmatch '^AFT[A-Za-z0-9_.-]+$' -or $identity.Manufacturer -inotmatch '^Amazon$') {
            $script:Target=$null
            throw ('The selected ADB endpoint identifies as '+$identity.Model+' / '+$identity.Manufacturer+', rather than a recognised Fire TV. Choose another IP. No app list or settings change was requested.')
        }
    }
    if ($script:CancelRequested) {return}
    $current=Get-DeviceScan
    if ($null -ne $identity -and ($current.Identity.Id -cne $identity.Id -or $current.Identity.Fingerprint -cne $identity.Fingerprint)) {
        $script:Target=$null
        throw 'The TV identity changed during the scan. The address was not saved and no changes were made.'
    }
    Show-Scan $current
    try {
        Save-TVEndpoints $script:DataRoot @($connectedEndpoint) $connectedEndpoint
        [IO.File]::WriteAllText((Join-Path $script:DataRoot 'network-address.txt'),$connectedEndpoint)
        $saved=Read-SavedTVEndpoints $script:DataRoot
        Set-TVEndpointChoices (@($saved.Endpoints)+@($script:FoundTVEndpoints)) $connectedEndpoint
    } catch {Write-TidyLog ('Connected, but saving the TV address failed: '+$_.Exception.Message)}
    if ($PreviewSetup) {Show-AutomaticSetupPreview $script:Scan}
    else {$script:TaskOutcome='Scan finished. No TV changes were sent.'}
}
$findTVs.Add_Click({Run-Task {Start-TVDiscovery} 'Finding TVs'})
$script:Address.Add_SelectionChangeCommitted({
    param($sender,$event)
    if ($null -ne $sender.SelectedItem) {Select-TVEndpoint ([string]$sender.SelectedItem)}
})

$network.Add_Click({Connect-SelectedTV -PreviewSetup})
function Choose-AdbProgram {

    $dialog=New-Object Windows.Forms.OpenFileDialog
    $dialog.Filter='Android Debug Bridge (adb.exe)|adb.exe'; $dialog.Title='Choose the official adb.exe'
    $owner=if ($null -ne $script:ToolDialog) {$script:ToolDialog} else {$script:Form}
    try { if ($dialog.ShowDialog($owner) -eq 'OK') { $chosen=$dialog.FileName; Run-Task { Use-AdbPath $chosen } } } finally { $dialog.Dispose() }

}
$chooseAdb.Add_Click({Choose-AdbProgram})
$getAdb.Add_Click({ Run-Task { Download-Adb } })
$apply.Add_Click({ Run-Task { Apply-Selection } })
$retryRefused.Add_Click({ Run-Task {
    Assert-CurrentScan
    Show-Scan (Get-DeviceScan -RetryPackageRefusals)
    Write-TidyLog 'Prior refusal exclusions are suspended for this scan only. All boxes are unticked. Review any app before another attempt; core protections still apply.'
} })
function Save-InstalledAppReport {

    if (-not $script:Scan) { Show-Problem 'Scan your TV first.'; return }
    $dialog=New-Object Windows.Forms.SaveFileDialog
    $dialog.Filter='Text report (*.txt)|*.txt'; $dialog.FileName='FireTV-scan.txt'
    try { if ($dialog.ShowDialog() -eq 'OK') { [IO.File]::WriteAllText($dialog.FileName,(Get-ScanReport $script:Scan),(New-Object Text.UTF8Encoding($true))) } }
    finally { $dialog.Dispose() }

}
$export.Add_Click({Save-InstalledAppReport})
$saveLog.Add_Click({
    Refresh-DiagnosticBox
    $dialog=New-Object Windows.Forms.SaveFileDialog
    $dialog.Filter='Text log (*.txt)|*.txt'; $dialog.FileName='FireTV-activity.txt'
    try { if ($dialog.ShowDialog() -eq 'OK') { [IO.File]::WriteAllText($dialog.FileName,$script:Activity.Text,(New-Object Text.UTF8Encoding($true))) } }
    finally { $dialog.Dispose() }
})
function Request-TVRestart {
 Run-Task {
    if (-not $script:Scan) { throw 'Scan the TV first.' }
    if (([DateTime]::UtcNow-$script:LastChange).TotalSeconds -lt 30) { throw 'Wait at least 30 seconds after the last change so Fire OS can save its state.' }
    Assert-DeviceReady
    $identity=Get-DeviceIdentity
    if ($identity.Id -ne $script:Scan.Identity.Id) { throw 'The selected TV changed. Scan again.' }
    if (Confirm-Plan 'Restart the TV' "Restart $($identity.Model)?`r`nPlayback will stop. Wait for Home, then reconnect and scan to check which changes stayed in place." 'Restart TV') {
        $null=Invoke-Adb -AdbArguments @('-s',$script:Target,'reboot')
        Write-TidyLog 'Restart requested. Wait for Home, reconnect and scan. Do not judge a memory difference as a guaranteed speed gain.'
        $script:Scan=$null; $script:DeviceInfo.Text='TV restarting. Reconnect and scan before making more changes.'
        Show-Rows
    }
} 
}
$reboot.Add_Click({Request-TVRestart})
$reloadBackups.Add_Click({ Reload-Records })
$openBackups.Add_Click({ $null=[IO.Directory]::CreateDirectory($script:BackupRoot); Open-LocalFile $script:BackupRoot })
$restore.Add_Click({ Run-Task { if (-not $script:Backups.SelectedItem) { throw 'Choose an undo record first.' }; Undo-File $script:Backups.SelectedItem.Path } })
function Choose-UndoRecord {

    $dialog=New-Object Windows.Forms.OpenFileDialog
    $dialog.Filter='Fire TV Tidy records|changes.json;maintenance.json;setup.json'; $dialog.Title='Choose the saved undo record'
    try { if ($dialog.ShowDialog() -eq 'OK') { $chosen=$dialog.FileName; Run-Task { Undo-File $chosen } } } finally { $dialog.Dispose() }

}
$loadBackup.Add_Click({Choose-UndoRecord})
$script:Backups.Add_SelectedIndexChanged({Update-UndoWorkspace})
$dnsCheck.Add_Click({ Run-Task {
    Show-NetworkDnsStatus
} })
$script:Form.Add_FormClosing({ param($sender,$event)
    if ($script:Busy) { $event.Cancel=$true; $script:CancelRequested=$true; Write-TidyLog 'Wait for the current step to finish before closing. Stop has been requested.' }
})
Write-StartupStage 'Finding saved ADB path'
Find-Adb
Write-StartupStage 'Preparing disconnected view'
Show-DisconnectedView
Write-StartupStage 'Disconnected view ready'
Write-StartupStage 'Reading saved Undo records'
Reload-Records
Write-StartupStage 'Ready to show window'
Write-TidyLog "Fire TV Tidy $script:AppVersion ready. Choose a TV, then Scan and preview. Nothing applies on connection."
$script:KeepOffTimer=New-Object Windows.Forms.Timer;$script:KeepOffTimer.Interval=90000
$script:KeepOffTimer.Add_Tick({
    if (-not $script:Busy -and $script:MediaWatchOn -and $null -ne $script:Scan -and $null -ne $script:AutomaticWatchIdentity -and $script:AutomaticWatchPackages.Count -and -not $Demo -and -not $StartupCheck) {
        $script:AutomaticSetup=$true
        try {Run-Task {
            $script:AutomaticActive=$true
            try {
                if (Test-AutomaticKeepOffNeeded $script:AutomaticWatchIdentity $script:AutomaticWatchPackages) {
                    Write-TidyLog 'A requested app returned. Reading current states before a recorded disable.'
                    $previous=$script:Scan;$fresh=Get-DeviceScan;$fresh=Invoke-AutomaticKeepOff $fresh $script:BackupRoot
                    Copy-EligibleSelection $previous $fresh ([string]$script:ActionMode.SelectedItem);Show-Scan $fresh
                }
            } catch {
                Suspend-AutomaticSetup 'The returning-app check stopped. Read Activity before resuming.'
                $script:Scan=$null;foreach ($row in $script:Rows) {$row.Checked=$false};Show-Rows
                $script:DeviceInfo.Text='App check stopped. Read Activity, then reconnect before more changes.';throw
            } finally {$script:AutomaticActive=$false}
        } 'Watching reviewed media apps'} finally {$script:AutomaticSetup=$false}
    }
})
$script:Form.Add_Shown({if (-not $Demo -and -not $StartupCheck) {$script:KeepOffTimer.Start()};$null=$script:Address.Focus()})
$script:ScrcpyTimer=New-Object Windows.Forms.Timer;$script:ScrcpyTimer.Interval=1000
$script:ScrcpyTimer.Add_Tick({if (Complete-ScrcpySession) {$script:ScrcpyTimer.Stop()}})
Initialize-SavedTVSelection
try {
    if ($StartupCheck) {
        # Real Windows Forms construction/layout test. Scan is null, so this sends no TV commands.
        $script:Form.Show();[Windows.Forms.Application]::DoEvents()
        $mainPages=$script:MainPages
        Assert-TidyNavigation $tabs $mainPages
        $savedSize=$script:Form.Size
        foreach ($size in @((New-Object Drawing.Size(960,680)),(New-Object Drawing.Size(1200,850)),(New-Object Drawing.Size(1400,950)))) {
            Write-StartupStage ('Native check resizing to '+$size.Width+'x'+$size.Height)
            $script:Form.Size=$size
            foreach ($page in $mainPages) {Write-StartupStage ('Native check selecting '+$page.Text);$tabs.SelectedTab=$page;[Windows.Forms.Application]::DoEvents();Assert-TidyNavigation $tabs $mainPages}
        }
        $script:Form.Size=$savedSize;$tabs.SelectedTab=$script:StartTab;[Windows.Forms.Application]::DoEvents()
        Write-StartupStage 'Native startup resize/page checks completed' 
        foreach ($page in @($script:LauncherTab,$optionsTab,$script:AutoSetupTab,$script:HomeSetupTab,$script:SettingsTab,$script:WindowsSetupTab,$script:TvToolsTab,$script:AdBlockTab,$logTab)) {if ($null -ne $page.Parent) {throw 'An optional tool was attached to the main navigation.'}}
        if ($startApply.Visible -or $startDns.Visible -or $tvTools.Visible -or $modeBar.Visible) {throw 'First launch exposes unavailable or advanced actions.'}
        if ($startApply.Enabled -or -not $network.Enabled -or $network.TabIndex -ge $startApply.TabIndex -or $script:MediaWatchOn -or $script:AutomaticSetup) {throw 'Startup must prioritise read-only preview and keep write actions unarmed.'}
        if ($Packaged) {if ($null -eq $VerifyWindowIcon) {throw 'The native icon check was not supplied.'};Write-Output ($VerifyWindowIcon.Invoke($script:Form))}
        $script:Form.Hide();Write-Output 'Windows startup check passed: three primary pages at three sizes, scan first, no TV commands.'
    } else {$null=$script:Form.ShowDialog()}
} finally {[Windows.Forms.Application]::remove_ThreadException($script:UiExceptionHandler);$script:SearchTimer.Dispose();$script:TaskTimer.Dispose();$script:KeepOffTimer.Dispose();$script:ScrcpyTimer.Dispose();$script:Tips.Dispose();$script:Form.Dispose()}
