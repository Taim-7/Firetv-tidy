#requires -Version 5.1
param([switch]$Demo,[switch]$StartupCheck,[switch]$Packaged,[string]$StartupDataRoot='',[object]$WindowIcon=$null,[object]$ManagerBrandImage=$null,[object]$VerifyWindowIcon=$null,[object]$ManageStartMenu=$null,[string]$ProfileDataRoot="",[string]$ProfileMigrationStatus="",[object]$ResolveProfileAdbPath=$null)
$ErrorActionPreference = 'Stop'
# The packaged host owns the same session mutex as older versions.
# Source launches acquire it too, before profile migration or any writes.
$sourceMutex=$null;$ownsSourceMutex=$false
try {
if (-not $Packaged -and -not $StartupCheck) {
    $sourceMutex=New-Object Threading.Mutex($false,'Local\FireTVTidy.Profile')
    try {$ownsSourceMutex=$sourceMutex.WaitOne(0)} catch [Threading.AbandonedMutexException] {$ownsSourceMutex=$true}
    if (-not $ownsSourceMutex) {throw 'Dwell Manager is already open in this Windows session.'}
}
function Assert-TidyScriptBundle([string]$Root) {
    $names=@('AdBlocking.ps1','AdBlockingPanel.ps1','AppSetup.ps1','AutoSetup.ps1','AutoSetupPanel.ps1','DeviceReview.ps1','Discovery.ps1','Engine.ps1','FireTV-Tidy.ps1','InterfacePanel.ps1','Inventory.ps1','InventoryPanel.ps1','LauncherPanel.ps1','LauncherShelf.ps1','Launchers.ps1','TidyApps.apk','Maintenance.ps1','MaintenancePanel.ps1','RequestedApps.ps1','RequestedAppsPanel.ps1','Provisioning.ps1','catalogue.json','default-suggestions.json','requested-apps.json','suggestion-groups.json')
    foreach ($name in $names) {
        $path=Join-Path $Root $name
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {throw ('Missing app file: '+$name+'. Use a complete copy of Dwell Manager or the source checkout.')}
    }
}
Assert-TidyScriptBundle $PSScriptRoot
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
# Packaged launches have the compiled, typed bridge. Source-checkout launches
# use the same implementation and preserve normal Windows PowerShell policy.
if (-not ('DwellGridCellBridge' -as [type])) {
    if ($Packaged) {throw 'The typed Dwell Manager grid bridge is missing from the host.'}
    $bridge=Join-Path (Split-Path -Parent $PSScriptRoot) 'Windows/GridCellBridge.cs'
    Add-Type -Path $bridge -ReferencedAssemblies @([Windows.Forms.DataGridViewCell].Assembly.Location,[Drawing.Image].Assembly.Location,[Management.Automation.PSObject].Assembly.Location,'System.dll')
}
[Windows.Forms.Application]::EnableVisualStyles()
. (Join-Path $PSScriptRoot 'Engine.ps1')
$script:AdbSetupReason='Get ADB to scan your TV, or choose an official copy on this PC.'
. (Join-Path $PSScriptRoot 'Discovery.ps1')
. (Join-Path $PSScriptRoot 'Launchers.ps1')
. (Join-Path $PSScriptRoot 'LauncherShelf.ps1')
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
if ($StartupCheck -and -not $StartupDataRoot) {throw 'A startup check requires an explicit isolated profile folder.'}
if ($StartupDataRoot) {$script:DataRoot=$StartupDataRoot}
elseif ($Packaged) {
    $expected=[IO.Path]::GetFullPath((Join-Path $localData 'Dwell'))
    if (-not $ProfileDataRoot -or [IO.Path]::GetFullPath($ProfileDataRoot) -ine $expected) {throw 'The Dwell Manager host did not provide its checked profile.'}
    $script:DataRoot=$ProfileDataRoot
} else {
    # Source checkout uses the identical migration implementation, not a
    # separate PowerShell re-creation of its filesystem rules.
    if (-not ('DwellProfileMigration' -as [type])) {
        Add-Type -Path (Join-Path (Split-Path -Parent $PSScriptRoot) 'Windows/ProfileMigration.cs')
    }
    $profile=[DwellProfileMigration]::Prepare($localData)
    $script:DataRoot=$profile.DataRoot;$ProfileMigrationStatus=$profile.Status
    $ResolveProfileAdbPath=[Func[string,string]]{param([string]$path) [DwellProfileMigration]::ResolveMigratedAdbPath($localData,$path)}
}
$script:ResolveProfileAdbPath=$ResolveProfileAdbPath
$script:ProfileMigrationStatus=$ProfileMigrationStatus
$script:DwellBrandBitmap=$null;$script:ManagerBrandImage=$ManagerBrandImage;$script:DwellBrandControl=$null;$script:Packaged=[bool]$Packaged;$script:ManageStartMenu=$ManageStartMenu
$script:UserApkRoot=Join-Path $script:DataRoot 'Private-apps'
if ($Packaged) {$script:LauncherBundleRoot=$script:UserApkRoot}
$script:BackupRoot = Join-Path $script:DataRoot 'Backups'
$script:HideHistoryRoot = $script:BackupRoot
$script:RequestBindingRoot=Join-Path $script:DataRoot 'Requested-apps'
Initialize-AutomaticSetup $script:DataRoot
if ($script:ProfileMigrationStatus -ceq 'LegacyChanged') {
    $script:UpgradeNotice=($script:UpgradeNotice+' The previous profile changed after migration. Both data copies are kept; no older settings were copied over your current ones.').Trim()
}
$script:Busy = $false
$script:Scan = $null
$script:LastDwellHomeCapability=$null
$script:Rows = @()
$script:Filling = $false
$script:LastChange = [DateTime]::MinValue
$script:ControlsWhileBusy = New-Object 'System.Collections.Generic.List[object]'
$null = [IO.Directory]::CreateDirectory($script:DataRoot)
$script:StartupLog=Join-Path $script:DataRoot 'startup.log'
$script:StartupWatch=[Diagnostics.Stopwatch]::StartNew()
try {[IO.File]::WriteAllText($script:StartupLog,'Dwell Manager '+$script:AppVersion+" startup`r`n",(New-Object Text.UTF8Encoding($false)))} catch { }
function Write-StartupStage([string]$Stage) {
    try {[IO.File]::AppendAllText($script:StartupLog,('['+$script:StartupWatch.ElapsedMilliseconds+' ms] '+$Stage+"`r`n"),(New-Object Text.UTF8Encoding($false)))} catch { }
}
Write-StartupStage 'Building window controls'

function New-Button([string]$Text, [int]$Width = 120) {
    $b = New-Object DwellButton
    $b.Text=$Text; $b.UseMnemonic=$false; $b.Width=$Width; $b.Height=36; $b.Margin='4,4,4,4'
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
    if (-not [IO.Path]::IsPathRooted($Path) -or -not (Test-Path -LiteralPath $Path -PathType Container)) {throw 'The requested local folder is unavailable.'}
    Start-Process -FilePath ([IO.Path]::GetFullPath($Path))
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

if ($Packaged) {
    if ($WindowIcon -isnot [Drawing.Icon]) {throw 'The executable did not provide the Dwell Manager window icon.'}
    if ($ManagerBrandImage -isnot [Drawing.Bitmap]) {throw 'The executable did not provide the Dwell Manager header image.'}
    if (-not ('DwellMainForm' -as [type])) {throw 'The packaged Dwell Manager main window is missing.'}
    $script:Form=[DwellMainForm]::new($WindowIcon)
} else {
    $script:Form=New-Object Windows.Forms.Form
}
$script:Form.Text='Dwell Manager'
function New-DwellDialog {
    # Only the main window is a taskbar application. Owned auxiliary forms
    # inherit its artwork and never create a generic second taskbar button.
    $dialog=New-Object Windows.Forms.Form
    $dialog.ShowInTaskbar=$false
    if ($script:Packaged) {$dialog.Icon=$script:Form.Icon;$dialog.ShowIcon=$true}
    return $dialog
}
$script:Form.Size=New-Object Drawing.Size(1366,850)
$script:Form.MinimumSize=New-Object Drawing.Size(920,560)
$script:Form.StartPosition='CenterScreen'
$script:Form.AutoScaleMode='Dpi'
$script:Form.AutoScaleDimensions=New-Object Drawing.SizeF(96,96)
$script:Form.Font=New-Object Drawing.Font('Segoe UI',10)
$script:Form.BackColor=[Drawing.Color]::FromArgb(245,247,250)
$script:Form.Add_Shown({
    Write-StartupStage 'Window Shown entered'
    Fit-WindowToDesktop $script:Form
    Write-StartupStage 'Window fitted to desktop'
    if ($script:Packaged) {try {Write-StartupStage ($script:Form.NativeWindowIconStatus())} catch {Write-StartupStage 'Native window icon diagnostics unavailable'}}
})

$layout=New-Object Windows.Forms.TableLayoutPanel
$layout.Dock='Fill'; $layout.ColumnCount=1; $layout.RowCount=5
Add-PixelRow $layout 52; Add-PixelRow $layout 48; Add-PixelRow $layout 48; Add-PixelRow $layout 58; Add-PercentRow $layout 100
$script:Form.Controls.Add($layout)

$heading=New-Text 'Dwell Manager'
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
$script:Address=New-Object DwellComboBox
$script:Address.DropDownStyle='DropDown';$script:Address.DropDownWidth=360
$script:Address.Width=190; $script:Address.Margin='4,6,4,4'; $script:ControlsWhileBusy.Add($script:Address)
# Startup discovery is keyless; never advertise history as online or connect before selection.
$script:Address.Text=''
$network=New-Button 'Connect & scan' 140
$findTVs=New-Button 'Check TVs' 110
$script:FindingEndpoints=$false;$script:FoundTVEndpoints=@();$script:PendingApprovalEndpoints=@();$script:TvChoiceKey='';$script:TvChoiceTick=0L;$script:TvChoiceOutcome='not checked';$script:TvRejected=0;$script:ScanNetworkKey=''
$connection.Controls.AddRange(@($script:Address,$network,(New-Text 'Network connection only | port 5555 by default'))); $layout.Controls.Add($connection,0,2)

$script:DeviceInfo=New-Text 'Choose a TV, then Connect.'
$script:DeviceInfo.Dock='Fill'; $script:DeviceInfo.AutoSize=$false; $script:DeviceInfo.Margin='12,5,12,2'
$layout.Controls.Add($script:DeviceInfo,0,3)

$tabs=New-Object DwellPageHost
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
$script:Filter=New-Object DwellComboBox
$script:Filter.DropDownStyle='DropDownList'; $script:Filter.Width=180; $script:Filter.Margin='4,6,4,4'
$script:Filter.Items.AddRange(@('Apps','All apps','Installed apps','Disabled apps','Hidden apps','Uninstalled for this user','Eligible for changes','Disable candidates','Uninstall candidates','Suggested','Selected apps'))
$script:Filter.SelectedIndex=0
$suggest=New-Button 'Suggested cleanup' 155; $clear=New-Button 'Untick all' 100; $tickVisible=New-Button 'Tick visible' 110
$filters.Controls.AddRange(@($script:Search,$script:Filter,$suggest,$clear,$tickVisible)); $appLayout.Controls.Add($filters,0,0)
$script:ControlsWhileBusy.Add($script:Search); $script:ControlsWhileBusy.Add($script:Filter)
$modeBar=New-Flow
$modeBar.Controls.Add((New-Text 'Action:'))
$script:ActionMode=New-Object DwellComboBox
$script:ActionMode.DropDownStyle='DropDownList';$script:ActionMode.Width=200;$script:ActionMode.Margin='4,6,4,4'
$script:ActionMode.Items.AddRange(@('Hide/disable','Uninstall user apps'));$script:ActionMode.FormattingEnabled=$true
$script:ActionMode.Add_Format({param($sender,$event)
    $scanVar=Get-Variable Scan -Scope Script -ErrorAction SilentlyContinue
    $method=if($null -ne $scanVar -and $null -ne $scanVar.Value -and $scanVar.Value.PSObject.Properties['PackageMethod']){[string]$scanVar.Value.PackageMethod}else{''}
    $event.Value=(Get-DwellActionPresentation ([string]$event.ListItem) $method).ModeText
})
$script:ActionMode.SelectedIndex=0
$modeBar.Controls.Add($script:ActionMode);$script:ControlsWhileBusy.Add($script:ActionMode)
$modeBar.Controls.Add((New-Text 'Sort:'))
$script:SortApps=New-Object DwellComboBox
$script:SortApps.DropDownStyle='DropDownList';$script:SortApps.Width=210;$script:SortApps.Margin='4,6,4,4'
$script:SortApps.Items.AddRange(@('Category, then name','Name','Package','State, then name','Eligible first','User/system, then name'));$script:SortApps.SelectedIndex=0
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
$iconColumn=New-Object Windows.Forms.DataGridViewImageColumn
$iconColumn.Name='Icon';$iconColumn.HeaderText='';$iconColumn.ImageLayout='Zoom';$iconColumn.AutoSizeMode='None';$iconColumn.Width=48;$iconColumn.ReadOnly=$true
$iconColumn.ValuesAreIcons=$false;$iconColumn.ValueType=[Drawing.Image];$iconColumn.DefaultCellStyle.NullValue=$null;$iconColumn.SortMode='NotSortable'
$null=$script:Grid.Columns.Add($iconColumn)

foreach ($column in @(@('App','App',28),@('Group','Group',18),@('State','State',16),@('Decision','Choice',14),@('Package','Package',42))) {
    $c=New-Object Windows.Forms.DataGridViewTextBoxColumn
    $c.Name=$column[0]; $c.HeaderText=$column[1]; $c.FillWeight=[single]$column[2]; $c.ReadOnly=$true
    $null=$script:Grid.Columns.Add($c)
}
foreach($kind in 'HideAction','RemoveAction'){
    $actionColumn=New-Object Windows.Forms.DataGridViewButtonColumn
    $actionColumn.Name=$kind;$actionColumn.HeaderText='';$actionColumn.FlatStyle='Flat';$actionColumn.AutoSizeMode='None';$actionColumn.Width=86;$actionColumn.ReadOnly=$true;$actionColumn.UseColumnTextForButtonValue=$false
    $null=$script:Grid.Columns.Add($actionColumn)
}
$script:Grid.Columns['Tick'].AutoSizeMode='None';$script:Grid.Columns['Tick'].Width=42
$script:Grid.Columns['Group'].Visible=$false;$script:Grid.Columns['Package'].Visible=$false
$script:Grid.Columns['App'].FillWeight=46;$script:Grid.Columns['State'].FillWeight=23;$script:Grid.Columns['Decision'].FillWeight=31
$script:DwellIconCache=@{};$script:DwellIconAttempts=@{};$script:DwellFallbackIcons=@{}
# Exact package/version index avoids repeatedly filtering the download catalogue for every installed row.
$script:DwellIconDefinitions=New-Object 'System.Collections.Generic.Dictionary[string,object]' ([StringComparer]::Ordinal)
foreach($def in $script:LauncherDefinitions){$key=[string]$def.Package+'|'+[string]$def.Version;if($script:DwellIconDefinitions.ContainsKey($key)){$script:DwellIconDefinitions[$key]=@($script:DwellIconDefinitions[$key])+@($def)}else{$script:DwellIconDefinitions[$key]=@($def)}}
$script:DwellGridErrorSeen=@{};$script:DwellGridDataErrors=0
function Register-DwellGridDataErrors($Grid,[string]$Name) {
    $Grid.Name=$Name
    # Defensive diagnostics for any genuinely unexpected formatter/paint error,
    # not the fix for the .14 bug. The typed setter prevents the bad value.
    $Grid.Add_DataError({
        param($sender,$event)
        $script:DwellGridDataErrors++
        $event.ThrowException=$false;$event.Cancel=$true
        $column=if($event.ColumnIndex -ge 0 -and $event.ColumnIndex -lt $sender.Columns.Count){$sender.Columns[$event.ColumnIndex].Name}else{'unknown'}
        $kind=if($event.Exception){$event.Exception.GetType().Name}else{'DataError'}
        $key=$sender.Name+'|'+$column+'|'+$kind
        if(-not $script:DwellGridErrorSeen.ContainsKey($key)){
            $script:DwellGridErrorSeen[$key]=$true
            try{Write-TidyLog ('Unexpected grid display error: '+$key+' | '+$event.Context+'. '+$event.Exception.Message)}catch{}
            $script:StatusMessage='A grid display error was recorded in Activity. Refresh the preview before applying changes.'
            if($script:Busy){$script:CancelRequested=$true}
        }
    })
}
Register-DwellGridDataErrors $script:Grid 'AppsGrid'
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
$script:Half=New-Object DwellCheckBox
$script:Half.Text="Try shorter animations at 0.5x (optional)`r`nChanges three animation durations. A supplied Fire OS 8 report says this broke menu navigation.`r`nLeave unticked for the first cleanup. Undo can review the previous values; the device may refuse restoration."
$script:Half.Dock='Fill'; $script:Half.AutoSize=$false
$optionLayout.Controls.Add($script:Half,0,0); $script:ControlsWhileBusy.Add($script:Half)
$script:Dns=New-Object DwellCheckBox
$script:Dns.Text="Use the DNS provider selected in the Ad blocking tab (Android 9+; optional).`r`nA saved hostname does not prove active filtering. Test playback and use Undo or Turn off DNS filters if an app stops working."
$script:Dns.Dock='Fill'; $script:Dns.AutoSize=$false
$optionLayout.Controls.Add($script:Dns,0,1); $script:ControlsWhileBusy.Add($script:Dns)
$manual=New-Reader 'The Settings tab lists suggested privacy and system preferences. These legacy animation and Private DNS trials remain optional.'
$optionLayout.Controls.Add($manual,0,2)

$undoLayout=New-Object Windows.Forms.TableLayoutPanel
$undoLayout.Dock='Fill'; $undoLayout.ColumnCount=1; $undoLayout.RowCount=3; $undoLayout.Padding='10,8,10,8'
Add-PixelRow $undoLayout 82; Add-PercentRow $undoLayout 100; Add-PixelRow $undoLayout 50
$undoTab.Controls.Add($undoLayout)
$undoExplanation=New-Text 'Choose a saved change, then Review Undo. Restore the newest changes first. Undo checks this TV and firmware before reviewing restoration of recorded values.'
$undoExplanation.Dock='Fill'; $undoExplanation.AutoSize=$false; $undoLayout.Controls.Add($undoExplanation,0,0)
$script:DwellRecoveryScope='';$script:DwellRecoveryOrigin=$null;$script:DwellRecoveryEntered=$false;$script:DwellSavedRecordIndex=@()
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

function Get-DwellDisplayInventoryRows {
    if($null -eq $script:Scan){return}
    $script:Rows
    if($script:Scan.PSObject.Properties['UninstalledRows']){$script:Scan.UninstalledRows}
}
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
    $lines.Add('=== DWELL MANAGER DIAGNOSTICS ===');$lines.Add('Version: '+$script:AppVersion);$lines.Add('ADB: '+$script:AdbPath);$lines.Add('TV connection: '+$target);$lines.Add('Device: '+$identity)
    $errCount=Get-Variable DwellGridDataErrors -Scope Script -ErrorAction SilentlyContinue
    if($null -ne $errCount){$lines.Add('Grid display error events: '+$errCount.Value)}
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
function Get-ShareableTidyDiagnostics {
    $v=if ([string]$script:AppVersion -match '^\d{1,3}\.\d{1,3}\.\d{1,3}$') {$script:AppVersion} else {'unknown'}
    $api=0;if ($null -ne $script:Scan) {$candidate=0;if ([int]::TryParse([string]$script:Scan.Identity.SDK,[ref]$candidate) -and $candidate -in 1..120) {$api=$candidate}}
    $rows=@();if ($null -ne $script:Scan) {$rows=@($script:Scan.Rows)}
    $operationCounts=[ordered]@{read=0;settings=0;packages=0;connection=0;other=0;errors=0}
    foreach ($a in @($script:AdbDiagnostics | Select-Object -Last 24)) {
        $kind=switch -Regex ([string]$a.Command) {
            '\b(?:dumpsys|getprop|get-state|list packages)\b' {'read';break}
            '\bsettings\b' {'settings';break}
            '\b(?:pm|install|uninstall)\b' {'packages';break}
            '\b(?:connect|disconnect|devices)\b' {'connection';break}
            default {'other'}
        }
        $operationCounts[$kind]++
        if ([string]$a.Code -cne '0') {$operationCounts.errors++}
    }
    $dns='not checked';$vpn='not checked'
    if ($null -ne $script:LastDnsRead) {
        if ($script:LastDnsRead.PSObject.Properties['Observation'] -and $null -ne $script:LastDnsRead.Observation -and $script:LastDnsRead.Observation.State -cin @('Broken','Inactive','Unsupported','Host mismatch','Reported active','Unknown')) {$dns=$script:LastDnsRead.Observation.State}
        if ($script:LastDnsRead.PSObject.Properties['Vpn'] -and $null -ne $script:LastDnsRead.Vpn -and $script:LastDnsRead.Vpn.State -ceq 'Reported') {$vpn=if (@($script:LastDnsRead.Vpn.Networks).Count -gt 0) {'connected'} else {'none reported'}}
    }
    $lines=@("Dwell Manager $v | diagnostic v2",('Device: '+$(if ($api) {"Android API $api"} else {'no confirmed API'})),('Inventory rows: '+[Math]::Min($rows.Count,99999)),"DNS: $dns | VPN: $vpn",('Last 24 ADB calls: '+$(($operationCounts.GetEnumerator() | ForEach-Object {$_.Key+'='+$_.Value}) -join ', ')))
    $errCount=Get-Variable DwellGridDataErrors -Scope Script -ErrorAction SilentlyContinue
    if($null -ne $errCount){$lines+=('Grid display error events: '+[Math]::Min([int]$errCount.Value,99999))}
    $state=Get-Variable TvChoiceOutcome -Scope Script -ErrorAction SilentlyContinue
    if ($null -ne $state -and $state.Value -cin @('not checked','checking','stopped','responded','none','network changed','failed','expired','scan failed','identified','awaiting approval','restart requested')) {
        $lines+=('TV address check: '+$state.Value+' | listed='+@($script:FoundTVEndpoints).Count+' | unconfirmed='+[int]$script:TvRejected)
    }
    $discovery=Get-Variable LastDiscovery -Scope Script -ErrorAction SilentlyContinue
    if ($null -ne $discovery -and $null -ne $discovery.Value -and $discovery.Value.PSObject.Properties['AdbCache'] -and $discovery.Value.AdbCache -cin @('not configured','read','unavailable')) {$lines+=('Optional ADB address cache: '+$discovery.Value.AdbCache)}
    if ($null -ne $script:ProviderTestSnapshot -and $script:ProviderTestSnapshot.GetType().FullName -ceq 'TidyCompare.Run') {$lines+=@($script:ProviderTestSnapshot.Report)} else {$lines+=@('Provider comparison: not run this session')}
    $homeCapability=Get-Variable LastDwellHomeCapability -Scope Script -ErrorAction SilentlyContinue
    if($null -ne $homeCapability -and $null -ne $homeCapability.Value -and $null -ne $script:Scan){
        $c=$homeCapability.Value;$lines+=@('Home capability: '+$c.Model+' | API '+$c.Api+' | '+$c.Build,'System Home: '+$c.DefaultHome+' | picker: '+$c.Picker,'Home feature: '+$c.HomeFeature+' | Stock candidate: '+$c.StockCandidate+' | Dwell candidate: '+$c.DwellCandidate+' | Projectivy: '+$c.Projectivy+' | Home on Fire: '+$c.HomeOnFire)
    }
    return (($lines -join "`r`n").Substring(0,[Math]::Min(4096,($lines -join "`r`n").Length)))
}
function Copy-TidyDiagnostics {
    $safe=Get-ShareableTidyDiagnostics
    try {[Windows.Forms.Clipboard]::SetText($safe);$script:StatusMessage='Diagnostics copied.';Update-TaskIndicator}
    catch {
        $dialog=New-DwellDialog;$dialog.Text='Copy diagnostics';$dialog.Size=New-Object Drawing.Size(740,440);$dialog.StartPosition='CenterParent'
        $box=New-Reader $safe;$box.Dock='Fill';$dialog.Controls.Add($box);$dialog.Add_Shown({$box.Focus();$box.SelectAll()})
        try {$null=$dialog.ShowDialog($script:Form)} finally {$dialog.Dispose()}
    }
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
    $rows=@(Get-DwellDisplayInventoryRows)
    $summary=Get-DwellReviewSelectionView $rows $visible
    $method=if($null -ne $script:Scan -and $script:Scan.PSObject.Properties['PackageMethod']){[string]$script:Scan.PackageMethod}else{''}
    $presentation=Get-DwellActionPresentation ([string]$script:ActionMode.SelectedItem) $method $summary.Selected
    $outside=if($summary.OutsideView){' ('+$summary.OutsideView+' outside this view)'}else{''}
    $script:Count.Text=if($null -eq $script:Scan){'Connect and scan to load apps.'}
       elseif($summary.Shown -gt 0 -and $summary.Protected -eq $summary.Shown -and -not $summary.Selected){"$($summary.Protected) protected apps · No changes available"}
       elseif(-not $summary.Eligible -and -not $summary.Selected){"$($summary.Shown) of $($summary.Total) apps · No eligible apps in this view"}
       else{"$($summary.Shown) of $($summary.Total) apps · $($summary.Selected) selected$outside"}
    $script:Tips.SetToolTip($script:Count,'Apps excludes recognised launchers and protected background system components. Choose All apps for the complete inventory; Launchers appears when other launchers are verified installed.')
    Update-InventoryActions $summary $visible
}
function Get-DwellFallbackIcon([string]$Label) {
    # Unknown installed artwork is not an invented app icon. One transparent bitmap
    # keeps the typed image cell valid without an error glyph, shared across both grids.
    if($script:DwellFallbackIcons.ContainsKey('blank') -and [DwellGridCellBridge]::IsUsableImage($script:DwellFallbackIcons['blank'])){return $script:DwellFallbackIcons['blank']}
    try {$bmp=New-Object Drawing.Bitmap(36,36);$script:DwellFallbackIcons['blank']=$bmp;return $bmp}catch{return $null}
}
function Get-DwellCachedIcon($Row) {
    # Reuse only authentic application icon resources from an exact local, pinned
    # APK whose identity AND version match this scanned row. No downloads, APK
    # pulls, guesses, app execution, or external image service for artwork.
    $key=[string]$Row.Package+'|'+[string]$Row.Version
    if($script:DwellIconCache.ContainsKey($key)){
        if([DwellGridCellBridge]::IsUsableImage($script:DwellIconCache[$key])){return $script:DwellIconCache[$key]}
        $script:DwellIconCache.Remove($key)
    }
    if($script:DwellIconDefinitions.ContainsKey($key) -and -not $script:DwellIconAttempts.ContainsKey($key) -and $script:DwellIconCache.Count -lt 32){
        $script:DwellIconAttempts[$key]=$true
        foreach($def in @($script:DwellIconDefinitions[$key])){
            $path=if($def.Id -ceq 'tidy-apps'){Join-Path $script:TidyAppsBundleRoot $def.File}elseif($def.Id -cin @('projectivy','firetv-settings')){Join-Path $script:UserApkRoot $def.File}else{Join-Path (Join-Path $script:DataRoot 'Downloads') $def.File}
            if(-not (Test-Path -LiteralPath $path -PathType Leaf)){continue}
            try{
                Assert-PinnedApk $path $def.Id
                $declared=@()
                try{
                    $meta=Read-ApkNames $path
                    if($meta.Package -cne $Row.Package -or $meta.Version -cne $Row.Version){continue}
                    $declared=@($meta.ApplicationIconPaths)
                }catch{
                    # Android's aapt verified this exact pinned APK's package,
                    # version and launcher icon resource. Its resource table
                    # exceeds the simple name decoder's supported formats.
                    if($def.Id -cne 'sendfiles' -or $def.Sha256 -cne 'effd5fab38e8aca99ad94aaccba9bf083d1066aca1d99d226c1480e40bd9694c'){continue}
                    $declared=@('mdpi','hdpi','xhdpi','xxhdpi','xxxhdpi' | ForEach-Object {'res/mipmap-'+$_+'-v4/ic_launcher_round.png'})
                }
                $zip=[IO.Compression.ZipFile]::OpenRead($path)
                try{
                    $best=$null;$bestSize=0
                    foreach($entryName in @($declared | Where-Object {$_ -cmatch '^res/[A-Za-z0-9_./-]+$' -and $_ -notmatch '\.\./|\.xml$'} | Select-Object -First 12)){
                        $entry=$zip.GetEntry($entryName)
                        if($null -eq $entry -or $entry.Length -lt 1 -or $entry.Length -gt 1MB){continue}
                        $stream=$entry.Open();$img=$null;$imageBytes=New-Object IO.MemoryStream
                        try{
                            $stream.CopyTo($imageBytes)
                            if($imageBytes.Length -ne $entry.Length -or $imageBytes.Length -gt 1MB){continue}
                            $header=$imageBytes.ToArray()
                            # Declared extensionless icons (e.g. TizenTube) can be genuine PNG.
                            $png=($header.Length -ge 24 -and [BitConverter]::ToString($header,0,8) -ceq '89-50-4E-47-0D-0A-1A-0A')
                            $jpeg=($header.Length -ge 3 -and [BitConverter]::ToString($header,0,3) -ceq 'FF-D8-FF')
                            if(-not ($png -or $jpeg)){continue}
                            if($png -and ($header[16] -ne 0 -or $header[17] -ne 0 -or $header[20] -ne 0 -or $header[21] -ne 0)){continue}
                            $imageBytes.Position=0
                            $img=[Drawing.Image]::FromStream($imageBytes,$false,$true)
                            $side=[Math]::Min($img.Width,$img.Height)
                            if($side -ge 24 -and $img.Width -le 1024 -and $img.Height -le 1024 -and $side -gt $bestSize){
                                $copy=$g=$null;$owned=$false
                                try{
                                    $copy=New-Object Drawing.Bitmap(36,36);$g=[Drawing.Graphics]::FromImage($copy)
                                    $g.Clear([Drawing.Color]::Transparent);$g.InterpolationMode='HighQualityBicubic';$ratio=[Math]::Min(36.0/$img.Width,36.0/$img.Height);$w=[Math]::Max(1,[int]($img.Width*$ratio));$h=[Math]::Max(1,[int]($img.Height*$ratio));$g.DrawImage($img,[int]((36-$w)/2),[int]((36-$h)/2),$w,$h)
                                    if($null -ne $best){$best.Dispose()};$best=$copy;$bestSize=$side;$owned=$true
                                }finally{if($null -ne $g){$g.Dispose()};if(-not $owned -and $null -ne $copy){$copy.Dispose()}}
                            }
                        }catch{}finally{if($null -ne $img){$img.Dispose()};$stream.Dispose();$imageBytes.Dispose()}
                    }
                    if($null -ne $best -and [DwellGridCellBridge]::IsUsableImage($best)){$script:DwellIconCache[$key]=$best;$best=$null;return $script:DwellIconCache[$key]}
                }finally{if($null -ne $best){$best.Dispose()};$zip.Dispose()}
            }catch{}
        }
    }
    return (Get-DwellFallbackIcon ([string]$Row.Label))
}
function Stage-DwellAppAction([ValidateSet('Hide/disable','Uninstall user apps')][string]$Mode,[string[]]$Packages,[switch]$ReplaceSelection) {
    if ($script:Busy -or $null -eq $script:Scan) {return}
    $oldMode=[string]$script:ActionMode.SelectedItem
    $staged=@($script:Rows | Where-Object Checked | ForEach-Object Package)
    if(-not $ReplaceSelection -and $oldMode -cne $Mode -and $staged.Count){
        $script:StatusMessage='Review or clear the current selection before choosing a different action.';Update-TaskIndicator;return
    }
    $eligible=@(Get-DwellStageSelection $script:Rows $Packages $Mode)
    if(-not $eligible.Count){$script:StatusMessage='No eligible apps selected for this action.';Update-TaskIndicator;return}
    if($oldMode -cne $Mode){
        $wasBatch=(Get-Variable DwellFilterBatch -Scope Script -ErrorAction SilentlyContinue) -and $script:DwellFilterBatch
        $script:DwellFilterBatch=$true;try{$script:ActionMode.SelectedItem=$Mode}finally{$script:DwellFilterBatch=[bool]$wasBatch}
    }
    foreach($row in $script:Rows){if($row.Package -cin $eligible){$row.Checked=$true}elseif($ReplaceSelection){$row.Checked=$false}}
    Show-Rows -SelectionOnly:($oldMode -ceq $Mode)
    $method=if($script:Scan.PSObject.Properties['PackageMethod']){[string]$script:Scan.PackageMethod}else{''}
    $verb=(Get-DwellActionPresentation $Mode $method).Verb
    $script:StatusMessage=("$($eligible.Count) selected to $verb. Review selected apps before confirming.")
    Update-TaskIndicator
}
# Ordered package-keyed reconciliation. Keep the longest already ordered
# subsequence so search/filter removes/adds only actual changes; sorting recreates
# only displaced rows, never attempts to reattach a detached WinForms row.
function Get-DwellGridEditPlan([string[]]$Current,[string[]]$Desired) {
    $Current=@($Current|Where-Object {$null -ne $_});$Desired=@($Desired|Where-Object {$null -ne $_})
    $positions=[Collections.Generic.Dictionary[string,int]]::new([StringComparer]::Ordinal)
    $desiredSet=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $keep=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $invalid=$false
    for($i=0;$i -lt $Current.Count;$i++){
        if(-not $Current[$i] -or $positions.ContainsKey($Current[$i])){$invalid=$true;break};$positions.Add($Current[$i],$i)
    }
    $keys=[Collections.Generic.List[string]]::new();$seq=[Collections.Generic.List[int]]::new()
    $inOrder=$true;$last=-1
    foreach($key in $Desired){
        if(-not $key -or -not $desiredSet.Add($key)){throw 'Duplicate or empty app identity in inventory view.'}
        if(-not $invalid -and $positions.ContainsKey($key)){$pos=$positions[$key];$keys.Add($key);$seq.Add($pos);if($pos -le $last){$inOrder=$false};$last=$pos}
    }
    if($inOrder){foreach($key in $keys){$null=$keep.Add($key)}}
    elseif($seq.Count){
        $tails=New-Object 'int[]' $seq.Count;$prev=New-Object 'int[]' $seq.Count;$length=0
        for($i=0;$i -lt $seq.Count;$i++){
            $lo=0;$hi=$length
            while($lo -lt $hi){$mid=[int][Math]::Floor(($lo+$hi)/2);if($seq[$tails[$mid]] -lt $seq[$i]){$lo=$mid+1}else{$hi=$mid}}
            $prev[$i]=if($lo -gt 0){$tails[$lo-1]}else{-1};$tails[$lo]=$i;if($lo -eq $length){$length++}
        }
        $idx=$tails[$length-1];while($idx -ge 0){$null=$keep.Add($keys[$idx]);$idx=$prev[$idx]}
    }
    $remove=[Collections.Generic.List[int]]::new();for($i=$Current.Count-1;$i -ge 0;$i--){if(-not $keep.Contains($Current[$i])){$remove.Add($i)}}
    $insert=[Collections.Generic.List[int]]::new();for($i=0;$i -lt $Desired.Count;$i++){if(-not $keep.Contains($Desired[$i])){$insert.Add($i)}}
    return [pscustomobject]@{Remove=$remove.ToArray();Insert=$insert.ToArray();Kept=$keep.Count}
}
function Update-DwellInventoryScopeChoices {
    $has=Test-DwellHasOtherLaunchers $script:Scan
    $prior=[string]$script:Filter.SelectedItem
    $expanded=((Get-Variable AppOptionsExpanded -Scope Script -ErrorAction SilentlyContinue) -and $script:AppOptionsExpanded)
    $choices=@(Get-DwellInventoryFilterChoices $expanded $has $prior)
    if((@($script:Filter.Items) -join '|') -ceq ($choices -join '|')){return}
    $wasBatch=$script:DwellFilterBatch;$script:DwellFilterBatch=$true
    try{
        $script:Filter.Items.Clear();$script:Filter.Items.AddRange([object[]]$choices)
        $script:Filter.SelectedItem=if($prior -cin $choices){$prior}else{'Apps'}
    }finally{$script:DwellFilterBatch=$wasBatch}
}
function Get-DwellVisibleInventoryRows {
    $all=@(Get-DwellDisplayInventoryRows)
    $reported=Get-DwellReportedLauncherPackages $script:Scan
    $rows=@(Get-DwellScopedInventory $all ([string]$script:Filter.SelectedItem) $reported)
    return @(Get-InventoryView $rows ([string]$script:Filter.SelectedItem) $script:Search.Text.Trim() ([string]$script:SortApps.SelectedItem) $script:FeatureIds -HideUnavailable:$script:HideUnavailable.Checked -HideOff:$script:HideOff.Checked -SelectionFirst -Mode ([string]$script:ActionMode.SelectedItem))
}
function Test-DwellCurrentGridRow($Row) {
    if($null -eq $script:Scan -or $null -eq $Row){return $false}
    $found=@($script:Rows|Where-Object Package -CEQ $Row.Package)
    return ($found.Count -eq 1 -and [object]::ReferenceEquals($found[0],$Row))
}
function Set-DwellGridTextIfChanged($Cell,[string]$Value) {
    if($null -eq $Cell.Value -or [string]$Cell.Value -cne $Value){[DwellGridCellBridge]::SetText($Cell,$Value)}
}
function Set-DwellGridTipIfChanged($Cell,[string]$Value) {if([string]$Cell.ToolTipText -cne $Value){$Cell.ToolTipText=$Value}}
function Update-DwellGridSelectionRow($GridRow,$Row,[string]$Mode,[string]$Method) {
    $tick=$GridRow.Cells['Tick'];$on=([bool]$Row.Checked -and (Test-DwellReviewSelectable $Row))
    if($null -eq $tick.Value -or [bool]$tick.Value -ne $on){[DwellGridCellBridge]::SetChecked($tick,$on)}
    Set-DwellGridTextIfChanged $GridRow.Cells['Decision'] ([string](Get-DwellReviewChoiceText $Row))
    $back=if($on -and -not [Windows.Forms.SystemInformation]::HighContrast){[DwellPalette]::Selected}else{[Drawing.Color]::Empty}
    if($GridRow.DefaultCellStyle.BackColor -ne $back){$GridRow.DefaultCellStyle.BackColor=$back}
}
function Bind-DwellInventoryGridRow($GridRow,$Row,[string]$Mode,[string]$Method,$Returned) {
    # Tag always references the current authoritative scan row, not a discarded copy.
    if(-not [object]::ReferenceEquals($GridRow.Tag,$Row)){$GridRow.Tag=$Row}
    $tick=$GridRow.Cells['Tick'];$on=([bool]$Row.Checked -and (Test-DwellReviewSelectable $Row))
    if($null -eq $tick.Value -or [bool]$tick.Value -ne $on){[DwellGridCellBridge]::SetChecked($tick,$on)}
    $art=$GridRow.Cells['Icon'];$viewOnly=($Row.PSObject.Properties['UninstalledForUser'] -and $Row.UninstalledForUser);$key=[string]$Row.Package+'|'+[string]$Row.Version+$(if($viewOnly){'|not-installed'}else{''})
    $retry=($script:DwellIconDefinitions.ContainsKey($key) -and -not $script:DwellIconAttempts.ContainsKey($key))
    $cachedNew=($script:DwellIconCache.ContainsKey($key) -and [DwellGridCellBridge]::IsUsableImage($script:DwellIconCache[$key]) -and -not [object]::ReferenceEquals($art.Value,$script:DwellIconCache[$key]))
    if([string]$art.Tag -cne $key -or -not [DwellGridCellBridge]::IsUsableImage($art.Value) -or $retry -or $cachedNew){
        $image=if($viewOnly){$null}else{Get-DwellCachedIcon $Row}
        $fallback=if([DwellGridCellBridge]::IsUsableImage($image)){$null}else{Get-DwellFallbackIcon ([string]$Row.Label)}
        $null=[DwellGridCellBridge]::SetImage($art,$image,$fallback);$art.Tag=$key
    }
    Set-DwellGridTextIfChanged $GridRow.Cells['App'] ([string]$Row.Label)
    Set-DwellGridTextIfChanged $GridRow.Cells['Group'] ([string]$Row.Category)
    Set-DwellGridTextIfChanged $GridRow.Cells['State'] ([string](Get-DwellDisplayedAppState $Row)+$(if((Test-DwellInstalledForUser $Row) -and $Returned.ContainsKey([string]$Row.Package) -and $Row.InstallType -cin @('System app','User app')){' · Returned'}else{''}))
    Set-DwellGridTextIfChanged $GridRow.Cells['Decision'] ([string](Get-DwellReviewChoiceText $Row))
    Set-DwellGridTextIfChanged $GridRow.Cells['Package'] ([string]$Row.Package)
    Set-DwellGridTipIfChanged $GridRow.Cells['Decision'] ([string]$Row.Description)
    Set-DwellGridTipIfChanged $GridRow.Cells['App'] ([string]$Row.Package)
    $canHide=Test-AppActionable $Row 'Hide/disable';$canRemove=Test-AppActionable $Row 'Uninstall user apps';$eligible=Test-DwellReviewSelectable $Row
    $hide=Get-DwellActionPresentation 'Hide/disable' $Method;$remove=Get-DwellActionPresentation 'Uninstall user apps' $Method
    Set-DwellGridTextIfChanged $GridRow.Cells['HideAction'] $(if($canHide){$hide.CellText}else{''})
    Set-DwellGridTextIfChanged $GridRow.Cells['RemoveAction'] $(if($canRemove){$remove.CellText}else{''})
    Set-DwellGridTipIfChanged $GridRow.Cells['HideAction'] $(if($canHide){'Stage: '+$hide.ModeText+'. '+$hide.Effect}else{''})
    Set-DwellGridTipIfChanged $GridRow.Cells['RemoveAction'] $(if($canRemove){'Stage: '+$remove.ModeText+'. '+$remove.Effect}else{''})
    if($tick.ReadOnly -eq $eligible){$tick.ReadOnly=-not $eligible}
    Set-DwellGridTipIfChanged $tick $(if($eligible){''}else{'No change is available for this app.'})
    # Empty means inherit alternating/selection palette; never leave stale row colors.
    $hc=[Windows.Forms.SystemInformation]::HighContrast
    $back=if($on -and -not $hc){[DwellPalette]::Selected}else{[Drawing.Color]::Empty}
    $fore=if($eligible){[Drawing.Color]::Empty}elseif($hc){[Drawing.SystemColors]::GrayText}else{[DwellPalette]::DisabledInk}
    if($GridRow.DefaultCellStyle.BackColor -ne $back){$GridRow.DefaultCellStyle.BackColor=$back}
    if($GridRow.DefaultCellStyle.ForeColor -ne $fore){$GridRow.DefaultCellStyle.ForeColor=$fore}
}
function Show-Rows {
    param([object[]]$DesiredRows,[switch]$SelectionOnly)
    if ((Get-Variable DwellFilterBatch -Scope Script -ErrorAction SilentlyContinue) -and $script:DwellFilterBatch) {return}
    $script:SearchTimer.Stop()
    $desired=if($PSBoundParameters.ContainsKey('DesiredRows')){@($DesiredRows)}else{@(Get-DwellVisibleInventoryRows)}
    # Force empty arrays to remain arrays under Windows PowerShell pipeline unrolling.
    $desired=@($desired|Where-Object {$null -ne $_})
    # The checkbox represents a selection, not a chosen operation. Preserve
    # it while filtering between disable/uninstall candidates.
    $mode=[string]$script:ActionMode.SelectedItem
    if($mode -cnotin @('Hide/disable','Uninstall user apps')){$mode='Hide/disable'}
    $grid=$script:Grid;$selected=Get-SelectedInventoryRow;$selectedPackage=if($selected){[string]$selected.Package}else{''}
    $column=if($null -ne $grid.CurrentCell){$grid.CurrentCell.OwningColumn.Name}else{'App'}
    $anchorIndex=-1;$anchor='';$horizontal=0
    try{$anchorIndex=$grid.FirstDisplayedScrollingRowIndex;if($anchorIndex -ge 0 -and $anchorIndex -lt $grid.Rows.Count -and $null -ne $grid.Rows[$anchorIndex].Tag){$anchor=[string]$grid.Rows[$anchorIndex].Tag.Package};$horizontal=$grid.HorizontalScrollingOffset}catch{}
    $current=@(foreach($view in $grid.Rows){if($null -ne $view.Tag){[string]$view.Tag.Package}else{''}})
    $wanted=@(foreach($row in $desired){[string]$row.Package})
    $plan=Get-DwellGridEditPlan $current $wanted
    $method=if($null -ne $script:Scan -and $script:Scan.PSObject.Properties['PackageMethod']){[string]$script:Scan.PackageMethod}else{'Disable'}
    $fastSelection=($SelectionOnly -and $plan.Remove.Count -eq 0 -and $plan.Insert.Count -eq 0)
    if($fastSelection){for($i=0;$i -lt $desired.Count;$i++){if(-not [object]::ReferenceEquals($grid.Rows[$i].Tag,$desired[$i]) -or -not [DwellGridCellBridge]::IsUsableImage($grid.Rows[$i].Cells['Icon'].Value)){$fastSelection=$false;break}}}
    $returned=@{}
    if(-not $fastSelection -and $null -ne $script:Scan -and (Get-Command Get-DwellKeepRemoved -ErrorAction SilentlyContinue)){try{$returned=Get-DwellKeepRemoved $script:Scan.Identity $script:DataRoot}catch{Write-TidyLog 'Keep removed reminder could not be read.'}}
    $script:Filling=$true;$grid.SuspendLayout()
    try {
        foreach($index in $plan.Remove){$grid.Rows.RemoveAt([int]$index)}
        foreach($index in $plan.Insert){if($index -eq $grid.Rows.Count){$null=$grid.Rows.Add()}else{$grid.Rows.Insert([int]$index,[int]1)}}
        if($grid.Rows.Count -ne $desired.Count){throw 'Inventory table reconciliation did not match the current view.'}
        $selectedIndex=-1;$anchorNew=-1
        for($i=0;$i -lt $desired.Count;$i++){
            $row=$desired[$i]
            if($fastSelection){Update-DwellGridSelectionRow $grid.Rows[$i] $row $mode $method}else{Bind-DwellInventoryGridRow $grid.Rows[$i] $row $mode $method $returned}
            if($row.Package -ceq $selectedPackage){$selectedIndex=$i};if($row.Package -ceq $anchor){$anchorNew=$i}
        }
        # Keep columns and selection stable even when a bulk change makes a view ineligible.
        $hideVisible=$false # direct review buttons own actions, not per-row stage duplicates
        $removeVisible=$false
        $tickVisibleNow=(@($desired|Where-Object {Test-DwellReviewSelectable $_}).Count -gt 0)
        foreach($entry in @(@('HideAction',$hideVisible),@('RemoveAction',$removeVisible),@('Tick',$tickVisibleNow))){if($grid.Columns[$entry[0]].Visible -ne $entry[1]){$grid.Columns[$entry[0]].Visible=$entry[1]}}
        if($selectedIndex -ge 0){
            if(-not $grid.Columns[$column].Visible){$column='App'}
            $cell=$grid.Rows[$selectedIndex].Cells[$column]
            if(-not [object]::ReferenceEquals($grid.CurrentCell,$cell)){$grid.ClearSelection();$grid.CurrentCell=$cell;$grid.Rows[$selectedIndex].Selected=$true}elseif(-not $grid.Rows[$selectedIndex].Selected){$grid.Rows[$selectedIndex].Selected=$true}
        }elseif($selectedPackage -and $grid.Rows.Count){$grid.ClearSelection();$grid.CurrentCell=$null}
        if($grid.Rows.Count -gt 0 -and $anchorIndex -ge 0){
            if($anchorNew -lt 0){$anchorNew=[Math]::Min($anchorIndex,$grid.Rows.Count-1)}
            # Preserve viewport if the selected row remains near the anchor; on a
            # distant sort move prioritize the selected app rather than hiding it.
            $visibleCount=[Math]::Max(1,$grid.DisplayedRowCount($false))
            if($selectedIndex -lt 0 -or ($selectedIndex -ge $anchorNew -and $selectedIndex -lt ($anchorNew+$visibleCount))){try{if($grid.FirstDisplayedScrollingRowIndex -ne $anchorNew){$grid.FirstDisplayedScrollingRowIndex=$anchorNew}}catch{}}
            try{if($grid.HorizontalScrollingOffset -ne $horizontal){$grid.HorizontalScrollingOffset=$horizontal}}catch{}
        }
    } finally { $script:Filling=$false;$grid.ResumeLayout() }
    Show-SelectedAppDetails
    Update-Count
}
function Show-Scan($Scan) {
    Reset-DeviceViewScope $Scan.Identity -InvalidateObservations
    Reset-AutoSetupView
    $script:Scan=$Scan; $script:Rows=@($Scan.Rows);$script:DwellIconAttempts=@{}
    Update-DwellInventoryScopeChoices
    $script:DeviceInfo.Text=($Scan.Identity.Model+' | Android API '+$Scan.Identity.SDK)
    $script:ConnectionBadge.Text='Scanned  |  API '+$Scan.Identity.SDK
    $script:Grid.Columns['Tick'].HeaderText='Select'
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
    # Only after an authorized scan, and never change a setting or press Home.
    if(@($Scan.Rows | Where-Object {$_.Package -cin @('org.firetvtidy.apps','com.spocky.projengmenu','io.github.toolicious.homeonfire')}).Count){
        try {
            $script:LastDwellHomeCapability=Get-DwellHomeCapability $Scan.Identity $Scan
            $script:HomeStatus.Text=Format-DwellHomeGuide $script:LastDwellHomeCapability
        } catch {
            $script:LastDwellHomeCapability=$null
            $script:HomeStatus.Text='Home capability not confirmed. Choose Set up Home & startup to check again. No setting was changed.'
            Write-TidyLog ('Home capability unavailable: '+$_.Exception.Message)
        }
    } else {
        $script:LastDwellHomeCapability=$null
        $script:HomeStatus.Text='Dwell is not listed on this TV. Install Dwell on Setup before configuring Home & startup.'
    }
    Set-DwellRecommendedPreview $Scan
}
function Show-DisconnectedView {
    Reset-MediaWatch
    $retryRefused.Enabled=$false
    $script:Scan=$null;$script:LastDwellHomeCapability=$null;$script:Target=$null;$script:ScanNetworkKey=''; $script:Half.Checked=$false; $script:Dns.Checked=$false
    $script:Rows=@()
    Update-DwellInventoryScopeChoices
    $script:DeviceInfo.Text=if($script:AdbPath){'Choose a TV, then Connect & scan.'}else{'Get ADB before scanning a TV.'}
    $script:ConnectionBadge.Text='Not connected'
    Clear-StartPreview
    Show-Rows
    Update-LauncherStatus
    Update-AdBlockingStatus
    Update-StartWorkspace
    $script:SettingsRows=@();$script:SettingsGrid.Rows.Clear();Update-SettingChoices
    $script:HomeStatus.Text='Open a launcher, or return to Fire TV.'
    Update-MaintenanceStatus
    Update-AutoSetupStatus
}
function Get-AdbPathIssue([string]$Path) {
    try {Assert-ReviewedAdbPath $Path;return ''}
    catch {return $_.Exception.Message}
}
function Update-AdbSetupLabel {
    $script:AdbLabel.Text=if ($script:AdbPath) {$script:AdbPath} else {$script:AdbSetupReason}
}
function Find-Adb {
    $candidates=New-Object 'System.Collections.Generic.List[string]'
    $saved=Join-Path $script:DataRoot 'adb-path.txt'
    $explicit=Join-Path $script:DataRoot 'adb-path-explicit.txt'
    # A saved selection is a preference, never an exemption from file checks.
    $savedPath=''
    if(Test-Path -LiteralPath $saved -PathType Leaf){
        try{$savedPath=([string](Get-Content -LiteralPath $saved -Raw -Encoding UTF8)).Trim()}
        catch{Write-TidyLog 'The saved ADB path could not be read. Checking the usual folders.'}
    }
    if($savedPath -and $null -ne $script:ResolveProfileAdbPath){
        $relocated=''
        try{$relocated=[string]$script:ResolveProfileAdbPath.Invoke($savedPath)}catch{Write-TidyLog 'The old ADB location could not be verified; the saved setting was kept.'}
        if($relocated -and $relocated -ine $savedPath -and -not (Get-AdbPathIssue $relocated)){
            # Rewrite only the actual path after the migrated exact files pass
            # the same reviewed release checks as any manually selected tool.
            $temp=$saved+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
            try{[IO.File]::WriteAllText($temp,$relocated,(New-Object Text.UTF8Encoding($false)));[IO.File]::Replace($temp,$saved,[NullString]::Value);$savedPath=$relocated}
            catch{Write-TidyLog 'The migrated ADB path could not be saved. The verified old choice was kept.'}
            finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
            $candidates.Add($relocated)
        }
    }
    if($savedPath -and (Test-Path -LiteralPath $explicit -PathType Leaf)){$candidates.Add($savedPath)}
    if($script:AdbPath){$candidates.Add($script:AdbPath)}
    # Check the normal versioned cache for every reviewed compatible release;
    # newest always remains the official Get ADB download, not an automatic install.
    $tools=Join-Path $script:DataRoot 'Tools'
    foreach($release in $script:ReviewedAdbReleases){
        $folder=Join-Path $tools ('platform-tools-'+$release.Version)
        $candidates.Add((Join-Path $folder 'adb.exe'))
    }
    # Get ADB preserves a damaged former cache, installing to a newly named
    # folder instead. Consider only our exact naming scheme and a bounded list;
    # every candidate must still pass full ADB identity validation.
    if(Test-Path -LiteralPath $tools -PathType Container){
        $pattern='^platform-tools-(?:'+((@($script:ReviewedAdbReleases|ForEach-Object{[regex]::Escape($_.Version)}))-join '|')+')-[a-fA-F0-9]{32}$'
        foreach($dir in @(Get-ChildItem -LiteralPath $tools -Directory -ErrorAction SilentlyContinue | Where-Object {$_.Name -cmatch $pattern -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint)} | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 20)){
            $candidates.Add((Join-Path $dir.FullName 'adb.exe'))
        }
    }
    $documents=[Environment]::GetFolderPath('MyDocuments')
    foreach($pair in @(@($documents,'plat-tools\adb.exe'),@($documents,'platform-tools\adb.exe'),@($env:USERPROFILE,'Documents\plat-tools\adb.exe'),@($env:USERPROFILE,'Documents\platform-tools\adb.exe'))){
        if($pair[0]){try{$candidates.Add((Join-Path $pair[0] $pair[1] -ErrorAction Stop))}catch{}}
    }
    if($savedPath){$candidates.Add($savedPath)}
    $localSdk=if($env:LOCALAPPDATA){try{Join-Path $env:LOCALAPPDATA 'Android\Sdk' -ErrorAction Stop}catch{}}
    foreach($base in @($PSScriptRoot,(Join-Path $script:DataRoot 'Tools'),$env:ANDROID_SDK_ROOT,$env:ANDROID_HOME,$localSdk)){
        if($base){try{$candidates.Add((Join-Path $base 'adb.exe' -ErrorAction Stop));$candidates.Add((Join-Path $base 'platform-tools\adb.exe' -ErrorAction Stop))}catch{}}
    }
    $pathCommand=Get-Command adb.exe -CommandType Application -ErrorAction SilentlyContinue
    if($pathCommand){$candidates.Add($pathCommand.Source)}
    $chosen='';$unverified=$false
    foreach($path in @($candidates | Select-Object -Unique)){
        $issue=Get-AdbPathIssue $path
        if(-not $issue){$chosen=$path;break}
        if($path -and (Test-Path -LiteralPath $path -PathType Leaf -ErrorAction SilentlyContinue)){$unverified=$true}
    }
    $script:AdbPath=$chosen
    $script:AdbSetupReason=if($chosen){''}elseif($unverified){'An ADB copy was found, but its files did not match a reviewed Google release. Get ADB, or choose an official copy in PC setup.'}else{'Get ADB to scan your TV, or choose an official copy in PC setup.'}
    Update-AdbSetupLabel
}
function Use-AdbPath([string]$Path) {
    $issue=Get-AdbPathIssue $Path
    if($issue){throw (New-AdbPrerequisiteException $issue -SelectionRejected)}
    $oldPath=$script:AdbPath;$script:AdbPath=$Path
    try{$null=Invoke-Adb -AdbArguments @('version')}
    catch{$script:AdbPath=$oldPath;throw (New-AdbPrerequisiteException $_.Exception.Message -SelectionRejected)}
    if($oldPath -cne $Path -and $null -ne $script:Scan){Show-DisconnectedView;Write-TidyLog 'ADB program changed. Connect and scan again before reviewing device changes.'}
    [IO.File]::WriteAllText((Join-Path $script:DataRoot 'adb-path.txt'),$Path)
    [IO.File]::WriteAllText((Join-Path $script:DataRoot 'adb-path-explicit.txt'),'Selected by user')
    $script:AdbSetupReason='';Update-AdbSetupLabel;Update-StartWorkspace
}
function Test-AdbReadyForScan {
    if($script:AdbPath -and -not (Get-AdbPathIssue $script:AdbPath)){return $true}
    Find-Adb
    # Never leave an old preview armed if its ADB prerequisite changed.
    if($null -ne $script:Scan -or $script:Target){Show-DisconnectedView;$script:Target=$null;$script:ScanNetworkKey=''}
    Update-StartWorkspace
    return [bool]$script:AdbPath
}
function Set-AdbUnavailable([string]$Reason) {
    $script:AdbPath=$null
    $script:AdbSetupReason='ADB is not ready. Get ADB or choose an official copy in PC setup.'
    if($null -ne $script:Scan -or $script:Target){Show-DisconnectedView}
    $script:Target=$null;$script:ScanNetworkKey=''
    Update-AdbSetupLabel;Update-StartWorkspace
    $script:TaskOutcome=$script:AdbSetupReason;$script:DeviceInfo.Text=$script:TaskOutcome
    Write-TidyLog ('ADB setup needed: '+$Reason)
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
    $taskNetworkKey=try {Get-TVChoiceNetworkKey -AllowNoDiscoveryScope}catch{''}
    $script:TaskPage=if((Get-Variable ToolDialog -Scope Script -ErrorAction SilentlyContinue) -and $null -ne $script:ToolDialog){$script:ToolDialog}elseif(Get-Variable tabs -ErrorAction SilentlyContinue){$tabs.SelectedTab}else{$null};$script:TaskTitle=$Task;$script:StatusMessage=$Task;$script:TaskOutcome='';$script:UIHadProblem=$false
    Set-Busy $true; $script:CancelRequested=$false
    try {
        & $Action
        if (-not $script:UIHadProblem) {$script:StatusMessage=if ($script:CancelRequested) {'Stopped.'} elseif ($script:TaskOutcome) {$script:TaskOutcome} elseif ($null -ne $script:Scan) {'Connected.'} else {'Ready.'}}
    }
    catch {
        $problem=$_.Exception.Message;$script:UIHadProblem=$true
        if($_.Exception.Data['AdbPrerequisite']){
            $script:UIHadProblem=$false
            if($_.Exception.Data['AdbSelectionRejected']){
                # An invalid replacement never removes an existing verified choice or TV.
                if(-not $script:AdbPath){$script:AdbSetupReason='That ADB copy could not be verified. Get ADB or select an official copy in PC setup.';Update-AdbSetupLabel}
                $script:DeviceInfo.Text=if($script:AdbPath){'That ADB copy could not be used. Your previous ADB was kept.'}else{$script:AdbSetupReason}
                Write-TidyLog ('ADB selection not used: '+$problem);Update-StartWorkspace
            }else{Set-AdbUnavailable $problem}
            $script:StatusMessage=$script:DeviceInfo.Text
            return
        }
        if ($_.Exception.Data['AdbConnectionFailure'] -or $problem -match '(?i)(device offline|device.*not found|no devices/emulators found|still offline|selected TV is offline|transport.*(?:closed|error))') {
            $connectionNote=if ($null -ne $script:Scan -or $script:Target) {'ADB connection lost.'} else {'ADB connection was not confirmed.'}
            if ($script:AutomaticActive -or $null -ne $script:AutomaticWatchIdentity) {Suspend-AutomaticSetup 'The connection was lost. No automatic write will be replayed.'}
            $lost=Get-TVConnectionInput
            if ($script:Target) {$lost=$script:Target}
            $currentNetworkKey=try {Get-TVChoiceNetworkKey -AllowNoDiscoveryScope}catch{''}
            if($taskNetworkKey -and $taskNetworkKey -ceq $currentNetworkKey){Remove-TVEndpointChoice $lost -KeepManual}
            else{Reset-TVEndpointChoices 'network changed'}
            Show-DisconnectedView;$script:Target=$null
            Write-TidyLog ($connectionNote+' The old scan and selected changes were cleared. Connect & scan checks an existing connection before retrying this TV. It does not resume writes or erase Undo records.')
        }
        if ($_.Exception.Data['AdbNeedsApproval'] -or $_.Exception.Data['AdbConnectionFailure'] -or $script:CancelRequested) {
            $script:UIHadProblem=$false;$script:StatusMessage=if($script:CancelRequested){'Stopped.'}elseif($_.Exception.Data['AdbNeedsApproval']){'Allow debugging on your TV, then choose Connect & scan.'}else{'TV did not respond. Check its address and ADB debugging, then try Connect & scan.'};$script:DeviceInfo.Text=$script:StatusMessage;Write-TidyLog $problem;Write-TidyLog $script:StatusMessage
        } else {Write-TidyLog ('Error location: '+$_.InvocationInfo.PositionMessage+"`r`n"+'Call path: '+$_.ScriptStackTrace);Show-Problem $problem}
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
function Test-DwellRecoveryEntry($Entry,[string]$Scope) {
    if(-not (Test-CurrentUndoRecord $Entry)){return $false}
    if($Entry.PSObject.Properties['RecoveryClass']){return (Test-DwellRecoveryClass $Scope ([string]$Entry.RecoveryClass))}
    try{
        $record=Read-TidyRecord ([string]$Entry.Path)
        if($record.Identity.Id -cne $script:Scan.Identity.Id -or $record.Identity.Fingerprint -cne $script:Scan.Identity.Fingerprint){return $false}
        return (Test-DwellRecoveryClass $Scope (Get-DwellRecoveryClass @(Get-RestorableTidyOperations $record)))
    }catch{return $false}
}
function Test-DwellRecoveryScopeAvailable([string]$Scope){
    return ($null -ne $script:Scan -and @($script:DwellSavedRecordIndex | Where-Object {Test-DwellRecoveryEntry $_ $Scope} | Select-Object -First 1).Count -gt 0)
}
function Update-UndoWorkspace {
    $choice=$script:Backups.SelectedItem
    $restore.Enabled=(-not $script:Busy -and (Test-DwellRecoveryEntry $choice $script:DwellRecoveryScope))
    $note=if ($null -eq $script:Scan) {'Scan a TV to see which records can be restored.'}
        elseif ($null -eq $choice) {
            if($script:Backups.Items.Count){'Choose a saved record to review.'}
            elseif($script:DwellRecoveryScope -ceq 'DNS'){'No matching DNS-only saved changes. Turn off filtering is a separate action in Ad blocking.'}
            elseif($script:DwellRecoveryScope -ceq 'Apps'){'No matching app-only saved changes on this TV and firmware.'}
            elseif($script:DwellRecoveryScope -ceq 'TV'){'No matching settings or combined saved changes on this TV and firmware.'}
            else{'No saved changes selected.'}
        }
        elseif ($choice.DeviceId -cne $script:Scan.Identity.Id) {'This record belongs to a different TV.'}
        elseif ($choice.Fingerprint -cne $script:Scan.Identity.Fingerprint) {'This record is for different firmware. Restore is blocked.'}
        elseif ($choice.Remaining -eq 0) {'There is nothing left to restore in this record.'}
        elseif(-not (Test-DwellRecoveryEntry $choice $script:DwellRecoveryScope)){'This record is outside the current recovery task. Nothing is selected for restore.'}
        else {'This matches the selected TV and firmware. Review each proposed restore before applying.'}
    $undoExplanation.Text=$note+[Environment]::NewLine+'Undo reviews recorded app states and settings; Fire OS may refuse. It cannot restore deleted app data, new APK installations or resets. Retained preinstalled removal receipts have a separate restore review.'
}
function Reload-Records {
    $selected=$script:Backups.SelectedItem
    $script:Backups.Items.Clear()
    $records=@(Get-SavedRecordIndex $script:BackupRoot);$script:DwellSavedRecordIndex=$records
    $matching=@($records | Where-Object {Test-DwellRecoveryEntry $_ $script:DwellRecoveryScope})
    foreach ($record in $matching) {$null=$script:Backups.Items.Add($record)}
    if ($script:Backups.Items.Count) {
        $keep=if ($null -ne $selected) {@($matching | Where-Object Path -CEQ $selected.Path | Select-Object -First 1)} else {@()}
        if ($keep) {$script:Backups.SelectedItem=$keep[0]} else {$script:Backups.SelectedIndex=-1;$script:Backups.SelectedItem=$null}
    } else {$script:Backups.SelectedIndex=-1;$script:Backups.SelectedItem=$null}
    Update-UndoWorkspace
}
function Confirm-Plan([string]$Title,[string]$Text,[string]$ButtonText,[switch]$ReadOnly,[ref]$KeepRemoved,[ref]$ForgetRemoved) {
    $dialog=New-DwellDialog
    $dialog.Text=$Title; $dialog.Size=New-Object Drawing.Size(880,630); $dialog.MinimumSize=New-Object Drawing.Size(700,480)
    $dialog.StartPosition='CenterParent'; $dialog.Font=$script:Form.Font;$dialog.AutoScaleMode='Dpi'
    $dialog.ShowInTaskbar=$false
    if ($script:Packaged) {$dialog.Icon=$script:Form.Icon}
    $dialog.Add_Shown({param($sender,$event) Fit-WindowToDesktop $sender})
    $panel=New-Object Windows.Forms.TableLayoutPanel
    $panel.Dock='Fill';$panel.Padding='12,10,12,10'; $hasReminder=(($null -ne $KeepRemoved -or $null -ne $ForgetRemoved) -and -not $ReadOnly);$panel.RowCount=if($hasReminder){3}else{2}; Add-PercentRow $panel 100
    if($hasReminder){Add-PixelRow $panel 66};Add-PixelRow $panel 48
    $null=$dialog.Controls.Add($panel)
    $read=New-Reader $Text; $null=$panel.Controls.Add($read,0,0)
    if($hasReminder){
        if($null -ne $KeepRemoved){$KeepRemoved.Value=$false};if($null -ne $ForgetRemoved){$ForgetRemoved.Value=$false}
        $reminder=New-Object DwellCheckBox;$reminder.Text=if($null -ne $ForgetRemoved){'Stop keeping this app removed (remove its local reminder)'}else{'Remember verified removed optional apps (flag if restored by Fire OS)'};$reminder.Checked=$false;$reminder.Dock='Fill';$reminder.Margin='10,4,10,4';$reminder.AccessibleName='Keep removed reminder, local only';$panel.Controls.Add($reminder,0,1)
    }
    $buttons=New-Flow
    if (-not $ReadOnly) {
        $yes=New-Object DwellButton; $yes.Text=$ButtonText; $yes.Width=180; $yes.Height=32; $yes.DialogResult='OK'
        $null=$buttons.Controls.Add($yes)
    }
    $no=New-Object DwellButton; $no.Text=if ($ReadOnly) {'Close'} else {'Cancel'}
    $no.Width=100; $no.Height=32; $no.DialogResult='Cancel'
    $null=$buttons.Controls.Add($no); $null=$panel.Controls.Add($buttons,0,$(if($hasReminder){2}else{1}))
    $dialog.AcceptButton=$no; $dialog.CancelButton=$no
    $null=Set-TidyTheme $dialog
    try {$owner=if ($null -ne $script:ToolDialog) {$script:ToolDialog} else {$script:Form};$approved=($dialog.ShowDialog($owner) -eq 'OK');if($approved -and $hasReminder){if($null -ne $KeepRemoved){$KeepRemoved.Value=[bool]$reminder.Checked};if($null -ne $ForgetRemoved){$ForgetRemoved.Value=[bool]$reminder.Checked}};return $approved} finally { $dialog.Dispose() }
}
function Apply-Selection([switch]$AppsOnly,[string[]]$RequestedPackages,[ValidateSet('Hide/disable','Uninstall user apps')][string]$RequestedMode) {
    if (-not $script:Scan) { throw 'Connect and scan your TV first.' }
    $explicit=$PSBoundParameters.ContainsKey('RequestedPackages')
    if($explicit -and (-not $AppsOnly -or -not $RequestedMode -or -not @($RequestedPackages).Count)){throw 'An explicit app review needs a nonempty Apps-only selection and action.'}
    $mode=if($explicit){$RequestedMode}else{[string]$script:ActionMode.SelectedItem}
    $packages=@(if($explicit){$RequestedPackages}else{$script:Rows | Where-Object { $_.Checked } | ForEach-Object { $_.Package }})
    if($explicit){
        foreach($package in $packages){
            $row=@($script:Rows|Where-Object Package -CEQ $package)
            if($row.Count -ne 1 -or -not (Test-AppActionable $row[0] $mode)){throw 'The requested selection is no longer verified and eligible. Refresh the app list.'}
        }
    }
    if ($mode -ceq 'Uninstall user apps') {Uninstall-SelectedApps -Packages $packages;return}
    $half=(-not $AppsOnly -and $script:Half.Checked);$dns=(-not $AppsOnly -and $script:Dns.Checked)
    if ($packages.Count -eq 0 -and -not $half -and -not $dns) { throw 'Select an eligible app first.' }
    $old=$script:Scan
    $fresh=Get-DeviceScan -RetryHideRefusals:$old.RetryHideRefusals
    if ($fresh.Identity.Id -ne $old.Identity.Id -or $fresh.Identity.Fingerprint -ne $old.Identity.Fingerprint) { throw 'The device changed since your selection. Scan and choose again.' }
    $dnsId=if ($dns) {Get-SelectedDnsProviderId} else {''}
    $review=New-ReviewPlan $fresh $packages -HalfAnimations:$half -DnsProviderId $dnsId
    $ops=@($review.Operations)
    foreach ($message in $review.SkippedSettings) { Write-TidyLog $message }
    if ($ops.Count -eq 0) {
        if ($review.SkippedSettings.Count) { throw ($review.SkippedSettings -join "`r`n") }
        throw 'Those apps or settings already match the requested state. Nothing needs changing.'
    }
    $lines=New-Object 'System.Collections.Generic.List[string]'
    $lines.Add("Device: $($fresh.Identity.Model) | $($fresh.Identity.Build)")
    $lines.Add("Exact changes: $($ops.Count). App data stays. A local Undo record is saved before the first change.")
    if($AppsOnly){$lines.Add('Only selected TV package states will change. This is not hiding a tile in Dwell and does not alter DNS, animation or other settings. Undo reviews restoring the recorded state on the same TV and firmware; Fire OS may refuse.') }
    $lines.Add('')
    if ($fresh.PackageMethod -eq 'Hide' -and @($ops | Where-Object Kind -eq 'HiddenPackage').Count) {
        $lines.Add('LEGACY HIDING TRIAL: your API 22 build refused ordinary disabling in the supplied log. This uses the separate Android 5 hiding command for user 0. App data stays, but the hidden app becomes unavailable from normal app lists. Fire OS may refuse this method too.')
        $lines.Add($fresh.HideCapability.Description)
        $lines.Add('The tool tries selected user-installed apps first, then other selected apps. A refusal for one app does not cancel other apps. A shared permission/command error or lost read-back stops later attempts. Undo can review restoring the recorded visible flag with unhide; Fire OS may refuse. No uninstall, root or permission grant is used.')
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
    if(-not $AppsOnly){$lines.Add('DNS filters cannot remove every Home or video advert.')}
    $title=if($AppsOnly){(Get-DwellActionPresentation 'Hide/disable' $fresh.PackageMethod $packages.Count).Review.TrimEnd('…')}else{'Review the proposed changes'}
    $button=if($AppsOnly){if($fresh.PackageMethod -ceq 'Hide'){'Hide these on TV'}else{'Disable these on TV'}}else{'Apply these changes'}
    if (-not (Confirm-Plan $title ($lines -join "`r`n") $button)) { return }
    if ($dnsId -and $null -eq (Get-CurrentDnsTest (Get-PublicDnsProvider $dnsId).HostName)) {throw 'The DNS test expired during review. No changes were applied; test again.'}
    $resultPath=$null
    try { $resultPath=Invoke-ChangePlan $fresh $ops $script:BackupRoot }
    catch {
        $script:Scan=$null
        $script:DeviceInfo.Text='Apply stopped. Review Activity and the relevant saved changes, then scan again. Any attempted changes remain in the saved record.'
        Show-Rows
        throw
    } finally { $script:LastChange=[DateTime]::UtcNow }
    if(-not $AppsOnly){$script:Half.Checked=$false; $script:Dns.Checked=$false}
    $refreshed=Refresh-AfterDeviceChange $fresh.Identity 'Cleanup'
    $result=Read-UndoJournal $resultPath
    if ($refreshed) {$script:DeviceInfo.Text="$($fresh.Identity.Model) | $(Format-RunSummary $result)"}
    $script:TaskOutcome='App changes recorded. For recovery, Apps > App tools > Saved app changes.'
}
function Undo-File([string]$Path) {
    $record=Read-TidyRecord $Path
    $restorable=@(Get-RestorableTidyOperations $record)
    if (-not $restorable.Count) {
        $script:TaskOutcome='Nothing left to restore in this record. No TV changes were sent.'
        Write-TidyLog $script:TaskOutcome
        return
    }
    if (-not (Test-DwellRecoveryClass $script:DwellRecoveryScope (Get-DwellRecoveryClass $restorable))){throw 'This record is outside the selected recovery task. Open its matching saved-changes route; no change was sent.'}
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
    $licence=New-DwellDialog
    $licence.Text='Google Platform Tools'; $licence.Size=New-Object Drawing.Size(650,350); $licence.StartPosition='CenterParent'; $licence.Font=$script:Form.Font;$licence.AutoScaleMode='Dpi';$licence.Add_Shown({param($sender,$event) Fit-WindowToDesktop $sender})
    $p=New-Object Windows.Forms.FlowLayoutPanel
    $p.Dock='Fill'; $p.FlowDirection='TopDown'; $p.Padding='16,12,16,12'; $p.WrapContents=$false;$p.AutoScroll=$true
    $licence.Controls.Add($p)
    $release=Get-ReviewedAdbRelease
    $explain=New-Text "ADB $($release.Version) comes from Google's official SDK Platform Tools download. Its SHA-256 and extracted files are checked before use.`r`nRead Google's SDK terms before accepting them."
    $explain.MaximumSize=New-Object Drawing.Size(590,0); $p.Controls.Add($explain)
    $link=New-Object Windows.Forms.LinkLabel
    $link.Text='Read the SDK licence and download details'; $link.AutoSize=$true; $link.Margin='6,12,6,8'
    $link.Add_LinkClicked({ Start-Process 'https://developer.android.com/tools/releases/platform-tools' }); $p.Controls.Add($link)
    $agree=New-Object DwellCheckBox
    $agree.Text="I have read and accept Google's Android SDK terms."; $agree.Width=590; $agree.Height=35; $p.Controls.Add($agree)
    $download=New-Object DwellButton
    $download.Text='Download Platform Tools'; $download.Width=240; $download.Height=34; $download.Enabled=$false; $download.DialogResult='OK'; $p.Controls.Add($download)
    $agree.Add_CheckedChanged({ $download.Enabled=$agree.Checked })
    $cancel=New-Object DwellButton;$cancel.Text='Cancel';$cancel.Width=100;$cancel.Height=34;$cancel.DialogResult='Cancel';$p.Controls.Add($cancel)
    $licence.CancelButton=$cancel
    Set-TidyTheme $licence
    try { if ($licence.ShowDialog($script:Form) -ne 'OK') { return } } finally { $licence.Dispose() }
    $null=Assert-ReviewedLocalPath $script:DataRoot
    $folder=Join-Path $script:DataRoot 'Tools'
    $null=[IO.Directory]::CreateDirectory($folder)
    $null=Assert-ReviewedLocalPath $folder
    $destination=Join-Path $folder ('platform-tools-'+$release.Version)
    if(Test-Path -LiteralPath $destination){
        $verified=$false
        try{Assert-ReviewedAdbPath (Join-Path $destination 'adb.exe') -Complete;$verified=$true}
        catch{Write-TidyLog 'The existing tools folder was not the exact reviewed archive. It was left untouched.'}
        if($verified){Use-AdbPath (Join-Path $destination 'adb.exe');Write-TidyLog ('The existing verified Google Platform-Tools '+$release.Version+' folder was reused.');return}
        # A mismatched cache is preserved, not overwritten or run. The user has
        # explicitly accepted Google terms to obtain a fresh reviewed copy.
        $destination=Join-Path $folder ('platform-tools-'+$release.Version+'-'+[guid]::NewGuid().ToString('N'))
    }
    $temporary=Join-Path $folder ('download-'+[Guid]::NewGuid().ToString('N'))
    if(Test-Path -LiteralPath $temporary){throw 'Unexpected existing ADB staging folder. Nothing was changed.'}
    $null=[IO.Directory]::CreateDirectory($temporary)
    $null=Assert-ReviewedLocalPath $temporary
    $zip=Join-Path $temporary 'platform-tools.zip'
    if(Test-Path -LiteralPath $zip){throw 'Unexpected existing ADB staging file. Nothing was overwritten.'}
    $client=New-Object Net.WebClient
    try {
        [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Write-TidyLog ('Downloading reviewed Google SDK Platform-Tools '+$release.Version+' over HTTPS from dl.google.com...')
        $null=Assert-ReviewedLocalPath $temporary
        if(Test-Path -LiteralPath $zip){throw 'Unexpected existing ADB staging file. Nothing was overwritten.'}
        $task=$client.DownloadFileTaskAsync([Uri]$release.Url,$zip)
        $watch=[Diagnostics.Stopwatch]::StartNew()
        while (-not $task.IsCompleted) {
            [Windows.Forms.Application]::DoEvents()
            if ($script:CancelRequested -or $watch.Elapsed.TotalSeconds -gt 180) { $client.CancelAsync(); throw 'ADB download cancelled or timed out. Choose Get ADB again or use a reviewed local folder.' }
            if((Test-Path -LiteralPath $zip) -and (Get-Item -LiteralPath $zip).Length -gt $release.Size){$client.CancelAsync();throw 'The Google download exceeded its reviewed length. Nothing was run.'}
            [Threading.Thread]::Sleep(80)
        }
        $task.GetAwaiter().GetResult()
        $source=Expand-ReviewedAdbArchive $zip (Join-Path $temporary 'platform-tools')
        $null=Assert-ReviewedLocalPath $source
        $null=Assert-ReviewedLocalPath $folder
        if(Test-Path -LiteralPath $destination){throw 'An existing ADB folder was preserved. Nothing was overwritten.'}
        [IO.Directory]::Move($source,$destination)
        Assert-ReviewedAdbPath (Join-Path $destination 'adb.exe') -Complete
        Use-AdbPath (Join-Path $destination 'adb.exe')
        Write-TidyLog 'ADB is ready. Choose Connect & scan when ready.'
    } finally { $client.Dispose(); if (Test-Path -LiteralPath $temporary) { try {Remove-ReviewedAdbStaging $temporary} catch {Write-TidyLog 'The temporary ADB staging folder contained an unexpected path or file and was kept for safety.'} } }
}

$script:Grid.Add_CurrentCellDirtyStateChanged({
    if ($script:Filling -or $script:Busy){return}
    if ($script:Grid.IsCurrentCellDirty) { $null=$script:Grid.CommitEdit([Windows.Forms.DataGridViewDataErrorContexts]::Commit) }
})
$script:Grid.Add_CellValueChanged({
    param($sender,$event)
    if ($script:Filling -or $script:Busy -or $event.RowIndex -lt 0 -or $event.RowIndex -ge $script:Grid.Rows.Count -or $event.ColumnIndex -ne 0) { return }
    $gridRow=$script:Grid.Rows[$event.RowIndex]; $row=$gridRow.Tag
    if (-not (Test-DwellCurrentGridRow $row)) { return }
    $row.Checked=([bool]$gridRow.Cells[0].Value -and (Test-DwellReviewSelectable $row) -and $null -ne $script:Scan)
    if ([bool]$gridRow.Cells[0].Value -ne $row.Checked) { $script:Filling=$true;try{[DwellGridCellBridge]::SetChecked($gridRow.Cells[0],[bool]$row.Checked)}finally{$script:Filling=$false} }
    $script:Filling=$true;try{Update-DwellGridSelectionRow $gridRow $row ([string]$script:ActionMode.SelectedItem) ([string]$script:Scan.PackageMethod)}finally{$script:Filling=$false};Update-Count
    # Never remove a current DataGridView row inside CellValueChanged; defer the
    # Ticked-only filter transition through the existing UI search timer.
    if([string]$script:Filter.SelectedItem -cin @('Ticked only','Selected apps')){Queue-InventorySearch}
})
$script:Grid.Add_CellContentClick({
    param($sender,$event)
    if($script:Filling -or $script:Busy -or $event.RowIndex -lt 0 -or $event.RowIndex -ge $script:Grid.Rows.Count -or $event.ColumnIndex -lt 0 -or $event.ColumnIndex -ge $script:Grid.Columns.Count){return}
    $name=$script:Grid.Columns[$event.ColumnIndex].Name;$row=$script:Grid.Rows[$event.RowIndex].Tag
    if(-not (Test-DwellCurrentGridRow $row)){return}
    if($name -ceq 'HideAction' -and [string]$script:ActionMode.SelectedItem -ceq 'Hide/disable' -and (Test-AppActionable $row 'Hide/disable')){Stage-DwellAppAction 'Hide/disable' @($row.Package)}
    elseif($name -ceq 'RemoveAction' -and [string]$script:ActionMode.SelectedItem -ceq 'Uninstall user apps' -and (Test-AppActionable $row 'Uninstall user apps')){Stage-DwellAppAction 'Uninstall user apps' @($row.Package)}
})
$script:Grid.Add_SelectionChanged({
    if ($script:Filling) { return }
    Show-SelectedAppDetails;Update-DwellFocusedAppActions
})
$script:Search.Add_TextChanged({Queue-InventorySearch})
$script:Filter.Add_SelectedIndexChanged({Show-Rows})
$suggest.Add_Click({
    if ($null -eq $script:Scan) {return}
    $set=Get-SuggestedPackageSet $script:Rows $script:FeatureIds;$added=0
    foreach ($row in $script:Rows) {
        if (-not $row.Checked -and $set.ContainsKey($row.Package) -and (Test-AppActionable $row)) {$row.Checked=$true;$added++}
    }
    Show-Rows -SelectionOnly
    $script:StatusMessage=if ($added) {"Added $added suggested apps to the ticks on this TV. Existing ticks kept."} else {'No new suggested apps were added. Existing ticks kept.'}
    Update-TaskIndicator
})
$clear.Add_Click({ if($script:Busy){return};foreach ($row in $script:Rows) { $row.Checked=$false }; Show-Rows -SelectionOnly })
$tickVisible.Add_Click({
    if ($script:Busy -or -not $script:Scan) {return}
    $visible=@(Get-DwellVisibleInventoryRows);$mode=[string]$script:ActionMode.SelectedItem
    foreach ($row in $visible) {if(Test-DwellReviewSelectable $row){$row.Checked=$true}}
    Show-Rows -DesiredRows $visible -SelectionOnly
})
$script:Stop.Add_Click({ if ($script:AutomaticActive) {Suspend-AutomaticSetup 'You stopped the automatic run.'}; $script:CancelRequested=$true; $script:Stop.Enabled=$false; Write-TidyLog 'Stop requested. The current command will finish and be recorded first.' })
function ConvertFrom-TVChoiceLabel([string]$Text) {
    return ($Text.Trim() -creplace '  — Needs approval$','')
}
function Get-TVConnectionInput {
    $text=([string]$script:Address.Text).Trim()
    if ($text) {return (ConvertFrom-TVChoiceLabel $text)}
    # Windows may commit SelectedItem before updating the editable text field.
    if ($null -ne $script:Address.SelectedItem) {return (ConvertFrom-TVChoiceLabel ([string]$script:Address.SelectedItem))}
    return ''
}
function Select-TVEndpoint([string]$Endpoint) {
    if ($script:Busy -or $script:FindingEndpoints -or -not $Endpoint) {return}
    $chosen=ConvertTo-NetworkTarget (ConvertFrom-TVChoiceLabel $Endpoint)
    $script:Address.Text=$chosen
    if ($script:Scan -and $script:Target -ceq $chosen) {return}
    $script:DeviceInfo.Text=if(-not $script:AdbPath){'TV selected. Get ADB before scanning.'}elseif($chosen -cin $script:PendingApprovalEndpoints){'ADB responded; TV identity needs approval. Choose Connect & scan, then approve on your TV.'}else{'TV selected.'}
    $script:StatusMessage=if($script:AdbPath){'Ready to scan. No TV changes have been sent.'}else{'Get ADB before scanning.'};Update-TaskIndicator
}
function Get-AdbSetupSelection {
    return [pscustomobject]@{Address=(Get-TVConnectionInput);NetworkKey=(Get-TVChoiceNetworkKey -AllowNoDiscoveryScope)}
}
function Restore-AdbSetupSelection($Selection) {
    if($null -eq $Selection -or -not $Selection.Address){return}
    $current=Get-TVChoiceNetworkKey -AllowNoDiscoveryScope
    if(-not $Selection.NetworkKey -or $current -cne $Selection.NetworkKey){
        Reset-TVEndpointChoices 'network changed'
        $script:DeviceInfo.Text='Network changed. Check TVs again before scanning.'
        return
    }
    $age=([Diagnostics.Stopwatch]::GetTimestamp()-$script:TvChoiceTick)/[double][Diagnostics.Stopwatch]::Frequency
    if($script:TvChoiceTick -gt 0 -and ($age -lt 0 -or $age -ge 60 -or (Get-TVChoiceNetworkKey) -cne $script:TvChoiceKey)){
        # Expired responders are removed from the dropdown. Keep the selected
        # IP only as an editable retry address, not as a newly verified result.
        Reset-TVEndpointChoices 'expired'
    }
    Set-TVEndpointChoices $script:FoundTVEndpoints ([string]$Selection.Address)
    Update-AddressScope
}
function Invoke-AdbSetupForScan($Selection,[switch]$Choose,[string]$ChosenPath='') {
    try{
        if($Choose){Use-AdbPath $ChosenPath}else{Download-Adb}
        if($script:AdbPath){$script:TaskOutcome='ADB is ready. Choose Connect & scan when ready.'}
        else{$script:TaskOutcome=$script:AdbSetupReason}
        $script:DeviceInfo.Text=$script:TaskOutcome
    }finally{
        Restore-AdbSetupSelection $Selection
        Update-StartWorkspace
    }
}
function Connect-SelectedTV([switch]$PreviewSetup) {
    if($script:Busy){return}
    $choice=Get-AdbSetupSelection
    $hadAdb=[bool]$script:AdbPath
    if(-not (Test-AdbReadyForScan)){
        # A click may open the official terms dialog, not download, pair or scan.
        # The Download button still requires the user's separate acceptance.
        $script:DeviceInfo.Text=$script:AdbSetupReason
        Run-Task {Invoke-AdbSetupForScan $choice} 'Set up ADB'
        return
    }
    if(-not $hadAdb){
        Restore-AdbSetupSelection $choice
        $script:DeviceInfo.Text='ADB is ready. Choose Connect & scan when ready.'
        $script:StatusMessage=$script:DeviceInfo.Text;Update-TaskIndicator
        return
    }
    Sync-TVEndpointChoices
    $chosenEndpoint=Get-TVConnectionInput
    if(-not $chosenEndpoint){
        $script:DeviceInfo.Text='Choose a TV or enter its IP, then Connect & scan.'
        $script:StatusMessage=$script:DeviceInfo.Text;Update-TaskIndicator
        return
    }
    $task=if($PreviewSetup){'Scanning for a read-only setup preview'}else{'Connecting'}
    Run-Task {Start-NetworkScan -Endpoint $chosenEndpoint -DiscoveredTarget -PreviewSetup:$PreviewSetup} $task
}
function Set-TVEndpointChoices([string[]]$Choices,[string]$SelectedAddress) {
    $wasFilling=$script:FindingEndpoints;$script:FindingEndpoints=$true
    try {
        $script:Address.Items.Clear()
        $pending=Get-Variable PendingApprovalEndpoints -Scope Script -ErrorAction SilentlyContinue
        $choicesToShow=@($Choices | Where-Object {$_} | Select-Object -Unique | ForEach-Object {if($null -ne $pending -and $_ -cin @($pending.Value)){$_+'  — Needs approval'}else{$_}})
        if ($choicesToShow.Count) {$script:Address.Items.AddRange([object[]]$choicesToShow)}
        $script:Address.SelectedIndex=-1
        $script:Address.Text=$SelectedAddress
    } finally {$script:FindingEndpoints=$wasFilling}
}
function Reset-TVEndpointChoices([string]$Outcome,[switch]$KeepManual) {
    $typed=Get-TVConnectionInput
    $manual=if ($KeepManual -and $typed -and $typed -cnotin $script:FoundTVEndpoints) {$typed} else {''}
    $script:FoundTVEndpoints=@();$script:PendingApprovalEndpoints=@();$script:TvChoiceKey='';$script:TvChoiceTick=0L;$script:TvChoiceOutcome=$Outcome
    Set-TVEndpointChoices @() $manual
}
function Sync-TVScanNetwork {
    if ($null -eq $script:Scan -or -not $script:ScanNetworkKey) {return}
    if ((Get-TVChoiceNetworkKey -AllowNoDiscoveryScope) -cne $script:ScanNetworkKey) {
        Show-DisconnectedView;$script:Target=$null;$script:ScanNetworkKey=''
        $script:DeviceInfo.Text='Network changed. Connect & scan again before making changes.'
        Write-TidyLog $script:DeviceInfo.Text
    }
}
function Sync-TVEndpointChoices([switch]$NetworkOnly) {
    if ($script:FindingEndpoints) {return}
    Sync-TVScanNetwork
    if ($script:TvChoiceTick -le 0) {return}
    $age=([Diagnostics.Stopwatch]::GetTimestamp()-$script:TvChoiceTick)/[double][Diagnostics.Stopwatch]::Frequency
    $changed=(Get-TVChoiceNetworkKey) -cne $script:TvChoiceKey
    if ($changed -or (-not $NetworkOnly -and ($age -lt 0 -or $age -ge 60))) {
        $outcome=if ($changed) {'network changed'} else {'expired'}
        Reset-TVEndpointChoices $outcome -KeepManual
        Update-AddressScope
    }
}
function Initialize-SavedTVSelection {
    # A saved address is history. Startup discovery does not connect or send a key.
    Reset-TVEndpointChoices 'not checked'
    Update-StartWorkspace
    $script:StatusMessage='Checking for your TV when the window opens.'
    $script:DeviceInfo.Text=$script:StatusMessage
    Update-TaskIndicator
}
function Select-DiscoveryScope($Scopes) {
    if (@($Scopes).Count -eq 1) {return $Scopes[0]}
    $dialog=New-DwellDialog
    $dialog.Text='Choose your TV network';$dialog.Size=New-Object Drawing.Size(540,300);$dialog.StartPosition='CenterParent';$dialog.Font=$script:Form.Font;$dialog.AutoScaleMode='Dpi';$dialog.ShowInTaskbar=$false;$dialog.Add_Shown({param($sender,$event) Fit-WindowToDesktop $sender})
    $layout=New-Object Windows.Forms.FlowLayoutPanel;$layout.Dock='Fill';$layout.FlowDirection='TopDown';$layout.WrapContents=$false;$layout.AutoScroll=$true;$layout.Padding='12,12,12,12'
    $layout.Controls.Add((New-Text 'Choose the Wi-Fi or Ethernet network your TV uses.'))
    $list=New-Object Windows.Forms.ListBox;$list.Width=470;$list.Height=95
    foreach($scope in $Scopes){$null=$list.Items.Add(($scope.Cidr+' (PC '+$scope.Address+')'))}
    $layout.Controls.Add($list);$buttons=New-Flow;$ok=New-Object DwellButton;$ok.Text='Check TVs';$ok.Width=130;$ok.Height=36;$cancel=New-Object DwellButton;$cancel.Text='Cancel';$cancel.Width=100;$cancel.Height=36
    $ok.DialogResult='OK';$cancel.DialogResult='Cancel';$ok.Enabled=$false
    $list.Add_SelectedIndexChanged({$ok.Enabled=$list.SelectedIndex -ge 0})
    $buttons.Controls.AddRange(@($ok,$cancel));$buttons.Height=44;$buttons.Width=470;$layout.Controls.Add($buttons)
    $dialog.Controls.Add($layout);$dialog.AcceptButton=$ok;$dialog.CancelButton=$cancel
    Set-TidyTheme $dialog
    try {if ($dialog.ShowDialog($script:Form) -eq 'OK' -and $list.SelectedIndex -ge 0) {return $Scopes[$list.SelectedIndex]}} finally {$dialog.Dispose()}
    return $null
}
function Start-TVDiscovery([switch]$Startup) {
    Sync-TVScanNetwork
    Set-TidyProgress 'FindingTVs'
    $before=Get-TVConnectionInput
    Reset-MediaWatch
    Reset-TVEndpointChoices 'checking'
    $script:TvRejected=0
    try {
        $key=Get-TVChoiceNetworkKey
        if (-not $key) {if($Startup){$script:TvChoiceOutcome='none';$script:TaskOutcome='No eligible local Wi-Fi or Ethernet network. Enter a TV address or check again.';return};throw 'No active home network. Connect to Wi-Fi or Ethernet and check again.'}
        $selectedScope=Select-DiscoveryScope @(Get-LocalDiscoveryScopes)
        if ($null -eq $selectedScope) {$script:TvChoiceOutcome='stopped';return}
        Assert-TVDiscoveryContext $key
        $found=@(Find-NetworkTVEndpoints -ExpectedKey $key -SelectedScope $selectedScope -ProbeOnly:$Startup | Where-Object {$_} | Select-Object -Unique)
        if ($script:CancelRequested) {$script:TvChoiceOutcome='stopped';return}
        Assert-TVDiscoveryContext $key
        $endpoints=@(Confirm-NetworkTVEndpoints $found -ExpectedKey $key)
        $script:TvRejected=$found.Count-$endpoints.Count
        if ($script:CancelRequested) {$script:TvChoiceOutcome='stopped';return}
        Assert-TVDiscoveryContext $key
        $pending=@(if($null -ne $script:LastDiscovery -and $script:LastDiscovery.PSObject.Properties['PendingApproval']){$script:LastDiscovery.PendingApproval | Where-Object {$_ -and $_ -cnotin $endpoints}})
        $choices=@($endpoints+$pending | Select-Object -Unique)
        $next=if($before -cin $choices){$before}elseif($choices.Count -eq 1){$choices[0]}else{''}
        $note=if(-not $choices.Count){'No Fire TV or approval-needed ADB device responded. Check that ADB debugging is on.'}
              elseif(-not $script:AdbPath){if($choices.Count -eq 1){'TV responded. Get ADB first; then scan and approve debugging if prompted.'}else{'TV addresses found. Get ADB before scanning your selected TV.'}}
              elseif($next -cin $pending){'ADB responded. Choose Connect & scan, then allow debugging on your TV.'}
              elseif($choices.Count -eq 1){'TV found. Choose Connect & scan.'}
              else{('Found {0} responding device(s). Choose your TV; “Needs approval” means its identity is not yet known.' -f $choices.Count)}
        Assert-TVDiscoveryContext $key
        if ($script:CancelRequested) {throw 'Discovery stopped before publishing results.'}
        $script:PendingApprovalEndpoints=$pending
        Set-TVEndpointChoices $choices $next
        $script:FoundTVEndpoints=$choices;$script:TvChoiceKey=$key;$script:TvChoiceTick=[Diagnostics.Stopwatch]::GetTimestamp()
        $script:TvChoiceOutcome=if($next -cin $pending){'awaiting approval'}elseif($choices.Count){'responded'}else{'none'}
        $script:TaskOutcome=$note;Write-TidyLog $note
    } catch {
        if ($_.Exception.Data['TVNetworkChanged']) {$script:TvChoiceOutcome='network changed'}
        elseif ($script:TvChoiceOutcome -ne 'network changed') {$script:TvChoiceOutcome=if ($script:CancelRequested) {'stopped'} else {'failed'}}
        throw
    } finally {
        # A missing selection must not leave the old TV's action controls armed.
        Update-AddressScope
        if ($script:TaskOutcome) {$script:DeviceInfo.Text=$script:TaskOutcome}
    }
}
function Remove-TVEndpointChoice([string]$Endpoint,[switch]$KeepManual) {
    if (-not $Endpoint) {return}
    $script:FoundTVEndpoints=@($script:FoundTVEndpoints | Where-Object {$_ -and $_ -cne $Endpoint})
    $script:PendingApprovalEndpoints=@($script:PendingApprovalEndpoints | Where-Object {$_ -and $_ -cne $Endpoint})
    $text=Get-TVConnectionInput
    if ($text -ceq $Endpoint) {$text=if($KeepManual){$Endpoint}else{''}}
    Set-TVEndpointChoices $script:FoundTVEndpoints $text
    $script:TvChoiceOutcome='scan failed'
}
function Start-NetworkScan([string]$Endpoint='', [switch]$ExactTarget,[switch]$DiscoveredTarget,[switch]$PreviewSetup) {
    if(-not $Endpoint.Trim()){$script:TaskOutcome='Choose a TV or enter its IP, then Connect & scan.';$script:DeviceInfo.Text=$script:TaskOutcome;return}
    try{$requested=ConvertTo-NetworkTarget $Endpoint.Trim()}
    catch{$script:TaskOutcome='Enter a valid local TV IP address, or use Check TVs.';$script:DeviceInfo.Text=$script:TaskOutcome;return}
    $scanKey=Get-TVChoiceNetworkKey -AllowNoDiscoveryScope;$scanCrossedNetwork=$false
    Show-DisconnectedView;$script:Target=$null
    $wasFilling=$script:FindingEndpoints;$script:FindingEndpoints=$true
    try {$script:Address.Text=$requested} finally {$script:FindingEndpoints=$wasFilling}
    $script:DeviceInfo.Text='Checking the selected TV connection...'
    Set-TidyProgress 'CheckingConnection'
    try {
    try {$connectedEndpoint=Connect-NetworkTV $requested}
    catch {
        if(-not $_.Exception.Data['AdbNeedsApproval']){throw}
        $script:TvChoiceOutcome='awaiting approval'
        $script:DeviceInfo.Text='On your TV, select Allow on the USB debugging prompt.'
        Update-StartWorkspace
        $approval=Wait-SelectedAdbApproval $requested $scanKey ([string]$_.Exception.Data['AdbApprovalTransportId'])
        Write-TidyLog ('ADB approval: '+$approval.State+' ('+$approval.Polls+' checks).')
        if($approval.State -cne 'device'){
            $script:Target=$null;$script:ScanNetworkKey=''
            if($approval.State -cin @('network changed','transport changed')){
                Reset-TVEndpointChoices 'network changed';$script:TaskOutcome='Connection changed. Check TVs again.'
            }elseif($approval.State -ceq 'cancelled'){
                if($scanKey -and $scanKey -ceq (Get-TVChoiceNetworkKey -AllowNoDiscoveryScope)){Remove-TVEndpointChoice $requested -KeepManual;$script:TvChoiceOutcome='stopped'}
                else{Reset-TVEndpointChoices 'network changed'}
                $script:TaskOutcome='Stopped. Choose Connect & scan when ready.'
            }else{
                Remove-TVEndpointChoice $requested
                Set-TVEndpointChoices $script:FoundTVEndpoints $requested
                $script:TvChoiceOutcome='awaiting approval'
                $script:TaskOutcome=if($approval.State -ceq 'offline'){'The TV stopped responding. Check the TV and choose Connect & scan again.'}else{'Approval was not received. Allow debugging on your TV, then choose Connect & scan again.'}
            }
            $script:DeviceInfo.Text=$script:TaskOutcome
            return
        }
        if($scanKey -cne (Get-TVChoiceNetworkKey -AllowNoDiscoveryScope)){Reset-TVEndpointChoices 'network changed';$script:Target=$null;$script:TaskOutcome='Connection changed. Check TVs again.';return}
        if($script:CancelRequested){Remove-TVEndpointChoice $requested -KeepManual;$script:Target=$null;$script:TvChoiceOutcome='stopped';$script:TaskOutcome='Stopped. Choose Connect & scan when ready.';return}
        $script:PendingApprovalEndpoints=@($script:PendingApprovalEndpoints | Where-Object {$_ -cne $requested})
        $script:Target=$requested;$connectedEndpoint=$requested
    }
    Set-TidyProgress 'IdentifyingTV'
    $identity=$null
    if ($DiscoveredTarget) {
        $identity=Get-DeviceIdentity
        if ($identity.Model -cnotmatch '^AFT[A-Za-z0-9_.-]+$' -or $identity.Manufacturer -inotmatch '^Amazon$') {
            $script:Target=$null
            throw ('The selected ADB endpoint identifies as '+$identity.Model+' / '+$identity.Manufacturer+', rather than a recognised Fire TV. Choose another IP. No app list or settings change was requested.')
        }
    }
    if ($script:CancelRequested) {
        if($scanKey -and $scanKey -ceq (Get-TVChoiceNetworkKey -AllowNoDiscoveryScope)){Remove-TVEndpointChoice $requested -KeepManual;$script:TvChoiceOutcome='stopped'}
        else{Reset-TVEndpointChoices 'network changed'}
        $script:Target=$null;$script:ScanNetworkKey='';return
    }
    $current=Get-DeviceScan
    if ($script:CancelRequested) {
        if($scanKey -and $scanKey -ceq (Get-TVChoiceNetworkKey -AllowNoDiscoveryScope)){Remove-TVEndpointChoice $requested -KeepManual;$script:TvChoiceOutcome='stopped'}
        else{Reset-TVEndpointChoices 'network changed'}
        $script:Target=$null;$script:ScanNetworkKey='';return
    }
    if ($scanKey -cne (Get-TVChoiceNetworkKey -AllowNoDiscoveryScope)) {
        $scanCrossedNetwork=$true;Reset-TVEndpointChoices 'network changed'
        throw 'The network changed during the scan. Connect & scan again.'
    }
    if ($null -ne $identity -and ($current.Identity.Id -cne $identity.Id -or $current.Identity.Fingerprint -cne $identity.Fingerprint)) {
        $script:Target=$null
        throw 'The TV identity changed during the scan. The address was not saved and no changes were made.'
    }
    $script:ScanNetworkKey=$scanKey
    Show-Scan $current
    } catch {
        $problem=$_.Exception
        if (-not $scanCrossedNetwork -and $scanKey -cne (Get-TVChoiceNetworkKey -AllowNoDiscoveryScope)) {$scanCrossedNetwork=$true;Reset-TVEndpointChoices 'network changed'}
        if($problem.Data['AdbPrerequisite']){
            Set-AdbUnavailable $problem.Message
            if(-not $scanCrossedNetwork){Set-TVEndpointChoices $script:FoundTVEndpoints $requested}
            else{$script:TaskOutcome='Network changed. Check TVs again after setting up ADB.';$script:DeviceInfo.Text=$script:TaskOutcome}
            return
        }
        if (-not $scanCrossedNetwork) {
            Remove-TVEndpointChoice $requested -KeepManual
            # An explicit retry address is not presented as a responding result.
            if ($problem.Data['AdbNeedsApproval'] -and -not $script:CancelRequested) {
                Set-TVEndpointChoices $script:FoundTVEndpoints $requested
                $script:TvChoiceOutcome='awaiting approval'
                $script:DeviceInfo.Text='Approve the debugging request on the TV, then choose Connect & scan again.'
            }
        }
        $script:Target=$null;$script:ScanNetworkKey='';if ($null -ne $script:Scan) {Show-DisconnectedView}
        if ($scanCrossedNetwork) {throw 'The network changed during the scan. Connect & scan again.'}
        throw
    }
    # This endpoint was just identified and scanned. Do not reload old choices.
    if ($script:CancelRequested -or $scanKey -cne (Get-TVChoiceNetworkKey -AllowNoDiscoveryScope)) {
        if($script:CancelRequested -and $scanKey -and $scanKey -ceq (Get-TVChoiceNetworkKey -AllowNoDiscoveryScope)){Remove-TVEndpointChoice $requested -KeepManual;$script:TvChoiceOutcome='stopped'}
        else{Reset-TVEndpointChoices 'network changed'}
        Show-DisconnectedView;$script:Target=$null
        if ($script:CancelRequested) {return}
        throw 'The network changed before the preview was finalized. Connect & scan again.'
    }
    $now=[Diagnostics.Stopwatch]::GetTimestamp();$currentKey=Get-TVChoiceNetworkKey
    $previousAge=($now-$script:TvChoiceTick)/[double][Diagnostics.Stopwatch]::Frequency
    if ($script:TvChoiceTick -gt 0 -and $currentKey -and $currentKey -ceq $script:TvChoiceKey -and $previousAge -ge 0 -and $previousAge -lt 60) {
        # Other respondents keep their original expiry; this single scan cannot renew them.
        $script:FoundTVEndpoints=@(@($script:FoundTVEndpoints)+@($connectedEndpoint) | Where-Object {$_} | Select-Object -Unique)
    } else {$script:FoundTVEndpoints=@(if ($currentKey) {$connectedEndpoint});$script:TvChoiceKey=$currentKey;$script:TvChoiceTick=$now}
    $script:PendingApprovalEndpoints=@($script:PendingApprovalEndpoints | Where-Object {$_ -cne $connectedEndpoint})
    $script:TvChoiceOutcome='identified' 
    Set-TVEndpointChoices $script:FoundTVEndpoints $connectedEndpoint
    try {
        Save-TVEndpoints $script:DataRoot @($connectedEndpoint) $connectedEndpoint
        [IO.File]::WriteAllText((Join-Path $script:DataRoot 'network-address.txt'),$connectedEndpoint)
    } catch {Write-TidyLog ('Connected, but saving the TV address failed: '+$_.Exception.Message)}
    if ($PreviewSetup) {Show-AutomaticSetupPreview $script:Scan}
    else {$script:TaskOutcome='Scan finished. No TV changes were sent.'}
    # Only here: fresh scan, same endpoint/identity, network and cancellation already verified.
    Complete-DwellPendingTask
}
$findTVs.Add_Click({Run-Task {Start-TVDiscovery} 'Checking TV addresses'})
$script:Address.Add_DropDown({Sync-TVEndpointChoices})
$script:Address.Add_SelectionChangeCommitted({
    param($sender,$event)
    if ($null -ne $sender.SelectedItem) {Select-TVEndpoint ([string]$sender.SelectedItem)}
})

$network.Add_Click({Connect-SelectedTV -PreviewSetup})
function Choose-AdbProgram {

    $dialog=New-Object Windows.Forms.OpenFileDialog
    $dialog.Filter='Android Debug Bridge (adb.exe)|adb.exe'; $dialog.Title='Choose the official adb.exe'
    $owner=if ($null -ne $script:ToolDialog) {$script:ToolDialog} else {$script:Form}
    $choice=Get-AdbSetupSelection
    try {if($dialog.ShowDialog($owner) -eq 'OK'){$chosen=$dialog.FileName;Run-Task {Invoke-AdbSetupForScan $choice -Choose -ChosenPath $chosen} 'Check selected ADB'}}
    finally{$dialog.Dispose();Restore-AdbSetupSelection $choice}

}
$chooseAdb.Add_Click({Choose-AdbProgram})
$getAdb.Add_Click({$choice=Get-AdbSetupSelection;Run-Task {Invoke-AdbSetupForScan $choice} 'Set up ADB'})
$apply.Add_Click({Start-DwellDirectReview 'Hide/disable'})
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
    Assert-CurrentScan
    $identity=$script:Scan.Identity;$target=$script:Target
    if (Confirm-Plan 'Restart the TV' "Restart $($identity.Model)?`r`nPlayback will stop. Wait for Home, then reconnect and scan to check which changes stayed in place." 'Restart TV') {
        if ($script:CancelRequested) {return}
        # Do not let confirmation on one TV authorise a reboot after reconnection,
        # firmware change, or Stop.
        Assert-CurrentScan
        if ($script:Target -cne $target -or $script:Scan.Identity.Id -cne $identity.Id -or $script:Scan.Identity.Fingerprint -cne $identity.Fingerprint) {throw 'The TV or reviewed address changed. Connect & scan again.'}
        Assert-TidyWriteContinue
        Sync-TVScanNetwork
        if ($null -eq $script:Scan -or $script:Target -cne $target) {throw 'Network or TV changed. Restart was not sent.'}
        $null=Invoke-Adb -AdbArguments @('-s',$target,'reboot')
        Remove-TVEndpointChoice $target;Show-DisconnectedView;$script:TvChoiceOutcome='restart requested'
        $script:TaskOutcome='TV restarting. Reconnect and scan before making more changes.'
        $script:DeviceInfo.Text=$script:TaskOutcome;Write-TidyLog $script:TaskOutcome
    }
} 
}
$reboot.Add_Click({Request-TVRestart})
$reloadBackups.Add_Click({ Reload-Records })
$openBackups.Add_Click({ $null=[IO.Directory]::CreateDirectory($script:BackupRoot); Open-LocalFile $script:BackupRoot })
$restore.Add_Click({ Run-Task { if (-not $script:Backups.SelectedItem) { throw 'Choose an undo record first.' }; Undo-File $script:Backups.SelectedItem.Path } })
function Choose-UndoRecord {

    $dialog=New-Object Windows.Forms.OpenFileDialog
    $dialog.Filter='Dwell Manager records|changes.json;maintenance.json;setup.json'; $dialog.Title='Choose the saved undo record'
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
Write-TidyLog "Dwell Manager $script:AppVersion ready. Choose a TV, then Connect & scan. Nothing applies on connection."
$script:NetworkViewTimer=New-Object Windows.Forms.Timer;$script:NetworkViewTimer.Interval=3000
$script:NetworkViewTimer.Add_Tick({
    if (-not $script:Busy) {
        if ($null -ne $script:Scan -or $script:TvChoiceTick -gt 0) {Sync-TVEndpointChoices -NetworkOnly}
        if ($null -ne $script:ProviderTestSnapshot -and -not $script:ProviderTestSnapshot.IsCurrent() -and $script:VerifiedChoiceKey) {Update-AdBlockingStatus}
    }
})
$script:KeepOffTimer=New-Object Windows.Forms.Timer;$script:KeepOffTimer.Interval=90000
$script:KeepOffTimer.Add_Tick({
    if (-not $script:Busy -and $script:MediaWatchOn -and $null -ne $script:Scan -and $null -ne $script:AutomaticWatchIdentity -and $script:AutomaticWatchPackages.Count -and -not $Demo -and -not $StartupCheck) {
        Sync-TVScanNetwork;if ($null -eq $script:Scan) {return}
        $script:AutomaticSetup=$true
        try {Run-Task {
            $script:AutomaticActive=$true
            try {
                if (Test-AutomaticKeepOffNeeded $script:AutomaticWatchIdentity $script:AutomaticWatchPackages) {
                    Write-TidyLog 'A requested app returned. Reading current states before a recorded disable.'
                    $previous=$script:Scan;$fresh=Get-DeviceScan;$fresh=Invoke-AutomaticKeepOff $fresh $script:BackupRoot
                    Copy-DwellReviewSelection $previous $fresh;Show-Scan $fresh
                }
            } catch {
                Suspend-AutomaticSetup 'The returning-app check stopped. Read Activity before resuming.'
                $script:Scan=$null;foreach ($row in $script:Rows) {$row.Checked=$false};Show-Rows
                $script:DeviceInfo.Text='App check stopped. Read Activity, then reconnect before more changes.';throw
            } finally {$script:AutomaticActive=$false}
        } 'Watching reviewed media apps'} finally {$script:AutomaticSetup=$false}
    }
})
$script:StartupDiscoveryTimer=New-Object Windows.Forms.Timer;$script:StartupDiscoveryTimer.Interval=180
$script:StartupDiscoveryTimer.Add_Tick({
    $script:StartupDiscoveryTimer.Stop()
    if (-not $Demo -and -not $StartupCheck -and -not $script:Busy -and $null -eq $script:Scan -and -not (Get-TVConnectionInput)) {
        Run-Task {Start-TVDiscovery -Startup} 'Checking TV addresses'
    }
})
$script:Form.Add_Shown({if (-not $Demo -and -not $StartupCheck) {$script:KeepOffTimer.Start();$script:NetworkViewTimer.Start();$script:StartupDiscoveryTimer.Start()};$null=$script:Address.Focus()})
$script:ScrcpyTimer=New-Object Windows.Forms.Timer;$script:ScrcpyTimer.Interval=1000
$script:ScrcpyTimer.Add_Tick({if (Complete-ScrcpySession) {$script:ScrcpyTimer.Stop()}})
Initialize-SavedTVSelection
try {
    if ($StartupCheck) {
        $script:NativeCheckError=$null;$script:NativeCheckResult='';$script:NativeCheckStarted=$false
        # The check uses the same real unowned main window and Application.Run
        # as a normal launch. Execute after Shown on the same STA message pump.
        $script:Form.Add_Shown({
            if ($script:NativeCheckStarted) {return}
            $script:NativeCheckStarted=$true
            $null=$script:Form.BeginInvoke([Action]{
                try {
                    [Windows.Forms.Application]::DoEvents()
        $mainPages=$script:MainPages
        Assert-TidyNavigation $tabs $mainPages
        $savedSize=$script:Form.Size
        foreach ($size in @((New-Object Drawing.Size(1024,600)),(New-Object Drawing.Size(1024,720)),(New-Object Drawing.Size(1366,850)),(New-Object Drawing.Size(1920,1080)))) {
            Write-StartupStage ('Native check resizing to '+$size.Width+'x'+$size.Height)
            $script:Form.Size=$size
            foreach ($page in $mainPages) {if($page -eq $undoTab){$script:DwellRecoveryScope='Apps';$script:DwellRecoveryOrigin=$appsTab};Write-StartupStage ('Native check selecting '+$page.Text);$tabs.SelectedTab=$page;[Windows.Forms.Application]::DoEvents();Update-DwellResponsiveForm $script:Form;[Windows.Forms.Application]::DoEvents();Assert-TidyNavigation $tabs $mainPages;Assert-DwellVisibleGeometry $page}
        }
        $script:Form.Size=$savedSize;$tabs.SelectedTab=$script:StartTab;[Windows.Forms.Application]::DoEvents()
        Write-StartupStage 'Native startup resize/page checks completed' 
        foreach ($page in @($script:LauncherTab,$optionsTab,$script:AutoSetupTab,$script:SettingsTab,$script:TvToolsTab)) {if ($null -ne $page.Parent) {throw 'An optional tool was attached to the main navigation.'}}
        if ($startApply.Visible -or $tvTools.Visible -or -not $script:NavButtons['Ad blocking'].Enabled) {throw 'First launch must expose PC provider testing but not unavailable TV write tools.'}
        $tabs.SelectedTab=$appsTab;[Windows.Forms.Application]::DoEvents();Update-DwellResponsiveForm $script:Form
        if(-not $modeBar.Visible -or $script:ActionMode.Enabled -or $tickVisible.Enabled -or $apply.Enabled -or $retainedAppsMenu.Enabled){throw 'Disconnected Apps must show its action controls without enabling TV changes.'}
        $script:AppOptionsExpanded=$true;Update-AppOptionsView;[Windows.Forms.Application]::DoEvents()
        if(-not $script:SortApps.Visible -or -not $script:HideOff.Visible -or -not $script:HideUnavailable.Visible){throw 'First expansion did not expose all filters.'}
        $script:AppOptionsExpanded=$false;Update-AppOptionsView;Update-AppOptionsView;[Windows.Forms.Application]::DoEvents()
        if($script:SortApps.Visible -or $script:HideOff.Visible -or $script:HideUnavailable.Visible){throw 'Repeated collapse did not keep filters closed.'}
        $tabs.SelectedTab=$script:StartTab;[Windows.Forms.Application]::DoEvents()
        if ($startApply.Enabled -or -not $network.Enabled -or $network.TabIndex -ge $startApply.TabIndex -or $script:MediaWatchOn -or $script:AutomaticSetup) {throw 'Startup must prioritise read-only preview and keep write actions unarmed.'}
        # Exercise genuine disabled controls and their passive TV selection without any ADB task.
        $beforeAddress=[string]$script:Address.Text;$script:TaskTitle='Native control check';$script:StatusMessage='Reading installed apps (test phase)'
        Set-Busy $true;[Windows.Forms.Application]::DoEvents();Update-DwellResponsiveForm $script:Form
        if($network.Enabled -or $findTVs.Enabled -or $script:Address.Enabled -or $script:Address.Visible -or -not $script:BusyAddress.Visible -or $script:BusyAddress.Text -cne $beforeAddress -or -not $script:Stop.Enabled -or -not $script:TaskProgress.Visible){throw 'Busy control safety or passive address rendering failed.'}
        if($network -isnot [DwellButton] -or $findTVs -isnot [DwellButton] -or $tabs -isnot [DwellPageHost] -or $script:TaskProgress -isnot [DwellProgress]){throw 'Native themed control types were not constructed.'}
        if(-not [Windows.Forms.SystemInformation]::HighContrast){
            $bitmap=New-Object Drawing.Bitmap($network.Width,$network.Height)
            try {$network.DrawToBitmap($bitmap,(New-Object Drawing.Rectangle(0,0,$network.Width,$network.Height)));$sample=$bitmap.GetPixel(4,4);if($sample.ToArgb() -ne [DwellPalette]::DisabledSurface.ToArgb()){throw 'Actual disabled primary button did not paint its neutral surface.'}}finally{$bitmap.Dispose()}
            if($tabs.DisplayRectangle -ne $tabs.ClientRectangle){throw 'Headerless page host retained unwanted native chrome.'}
        }
        foreach($page in $mainPages){if($page -eq $undoTab){$script:DwellRecoveryScope='Apps';$script:DwellRecoveryOrigin=$appsTab};$tabs.SelectedTab=$page;[Windows.Forms.Application]::DoEvents();Update-DwellResponsiveForm $script:Form;Assert-TidyNavigation $tabs $mainPages;Assert-DwellVisibleGeometry $page}
        $tabs.SelectedTab=$script:StartTab;Set-Busy $false;[Windows.Forms.Application]::DoEvents()
        if(-not $script:Address.Visible -or -not $script:Address.Enabled -or $script:BusyAddress.Visible -or $script:TaskProgress.Visible -or $script:Stop.Visible){throw 'Ready controls were not restored after busy state.'}
        Write-StartupStage 'Native disabled/ready controls and all busy route pages checked'
        if ($Packaged) {
            if ($null -eq $VerifyWindowIcon) {throw 'The native icon check was not supplied.'}
            if ($null -eq $script:DwellBrandControl -or -not $script:DwellBrandControl.Visible -or
                $script:DwellBrandControl.Width -lt 20 -or $script:DwellBrandControl.Height -lt 20 -or
                $null -eq $script:DwellBrandControl.Image) {throw 'The actual Manager header image was not visible.'}
            $script:NativeCheckResult=($VerifyWindowIcon.Invoke($script:Form))
        }
        $script:NativeCheckResult=($script:NativeCheckResult+"`nWindows startup check passed: task pages at four sizes, scan first, no TV commands.").Trim()
                } catch {$script:NativeCheckError=$_} finally {
                    # A failed layout check must not strand a test window.
                    $script:Busy=$false;$script:Form.Close()
                }
            })
        })
    }
    if ($Packaged) {[DwellMainForm]::RunMainWindow($script:Form)}
    else {[Windows.Forms.Application]::Run($script:Form)}
    if ($StartupCheck) {
        if ($null -ne $script:NativeCheckError) {throw $script:NativeCheckError}
        if (-not $script:NativeCheckResult) {throw 'The native check never ran through the real main window.'}
        Write-Output $script:NativeCheckResult
    }
} finally {[Windows.Forms.Application]::remove_ThreadException($script:UiExceptionHandler);$script:SearchTimer.Dispose();$script:TaskTimer.Dispose();$script:NetworkViewTimer.Stop();$script:NetworkViewTimer.Dispose();$script:StartupDiscoveryTimer.Dispose();$script:KeepOffTimer.Dispose();$script:ScrcpyTimer.Dispose();Stop-DwellOwnedScreenControls;$script:Tips.Dispose();$script:Form.Dispose();if($null -ne $script:DwellBrandBitmap){$script:DwellBrandBitmap.Dispose()};$script:DwellNavRegular.Dispose();$script:DwellNavBold.Dispose();foreach ($image in @($script:DwellIconCache.Values)+@($script:DwellFallbackIcons.Values)+@($script:DwellNavImages)) {$image.Dispose()}}

} finally {if ($ownsSourceMutex) {$sourceMutex.ReleaseMutex()};if ($null -ne $sourceMutex) {$sourceMutex.Dispose()}}
