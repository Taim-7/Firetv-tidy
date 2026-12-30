# Test the actual command paths and WinForms button callbacks by replacing external
# boundaries. No network, real TV, settings writes, or process launches.
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
. (Join-Path $root 'App/Maintenance.ps1')
$script:checks=0
function check($v,$msg){if (-not $v){throw $msg};$script:checks++}
function throws([scriptblock]$b,[string]$like){try {&$b} catch {check ($_.Exception.Message -like "*$like*") ('bad refusal: '+$_.Exception.Message);return};throw "no refusal: $like"}
$ident=[pscustomobject]@{Id='fire';SDK=28;Fingerprint='build1'}
$script:fg=@();$script:ix=0
$script:stock='com.amazon.tv.launcher/.ui.HomeActivity';$script:raw=$script:stock
$script:proj='com.spocky.projengmenu/.ui.home.MainActivity';$script:settings='com.amazon.tv.launcher/.ui.MainSettingsActivity'
$script:bad=$false;$script:cancelRequested=$false;$script:sent=@();$script:cmds=@()
function Assert-SetupReady($id) {if($script:cancelRequested){throw 'stopped'};if ($id.Id -cne 'fire') {throw 'device changed'}}
function Invoke-TV($cmd,[int]$TimeoutSeconds,[switch]$AllowFailure) {
    $script:cmds+=@($cmd);$out=if ($cmd -like '*resolve-activity*') {$script:raw} elseif ($script:bad) {'Error: Activity not started'} else {'Status: ok'}
    [pscustomobject]@{Out=$out;Error='';Code=0}
}
function Get-TVForegroundActivity {
    $v=$script:fg[[Math]::Min($script:ix,$script:fg.Count-1)];$script:ix++;[pscustomobject]@{State=if($v) {'Reported'}else{'Unknown'};Component=$v}
}
function Write-TidyLog($m) {}
function Update-TidyUI {}
function Send-TVButton($v) {$script:sent+=@($v)}
function Open-FireTVSettings($id) {$script:sent+=@('open-settings')}
check ((ConvertTo-HomeActivityKey 'com.amazon.tv.launcher/.ui.HomeActivity') -ceq (ConvertTo-HomeActivityKey 'com.amazon.tv.launcher/com.amazon.tv.launcher.ui.HomeActivity')) 'short/full activity mismatch'
check (-not (ConvertTo-HomeActivityKey $script:proj)) 'accepted another package'
$script:fg=@($script:proj,$script:stock,$script:stock);$script:ix=0
check (Confirm-StockFireHome $ident $script:stock 3 0) 'did not verify a stable final destination'
$script:fg=@($script:stock,$script:stock,$script:proj);$script:ix=0
check (-not (Confirm-StockFireHome $ident $script:stock 3 0)) 'short splash followed by redirect reported as success'
$script:fg=@($script:settings,$script:settings);$script:ix=0
check (-not (Confirm-StockFireHome $ident $script:stock 2 0)) 'Amazon Settings and Amazon Home falsely equated'
$script:fg=@($null,$script:stock);$script:ix=0
check (-not (Confirm-StockFireHome $ident $script:stock 2 0)) 'one brief glimpse counted as proof'
$script:raw='com.other.launcher/.Fake';check (-not (Get-StockFireHomeActivity $ident)) 'unrelated app accepted as system home'
$script:raw=$script:stock+"`ncom.amazon.tv.launcher/.Other";check (-not (Get-StockFireHomeActivity $ident)) 'ambiguous system result accepted'
# Actual Fire OS 8 vNext resolver: qualified -p requests can be unavailable.
$script:stock='com.amazon.tv.launcher/.ui.HomeActivity_vNext';$script:raw=$script:stock
function Invoke-TV($cmd,[int]$TimeoutSeconds,[switch]$AllowFailure){$script:cmds+=@($cmd);$out=if($cmd -like '*resolve-activity* -p *'){'Error: unknown option -p'}elseif($cmd -like '*resolve-activity*'){"priority=0 preferredOrder=0 match=0x108000`n$script:raw"}elseif($script:bad){'Error: Activity not started'}else{'Status: ok'};[pscustomobject]@{Out=$out;Error='';Code=0}}
check ((Get-StockFireHomeActivity $ident) -ceq 'com.amazon.tv.launcher/com.amazon.tv.launcher.ui.HomeActivity_vNext') 'qualified failure and LF global vNext resolver recovered without guessing'
$script:raw=$script:stock+"`ncom.other.launcher/.Other";check (-not (Get-StockFireHomeActivity $ident)) 'ambiguous global resolver refused'
$script:stock='com.amazon.tv.launcher/.ui.HomeActivity'
$script:raw=$script:stock;$script:fg=@($script:stock);$script:ix=0
$m=Open-StockFireHome $ident
check ($m -like '*not changed*' -and $script:sent.Count -eq 0 -and @($script:cmds|Where-Object {$_ -ceq 'am start -W -a android.intent.action.MAIN -c android.intent.category.HOME -p com.amazon.tv.launcher'}).Count -eq 1) 'direct route sent a generic Home or changed a setting'
$script:sent=@();$m=Open-StockFireHome $ident -CheckButton
check ($m -like '*from Settings*' -and ($script:sent -join ',') -ceq 'open-settings,Home') 'restored button not tested from outside Home'
$script:bad=$true;throws {Open-StockFireHome $ident} 'refused'
$script:bad=$false;$script:raw='';throws {Open-StockFireHome $ident} 'could not confirm'
$script:cancelRequested=$true;$before=$script:cmds.Count;throws {Open-StockFireHome $ident} 'stopped';check ($before -eq $script:cmds.Count) 'cancel sent request'
$script:cancelRequested=$false;throws {Open-StockFireHome ([pscustomobject]@{Id='other'})} 'device changed'
# Invoke Start-TidyApps through real callback extracted from the UI script; preserve
# WinForms event logic instead of reimplementing the navigation in the test.
$src=Join-Path $root 'App/InterfacePanel.ps1';$t=$e=$null
$tree=[Management.Automation.Language.Parser]::ParseFile($src,[ref]$t,[ref]$e)
check (-not $e.Count) 'UI does not parse'
$fn=$tree.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq 'Start-TidyApps'},$true)
. ([scriptblock]::Create($fn.Extent.Text))
$signup=$tree.Find({param($n) $n -is [Management.Automation.Language.InvokeMemberExpressionAst] -and $n.Expression.Extent.Text -ceq '$simpleApps' -and $n.Member.Value -ceq 'Add_Click'},$true)
$fire=$signup.Arguments[0].ScriptBlock.GetScriptBlock()
function Run-Task([scriptblock]$b,[string]$label){& $b}
$script:runtime=@();$script:Scan=[pscustomobject]@{Identity=$ident;Rows=@()};$script:DataRoot=$PSScriptRoot;$script:HomeStatus=[pscustomobject]@{Text=''}
function Assert-CurrentScan {}
function Assert-ExpectedDeviceIdentity($id){if($id.Id -ne 'fire'){throw 'TV changed'}}
function Get-LauncherDefinition($n){if($n -cne 'tidy-apps'){throw 'unexpected'};[pscustomobject]@{Package='org.firetvtidy.apps';Version='1.4.13'}}
function Get-PinnedApk($id,$cache){$script:runtime+=@('verify');'fixture.apk'}
function Confirm-Plan($a,$b,$c){$script:reviewText=$b;$script:runtime+=@('review:'+ $c);return $script:accept}
function Get-TidyAppsInstallState($id) {if ($script:liveState -ceq 'Invalid') {throw 'invalid state'};[pscustomobject]@{State=$script:liveState;Version=$script:liveVersion}}
function Install-KnownLauncher($scan,$def,$apk,$receipts,[switch]$UpgradeTidyApps,[string]$ExpectedTidyAppsVersion){$script:runtime+=@('install:'+ $UpgradeTidyApps+':'+$ExpectedTidyAppsVersion);if ($script:installFail){throw 'blocked by device'};$script:liveState='Current'}
function Refresh-AfterDeviceChange($id,$scope){$script:runtime+=@('refresh');return $script:refresh}
function Open-KnownHomeApp($p){$script:runtime+=@('open:'+$p)}
$script:accept=$false;$script:installFail=$false;$script:refresh=$true;$script:liveState='Absent';$script:liveVersion=''
&$fire;check (($script:runtime -join ',') -ceq 'verify,review:Install Dwell') 'declined install changed TV'
$script:accept=$true;$script:runtime=@();&$fire;check (($script:runtime -join ',') -ceq 'verify,review:Install Dwell,install:False:,refresh,open:org.firetvtidy.apps') 'approved normal path'
$script:refresh=$false;$script:runtime=@();$script:liveState='Absent';&$fire;check ($script:runtime[-1] -eq 'refresh') 'opened despite device change'
$script:refresh=$true;$script:installFail=$true;$script:runtime=@();$script:liveState='Absent';throws {&$fire} 'blocked by device';check ($script:runtime[-1] -eq 'refresh') 'opened after refused install'
$script:installFail=$false;$script:liveState='Current';$script:runtime=@();&$fire;check (($script:runtime -join ',') -ceq 'open:org.firetvtidy.apps') 'already installed called install or reset'
$script:liveVersion='1.0.0';$script:liveState='Upgrade';$script:accept=$false;$script:runtime=@();&$fire;check (($script:runtime -join ',') -ceq 'verify,review:Update Dwell') 'declined update changed TV'
$script:liveState='Upgrade';$script:accept=$true;$script:runtime=@();&$fire;check (($script:runtime -join ',') -ceq 'verify,review:Update Dwell,install:True:1.0.0,refresh,open:org.firetvtidy.apps') 'approved same-package update did not open'
$script:liveState='Upgrade';$script:liveVersion='1.1.0';$script:runtime=@();&$fire;check (($script:runtime -join ',') -ceq 'verify,review:Update Dwell,install:True:1.1.0,refresh,open:org.firetvtidy.apps') 'approved 1.1.0 update did not open'
check ($script:reviewText -like '*installed version 1.1.0 to Dwell 1.4.13*') 'actual upgrade review lacked old and new version'
$script:liveState='Upgrade';$script:liveVersion='1.2.0';$script:runtime=@();&$fire;check (($script:runtime -join ',') -ceq 'verify,review:Update Dwell,install:True:1.2.0,refresh,open:org.firetvtidy.apps') 'approved 1.2.0 update did not open'
check ($script:reviewText -like '*installed version 1.2.0 to Dwell 1.4.13*') 'actual 1.2.0 review lacked exact installed and new version'
foreach($old in @('1.2.1','1.2.2','1.3.0','1.3.1','1.4.0','1.4.1','1.4.2','1.4.3','1.4.4','1.4.5','1.4.6','1.4.7','1.4.8','1.4.9','1.4.10','1.4.11','1.4.12')) {
 $script:liveState='Upgrade';$script:liveVersion=$old;$script:runtime=@();&$fire;check (($script:runtime -join ',') -ceq ('verify,review:Update Dwell,install:True:'+$old+',refresh,open:org.firetvtidy.apps')) ('reviewed '+$old+' update')
 check ($script:reviewText -like ('*installed version '+$old+' to Dwell 1.4.13*')) ('exact review '+$old)
}
# Stale display names from a previous scan are irrelevant to the exact package lookup.
foreach($oldLabel in @('Tidy Apps','Tilebeam','TV Shelf','Dwell')) {
 $script:Scan.Rows=@([pscustomobject]@{Package='org.firetvtidy.apps';Label=$oldLabel})
 $script:liveState='Current';$script:runtime=@();&$fire
 check (($script:runtime -join ',') -ceq 'open:org.firetvtidy.apps') ('label independence '+$oldLabel)
}
$script:liveState='Upgrade';$script:installFail=$true;$script:runtime=@();throws {&$fire} 'blocked by device';check ($script:runtime[-1] -eq 'refresh') 'opened after refused upgrade'
$script:liveState='Invalid';$script:runtime=@();throws {&$fire} 'invalid state';check (-not $script:runtime.Count) 'invalid state changed TV'
$ident.SDK=21;$script:runtime=@();throws {&$fire} 'API 22';check (-not $script:runtime.Count) 'unsupported device changed'
'Launcher navigation: '+$script:checks+' checks passed'
