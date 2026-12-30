# Complete inventory views and a separate, data-deleting user-app uninstall workflow.
Set-StrictMode -Version 2.0
$script:SuggestionGroups=@()
function Import-SuggestionGroups([string]$Path) {
    $data=Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($data.schema -ne 1) {throw 'Unknown suggestion group format.'}
    foreach ($group in $data.groups) {foreach ($name in $group.packages) {Assert-PackageName $name}}
    $script:SuggestionGroups=@($data.groups)
}
function Get-UninstallEligibility($Metadata,[bool]$ProtectedContext=$false) {
    return ($null -ne $Metadata -and $Metadata.Installed -and $Metadata.DetailsRead -and
        $Metadata.Uid -ge 10000 -and $Metadata.State -ge 0 -and
        $Metadata.Flags -notmatch '\b(SYSTEM|UPDATED_SYSTEM_APP)\b' -and
        -not $Metadata.Persistent -and -not $Metadata.SystemUid -and -not $Metadata.InputHardware -and -not $ProtectedContext)
}
function Get-SuggestedPackageSet($Rows,[string[]]$FeatureIds=@()) {
    $set=@{}
    foreach ($row in $Rows) {if ($row.Suggested) {$set[$row.Package]=$true}}
    foreach ($id in $FeatureIds) {
        $group=@($script:SuggestionGroups | Where-Object id -CEQ $id)
        if ($group.Count -ne 1) {throw 'Unknown feature choice.'}
        foreach ($name in $group[0].packages) {$set[$name]=$true}
    }
    return $set
}
function Test-DwellDisplayOnlyApp($Row) {
    return ($null -ne $Row -and (($Row.PSObject.Properties['UninstalledForUser'] -and $Row.UninstalledForUser -eq $true) -or ($Row.PSObject.Properties['DisplayOnly'] -and $Row.DisplayOnly -eq $true)))
}
function Test-AppActionable($Row,[string]$Mode='Hide/disable') {
    if ($null -eq $Row -or (Test-DwellDisplayOnlyApp $Row) -or ($Row.PSObject.Properties['StateVerified'] -and -not $Row.StateVerified) -or ($Row.PSObject.Properties['InstalledForUserKnown'] -and (-not $Row.InstalledForUserKnown -or -not $Row.PSObject.Properties['InstalledForUser'] -or $Row.InstalledForUser -ne $true)) -or ($Row.PSObject.Properties['Metadata'] -and $null -ne $Row.Metadata -and $Row.Metadata.PSObject.Properties['Installed'] -and $Row.Metadata.Installed -ne $true) -or ($Row.PSObject.Properties['OemRefused'] -and $Row.OemRefused) -or ($Row.PSObject.Properties['Decision'] -and $Row.Decision -ceq 'Protected') -or (Get-HardProtection ([string]$Row.Package))) {return $false}
    if($Row.State -notin @(0,1,2,3,4)){return $false}
    if ($Mode -eq 'Uninstall user apps') {return [bool]$Row.CanUninstall}
    return ($Row.CanChange -and $Row.State -in @(0,1) -and -not $Row.Hidden)
}
# Staging is local to the current verified inventory; the existing write plans
# still re-read identity, eligibility and state and require separate review.
function Get-DwellStageSelection($Rows,[string[]]$Packages,[ValidateSet('Hide/disable','Uninstall user apps')][string]$Mode) {
    $wanted=@{};foreach($p in $Packages){$wanted[$p]=$true}
    return @(foreach($row in $Rows){if($wanted.ContainsKey($row.Package) -and -not (Get-HardProtection $row.Package) -and (Test-AppActionable $row $Mode)){$row.Package}})
}
function Get-DwellAppState($Row) {
    if($null -eq $Row){return 'Not verified'}
    if(Test-DwellDisplayOnlyApp $Row){
        if($Row.PSObject.Properties['InstalledForUserKnown'] -and $Row.InstalledForUserKnown -eq $true -and $Row.PSObject.Properties['InstalledForUser'] -and $Row.InstalledForUser -is [bool] -and -not $Row.InstalledForUser -and $Row.PSObject.Properties['Metadata'] -and $null -ne $Row.Metadata -and $Row.Metadata.PSObject.Properties['Installed'] -and $Row.Metadata.Installed -is [bool] -and -not $Row.Metadata.Installed){return 'Uninstalled for this user'}
        return 'Not verified'
    }
    if($Row.PSObject.Properties['StateVerified'] -and -not $Row.StateVerified){return 'Not verified'}
    if($Row.PSObject.Properties['InstalledForUserKnown'] -and (-not $Row.InstalledForUserKnown -or -not $Row.PSObject.Properties['InstalledForUser'] -or $Row.InstalledForUser -ne $true)){return 'Not verified'}
    if($Row.PSObject.Properties['Metadata'] -and ($null -eq $Row.Metadata -or ($Row.Metadata.PSObject.Properties['Installed'] -and $Row.Metadata.Installed -ne $true))){return 'Not verified'}
    if ($Row.Hidden -and (-not $Row.PSObject.Properties['HiddenRead'] -or $Row.HiddenRead)) {return 'Hidden'}
    if ($Row.State -in @(2,3,4)) {return 'Disabled'}
    if ($Row.State -in @(0,1)) {return 'Installed'}
    return 'Not verified'
}
function Test-DwellInstalledForUser($Row) {
    if($null -eq $Row -or (Test-DwellDisplayOnlyApp $Row)){return $false}
    if($Row.PSObject.Properties['InstalledForUserKnown']){
        return ($Row.InstalledForUserKnown -eq $true -and $Row.PSObject.Properties['InstalledForUser'] -and $Row.InstalledForUser -eq $true)
    }
    return ((Get-DwellAppState $Row) -cin @('Installed','Disabled','Hidden'))
}
function Get-DwellAppStateSortKey($Row) {
    switch -CaseSensitive (Get-DwellAppState $Row) {
        'Installed' {return 0};'Disabled' {return 1};'Hidden' {return 2};'Uninstalled for this user' {return 3};default {return 4}
    }
}
function Get-DwellFocusedAppAvailability($Row) {
    $state=Get-DwellAppState $Row
    $present=($null -ne $Row -and -not (Test-DwellDisplayOnlyApp $Row) -and $state -cin @('Installed','Disabled','Hidden'))
    $protected=($null -ne $Row -and (($Row.PSObject.Properties['OemRefused'] -and $Row.OemRefused) -or ($Row.PSObject.Properties['Decision'] -and $Row.Decision -ceq 'Protected') -or (Get-HardProtection ([string]$Row.Package))))
    return [pscustomobject]@{Copy=($null -ne $Row);AppSettings=($present -and -not $protected);Disable=(Test-AppActionable $Row 'Hide/disable');Uninstall=(Test-AppActionable $Row 'Uninstall user apps');Trial=($present -and -not $protected -and $Row.PSObject.Properties['TrialEligible'] -and $Row.TrialEligible -and $state -ceq 'Installed');State=$state}
}
function Get-DwellApplicableActionModes($Rows,$VisibleRows,[string]$CurrentMode='Hide/disable') {
    # A staged action is never changed because a filter/search changes the visible rows.
    if(@($Rows | Where-Object {$_.Checked -and (Test-AppActionable $_ $CurrentMode)}).Count){return @($CurrentMode)}
    $modes=@()
    foreach($mode in 'Hide/disable','Uninstall user apps'){
        if(@($VisibleRows|Where-Object {Test-AppActionable $_ $mode} | Select-Object -First 1).Count){$modes+=@($mode)}
    }
    return $modes
}
# Direct review uses all deliberately ticked apps (even outside the view), or
# the actual focused current scan row when there are no ticks. It NEVER silently
# drops an ineligible app, converts ticks, or changes the selected action.
function Test-DwellReviewSelectable($Row) {
    return ((Test-AppActionable $Row 'Hide/disable') -or (Test-AppActionable $Row 'Uninstall user apps'))
}
function Get-DwellReviewSelectionView($Rows,$VisibleRows) {
    $rows=@($Rows|Where-Object {$null -ne $_});$visible=@($VisibleRows|Where-Object {$null -ne $_})
    $eligible=@($visible|Where-Object {Test-DwellReviewSelectable $_})
    $selected=@($rows|Where-Object {$_.Checked -and (Test-DwellReviewSelectable $_)})
    $keys=@{};foreach($row in $visible){$keys[$row.Package]=$true}
    $outside=@($selected|Where-Object {-not $keys.ContainsKey($_.Package)}).Count
    $protected=@($visible|Where-Object {($_.PSObject.Properties['OemRefused'] -and $_.OemRefused) -or $_.Decision -ceq 'Protected' -or (Get-HardProtection $_.Package)}).Count
    return [pscustomobject]@{Total=$rows.Count;Shown=$visible.Count;Eligible=$eligible.Count;SelectRemaining=@($eligible|Where-Object {-not $_.Checked}).Count;Selected=$selected.Count;OutsideView=$outside;Protected=$protected}
}
function Get-DwellReviewChoiceText($Row) {
    if($Row.Checked -and (Test-DwellReviewSelectable $Row)){return 'Selected'}
    if(Test-DwellDisplayOnlyApp $Row){return 'No change available'}
    if($Row.PSObject.Properties['OemRefused'] -and $Row.OemRefused){return 'Protected by Fire OS'}
    if($Row.Decision -cin @('Protected','Review','Unavailable')){return Get-InventoryChoiceText $Row}
    return 'Keep'
}
function Copy-DwellReviewSelection($Previous,$Fresh) {
    if($null -eq $Previous -or $Previous.Identity.Id -cne $Fresh.Identity.Id -or $Previous.Identity.Fingerprint -cne $Fresh.Identity.Fingerprint){throw 'A selection cannot be carried to another TV or firmware.'}
    $picked=@{};foreach($row in $Previous.Rows){if($row.Checked){$picked[$row.Package]=$true}}
    foreach($row in $Fresh.Rows){$row.Checked=($picked.ContainsKey($row.Package) -and (Test-DwellReviewSelectable $row))}
}
function Get-DwellAppActionBlockReason($Row,[string]$Mode) {
    if($null -eq $Row){return 'No app selected.'}
    if(Get-HardProtection ([string]$Row.Package)){return 'Protected system, Home or recovery app; keep it available.'}
    if($Row.PSObject.Properties['OemRefused'] -and $Row.OemRefused){return 'Fire OS protected this app; no further removal is offered.'}
    $state=Get-DwellAppState $Row
    if($state -ceq 'Not verified'){return 'App state is not verified. Refresh the scan.'}
    if($Row.Decision -ceq 'Protected'){return 'Protected on this TV; keep it available.'}
    if($state -ceq 'Uninstalled for this user'){return 'Already uninstalled for this TV user.'}
    if($Mode -ceq 'Uninstall user apps' -and $Row.PSObject.Properties['InstallType'] -and $Row.InstallType -ceq 'System app'){return 'Preinstalled system app. Use Preinstalled apps only if an optional removal is available.'}
    if($Mode -ceq 'Hide/disable' -and $state -cin @('Disabled','Hidden')){return 'Already off or hidden on the TV.'}
    return 'This action is unavailable for the verified package on this TV.'
}
function Get-DwellDirectReviewSelection($Rows,$Focused,[ValidateSet('Hide/disable','Uninstall user apps')][string]$Mode) {
    $rows=@($Rows|Where-Object {$null -ne $_})
    $checked=@($rows|Where-Object Checked)
    $picked=@($checked)
    if(-not $picked.Count -and $null -ne $Focused){
        # Reference identity matters: a row from an older scan cannot become a
        # valid target even if its package name is reused.
        $actual=@($rows|Where-Object {$_.Package -ceq $Focused.Package})
        if($actual.Count -eq 1 -and [object]::ReferenceEquals($actual[0],$Focused)){$picked=@($actual[0])}
    }
    $blocked=@(foreach($row in $picked){
        if(-not (Test-AppActionable $row $Mode)){
            [pscustomobject]@{Package=$row.Package;Label=$row.Label;Reason=(Get-DwellAppActionBlockReason $row $Mode)}
        }
    })
    $message=if(-not $picked.Count){'Select an app or tick apps first.'}
      elseif($blocked.Count){(($blocked|Select-Object -First 3|ForEach-Object {$_.Label+': '+$_.Reason}) -join ' ')+$(if($blocked.Count -gt 3){' '+($blocked.Count-3)+' more apps are also ineligible.'})}
      else{''}
    return [pscustomobject]@{CanReview=($picked.Count -gt 0 -and -not $blocked.Count);Count=$picked.Count;UsesTicks=($checked.Count -gt 0);Packages=@($picked|ForEach-Object Package);Blocked=$blocked;Reason=$message}
}
function Get-DwellAppSelectionView($Rows,$VisibleRows,[string]$Mode='Hide/disable') {
    $rows=@($Rows|Where-Object {$null -ne $_});$visible=@($VisibleRows|Where-Object {$null -ne $_})
    $eligible=@($visible|Where-Object {Test-AppActionable $_ $Mode})
    $selected=@($rows|Where-Object {$_.Checked -and (Test-AppActionable $_ $Mode)})
    $visibleKeys=@{};foreach($r in $visible){$visibleKeys[$r.Package]=$true}
    $other=@($selected|Where-Object {-not $visibleKeys.ContainsKey($_.Package)}).Count
    $protected=@($visible|Where-Object {($_.PSObject.Properties['OemRefused'] -and $_.OemRefused) -or ($_.PSObject.Properties['Decision'] -and $_.Decision -ceq 'Protected') -or (Get-HardProtection $_.Package)}).Count
    $verb=if($Mode -ceq 'Uninstall user apps'){'uninstall'}else{'turn off'}
    return [pscustomobject]@{Total=$rows.Count;Shown=$visible.Count;Eligible=$eligible.Count;SelectRemaining=@($eligible|Where-Object {-not $_.Checked}).Count;Selected=$selected.Count;OutsideView=$other;Protected=$protected;Verb=$verb}
}
function Get-DwellDisplayedAppState($Row) {
    $state=Get-DwellAppState $Row
    if($state -ceq 'Installed'){if($Row.PSObject.Properties['HiddenRead'] -and -not $Row.HiddenRead){return 'Installed · On; visibility not verified'};return 'Installed · On'}
    if($state -ceq 'Hidden'){return 'Hidden on TV lists'}
    if($state -ceq 'Disabled'){return 'Disabled on TV'}
    if($state -ceq 'Not verified' -and (Test-DwellInstalledForUser $Row)){return 'Installed - state not verified'}
    return $state
}
function Get-DwellProposedAction($Row,[string]$Mode,[string]$Method='Disable') {
    if (Test-DwellDisplayOnlyApp $Row){return 'No change available'}
    if ($Row.PSObject.Properties['OemRefused'] -and $Row.OemRefused){return 'Protected by Fire OS'}
    if ($Row.Checked -and (Test-AppActionable $Row $Mode)) {
        if ($Mode -ceq 'Uninstall user apps') {return 'Remove'}
        if ($Method -ceq 'Hide') {return 'Hide'}
        return 'Disable'
    }
    if($Row.Decision -cin @('Protected','Review','Unavailable')){return (Get-InventoryChoiceText $Row)}
    return 'Keep'
}
# The desktop edits the installed package for this TV user, not the launcher's local tile.
# Preserve the engine's internal enums; show the precise observed firmware method.
function Get-DwellActionPresentation([string]$Mode='Hide/disable',[string]$Method='', [int]$Count=0) {
    $noun=if($Count -eq 1){'app'}else{'apps'}
    $scope='Hide a tile only: on Dwell Home, Settings > Manage apps > Hide from Home. Its installed state is unchanged.'
    if($Mode -ceq 'Uninstall user apps'){
        return [pscustomobject]@{ModeText='Uninstall for this user';CellText='Uninstall';Column='Uninstall for user';Verb='uninstall for this user';Review=$(if($Count -gt 0){"Review uninstalling $Count $noun…"}else{'Review selected apps…'});Effect='Deletes app data for this user. Cleanup Undo cannot restore it; reinstalling may not recover the data.';HomeOnly=$scope}
    }
    if($Method -ceq 'Hide'){
        return [pscustomobject]@{ModeText='Hide on TV lists (legacy)';CellText='Hide on TV';Column='Hide on TV lists';Verb='hide on TV lists';Review=$(if($Count -gt 0){"Review hiding $Count $noun…"}else{'Review selected apps…'});Effect='Legacy Android hiding affects normal TV app lists, not just Dwell. App data stays; Undo can review restoring the recorded visible state if the TV permits.';HomeOnly=$scope}
    }
    if($Method -ceq 'Disable'){
        return [pscustomobject]@{ModeText='Disable on TV';CellText='Disable';Column='Disable on TV';Verb='disable on TV';Review=$(if($Count -gt 0){"Review disabling $Count $noun…"}else{'Review selected apps…'});Effect='Stops the installed app for this TV user. App data stays; Undo can review restoring the recorded enabled state if the TV permits.';HomeOnly=$scope}
    }
    return [pscustomobject]@{ModeText='Turn off on TV';CellText='';Column='TV action';Verb='turn off on TV';Review='Review selected apps…';Effect='Connect and scan first to determine supported TV package actions.';HomeOnly=$scope}
}
function Get-DwellDisplayedProposedAction($Row,[string]$Mode,[string]$Method) {
    $state=Get-DwellProposedAction $Row $Mode $Method
    if($state -ceq 'Remove'){return 'Uninstall for this user'}
    if($state -ceq 'Hide'){return 'Hide on TV lists'}
    if($state -ceq 'Disable'){return 'Disable on TV'}
    return $state
}
function Get-InventorySelectionSummary($Rows,$VisibleRows) {
    $visible=@{};foreach ($row in $VisibleRows) {$visible[$row.Package]=$true}
    $selected=@($Rows | Where-Object Checked);$outside=@($selected | Where-Object {-not $visible.ContainsKey($_.Package)}).Count
    return [pscustomobject]@{Total=@($Rows).Count;Shown=@($VisibleRows).Count;Selected=$selected.Count;OutsideView=$outside}
}
function Copy-EligibleSelection($Previous,$Fresh,[string]$Mode='Hide/disable') {
    if ($null -eq $Previous -or $Previous.Identity.Id -cne $Fresh.Identity.Id -or $Previous.Identity.Fingerprint -cne $Fresh.Identity.Fingerprint) {throw 'A selection cannot be carried to another TV or firmware.'}
    $selected=@{};foreach ($row in $Previous.Rows) {if ($row.Checked) {$selected[$row.Package]=$true}}
    foreach ($row in $Fresh.Rows) {$row.Checked=($selected.ContainsKey($row.Package) -and (Test-AppActionable $row $Mode))}
}
function Get-InventoryChoiceText($Row) {
    switch ($Row.Decision) {
        'Protected' {return 'Keep on'}
        'Review' {return 'Review first'}
        'Unavailable' {if ($Row.PSObject.Properties['KnownRefused'] -and $Row.KnownRefused) {return 'Previously refused'};return 'Unavailable'}
        default {return $Row.Decision}
    }
}
function Get-TidySearchTerms([string]$Query) {
    return @($Query.Trim() -split '\s+' | Where-Object {$_})
}
function Test-TidySearchTerms([string]$Text,[string[]]$Terms) {
    foreach ($term in $Terms) {if ($Text.IndexOf($term,[StringComparison]::OrdinalIgnoreCase) -lt 0) {return $false}}
    return $true
}
# UI-only inventory scopes. Do not change engine eligibility or hide packages by
# guessed label. Only exact well-known launcher IDs and actually reported valid
# system HOME components are recognised. Unknown or actionable system records
# stay available; protected background system rows move to the full inventory.
function Get-DwellReportedLauncherPackages($Scan) {
    $known=New-Object 'System.Collections.Generic.Dictionary[string,bool]' ([StringComparer]::Ordinal)
    if($null -eq $Scan){return ,$known}
    foreach($property in @('HomeResolverComponent','ReportedHomeComponents')){
        if(-not $Scan.PSObject.Properties[$property]){continue}
        foreach($component in @($Scan.$property)){
            $value=[string]$component
            if($value -cmatch '\A([A-Za-z][A-Za-z0-9_.]{0,159})/[A-Za-z_.$][A-Za-z0-9_.$]{0,159}\z' -and $Matches[1] -cne 'android'){$known[$Matches[1]]=$true}
        }
    }
    return ,$known
}
function Test-DwellLauncherInventoryRow($Row,$Reported=@{}) {
    if($null -eq $Row){return $false}
    $package=[string]$Row.Package
    # Exact package IDs from existing hard-protection list, not arbitrary name
    # matches such as "Launcher" or Amazon's unrelated web-app launcher.
    return ($package -cin @('org.firetvtidy.apps','com.amazon.tv.launcher','com.google.android.apps.tv.launcherx','com.spocky.projengmenu','me.efesser.flauncher','com.gathin.tvhome','com.ansub.tvhome','io.github.toolicious.homeonfire','com.wolf.firelauncher','com.wolf.launcher','com.wolf.lm') -or ($null -ne $Reported -and $Reported.ContainsKey($package)))
}
function Test-DwellOrdinaryInventoryRow($Row,$Reported=@{}) {
    if(Test-DwellLauncherInventoryRow $Row $Reported){return $false}
    if($Row.InstallType -cne 'System app'){return $true}
    if($Row.PSObject.Properties['RequestedVisible'] -and $Row.RequestedVisible){return $true}
    if((Test-AppActionable $Row 'Hide/disable') -or (Test-AppActionable $Row 'Uninstall user apps')){return $true}
    # Never infer that an unreadable or unknown system row is background.
    if($Row.Decision -ceq 'Protected' -and (Get-HardProtection ([string]$Row.Package))){return $false}
    return $true
}
function Get-DwellInventoryFilterChoices([bool]$Expanded,[bool]$HasLaunchers,[string]$Prior='Apps') {
    $normal=@('Apps','All apps','Installed apps','Disabled apps','Hidden apps','Uninstalled for this user','Eligible for changes','Disable candidates','Uninstall candidates','Suggested','Selected apps')
    $advanced=@('Enabled apps','Not verified','User apps','System apps','Optional','Review','Protected','Unavailable','Refused on this TV','Off / hidden')
    if($HasLaunchers){$normal=@($normal[0],$normal[1],'Launchers')+@($normal[2..($normal.Count-1)])}
    if($Expanded){return @($normal+$advanced)}
    # Collapsing advanced controls never changes an active advanced view.
    if($Prior -cin $advanced){return @($normal+$Prior)}
    return @($normal)
}
function Get-DwellScopedInventory($Rows,[string]$Filter,$Reported=@{}) {
    # "All apps" is the explicit complete inventory; the default "Apps" and
    # routine state filters exclude launchers and confirmed protected system rows.
    if($Filter -ceq 'Launchers'){
        return @($Rows|Where-Object {(Test-DwellLauncherInventoryRow $_ $Reported) -and (Test-DwellInstalledForUser $_)})
    }
    if($Filter -cin @('All apps','System apps','Protected','Selected apps','Ticked only','Not verified','Refused on this TV','Unavailable')){
        return @($Rows)
    }
    return @($Rows|Where-Object {Test-DwellOrdinaryInventoryRow $_ $Reported})
}
function Test-DwellHasOtherLaunchers($Scan) {
    if($null -eq $Scan){return $false}
    $reported=Get-DwellReportedLauncherPackages $Scan
    return [bool]@($Scan.Rows|Where-Object {$_.Package -cnotin @('org.firetvtidy.apps','com.amazon.tv.launcher') -and (Test-DwellInstalledForUser $_) -and (Test-DwellLauncherInventoryRow $_ $reported)}|Select-Object -First 1).Count
}
function Test-DwellHasInstalledPackage($Scan,[string]$Package){
    return ($null -ne $Scan -and [bool]@($Scan.Rows|Where-Object {$_.Package -ceq $Package -and (Test-DwellInstalledForUser $_)}|Select-Object -First 1).Count)
}
function Test-DwellHasOpenablePackage($Scan,[string]$Package){
    return ($null -ne $Scan -and [bool]@($Scan.Rows|Where-Object {$_.Package -ceq $Package -and (Get-DwellAppState $_) -ceq 'Installed'}|Select-Object -First 1).Count)
}
function Get-InventoryViewScope([string]$Filter,[string]$Search) {
    $terms=@(Get-TidySearchTerms $Search)
    # An explicit state preset may reveal relevant rows; text search never overrides visibility filters.
    return [pscustomobject]@{
        Terms=$terms
        RevealOff=($Filter -in @('Installed apps','Enabled apps','Disabled apps','Hidden apps','Uninstalled for this user','Not verified','Eligible for selected action','Available actions','Uninstall candidates','Disable candidates','Eligible for changes','Off / hidden','Ticked only','Selected apps','Launchers'))
        RevealUnavailable=($Filter -in @('Installed apps','Enabled apps','Disabled apps','Hidden apps','Uninstalled for this user','Not verified','Eligible for selected action','Available actions','Uninstall candidates','Disable candidates','Eligible for changes','Off / hidden','Refused on this TV','Protected','Review','Unavailable','Ticked only','Selected apps','Launchers'))
    }
}
function Get-InventoryView {
    param($Rows,[string]$Filter='All apps',[string]$Search='',[string]$Sort='Category, then name',[string[]]$FeatureIds=@(),[switch]$HideUnavailable,[switch]$HideOff,[switch]$SelectionFirst,[ValidateSet('Hide/disable','Uninstall user apps')][string]$Mode='Hide/disable')
    $suggested=Get-SuggestedPackageSet $Rows $FeatureIds
    $scope=Get-InventoryViewScope $Filter $Search
    $selected=foreach ($row in $Rows) {
        $actualState=Get-DwellAppState $row
        $requestedVisible=($Mode -ceq 'Hide/disable' -and $row.PSObject.Properties['RequestedVisible'] -and $row.RequestedVisible)
        if ($HideOff -and -not $scope.RevealOff -and ($actualState -cin @('Hidden','Disabled'))) {continue}
        if ($HideUnavailable -and -not $scope.RevealUnavailable -and -not $(if($SelectionFirst){Test-DwellReviewSelectable $row}else{Test-AppActionable $row $Mode})) {continue}
        $include=switch ($Filter) {
            'Apps' {$true}
            'Launchers' {$true}
            'All apps' {$true}
            'User apps' {$row.InstallType -eq 'User app'}
            'System apps' {$row.InstallType -eq 'System app'}
            'Installed apps' {Test-DwellInstalledForUser $row}
            'Enabled apps' {$actualState -ceq 'Installed'}
            'Disabled apps' {$actualState -ceq 'Disabled'}
            'Hidden apps' {$actualState -ceq 'Hidden'}
            'Uninstalled for this user' {$actualState -ceq 'Uninstalled for this user'}
            'Not verified' {$actualState -ceq 'Not verified'}
            'Eligible for selected action' {Test-AppActionable $row $Mode}
            'Available actions' {Test-AppActionable $row $Mode}
            'Uninstall candidates' {Test-AppActionable $row 'Uninstall user apps'}
            'Disable candidates' {Test-AppActionable $row 'Hide/disable'}
            'Eligible for changes' {Test-DwellReviewSelectable $row}
            'Off / hidden' {$actualState -cin @('Disabled','Hidden')}
            'Refused on this TV' {$row.PSObject.Properties['KnownRefused'] -and $row.KnownRefused}
            'Suggested' {$suggested.ContainsKey($row.Package) -or $requestedVisible}
            'Ticked only' {$row.Checked -and -not (Test-DwellDisplayOnlyApp $row)}
            'Selected apps' {$row.Checked -and -not (Test-DwellDisplayOnlyApp $row)}
            default {$row.Decision -eq $Filter}
        }
        if (-not $include) {continue}
        if ($scope.Terms.Count -and -not (Test-TidySearchTerms ($row.Label+' '+$row.Package+' '+$row.Category+' '+$row.Description+' '+$row.InstallType+' '+$row.StateLabel+' '+(Get-DwellDisplayedAppState $row)+' '+(Get-InventoryChoiceText $row)) $scope.Terms)) {continue}
        $row
    }
    switch ($Sort) {
        'Name' {return @($selected | Sort-Object Label,Package)}
        'Package' {return @($selected | Sort-Object Package)}
        'State, then name' {return @($selected | Sort-Object @{Expression={Get-DwellAppStateSortKey $_}},Label,Package)}
        'Eligible first' {return @($selected | Sort-Object @{Expression={if($(if($SelectionFirst){Test-DwellReviewSelectable $_}else{Test-AppActionable $_ $Mode})){0}else{1}}},@{Expression={Get-DwellAppStateSortKey $_}},Label,Package)}
        'User/system, then name' {return @($selected | Sort-Object InstallType,Label)}
        default {return @($selected | Sort-Object Category,Label,Package)}
    }
}
function New-UninstallPlan($Scan,[string[]]$Packages) {
    $map=@{};foreach ($row in $Scan.Rows) {$map[$row.Package]=$row}
    $operations=New-Object 'System.Collections.Generic.List[object]'
    foreach ($name in @($Packages | Select-Object -Unique)) {
        Assert-PackageName $name
        if (-not $map.ContainsKey($name) -or -not $map[$name].CanUninstall -or (Get-HardProtection $name)) {throw "Uninstall is blocked for $name. Only readable, unprotected user apps are offered here."}
        $row=$map[$name]
        $version=if ($row.PSObject.Properties['Version']) {[string]$row.Version} else {''}
        $operations.Add([pscustomobject]@{Package=$name;Label=$row.Label;Status='Pending';Error='';BeforeState=$row.State;BeforeHidden=$row.Hidden;BeforeVersion=$version})
    }
    if (-not $operations.Count) {throw 'Tick the user apps you want to uninstall first.'}
    return $operations.ToArray()
}
function Invoke-UninstallPlan($Scan,$Operations,[string]$ReceiptRoot) {
    Assert-DeviceReady
    $fresh=Get-DeviceScan
    if ($fresh.Identity.Id -ne $Scan.Identity.Id -or $fresh.Identity.Fingerprint -ne $Scan.Identity.Fingerprint) {throw 'The TV changed since the uninstall review.'}
    $names=@($Operations | ForEach-Object {$_.Package})
    $checked=@(New-UninstallPlan $fresh $names)
    if ($checked.Count -ne @($Operations).Count) {throw 'The uninstall list changed after review. No app was removed.'}
    for ($i=0;$i -lt $checked.Count;$i++) {
        $before=$Operations[$i];$now=$checked[$i]
        if ($before.Package -cne $now.Package -or $before.BeforeState -ne $now.BeforeState -or
            $before.BeforeHidden -ne $now.BeforeHidden -or $before.BeforeVersion -cne $now.BeforeVersion) {
            throw ('An app version or state changed after review: '+$now.Label+'. No app was removed. Open Review uninstall again.')
        }
    }
    $path=Join-Path (Join-Path $ReceiptRoot $fresh.Identity.Id.Substring(0,16)) ([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')+'-'+[Guid]::NewGuid().ToString('N').Substring(0,8)+'.json')
    $record=[pscustomobject]@{Schema=1;Kind='UninstallUserApps';CreatedUtc=[DateTime]::UtcNow.ToString('o');Identity=$fresh.Identity;Operations=$checked;Finished=$false;Undo='No automatic Undo or data backup. Reinstall through a trusted source if wanted; deleted app data may be lost.'}
    Write-AtomicJson $path $record
    foreach ($op in $record.Operations) {
        if ($script:CancelRequested) {break}
        $identity=Get-DeviceIdentity
        if ($identity.Id -ne $fresh.Identity.Id -or $identity.Fingerprint -ne $fresh.Identity.Fingerprint) {throw 'The selected device changed. Remaining uninstalls were not sent.'}
        $meta=Get-LivePackageMetadata $op.Package
        if((Get-Command Test-FreeviewDynamicProtected -ErrorAction SilentlyContinue) -and (Test-FreeviewDynamicProtected $op.Package $identity)){throw 'A Freeview-associated package requires its own reversible review. Uninstall was not sent.'}
        $active=Get-ActiveAccessibilityPackages
        $protected=((Get-HardProtection $op.Package) -or $op.Package -in $fresh.HomeCandidates -or $active.ContainsKey($op.Package))
        if (-not (Get-UninstallEligibility $meta ([bool]$protected))) {throw 'The app is no longer an eligible user app. Remaining uninstalls were not sent.'}
        Assert-ExpectedDeviceIdentity $fresh.Identity
        Update-TidyUI
        if ($script:CancelRequested) {Write-TidyLog 'Stopped before uninstall began. No further app was removed.';break}
        $op.Status='Attempting';Write-AtomicJson $path $record
        Write-TidyLog "Uninstalling user app (deletes its data): $($op.Label)"
        try {
            $result=Invoke-TV "pm uninstall --user 0 $($op.Package)" -TimeoutSeconds 120 -AllowFailure
            $all=ConvertFrom-PackageDump (Invoke-TV 'dumpsys package' -TimeoutSeconds 90).Out
            Assert-ExpectedDeviceIdentity $fresh.Identity
            if (-not $all.ContainsKey('android') -or -not $all['android'].Installed) {throw 'The inventory could not be read after uninstall.'}
            $stillInstalled=($all.ContainsKey($op.Package) -and $all[$op.Package].Installed)
            if (-not $stillInstalled -and $result.Code -eq 0 -and $result.Out -match '(?m)^Success\s*$') {
                $op.Status='Removed';Write-TidyLog "Verified removed for user 0: $($op.Label)"
            } elseif ($stillInstalled) {
                $op.Status='Refused';$op.Error=($result.Out+' '+$result.Error).Trim();Write-TidyLog "Uninstall refused; app still installed: $($op.Label)"
            } else {throw 'Package absence was observed without a successful uninstall response. Check the TV before retrying.'}
            Write-AtomicJson $path $record
        } catch {
            $op.Status='Unconfirmed';$op.Error=$_.Exception.Message;Write-AtomicJson $path $record
            throw "Uninstall result is unconfirmed. Stop and check the saved receipt before retrying. $($_.Exception.Message)"
        }
    }
    $record.Finished=(@($record.Operations | Where-Object Status -notin @('Removed','Refused')).Count -eq 0);Write-AtomicJson $path $record
    $removed=@($record.Operations | Where-Object Status -eq 'Removed').Count
    $refused=@($record.Operations | Where-Object Status -eq 'Refused').Count
    $pending=@($record.Operations | Where-Object Status -eq 'Pending').Count
    Write-TidyLog "Uninstall result: $removed verified removed; $refused refused; $pending not attempted. This is separate from cleanup Undo. Receipt: $path"
    return $path
}

# Deliberately separate from normal hide/disable and data-deleting user app uninstall.
# Only reviewed optional launcher/frontends can be removed for user 0. The firmware
# APK must remain, and install-existing must be advertised by the current TV.
$script:RetainedOptionalApps=[ordered]@{
    'com.amazon.smarthomemapviewapp'='Smart home dashboard'
    'com.amazon.spiderpork'='Amazon Luna'
    'com.amazon.tv.earlyaccess'='Amazon TV Early Access'
    'com.amazon.hedwig'='Amazon News'
    'com.amazon.firebat'='Prime Video'
    'uk.co.uktv.dave'='U (UKTV Play)'
}
function Test-RetainedRemovalHelp([string]$Text) {
    $Text=$Text.Replace("`r`n","`n")
    if($Text -match '(?i)permission denial|permission denied|SecurityException|cannot find service'){return $false}
    # Android 11 AOSP wraps PACKAGE onto the immediate next usage line.
    # Accept a single-line equivalent, not flags from unrelated help paragraphs.
    $u=@([regex]::Matches($Text,'(?mi)^[ \t]*(?:pm[ \t]+)?uninstall[ \t]+([^\r\n]+)(?:\r?\n[ \t]+(PACKAGE(?:[ \t]+\[SPLIT(?:\.\.\.)?\])?)[ \t]*)?$'))
    $i=@([regex]::Matches($Text,'(?mi)^[ \t]*(?:pm[ \t]+)?install-existing[ \t]+([^\r\n]+)(?:\r?\n[ \t]+((?:\[[A-Za-z-]+\][ \t]+)*PACKAGE)[ \t]*)?$'))
    if($u.Count -ne 1 -or $i.Count -ne 1){return $false}
    $uninstall=$u[0].Groups[1].Value+' '+$u[0].Groups[2].Value
    $install=$i[0].Groups[1].Value+' '+$i[0].Groups[2].Value
    return ($uninstall -match '(?<!\S)\[-k\]' -and $uninstall -match '\[--user\s+[^\]]+\]' -and $uninstall -match '\bPACKAGE\b' -and
        $install -match '\[--user\s+[^\]]+\]' -and $install -match '\bPACKAGE\b')
}
# AOSP Android 11 PackageManagerShellCommand delegates help to
# BasicShellCommandHandler.handleDefaultCommands, which prints help and returns
# -1 (ADB shell exit 255). Only this read-only command accepts that exit code;
# require the normal header, clean stderr and full exact usage for both routes.
# https://android.googlesource.com/platform/frameworks/base/+/refs/heads/android11-mainline-release/core/java/android/os/BasicShellCommandHandler.java
# Cache syntax evidence in this PC process only, for previews of the exact TV
# and firmware. Live package/identity checks always remain fresh, and all
# write/restore preflight checks request fresh help regardless of the cache.
$script:RetainedHelpPreviewCache=@{}
$script:RetainedPreviewWatch=$null
function Get-RetainedReadTimeout([int]$Requested) {
    if($null -eq $script:RetainedPreviewWatch){return $Requested}
    $left=18-$script:RetainedPreviewWatch.Elapsed.TotalSeconds
    if($left -lt 1){throw 'The TV did not return a reliable retained app preview within its time budget. No app was changed.'}
    return [int][Math]::Min($Requested,[Math]::Min(8,[Math]::Floor($left)))
}
function Test-RetainedHelpReply($Reply) {
    if($null -eq $Reply -or $Reply.Code -notin @(0,255) -or ([string]$Reply.Error).Trim()){return $false}
    $text=[string]$Reply.Out
    if($text -cnotmatch '\A\s*Package manager \(package\) commands:[ \t]*(?:\r?\n|\z)' -or
        $text -match '(?im)^\s*(?:Error:|Failure\[|SecurityException|Permission Denial|Exception occurred|Remote exception:|Unknown command:)' -or
        $text -match '(?i)permission denial|permission denied|SecurityException|cannot find service'){return $false}
    return (Test-RetainedRemovalHelp $text)
}
function Assert-RetainedHelp($Identity,[switch]$Preview) {
    $key=[string]$Identity.Id+"`n"+[string]$Identity.Fingerprint+"`n"+[string]$Identity.SDK
    if($Preview -and $script:RetainedHelpPreviewCache.ContainsKey($key)){return}
    $reply=Invoke-TV 'pm help' -TimeoutSeconds (Get-RetainedReadTimeout 90) -AllowFailure
    if(-not (Test-RetainedHelpReply $reply)){throw 'The TV does not advertise both keep-data user removal and install-existing in reliable help. This method is unavailable.'}
    if($Preview){$script:RetainedHelpPreviewCache[$key]=$true}
}
function Assert-RetainedRemovalIdentity($Identity) {
    if($null -eq $Identity -or $Identity.SDK -ne 30 -or [string]$Identity.Manufacturer -notmatch '^(?i:Amazon(?:\.com)?(?:,?\s+Inc\.?)?)$' -or
        [string]$Identity.Model -notmatch '^AFT[A-Za-z0-9_.-]+$' -or [string]$Identity.Id -cnotmatch '^[0-9a-f]{64}$' -or
        -not [string]$Identity.Fingerprint){throw 'This optional removal is restricted to a verified Android API 30 Amazon Fire TV.'}
}
function Get-RetainedRemovalRead([string]$Command,[int]$Timeout=90) {
    $result=Invoke-TV $Command -TimeoutSeconds (Get-RetainedReadTimeout $Timeout) -AllowFailure
    if($result.Code -ne 0 -or [string]$result.Error -or [string]$result.Out -match '(?im)^(?:Error:|Failure\[|SecurityException|Permission Denial|Exception:)'){throw ('The TV did not return a reliable read for '+$Command+'. No app was changed.')}
    return [string]$result.Out
}
function Get-RetainedPackageBlocks([string]$Dump) {
    $Dump=$Dump.Replace("`r`n","`n")
    $section=[regex]::Match($Dump,'(?ms)^Packages:[ \t]*\r?\n(.*?)(?=^[^ \t\r\n]|\z)')
    if(-not $section.Success){throw 'Live package inventory is missing.'}
    $entries=@{}
    foreach($m in [regex]::Matches($section.Groups[1].Value,'(?ms)^  Package \[([^\]]+)\][^\n]*\n(.*?)(?=^  Package \[|\z)')){
        $name=$m.Groups[1].Value;Assert-PackageName $name
        if($entries.ContainsKey($name)){throw 'Duplicate live package details.'}
        $entries[$name]=$m.Groups[2].Value
    }
    if(-not $entries.ContainsKey('android')){throw 'The live package inventory is incomplete.'}
    return $entries
}
function Test-RetainedReadOnlyCodePath([string]$Path,[string]$Mounts) {
    # Refuse /data APKs, unusual paths, writable mounts, bind mounts onto them,
    # missing mount data, root-only app paths, and noncanonical path segments.
    if($Path -cnotmatch '^/(?:system(?:_ext)?|product|vendor|odm|oem)/(?:app|priv-app)/[A-Za-z0-9_.+-]+(?:/[A-Za-z0-9_.+-]+)*$' -or $Path -match '(?:^|/)\.{1,2}(?:/|$)'){return $false}
    $longest='';$opts=''
    foreach($line in ($Mounts -split "`n")){
        $parts=@($line.Trim() -split '\s+')
        if($parts.Count -lt 4){continue}
        $point=$parts[1]
        if($point -match '\\' -or -not $point.StartsWith('/')){continue}
        $prefix=if($point -ceq '/'){ '/'}else{$point.TrimEnd('/')+'/'}
        if(($Path -ceq $point -or $Path.StartsWith($prefix,[StringComparison]::Ordinal)) -and $point.Length -ge $longest.Length){
            if($point.Length -eq $longest.Length -and $longest -and $opts -cne $parts[3]){return $false}
            $longest=$point;$opts=$parts[3]
        }
    }
    return ($longest -and $opts -cmatch '(?:^|,)ro(?:,|$)' -and $opts -cnotmatch '(?:^|,)rw(?:,|$)')
}
function ConvertFrom-RetainedPathList([string]$Text) {
    $map=@{}
    foreach($line in ($Text -split "`n")){
        $line=$line.Trim();if(-not $line){continue}
        if($line -cnotmatch '^package:(/[^=\r\n]+)=(android|[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)+)$'){throw 'The retained firmware APK path list was unreadable.'}
        $path=$Matches[1];$name=$Matches[2]
        if($map.ContainsKey($name)){throw 'The retained firmware APK list contains duplicate app entries.'}
        $map[$name]=$path
    }
    if(-not $map.ContainsKey('android')){throw 'The retained firmware APK list is incomplete.'}
    return $map
}
function Get-RetainedHomePackages {
    $packages=@{}
    foreach($verb in @('resolve-activity','query-activities')){
        $text=Get-RetainedRemovalRead ('cmd package '+$verb+' --brief --user 0 -a android.intent.action.MAIN -c android.intent.category.HOME')
        $found=0
        foreach($line in ($text -split "`n")){
            $l=$line.Trim();if(-not $l){continue}
            if($l -cmatch '^(android|[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)+)/[A-Za-z0-9_.$]+$'){$packages[$Matches[1]]=$true;$found++;continue}
            if($l -match '^(?:\d+ activities? found:|Activity #\d+:|priority=-?\d+\b.*)$'){continue}
            throw 'The current Home activity list could not be verified.'
        }
        if($found -lt 1 -or ($verb -ceq 'resolve-activity' -and $found -ne 1)){throw 'The current Home activity list could not be verified.'}
    }
    return $packages
}
function Get-RetainedRemovalContext($Identity,[switch]$Preview) {
    $previousWatch=$script:RetainedPreviewWatch
    if($Preview){$script:RetainedPreviewWatch=[Diagnostics.Stopwatch]::StartNew()}
    try{
    Assert-RetainedRemovalIdentity $Identity;Assert-DeviceReady;Assert-ExpectedDeviceIdentity $Identity;Assert-TidyWriteContinue
    if((Get-RetainedRemovalRead 'am get-current-user').Trim() -cne '0'){throw 'User 0 is not the active Fire TV user; this reviewed method is unavailable.'}
    Assert-RetainedHelp $Identity -Preview:$Preview
    $dump=Get-RetainedRemovalRead 'dumpsys package'
    $blocks=Get-RetainedPackageBlocks $dump;$meta=ConvertFrom-PackageDump $dump
    if(-not $meta.ContainsKey('android') -or -not $meta['android'].Installed){throw 'The live inventory is incomplete.'}
    $installed=ConvertFrom-PackageList (Get-RetainedRemovalRead 'pm list packages --user 0')
    if(-not $installed.ContainsKey('com.amazon.tv.launcher')){throw 'The stock Fire TV Home package is missing.'}
    $third=ConvertFrom-PackageList (Get-RetainedRemovalRead 'pm list packages -3 --user 0') -AllowEmpty
    $disabled=ConvertFrom-PackageList (Get-RetainedRemovalRead 'pm list packages -d --user 0') -AllowEmpty
    $paths=ConvertFrom-RetainedPathList (Get-RetainedRemovalRead 'pm list packages -u -s -f --user 0')
    $mounts=Get-RetainedRemovalRead 'cat /proc/mounts'
    $homeSet=Get-RetainedHomePackages
    $access=@{};$services=(Get-RetainedRemovalRead 'settings --user 0 get secure enabled_accessibility_services').Trim()
    if($services -and $services -cne 'null'){
        foreach($service in ($services -split ':')){
            if($service -cnotmatch '^([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)+)/[A-Za-z0-9_.$]+$'){throw 'Active user-0 accessibility services could not be verified.'}
            $access[$Matches[1]]=$true
        }
    }
    Assert-TidyWriteContinue;Assert-ExpectedDeviceIdentity $Identity
    return [pscustomobject]@{Meta=$meta;Blocks=$blocks;Installed=$installed;Third=$third;Disabled=$disabled;Paths=$paths;Mounts=$mounts;Home=$homeSet;Access=$access}
    }finally{$script:RetainedPreviewWatch=$previousWatch}
}
function Get-RetainedOptionalMetadata($Context,[string]$Package,[bool]$NeedInstalled) {
    if($Package -cnotin @($script:RetainedOptionalApps.Keys) -or (Get-HardProtection $Package) -or $Context.Home.ContainsKey($Package) -or $Context.Access.ContainsKey($Package)){
        throw 'This app is outside the exact optional-app list or currently protected.'
    }
    if(-not $Context.Meta.ContainsKey($Package) -or -not $Context.Blocks.ContainsKey($Package) -or -not $Context.Paths.ContainsKey($Package)){throw 'A retained firmware APK could not be verified.'}
    $m=$Context.Meta[$Package];$body=$Context.Blocks[$Package]
    $user=@([regex]::Matches($body,'(?m)^[ \t]*User 0:[ \t]*([^\r\n]*)$'))
    $uid=@([regex]::Matches($body,'(?m)^[ \t]*userId=(\d+)\s*$'))
    $flags=@([regex]::Matches($body,'(?m)^[ \t]*(pkgFlags|flags)=\[([^\]]*)\]'))
    $versions=@([regex]::Matches($body,'(?m)^[ \t]*versionCode=(\d+)(?:[ \t]+[^\r\n]*)?$'))
    $flagTypes=@($flags | ForEach-Object {$_.Groups[1].Value})
    $badFlags=($flags.Count -lt 1 -or $flags.Count -gt 2 -or @($flagTypes|Sort-Object -Unique).Count -ne $flags.Count -or
        @($flags | Where-Object {$_.Groups[2].Value -cnotmatch '\bSYSTEM\b' -or $_.Groups[2].Value -cmatch '\b(?:UPDATED_SYSTEM_APP|PERSISTENT)\b'}).Count -gt 0)
    $flagIdentity=(@(foreach($f in $flags){$f.Groups[1].Value+'='+((@($f.Groups[2].Value.Trim() -split '\s+' | Where-Object {$_ -and $_ -cne 'INSTALLED'} | Sort-Object) -join ' '))})|Sort-Object) -join ';'
    if($user.Count -ne 1 -or [regex]::Matches($user[0].Groups[1].Value,'\binstalled=(?:true|false)\b').Count -ne 1 -or
        $uid.Count -ne 1 -or [int]$uid[0].Groups[1].Value -ne $m.Uid -or
        $body -match '(?im)^\s*(?:sharedUser(?:Id|Label)?\s*[:=]|SharedUserSetting)' -or
        $badFlags -or $versions.Count -ne 1 -or -not $m.DetailsRead -or $m.Flags -cnotmatch '\bSYSTEM\b' -or $m.Flags -cmatch '\b(?:UPDATED_SYSTEM_APP|PERSISTENT)\b' -or
        $m.Uid -lt 10000 -or $m.Uid -ge 100000 -or $m.SystemUid -or $m.Persistent -or $m.InputHardware -or
        $body -match 'android\.permission\.(?:BIND_INPUT_METHOD|BIND_TV_INPUT|MANAGE_USERS|INSTALL_PACKAGES|DELETE_PACKAGES|WRITE_SECURE_SETTINGS)' -or
        -not $m.VersionRead -or -not [string]$m.Version -or -not [string]$m.LastUpdateTime -or
        -not $m.HiddenRead -or $m.Hidden -or -not $m.SuspendedRead -or $m.Suspended -or
        $m.State -notin @(0,1,2,3,4) -or $Context.Third.ContainsKey($Package)){
        throw 'The original system-app identity, unique app UID, flags or exact user state could not be verified.'
    }
    if(@($Context.Meta.Values | Where-Object {$_.Uid -eq $m.Uid}).Count -ne 1){throw 'The app UID is shared by another package.'}
    $rawInstalled=($user[0].Groups[1].Value -match '\binstalled=true\b')
    if($rawInstalled -ne $NeedInstalled -or $m.Installed -ne $NeedInstalled -or $Context.Installed.ContainsKey($Package) -ne $NeedInstalled -or
        ($NeedInstalled -and (($m.State -in @(2,3,4)) -ne $Context.Disabled.ContainsKey($Package)))){throw 'Independent user-0 installation or enablement reads disagree.'}
    $apk=[string]$Context.Paths[$Package];$path=[string]$m.CodePath
    if(-not (Test-RetainedReadOnlyCodePath $path $Context.Mounts) -or -not (Test-RetainedReadOnlyCodePath $apk $Context.Mounts) -or
        $apk -cnotmatch '\.apk$' -or ($apk -cne $path -and -not $apk.StartsWith($path.TrimEnd('/')+'/',[StringComparison]::Ordinal))){throw 'The retained APK is not at an exact verified read-only firmware path.'}
    return [pscustomobject]@{Package=$Package;Label=$script:RetainedOptionalApps[$Package];Uid=[int]$m.Uid;Version=[string]$m.Version;VersionCode=[string]$versions[0].Groups[1].Value;CodePath=$path;ApkPath=$apk;LastUpdateTime=[string]$m.LastUpdateTime;Flags=$flagIdentity;State=[int]$m.State;Installed=[bool]$m.Installed;Hidden=[bool]$m.Hidden;Suspended=[bool]$m.Suspended}
}
function Test-RetainedMetadataMatch($Before,$Now,[switch]$IncludeState) {
    foreach($key in @('Package','Uid','Version','VersionCode','CodePath','ApkPath','LastUpdateTime','Flags')){
        if($Before.$key -cne $Now.$key){return $false}
    }
    return (-not $IncludeState -or ($Before.State -eq $Now.State -and $Before.Installed -eq $Now.Installed -and $Before.Hidden -eq $Now.Hidden -and $Before.Suspended -eq $Now.Suspended))
}
function New-RetainedOptionalRemovalPlan($Scan) {
    $ctx=Get-RetainedRemovalContext $Scan.Identity -Preview;$eligible=@()
    foreach($p in $script:RetainedOptionalApps.Keys){
        if(@($Scan.Rows | Where-Object {$_.Package -ceq $p -and $_.InstallType -ceq 'System app' -and $_.Decision -cin @('Optional','Suggested')}).Count -ne 1){continue}
        try{$eligible+=@(Get-RetainedOptionalMetadata $ctx $p $true)}catch{Write-TidyLog ('Optional removal excluded: '+$p+' | '+$_.Exception.Message)}
    }
    return @($eligible)
}
function Write-RetainedReceiptOnce([string]$Root,$Identity,$Metadata,[ValidateSet('Remove','Restore')][string]$Kind,[string]$Parent='') {
    Assert-RetainedRemovalIdentity $Identity
    $dir=Join-Path $Root $Identity.Id;$null=[IO.Directory]::CreateDirectory($dir)
    $id=[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N')
    $path=Join-Path $dir ($id+'.json')
    $record=[pscustomobject]@{Schema=1;Kind=$Kind;Id=$id;CreatedUtc=[DateTime]::UtcNow.ToString('o');Identity=[pscustomobject]@{Id=$Identity.Id;Fingerprint=$Identity.Fingerprint;SDK=$Identity.SDK;Model=$Identity.Model;Manufacturer=$Identity.Manufacturer};Before=$Metadata;Parent=$Parent}
    Write-RetainedJsonOnce $path $record
    return $path
}
function Write-RetainedJsonOnce([string]$Path,$Value) {
    $bytes=(New-Object Text.UTF8Encoding($false)).GetBytes(($Value|ConvertTo-Json -Depth 12))
    $stream=[IO.File]::Open($Path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try{$stream.Write($bytes,0,$bytes.Length);$stream.Flush($true)}finally{$stream.Dispose()}
}
function Write-RetainedOutcome([string]$Receipt,[string]$Status,[string]$Details) {
    Write-RetainedJsonOnce ($Receipt+'.result.json') ([pscustomobject]@{Status=$Status;Details=$Details;Utc=[DateTime]::UtcNow.ToString('o')})
}
function Invoke-RetainedOptionalRemoval($Scan,$Plan,[string]$Root,[Collections.Generic.List[string]]$VerifiedRemoved=$null,[string]$KeepRemovedRoot='') {
    $ops=@($Plan)
    if(-not $ops.Count -or $ops.Count -gt $script:RetainedOptionalApps.Count -or @($ops.Package | Sort-Object -Unique).Count -ne $ops.Count){throw 'Choose distinct eligible optional apps at review.'}
    # Recheck the whole selection before the first write, then each exact app again.
    $ctx=Get-RetainedRemovalContext $Scan.Identity
    foreach($before in $ops){$now=Get-RetainedOptionalMetadata $ctx $before.Package $true;if(-not (Test-RetainedMetadataMatch $before $now -IncludeState)){throw 'An app changed since review. No removal was attempted.'}}
    foreach($before in $ops){
        $ctx=Get-RetainedRemovalContext $Scan.Identity;$now=Get-RetainedOptionalMetadata $ctx $before.Package $true
        if(-not (Test-RetainedMetadataMatch $before $now -IncludeState)){throw 'An app changed after review. Remaining removals stopped.'}
        Assert-ExpectedDeviceIdentity $Scan.Identity;Assert-TidyWriteContinue
        $receipt=Write-RetainedReceiptOnce $Root $Scan.Identity $now 'Remove'
        $status='Unconfirmed';$reason='Operation was not verified.'
        try{
            Assert-ExpectedDeviceIdentity $Scan.Identity;Assert-TidyWriteContinue
            $reply=Invoke-TV ('pm uninstall -k --user 0 '+$now.Package) -TimeoutSeconds 120 -AllowFailure
            Assert-ExpectedDeviceIdentity $Scan.Identity
            $ctx=Get-RetainedRemovalContext $Scan.Identity
            if($ctx.Meta.ContainsKey($now.Package) -and $ctx.Meta[$now.Package].Installed){
                $remains=Get-RetainedOptionalMetadata $ctx $now.Package $true
                if(Test-RetainedMetadataMatch $now $remains -IncludeState){$status='Refused';$reason='The app remains installed with its original state.'}
                throw 'Removal was refused or app state is unconfirmed. Remaining removals stopped.'
            }
            $after=Get-RetainedOptionalMetadata $ctx $now.Package $false
            if($reply.Code -ne 0 -or [string]$reply.Error -or [string]$reply.Out.Trim() -cne 'Success' -or -not (Test-RetainedMetadataMatch $now $after)){
                throw 'Removal response or retained APK read-back was unconfirmed. Remaining removals stopped.'
            }
            $status='Removed';$reason='user 0 installed=false; same exact system APK, identity, version and UID retained.'
        }catch{$reason=$_.Exception.Message;throw}
        finally{Write-RetainedOutcome $receipt $status $reason;Write-TidyLog ('Optional app removal: '+$now.Label+' | '+$status+' | '+$reason)}
        # Only count an exact read-back with its durable Removed outcome already written.
        if($status -ceq 'Removed' -and $null -ne $VerifiedRemoved){$VerifiedRemoved.Add([string]$now.Package)}
        if($status -ceq 'Removed' -and $KeepRemovedRoot){Set-DwellKeepRemoved $Scan.Identity $now.Package $KeepRemovedRoot $true $receipt}

    }
}
function Get-RetainedOwnReceipts($Identity,[string]$Root) {
    Assert-RetainedRemovalIdentity $Identity
    $dir=Join-Path $Root $Identity.Id
    if(-not (Test-Path -LiteralPath $dir -PathType Container)){return @()}
    $items=@()
    foreach($file in @(Get-ChildItem -LiteralPath $dir -File | Where-Object {$_.Name -cmatch '^\d{8}-\d{6}-[0-9a-f]{32}\.json$'} | Sort-Object LastWriteTimeUtc -Descending)){
        if($file.Length -gt 32768 -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)){continue}
        try{
            $r=Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json
            if($r.Schema -ne 1 -or $r.Kind -cne 'Remove' -or ($r.Id+'.json') -cne $file.Name -or $r.Identity.Id -cne $Identity.Id -or $r.Identity.Fingerprint -cne $Identity.Fingerprint -or $r.Identity.SDK -ne 30 -or $r.Before.Package -cnotin @($script:RetainedOptionalApps.Keys) -or -not $r.Before.Installed){continue}
            $result=$file.FullName+'.result.json'
            $outcome='Attempt not confirmed'
            if(Test-Path -LiteralPath $result -PathType Leaf){
                $rf=Get-Item -LiteralPath $result;if($rf.Length -gt 32768 -or ($rf.Attributes -band [IO.FileAttributes]::ReparsePoint)){continue}
                $o=Get-Content -LiteralPath $result -Raw | ConvertFrom-Json
                if($o.Status -cnotin @('Removed','Unconfirmed')){continue};$outcome=$o.Status
            }
            $items+=@([pscustomobject]@{Path=$file.FullName;Record=$r;Label=($script:RetainedOptionalApps[$r.Before.Package]+' | '+$r.Before.Package+' | '+$r.CreatedUtc+' | '+$outcome)})
        }catch{}
    }
    return @($items)
}
function Get-RetainedRestorePlan($Scan,[string]$Receipt,[string]$Root) {
    $own=@(Get-RetainedOwnReceipts $Scan.Identity $Root | Where-Object Path -CEQ $Receipt)
    if($own.Count -ne 1){throw 'Select an original removal receipt belonging to this exact TV and firmware.'}
    $before=$own[0].Record.Before
    $ctx=Get-RetainedRemovalContext $Scan.Identity
    $now=Get-RetainedOptionalMetadata $ctx $before.Package $false
    if(-not (Test-RetainedMetadataMatch $before $now)){throw 'The retained system APK changed. Restore is not permitted.'}
    return [pscustomobject]@{Receipt=$Receipt;Before=$before;Now=$now}
}
function Invoke-RetainedOptionalRestore($Scan,$Plan,[string]$Root) {
    $again=Get-RetainedRestorePlan $Scan $Plan.Receipt $Root
    if(-not (Test-RetainedMetadataMatch $Plan.Before $again.Before -IncludeState) -or -not (Test-RetainedMetadataMatch $Plan.Now $again.Now -IncludeState)){throw 'The selected receipt or retained app changed after review.'}
    Assert-ExpectedDeviceIdentity $Scan.Identity;Assert-TidyWriteContinue
    $receipt=Write-RetainedReceiptOnce $Root $Scan.Identity $again.Now 'Restore' ([IO.Path]::GetFileName($Plan.Receipt))
    $status='Unconfirmed';$reason='Restore was not verified.'
    try{
        Assert-ExpectedDeviceIdentity $Scan.Identity;Assert-TidyWriteContinue
        $reply=Invoke-TV ('pm install-existing --user 0 '+$again.Before.Package) -TimeoutSeconds 120 -AllowFailure
        Assert-ExpectedDeviceIdentity $Scan.Identity
        $ctx=Get-RetainedRemovalContext $Scan.Identity
        if($ctx.Meta.ContainsKey($again.Before.Package) -and -not $ctx.Meta[$again.Before.Package].Installed){
            $absent=Get-RetainedOptionalMetadata $ctx $again.Before.Package $false
            if(Test-RetainedMetadataMatch $again.Now $absent -IncludeState){$status='Refused'}
            throw 'Restore refused or app state unconfirmed. No other command was sent.'
        }
        $now=Get-RetainedOptionalMetadata $ctx $again.Before.Package $true
        if($reply.Code -ne 0 -or [string]$reply.Error -or [string]$reply.Out.Trim() -cnotmatch ('(?m)^Package '+[regex]::Escape($again.Before.Package)+' installed for user: 0$') -or -not (Test-RetainedMetadataMatch $again.Before $now)){
            throw 'Restore response or APK identity could not be verified.'
        }
        if($now.State -ne $again.Before.State){$status='StateMismatch';$reason='App is installed with the original retained APK, but enabled state differs; no additional state change was sent.';return $status}
        $status='Restored';$reason='Original system APK and user-0 installed and enabled state verified; app data recovery is not guaranteed.'
        return $status
    }catch{$reason=$_.Exception.Message;throw}
    finally{Write-RetainedOutcome $receipt $status $reason;Write-TidyLog ('Optional app restore: '+$again.Before.Label+' | '+$status+' | '+$reason)}
}

# Keep-removed is a local wish list of exact confirmed removals. It does not
# block Android installers, change networking, run background commands or claim
# an app cannot return. The wish follows the verified device ID across firmware;
# old receipt is history only. New actions always need current firmware validation.
function Get-DwellKeepRemovedFile($Identity,[string]$DataRoot,[string]$Package) {
    if($null -eq $Identity -or [string]$Identity.Id -cnotmatch '^[0-9a-f]{64}$' -or -not [string]$Identity.Fingerprint -or -not $DataRoot -or $Package -cnotin @($script:RetainedOptionalApps.Keys)){throw 'No verified optional app or TV was selected.'}
    $parent=Join-Path $DataRoot 'Keep-removed';$directory=Join-Path $parent $Identity.Id
    foreach($part in @($parent,$directory)){if(Test-Path -LiteralPath $part){$folder=Get-Item -LiteralPath $part;if(-not $folder.PSIsContainer -or ($folder.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Keep removed data folder is not a normal directory.'}}}
    return Join-Path $directory ($Package+'.json')
}
function Get-DwellConfirmedRemovalReceipt($Identity,[string]$Package,[string]$DataRoot,[string]$Receipt='') {
    Assert-RetainedRemovalIdentity $Identity
    $receipts=Join-Path $DataRoot 'Retained-removal-receipts';$dir=Join-Path $receipts $Identity.Id
    if(-not $Receipt){
        foreach($entry in @(Get-RetainedOwnReceipts $Identity $receipts | Where-Object {$_.Record.Before.Package -ceq $Package})){
            $confirmed=Get-DwellConfirmedRemovalReceipt $Identity $Package $DataRoot $entry.Path
            if($confirmed){return $confirmed}
        }
        return $null
    }
    # Exact receipt path only for normal list reads; no recursive scans.
    $name=[IO.Path]::GetFileName($Receipt)
    if($name -cnotmatch '^\d{8}-\d{6}-[0-9a-f]{32}\.json$' -or [IO.Path]::GetFullPath($Receipt) -cne [IO.Path]::GetFullPath((Join-Path $dir $name))){return $null}
    try{
        foreach($path in @($receipts,$dir,$Receipt,($Receipt+'.result.json'))){$file=Get-Item -LiteralPath $path -ErrorAction Stop;if($file.Attributes -band [IO.FileAttributes]::ReparsePoint){return $null};if(-not $file.PSIsContainer -and $file.Length -gt 32768){return $null}}
        $record=Get-Content -LiteralPath $Receipt -Raw | ConvertFrom-Json
        $out=Get-Content -LiteralPath ($Receipt+'.result.json') -Raw | ConvertFrom-Json
        if($record.Schema -eq 1 -and $record.Kind -ceq 'Remove' -and ($record.Id+'.json') -ceq $name -and $record.Identity.Id -ceq $Identity.Id -and
            $record.Identity.Fingerprint -ceq $Identity.Fingerprint -and $record.Identity.SDK -eq 30 -and $record.Before.Package -ceq $Package -and
            $record.Before.Installed -is [bool] -and $record.Before.Installed -and $out.Status -ceq 'Removed'){return [pscustomobject]@{Path=$Receipt;Record=$record}}
    }catch{}
    return $null
}
function Get-DwellKeepRemoved($Identity,[string]$DataRoot) {
    $map=@{};if(-not $DataRoot){return $map}
    if($null -eq $Identity -or [string]$Identity.Id -cnotmatch '^[0-9a-f]{64}$' -or -not [string]$Identity.Fingerprint){return $map}
    foreach($package in $script:RetainedOptionalApps.Keys){
        try{
            $path=Get-DwellKeepRemovedFile $Identity $DataRoot $package
            if(-not (Test-Path -LiteralPath $path -PathType Leaf)){continue}
            $file=Get-Item -LiteralPath $path
            if($file.Length -gt 32768 -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)){continue}
            $item=Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
            if($item.Schema -ne 1 -or $item.Identity.Id -cne $Identity.Id -or -not [string]$item.Identity.Fingerprint -or $item.User -ne 0 -or
                $item.Package -cne $package -or $item.Desired -isnot [bool] -or -not $item.Desired -or $item.Receipt -cnotmatch '^\d{8}-\d{6}-[0-9a-f]{32}\.json$' -or (Get-HardProtection $package)){continue}
            $receiptPath=Join-Path (Join-Path (Join-Path $DataRoot 'Retained-removal-receipts') $Identity.Id) ([string]$item.Receipt)
            if($null -ne (Get-DwellConfirmedRemovalReceipt $item.Identity $package $DataRoot $receiptPath)){$item|Add-Member NoteProperty FirmwareChanged ([string]$item.Identity.Fingerprint -cne [string]$Identity.Fingerprint);$map[$package]=$item}
        }catch{}
    }
    return $map
}
function Set-DwellKeepRemoved($Identity,[string]$Package,[string]$DataRoot,[bool]$Keep,[string]$Receipt='') {
    $path=Get-DwellKeepRemovedFile $Identity $DataRoot $Package
    if(Test-Path -LiteralPath $path){$file=Get-Item -LiteralPath $path;if($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Keep removed entry is not a normal file.'}}
    if(Get-HardProtection $Package){throw 'Protected packages cannot be marked Keep removed.'}
    if($Keep){
        $confirmed=Get-DwellConfirmedRemovalReceipt $Identity $Package $DataRoot $Receipt
        if($null -eq $confirmed){throw 'Keep removed requires a confirmed removal receipt for this exact TV, firmware and app.'}
        $receiptName=[IO.Path]::GetFileName($confirmed.Path);$receiptIdentity=$confirmed.Record.Identity
    }else{
        $map=Get-DwellKeepRemoved $Identity $DataRoot
        if(-not $map.ContainsKey($Package)){return}
        $receiptName=[string]$map[$Package].Receipt;$receiptIdentity=$map[$Package].Identity
    }
    Write-AtomicJson $path ([pscustomobject]@{Schema=1;Identity=$receiptIdentity;User=0;Package=$Package;Desired=$Keep;Receipt=$receiptName;Utc=[DateTime]::UtcNow.ToString('o')})
    Write-TidyLog ('Keep removed preference: '+$Package+' | '+$(if($Keep){'On (review if app returns)'}else{'Off'}))
}
# Read-only recommendations. Never infer an action from a label or from generic
# Optional status. A fresh user-reviewed normal change plan performs all writes.
$script:DwellCleanupExplicit=[ordered]@{
    'com.amazon.smarthomemapviewapp'='Smart home dashboard and related controls will be unavailable.'
    'com.amazon.spiderpork'='Luna and its cloud gaming shortcuts will stop.'
    'com.amazon.tv.earlyaccess'='The early access programme will be unavailable.'
    'com.amazon.hedwig'='News and Fire TV Channels access will stop.'
    'com.amazon.firebat'='Prime Video playback and its shortcuts will stop.'
    'com.amazon.bueller.music'='Amazon Music playback and its shortcuts will stop.'
    'com.amazon.bueller.photos'='Amazon Photos viewing will stop.'
    'com.amazon.tahoe'='Amazon Kids and child profile features may stop.'
    'com.netflix.ninja'='Netflix playback and its shortcut will stop.'
    'com.netflix.mediaclient'='Netflix playback and its shortcut will stop.'
    'uk.co.uktv.dave'='The U app and its linked playback will stop.'
}
$script:DwellCleanupKeep=@(
    'org.firetvtidy.apps','com.spocky.projengmenu','io.github.toolicious.homeonfire',
    'com.amazon.cloud9','com.amazon.tv.website_launcher','com.amazon.ftv.screensaver',
    'com.amazon.ssm','com.amazon.ssmsys','com.amazon.firetv.youtube','com.google.android.youtube.tv',
    'io.gh.reisxd.tizentube.cobalt','org.smarttube.stable','org.smarttube.beta','com.teamsmart.videomanager.tv',
    'com.stremio.one','me.zhanghai.android.files','com.yablio.sendfilestotv','com.esaba.downloader',
    # These players were requested hidden on the Dwell shelves, not disabled on the TV.
    'com.acb.nvplayer','com.player.bear','info.t4w.vp'
)
# Retained metadata arrives exclusively from the repository's read-only live verifier.
# Recheck its shape, exact scan identity, state and version before including a removal.
function Test-DwellRetainedRecommendationMetadata($Metadata,$Row) {
    if($null -eq $Metadata -or $Metadata -is [array] -or $null -eq $Row){return $false}
    foreach($name in @('Package','Label','Uid','Version','VersionCode','CodePath','ApkPath','LastUpdateTime','Flags','State','Installed','Hidden','Suspended')){
        if(-not $Metadata.PSObject.Properties[$name]){return $false}
    }
    if($Metadata.Package -cne $Row.Package -or $Metadata.Package -cnotin @($script:RetainedOptionalApps.Keys) -or
        $Row.InstallType -cne 'System app' -or $Row.Decision -cnotin @('Suggested','Optional') -or $Row.KnownRefused -or
        -not $Row.HiddenRead -or $Row.Hidden -or $Row.State -notin @(0,1,2,3,4) -or
        $Metadata.Installed -isnot [bool] -or -not $Metadata.Installed -or $Metadata.Hidden -isnot [bool] -or $Metadata.Hidden -or
        $Metadata.Suspended -isnot [bool] -or $Metadata.Suspended -or ($Metadata.State -isnot [int] -and $Metadata.State -isnot [long]) -or $Metadata.State -ne $Row.State -or
        $Metadata.Version -cne $Row.Version -or -not [string]$Metadata.Version -or [string]$Metadata.VersionCode -cnotmatch '^\d+$' -or
        ($Metadata.Uid -isnot [int] -and $Metadata.Uid -isnot [long]) -or $Metadata.Uid -lt 10000 -or $Metadata.Uid -ge 100000 -or
        -not [string]$Metadata.LastUpdateTime -or $Metadata.Flags -cnotmatch '\bSYSTEM\b' -or $Metadata.Flags -cmatch '\b(?:UPDATED_SYSTEM_APP|PERSISTENT)\b') {return $false}
    $path=[string]$Metadata.CodePath;$apk=[string]$Metadata.ApkPath
    return ($path -cmatch '^/(?:system(?:_ext)?|product|vendor|odm|oem)/(?:app|priv-app)/[A-Za-z0-9_.+-]+(?:/[A-Za-z0-9_.+-]+)*$' -and
        $apk -cmatch '^/(?:system(?:_ext)?|product|vendor|odm|oem)/(?:app|priv-app)/[A-Za-z0-9_.+-]+(?:/[A-Za-z0-9_.+-]+)*\.apk$' -and
        $path -notmatch '(?:^|/)\.{1,2}(?:/|$)' -and $apk -notmatch '(?:^|/)\.{1,2}(?:/|$)' -and
        ($apk -ceq $path -or $apk.StartsWith($path.TrimEnd('/')+'/',[StringComparison]::Ordinal)))
}
function Get-DwellRecommendedCleanup($Scan,$RetainedPlan=$null,$KeepRemoved=$null) {
    if($null -eq $Scan -or -not $Scan.PSObject.Properties['Identity'] -or -not $Scan.PSObject.Properties['Rows']){throw 'Scan and preview your TV first.'}
    $identity=$Scan.Identity
    if($null -eq $identity -or -not $identity.PSObject.Properties['Id'] -or -not $identity.PSObject.Properties['Fingerprint'] -or -not $identity.Id -or -not $identity.Fingerprint){throw 'Scan and preview your TV first.'}
    if(-not $Scan.PSObject.Properties['HomeCandidates'] -or -not $Scan.PSObject.Properties['AccessibilityPackages'] -or -not $Scan.PSObject.Properties['PackageMethod']){throw 'Read a complete TV preview before checking recommendations.'}
    $protected=@($Scan.HomeCandidates)+@($Scan.AccessibilityPackages)+@($script:DwellCleanupKeep)
    $counts=@{};foreach($row in @($Scan.Rows)){if($row.Package){if($counts.ContainsKey($row.Package)){$counts[$row.Package]++}else{$counts[$row.Package]=1}}}
    $retained=@{}
    if($null -ne $RetainedPlan){
        if(-not $RetainedPlan.PSObject.Properties['Identity'] -or $null -eq $RetainedPlan.Identity -or
            -not $RetainedPlan.Identity.PSObject.Properties['Id'] -or -not $RetainedPlan.Identity.PSObject.Properties['Fingerprint'] -or
            $RetainedPlan.Identity.Id -cne $identity.Id -or $RetainedPlan.Identity.Fingerprint -cne $identity.Fingerprint){throw 'The retained app preview belongs to another TV or firmware. Scan again.'}
        $eligibleIdentity=$true
        try{Assert-RetainedRemovalIdentity $identity}catch{$eligibleIdentity=$false}
        if($eligibleIdentity -and $RetainedPlan.PSObject.Properties['Items']){
            $invalid=$false
            foreach($m in @($RetainedPlan.Items)){
                if($null -eq $m -or -not $m.PSObject.Properties['Package'] -or $m.Package -cnotin @($script:RetainedOptionalApps.Keys) -or $retained.ContainsKey($m.Package) -or
                   -not $counts.ContainsKey($m.Package) -or $counts[$m.Package] -ne 1){$invalid=$true;break}
                $retained[$m.Package]=$m
            }
            if($invalid){$retained=@{}}
        }
    }
    $items=@();$unavailable=@();$removal=@();$metadata=@();$returned=@()
    if($null -eq $KeepRemoved){$KeepRemoved=@{}}
    foreach($row in @($Scan.Rows)){
        $p=[string]$row.Package
        if(-not $p -or $counts[$p] -ne 1){continue}
        if($KeepRemoved.ContainsKey($p) -and $p -cin @($script:RetainedOptionalApps.Keys) -and $row.InstallType -cin @('System app','User app') -and (Test-DwellInstalledForUser $row)){
            $record=$KeepRemoved[$p]
            if($record.Package -ceq $p -and $record.User -eq 0 -and $record.Desired -eq $true -and $record.Identity.Id -ceq $identity.Id){$returned+=@($p)}
        }

        if($p -iin $protected -or (Get-HardProtection $p)){continue}
        # Known exact user preference variants (including personal configuration),
        # but not arbitrary inferred labels/bindings or generic Optional apps.
        $reason=''
        if($p -cin @($script:DwellCleanupExplicit.Keys)){$reason=[string]$script:DwellCleanupExplicit[$p]}
        if(Get-Command Get-RequestedAppRole -ErrorAction SilentlyContinue){
            $role=Get-RequestedAppRole $p $identity
            if($null -ne $role -and $role.id -ceq 'freeview' -and $p -cnotin @($role.packages)){continue}
            if($null -ne $role -and $p -cin @($role.packages)){$reason=[string]$role.note}
        }
        if((Get-Command Get-FreeviewSharedReview -ErrorAction SilentlyContinue) -and (Get-FreeviewSharedReview $p $identity)){continue}
        if(-not $reason -and $row.Suggested -and $script:Catalogue.ContainsKey($p)){
            $entry=$script:Catalogue[$p]
            if(($entry.package -ceq $p) -and (($entry.decision -ceq 'Suggested' -and -not $script:DefaultSuggestions.ContainsKey($p)) -or (Test-DefaultSuggestionCompatibility $p $identity))){$reason=[string]$entry.description}
        }
        if(-not $reason){continue}
        if($row.Decision -ceq 'Protected' -or $row.InstallType -cnotin @('System app','User app')){continue}
        if($retained.ContainsKey($p) -and (Test-DwellRetainedRecommendationMetadata $retained[$p] $row)){
            $item=[pscustomobject]@{Package=$p;Label=[string]$row.Label;Action='Remove for user';Reason=($reason+' Firmware app remains; its data is requested to be kept, not guaranteed.');InstallType=[string]$row.InstallType;State=$row.State;Version=[string]$row.Version}
            $items+=@($item);$removal+=@($item);$metadata+=@($retained[$p]);continue
        }
        if($row.Hidden -or $row.State -in @(2,3,4)){
            if(-not $row.Hidden -and $row.State -in @(2,3,4) -and $p -cin @($script:RetainedOptionalApps.Keys) -and $row.InstallType -ceq 'System app' -and $row.HiddenRead -and -not $row.KnownRefused -and $row.Decision -cin @('Optional','Suggested')){
                $unavailable+=@([pscustomobject]@{Package=$p;Label=[string]$row.Label;Action='Unavailable';Reason='Already off; removal for this user is not verified. The app remains installed.';InstallType=[string]$row.InstallType;State=$row.State;Version=[string]$row.Version})
            }
            continue
        }
        $actionable=($row.CanChange -and $row.Decision -cin @('Suggested','Optional') -and $row.State -in @(0,1) -and $row.HiddenRead -and -not $row.KnownRefused)
        # Explicitly suspending/invalid state is excluded upstream by TrialEligible.
        if($row.PSObject.Properties['TrialEligible'] -and -not $row.TrialEligible){$actionable=$false}
        if($Scan.PackageMethod -ceq 'Hide' -and (-not $Scan.PSObject.Properties['HideCapability'] -or $Scan.HideCapability.State -cne 'Granted')){$actionable=$false}
        if($Scan.PackageMethod -cnotin @('Hide','Disable')){$actionable=$false}
        $item=[pscustomobject]@{Package=$p;Label=[string]$row.Label;Action=$(if($actionable){'Turn off'}else{'Unavailable'});Reason=$(if($actionable){$reason}else{[string]$row.Description});InstallType=[string]$row.InstallType;State=$row.State;Version=[string]$row.Version}
        if($actionable){$items+=@($item)}else{$unavailable+=@($item)}
    }
    $items=@($items|Sort-Object Label,Package);$unavailable=@($unavailable|Sort-Object Label,Package)
    foreach($item in @($items)+@($unavailable)){if($item.Package -cin $returned){$item.Reason='Returned since confirmed removal. '+$(if($KeepRemoved[$item.Package].Identity.Fingerprint -cne $identity.Fingerprint){'Firmware changed; current state rechecked. '}else{''})+$item.Reason}}
    $turnOff=@($items|Where-Object Action -ceq 'Turn off');$removal=@($removal|Sort-Object Label,Package)
    return [pscustomobject]@{Identity=$identity;Method=[string]$Scan.PackageMethod;Items=$items;Packages=@($turnOff|ForEach-Object {$_.Package});RemovalItems=$removal;RemovalPackages=@($removal|ForEach-Object {$_.Package});RetainedPlan=[pscustomobject]@{Identity=$identity;Items=$metadata};Unavailable=$unavailable;Returned=@($returned);KeepRemoved=$KeepRemoved;Summary=('{0} to turn off; {1} to remove for user; {2} unavailable. Review changes before applying.' -f $turnOff.Count,$removal.Count,$unavailable.Count)}
}
# A recommendation snapshot is read-only: no PM mutation, no receipt, no DNS change.
# Firmware compatibility failures fall back to the already verified reversible list.
# Identity/cancellation/connection failures are never mistaken for unsupported removal.
function Get-DwellRetainedRemovalCandidates($Scan) {
    if($null -eq $Scan){return @()}
    try{Assert-RetainedRemovalIdentity $Scan.Identity}catch{return @()}
    $unique=@{};foreach($row in @($Scan.Rows)){if($unique.ContainsKey($row.Package)){$unique[$row.Package]++}else{$unique[$row.Package]=1}}
    return @($Scan.Rows|Where-Object {
        $_.Package -cin @($script:RetainedOptionalApps.Keys) -and $_.InstallType -ceq 'System app' -and $_.Decision -cin @('Suggested','Optional') -and
        (Test-DwellInstalledForUser $_) -and (Get-DwellAppState $_) -cin @('Installed','Disabled') -and $_.HiddenRead -and -not $_.Hidden -and -not $_.KnownRefused -and
        (-not $_.PSObject.Properties['OemRefused'] -or -not $_.OemRefused) -and $unique[$_.Package] -eq 1 -and
        $_.Package -notin @($Scan.HomeCandidates) -and $_.Package -notin @($Scan.AccessibilityPackages) -and -not (Get-HardProtection $_.Package)
    })
}
function Get-DwellRecommendationSnapshot($Scan) {
    $keep=@{};if(Get-Variable DataRoot -Scope Script -ErrorAction SilentlyContinue){$keep=Get-DwellKeepRemoved $Scan.Identity $script:DataRoot}
    $base=Get-DwellRecommendedCleanup $Scan $null $keep
    $eligibleIdentity=$true
    try{Assert-RetainedRemovalIdentity $Scan.Identity}catch{$eligibleIdentity=$false}
    if(-not $eligibleIdentity){return $base}
    $unique=@{};foreach($row in @($Scan.Rows)){if($unique.ContainsKey($row.Package)){$unique[$row.Package]++}else{$unique[$row.Package]=1}}
    $candidate=@($Scan.Rows|Where-Object { $_.Package -cin @($script:RetainedOptionalApps.Keys) -and $_.InstallType -ceq 'System app' -and $_.Decision -cin @('Suggested','Optional') -and $_.State -in @(0,1,2,3,4) -and $_.HiddenRead -and -not $_.Hidden -and -not $_.KnownRefused -and $unique[$_.Package] -eq 1 -and $_.Package -notin @($Scan.HomeCandidates) -and $_.Package -notin @($Scan.AccessibilityPackages) -and -not (Get-HardProtection $_.Package)})
    if(-not $candidate.Count){return $base}
    Assert-DeviceReady;Assert-ScanContinue;Assert-ExpectedDeviceIdentity $Scan.Identity
    try{$verified=@(New-RetainedOptionalRemovalPlan $Scan)}catch{
        # Known read/unsupported firmware constraints only; all unexpected errors abort.
        $why=$_.Exception.Message
        Assert-ScanContinue;Assert-ExpectedDeviceIdentity $Scan.Identity;Assert-DeviceReady
        if($why -notmatch '^(?:The TV did not return a reliable read|The TV does not advertise|User 0 is not the active|Live package inventory is missing|Duplicate live package details|The live package inventory is incomplete|The stock Fire TV Home package is missing|The retained firmware APK path list was unreadable|The retained firmware APK list contains duplicate|The retained firmware APK list is incomplete|The current Home activity list could not be verified|Active user-0 accessibility services could not be verified)'){throw}
        Write-TidyLog 'Retained app removal not verified on this TV; only verified disable/hide recommendations are offered. Restore requires a separate check.';return $base
    }
    Assert-ScanContinue;Assert-ExpectedDeviceIdentity $Scan.Identity;Assert-DeviceReady
    return Get-DwellRecommendedCleanup $Scan ([pscustomobject]@{Identity=$Scan.Identity;Items=$verified}) $keep
}

