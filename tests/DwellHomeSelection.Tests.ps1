$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
. (Join-Path $root 'App/Engine.ps1')
. (Join-Path $root 'App/Maintenance.ps1')
$script:n=0
function Check($condition,[string]$message){if(-not $condition){throw $message};$script:n++}
function Refused([scriptblock]$action,[string]$message){$failed=$false;try {$null=& $action}catch{$failed=$true};Check $failed $message}
function FunctionAst($file,$name){
    $tokens=$errors=$null;$tree=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root $file),[ref]$tokens,[ref]$errors)
    if($errors.Count){throw ($errors -join ';')}
    return $tree.Find({param($node)$node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $name},$true)
}
$id=[pscustomobject]@{Model='AFTEXAMPLE';Manufacturer='Amazon';SDK=30;Build='TEST-build';Id='FIXTURE';Fingerprint='fixture-firmware';Serial='fixture-serial'}
$script:CancelRequested=$false;$script:authorized=$true;$script:calls=@();$script:homeSent=0;$script:settingsOpened=0;$script:features='feature:android.software.home_screen';$script:picker='com.android.settings/.HomeSettings';$script:authority='package:com.android.settings';$script:stock='com.amazon.tv.launcher/.ui.HomeActivity';$script:alias='org.firetvtidy.apps/.HomeAlias';$script:dwellMain='org.firetvtidy.apps/.MainActivity';$script:resolver=$script:stock;$script:candidates=@($script:stock,$script:alias);$script:services='com.spocky.projengmenu/.Service:other.private.package/.Service';$script:foreground=$script:picker;$script:frames=@();$script:frameIndex=0;$script:settingsConfirmed=$true;$script:defaults='com.android.settings/.DefaultApps';$script:access='com.android.settings/.Accessibility';$script:installedApps="package:com.amazon.tv.launcher`npackage:org.firetvtidy.apps"
function Assert-SetupReady($identity){if(-not $script:authorized -or $script:CancelRequested -or $identity.Id -cne 'FIXTURE'){throw 'Not authorized or cancelled'}}
function Invoke-TV($cmd,[switch]$AllowFailure,[int]$TimeoutSeconds){
    $script:calls+=@($cmd)
    $out=switch -Regex ($cmd){
      '^pm list features$' {$script:features;break}
      '^pm list packages --user 0$' {$script:installedApps;break}
      '^cmd package resolve-activity --brief -a android.settings.MANAGE_DEFAULT_APPS_SETTINGS$' {$script:defaults;break}
      '^cmd package resolve-activity --brief -a android.settings.ACCESSIBILITY_SETTINGS$' {$script:access;break}
      '^cmd package resolve-activity --brief -a android.intent.action.MAIN' {$script:resolver;break}
      '^cmd package query-activities --brief -a android.intent.action.MAIN' {$script:candidates -join "`n";break}
      '^cmd package resolve-activity --brief -a android.settings.HOME_SETTINGS$' {$script:picker;break}
      '^pm list packages -s --user 0 (com.android.settings|com.amazon.tv.launcher)$' {$script:authority;break}
      '^settings get secure enabled_accessibility_services$' {$script:services;break}
      '^settings get secure accessibility_enabled$' {'1';break}
      '^am start -W -a android.settings.HOME_SETTINGS -n com.android.settings/\.HomeSettings$' {'Status: ok';break}
      '^am start -W -a android.settings.ACCESSIBILITY_SETTINGS -n com.android.settings/\.Accessibility$' {'Status: ok';break}
      default {throw ('Unexpected TV command '+$cmd)}
    };[pscustomobject]@{Code=0;Out=[string]$out;Error=''}
}
function Get-TVForegroundActivity {
    $component=if($script:frames.Count) {$v=$script:frames[[Math]::Min($script:frameIndex,$script:frames.Count-1)];$script:frameIndex++;$v} else {$script:foreground}
    return [pscustomobject]@{State=$(if($component){'Reported'}else{'Ambiguous'});Component=[string]$component;Package=$(if($component){($component -split '/',2)[0]}else{''})}
}
function Get-StockFireHomeActivity($identity){return $script:stock}
function Open-FireTVSettings($identity){Assert-SetupReady $identity;$script:settingsOpened++}
function Get-FireTVSettingsObservation($identity){return [pscustomobject]@{State=$(if($script:settingsConfirmed){'Confirmed'}else{'Unconfirmed'})}}
function Send-TVButton($button){if($button -cne 'Home'){throw 'Unexpected remote key'};Assert-SetupReady $id;$script:homeSent++}
function Update-TidyUI{}
$cap=Get-DwellHomeCapability $id
Check ($cap.HomeFeature -ceq 'Reported' -and $cap.StockCandidate -and $cap.DwellCandidate -and $cap.StockComponent -ceq 'com.amazon.tv.launcher/com.amazon.tv.launcher.ui.HomeActivity') 'reported feature and exact stock/Dwell candidates'
Check ($cap.Picker -ceq 'Resolved (not opened)' -and $cap.PickerComponent -ceq $script:picker) 'actual system settings authority verified, not opened'
Check ($script:calls.Count -eq 10 -and -not ($script:calls -match 'am start|settings put|pm grant|input keyevent|set-home-activity|uninstall|disable')) 'capability is strictly read-only'
Check ((Get-DwellHomeSelectionOffer $cap 'Dwell').CanOpen -and (Get-DwellHomeSelectionOffer $cap 'Amazon').CanOpen) 'both regular user picker choices with verified stock recovery'
# Actual AFTKM-style current system resolver remains Amazon; no fabricated picker/role or Home result.
$script:picker='No activity found';$script:defaults='No activity found';$script:access='No activity found';$script:resolver='com.amazon.tv.launcher/.ui.HomeActivity_vNext';$script:candidates=@($script:resolver)
$script:features='feature:android.hardware.wifi';$script:calls=@();$cap=Get-DwellHomeCapability $id
Check ($cap.DefaultHome -ceq 'com.amazon.tv.launcher/.ui.HomeActivity_vNext' -and -not (Get-DwellHomeSelectionOffer $cap 'Dwell').CanOpen -and $cap.RoleRoute -ceq 'Not confirmed' -and $cap.AccessibilityPicker -ceq 'Not resolved') 'AFTKM stock resolver is proven, role/ordinary accessibility not proven'
Check ((Format-DwellHomeGuide $cap) -match 'not verified' -and (Format-DwellHomeGuide $cap) -notmatch 'Home on Fire options|separate optional accessibility app' -and (Format-DwellHomeGuide $cap) -match 'actual restart') 'normal fallback does not suggest an absent helper; startup verification separated'
$script:defaults='com.android.settings/.DefaultApps';$script:access='com.android.settings/.Accessibility';$script:calls=@()
$scan=[pscustomobject]@{Identity=$id;HomeResolverComponent=$script:resolver;ReportedHomeComponents=@($script:resolver);AccessibilityReadSucceeded=$true;AccessibilityPackages=@('com.spocky.projengmenu');Rows=@([pscustomobject]@{Package='org.firetvtidy.apps'})}
$cap=Get-DwellHomeCapability $id $scan
Check ($cap.RoleRoute -like 'Check on TV*' -and $cap.DwellInstalled -ceq 'Listed' -and $cap.HomeOnFireInstalled -ceq 'Not listed' -and $cap.StockCandidate) 'normal recovery resolver is only a route candidate'
Check ($script:calls.Count -eq 6 -and -not ($script:calls -match 'android.intent.action.MAIN|enabled_accessibility_services|pm list packages --user 0$')) 'reuses fresh core HOME, services and package list; only six bounded capability commands'
$scan.AccessibilityReadSucceeded=$false;$cap=Get-DwellHomeCapability $id $scan;Check ($cap.Projectivy -ceq 'Unknown' -and $cap.HomeOnFire -ceq 'Unknown') 'unverified accessibility read does not claim absent or active service';$scan.AccessibilityReadSucceeded=$true
$script:calls=@();Refused {New-HomeOnFirePermissionPlan $scan} 'new helper privileged grant blocked';Refused {Set-HomeOnFirePermission $true} 'direct grant blocked';Check ($script:calls.Count -eq 0) 'no grant sent'
$script:picker='com.android.settings/.HomeSettings';$script:resolver=$script:stock;$script:candidates=@($script:stock,$script:alias)
# Explicit ordinary Accessibility opener verifies exact trusted component, never grants.
$script:calls=@();$script:foreground='com.android.settings/.Accessibility';$reply=Open-DwellAccessibilityScreen $id 'com.android.settings/.Accessibility'
Check ($reply -match 'normal service list and toggles' -and @($script:calls|Where-Object {$_ -match '^am start'}).Count -eq 1 -and -not ($script:calls -match 'settings put|pm grant|input keyevent|set-home-activity')) 'explicit Accessibility opener uses only trusted ordinary settings, no service mutation'
$script:calls=@();$script:access='other.private.package/.Accessibility';Refused {Open-DwellAccessibilityScreen $id 'com.android.settings/.Accessibility'} 'changed or third-party Accessibility resolver refused'
Check (-not ($script:calls -match '^am start')) 'untrusted changed component sends no activity open'
$script:access='com.android.settings/.Accessibility';$script:foreground='other.private.package/.Unknown';$reply=Open-DwellAccessibilityScreen $id 'com.android.settings/.Accessibility'
Check ($reply -match 'screen was not confirmed') 'accepted activity launch is not proof of usable accessibility controls'
$script:foreground=$script:picker
Check ((Format-DwellHomeGuide $cap) -notmatch 'com\.amazon|com\.android|FIXTURE|fixture-serial' -and (Format-DwellHomeGuide $cap) -match 'System Home:' -and (Format-DwellHomeGuide $cap) -match 'startup: not verified') 'main guide concise and does not expose raw technical identifiers'
$script:features='feature:android.hardware.wifi';$cap=Get-DwellHomeCapability $id
Check (-not (Get-DwellHomeSelectionOffer $cap 'Dwell').CanOpen -and -not (Get-DwellHomeSelectionOffer $cap 'Amazon').CanOpen) 'no reported standard Home feature blocks both normal picker offers'
$script:features='feature:android.software.home_screen';$script:picker='com.amazon.tv.launcher/.HomeSettings';$script:authority='package:com.amazon.tv.launcher';$cap=Get-DwellHomeCapability $id
Check ($cap.Picker -ceq 'Resolved (not opened)' -and (Get-DwellHomeSelectionOffer $cap 'Dwell').CanOpen) 'Amazon launcher picker allowed only with verified system authority'
Check ((Format-DwellHomeCompact $cap) -match 'System Home: Amazon Home' -and (Format-DwellHomeCompact $cap) -match 'override not verified') 'compact read-only status distinguishes listed service from actual Home override'
$script:picker='com.android.settings/.HomeSettings';$script:authority='package:com.android.settings';$cap=Get-DwellHomeCapability $id

Check ((Format-DwellHomeCapability $cap) -notmatch 'fixture-serial|other.private.package|FIXTURE' -and (Format-DwellHomeCapability $cap) -match 'not opened') 'sanitized read-only diagnostic'
Check ((ConvertTo-DwellHomeFeature ([pscustomobject]@{Code=0;Error='';Out='feature:android.hardware.wifi'})) -ceq 'Not reported') 'absent home feature is not assumed'
Check ((ConvertTo-DwellHomeFeature ([pscustomobject]@{Code=0;Error='';Out='Error: permission denied'})) -ceq 'Unavailable') 'failed feature read unknown'
Check (-not(Test-DwellHomeComponent 'org.firetvtidy.apps/.Unknown') -and -not(Test-DwellHomeComponent 'org.firetvtidy.apps.evil/.HomeAlias') -and (Test-DwellHomeComponent 'org.firetvtidy.apps/org.firetvtidy.apps.MainActivity')) 'only exact recognized Dwell components'
$script:authority='';$cap=Get-DwellHomeCapability $id
Check ($cap.Picker -ceq 'Unconfirmed system settings authority' -and -not(Get-DwellHomeSelectionOffer $cap 'Dwell').CanOpen) 'unverified system owner blocked'
$script:authority='package:com.android.settings';$script:picker='other.private.package/.HomeSettings';$cap=Get-DwellHomeCapability $id
Check ($cap.Picker -ceq 'Unconfirmed settings activity' -and -not(Get-DwellHomeSelectionOffer $cap 'Dwell').CanOpen) 'arbitrary picker blocked even if resolver reports it'
$script:picker='com.android.settings/.HomeSettings';$script:candidates=@($script:alias);$cap=Get-DwellHomeCapability $id
Check (-not(Get-DwellHomeSelectionOffer $cap 'Dwell').CanOpen) 'missing recoverable stock candidate blocks change'
$script:candidates=@($script:stock);$cap=Get-DwellHomeCapability $id
Check (-not(Get-DwellHomeSelectionOffer $cap 'Dwell').CanOpen -and (Get-DwellHomeSelectionOffer $cap 'Amazon').CanOpen) 'absent Dwell not invented; stock recovery still possible'
$guide=Format-DwellHomeGuide $cap
Check ($guide -match 'Override current launcher' -and $guide -match 'Keep Amazon Home installed' -and $guide -match 'Settings for Set as Home' -and $guide -notmatch 'Home on Fire options|separate optional accessibility app') 'installed Projectivy recovery and native first-use guidance without suggesting another launcher'
$script:candidates=@($script:stock,$script:alias);$script:calls=@();$cap=Get-DwellHomeCapability $id
$reply=Open-DwellHomeSelection $id 'Dwell' $cap.PickerComponent
Check ($reply -match 'choose Dwell yourself' -and @($script:calls | Where-Object {$_ -match '^am start'}).Count -eq 1 -and -not ($script:calls -match 'set-home-activity|settings put|pm grant|input keyevent')) 'explicit system picker opener selects nothing'
$script:calls=@();$script:candidates=@($script:stock);Refused {Open-DwellHomeSelection $id 'Dwell' $script:picker} 'changed candidate refused after review'
Check (-not ($script:calls -match '^am start')) 'changed candidate sends no picker launch'
$script:candidates=@($script:stock,$script:alias);$script:calls=@();$script:authorized=$false;Refused {Get-DwellHomeCapability $id} 'unauthorized capability refused'
Check ($script:calls.Count -eq 0) 'unauthorized capability sent no commands';$script:authorized=$true
$script:foreground='other.private.package/.Unknown';$reply=Open-DwellHomeSelection $id 'Amazon' $script:picker
Check ($reply -match 'foreground activity was not confirmed') 'picker reply accepted but actual activity ambiguous not success'
$script:foreground=$script:picker
function Set-Frames([string[]]$frames){$script:frames=$frames;$script:frameIndex=0;$script:settingsOpened=0;$script:homeSent=0;$script:calls=@()}
Set-Frames (@($script:stock,$script:stock)+(@($script:alias)*9));$script:resolver=$script:alias
$result=Test-DwellHomeButton $id 11 0
Check ($result.Destination -ceq 'Dwell' -and $result.StableFinalSamples -eq 9 -and $script:homeSent -eq 1 -and $script:settingsOpened -eq 1) 'stable Dwell alias after Home from verified Settings'
Check ((Format-DwellHomeButtonResult $result) -match 'also the reported resolver' -and -not ($script:calls -match 'settings put|pm grant|disable')) 'physical sample and resolver reported separately, no mutation'
Set-Frames (@($script:dwellMain)*11);$script:resolver=$script:stock;$result=Test-DwellHomeButton $id 11 0
Check ($result.Destination -ceq 'Dwell' -and (Format-DwellHomeButtonResult $result) -match 'not proof of a system default') 'stable Dwell with stock resolver honestly reported as possible redirect'
Set-Frames ((@($script:alias)*10)+@('com.spocky.projengmenu/.ui.home.MainActivity'));$result=Test-DwellHomeButton $id 11 0
Check ($result.Destination -ceq 'Unconfirmed' -and $result.StableFinalSamples -eq 1) 'late redirect fails stable final result'
Set-Frames (@('com.spocky.projengmenu/.ui.home.MainActivity')*11);$result=Test-DwellHomeButton $id 11 0
Check ($result.Destination -ceq 'Projectivy Home') 'exact Projectivy destination recognized'
Set-Frames (@($script:stock)*11);$result=Test-DwellHomeButton $id 11 0
Check ($result.Destination -ceq 'Amazon Home') 'exact Amazon HOME activity recognized'
Set-Frames (@('com.amazon.tv.launcher/.ui.MainSettingsActivity')*11);$result=Test-DwellHomeButton $id 11 0
Check ($result.Destination -ceq 'Unconfirmed') 'Amazon embedded Settings not falsely classified as Home'
Set-Frames (@($script:alias)*11);$script:settingsConfirmed=$false;Refused {Test-DwellHomeButton $id 11 0} 'unconfirmed Settings precondition'
Check ($script:homeSent -eq 0) 'no Home key when outside Settings not verified';$script:settingsConfirmed=$true
$script:CancelRequested=$true;Refused {Test-DwellHomeButton $id 11 0} 'cancelled preflight blocked';Check ($script:homeSent -eq 0) 'cancel before key sends no remote input';$script:CancelRequested=$false
$ast=FunctionAst 'App/Maintenance.ps1' 'Test-DwellHomeButton'
Check ($ast.Extent.Text -match '\$Samples=11' -and $ast.Extent.Text -match '\$DelayMs=900' -and $ast.Extent.Text -match '\$streak -ge 4') 'actual observation defaults span nine seconds with final four exact matches'
# UI route functions extracted from actual source; no WinForms or physical TV use.
foreach($name in @('Start-DwellHomeGuide','Start-DwellHomeButtonReview','Start-DwellRestoreHome')) {. ([scriptblock]::Create((FunctionAst 'App/InterfacePanel.ps1' $name).Extent.Text))}
$script:Scan=[pscustomobject]@{Identity=$id};$script:HomeStatus=[pscustomobject]@{Text=''};$script:LastDwellHomeCapability=$null;$script:TaskOutcome='';$script:consent=$false;$script:reviewCount=0;$script:legacyRestore=0
function Assert-CurrentScan {Assert-SetupReady $id}
function Confirm-Plan($title,$text,$button){$script:reviewCount++;return $script:consent}
function Write-TidyLog{}
function Review-HomeSetup([bool]$Off){if(-not $Off){throw 'Unexpected Projectivy write route'};$script:legacyRestore++}
$script:resolver=$script:stock;$script:candidates=@($script:stock,$script:alias);$script:calls=@();Start-DwellHomeGuide
Check ($script:reviewCount -eq 1 -and -not ($script:calls -match '^am start')) 'declined actual guide never opens picker'
$script:consent=$true;$script:reviewCount=0;$script:calls=@();Start-DwellHomeGuide
Check ($script:reviewCount -eq 1 -and @($script:calls | Where-Object {$_ -match '^am start'}).Count -eq 1 -and -not ($script:calls -match 'settings put|pm grant|set-home-activity|input keyevent')) 'approved actual guide only opens the confirmed normal system picker'
$script:consent=$false
$script:reviewCount=0;$script:candidates=@($script:stock);$script:calls=@();Start-DwellHomeGuide
Check ($script:reviewCount -eq 0 -and -not ($script:calls -match '^am start') -and $script:HomeStatus.Text -match 'Home-button behaviour and startup: not verified' -and $script:HomeStatus.Text -notmatch 'Home on Fire options') 'normal fallback guide never installs, starts or grants'
$script:homeSent=0;Start-DwellHomeButtonReview;Check ($script:homeSent -eq 0) 'declined actual verify route sends no Home'
$script:resolver=$script:alias;$script:candidates=@($script:stock,$script:alias);$script:calls=@();Start-DwellRestoreHome
Check ($script:legacyRestore -eq 0 -and -not ($script:calls -match '^am start')) 'actual declined Dwell-system restore never triggers Projectivy writes'
$script:consent=$true;$script:calls=@();Start-DwellRestoreHome
Check ($script:legacyRestore -eq 0 -and @($script:calls | Where-Object {$_ -match '^am start'}).Count -eq 1 -and -not ($script:calls -match 'settings put|pm grant|set-home-activity')) 'approved actual regular restore only opens picker for manual Amazon choice'
$script:consent=$false
$script:resolver=$script:stock;$script:services='io.github.toolicious.homeonfire/.Service';Start-DwellRestoreHome
Check ($script:legacyRestore -eq 0 -and $script:HomeStatus.Text -match 'switch off its Accessibility service') 'Home on Fire restoration user-controlled, no legacy changes'
$script:services='com.spocky.projengmenu/.Service';Start-DwellRestoreHome
Check ($script:legacyRestore -eq 1) 'existing separately reviewed Projectivy recovery retained'
# Forward permission construction, journal, and direct mutation all fail closed.
function Assert-DeviceReady {}
function Get-DeviceIdentity {return $id}
$script:journalWrites=0
function Write-AtomicJson($Path,$Value){$script:journalWrites++}
$op=[pscustomobject]@{Kind='Permission';Name='HomeOnFireSecureSettings';Before=$false;After=$true;Status='Pending'}
$pscan=[pscustomobject]@{Identity=$id;Rows=@()};$script:calls=@()
Refused {Invoke-ChangePlan $pscan @($op) 'DO-NOT-WRITE'} 'crafted forward permission plan refused before journal'
Check ($script:journalWrites -eq 0 -and $script:calls.Count -eq 0) 'no prospective journal or permission command created'
# Existing exact legacy Undo remains able to revoke precisely its own permission.
Assert-HomeOnFirePermissionOperation $op
function Get-HomeOnFirePermission([switch]$AbsentIsDenied){return $false}
function Invoke-TV($cmd,[switch]$AllowFailure,[int]$TimeoutSeconds){$script:calls+=@($cmd);return [pscustomobject]@{Code=0;Out='';Error=''}}
Set-HomeOnFirePermission $false
Check ($script:calls.Count -eq 1 -and $script:calls[0] -ceq 'pm revoke --user 0 io.github.toolicious.homeonfire android.permission.WRITE_SECURE_SETTINGS') 'legacy Undo revoke only'
"Dwell Home selection and observation: $script:n checks passed (synthetic selected-device/foreground replies; no real TV commands)."
