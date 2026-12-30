$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
. (Join-Path $root 'App/Engine.ps1')
. (Join-Path $root 'App/Inventory.ps1')
. (Join-Path $root 'App/Maintenance.ps1')
. (Join-Path $root 'App/RequestedApps.ps1')
$script:n=0
function Check($condition,$message){if(-not $condition){throw $message};$script:n++}
function FunctionAst($file,$name){
    $tokens=$errors=$null;$tree=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root $file),[ref]$tokens,[ref]$errors)
    if($errors.Count){throw ($errors -join ';')}
    return $tree.Find({param($node)$node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $name},$true)
}
function NewRow($package,$state,$hidden,$canHide,$canRemove){
    [pscustomobject]@{Package=$package;Label=$package;State=$state;Hidden=$hidden;CanChange=$canHide;CanUninstall=$canRemove;Checked=$false;Decision='Optional'}
}
$rows=@((NewRow 'com.example.first' 1 $false $true $true),(NewRow 'com.example.second' 3 $false $true $true),(NewRow 'com.example.hidden' 1 $true $true $true),(NewRow 'com.amazon.tv.launcher' 1 $false $true $true),(NewRow 'org.firetvtidy.apps' 1 $false $true $true))
Check ((Get-DwellAppState $rows[0]) -ceq 'Installed' -and (Get-DwellAppState $rows[1]) -ceq 'Disabled' -and (Get-DwellAppState $rows[2]) -ceq 'Hidden') 'accurate state badges'
Check ((Get-DwellAppState (NewRow 'com.example.unknown' -1 $false $false $false)) -ceq 'Not verified') 'unreadable state not invented'
$names=@($rows.Package)
Check ((@(Get-DwellStageSelection $rows $names 'Hide/disable') -join ',') -ceq 'com.example.first') 'hide stage excludes disabled/hidden and protects stock+Dwell even with misleading flags'
Check ((@(Get-DwellStageSelection $rows $names 'Uninstall user apps') -join ',') -ceq 'com.example.first,com.example.second,com.example.hidden') 'remove only eligible non-protected user rows'
Check ((@(Get-DwellStageSelection $rows @('unknown') 'Uninstall user apps')).Count -eq 0) 'absent item not selected'
$rows[0].Checked=$true
Check ((Get-DwellProposedAction $rows[0] 'Hide/disable' 'Hide') -ceq 'Hide') 'legacy hides honestly'
Check ((Get-DwellProposedAction $rows[0] 'Hide/disable' 'Disable') -ceq 'Disable') 'current firmware disable not mislabeled as shelf-only'
Check ((Get-DwellProposedAction $rows[0] 'Uninstall user apps') -ceq 'Remove') 'staged remove not executed'
. ([scriptblock]::Create((FunctionAst 'App/FireTV-Tidy.ps1' 'Stage-DwellAppAction').Extent.Text))
$script:Rows=$rows
$script:Scan=[pscustomobject]@{Rows=$rows}
$script:ActionMode=[pscustomobject]@{SelectedItem='Hide/disable'}
$script:Busy=$false;$script:paint=0
function Show-Rows{$script:paint++}
function Update-TaskIndicator{}
function Invoke-TV{throw 'A staged action sent a TV command'}
Stage-DwellAppAction 'Uninstall user apps' @('com.example.second')
Check ($rows[0].Checked -and -not $rows[1].Checked -and $script:ActionMode.SelectedItem -ceq 'Hide/disable' -and $script:paint -eq 0) 'incompatible single click does not discard current stage'
Stage-DwellAppAction 'Uninstall user apps' @('com.example.first','com.example.second','com.amazon.tv.launcher') -ReplaceSelection
Check ($rows[0].Checked -and $rows[1].Checked -and -not $rows[3].Checked -and $script:ActionMode.SelectedItem -ceq 'Uninstall user apps' -and $script:paint -eq 1) 'bulk conversion stages only eligible selected rows'
$script:Busy=$true;Stage-DwellAppAction 'Uninstall user apps' @('com.example.hidden');Check (-not $rows[2].Checked) 'busy cannot stage'
$script:Busy=$false;$script:Scan=$null;Stage-DwellAppAction 'Uninstall user apps' @('com.example.hidden');Check (-not $rows[2].Checked) 'unscanned cannot stage'
# Actual native Home discovery function, mocked read-only selected authorized transport.
$script:calls=@();$script:auth=$true;$script:picker=$true;$script:homeQuery=$true
function Assert-SetupReady($identity){if(-not $script:auth){throw 'not authorized'}}
function Invoke-TV($cmd,[switch]$AllowFailure,[int]$TimeoutSeconds){
    $script:calls+=@($cmd);$out=switch -Regex ($cmd){
      '^pm list packages --user 0$' {"package:com.amazon.tv.launcher`npackage:org.firetvtidy.apps";break}
      '^cmd package resolve-activity --brief -a android.settings.MANAGE_DEFAULT_APPS_SETTINGS$' {'No activity found';break}
      '^cmd package resolve-activity --brief -a android.settings.ACCESSIBILITY_SETTINGS$' {'No activity found';break}
      '^pm list features$' {"feature:android.hardware.wifi`nfeature:android.software.home_screen";break}
      '^pm list packages -s --user 0 com.android.settings$' {'package:com.android.settings';break}
      '^cmd package resolve-activity --brief -a android.intent.action.MAIN' {'com.amazon.tv.launcher/.ui.HomeActivity';break}
      '^cmd package query-activities' {if($script:homeQuery){"com.amazon.tv.launcher/.ui.HomeActivity`ncom.spocky.projengmenu/.Main"}else{'Error: permission denied'};break}
      '^cmd package resolve-activity --brief -a android.settings.HOME_SETTINGS' {if($script:picker){'com.android.settings/.HomeSettings'}else{'No activity found'};break}
      '^settings get secure enabled_accessibility_services' {'com.spocky.projengmenu/.Service:com.private.other/.Service';break}
      '^settings get secure accessibility_enabled' {'1';break}
      default {throw ('Unexpected TV operation '+$cmd)}
    };[pscustomobject]@{Code=0;Out=$out;Error=''}
}
$id=[pscustomobject]@{Model='AFTFIXTURE';Manufacturer='Amazon';SDK=28;Build='PS7718.fixture';Serial='SECRET';Fingerprint='private'}
$cap=Get-DwellHomeCapability $id
Check ($cap.DefaultHome -ceq 'com.amazon.tv.launcher/.ui.HomeActivity' -and $cap.Candidates.Count -eq 2 -and -not $cap.DwellCandidate -and $cap.Picker -like 'Resolved*') 'native picker resolvable only; actual Dwell not a declared candidate'
Check ($cap.Projectivy -ceq 'Listed (master on)' -and $cap.HomeOnFire -ceq 'Not listed') 'relevant service only'
Check ($script:calls.Count -eq 10 -and -not ($script:calls -match 'am start|settings put|pm grant|input keyevent|set-home-activity|uninstall|disable')) 'only read operations'
$text=Format-DwellHomeCapability $cap
Check ($text -notmatch 'SECRET|com.private.other|private' -and $text -match 'not opened') 'filtered diagnostic contains no serial or unrelated service'
$script:picker=$false;$script:homeQuery=$false;$cap=Get-DwellHomeCapability $id
Check ($cap.Picker -ceq 'Not resolved' -and $cap.Candidates.Count -eq 0 -and (Format-DwellHomeGuide $cap) -match 'Keep Amazon Home installed' -and (Format-DwellHomeGuide $cap) -match 'not confirmed' -and (Format-DwellHomeGuide $cap) -notmatch 'install Home on Fire') 'blocked firmware preserves stock recovery, no claim Dwell is default or promotion of alternative redirects'
$script:auth=$false;$before=$script:calls.Count;$refused=$false;try{$null=Get-DwellHomeCapability $id}catch{$refused=$true}
Check ($refused -and $script:calls.Count -eq $before) 'unauthorized connection sends zero diagnostic commands'
# Long delay regression: late redirect at the final sample must fail.
$oldHome='com.amazon.tv.launcher/.ui.HomeActivity';$script:auth=$true;$script:foregroundCount=0;$script:CancelRequested=$false
function Get-TVForegroundActivity{$script:foregroundCount++;[pscustomobject]@{State='Reported';Component=$(if($script:foregroundCount -ge 10){'com.spocky.projengmenu/.Main'}else{$oldHome})}}
function Update-TidyUI{}
Check (-not (Confirm-StockFireHome $id $oldHome 11 0)) 'late redirect after nine apparent stock frames not confirmed'
$ast=FunctionAst 'App/Maintenance.ps1' 'Confirm-StockFireHome'
Check ($ast.Extent.Text -match '\$Samples=11' -and $ast.Extent.Text -match '\$DelayMs=850') 'default observation spans 8.5 seconds'
# Actual startup probe-only path cannot invoke adb devices or cached shell.
. (Join-Path $root 'App/Discovery.ps1')
$script:AdbPath='fixture adb';$script:CancelRequested=$false;$script:adbCalls=0
function Invoke-Adb{$script:adbCalls++;throw 'startup must not start adb'}
function Set-TidyProgress{}
function Write-TidyLog{}
function Get-TVChoiceNetworkKey{'fixture'}
$script:testScope=New-DiscoveryScope '192.168.77.20' 24
function Get-LocalDiscoveryScopes{@($script:testScope)}
function Invoke-TcpDiscovery($Scopes,$ExpectedKey){
    $script:LastDiscovery=[pscustomobject]@{ProbeComplete=$true;ProtocolConfirmed=@();PendingApproval=@('192.168.77.21:5555')}
    return @('192.168.77.21:5555')
}
$results=@(Find-NetworkTVEndpoints -ExpectedKey 'fixture' -SelectedScope $script:testScope -ProbeOnly)
Check ($script:adbCalls -eq 0 -and $results.Count -eq 1 -and $script:LastDiscovery.PendingApproval.Count -eq 1 -and $script:LastDiscovery.VerifiedAdb.Count -eq 0) 'auto discovery sends no ADB commands and AUTH remains pending'
function Get-LocalDiscoveryScopes{@($script:testScope,(New-DiscoveryScope '192.168.78.20' 24))}
$refused=$false;try{$null=Find-NetworkTVEndpoints -ProbeOnly}catch{$refused=$true};Check ($refused -and $script:adbCalls -eq 0) 'multiple network selection required even at launch'
$native=Read-ApkNames (Join-Path $root 'App/TidyApps.apk')
Check ($native.Package -ceq 'org.firetvtidy.apps' -and $native.Version -ceq '1.4.13' -and 'res/drawable/icon.png' -cin $native.ApplicationIconPaths) 'actual bundled application icon resource and version decoded'
# Actual handler/route facts; no claim to have instantiated WinForms on Linux.
$ui=Get-Content (Join-Path $root 'App/InterfacePanel.ps1') -Raw
$main=Get-Content (Join-Path $root 'App/FireTV-Tidy.ps1') -Raw
Check ($ui -match '\$script:MainPages=@\(\$script:StartTab,\$appsTab,\$script:HomeSetupTab,\$script:AdBlockTab,\$undoTab,\$script:WindowsSetupTab,\$logTab\)' -and $ui -match '\$tabs.ItemSize=New-Object Drawing.Size\(1,1\)') 'seven selected task routes'
Check ($main -match 'Start-TVDiscovery -Startup' -and $main -match 'not \$StartupCheck' -and $main -match 'not \$Demo') 'startup timer skips isolated checks and demo'
$cmds=@((FunctionAst 'App/FireTV-Tidy.ps1' 'Stage-DwellAppAction').FindAll({param($n)$n -is [Management.Automation.Language.CommandAst]},$true)|ForEach-Object GetCommandName)
Check (-not ($cmds -match 'Invoke-TV|Invoke-ChangePlan|Invoke-UninstallPlan|Connect-NetworkTV|Apply-Selection')) 'staging function contains no apply path'
$setup=(FunctionAst 'App/Provisioning.ps1' 'Invoke-AutomaticSetup')
$setupCalls=@($setup.FindAll({param($n)$n -is [Management.Automation.Language.CommandAst]},$true)|ForEach-Object GetCommandName)
Check (-not ($setupCalls -contains 'Invoke-AutomaticProjectivy')) 'default setup never installs/updates/replaces Projectivy'
$explicit=@((FunctionAst 'App/LauncherPanel.ps1' 'Ensure-ReviewedSuppliedProjectivy').FindAll({param($n)$n -is [Management.Automation.Language.CommandAst]},$true)|ForEach-Object GetCommandName)
Check ($explicit -contains 'Invoke-AutomaticProjectivy' -and $explicit -contains 'Confirm-Plan') 'explicit separately reviewed Projectivy setup preserved'
Check ($ui -match 'function Update-DwellOverviewSizing' -and $ui -match 'function Get-DwellTaskGridHeight' -and $ui -match '\$taskCleanupCard.Visible=\$false;\$taskLauncherCard.Visible=\$false') 'progressive recommendation and launcher cards hidden until connected, compact bounded list'
"2.16.14 manager: $script:n extra checks passed"
