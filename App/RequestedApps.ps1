# Exact requested app identities, with an optional PC-only binding for a different TV variant.
$script:RequestedApps=@()
$script:LastRequestedNameRead=$null
$script:RequestBindingRoot=$null
$script:RequestBindings=@{}
$script:RequestBindingIdentity=$null
$script:FreeviewNameCache=@{};$script:FreeviewDisplayNames=@{};$script:FreeviewDisplayIdentity=$null
$script:FreeviewReadOnly=@{};$script:FreeviewSharedReview=@{};$script:FreeviewDiscoveryStamps=@{}
function Import-RequestedApps([string]$Path) {
    $data=Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($data.schema -ne 1) {throw 'Unknown requested-app list.'}
    $ids=@{};$packages=@{}
    foreach ($item in $data.apps) {
        if ($item.id -notmatch '^[a-z][a-z0-9-]+$' -or $ids.ContainsKey($item.id)) {throw 'Invalid or duplicate requested app.'};$ids[$item.id]=$true
        foreach ($name in $item.packages) {Assert-PackageName $name;if ($packages.ContainsKey($name)) {throw 'A package belongs to two requested apps.'};$packages[$name]=$true}
    }
    $script:RequestedApps=@($data.apps)
}
function Get-RequestedAppDefinition([string]$Id) {
    $found=@($script:RequestedApps | Where-Object id -CEQ $Id)
    if ($found.Count -ne 1) {throw 'Unknown requested app.'};return $found[0]
}
function Read-RequestedBindings($Identity) {
    $script:RequestBindings=@{};$script:RequestBindingIdentity=$Identity
    if (-not $script:RequestBindingRoot) {return}
    $path=Join-Path $script:RequestBindingRoot ($Identity.Id+'.json')
    if (-not (Test-Path -LiteralPath $path)) {return}
    try {
        $saved=Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($saved.schema -ne 1 -or $saved.Identity.Id -cne $Identity.Id -or $saved.Identity.Fingerprint -cne $Identity.Fingerprint) {return}
        $map=@{};$ids=@{}
        foreach ($binding in $saved.Bindings) {
            $null=Get-RequestedAppDefinition $binding.Id;Assert-PackageName $binding.Package
            if ($map.ContainsKey($binding.Package) -or $ids.ContainsKey($binding.Id) -or (Get-HardProtection $binding.Package)) {throw 'Invalid requested-app binding.'}
            $map[$binding.Package]=$binding.Id;$ids[$binding.Id]=$true
        };$script:RequestBindings=$map
    } catch {Write-TidyLog 'An unreadable requested-app match was ignored. No package was guessed.'}
}
function Get-RequestedAppRole([string]$Package,$Identity) {
    foreach ($item in $script:RequestedApps) {if ($Package -cin $item.packages) {return $item}}
    if ($null -ne $Identity -and $null -ne $script:RequestBindingIdentity -and
        $Identity.Id -ceq $script:RequestBindingIdentity.Id -and $Identity.Fingerprint -ceq $script:RequestBindingIdentity.Fingerprint -and $script:RequestBindings.ContainsKey($Package)) {
        return Get-RequestedAppDefinition $script:RequestBindings[$Package]
    };return $null
}
function Get-FreeviewApkMatch($Read,[switch]$AllowSharedDisplay) {
    $aliases=@('freeviewprogrammeguide','freeviewprogramguide','freeviewguide','freeviewtvguide','freeviewplay','explorefreeviewplay')
    $apps=@($Read.Info.ApplicationLabels | Where-Object {(ConvertTo-RequestedNameToken $_) -cin $aliases})
    $launchers=@($Read.Info.Entries | Where-Object {'android.intent.action.MAIN' -cin $_.Actions -and @($_.Categories | Where-Object {$_ -cin @('android.intent.category.LAUNCHER','android.intent.category.LEANBACK_LAUNCHER')}).Count})
    $matched=@($launchers | Where-Object {@($_.Labels | Where-Object {(ConvertTo-RequestedNameToken $_) -cin $aliases}).Count})
    $other=@($launchers | Where-Object {-not @($_.Labels | Where-Object {(ConvertTo-RequestedNameToken $_) -cin $aliases}).Count})
    # A label on one tile must not select a shared host with other launcher apps.
    if ((-not $apps.Count -and -not $matched.Count) -or ($other.Count -and -not $AllowSharedDisplay)) {return $null}
    $component=''
    if ($matched.Count -eq 1) {
        $name=$matched[0].Name
        if ($name.StartsWith('.')) {$name=$Read.Package+$name} elseif ($name -notmatch '\.') {$name=$Read.Package+'.'+$name}
        if ($name -notmatch '^[A-Za-z_][A-Za-z0-9_.$]+$') {throw 'The Freeview activity name is unreadable.'}
        $component=$Read.Package+'/'+$name
    }
    $otherNames=@($other | ForEach-Object {$_.Labels} | Where-Object {$_} | Select-Object -Unique)
    $unreadableOther=@($other | Where-Object {-not @($_.Labels | Where-Object {$_}).Count}).Count -gt 0
    return [pscustomobject]@{Id='freeview';Package=$Read.Package;Component=$component;ApkPath=$Read.ApkPath;Sha256=$Read.Sha256;ApplicationLabels=@($Read.Info.ApplicationLabels);SharedHost=($other.Count -gt 0);OtherLauncherNames=$otherNames;UnreadableOtherLauncher=$unreadableOther;Source=$(if ($apps.Count) {'Application name in installed APK'} else {'Launcher entry name in installed APK'})}
}
function Get-InstalledFreeviewDisplayName([string]$Package,$Identity) {
    if ($null -ne $Identity -and $null -ne $script:FreeviewDisplayIdentity -and $Identity.Id -ceq $script:FreeviewDisplayIdentity.Id -and $Identity.Fingerprint -ceq $script:FreeviewDisplayIdentity.Fingerprint -and $script:FreeviewDisplayNames.ContainsKey($Package)) {return $script:FreeviewDisplayNames[$Package]}
    return ''
}
function Get-FreeviewReadOnlyReason([string]$Package,$Identity) {
    if ((Get-InstalledFreeviewDisplayName $Package $Identity) -and $script:FreeviewReadOnly.ContainsKey($Package)) {return $script:FreeviewReadOnly[$Package]};return ''
}
function Get-FreeviewSharedReview([string]$Package,$Identity) {
    if ((Get-InstalledFreeviewDisplayName $Package $Identity) -and $script:FreeviewSharedReview.ContainsKey($Package)) {return $script:FreeviewSharedReview[$Package]};return ''
}
function Register-FreeviewObservation($Match,$Scan) {
    $script:FreeviewDisplayNames[$Match.Package]='Freeview Programme Guide'
    $script:FreeviewSharedReview.Remove($Match.Package)
    try {Assert-RequestedBindingPackage $Match.Package $Scan}
    catch {Assert-ScanContinue;Assert-ExpectedDeviceIdentity $Scan.Identity;$script:FreeviewReadOnly[$Match.Package]=$_.Exception.Message;return $false}
    if ($Match.PSObject.Properties['SharedHost'] -and $Match.SharedHost) {
        $names=@(if ($Match.PSObject.Properties['OtherLauncherNames']) {@($Match.OtherLauncherNames)})
        if (-not $names.Count -or ($Match.PSObject.Properties['UnreadableOtherLauncher'] -and $Match.UnreadableOtherLauncher)) {$script:FreeviewReadOnly[$Match.Package]='Freeview shares this app with launcher entries whose names could not all be read. The whole app stays protected.';return $false}
        $script:FreeviewReadOnly.Remove($Match.Package)
        $script:FreeviewSharedReview[$Match.Package]='Also turns off: '+($names -join ', ')+'. Select manually if you do not use these features. Saved data stays; Undo restores the app.'
        return $false
    }
    $script:FreeviewReadOnly.Remove($Match.Package);return $true
}
function Find-InstalledFreeview($Scan) {
    # App-name identification is part of a read-only scan, independent of the
    # Apps & DNS checkbox. Only a PC match is saved; it sends no TV changes.
    if (-not $script:RequestBindingRoot) {return $false}
    if ($null -eq $script:FreeviewDisplayIdentity -or $script:FreeviewDisplayIdentity.Id -cne $Scan.Identity.Id -or $script:FreeviewDisplayIdentity.Fingerprint -cne $Scan.Identity.Fingerprint) {$script:FreeviewDisplayNames=@{};$script:FreeviewReadOnly=@{};$script:FreeviewSharedReview=@{}}
    $script:FreeviewDisplayIdentity=$Scan.Identity
    $definition=Get-RequestedAppDefinition 'freeview'
    $candidates=@($Scan.Rows | Where-Object {$_.Package -cnotin $definition.packages -and ($_.Package -match '(?i)(freeview|fvp|^com\.vewd\.)' -or ($script:RequestBindings.ContainsKey($_.Package) -and $script:RequestBindings[$_.Package] -ceq 'freeview')) -and -not (Get-HardProtection $_.Package)} | Sort-Object Package)
    if ($candidates.Count -gt 24) {$candidates=@($candidates | Select-Object -First 24)}
    Set-TidyProgress 'IdentifyingFreeview';$matches=@()
    foreach ($row in $candidates) {
        Assert-ScanContinue;Assert-ExpectedDeviceIdentity $Scan.Identity
        $script:FreeviewDisplayNames.Remove($row.Package)
        try {
            $cacheKey='';$metadata=$row.Metadata
            if ($null -ne $metadata -and $metadata.PSObject.Properties['CodePath'] -and $metadata.PSObject.Properties['LastUpdateTime'] -and $metadata.CodePath -and $metadata.LastUpdateTime) {$cacheKey=$Scan.Identity.Id+'|'+$Scan.Identity.Fingerprint+'|'+$row.Package+'|'+$metadata.Version+'|'+$metadata.CodePath+'|'+$metadata.LastUpdateTime}
            if ($cacheKey -and $script:FreeviewNameCache.ContainsKey($cacheKey)) {$read=$script:FreeviewNameCache[$cacheKey]}
            else {
                $read=Get-InstalledApkNames $Scan.Identity $row.Package
                if ($cacheKey) {if ($script:FreeviewNameCache.Count -ge 64) {$script:FreeviewNameCache.Clear()};$script:FreeviewNameCache[$cacheKey]=$read}
            }
            $match=Get-FreeviewApkMatch $read -AllowSharedDisplay
            if ($null -eq $match) {continue}
            if (Register-FreeviewObservation $match $Scan) {$matches+=@($match)}
        } catch {
            Assert-ScanContinue;Assert-ExpectedDeviceIdentity $Scan.Identity
            Write-TidyLog ('Freeview name check: '+$row.Package+' - '+$_.Exception.Message)
        }
    }
    # A verified shared/protected guide still answers the name lookup. Do not
    # pull every unrelated APK again merely because this package cannot be disabled.
    $identified=@($Scan.Rows | Where-Object {$script:FreeviewDisplayNames.ContainsKey($_.Package)})
    if (-not $matches.Count -and -not $identified.Count) {
        $stamp=Get-Sha256 (($Scan.Identity.Id+'|'+$Scan.Identity.Fingerprint+'|')+(@($Scan.Rows | Sort-Object Package | ForEach-Object {$m=$_.Metadata;$_.Package+'|'+$(if ($null -ne $m) {$m.Version+'|'+$m.CodePath+'|'+$m.LastUpdateTime} else {''})}) -join ';'))
        if (-not $script:FreeviewDiscoveryStamps.ContainsKey($stamp)) {
            $script:LastRequestedNameRead=$null
            try {
                $null=Find-RequestedAppByName $Scan 'freeview' -LaunchableOnly -MaxPackages 64
                $script:FreeviewDiscoveryStamps[$stamp]=$true
            } catch {Assert-ScanContinue;Assert-ExpectedDeviceIdentity $Scan.Identity;Write-TidyLog ('Freeview extended lookup: '+$_.Exception.Message)}
            if ($null -ne $script:LastRequestedNameRead -and $script:LastRequestedNameRead.Identity.Id -ceq $Scan.Identity.Id -and $script:LastRequestedNameRead.Identity.Fingerprint -ceq $Scan.Identity.Fingerprint) {
                $script:FreeviewDiscoveryStamps[$stamp]=$true
                foreach ($m in $script:LastRequestedNameRead.Matches) {if (Register-FreeviewObservation $m $Scan) {$matches+=@($m)}}
            }
        }
    }
    if ($matches.Count -ne 1) {if ($matches.Count -gt 1) {Write-TidyLog 'More than one optional package matches the Freeview guide name. No automatic PC match was changed.'};return $false}
    $match=$matches[0];Read-RequestedBindings $Scan.Identity
    if ($script:RequestBindings.ContainsKey($match.Package) -and $script:RequestBindings[$match.Package] -ceq 'freeview') {return $false}
    if ($script:RequestBindings.ContainsKey($match.Package)) {Write-TidyLog 'The Freeview name matches a different saved app choice. Review that PC match first.';return $false}
    # Re-read an unseen match before saving; cached metadata never authorises a
    # new package binding by itself.
    Assert-RequestedBindingPackage $match.Package $Scan
    $again=Get-InstalledApkNames $Scan.Identity $match.Package
    if ($again.Sha256 -cne $match.Sha256 -or $again.ApkPath -cne $match.ApkPath -or $null -eq (Get-FreeviewApkMatch $again)) {throw 'The Freeview app changed during identification. No PC match was saved.'}
    $bindings=@(foreach ($pkg in $script:RequestBindings.Keys) {if ($script:RequestBindings[$pkg] -cne 'freeview') {[pscustomobject]@{Id=$script:RequestBindings[$pkg];Package=$pkg}}})
    $bindings+=@([pscustomobject]@{Id='freeview';Package=$match.Package})
    Assert-ScanContinue;Assert-ExpectedDeviceIdentity $Scan.Identity
    Write-AtomicJson (Join-Path $script:RequestBindingRoot ($Scan.Identity.Id+'.json')) ([pscustomobject]@{schema=1;Identity=$Scan.Identity;Bindings=$bindings})
    Read-RequestedBindings $Scan.Identity
    Write-TidyLog ('Freeview Programme Guide identified: '+$match.Package+'. Added to app suggestions; no TV change made.')
    return $true
}
function Assert-RequestedBindingPackage([string]$Package,$Scan) {
    Assert-PackageName $Package
    $meta=Get-LivePackageMetadata $Package;$active=Get-ActiveAccessibilityPackages
    if ((Get-HardProtection $Package) -or $Package -in $Scan.HomeCandidates -or $active.ContainsKey($Package) -or
        -not $meta.Installed -or -not $meta.DetailsRead -or $meta.Uid -lt 10000 -or $meta.Persistent -or $meta.InputHardware -or $meta.SystemUid -or $meta.State -lt 0) {
        throw 'This is a protected Home, input, accessibility or system component. It cannot be matched as an optional app.'
    }
}
function ConvertFrom-RequestedLaunchLog([string]$Text) {
    $result=[pscustomobject]@{State='Unknown';Events=@()}
    if ($Text -match '(?im)(permission deni|unable to open log|unknown option|error:)') {return $result}
    if (-not $Text.Trim()) {$result.State='Reported';return $result}
    $events=@();$hash=[Security.Cryptography.SHA256]::Create()
    try {
        foreach ($line in @($Text -split "`n")) {
            if ($line -notmatch '\b(?:ActivityManager|ActivityTaskManager)\s*:\s*START u0 \{') {continue}
            # Only direct app-list launches, never arbitrary VIEW links or Home requests.
            if ($line -notmatch '\bact=android\.intent\.action\.MAIN\b' -or $line -notmatch '\bcat=\[[^\]]*\bandroid\.intent\.category\.(?:LEANBACK_)?LAUNCHER(?=\s|\])[^\]]*\]') {continue}
            if ($line -notmatch '\bcmp=([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)+)/([A-Za-z0-9_.$]+)(?:\s|\})') {continue}
            $package=$Matches[1];$component=$package+'/'+$Matches[2];Assert-PackageName $package
            $token=([BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($line.Trim())))).Replace('-','').ToLowerInvariant()
            $events+=@([pscustomobject]@{Package=$package;Component=$component;Token=$token})
        }
    } finally {$hash.Dispose()}
    # Header-only/recognised Android logs can validly have no launch event.
    if ($events.Count -or $Text -match '(?m)^--------- beginning of |^\d\d-\d\d \d\d:\d\d:\d\d') {$result.State='Reported';$result.Events=$events}
    return $result
}
function Get-RequestedLaunchSnapshot($Identity) {
    Assert-ExpectedDeviceIdentity $Identity
    try {
        $r=Invoke-TV "logcat -d -v threadtime -t 160 ActivityManager:I ActivityTaskManager:I '*:S'" -AllowFailure
        $snapshot=if ($r.Code -eq 0 -and -not $r.Error) {ConvertFrom-RequestedLaunchLog $r.Out} else {ConvertFrom-RequestedLaunchLog 'Error: unreadable'}
    } catch {$snapshot=ConvertFrom-RequestedLaunchLog 'Error: unreadable'}
    Assert-ExpectedDeviceIdentity $Identity;return $snapshot
}
function Get-RequestedLaunchCandidate($Before,$After) {
    if ($null -eq $Before -or $Before.State -cne 'Reported' -or $After.State -cne 'Reported') {return $null}
    $tokens=@($Before.Events | ForEach-Object Token)
    $new=@($After.Events | Where-Object Token -CNotIn $tokens)
    if (-not $new.Count) {return $null}
    if (@($new | ForEach-Object Component | Select-Object -Unique).Count -ne 1) {throw 'More than one app was launched from the apps list during identification. Open only What should I watch? and retry.'}
    return $new[-1]
}
function New-RequestedAppBinding($Scan,[string]$Id,$LaunchBefore=$null) {

    $null=Get-RequestedAppDefinition $Id;Assert-ExpectedDeviceIdentity $Scan.Identity
    $foreground=Get-TVForegroundActivity
    if ($foreground.State -ne 'Reported') {throw 'Open the requested app on the TV, then identify it again. Its foreground activity is unreadable or ambiguous.'}
    $candidate=$null
    if ($null -ne $LaunchBefore) {$candidate=Get-RequestedLaunchCandidate $LaunchBefore (Get-RequestedLaunchSnapshot $Scan.Identity)}
    $package=if ($null -ne $candidate) {$candidate.Package} else {$foreground.Package}
    $component=if ($null -ne $candidate) {$candidate.Component} else {$foreground.Component}
    $known=Get-RequestedAppRole $package $null
    if ($null -ne $known -and $known.id -cne $Id) {throw ('That package already belongs to '+$known.label+'. Open the requested app on the TV before matching it.')}
    Assert-RequestedBindingPackage $package $Scan
    Assert-ExpectedDeviceIdentity $Scan.Identity
    return [pscustomobject]@{Id=$Id;Package=$package;Component=$component;Evidence=$(if ($null -ne $candidate) {'Launcher event'} else {'Foreground'});EventToken=$(if ($null -ne $candidate) {$candidate.Token} else {''});Foreground=$foreground.Component;Identity=[pscustomobject]@{Id=$Scan.Identity.Id;Fingerprint=$Scan.Identity.Fingerprint}}
}
function Save-RequestedAppBinding($Binding,$Scan) {
    $null=Get-RequestedAppDefinition $Binding.Id
    if ($Binding.Identity.Id -cne $Scan.Identity.Id -or $Binding.Identity.Fingerprint -cne $Scan.Identity.Fingerprint -or -not $script:RequestBindingRoot) {throw 'The requested-app match belongs to another TV/build or has no PC save folder.'}
    Assert-ExpectedDeviceIdentity $Scan.Identity
    Assert-RequestedBindingPackage $Binding.Package $Scan
    if ($Binding.PSObject.Properties['Evidence'] -and $Binding.Evidence -ceq 'Installed label') {
        $read=Get-InstalledApkNames $Scan.Identity $Binding.Package
        $match=Get-RequestedApkMatch $read $Binding.Id
        if ($null -eq $match -or $match.ApkPath -cne $Binding.ApkPath -or $match.Sha256 -cne $Binding.ApkSha256 -or $match.Component -cne $Binding.Component) {throw 'The installed app or its label changed during review. No match was saved.'}
    } else {
    $foreground=Get-TVForegroundActivity
    if ($Binding.PSObject.Properties['Evidence'] -and $Binding.Evidence -ceq 'Launcher event') {
        $snapshot=Get-RequestedLaunchSnapshot $Scan.Identity
        if ($snapshot.State -cne 'Reported' -or -not @($snapshot.Events).Count -or $snapshot.Events[-1].Token -cne $Binding.EventToken -or $snapshot.Events[-1].Component -cne $Binding.Component -or $foreground.State -cne 'Reported' -or $foreground.Component -cne $Binding.Foreground) {throw 'The app-list launch or foreground changed during review. Identify the app again; no match was saved.'}
    } elseif ($foreground.State -ne 'Reported' -or $foreground.Component -cne $Binding.Component -or $foreground.Package -cne $Binding.Package) {throw 'The foreground app changed during the match review. Open it again and identify it afresh.'}
    }
    Read-RequestedBindings $Scan.Identity
    $bindings=@(foreach ($package in $script:RequestBindings.Keys) {if ($script:RequestBindings[$package] -ne $Binding.Id -and $package -cne $Binding.Package) {[pscustomobject]@{Id=$script:RequestBindings[$package];Package=$package}}})
    $bindings+=@([pscustomobject]@{Id=$Binding.Id;Package=$Binding.Package})
    Assert-ExpectedDeviceIdentity $Scan.Identity
    if ($script:CancelRequested) {throw 'App matching stopped before saving the PC choice.'}
    Write-AtomicJson (Join-Path $script:RequestBindingRoot ($Scan.Identity.Id+'.json')) ([pscustomobject]@{schema=1;Identity=$Binding.Identity;Bindings=$bindings})
    Read-RequestedBindings $Scan.Identity
}
function Get-RequestedAppsStatus($Scan) {
    foreach ($item in $script:RequestedApps) {
        $matches=@($Scan.Rows | Where-Object {$role=Get-RequestedAppRole $_.Package $Scan.Identity;($null -ne $role -and $role.id -ceq $item.id) -or ($item.id -ceq 'freeview' -and (Get-InstalledFreeviewDisplayName $_.Package $Scan.Identity))})
        $on=@($matches | Where-Object {$_.State -in @(0,1) -and -not $_.Hidden}).Count
        $off=@($matches | Where-Object {$_.State -in @(2,3,4) -or $_.Hidden}).Count
        $status=if (-not $matches.Count) {'Not identified'} else {"$on on; $off off/hidden; $($matches.Count) installed"}
        $details=if ($matches.Count) {@($matches | ForEach-Object {$_.Package+' | '+$_.StateLabel+' | '+$_.Decision}) -join "`r`n"; } else {'Not identified on this TV. For another app variant, open it on the TV and choose Identify open app.'}
        if ($item.id -ceq 'freeview') {foreach ($row in @($matches | Where-Object {$_.Decision -cin @('Protected','Optional')})) {$details+="`r`n"+$row.Package+': '+$row.Description}}
        if ($off) {$details+="`r`nDisabled/hidden apps stay installed. Some launchers keep a saved tile; a tile alone is not a reliable enabled-state check."}
        [pscustomobject]@{Id=$item.id;Label=$item.label;Status=$status;Detail=$details;Matches=$matches}
    }
}
function Remove-RequestedAppBinding($Scan,[string]$Id) {
    $null=Get-RequestedAppDefinition $Id;Assert-ExpectedDeviceIdentity $Scan.Identity
    if (-not $script:RequestBindingRoot) {throw 'The PC match folder is unavailable.'}
    Read-RequestedBindings $Scan.Identity
    $bindings=@(foreach ($package in $script:RequestBindings.Keys) {if ($script:RequestBindings[$package] -cne $Id) {[pscustomobject]@{Id=$script:RequestBindings[$package];Package=$package}}})
    Assert-ExpectedDeviceIdentity $Scan.Identity
    Write-AtomicJson (Join-Path $script:RequestBindingRoot ($Scan.Identity.Id+'.json')) ([pscustomobject]@{schema=1;Identity=[pscustomobject]@{Id=$Scan.Identity.Id;Fingerprint=$Scan.Identity.Fingerprint};Bindings=$bindings})
    Read-RequestedBindings $Scan.Identity
    Write-TidyLog 'Forgot the selected PC app match. Built-in package matches and the TV are unchanged.'
}


function Initialize-ApkNameReader {
    if ('FireTvTidy.ApkNameReader2141' -as [type]) {return}
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $source=@'
using System;
using System.IO;
using System.Text;
using System.Collections.Generic;

namespace FireTvTidy {
    public sealed class ApkEntryName {
        public string Name = "";
        public string Kind = "";
        public string Target = "";
        public bool OwnLabel;
        public List<string> Labels = new List<string>();
        public List<string> Categories = new List<string>();
        public List<string> Actions = new List<string>();
    }
    public sealed class ApkNames {
        public string Package = "";
        public List<string> ApplicationLabels = new List<string>();
        public List<ApkEntryName> Entries = new List<ApkEntryName>();
    }
    // Read-only decoder for Android binary XML and simple string resources.
    // Unsupported resources stay unresolved. No APK code is loaded or executed.
    public static class ApkNameReader2141 {
        sealed class Value { public byte Type; public uint Data; public string Text = ""; }
        sealed class Chunk { public int Start, Header, End; public ushort Type; }
        sealed class XmlNode {
            public string Name = "";
            public Dictionary<string,Value> Attrs = new Dictionary<string,Value>();
        }
        static void Check(byte[] b, int p, long size, int end) {
            if (b == null || p < 0 || size < 0 || (long)p + size > end || end > b.Length)
                throw new InvalidDataException("APK resource bounds are invalid.");
        }
        static ushort U16(byte[] b, int p) { Check(b,p,2,b.Length); return (ushort)(b[p] | (b[p+1] << 8)); }
        static uint U32(byte[] b, int p) { Check(b,p,4,b.Length); return (uint)(b[p] | (b[p+1] << 8) | (b[p+2] << 16) | (b[p+3] << 24)); }
        static int I32(byte[] b, int p) { uint n=U32(b,p); if (n>Int32.MaxValue) throw new InvalidDataException("APK resource size is invalid."); return (int)n; }
        static Chunk GetChunk(byte[] b, int p, int end) {
            Check(b,p,8,end); int h=U16(b,p+2), n=I32(b,p+4);
            if(h<8 || n<h) throw new InvalidDataException("APK resource chunk is invalid.");
            Check(b,p,n,end); return new Chunk {Start=p,Header=h,End=p+n,Type=U16(b,p)};
        }
        static int Len8(byte[] b, ref int p, int end) {
            Check(b,p,1,end); int n=b[p++];
            if((n&128)!=0) {Check(b,p,1,end);n=((n&127)<<8)|b[p++];} return n;
        }
        static int Len16(byte[] b, ref int p, int end) {
            Check(b,p,2,end); int n=U16(b,p);p+=2;
            if((n&32768)!=0) {Check(b,p,2,end);n=((n&32767)<<16)|U16(b,p);p+=2;} return n;
        }
        // Android resource pools can encode UTF-16 surrogate pairs as two
        // three-byte sequences (modified UTF-8/CESU-8), unlike strict UTF-8.
        static string AndroidUtf8(byte[] b, int p, int n) {
            int end=p+n; var text=new StringBuilder();
            while(p<end) {
                int a=b[p++], value, length;
                if(a<128) {if(a==0)throw new InvalidDataException("Unexpected null in APK text.");text.Append((char)a);continue;}
                if(a>=0xc0 && a<=0xdf) {value=a&31;length=1;}
                else if(a>=0xe0 && a<=0xef) {value=a&15;length=2;}
                else if(a>=0xf0 && a<=0xf4) {value=a&7;length=3;}
                else throw new InvalidDataException("Invalid Android UTF-8 prefix.");
                if(p+length>end)throw new InvalidDataException("Truncated Android UTF-8 text.");
                for(int j=0;j<length;j++) {int c=b[p++];if((c&0xc0)!=0x80)throw new InvalidDataException("Invalid Android UTF-8 continuation.");value=(value<<6)|(c&63);}
                if((length==1 && value<128 && value!=0) || (length==2 && value<0x800) || (length==3 && (value<0x10000 || value>0x10ffff)))throw new InvalidDataException("Overlong Android UTF-8 text.");
                if(value>0xffff) {value-=0x10000;text.Append((char)(0xd800+(value>>10)));text.Append((char)(0xdc00+(value&1023)));}
                else text.Append((char)value);
            }
            string result=text.ToString();
            for(int i=0;i<result.Length;i++) {if(Char.IsHighSurrogate(result[i])) {if(i+1>=result.Length || !Char.IsLowSurrogate(result[++i]))throw new InvalidDataException("Unpaired Android text surrogate.");} else if(Char.IsLowSurrogate(result[i]))throw new InvalidDataException("Unpaired Android text surrogate.");}
            return result;
        }
        static List<string> Pool(byte[] b, Chunk c) {
            if(c.Header<28) throw new InvalidDataException("APK string pool header is invalid.");
            int count=I32(b,c.Start+8), styles=I32(b,c.Start+12), start=I32(b,c.Start+20);
            if(count>1000000 || styles>1000000 || start<c.Header) throw new InvalidDataException("APK string pool is too large or invalid.");
            Check(b,c.Start+c.Header,(long)(count+styles)*4,c.End);
            if((long)c.Header+(long)(count+styles)*4>start) throw new InvalidDataException("APK string offsets overlap the text.");
            Check(b,c.Start,start,c.End);
            bool utf8=(U32(b,c.Start+16)&256)!=0; var strings=new List<string>(count); long chars=0;
            for(int i=0;i<count;i++) {
                int off=I32(b,c.Start+c.Header+i*4);
                if((long)c.Start+start+off>c.End) throw new InvalidDataException("APK string offset is invalid.");
                int p=c.Start+start+off, n;
                if(utf8) {Len8(b,ref p,c.End);n=Len8(b,ref p,c.End);Check(b,p,(long)n+1,c.End);if(b[p+n]!=0) throw new InvalidDataException("APK string is not terminated.");}
                else {n=Len16(b,ref p,c.End);if(n>1000000) throw new InvalidDataException("APK string is too large.");n*=2;Check(b,p,(long)n+2,c.End);if(U16(b,p+n)!=0)throw new InvalidDataException("APK string is not terminated.");}
                string text=utf8?AndroidUtf8(b,p,n):new UnicodeEncoding(false,false,true).GetString(b,p,n);
                chars+=text.Length;if(chars>24000000)throw new InvalidDataException("APK text exceeds the read limit.");strings.Add(text);
            }
            return strings;
        }
        static string At(List<string> pool, uint index) {
            if(index==UInt32.MaxValue)return "";
            if(index>=pool.Count)throw new InvalidDataException("APK string index is invalid.");return pool[(int)index];
        }
        static void Add(Dictionary<uint,List<Value>> values, uint id, Value value) {
            List<Value> list;if(!values.TryGetValue(id,out list)){list=new List<Value>();values.Add(id,list);} if(list.Count<64)list.Add(value);
        }
        static Dictionary<uint,List<Value>> Resources(byte[] b) {
            var values=new Dictionary<uint,List<Value>>();if(b==null||b.Length==0)return values;
            Chunk root=GetChunk(b,0,b.Length);if(root.Type!=2||root.Header<12||root.End!=b.Length)throw new InvalidDataException("APK resource table is invalid.");
            List<string> globals=null;
            for(int p=root.Header;p<root.End;) {
                Chunk c=GetChunk(b,p,root.End);
                if(c.Type==1 && globals==null)globals=Pool(b,c);
                else if(c.Type==0x200) {
                    if(c.Header<284 || globals==null)throw new InvalidDataException("APK package resource header is invalid.");
                    uint package=U32(b,c.Start+8), typeOffset=c.Header>=288?U32(b,c.Start+284):0;
                    if(package>255||typeOffset>255)throw new InvalidDataException("APK resource identifier is invalid.");
                    for(int t=c.Start+c.Header;t<c.End;) {
                        Chunk type=GetChunk(b,t,c.End);
                        if(type.Type==0x201) {
                            if(type.Header<24)throw new InvalidDataException("APK type header is invalid.");
                            int count=I32(b,t+12), start=I32(b,t+16), flags=b[t+9];uint typeId=(uint)b[t+8]+typeOffset;
                            int config=I32(b,t+20);
                            if(config<4 || config>type.Header-20 || count>65536 || start<type.Header || typeId==0 || typeId>255)throw new InvalidDataException("APK type data is invalid.");
                            bool english=true;
                            if(config>=12) {int a=b[t+28], z=b[t+29];english=(a==0&&z==0)||(a==101&&z==110);}
                            int width=(flags&2)!=0?2:4;
                            if((flags&1)!=0)width=4;
                            Check(b,t+type.Header,(long)count*width,type.End);
                            if((long)type.Header+(long)count*width>start)throw new InvalidDataException("APK entry offsets overlap the values.");
                            if(english)for(int j=0;j<count;j++) {
                                int index=j;uint offset;
                                if((flags&1)!=0){index=U16(b,t+type.Header+j*4);offset=(uint)U16(b,t+type.Header+j*4+2)*4;}
                                else if((flags&2)!=0){ushort off=U16(b,t+type.Header+j*2);offset=off==65535?UInt32.MaxValue:(uint)off*4;}
                                else offset=U32(b,t+type.Header+j*4);
                                if(offset==UInt32.MaxValue)continue;
                                long ep=(long)t+start+offset;if(ep>Int32.MaxValue)throw new InvalidDataException("APK entry offset is invalid.");int e=(int)ep;Check(b,e,8,type.End);
                                int entryFlags=U16(b,e+2), size=U16(b,e);
                                // Complex bags and compact entries need another decoder; do not guess.
                                if((entryFlags&9)!=0)continue;
                                if(size<8)throw new InvalidDataException("APK entry header is invalid.");Check(b,e,size+8L,type.End);int v=e+size;
                                if(U16(b,v)<8)throw new InvalidDataException("APK value header is invalid.");
                                var value=new Value {Type=b[v+3],Data=U32(b,v+4)};
                                if(value.Type==3)value.Text=At(globals,value.Data);
                                if(value.Type==1||value.Type==3)Add(values,(package<<24)|(typeId<<16)|(uint)index,value);
                            }
                        }
                        t=type.End;
                    }
                }
                p=c.End;
            }
            return values;
        }
        static List<string> Resolve(Value v, Dictionary<uint,List<Value>> resources, HashSet<uint> visited, int depth) {
            var result=new List<string>();if(v==null||depth>12)return result;
            if(v.Type==3){if(v.Text.Length>0&&v.Text.Length<=256)result.Add(v.Text);return result;}
            if(v.Type!=1||!visited.Add(v.Data))return result;
            List<Value> next;if(resources.TryGetValue(v.Data,out next))foreach(Value n in next)foreach(string s in Resolve(n,resources,visited,depth+1))if(!result.Contains(s))result.Add(s);
            visited.Remove(v.Data);return result;
        }
        static string Literal(XmlNode n,string attr) {Value v;return n.Attrs.TryGetValue(attr,out v)&&v.Type==3?v.Text:"";}
        static Value Attr(XmlNode n,string attr) {Value v;return n.Attrs.TryGetValue(attr,out v)?v:null;}
        public static ApkNames Read(byte[] manifest,byte[] table) {
            if(manifest==null||manifest.Length>4194304||table!=null&&table.Length>67108864)throw new InvalidDataException("APK metadata exceeds the read limit.");
            Dictionary<uint,List<Value>> resources=Resources(table);var result=new ApkNames();Chunk root=GetChunk(manifest,0,manifest.Length);
            if(root.Type!=3||root.End!=manifest.Length)throw new InvalidDataException("APK manifest is not binary XML.");
            List<string> strings=null;var stack=new Stack<string>();ApkEntryName activity=null;int activityDepth=0, nodes=0;
            const string android="http://schemas.android.com/apk/res/android";
            for(int p=root.Header;p<root.End;) {
                Chunk c=GetChunk(manifest,p,root.End);if(++nodes>100000)throw new InvalidDataException("APK manifest exceeds the node limit.");
                if(c.Type==1)strings=Pool(manifest,c);
                else if(c.Type==0x102) {
                    if(strings==null||c.Header<16)throw new InvalidDataException("APK XML header is invalid.");
                    int x=p+c.Header;Check(manifest,x,20,c.End);var node=new XmlNode {Name=At(strings,U32(manifest,x+4))};
                    int start=U16(manifest,x+8), size=U16(manifest,x+10), count=U16(manifest,x+12);
                    if(start<20||size<20||count>4096)throw new InvalidDataException("APK XML attributes are invalid.");Check(manifest,x+start,(long)size*count,c.End);
                    for(int a=0;a<count;a++) {
                        int at=x+start+a*size;string ns=At(strings,U32(manifest,at)), name=At(strings,U32(manifest,at+4));
                        if(ns!=""&&ns!=android)continue;
                        bool relevant=(node.Name=="manifest"&&name=="package"&&ns=="") ||
                            (ns==android&&((name=="label"&&(node.Name=="application"||node.Name=="activity"||node.Name=="activity-alias")) ||
                            (name=="name"&&(node.Name=="activity"||node.Name=="activity-alias"||node.Name=="action"||node.Name=="category")) ||
                            (name=="targetActivity"&&node.Name=="activity-alias")));
                        if(!relevant)continue;
                        if(U16(manifest,at+12)<8)throw new InvalidDataException("APK XML value header is invalid.");
                        var v=new Value {Type=manifest[at+15],Data=U32(manifest,at+16)};if(v.Type==3)v.Text=At(strings,v.Data);
                        if(node.Attrs.ContainsKey(name))throw new InvalidDataException("APK XML attribute is duplicated.");node.Attrs.Add(name,v);
                    }
                    string parent=stack.Count==0?"":stack.Peek();
                    if(node.Name=="manifest"&&stack.Count==0)result.Package=Literal(node,"package");
                    if(node.Name=="application"&&parent=="manifest")result.ApplicationLabels=Resolve(Attr(node,"label"),resources,new HashSet<uint>(),0);
                    if((node.Name=="activity"||node.Name=="activity-alias")&&parent=="application") {
                        activity=new ApkEntryName {Name=Literal(node,"name"),Kind=node.Name,Target=Literal(node,"targetActivity"),OwnLabel=Attr(node,"label")!=null};
                        activity.Labels=activity.OwnLabel?Resolve(Attr(node,"label"),resources,new HashSet<uint>(),0):new List<string>(result.ApplicationLabels);
                        activityDepth=stack.Count+1;result.Entries.Add(activity);
                    }
                    if(activity!=null&&parent=="intent-filter") {
                        string value=Literal(node,"name");
                        if(node.Name=="category"&&!activity.Categories.Contains(value))activity.Categories.Add(value);
                        if(node.Name=="action"&&!activity.Actions.Contains(value))activity.Actions.Add(value);
                    }
                    stack.Push(node.Name);if(stack.Count>256)throw new InvalidDataException("APK XML is too deeply nested.");
                } else if(c.Type==0x103) {
                    if(strings==null||c.Header<16||stack.Count==0)throw new InvalidDataException("APK XML nesting is invalid.");Check(manifest,p+c.Header,8,c.End);
                    string name=At(strings,U32(manifest,p+c.Header+4));if(stack.Peek()!=name)throw new InvalidDataException("APK XML nesting does not match.");
                    if(activity!=null&&stack.Count==activityDepth)activity=null;stack.Pop();
                }
                p=c.End;
            }
            if(stack.Count!=0||result.Package.Length==0)throw new InvalidDataException("APK manifest is incomplete.");return result;
        }
    }
}
'@
    $null=Add-Type -TypeDefinition $source -Language CSharp
}
function Read-ApkNames([string]$Path) {
    Initialize-ApkNameReader
    $zip=[IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $manifest=@($zip.Entries | Where-Object FullName -CEQ 'AndroidManifest.xml')
        $resources=@($zip.Entries | Where-Object FullName -CEQ 'resources.arsc')
        if ($manifest.Count -ne 1 -or $resources.Count -gt 1) {throw 'APK metadata is missing or duplicated.'}
        function Read-MetadataBytes($Entry,[long]$Limit) {
            if ($null -eq $Entry) {return ,([byte[]]@())}
            if ($Entry.Length -le 0 -or $Entry.Length -gt $Limit) {throw 'APK metadata exceeds the read limit.'}
            $stream=$Entry.Open();$memory=New-Object IO.MemoryStream
            try {$stream.CopyTo($memory);if ($memory.Length -ne $Entry.Length -or $memory.Length -gt $Limit) {throw 'APK metadata read was incomplete.'};return ,($memory.ToArray())}
            finally {$stream.Dispose();$memory.Dispose()}
        }
        $m=Read-MetadataBytes $manifest[0] 4MB
        $resource=if ($resources.Count) {$resources[0]} else {$null}
        $r=Read-MetadataBytes $resource 64MB
        return [FireTvTidy.ApkNameReader2141]::Read($m,$r)
    } finally {$zip.Dispose()}
}
function Get-InstalledApkNames($Identity,[string]$Package) {
    Assert-PackageName $Package;Assert-ExpectedDeviceIdentity $Identity
    $answer=Invoke-TV ("pm path --user 0 "+$Package) -AllowFailure
    if ($answer.Code -ne 0 -or $answer.Error -or $answer.Out -match '(?i)(error:|unknown option|usage:)') {$answer=Invoke-TV ("pm path "+$Package) -AllowFailure}
    Assert-ExpectedDeviceIdentity $Identity
    if ($answer.Code -ne 0 -or $answer.Error) {throw 'Installed APK location is unreadable.'}
    $paths=@(foreach ($line in @($answer.Out -split "`n")) {
        if ($line.Trim() -match '^package:(/(?:system|vendor|product|data/app|data/asec|mnt/expand|apex|odm)/[A-Za-z0-9_./=+@~-]+\.apk)$') {$Matches[1]}
        elseif ($line.Trim()) {throw 'Installed APK location has an unexpected format.'}
    })
    if (@($paths | Where-Object {$_ -cmatch '/\.\.?(?:/|$)'}).Count) {throw 'APK paths with relative segments are not accepted.'}
    $bases=@(if ($paths.Count -eq 1) {$paths} else {$paths | Where-Object {$_ -cmatch '/base\.apk$'}})
    if ($bases.Count -ne 1) {throw 'The base APK could not be identified uniquely. Split-only resources are not guessed.'}
    $folder=Join-Path ([IO.Path]::GetTempPath()) ('firetv-tidy-name-'+[guid]::NewGuid().ToString('N'));$null=[IO.Directory]::CreateDirectory($folder);$path=Join-Path $folder 'installed.apk'
    try {
        Assert-ExpectedDeviceIdentity $Identity
        $result=Invoke-Adb -AdbArguments @('-s',$script:Target,'pull',$bases[0],$path) -AllowFailure -TimeoutSeconds 90
        Assert-ExpectedDeviceIdentity $Identity
        if ($result.Code -ne 0 -or -not (Test-Path -LiteralPath $path -PathType Leaf)) {throw 'Fire OS did not allow reading this installed APK.'}
        $info=Read-ApkNames $path
        if ($info.Package -cne $Package) {throw 'The APK manifest package differs from the scanned package. No identity was assumed.'}
        $hash=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
        Assert-ExpectedDeviceIdentity $Identity
        return [pscustomobject]@{Package=$Package;ApkPath=$bases[0];Sha256=$hash;Info=$info}
    } finally {if (Test-Path -LiteralPath $path) {Remove-Item -LiteralPath $path -Force};[IO.Directory]::Delete($folder)}
}
function ConvertTo-RequestedNameToken([string]$Name) {
    return [regex]::Replace($Name.Normalize([Text.NormalizationForm]::FormKC).ToLowerInvariant(),'[^\p{L}\p{Nd}]','')
}
function Get-RequestedApkMatch($Read,[string]$Id) {
    if ($Id -ceq 'freeview') {return Get-FreeviewApkMatch $Read}
    $definition=Get-RequestedAppDefinition $Id;$wanted=ConvertTo-RequestedNameToken $definition.label
    $apps=@($Read.Info.ApplicationLabels | Where-Object {(ConvertTo-RequestedNameToken $_) -ceq $wanted})
    $entries=@($Read.Info.Entries | Where-Object {
        'android.intent.action.MAIN' -cin $_.Actions -and
        @($_.Categories | Where-Object {$_ -cin @('android.intent.category.LAUNCHER','android.intent.category.LEANBACK_LAUNCHER')}).Count -and
        @($_.Labels | Where-Object {(ConvertTo-RequestedNameToken $_) -ceq $wanted}).Count
    })
    if (-not $apps.Count -and -not $entries.Count) {return $null}
    $component=''
    if ($entries.Count -eq 1) {
        $name=$entries[0].Name
        if ($name.StartsWith('.')) {$name=$Read.Package+$name} elseif ($name -notmatch '\.') {$name=$Read.Package+'.'+$name}
        if ($name -notmatch '^[A-Za-z_][A-Za-z0-9_.$]+$') {throw 'The app label matched, but its activity name is invalid.'}
        $component=$Read.Package+'/'+$name
    }
    return [pscustomobject]@{Id=$Id;Package=$Read.Package;Component=$component;ApkPath=$Read.ApkPath;Sha256=$Read.Sha256;ApplicationLabels=@($Read.Info.ApplicationLabels);Source=$(if ($apps.Count) {'Application name in installed APK'} else {'Launcher entry name in installed APK'})}
}
function Find-RequestedAppByName($Scan,[string]$Id,[switch]$LaunchableOnly,[ValidateRange(1,512)][int]$MaxPackages=512) {
    $null=Get-RequestedAppDefinition $Id;Assert-ExpectedDeviceIdentity $Scan.Identity
    Initialize-ApkNameReader
    $known=@($Scan.Rows | Where-Object {$_.Package -cin (Get-RequestedAppDefinition $Id).packages})
    if ($known.Count -eq 1) {
        Update-TidyUI;if ($script:CancelRequested) {throw 'App-name lookup stopped. Nothing changed.'}
        Write-TidyLog ('Checking the known installed package name: '+$known[0].Package)
        try {$read=Get-InstalledApkNames $Scan.Identity $known[0].Package;$match=Get-RequestedApkMatch $read $Id}
        catch {Assert-ExpectedDeviceIdentity $Scan.Identity;$match=$null;Write-TidyLog ('Known app name could not be read: '+$_.Exception.Message)}
        if ($script:CancelRequested) {throw 'App-name lookup stopped. Nothing changed.'}
        if ($null -ne $match) {Write-TidyLog ('Matched installed app name: '+$match.Package);return $match}
    }
    $launchers=@{}
    foreach ($category in @('LAUNCHER','LEANBACK_LAUNCHER')) {
        $answer=Invoke-TV ('cmd package query-activities --brief --user 0 -a android.intent.action.MAIN -c android.intent.category.'+$category) -AllowFailure
        foreach ($line in @($answer.Out -split "`n")) {if ($line.Trim() -match '^([A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z0-9_]+)+)/[A-Za-z0-9_.$]+$') {$launchers[$Matches[1]]=$true}}
    }
    $preferred=@($Scan.Rows | Where-Object {$launchers.ContainsKey($_.Package)} | Sort-Object @{Expression={if ($_.Label -ceq $_.Package) {0} else {1}}},Package)
    $other=@($Scan.Rows | Where-Object {-not $launchers.ContainsKey($_.Package)} | Sort-Object @{Expression={if ($_.Label -ceq $_.Package) {0} else {1}}},Package)
    if ($LaunchableOnly) {$other=@()}
    $checked=0;$unreadable=0;$names=@();$found=@()
    foreach ($group in @([pscustomobject]@{Rows=$preferred},[pscustomobject]@{Rows=$other})) {
        if ($found.Count) {break}
        foreach ($row in $group.Rows) {
            if ($checked -ge $MaxPackages) {break}
            Update-TidyUI;if ($script:CancelRequested) {throw 'App-name lookup stopped. No app was disabled, no match was saved and no TV app was closed.'}
            Assert-ExpectedDeviceIdentity $Scan.Identity;$checked++
            Write-TidyLog ('Reading installed app name '+$checked+'/'+$Scan.Rows.Count+': '+$row.Package)
            try {
                $read=Get-InstalledApkNames $Scan.Identity $row.Package
                if ($script:CancelRequested) {throw 'App-name lookup stopped after the current file read. No app changed.'}
                $match=if ($Id -ceq 'freeview') {Get-FreeviewApkMatch $read -AllowSharedDisplay} else {Get-RequestedApkMatch $read $Id}
                $names+=@([pscustomobject]@{Package=$row.Package;ApplicationLabels=@($read.Info.ApplicationLabels);LauncherLabels=@($read.Info.Entries | Where-Object {'android.intent.action.MAIN' -cin $_.Actions} | ForEach-Object {$_.Labels} | Select-Object -Unique);State=$row.StateLabel})
                if ($null -ne $match) {$found+=@($match);Write-TidyLog ('Matched TV app name: '+$match.Package+' | '+$match.Source)}
                elseif (-not @($read.Info.ApplicationLabels).Count) {$unreadable++}
            } catch {
                Assert-ExpectedDeviceIdentity $Scan.Identity
                if ($script:CancelRequested) {throw 'App-name lookup stopped. No TV app changed.'}
                $unreadable++;Write-TidyLog ('Name unreadable for '+$row.Package+': '+$_.Exception.Message)
            }
        }
    }
    Assert-ExpectedDeviceIdentity $Scan.Identity
    if ($script:CancelRequested) {throw 'App-name lookup stopped. No match was saved and no app changed.'}
    $script:LastRequestedNameRead=[pscustomobject]@{Identity=$Scan.Identity;CheckedUtc=[DateTime]::UtcNow.ToString('o');Checked=$checked;Unreadable=$unreadable;Matches=$found;Names=$names}
    $dataFolder=Get-Variable -Name DataRoot -Scope Script -ErrorAction SilentlyContinue
    if ($null -ne $dataFolder -and $dataFolder.Value) {
        try {$reportPath=Join-Path $dataFolder.Value 'Diagnostics/installed-app-names.json';Write-AtomicJson $reportPath $script:LastRequestedNameRead;Write-TidyLog ('Installed-name report saved: '+$reportPath)}
        catch {Write-TidyLog 'The name lookup finished, but its optional PC report could not be saved.'}
    }
    Write-TidyLog ('Installed app-name result: '+$checked+' checked; '+$found.Count+' exact package match(es); '+$unreadable+' unreadable/incomplete. No app changed during lookup.')
    if ($found.Count -gt 1) {throw ('More than one installed package uses this name: '+(($found | ForEach-Object Package) -join ', ')+'. No package was selected automatically.')}
    if ($found.Count -eq 1) {return $found[0]};return $null
}
function New-RequestedLabelBinding($Scan,$Match) {
    if ($Match.Id -ceq 'freeview' -and $Match.PSObject.Properties['SharedHost'] -and $Match.SharedHost) {throw 'This Freeview tile shares its package with other launcher apps. The whole package cannot be selected as an optional guide.'}
    $null=Get-RequestedAppDefinition $Match.Id;Assert-RequestedBindingPackage $Match.Package $Scan
    Assert-ExpectedDeviceIdentity $Scan.Identity
    return [pscustomobject]@{Id=$Match.Id;Package=$Match.Package;Component=$Match.Component;Evidence='Installed label';ApkPath=$Match.ApkPath;ApkSha256=$Match.Sha256;Identity=[pscustomobject]@{Id=$Scan.Identity.Id;Fingerprint=$Scan.Identity.Fingerprint}}
}
