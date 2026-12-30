# Namespaced settings, exact restore records and Projectivy's own Home service.
Set-StrictMode -Version 2.0
$script:ProjectivyLastMenu=$null
$script:ProjectivyNavigationTrace=@()
$script:ProjectivyService='com.spocky.projengmenu/com.spocky.projengmenu.services.ProjectivyAccessibilityService'
$script:SettingDefinitions=@(
    [pscustomobject]@{Id='secure/always_on_vpn_app';Label='Local filter always-on VPN';Editable=$false;Choices=@();Note='Changed only by the reviewed local-filter connection recovery; another VPN stays untouched.'},
    [pscustomobject]@{Id='secure/always_on_vpn_lockdown';Label='Block connections without VPN';Editable=$false;Choices=@();Note='The DNS-only local filter does not carry all traffic. Recovery can turn this off only for its own always-on policy.'},
    [pscustomobject]@{Id='global/window_animation_scale';Label='Window animation duration';Editable=$true;Choices=@('0','0.5','1','1.5','2');Note='0 turns these animations off; 0.5 halves their duration. Test TV menus afterwards.'},
    [pscustomobject]@{Id='global/transition_animation_scale';Label='Screen transition duration';Editable=$true;Choices=@('0','0.5','1','1.5','2');Note='Changes transitions, not video playback speed.'},
    [pscustomobject]@{Id='global/animator_duration_scale';Label='Animated controls duration';Editable=$true;Choices=@('0','0.5','1','1.5','2');Note='Changes Android animator duration; test menu controls afterwards.'},
    [pscustomobject]@{Id='system/screen_off_timeout';Label='Screen timeout (milliseconds)';Editable=$true;Choices=@('600000','1200000','1800000','3600000');Note='10, 20, 30 or 60 minutes. Fire OS can use another idle policy. Keep screen protection on.'},
    [pscustomobject]@{Id='secure/sleep_timeout';Label='Sleep timeout (milliseconds)';Editable=$true;Choices=@('1200000','1800000','3600000');Note='20, 30 or 60 minutes. A saved value does not prove Fire OS follows it.'},
    [pscustomobject]@{Id='global/stay_on_while_plugged_in';Label='Stay awake while powered';Editable=$true;Choices=@('0');Note='0 turns the developer stay-awake setting off. Keep normal screen protection.'},
    [pscustomobject]@{Id='global/adb_enabled';Label='ADB debugging';Editable=$false;Choices=@();Note='Read only. Turn debugging off in the TV menu after testing.'},
    [pscustomobject]@{Id='global/hdmi_control_enabled';Label='HDMI-CEC system value';Editable=$false;Choices=@();Note='Read only. Remote and sound controls can depend on CEC.'},
    [pscustomobject]@{Id='global/auto_time';Label='Automatic time';Editable=$false;Choices=@();Note='Read only. Correct time helps sign-in and secure connections.'},
    [pscustomobject]@{Id='global/auto_time_zone';Label='Automatic time zone';Editable=$false;Choices=@();Note='Read only.'},
    [pscustomobject]@{Id='secure/screensaver_enabled';Label='Screen protection';Editable=$false;Choices=@();Note='Read only. Keep normal screen protection on.'},
    [pscustomobject]@{Id='secure/screensaver_activate_on_sleep';Label='Screen protection on sleep';Editable=$false;Choices=@();Note='Read only; Fire OS may use its own preferences.'},
    [pscustomobject]@{Id='secure/accessibility_enabled';Label='Accessibility master setting';Editable=$false;Choices=@();Note='Changed only by reviewed Projectivy Home setup or its restore record.'},
    [pscustomobject]@{Id='secure/enabled_accessibility_services';Label='Accessibility service list';Editable=$false;Choices=@();Note='Other entries stay intact. A listed service is not proof it is running.'}
)
function Get-ScopedDefinition([string]$Id) {
    $found=@($script:SettingDefinitions | Where-Object Id -CEQ $Id)
    if ($found.Count -ne 1) {throw 'Unknown settings field.'};return $found[0]
}
function Get-SettingChoiceOptions([string]$Id) {
    $definition=Get-ScopedDefinition $Id
    foreach ($value in $definition.Choices) {
        $label=if ($Id -in @('system/screen_off_timeout','secure/sleep_timeout')) {([long]$value/60000).ToString()+' minutes'}
        elseif ($Id -notlike '*animation*' -and $Id -notlike '*animator*') {if ($value -eq '0') {'Off'} else {'On'}}
        else {switch ($value) {'0' {'0 (off)'} '0.5' {'0.5 (half duration)'} '1' {'1 (normal duration)'} default {$value+' times normal duration'}}}
        [pscustomobject]@{Label=$label;Value=[string]$value}
    }
}
function Test-ProjectivyService([string]$Component) {
    return ($Component -ceq $script:ProjectivyService -or $Component -ceq 'com.spocky.projengmenu/.services.ProjectivyAccessibilityService')
}
function ConvertFrom-ServiceList([string]$Value) {
    if (-not $Value) {return @()};$parts=@($Value -split ':')
    foreach ($part in $parts) {if ($part -notmatch '\A[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)+/[A-Za-z0-9_.$]+\z') {throw 'Unreadable accessibility service list.'}}
    $normal=@(foreach ($part in $parts) {$pkg,$cls=$part -split '/',2;if ($cls.StartsWith('.')) {$cls=$pkg+$cls};$pkg+'/'+$cls})
    if (@($normal | Select-Object -Unique).Count -ne $parts.Count) {throw 'Duplicate accessibility entries need review on the TV.'};return $parts
}
function Assert-ScopedRecord($Record) {
    $null=Get-ScopedDefinition $Record.Id
    if ($Record.Exists -isnot [bool]) {throw 'Invalid settings existence field.'}
    if (-not $Record.Exists) {if ([string]$Record.Value -ne '') {throw 'An absent setting cannot have a saved value.'};return}
    if ($Record.Id -ceq 'secure/always_on_vpn_app') {if ($Record.Value -and $Record.Value -cnotmatch '^[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)+$') {throw 'Unreadable always-on VPN package.'};return}
    if ($Record.Id -ceq 'secure/always_on_vpn_lockdown' -and $Record.Value -cnotin @('0','1')) {throw 'Unreadable block-without-VPN value.'}
    if ($Record.Id -eq 'secure/enabled_accessibility_services') {$null=ConvertFrom-ServiceList ([string]$Record.Value)}
    elseif ([string]$Record.Value -notmatch '^-?\d{1,12}(?:\.\d{1,8})?$') {throw 'The settings value is not a recognised numeric value.'}
}
function Get-ScopedSetting([string]$Id) {
    $null=Get-ScopedDefinition $Id;$space,$name=$Id -split '/',2
    $answer=Invoke-TV "settings get $space $name" -AllowFailure
    if ($answer.Code -ne 0 -or ($answer.Out+' '+$answer.Error) -match '(?i)(exception|permission deni|error:|usage:|unable to run)') {throw "Cannot read $Id."}
    $value=$answer.Out.Trim();$exists=$true
    if ($value -eq 'null' -or -not $value.Length) {
        $query=Invoke-TV "content query --uri content://settings/$space --projection name:value --where `"name='$name'`"" -AllowFailure
        if ($query.Code -ne 0 -or $query.Error) {throw "Cannot establish the original value of $Id."}
        if ($query.Out.Trim() -eq 'No result found.') {$exists=$false;$value=''}
        elseif ($value -eq '' -and $query.Out.Trim() -ceq "Row: 0 name=$name, value=") {$exists=$true}
        else {throw "The original $Id value is ambiguous. No guessed value will be saved."}
    }
    $record=[pscustomobject]@{Id=$Id;Exists=$exists;Value=$value};Assert-ScopedRecord $record;return $record
}
function Test-ScopedMatch($A,$B) {return ($A.Exists -eq $B.Exists -and [string]$A.Value -ceq [string]$B.Value)}
function Set-ScopedSetting($Record) {
    Assert-ScopedRecord $Record;$space,$name=$Record.Id -split '/',2
    if ($Record.Id -eq 'secure/accessibility_enabled' -and $Record.Exists -and $Record.Value -eq '1' -and (Get-ScopedSetting $Record.Id).Value -ne '1') {
        $services=Get-ScopedSetting 'secure/enabled_accessibility_services';$list=@(ConvertFrom-ServiceList $services.Value)
        if (-not @($list | Where-Object {Test-ProjectivyService $_}).Count -or @($list | Where-Object {-not (Test-ProjectivyService $_)}).Count) {throw 'The accessibility list changed. Review its services on the TV before switching the master setting on.'}
    }
    if ($Record.Id -eq 'secure/accessibility_enabled' -and (-not $Record.Exists -or $Record.Value -eq '0')) {
        $services=Get-ScopedSetting 'secure/enabled_accessibility_services'
        if (@(ConvertFrom-ServiceList $services.Value | Where-Object {-not (Test-ProjectivyService $_)}).Count) {throw 'Other accessibility services are present. The master switch was left unchanged.'}
    }
    $command=if ($Record.Exists) {"settings put $space $name '$($Record.Value)'"} else {"settings delete $space $name"}
    Assert-TidyWriteContinue
    $result=Invoke-TV $command -AllowFailure
    if ($result.Code -ne 0 -or ($result.Out+' '+$result.Error) -match '(?i)(exception|permission deni|error:)') {throw "Fire OS refused $($Record.Id). $($result.Out) $($result.Error)"}
    if (-not (Test-ScopedMatch (Get-ScopedSetting $Record.Id) $Record)) {throw "The value did not read back as requested: $($Record.Id)."}
}
function Assert-MaintenanceOperation($Operation) {
    if ($Operation.Kind -ceq 'ProjectivyPreference') {Assert-ProjectivyPreferenceOperation $Operation;return}
    if ($Operation.Kind -cin @('AppEnabled','AppHidden')) {Assert-RequestedRestoreOperation $Operation;return}
    if ($Operation.Kind -ceq 'FilterVpnSetting') {
        if ($Operation.Name -cnotin @('secure/always_on_vpn_app','secure/always_on_vpn_lockdown') -or $Operation.Before.Id -cne $Operation.Name -or $Operation.After.Id -cne $Operation.Name) {throw 'Unknown local-filter VPN recovery field.'}
        Assert-ScopedRecord $Operation.Before;Assert-ScopedRecord $Operation.After
        if (-not $Operation.After.Exists) {throw 'A VPN recovery cannot delete a settings row.'}
        if ($Operation.Name -ceq 'secure/always_on_vpn_app') {
            if ($Operation.Before.Value -cne 'dnsfilter.android' -or $Operation.After.Value -cne '') {throw 'Only clearing the local filter always-on choice is allowed.'}
        } elseif ($Operation.After.Value -cne '0') {throw 'VPN recovery can only turn block-without-VPN off.'}
        return
    }
    if ($Operation.Kind -ceq 'FilterDisplay') {
        if ($Operation.Name -cne 'localfilter/forceAndroidDisplayMode' -or $Operation.Before.Id -cne $Operation.Name -or $Operation.After.Id -cne $Operation.Name -or $Operation.Before.Exists -isnot [bool] -or $Operation.After.Exists -isnot [bool] -or -not $Operation.Before.Exists -or -not $Operation.After.Exists -or $Operation.Before.Value -cnotin @('none','portrait') -or $Operation.After.Value -cne 'landscape') {throw 'Invalid local filter display operation.'}
        try {$config=ConvertFrom-LocalFilterConfig ([Convert]::FromBase64String($Operation.OriginalConfig))} catch {throw 'Invalid original local filter config in the restore record.'}
        if ($config.Mode -cne $Operation.Before.Value) {throw 'The saved filter config and its original display value disagree.'};return
    }
    if ($Operation.Kind -ne 'ScopedSetting' -or $Operation.Name -cne $Operation.Before.Id -or $Operation.Name -cne $Operation.After.Id) {throw 'Invalid settings operation.'}
    Assert-ScopedRecord $Operation.Before;Assert-ScopedRecord $Operation.After
    if (-not $Operation.After.Exists) {throw 'A new setting action cannot delete a settings row.'}
    $definition=Get-ScopedDefinition $Operation.Name
    if ($definition.Editable -and $Operation.After.Value -notin $definition.Choices) {throw 'Unreviewed setting choice.'}
    if (-not $definition.Editable -and $Operation.Name -notin @('secure/enabled_accessibility_services','secure/accessibility_enabled')) {throw 'This setting is read only.'}
    if ($Operation.Name -eq 'secure/accessibility_enabled' -and $Operation.After.Value -cne '1') {throw 'Only the reviewed Projectivy switch-on operation is accepted.'}
    if ($Operation.Name -eq 'secure/enabled_accessibility_services') {
        $before=@(ConvertFrom-ServiceList $Operation.Before.Value);$after=@(ConvertFrom-ServiceList $Operation.After.Value)
        $beforeOthers=@($before | Where-Object {-not (Test-ProjectivyService $_)}) -join ':'
        $afterOthers=@($after | Where-Object {-not (Test-ProjectivyService $_)}) -join ':'
        $had=@($before | Where-Object {Test-ProjectivyService $_}).Count -gt 0;$has=@($after | Where-Object {Test-ProjectivyService $_}).Count -gt 0
        if ($beforeOthers -cne $afterOthers -or $had -eq $has) {throw 'Only adding or removing the Projectivy service is allowed. Other service entries stay intact.'}
    }
}
function New-ScopedPlan($Changes) {
    $ops=New-Object 'System.Collections.Generic.List[object]';$seen=@{}
    foreach ($change in $Changes) {
        if ($seen.ContainsKey($change.Id)) {throw 'A settings field was selected twice.'};$seen[$change.Id]=$true
        $before=Get-ScopedSetting $change.Id;$after=[pscustomobject]@{Id=$change.Id;Exists=$true;Value=[string]$change.Value};Assert-ScopedRecord $after
        if (Test-ScopedMatch $before $after) {continue}
        $op=[pscustomobject]@{Kind='ScopedSetting';Name=$change.Id;Label=(Get-ScopedDefinition $change.Id).Label;Before=$before;After=$after;Status='Pending';UndoStatus='';Error=''}
        Assert-MaintenanceOperation $op;$ops.Add($op)
    };return $ops.ToArray()
}
function New-ProjectivyHomePlan([switch]$Off) {
    if (-not $Off) {
        $meta=Get-LivePackageMetadata 'com.spocky.projengmenu'
        if ($meta.State -notin @(0,1) -or -not $meta.HiddenRead -or $meta.Hidden) {throw 'Projectivy needs to be installed and visible first.'}
        if ((Invoke-TV 'dumpsys package com.spocky.projengmenu').Out -notmatch 'ProjectivyAccessibilityService') {throw 'The expected Projectivy service was not found. Review this app version on the TV.'}
    }
    $services=Get-ScopedSetting 'secure/enabled_accessibility_services';$flag=Get-ScopedSetting 'secure/accessibility_enabled'
    $list=@(ConvertFrom-ServiceList $services.Value);$changes=@()
    if ($Off) {
        if (@($list | Where-Object {Test-ProjectivyService $_}).Count) {$changes+=@{Id=$services.Id;Value=(@($list | Where-Object {-not (Test-ProjectivyService $_)}) -join ':')}}
    } else {
        if (@($list | Where-Object {$_ -like 'io.github.toolicious.homeonfire/*'}).Count) {throw 'Turn off Home on Fire in its TV app before using Projectivy Home. Two Home redirects can compete.'}
        if ($flag.Value -ne '1' -and @($list | Where-Object {-not (Test-ProjectivyService $_)}).Count) {throw 'Other services are listed while accessibility is off. Review them in the TV accessibility settings first.'}
        if (-not @($list | Where-Object {Test-ProjectivyService $_}).Count) {$changes+=@{Id=$services.Id;Value=(@($list)+$script:ProjectivyService -join ':')}}
        if ($flag.Value -ne '1') {$changes+=@{Id=$flag.Id;Value='1'}}
    };return @(New-ScopedPlan $changes)
}
function Read-MaintenanceRecord([string]$Path) {
    $record=Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($record.Kind -ne 'Maintenance' -or $record.Schema -ne 1 -or @($record.Operations).Count -gt 32 -or -not $record.Identity.Id -or -not $record.Identity.Fingerprint) {throw 'Unknown settings/Home restore record.'}
    $seen=@{}
    foreach ($op in $record.Operations) {
        Assert-MaintenanceOperation $op
        if ($seen.ContainsKey($op.Name) -or $op.Status -notin @('Pending','Attempting','Done','Refused','Unconfirmed') -or $op.UndoStatus -notin @('','Restored','Needs review')) {throw 'Invalid or edited restore record.'};$seen[$op.Name]=$true
    };return $record
}
function Sync-ProjectivyMasterObservation($Record,[string]$Path) {
    # Android can turn this flag on while it binds the service. Accept only the
    # reviewed companion target, after this record verified its own service addition.
    $masters=@($Record.Operations | Where-Object {$_.Name -ceq 'secure/accessibility_enabled' -and $_.Status -ceq 'Pending' -and $_.UndoStatus -ceq ''})
    $services=@($Record.Operations | Where-Object {$_.Name -ceq 'secure/enabled_accessibility_services' -and $_.Status -ceq 'Done' -and $_.UndoStatus -ceq ''})
    if ($masters.Count -ne 1 -or $services.Count -ne 1) {return}
    $master=$masters[0];$service=$services[0]
    Assert-MaintenanceOperation $master;Assert-MaintenanceOperation $service
    $beforeList=@(ConvertFrom-ServiceList $service.Before.Value);$afterList=@(ConvertFrom-ServiceList $service.After.Value)
    if (@($beforeList | Where-Object {Test-ProjectivyService $_}).Count -or $afterList.Count -ne 1 -or -not (Test-ProjectivyService $afterList[0]) -or $master.After.Value -cne '1') {return}
    Assert-ExpectedDeviceIdentity $Record.Identity
    $current=Get-ScopedSetting $master.Name
    Assert-ExpectedDeviceIdentity $Record.Identity
    if (-not (Test-ScopedMatch $current $master.After)) {Assert-ExpectedDeviceIdentity $Record.Identity;return}
    if (-not (Test-ScopedMatch (Get-ScopedSetting $service.Name) $service.After)) {throw 'The accessibility service list changed after the reviewed addition. No master-setting write was sent.'}
    Assert-ExpectedDeviceIdentity $Record.Identity
    $master.Status='Done';$master.Error='';Write-AtomicJson $Path $Record
    Write-TidyLog 'Verified accessibility master: already on after the Projectivy service addition. No extra setting write was needed.'
}
function Invoke-MaintenancePlan($Scan,$Operations,[string]$BackupRoot) {
    Assert-DeviceReady;$identity=Get-DeviceIdentity
    if ($identity.Id -ne $Scan.Identity.Id -or $identity.Fingerprint -ne $Scan.Identity.Fingerprint) {throw 'The TV changed since the settings review.'}
    $seen=@{}
    if (@($Operations).Count -lt 1 -or @($Operations).Count -gt 32) {throw 'Review between one and 32 settings in one plan.'}
    foreach ($op in $Operations) {
        Assert-MaintenanceOperation $op
        if ($op.Kind -ceq 'FilterDisplay') {throw 'New filter display trials are withdrawn. The older records remain readable for recovery and Undo.'}
        if ($op.Name -cin @('secure/enabled_accessibility_services','secure/accessibility_enabled')) {throw 'Accessibility must be selected in the TV settings by the user. No new accessibility plan can be applied. Previously saved Undo records remain available.'}
        if ($op.Status -ne 'Pending' -or $op.UndoStatus -ne '') {throw 'An old settings plan cannot be applied again. Read the TV and create a fresh review.'}
        if ($seen.ContainsKey($op.Name)) {throw 'Duplicate setting in the plan.'};$seen[$op.Name]=$true
    }
    $folder=Join-Path (Join-Path $BackupRoot $identity.Id.Substring(0,16)) ([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')+'-'+[Guid]::NewGuid().ToString('N').Substring(0,8))
    $path=Join-Path $folder 'maintenance.json'
    $record=[pscustomobject]@{Schema=1;Kind='Maintenance';CreatedUtc=[DateTime]::UtcNow.ToString('o');Identity=$identity;Finished=$false;Operations=@($Operations)}
    Write-AtomicJson $path $record;Write-TidyLog "Settings/Home undo record: $path"
    foreach ($op in $record.Operations) {
        if ($op.Status -ceq 'Done') {continue}
        if ($script:CancelRequested) {break}
        $now=Get-DeviceIdentity
        if ($now.Id -ne $identity.Id -or $now.Fingerprint -ne $identity.Fingerprint) {throw 'The selected TV changed. No further settings were sent.'}
        if (-not (Test-ScopedMatch (Get-MaintenanceValue $op $identity) $op.Before)) {
            # The bind can finish between the first companion observation and
            # this loop iteration. Reconcile this same guarded case once more.
            if ($op.Name -ceq 'secure/accessibility_enabled') {Sync-ProjectivyMasterObservation $record $path}
            if ($op.Status -ceq 'Done') {continue}
            throw 'A setting changed outside the review. No further settings were sent.'
        }
        Assert-ExpectedDeviceIdentity $identity
        if ($script:CancelRequested) {break}
        $op.Status='Attempting';Write-AtomicJson $path $record
        try {if ($op.Kind -ceq 'FilterVpnSetting') {Assert-FilterVpnOwner $identity -RequireLocal};Set-MaintenanceValue $op $op.After $identity $op.Before.Value;Assert-ExpectedDeviceIdentity $identity;$op.Status='Done';Write-AtomicJson $path $record;Write-TidyLog "Verified setting: $($op.Label)"}
        catch {$op.Status='Unconfirmed';$op.Error=$_.Exception.Message;Write-AtomicJson $path $record;throw "Settings/Home setup stopped. Its saved record can check or restore attempted changes. $($_.Exception.Message)"}
        if ($op.Name -ceq 'secure/enabled_accessibility_services') {Sync-ProjectivyMasterObservation $record $path}
    }
    $record.Finished=(@($record.Operations | Where-Object Status -notin @('Done','Refused')).Count -eq 0)
    Write-AtomicJson $path $record;Write-TidyLog "Settings/Home record saved: $path";return $path
}
function Test-ProjectivyDerivedUndoValue($Record,$Operation,$Current) {
    # Removing the last service can create an explicit 0 even when the original
    # flag was absent. Accept that value only after this record restored its list.
    if ($Operation.Name -cne 'secure/accessibility_enabled' -or $Operation.Before.Exists -or -not $Current.Exists -or $Current.Value -cne '0') {return $false}
    $services=@($Record.Operations | Where-Object {$_.Name -ceq 'secure/enabled_accessibility_services' -and $_.Status -ceq 'Done' -and $_.UndoStatus -ceq 'Restored'})
    if ($services.Count -ne 1) {return $false};$service=$services[0]
    Assert-MaintenanceOperation $Operation;Assert-MaintenanceOperation $service
    $before=@(ConvertFrom-ServiceList $service.Before.Value);$after=@(ConvertFrom-ServiceList $service.After.Value)
    if ($before.Count -ne 0 -or $after.Count -ne 1 -or -not (Test-ProjectivyService $after[0])) {return $false}
    Assert-ExpectedDeviceIdentity $Record.Identity
    $same=Test-ScopedMatch (Get-ScopedSetting $service.Name) $service.Before
    Assert-ExpectedDeviceIdentity $Record.Identity
    return $same
}
function Invoke-MaintenanceUndo([string]$Path) {
    $record=Read-MaintenanceRecord $Path;Assert-DeviceReady;$identity=Get-DeviceIdentity
    if ($identity.Id -ne $record.Identity.Id -or $identity.Fingerprint -ne $record.Identity.Fingerprint) {throw 'This restore record belongs to another TV or firmware.'}
    # Also recover the pending companion flag in records stopped by older versions.
    Sync-ProjectivyMasterObservation $record $Path
    $ops=@($record.Operations | Where-Object {$_.Status -notin @('Pending','Refused') -and $_.UndoStatus -ne 'Restored'})
    # Check the group first: an outside service-list change also blocks the master switch.
    foreach ($op in $ops) {$current=Get-MaintenanceValue $op $identity;if (-not (Test-ScopedMatch $current $op.Before) -and -not (Test-ScopedMatch $current $op.After) -and -not (Test-ProjectivyDerivedUndoValue $record $op $current)) {throw 'A value changed outside this record. No restore writes were sent.'}}
    [array]::Reverse($ops)
    # Removing our service first lets Android settle its derived master flag.
    # A direct flag-off while the service is bound can be immediately overwritten.
    if (@($ops | Where-Object Name -CEQ 'secure/accessibility_enabled').Count) {
        $serviceOps=@($ops | Where-Object Name -CEQ 'secure/enabled_accessibility_services')
        $ops=@($serviceOps)+@($ops | Where-Object Name -CNE 'secure/enabled_accessibility_services')
    }
    foreach ($op in $ops) {
        if ($script:CancelRequested) {break}
        try {
            Assert-ExpectedDeviceIdentity $identity
            $current=Get-MaintenanceValue $op $identity
            if (-not (Test-ScopedMatch $current $op.Before)) {
                if (-not (Test-ScopedMatch $current $op.After) -and -not (Test-ProjectivyDerivedUndoValue $record $op $current)) {throw 'An outside change was left for review.'}
                Assert-ExpectedDeviceIdentity $identity
                if ($op.Kind -ceq 'FilterVpnSetting') {Assert-FilterVpnOwner $identity}
                Set-MaintenanceValue $op $op.Before $identity $op.After.Value
            }
            Assert-ExpectedDeviceIdentity $identity
            $op.UndoStatus='Restored';$op.Error='';Write-AtomicJson $Path $record
        } catch {
            $op.UndoStatus='Needs review';$op.Error=$_.Exception.Message;Write-AtomicJson $Path $record;throw
        }
    }
    $remaining=@($record.Operations | Where-Object {$_.Status -notin @('Pending','Refused') -and $_.UndoStatus -ne 'Restored'}).Count
    if ($remaining) {Write-TidyLog "Settings/Home Undo stopped: $remaining attempted change(s) still need checking or restoring. Retry this same record."}
    else {Write-TidyLog 'Recorded settings/Home changes restored. Only preferences listed in this record were restored.'}
    if (@($record.Operations | Where-Object {$_.Kind -ceq 'FilterDisplay' -and $_.UndoStatus -ceq 'Restored'}).Count) {Write-TidyLog 'The old filter display preference now matches its original value. The filter was not force-closed. A saved display preference may take effect when its app next opens.'}
}
function Get-SettingsObservations([switch]$EditableOnly) {
    Assert-DeviceReady;$identity=Get-DeviceIdentity
    $rows=New-Object 'System.Collections.Generic.List[object]'
    foreach ($d in @($script:SettingDefinitions | Where-Object {-not $EditableOnly -or $_.Editable})) {
        Update-TidyUI
        if ($script:CancelRequested) {throw 'Settings read stopped. No partial settings result is shown as a completed read.'}
        try {$r=Get-ScopedSetting $d.Id;$rows.Add([pscustomobject]@{Id=$d.Id;Label=$d.Label;State=$(if ($r.Exists) {'Reported'} else {'Not stored'});Value=$r.Value;Note=$d.Note})}
        catch {$rows.Add([pscustomobject]@{Id=$d.Id;Label=$d.Label;State='Unreadable';Value='';Note=$_.Exception.Message})}
    }
    Assert-ExpectedDeviceIdentity $identity
    return $rows.ToArray()
}
function ConvertFrom-ForegroundActivity([string]$Text) {
    $lines=@($Text -split "`n" | Where-Object {$_ -match '^\s*(?:mResumedActivity|topResumedActivity)\s*[:=]'})
    $components=@();$unreadable=$false
    foreach ($line in $lines) {
        if ($line -match '^\s*(?:mResumedActivity|topResumedActivity)\s*[:=]\s*null\s*$') {continue}
        if ($line -match '^\s*(?:mResumedActivity|topResumedActivity)\s*[:=]\s*ActivityRecord\{[^}\r\n]*\bu0\s+([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)+/[A-Za-z0-9_.$]+)(?=\s|})') {$components+=@($Matches[1])}
        else {$unreadable=$true}
    }
    $unique=@($components | Select-Object -Unique)
    if ($unreadable -or $unique.Count -gt 1) {return [pscustomobject]@{State='Ambiguous';Component='';Package=''}}
    if ($unique.Count -ne 1 -or $Text -match '(?im)^\s*(?:Error:|Permission Denial:|java\.lang\.)') {return [pscustomobject]@{State='Unavailable';Component='';Package=''}}
    return [pscustomobject]@{State='Reported';Component=$unique[0];Package=($unique[0] -split '/',2)[0]}
}
function Get-TVForegroundActivity {
    $answer=Invoke-TV 'dumpsys activity activities' -AllowFailure
    if ($answer.Code -ne 0 -or $answer.Error) {return ConvertFrom-ForegroundActivity ''}
    return ConvertFrom-ForegroundActivity $answer.Out
}
function Test-ProjectivyHomeButton($ExpectedIdentity,[ValidateRange(0,15)][int]$WaitSeconds=8) {
    Assert-DeviceReady;Assert-ExpectedDeviceIdentity $ExpectedIdentity
    $before=Get-TVForegroundActivity
    Assert-ExpectedDeviceIdentity $ExpectedIdentity
    if ($script:CancelRequested) {throw 'Home-button test stopped before sending a button.'}
    Send-TVButton 'Home'
    $timer=[Diagnostics.Stopwatch]::StartNew()
    while ($timer.Elapsed.TotalSeconds -lt $WaitSeconds) {
        Update-TidyUI
        if ($script:CancelRequested) {throw 'Home was requested, but the observation was stopped. No launcher result is claimed.'}
        [Threading.Thread]::Sleep(50)
    }
    if ($script:CancelRequested) {throw 'Home was requested, but the observation was stopped. No launcher result is claimed.'}
    $after=Get-TVForegroundActivity
    Assert-ExpectedDeviceIdentity $ExpectedIdentity
    $lines=@("One Home-button test, observed after $WaitSeconds second(s).")
    $lines+=@('Before: '+$(if ($before.State -eq 'Reported') {$before.Component} else {$before.State}))
    $lines+=@('After: '+$(if ($after.State -eq 'Reported') {$after.Component} else {$after.State}))
    if ($after.Component -match '^com\.spocky\.projengmenu/(?:com\.spocky\.projengmenu)?\.ui\.home\.MainActivity$') {
        $lines+=@('Projectivy Home was foreground after this Home request.')
        if ($before.Component -eq $after.Component) {$lines+=@('It was already foreground beforehand. Repeat from another app to check the return to Home.')}
    } elseif ($after.Package -eq 'com.amazon.tv.launcher') {$lines+=@('Amazon Home was foreground at the observation time. Check Projectivy accessibility, Override current launcher and the TV screen.')}
    elseif ($after.Package -eq 'com.spocky.projengmenu') {$lines+=@('A Projectivy activity was foreground, but it was not its recognised Home activity. Check the TV screen and repeat from another app.')}
    else {$lines+=@('The tool could not confirm either Home screen. Check the TV; an unknown or ambiguous read is not success.')}
    $lines+=@('This is one observation. It does not prove the official default, delay-free switching, future Home presses or autostart. Test a real restart separately.')
    return $lines -join "`r`n"
}
# Read-only Home capability assessment. A resolver is not a confirmed usable picker.
function ConvertTo-DwellHomeComponents($Reply) {
    if ($null -eq $Reply -or $Reply.Code -ne 0 -or $Reply.Error -or $Reply.Out -match '(?i)(error:|permission deni|exception|unknown command|no activit)') {return @()}
    $found=New-Object 'System.Collections.Generic.List[string]'
    foreach ($line in ($Reply.Out -split "`n")) {
        $v=$line.Trim()
        if ($v -cmatch '\A[A-Za-z][A-Za-z0-9_.]{0,159}/[A-Za-z_.$][A-Za-z0-9_.$]{0,159}\z' -and -not $found.Contains($v)) {$found.Add($v)}
        if ($found.Count -ge 32) {break}
    }
    return @($found.ToArray())
}
function ConvertTo-DwellActivityKey([string]$Component) {
    if ($Component -cnotmatch '\A([A-Za-z][A-Za-z0-9_.]{0,159})/([A-Za-z_.$][A-Za-z0-9_.$]{0,159})\z') {return ''}
    $package=$Matches[1];$class=$Matches[2]
    if ($class.StartsWith('.')) {$class=$package+$class}
    return ($package+'/'+$class)
}
function Test-DwellHomeComponent([string]$Component) {
    $key=ConvertTo-DwellActivityKey $Component
    return ($key -cin @('org.firetvtidy.apps/org.firetvtidy.apps.MainActivity','org.firetvtidy.apps/org.firetvtidy.apps.HomeAlias'))
}
function ConvertTo-DwellHomeFeature($Reply) {
    if ($null -eq $Reply -or $Reply.Code -ne 0 -or $Reply.Error -or $Reply.Out -match '(?i)(error:|permission deni|exception|unknown command)' -or $Reply.Out.Length -gt 262144) {return 'Unavailable'}
    $features=@(($Reply.Out -split "`n") | ForEach-Object {$_.Trim()} | Where-Object {$_ -cmatch '^feature:[A-Za-z0-9_.]+(?:=[A-Za-z0-9_.-]+)?$'})
    if (-not $features.Count) {return 'Unavailable'}
    if (@($features | Where-Object {$_ -cmatch '^feature:android\.software\.home_screen(?:=\d+)?$'}).Count) {return 'Reported'}
    return 'Not reported'
}
function Resolve-DwellTrustedSettings([string]$Action,$Authorities) {
    if($Action -cnotin @('android.settings.HOME_SETTINGS','android.settings.MANAGE_DEFAULT_APPS_SETTINGS','android.settings.ACCESSIBILITY_SETTINGS')){throw 'Unknown system settings check.'}
    Assert-ScanContinue
    $r=Invoke-TV ('cmd package resolve-activity --brief -a '+$Action) -AllowFailure -TimeoutSeconds 3
    $pickers=@(ConvertTo-DwellHomeComponents $r)
    if($pickers.Count -ne 1){return [pscustomobject]@{State='Not resolved';Component=''}}
    $owner=($pickers[0] -split '/',2)[0]
    if($owner -cnotin @('com.android.settings','com.amazon.tv.settings','com.amazon.tv.settings.v2','com.amazon.tv.launcher')){return [pscustomobject]@{State='Unconfirmed settings activity';Component=''}}
    if(-not $Authorities.ContainsKey($owner)){
        Assert-ScanContinue
        $authority=Invoke-TV ('pm list packages -s --user 0 '+$owner) -AllowFailure -TimeoutSeconds 3
        $Authorities[$owner]=($authority.Code -eq 0 -and -not $authority.Error -and -not ($authority.Out -match '(?i)(error:|permission deni|exception)') -and @(($authority.Out -split "`n") | ForEach-Object {$_.Trim()} | Where-Object {$_ -ceq ('package:'+$owner)}).Count -eq 1)
    }
    if(-not $Authorities[$owner]){return [pscustomobject]@{State='Unconfirmed system settings authority';Component=''}}
    return [pscustomobject]@{State='Resolved (not opened)';Component=$pickers[0]}
}
function Get-DwellHomeCapability($Identity,$Scan=$null) {
    # A short, read-only capability diagnostic. The already completed core scan is
    # used only when its exact device/firmware identity matches. No TV app is opened.
    if ($Identity.Manufacturer -ine 'Amazon' -or $Identity.Model -cnotmatch '^AFT[A-Za-z0-9_.-]{1,50}$') {throw 'Select a verified Fire TV first.'}
    $oldWatch=$script:TidyReadOnlyWatch;$oldLimit=$script:TidyReadOnlyLimitSeconds
    $script:TidyReadOnlyWatch=[Diagnostics.Stopwatch]::StartNew();$script:TidyReadOnlyLimitSeconds=12
    try {Assert-SetupReady $Identity;return Get-DwellHomeCapabilityCore $Identity $Scan}
    finally{$script:TidyReadOnlyWatch=$oldWatch;$script:TidyReadOnlyLimitSeconds=$oldLimit}
}
function Get-DwellHomeCapabilityCore($Identity,$Scan) {
    $model=[string]$Identity.Model;$build=[string]$Identity.Build
    if ($build -cnotmatch '^[-A-Za-z0-9._/]{1,64}$') {$build='unavailable'}
    $result=[pscustomobject]@{Model=$model;Api=[int]$Identity.SDK;Build=$build;DefaultHome='Unavailable';Candidates=@();Picker='Not resolved';PickerComponent='';HomeFeature='Unavailable';StockCandidate=$false;StockComponent='';DwellCandidate=$false;Projectivy='Unknown';HomeOnFire='Unknown';DefaultAppsPicker='Not resolved';DefaultAppsComponent='';AccessibilityPicker='Not resolved';AccessibilityComponent='';RoleRoute='Not confirmed';HomeOnFireInstalled='Unknown';DwellInstalled='Unknown';RedirectRoute='Not confirmed';StartupHint='Not verified'}
    $useScan=($null -ne $Scan -and $Scan.PSObject.Properties['Identity'] -and $Scan.Identity.Id -ceq $Identity.Id -and $Scan.Identity.Fingerprint -ceq $Identity.Fingerprint -and $Scan.PSObject.Properties['HomeResolverComponent'] -and $Scan.PSObject.Properties['ReportedHomeComponents'] -and $Scan.PSObject.Properties['AccessibilityPackages'] -and $Scan.PSObject.Properties['Rows'])
    Assert-ScanContinue
    $result.HomeFeature=ConvertTo-DwellHomeFeature (Invoke-TV 'pm list features' -AllowFailure -TimeoutSeconds 3)
    if($useScan){
        $homes=@(ConvertTo-DwellHomeComponents ([pscustomobject]@{Code=0;Error='';Out=[string]$Scan.HomeResolverComponent}));$result.Candidates=@(ConvertTo-DwellHomeComponents ([pscustomobject]@{Code=0;Error='';Out=($Scan.ReportedHomeComponents -join "`n")}))
        $result.DwellInstalled=if(@($Scan.Rows|Where-Object Package -CEQ 'org.firetvtidy.apps').Count){'Listed'}else{'Not listed'}
        $result.HomeOnFireInstalled=if(@($Scan.Rows|Where-Object Package -CEQ 'io.github.toolicious.homeonfire').Count){'Listed'}else{'Not listed'}
        if($Scan.PSObject.Properties['AccessibilityReadSucceeded'] -and $Scan.AccessibilityReadSucceeded -eq $true){
            $result.Projectivy=if('com.spocky.projengmenu' -cin @($Scan.AccessibilityPackages)){'Listed'}else{'Not listed'}
            $result.HomeOnFire=if('io.github.toolicious.homeonfire' -cin @($Scan.AccessibilityPackages)){'Listed'}else{'Not listed'}
        }
    }else{
        Assert-ScanContinue
        $homes=@(ConvertTo-DwellHomeComponents (Invoke-TV 'cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME' -AllowFailure -TimeoutSeconds 3))
        Assert-ScanContinue
        $result.Candidates=@(ConvertTo-DwellHomeComponents (Invoke-TV 'cmd package query-activities --brief -a android.intent.action.MAIN -c android.intent.category.HOME' -AllowFailure -TimeoutSeconds 3))
        Assert-ScanContinue
        $installed=Invoke-TV 'pm list packages --user 0' -AllowFailure -TimeoutSeconds 3
        if($installed.Code -eq 0 -and -not $installed.Error){try{$names=ConvertFrom-PackageList $installed.Out;$result.DwellInstalled=if($names.ContainsKey('org.firetvtidy.apps')){'Listed'}else{'Not listed'};$result.HomeOnFireInstalled=if($names.ContainsKey('io.github.toolicious.homeonfire')){'Listed'}else{'Not listed'}}catch{}}
        Assert-ScanContinue
        $services=Invoke-TV 'settings get secure enabled_accessibility_services' -AllowFailure -TimeoutSeconds 3
        if ($services.Code -eq 0 -and -not $services.Error -and $services.Out.Trim() -cmatch '^([A-Za-z0-9_.$/]+(?::[A-Za-z0-9_.$/]+)*|null)?$') {
            $result.Projectivy=if($services.Out -cmatch '(?:^|:)com\.spocky\.projengmenu/[^:]+'){'Listed'}else{'Not listed'}
            $result.HomeOnFire=if($services.Out -cmatch '(?:^|:)io\.github\.toolicious\.homeonfire/[^:]+'){'Listed'}else{'Not listed'}
        }
    }
    if($homes.Count -eq 1){$result.DefaultHome=$homes[0]}
    $result.DwellCandidate=(@($result.Candidates|Where-Object {Test-DwellHomeComponent $_}).Count -gt 0)
    $stock=@($result.Candidates|ForEach-Object {ConvertTo-HomeActivityKey $_}|Where-Object {$_}|Select-Object -Unique)
    $result.StockCandidate=($stock.Count -gt 0);if($stock.Count -eq 1){$result.StockComponent=[string]$stock[0]}
    $authorities=@{}
    $picker=Resolve-DwellTrustedSettings 'android.settings.HOME_SETTINGS' $authorities;$result.Picker=$picker.State;$result.PickerComponent=$picker.Component
    $defaults=Resolve-DwellTrustedSettings 'android.settings.MANAGE_DEFAULT_APPS_SETTINGS' $authorities;$result.DefaultAppsPicker=$defaults.State;$result.DefaultAppsComponent=$defaults.Component
    $access=Resolve-DwellTrustedSettings 'android.settings.ACCESSIBILITY_SETTINGS' $authorities;$result.AccessibilityPicker=$access.State;$result.AccessibilityComponent=$access.Component
    Assert-ScanContinue
    $master=Invoke-TV 'settings get secure accessibility_enabled' -AllowFailure -TimeoutSeconds 3
    $suffix=if($master.Code -eq 0 -and -not $master.Error -and $master.Out.Trim() -ceq '1'){' (master on)'}elseif($master.Code -eq 0 -and -not $master.Error -and $master.Out.Trim() -ceq '0'){' (master off)'}else{' (master unknown)'}
    if($result.Projectivy -ceq 'Listed'){$result.Projectivy+=$suffix};if($result.HomeOnFire -ceq 'Listed'){$result.HomeOnFire+=$suffix}
    if($result.Api -ge 29 -and $result.StockCandidate -and $result.DefaultAppsPicker -ceq 'Resolved (not opened)'){$result.RoleRoute='Check on TV (standard recovery settings resolved; actual Home role unknown)'}
    if($result.Api -in @(28,29,30)){$result.RedirectRoute=if($result.AccessibilityPicker -ceq 'Resolved (not opened)'){'Check ordinary TV Accessibility screen; usable toggle not confirmed'}else{'Ordinary Accessibility resolver unavailable; check TV Settings manually before considering helper'}}
    Assert-SetupReady $Identity
    return $result
}
function Get-DwellHomeSelectionOffer($Capability,[ValidateSet('Dwell','Amazon')][string]$Target='Dwell') {
    if ($Capability.HomeFeature -cne 'Reported') {return [pscustomobject]@{CanOpen=$false;Reason='The standard Home screen feature was not reported. No normal picker is offered.'}}
    if ($Capability.Picker -cne 'Resolved (not opened)' -or -not $Capability.PickerComponent) {return [pscustomobject]@{CanOpen=$false;Reason='The normal system Home picker was not resolved.'}}
    if (-not $Capability.StockCandidate) {return [pscustomobject]@{CanOpen=$false;Reason='Amazon Home was not verified in the available Home candidates. Do not change Home until the stock return path is confirmed.'}}
    if ($Target -ceq 'Dwell' -and -not $Capability.DwellCandidate) {return [pscustomobject]@{CanOpen=$false;Reason='Dwell is not currently reported as an eligible Home activity. After updating Dwell, open Settings > Set as Home on the TV, if visible (older Dwell: Manage apps > Set as Home). Complete the normal system confirmation yourself, then run Use Dwell as Home again and verify the Home button. If no Set as Home choice is offered, Dwell remains an ordinary app.'}}
    return [pscustomobject]@{CanOpen=$true;Reason='The system picker and requested candidate are reported; a user selection and real Home-button check are still required.'}
}
function Format-DwellHomeCapability($Capability) {
    $lines=@("$($Capability.Model) | Android API $($Capability.Api) | $($Capability.Build)",
        ('System HOME resolver: '+$Capability.DefaultHome),
        ('HOME screen feature: '+$Capability.HomeFeature),
        ('Home picker: '+$Capability.Picker),
        ('Default apps settings: '+$Capability.DefaultAppsPicker+' | Home role: '+$Capability.RoleRoute),
        ('Accessibility settings: '+$Capability.AccessibilityPicker+' | Home on Fire installed: '+$Capability.HomeOnFireInstalled),
        ('Amazon Home candidate: '+$(if($Capability.StockCandidate){'Listed'}else{'Not confirmed'})),
        ('Dwell is a Home candidate: '+$(if($Capability.DwellCandidate){'Yes'}else{'No'})),
        ('Projectivy service: '+$Capability.Projectivy+' | Home on Fire: '+$Capability.HomeOnFire))
    if ($Capability.Candidates.Count) {$lines+=@('Home candidates: '+($Capability.Candidates -join ', '))}
    $lines+=@('', 'A reported resolver, listed accessibility service or feature flag alone does not prove a physical Home press or a working picker.')
    $offer=Get-DwellHomeSelectionOffer $Capability 'Dwell'
    $lines+=@($offer.Reason)
    if (-not $offer.CanOpen) {$lines+=@('Home on Fire is an optional user-controlled redirect, not a system default. No service or startup setting is switched on here.')}
    return $lines -join [Environment]::NewLine
}
function Format-DwellHomeCompact($Capability) {
    if($null -eq $Capability){return 'System Home: not checked'}
    $system=if(Test-DwellHomeComponent $Capability.DefaultHome){'Dwell'}elseif((ConvertTo-HomeActivityKey $Capability.DefaultHome)){'Amazon Home'}elseif((ConvertTo-DwellActivityKey $Capability.DefaultHome) -clike 'com.spocky.projengmenu/*'){'Projectivy'}else{'unconfirmed'}
    $hint=if($Capability.Projectivy -like 'Listed*' -and $Capability.Projectivy -notlike '*master off*'){' · Projectivy accessibility listed (override not verified)'}else{''}
    $offer=Get-DwellHomeSelectionOffer $Capability 'Dwell'
    $next=if($offer.CanOpen){' · System picker reported'}elseif($Capability.HomeFeature -ceq 'Reported' -and $Capability.Picker -ceq 'Resolved (not opened)' -and $Capability.StockCandidate){' · Check Dwell Settings > Set as Home'}else{' · Normal picker unavailable; check TV settings'}
    return ('System Home: '+$system+$hint+$next)
}
function Format-DwellHomeGuide($Capability) {
    $system=if(Test-DwellHomeComponent $Capability.DefaultHome){'Dwell'}elseif(ConvertTo-HomeActivityKey $Capability.DefaultHome){'Amazon Home'}elseif((ConvertTo-DwellActivityKey $Capability.DefaultHome) -clike 'com.spocky.projengmenu/*'){'Projectivy'}else{'Not confirmed'}
    $offer=Get-DwellHomeSelectionOffer $Capability 'Dwell'
    $normal=if($offer.CanOpen){'System Home picker reported; choose Dwell on the TV.'}elseif($Capability.RoleRoute -like 'Check on TV*'){'System Home role not confirmed. Check Dwell Settings for Set as Home or Choose Home.'}elseif($Capability.Picker -ceq 'Resolved (not opened)'){'Home picker reported, but Dwell is not confirmed as eligible. Check Dwell Settings for Set as Home.'}else{'Normal Home picker not confirmed. Check Dwell Settings for Set as Home if offered.'}
    $access=if($Capability.AccessibilityPicker -ceq 'Resolved (not opened)'){'Accessibility settings reported; the actual service controls are not confirmed.'}else{'Accessibility settings not confirmed; check the normal TV screen manually.'}
    $lines=@('System Home: '+$system,$normal,$access,'Home-button behaviour and startup: not verified.','',
        'Keep Amazon Home installed. If changing Home, turn off Projectivy Override current launcher and Autostart on boot manually first. To restore a normal Home choice, select Amazon Home in the same system picker.')
    if($Capability.Api -in @(28,29,30)){
        $lines+=@('', 'If no normal Home choice is available, Home on Fire is a separate optional accessibility app. First confirm the ordinary Accessibility settings has working service toggles. If blank, blocked or inaccessible, stop. Use Home on Fire options… only after this check.',
            'Choose Dwell in the helper. Keep long-press Home escape enabled and launch on boot disabled until Verify Home button… succeeds and genuine Amazon Home and Settings open normally. Then you may choose Launch on boot and test a restart. Startup is not proven by a Home press.',
            'To undo the helper, switch off its service and Launch on boot. No service or startup setting is switched on here.')
    }else{$lines+=@('The reviewed Home on Fire helper is not offered on this API.')}
    return $lines -join [Environment]::NewLine
}
function Open-DwellAccessibilityScreen($Identity,[string]$ExpectedComponent) {
    # User explicitly chose to open ordinary settings. Verify the current system
    # resolver against the reviewed component; never navigate/select a toggle.
    $expected=ConvertTo-DwellActivityKey $ExpectedComponent
    if(-not $expected){throw 'The ordinary Accessibility screen has not been verified. Open TV Settings > Accessibility manually.'}
    $oldWatch=$script:TidyReadOnlyWatch;$oldLimit=$script:TidyReadOnlyLimitSeconds
    $script:TidyReadOnlyWatch=[Diagnostics.Stopwatch]::StartNew();$script:TidyReadOnlyLimitSeconds=8
    try {Assert-SetupReady $Identity;$fresh=Resolve-DwellTrustedSettings 'android.settings.ACCESSIBILITY_SETTINGS' @{};Assert-SetupReady $Identity}
    finally{$script:TidyReadOnlyWatch=$oldWatch;$script:TidyReadOnlyLimitSeconds=$oldLimit}
    if($fresh.State -cne 'Resolved (not opened)' -or (ConvertTo-DwellActivityKey $fresh.Component) -cne $expected){throw 'The ordinary Accessibility settings resolver changed or is unavailable. No screen was opened. Use TV Settings > Accessibility manually.'}
    Assert-SetupReady $Identity;Assert-ScanContinue
    $reply=Invoke-TV ('am start -W -a android.settings.ACCESSIBILITY_SETTINGS -n '+$fresh.Component) -AllowFailure -TimeoutSeconds 10
    Assert-SetupReady $Identity
    if(-not (Test-FireTVSettingsReply $reply)){throw 'The TV refused opening ordinary Accessibility settings. Open it manually; no service or setting was changed.'}
    $foreground=Get-TVForegroundActivity
    Assert-SetupReady $Identity
    if($foreground.State -ceq 'Reported' -and (ConvertTo-DwellActivityKey $foreground.Component) -ceq $expected){return 'Accessibility settings opened. Look at your TV and confirm that the normal service list and toggles are actually usable. No service was enabled.'}
    return 'Accessibility open request was accepted, but the screen was not confirmed. Look at your TV. Only continue if the normal service list and toggles are usable; no service was enabled.'
}
function Open-DwellHomeSelection($Identity,[ValidateSet('Dwell','Amazon')][string]$Target,[string]$ExpectedPicker) {
    Assert-SetupReady $Identity
    $fresh=Get-DwellHomeCapability $Identity
    $offer=Get-DwellHomeSelectionOffer $fresh $Target
    if (-not $offer.CanOpen -or (ConvertTo-DwellActivityKey $fresh.PickerComponent) -cne (ConvertTo-DwellActivityKey $ExpectedPicker)) {throw 'The Home picker or its candidate list changed after review. No screen was opened. Check again.'}
    # Use only the resolved normal system activity and do not press or select anything in it.
    Assert-SetupReady $Identity
    $answer=Invoke-TV ('am start -W -a android.settings.HOME_SETTINGS -n '+$fresh.PickerComponent) -TimeoutSeconds 15 -AllowFailure
    Assert-SetupReady $Identity
    if (-not (Test-FireTVSettingsReply $answer)) {throw 'The TV refused opening the normal Home picker. No Home setting was changed.'}
    $key=ConvertTo-DwellActivityKey $fresh.PickerComponent
    $foreground=Get-TVForegroundActivity
    Assert-SetupReady $Identity
    if ($foreground.State -ceq 'Reported' -and (ConvertTo-DwellActivityKey $foreground.Component) -ceq $key) {
        return 'The resolved settings activity is in front. Check the TV for the actual Home choices, choose '+$Target+' yourself, then verify the Home button. No setting was selected by Dwell Manager.'
    }
    return 'The Home picker open request was accepted, but its foreground activity was not confirmed. Check the TV. If there is no normal Home choice, do not force it. No setting was selected.'
}
function Get-DwellHomeDestination($Foreground,[string]$ExpectedStock) {
    if ($null -eq $Foreground -or $Foreground.State -cne 'Reported') {return 'Unconfirmed'}
    if (Test-DwellHomeComponent $Foreground.Component) {return 'Dwell'}
    $activity=ConvertTo-DwellActivityKey $Foreground.Component
    if ($activity -ceq 'com.spocky.projengmenu/com.spocky.projengmenu.ui.home.MainActivity') {return 'Projectivy Home'}
    if ($ExpectedStock -and (ConvertTo-HomeActivityKey $Foreground.Component) -ceq (ConvertTo-HomeActivityKey $ExpectedStock)) {return 'Amazon Home'}
    return 'Unconfirmed'
}
function Test-DwellHomeButton($Identity,[ValidateRange(4,30)][int]$Samples=11,[ValidateRange(0,5000)][int]$DelayMs=900) {
    Assert-SetupReady $Identity
    $stock=Get-StockFireHomeActivity $Identity
    Assert-SetupReady $Identity
    # A verified settings screen is a known starting point outside either launcher.
    Open-FireTVSettings $Identity
    $before=Get-FireTVSettingsObservation $Identity
    if ($before.State -cne 'Confirmed') {throw 'A Settings screen outside Dwell was not confirmed. No Home key was sent.'}
    Assert-SetupReady $Identity
    Send-TVButton 'Home'
    $streak=0;$lastKey='';$last='Unconfirmed';$after=$null;$counts=@{Dwell=0;'Amazon Home'=0;'Projectivy Home'=0;Unconfirmed=0;Ambiguous=0;Unavailable=0}
    for ($i=0;$i -lt $Samples;$i++) {
        Assert-SetupReady $Identity
        $after=Get-TVForegroundActivity
        $last=Get-DwellHomeDestination $after $stock
        $counts[$last]++
        if($after.State -in @('Ambiguous','Unavailable')){$counts[$after.State]++}
        $key=if ($null -ne $after) {ConvertTo-DwellActivityKey $after.Component} else {''}
        if ($last -ne 'Unconfirmed' -and $key -and $key -ceq $lastKey) {$streak++}
        elseif ($last -ne 'Unconfirmed' -and $key) {$streak=1}
        else {$streak=0}
        $lastKey=$key
        if ($i+1 -lt $Samples) {
            $clock=[Diagnostics.Stopwatch]::StartNew()
            while ($clock.ElapsedMilliseconds -lt $DelayMs) {Update-TidyUI;if ($script:CancelRequested) {throw 'Home-button check stopped; no destination is claimed.'};[Threading.Thread]::Sleep(30)}
        }
    }
    Assert-SetupReady $Identity
    $default='Unavailable';$resolved=@(ConvertTo-DwellHomeComponents (Invoke-TV 'cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME' -AllowFailure))
    if ($resolved.Count -eq 1) {$default=$resolved[0]}
    Assert-SetupReady $Identity
    return [pscustomobject]@{Destination=$(if($streak -ge 4){$last}else{'Unconfirmed'});FinalComponent=$lastKey;StableFinalSamples=$streak;Samples=$Samples;MinimumObservationMs=($Samples-1)*$DelayMs;Resolver=$default;Observations=$counts;StockObservedCandidate=$stock}
}
function Format-DwellHomeButtonResult($Result) {
    $duration=[Math]::Round($Result.MinimumObservationMs/1000.0,1)
    $lines=@('Home-button check from Fire TV Settings:',('Final stable destination: '+$Result.Destination),('Observed for at least '+$duration+' seconds; '+$Result.StableFinalSamples+' final matching activity samples.'),('System HOME resolver: '+$Result.Resolver))
    if ($Result.Destination -ceq 'Dwell') {
        if (Test-DwellHomeComponent $Result.Resolver) {$lines+=@('Dwell reached the foreground and is also the reported resolver. This is one observed Home press, not proof of future startup behaviour.')}
        else {$lines+=@('Dwell reached the foreground, but the system resolver is not confirmed as Dwell. A redirect may be responsible. This is not proof of a system default.')}
    } elseif ($Result.Destination -ceq 'Projectivy Home') {$lines+=@('Projectivy is still reaching Home. Check its override and boot choice before trying Dwell.')}
    elseif ($Result.Destination -ceq 'Amazon Home') {$lines+=@('Amazon Home opened. Dwell is not confirmed to handle this Home press.')}
    else {$lines+=@('The destination was not stable or did not match a recognised launcher activity. Check the TV. No success is claimed.')}
    if($Result.PSObject.Properties['Observations']){$o=$Result.Observations;$lines+=@('Samples: Dwell '+$o.Dwell+' | Amazon '+$o['Amazon Home']+' | Projectivy '+$o['Projectivy Home']+' | Unconfirmed '+$o.Unconfirmed+' (ambiguous '+$o.Ambiguous+', unavailable '+$o.Unavailable+').')}
    $lines+=@('No Home, accessibility or boot setting was changed by this check. Use a physical Home press to confirm behaviour on your remote.')
    return $lines -join [Environment]::NewLine
}

function Get-ProjectivyHomeReport {
    Assert-DeviceReady;$lines=New-Object 'System.Collections.Generic.List[string]';$identity=Get-DeviceIdentity
    $lines.Add("$($identity.Model), Android API $($identity.SDK)")
    $resolve=(Invoke-TV 'cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME' -AllowFailure).Out.Trim()
    if ($resolve -match '\A[A-Za-z0-9_.]+/[A-Za-z0-9_.$]+\z') {$lines.Add('System Home resolver: '+$resolve)} else {$lines.Add('System Home resolver unavailable on this firmware. A redirect does not prove a new system default.')}
    foreach ($id in @('secure/accessibility_enabled','secure/enabled_accessibility_services')) {try {$r=Get-ScopedSetting $id;$lines.Add($id+': '+$(if ($r.Exists) {$r.Value} else {'not stored'}))} catch {$lines.Add($id+': unreadable')}}
    if (Get-Command Get-AccessibilityRuntimeText -ErrorAction SilentlyContinue) {$lines.Add((Get-AccessibilityRuntimeText))}
    $dump=(Invoke-TV 'dumpsys package com.spocky.projengmenu' -AllowFailure).Out
    $lines.Add('Projectivy boot receiver declared: '+[bool]($dump -match 'StartUpBootReceiver'))
    $foreground=Get-TVForegroundActivity
    $lines.Add('Current foreground activity: '+$(if ($foreground.State -eq 'Reported') {$foreground.Component} else {$foreground.State}))
    $lines.Add('A declared receiver or listed service does not prove autostart or an active Home redirect.')
    $lines.Add('Projectivy Home setup reads its visible Override current launcher and Autostart on boot controls. Private preference files are not edited.')
    $lines.Add('Home setup verifies one real Home press. A saved boot target still needs a real restart to verify startup.')
    Assert-ExpectedDeviceIdentity $identity
    return $lines -join "`r`n"
}
# Opening a screen is separate from changing its preferences or the Home service.
function Test-FireTVSettingsReply($Reply) {
    return ($Reply.Code -eq 0 -and ($Reply.Out+' '+$Reply.Error) -notmatch '(?i)(error:|error\s+type\s+\d+\b|exception|permission deni|unable to resolve|does not exist|status:\s*timeout)')
}
function Get-FireTVSettingsObservation($Identity,[switch]$FinishStep,[switch]$AllowEntryNavigation) {
    Assert-SetupReady $Identity -FinishStep:$FinishStep
    $fg=Get-TVForegroundActivity
    Assert-SetupReady $Identity -FinishStep:$FinishStep
    $state='Unconfirmed';$note=($fg.State+' '+$fg.Component).Trim()
    if ($fg.State -ceq 'Reported') {
        if ($fg.Component -cin @('com.amazon.tv.launcher/.ui.MainSettingsActivity','com.amazon.tv.launcher/com.amazon.tv.launcher.ui.MainSettingsActivity')) {$state='Confirmed'}
        elseif ($fg.Package -cin @('com.amazon.tv.settings','com.amazon.tv.settings.v2') -and $fg.Component -notmatch '(?i)(?:/|\.)hud\.HudActivity$') {$state='Confirmed'}
        elseif ($fg.Package -ceq 'com.amazon.tv.launcher') {
            try {
                $doc=Get-SetupHierarchy $Identity -FinishStep:$FinishStep -AllowLauncherEntry
                if (Test-SetupSettingsGrid $doc) {$state='Confirmed'}
                elseif ($AllowEntryNavigation) {
                    $entry=Find-SetupControl $doc @('Settings')
                    if ($null -ne $entry -and (Test-SetupNavigationControl $entry)) {
                        Invoke-SetupControl $entry $Identity -FinishStep:$FinishStep -Navigation -AllowLauncherEntry
                        $state='Navigation requested';$note='Selected the unique observed Settings entry. Its destination still needs checking.'
                    }
                }
            } catch {
                if ($_.Exception.Data['SetupCaptureFailure']) {throw}
                Assert-SetupReady $Identity -FinishStep:$FinishStep
                $note=$_.Exception.Message
            }
        } elseif ($fg.Package -ceq 'com.spocky.projengmenu') {$note='Projectivy is in front after the Fire TV Settings request.'}
    }
    return [pscustomobject]@{State=$state;Component=$fg.Component;Package=$fg.Package;Note=$note}
}
function Wait-FireTVSettingsScreen($Identity,[switch]$FinishStep,[ValidateRange(0,4000)][int]$WaitMilliseconds=1200,[switch]$NoEntryNavigation) {
    $watch=[Diagnostics.Stopwatch]::StartNew();$same='';$seen=0;$canSelectEntry=(-not $NoEntryNavigation);$observation=$null
    do {
        $observation=Get-FireTVSettingsObservation $Identity -FinishStep:$FinishStep -AllowEntryNavigation:$canSelectEntry
        if ($observation.State -ceq 'Navigation requested') {$canSelectEntry=$false}
        if ($observation.State -ceq 'Confirmed') {
            if ($same -ceq $observation.Component) {$seen++} else {$same=$observation.Component;$seen=1}
            if ($seen -ge 2) {return $observation}
        } else {$same='';$seen=0}
        if ($watch.ElapsedMilliseconds -ge $WaitMilliseconds) {break}
        $pause=[Diagnostics.Stopwatch]::StartNew()
        while ($pause.ElapsedMilliseconds -lt 160) {Update-TidyUI;[Threading.Thread]::Sleep(15)}
        Assert-SetupReady $Identity -FinishStep:$FinishStep
    } while ($true)
    # One short glimpse is not a completed open: a Home redirect can take over.
    if ($observation.State -ceq 'Confirmed') {$observation.State='Unconfirmed';$observation.Note='Settings appeared once, but a second matching foreground observation was not obtained.'}
    return $observation
}
function Open-FireTVSettings($ExpectedIdentity=$null,[switch]$FinishStep) {
    Assert-DeviceReady
    $identity=if ($null -ne $ExpectedIdentity) {$ExpectedIdentity} else {Get-DeviceIdentity}
    Assert-SetupReady $identity -FinishStep:$FinishStep
    $routes=@(
        [pscustomobject]@{Label='Amazon dedicated Settings';Command='am start -W -a amazon.intent.action.MAINSETTINGS -n com.amazon.tv.launcher/.ui.MainSettingsActivity'},
        [pscustomobject]@{Label='Android Settings fallback';Command='am start -a android.settings.SETTINGS'}
    )
    $failures=New-Object 'System.Collections.Generic.List[string]'
    foreach ($route in $routes) {
        Assert-SetupReady $identity -FinishStep:$FinishStep
        Write-TidyLog ('Opening Fire TV Settings: '+$route.Label)
        $answer=Invoke-TV $route.Command -TimeoutSeconds 15 -AllowFailure
        Assert-SetupReady $identity -FinishStep:$FinishStep
        $reply=($answer.Out+' '+$answer.Error).Trim();if ($reply.Length -gt 900) {$reply=$reply.Substring(0,900)+' [truncated]'}
        if (-not (Test-FireTVSettingsReply $answer)) {
            $reason=$route.Label+' refused: '+$reply;$failures.Add($reason);Write-TidyLog $reason;continue
        }
        $observed=Wait-FireTVSettingsScreen $identity -FinishStep:$FinishStep
        if ($observed.State -ceq 'Confirmed') {
            Write-TidyLog ('Verified Fire TV Settings in front: '+$observed.Component+'. No Home or accessibility setting was changed by this open action.')
            return
        }
        $reason=$route.Label+' not confirmed: '+$observed.Note
        if ($reason.Length -gt 1100) {$reason=$reason.Substring(0,1100)+' [truncated]'}
        $failures.Add($reason);Write-TidyLog $reason
    }
    Throw-SetupNavigationError ('Fire TV Settings did not stay in front. '+($failures -join ' | ')+'. Earlier saved changes stay in Undo. No launcher or accessibility preference was changed by this open action.')
}

function Open-FireTVSettingsTile($ExpectedIdentity) {
    Assert-SetupReady $ExpectedIdentity
    $meta=Get-LivePackageMetadata 'org.firetvtidy.settings'
    if (-not $meta.HiddenRead -or $meta.Hidden -or $meta.State -notin @(0,1)) {throw 'The Settings tile is hidden, disabled or unreadable. Restore its earlier cleanup record before opening it.'}
    Assert-SetupReady $ExpectedIdentity
    Write-TidyLog 'Testing the installed Fire TV Settings tile. The PC does not send a second Settings route or press a Settings entry during this check.'
    $answer=Invoke-TV 'am start -W -n org.firetvtidy.settings/.MainActivity -a android.intent.action.MAIN' -TimeoutSeconds 15 -AllowFailure
    Assert-SetupReady $ExpectedIdentity
    if (-not (Test-FireTVSettingsReply $answer)) {
        $reply=($answer.Out+' '+$answer.Error).Trim();if ($reply.Length -gt 1000) {$reply=$reply.Substring(0,1000)+' [truncated]'}
        throw ('The installed Settings tile did not open. '+$reply)
    }
    $seen=Wait-FireTVSettingsScreen $ExpectedIdentity -WaitMilliseconds 4000 -NoEntryNavigation
    if ($seen.State -ceq 'Confirmed') {
        Write-TidyLog ('Verified Fire TV Settings after launching the installed tile: '+$seen.Component+'. You can open Fire TV Settings from Projectivy without the PC.')
        return
    }
    $note=[string]$seen.Note;if ($note.Length -gt 900) {$note=$note.Substring(0,900)+' [truncated]'}
    Write-TidyLog ('Settings tile result not confirmed: '+$note)
    Assert-SetupReady $ExpectedIdentity
    $diagnostic=Invoke-TV 'logcat -d -t 60 -s FireTVTidySettings:W' -TimeoutSeconds 8 -AllowFailure
    Assert-SetupReady $ExpectedIdentity
    $lines=@(($diagnostic.Out -split "`n") | Where-Object {$_ -match 'FireTVTidySettings'})
    if ($lines.Count) {
        $detail=($lines -join ' ').Trim();if ($detail.Length -gt 1500) {$detail=$detail.Substring(0,1500)+' [truncated]'}
        Write-TidyLog ('Recent Settings shortcut app replies: '+$detail)
    }
    Throw-SetupNavigationError ('The Settings tile remains installed, but its Settings route was not verified. '+$note+'. The PC Fire TV Settings button is still available. No Home, accessibility or display preference was changed.')
}

function Open-TVSettings([string]$Kind,[switch]$FinishStep) {
    if ($Kind -ceq 'Projectivy') {Open-KnownHomeApp 'com.spocky.projengmenu';return}
    if ($Kind -ceq 'Settings') {Open-FireTVSettings -FinishStep:$FinishStep;return}
    $command=switch ($Kind) {
        'Home picker' {'am start -a android.settings.HOME_SETTINGS'}
        'Accessibility' {'am start -a android.settings.ACCESSIBILITY_SETTINGS'}
        'Applications' {'am start -a android.settings.MANAGE_APPLICATIONS_SETTINGS'}
        default {throw 'Unknown TV settings screen.'}
    };Assert-DeviceReady;$result=Invoke-TV $command -AllowFailure
    if ($result.Code -ne 0 -or ($result.Out+' '+$result.Error) -match '(?i)(Error:|Error\s+type\s+\d+\b|Exception|unable to resolve|does not exist)') {
        $reply=($result.Out+' '+$result.Error).Trim();if ($reply.Length -gt 1600) {$reply=$reply.Substring(0,1600)+' [truncated]'}
        throw ("The TV did not confirm opening $Kind. Earlier saved changes stay in Undo. Reply: $reply")
    }
    Write-TidyLog "Settings open request: $Kind. Check the TV; an open request is not a saved preference."
}
function Send-TVButton([string]$Button) {
    $keys=@{Up=19;Down=20;Left=21;Right=22;OK=23;Back=4;Home=3;Menu=82}
    if (-not $keys.ContainsKey($Button)) {throw 'Unknown remote button.'};Assert-DeviceReady;$null=Invoke-TV ('input keyevent '+$keys[$Button])
}
function Read-TidyRecord([string]$Path) {
    if ([IO.Path]::GetFileName($Path) -eq 'setup.json') {return Read-AutoSetupRecord $Path}
    if ([IO.Path]::GetFileName($Path) -eq 'maintenance.json') {return Read-MaintenanceRecord $Path};return Read-UndoJournal $Path
}
function Invoke-TidyUndo([string]$Path) {
    if ([IO.Path]::GetFileName($Path) -eq 'setup.json') {Invoke-AutoSetupUndo $Path;return}
    if ([IO.Path]::GetFileName($Path) -eq 'maintenance.json') {Invoke-MaintenanceUndo $Path} else {Invoke-UndoJournal $Path}
}
function Get-RestorableTidyOperations($Record) {
    return @($Record.Operations | Where-Object {$_.Status -notin @('Pending','Refused','Skipped') -and $_.UndoStatus -ne 'Restored'})
}
function Get-DwellRecoveryClass($Restorable) {
    $classes=@(foreach($op in @($Restorable)){
        if($null -eq $op){continue}
        if($op.Kind -cin @('Package','HiddenPackage','ExperimentalPackage')){'Apps'}
        elseif($op.Kind -ceq 'Setting' -and $op.Name -cin @('private_dns_mode','private_dns_specifier')){'DNS'}
        else{'Settings'}
    }) | Sort-Object -Unique
    $classes=@($classes)
    if($classes.Count -eq 0){return 'None'}
    if($classes.Count -gt 1){return 'Combined'}
    return [string]$classes[0]
}
function Test-DwellRecoveryClass([string]$Scope,[string]$Class) {
    return (($Scope -ceq 'Apps' -and $Class -ceq 'Apps') -or
        ($Scope -ceq 'DNS' -and $Class -ceq 'DNS') -or
        ($Scope -ceq 'TV' -and $Class -cin @('Settings','Combined')))
}
function Get-SavedRecordIndex([string]$Root) {
    if (-not (Test-Path -LiteralPath $Root -PathType Container)) {return @()}
    $records=@(foreach ($file in @(Get-ChildItem -LiteralPath $Root -Recurse -File | Where-Object {$_.Name -in @('changes.json','maintenance.json','setup.json')})) {
        try {
            $record=Read-TidyRecord $file.FullName
            $created=[DateTimeOffset]::Parse([string]$record.CreatedUtc,[Globalization.CultureInfo]::InvariantCulture)
            $restorable=@(Get-RestorableTidyOperations $record);$done=$restorable.Count
            $class=Get-DwellRecoveryClass $restorable
            $refused=@($record.Operations | Where-Object Status -eq 'Refused').Count
            [pscustomobject]@{Label="$($created.LocalDateTime.ToString('dd MMM yyyy HH:mm')) | $($record.Identity.Model) | $class changes | $done to check/restore | $refused refused";Path=$file.FullName;CreatedUtc=$created.UtcDateTime;DeviceId=$record.Identity.Id;Fingerprint=$record.Identity.Fingerprint;Remaining=$done;RecoveryClass=$class}
        } catch {Write-TidyLog "Unreadable record left untouched: $($file.FullName)"}
    })
    return @($records | Sort-Object CreatedUtc -Descending)
}
function Get-MaintenanceVerification([string]$Path) {
    $record=Read-MaintenanceRecord $Path;Assert-DeviceReady;$identity=Get-DeviceIdentity
    if ($identity.Id -ne $record.Identity.Id) {throw 'This settings/Home record belongs to another TV.'}
    $lines=@('Read-only settings/Home check: '+$record.CreatedUtc)
    if ($identity.Fingerprint -ne $record.Identity.Fingerprint) {$lines+=@('Firmware changed. Restore is blocked; these are observations only.')}
    foreach ($op in $record.Operations) {
        if ($script:CancelRequested) {$lines+=@('Check stopped. Remaining settings were not inspected.');break}
        if ($op.Status -in @('Pending','Refused') -or $op.UndoStatus -eq 'Restored') {continue}
        Assert-ExpectedDeviceIdentity $identity
        try {$current=Get-MaintenanceValue $op $identity;$state=if (Test-ScopedMatch $current $op.After) {'Matches requested value'} else {'Different now'};$lines+=@($op.Name+': '+$state)} catch {$lines+=@($op.Name+': unreadable')}
        Assert-ExpectedDeviceIdentity $identity
    };Assert-ExpectedDeviceIdentity $identity;return $lines -join "`r`n"
}
function Get-SettingsNameInventory {
    return @(foreach ($space in @('global','secure','system')) {
        $answer=Invoke-TV "content query --uri content://settings/$space --projection name" -AllowFailure
        if ($answer.Code -ne 0 -or $answer.Error -or $answer.Out -match '(?i)(exception|permission deni|error:)') {
            [pscustomobject]@{Id=$space+'/';Label=$space+' settings provider';State='Unreadable';Value='';Note='This provider did not allow name discovery.'};continue
        }
        $found=0;$unreadable=$false
        foreach ($line in ($answer.Out -split "`n")) {
            if (-not $line.Trim()) {continue}
            if ($line -match '^Row:\s*\d+\s+name=([A-Za-z_][A-Za-z0-9_.-]*)\s*$') {
                $found++
                [pscustomobject]@{Id=$space+'/'+$Matches[1];Label=$Matches[1];State='Name found';Value='not read';Note='Discovered field; read only here. Use the TV menu for settings outside the reviewed choices.'}
            } elseif ($line.Trim() -ne 'No result found.') {$unreadable=$true}
        }
        if ($unreadable -or (-not $found -and $answer.Out.Trim() -ne 'No result found.')) {
            [pscustomobject]@{Id=$space+'/';Label=$space+' settings provider';State=$(if ($found) {'Partial discovery'} else {'Unreadable'});Value='';Note='The provider returned an unexpected format. The discovered names are not a complete settings inventory.'}
        } elseif (-not $found) {
            [pscustomobject]@{Id=$space+'/';Label=$space+' settings provider';State='No rows reported';Value='';Note='The provider explicitly reported no rows. This does not prove that Fire OS has no other private preferences.'}
        }
    })
}

function Assert-ProjectivyPreferenceOperation($Operation) {
    if ($Operation.Kind -cne 'ProjectivyPreference' -or $Operation.Name -cnotin @('projectivy/override','projectivy/boot') -or $Operation.ApkSha256 -cne (Get-LauncherDefinition 'projectivy').Sha256) {throw 'Unknown Projectivy preference operation.'}
    foreach ($r in @($Operation.Before,$Operation.After)) {
        if ($r.Id -cne $Operation.Name -or $r.Exists -isnot [bool] -or -not $r.Exists -or $r.Value -isnot [string] -or -not $r.Value.Trim() -or $r.Value.Length -gt 120 -or $r.Value -match '[\r\n\x00-\x1f]') {throw 'Invalid Projectivy preference value.'}
    }
    if ($Operation.Name -ceq 'projectivy/override' -and ($Operation.Before.Value -cnotin @('On','Off') -or $Operation.After.Value -cnotin @('On','Off'))) {throw 'Unknown Projectivy override state.'}
    if ($Operation.Name -ceq 'projectivy/boot' -and $Operation.After.Value -cnotin @('Projectivy Launcher','Disabled','None','No action','Off')) {throw 'Unreviewed Projectivy boot target.'}
}
function Write-ProjectivyMenuDiagnostic($Identity,[string]$Reason) {
    try {
        $snapshot=$script:ProjectivyLastMenu
        if ($null -eq $snapshot -or $snapshot.Identity.Id -cne $Identity.Id -or $snapshot.Identity.Fingerprint -cne $Identity.Fingerprint) {Write-TidyLog 'Projectivy menu: no fresh application-preferences hierarchy was captured.';return}
        $texts=@(@(foreach ($node in @($snapshot.Doc.SelectNodes('//node'))) {
            $resource=$node.GetAttribute('resource-id');$text=($node.GetAttribute('text') -replace '\s+',' ').Trim()
            if ($text -and $node.GetAttribute('password') -cne 'true' -and ($node.GetAttribute('class') -notmatch 'EditText' -or $resource -match '/guidedactions_item_(?:title|description)$')) {if ($text.Length -gt 120) {$text=$text.Substring(0,120)};$text}
        }) | Select-Object -Unique | Select-Object -First 32)
        $trace=@();$traceVariable=Get-Variable ProjectivyNavigationTrace -Scope Script -ErrorAction SilentlyContinue
        if ($null -ne $traceVariable) {$trace=@($traceVariable.Value)}
        $actions=@(Get-ProjectivyMenuRows $snapshot.Doc)
        $record=[pscustomobject]@{Schema=2;Identity=$Identity;CreatedUtc=[DateTime]::UtcNow.ToString('o');Foreground=$snapshot.Foreground;Reason=$Reason;VisibleText=$texts;VisibleActions=$actions;Navigation=$trace;Hierarchy=$snapshot.Doc.OuterXml}
        Write-AtomicJson (Join-Path $script:DataRoot ('Diagnostics/Projectivy-menu-'+$Identity.Id+'.json')) $record
        Write-TidyLog ('Projectivy menu screen: '+$snapshot.Foreground.Component)
        Write-TidyLog ('Projectivy visible menu text: '+($texts -join ' | '))
        Write-TidyLog ('Projectivy action rows: '+($actions -join ' | '))
        if ($trace.Count) {Write-TidyLog ('Projectivy menu search: '+($trace -join ' | '))}
    } catch {Write-TidyLog ('Projectivy menu diagnostics could not be saved: '+$_.Exception.Message)}
}
function Get-ProjectivyMenuRows($Doc) {
    $count=0
    return @(foreach ($list in @($Doc.SelectNodes('//node') | Where-Object {$_.GetAttribute('resource-id') -cmatch '^com\.spocky\.projengmenu:id/guidedactions_list2?$'})) {foreach ($row in @($list.SelectNodes('./node'))) {
        $count++;if ($count -gt 24) {break}
        $inside=@($row)+@($row.SelectNodes('.//node'));$texts=@(foreach ($node in $inside) {
            if ($node.GetAttribute('password') -ceq 'true') {continue}
            $resource=$node.GetAttribute('resource-id')
            if ($resource -cnotmatch '^com\.spocky\.projengmenu:id/guidedactions_item_(?:title|description)$') {continue}
            $value=($node.GetAttribute('text') -replace '\s+',' ').Trim();if (-not $value) {continue};if ($value.Length -gt 170) {$value=$value.Substring(0,170)}
            $resource.Substring($resource.LastIndexOf('/')+1)+'="'+$value+'"'
        })
        $focus=if (@($inside | Where-Object {$_.GetAttribute('focused') -ceq 'true'}).Count) {'focused'} else {'unfocused'}
        $states=@($inside | Where-Object {$_.GetAttribute('password') -cne 'true'} | ForEach-Object {Get-SetupNodeTexts $_} | Where-Object {$_ -cin @('on','off')} | Select-Object -Unique)
        ($texts -join '; ')+' ['+$focus+'; '+$row.GetAttribute('class')+'; enabled='+$row.GetAttribute('enabled')+'; checkable='+$row.GetAttribute('checkable')+'; checked='+$row.GetAttribute('checked')+'; visible state='+($states -join '/')+']'
    }})
}
function Add-ProjectivyNavigationTrace([string]$Message) {
    if ($script:ProjectivyNavigationTrace.Count -lt 80) {$script:ProjectivyNavigationTrace+=@($Message)}
}
function Find-ProjectivyMenuControl($Identity,[string[]]$Names,[ValidateRange(1,32)][int]$MaxSteps=24) {
    # A GuidedStep may reopen at a previously selected row. Search both ways;
    # heading text is never clicked and arrows never toggle a preference.
    $label=$Names[0];Add-ProjectivyNavigationTrace ('Find '+$label)
    foreach ($direction in @('Up','Down')) {
        $seen=@{};$steps=0
        for ($i=0;$i -le $MaxSteps;$i++) {
            $doc=Get-SetupHierarchy $Identity -Surface Projectivy
            if ($i -eq 0 -and $direction -ceq 'Up') {Add-ProjectivyNavigationTrace ('Visible rows: '+((Get-ProjectivyMenuRows $doc) -join ' | '))}
            $control=Find-SetupControl $doc $Names
            if ($null -ne $control) {Add-ProjectivyNavigationTrace ($direction+' '+$steps+': found '+$label+' via '+$control.LabelNode.GetAttribute('resource-id'));return $control}
            $bytes=[Text.Encoding]::UTF8.GetBytes($doc.OuterXml);$sha=[Security.Cryptography.SHA256]::Create()
            try {$signature=[BitConverter]::ToString($sha.ComputeHash($bytes))} finally {$sha.Dispose()}
            if ($seen.ContainsKey($signature)) {Add-ProjectivyNavigationTrace ($direction+' '+$steps+': end or repeated focus');break}
            $seen[$signature]=$true
            if ($i -eq $MaxSteps) {Add-ProjectivyNavigationTrace ($direction+' '+$steps+': search limit');break}
            Assert-SetupReady $Identity;Send-TVButton $direction;$steps++
        }
    }
    throw ('Projectivy did not expose an actionable '+$label+' after searching up and down. No preference was changed. See Activity for the menu and focus details.')
}
function Open-ProjectivyPreferences($Identity,[string]$Id) {
    Assert-ExpectedDeviceIdentity $Identity;Assert-TidyWriteContinue
    $script:ProjectivyLastMenu=$null;$script:ProjectivyNavigationTrace=@()
    # In the supplied APK, Projectivy Launcher settings is the guidance title.
    # General/Power are action rows in a scrolling list, not a fixed viewport.
    $result=Invoke-TV 'am start -W -a android.intent.action.APPLICATION_PREFERENCES -n com.spocky.projengmenu/com.spocky.projengmenu.ui.guidedActions.activities.settings.AppSettingsActivity -f 0x10008000' -AllowFailure
    if ($result.Code -ne 0 -or ($result.Out+' '+$result.Error) -match '(?i)(Error:|Exception|does not exist|unable to resolve)') {throw 'Projectivy did not open its settings activity.'}
    $names=if ($Id -ceq 'projectivy/override') {@('Override current launcher',$script:ProjectivyOverrideDescription)} elseif ($Id -ceq 'projectivy/boot') {@('Autostart on boot')} else {throw 'Unknown Projectivy preference.'}
    $page=if ($Id -ceq 'projectivy/override') {'General'} else {'Power'}
    $doc=Get-SetupHierarchy $Identity -Surface Projectivy
    if ($null -eq (Find-SetupControl $doc $names)) {
        $control=Find-ProjectivyMenuControl $Identity @($page)
        Invoke-SetupControl $control $Identity -Navigation -Surface Projectivy
        Add-ProjectivyNavigationTrace ('Opened '+$page)
    }
    $target=Find-ProjectivyMenuControl $Identity $names
    if ($null -eq $target) {throw ('Projectivy did not expose '+$names[0]+'. No preference was changed.')}
    return [pscustomobject]@{Doc=(Get-SetupHierarchy $Identity -Surface Projectivy);Names=$names}
}
function Read-ProjectivyPreference($Identity,[string]$Id) {
    try {
    $page=Open-ProjectivyPreferences $Identity $Id
    if ($Id -ceq 'projectivy/override') {
        $value=Read-SetupToggle $page.Doc ([pscustomobject]@{Names=$page.Names})
        return [pscustomobject]@{Record=[pscustomobject]@{Id=$Id;Exists=$true;Value=$value.Value};Control=$value.Control}
    }
    $control=Find-SetupControl $page.Doc $page.Names
    $row=$control.Action;$values=@()
    foreach ($n in @($row)+@($row.SelectNodes('.//node'))) {
        $resource=$n.GetAttribute('resource-id');$text=($n.GetAttribute('text') -replace '[\uFFFC\uFE0E\uFE0F]','').Trim()
        if ($resource -match '/(?:summary|guidedactions_item_description)$' -and $text -and $text -cnotin $page.Names) {$values+=@($text)}
    }
    $values=@($values | Select-Object -Unique)
    if ($values.Count -ne 1) {throw 'Projectivy boot choice did not expose one readable summary. No boot preference was changed.'}
    return [pscustomobject]@{Record=[pscustomobject]@{Id=$Id;Exists=$true;Value=$values[0]};Control=$control}
    } catch {Write-ProjectivyMenuDiagnostic $Identity $_.Exception.Message;throw}
}
function Get-ProjectivyBootOffChoice($Identity,$Current) {
    Invoke-SetupControl $Current.Control $Identity -Surface Projectivy
    $doc=Get-SetupHierarchy $Identity -Surface Projectivy
    $choices=@(foreach ($name in @('Disabled','None','No action','Off')) {$c=Find-SetupControl $doc @($name);if ($null -ne $c) {[pscustomobject]@{Name=$name;Control=$c}}})
    if ($choices.Count -ne 1) {throw 'Projectivy did not expose one recognised boot-off choice. Nothing was selected.'}
    Assert-ExpectedDeviceIdentity $Identity;Send-TVButton Back
    return $choices[0].Name
}
function New-ProjectivyPreferencePlan($Identity,[switch]$Off) {
    $ops=@();$definition=Get-LauncherDefinition 'projectivy'
    foreach ($id in @('projectivy/override','projectivy/boot')) {
        $now=Read-ProjectivyPreference $Identity $id
        $after=if ($id -ceq 'projectivy/override') {if ($Off) {'Off'} else {'On'}} else {'Projectivy Launcher'}
        if ($Off -and $id -ceq 'projectivy/boot') {
            if ($now.Record.Value -cne 'Projectivy Launcher') {continue}
            $after=Get-ProjectivyBootOffChoice $Identity $now
        }
        if ($now.Record.Value -ceq $after) {continue}
        $label=if ($id -ceq 'projectivy/override') {'Projectivy Home override'} else {'Projectivy boot target'}
        $op=[pscustomobject]@{Kind='ProjectivyPreference';Name=$id;Label=$label;ApkSha256=$definition.Sha256;Before=$now.Record;After=[pscustomobject]@{Id=$id;Exists=$true;Value=$after};Status='Pending';UndoStatus='';Error=''}
        Assert-ProjectivyPreferenceOperation $op;$ops+=@($op)
    }
    return $ops
}
function Set-ProjectivyPreference($Operation,$Value,$Identity,[string]$ExpectedValue) {
    Assert-ProjectivyPreferenceOperation $Operation
    if (-not (Test-ScopedMatch $Value $Operation.Before) -and -not (Test-ScopedMatch $Value $Operation.After)) {throw 'The Projectivy target was not in this review.'}
    Assert-SuppliedProjectivyInstalled $Identity $script:DataRoot
    $now=Read-ProjectivyPreference $Identity $Operation.Name
    if ($now.Record.Value -cne $ExpectedValue) {throw 'Projectivy changed outside the review. No preference was changed.'}
    if ($now.Record.Value -ceq $Value.Value) {return}
    Invoke-SetupControl $now.Control $Identity -Surface Projectivy
    if ($Operation.Name -ceq 'projectivy/boot') {
        $doc=Get-SetupHierarchy $Identity -Surface Projectivy
        $choice=Find-SetupControl $doc @($Value.Value)
        if ($null -eq $choice) {throw 'The reviewed Projectivy boot choice is not visible. Nothing was selected.'}
        Invoke-SetupControl $choice $Identity -Surface Projectivy
        $doc=Get-SetupHierarchy $Identity -Surface Projectivy
        $ok=Find-SetupControl $doc @('OK')
        if ($null -ne $ok -and $null -ne (Find-SetupControl $doc @('Autostart on boot'))) {
            $selected=Find-SetupControl $doc @($Value.Value)
            if ($null -ne $selected -and @(@($selected.Action)+@($selected.Action.SelectNodes('.//node')) | Where-Object {$_.GetAttribute('checked') -ceq 'true'}).Count) {Invoke-SetupControl $ok $Identity -Surface Projectivy}
        }
    }
    $saved=Read-ProjectivyPreference $Identity $Operation.Name
    if (-not (Test-ScopedMatch $saved.Record $Value)) {throw 'Projectivy did not retain the requested preference. The attempted change is in Undo.'}
}
function Confirm-ProjectivyHome($Identity,[ValidateRange(0,15)][int]$WaitSeconds=8) {
    Assert-SuppliedProjectivyInstalled $Identity $script:DataRoot
    Set-TidyProgress 'CheckingHomeButton'
    Open-FireTVSettings $Identity
    $before=Get-TVForegroundActivity
    if ($before.State -cne 'Reported' -or $before.Package -cnotin @('com.amazon.tv.launcher','com.amazon.tv.settings','com.amazon.tv.settings.v2')) {throw 'An outside Settings screen was not confirmed. Home behaviour remains unverified.'}
    Assert-ExpectedDeviceIdentity $Identity;Assert-TidyWriteContinue;Send-TVButton Home
    $timer=[Diagnostics.Stopwatch]::StartNew();$after=$null
    do {
        Assert-ExpectedDeviceIdentity $Identity
        if ($script:CancelRequested) {throw 'Home verification stopped. Saved settings remain in Undo.'}
        $after=Get-TVForegroundActivity
        if ($after.State -ceq 'Reported' -and $after.Component -cmatch '^com\.spocky\.projengmenu/(?:com\.spocky\.projengmenu)?\.ui\.home\.MainActivity$') {break}
        if ($timer.Elapsed.TotalSeconds -ge $WaitSeconds) {break}
        Update-TidyUI;[Threading.Thread]::Sleep(150)
    } while ($true)
    $confirmed=($null -ne $after -and $after.State -ceq 'Reported' -and $after.Component -cmatch '^com\.spocky\.projengmenu/(?:com\.spocky\.projengmenu)?\.ui\.home\.MainActivity$')
    $result=[pscustomobject]@{Identity=$Identity;CheckedUtc=[DateTime]::UtcNow.ToString('o');HomeConfirmed=$confirmed;Before=$before;After=$after;ElapsedSeconds=$timer.Elapsed.TotalSeconds}
    $script:ProjectivyHomeObservation=$result
    Write-AtomicJson (Join-Path $script:DataRoot ('Diagnostics/Projectivy-Home-'+$Identity.Id+'.json')) $result
    Write-TidyLog ('Home button observation: '+$(if ($confirmed) {'Projectivy launcher confirmed'} else {'not confirmed'})+' | '+$after.Component)
    return $result
}

# A direct request and a real Home-button test prove different things. Only trust the
# specific HOME activity resolved for Amazon. Settings sometimes shares that package.
function ConvertTo-HomeActivityKey([string]$Component) {
    if ($Component -cnotmatch '^com\.amazon\.tv\.launcher/([A-Za-z_.$][A-Za-z0-9_.$]*)$') {return ''}
    $name=$Matches[1];if ($name.StartsWith('.')) {$name='com.amazon.tv.launcher'+$name}
    return ('com.amazon.tv.launcher/'+$name)
}
function Get-StockFireHomeActivity($Identity) {
    $query='resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME -p com.amazon.tv.launcher'
    foreach ($prefix in @('cmd package','pm')) {
        Assert-SetupReady $Identity
        $r=Invoke-TV ($prefix+' '+$query) -AllowFailure -TimeoutSeconds 5
        $components=@(ConvertTo-DwellHomeComponents $r)
        if($components.Count -eq 1){$found=ConvertTo-HomeActivityKey $components[0];if($found){return $found}}
    }
    # Some Fire OS package-shell builds reject -p. Only fall back when the normal
    # current resolver itself is the exact stock Home activity; never guess a class.
    Assert-SetupReady $Identity
    $r=Invoke-TV 'cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME' -AllowFailure -TimeoutSeconds 5
    $components=@(ConvertTo-DwellHomeComponents $r)
    if($components.Count -eq 1){$found=ConvertTo-HomeActivityKey $components[0];if($found){return $found}}
    return ''
}
function Confirm-StockFireHome($Identity,[string]$Expected,[int]$Samples=11,[int]$DelayMs=850) {
    # Sample through the end; a redirect can take a short time to bring its screen back.
    $expectedKey=ConvertTo-HomeActivityKey $Expected
    if (-not $expectedKey) {return $false}
    $streak=0
    for ($i=0;$i -lt $Samples;$i++) {
        Assert-SetupReady $Identity
        $current=Get-TVForegroundActivity
        if ($current.State -ceq 'Reported' -and (ConvertTo-HomeActivityKey $current.Component) -ceq $expectedKey) {$streak++} else {$streak=0}
        if ($i+1 -lt $Samples) {
            $clock=[Diagnostics.Stopwatch]::StartNew()
            while ($clock.ElapsedMilliseconds -lt $DelayMs) {Update-TidyUI;if ($script:CancelRequested) {throw 'Home check stopped.'};[Threading.Thread]::Sleep(30)}
        }
    }
    Assert-SetupReady $Identity
    return ($streak -ge 2)
}
function Open-StockFireHome($Identity,[switch]$CheckButton) {
    Assert-SetupReady $Identity
    $expected=Get-StockFireHomeActivity $Identity
    if ($CheckButton) {
        Open-FireTVSettings $Identity
        Assert-SetupReady $Identity
        Send-TVButton 'Home'
    } else {
        Assert-SetupReady $Identity
        $r=Invoke-TV 'am start -W -a android.intent.action.MAIN -c android.intent.category.HOME -p com.amazon.tv.launcher' -TimeoutSeconds 15 -AllowFailure
        if (-not (Test-FireTVSettingsReply $r)) {throw 'Fire OS refused to open Amazon Home. In Projectivy settings, open General and turn off Override current launcher.'}
    }
    if (-not (Confirm-StockFireHome $Identity $expected)) {
        $m=if ($CheckButton) {'The Home button did not return to a verified Amazon Home screen.'} else {'Tidy could not confirm that Amazon Home stayed open.'}
        throw ($m+' In Projectivy settings, turn off General > Override current launcher. If Home on Fire is enabled, switch it off there too. No app was removed.')
    }
    $message=if ($CheckButton) {'Home on your remote returned to Amazon Home from Settings.'} else {'Amazon Home opened. Your Home button setting was not changed.'}
    Write-TidyLog $message
    return $message
}
