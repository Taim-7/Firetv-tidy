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
function Test-AppActionable($Row,[string]$Mode='Hide/disable') {
    if ($Mode -eq 'Uninstall user apps') {return [bool]$Row.CanUninstall}
    return ($Row.CanChange -and $Row.State -in @(0,1) -and -not $Row.Hidden)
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
function Get-InventoryViewScope([string]$Filter,[string]$Search) {
    $terms=@(Get-TidySearchTerms $Search)
    # Explicit search/presets can show protected or disabled rows; eligibility never changes.
    return [pscustomobject]@{
        Terms=$terms
        RevealOff=($terms.Count -gt 0 -or $Filter -in @('Hidden apps','Off / hidden','Ticked only'))
        RevealUnavailable=($terms.Count -gt 0 -or $Filter -in @('Refused on this TV','Protected','Review','Unavailable','Ticked only'))
    }
}
function Get-InventoryView {
    param($Rows,[string]$Filter='All apps',[string]$Search='',[string]$Sort='Category, then name',[string[]]$FeatureIds=@(),[switch]$HideUnavailable,[switch]$HideOff,[ValidateSet('Hide/disable','Uninstall user apps')][string]$Mode='Hide/disable')
    $suggested=Get-SuggestedPackageSet $Rows $FeatureIds
    $scope=Get-InventoryViewScope $Filter $Search
    $selected=foreach ($row in $Rows) {
        $requestedVisible=($Mode -ceq 'Hide/disable' -and $row.PSObject.Properties['RequestedVisible'] -and $row.RequestedVisible)
        if ($HideOff -and -not $scope.RevealOff -and ($row.Hidden -or $row.State -in @(2,3,4))) {continue}
        if ($HideUnavailable -and -not $scope.RevealUnavailable -and -not $requestedVisible -and (($Mode -eq 'Uninstall user apps' -and -not $row.CanUninstall) -or ($Mode -eq 'Hide/disable' -and $row.Decision -in @('Protected','Review','Unavailable')))) {continue}
        $include=switch ($Filter) {
            'All apps' {$true}
            'User apps' {$row.InstallType -eq 'User app'}
            'System apps' {$row.InstallType -eq 'System app'}
            'Hidden apps' {$row.Hidden}
            'Uninstall candidates' {$row.CanUninstall}
            'Off / hidden' {$row.Hidden -or $row.State -in @(2,3,4)}
            'Refused on this TV' {$row.PSObject.Properties['KnownRefused'] -and $row.KnownRefused}
            'Suggested' {$suggested.ContainsKey($row.Package) -or $requestedVisible}
            'Ticked only' {$row.Checked}
            default {$row.Decision -eq $Filter}
        }
        if (-not $include) {continue}
        if ($scope.Terms.Count -and -not (Test-TidySearchTerms ($row.Label+' '+$row.Package+' '+$row.Category+' '+$row.Description+' '+$row.InstallType+' '+$row.StateLabel) $scope.Terms)) {continue}
        $row
    }
    switch ($Sort) {
        'Name' {return @($selected | Sort-Object Label,Package)}
        'Package' {return @($selected | Sort-Object Package)}
        'State, then name' {return @($selected | Sort-Object StateLabel,Label)}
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
