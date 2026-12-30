# App downloads are pinned to inspected developer APKs and their recorded SHA-256.
# No resident TV watcher is installed; returning-app checks run in the open PC app.
Set-StrictMode -Version 2.0
$script:LauncherBundleRoot=$PSScriptRoot
$script:TidyAppsBundleRoot=$PSScriptRoot
$script:ProjectivyConflict=$null
$script:ProjectivyApkObservation=$null
$script:ProjectivyHomeObservation=$null
$script:LauncherDefinitions=@(
    [pscustomobject]@{Id='tidy-apps';Label='Dwell';Package='org.firetvtidy.apps';Version='1.4.13';MinSdk=22;File='TidyApps.apk';Bytes=119435;Sha256='b86b7366e781fa61a0828f1788015373eb02269465c9f19d6bbd4a674ab1dde4';Url='embedded:TidyApps.apk';Page='Bundled Dwell'}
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
    if ($Id -ceq 'tidy-apps') {
        $path=Join-Path $script:TidyAppsBundleRoot $definition.File; Assert-PinnedApk $path $Id; return $path
    }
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
    if ($off.Count) {throw 'Before replacing Projectivy, turn off its Home override and autostart in its own settings, then turn off its Accessibility service in the normal TV settings. Nothing was removed.'}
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
    if ($freshOff.Count -or @($Plan.HomeOff).Count) {throw 'Turn off the Projectivy Home override, boot setting and Accessibility service through the normal TV settings before replacing it. Nothing was removed.'}
    $receiptRoot=Join-Path $DataRoot 'Install-receipts'
    if (-not (Test-KnownProjectivySigningConflict $Plan.Identity $current.Sha256 $receiptRoot)) {throw 'The reviewed signing refusal no longer matches. Nothing was removed.'}
    $path=Join-Path (Join-Path $DataRoot 'Projectivy-replacements') ([DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N')+'.json')
    $record=[pscustomobject]@{Schema=1;Kind='ProjectivyReplacement';Identity=$Plan.Identity;CreatedUtc=[DateTime]::UtcNow.ToString('o');BeforeApk=$current.Path;BeforeSha256=$current.Sha256;SuppliedSha256=$definition.Sha256;Status='Prepared';HomeRecord='';InstallRecord='';Error='';DataLossAccepted=$true;SettingsBackup=$false}
    Write-AtomicJson $path $record;Write-TidyLog ('Projectivy replacement record: '+$path)
    try {
        # The normal TV Accessibility setting must already be off. No service or protected preference is changed here.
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

# Read both public package inventories; only trust an agreed read and an enabled,
# visible user-0 record. No package state is changed by this function.
function Get-TidyAppsInstallState($Identity) {
    Assert-ExpectedDeviceIdentity $Identity
    $pkg='org.firetvtidy.apps'
    # Most launches need only this exact package's enabled/version record. Never
    # infer absence from a targeted command or trust a substring match from pm.
    $targeted=$false
    try {
        $list=Invoke-TV "pm list packages --user 0 $pkg" -AllowFailure
        if ($list.Code -eq 0 -and -not $list.Error) {
            $only=ConvertFrom-PackageList $list.Out -AllowEmpty
            if ($only.Count -eq 1 -and $only.Keys -ccontains $pkg) {
                $local=Invoke-TV "dumpsys package $pkg" -AllowFailure
                if ($local.Code -eq 0 -and -not $local.Error) {
                    $candidate=ConvertFrom-PackageDump $local.Out
                    if ($candidate.Count -eq 1 -and $candidate.Keys -ccontains $pkg) {
                        $m=$candidate[$pkg]
                        if ($m.Installed -and $m.DetailsRead -and $m.VersionRead -and $m.HiddenRead -and $m.State -ge 0) {$details=$candidate;$targeted=$true}
                    }
                }
            }
        }
    } catch {Write-TidyLog 'Dwell targeted read was unavailable; reading the full package inventory.'}
    Assert-ExpectedDeviceIdentity $Identity
    if (-not $targeted) {
        $list=Invoke-TV 'pm list packages --user 0' -AllowFailure
        if ($list.Code -ne 0 -or $list.Error) {throw 'Could not verify installed apps. Scan again.'}
        $present=ConvertFrom-PackageList $list.Out
        $full=Invoke-TV 'dumpsys package' -TimeoutSeconds 90 -AllowFailure
        Assert-ExpectedDeviceIdentity $Identity
        if ($full.Code -ne 0 -or $full.Error) {throw 'Could not verify package details. Scan again.'}
        $details=ConvertFrom-PackageDump $full.Out
        if (-not $details.ContainsKey('android') -or -not $details['android'].Installed) {throw 'The installed app inventory is incomplete. Scan again.'}
        if (-not $details.ContainsKey($pkg) -and -not $present.ContainsKey($pkg)) {return [pscustomobject]@{State='Absent';Version='';Meta=$null}}
        if ($details.Keys -cnotcontains $pkg -or $present.Keys -cnotcontains $pkg) {throw 'Dwell installation or visibility is unconfirmed. Use Fire TV Settings and scan again.'}
    }
    $meta=$details[$pkg]
    if (-not $meta.Installed -or -not $meta.DetailsRead -or -not $meta.VersionRead -or -not $meta.HiddenRead -or $meta.Hidden -or $meta.State -notin @(0,1) -or ($meta.SuspendedRead -and $meta.Suspended)) {throw 'Dwell is hidden, disabled, suspended or unreadable. Use Fire TV Settings and scan again.'}
    $version=[string]$meta.Version
    if ($version -ceq (Get-LauncherDefinition 'tidy-apps').Version) {return [pscustomobject]@{State='Current';Version=$version;Meta=$meta}}
    if ($version -cin @('1.0.0','1.1.0','1.2.0','1.2.1','1.2.2','1.3.0','1.3.1','1.4.0','1.4.1','1.4.2','1.4.3','1.4.4','1.4.5','1.4.6','1.4.7','1.4.8','1.4.9','1.4.10','1.4.11','1.4.12')) {return [pscustomobject]@{State='Upgrade';Version=$version;Meta=$meta}}
    throw 'The installed Dwell version is unknown or newer. No replacement will be attempted.'
}

function Install-KnownLauncher {
    param($Scan,[string]$Id,[string]$ApkPath,[string]$ReceiptRoot,[switch]$SkipExisting,[switch]$ReplaceSuppliedProjectivy,[string]$ExpectedInstalledSha256='',[string]$BeforeApkPath='',[switch]$RestoreSuppliedProjectivy,[switch]$UpgradeTidyApps,[string]$ExpectedTidyAppsVersion='')
    $definition=Get-LauncherDefinition $Id
    if ($UpgradeTidyApps -and ($Id -cne 'tidy-apps' -or $SkipExisting -or $ReplaceSuppliedProjectivy -or $RestoreSuppliedProjectivy -or $ExpectedInstalledSha256 -or $BeforeApkPath -or $definition.Version -cne '1.4.13' -or $ExpectedTidyAppsVersion -cnotin @('1.0.0','1.1.0','1.2.0','1.2.1','1.2.2','1.3.0','1.3.1','1.4.0','1.4.1','1.4.2','1.4.3','1.4.4','1.4.5','1.4.6','1.4.7','1.4.8','1.4.9','1.4.10','1.4.11','1.4.12'))) {throw 'Only the reviewed Dwell versions 1.0.0 through 1.4.12 listed by the manager may update in place to 1.4.13.'}
    if (-not $UpgradeTidyApps -and $ExpectedTidyAppsVersion) {throw 'An expected Dwell version is only valid for a reviewed update.'}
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
    if ($Id -ceq 'tidy-apps') {
        $state=Get-TidyAppsInstallState $identity
        if ($UpgradeTidyApps -and ($state.State -cne 'Upgrade' -or $state.Version -cne $ExpectedTidyAppsVersion)) {throw 'The reviewed Dwell version is no longer installed and available. Scan again.'}
        if (-not $UpgradeTidyApps -and $state.State -cne 'Absent') {throw 'Dwell appeared after the install review. Scan again; no update was sent.'}
        $isUpdate=[bool]$UpgradeTidyApps
        if ($isUpdate) {$beforeApk=$state.Meta}
    } elseif ($wasInstalled) {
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
        else {throw 'This app is already installed, possibly hidden. Apps & DNS checks the exact supplied Projectivy file. Other existing apps are never replaced by this install route.'}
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
        if ($Id -ceq 'tidy-apps') {
            # Re-read after journalling, immediately before the write. Android
            # enforces same signing certificate for -r; never uninstall to retry.
            $finalState=Get-TidyAppsInstallState $identity
            $expectedState=if ($UpgradeTidyApps) {'Upgrade'} else {'Absent'}
            if ($finalState.State -cne $expectedState -or ($UpgradeTidyApps -and $finalState.Version -cne $ExpectedTidyAppsVersion)) {throw 'Dwell changed after review. No install was sent.'}
            Assert-PinnedApk $ApkPath $Id
            Assert-ExpectedDeviceIdentity $identity;Assert-TidyWriteContinue
        }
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
        if ($Id -ceq 'tidy-apps') {
            $after=Get-TidyAppsInstallState $identity
            if ($after.State -cne 'Current') {throw 'The expected, usable Dwell version could not be verified after install.'}
        }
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
    $allowed=@('org.firetvtidy.apps','com.spocky.projengmenu','io.github.toolicious.homeonfire','me.efesser.flauncher','com.gathin.tvhome','com.ansub.tvhome','com.amazon.tv.launcher','dnsfilter.android')
    if ($Package -notin $allowed) { throw 'Unknown home-screen target.' }
    Assert-DeviceReady
    $meta=Get-LivePackageMetadata $Package
    if (-not $meta.HiddenRead) { throw 'The app visibility could not be read. Scan again before opening it.' }
    if ($meta.Hidden) { throw 'This app is hidden. Restore its earlier cleanup record before opening it. The installer will not replace it.' }
    if ($meta.State -notin @(0,1)) { throw 'This app is disabled. Restore the earlier cleanup record before opening it.' }
    if ($Package -eq 'com.amazon.tv.launcher') {
        $null=Open-StockFireHome (Get-DeviceIdentity);return
    } else {
        $component=if ($Package -ceq 'org.firetvtidy.apps') {'org.firetvtidy.apps/.MainActivity'} elseif ($Package -ceq 'com.spocky.projengmenu') {'com.spocky.projengmenu/com.spocky.projengmenu.ui.home.MainActivity'} else {''}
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
    # Internal per-file pins derived from all three exact publisher SHA-256 archives.
    $files=Get-ScrcpyFilePins $Architecture
    return [pscustomobject]@{Version='5.0.1';Name=$name;Size=$size;Sha256=$hash;Files=$files;Url=('https://github.com/Genymobile/scrcpy/releases/download/v5.0.1/'+$name+'.zip')}
}
# Publisher archive identity and file pins: Genymobile/scrcpy v5.0.1.
function Get-ScrcpyFilePins([string]$Architecture) {
    switch ($Architecture) {
        'win64' {return @{
            'AdbWinApi.dll'=@{Bytes=108184;Sha256='c1d653030b4bde65d3e07e4d0b0979e17be56df1436cdd15528630f27808050d'}
            'AdbWinUsbApi.dll'=@{Bytes=73368;Sha256='0710e894d9b40f71a670c13c694079d564c92c1279da382cfe4850983aaebe1b'}
            'LICENSE.txt'=@{Bytes=11387;Sha256='01c12035bf35af37241298dc7ad538eb2a07e5c940437bc6876feeaa9d1951d0'}
            'SDL3.dll'=@{Bytes=5384859;Sha256='288aaf5b4f246bd84c276351867e3132cfcd9b0a9d25fb679c8d94b30cdf333e'}
            'adb.exe'=@{Bytes=8273560;Sha256='b4a6b455702684652cccf7b46258b29e653538904359a58fd4931cf3ef286b3f'}
            'avcodec-63.dll'=@{Bytes=8685568;Sha256='159928e3bbe7beaca046ccf831fdf44f1e5559c0e63417f007889a6bb2c5de88'}
            'avformat-63.dll'=@{Bytes=743424;Sha256='4dbb0c1c8262f7ae45e7edc4866e26f53b358bf4fc7a0b971f15d1f2d7baf22f'}
            'avutil-61.dll'=@{Bytes=1047552;Sha256='52eb504ced0ea6d9e936d348df51c8aaeec1cae8fa4a7dba339fea87d7cce725'}
            'disconnected.png'=@{Bytes=4703;Sha256='e394873cd3e2cc3ab0cca6212b10ed2a8a0fad11a05675c8a9fa6f26f3ae12c0'}
            'libusb-1.0.dll'=@{Bytes=227005;Sha256='0c82e969c046d816507a2fe1e57253a334cb203bd6ea223194ad17c007154f32'}
            'open_a_terminal_here.bat'=@{Bytes=5;Sha256='843758795a84d0d035a7d277ad29cc1ff1702048b4b61ae74b9e3439ae683423'}
            'scrcpy-noconsole.vbs'=@{Bytes=212;Sha256='3ccda94c161f18cef07c50d4d3c4913eb883d4b0fe3b939c35fae52784fb1d2b'}
            'scrcpy-server'=@{Bytes=733930;Sha256='764eb6f79811d5211fe9df341120882ba9994c7a61b897d7bf3fb662e53bc536'}
            'scrcpy.exe'=@{Bytes=766717;Sha256='64bcee493d9243dab1e84093928014348738e31f3225e67558210e6b6cfb9cd6'}
            'scrcpy.png'=@{Bytes=6530;Sha256='8e8ca237898faa16014cdd118396af53405b423f3db0508c50cc3edce08eb313'}
            'swresample-7.dll'=@{Bytes=139776;Sha256='7b57e891bf09c43422d79f98cf9d1830c4b1d48a251423ce5fb8c2048eb8fc1e'}
        }}
        'win32' {return @{
            'AdbWinApi.dll'=@{Bytes=108184;Sha256='c1d653030b4bde65d3e07e4d0b0979e17be56df1436cdd15528630f27808050d'}
            'AdbWinUsbApi.dll'=@{Bytes=73368;Sha256='0710e894d9b40f71a670c13c694079d564c92c1279da382cfe4850983aaebe1b'}
            'LICENSE.txt'=@{Bytes=11387;Sha256='01c12035bf35af37241298dc7ad538eb2a07e5c940437bc6876feeaa9d1951d0'}
            'SDL3.dll'=@{Bytes=5120308;Sha256='f26bef8c9a2331a02066e82bc29c091c6f5deac52d9923ca135f7accd2bfa4d6'}
            'adb.exe'=@{Bytes=8273560;Sha256='b4a6b455702684652cccf7b46258b29e653538904359a58fd4931cf3ef286b3f'}
            'avcodec-63.dll'=@{Bytes=6141454;Sha256='695d4f32864b2ee6f087cd3e71d0e164dd9cec6d49ab6ab9471d3cf998329d7d'}
            'avformat-63.dll'=@{Bytes=829454;Sha256='2205b45304d998645661436c53de1d56a2910a919f8627e1fe8eb0a934647ca0'}
            'avutil-61.dll'=@{Bytes=966670;Sha256='ddc48cb3ef7354f7b35a051989c1fc5362df674c36fda5f8c47303a3877dc519'}
            'disconnected.png'=@{Bytes=4703;Sha256='e394873cd3e2cc3ab0cca6212b10ed2a8a0fad11a05675c8a9fa6f26f3ae12c0'}
            'libusb-1.0.dll'=@{Bytes=245335;Sha256='3120cdd3cd0e42802e1c79136524854caac98fdf63e4194b76da3ab3c4044b92'}
            'open_a_terminal_here.bat'=@{Bytes=5;Sha256='843758795a84d0d035a7d277ad29cc1ff1702048b4b61ae74b9e3439ae683423'}
            'scrcpy-noconsole.vbs'=@{Bytes=212;Sha256='3ccda94c161f18cef07c50d4d3c4913eb883d4b0fe3b939c35fae52784fb1d2b'}
            'scrcpy-server'=@{Bytes=733930;Sha256='764eb6f79811d5211fe9df341120882ba9994c7a61b897d7bf3fb662e53bc536'}
            'scrcpy.exe'=@{Bytes=761805;Sha256='c30309eed95503329a77bb600c4b60f102d939b974c370b1794bc5170d230fb3'}
            'scrcpy.png'=@{Bytes=6530;Sha256='8e8ca237898faa16014cdd118396af53405b423f3db0508c50cc3edce08eb313'}
            'swresample-7.dll'=@{Bytes=129038;Sha256='88a448f94a63a7d8b47dbb808c13a306953a24a1a96e7455de99130a57576546'}
        }}
        'winarm64' {return @{
            'AdbWinApi.dll'=@{Bytes=108184;Sha256='c1d653030b4bde65d3e07e4d0b0979e17be56df1436cdd15528630f27808050d'}
            'AdbWinUsbApi.dll'=@{Bytes=73368;Sha256='0710e894d9b40f71a670c13c694079d564c92c1279da382cfe4850983aaebe1b'}
            'LICENSE.txt'=@{Bytes=11591;Sha256='c3e9e28510432a156bd5907d4d728862237d1ac410b5266377df587b03404906'}
            'SDL3.dll'=@{Bytes=3219968;Sha256='2eb2a2cd1a587a53f8acb42683c23c91ae69c60eba94680fa7df893a9bd3170b'}
            'adb.exe'=@{Bytes=8273560;Sha256='b4a6b455702684652cccf7b46258b29e653538904359a58fd4931cf3ef286b3f'}
            'avcodec-63.dll'=@{Bytes=5535744;Sha256='e0d8e6627062afd08d92f90cacce24d34685b2530e7f3f50995b30ab51415bd8'}
            'avformat-63.dll'=@{Bytes=627200;Sha256='926f7b909f66452d3b7baffa9db1e80161c6d824a87fe43843c0ff3e973c77aa'}
            'avutil-61.dll'=@{Bytes=711168;Sha256='41bfe3e4cb34d591c3b204ee35ad46fd885b3be418f84dc7dff0df033e80ec3f'}
            'disconnected.png'=@{Bytes=4703;Sha256='e394873cd3e2cc3ab0cca6212b10ed2a8a0fad11a05675c8a9fa6f26f3ae12c0'}
            'libusb-1.0.dll'=@{Bytes=214528;Sha256='00befbcd93b271c1b2ca109a3377ae0f7167397b1f854b2d470706e553fac313'}
            'open_a_terminal_here.bat'=@{Bytes=6;Sha256='ed56d9fbc5c03f6dee9455e60370ce958b3bec9437a8a2fa2a8e980f0b6362f2'}
            'scrcpy-noconsole.vbs'=@{Bytes=212;Sha256='3ccda94c161f18cef07c50d4d3c4913eb883d4b0fe3b939c35fae52784fb1d2b'}
            'scrcpy-server'=@{Bytes=733930;Sha256='764eb6f79811d5211fe9df341120882ba9994c7a61b897d7bf3fb662e53bc536'}
            'scrcpy.exe'=@{Bytes=342016;Sha256='b30c6403389101c876c4dc7981f7d3054844cbd1761dc6366af30c357ea67557'}
            'scrcpy.png'=@{Bytes=6530;Sha256='8e8ca237898faa16014cdd118396af53405b423f3db0508c50cc3edce08eb313'}
            'swresample-7.dll'=@{Bytes=90624;Sha256='e1913e1aa3218c6985b7b473c41d85ef3a57fa08f494a843f6ac86b1b3ce3bff'}
        }}
        default {throw 'Unknown scrcpy architecture.'}
    }
}
function Resolve-TrustedScrcpyRelease($Release) {
    if($null -eq $Release -or -not $Release.Name){throw 'Choose the reviewed TV controls release first.'}
    $trusted=Get-ScrcpyRelease ($Release.Name -replace '^scrcpy-','' -replace '-v5\.0\.1$','')
    if ($Release.Name -cne $trusted.Name -or $Release.Version -cne $trusted.Version -or $Release.Url -cne $trusted.Url -or $Release.Sha256 -cne $trusted.Sha256 -or $Release.Size -ne $trusted.Size) {throw 'Unreviewed scrcpy release. Nothing was launched.'}
    return $trusted
}
function Assert-ScrcpySafePath([string]$Path) {
    if (-not $Path -or -not [IO.Path]::IsPathRooted($Path)) {throw 'Use an absolute local TV controls path.'}
    $full=[IO.Path]::GetFullPath($Path);$prefix=[IO.Path]::GetPathRoot($full)
    if([Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT){
        if($prefix -notmatch '^[A-Za-z]:\\$' -or ([IO.DriveInfo]::new($prefix)).DriveType -eq [IO.DriveType]::Network){throw 'Use a local drive for TV controls.'}
    }
    $cur=$full
    while($cur){
        try{$item=Get-Item -LiteralPath $cur -Force -ErrorAction Stop}catch [Management.Automation.ItemNotFoundException]{$item=$null}
        if($null -ne $item -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'A TV controls path points to a different folder. Nothing was launched.'}
        $parent=[IO.Path]::GetDirectoryName($cur)
        if(-not $parent -or $parent -eq $cur){break};$cur=$parent
    }
}
function Assert-ScrcpyArchive([string]$Path,$Release) {
    $trusted=Resolve-TrustedScrcpyRelease $Release
    Assert-ScrcpySafePath $Path
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf) -or (Get-Item -LiteralPath $Path).Length -ne $trusted.Size -or (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() -cne $trusted.Sha256) {throw 'The scrcpy archive did not match its pinned developer release. Nothing was launched.'}
}
function Assert-ScrcpyFolder([string]$Folder,$Release) {
    $trusted=Resolve-TrustedScrcpyRelease $Release
    Assert-ScrcpySafePath $Folder
    if(-not (Test-Path -LiteralPath $Folder -PathType Container)){throw 'The reviewed TV controls folder is missing.'}
    $actual=@(Get-ChildItem -LiteralPath $Folder -Force -ErrorAction Stop)
    if ($actual.Count -ne $trusted.Files.Count) {throw 'The TV controls folder has missing or unexpected files. Nothing was launched.'}
    foreach($file in $actual){
        if($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $file.Name -cnotin @($trusted.Files.Keys)){throw 'The TV controls folder contains an unexpected file or link. Nothing was launched.'}
        Assert-ScrcpySafePath $file.FullName
        $expected=$trusted.Files[$file.Name]
        if($file.Length -ne $expected.Bytes -or (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant() -cne $expected.Sha256){throw ('The TV controls file changed: '+$file.Name+'. Nothing was launched.')}
    }
}
function Open-CheckedScrcpyFolder([string]$Folder,$Release) {
    $trusted=Resolve-TrustedScrcpyRelease $Release
    Assert-ScrcpyFolder $Folder $trusted
    $handles=New-Object 'Collections.Generic.List[IO.FileStream]'
    try {
        foreach($name in $trusted.Files.Keys){
            $path=Join-Path $Folder $name;Assert-ScrcpySafePath $path
            $stream=[IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
            $handles.Add($stream);$expected=$trusted.Files[$name]
            if($stream.Length -ne $expected.Bytes -or (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash.ToLowerInvariant() -cne $expected.Sha256){throw 'A TV controls dependency changed before opening. Nothing was launched.'}
            $stream.Position=0
        }
        Assert-ScrcpyFolder $Folder $trusted
        return $handles.ToArray()
    }catch{foreach($stream in $handles){$stream.Dispose()};throw}
}
function Get-PinnedScrcpyArchive([string]$CacheRoot,$Release) {
    $Release=Resolve-TrustedScrcpyRelease $Release
    Assert-ScrcpySafePath $CacheRoot;$null=[IO.Directory]::CreateDirectory($CacheRoot);Assert-ScrcpySafePath $CacheRoot
    $destination=Join-Path $CacheRoot ($Release.Name+'.zip')
    Assert-ScrcpySafePath $destination
    if (Test-Path -LiteralPath $destination) {Assert-ScrcpyArchive $destination $Release;return $destination}
    $temp=$destination+'.'+[guid]::NewGuid().ToString('N')+'.part';$client=New-Object Net.WebClient
    try {
        [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Write-TidyLog 'Downloading reviewed scrcpy from Genymobile to this PC...'
        Assert-ScrcpySafePath $temp
        $task=$client.DownloadFileTaskAsync([Uri]$Release.Url,$temp);$watch=[Diagnostics.Stopwatch]::StartNew()
        while (-not $task.IsCompleted) {Update-TidyUI;if ($script:CancelRequested -or $watch.Elapsed.TotalSeconds -gt 180) {$client.CancelAsync();throw 'Scrcpy download stopped. Nothing was launched.'};[Threading.Thread]::Sleep(80)}
        $null=$task.GetAwaiter().GetResult();Assert-ScrcpyArchive $temp $Release
        if ($script:CancelRequested) {throw 'Scrcpy download stopped before saving.'}
        Assert-ScrcpySafePath $destination;[IO.File]::Move($temp,$destination);return $destination
    } finally {$client.Dispose();if (Test-Path -LiteralPath $temp) {try{Assert-ScrcpySafePath $temp;Remove-Item -LiteralPath $temp -Force}catch{}}}
}
function Expand-CheckedScrcpy([string]$ArchivePath,[string]$ToolsRoot,$Release) {
    $Release=Resolve-TrustedScrcpyRelease $Release
    Assert-ScrcpyArchive $ArchivePath $Release;Assert-ScrcpySafePath $ToolsRoot
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip=[IO.Compression.ZipFile]::OpenRead($ArchivePath);$staging='';$written=New-Object 'Collections.Generic.List[string]'
    try {
        # Exact published archive inventory; reject every unexpected path and hash.
        $entries=@($zip.Entries | Where-Object {-not $_.FullName.EndsWith('/')});$seen=@{}
        $directories=@($zip.Entries | Where-Object {$_.FullName.EndsWith('/')})
        if($directories.Count -ne 1 -or $directories[0].FullName -cne ($Release.Name+'/') -or $directories[0].Length -ne 0){throw 'Unexpected scrcpy archive directory.'}
        if($entries.Count -ne $Release.Files.Count){throw 'Unexpected scrcpy archive inventory.'}
        foreach($entry in $entries){
            if($entry.FullName -cnotmatch ('^'+[regex]::Escape($Release.Name)+'/[A-Za-z0-9_.-]+$')){throw 'Unexpected scrcpy archive path.'}
            $name=[IO.Path]::GetFileName($entry.FullName)
            if($name -cnotin @($Release.Files.Keys) -or $seen.ContainsKey($name)){throw 'Unexpected or repeated scrcpy archive file.'}
            $seen[$name]=$true;$expected=$Release.Files[$name]
            if($entry.Length -ne $expected.Bytes){throw 'Unexpected scrcpy archive file size.'}
            $inputStream=$entry.Open();$sha=[Security.Cryptography.SHA256]::Create()
            try{$hash=([BitConverter]::ToString($sha.ComputeHash($inputStream))).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose();$inputStream.Dispose()}
            if($hash -cne $expected.Sha256){throw 'Unexpected scrcpy archive file content.'}
        }
        $destination=Join-Path $ToolsRoot $Release.Name;Assert-ScrcpySafePath $destination
        if(Test-Path -LiteralPath $destination){Assert-ScrcpyFolder $destination $Release;return $destination}
        $null=[IO.Directory]::CreateDirectory($ToolsRoot);Assert-ScrcpySafePath $ToolsRoot
        $staging=Join-Path $ToolsRoot ($Release.Name+'-'+[guid]::NewGuid().ToString('N')+'.tmp')
        Assert-ScrcpySafePath $staging
        if(Test-Path -LiteralPath $staging){throw 'An unexpected TV controls staging folder already exists.'}
        $null=[IO.Directory]::CreateDirectory($staging);Assert-ScrcpySafePath $staging
        foreach($entry in $entries){
            Update-TidyUI;if($script:CancelRequested){throw 'Scrcpy preparation stopped before launch.'}
            $path=Join-Path $staging ([IO.Path]::GetFileName($entry.FullName));Assert-ScrcpySafePath $path
            $inputStream=$entry.Open()
            try{$output=[IO.File]::Open($path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None);$written.Add($path);try{$inputStream.CopyTo($output)}finally{$output.Dispose()}}finally{$inputStream.Dispose()}
        }
        Assert-ScrcpyFolder $staging $Release;Assert-ScrcpySafePath $destination
        [IO.Directory]::Move($staging,$destination);$staging=''
        Assert-ScrcpyFolder $destination $Release;return $destination
    }finally{
        $zip.Dispose()
        if($staging -and (Test-Path -LiteralPath $staging)){
            # Clean only files we actually created, never an unexpected tree.
            try{Assert-ScrcpySafePath $staging;foreach($file in $written){if(Test-Path -LiteralPath $file -PathType Leaf){Assert-ScrcpySafePath $file;[IO.File]::Delete($file)}};[IO.Directory]::Delete($staging,$false)}catch{}
        }
    }
}
function Get-LocalScrcpyFolder([string]$AdbPath,$Release) {
    if (-not $AdbPath -or -not (Test-Path -LiteralPath $AdbPath -PathType Leaf)) {return ''}
    $folder=Split-Path -Parent ([IO.Path]::GetFullPath($AdbPath))
    # Never run a neighbouring executable to identify its version. Only the
    # exact complete reviewed publisher folder is eligible for reuse.
    if(-not (Test-Path -LiteralPath (Join-Path $folder 'scrcpy.exe') -PathType Leaf)){return ''}
    try{Assert-ScrcpyFolder $folder $Release;return $folder}catch{Write-TidyLog 'The existing adjacent TV controls folder was not the reviewed release; left untouched.';return ''}
}
function New-ScrcpyStartInfo([string]$Folder,[string]$Target,[string]$AdbPath,$Release) {
    $null=ConvertTo-NetworkTarget $Target -RequirePort
    Assert-ScrcpyFolder $Folder $Release
    Assert-ReviewedAdbPath $AdbPath
    $info=New-Object Diagnostics.ProcessStartInfo
    $info.FileName=Join-Path $Folder 'scrcpy.exe';$info.WorkingDirectory=$Folder
    $args=@(('--serial='+$Target),'--no-audio','--max-size=1280','--max-fps=15','--video-bit-rate=2M','--no-clipboard-autosync','--window-title=Dwell Manager - TV controls')
    $info.Arguments=($args | ForEach-Object {ConvertTo-ProcessArgument $_}) -join ' '
    $info.UseShellExecute=$false;$info.CreateNoWindow=$true;$info.RedirectStandardOutput=$true;$info.RedirectStandardError=$true
    Set-ReviewedAdbProcessEnvironment $info
    $info.EnvironmentVariables['ADB']=[IO.Path]::GetFullPath($AdbPath)
    $info.EnvironmentVariables['SCRCPY_SERVER_PATH']=Join-Path $Folder 'scrcpy-server'
    return $info
}
function Start-CheckedScrcpy($Scan,[string]$DataRoot,$Release) {
    $Release=Resolve-TrustedScrcpyRelease $Release
    Assert-ReviewedAdbPath $script:AdbPath
    Assert-ExpectedDeviceIdentity $Scan.Identity
    if($script:CancelRequested){return}
    $existing=Get-Variable ScrcpyProcess -Scope Script -ErrorAction SilentlyContinue
    if ($null -ne $existing -and $null -ne $existing.Value -and -not $existing.Value.HasExited) {throw 'A TV controls window is already running. Close it before starting another.'}
    $folder=Get-LocalScrcpyFolder $script:AdbPath $Release
    if($folder){Write-TidyLog 'Using an existing byte-verified scrcpy 5.0.1 folder. No download.'}
    else{$archive=Get-PinnedScrcpyArchive (Join-Path $DataRoot 'Downloads') $Release;$folder=Expand-CheckedScrcpy $archive (Join-Path $DataRoot 'Tools') $Release}
    Assert-ExpectedDeviceIdentity $Scan.Identity
    if($script:CancelRequested){return}
    # Reverify every file (including side-by-side DLLs) and chosen ADB just
    # before starting the exact reviewed binary. No unreviewed --help process.
    $locks=@();$adbLease=$null;$process=$null;$started=$false
    try{
        # Hold reviewed files read-only for the lifetime of our own session.
        $locks+=@(Open-CheckedScrcpyFolder $folder $Release)
        $adbLease=Open-ReviewedAdbPath $script:AdbPath
        $info=New-ScrcpyStartInfo $folder $script:Target $script:AdbPath $Release
        $process=New-Object Diagnostics.Process;$process.StartInfo=$info
        if(-not $process.Start()){throw 'Scrcpy did not start.'}
        $started=$true;$script:ScrcpyProcess=$process
        $script:ScrcpyFileLocks=$locks;$locks=@();$script:ScrcpyAdbLease=$adbLease;$adbLease=$null
        $script:ScrcpyOutput=$process.StandardOutput.ReadToEndAsync();$script:ScrcpyError=$process.StandardError.ReadToEndAsync()
        if(Get-Variable ScrcpyTimer -Scope Script -ErrorAction SilentlyContinue){$script:ScrcpyTimer.Start()}
    }catch{
        if($started){Stop-DwellOwnedScreenControls}elseif($process){$process.Dispose()}
        throw
    }finally{foreach($handle in $locks){if($handle){$handle.Dispose()}};Close-ReviewedAdbPath $adbLease}
    Write-TidyLog 'TV controls opened for the selected network TV using the chosen verified ADB. Close the window or Dwell Manager to stop mirroring. Resolution and density stay as they are. scrcpy errors appear in Activity.'
}
function Release-DwellScrcpyFileLocks {
    $v=Get-Variable ScrcpyFileLocks -Scope Script -ErrorAction SilentlyContinue
    if($null -ne $v){foreach($handle in @($v.Value)){if($handle){$handle.Dispose()}};$script:ScrcpyFileLocks=@()}
    $adbLease=Get-Variable ScrcpyAdbLease -Scope Script -ErrorAction SilentlyContinue
    if($null -ne $adbLease){Close-ReviewedAdbPath $adbLease.Value;$script:ScrcpyAdbLease=$null}
}
function Stop-DwellOwnedScreenControls {
    # Never identify or stop another process by name; only the Process object
    # originally started by this manager. Close our own capture when Dwell closes.
    $v=Get-Variable ScrcpyProcess -Scope Script -ErrorAction SilentlyContinue
    try{
        if($null -ne $v -and $null -ne $v.Value){
            $owned=$v.Value
            if(-not $owned.HasExited){$null=$owned.CloseMainWindow();if(-not $owned.WaitForExit(1500)){$owned.Kill();$null=$owned.WaitForExit(1500)}}
        }
    }catch{try{Write-TidyLog 'Our TV controls window could not be closed automatically. Close that window directly.'}catch{}}
    finally{if($null -ne $v -and $null -ne $v.Value){$v.Value.Dispose();$script:ScrcpyProcess=$null};Release-DwellScrcpyFileLocks}
}
function Complete-ScrcpySession {
    $v=Get-Variable ScrcpyProcess -Scope Script -ErrorAction SilentlyContinue
    if ($null -eq $v -or $null -eq $v.Value) {return $true}
    if (-not $v.Value.HasExited) {return $false}
    try{
        $code=$v.Value.ExitCode;$reply=$script:ScrcpyOutput.GetAwaiter().GetResult()+"`r`n"+$script:ScrcpyError.GetAwaiter().GetResult()
        if($reply.Length -gt 12000){$reply=$reply.Substring($reply.Length-12000)}
        Write-TidyLog ('scrcpy closed; exit '+$code+".`r`n"+$reply.Trim())
    }finally{$v.Value.Dispose();$script:ScrcpyProcess=$null;Release-DwellScrcpyFileLocks}
    return $true
}
