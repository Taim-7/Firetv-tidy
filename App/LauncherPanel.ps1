# Windows Forms controls. Imported after the shared UI helpers and tabs exist.
$script:LauncherTab=New-Object Windows.Forms.TabPage('Projectivy / Home')

$launcherLayout=New-Object Windows.Forms.TableLayoutPanel
$launcherLayout.Dock='Fill';$launcherLayout.ColumnCount=1;$launcherLayout.RowCount=6;$launcherLayout.Padding='12,8,12,8'
Add-PixelRow $launcherLayout 52;Add-PixelRow $launcherLayout 48;Add-PixelRow $launcherLayout 52;Add-PixelRow $launcherLayout 82;Add-PercentRow $launcherLayout 100;Add-PixelRow $launcherLayout 50
$script:LauncherTab.Controls.Add($launcherLayout)
$trialBar=New-Flow
$script:TryProjectivy=New-Button 'Open / try Projectivy' 210
$script:InstallSuppliedProjectivy=New-Button 'Install exact APK...' 205
$script:InstallSuppliedProjectivy.Enabled=$false
$script:InstallSuppliedProjectivy.Add_Click({Run-Task {Start-SuppliedProjectivyInstall} 'Installing exact Projectivy APK'})
$script:TryProjectivy.Font=New-Object Drawing.Font($script:Form.Font,[Drawing.FontStyle]::Bold)
$script:TryProjectivy.Enabled=$false
$trialHint=New-Button 'Home & startup...' 235
$trialHint.Add_Click({Select-TidyPage $script:HomeSetupTab})
$trialBar.Controls.AddRange(@($script:TryProjectivy,$trialHint))
$launcherLayout.Controls.Add($trialBar,0,0)
$pick=New-Flow
$pick.Controls.Add((New-Text 'App:'))
$script:LauncherChoice=New-Object Windows.Forms.ComboBox
$script:LauncherChoice.DropDownStyle='DropDownList';$script:LauncherChoice.Width=380;$script:LauncherChoice.Margin='4,6,4,4'
$script:LauncherChoice.DisplayMember='Label'
foreach ($item in @(
    [pscustomobject]@{Id='projectivy';Label='Projectivy - your exact supplied APK';Package='com.spocky.projengmenu';Page='https://github.com/spocky/miproja1'},
    [pscustomobject]@{Id='homeonfire';Label='Home on Fire - optional Home-button redirect';Package='io.github.toolicious.homeonfire';Page='https://github.com/toolicious/home-on-fire'},
    [pscustomobject]@{Id='flauncher';Label='FLauncher - open-source app grid';Package='me.efesser.flauncher';Page='https://gitlab.com/flauncher/flauncher'},
    [pscustomobject]@{Id='cleanyourtv';Label='CleanYourTV - small native home screen';Package='com.gathin.tvhome';Page='https://github.com/Gathin23/cleanyourtv'},
    [pscustomobject]@{Id='tvdetox';Label='TV Detox - basic native home screen';Package='com.ansub.tvhome';Page='https://github.com/Ansub/tv-detox'}
)){$null=$script:LauncherChoice.Items.Add($item)}
$script:LauncherChoice.SelectedIndex=0;$script:ControlsWhileBusy.Add($script:LauncherChoice)
$pick.Controls.Add($script:LauncherChoice)
$launcherLayout.Controls.Add($pick,0,1)

$launcherButtons=New-Flow
$installLauncher=New-Button 'Download and review install...' 245
$openLauncher=New-Button 'Open selected app on TV' 215
$prepareRedirect=New-Button 'Prepare Home on Fire toggle...' 245
$returnHome=New-Button 'Send Home button' 195
$launcherButtons.Controls.AddRange(@($installLauncher,$openLauncher,$prepareRedirect,$returnHome));$launcherLayout.Controls.Add($launcherButtons,0,2)
$script:LauncherStatus=New-Text 'Connect and scan first. Installing/opening a launcher does not replace the default Home app.'
$script:LauncherStatus.AutoSize=$false;$script:LauncherStatus.Dock='Fill';$launcherLayout.Controls.Add($script:LauncherStatus,0,3)
$launcherText=New-Reader @'
Install / open supplied APK checks the installed file against the imported APK before opening it. A different copy is updated where Android allows it; a signing conflict needs the separate Replace & reset review. Import Projectivy 4.72 build 97 separately. It needs API 23+.

Choose Home on, then Set Home to review its accessibility service, visible Home override and boot choice. Tidy checks one Home press from outside Projectivy and reports an incomplete result if Amazon still opens. A real restart is needed to check startup.

Start with a static background and a few app rows. A Home redirect uses a resident service; playback and performance still need checking on your TV. Only one Home redirect should run at a time.
'@
$launcherLayout.Controls.Add($launcherText,0,4)
$launcherFooter=New-Flow
$launcherFooter.Controls.Add((New-Text 'Installations and Home changes run only after their separate reviews.'))
$launcherLayout.Controls.Add($launcherFooter,0,5)

$verifyRecord=New-Button 'Check record now' 160
$undoButtons.Controls.Add($verifyRecord)

function Assert-CurrentScan {
    if (-not $script:Scan) { throw 'Connect and scan your TV first.' }
    Assert-DeviceReady
    $identity=Get-DeviceIdentity
    if ($identity.Id -ne $script:Scan.Identity.Id -or $identity.Fingerprint -ne $script:Scan.Identity.Fingerprint) { throw 'The selected TV or firmware changed. Scan again.' }
}

function Update-LauncherStatus {
    $prepareRedirect.Enabled=$false
    $installLauncher.Enabled=$false
    $openLauncher.Enabled=$false
    $returnHome.Enabled=$false
    $script:TryProjectivy.Enabled=$false;$script:InstallSuppliedProjectivy.Enabled=$false
    $script:ProjectivyShortcut.Enabled=$false
    if (-not $script:Scan) { $script:LauncherStatus.Text='Connect and scan first to install or open Projectivy.';return }
    $choice=$script:LauncherChoice.SelectedItem
    $installed=@($script:Scan.Rows | Where-Object {$_.Package -ceq $choice.Package})
    $state=if ($installed.Count) {$installed[0].StateLabel} else {'Not installed'}
    $release=if ($choice.Id -eq 'projectivy') {(Get-LauncherDefinition 'projectivy').Label} else {$choice.Label}
    $projectivy=Get-ProjectivyAvailability $script:Scan.Identity
    $script:LauncherStatus.Text="${release}: $state`r`n$(Get-LauncherCompatibility $script:Scan.Identity)"
    if (-not $script:Busy) {
        $supportedHelper=($script:Scan.Identity.SDK -in @(28,29,30))
        $installLauncher.Enabled=($installed.Count -eq 0 -and (($choice.Id -eq 'projectivy' -and $script:Scan.Identity.SDK -ge 23) -or ($choice.Id -eq 'homeonfire' -and $supportedHelper)))
        $openLauncher.Enabled=($installed.Count -gt 0 -and ($choice.Id -cne 'projectivy' -or $projectivy.Supported))
        $prepareRedirect.Enabled=($supportedHelper -and @($script:Scan.Rows | Where-Object Package -eq 'io.github.toolicious.homeonfire').Count -gt 0)
        $returnHome.Enabled=$true
        $script:TryProjectivy.Enabled=$projectivy.Supported
        $script:InstallSuppliedProjectivy.Enabled=$projectivy.Supported
        $script:ProjectivyShortcut.Enabled=$script:TryProjectivy.Enabled
    }
    $projectivyInstalled=@($script:Scan.Rows | Where-Object Package -eq 'com.spocky.projengmenu').Count -gt 0
    $script:TryProjectivy.Text='Install / open supplied APK'
    if ($null -ne $script:ProjectivyApkObservation -and $script:ProjectivyApkObservation.Identity.Id -ceq $script:Scan.Identity.Id -and $script:ProjectivyApkObservation.Identity.Fingerprint -ceq $script:Scan.Identity.Fingerprint) {
        $script:LauncherStatus.Text+=' | Installed APK: '+$(if ($script:ProjectivyApkObservation.Exact) {'your exact supplied file'} else {'different file'})
    }
    if (-not $projectivy.Supported) {
        $script:HomeStatus.Text=$projectivy.Reason
        if ($choice.Id -ceq 'projectivy') {$script:LauncherStatus.Text=$projectivy.Reason}
    } elseif ($null -ne $script:ProjectivyConflict -and $script:ProjectivyConflict.Id -ceq $script:Scan.Identity.Id -and $script:ProjectivyConflict.Fingerprint -ceq $script:Scan.Identity.Fingerprint) {
        $script:HomeStatus.Text='Your supplied APK needs a fresh installation. Click Projectivy to review replacing the installed copy and resetting its settings.'
    } elseif ($script:HomeStatus.Text -like 'Your supplied APK needs a fresh installation.*') {$script:HomeStatus.Text='Choose Home on or off, then Set Home. Projectivy controls its own startup options.'}
    if ($projectivy.Supported) {
        $proof='Installed APK: not checked in this session.'
        if ($null -ne $script:ProjectivyApkObservation -and $script:ProjectivyApkObservation.Identity.Id -ceq $script:Scan.Identity.Id -and $script:ProjectivyApkObservation.Identity.Fingerprint -ceq $script:Scan.Identity.Fingerprint) {$proof=if ($script:ProjectivyApkObservation.Exact) {'Last APK check: matches the imported file.'} else {'Different APK installed. Use Install / open supplied APK to replace it.'}}
        $homeMessage='Home button: not verified. Choose Home on, then Set Home.'
        if ($null -ne $script:ProjectivyHomeObservation -and $script:ProjectivyHomeObservation.Identity.Id -ceq $script:Scan.Identity.Id -and $script:ProjectivyHomeObservation.Identity.Fingerprint -ceq $script:Scan.Identity.Fingerprint) {
            $homeMessage=if ($script:ProjectivyHomeObservation.PSObject.Properties['Off'] -and $script:ProjectivyHomeObservation.Off) {'Projectivy Home redirect: off.'} elseif ($script:ProjectivyHomeObservation.HomeConfirmed) {'Last Home check: reached Projectivy. Boot choice saved; restart verifies startup.'} else {'Home setup incomplete: the Home button did not reach Projectivy. Read Activity.'}
        }
        $script:HomeStatus.Text='Supplied file: Projectivy 4.72 build 97.'+"`r`n"+$proof+"`r`n"+$homeMessage
    }
}

function Show-ProjectivyUnavailable($Identity) {
    $availability=Get-ProjectivyAvailability $Identity
    $script:HomeStatus.Text=$availability.Reason
    $script:TaskOutcome='Projectivy is unavailable for this TV Android version.'
    Write-TidyLog $availability.Reason
}

function Ensure-ReviewedSuppliedProjectivy($fresh) {
        try {$null=Get-PinnedApk 'projectivy' (Join-Path $script:DataRoot 'Downloads')}
        catch {throw ('Import your exact supplied Projectivy APK under Tools first. '+$_.Exception.Message)}
        $installed=@($fresh.Rows | Where-Object Package -CEQ 'com.spocky.projengmenu')
        $readyNow=($installed.Count -eq 1 -and $installed[0].HiddenRead -and -not $installed[0].Hidden -and $installed[0].State -in @(0,1))
        if ($readyNow) {$readyNow=(Read-SuppliedProjectivyStatus $fresh.Identity $script:DataRoot).Exact}
        if (-not $readyNow) {
            $text=@("Prepare the supplied Projectivy APK on $($fresh.Identity.Model)?",'','This can install Projectivy, update it in place, or turn on a disabled copy. No uninstall or layout reset will happen without a separate warning and confirmation.','Changing the Home button is a separate review.') -join [Environment]::NewLine
            $yes=Confirm-Plan 'Review Projectivy preparation' $text 'Prepare Projectivy'
            if ($yes -isnot [bool] -or -not $yes -or $script:CancelRequested) {return $false}
        }
        $ready=Invoke-AutomaticProjectivy $fresh $script:DataRoot $script:BackupRoot
        if ($ready -eq $false) {
            $plan=New-ProjectivyReplacementPlan $fresh $script:DataRoot
            $text="Android cannot update your installed Projectivy to the supplied APK because their signing keys differ.`r`n`r`nThis removes Projectivy and its saved layout/settings, then installs your exact 4.72 build 97 APK. Configure its Home and boot choices again afterwards.`r`n`r`nThe original APK is backed up on this PC. It cannot restore your saved settings. Amazon Home is checked before removal.`r`n`r`nReplace Projectivy and reset its settings?"
            if (-not (Confirm-Plan 'Replace Projectivy?' $text 'Replace & reset')) {$script:TaskOutcome='Projectivy kept. Replacement was cancelled.';return $false}
            $null=Invoke-SuppliedProjectivyReplacement $fresh $plan $script:DataRoot $script:BackupRoot -ConfirmDataLoss
        }
        Assert-AutomaticFireTV $fresh.Identity;Assert-SuppliedProjectivyInstalled $fresh.Identity $script:DataRoot
        return $true
}
function Start-ProjectivyTrial {
    if ($null -ne $script:Scan -and -not (Get-ProjectivyAvailability $script:Scan.Identity).Supported) {Show-ProjectivyUnavailable $script:Scan.Identity;return}
    $fresh=Get-ReviewedDeviceScan
    if (-not (Get-ProjectivyAvailability $fresh.Identity).Supported) {Show-ProjectivyUnavailable $fresh.Identity;return}
    try {
        if (-not (Ensure-ReviewedSuppliedProjectivy $fresh)) {return}
        Set-TidyProgress 'OpeningApp' 'projectivy';Open-KnownHomeApp 'com.spocky.projengmenu'
        $script:HomeStatus.Text='Your exact supplied Projectivy APK is installed and opened. Choose Home on and Set Home to configure the Home button.'
    }
    finally {$script:LastChange=[DateTime]::UtcNow;$null=Refresh-AfterDeviceChange $fresh.Identity 'Projectivy'}
}
function Start-SuppliedProjectivyInstall {Start-ProjectivyTrial}

function Install-SelectedHomeApp {
    Assert-CurrentScan
    $choice=$script:LauncherChoice.SelectedItem
    if ($choice.Id -ceq 'projectivy') {Start-SuppliedProjectivyInstall;return}
    if ($choice.Id -notin @('projectivy','homeonfire')) { throw 'This option has a developer-page link and can be opened if installed. Automatic downloads here are limited to the reviewed Projectivy and Home on Fire releases.' }
    $fresh=Get-DeviceScan
    $downloadId=if ($choice.Id -eq 'projectivy') { Get-ProjectivyId $fresh.Identity } else { $choice.Id }
    $definition=Get-LauncherDefinition $downloadId
    if ($fresh.Identity.SDK -lt $definition.MinSdk) {throw "This reviewed release needs Android API $($definition.MinSdk) or newer. No download or install was started."}
    if (@($fresh.Rows | Where-Object {$_.Package -ceq $definition.Package}).Count) { throw 'This app is already installed. Use Open selected app. An existing version is never overwritten by this installer.' }
    if ($choice.Id -eq 'homeonfire' -and $fresh.Identity.SDK -notin @(28,29,30)) { throw 'Home on Fire setup is offered only on its documented Fire OS 7/8 API levels.' }
    $path=Get-PinnedApk $downloadId (Join-Path $script:DataRoot 'Downloads')
    $text="Device: $($fresh.Identity.Model) | $($fresh.Identity.Build)`r`nInstall: $($definition.Label)`r`nPackage: $($definition.Package)`r`nDownload size: $([Math]::Round($definition.Bytes/1048576.0,2)) MiB. This is download size, not RAM use.`r`nSource: $($definition.Page)`r`n`r`nThe developer release size and SHA-256 have been checked. The app is not currently installed. The tool will not overwrite an existing version, change the default Home, grant accessibility, add a battery exemption or block updates.`r`n`r`nThe installation attempt gets a separate receipt. Cleanup Undo does not remove installed APKs or restore an older app version. Remove an unwanted new app through the TV app settings; removal deletes that app's data."
    if (-not (Confirm-Plan 'Review launcher installation' $text 'Install this app')) { return }
    try {$null=Install-KnownLauncher $fresh $downloadId $path (Join-Path $script:DataRoot 'Install-receipts')}
    finally {$null=Refresh-AfterDeviceChange $fresh.Identity 'Launcher install'}
}

$script:LauncherChoice.Add_SelectedIndexChanged({Update-LauncherStatus})
$script:ProjectivyShortcut.Add_Click({Select-TidyPage $script:HomeSetupTab})
$script:TryProjectivy.Add_Click({Run-Task {Start-ProjectivyTrial} 'Opening Projectivy'})

$installLauncher.Add_Click({Run-Task {Install-SelectedHomeApp}})
$openLauncher.Add_Click({Run-Task {Assert-CurrentScan;if ($script:LauncherChoice.SelectedItem.Id -ceq 'projectivy') {Start-SuppliedProjectivyInstall} else {Open-KnownHomeApp $script:LauncherChoice.SelectedItem.Package}}})
$returnHome.Add_Click({Run-Task {Assert-CurrentScan;Open-KnownHomeApp 'com.amazon.tv.launcher'}})
$prepareRedirect.Add_Click({Run-Task {
    Assert-CurrentScan
    $fresh=Get-DeviceScan
    $ops=New-HomeOnFirePermissionPlan $fresh
    if ($ops.Count -eq 0) {Write-TidyLog 'Home on Fire already has the toggle permission. No change made. Open it on the TV to choose whether to use the service.';return}
    $text="Device: $($fresh.Identity.Model) | $($fresh.Identity.Build)`r`n`r`nGrant android.permission.WRITE_SECURE_SETTINGS to io.github.toolicious.homeonfire. This allows its in-app accessibility switch to work when Fire TV's settings page is unavailable. The permission permits protected-settings changes.`r`n`r`nThis step does not turn on its service, choose a target or change boot settings. If you later use its Home redirect, a resident accessibility service runs. Keep Projectivy's own redirect off if using this one.`r`n`r`nAn undo record is saved first. To undo this grant later, turn off the Accessibility service switch inside Home on Fire, then use Undo. Other accessibility services remain intact."
    if (Confirm-Plan 'Review optional Home on Fire permission' $text 'Grant this permission') {
        $refreshed=$false
        try {$null=Invoke-ChangePlan $fresh $ops $script:BackupRoot} finally {$script:LastChange=[DateTime]::UtcNow;$refreshed=Refresh-AfterDeviceChange $fresh.Identity 'Home permission'}
        if ($refreshed -and -not $script:CancelRequested) {Open-KnownHomeApp 'io.github.toolicious.homeonfire'}
    }
}})
$verifyRecord.Add_Click({Run-Task {
    if (-not $script:Backups.SelectedItem) {throw 'Choose a saved cleanup record first.'}
    $report=Get-RecordVerification $script:Backups.SelectedItem.Path
    Write-TidyLog $report;$script:TaskOutcome='Report available in Activity.'
}})
