#requires -Version 5.1
param([string]$SourceRoot=(Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference='Stop'
. (Join-Path $SourceRoot 'App/Engine.ps1')
. (Join-Path $SourceRoot 'App/Launchers.ps1')
$script:n=0;$script:commands=@();$script:journalWrites=0;$script:granted=$true;$script:activeService=$false;$script:cleanupMode='normal';$script:CancelRequested=$false
$id=[pscustomobject]@{Id=('a'*64);Fingerprint='fictional firmware';SDK=30;Manufacturer='Amazon';Model='AFTFIXTURE';Build='TEST-build';Device='fixture'}
$scan=[pscustomobject]@{Identity=$id;Rows=@();PackageMethod='Disable'}
$op=[pscustomobject]@{Kind='Permission';Name='HomeOnFireSecureSettings';Label='Old permission fixture';Before=$false;After=$true;Status='Pending';UndoStatus='';Error=''}
function Check([bool]$yes,[string]$name){if(-not $yes){throw ('FAIL '+$name)};$script:n++;Write-Host "PASS $name"}
function Refuse([scriptblock]$action,[string]$pattern,[string]$name){$ok=$false;try{$null=& $action}catch{$ok=$_.Exception.Message -match $pattern};Check $ok $name}
function Assert-DeviceReady{}
function Get-DeviceIdentity{return $id}
function Assert-ExpectedDeviceIdentity($identity){if($identity.Id -cne $id.Id -or $identity.Fingerprint -cne $id.Fingerprint){throw 'different selected device'}}
function Assert-TidyWriteContinue{if($script:CancelRequested){throw 'cancelled'}}
function Write-TidyLog{}
function Set-TidyProgress{}
function Update-TidyUI{}
function Write-AtomicJson($path,$value){$script:journalWrites++}
function Save-Journal($path,$value){$script:journalWrites++}
function Get-HomeOnFirePermission([switch]$AbsentIsDenied){return $script:granted}
function Get-ActiveAccessibilityPackages{if($script:activeService){return @{'io.github.toolicious.homeonfire'=$true}};return @{}}
function Get-LivePackageMetadata([string]$Package){
    if($Package -ceq 'com.spocky.projengmenu'){
        return [pscustomobject]@{Installed=$true;DetailsRead=$true;Flags=$(if($script:cleanupMode -eq 'system'){'SYSTEM'}else{'HAS_CODE'});HiddenRead=$true;Hidden=$false;State=0;SuspendedRead=$true;Suspended=$false}
    }
    if($Package -ceq 'com.amazon.tv.launcher'){
        return [pscustomobject]@{Installed=$true;DetailsRead=$true;Flags='SYSTEM';HiddenRead=$true;Hidden=$false;State=$(if($script:cleanupMode -eq 'stock off'){3}else{0});SuspendedRead=$true;Suspended=$false}
    }
    throw 'Unexpected fixture app metadata read'
}
function Invoke-TV($Command,[switch]$AllowFailure,[int]$TimeoutSeconds=35){
 $script:commands+=@($Command)
 switch -Regex ($Command){
  '^pm revoke --user 0 io.github.toolicious.homeonfire android.permission.WRITE_SECURE_SETTINGS$' {$script:granted=$false;return [pscustomobject]@{Code=0;Out='';Error=''}}
  '^pm list users$' {return [pscustomobject]@{Code=0;Error='';Out=$(if($script:cleanupMode -eq 'multiuser'){"Users:`n UserInfo{0:Owner:13} running`n UserInfo{10:Other:10}"}else{"Users:`n UserInfo{0:Owner:13} running"})}}
  '^cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME com.amazon.tv.launcher$' {return [pscustomobject]@{Code=0;Error='';Out=$(if($script:cleanupMode -eq 'ambiguous'){"com.amazon.tv.launcher/.HomeActivity`ncom.amazon.tv.launcher/.OtherActivity"}else{'com.amazon.tv.launcher/.ui.HomeActivity'})}}
  default {throw "Unexpected mock command $Command"}
 }
}
function Invoke-Adb {throw 'No ADB invocation is permitted by this refusal/review fixture'}
# All new forward grant paths refuse without even creating a journal.
Refuse {New-HomeOnFirePermissionPlan $scan} 'does not grant|not supported|normal Fire TV' 'new permission plan refused'
Refuse {Set-HomeOnFirePermission $true} 'grant|protected' 'new grant setter refused'
Refuse {Invoke-ChangePlan $scan @($op) 'fixture-records'} 'grant|protected|permission' 'crafted forward permission refused'
Check ($script:commands.Count -eq 0 -and $script:journalWrites -eq 0) 'no command or new journal when forward grant refused'
# Old recorded revocation remains possible and never re-grants.
$script:granted=$true
Set-HomeOnFirePermission $false
Check ($script:commands.Count -eq 1 -and $script:commands[0] -ceq 'pm revoke --user 0 io.github.toolicious.homeonfire android.permission.WRITE_SECURE_SETTINGS' -and -not $script:granted) 'legacy revocation uses exact scoped command only'
# Real old schema parser and Undo route. An active service must be switched off manually first.
$fixturePath=Join-Path ([IO.Path]::GetTempPath()) ('dwell-home-test-'+[guid]::NewGuid().ToString('N')+'.json')
try {
    $oldOperation=[pscustomobject]@{Kind='Permission';Name='HomeOnFireSecureSettings';Label='Old permission fixture';Before=$false;After=$true;Status='Done';UndoStatus='';Error=''}
    $oldJournal=[pscustomobject]@{Schema=3;Identity=$id;Operations=@($oldOperation);Finished=$true}
    [IO.File]::WriteAllText($fixturePath,($oldJournal|ConvertTo-Json -Depth 8))
    Check ((Read-UndoJournal $fixturePath).Operations[0].Name -ceq 'HomeOnFireSecureSettings') 'legacy permission Undo record remains readable'
    $script:granted=$true;$script:commands=@();$script:activeService=$true
    Refuse {Invoke-UndoJournal $fixturePath} 'Turn off the Accessibility service' 'old revoke cannot proceed while service is active'
    Check ($script:commands.Count -eq 0 -and $script:granted) 'old revoke active-service refusal emits no device command'
    $script:activeService=$false;$script:commands=@()
    $null=Invoke-UndoJournal $fixturePath
    Check ($script:commands.Count -eq 1 -and $script:commands[0] -ceq 'pm revoke --user 0 io.github.toolicious.homeonfire android.permission.WRITE_SECURE_SETTINGS' -and -not $script:granted) 'real old Undo path revokes only exact permission after ordinary service is off'
} finally {Remove-Item -LiteralPath $fixturePath -Force}
$script:journalWrites=0
# Actual manual Projectivy preconditions, no live shell sends.
$script:commands=@();$script:cleanupMode='normal'
$route=Assert-ProjectivyReplacementReady $id
Check ($route -ceq 'com.amazon.tv.launcher/.ui.HomeActivity') 'eligible user-installed Projectivy and exact available stock route'
foreach($m in @('system','multiuser','stock off','ambiguous')){
 $script:cleanupMode=$m;$script:commands=@()
 Refuse {Assert-ProjectivyReplacementReady $id} 'No app was removed' ('manual Projectivy replacement refuses '+$m)
 Check (-not($script:commands -match 'uninstall|am start|settings put|pm grant|pm disable')) ('no mutation on '+$m)
}
$script:cleanupMode='normal';$script:commands=@()
$plan=[pscustomobject]@{Identity=$id}
Refuse {Invoke-SuppliedProjectivyReplacement $scan $plan 'fixture' 'fixture'} 'confirmation|confirmed' 'manual destructive replacement requires distinct confirmation'
$other=[pscustomobject]@{Identity=[pscustomobject]@{Id=('b'*64);Fingerprint='different'}}
Refuse {Invoke-SuppliedProjectivyReplacement $scan $other 'fixture' 'fixture' -ConfirmDataLoss} 'another TV|different TV' 'replacement cannot reuse another TV review'
Check ($script:commands.Count -eq 0 -and $script:journalWrites -eq 0) 'cancelled or mismatched replacement performed no writes'
# Source-level UI reachability: no forward permission control; normal explicit guide/recovery remains.
$launcher=Get-Content (Join-Path $SourceRoot 'App/LauncherPanel.ps1') -Raw
Check ($launcher -notmatch 'Prepare Home on Fire toggle|New-HomeOnFirePermissionPlan|Grant this permission') 'no UI route offering a new protected grant'
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $SourceRoot 'App/LauncherPanel.ps1'),[ref]$null,[ref]$null)
$fn=$ast.Find({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq 'Install-SelectedHomeApp'},$true)
Check ($null -ne $fn) 'explicit optional launcher install route retained'
$ft=$fn.Extent.Text
Check ($ft.IndexOf('Confirm-Plan') -ge 0 -and $ft.IndexOf('Confirm-Plan') -lt $ft.IndexOf('Get-PinnedApk')) 'optional Home on Fire install review precedes download'
Check ($ft -match 'Assert-ExpectedDeviceIdentity' -and $ft -match 'Get-DeviceScan' -and $ft -match 'Install-KnownLauncher') 'optional install revalidates selected TV and current app state'
"Home safety boundaries: $script:n counted checks passed using fictional device fixtures."
