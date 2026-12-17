# Native Windows Forms presentation; automatic checks log into Activity.
$script:Tips=New-Object Windows.Forms.ToolTip
$script:UiScale=1.0
$script:LastViewIdentity=$null;$script:ToolDialog=$null;$script:NextTidyPage=$null;$script:AppOptionsExpanded=$false
$script:TaskTitle='Ready';$script:StatusMessage='Choose a saved TV, then Connect.';$script:TaskOutcome='';$script:UIHadProblem=$false
$script:TaskWatch=New-Object Diagnostics.Stopwatch
$script:TaskTimer=New-Object Windows.Forms.Timer;$script:TaskTimer.Interval=1000
$script:SearchTimer=New-Object Windows.Forms.Timer;$script:SearchTimer.Interval=220
function Set-TidyTheme($Control) {
    if ([Windows.Forms.SystemInformation]::HighContrast) {
        $Control.ResetBackColor();$Control.ResetForeColor()
        if ($Control -is [Windows.Forms.Button]) {$Control.FlatStyle='System';$Control.UseVisualStyleBackColor=$true}
        foreach ($child in $Control.Controls) {Set-TidyTheme $child};return
    }
    $ink=[Drawing.Color]::FromArgb(31,45,65)
    if ($Control -is [Windows.Forms.TabPage] -or $Control -is [Windows.Forms.TableLayoutPanel]) {$Control.BackColor=[Drawing.Color]::White}
    if ($Control -is [Windows.Forms.Button]) {
        $Control.FlatStyle='Flat';$Control.FlatAppearance.BorderColor=[Drawing.Color]::FromArgb(205,215,229);$Control.FlatAppearance.BorderSize=1
        $Control.BackColor=[Drawing.Color]::White;$Control.ForeColor=$ink
    }
    if ($Control -is [Windows.Forms.ComboBox]) {$Control.FlatStyle='Flat';$Control.BackColor=[Drawing.Color]::White;$Control.ForeColor=$ink}
    if ($Control -is [Windows.Forms.TextBox]) {$Control.BackColor=[Drawing.Color]::White;$Control.ForeColor=$ink;$Control.BorderStyle='FixedSingle'}
    if ($Control -is [Windows.Forms.DataGridView]) {
        $Control.EnableHeadersVisualStyles=$false;$Control.BorderStyle='None';$Control.CellBorderStyle='SingleHorizontal';$Control.GridColor=[Drawing.Color]::FromArgb(231,236,243)
        $Control.ColumnHeadersBorderStyle='None';$Control.ColumnHeadersDefaultCellStyle.BackColor=[Drawing.Color]::FromArgb(239,244,250);$Control.ColumnHeadersDefaultCellStyle.ForeColor=$ink
        $Control.ColumnHeadersHeight=36;$Control.ColumnHeadersHeightSizeMode='DisableResizing'
        $Control.DefaultCellStyle.SelectionBackColor=[Drawing.Color]::FromArgb(219,234,254);$Control.DefaultCellStyle.SelectionForeColor=$ink
        $Control.AlternatingRowsDefaultCellStyle.BackColor=[Drawing.Color]::FromArgb(248,250,253)
        try {$Control.GetType().GetProperty('DoubleBuffered',[Reflection.BindingFlags]'Instance,NonPublic').SetValue($Control,$true,$null)} catch { }
    }
    foreach ($child in $Control.Controls) {Set-TidyTheme $child}
}
function Assert-TidyNavigation($Control,[object[]]$Pages) {
    if ($Pages.Count -ne 3 -or $Control.TabPages.Count -ne 3) {throw 'The main navigation needs exactly three pages.'}
    for ($i=0;$i -lt $Pages.Count;$i++) {
        if ($null -eq $Pages[$i] -or $Control.TabPages.IndexOf($Pages[$i]) -ne $i -or -not [object]::ReferenceEquals($Pages[$i].Parent,$Control)) {throw 'A main page is missing from its navigation position.'}
    }
    if ($Control.SelectedIndex -lt 0 -or $Control.SelectedIndex -ge $Pages.Count) {throw 'The main navigation has no valid selected page.'}
}
function Initialize-TidyNavigation($Control,[object[]]$Pages) {
    if ($Control.TabPages.Count -ne 0 -or $Pages.Count -ne 3) {throw 'Build the three main pages once on an empty navigation control.'}
    for ($i=0;$i -lt $Pages.Count;$i++) {
        if ($null -eq $Pages[$i] -or $null -ne $Pages[$i].Parent) {throw 'Build each main page before attaching it to navigation.'}
        for ($j=0;$j -lt $i;$j++) {if ([object]::ReferenceEquals($Pages[$i],$Pages[$j])) {throw 'A main navigation page was supplied twice.'}}
    }
    $Control.SuspendLayout()
    try {
        foreach ($page in $Pages) {$null=$Control.TabPages.Add($page)}
        # Text is set by each page constructor while detached. Do not rename attached pages.
        $Control.SelectedIndex=0
        Assert-TidyNavigation $Control $Pages
    } finally {$Control.ResumeLayout($true)}
}
function Select-TidyPage($Page) {
    if ($script:Busy) {
        if ($null -eq $script:ToolDialog -and $Page -in $script:MainPages) {$tabs.SelectedTab=$Page}
        return
    }
    if ($null -ne $script:ToolDialog) {
        $script:NextTidyPage=$Page;$script:ToolDialog.Close()
        return
    }
    while ($null -ne $Page) {
        if ($Page -in $script:MainPages) {$tabs.SelectedTab=$Page;return}
        $script:NextTidyPage=$null
        Show-TidyTool $Page
        $Page=$script:NextTidyPage
    }
}
function Show-TidyTool($Page) {
    if ($script:Busy -or $null -ne $script:ToolDialog) {return}
    $allowed=@($script:LauncherTab,$optionsTab,$script:AutoSetupTab,$script:HomeSetupTab,$script:SettingsTab,$script:AdBlockTab,$logTab,$script:WindowsSetupTab,$script:TvToolsTab)
    if ($Page -notin $allowed) {throw 'Unknown settings tool.'}
    if ($Page -eq $logTab) {Refresh-DiagnosticBox}
    if ($Page -eq $script:TvToolsTab) {Update-TvToolActions}
    $dialog=New-Object Windows.Forms.Form;$dialog.Text='Fire TV Tidy - '+$Page.Text;$dialog.Size=New-Object Drawing.Size(1000,700);$dialog.MinimumSize=New-Object Drawing.Size(700,520);$dialog.StartPosition='CenterParent';$dialog.Font=$script:Form.Font;$dialog.AutoScaleMode='Dpi';$dialog.ShowInTaskbar=$false
    if ($script:Packaged) {$dialog.Icon=$script:Form.Icon}
    $hostPanel=New-Object Windows.Forms.TableLayoutPanel;$hostPanel.Dock='Fill';$hostPanel.ColumnCount=1;$hostPanel.RowCount=2
    Add-PercentRow $hostPanel 100;Add-PixelRow $hostPanel 54;$dialog.Controls.Add($hostPanel)
    $content=New-Object Windows.Forms.Panel;$content.Dock='Fill';$hostPanel.Controls.Add($content,0,0)
    $children=@($Page.Controls);foreach ($child in $children) {$content.Controls.Add($child)}
    # The same task indicator and Stop control follow the active window.
    $hostPanel.Controls.Add($taskLayout,0,1);$script:ToolDialog=$dialog
    $dialog.Add_FormClosing({param($sender,$event) if ($script:Busy) {$event.Cancel=$true;$script:CancelRequested=$true;Write-TidyLog 'Stop requested. Wait for the current settings step before closing.'}})
    $dialog.Add_Shown({Fit-WindowToDesktop $script:ToolDialog})
    Set-TidyTheme $dialog
    try {$null=$dialog.ShowDialog($script:Form)}
    finally {
        foreach ($child in $children) {$Page.Controls.Add($child)}
        $layout.Controls.Add($taskLayout,0,5);$script:ToolDialog=$null;$dialog.Dispose()
    }
}
function Set-TidyToolbarHeight($Table,[ValidateRange(0,100)][int]$Row,[ValidateRange(1,300)][int]$Height) {
    if ($Row -ge $Table.RowStyles.Count) {throw 'The toolbar row is outside its layout.'}
    $style=$Table.RowStyles[$Row]
    if ($style.SizeType.ToString() -cne 'Absolute') {$style.SizeType='Absolute'}
    if ([Math]::Abs($style.Height-$Height) -gt 0.5) {$style.Height=$Height}
}
function Get-SelectedInventoryRow {
    if ($script:Grid.SelectedRows.Count) {return $script:Grid.SelectedRows[0].Tag};return $null
}
function Reset-DeviceViewScope($Identity,[switch]$InvalidateObservations) {
    $changed=($null -eq $script:LastViewIdentity -or $script:LastViewIdentity.Id -cne $Identity.Id -or $script:LastViewIdentity.Fingerprint -cne $Identity.Fingerprint)
    if ($changed -or $null -eq $script:Scan -or $InvalidateObservations) {
        Reset-AutoSetupView;$script:LastDnsRead=$null
        $script:Half.Checked=$false;$script:Dns.Checked=$false;$script:ProjectivyOn.Checked=$false;$script:ProjectivyOff.Checked=$false
        $script:SettingsRows=@();$script:SettingsGrid.Rows.Clear();Update-SettingChoices
        $script:HomeStatus.Text='Choose Home on or off, then Set Home. Projectivy controls its own startup options.'
        $script:DnsReport.Text='Use Check DNS / VPN to read the selected TV.'
        Clear-StartPreview
    }
    $script:LastViewIdentity=[pscustomobject]@{Id=$Identity.Id;Fingerprint=$Identity.Fingerprint}
}
function Update-AddressScope {
    if ($script:FindingEndpoints) {return}
    if ($null -eq $script:Scan) {Update-StartWorkspace;return}
    $typed=try {ConvertTo-NetworkTarget $script:Address.Text.Trim()} catch {''}
    if ($typed -ceq $script:Target) {return}
    $previous=$script:Scan.Identity;$script:Scan=$null;$script:Target=$null;Reset-MediaWatch
    $script:Rows=@();$retryRefused.Enabled=$false
    Reset-DeviceViewScope $previous
    $script:DeviceInfo.Text='TV address changed. Scan and preview before reviewing this address.'
    Show-Rows;Update-LauncherStatus;Update-AdBlockingStatus;Update-MaintenanceStatus;Update-AutoSetupStatus;Update-StartWorkspace;Update-UndoWorkspace
    Write-TidyLog 'The edited TV address needs a new connection and scan. Previous app selections were cleared; no TV command was sent.'
}
function Refresh-AfterDeviceChange($Identity,[string]$Context='Change') {
    # An old pre-change inventory cannot authorise more work after an interrupted refresh.
    $script:Scan=$null
    foreach ($row in $script:Rows) {$row.Checked=$false}
    Reset-DeviceViewScope $Identity
    Show-Rows
    if ($script:CancelRequested) {
        $script:DeviceInfo.Text=$Context+' refresh skipped after Stop. Keep the saved records; use Scan and preview before more changes.'
        Write-TidyLog $script:DeviceInfo.Text;return $false
    }
    try {
        $fresh=Get-DeviceScan
        if ($fresh.Identity.Id -cne $Identity.Id -or $fresh.Identity.Fingerprint -cne $Identity.Fingerprint) {throw 'The TV or firmware changed before the refresh finished.'}
        Show-Scan $fresh;return $true
    } catch {
        $script:Scan=$null;$script:UIHadProblem=$true
        $script:DeviceInfo.Text=$Context+' refresh did not finish. Keep the saved records; use Scan and preview before more changes.'
        Write-TidyLog ($script:DeviceInfo.Text+' '+$_.Exception.Message);return $false
    }
}
function Clear-StartPreview {
    $script:StartPreview.Text='No current preview. Scan and preview reads the TV, lists the proposed changes and leaves its apps and DNS alone.'
}
function Update-StartWorkspace {
    $scanned=($null -ne $script:Scan)
    $startApply.Visible=$scanned;$startApply.Enabled=($scanned -and -not $script:Busy)
    $startDns.Visible=$scanned;$startDns.Enabled=$startApply.Enabled
    $tvTools.Visible=$scanned;$tvTools.Enabled=$startApply.Enabled
    $network.Enabled=(-not $script:Busy)
    $status=if ($scanned) {('Scanned: {0}, API {1}. Review shows what will change.' -f $script:Scan.Identity.Model,$script:Scan.Identity.SDK)}
            elseif (-not $script:AdbPath) {'Open Setup to choose or download Android Platform Tools (ADB). Nothing is armed.'}
            elseif ($script:Address.Text.Trim()) {'TV address selected. Choose Scan and preview to read it.'}
            else {'Enter a TV address or use Find TVs. Nothing is armed.'}
    if ($script:MediaWatchOn) {$status+=' Media watch is on for this TV until disconnect or Stop watching.'}
    if ($script:UpgradeNotice) {$status+=[Environment]::NewLine+$script:UpgradeNotice}
    $script:StartState.Text=$status
}
function Show-AutomaticSetupPreview($Scan) {
    $script:StartPreview.Text=Get-AutomaticSetupPreview $Scan
    $script:StartPreview.SelectionStart=0
    $script:TaskOutcome='Read-only preview ready. No TV changes were sent.'
    Write-TidyLog $script:TaskOutcome
    Select-TidyPage $script:StartTab
}
function Review-ManualAutomaticSetup {
    $fresh=Get-ReviewedDeviceScan
    $text=Get-AutomaticSetupPreview $fresh
    $note=[Environment]::NewLine+[Environment]::NewLine+'Apply runs the reviewed setup once. Cancelling leaves the TV unchanged. It will not enable changes on future scans.'
    $confirmed=Confirm-Plan 'Review apps and DNS' ($text+$note) 'Apply apps and DNS'
    if ($confirmed -isnot [bool] -or -not $confirmed) {return}
    if ($script:CancelRequested) {return}
    $again=Get-ReviewedDeviceScan
    if ((Get-AutomaticSetupPreview $again) -cne $text) {throw 'The setup preview changed. Nothing was applied. Open Review apps and DNS again.'}
    Reset-MediaWatch
    $script:AutomaticSetup=$true
    try {Start-AutomaticSetupUI $again}
    finally {$script:AutomaticSetup=$false;Update-StartWorkspace}
}
function Start-AutomaticSetupUI($Scan) {
    try {Show-Scan (Invoke-AutomaticSetup $Scan $script:DataRoot $script:BackupRoot)}
    catch {$script:Scan=$null;foreach ($row in $script:Rows) {$row.Checked=$false};Show-Rows;$script:DeviceInfo.Text='Apps & DNS stopped. Read Activity or use Undo, then reconnect.';throw}
    Show-NetworkDnsStatus
}
function Toggle-TidyMediaWatch {
    if ($script:MediaWatchOn) {
        Reset-MediaWatch;Update-StartWorkspace
        Write-TidyLog 'Media watch stopped. No TV command was sent.'
        return
    }
    Run-Task {
        $fresh=Get-ReviewedDeviceScan;$names=@(Get-MediaWatchPackages $fresh)
        if (-not $names.Count) {throw 'No reviewed media apps can be watched on this TV.'}
        $rows=@($fresh.Rows | Where-Object Package -CIn $names | ForEach-Object {'• '+$_.Label+' ['+$_.Package+']'})
        $note=@('Watch these apps on '+$fresh.Identity.Model+'?','Every 90 seconds while this TV is selected, Tidy can turn one of these apps off if it returns. Each change goes to Undo.','This does not install apps or change DNS. It stops if you scan again, change TV, request Undo, or close Tidy.','')+$rows
        $yes=Confirm-Plan 'Watch these media apps?' ($note -join [Environment]::NewLine) 'Start media watch'
        if ($yes -isnot [bool] -or -not $yes -or $script:CancelRequested) {return}
        Assert-ExpectedDeviceIdentity $fresh.Identity
        $script:AutomaticWatchIdentity=$fresh.Identity;$script:AutomaticWatchPackages=$names;$script:MediaWatchOn=$true
        $script:TaskOutcome='Media watch enabled for this connected TV. No immediate changes were sent.'
        Write-TidyLog $script:TaskOutcome
    } 'Reviewing media watch'
}
function Show-TidyNotices {
    $root=Join-Path (Split-Path -Parent $PSScriptRoot) 'Licences'
    $text=@('Fire TV Tidy '+$script:AppVersion,'Windows executable using the built-in Windows PowerShell 5.1 and ADB.','The application does not require administrator rights. The exe is not signed.','')
    foreach ($notice in 'CleanYourTV-MIT.txt','TV-Detox-MIT.txt') {
        $text+=@($notice,(Get-Content -LiteralPath (Join-Path $root $notice) -Raw -Encoding UTF8),'')
    }
    $null=Confirm-Plan 'About Fire TV Tidy and licences' ($text -join [Environment]::NewLine) -ReadOnly
}
function Import-PrivateTidyApk {
    $picker=New-Object Windows.Forms.OpenFileDialog
    $picker.Title='Choose your supplied Projectivy or Fire TV Settings APK';$picker.Filter='APK files (*.apk)|*.apk'
    $owner=if ($null -ne $script:ToolDialog) {$script:ToolDialog} else {$script:Form}
    try {if ($picker.ShowDialog($owner) -ne 'OK') {return};$chosen=$picker.FileName}
    finally {$picker.Dispose()}
    Run-Task {
        $length=(Get-Item -LiteralPath $chosen).Length
        $definition=@(foreach ($id in 'projectivy','firetv-settings') {
            $item=Get-LauncherDefinition $id
            if ($item.Bytes -eq $length) {
                try {Assert-PinnedApk $chosen $id;$item} catch { }
            }
        })
        if ($definition.Count -ne 1) {throw 'This file is not one of the two exact supplied APKs. No file was imported or installed.'}
        $null=[IO.Directory]::CreateDirectory($script:UserApkRoot)
        $destination=Join-Path $script:UserApkRoot $definition[0].File
        if (-not (Test-Path -LiteralPath $destination -PathType Leaf)) {
            $temp=$destination+'.'+[Guid]::NewGuid().ToString('N')+'.tmp'
            try {[IO.File]::Copy($chosen,$temp,$false);Assert-PinnedApk $temp $definition[0].Id;[IO.File]::Move($temp,$destination)}
            finally {if ([IO.File]::Exists($temp)) {[IO.File]::Delete($temp)}}
        } else {Assert-PinnedApk $destination $definition[0].Id}
        $script:LauncherBundleRoot=$script:UserApkRoot
        $script:TaskOutcome=$definition[0].Label+' is ready on this PC. Nothing was installed on the TV.'
        Write-TidyLog $script:TaskOutcome
        if ($script:Scan) {Show-AutomaticSetupPreview $script:Scan}
    } 'Checking your private APK'
}
function Show-SelectedAppDetails {
    $row=Get-SelectedInventoryRow
    if ($null -eq $row) {$script:Details.Text=if ($null -eq $script:Scan) {'Scan the selected TV to load its apps.'} elseif ($script:Grid.Rows.Count) {'Select an app for details.'} else {'No matching apps. Try fewer words or choose All apps. Your existing ticks are unchanged.'};return}
    $version=if ($row.Version) {'  |  Version '+$row.Version} else {''}
    $script:Details.Text="$($row.Label)  |  $($row.StateLabel)  |  $($row.InstallType)$version`r`n$($row.Description)"
    $script:Tips.SetToolTip($script:Details,'Package: '+$row.Package+"`r`nSources: "+($row.Sources -join ', '))
}
function Update-InventoryActions {
    $available=($null -ne $script:Scan -and -not $script:Busy)
    $script:Half.Enabled=$available;$script:Dns.Enabled=($available -and $script:Scan.Identity.SDK -ge 28)
    if ($null -eq $script:Scan) {$script:ConnectionBadge.Text=if (@($script:Rows | Where-Object InstallType -ne 'Not scanned').Count) {'Scan required'} else {'Not connected'}}
    $selected=Get-SelectedInventoryRow
    $appSettings.Enabled=($available -and $null -ne $selected);$copyPackage.Enabled=(-not $script:Busy -and $null -ne $selected)
    $refreshScan.Enabled=$available
    Update-AppOptionsView
    $view=Get-InventoryViewScope ([string]$script:Filter.SelectedItem) $script:Search.Text
    $script:HideOff.Enabled=($available -and -not $view.RevealOff)
    $script:HideUnavailable.Enabled=($available -and -not $view.RevealUnavailable)
    $clearSearch.Enabled=(-not $script:Busy -and $script:Search.Text.Length -gt 0)
    $experimentalApps.Enabled=($available -and @(Get-ExperimentalPackageCandidates $script:Scan).Count -gt 0)
    $ticks=@($script:Rows | Where-Object { $_.Checked -and (Test-AppActionable $_ ([string]$script:ActionMode.SelectedItem)) }).Count
    $uninstall=([string]$script:ActionMode.SelectedItem -eq 'Uninstall user apps')
    $apply.Enabled=($available -and ($ticks -gt 0 -or (-not $uninstall -and ($script:Half.Checked -or $script:Dns.Checked))))
    $suggest.Enabled=($available -and -not $uninstall);$tickVisible.Enabled=$available;$completeReview.Enabled=$available
    $apply.Text=if ($uninstall) {'Review uninstall...'} else {'Review selected changes...'}
    if (-not [Windows.Forms.SystemInformation]::HighContrast) {
        $apply.BackColor=if ($uninstall) {[Drawing.Color]::FromArgb(171,44,51)} else {[Drawing.Color]::FromArgb(37,84,166)}
        $apply.ForeColor=[Drawing.Color]::White
    }
}
function Queue-InventorySearch {
    $script:SearchTimer.Stop()
    if (-not $script:Busy) {$script:SearchTimer.Start()}
}
function Update-TaskIndicator {
    $message=$script:StatusMessage
    if ($script:UIHadProblem -and -not $script:Busy) {$message='Stopped. Open Activity for details.'}
    elseif ($script:Busy) {
        $elapsed=$script:TaskWatch.Elapsed
        $message+=' ('+$elapsed.ToString('mm\:ss')+')'
    }
    if ($message.Length -gt 180 -or $message -match '[\r\n]') {$message=$script:TaskTitle+' - read Activity for details.'}
    $script:TaskStatus.Text=$message;$script:Tips.SetToolTip($script:TaskStatus,$message)
    $script:TaskStatus.ForeColor=if ([Windows.Forms.SystemInformation]::HighContrast) {[Drawing.SystemColors]::ControlText} elseif ($script:UIHadProblem) {[Drawing.Color]::FromArgb(155,35,44)} else {[Drawing.Color]::FromArgb(49,66,89)}
}
function Set-TaskIndicator([bool]$Busy) {
    $script:SearchTimer.Stop();$script:TaskProgress.Visible=$Busy;$script:Stop.Visible=$Busy
    $taskLayout.ColumnStyles[3].Width=if ($Busy) {125*$script:UiScale} else {0}
    $taskLayout.ColumnStyles[0].Width=if ($Busy) {104*$script:UiScale} else {12*$script:UiScale}
    if ($Busy) {$script:TaskWatch.Restart();$script:TaskProgress.Style='Marquee';$script:TaskProgress.MarqueeAnimationSpeed=28;$script:TaskTimer.Start()}
    else {$script:TaskTimer.Stop();$script:TaskWatch.Stop();$script:TaskProgress.Style='Blocks'}
    Update-TaskIndicator
}

# Three primary pages. Setup, Activity, DNS and seldom-used tools are opened in context.
$script:StartTab=New-Object Windows.Forms.TabPage('Start')
$tabs.Alignment='Top';$tabs.SizeMode='Normal';$tabs.Padding=New-Object Drawing.Point(15,8);$tabs.DrawMode='Normal';$tabs.Margin='12,0,12,0'
$tabs.AccessibleName='Fire TV Tidy pages'
$script:MainPages=@($script:StartTab,$appsTab,$undoTab)
Initialize-TidyNavigation $tabs $script:MainPages
$startLayout=New-Object Windows.Forms.TableLayoutPanel
$startLayout.Dock='Fill';$startLayout.AutoScroll=$true;$startLayout.Padding='18,12,18,8';$startLayout.ColumnCount=1;$startLayout.RowCount=7
Add-PixelRow $startLayout 50;Add-PixelRow $startLayout 50;Add-PixelRow $startLayout 53;Add-PixelRow $startLayout 72;Add-PixelRow $startLayout 32;Add-PercentRow $startLayout 100;Add-PixelRow $startLayout 39
$script:StartTab.Controls.Add($startLayout)
$startTitle=New-Text 'Preview before you change anything'
$startTitle.Font=New-Object Drawing.Font('Segoe UI',21,[Drawing.FontStyle]::Bold);$startTitle.Margin='4,4,4,0'
$startLayout.Controls.Add($startTitle,0,0)
$startIntro=New-Text 'Choose your TV, then scan. You can check the proposed apps and DNS changes before deciding whether to apply them.'
$startIntro.Dock='Fill';$startIntro.AutoSize=$false;$startIntro.Margin='5,6,8,0';$startLayout.Controls.Add($startIntro,0,1)
$startActions=New-Flow;$startActions.WrapContents=$true
$network.Text='Scan and preview';$network.Width=178;$network.AccessibleName='Scan and preview the selected TV without changing it';$network.TabIndex=0
$startApply=New-Button 'Review apps & DNS...' 182;$startApply.UseMnemonic=$false;$startApply.AccessibleName='Review the apps and DNS changes before applying';$startApply.TabIndex=1
$startApply.Add_Click({Run-Task {Review-ManualAutomaticSetup} 'Reviewing apps & DNS'})
$startDns=New-Button 'Ad blocking...' 137;$startDns.AccessibleName='Read or review ad blocking and DNS'
$tvTools=New-Button 'TV tools...' 114;$tvTools.AccessibleName='Open advanced tools for this TV'
$startApply.Visible=$false;$startDns.Visible=$false;$tvTools.Visible=$false
$startDns.Add_Click({Select-TidyPage $script:AdBlockTab})
$tvTools.Add_Click({Select-TidyPage $script:TvToolsTab})
$startActions.Controls.AddRange(@($network,$startApply,$startDns,$tvTools));$startLayout.Controls.Add($startActions,0,2)
$script:StartState=New-Text ''; $script:StartState.Dock='Fill';$script:StartState.AutoSize=$false;$script:StartState.Margin='5,6,6,0';$startLayout.Controls.Add($script:StartState,0,3)
$previewHeading=New-Text 'Proposed changes on this TV';$previewHeading.Font=New-Object Drawing.Font('Segoe UI',11,[Drawing.FontStyle]::Bold)
$previewHeading.Margin='5,2,4,0';$startLayout.Controls.Add($previewHeading,0,4)
$script:StartPreview=New-Reader; $script:StartPreview.AccessibleName='Read-only apps and DNS setup preview';$script:StartPreview.TabIndex=2
$script:StartPreview.MinimumSize=New-Object Drawing.Size(235,96);$script:StartPreview.Margin='4,0,6,3';$startLayout.Controls.Add($script:StartPreview,0,5)
$shortcuts=New-Text 'F5: scan    Ctrl+F: find an app    Ctrl+K: find a tool'
$shortcuts.Dock='Fill';$shortcuts.AutoSize=$false;$shortcuts.Margin='4,6,6,0';$startLayout.Controls.Add($shortcuts,0,6)
Clear-StartPreview

# Shorter connection area with the ADB path available on demand.
$script:Form.BackColor=[Drawing.Color]::FromArgb(239,244,250);$script:Form.ForeColor=[Drawing.Color]::FromArgb(31,45,65)
$heading.Text='Fire TV Tidy';$heading.Margin='12,9,24,0'
$headingBar.Controls.Remove($script:ProjectivyShortcut)
$script:ConnectionBadge=New-Text 'Offline catalogue';$script:ConnectionBadge.Font=New-Object Drawing.Font($script:Form.Font,[Drawing.FontStyle]::Bold);$script:ConnectionBadge.Margin='22,19,4,0';$headingBar.Controls.Add($script:ConnectionBadge)
$connection.Controls.Clear();$connection.Controls.Add((New-Text 'TV IP:'));$script:Address.Width=175
$refreshScan=New-Button 'Refresh scan' 125
$layout.Controls.Clear();$layout.RowStyles.Clear();$layout.RowCount=6
Add-PixelRow $layout 60;Add-PixelRow $layout 48;Add-PixelRow $layout 0;Add-PixelRow $layout 62;Add-PercentRow $layout 100;Add-PixelRow $layout 54
$layout.Controls.Add($headingBar,0,0);$layout.Controls.Add($connection,0,1);$layout.Controls.Add($adbbar,0,2);$layout.Controls.Add($script:DeviceInfo,0,3);$layout.Controls.Add($tabs,0,4)
$script:DeviceInfo.Margin='16,4,16,4'

# Stop and the latest stage remain visible from every page.
$actions.Controls.Remove($script:Stop);$actions.Controls.Add($receiptFolder)
$taskLayout=New-Object Windows.Forms.TableLayoutPanel;$taskLayout.Dock='Fill';$taskLayout.ColumnCount=3;$taskLayout.RowCount=1;$taskLayout.Margin='10,0,10,4'
$null=$taskLayout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Absolute,12)))
$null=$taskLayout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Percent,100)))
$null=$taskLayout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Absolute,185)))
$script:TaskProgress=New-Object Windows.Forms.ProgressBar;$script:TaskProgress.Dock='Fill';$script:TaskProgress.Margin='7,17,7,15';$script:TaskProgress.Visible=$false
$script:TaskStatus=New-Text 'Connect and scan your TV.';$script:TaskStatus.Dock='Fill';$script:TaskStatus.AutoSize=$false;$script:TaskStatus.AutoEllipsis=$true;$script:TaskStatus.TextAlign='MiddleLeft';$script:TaskStatus.Margin='4,2,8,2'
$script:Stop.Anchor='Right';$script:Stop.Margin='4,9,8,6'
$taskLayout.Controls.Add($script:TaskProgress,0,0);$taskLayout.Controls.Add($script:TaskStatus,1,0);$taskLayout.Controls.Add($script:Stop,2,0);$layout.Controls.Add($taskLayout,0,5)

$script:Search.Width=200;$script:Filter.Width=160;$suggest.Width=150;$clear.Width=92;$tickVisible.Width=100
$script:ActionMode.Width=180;$script:SortApps.Width=180;$featureChoices.Width=150;$completeReview.Width=155
$script:Filter.Items.Insert(4,'Off / hidden');$script:Filter.Items.Insert(5,'Refused on this TV')
$clearSearch=New-Button 'Clear' 70;$clearSearch.AccessibleName='Clear app search';$script:Tips.SetToolTip($clearSearch,'Clear the search (Esc). Ticked apps stay ticked.')
$script:HideOff=New-Object Windows.Forms.CheckBox;$script:HideOff.Text='Hide disabled / hidden';$script:HideOff.AutoSize=$true;$script:HideOff.Checked=$true;$script:HideOff.Margin='7,9,8,4'
$script:HideUnavailable=New-Object Windows.Forms.CheckBox;$script:HideUnavailable.Text='Hide unavailable';$script:HideUnavailable.AutoSize=$true;$script:HideUnavailable.Checked=$true;$script:HideUnavailable.Margin='7,9,8,4'
$showAllApps=New-Button 'Show all' 85
$filters.Controls.AddRange(@($clearSearch,$script:HideOff,$script:HideUnavailable,$showAllApps))
$script:ControlsWhileBusy.Add($script:HideOff);$script:ControlsWhileBusy.Add($script:HideUnavailable)
$script:Tips.SetToolTip($script:HideUnavailable,'Hide protected, unreviewed and refused apps for cleanup. In uninstall mode, hide apps that cannot be uninstalled. Show all reveals the complete inventory.')
$script:HideOff.Add_CheckedChanged({Show-Rows});$script:HideUnavailable.Add_CheckedChanged({Show-Rows})
$showAllApps.Add_Click({$script:HideOff.Checked=$false;$script:HideUnavailable.Checked=$false;$script:Search.Text='';$script:Filter.SelectedItem='All apps';Show-Rows})
$appLayout.RowStyles[3].Height=132
$appLayout.Controls.Remove($script:Details)
$detailLayout=New-Object Windows.Forms.TableLayoutPanel;$detailLayout.Dock='Fill';$detailLayout.RowCount=2;$detailLayout.ColumnCount=1
Add-PercentRow $detailLayout 100;Add-PixelRow $detailLayout 42;$detailLayout.Controls.Add($script:Details,0,0)
$detailButtons=New-Flow;$appSettings=New-Button 'Open app settings on TV' 215;$copyPackage=New-Button 'Copy package' 135;$showTicked=New-Button 'Show ticked' 125
$detailButtons.Controls.AddRange(@($appSettings,$copyPackage,$showTicked));$detailLayout.Controls.Add($detailButtons,0,1);$appLayout.Controls.Add($detailLayout,0,3)
$script:Tips.SetToolTip($appSettings,'Open the selected app on the TV settings screen. Review Clear Cache there if needed. Clear Data deletes saved app information.')
$script:Tips.SetToolTip($verifyRecord,'Checking a saved settings record opens Settings on the TV. Pause playback and leave the remote idle during that check.')
$script:Tips.SetToolTip($refreshScan,'Refresh the app list and keep eligible selections for this TV.')
$script:Tips.SetToolTip($script:Search,'Each word can match the app name, package, category, state or description. All states are shown while searching. Ctrl+F to focus, Esc to clear.')
$script:Grid.RowTemplate.Height=34;$script:Grid.Columns['Decision'].HeaderText='Suggestion'
foreach ($column in $script:Grid.Columns) {$column.SortMode='NotSortable'}

# Advanced manual settings stay available; suggested setup is the main path.
$manual.Text='Optional animation and DNS choices. Use Settings for privacy preferences and Ad blocking for DNS status.'

$refreshScan.Add_Click({Run-Task {
    $fresh=Get-ReviewedDeviceScan;Copy-EligibleSelection $script:Scan $fresh ([string]$script:ActionMode.SelectedItem);Show-Scan $fresh
    Write-TidyLog 'App list refreshed. Eligible selections kept.'
} 'Refreshing TV apps'})
$appSettings.Add_Click({$row=Get-SelectedInventoryRow;if ($null -ne $row) {$name=$row.Package;Run-Task {Assert-CurrentScan;Open-InstalledAppSettings $script:Scan $name} 'Opening app settings'}})
$copyPackage.Add_Click({$row=Get-SelectedInventoryRow;if ($null -ne $row) {[Windows.Forms.Clipboard]::SetText($row.Package);Write-TidyLog ('Copied package: '+$row.Package)}})
$showTicked.Add_Click({$script:Search.Text='';$script:Filter.SelectedItem='Ticked only';Show-Rows})
$clearSearch.Add_Click({$script:Search.Text='';Show-Rows;$null=$script:Search.Focus()})
$script:Half.Add_CheckedChanged({Update-InventoryActions});$script:Dns.Add_CheckedChanged({Update-InventoryActions})
$script:SearchTimer.Add_Tick({$script:SearchTimer.Stop();if (-not $script:Busy) {Show-Rows}})
$script:Address.Add_TextChanged({Update-AddressScope})
$script:TaskTimer.Add_Tick({Update-TaskIndicator})
$script:Form.KeyPreview=$true
$script:Form.Add_KeyDown({param($sender,$event)
    if ($script:Busy) {return}
    if ($event.Control -and $event.KeyCode -eq 'F') {Select-TidyPage $appsTab;$script:Search.Focus();$script:Search.SelectAll();$event.SuppressKeyPress=$true}
    elseif ($event.Control -and $event.KeyCode -eq 'K') {Show-TidyToolFinder;$event.SuppressKeyPress=$true}
    elseif ($event.KeyCode -eq 'Escape' -and $script:Search.Focused) {$script:Search.Text='';$event.SuppressKeyPress=$true}
    elseif ($event.KeyCode -eq 'F5' -or ($event.KeyCode -eq 'Enter' -and $script:Address.Focused)) {Connect-SelectedTV -PreviewSetup;$event.SuppressKeyPress=$true}
})

# Fixed construction-time row heights. Never resize rows from a SizeChanged/Layout event.
foreach ($spec in @(
    @($layout,1,88),@($appLayout,0,88),@($appLayout,1,88),@($appLayout,5,48),
    @($homeLayout,1,90),@($homeLayout,3,88),@($settingsLayout,1,48),@($settingsLayout,3,88),
    @($launcherLayout,0,50),@($launcherLayout,1,48),@($launcherLayout,2,88),
    @($setupLayout,1,88),@($setupLayout,5,88),@($adLayout,1,132),@($undoLayout,2,88),@($activityLayout,1,48)
)) {Set-TidyToolbarHeight $spec[0] $spec[1] $spec[2]}
$script:Form.Add_Shown({
    $graphics=$script:Form.CreateGraphics();try {$script:UiScale=$graphics.DpiX/96.0} finally {$graphics.Dispose()}
    Write-StartupStage 'Window Shown completed'
})
Write-StartupStage 'Applying window theme'
Set-TidyTheme $script:Form

Write-StartupStage 'Interface construction complete'


# Keep the frequent actions visible; specialised tools are available on demand.
function Get-TidyDestinations {
    # Destinations may display/read state. Never place changing commands in this list.
    [pscustomobject]@{Name='Start and TV addresses';Keywords='scan preview connect find network wifi';Page=$script:StartTab;Focus=$script:Address}
    [pscustomobject]@{Name='Setup on this PC';Keywords='adb platform tools windows start menu search icon pin shortcut import apk licences';Page=$script:WindowsSetupTab;Focus=$null}
    [pscustomobject]@{Name='TV tools';Keywords='screen control scrcpy restart reboot media watch fire tv settings advanced';Page=$script:TvToolsTab;Focus=$null}
    [pscustomobject]@{Name='Apps';Keywords='search package inventory installed uninstall suggestion disable app';Page=$appsTab;Focus=$script:Search}
    [pscustomobject]@{Name='Ad blocking';Keywords='dns vpn filter provider local adguard controld recovery private';Page=$script:AdBlockTab;Focus=$null}
    [pscustomobject]@{Name='Undo';Keywords='restore rollback recover record history';Page=$undoTab;Focus=$null}
    [pscustomobject]@{Name='Activity';Keywords='logs log diagnostic error status';Page=$logTab;Focus=$null}
    [pscustomobject]@{Name='Projectivy and Home';Keywords='launcher default startup home projectivity';Page=$script:HomeSetupTab;Focus=$null}
    [pscustomobject]@{Name='System settings';Keywords='android fire os privacy telemetry updates';Page=$script:AutoSetupTab;Focus=$null}
    [pscustomobject]@{Name='App maintenance';Keywords='storage cache installed space apps';Page=$script:SettingsTab;Focus=$null}
    [pscustomobject]@{Name='Advanced launchers';Keywords='launcher projectivy home import';
        Page=$script:LauncherTab;Focus=$null}
    [pscustomobject]@{Name='Advanced DNS and animation';Keywords='animation scale network dns optional';
        Page=$optionsTab;Focus=$null}
}
function Update-ToolFinderList($List,[string]$Query) {
    $terms=@(Get-TidySearchTerms $Query)
    $List.BeginUpdate()
    try {
        $List.Items.Clear()
        foreach ($item in $List.Tag.Destinations) {
            if (Test-TidySearchTerms ($item.Name+' '+$item.Keywords) $terms) {$null=$List.Items.Add($item)}
        }
        if ($List.Items.Count) {$List.SelectedIndex=0}
        $List.Tag.Open.Enabled=($List.Items.Count -gt 0)
        $List.Tag.Status.Text=if ($List.Items.Count) {"$($List.Items.Count) destinations. Enter opens the selected one."} else {'No destinations match. Try fewer words.'}
    } finally {$List.EndUpdate()}
}
function Show-TidyToolFinder {
    if ($script:Busy -or $null -ne $script:ToolDialog) {return}
    $picker=New-Object Windows.Forms.Form
    $picker.Text='Find a page or tool';$picker.Size=New-Object Drawing.Size(560,435);$picker.MinimumSize=New-Object Drawing.Size(410,340)
    $picker.StartPosition='CenterParent';$picker.Font=$script:Form.Font;$picker.AutoScaleMode='Dpi';$picker.ShowInTaskbar=$false
    if ($script:Packaged) {$picker.Icon=$script:Form.Icon}
    $panel=New-Object Windows.Forms.TableLayoutPanel;$panel.Dock='Fill';$panel.ColumnCount=1;$panel.RowCount=5;$panel.Padding='12,10,12,6'
    Add-PixelRow $panel 31;Add-PixelRow $panel 42;Add-PercentRow $panel 100;Add-PixelRow $panel 30;Add-PixelRow $panel 48
    $picker.Controls.Add($panel)
    $panel.Controls.Add((New-Text 'Search for a place in Tidy. Opening it never applies changes.'),0,0)
    $query=New-Object Windows.Forms.TextBox;$query.Dock='Top';$query.MaxLength=100;$query.TabIndex=0;$query.AccessibleName='Find a Tidy page or tool'
    $results=New-Object Windows.Forms.ListBox;$results.Dock='Fill';$results.IntegralHeight=$false;$results.TabIndex=1
    $results.DisplayMember='Name';$results.AccessibleName='Matching destinations'
    $status=New-Text ''; $status.Margin='2,4,2,2'
    $open=New-Object Windows.Forms.Button;$open.Text='Open';$open.Width=105;$open.Height=33;$open.DialogResult='OK'
    $cancel=New-Object Windows.Forms.Button;$cancel.Text='Cancel';$cancel.Width=105;$cancel.Height=33;$cancel.DialogResult='Cancel'
    $buttons=New-Flow;$buttons.TabIndex=2;$buttons.Controls.AddRange(@($open,$cancel))
    $panel.Controls.Add($query,0,1);$panel.Controls.Add($results,0,2);$panel.Controls.Add($status,0,3);$panel.Controls.Add($buttons,0,4)
    $picker.AcceptButton=$open;$picker.CancelButton=$cancel;$picker.ActiveControl=$query
    $results.Tag=[pscustomobject]@{Destinations=@(Get-TidyDestinations);Open=$open;Status=$status}
    $query.Tag=$results
    $query.Add_TextChanged({param($sender,$event) Update-ToolFinderList $sender.Tag $sender.Text})
    $query.Add_KeyDown({param($sender,$event) if ($event.KeyCode -eq 'Down' -and $sender.Tag.Items.Count) {$null=$sender.Tag.Focus();$event.SuppressKeyPress=$true}})
    $results.Add_DoubleClick({param($sender,$event) if ($null -ne $sender.SelectedItem) {$sender.FindForm().DialogResult='OK'}})
    $picker.Add_Shown({param($sender,$event) Fit-WindowToDesktop $sender})
    Set-TidyTheme $picker;Update-ToolFinderList $results ''
    $chosen=$null
    try {if ($picker.ShowDialog($script:Form) -eq 'OK') {$chosen=$results.SelectedItem}}
    finally {$picker.Dispose()}
    if ($null -ne $chosen) {Select-TidyPage $chosen.Page;if ($null -ne $chosen.Focus) {$null=$chosen.Focus.Focus()}}
}
function New-TidyMenuItem([string]$Text,[scriptblock]$Action,$Target=$null,[bool]$NeedsScan=$false) {
    $item=New-Object Windows.Forms.ToolStripMenuItem($Text)
    $item.Tag=[pscustomobject]@{Action=$Action;Target=$Target;NeedsScan=$NeedsScan}
    $item.Add_Click({param($sender,$event) if (-not $script:Busy) {try {& $sender.Tag.Action} catch {Write-TidyLog ('Error location: '+$_.InvocationInfo.PositionMessage);Show-Problem $_.Exception.Message}}})
    return $item
}
function Set-TidyActionMenu($Button,[object[]]$Items) {
    $menu=New-Object Windows.Forms.ContextMenuStrip
    foreach ($item in $Items) {if ($null -eq $item) {$null=$menu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))} else {$null=$menu.Items.Add($item)}}
    $menu.Add_Opening({param($sender,$event)
        foreach ($item in $sender.Items) {
            if ($null -eq $item.Tag) {continue}
            $item.Enabled=(-not $script:Busy -and (-not $item.Tag.NeedsScan -or $null -ne $script:Scan) -and ($null -eq $item.Tag.Target -or $item.Tag.Target.Enabled))
        }
    })
    $Button.ContextMenuStrip=$menu
    $Button.Add_Click({param($sender,$event) $sender.ContextMenuStrip.Show($sender,(New-Object Drawing.Point(0,$sender.Height)))})
}
function Set-PrimaryAction($Button) {
    if ([Windows.Forms.SystemInformation]::HighContrast) {return}
    $Button.BackColor=[Drawing.Color]::FromArgb(35,82,155);$Button.ForeColor=[Drawing.Color]::White
    $Button.FlatAppearance.BorderColor=$Button.BackColor
}

# Keep PC setup in one place. Finding a tool still only navigates.
function Request-StartMenuShortcut([ValidateSet('Add','Remove')][string]$Action) {
    if ($null -eq $script:ManageStartMenu) {Show-Problem 'Open FireTV-Tidy.exe to manage its Windows Start shortcut.';return}
    try {
        $description=$script:ManageStartMenu.Invoke('Describe')
        $heading=if ($Action -eq 'Add') {'Add Fire TV Tidy to Windows Start'} else {'Remove the Fire TV Tidy Start shortcut'}
        $effect=if ($Action -eq 'Add') {'Copies or updates this version in your local app folder and adds an entry named Fire TV Tidy, just for this Windows account. You can still run your downloaded copy. This does not change your TV, settings or Windows security.'}
                else {'Removes only the shortcut created by this app for this Windows account. The app copy, your download, settings and Undo records stay.'}
        $verb=if ($Action -eq 'Add') {'Add to Windows Start'} else {'Remove shortcut'}
        $yes=Confirm-Plan $heading ($effect+[Environment]::NewLine+[Environment]::NewLine+$description) $verb
        if ($yes -isnot [bool] -or -not $yes) {return}
        $result=$script:ManageStartMenu.Invoke($Action)
        $script:SetupStartNote.Text=$result
        Write-TidyLog $result
    } catch {$script:SetupStartNote.Text=$_.Exception.GetBaseException().Message;Show-Problem $script:SetupStartNote.Text}
}
function Update-TvToolActions {
    $hasTV=($null -ne $script:Scan -and -not $script:Busy)
    foreach ($button in $script:TvToolActions) {$button.Enabled=$hasTV}
    $script:TvToolTip.Text=if ($hasTV) {'These actions apply only to the selected TV. Opening this page changes nothing.'}
         else {'Scan and preview a TV first. These tools need a current device.'}
}
$script:WindowsSetupTab=New-Object Windows.Forms.TabPage('Setup on this PC')
$pc=New-Object Windows.Forms.TableLayoutPanel;$pc.Dock='Fill';$pc.AutoScroll=$true;$pc.ColumnCount=1;$pc.RowCount=7;$pc.Padding='15,12,15,8'
Add-PixelRow $pc 44;Add-PixelRow $pc 51;Add-PixelRow $pc 42;Add-PixelRow $pc 51;Add-PixelRow $pc 44;Add-PixelRow $pc 52;Add-PercentRow $pc 100
$script:WindowsSetupTab.Controls.Add($pc)
$pc.Controls.Add((New-Text 'Android Platform Tools (ADB) are needed only to scan or manage a TV.'),0,0)
$pcTools=New-Flow;$pcTools.Controls.AddRange(@($chooseAdb,$getAdb));$pc.Controls.Add($pcTools,0,1)
$getAdb.Text='Download ADB...';$getAdb.Width=140
$adbbar.Controls.Remove($script:AdbLabel)
$script:AdbLabel.Dock='Fill';$script:AdbLabel.Width=560;$pc.Controls.Add($script:AdbLabel,0,2)
$script:SetupStartNote=New-Text 'Windows Start menu: optional. Tidy runs from the download without an installation.'
$script:SetupStartNote.Dock='Fill';$script:SetupStartNote.AutoSize=$false;$pc.Controls.Add($script:SetupStartNote,0,3)
$startButtons=New-Flow;$addEntry=New-Button 'Add to Start menu...' 170;$removeEntry=New-Button 'Remove Start shortcut...' 191
$addEntry.Add_Click({Request-StartMenuShortcut Add});$removeEntry.Add_Click({Request-StartMenuShortcut Remove})
$startButtons.Controls.AddRange(@($addEntry,$removeEntry));$pc.Controls.Add($startButtons,0,4)
$pcExtra=New-Flow;$importPrivate=New-Button 'Import private APK...' 175;$about=New-Button 'About and licences...' 175
$importPrivate.Add_Click({Import-PrivateTidyApk});$about.Add_Click({Show-TidyNotices})
$pcExtra.Controls.AddRange(@($importPrivate,$about));$pc.Controls.Add($pcExtra,0,5)

$script:TvToolsTab=New-Object Windows.Forms.TabPage('TV tools')
$toolsLayout=New-Object Windows.Forms.TableLayoutPanel;$toolsLayout.Dock='Fill';$toolsLayout.AutoScroll=$true;$toolsLayout.RowCount=5;$toolsLayout.ColumnCount=1;$toolsLayout.Padding='14,12,14,10'
Add-PixelRow $toolsLayout 45;Add-PixelRow $toolsLayout 52;Add-PixelRow $toolsLayout 52;Add-PixelRow $toolsLayout 0;Add-PercentRow $toolsLayout 100
$script:TvToolsTab.Controls.Add($toolsLayout)
$script:TvToolTip=New-Text '';$script:TvToolTip.Dock='Fill';$script:TvToolTip.AutoSize=$false;$toolsLayout.Controls.Add($script:TvToolTip,0,0)
$tvPrimary=New-Flow;$homeTool=New-Button 'Projectivy and Home...' 185;$systemTool=New-Button 'System settings...' 160;$appMaintenance=New-Button 'App maintenance...' 170
$homeTool.Add_Click({Select-TidyPage $script:HomeSetupTab});$systemTool.Add_Click({Select-TidyPage $script:AutoSetupTab});$appMaintenance.Add_Click({Select-TidyPage $script:SettingsTab})
$tvPrimary.Controls.AddRange(@($homeTool,$systemTool,$appMaintenance));$toolsLayout.Controls.Add($tvPrimary,0,1)
$advancedToggle=New-Button 'Show advanced actions' 185;$toggleRow=New-Flow;$toggleRow.Controls.Add($advancedToggle);$toolsLayout.Controls.Add($toggleRow,0,2)
$advanced=New-Flow
$screenTool=New-Button 'Screen controls...' 145;$restartTool=New-Button 'Restart TV...' 116;$mediaTool=New-Button 'Media app watch...' 146
$legacyTool=New-Button 'Advanced launchers...' 176;$networkTool=New-Button 'DNS and animation...' 170
$screenTool.Add_Click({Run-Task {Start-TvScreenControls} 'Opening TV screen controls'})
$restartTool.Add_Click({Request-TVRestart});$mediaTool.Add_Click({Toggle-TidyMediaWatch})
$legacyTool.Add_Click({Select-TidyPage $script:LauncherTab});$networkTool.Add_Click({Select-TidyPage $optionsTab})
$advanced.Controls.AddRange(@($screenTool,$restartTool,$mediaTool,$legacyTool,$networkTool));$toolsLayout.Controls.Add($advanced,0,3)
$advanced.Visible=$false;$advanced.AccessibleName='Advanced TV actions'
$advancedToggle.Tag=[pscustomobject]@{Panel=$advanced;Layout=$toolsLayout}
$advancedToggle.Add_Click({param($sender,$event)
    $pane=$sender.Tag.Panel
    $show=(-not $pane.Visible);$pane.Visible=$show
    $sender.Tag.Layout.RowStyles[3].Height=$(if ($show) {90*$script:UiScale} else {0})
    $sender.Text=if ($show) {'Hide advanced actions'} else {'Show advanced actions'}
})
$script:TvToolActions=@($homeTool,$systemTool,$appMaintenance,$screenTool,$restartTool,$mediaTool,$legacyTool,$networkTool,$advancedToggle)

$connection.Controls.Clear();$connection.WrapContents=$false
$script:Address.Width=200
$setupButton=New-Button 'Setup...' 100;$setupButton.AccessibleName='Open PC setup and optional Windows Start menu entry';$setupButton.TabIndex=2
$setupButton.Add_Click({Select-TidyPage $script:WindowsSetupTab})
$findTVs.Width=95
$script:Address.AccessibleName='TV IPv4 address or saved TV';$script:Address.TabIndex=0
$findTVs.AccessibleName='Find local TV addresses without connecting';$findTVs.TabIndex=1
$script:Tips.SetToolTip($script:Address,'Only addresses verified by a scan are remembered.')
$connection.Controls.AddRange(@((New-Text 'TV address'),$script:Address,$findTVs,$setupButton))
Set-TidyToolbarHeight $layout 1 50
$script:DeviceInfo.AutoEllipsis=$true

# Search and visibility occupy one row; selection and ordering occupy the next.
$filters.Controls.Clear();$filters.WrapContents=$false
$filters.Controls.Add((New-Text 'Find app'));$script:Search.Width=216;$script:Search.MaxLength=180;$script:Search.AccessibleName='Search apps by name, package, state or description';$script:Filter.Width=164;$script:Filter.AccessibleName='App list view'
$script:HideOff.Text='Hide disabled';$script:HideUnavailable.Text='Hide unavailable'
$appOptions=New-Button 'App options...' 136;$appOptions.AccessibleName='Show or hide additional app options'
$filters.Controls.AddRange(@($script:Search,$clearSearch,$script:Filter,$appOptions))
$modeBar.Controls.Clear();$modeBar.WrapContents=$true
function Update-AppOptionsView {
    $uninstall=([string]$script:ActionMode.SelectedItem -eq 'Uninstall user apps')
    $expanded=($script:AppOptionsExpanded -or $uninstall)
    $modeBar.Visible=$expanded
    $appLayout.RowStyles[1].Height=$(if ($expanded) {88*$script:UiScale} else {0})
    $appOptions.Enabled=(-not $script:Busy -and -not $uninstall)
    $appOptions.Text=if ($uninstall) {'Uninstall mode'} elseif ($expanded) {'Hide options'} else {'App options...'}
}
$appOptions.Add_Click({$script:AppOptionsExpanded=(-not $script:AppOptionsExpanded);Update-AppOptionsView})
$modeBar.Visible=$false
$script:ActionMode.Width=170;$script:SortApps.Width=175
$suggest.Text='Add suggested';$suggest.Width=147;$clear.Text='Clear ticks';$clear.Width=100
$script:Tips.SetToolTip($suggest,'Add all eligible suggestions for this TV to your ticks, including outside this view. Existing ticks stay. No TV changes yet.')
$appMenu=New-Button 'More app actions' 165
$modeBar.Controls.AddRange(@($script:ActionMode,(New-Text 'Sort'),$script:SortApps,$script:HideOff,$script:HideUnavailable,$appMenu))
Set-TidyActionMenu $appMenu @(
    (New-TidyMenuItem 'Other disable methods...' {Start-ExperimentalPackageTrial} $null $true),
    (New-TidyMenuItem 'Feature choices...' {Show-FeatureChoices} $featureChoices $true),
    (New-TidyMenuItem 'Requested apps...' {Show-RequestedApps} $completeReview $true),
    $null,
    (New-TidyMenuItem 'Show selected apps' {$script:Search.Text='';$script:Filter.SelectedItem='Ticked only';Show-Rows}),
    (New-TidyMenuItem 'Reset filters / show all apps' {$script:HideOff.Checked=$false;$script:HideUnavailable.Checked=$false;$script:Search.Text='';$script:Filter.SelectedItem='All apps';Show-Rows}),
    (New-TidyMenuItem 'Copy selected package' {$row=Get-SelectedInventoryRow;if ($null -ne $row) {[Windows.Forms.Clipboard]::SetText($row.Package)}} $copyPackage),
    $null,
    (New-TidyMenuItem 'Recheck previously refused apps' {Run-Task {Assert-CurrentScan;Show-Scan (Get-DeviceScan -RetryPackageRefusals);Write-TidyLog 'Refusals can be reviewed again for this scan. No app changed.'}} $retryRefused $true),
    (New-TidyMenuItem 'Save installed-app report...' {Save-InstalledAppReport} $null $true),
    (New-TidyMenuItem 'Refresh apps, keep ticks' {Run-Task {$fresh=Get-ReviewedDeviceScan;Copy-EligibleSelection $script:Scan $fresh ([string]$script:ActionMode.SelectedItem);Show-Scan $fresh} 'Refreshing TV apps'} $null $true),
    (New-TidyMenuItem 'Open selected app settings on TV' {$row=Get-SelectedInventoryRow;if ($null -ne $row) {$package=$row.Package;Run-Task {Assert-CurrentScan;Open-InstalledAppSettings $script:Scan $package} 'Opening app settings'}} $appSettings $true)
)
$detailButtons.Controls.Clear();$detailLayout.Controls.Remove($script:Details);$detailLayout.RowStyles.Clear();$detailLayout.RowCount=1;Add-PercentRow $detailLayout 100;$detailLayout.Controls.Add($script:Details,0,0)
$actions.Controls.Clear();$apply.Text='Review selected changes...';$apply.Width=205
$appSettings.Text='App settings on TV';$appSettings.Width=185
$experimentalApps=New-Button 'Experimental methods...' 210
$script:Tips.SetToolTip($experimentalApps,'Try disable-user or disable on one reviewed app, including apps refused by the standard method. Nothing runs before a separate review.')
$experimentalApps.Add_Click({Start-ExperimentalPackageTrial})
$appSetup=New-Button 'Review apps & DNS...' 180;$appSetup.UseMnemonic=$false;$script:MaintenanceControls.Add($appSetup)
$appSetup.Add_Click({Run-Task {Review-ManualAutomaticSetup} 'Reviewing apps & DNS'})
$script:Tips.SetToolTip($appSetup,'Reviews the plan. Applying it runs once and does not change later scans.')
$actions.Controls.AddRange(@($apply,$suggest,$clear))
Set-TidyToolbarHeight $appLayout 0 48; $appLayout.RowStyles[1].Height=0;Set-TidyToolbarHeight $appLayout 3 88;Set-TidyToolbarHeight $appLayout 5 48

# The Settings page focuses on suggested changes; other feature tabs remain visible.
$setupIntro.Text='Read settings, tick the changes you want, then Review settings. TV menu checks interrupt playback; leave the remote idle.'
$setupActions.Controls.Clear();$applySetup.Text='Review settings...';$setupActions.Controls.Add($applySetup)
$tickSetup.Text='Select suggested';$tickSetup.Width=155;$clearSetup.Text='Clear ticks';$clearSetup.Width=100
Set-TidyToolbarHeight $setupLayout 1 48;Set-TidyToolbarHeight $setupLayout 5 48

# Keep the DNS status, report and recovery actions on the visible Ad blocking tab.
$adButtons.Controls.Clear();$readDns.Text='Check DNS / VPN';$readDns.Width=165
$tryDns.Text='Review this DNS...';$tryDns.Width=170;$installFilter.Text='Set up Local DNS...';$installFilter.Width=185;$dnsRecovery.Text='Turn off filters...';$dnsRecovery.Width=160
$filterDisplay.Text='Check old display change...';$filterDisplay.Width=210
$adButtons.Controls.AddRange(@($readDns,(New-Text 'Provider'),$script:DnsProviderChoice,$tryDns,$installFilter,$dnsRecovery))
$adButtons.SetFlowBreak($script:DnsProviderChoice,$true)
$adFooter.Text='DNS filters cannot remove every Home or video advert.'
$adFooter.Dock='None';$adFooter.AutoSize=$true;$adFooter.Margin='8,10,4,2'
$adDetailsRow=New-Flow
$adDetailsRow.Controls.AddRange(@($script:DnsShowDetails,$filterDisplay,$adFooter))
$adLayout.Controls.Clear();$adLayout.RowStyles.Clear();$adLayout.RowCount=5
Add-PixelRow $adLayout 65;Add-PixelRow $adLayout 100;Add-PixelRow $adLayout 102;Add-PercentRow $adLayout 100;Add-PixelRow $adLayout 48
$adLayout.Controls.Add($script:AdBlockStatus,0,0);$adLayout.Controls.Add($adButtons,0,1);$adLayout.Controls.Add($adText,0,2)
$adLayout.Controls.Add($script:DnsReport,0,3);$adLayout.Controls.Add($adDetailsRow,0,4)
Update-DnsProviderDetails


# Projectivy has one apply action rather than remote-control and picker rows.
$homeButtons.Controls.Clear()
$applyProjectivy.Text='Review Home change...';$applyProjectivy.Width=215
$settingsTile.Width=205
$readHome.Text='Check Home status';$readHome.Width=180
$script:TryProjectivy.Width=210
$script:TryProjectivy.Text='Install / open supplied APK';$script:TryProjectivy.Width=225;$applyProjectivy.Text='Set Home';$applyProjectivy.Width=135;$settingsTile.Text='Fire TV Settings shortcut';$settingsTile.Width=215
$homeButtons.Controls.AddRange(@($script:TryProjectivy,$script:ProjectivyOn,$script:ProjectivyOff,$applyProjectivy,$settingsTile))
$homeHelp.Text='Choose Projectivy on or off, then Set Home. Uses your supplied APK and saves the original Home and startup choices in Undo. Leave the remote idle during setup.'
$remote.Controls.Clear()
Set-TidyToolbarHeight $homeLayout 1 96;Set-TidyToolbarHeight $homeLayout 3 1

# Undo keeps its review, with file management moved off the main row.
$undoButtons.Controls.Clear();$restore.Text='Review restore...';$restore.Width=180;$restore.AccessibleName='Review restoring the selected record on the current TV'
$script:Backups.AccessibleName='Undo records, current TV first'
$undoExplanation.Text='Undo restores recorded app states and settings on the same TV and firmware. It cannot restore a new install, deleted app data or a reset.'
$undoMenu=New-Button 'Record options' 155
$undoButtons.Controls.AddRange(@($restore,$undoMenu))
Set-TidyActionMenu $undoMenu @(
    (New-TidyMenuItem 'Refresh saved records' {Reload-Records}),
    (New-TidyMenuItem 'Open an Undo file...' {Choose-UndoRecord}),
    (New-TidyMenuItem 'Open saved records folder' {$null=[IO.Directory]::CreateDirectory($script:BackupRoot);Open-LocalFile $script:BackupRoot})
)
Set-TidyToolbarHeight $undoLayout 2 48

# All messages, errors and recorded ADB results share this one copyable box.
$script:Activity.WordWrap=$false;$script:Activity.ScrollBars='Both';$script:Activity.MaxLength=1000000
$activityButtons.Controls.Clear()
$copyActivity=New-Button 'Copy diagnostics' 170;$clearActivity=New-Button 'Clear activity' 145
$saveLog.Text='Save diagnostics...';$saveLog.Width=175
$activityButtons.Controls.AddRange(@($copyActivity,$saveLog,$clearActivity))
$copyActivity.Add_Click({Copy-TidyDiagnostics});$clearActivity.Add_Click({Clear-TidyActivity})
$script:ControlsWhileBusy.Remove($copyActivity) | Out-Null
$script:Stop.Text='Stop';$script:Stop.Width=105;$script:Stop.Visible=$false
$activityButton=New-Button 'Activity...' 105;$activityButton.Add_Click({Select-TidyPage $logTab})
$taskLayout.ColumnCount=4;$taskLayout.ColumnStyles[2].Width=116
$null=$taskLayout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle([Windows.Forms.SizeType]::Absolute,0)))
$taskLayout.Controls.Remove($script:Stop);$taskLayout.Controls.Add($activityButton,2,0);$taskLayout.Controls.Add($script:Stop,3,0)
$script:Form.MinimumSize=New-Object Drawing.Size(920,650)
Set-TidyTheme $script:Form
Set-PrimaryAction $network;Set-PrimaryAction $readDns;Set-PrimaryAction $apply;Set-PrimaryAction $applySetup;Set-PrimaryAction $restore
# Programmatic actions remain direct functions. Detached controls are never invoked
# via PerformClick, which ignores buttons without a visible, selectable parent.


$script:Tips.SetToolTip($script:Stop,'Stop after the current ADB command finishes and its result is recorded.')

$script:Tips.SetToolTip($network,'Read the selected TV and show the proposed setup. No app or DNS changes are sent.')
$script:Tips.SetToolTip($findTVs,'Find addresses on your directly connected home network. Results are only listed or selected; nothing connects automatically.')

$script:Tips.SetToolTip($tryDns,'Review switching the selected TV to this provider. Requires Android API 28 or newer and no connected or unconfirmed VPN.')

function Show-ExperimentalPackagePicker($Scan) {
    $candidates=@(Get-ExperimentalPackageCandidates $Scan)
    if (-not $candidates.Count) {Show-Problem 'No reviewed, active apps are eligible for a trial in this scan. Protected and unreadable apps stay excluded.';return $null}
    $dialog=New-Object Windows.Forms.Form
    $dialog.Text='Experimental app methods';$dialog.Size=New-Object Drawing.Size(850,540);$dialog.MinimumSize=New-Object Drawing.Size(680,440);$dialog.StartPosition='CenterParent';$dialog.Font=$script:Form.Font;$dialog.AutoScaleMode='Dpi'
    $panel=New-Object Windows.Forms.TableLayoutPanel;$panel.Dock='Fill';$panel.Padding='12,10,12,10';$panel.ColumnCount=1;$panel.RowCount=5
    Add-PixelRow $panel 30;Add-PixelRow $panel 48;Add-PixelRow $panel 48;Add-PercentRow $panel 100;Add-PixelRow $panel 48;$dialog.Controls.Add($panel)
    $panel.Controls.Add((New-Text 'Choose one app and one method. Nothing runs until the next review.'),0,0)
    $apps=New-Object Windows.Forms.ComboBox;$apps.DropDownStyle='DropDownList';$apps.DisplayMember='Label';$apps.Dock='Fill';$apps.DropDownWidth=760
    $selected=Get-SelectedInventoryRow;$selectedIndex=0
    foreach ($row in $candidates) {
        $suffix=if ($row.KnownRefused) {' | standard method previously refused'} else {''}
        $index=$apps.Items.Add([pscustomobject]@{Package=$row.Package;Label=($row.Label+' ['+$row.Package+']'+$suffix)})
        if ($null -ne $selected -and $selected.Package -ceq $row.Package) {$selectedIndex=$index}
    }
    $apps.SelectedIndex=$selectedIndex;$panel.Controls.Add($apps,0,1)
    $methods=New-Object Windows.Forms.ComboBox;$methods.DropDownStyle='DropDownList';$methods.DisplayMember='Label';$methods.Dock='Fill'
    foreach ($method in @(Get-ExperimentalPackageMethods)) {$null=$methods.Items.Add($method)}
    $methods.SelectedIndex=0;$panel.Controls.Add($methods,0,2)
    $notes=New-Reader ("These are optional tests of disable-user and disable. Fire OS can refuse both. A refusal does not trigger a different command.`r`n`r`nThis list includes apps refused by the standard method, even when Hide unavailable is ticked. Protected Home, input, network and system components remain excluded.`r`n`r`nA new scan checks your choice. The next review shows the exact command and the Undo command before anything runs. Normal cleanup ticks clear when that scan is shown.`r`n`r`nOn older firmware, Undo may turn an app explicitly ON rather than restore its DEFAULT flag. The review states which applies. Undo can also be refused by firmware.")
    $panel.Controls.Add($notes,0,3)
    $buttons=New-Flow;$review=New-Button 'Review this trial...' 185;$review.DialogResult='OK';$cancel=New-Button 'Cancel' 100;$cancel.DialogResult='Cancel';$buttons.Controls.AddRange(@($review,$cancel));$panel.Controls.Add($buttons,0,4)
    $dialog.AcceptButton=$cancel;$dialog.CancelButton=$cancel;$dialog.Add_Shown({param($sender,$event) Fit-WindowToDesktop $sender});Set-TidyTheme $dialog
    try {
        if ($dialog.ShowDialog($script:Form) -ne 'OK') {return $null}
        return [pscustomobject]@{Package=[string]$apps.SelectedItem.Package;Method=[string]$methods.SelectedItem.Id}
    } finally {
        $null=$script:ControlsWhileBusy.Remove($review);$null=$script:ControlsWhileBusy.Remove($cancel)
        $dialog.Dispose()
    }
}
function Start-ExperimentalPackageTrial {
    if ($script:Busy -or $null -eq $script:Scan) {return}
    $pick=Show-ExperimentalPackagePicker $script:Scan
    if ($null -eq $pick) {return}
    $expected=$script:Scan.Identity
    Run-Task {
        Assert-ExpectedDeviceIdentity $expected
        $fresh=Get-DeviceScan
        if ($fresh.Identity.Id -cne $expected.Id -or $fresh.Identity.Fingerprint -cne $expected.Fingerprint) {throw 'The TV changed before this experimental review.'}
        Show-Scan $fresh
        Write-TidyLog ('Preparing experimental review: '+$pick.Package+' | '+$pick.Method+'. No app has changed.')
        $op=New-ExperimentalPackagePlan $fresh $pick.Package $pick.Method
        if (-not (Confirm-Plan 'Review one experimental app trial' (Format-ExperimentalPackageReview $fresh $op) 'Try this one method')) {return}
        $path=$null
        try {$path=Invoke-ExperimentalPackagePlan $fresh $op $script:BackupRoot}
        catch {
            $script:Scan=$null;foreach ($row in $script:Rows) {$row.Checked=$false};Show-Rows
            $script:DeviceInfo.Text='Experimental trial stopped. Read Activity and Undo, then connect and scan.';throw
        } finally {$script:LastChange=[DateTime]::UtcNow}
        $null=Refresh-AfterDeviceChange $fresh.Identity 'Experimental trial'
        $result=Read-UndoJournal $path;Write-TidyLog (Format-RunSummary $result)
        $script:TaskOutcome='Read the result in Activity.'
    } 'Reviewing one experimental app trial'
}
