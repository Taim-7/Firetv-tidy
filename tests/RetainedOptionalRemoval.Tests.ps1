#requires -Version 5.1
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App/Engine.ps1')
. (Join-Path $root 'App/Inventory.ps1')
$null=Import-Catalogue (Join-Path $root 'App/catalogue.json')
$script:checks=0
function Check([bool]$Ok,[string]$Name){if(-not $Ok){throw "Failed: $Name"};$script:checks++}
function Refuses([scriptblock]$Code,[string]$Name){$did=$false;try{$null=& $Code}catch{$did=$true};Check $did $Name}
$script:root=Join-Path ([IO.Path]::GetTempPath()) ('tidy-retained-fixture-'+[guid]::NewGuid().ToString('N'))
$script:identity=[pscustomobject]@{Id=('b'*64);Fingerprint='fixture firmware';Manufacturer='Amazon';Model='AFT-FIXTURE';SDK=30}
$script:names=@('com.amazon.firebat','com.amazon.spiderpork','com.amazon.ftv.screensaver','com.amazon.ssm','com.amazon.ssmsys','uk.co.uktv.dave','com.unknown.app')
$script:trace=[Collections.Generic.List[string]]::new()
$script:help=@'
Package manager (package) commands:
  uninstall [-k] [--user USER_ID] [--versionCode VERSION_CODE]
    PACKAGE [SPLIT...]
    Removes package.
  install-existing [--user USER_ID|all|current]
    [--instant] [--full] [--wait] [--restrict-permissions] PACKAGE
    Installs existing package.
'@
function Reset-Fixture {
    $script:trace.Clear();$script:RetainedHelpPreviewCache=@{};$script:helpExit=0;$script:CancelRequested=$false;$script:badIdentity=$false;$script:noHelp=$false;$script:badHome=$false;$script:access=$false
    $script:mode='OK';$script:receiptCheckRoot=$null;$script:wrongPath=$false;$script:rw=$false;$script:shared=$false;$script:protectedFlag=$false;$script:ambiguous=$false;$script:noReadState=$false
    $script:identity.SDK=30
    $script:apps=@{}
    $k=11001
    foreach($p in $script:names){$script:apps[$p]=[pscustomobject]@{Installed=$true;Uid=$k;Version='1.1';Path=('/system/app/'+$p);State=0;Flags='SYSTEM HAS_CODE';Other='';Suspended=$false;Hidden=$false};$k++}
    $script:scan=[pscustomobject]@{Identity=$script:identity;Rows=@(foreach($p in $script:names){[pscustomobject]@{Package=$p;InstallType='System app';Decision='Optional';CanUninstall=$false;State=0;Hidden=$false}})}
}
function Get-DeviceIdentity {if($script:badIdentity){return [pscustomobject]@{Id=('c'*64);Fingerprint='other'}};return $script:identity}
function Assert-DeviceReady {}
function Get-Dump {
    $l=@('Packages:','  Package [android] (root):','    userId=1000','    pkgFlags=[ SYSTEM ]','    versionName=11','    User 0: installed=true hidden=false suspended=false enabled=0')
    foreach($p in $script:names){
        $a=$script:apps[$p]
        $raw='installed='+$a.Installed.ToString().ToLowerInvariant()+' hidden='+$a.Hidden.ToString().ToLowerInvariant()+' suspended='+$a.Suspended.ToString().ToLowerInvariant()+' enabled='+$a.State
        if($script:noReadState -and $p -eq 'com.amazon.firebat'){$raw=$raw -replace 'installed=(true|false) ',''}
        $l+=@("  Package [$p] (fixture):","    userId=$($a.Uid)","    flags=[ $($a.Flags) INSTALLED ]","    pkgFlags=[ $($a.Flags) ]","    versionCode=111 minSdk=24 targetSdk=30","    versionName=$($a.Version)","    codePath=$($a.Path)",'    lastUpdateTime=2026-12-20 00:00:00',"    User 0: $raw")
        if($a.Other){$l+=@('    '+$a.Other)}
        if($script:shared -and $p -eq 'com.amazon.firebat'){$l+=@('    sharedUser=SharedUserSetting{fixture}') }
    }
    return ($l -join "`n")
}
function Invoke-TV([string]$Command,[int]$TimeoutSeconds=35,[switch]$AllowFailure) {
    $script:trace.Add($Command);$out='';$code=0;$err=''
    switch -Regex ($Command){
      '^am get-current-user$' {$out='0';break}
      '^pm help$' {$out=if($script:noHelp){'uninstall PACKAGE'}else{$script:help};$code=$script:helpExit;break}
      '^dumpsys package$' {$out=Get-Dump;break}
      '^pm list packages --user 0$' {$out=(@('package:android','package:com.amazon.tv.launcher')+@(foreach($p in $script:names){if($script:apps[$p].Installed -or ($script:ambiguous -and $p -eq 'com.amazon.firebat')){'package:'+$p}})) -join "`n";break}
      '^pm list packages -3 --user 0$' {$out=(@(foreach($p in $script:names){if($script:apps[$p].Installed -and $script:apps[$p].Flags -notmatch '\bSYSTEM\b'){'package:'+$p}})) -join "`n";break}
      '^pm list packages -d --user 0$' {$out=(@(foreach($p in $script:names){if($script:apps[$p].Installed -and $script:apps[$p].State -in @(2,3,4)){'package:'+$p}})) -join "`n";break}
      '^pm list packages -u -s -f --user 0$' {$out=(@('package:/system/framework/framework-res.apk=android')+@(foreach($p in $script:names){if($script:apps[$p].Flags -match '\bSYSTEM\b'){if($script:wrongPath -and $p -eq 'com.amazon.firebat'){'package:/data/app/fake.apk='+$p}else{'package:'+$script:apps[$p].Path+'/base.apk='+$p}}})) -join "`n";break}
      '^cmd package resolve-activity --brief --user 0 -a android.intent.action.MAIN -c android.intent.category.HOME$' {$out=if($script:badHome){'No activity found'}else{'com.amazon.tv.launcher/.Home'};break}
      '^cmd package query-activities --brief --user 0 -a android.intent.action.MAIN -c android.intent.category.HOME$' {$out="1 activities found:`n  Activity #0:`n    priority=0 preferredOrder=0 match=0x108000 specificIndex=-1 isDefault=true`n    com.amazon.tv.launcher/.Home";if($script:protectedFlag){$out+="`n    com.amazon.firebat/.Home"};break}
      '^settings --user 0 get secure enabled_accessibility_services$' {$out=if($script:access){'com.amazon.firebat/.Accessibility'}else{'null'};break}
      '^cat /proc/mounts$' {$out="/dev/block/system /system ext4 ro,seclabel 0 0`n/dev/block/data /data ext4 rw,seclabel 0 0";if($script:rw){$out+="`n/dev/block/data /system/app/com.amazon.firebat ext4 rw,seclabel 0 0"};break}
      '^pm uninstall -k --user 0 (.+)$' {
        $p=$Matches[1]
        if($script:receiptCheckRoot){$before=@(Get-ChildItem -LiteralPath (Join-Path $script:receiptCheckRoot $script:identity.Id) -File -Filter '*.json'|Where-Object {$_.Name -notmatch '\.result\.json$'});if(-not $before.Count){throw 'TEST ASSERT: receipt missing before command'};$r=Get-Content -LiteralPath $before[-1].FullName -Raw | ConvertFrom-Json;if($r.Before.Package -cne $p -or $r.Kind -cne 'Remove'){throw 'TEST ASSERT: incorrect receipt'}}
        if($script:mode -eq 'Refuse' -or ($script:mode -eq 'RefuseSecond' -and @(Get-Writes).Count -gt 1)){$code=1;$out='Failure[DELETE_FAILED_INTERNAL_ERROR]'}
        else{$script:apps[$p].Installed=$false;$out='Success';if($script:mode -eq 'Unconfirmed'){$script:apps[$p].Version='changed'};if($script:mode -eq 'WrongReply'){$out='Unknown result'}}
        break
      }
      '^pm install-existing --user 0 (.+)$' {$p=$Matches[1];if($script:mode -eq 'Refuse'){$code=1;$out='Failure'}else{$script:apps[$p].Installed=$true;$out="Package $p installed for user: 0";if($script:mode -eq 'StateMismatch'){$script:apps[$p].State=1}};break}
      default {throw "Unapproved fixture command: $Command"}
    }
    return [pscustomobject]@{Code=$code;Out=$out;Error=$err}
}
function Get-Writes {return @($script:trace|Where-Object {$_ -match '^pm (?:uninstall|install-existing)'})}
function Get-ReceiptDir([string]$Tag){return (Join-Path $script:root $Tag)}
function Get-Plan {return @(New-RetainedOptionalRemovalPlan $script:scan)}
try {
    Reset-Fixture
    Check (Test-RetainedRemovalHelp $script:help) 'AOSP help'
    Check (-not (Test-RetainedRemovalHelp ($script:help -replace '\[-k\]',''))) 'requires keep-data flag'
    Check (-not (Test-RetainedRemovalHelp ($script:help -replace 'install-existing','install'))) 'requires install-existing'
    Check (-not (Test-RetainedRemovalHelp ($script:help -replace '\[--user USER_ID(?:\|all\|current)?\]',''))) 'requires explicit user scope'
    $ops=@(Get-Plan)
    Check ($ops.Count -eq 3 -and 'com.amazon.firebat' -cin @($ops.Package) -and 'com.amazon.spiderpork' -cin @($ops.Package) -and 'uk.co.uktv.dave' -cin @($ops.Package)) 'allowlist with actual installed metadata only'
    Check (@(Get-Writes).Count -eq 0) 'plan reads only'
    foreach($bad in @('com.amazon.ftv.screensaver','com.amazon.ssm','com.amazon.ssmsys','com.amazon.tv.launcher','org.firetvtidy.apps','com.unknown.app')){Refuses {Get-RetainedOptionalMetadata (Get-RetainedRemovalContext $script:identity) $bad $true} ('protected '+$bad)}
    Reset-Fixture;$script:identity.SDK=28;Refuses {Get-Plan} 'requires API30'
    Reset-Fixture;$script:noHelp=$true;Refuses {Get-Plan} 'missing command blocks plan'
    Reset-Fixture;$script:badHome=$true;Refuses {Get-Plan} 'unreadable Home blocks plan'
    Reset-Fixture;$script:badIdentity=$true;Refuses {Get-Plan} 'changed identity blocks'
    foreach($scenario in @('Updated','Data','Uid','Shared','DuplicateUid','Persistent','InputHardware','MissingState','WrongApk','Writable','Home','Accessibility','UserApp','Hidden','Suspended')){
      Reset-Fixture;$a=$script:apps['com.amazon.firebat']
      switch($scenario){
        Updated {$a.Flags+=' UPDATED_SYSTEM_APP'}
        Data {$a.Path='/data/app/fake'}
        Uid {$a.Uid=1000}
        Shared {$script:shared=$true}
        DuplicateUid {$a.Uid=$script:apps['com.amazon.spiderpork'].Uid}
        Persistent {$a.Flags+=' PERSISTENT'}
        InputHardware {$a.Other='android.permission.TV_INPUT_HARDWARE'}
        MissingState {$script:noReadState=$true}
        WrongApk {$script:wrongPath=$true}
        Writable {$script:rw=$true}
        Home {$script:protectedFlag=$true}
        Accessibility {$script:access=$true}
        UserApp {$a.Flags='HAS_CODE'}
        Hidden {$a.Hidden=$true}
        Suspended {$a.Suspended=$true}
      }
      $ops=@(Get-Plan);Check ('com.amazon.firebat' -cnotin @($ops.Package)) ('excluded '+$scenario);Check (@(Get-Writes).Count -eq 0) ('no write '+$scenario)
    }
    Reset-Fixture;$ops=@(Get-Plan);$op=@($ops|Where-Object Package -CEQ 'com.amazon.firebat');$script:apps['com.amazon.firebat'].Version='2'
    Refuses {Invoke-RetainedOptionalRemoval $script:scan $op (Get-ReceiptDir 'changed')} 'fresh plan rejects changed version';Check (@(Get-Writes).Count -eq 0) 'changed version no write'
    Reset-Fixture;$ops=@(Get-Plan|Where-Object Package -CEQ 'com.amazon.firebat');$r=Get-ReceiptDir 'successful';$script:receiptCheckRoot=$r
    $verifiedRemoved=[Collections.Generic.List[string]]::new()
    Invoke-RetainedOptionalRemoval $script:scan $ops $r -VerifiedRemoved $verifiedRemoved
    Check ($verifiedRemoved.Count -eq $ops.Count -and 'com.amazon.firebat' -cin @($verifiedRemoved)) 'Only durable verified Removed outcomes enter optional sink'
    Check (@(Get-Writes).Count -eq 1 -and @(Get-Writes)[0] -ceq 'pm uninstall -k --user 0 com.amazon.firebat') 'only explicit keep-data user removal'
    $rr=@(Get-RetainedOwnReceipts $script:identity $r);Check ($rr.Count -eq 1 -and $rr[0].Record.Before.Installed -and $rr[0].Record.Before.State -eq 0) 'own receipt saved original state'
    $read=Get-Content -LiteralPath ($rr[0].Path+'.result.json') -Raw | ConvertFrom-Json;Check ($read.Status -ceq 'Removed') 'verified removal outcome'
    $original=Get-FileHash $rr[0].Path
    Refuses {Write-RetainedJsonOnce $rr[0].Path 'other'} 'write-once receipt cannot overwrite'
    $plan=Get-RetainedRestorePlan $script:scan $rr[0].Path $r
    $status=Invoke-RetainedOptionalRestore $script:scan $plan $r
    Check ($status -ceq 'Restored' -and $script:apps['com.amazon.firebat'].Installed) 'exact restored app installed and state'
    Check (@(Get-Writes).Count -eq 2 -and @(Get-Writes)[1] -ceq 'pm install-existing --user 0 com.amazon.firebat') 'only install-existing, no enabled-state fallback'
    Check ((Get-FileHash $rr[0].Path).Hash -ceq $original.Hash) 'restore leaves pre-removal receipt byte-identical'
    Refuses {Get-RetainedRestorePlan $script:scan $rr[0].Path $r} 'already installed cannot retry'
    Reset-Fixture;$ops=@(Get-Plan|Where-Object Package -CEQ 'com.amazon.firebat');$r=Get-ReceiptDir 'mismatch';Invoke-RetainedOptionalRemoval $script:scan $ops $r
    $rr=@(Get-RetainedOwnReceipts $script:identity $r);$plan=Get-RetainedRestorePlan $script:scan $rr[0].Path $r;$script:mode='StateMismatch'
    Check ((Invoke-RetainedOptionalRestore $script:scan $plan $r) -ceq 'StateMismatch') 'enabled mismatch reported not changed'
    Check (@(Get-Writes).Count -eq 2) 'no hidden enable command'
    foreach($scenario in @('Refuse','Unconfirmed','WrongReply')){
      Reset-Fixture;$ops=@(Get-Plan|Where-Object Package -CIn @('com.amazon.firebat','com.amazon.spiderpork'));$script:mode=$scenario
      Refuses {Invoke-RetainedOptionalRemoval $script:scan $ops (Get-ReceiptDir $scenario)} ('stop '+$scenario);Check (@(Get-Writes).Count -eq 1) ('no fallback or next write '+$scenario)
    }
    Reset-Fixture;$ops=@(Get-Plan|Select-Object -First 2);$r=Get-ReceiptDir 'partial-verified';$script:mode='RefuseSecond'
    $verifiedRemoved=[Collections.Generic.List[string]]::new()
    Refuses {Invoke-RetainedOptionalRemoval $script:scan $ops $r -VerifiedRemoved $verifiedRemoved} 'second refused removal stops group'
    Check ($verifiedRemoved.Count -eq 1 -and $verifiedRemoved[0] -ceq $ops[0].Package -and @(Get-Writes).Count -eq 2) 'partial sink counts first verified receipt only, never second refusal'
    Reset-Fixture;$ops=@(Get-Plan|Where-Object Package -CEQ 'com.amazon.firebat');$r=Get-ReceiptDir 'changed-retained';Invoke-RetainedOptionalRemoval $script:scan $ops $r
    $rr=@(Get-RetainedOwnReceipts $script:identity $r);$script:apps['com.amazon.firebat'].Version='different'
    Refuses {Get-RetainedRestorePlan $script:scan $rr[0].Path $r} 'restore refuses different version'
    Check (@(Get-Writes).Count -eq 1) 'no restore write on stale APK'
    Reset-Fixture;$ops=@(Get-Plan|Where-Object Package -CEQ 'com.amazon.firebat');$r=Get-ReceiptDir 'different-firmware';Invoke-RetainedOptionalRemoval $script:scan $ops $r
    $rr=@(Get-RetainedOwnReceipts $script:identity $r);$script:identity.Fingerprint='new firmware'
    Refuses {Get-RetainedRestorePlan $script:scan $rr[0].Path $r} 'receipt cannot restore other firmware'
    $script:identity.Fingerprint='fixture firmware'
    # Actual AOSP help return -1 becomes shell exit 255; accept only authentic complete grammar.
    Reset-Fixture;$script:helpExit=255;$ops=@(Get-Plan);Check ($ops.Count -gt 0) 'AOSP valid help exit255 accepted only for read-only help'
    $first=@($script:trace|Where-Object {$_ -ceq 'pm help'}).Count;$null=Get-Plan
    Check (@($script:trace|Where-Object {$_ -ceq 'pm help'}).Count -eq $first) 'positive syntax cache deduplicates same firmware preview'
    $script:noHelp=$true;$script:apps['com.amazon.firebat'].Installed=$true
    Refuses {Invoke-RetainedOptionalRemoval $script:scan @($ops[0]) (Get-ReceiptDir 'cache-not-write')} 'write preflight always fresh help even after preview cache'
    Check (@(Get-Writes).Count -eq 0) 'cached syntax never authorizes a write'
    foreach($code in @(0,255)){Check (Test-RetainedHelpReply ([pscustomobject]@{Code=$code;Out=$script:help;Error=''})) ('valid syntax exit '+$code)}
    foreach($bad in @([pscustomobject]@{Code=-1;Out=$script:help;Error=''},[pscustomobject]@{Code=1;Out=$script:help;Error=''},[pscustomobject]@{Code=255;Out=$script:help;Error='permission denied'},[pscustomobject]@{Code=255;Out=('Permission Denial'+"`n"+$script:help);Error=''},[pscustomobject]@{Code=255;Out=($script:help -replace 'Package manager \(package\) commands:', 'fake header');Error=''},[pscustomobject]@{Code=255;Out=($script:help -replace 'install-existing','unknown-existing');Error=''},[pscustomobject]@{Code=255;Out=($script:help -replace '\[-k\]','');Error=''})){Check (-not (Test-RetainedHelpReply $bad)) 'invalid/partial help never qualifies'}
    Reset-Fixture;$script:helpExit=255;$null=Get-Plan;$script:identity.Fingerprint='new firmware';$script:noHelp=$true
    Refuses {Get-Plan} 'new firmware does not inherit help cache';$script:identity.Fingerprint='fixture firmware'
    # Explicit local Keep removed is remembered only after exactly verified original firmware removal.
    Reset-Fixture;$data=Get-ReceiptDir 'keep-root';$r=Join-Path $data 'Retained-removal-receipts';$ops=@(Get-Plan|Where-Object Package -CEQ 'com.amazon.firebat')
    Refuses {Set-DwellKeepRemoved $script:identity 'com.amazon.firebat' $data $true} 'unconfirmed app cannot be marked'
    Check ((Get-DwellKeepRemoved $script:identity $data).Count -eq 0) 'no preference for unconfirmed app'
    Invoke-RetainedOptionalRemoval $script:scan $ops $r -KeepRemovedRoot $data
    Check ((Get-DwellKeepRemoved $script:identity $data).ContainsKey('com.amazon.firebat')) 'explicit successful removal registered'
    Check (@(Get-Writes).Count -eq 1) 'keep preference sends no extra command'
    $other=[pscustomobject]@{Id=('d'*64);Fingerprint=$script:identity.Fingerprint;Manufacturer='Amazon';Model='AFT-FIXTURE';SDK=30}
    Check ((Get-DwellKeepRemoved $other $data).Count -eq 0) 'another TV not marked'
    $script:identity.Fingerprint='new firmware';Check ((Get-DwellKeepRemoved $script:identity $data).Count -eq 1 -and (Get-DwellKeepRemoved $script:identity $data)['com.amazon.firebat'].FirmwareChanged) 'new firmware retains wish as historical flag only';$script:identity.Fingerprint='fixture firmware'
    Set-DwellKeepRemoved $script:identity 'com.amazon.firebat' $data $false
    Check ((Get-DwellKeepRemoved $script:identity $data).Count -eq 0 -and @(Get-Writes).Count -eq 1) 'unmark local only'
    Set-DwellKeepRemoved $script:identity 'com.amazon.firebat' $data $true
    Check ((Get-DwellKeepRemoved $script:identity $data).Count -eq 1 -and @(Get-Writes).Count -eq 1) 'explicit re-mark original confirmed receipt local only'
    Refuses {Set-DwellKeepRemoved $script:identity 'com.amazon.ssm' $data $true} 'protected package cannot be marked'
    $script:RetainedPreviewWatch=[pscustomobject]@{Elapsed=[pscustomobject]@{TotalSeconds=0.0}}
    Check ((Get-RetainedReadTimeout 90) -eq 8) 'optional preview each command capped at eight seconds'
    $script:RetainedPreviewWatch.Elapsed.TotalSeconds=16.1;Check ((Get-RetainedReadTimeout 90) -eq 1) 'preview remaining budget caps next command'
    $script:RetainedPreviewWatch.Elapsed.TotalSeconds=17.5;Refuses {Get-RetainedReadTimeout 90} 'budget expires before next optional read'
    $script:RetainedPreviewWatch=$null;Check ((Get-RetainedReadTimeout 90) -eq 90) 'prewrite preserves full existing timeout'
    "Retained optional app removal: $script:checks synthetic safety checks passed."
}finally{if(Test-Path -LiteralPath $script:root){Remove-Item -LiteralPath $script:root -Force -Recurse}}
