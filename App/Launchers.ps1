# App downloads are pinned to inspected developer APKs and their recorded SHA-256.
# No resident TV watcher is installed; returning-app checks run in the open PC app.
Set-StrictMode -Version 2.0
$script:LauncherBundleRoot=$PSScriptRoot
$script:ProjectivyConflict=$null
$script:ProjectivyApkObservation=$null
$script:ProjectivyHomeObservation=$null
$script:LauncherDefinitions=@(
    [pscustomobject]@{Id='firetv-settings';Label='Fire TV Settings shortcut 1.0.0';Package='org.firetvtidy.settings';Version='1.0.0';MinSdk=22;File='FireTV-Settings-1.0.0.apk';Bytes=16941;Sha256='f5ae68867352c05036531e2b2e3927538a092d55fc66f25b42c94fc90620f7ec';Url='bundled:FireTV-Settings-1.0.0.apk';Page='User-supplied APK; opens Amazon Settings'},
    [pscustomobject]@{Id='projectivy';Label='Projectivy 4.72 build 97 - your exact APK';Package='com.spocky.projengmenu';Version='4.72';MinSdk=23;Abis=@('arm64-v8a','armeabi-v7a','x86','x86_64');File='Projectivy.Launcher.v.4.72.b.97.minSDK23.apk';Bytes=11355888;Sha256='38e2f5f0e93511658328e61c52c5fe926b4feb96b50bfc62625db889cc157152';CertificateSha256='a40da80a59d170caa950cf15c18c454d47a39b26989d8b640ecd745ba71bf5dc';Url='bundled:Projectivy.Launcher.v.4.72.b.97.minSDK23.apk';Page='User-supplied APK; file and certificate hashes must match'},
    [pscustomobject]@{Id='homeonfire';Label='Home on Fire 1.5.2 (optional redirect)';Package='io.github.toolicious.homeonfire';Version='1.5.2';MinSdk=21;File='home-on-fire-1.5.2.apk';Bytes=195203;Sha256='87403c961264cc2e36e53cf571777ec20705eb87f46794cb0ac667135a98d9fe';Url='https://github.com/toolicious/home-on-fire/releases/download/v1.5.2/home-on-fire.apk';Page='https://github.com/toolicious/home-on-fire'},
    [pscustomobject]@{Id='personaldnsfilter';Label='personalDNSfilter 1.50.61.5 (optional local VPN)';Package='dnsfilter.android';Version='1.50.61.5';MinSdk=17;File='DNSFilter_1.50.61.5.apk';Bytes=640336;Sha256='9e77a65e8ef72b189cffeb7983dea15ece654ef5afbf8ae8790c56cbbce9392d';Url='https://github.com/IngoZenz/personaldnsfilter/releases/download/1.50.61.5/DNSFilter_1.50.61.5.apk';Page='https://github.com/IngoZenz/personaldnsfilter/releases/tag/1.50.61.5'}
)

function Get-LauncherDefinition([string]$Id) {
    $definition=@($script:LauncherDefinitions | Where-Object { $_.Id -ceq $Id })
    if ($definition.Count -ne 1) { throw 'Unknown launcher download.' }
    return $definition[0]
}

function Get-ProjectivyId($Identity) {
    if ($Identity.SDK -ge 23) { return 'projectivy' }
    throw 'Your supplied Projectivy APK requires Android API 23 or newer. This TV cannot use it; no alternative APK is substituted.'
}

function Get-ProjectivyAvailability($Identity) {
    $definition=Get-LauncherDefinition 'projectivy'
    if ($null -eq $Identity -or -not $Identity.PSObject.Properties['SDK']) {return [pscustomobject]@{Supported=$false;Reason='Connect your TV to check Projectivy compatibility.';MinSdk=$definition.MinSdk}}
    $supported=($Identity.SDK -ge $definition.MinSdk)
    $reason=if ($supported) {'Your supplied Projectivy APK supports this Android API level.'} else {'Your supplied Projectivy '+$definition.Version+' APK needs Android API '+$definition.MinSdk+' or newer. This TV reports API '+$Identity.SDK+'. Installation and Home on are unavailable for this file.'}
    return [pscustomobject]@{Supported=$supported;Reason=$reason;MinSdk=$definition.MinSdk}
}

function Assert-PinnedApk([string]$Path,[string]$Id) {
    $definition=Get-LauncherDefinition $Id
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw 'The selected APK is missing.' }
    $file=Get-Item -LiteralPath $Path
    if ($file.Length -ne $definition.Bytes) { throw 'The APK size does not match the reviewed APK. It will not be installed.' }
    $hash=(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($hash -cne $definition.Sha256) { throw 'The APK checksum does not match the reviewed APK. It will not be installed.' }
}

function Get-PinnedApk([string]$Id,[string]$CacheRoot) {
    if ($Id -ceq 'sendfiles') {return Get-SendFilesApk $CacheRoot}
    $definition=Get-LauncherDefinition $Id
    if ($Id -cin @('firetv-settings','projectivy')) {
        $bundled=Join-Path $script:LauncherBundleRoot $definition.File
        Assert-PinnedApk $bundled $Id
        Write-TidyLog ('Bundled '+$definition.Label+' size and SHA-256 match. No other APK or cached download is substituted.')
        return $bundled
    }
    $null=[IO.Directory]::CreateDirectory($CacheRoot)
    $destination=Join-Path $CacheRoot $definition.File
    if (Test-Path -LiteralPath $destination) {
        Assert-PinnedApk $destination $Id
        Write-TidyLog 'Reusing the checked APK already downloaded.'
        return $destination
    }
    $temporary=$destination+'.'+[Guid]::NewGuid().ToString('N')+'.part'
    $client=New-Object Net.WebClient
    try {
        [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Write-TidyLog "Downloading $($definition.Label) from its developer release..."
        Set-TidyProgress 'DownloadingApp' $Id
        $task=$client.DownloadFileTaskAsync([Uri]$definition.Url,$temporary)
        $watch=[Diagnostics.Stopwatch]::StartNew()
        while (-not $task.IsCompleted) {
            Update-TidyUI
            if ($script:CancelRequested -or $watch.Elapsed.TotalSeconds -gt 180) { $client.CancelAsync(); throw 'APK download cancelled or timed out. No TV change was made.' }
            [Threading.Thread]::Sleep(80)
        }
        # WebClient's task can emit a null result into PowerShell's output stream.
        # The function returns only the checked path, including on its first download.
        $null=$task.GetAwaiter().GetResult()
        Set-TidyProgress 'CheckingDownload' $Id
        Assert-PinnedApk $temporary $Id
        [IO.File]::Move($temporary,$destination)
        Write-TidyLog 'Release size and SHA-256 match. The APK has not been installed yet.'
        return $destination
    } finally {
        $client.Dispose()
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force }
    }
}

function Get-InstalledProjectivyApk($Identity,[string]$Folder) {
    Assert-ExpectedDeviceIdentity $Identity
    $meta=Get-LivePackageMetadata 'com.spocky.projengmenu'
    if (-not $meta.Installed) {throw 'Projectivy is no longer installed. Create a fresh install review.'}
    $reply=Invoke-TV 'pm path com.spocky.projengmenu' -AllowFailure
    $lines=@($reply.Out -split "`n" | ForEach-Object {$_.Trim()} | Where-Object {$_})
    if ($reply.Code -ne 0 -or $reply.Error -or $lines.Count -ne 1 -or $lines[0] -cnotmatch '^package:(/[A-Za-z0-9_./=+~\-]+\.apk)$') {throw 'The installed Projectivy APK path is unreadable or uses split APKs. No replacement was sent.'}
    $remote=$Matches[1]
    if ($remote -cmatch '/\.\.?(?:/|$)') {throw 'The Projectivy APK path contains a relative segment.'}
    $null=[IO.Directory]::CreateDirectory($Folder)
    $path=Join-Path $Folder ([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N')+'.apk')
    Assert-ExpectedDeviceIdentity $Identity;Assert-TidyWriteContinue
    try {
        $r=Invoke-Adb -AdbArguments @('-s',$script:Target,'pull',$remote,$path) -AllowFailure -TimeoutSeconds 90
        Assert-ExpectedDeviceIdentity $Identity
        if ($r.Code -ne 0 -or -not (Test-Path -LiteralPath $path -PathType Leaf) -or (Get-Item -LiteralPath $path).Length -lt 1024) {throw 'The installed Projectivy APK could not be read. No replacement was sent.'}
        $after=Get-LivePackageMetadata 'com.spocky.projengmenu'
        if (-not $after.Installed -or $after.Version -cne $meta.Version) {throw 'Projectivy changed during the APK read. Create a fresh review.'}
        $hash=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
        Assert-ExpectedDeviceIdentity $Identity
        $stable=Join-Path $Folder ('projectivy-'+$hash+'.apk')
        if (Test-Path -LiteralPath $stable -PathType Leaf) {
            if ((Get-FileHash -LiteralPath $stable -Algorithm SHA256).Hash.ToLowerInvariant() -cne $hash) {throw 'A saved Projectivy APK backup changed. No replacement was sent.'}
            Remove-Item -LiteralPath $path -Force
        } else {[IO.File]::Move($path,$stable)}
        $path=$stable
        return [pscustomobject]@{Path=$path;Sha256=$hash;Version=$after.Version;RemotePath=$remote;Hidden=$after.Hidden;HiddenRead=$after.HiddenRead;State=$after.State}
    } catch {if (Test-Path -LiteralPath $path) {Remove-Item -LiteralPath $path -Force};throw}
}

function Read-SuppliedProjectivyStatus($Identity,[string]$DataRoot) {
    Assert-ExpectedDeviceIdentity $Identity
    $definition=Get-LauncherDefinition 'projectivy'
    $actual=Get-InstalledProjectivyApk $Identity (Join-Path $DataRoot 'Projectivy-APK-backups')
    $script:ProjectivyApkObservation=[pscustomobject]@{Identity=$Identity;CheckedUtc=[DateTime]::UtcNow.ToString('o');ExpectedSha256=$definition.Sha256;InstalledSha256=$actual.Sha256;Exact=($actual.Sha256 -ceq $definition.Sha256);Version=$actual.Version;SourceFile=$definition.File}
    if (-not $script:ProjectivyApkObservation.Exact) {$script:ProjectivyHomeObservation=$null}
    Write-AtomicJson (Join-Path $DataRoot ('Diagnostics/Projectivy-'+$Identity.Id+'.json')) $script:ProjectivyApkObservation
    Write-TidyLog ('Projectivy APK verification: '+$(if ($script:ProjectivyApkObservation.Exact) {'EXACT supplied file'} else {'DIFFERENT file installed'})+' | installed SHA-256 '+$actual.Sha256+' | supplied SHA-256 '+$definition.Sha256)
    return $script:ProjectivyApkObservation
}
function Assert-SuppliedProjectivyInstalled($Identity,[string]$DataRoot) {
    $status=Read-SuppliedProjectivyStatus $Identity $DataRoot
    if (-not $status.Exact) {throw 'The installed Projectivy APK differs from your supplied file. Installation/Home setup is not complete. No other APK will be opened.'}
}

function New-ProjectivySigningException {
    $errorObject=New-Object InvalidOperationException('The installed Projectivy has a different signing key. Open Projectivy in Tidy to review replacing it with your supplied APK. Replacing it deletes its saved layout and settings; the existing app has been kept.')
    $errorObject.Data['ProjectivySigningConflict']=$true
    return $errorObject
}
function Test-KnownProjectivySigningConflict($Identity,[string]$BeforeHash,[string]$ReceiptRoot) {
    # Reuse Android's actual refusal, tied to both exact APKs, TV and firmware.
    # Older Tidy receipts already contain these fields, so the reported failure is not retried.
    $folder=Join-Path $ReceiptRoot $Identity.Id.Substring(0,16)
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) {return $false}
    $expected=(Get-LauncherDefinition 'projectivy').Sha256
    foreach ($file in @(Get-ChildItem -LiteralPath $folder -Filter *.json -File | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 256)) {
        if ($file.Length -gt 262144) {continue}
        try {
            $r=Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($r.Schema -eq 1 -and $r.Kind -ceq 'NewAppInstall' -and $r.Package -ceq 'com.spocky.projengmenu' -and $r.Identity.Id -ceq $Identity.Id -and $r.Identity.Fingerprint -ceq $Identity.Fingerprint -and $r.BeforeSha256 -ceq $BeforeHash -and $r.Sha256 -ceq $expected -and $r.ReplacedExisting -eq $true -and $r.Error -match '(?i)(ProjectivySigningConflict|UPDATE_INCOMPATIBLE|signatures do not match|signature because it differs|different signing key)') {return $true}
        } catch { }
    }
    return $false
}

function Assert-ProjectivyReplacementReady($Identity) {
    Assert-ExpectedDeviceIdentity $Identity;Assert-TidyWriteContinue
    if ($Identity.SDK -lt 23 -or $Identity.Manufacturer -inotmatch '^Amazon$' -or $Identity.Model -cnotmatch '^AFT[A-Za-z0-9_.-]+$') {throw 'Projectivy replacement requires an identified, compatible Fire TV.'}
    $meta=Get-LivePackageMetadata 'com.spocky.projengmenu'
    if (-not $meta.Installed -or -not $meta.DetailsRead -or $meta.Flags -match '\b(SYSTEM|UPDATED_SYSTEM_APP)\b' -or -not $meta.HiddenRead -or $meta.State -notin @(0,1,2,3,4)) {throw 'Projectivy must be a readable user-installed app for replacement. No app was removed.'}
    $users=Invoke-TV 'pm list users' -AllowFailure
    $lines=@($users.Out -split "`r?`n" | ForEach-Object {$_.Trim()} | Where-Object {$_ -and $_ -cne 'Users:'})
    if ($users.Code -ne 0 -or $users.Error -or $lines.Count -ne 1 -or $lines[0] -cnotmatch '^UserInfo\{0:[^{}]+\}(?:\s+running)?$') {throw 'Replacement is limited to a TV with one Android user (user 0). No app was removed.'}
    Set-TidyProgress 'CheckingHome'
    $amazon=Get-LivePackageMetadata 'com.amazon.tv.launcher'
    if (-not $amazon.Installed -or -not $amazon.HiddenRead -or $amazon.Hidden -or $amazon.State -notin @(0,1) -or ($amazon.SuspendedRead -and $amazon.Suspended)) {throw 'Amazon Home must be available before replacing Projectivy. No app was removed.'}
    $amazonHomeRoute=Invoke-TV 'cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME com.amazon.tv.launcher' -AllowFailure
    $components=@($amazonHomeRoute.Out -split "`r?`n" | ForEach-Object {$_.Trim()} | Where-Object {$_ -cmatch '^com\.amazon\.tv\.launcher/[A-Za-z0-9_.$]+$'})
    if ($amazonHomeRoute.Code -ne 0 -or $amazonHomeRoute.Error -or $components.Count -ne 1) {throw 'Amazon Home could not be resolved. No app was removed.'}
    Assert-ExpectedDeviceIdentity $Identity
    return $components[0]
}

function New-ProjectivyReplacementPlan($Scan,[string]$DataRoot) {
    $amazonHomeRoute=Assert-ProjectivyReplacementReady $Scan.Identity
    $apk=Get-PinnedApk 'projectivy' (Join-Path $DataRoot 'Downloads')
    Set-TidyProgress 'SavingProjectivy'
    $before=Get-InstalledProjectivyApk $Scan.Identity (Join-Path $DataRoot 'Projectivy-APK-backups')
    if ($before.Sha256 -ceq (Get-LauncherDefinition 'projectivy').Sha256) {throw 'Your exact Projectivy APK is already installed. No reset is needed.'}
    if (-not (Test-KnownProjectivySigningConflict $Scan.Identity $before.Sha256 (Join-Path $DataRoot 'Install-receipts'))) {throw 'No matching Android signing refusal was found for this installed APK. Use Projectivy to check a normal update first.'}
    $off=@(New-ProjectivyHomePlan -Off)
    return [pscustomobject]@{Identity=$Scan.Identity;Apk=$apk;Before=$before;AmazonHome=$amazonHomeRoute;HomeOff=$off}
}

function Invoke-SuppliedProjectivyReplacement($Scan,$Plan,[string]$DataRoot,[string]$BackupRoot,[switch]$ConfirmDataLoss) {
    if (-not $ConfirmDataLoss) {throw 'Replacing Projectivy requires the Replace & reset confirmation. Nothing was removed.'}
    if ($Scan.Identity.Id -cne $Plan.Identity.Id -or $Scan.Identity.Fingerprint -cne $Plan.Identity.Fingerprint) {throw 'The replacement review belongs to another TV.'}
    $definition=Get-LauncherDefinition 'projectivy';Assert-PinnedApk $Plan.Apk 'projectivy'
    if (-not (Test-Path -LiteralPath $Plan.Before.Path -PathType Leaf) -or (Get-FileHash -LiteralPath $Plan.Before.Path -Algorithm SHA256).Hash.ToLowerInvariant() -cne $Plan.Before.Sha256) {throw 'The saved original APK changed. Nothing was removed.'}
    $amazonHomeRoute=Assert-ProjectivyReplacementReady $Plan.Identity
    $current=Get-InstalledProjectivyApk $Plan.Identity (Join-Path $DataRoot 'Projectivy-APK-backups')
    if ($amazonHomeRoute -cne $Plan.AmazonHome -or $current.Sha256 -cne $Plan.Before.Sha256 -or $current.State -ne $Plan.Before.State -or $current.Hidden -ne $Plan.Before.Hidden) {throw 'Projectivy or Amazon Home changed after review. Nothing was removed.'}
    $freshOff=@(New-ProjectivyHomePlan -Off)
    if (($freshOff | ConvertTo-Json -Depth 10 -Compress) -cne ($Plan.HomeOff | ConvertTo-Json -Depth 10 -Compress)) {throw 'The Home service changed after review. Nothing was removed.'}
    $receiptRoot=Join-Path $DataRoot 'Install-receipts'
    if (-not (Test-KnownProjectivySigningConflict $Plan.Identity $current.Sha256 $receiptRoot)) {throw 'The reviewed signing refusal no longer matches. Nothing was removed.'}
    $path=Join-Path (Join-Path $DataRoot 'Projectivy-replacements') ([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N')+'.json')
    $record=[pscustomobject]@{Schema=1;Kind='ProjectivyReplacement';Identity=$Plan.Identity;CreatedUtc=[DateTime]::UtcNow.ToString('o');BeforeApk=$current.Path;BeforeSha256=$current.Sha256;SuppliedSha256=$definition.Sha256;Status='Prepared';HomeRecord='';InstallRecord='';Error='';DataLossAccepted=$true;SettingsBackup=$false}
    Write-AtomicJson $path $record;Write-TidyLog ('Projectivy replacement record: '+$path)
    try {
        if ($freshOff.Count) {
            $record.HomeRecord=Invoke-MaintenancePlan $Scan $freshOff $BackupRoot;Write-AtomicJson $path $record
            $saved=Read-MaintenanceRecord $record.HomeRecord
            if (@($saved.Operations | Where-Object Status -CNE 'Done').Count) {throw 'Turning off Projectivy Home was not verified. Nothing was removed.'}
        }
        Assert-ExpectedDeviceIdentity $Plan.Identity;Assert-TidyWriteContinue
        $open=Invoke-TV ('am start -W -n '+$amazonHomeRoute) -AllowFailure
        if ($open.Code -ne 0 -or ($open.Out+' '+$open.Error) -match '(?i)(Error:|Exception|unable to resolve)') {throw 'Amazon Home did not open. Nothing was removed.'}
        # Recheck the exact backed-up app immediately before the destructive step.
        $null=Assert-ProjectivyReplacementReady $Plan.Identity
        $last=Get-InstalledProjectivyApk $Plan.Identity (Join-Path $DataRoot 'Projectivy-APK-backups')
        if ($last.Sha256 -cne $Plan.Before.Sha256 -or @(New-ProjectivyHomePlan -Off).Count) {throw 'Projectivy changed or its Home service returned. Nothing was removed.'}
        Assert-PinnedApk $Plan.Apk 'projectivy';Assert-ExpectedDeviceIdentity $Plan.Identity;Assert-TidyWriteContinue
        Set-TidyProgress 'RemovingProjectivy';$record.Status='UninstallAttempting';Write-AtomicJson $path $record
        $r=Invoke-Adb -AdbArguments @('-s',$script:Target,'uninstall','com.spocky.projengmenu') -TimeoutSeconds 90 -AllowFailure
        if ($r.Code -ne 0 -or $r.Out -cnotmatch '(?m)^Success\s*$') {throw ('Projectivy removal was not confirmed. '+$r.Out+' '+$r.Error)}
        Assert-ExpectedDeviceIdentity $Plan.Identity
        $details=ConvertFrom-PackageDump (Invoke-TV 'dumpsys package' -TimeoutSeconds 90).Out
        if (-not $details.ContainsKey('android') -or -not $details['android'].Installed -or $details.ContainsKey('com.spocky.projengmenu')) {throw 'Projectivy removal could not be verified. No new install was sent.'}
        $record.Status='Removed';Write-AtomicJson $path $record;Assert-TidyWriteContinue
        Set-TidyProgress 'InstallingApp' 'projectivy';$record.Status='InstallAttempting';Write-AtomicJson $path $record
        $record.InstallRecord=Install-KnownLauncher $Scan 'projectivy' $Plan.Apk $receiptRoot
        $actual=Get-InstalledProjectivyApk $Plan.Identity (Join-Path $DataRoot 'Projectivy-APK-backups')
        if ($actual.Sha256 -cne $definition.Sha256) {throw 'The exact supplied Projectivy install was not verified.'}
        $record.Status='Installed';Write-AtomicJson $path $record;$script:ProjectivyConflict=$null
        Write-TidyLog 'Your exact supplied Projectivy APK is installed. Its old layout/settings were removed. Configure its Home and boot choices again; the original APK copy cannot restore those settings.'
        return $path
    } catch {
        $failure=$_;$record.Error=$failure.Exception.Message;$record.Status='Stopped / not confirmed'
        try {Write-AtomicJson $path $record} catch {Write-TidyLog ('The replacement result could not be saved: '+$_.Exception.Message)}
        try {Suspend-AutomaticSetup 'Projectivy replacement stopped. Amazon Home was checked before removal; read Activity before resuming.'} catch {Write-TidyLog ('Apps & DNS is paused in this session, but its saved preference could not be updated: '+$_.Exception.Message)}
        throw $failure
    } finally {$script:LastChange=[DateTime]::UtcNow}
}

function Install-KnownLauncher {
    param($Scan,[string]$Id,[string]$ApkPath,[string]$ReceiptRoot,[switch]$SkipExisting,[switch]$ReplaceSuppliedProjectivy,[string]$ExpectedInstalledSha256='',[string]$BeforeApkPath='',[switch]$RestoreSuppliedProjectivy)
    $definition=Get-LauncherDefinition $Id
    if ($ReplaceSuppliedProjectivy -and ($Id -cne 'projectivy' -or $SkipExisting -or $ExpectedInstalledSha256 -cnotmatch '^[a-f0-9]{64}$' -or -not $BeforeApkPath)) {throw 'Only the exact supplied Projectivy APK can use the reviewed replacement action.'}
    if ($RestoreSuppliedProjectivy -and -not $ReplaceSuppliedProjectivy) {throw 'Restoring an off app during replacement is limited to the exact supplied Projectivy APK.'}
    if ($script:CancelRequested) { throw 'Installation cancelled before any device change.' }
    Assert-PinnedApk $ApkPath $Id
    Assert-DeviceReady
    $identity=Get-DeviceIdentity
    if ($identity.Id -ne $Scan.Identity.Id -or $identity.Fingerprint -ne $Scan.Identity.Fingerprint) { throw 'The TV changed since the install review. Scan again.' }
    if ($identity.SDK -lt $definition.MinSdk) { throw "This reviewed app release needs Android API $($definition.MinSdk) or newer. No install was sent." }
    if ($Id -eq 'homeonfire' -and $identity.SDK -notin @(28,29,30)) { throw 'This Home on Fire setup targets documented Fire OS 7/8 builds only.' }
    $installed=ConvertFrom-PackageList (Invoke-TV 'pm list packages --user 0').Out
    # A hidden installed app can be absent from pm list packages. Only the separately reviewed supplied-APK action permits a visible Projectivy replacement.
    $details=ConvertFrom-PackageDump (Invoke-TV 'dumpsys package' -TimeoutSeconds 90).Out
    if (-not $details.ContainsKey('android') -or -not $details['android'].Installed) { throw 'The installed app records could not be read. No installation was sent.' }
    $isUpdate=$false;$beforeApk=$null
    $wasInstalled=($installed.ContainsKey($definition.Package) -or ($details.ContainsKey($definition.Package) -and $details[$definition.Package].Installed))
    if ($wasInstalled) {
        if ($ReplaceSuppliedProjectivy) {
            if (-not (Test-Path -LiteralPath $BeforeApkPath -PathType Leaf) -or (Get-FileHash -LiteralPath $BeforeApkPath -Algorithm SHA256).Hash.ToLowerInvariant() -cne $ExpectedInstalledSha256) {throw 'The original Projectivy APK backup is missing or changed. No replacement was sent.'}
            $beforeApk=Get-InstalledProjectivyApk $identity (Join-Path $ReceiptRoot 'APK-checks')
            if ($beforeApk.Sha256 -cne $ExpectedInstalledSha256 -or -not $beforeApk.HiddenRead -or $beforeApk.State -notin @(0,1,2,3,4) -or ((-not $RestoreSuppliedProjectivy) -and ($beforeApk.Hidden -or $beforeApk.State -notin @(0,1)))) {throw 'Projectivy changed after review or its original state does not allow this replacement.'}
            if ($beforeApk.Sha256 -ceq $definition.Sha256) {Write-TidyLog 'The exact supplied Projectivy APK is already installed. No install was sent.';return ''}
            Set-TidyProgress 'CheckingSignature'
            if (Test-KnownProjectivySigningConflict $identity $beforeApk.Sha256 $ReceiptRoot) {throw (New-ProjectivySigningException)}
            $isUpdate=$true
        } elseif ($SkipExisting) {
            if ($Id -ceq 'projectivy') {
                $present=Get-InstalledProjectivyApk $identity (Join-Path $ReceiptRoot 'APK-checks')
                if ($present.Sha256 -cne $definition.Sha256) {throw 'A different Projectivy APK appeared during installation. No success is claimed. Read the TV again to review replacement.'}
            }
            Write-TidyLog ($definition.Label+': already installed; no replacement sent.');return ''
        }
        else {throw 'This app is already installed, possibly hidden. Apps & DNS checks the exact supplied Projectivy file. Other existing apps are never replaced.'}
    } elseif ($ReplaceSuppliedProjectivy) {throw 'Projectivy disappeared after review. Read a fresh install review.'}
    if ($definition.PSObject.Properties['Abis'] -and @($definition.Abis).Count) {
        $abis=@(Get-TVSupportedAbis $identity)
        if (-not @($abis | Where-Object {$_ -cin $definition.Abis}).Count) {throw 'The reviewed APK does not match this TV app architecture. No install was sent.'}
    }
    $stamp=[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')+'-'+[Guid]::NewGuid().ToString('N').Substring(0,8)
    $path=Join-Path (Join-Path $ReceiptRoot $identity.Id.Substring(0,16)) ($stamp+'.json')
    $receipt=[pscustomobject]@{Schema=1;Kind='NewAppInstall';CreatedUtc=[DateTime]::UtcNow.ToString('o');Identity=$identity;Package=$definition.Package;Version=$definition.Version;Sha256=$definition.Sha256;Source=$definition.Url;Status='Attempting';Error='';ReplacedExisting=$isUpdate;BeforeApk=$BeforeApkPath;BeforeSha256=$ExpectedInstalledSha256;BeforeEnabledState=$(if ($null -ne $beforeApk) {$beforeApk.State} else {$null});BeforeHidden=$(if ($null -ne $beforeApk) {$beforeApk.Hidden} else {$null});VerifiedApk='';Removal='Optional manual removal through the TV app settings. Removing an app deletes its saved data. This receipt is not an APK/data backup.'}
    Write-AtomicJson $path $receipt
    try {
        if ($script:CancelRequested) { throw 'Installation cancelled before sending the install command.' }
        Assert-ExpectedDeviceIdentity $identity
        Assert-TidyWriteContinue
        Set-TidyProgress 'InstallingApp' $Id
        $arguments=@('-s',$script:Target,'install');if ($isUpdate) {$arguments+=@('-r')};$arguments+=@('--user','0',$ApkPath)
        $result=Invoke-Adb -AdbArguments $arguments -TimeoutSeconds 180 -AllowFailure
        if ($result.Code -ne 0 -or $result.Out -notmatch '(?m)^Success\s*$') {
            if ($Id -ceq 'projectivy' -and $isUpdate -and ($result.Out+' '+$result.Error) -match '(?i)(UPDATE_INCOMPATIBLE|signatures do not match|inconsistent certificates|signature mismatch)') {throw (New-ProjectivySigningException)}
            throw "Fire OS did not report a successful install. $($result.Out) $($result.Error)"
        }
        Set-TidyProgress 'VerifyingInstall' $Id
        $meta=Get-LivePackageMetadata $definition.Package
        Assert-ExpectedDeviceIdentity $identity
        if (-not $meta.Installed -or $meta.Version -cne $definition.Version) { throw 'The expected package/version could not be verified after install.' }
        if ($Id -ceq 'projectivy') {
            $actual=Get-InstalledProjectivyApk $identity (Join-Path $ReceiptRoot 'APK-checks');$receipt.VerifiedApk=$actual.Path
            if ($actual.Sha256 -cne $definition.Sha256) {throw 'The installed Projectivy APK does not match your supplied file. This attempt stays unconfirmed; no other APK was substituted.'}
        }
        $receipt.Status='Installed'; Write-AtomicJson $path $receipt
    } catch {
        $receipt.Status=if ($_.Exception.Data['ProjectivySigningConflict']) {'Refused'} else {'Unconfirmed'}; $receipt.Error=$_.Exception.Message
        Write-AtomicJson $path $receipt
        throw
    }
    Write-TidyLog "Installed and found $($definition.Label). Tidy did not change accessibility or VPN settings."
    if ($Id -ceq 'firetv-settings') {Write-TidyLog 'The Fire TV Settings tile is installed. Its Settings route still needs testing. It appears in Projectivy TV apps or All apps; Projectivy controls row visibility and favourites.'}
    return $path
}

function Invoke-ProjectivyTrial {
    param($Scan,[string]$ApkPath='',[string]$ReceiptRoot='')
    Assert-DeviceReady
    $identity=Get-DeviceIdentity
    if ($identity.Id -ne $Scan.Identity.Id -or $identity.Fingerprint -ne $Scan.Identity.Fingerprint) { throw 'The TV changed since the Projectivy review. Scan again.' }
    if ($script:CancelRequested) { throw 'Projectivy trial cancelled before opening or installing anything.' }
    $receipt=''
    if ($ApkPath) {
        $id=Get-ProjectivyId $identity
        $receipt=Install-KnownLauncher $Scan $id $ApkPath $ReceiptRoot
        if ($script:CancelRequested) { throw 'Projectivy was installed and its receipt was saved. Opening was cancelled; use Try installed Projectivy later.' }
    }
    # Recheck after a potentially long installation before sending the open request.
    $after=Get-DeviceIdentity
    if ($after.Id -ne $identity.Id -or $after.Fingerprint -ne $identity.Fingerprint) { throw 'The TV changed before Projectivy could be opened. Reconnect and scan the intended TV.' }
    try { Open-KnownHomeApp 'com.spocky.projengmenu' }
    catch {
        if ($receipt) { throw "Projectivy was installed and its receipt was saved, but it could not be opened. Use Try installed Projectivy to retry. $($_.Exception.Message)" }
        throw
    }
    Write-TidyLog 'Projectivy trial: check the TV for first-run prompts. Start with a static background and a few app rows. Home returns to Amazon while no redirect is active.'
    return [pscustomobject]@{Package='com.spocky.projengmenu';NewInstall=[bool]$receipt;Receipt=$receipt;OpenRequested=$true}
}

function Open-KnownHomeApp([string]$Package) {
    $allowed=@('com.spocky.projengmenu','io.github.toolicious.homeonfire','me.efesser.flauncher','com.gathin.tvhome','com.ansub.tvhome','com.amazon.tv.launcher','dnsfilter.android')
    if ($Package -notin $allowed) { throw 'Unknown home-screen target.' }
    Assert-DeviceReady
    $meta=Get-LivePackageMetadata $Package
    if (-not $meta.HiddenRead) { throw 'The app visibility could not be read. Scan again before opening it.' }
    if ($meta.Hidden) { throw 'This app is hidden. Restore its earlier cleanup record before opening it. The installer will not replace it.' }
    if ($meta.State -notin @(0,1)) { throw 'This app is disabled. Restore the earlier cleanup record before opening it.' }
    if ($Package -eq 'com.amazon.tv.launcher') {
        $result=Invoke-TV 'input keyevent KEYCODE_HOME' -AllowFailure
        Write-TidyLog 'Sent Home. If a redirect is active, use its Amazon-home escape or switch it off to reach Amazon Home.'
    } else {
        $component=if ($Package -ceq 'com.spocky.projengmenu') {'com.spocky.projengmenu/com.spocky.projengmenu.ui.home.MainActivity'} else {''}
        foreach ($category in @('LEANBACK_LAUNCHER','LAUNCHER','HOME')) {
            if ($component) {break}
            $answer=(Invoke-TV "cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.$category $Package" -AllowFailure).Out
            foreach ($line in ($answer -split "`n")) {
                if ($line.Trim() -match '\A([A-Za-z0-9_.]+)/([A-Za-z0-9_.$]+)\z' -and $Matches[1] -ceq $Package) { $component=$line.Trim() }
            }
            if ($component) { break }
        }
        if ($component) { $result=Invoke-TV "am start -n $component -a android.intent.action.MAIN" -AllowFailure }
        elseif ($Package -eq 'com.spocky.projengmenu') { $result=Invoke-TV 'am start -n com.spocky.projengmenu/com.spocky.projengmenu.ui.home.MainActivity' -AllowFailure }
        elseif ($Package -eq 'dnsfilter.android') { $result=Invoke-TV 'am start -n dnsfilter.android/.DNSProxyActivity' -AllowFailure }
        elseif ($Package -in @('com.gathin.tvhome','com.ansub.tvhome','io.github.toolicious.homeonfire')) { $result=Invoke-TV "am start -n $Package/.MainActivity" -AllowFailure }
        else { $result=Invoke-TV "monkey -p $Package -c android.intent.category.LEANBACK_LAUNCHER 1" -AllowFailure }
        if ($result.Code -ne 0 -or ($result.Out+' '+$result.Error) -match '(?i)(Error:|Error\s+type\s+\d+\b|Exception|unable to resolve|does not exist|No activities found|monkey aborted)') { throw "Could not open the selected app. $($result.Out) $($result.Error)" }
        Write-TidyLog "Open request sent for $Package. Confirm the screen on the TV. This does not change the default Home app."
    }
}

function Get-LauncherCompatibility($Identity) {
    switch ($Identity.SDK) {
        28 { return 'Fire OS 7 / Android 9: Home on Fire documents support on particular builds. Home can have a delay of up to about five seconds. A spare-button mapping may avoid it. Your exact build still needs checking.' }
        {$_ -in @(29,30)} { return 'Fire OS 8 / Android 10 or 11: Home on Fire documents support on particular builds. Amazon Home remains installed and may flash briefly. Try the launcher alone before adding its optional redirect service.' }
        22 { return 'Fire OS 5 / Android 5.1: the supplied Projectivy APK needs API 23+. Projectivy installation and Home on are unavailable for this file. Home off can remove an existing Projectivy redirect.' }
        25 { return 'Fire OS 6 / Android 7.1: try a launcher as an app. Home on Fire does not document support for Fire OS 6 or older, so its installer/toggle setup is blocked here.' }
        default { return 'This newer Android-based Fire TV needs its own compatibility check. Launcher-only testing is available; Home on Fire setup is not offered automatically on this API level.' }
    }
}

function ConvertFrom-AppMemory([string]$Text) {
    if ($Text -match '(?i)(No process found|No process|not running)') { return [pscustomobject]@{State='Not running';PssKB=$null} }
    $hits=[regex]::Matches($Text,'(?m)^\s*TOTAL PSS:\s*(\d+)\b')
    if ($hits.Count -eq 0) { $hits=[regex]::Matches($Text,'(?m)^\s*TOTAL\s+(\d+)\b') }
    if ($hits.Count -eq 0) { return [pscustomobject]@{State='Not reported';PssKB=$null} }
    $sum=[long]0
    foreach ($hit in $hits) { $sum+=[long]$hit.Groups[1].Value }
    return [pscustomobject]@{State='Reported';PssKB=$sum}
}

function Get-AppCpuPercent([string]$Text,[string]$Package) {
    Assert-PackageName $Package
    $pattern='(?m)^\s*([0-9]+(?:\.[0-9]+)?)%\s+\d+/'+[regex]::Escape($Package)+'(?=[:\s])'
    $hits=[regex]::Matches($Text,$pattern)
    if ($hits.Count -eq 0) { return $null }
    $sum=[double]0
    foreach ($hit in $hits) { $sum+=[double]::Parse($hit.Groups[1].Value,[Globalization.CultureInfo]::InvariantCulture) }
    return [Math]::Round($sum,2)
}

function Get-PerformanceSample([string]$Label) {
    Assert-DeviceReady
    $identity=Get-DeviceIdentity
    $installed=ConvertFrom-PackageList (Invoke-TV 'pm list packages --user 0').Out
    $cpuResult=Invoke-TV 'dumpsys cpuinfo' -AllowFailure
    $memory=(Invoke-TV 'cat /proc/meminfo' -AllowFailure).Out
    $storage=Get-DataStorage
    $apps=@()
    foreach ($package in @('com.amazon.tv.launcher','com.spocky.projengmenu','io.github.toolicious.homeonfire','me.efesser.flauncher','com.gathin.tvhome','com.ansub.tvhome','com.wolf.minilm','dnsfilter.android')) {
        if (-not $installed.ContainsKey($package)) { continue }
        Update-TidyUI
        if ($script:CancelRequested) { throw 'Sample cancelled. No TV settings changed.' }
        $response=Invoke-TV "dumpsys meminfo $package" -AllowFailure
        $parsed=if ($response.Code -eq 0) { ConvertFrom-AppMemory $response.Out } else { [pscustomobject]@{State='Not reported';PssKB=$null} }
        $cpu=if ($cpuResult.Code -eq 0) { Get-AppCpuPercent $cpuResult.Out $package } else { $null }
        $apps+=[pscustomobject]@{Package=$package;State=$parsed.State;PssKB=$parsed.PssKB;CpuPercent=$cpu}
    }
    $after=Get-DeviceIdentity
    if ($after.Id -ne $identity.Id -or $after.Fingerprint -ne $identity.Fingerprint) { throw 'The device changed during the sample.' }
    [pscustomobject]@{Schema=1;Identity=$identity;Label=$Label;TimeUtc=[DateTime]::UtcNow.ToString('o');Apps=$apps;Memory=$memory;Storage=$storage;CpuRaw=$cpuResult.Out;Note='One requested diagnostic sample. PSS is proportional RAM use, not install size or a speed score. CPU is the system-reported sampling interval. Missing entries are unknown, not zero. No continuous polling runs.'}
}

function Format-PerformanceSample($Sample) {
    $lines=New-Object 'System.Collections.Generic.List[string]'
    $lines.Add("$($Sample.Label) | $($Sample.Identity.Model) | $($Sample.Identity.Build) | $($Sample.TimeUtc)")
    $lines.Add('');$lines.Add("App/package`tRAM (PSS MB)`tCPU %`tState")
    foreach ($app in $Sample.Apps) {
        $pss=if ($null -eq $app.PssKB) {'unknown'} else {[Math]::Round($app.PssKB/1024.0,1).ToString()}
        $cpu=if ($null -eq $app.CpuPercent) {'unknown'} else {$app.CpuPercent.ToString()}
        $lines.Add("$($app.Package)`t$pss`t$cpu`t$($app.State)")
    }
    $lines.Add('');$lines.Add($Sample.Note);$lines.Add('');$lines.Add($Sample.Memory);$lines.Add('');$lines.Add($Sample.Storage)
    return $lines -join "`r`n"
}

function Compare-PerformanceSamples($Baseline,$Current) {
    if ($Baseline.Identity.Id -ne $Current.Identity.Id -or $Baseline.Identity.Fingerprint -ne $Current.Identity.Fingerprint) { throw 'These samples belong to a different device or firmware.' }
    $lines=New-Object 'System.Collections.Generic.List[string]'
    $lines.Add("Baseline: $($Baseline.Label) | $($Baseline.TimeUtc)")
    $lines.Add("Current: $($Current.Label) | $($Current.TimeUtc)")
    $lines.Add('Positive RAM difference means the current sample uses more proportional RAM.');$lines.Add('')
    foreach ($before in $Baseline.Apps) {
        $after=@($Current.Apps | Where-Object {$_.Package -ceq $before.Package})
        if ($after.Count -ne 1 -or $null -eq $before.PssKB -or $null -eq $after[0].PssKB) { $lines.Add("$($before.Package): no comparable RAM reading");continue }
        $delta=[Math]::Round(($after[0].PssKB-$before.PssKB)/1024.0,1)
        $lines.Add("$($before.Package): $delta MB RAM difference")
    }
    foreach ($after in $Current.Apps) {
        if (@($Baseline.Apps | Where-Object {$_.Package -ceq $after.Package}).Count -eq 0) {
            $value=if ($null -eq $after.PssKB) {'unknown'} else {([Math]::Round($after.PssKB/1024.0,1)).ToString()+' MB'}
            $lines.Add("$($after.Package): current RAM $value; absent from the baseline, so no RAM difference is calculated")
        }
    }
    $lines.Add('');$lines.Add('A single memory or CPU difference does not prove a speed improvement. Compare the same idle/playback conditions and repeat only if the result is unclear. The diagnostic queries briefly use device resources while this sample is collected.')
    return $lines -join "`r`n"
}

function Get-RecordVerification([string]$Path) {
    if ([IO.Path]::GetFileName($Path) -eq 'setup.json') {return Get-AutoSetupVerification $Path}
    if ([IO.Path]::GetFileName($Path) -eq 'maintenance.json') {return Get-MaintenanceVerification $Path}
    $record=Read-UndoJournal $Path
    Assert-DeviceReady
    $identity=Get-DeviceIdentity
    if ($identity.Id -ne $record.Identity.Id) { throw 'This record belongs to a different TV.' }
    $lines=New-Object 'System.Collections.Generic.List[string]'
    $lines.Add("Read-only check: $($record.Identity.Model) | record $($record.CreatedUtc)")
    if ($identity.Fingerprint -ne $record.Identity.Fingerprint) { $lines.Add('Firmware changed since this record. These are state comparisons only; they are not advice to reapply old changes. Automatic Undo remains blocked across firmware changes.') }
    $installed=ConvertFrom-PackageList (Invoke-TV 'pm list packages --user 0').Out
    foreach ($op in $record.Operations) {
        if ($script:CancelRequested) {$lines.Add('Check stopped. Remaining changes were not inspected.');break}
        if ($op.Status -in @('Pending','Refused','Skipped') -or $op.UndoStatus -eq 'Restored') { continue }
        Assert-ExpectedDeviceIdentity $identity
        if ($op.Kind -ceq 'ExperimentalPackage') {
            $current=Get-LivePackageMetadata $op.Name
            $match=($current.State -eq $op.After -and $current.HiddenRead -and -not $current.Hidden -and $current.Version -ceq $op.Version -and -not ($current.SuspendedRead -and $current.Suspended))
        }
        elseif ($op.Kind -eq 'Package') {
            if (-not $installed.ContainsKey($op.Name)) { Assert-ExpectedDeviceIdentity $identity;$lines.Add("$($op.Label): no longer installed for user 0");continue }
            $match=(Get-LivePackageState $op.Name) -eq $op.After
        }
        elseif ($op.Kind -eq 'HiddenPackage') {
            # pm list packages can omit a hidden app; read its actual user 0 record instead.
            $current=Get-LivePackageMetadata $op.Name
            $match=($current.HiddenRead -and $current.Hidden -eq $op.After -and $current.State -eq $op.EnabledBefore)
        }
        elseif ($op.Kind -eq 'Permission') { $match=(Get-HomeOnFirePermission -AbsentIsDenied) -eq $op.After }
        else {
            $current=Get-SettingRecord $op.Name
            $match=($current.Exists -eq $op.After.Exists -and $current.Value -ceq $op.After.Value)
        }
        Assert-ExpectedDeviceIdentity $identity
        $status=if ($match) {'Matches requested state'} else {'Different now; may have returned after restart or changed elsewhere'}
        $lines.Add("$($op.Label): $status")
    }
    Assert-ExpectedDeviceIdentity $identity
    $lines.Add('No change was reapplied. Read the current app states before deciding what to do next.')
    return $lines -join "`r`n"
}


# Optional, pinned PC screen control. Device settings and display size stay alone.
function Get-ScrcpyRelease([string]$Architecture='') {
    if (-not $Architecture) {
        $native=if ($env:PROCESSOR_ARCHITEW6432) {$env:PROCESSOR_ARCHITEW6432} else {$env:PROCESSOR_ARCHITECTURE}
        $Architecture=switch ($native) {'ARM64' {'winarm64'} 'AMD64' {'win64'} 'x86' {'win32'} default {throw 'This PC architecture has no reviewed scrcpy download.'}}
    }
    $size=0;$hash=''
    switch ($Architecture) {
        'win64' {$size=11264634;$hash='b12a2c4ee8be317422451fc7dcf8ee20a71b5ea7ef9ad73ddd825a25316227a5'}
        'win32' {$size=10133753;$hash='0cb65ebf1bce892fa4d1502d699af0c7a1a7f24d7febcb9ef72894e3f23fc2ad'}
        'winarm64' {$size=9825739;$hash='16c3fc2068df64946f670e3504b4752073ebae47a416a45b46e79a5ab19c689b'}
        default {throw 'Unknown scrcpy architecture.'}
    }
    $name='scrcpy-'+$Architecture+'-v5.0.1'
    return [pscustomobject]@{Version='5.0.1';Name=$name;Size=$size;Sha256=$hash;Url=('https://github.com/Genymobile/scrcpy/releases/download/v5.0.1/'+$name+'.zip')}
}
function Assert-ScrcpyArchive([string]$Path,$Release) {
    $trusted=Get-ScrcpyRelease ($Release.Name -replace '^scrcpy-','' -replace '-v5\.0\.1$','')
    if ($Release.Url -cne $trusted.Url -or $Release.Sha256 -cne $trusted.Sha256 -or $Release.Size -ne $trusted.Size) {throw 'Unreviewed scrcpy release.'}
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf) -or (Get-Item -LiteralPath $Path).Length -ne $trusted.Size -or (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() -cne $trusted.Sha256) {throw 'The scrcpy archive did not match its pinned developer release. Nothing was launched.'}
}
function Get-PinnedScrcpyArchive([string]$CacheRoot,$Release) {
    $null=[IO.Directory]::CreateDirectory($CacheRoot);$destination=Join-Path $CacheRoot ($Release.Name+'.zip')
    if (Test-Path -LiteralPath $destination) {Assert-ScrcpyArchive $destination $Release;return $destination}
    $temp=$destination+'.'+[guid]::NewGuid().ToString('N')+'.part';$client=New-Object Net.WebClient
    try {
        [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Write-TidyLog 'Downloading optional scrcpy from its developer release to this PC...'
        $task=$client.DownloadFileTaskAsync([Uri]$Release.Url,$temp);$watch=[Diagnostics.Stopwatch]::StartNew()
        while (-not $task.IsCompleted) {Update-TidyUI;if ($script:CancelRequested -or $watch.Elapsed.TotalSeconds -gt 180) {$client.CancelAsync();throw 'Scrcpy download stopped. Nothing was launched.'};[Threading.Thread]::Sleep(80)}
        $null=$task.GetAwaiter().GetResult();Assert-ScrcpyArchive $temp $Release
        if ($script:CancelRequested) {throw 'Scrcpy download stopped before saving.'}
        [IO.File]::Move($temp,$destination);return $destination
    } finally {$client.Dispose();if (Test-Path -LiteralPath $temp) {Remove-Item -LiteralPath $temp -Force}}
}
function Expand-CheckedScrcpy([string]$ArchivePath,[string]$ToolsRoot,$Release) {
    Assert-ScrcpyArchive $ArchivePath $Release
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip=[IO.Compression.ZipFile]::OpenRead($ArchivePath);$staging=''
    try {
        $entries=@($zip.Entries | Where-Object {-not $_.FullName.EndsWith('/')});$seen=@{};$total=0L
        if ($entries.Count -lt 3 -or $entries.Count -gt 64) {throw 'Unexpected scrcpy archive layout.'}
        foreach ($entry in $entries) {
            if ($entry.FullName -cnotmatch ('^'+[regex]::Escape($Release.Name)+'/[A-Za-z0-9_.-]+$')) {throw 'Unexpected scrcpy archive path.'}
            $name=[IO.Path]::GetFileName($entry.FullName)
            if ($name -in @('.','..') -or $seen.ContainsKey($name) -or $entry.Length -gt 40000000) {throw 'Invalid scrcpy archive entry.'}
            $seen[$name]=$true;$total+=$entry.Length
        }
        if ($total -gt 120000000 -or -not $seen.ContainsKey('scrcpy.exe') -or -not $seen.ContainsKey('scrcpy-server') -or -not $seen.ContainsKey('LICENSE.txt')) {throw 'Incomplete scrcpy archive.'}
        $destination=Join-Path $ToolsRoot $Release.Name
        $created=$false
        if (-not (Test-Path -LiteralPath $destination)) {$null=[IO.Directory]::CreateDirectory($ToolsRoot);$staging=Join-Path $ToolsRoot ($Release.Name+'-'+[guid]::NewGuid().ToString('N')+'.tmp');$null=[IO.Directory]::CreateDirectory($staging);$created=$true}
        $writeRoot=if ($created) {$staging} else {$destination}
        $actual=@(Get-ChildItem -LiteralPath $writeRoot -Force)
        if (-not $created -and ($actual.Count -ne $entries.Count -or @($actual | Where-Object {$_.PSIsContainer -or ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -or -not $seen.ContainsKey($_.Name)}).Count)) {throw 'The saved scrcpy folder contains unexpected files. It was left untouched.'}
        foreach ($entry in $entries) {
            Update-TidyUI;if ($script:CancelRequested) {throw 'Scrcpy preparation stopped before launch.'}
            $path=Join-Path $writeRoot ([IO.Path]::GetFileName($entry.FullName));$inputStream=$entry.Open()
            try {
                if ($created) {$output=[IO.File]::Open($path,[IO.FileMode]::CreateNew);try {$inputStream.CopyTo($output)} finally {$output.Dispose()}}
                else {
                    if (-not (Test-Path -LiteralPath $path -PathType Leaf) -or (Get-Item -LiteralPath $path).Length -ne $entry.Length) {throw 'Saved scrcpy files changed. Nothing was launched.'}
                    $sha=[Security.Cryptography.SHA256]::Create();try {$expected=([BitConverter]::ToString($sha.ComputeHash($inputStream))).Replace('-','').ToLowerInvariant()} finally {$sha.Dispose()}
                    if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant() -cne $expected) {throw 'Saved scrcpy files changed. Nothing was launched.'}
                }
            } finally {$inputStream.Dispose()}
        }
        if ($created) {[IO.Directory]::Move($staging,$destination);$staging=''}
        return $destination
    } finally {$zip.Dispose();if ($staging -and (Test-Path -LiteralPath $staging)) {Remove-Item -LiteralPath $staging -Recurse -Force}}
}
function Get-LocalScrcpyFolder([string]$AdbPath) {
    if (-not $AdbPath -or -not (Test-Path -LiteralPath $AdbPath -PathType Leaf)) {return ''}
    $folder=Split-Path -Parent ([IO.Path]::GetFullPath($AdbPath))
    if (-not (Test-Path -LiteralPath (Join-Path $folder 'scrcpy.exe') -PathType Leaf)) {return ''}
    if (-not (Test-Path -LiteralPath (Join-Path $folder 'scrcpy-server') -PathType Leaf)) {throw 'scrcpy.exe is beside adb.exe but scrcpy-server is missing. Extract the complete scrcpy package into that folder.'}
    return $folder
}
function Get-ScrcpyHelp([string]$Folder,[string]$AdbPath) {
    $info=New-Object Diagnostics.ProcessStartInfo;$info.FileName=Join-Path $Folder 'scrcpy.exe';$info.WorkingDirectory=$Folder;$info.Arguments='--help'
    $info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true;$info.EnvironmentVariables['ADB']=[IO.Path]::GetFullPath($AdbPath)
    $process=New-Object Diagnostics.Process;$process.StartInfo=$info
    try {
        if (-not $process.Start()) {throw 'Could not read installed scrcpy options.'}
        $stdout=$process.StandardOutput.ReadToEndAsync();$stderr=$process.StandardError.ReadToEndAsync();$watch=[Diagnostics.Stopwatch]::StartNew()
        while (-not $process.WaitForExit(70)) {Update-TidyUI;if ($script:CancelRequested -or $watch.Elapsed.TotalSeconds -gt 5) {$process.Kill();throw 'Reading installed scrcpy options stopped or timed out.'}}
        $text=$stdout.GetAwaiter().GetResult()+$stderr.GetAwaiter().GetResult()
        if ($process.ExitCode -ne 0 -or $text.Length -gt 1048576 -or $text -notmatch '(?m)--serial\b') {throw 'Installed scrcpy did not report its expected device selector.'}
        return $text
    } finally {$process.Dispose()}
}
function New-ScrcpyStartInfo([string]$Folder,[string]$Target,[string]$AdbPath,[string]$HelpText='') {
    $null=ConvertTo-NetworkTarget $Target -RequirePort
    if (-not (Test-Path -LiteralPath $AdbPath -PathType Leaf)) {throw 'Choose the working adb.exe before starting scrcpy.'}
    $info=New-Object Diagnostics.ProcessStartInfo
    $info.FileName=Join-Path $Folder 'scrcpy.exe';$info.WorkingDirectory=$Folder
    $args=@(('--serial='+$Target),'--no-audio','--max-size=1280','--max-fps=15','--video-bit-rate=2M','--no-clipboard-autosync','--window-title=Fire TV Tidy - TV controls')
    if ($HelpText) {
        $args=@($args | Where-Object {$name=($_ -split '=',2)[0];$HelpText -match ([regex]::Escape($name)+'\b')})
        if ($HelpText -notmatch '--video-bit-rate\b' -and $HelpText -match '--bit-rate\b') {$args+=@('--bit-rate=2M')}
    }
    $info.Arguments=($args | ForEach-Object {ConvertTo-ProcessArgument $_}) -join ' '
    $info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
    $info.EnvironmentVariables['ADB']=[IO.Path]::GetFullPath($AdbPath)
    $info.EnvironmentVariables['SCRCPY_SERVER_PATH']=Join-Path $Folder 'scrcpy-server'
    return $info
}
function Start-CheckedScrcpy($Scan,[string]$DataRoot,$Release) {
    Assert-ExpectedDeviceIdentity $Scan.Identity
    if ($script:CancelRequested) {return}
    $existing=Get-Variable ScrcpyProcess -Scope Script -ErrorAction SilentlyContinue
    if ($null -ne $existing -and $null -ne $existing.Value -and -not $existing.Value.HasExited) {throw 'A TV controls window is already running. Close it before starting another.'}
    $folder=Get-LocalScrcpyFolder $script:AdbPath;$helpText=''
    if ($folder) {$helpText=Get-ScrcpyHelp $folder $script:AdbPath;Write-TidyLog ('Using installed scrcpy: '+(Join-Path $folder 'scrcpy.exe')+'. No download.')}
    else {
        if ($null -eq $Release) {throw 'scrcpy.exe was not found beside the chosen adb.exe. No download was requested.'}
        $archive=Get-PinnedScrcpyArchive (Join-Path $DataRoot 'Downloads') $Release;$folder=Expand-CheckedScrcpy $archive (Join-Path $DataRoot 'Tools') $Release
    }
    Assert-ExpectedDeviceIdentity $Scan.Identity
    if ($script:CancelRequested) {return}
    $info=New-ScrcpyStartInfo $folder $script:Target $script:AdbPath $helpText
    $process=New-Object Diagnostics.Process;$process.StartInfo=$info
    if (-not $process.Start()) {$process.Dispose();throw 'Scrcpy did not start.'}
    $script:ScrcpyProcess=$process
    $script:ScrcpyOutput=$process.StandardOutput.ReadToEndAsync();$script:ScrcpyError=$process.StandardError.ReadToEndAsync()
    if (Get-Variable ScrcpyTimer -Scope Script -ErrorAction SilentlyContinue) {$script:ScrcpyTimer.Start()}
    Write-TidyLog 'TV controls opened for the selected network TV using the chosen ADB. Close the window to stop mirroring. Resolution and density stay as they are. scrcpy errors appear in Activity.'
}
function Complete-ScrcpySession {
    $v=Get-Variable ScrcpyProcess -Scope Script -ErrorAction SilentlyContinue
    if ($null -eq $v -or $null -eq $v.Value) {return $true}
    if (-not $v.Value.HasExited) {return $false}
    $code=$v.Value.ExitCode;$reply=$script:ScrcpyOutput.GetAwaiter().GetResult()+"`r`n"+$script:ScrcpyError.GetAwaiter().GetResult()
    if ($reply.Length -gt 12000) {$reply=$reply.Substring($reply.Length-12000)}
    $v.Value.Dispose();$script:ScrcpyProcess=$null;Write-TidyLog ('scrcpy closed; exit '+$code+".`r`n"+$reply.Trim());return $true
}
