#requires -Version 5.1
# No hardware, ADB or network. Verify the explicit-action contract and upgrade.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App/Engine.ps1')
. (Join-Path $root 'App/Provisioning.ps1')
. (Join-Path $root 'App/Inventory.ps1')
function Invoke-Adb {throw 'No external process may run in the flow tests.'}
function Invoke-TV {throw 'No external device may be read in the flow tests.'}
$script:checks=0
function Check([bool]$OK,[string]$Case) {if(-not $OK){throw "Failed: $Case"};$script:checks++}
function Get-FunctionAst([string]$File,[string]$Name) {
    $tokens=$issues=$null
    $ast=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root $File),[ref]$tokens,[ref]$issues)
    if ($issues.Count) {throw ($issues -join [Environment]::NewLine)}
    $fn=$ast.Find({param($candidate) $candidate -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $candidate.Name -ceq $Name},$true)
    if ($null -eq $fn) {throw "Function not found: $Name"}
    return $fn
}
function Calls($Fn,[string]$Name) {
    return @($Fn.FindAll({param($c) $c -is [System.Management.Automation.Language.CommandAst] -and $c.GetCommandName() -ceq $Name},$true))
}
$temp=Join-Path ([IO.Path]::GetTempPath()) ('tidy-flow-'+[Guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($temp)
try {
    $pref=Join-Path $temp 'automatic-setup.json'
    Initialize-AutomaticSetup $temp
    Check (-not $script:AutomaticSetup -and -not $script:MediaWatchOn -and -not (Test-Path -LiteralPath $pref)) 'fresh profile has no armed state or implicit preference file'
    foreach ($state in $false,$true) {
        foreach ($dns in 'adguard','mullvad') {
            Write-AtomicJson $pref ([pscustomobject]@{Schema=1;On=$state;DnsId=$dns})
            Initialize-AutomaticSetup $temp
            $new=Get-Content -LiteralPath $pref -Raw -Encoding UTF8 | ConvertFrom-Json
            Check ($script:AutomaticDnsId -ceq $dns -and $new.DnsId -ceq $dns) 'upgrade retains the selected DNS'
            Check ($new.Schema -eq 2 -and -not $new.PSObject.Properties['On'] -and $new.LegacyAutoPaused -eq $state) 'upgrade persists only the explained pause'
            Check (-not $script:MediaWatchOn -and -not $script:AutomaticSetup) 'old setup-on-connect never arms a write'
            if($state){Check ($script:UpgradeNotice -like '*old setup-on-connect option is paused*') 'shows a clear upgrade notice'}
        }
    }
    [IO.File]::WriteAllText($pref,'{')
    Initialize-AutomaticSetup $temp
    Check (-not $script:AutomaticSetup -and -not $script:MediaWatchOn -and $script:UpgradeNotice -like '*could not be read*') 'unreadable preferences fail closed'

    $fixtures=@(
        [pscustomobject]@{Label='Netflix';Package='com.netflix.ninja';Description='Video streaming app';Category='Media';InstallType='User app';State=1;StateLabel='Enabled';Hidden=$false;Decision='Optional';Suggested=$true;Checked=$true;CanUninstall=$true;CanChange=$true;KnownRefused=$false}
        [pscustomobject]@{Label='Fire TV Home';Package='com.amazon.tv.launcher';Description='Required launcher';Category='System';InstallType='System app';State=0;StateLabel='Default';Hidden=$false;Decision='Protected';Suggested=$false;Checked=$false;CanUninstall=$false;CanChange=$false;KnownRefused=$false}
        [pscustomobject]@{Label='Guide';Package='com.example.guide';Description='Programme listings';Category='Media';InstallType='User app';State=3;StateLabel='Disabled';Hidden=$true;Decision='Optional';Suggested=$false;Checked=$true;CanUninstall=$true;CanChange=$true;KnownRefused=$true}
        [pscustomobject]@{Label='Example streamer';Package='com.example.player';Description='Streams [video]';Category='Media';InstallType='User app';State=1;StateLabel='Enabled';Hidden=$false;Decision='Unavailable';Suggested=$false;Checked=$false;CanUninstall=$false;CanChange=$false;KnownRefused=$false}
    )
    $on=@(Get-InventoryView $fixtures -HideOff -HideUnavailable)
    Check ($on.Count -eq 1 -and $on[0].Package -ceq 'com.netflix.ninja') 'blank search keeps existing cleanup visibility defaults'
    foreach ($query in @('Netflix user','user NeTFlIx','  video  Netflix  ','streaming enabled ninja')) {
        $found=@(Get-InventoryView $fixtures -Search $query -HideOff -HideUnavailable)
        Check ($found.Count -eq 1 -and $found[0].Package -ceq 'com.netflix.ninja') "all literal terms match regardless of field, case and order: $query"
    }
    Check (@(Get-InventoryView $fixtures -Search 'com.example.guide' -HideOff -HideUnavailable).Count -eq 0) 'search respects off/hidden visibility'
    $off=@(Get-InventoryView $fixtures -Filter 'Off / hidden' -Search 'com.example.guide' -HideOff -HideUnavailable)
    Check ($off.Count -eq 1 -and -not (Test-AppActionable $off[0])) 'exact package search finds a disabled item without granting disable eligibility'
    Check (@(Get-InventoryView $fixtures -Search 'required com.amazon.tv.launcher' -HideOff -HideUnavailable).Count -eq 0) 'search respects protected visibility'
    $protected=@(Get-InventoryView $fixtures -Filter 'Protected' -Search 'required com.amazon.tv.launcher' -HideOff -HideUnavailable)
    Check ($protected.Count -eq 1 -and -not (Test-AppActionable $protected[0]) -and -not (Test-AppActionable $protected[0] 'Uninstall user apps')) 'protected results are visible and read-only'
    $literal=@(Get-InventoryView $fixtures -Filter 'Unavailable' -Search '[video]' -HideOff -HideUnavailable)
    Check ($literal.Count -eq 1 -and $literal[0].Package -ceq 'com.example.player') 'search punctuation is literal, not regex'
    Check (@(Get-InventoryView $fixtures -Filter 'System apps' -Search 'Netflix' -HideOff -HideUnavailable).Count -eq 0) 'selected view remains a real filter during search'
    Check ((@(Get-InventoryView $fixtures -Filter 'Off / hidden' -HideOff -HideUnavailable).Package -join ',') -ceq 'com.example.guide') 'explicit off/hidden preset works without changing the hide preference'
    Check ((@(Get-InventoryView $fixtures -Filter 'Protected' -HideOff -HideUnavailable).Package -join ',') -ceq 'com.amazon.tv.launcher') 'explicit protected preset shows the relevant read-only rows'
    Check (@(Get-InventoryView $fixtures -Filter 'Ticked only' -HideOff -HideUnavailable).Count -eq 2) 'ticked view never loses a selected row behind a visibility toggle'
    $summary=Get-InventorySelectionSummary $fixtures $protected
    Check ($summary.Total -eq 4 -and $summary.Shown -eq 1 -and $summary.Selected -eq 2 -and $summary.OutsideView -eq 2) 'search does not modify selected packages and counts hidden ticks'
    # A mock uninstall receives a reviewed plan but a new snapshot with a changed app.
    $reviewedRow=$fixtures[0] | Select-Object *
    $reviewedRow | Add-Member -NotePropertyName Version -NotePropertyValue '1'
    $reviewedScan=[pscustomobject]@{Identity=[pscustomobject]@{Id='fixture';Fingerprint='fixture'};Rows=@($reviewedRow)}
    $uninstall=@(New-UninstallPlan $reviewedScan @($reviewedRow.Package))
    $script:driftRow=$reviewedRow | Select-Object *
    $script:driftScan=[pscustomobject]@{Identity=$reviewedScan.Identity;Rows=@($script:driftRow)}
    function Assert-DeviceReady {}
    function Get-DeviceIdentity {return $script:driftScan.Identity}
    function Get-DeviceScan {return $script:driftScan}
    $receipts=Join-Path $temp 'unexpected-receipts'
    foreach ($case in 'Version','Hidden','State') {
        $script:driftRow.Version='1';$script:driftRow.Hidden=$false;$script:driftRow.State=1
        switch ($case) {'Version' {$script:driftRow.Version='2'} 'Hidden' {$script:driftRow.Hidden=$true} 'State' {$script:driftRow.State=3}}
        $errorText=''
        try {$null=Invoke-UninstallPlan $reviewedScan $uninstall $receipts} catch {$errorText=$_.Exception.Message}
        Check ($errorText -like '*changed after review*No app was removed*' -and -not (Test-Path -LiteralPath $receipts)) "changed app $case cancels uninstall before receipt or TV writes"
    }
    $discover=Get-FunctionAst 'App/FireTV-Tidy.ps1' 'Start-TVDiscovery'

    Check (@(Calls $discover 'Find-NetworkTVEndpoints').Count -eq 1 -and @(Calls $discover 'Start-NetworkScan').Count -eq 0 -and @(Calls $discover 'Connect-NetworkTV').Count -eq 0) 'discovery stops at selection'
    Check (@(Calls $discover 'Save-TVEndpoints').Count -eq 0 -and @(Calls $discover 'Show-DisconnectedView').Count -eq 0 -and @(Calls $discover 'Set-TVEndpointChoices').Count -eq 1 -and @(Calls $discover 'Read-SavedTVEndpoints').Count -eq 0 -and @(Calls $discover 'Update-AddressScope').Count -eq 1) 'discovery publishes fresh results only; selection changes invalidate stale actions'
    $scope=Get-FunctionAst 'App/InterfacePanel.ps1' 'Update-AddressScope'
    Check ($scope.Extent.Text.Contains('$script:Rows=@()') -and @(Calls $scope 'Update-UndoWorkspace').Count -eq 1 -and @(Calls $scope 'Update-StartWorkspace').Count -eq 2 -and @(Calls $scope 'Invoke-TV').Count -eq 0) 'changing address clears old app rows and re-scopes actions without TV commands'
    $locator=Get-FunctionAst 'App/InterfacePanel.ps1' 'Show-TidyToolFinder'
    Check (@(Calls $locator 'Select-TidyPage').Count -eq 1 -and @(Calls $locator 'Run-Task').Count -eq 0 -and @(Calls $locator 'Start-NetworkScan').Count -eq 0 -and @(Calls $locator 'Invoke-ChangePlan').Count -eq 0) 'tool search only opens a chosen destination'
    $ui=Get-Content -LiteralPath (Join-Path $root 'App/InterfacePanel.ps1') -Raw
    Check ($ui.Contains('$script:MainPages=@($script:StartTab,$appsTab,$script:HomeSetupTab,$script:AdBlockTab,$undoTab,$script:WindowsSetupTab,$logTab)') -and -not $ui.Contains('@(''Restore'',''Restore'',$undoTab,88)') -and -not $ui.Contains("'Tools' 85")) 'Recovery page remains internal, not a primary Restore tab; other task routes preserved'
    $startRequest=Get-FunctionAst 'App/InterfacePanel.ps1' 'Request-StartMenuShortcut'
    Check (@(Calls $startRequest 'Confirm-Plan').Count -eq 1 -and @(Calls $startRequest 'Invoke-TV').Count -eq 0) 'Windows Start registration requires confirmation and has no TV command'
    & {
        $undoBody=Get-FunctionAst 'App/FireTV-Tidy.ps1' 'Undo-File'
        $restorableBody=Get-FunctionAst 'App/Maintenance.ps1' 'Get-RestorableTidyOperations'
        . ([scriptblock]::Create($restorableBody.Extent.Text))
        . ([scriptblock]::Create($undoBody.Extent.Text))
        function Read-TidyRecord {
            [pscustomobject]@{Operations=@(
                [pscustomobject]@{Status='Done';UndoStatus='Restored'}
                [pscustomobject]@{Status='Refused';UndoStatus=''}
            )}
        }
        function Confirm-Plan {throw 'A finished record must not show a review.'}
        function Assert-CurrentScan {throw 'A finished record must not read the TV.'}
        function Invoke-TidyUndo {throw 'A finished record must not write.'}
        function Suspend-AutomaticSetup {throw 'A finished record must not stop media watch.'}
        function Write-TidyLog {}
        Undo-File 'finished-fixture.json'
        Check ($script:TaskOutcome -like '*Nothing left to restore*') 'opening a completed undo record is a local no-op'
    }
    & {
        . ([scriptblock]::Create($startRequest.Extent.Text))
        $script:StartCalls=[Collections.Generic.List[string]]::new()
        $script:ManageStartMenu=[Func[string,string]]{param($mode) $script:StartCalls.Add($mode);return ('mock '+$mode)}
        $script:SetupStartNote=[pscustomobject]@{Text=''}
        function Write-TidyLog {}
        function Show-Problem([string]$Message) {throw $Message}
        $script:StartAnswer=$false
        function Confirm-Plan {return $script:StartAnswer}
        Request-StartMenuShortcut Add
        Check (($script:StartCalls -join ',') -ceq 'Describe') 'cancelled Start registration changes nothing'
        $script:StartAnswer=$true;Request-StartMenuShortcut Add
        Check (($script:StartCalls -join ',') -ceq 'Describe,Describe,Add') 'confirmed registration invokes only the PC action'
        Request-StartMenuShortcut Remove
        Check (($script:StartCalls -join ',') -ceq 'Describe,Describe,Add,Describe,Remove') 'removal has its own explicit confirmation'
    }
    $icon=[IO.File]::ReadAllBytes((Join-Path $root 'Windows/FireTVTidy.ico'))
    $sizes=@(for ($i=0;$i -lt [BitConverter]::ToUInt16($icon,4);$i++) {if ($icon[6+$i*16]) {[int]$icon[6+$i*16]} else {256}})
    Check (($sizes -join ',') -ceq '16,20,24,32,40,48,64,96,128,256') 'icon has native and scaled title-bar, task-switcher and shell frames'
    $win=Get-Content -LiteralPath (Join-Path $root 'Windows/Program.cs') -Raw
    Check ($win.Contains('GetManifestResourceStream("FireTVTidy.Window.ico")') -and $win.Contains('shell.AddParameter("WindowIcon", icon)') -and $win.Contains('SendMessageW(form.Handle, WM_GETICON')) 'icon is assigned from packaged art and the smoke tests its native window handles'
    $connect=Get-FunctionAst 'App/FireTV-Tidy.ps1' 'Start-NetworkScan'
    Check (@(Calls $connect 'Show-AutomaticSetupPreview').Count -eq 1 -and @(Calls $connect 'Start-AutomaticSetupUI').Count -eq 0 -and @(Calls $connect 'Invoke-ChangePlan').Count -eq 0) 'scan owns no reviewed writes'
    $preview=Get-FunctionAst 'App/InterfacePanel.ps1' 'Show-AutomaticSetupPreview'
    Check (@(Calls $preview 'Set-DwellRecommendedPreview').Count -eq 1 -and @(Calls $preview 'Start-AutomaticSetupUI').Count -eq 0 -and @(Calls $preview 'Save-AutomaticSetupPreferences').Count -eq 0) 'preview only reads'
    $apply=Get-FunctionAst 'App/InterfacePanel.ps1' 'Review-ManualAutomaticSetup'
    Check (@(Calls $apply 'Get-AutomaticSetupPreview').Count -eq 2 -and @(Calls $apply 'Confirm-Plan').Count -eq 1 -and @(Calls $apply 'Start-AutomaticSetupUI').Count -eq 1) 'manual apply performs confirmation and re-review'
    $watch=Get-FunctionAst 'App/InterfacePanel.ps1' 'Toggle-TidyMediaWatch'
    Check (@(Calls $watch 'Confirm-Plan').Count -eq 1 -and @(Calls $watch 'Invoke-AutomaticSetup').Count -eq 0) 'watch cannot run app or DNS setup'
    foreach($name in 'Start-PrivateDnsSetup','Start-LocalFilterSetup','Start-FilterNetworkRecovery'){
        $fn=Get-FunctionAst 'App/AdBlockingPanel.ps1' $name
        Check (@(Calls $fn 'Confirm-Plan').Count -eq 1) 'DNS write routes each require explicit confirmation'
    }
    $assets=(Get-Content (Join-Path $root 'Windows/PayloadFiles.json') -Raw|ConvertFrom-Json).Files
    Check ($assets.Count -eq 27 -and @($assets|Where-Object {$_ -ceq 'App/TidyApps.apk'}).Count -eq 1 -and -not @($assets|Where-Object {$_ -match '\.(?:apk|exe|cmd)$' -and $_ -cne 'App/TidyApps.apk'}).Count) 'only the first-party, pinned, foreground-only drawer bundled; no private APK, ADB executable or legacy launcher'
    Check (@($assets|Where-Object {$_ -like 'Licences/*'}).Count -eq 2) 'both required notices are embedded'
} finally {[IO.Directory]::Delete($temp,$true)}
Write-Output "Passed $script:checks executable workflow checks without devices."
