#requires -Version 5.1
# Device-free tests for VPN evidence, Local DNS prerequisites and Apps & DNS preview.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$app=Join-Path $root 'App'
foreach($name in 'Engine','Discovery','Launchers','AdBlocking','Inventory','Maintenance','RequestedApps','AppSetup','Provisioning') {
    . (Join-Path $app ($name+'.ps1'))
}
$null=Import-Catalogue (Join-Path $app 'catalogue.json')
Import-SuggestionGroups (Join-Path $app 'suggestion-groups.json')
Import-RequestedApps (Join-Path $app 'requested-apps.json')
$script:checks=0
function Check([bool]$Ok,[string]$Name) {if(-not $Ok){throw "Failed: $Name"};$script:checks++}
function Refuses([scriptblock]$Action,[string]$Message) {
    $reason=''
    try {$null=& $Action} catch {$reason=$_.Exception.Message}
    Check ([bool]($reason -and $reason -like "*$Message*")) ("expected "+$Message+"; got "+$reason)
}
$script:trace=[Collections.Generic.List[string]]::new()
$script:settings=@{}
$script:secure=@{}
$script:wifi9='NetworkAgentInfo{ ni{[type: WIFI[], state: CONNECTED/CONNECTED, available: true]} network{71} lp{{UsePrivateDns: true PrivateDnsServerName: dns.adguard-dns.com}} nc{[Transports: WIFI Capabilities: INTERNET&VALIDATED]}}'
$script:wifi11='NetworkAgentInfo{ ni{WIFI[] CONNECTED} network{71} lp{{UsePrivateDns: true PrivateDnsServerName: dns.adguard-dns.com}} nc{[Transports: WIFI Capabilities: INTERNET&VALIDATED]}}'
$script:wifi='Active default network: 71'+[char]10+$script:wifi11
$script:vpnLine='NetworkAgentInfo{ ni{VPN[] CONNECTED} network{72} nc{[Transports: WIFI|VPN Capabilities: INTERNET OwnerUid: 10123]}}'
$script:ownedVpn=$script:wifi+[char]10+$script:vpnLine
$script:otherVpn=$script:ownedVpn.Replace('OwnerUid: 10123','OwnerUid: 10456')
$script:mixed=$script:wifi+[char]10+'NetworkAgentInfo [VPN () - 84] incomplete fixture'
$script:appDump=@'
Packages:
  Package [android] (fixture):
    userId=1000
    pkgFlags=[ SYSTEM ]
    versionName=fixture
    User 0: installed=true hidden=false suspended=false enabled=0
  Package [dnsfilter.android] (fixture):
    userId=10123
    pkgFlags=[ ]
    versionName=fixture
    User 0: installed=true hidden=false suspended=false enabled=0
  Package [fixture.remote.vpn] (fixture):
    userId=10456
    pkgFlags=[ ]
    versionName=fixture
    User 0: installed=true hidden=false suspended=false enabled=0
'@
$script:identity=[pscustomobject]@{Id=('b'*64);Fingerprint='new fixture';Build='fixture build';Manufacturer='Amazon';Model='AFT-FIXTURE-2';Device='fixture';SDK=30}
$script:scan=[pscustomobject]@{Identity=$script:identity;Rows=@();PackageMethod='Disable'}
$script:otherId=$false
$temp=Join-Path ([IO.Path]::GetTempPath()) ('tidy-setup-safety-'+[guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($temp)
$script:BackupRoot=Join-Path $temp 'Backups'
$script:LauncherBundleRoot=Join-Path $temp 'No-bundled-files'
$script:AutoFile=Join-Path $temp 'automatic-setup.json'
function Reset-Fixture([int]$Sdk=30) {
    $script:trace.Clear();$script:CancelRequested=$false;$script:AutomaticActive=$false
    $script:settings=@{private_dns_mode='hostname';private_dns_specifier='dns.adguard-dns.com'}
    $script:secure=@{always_on_vpn_app='';always_on_vpn_lockdown='0'}
    $script:identity.SDK=$Sdk
    $script:identity.Model=switch($Sdk){22{'AFT-FIXTURE-3'} 28{'AFT-FIXTURE-1'} default{'AFT-FIXTURE-2'}}
    $script:scan.Rows=@()
    $script:network=if($Sdk -le 28){'Active default network: 71'+[char]10+$script:wifi9}else{$script:wifi}
    $script:AutomaticSetup=$true;$script:AutomaticDnsId=''
    $script:otherId=$false;$script:AutomaticPreferencesPath=''
    $script:apkError='';$script:installError='';$script:openError='';$script:cancelDownload=$false;$script:restoreOk=$true
    $script:networkAfterOpen='';$script:modeAfterOpen='';$script:hostAfterOpen='';$script:nextNetworkAt=0
    $script:nextNetwork='';$script:networkReads=0;$script:mockWrites=0;$script:settingsReads=0;$script:pinCalls=0
}
function Invoke-Adb {throw 'A real ADB process is forbidden in these fixtures.'}
function Assert-DeviceReady {}
function Get-DeviceIdentity {
    if ($script:otherId) {return [pscustomobject]@{Id=('e'*64);Fingerprint='other firmware';Manufacturer='Amazon';Model='AFT-FIXTURE-2';SDK=30}}
    return $script:identity
}
function Invoke-TV([string]$Command,[switch]$AllowFailure,[int]$TimeoutSeconds=35) {
    $out=''
    if($Command -cmatch '^settings get global (private_dns_mode|private_dns_specifier)$') {
        $script:settingsReads++;$key=$Matches[1]
        $out=if($script:settings.ContainsKey($key)){$script:settings[$key]}else{'null'}
    } elseif($Command -cmatch '^settings get secure (always_on_vpn_app|always_on_vpn_lockdown)$') {
        $out=$script:secure[$Matches[1]]
    } elseif($Command -cmatch '^content query .*(private_dns_mode|private_dns_specifier|always_on_vpn_app|always_on_vpn_lockdown)') {
        $key=$Matches[1];$map=if($key -like 'private*'){$script:settings}else{$script:secure}
        $out=if($map.ContainsKey($key)){"Row: 0 name=$key, value=$($map[$key])"}else{'No result found.'}
    } elseif($Command -cmatch "^settings put global (private_dns_mode|private_dns_specifier) '([A-Za-z0-9.-]+)'$") {
        $key=$Matches[1];$script:settings[$key]=$Matches[2];$script:mockWrites++;$script:trace.Add(('write '+$key))
    } elseif($Command -ceq 'dumpsys connectivity') {
        $script:networkReads++
        if($script:nextNetworkAt -eq $script:networkReads){$script:network=$script:nextNetwork}
        $out=$script:network
    } elseif($Command -ceq 'dumpsys package') {$out=$script:appDump}
    elseif($Command -ceq 'pm list packages --user 0') {$out='package:android'}
    elseif($Command -ceq 'getprop ro.product.cpu.abilist') {$out='arm64-v8a,armeabi-v7a'}
    else {throw "Unexpected fixture request: $Command"}
    return [pscustomobject]@{Code=0;Out=[string]$out;Error=''}
}
function Get-PinnedApk([string]$Id,[string]$CacheRoot) {
    if ($Id -cne 'personaldnsfilter') {throw 'Unexpected app download in a device-free test.'}
    $script:pinCalls++;$script:trace.Add('check APK')
    if($script:cancelDownload){$script:CancelRequested=$true}
    if($script:apkError){throw $script:apkError}
    return 'inert-test.apk'
}
function Install-KnownLauncher($Scan,[string]$Id,[string]$ApkPath,[string]$ReceiptRoot,[switch]$SkipExisting) {
    if ($Id -cne 'personaldnsfilter' -or $ApkPath -cne 'inert-test.apk' -or -not $SkipExisting) {throw 'Incorrect fixture install.'}
    $script:trace.Add('install')
    if($script:installError){throw $script:installError}
}
function Invoke-MaintenancePlan($Scan,$Operations,[string]$BackupRoot) {$script:trace.Add('restore app');return 'fixture'}
function Read-MaintenanceRecord([string]$Path) {return [pscustomobject]@{Operations=@([pscustomobject]@{Status=$(if($script:restoreOk){'Done'}else{'Refused'})})}}
function Open-KnownHomeApp([string]$Package) {
    if($Package -cne 'dnsfilter.android'){throw 'Unexpected open request.'}
    $script:trace.Add('open')
    if($script:openError){throw $script:openError}
    if($script:networkAfterOpen){$script:network=$script:networkAfterOpen}
    if($script:modeAfterOpen){$script:settings.private_dns_mode=$script:modeAfterOpen}
    if($script:hostAfterOpen){$script:settings.private_dns_specifier=$script:hostAfterOpen}
}
function Set-FilterInstalled([int]$State=0) {
    $script:scan.Rows=@([pscustomobject]@{Package='dnsfilter.android';State=$State;HiddenRead=$true;Hidden=$false;Version='fixture';CanChange=$false;Label='Local DNS filter'})
}
function LocalSetup {return Invoke-LocalFilterSetup $script:scan $temp $script:BackupRoot}
function New-PublicPlan {return ,(New-ChangePlan $script:scan @() -DnsProviderId adguard)}
try {
    foreach($row in @($script:wifi9,$script:wifi11)) {
        $vpn=Get-VpnNetworkObservation $row
        Check ($vpn.State -ceq 'Reported' -and @($vpn.Networks).Count -eq 0) 'full, connected non-VPN formats'
        Check ((Get-PrivateDnsObservation $row 'dns.adguard-dns.com').State -ceq 'Reported active') 'provider status still reported on both shapes'
    }
    $history='Current Networks:'+[char]10+'  '+$script:wifi11+[char]10+'Network Requests:'+[char]10+'  NetworkAgentInfo [VPN () - 84] history'
    Check ((Get-VpnNetworkObservation $history).State -ceq 'Reported') 'ignore later non-current VPN history'
    foreach($ambiguous in @(
        $script:mixed,
        ($script:wifi+[char]10+'NetworkAgentInfo{network{72} nc{[Transports: VPN]}}'),
        ($script:wifi+[char]10+$script:vpnLine.Replace('CONNECTED','CONNECTING')),
        ($script:wifi+[char]10+$script:vpnLine.Replace('network{72}','network{71}')),
        ($script:wifi+[char]10+'  Transports: VPN'),
        $script:wifi11.Replace('Transports: WIFI ','').Replace('ni{WIFI[] CONNECTED}','state: CONNECTED/CONNECTED,'),
        $script:wifi.Replace('Active default network: 71','Active default network: none'),
        'Permission Denial: synthetic'
    )) {Check ((Get-VpnNetworkObservation $ambiguous).State -ceq 'Unknown') 'unknown VPN evidence fails closed'}
    $active=Get-VpnNetworkObservation $script:ownedVpn
    Check ($active.State -ceq 'Reported' -and @($active.Networks).Count -eq 1 -and $active.Networks[0].OwnerUid -eq 10123) 'multi-transport VPN recognised'
    $disconnected=Get-VpnNetworkObservation ($script:ownedVpn.Replace('VPN[] CONNECTED','VPN[] DISCONNECTED'))
    Check ($disconnected.State -ceq 'Reported' -and @($disconnected.Networks).Count -eq 0) 'explicitly disconnected VPN not counted'

    Reset-Fixture
    $script:settings.private_dns_mode='off';$script:settings.private_dns_specifier='custom.example'
    $script:network=$script:mixed
    Invoke-AutomaticDns $script:scan $script:BackupRoot
    Check ($script:mockWrites -eq 0 -and -not $script:AutomaticDnsId) 'ambiguous automatic DNS skips writes and preference'
    $ops=New-PublicPlan
    Refuses {Invoke-ChangePlan $script:scan $ops $script:BackupRoot} 'VPN status is unclear'
    Check ($script:mockWrites -eq 0 -and -not (Test-Path -LiteralPath $script:BackupRoot)) 'ambiguous manual DNS has zero writes or journal'
    Reset-Fixture
    $script:settings.private_dns_mode='off';$script:settings.private_dns_specifier='custom.example'
    $script:nextNetworkAt=2;$script:nextNetwork=$script:mixed
    $ops=New-PublicPlan
    Refuses {Invoke-ChangePlan $script:scan $ops $script:BackupRoot} 'VPN status is unclear'
    Check ($script:mockWrites -eq 0 -and $script:settings.private_dns_specifier -ceq 'custom.example') 'VPN appears after public preflight, zero writes'

    foreach($fault in 'APK unavailable','APK checksum mismatch') {
        Reset-Fixture;$script:apkError=$fault
        Refuses {LocalSetup} $fault
        Check ($script:mockWrites -eq 0 -and ($script:trace -join ',') -ceq 'check APK' -and $script:AutomaticSetup) 'unavailable or invalid APK leaves DNS, app and preference unchanged'
    }
    Reset-Fixture;$script:cancelDownload=$true
    Refuses {LocalSetup} 'Stopped before'
    Check ($script:mockWrites -eq 0 -and ($script:trace -join ',') -ceq 'check APK' -and $script:AutomaticSetup) 'user stops download, no install or DNS write'
    Reset-Fixture;$script:installError='fixture install refused'
    Refuses {LocalSetup} 'install refused'
    Check ($script:mockWrites -eq 0 -and ($script:trace -join ',') -ceq 'check APK,install' -and $script:AutomaticSetup) 'install refusal keeps existing DNS and preference'
    Reset-Fixture;Set-FilterInstalled 3;$script:restoreOk=$false
    Refuses {LocalSetup} 'could not be turned on'
    Check ($script:mockWrites -eq 0 -and ($script:trace -join ',') -ceq 'restore app' -and $script:AutomaticSetup) 'restore refusal keeps existing DNS'
    Reset-Fixture;Set-FilterInstalled;$script:openError='fixture open refused'
    Refuses {LocalSetup} 'open refused'
    Check ($script:mockWrites -eq 0 -and ($script:trace -join ',') -ceq 'open' -and $script:AutomaticSetup) 'open failure keeps existing DNS'
    Reset-Fixture;$script:secure.always_on_vpn_app='fixture.remote.vpn'
    Refuses {LocalSetup} 'always-on VPN'
    Check ($script:trace.Count -eq 0 -and $script:mockWrites -eq 0) 'another always-on VPN blocks Local DNS before download'
    foreach($vpnText in @($script:otherVpn,$script:ownedVpn.Replace('OwnerUid: 10123',''),$script:mixed)){
        Reset-Fixture;$script:network=$vpnText
        Refuses {LocalSetup} 'Local DNS did not change Private DNS'
        Check ($script:trace.Count -eq 0 -and $script:mockWrites -eq 0) 'foreign or unclear VPN blocks Local DNS before download'
    }
    Reset-Fixture 28;Set-FilterInstalled
    $out=LocalSetup
    Check ($out -like '*Start its VPN*' -and $script:mockWrites -eq 0 -and -not $script:AutomaticSetup -and $script:settings.private_dns_mode -ceq 'hostname') 'consent pending: pause automation; preserve existing strict DNS'
    Reset-Fixture;$script:networkAfterOpen=$script:ownedVpn
    $out=LocalSetup
    Check ($out -like '*Local VPN connected*' -and ($script:trace -join ',') -ceq 'check APK,install,open,write private_dns_mode' -and $script:mockWrites -eq 1 -and $script:settings.private_dns_mode -ceq 'off') 'only after installation/open and verified own VPN, change mode once'
    Reset-Fixture;Set-FilterInstalled;$script:networkAfterOpen=$script:ownedVpn
    $script:nextNetworkAt=5;$script:nextNetwork=$script:wifi
    Refuses {LocalSetup} 'no longer connected'
    Check ($script:mockWrites -eq 0 -and ($script:trace -join ',') -ceq 'open') 'own VPN goes away after preflight, zero DNS writes'
    Reset-Fixture;Set-FilterInstalled;$script:networkAfterOpen=$script:ownedVpn;$script:hostAfterOpen='changed.example'
    Refuses {LocalSetup} 'hostname changed after review'
    Check ($script:mockWrites -eq 0 -and $script:settings.private_dns_mode -ceq 'hostname' -and $script:settings.private_dns_specifier -ceq 'changed.example') 'outside Private DNS choice survives Local DNS setup'
    Reset-Fixture 22;Set-FilterInstalled
    $out=LocalSetup
    Check ($script:settingsReads -eq 0 -and $script:mockWrites -eq 0 -and $out -like '*Start its VPN*') 'API 22 local app opens without touching unsupported Private DNS'

    Reset-Fixture
    $script:settings.private_dns_specifier='custom.example'
    $ops=New-PublicPlan
    $dnsUndo=Invoke-ChangePlan $script:scan $ops $script:BackupRoot
    $script:network=$script:mixed;$script:mockWrites=0
    Refuses {Invoke-UndoJournal $dnsUndo} 'VPN status is unclear'
    Check ($script:mockWrites -eq 0 -and $script:settings.private_dns_specifier -ceq 'dns.adguard-dns.com') 'host-only Undo leaves the current provider on an ambiguous VPN'
    $script:network=$script:wifi
    Invoke-UndoJournal $dnsUndo
    Check ($script:mockWrites -eq 1 -and $script:settings.private_dns_specifier -ceq 'custom.example') 'host-only Undo succeeds when VPN state is clear'

    Reset-Fixture;Set-FilterInstalled;$script:networkAfterOpen=$script:ownedVpn
    $script:BackupRoot=Join-Path $temp 'LocalUndo'
    $null=LocalSetup
    $records=@(Get-ChildItem -LiteralPath $script:BackupRoot -Recurse -Filter changes.json)
    $matching=@(foreach($f in $records){$record=Read-UndoJournal $f.FullName;if($record.Operations[0].Label -like 'Local filter mode*'){$f.FullName}})
    if($matching.Count -lt 1){throw 'Local DNS Undo record not saved.'}
    $localUndo=$matching[-1]
    $script:mockWrites=0
    Refuses {Invoke-UndoJournal $localUndo} 'connected VPN'
    Check ($script:mockWrites -eq 0 -and $script:settings.private_dns_mode -ceq 'off') 'Undo does not re-enable strict DNS over a connected VPN'
    $script:network=$script:wifi
    Invoke-UndoJournal $localUndo
    Check ($script:mockWrites -eq 1 -and $script:settings.private_dns_mode -ceq 'hostname') 'Local DNS mode Undo succeeds with VPN clear'

    Reset-Fixture
    $script:settings.private_dns_mode='off'
    $ops=New-PublicPlan
    $oldUndo=Invoke-ChangePlan $script:scan $ops $script:BackupRoot
    $oldRecord=Read-UndoJournal $oldUndo
    $oldRecord.Operations[0].After.PSObject.Properties.Remove('ExpectedDnsHost')
    Write-AtomicJson $oldUndo $oldRecord
    $script:mockWrites=0
    Refuses {Invoke-UndoJournal $oldUndo} 'does not identify the reviewed DNS hostname'
    Check ($script:mockWrites -eq 0 -and $script:settings.private_dns_mode -ceq 'hostname') 'legacy mode-only Undo without a hostname cannot guess'

    Reset-Fixture
    $script:AutomaticPreferencesPath=$script:AutoFile
    $script:settings.private_dns_specifier='custom.example'
    $script:scan.Rows=@([pscustomobject]@{Package='com.netflix.ninja';State=0;Hidden=$false;CanChange=$true;Label='Netflix'})
    $text=Get-AutomaticSetupPreview $script:scan
    Check ($text -like '*current settings will be kept*' -and $text -notlike '*If reapplied:*') 'untested resolver is not an offered change'
    Check ($script:DwellPreviewDns.Current -ceq 'custom.example' -and $script:DwellPreviewDns.Proposed -ceq 'Keep current') 'structured preview retains untested DNS as current'
    Check (@($script:DwellPreviewApps | Where-Object {$_.Label -ceq 'Netflix' -and $_.Current -ceq 'Installed' -and $_.Proposed -ceq 'Disable'}).Count -eq 1) 'structured overview accurately reflects reviewed app action'
    function Get-CurrentDnsTest([string]$HostName) {return [pscustomobject]@{Host=$HostName;Selectable=$true}}
    $text=Get-AutomaticSetupPreview $script:scan
    Check ($text -like '*AFT-FIXTURE-2*' -and $text -like '*Turn off: Netflix*' -and $text -like '*Projectivy: kept unchanged*' -and $text -like '*TizenTube*download*' -and $text -like '*first-use fallback*' -and $text -like '*custom DNS hostname*') 'read-only preview lists exact existing defaults and custom-host risk'
    Check ($script:trace.Count -eq 0 -and -not (Test-Path -LiteralPath $script:AutoFile) -and -not $script:AutomaticDnsId -and $script:AutomaticSetup) 'preview does not install, download, write DNS, pause or persist a provider'
    $script:scan.Rows+=@([pscustomobject]@{Package='com.spocky.projengmenu';State=1;Hidden=$false;CanChange=$false;Label='Projectivy'})
    $null=Get-AutomaticSetupPreview $script:scan
    Check (@($script:DwellPreviewApps | Where-Object {$_.Package -ceq 'com.spocky.projengmenu' -and $_.Proposed -ceq 'Keep'}).Count -eq 1) 'installed Projectivy is kept by the default reviewed setup'
    Reset-Fixture 28;$script:AutomaticDnsId='adguard'
    $text=Get-AutomaticSetupPreview $script:scan
    Check ($text -like '*AFT-FIXTURE-1*' -and $text -like '*AdGuard*saved Windows preference*already match*') 'API 28 preview leaves saved matching AdGuard alone'
    Reset-Fixture 22;$script:scan.PackageMethod='Hide'
    $text=Get-AutomaticSetupPreview $script:scan
    Check ($text -like '*Private DNS: unavailable*' -and $text -like '*Projectivy: kept unchanged*' -and $script:settingsReads -eq 0 -and $script:mockWrites -eq 0) 'API 22 preview does not read or write unsupported DNS'
    Reset-Fixture;$script:otherId=$true
    Refuses {Get-AutomaticSetupPreview $script:scan} 'identity or firmware changed'
    Check ($script:trace.Count -eq 0 -and $script:mockWrites -eq 0) 'different device stops preview'
} finally {[IO.Directory]::Delete($temp,$true)}
Write-Output "Passed $script:checks setup-safety checks using local fixtures only."
