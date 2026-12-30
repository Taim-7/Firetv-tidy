# Requested utility installs. Historical media records remain readable for Undo.
Set-StrictMode -Version 2.0
$script:LegacyMediaPackages=@('com.amazon.bueller.music','com.amazon.bueller.photos')
$script:SetupUtilityPackages=@('io.gh.reisxd.tizentube.cobalt','com.yablio.sendfilestotv','me.zhanghai.android.files','com.stremio.one','com.spocky.projengmenu','dnsfilter.android')
$script:SetupRestorablePackages=@($script:LegacyMediaPackages)+@($script:SetupUtilityPackages)
$script:LauncherDefinitions+=@(
    [pscustomobject]@{Id='tizentube-arm';Label='TizenTube TV 2.0.3 (ARM 32-bit)';Package='io.gh.reisxd.tizentube.cobalt';Version='2.0.3';MinSdk=24;Abis=@('armeabi-v7a');File='TizenTube-2.0.3-arm.apk';Bytes=80570825;Sha256='72a3527f520db3a1b414916ad96481244e451c41e272ae33344ae5e79abb37dd';Url='https://github.com/reisxd/TizenTubeCobalt/releases/download/v2.0.3/cobalt-arm.apk';Page='https://github.com/reisxd/TizenTubeCobalt/releases/tag/v2.0.3'},
    [pscustomobject]@{Id='tizentube-arm64';Label='TizenTube TV 2.0.3 (ARM 64-bit)';Package='io.gh.reisxd.tizentube.cobalt';Version='2.0.3';MinSdk=24;Abis=@('arm64-v8a');File='TizenTube-2.0.3-arm64.apk';Bytes=153048724;Sha256='4e3df211abb243cb06b06ba3676fe62c3d5b59baa47c1a0050cb180b3493e539';Url='https://github.com/reisxd/TizenTubeCobalt/releases/download/v2.0.3/cobalt-arm64.apk';Page='https://github.com/reisxd/TizenTubeCobalt/releases/tag/v2.0.3'},
    [pscustomobject]@{Id='sendfiles';Label='Send Files to TV 1.2.2c (published APK)';Package='com.yablio.sendfilestotv';Version='1.2.2c';MinSdk=19;Abis=@();File='Send-Files-to-TV-1.2.2c.apk';Bytes=4856734;Sha256='effd5fab38e8aca99ad94aaccba9bf083d1066aca1d99d226c1480e40bd9694c';Url='https://sourceforge.net/projects/send-files-to-tv/files/Send_files_to_TV_v1.2.2.apk/download';Page='https://sourceforge.net/projects/send-files-to-tv/files/'},
    [pscustomobject]@{Id='materialfiles';Label='Material Files 1.7.5';Package='me.zhanghai.android.files';Version='1.7.5';MinSdk=23;Abis=@('armeabi-v7a','arm64-v8a','x86','x86_64');File='MaterialFiles-1.7.5.apk';Bytes=13747821;Sha256='f2e7f028fbddf51d7ee90ace27a1ae4b247511e12514d1def6c9e52435feac40';Url='https://github.com/zhanghai/MaterialFiles/releases/download/v1.7.5/app-release-universal.apk';Page='https://github.com/zhanghai/MaterialFiles/releases/tag/v1.7.5'},
    [pscustomobject]@{Id='stremio-arm';Label='Stremio TV 1.10.4 (ARM 32-bit)';Package='com.stremio.one';Version='1.10.4';MinSdk=24;Abis=@('armeabi-v7a');File='Stremio-TV-1.10.4-arm.apk';Bytes=91635880;Sha256='e18a5405bb53e12a903ff477457318b8f8d3c8e1995e0a4c3ff5d8893d1ccf0b';Url='https://dl.strem.io/android/v1.10.4-androidTV/com.stremio.one-1.10.4-31048580-armeabi-v7a.apk';Page='https://www.stremio.com/downloads'},
    [pscustomobject]@{Id='stremio-arm64';Label='Stremio TV 1.10.4 (ARM 64-bit)';Package='com.stremio.one';Version='1.10.4';MinSdk=24;Abis=@('arm64-v8a');File='Stremio-TV-1.10.4-arm64.apk';Bytes=95701510;Sha256='caaf4faba423a47c3174eda08b94057956ce32af616c6377b3485f4f5dec993c';Url='https://dl.strem.io/android/v1.10.4-androidTV/com.stremio.one-1.10.4-33145732-arm64-v8a.apk';Page='https://www.stremio.com/downloads'}
)

function Get-TVSupportedAbis($Identity) {
    Assert-ExpectedDeviceIdentity $Identity
    $reply=Invoke-TV 'getprop ro.product.cpu.abilist' -AllowFailure
    if ($reply.Code -ne 0 -or $reply.Error) {throw 'Could not read the TV app architecture. No APK was selected.'}
    $text=$reply.Out.Trim()
    if (-not $text) {
        $reply=Invoke-TV 'getprop ro.product.cpu.abi' -AllowFailure
        if ($reply.Code -ne 0 -or $reply.Error) {throw 'Could not read the TV app architecture.'}
        $text=$reply.Out.Trim()
    }
    Assert-ExpectedDeviceIdentity $Identity
    $names=@($text -split ',')
    if (-not $text -or @($names | Where-Object {$_ -cnotin @('armeabi-v7a','armeabi','arm64-v8a','x86','x86_64','riscv64')}).Count) {throw 'The TV app architecture is missing or unreadable. No APK was selected.'}
    return @($names | Select-Object -Unique)
}
function Get-TizenTubeDefinitionId([string[]]$Abis) {
    # Prefer the smaller build where the OS explicitly supports 32-bit ARM apps.
    if ('armeabi-v7a' -cin $Abis) {return 'tizentube-arm'}
    if ('arm64-v8a' -cin $Abis) {return 'tizentube-arm64'}
    return ''
}
function Get-StremioDefinitionId([string[]]$Abis) {
    if ('armeabi-v7a' -cin $Abis) {return 'stremio-arm'}
    if ('arm64-v8a' -cin $Abis) {return 'stremio-arm64'}
    return ''
}
function Get-SourceForgeApkRedirect([string]$Html) {
    if ($Html.Length -gt 2097152) {throw 'The APK download returned an oversized page.'}
    $match=[regex]::Match($Html,'(?is)<meta\b[^>]*http-equiv\s*=\s*["'']refresh["''][^>]*content\s*=\s*["'']\s*\d+\s*;\s*url=([^"'']+)["'']')
    if (-not $match.Success) {throw 'SourceForge returned a page without its expected APK redirect.'}
    $uri=$null;$value=[Net.WebUtility]::HtmlDecode($match.Groups[1].Value)
    if (-not [Uri]::TryCreate($value,[UriKind]::Absolute,[ref]$uri) -or $uri.Scheme -cne 'https' -or $uri.Host -cne 'downloads.sourceforge.net' -or $uri.Port -ne 443 -or $uri.UserInfo -or $uri.Fragment -or $uri.AbsolutePath -cne '/project/send-files-to-tv/Send_files_to_TV_v1.2.2.apk') {throw 'The APK page did not point to the expected SourceForge file. Nothing was installed.'}
    return $uri.AbsoluteUri
}
function Get-SendFilesApk([string]$CacheRoot) {
    $definition=Get-LauncherDefinition 'sendfiles';$null=[IO.Directory]::CreateDirectory($CacheRoot)
    $path=Join-Path $CacheRoot $definition.File
    if (Test-Path -LiteralPath $path) {Assert-PinnedApk $path 'sendfiles';return $path}
    $temp=$path+'.'+[guid]::NewGuid().ToString('N')+'.part';$client=New-Object Net.WebClient
    try {
        [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $url=$definition.Url;$watch=[Diagnostics.Stopwatch]::StartNew();$done=$false
        Set-TidyProgress 'DownloadingApp' 'sendfiles'
        Write-TidyLog 'Downloading the published Send Files to TV APK. Its size and SHA-256 are checked before install.'
        for ($attempt=0;$attempt -lt 3;$attempt++) {
            $task=$client.DownloadFileTaskAsync([Uri]$url,$temp)
            while (-not $task.IsCompleted) {
                Update-TidyUI
                if ($script:CancelRequested -or $watch.Elapsed.TotalSeconds -gt 180) {$client.CancelAsync();throw 'App download stopped or timed out. No APK install was sent.'}
                [Threading.Thread]::Sleep(80)
            }
            $null=$task.GetAwaiter().GetResult()
            $file=Get-Item -LiteralPath $temp
            if ($file.Length -eq $definition.Bytes -and (Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $definition.Sha256) {$done=$true;break}
            if ($file.Length -gt 2097152) {throw 'The downloaded APK does not match the reviewed release.'}
            $url=Get-SourceForgeApkRedirect ([IO.File]::ReadAllText($temp));Remove-Item -LiteralPath $temp -Force
        }
        if (-not $done) {throw 'The Send Files to TV APK was not obtained after the bounded download redirects.'}
        Assert-PinnedApk $temp 'sendfiles';[IO.File]::Move($temp,$path);return $path
    } finally {$client.Dispose();if (Test-Path -LiteralPath $temp) {Remove-Item -LiteralPath $temp -Force}}
}

function Assert-RequestedRestoreOperation($Operation) {
    if ($Operation.Kind -cnotin @('AppEnabled','AppHidden') -or $Operation.Package -cnotin $script:SetupRestorablePackages -or -not [string]$Operation.Version -or ([string]$Operation.Version).Length -gt 160) {throw 'Unknown requested-app restore operation.'}
    $field=if ($Operation.Kind -ceq 'AppEnabled') {'enabled'} else {'hidden'}
    $id='app/'+$Operation.Package+'/'+$field
    if ($Operation.Name -cne $id -or $Operation.Before.Id -cne $id -or $Operation.After.Id -cne $id -or $Operation.Before.Exists -isnot [bool] -or $Operation.After.Exists -isnot [bool] -or -not $Operation.Before.Exists -or -not $Operation.After.Exists) {throw 'Invalid media restore record.'}
    if ($Operation.Kind -ceq 'AppEnabled') {
        if ($Operation.Before.Value -cnotin @('2','3','4') -or $Operation.After.Value -cne '1') {throw 'A new restore operation can only turn a requested disabled app on.'}
    } elseif ($Operation.Before.Value -cne 'true' -or $Operation.After.Value -cne 'false') {throw 'A new restore operation can only unhide a requested app.'}
}
function Get-RequestedRestoreValue($Operation,$Identity) {
    Assert-RequestedRestoreOperation $Operation;Assert-ExpectedDeviceIdentity $Identity
    $meta=Get-LivePackageMetadata $Operation.Package
    if ($meta.Version -cne $Operation.Version -or -not $meta.HiddenRead) {throw 'The requested app version or visibility changed. Read a fresh setup before another write.'}
    $value=if ($Operation.Kind -ceq 'AppEnabled') {[string]$meta.State} else {$meta.Hidden.ToString().ToLowerInvariant()}
    return [pscustomobject]@{Id=$Operation.Name;Exists=$true;Value=$value}
}
function Set-RequestedRestoreValue($Operation,$Value,$Identity,[string]$ExpectedValue) {
    Assert-RequestedRestoreOperation $Operation
    if ($Value.Id -cne $Operation.Name -or ((-not (Test-ScopedMatch $Value $Operation.Before)) -and (-not (Test-ScopedMatch $Value $Operation.After)))) {throw 'Unrecorded app target.'}
    $now=Get-RequestedRestoreValue $Operation $Identity
    if ($now.Value -cne $ExpectedValue) {throw 'The media app changed outside this record. Nothing was sent.'}
    $verb=if ($Operation.Kind -ceq 'AppHidden') {if ($Value.Value -ceq 'false') {'unhide'} else {'hide'}} else {switch ($Value.Value) {'1' {'enable'} '2' {'disable'} '3' {'disable-user'} '4' {'disable-until-used'} default {throw 'Unknown media state.'}}}
    Assert-ExpectedDeviceIdentity $Identity;Assert-TidyWriteContinue
    $reply=Invoke-TV ("pm $verb --user 0 "+$Operation.Package) -AllowFailure
    Assert-ExpectedDeviceIdentity $Identity
    if ($reply.Code -ne 0 -or ($reply.Out+' '+$reply.Error) -match '(?i)(exception|error:|permission deni)') {throw ('Fire OS refused the media app change. '+($reply.Out+' '+$reply.Error).Trim())}
    if (-not (Test-ScopedMatch (Get-RequestedRestoreValue $Operation $Identity) $Value)) {throw 'The requested app state did not read back as requested. Its restore record stays available.'}
}
function New-RequestedRestoreOperations($Row) {
    if ($Row.Package -cnotin $script:SetupUtilityPackages -or $Row.State -notin @(0,1,2,3,4) -or -not $Row.HiddenRead -or -not $Row.Version) {throw 'This media app needs a readable installed version and user state before restoration.'}
    $ops=New-Object 'System.Collections.Generic.List[object]'
    foreach ($field in @('hidden','enabled')) {
        if (($field -ceq 'hidden' -and -not $Row.Hidden) -or ($field -ceq 'enabled' -and $Row.State -in @(0,1))) {continue}
        $id='app/'+$Row.Package+'/'+$field;$before=if ($field -ceq 'hidden') {'true'} else {[string]$Row.State};$after=if ($field -ceq 'hidden') {'false'} else {'1'}
        $op=[pscustomobject]@{Kind=$(if ($field -ceq 'hidden') {'AppHidden'} else {'AppEnabled'});Name=$id;Package=$Row.Package;Version=[string]$Row.Version;Label=('Restore '+$Row.Label+': '+$field);Before=[pscustomobject]@{Id=$id;Exists=$true;Value=$before};After=[pscustomobject]@{Id=$id;Exists=$true;Value=$after};Status='Pending';UndoStatus='';Error=''}
        Assert-RequestedRestoreOperation $op;$ops.Add($op)
    }
    return @($ops.ToArray())
}
function New-RequestedAppSetupPlan($Scan) {
    Assert-ExpectedDeviceIdentity $Scan.Identity
    $byName=@{};foreach ($row in $Scan.Rows) {$byName[$row.Package]=$row}
    $entries=New-Object 'System.Collections.Generic.List[object]';$abis=@();$abiError=''
    try {$abis=@(Get-TVSupportedAbis $Scan.Identity)} catch {Assert-ExpectedDeviceIdentity $Scan.Identity;$abiError=$_.Exception.Message}
    foreach ($item in @(@('tizentube','TizenTube TV','io.gh.reisxd.tizentube.cobalt'),@('sendfiles','Send Files to TV','com.yablio.sendfilestotv'),@('filemanager','Material Files','me.zhanghai.android.files'),@('stremio','Stremio','com.stremio.one'))) {
        $installed=$byName.ContainsKey($item[2]);$available=$true;$needed=(-not $installed);$state='Install if missing';$definitionId='';$detail='';$kind='Install';$ops=@()
        if ($installed) {
            $state='Already installed';$needed=$false;$detail='Existing version and app data stay. No reinstall or update is sent.'
            try {
                $ops=@(New-RequestedRestoreOperations $byName[$item[2]])
                if ($ops.Count) {$kind='Restore';$needed=$true;$state='Turn existing app back on';$detail=($ops | ForEach-Object {$_.Name+': '+$_.Before.Value+' -> '+$_.After.Value}) -join "`r`n"}
            } catch {$available=$false;$state='Installed; state needs review';$detail=$_.Exception.Message}
        }
        else {
            $definitionId=switch ($item[0]) {'tizentube' {Get-TizenTubeDefinitionId $abis} 'sendfiles' {'sendfiles'} 'filemanager' {'materialfiles'} 'stremio' {Get-StremioDefinitionId $abis}}
            if (-not $definitionId) {$available=$false;$needed=$false;$state='Unsupported app architecture';$detail=if ($abiError) {$abiError} else {'This streaming app requires an ARM app runtime.'}}
            else {
                $d=Get-LauncherDefinition $definitionId
                if ($Scan.Identity.SDK -lt $d.MinSdk -or (@($d.Abis).Count -and -not @($abis | Where-Object {$_ -cin $d.Abis}).Count)) {$available=$false;$needed=$false;$state='Unsupported on this TV';$detail='Requires Android API '+$d.MinSdk+' and a compatible app architecture.'}
                else {$detail=$d.Label+' | '+[Math]::Round($d.Bytes/1048576.0,1)+' MiB download'+"`r`n"+$d.Page+"`r`nSize, SHA-256, manifest and signing certificate were inspected for this release. Any first-run app permissions remain on the TV."}
            }
        }
        $entries.Add([pscustomobject]@{Id=$item[0];Label=$item[1];Package=$item[2];Kind=$kind;DefinitionId=$definitionId;Available=$available;Needed=$needed;State=$state;Detail=$detail;Operations=@($ops)})
    }
    return [pscustomobject]@{Identity=$Scan.Identity;Entries=@($entries.ToArray())}
}
function Invoke-RequestedAppSetup($Scan,$Plan,[string[]]$Ids,[string]$DataRoot,[string]$BackupRoot) {
    Assert-ExpectedDeviceIdentity $Scan.Identity
    if ($Plan.Identity.Id -cne $Scan.Identity.Id -or $Plan.Identity.Fingerprint -cne $Scan.Identity.Fingerprint) {throw 'The app setup review belongs to another TV.'}
    $idsUnique=@($Ids | Select-Object -Unique)
    if (-not $idsUnique.Count -or $idsUnique.Count -ne $Ids.Count -or @($Ids | Where-Object {$_ -cnotin @('tizentube','sendfiles','filemanager','stremio')}).Count) {throw 'Choose each requested app at most once.'}
    $fresh=Get-DeviceScan
    Assert-ExpectedDeviceIdentity $Scan.Identity
    if ($fresh.Identity.Id -cne $Scan.Identity.Id -or $fresh.Identity.Fingerprint -cne $Scan.Identity.Fingerprint) {throw 'The TV changed before app setup.'}
    $current=New-RequestedAppSetupPlan $fresh;$selected=@()
    foreach ($id in $Ids) {
        $before=@($Plan.Entries | Where-Object Id -CEQ $id);$after=@($current.Entries | Where-Object Id -CEQ $id)
        if ($before.Count -ne 1 -or $after.Count -ne 1 -or -not $before[0].Needed -or -not $before[0].Available) {throw 'An app was not selected from an available setup review.'}
        $a=$after[0];$b=$before[0]
        if ($b.Kind -ceq 'Restore' -and (($b.Operations | ConvertTo-Json -Depth 8 -Compress) -cne ($a.Operations | ConvertTo-Json -Depth 8 -Compress))) {throw 'An app state changed during review. Read a fresh setup.'}
        if ($b.Kind -ceq 'Install' -and $a.Needed -and (-not $a.Available -or $a.DefinitionId -cne $b.DefinitionId)) {throw 'The APK compatibility selection changed during review.'}
        $selected+=@($a)
    }
    if ($script:CancelRequested) {return}
    $jobs=@($selected | ForEach-Object {[pscustomobject]@{Id=$_.Id;Label=$_.Label;Kind=$_.Kind;Status='Pending';Record='';Error=''}})
    $receipt=[pscustomobject]@{Schema=1;Kind='RequestedAppSetup';Identity=$Scan.Identity;CreatedUtc=[DateTime]::UtcNow.ToString('o');Jobs=$jobs;Finished=$false}
    $path=Join-Path $DataRoot ('Diagnostics/App-setup/'+[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')+'-'+[guid]::NewGuid().ToString('N')+'.json')
    Write-AtomicJson $path $receipt;Write-TidyLog ('App setup record: '+$path)
    try {
        for ($i=0;$i -lt $selected.Count;$i++) {
            if ($script:CancelRequested) {break}
            Assert-ExpectedDeviceIdentity $Scan.Identity;$entry=$selected[$i];$job=$jobs[$i]
            if (-not $entry.Needed) {$job.Status='Already installed';Write-TidyLog ($entry.Label+': already installed; skipped.');Write-AtomicJson $path $receipt;continue}
            $job.Status='Attempting';Write-AtomicJson $path $receipt;$installAttempted=$false
            try {
                if ($entry.Kind -ceq 'Restore') {
                    Set-TidyProgress 'RestoringApp' $entry.Id
                    $job.Record=Invoke-MaintenancePlan $fresh @($entry.Operations) $BackupRoot
                    $saved=Read-MaintenanceRecord $job.Record
                    $job.Status=if (@($saved.Operations | Where-Object Status -CNE 'Done').Count) {'Stopped / not confirmed'} else {'Restored'}
                }
                else {
                    $apk=Get-PinnedApk $entry.DefinitionId (Join-Path $DataRoot 'Downloads')
                    if ($script:CancelRequested) {break}
                    $installAttempted=$true
                    $job.Record=Install-KnownLauncher $fresh $entry.DefinitionId $apk (Join-Path $DataRoot 'Install-receipts') -SkipExisting
                    $job.Status=if ($job.Record) {'Installed'} else {'Already installed'}
                }
                Write-TidyLog ($entry.Label+': '+$job.Status+'.')
            } catch {
                $job.Status=if ($script:CancelRequested) {'Stopped / not confirmed'} else {'Failed'};$job.Error=$_.Exception.Message;Write-AtomicJson $path $receipt;Write-TidyLog ($entry.Label+': '+$job.Error)
                if ($installAttempted -or $_.Exception.Data['AdbConnectionFailure'] -or $_.Exception.Message -match '(?i)(device offline|device.*not found|no devices/emulators found|transport.*(?:closed|error)|ADB.*timed? out)') {throw}
                # A failed download can leave independent selected apps available.
                Assert-ExpectedDeviceIdentity $Scan.Identity
                if ($script:CancelRequested) {break}
            }
            Write-AtomicJson $path $receipt
        }
    } finally {
        foreach ($job in $jobs) {if ($job.Status -in @('Pending','Attempting')) {$job.Status='Stopped / not confirmed'}}
        $receipt.Finished=(@($jobs | Where-Object {$_.Status -notin @('Restored','Installed','Already installed')}).Count -eq 0)
        Write-AtomicJson $path $receipt
        Write-TidyLog ('App setup: '+(@($jobs | Where-Object Status -EQ 'Installed').Count)+' installed; '+(@($jobs | Where-Object Status -EQ 'Restored').Count)+' restored; '+(@($jobs | Where-Object Status -EQ 'Already installed').Count)+' already installed; '+(@($jobs | Where-Object {$_.Status -in @('Failed','Stopped / not confirmed')}).Count)+' failed/stopped. No existing APK was replaced.')
    }
    return $path
}

function Show-RequestedAppSetupReview($Plan) {
    $dialog=New-DwellDialog;$dialog.Text='Install and restore apps';$dialog.Size=New-Object Drawing.Size(940,560);$dialog.MinimumSize=New-Object Drawing.Size(800,480);$dialog.StartPosition='CenterParent';$dialog.Font=$script:Form.Font
    $dialog.Add_Shown({param($sender,$event) Fit-WindowToDesktop $sender})
    $layout=New-Object Windows.Forms.TableLayoutPanel;$layout.Dock='Fill';$layout.Padding='12,10,12,8';$layout.ColumnCount=1;$layout.RowCount=4
    Add-PixelRow $layout 65;Add-PercentRow $layout 100;Add-PixelRow $layout 125;Add-PixelRow $layout 48;$dialog.Controls.Add($layout)
    $intro=New-Text 'Tick what you want, then Apply setup. Missing apps download and install automatically. Existing versions and data stay. Selected disabled apps are restored with Undo records; newly installed apps can be removed through App settings.';$intro.AutoSize=$false;$intro.Dock='Fill';$layout.Controls.Add($intro,0,0)
    $grid=New-Object Windows.Forms.DataGridView;$grid.Dock='Fill';$grid.AllowUserToAddRows=$false;$grid.AllowUserToDeleteRows=$false;$grid.AllowUserToResizeRows=$false;$grid.RowHeadersVisible=$false;$grid.AutoGenerateColumns=$false;$grid.MultiSelect=$false;$grid.SelectionMode='FullRowSelect';$grid.AutoSizeColumnsMode='Fill';$grid.RowTemplate.Height=30
    $check=New-Object Windows.Forms.DataGridViewCheckBoxColumn;$check.Name='Pick';$check.HeaderText='';$check.FillWeight=12;$null=$grid.Columns.Add($check)
    foreach ($item in @(@('App','App',42),@('State','Action / current state',65))) {$c=New-Object Windows.Forms.DataGridViewTextBoxColumn;$c.Name=$item[0];$c.HeaderText=$item[1];$c.FillWeight=$item[2];$c.ReadOnly=$true;$null=$grid.Columns.Add($c)}
    Register-DwellGridDataErrors $grid 'RequestedSetupGrid'
    foreach ($entry in $Plan.Entries) {
        $index=$grid.Rows.Add();$view=$grid.Rows[$index];$view.Tag=$entry
        [DwellGridCellBridge]::SetChecked($view.Cells['Pick'],[bool]$entry.Needed)
        [DwellGridCellBridge]::SetText($view.Cells['App'],[string]$entry.Label)
        [DwellGridCellBridge]::SetText($view.Cells['State'],[string]$entry.State)
        $view.Cells['Pick'].ReadOnly=(-not $entry.Needed -or -not $entry.Available)
    }
    $layout.Controls.Add($grid,0,1);$detail=New-Reader;$layout.Controls.Add($detail,0,2)
    $buttons=New-Flow;$apply=New-Object DwellButton;$apply.Text='Apply setup';$apply.Width=170;$apply.Height=34;$apply.DialogResult='OK';$apply.Enabled=(@($Plan.Entries | Where-Object Needed).Count -gt 0)
    $cancel=New-Object DwellButton;$cancel.Text='Cancel';$cancel.Width=110;$cancel.Height=34;$cancel.DialogResult='Cancel';$buttons.Controls.AddRange(@($apply,$cancel));$layout.Controls.Add($buttons,0,3);$dialog.CancelButton=$cancel;$dialog.AcceptButton=$cancel
    $grid.Add_CurrentCellDirtyStateChanged({if ($grid.IsCurrentCellDirty) {$null=$grid.CommitEdit([Windows.Forms.DataGridViewDataErrorContexts]::Commit)}})
    $grid.Add_SelectionChanged({if ($grid.SelectedRows.Count) {$detail.Text=$grid.SelectedRows[0].Tag.Detail}})
    Set-TidyTheme $dialog
    try {
        if ($grid.Rows.Count) {$grid.Rows[0].Selected=$true;$detail.Text=$grid.Rows[0].Tag.Detail}
        if ($dialog.ShowDialog($script:Form) -ne 'OK') {return}
        $null=$grid.EndEdit()
        foreach ($row in $grid.Rows) {if ($row.Tag.Needed -and $row.Tag.Available -and $row.Cells['Pick'].Value) {$row.Tag.Id}}
    } finally {$dialog.Dispose()}
}
function Start-RequestedAppSetup {
    $fresh=Get-ReviewedDeviceScan;$plan=New-RequestedAppSetupPlan $fresh
    $ids=@(Show-RequestedAppSetupReview $plan)
    if (-not $ids.Count -or $script:CancelRequested) {Write-TidyLog 'App setup cancelled or nothing selected. No TV change was sent.';return}
    try {$null=Invoke-RequestedAppSetup $fresh $plan $ids $script:DataRoot $script:BackupRoot}
    finally {$script:LastChange=[DateTime]::UtcNow;$null=Refresh-AfterDeviceChange $fresh.Identity 'App setup'}
}
