# Read-only summaries and explicit TV app-settings navigation.
function ConvertFrom-DataStorage([string]$Text) {
    $unknown=[pscustomobject]@{State='Unknown';TotalBytes=$null;FreeBytes=$null;FreePercent=$null}
    if ($Text -match '(?i)(permission denied|error:|unknown option|not found)' -or $Text -notmatch '(?m)^Filesystem\s+') {return $unknown}
    $numeric=($Text -match '(?m)^Filesystem\s+1K-blocks\s+Used\s+(?:Available|Avail)\b')
    $readable=($Text -match '(?m)^Filesystem\s+Size\s+Used\s+(?:Free|Available|Avail)\b')
    if (-not $numeric -and -not $readable) {return $unknown}
    $rows=@($Text -split "`n" | Where-Object {$_ -match '^\s*\S+\s+\S+\s+\S+\s+\S+' -and ($_.Trim() -split '\s+')[0] -ne 'Filesystem' -and (($_.Trim() -split '\s+')[0] -eq '/data' -or ($_.Trim() -split '\s+')[-1] -eq '/data')})
    if ($rows.Count -ne 1) {return $unknown}
    $parts=$rows[0].Trim() -split '\s+'
    function Convert-StorageField([string]$Value,[bool]$Kilobytes) {
        if ($Kilobytes -and $Value -match '^\d+$') {return [double]::Parse($Value,[Globalization.CultureInfo]::InvariantCulture)*1024}
        if (-not $Kilobytes -and $Value -match '^(\d+(?:\.\d+)?)([KMGT])(?:i?B)?$') {
            $number=[double]::Parse($Matches[1],[Globalization.CultureInfo]::InvariantCulture);$power=@{K=1;M=2;G=3;T=4}[$Matches[2]]
            return $number*[Math]::Pow(1024,$power)
        };return $null
    }
    $total=Convert-StorageField $parts[1] $numeric;$free=Convert-StorageField $parts[3] $numeric
    if ($null -eq $total -or $null -eq $free -or $total -le 0 -or $free -lt 0 -or $free -gt $total) {return $unknown}
    return [pscustomobject]@{State='Reported';TotalBytes=[long]$total;FreeBytes=[long]$free;FreePercent=[Math]::Round($free/$total*100,1)}
}
function Format-StorageBytes([long]$Bytes) {
    if ($Bytes -ge 1GB) {return ($Bytes/1GB).ToString('0.0',[Globalization.CultureInfo]::InvariantCulture)+' GB'}
    return ($Bytes/1MB).ToString('0',[Globalization.CultureInfo]::InvariantCulture)+' MB'
}
function Format-ScanSummary($Scan) {
    $storage=ConvertFrom-DataStorage $Scan.Storage
    $disk=if ($storage.State -eq 'Reported') {(Format-StorageBytes $storage.FreeBytes)+' free storage'} else {'Storage unreadable'}
    $available=[regex]::Match($Scan.Memory,'(?m)^MemAvailable:\s+(\d+)\s+kB\s*$')
    $ram=if ($available.Success) {([Math]::Round([double]$available.Groups[1].Value/1024)).ToString()+' MB available RAM'} else {'Available RAM unreadable'}
    $when=try {[DateTimeOffset]::Parse($Scan.ScannedAt,[Globalization.CultureInfo]::InvariantCulture).LocalDateTime.ToString('HH:mm:ss')} catch {'time unavailable'}
    return "$($Scan.Identity.Model)  |  Android $($Scan.Identity.Android), API $($Scan.Identity.SDK)  |  $($Scan.Rows.Count) installed apps`r`n$disk  |  $ram  |  Last scan $when"
}
function ConvertFrom-AccessibilityRuntime([string]$Text) {
    $unknown=[pscustomobject]@{State='Unknown';BoundCount=$null;Labels=@()}
    if ($Text -notmatch 'ACCESSIBILITY MANAGER' -or $Text -match '(?i)(permission denial|permission denied|exception|error:)') {return $unknown}
    if ([regex]::Matches($Text,'(?m)^\s*User state\[attributes:\{id=0,\s*currentUser=true').Count -ne 1) {return $unknown}
    # Android 5.1 / 9 dump only labels for these bound services. Do not infer package identity.
    $blocks=@([regex]::Matches($Text,'(?ms)^\s*User state\[attributes:\{id=(\d+),\s*currentUser=(true|false)[^\r\n]*\}\s*\r?\n\s*services:\{(.*?)\}\]\s*(?=User state\[|Window\[|\z)'))
    $current=@($blocks | Where-Object {$_.Groups[1].Value -eq '0' -and $_.Groups[2].Value -eq 'true'})
    if ($current.Count -ne 1) {return $unknown}
    $body=$current[0].Groups[3].Value.Trim()
    if (-not $body) {return [pscustomobject]@{State='Reported';BoundCount=0;Labels=@()}}
    $services=@([regex]::Matches($body,'(?s)Service\[label=(.*?),\s*feedbackType.*?,\s*notificationTimeout=\d+\]'))
    if (-not $services.Count) {return $unknown}
    $left=[regex]::Replace($body,'(?s)Service\[label=(.*?),\s*feedbackType.*?,\s*notificationTimeout=\d+\]','').Trim(" ,`r`n`t".ToCharArray())
    if ($left) {return $unknown}
    return [pscustomobject]@{State='Reported';BoundCount=$services.Count;Labels=@($services | ForEach-Object {$_.Groups[1].Value.Trim()})}
}
function Get-AccessibilityRuntimeText {
    try {$answer=Invoke-TV 'dumpsys accessibility' -AllowFailure;$runtime=if ($answer.Code -eq 0 -and -not $answer.Error) {ConvertFrom-AccessibilityRuntime $answer.Out} else {ConvertFrom-AccessibilityRuntime ''}}
    catch {$runtime=ConvertFrom-AccessibilityRuntime ''}
    if ($runtime.State -ne 'Reported') {return 'Runtime accessibility: unreadable or an unrecognised format. A saved service entry alone does not prove it is running.'}
    if ($runtime.BoundCount -eq 0) {return 'Runtime accessibility: the current user 0 dump reports no bound services. If Projectivy is listed above, review its accessibility switch on the TV and test Home again.'}
    return 'Runtime accessibility: '+$runtime.BoundCount+' bound service(s), labelled '+($runtime.Labels -join ', ')+'. Package identities are unconfirmed in this label-only format; test Home separately.'
}
function Open-InstalledAppSettings($Scan,[string]$Package) {
    Assert-PackageName $Package;Assert-ExpectedDeviceIdentity $Scan.Identity
    if (-not @($Scan.Rows | Where-Object Package -CEQ $Package).Count) {throw 'That package is outside the reviewed installed inventory.'}
    $meta=Get-LivePackageMetadata $Package
    if (-not $meta.Installed -or -not $meta.DetailsRead) {throw 'The installed app could not be checked. Scan again before opening its settings.'}
    Assert-ExpectedDeviceIdentity $Scan.Identity
    $answer=Invoke-TV "am start -a android.settings.APPLICATION_DETAILS_SETTINGS -d package:$Package" -AllowFailure
    Assert-ExpectedDeviceIdentity $Scan.Identity
    if ($answer.Code -ne 0 -or ($answer.Out+' '+$answer.Error) -match '(?i)(error:|exception|unable to resolve|permission deni)') {throw 'Fire OS did not open that app settings screen. Use TV Settings > Applications > Manage Installed Applications.'}
    Write-TidyLog "App settings requested for $Package. Check the TV. Clear Cache and Clear Data are separate choices; Clear Data removes saved app information. Nothing was cleared by this tool."
}
