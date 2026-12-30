#requires -Version 5.1
# Device-free regression tests. Run as a script in a fresh PowerShell session.
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
$app=Join-Path $root 'App'
$script:checks=0
function Check([bool]$OK,[string]$Case) {
    if (-not $OK) {throw "Failed - $Case"}
    $script:checks++
}
function ExpectFailure([scriptblock]$Action,[string]$Message) {
    try {$null=& $Action} catch {
        if ($_.Exception.Message -notlike "*$Message*") {throw}
        $script:checks++
        return
    }
    throw "Expected a refusal containing '$Message'"
}

# Check both launch manifests without changing Windows file attributes.
$payload=(Get-Content -LiteralPath (Join-Path $root 'Windows/PayloadFiles.json') -Raw | ConvertFrom-Json).Files
$main=Get-Content -LiteralPath (Join-Path $app 'FireTV-Tidy.ps1') -Raw -Encoding UTF8
$scripts=@(Get-ChildItem -LiteralPath $app -Filter '*.ps1' -File)
Check ($scripts.Count -eq 20) 'app script count'
foreach ($file in $scripts) {
    $errors=$tokens=$null
    $null=[System.Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$errors)
    if ($errors.Count) {throw ($errors -join [Environment]::NewLine)}
    Check (('App/'+$file.Name) -cin $payload -and $main.Contains("'"+$file.Name+"'")) $file.Name
}
foreach ($module in 'Engine','Discovery','Launchers','AdBlocking','Inventory','Maintenance','AutoSetup','DeviceReview','RequestedApps','AppSetup','Provisioning') {
    . (Join-Path $app ($module+'.ps1'))
}
# Keep both transport boundaries closed. Only the mock below can see settings.
function Invoke-Adb {throw 'No external process is allowed in offline tests.'}
function Invoke-TV {throw 'Unexpected transport call.'}
$null=Import-Catalogue (Join-Path $app 'catalogue.json')
Import-SuggestionGroups (Join-Path $app 'suggestion-groups.json')
Import-RequestedApps (Join-Path $app 'requested-apps.json')
Check ($script:Catalogue.Count -eq 301 -and $script:DefaultSuggestions.Count -eq 9) 'catalogue and defaults'
Check ($script:Catalogue['uk.co.uktv.dave'].decision -ceq 'Optional' -and $script:Catalogue['uk.co.uktv.dave'].label -ceq 'U (UKTV Play)') 'reviewed exact U package catalogue entry'
Check (-not $script:DefaultSuggestions.ContainsKey('uk.co.uktv.dave')) 'public U is not an automatic suggestion'
Check ($script:RequestedApps.Count -eq 14 -and $script:SuggestionGroups.Count -eq 5) 'app roles and groups'

$script:tv=[pscustomobject]@{Id=('a'*64);Manufacturer='Amazon';Model='AFT-FIXTURE-2';SDK=30;Device='mock';Fingerprint='fixture'}
$scan=[pscustomobject]@{Identity=$script:tv;Rows=@()}
$old=[pscustomobject]@{Identity=[pscustomobject]@{SDK=22;Model='AFT-FIXTURE-3';Device='legacy-fixture'};Rows=@()}
Check (-not ($payload -contains 'App/your-profile.json') -and -not (Test-Path (Join-Path $app 'your-profile.json'))) 'no personal profile is bundled'
Check (-not (Get-ProjectivyAvailability $old.Identity).Supported) 'API 22 Projectivy gate'
Check ((Get-ProjectivyAvailability $scan.Identity).Supported) 'API 30 Projectivy gate'
Check ((Get-TizenTubeDefinitionId @('arm64-v8a','armeabi-v7a')) -ceq 'tizentube-arm') 'custom 32-bit preference'
Check ((Get-StremioDefinitionId @('arm64-v8a')) -ceq 'stremio-arm64') '64-bit only'
Check ((Get-RequestedAppRole 'com.amazon.vizzini.ftvcds' $scan.Identity).id -ceq 'what-to-watch') 'exact requested variant'
foreach ($package in 'com.amazon.tv.launcher','com.spocky.projengmenu','dnsfilter.android','uk.co.freeview.tifbridge','com.amazon.vizzini') {
    Check ([bool](Get-HardProtection $package)) $package
}
Check (-not (Test-DefaultSuggestionCompatibility 'com.amazon.device.telemetry.emitter' ([pscustomobject]@{SDK=28}))) 'API 28 rule'
Check (Test-DefaultSuggestionCompatibility 'com.amazon.device.telemetry.emitter' $scan.Identity) 'API 30 rule'
Check ((ConvertTo-NetworkTarget '192.0.2.10') -ceq '192.0.2.10:5555') 'default port'
ExpectFailure {ConvertTo-NetworkTarget '192.0.2.10:65536'} 'invalid'
ExpectFailure {ConvertFrom-ServiceList 'example.app/.Service:example.app/example.app.Service'} 'Duplicate'
ExpectFailure {ConvertFrom-SetupHierarchy '<hierarchy><node package="unrelated.app"/></hierarchy>'} 'owner'
Check ((ConvertFrom-DataStorage "Filesystem 1K-blocks Used Available Mounted on`n/dev/test 4096 1024 3072 /data").FreePercent -eq 75) 'storage parser'

$active=[ordered]@{controld='p2.freedns.controld.com';dns4eu='noads.joindns4.eu';dnsforge='dnsforge.de';libredns='noads.libredns.gr';adguard='dns.adguard-dns.com'}
Check (($script:PublicDnsProviders.Id -join ',') -ceq ($active.Keys -join ',')) 'selector order'
$legacy='base.dns.mullvad.net'
Check ($null -eq (Find-PublicDnsProvider $legacy)) 'retired host absent from selectable providers'
Check ((Find-PublicDnsProvider 'BASE.DNS.MULLVAD.NET.' -IncludeRetired).Id -ceq 'mullvad') 'legacy lookup'
ExpectFailure {Get-PublicDnsProvider 'mullvad'} 'ended'
ExpectFailure {New-ChangePlan $scan @() -DnsProviderId 'mullvad'} 'ended'
ExpectFailure {New-ChangePlan $scan @() -MullvadDns} 'ended'
ExpectFailure {New-ChangePlan $scan @() -AdGuardDns} 'ended'
ExpectFailure {Assert-PublicDnsProviderAvailable $script:RetiredMullvadDns} 'ended'
ExpectFailure {Assert-PublicDnsProviderAvailable ([pscustomobject]@{Id='adguard';HostName=$legacy})} 'fixed hostname'
ExpectFailure {New-ChangePlan $old @() -DnsProviderId 'adguard'} 'Android 9'

$script:settings=@{private_dns_mode='off';private_dns_specifier='previous.example'}
$script:writes=0
$script:network='NetworkAgentInfo{ network{71} state: CONNECTED/CONNECTED, UsePrivateDns: true PrivateDnsServerName: dns.adguard-dns.com nc{[Transports: WIFI Capabilities: INTERNET&VALIDATED]}}'
function Get-DeviceIdentity {return $script:tv}
function Assert-DeviceReady {}
$script:race=$false
function Invoke-TV([string]$Command,[switch]$AllowFailure,[int]$TimeoutSeconds=35) {
    $value=''
    if ($script:race -and $Command -ceq 'settings get global private_dns_mode') {
        $script:modeReads++
        if ($script:modeReads -eq 2) {$script:settings.private_dns_specifier=$active.adguard}
    }
    if ($Command -cmatch '^settings get global (private_dns_mode|private_dns_specifier)$') {$value=$script:settings[$Matches[1]]}
    elseif ($Command -cmatch "^settings put global (private_dns_mode|private_dns_specifier) '([a-z0-9.-]+)'$") {
        $script:settings[$Matches[1]]=$Matches[2]
        $script:writes++
    } elseif ($Command -ceq 'dumpsys connectivity') {$value=$script:network}
    elseif ($Command -ceq 'pm list packages --user 0') {$value='package:android'}
    else {throw "Unexpected mock request - $Command"}
    return [pscustomobject]@{Out=$value;Code=0;Error=''}
}
foreach ($device in @(@('AFT-FIXTURE-2',30),@('AFT-FIXTURE-1',28))) {
    $script:tv.Model=$device[0]
    $script:tv.SDK=$device[1]
    foreach ($key in $active.Keys) {
        $ops=New-ChangePlan $scan @() -DnsProviderId $key
        Check ($ops.Count -eq 2 -and $ops[0].After.Value -ceq $active[$key] -and $ops[1].After.ExpectedDnsHost -ceq $active[$key]) "$key on $($device[0])"
        Assert-ProposedDnsOperations $ops
    }
}
$script:settings.private_dns_specifier=$active.adguard
$ops=New-ChangePlan $scan @() -DnsProviderId adguard
Check ($ops.Count -eq 1) 'only activate an already saved host'
Assert-ProposedDnsOperations $ops
$script:settings.private_dns_specifier=$active.controld
ExpectFailure {Assert-ProposedDnsOperations $ops} 'reviewed provider'
ExpectFailure {Set-SettingRecord $ops[0].After} 'changed after review'
$script:settings.private_dns_specifier=$legacy
ExpectFailure {Set-SettingRecord ([pscustomobject]@{Name='private_dns_mode';Exists=$true;Value='hostname'})} 'ended'
Check ($script:writes -eq 0) 'no activation after unexpected change'
$script:settings.private_dns_mode='hostname'
Check ((Get-AutomaticDnsProvider).Id -ceq 'mullvad') 'legacy host must not cause automatic fallback'
$script:AutomaticDnsId=''
$script:settings.private_dns_specifier=$active.adguard
Check ((Get-AutomaticDnsProvider).Id -ceq 'adguard') 'respect existing AdGuard'
Check ((New-ChangePlan $scan @() -DnsProviderId adguard).Count -eq 0) 'idempotent DNS'
Check ((Get-PrivateDnsObservation $script:network $active.adguard).State -ceq 'Reported active') 'reported resolver'
Check ((Get-PrivateDnsObservation $script:network $active.dnsforge).State -ceq 'Host mismatch') 'different resolver'
Check ((Get-PrivateDnsObservation 'Permission Denial: test').State -ceq 'Unknown') 'unreadable connectivity'
Check ((Get-PrivateDnsObservation ($script:network.Replace('INTERNET&VALIDATED','INTERNET Private DNS is broken'))).State -ceq 'Broken') 'broken resolver'
Check ((Get-PrivateDnsObservation ("Active default network: 71`nActive default network: 72`n"+$script:network)).State -ceq 'Unknown') 'conflicting network reports'
Check ((Get-PrivateDnsObservation ($script:network.Replace('UsePrivateDns: true','UsePrivateDns: false'))).State -ceq 'Inactive') 'saved hostname does not imply activity'
Check ((New-ReviewPlan $scan @() -DnsProviderId mullvad).SkippedSettings.Count -eq 1) 'review skips retired option'
$wifi=$script:network
$script:network=$wifi.Replace('Transports: WIFI','Transports: VPN')
$script:AutomaticDnsId='dnsforge'
Invoke-AutomaticDns $scan 'unused'
Check ($script:writes -eq 0) 'skip connected VPN'
$script:network=''
Invoke-AutomaticDns $scan 'unused'
Check ($script:writes -eq 0) 'skip an unreadable VPN state'
$script:network=$wifi
$script:AutomaticDnsId=''
$script:settings.private_dns_mode='off'
Check ((Get-AutomaticDnsProvider).Id -ceq 'controld') 'original first-use default'
$script:settings.private_dns_mode='hostname'

# Temporary journal exercises the real preflight, serialization, read-back and Undo paths.
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('tidy-offline-'+[guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($tmp)
try {
    $script:AutomaticDnsId=''
    $script:settings.private_dns_specifier='custom.example'
    Check ((Get-AutomaticDnsProvider).Id -ceq 'controld') 'original fallback for custom hosts'
    $script:settings.private_dns_specifier=$active.adguard
    $preferences=Join-Path $tmp 'automatic-setup.json'
    Write-AtomicJson $preferences ([pscustomobject]@{Schema=1;On=$true;DnsId='mullvad'})
    Initialize-AutomaticSetup $tmp
    Check ((Get-AutomaticDnsProvider).Id -ceq 'mullvad') 'saved legacy choice recognised'
    ExpectFailure {Invoke-AutomaticDns $scan $tmp} 'ended'
    Check (-not $script:AutomaticSetup -and $script:writes -eq 0) 'pause without altering a different resolver'
    $script:settings.private_dns_specifier='previous.example'
    $script:settings.private_dns_mode='off'
    $ops=New-ChangePlan $scan @() -DnsProviderId adguard
    $path=Invoke-ChangePlan $scan $ops $tmp
    $saved=Read-UndoJournal $path
    Check ($saved.Finished -and $script:writes -eq 2 -and $script:settings.private_dns_mode -ceq 'hostname') 'apply to mock'
    Invoke-UndoJournal $path
    Check ($script:writes -eq 4 -and $script:settings.private_dns_mode -ceq 'off' -and $script:settings.private_dns_specifier -ceq 'previous.example') 'undo in reverse'
    $saved.Operations[0].After.Value=$legacy
    $saved.Operations[1].After.PSObject.Properties.Remove('ExpectedDnsHost')
    $historic=Join-Path $tmp 'historical.json'
    Write-AtomicJson $historic $saved
    Check ((Read-UndoJournal $historic).Operations.Count -eq 2) 'historical journal is readable'
    $script:settings.private_dns_specifier=$legacy
    $script:settings.private_dns_mode='hostname'
    Invoke-UndoJournal $historic
    Check ($script:settings.private_dns_specifier -ceq 'previous.example' -and $script:settings.private_dns_mode -ceq 'off') 'restore from historical journal'
    $saved.Operations[0].After.Value='unreviewed.example'
    Write-AtomicJson $historic $saved
    ExpectFailure {Read-UndoJournal $historic} 'Unknown DNS provider'

    # If the old preset is still active, preserve the existing recorded off-only recovery.
    $script:AutomaticSetup=$true
    $script:settings.private_dns_specifier=$legacy
    $script:settings.private_dns_mode='hostname'
    $script:writes=0
    $recovery=Join-Path $tmp 'legacy'
    ExpectFailure {Invoke-AutomaticDns $scan $recovery} 'ended'
    Check (-not $script:AutomaticSetup -and $script:writes -eq 1) 'retired preset paused after one mock change'
    Check ($script:settings.private_dns_mode -ceq 'off' -and $script:settings.private_dns_specifier -ceq $legacy) 'only the matching old mode changed'
    $journal=@(Get-ChildItem -LiteralPath $recovery -Recurse -Filter changes.json)
    Check ($journal.Count -eq 1 -and (Read-UndoJournal $journal[0].FullName).Finished) 'legacy recovery has a record'
    ExpectFailure {Invoke-UndoJournal $journal[0].FullName} 'ended'
    Check ($script:writes -eq 1) 'Undo cannot reactivate a retired strict resolver'
    Write-AtomicJson $preferences ([pscustomobject]@{Schema=1;On=$false;DnsId='adguard'})
    Initialize-AutomaticSetup $tmp
    Check (-not $script:AutomaticSetup -and $script:AutomaticDnsId -ceq 'adguard') 'saved AdGuard and paused state survive'

    # Simulate a different provider taking over before a restore.
    foreach ($kind in 'paired','mode-only','historical') {
        $script:settings.private_dns_mode='off'
        $script:settings.private_dns_specifier=if ($kind -eq 'mode-only') {$active.adguard} else {'previous.example'}
        $ops=New-ChangePlan $scan @() -DnsProviderId adguard
        $path=Invoke-ChangePlan $scan $ops $tmp
        if ($kind -eq 'historical') {
            $record=Read-UndoJournal $path
            $record.Operations[0].After.Value=$legacy
            $record.Operations[1].After.PSObject.Properties.Remove('ExpectedDnsHost')
            Write-AtomicJson $path $record
        }
        $script:settings.private_dns_specifier=$active.dnsforge
        $script:writes=0
        ExpectFailure {Invoke-UndoJournal $path} 'changed after review'
        Check ($script:writes -eq 0 -and $script:settings.private_dns_mode -ceq 'hostname') "$kind leaves the new provider active"
    }

    # Simulate a provider change between the first recovery check and its write.
    $script:settings.private_dns_specifier=$legacy
    $script:modeReads=0
    $script:race=$true
    ExpectFailure {Stop-AutomaticStrictDns $scan $tmp $legacy} 'changed after review'
    $script:race=$false
    Check ($script:writes -eq 0 -and $script:settings.private_dns_specifier -ceq $active.adguard) 'stop automatic recovery on hostname drift'

    # Local mode changes only the mode. Keep the original hostname on both paths.
    $ops=New-LocalFilterDnsPlan $scan
    $script:settings.private_dns_specifier=$active.dnsforge
    ExpectFailure {Invoke-ChangePlan $scan $ops $tmp} 'changed after review'
    Check ($script:writes -eq 0) 'local mode stops after a hostname change'
    $ops=New-LocalFilterDnsPlan $scan
    $path=Invoke-ChangePlan $scan $ops $tmp
    $script:settings.private_dns_specifier=$active.adguard
    ExpectFailure {Invoke-UndoJournal $path} 'changed after review'
    Check ($script:writes -eq 1 -and $script:settings.private_dns_mode -ceq 'off') 'local mode Undo leaves a different host off'
    $script:settings.private_dns_specifier=$active.dnsforge
    Invoke-UndoJournal $path
    Check ($script:writes -eq 2 -and $script:settings.private_dns_mode -ceq 'hostname') 'retry local mode Undo with matching host'
    $script:settings.private_dns_mode='opportunistic'
    $ops=New-LocalFilterDnsPlan $scan
    $path=Invoke-ChangePlan $scan $ops $tmp
    Invoke-UndoJournal $path
    Check ($script:settings.private_dns_mode -ceq 'opportunistic') 'automatic Android mode still restorable'

    # An old strict setting must not be restored by a hostname-only Undo either.
    $script:settings.private_dns_mode='hostname'
    $script:settings.private_dns_specifier=$legacy
    $ops=New-ChangePlan $scan @() -DnsProviderId adguard
    Check ($ops.Count -eq 1 -and $ops[0].Name -ceq 'private_dns_specifier') 'strict host replacement'
    $path=Invoke-ChangePlan $scan $ops $tmp
    $script:writes=0
    ExpectFailure {Invoke-UndoJournal $path} 'ended'
    Check ($script:writes -eq 0 -and $script:settings.private_dns_specifier -ceq $active.adguard) 'no retired resolver reactivation via hostname'

    # Check missing and incorrect private files without reading the user's copies.
    $script:LauncherBundleRoot=$tmp
    foreach ($id in 'projectivy','firetv-settings') {
        $definition=Get-LauncherDefinition $id
        ExpectFailure {Get-PinnedApk $id $tmp} 'missing'
        $sample=Join-Path $tmp $definition.File
        [IO.File]::WriteAllText($sample,'fixture')
        ExpectFailure {Get-PinnedApk $id $tmp} 'size'
        $stream=[IO.File]::OpenWrite($sample)
        try {$stream.SetLength($definition.Bytes)} finally {$stream.Dispose()}
        ExpectFailure {Get-PinnedApk $id $tmp} 'checksum'
    }

    $script:CancelRequested=$true
    ExpectFailure {Set-SettingRecord ([pscustomobject]@{Name='private_dns_specifier';Exists=$true;Value=$active.adguard})} 'Stopped before'
    Check ($script:writes -eq 0) 'stop prevents a new DNS write'
} finally {
    [IO.Directory]::Delete($tmp,$true)
}
Write-Output "Passed $script:checks checks using local fixtures only."
