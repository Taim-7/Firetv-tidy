# Linux-only local subprocess fixture. No ADB, device traffic, or real app executable.
param([string]$SourceRoot=(Split-Path -Parent $PSScriptRoot),[string]$FixtureSleep='/bin/sleep')
$ErrorActionPreference='Stop'
if($env:OS -eq 'Windows_NT'){Write-Output 'SKIP Linux-only local sleep fixture; run the normal Windows source regression suite separately';return}
$script:FixtureSleep=(Get-Item -LiteralPath $FixtureSleep -ErrorAction Stop).FullName
$script:FixtureFolder=Split-Path -Parent $script:FixtureSleep
. (Join-Path $SourceRoot 'App/Engine.ps1')
function Open-ReviewedAdbPath($p){[pscustomobject]@{Path=$script:FixtureSleep;Folder=$script:FixtureFolder}}
function Set-ReviewedAdbProcessEnvironment($info){}
function Close-ReviewedAdbPath($verified){}
function Add-AdbDiagnostic {}
$script:AdbPath=$script:FixtureSleep
$script:pumps=0
function Update-TidyUI {$script:pumps++;if($script:pumps -ge 2 -and $script:stopFlag){$script:CancelRequested=$true}}
$script:stopFlag=$true;$script:CancelRequested=$false;$script:TidyReadOnlyWatch=[Diagnostics.Stopwatch]::StartNew();$script:TidyReadOnlyLimitSeconds=8
$w=[Diagnostics.Stopwatch]::StartNew();$thrown=$false
try{$null=Invoke-Adb -AdbArguments @('5')}catch{$thrown=$_.Exception.Message -match 'Read-only scan stopped'}
$w.Stop();if(-not $thrown -or $w.Elapsed.TotalSeconds -ge 2){throw 'Read-only cancellation did not interrupt child'}
"PASS actual read-only subprocess stopped in $([math]::Round($w.Elapsed.TotalMilliseconds))ms"
$script:stopFlag=$false;$script:CancelRequested=$false;$script:TidyReadOnlyWatch=[Diagnostics.Stopwatch]::StartNew();$script:TidyReadOnlyLimitSeconds=1
$w=[Diagnostics.Stopwatch]::StartNew();$thrown=$false
try{$null=Invoke-Adb -AdbArguments @('5')}catch{$thrown=$_.Exception.Message -match 'Read-only scan stopped|timeout'}
$w.Stop();if(-not $thrown -or $w.Elapsed.TotalSeconds -ge 3){throw 'Read-only deadline did not interrupt child'}
"PASS actual read-only deadline stopped in $([math]::Round($w.Elapsed.TotalMilliseconds))ms"
$script:TidyReadOnlyWatch=$null;$script:stopFlag=$true;$script:pumps=0;$script:CancelRequested=$false
$w=[Diagnostics.Stopwatch]::StartNew();$r=Invoke-Adb -AdbArguments @('1');$w.Stop()
if($r.Code -ne 0 -or $w.Elapsed.TotalMilliseconds -lt 900 -or -not $script:CancelRequested){throw 'Non-read-only operation cancellation semantics changed'}
"PASS non-read-only command still completes current operation, $([math]::Round($w.Elapsed.TotalMilliseconds))ms"
$script:verifierCalls=0
function Open-ReviewedAdbPath($p){$script:verifierCalls++;[pscustomobject]@{Path=$script:FixtureSleep;Folder=$script:FixtureFolder}}
$script:TidyReadOnlyWatch=[Diagnostics.Stopwatch]::StartNew();$script:TidyReadOnlyLimitSeconds=5;$script:CancelRequested=$true
$thrown=$false
try{$null=Invoke-Adb -AdbArguments @('5')}catch{$thrown=$_.Exception.Message -match 'Read-only scan stopped'}
if(-not $thrown -or $script:verifierCalls -ne 0){throw 'Pre-cancelled scan started dependency validation'}
'PASS pre-cancelled read-only scope starts no process and no dependency verification'

'Read-only stop fixture: 4 assertions passed using local Linux sleep subprocess; actual Manager Invoke-Adb with dependency verifier mocked.'
