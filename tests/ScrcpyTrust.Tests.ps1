param([string]$OfficialRoot=$env:DWELL_TEST_SCRCPY_ARCHIVES)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
. (Join-Path $root 'App/Engine.ps1')
. (Join-Path $root 'App/Launchers.ps1')
$script:n=0;$script:CancelRequested=$false
function Check($condition,[string]$message){if(-not $condition){throw $message};$script:n++}
function Refuses([scriptblock]$action,[string]$message){$no=$false;try{& $action | Out-Null}catch{$no=$true};Check $no $message}
function Write-TidyLog($message){}
function Update-TidyUI{}
$ui=Get-Content (Join-Path $root 'App/AdBlockingPanel.ps1') -Raw
$source=Get-Content (Join-Path $root 'App/Launchers.ps1') -Raw
$main=Get-Content (Join-Path $root 'App/FireTV-Tidy.ps1') -Raw
$discovery=Get-Content (Join-Path $root 'App/Discovery.ps1') -Raw
Check ($discovery -notmatch 'function (Invoke-NmapDiscovery|Find-NmapProgram)' -and $discovery -notmatch 'ProcessStartInfo') 'TCP discovery has no dormant external binary execution route'
Check ($ui -match 'Confirm-Plan.+Review optional TV screen controls' -and $ui -notmatch 'Get-LocalScrcpyFolder') 'All optional control routes review first, even existing local installations'
Check ($source -notmatch 'function Get-ScrcpyHelp|Arguments=.--help' -and $source -match 'Open-CheckedScrcpyFolder' -and $source -match 'Open-ReviewedAdbPath') 'No unverified process to probe version; verified dependencies locked before launch'
Check ($source -match 'Set-ReviewedAdbProcessEnvironment \$info' -and $source -match 'SCRCPY_SERVER_PATH') 'Selected ADB and constrained environment explicit'
Check ($main -match 'ScrcpyTimer.Dispose\(\);Stop-DwellOwnedScreenControls' -and $source -match '\$owned.CloseMainWindow\(\)' -and $source -notmatch 'Get-Process\s+scrcpy|Stop-Process\s+-Name') 'Close only manager-owned screen control process'
foreach($arch in 'win32','win64','winarm64'){
    $release=Get-ScrcpyRelease $arch
    Check ($release.Files.Count -eq 16 -and $release.Sha256 -cmatch '^[0-9a-f]{64}$') "Pinned complete inventory for $arch"
    Check ($release.Files.ContainsKey('scrcpy.exe') -and $release.Files.ContainsKey('scrcpy-server') -and $release.Files.ContainsKey('SDL3.dll')) "Executable, Android server and side-by-side native libraries pinned for $arch"
    $bad=[pscustomobject]@{Version=$release.Version;Name=$release.Name;Url=$release.Url;Sha256=('0'*64);Size=$release.Size}
    Refuses {Resolve-TrustedScrcpyRelease $bad} "Forged release refused $arch"
}
Refuses {Resolve-TrustedScrcpyRelease $null} 'Unreviewed no-release path refused'
$temp=Join-Path ([IO.Path]::GetTempPath()) ('dwell-scrcpy-trust-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($temp)
try{
    $untrusted=Join-Path $temp 'untrusted';[void][IO.Directory]::CreateDirectory($untrusted)
    foreach($name in 'scrcpy.exe','scrcpy-server','adb.exe'){[IO.File]::WriteAllText((Join-Path $untrusted $name),'not an executable')}
    $r=Get-ScrcpyRelease win64
    Check ((Get-LocalScrcpyFolder (Join-Path $untrusted 'adb.exe') $r) -eq '') 'Arbitrary adjacent files are never started'
    Refuses {Assert-ScrcpyFolder $untrusted $r} 'Untrusted folder rejected'
    Refuses {Assert-ScrcpyArchive (Join-Path $untrusted 'scrcpy.exe') $r} 'Wrong archive refused'
    $link=Join-Path $temp 'linked';$linkCreated=$false
    try{$null=New-Item -ItemType SymbolicLink -Path $link -Target $untrusted -ErrorAction Stop;$linkCreated=$true}catch{}
    if($linkCreated){Refuses {Assert-ScrcpySafePath (Join-Path $link 'scrcpy.exe')} 'Linked ancestor refused'}
    if($OfficialRoot){
        foreach($arch in 'win32','win64','winarm64'){
            $r=Get-ScrcpyRelease $arch;$archive=Join-Path $OfficialRoot ($r.Name+'.zip')
            Assert-ScrcpyArchive $archive $r;Check $true "Exact publisher archive identity $arch"
            $tools=Join-Path $temp ('tools-'+$arch);$folder=Expand-CheckedScrcpy $archive $tools $r
            Assert-ScrcpyFolder $folder $r;Check $true "Fresh exact output inventory $arch"
            Check ((Expand-CheckedScrcpy $archive $tools $r) -ceq $folder) "Existing verified output reused $arch"
            Check ((Get-LocalScrcpyFolder (Join-Path $folder 'adb.exe') $r) -ceq $folder) "Exact local bundle accepted $arch"
            $locks=@(Open-CheckedScrcpyFolder $folder $r);try{Check ($locks.Count -eq 16 -and @($locks|Where-Object {-not $_.CanRead -or $_.CanWrite}).Count -eq 0) "16 checked files held read-only $arch"}finally{foreach($l in $locks){$l.Dispose()}}
            $extra=Join-Path $folder 'unreviewed.dll';[IO.File]::WriteAllText($extra,'unexpected')
            Refuses {Assert-ScrcpyFolder $folder $r} "Unexpected DLL refused $arch"
            Refuses {Open-CheckedScrcpyFolder $folder $r} "Untrusted folder cannot be leased $arch"
            [IO.File]::Delete($extra)
            $p=Join-Path $folder 'scrcpy-server';$good=[IO.File]::ReadAllBytes($p);$bad=[byte[]]$good.Clone();$bad[0]=$bad[0] -bxor 1;[IO.File]::WriteAllBytes($p,$bad)
            Refuses {Expand-CheckedScrcpy $archive $tools $r} "Existing same-length file tampering refused $arch"
            Check ((Get-LocalScrcpyFolder (Join-Path $folder 'adb.exe') $r) -eq '') "Tampered adjacent bundle not used $arch"
            [IO.File]::WriteAllBytes($p,$good)
            [IO.File]::Delete($p)
            Refuses {Assert-ScrcpyFolder $folder $r} "Missing server refused $arch"
            [IO.File]::WriteAllBytes($p,$good)
            Assert-ScrcpyFolder $folder $r;Check $true "Restored exact folder eligible $arch"
            if($arch -ceq 'win64' -and (Get-Command Assert-ReviewedAdbPath -CommandType Function -ErrorAction SilentlyContinue)){
                # Exact scrcpy bundled ADB is byte-identical to Google's 37.0.1.
                # Simulate Windows architecture selection, only construct process info; never run.
                $originalArch=$env:PROCESSOR_ARCHITECTURE;$originalWow=$env:PROCESSOR_ARCHITEW6432
                try{
                    $env:PROCESSOR_ARCHITECTURE='AMD64';$env:PROCESSOR_ARCHITEW6432=$null
                    $adbPath=Join-Path $folder 'adb.exe';Assert-ReviewedAdbPath $adbPath
                    $lease=Open-ReviewedAdbPath $adbPath
                    try{Check ($lease.Handles.Count -eq 16) 'Actual adjacent verified Google ADB and all scrcpy dependencies held'}finally{Close-ReviewedAdbPath $lease}
                    $info=New-ScrcpyStartInfo $folder '192.168.37.21:5555' $adbPath $r
                    Check ($info.FileName -eq (Join-Path $folder 'scrcpy.exe') -and $info.EnvironmentVariables['ADB'] -eq $adbPath -and $info.Arguments -match '--serial=192.168.37.21:5555' -and $info.Arguments -match '--no-audio' -and $info.Arguments -match '--no-clipboard-autosync') 'Real trusted folder accepted, exact target and no audio/clipboard flags in process plan'
                    $dll=Join-Path $folder 'AdbWinApi.dll';$saved=[IO.File]::ReadAllBytes($dll);$changed=[byte[]]$saved.Clone();$changed[0]=$changed[0] -bxor 1;[IO.File]::WriteAllBytes($dll,$changed)
                    Refuses {New-ScrcpyStartInfo $folder '192.168.37.21:5555' $adbPath $r} 'Modified ADB/scrcpy dependency refuses process plan'
                    [IO.File]::WriteAllBytes($dll,$saved)
                }finally{$env:PROCESSOR_ARCHITECTURE=$originalArch;$env:PROCESSOR_ARCHITEW6432=$originalWow}
            }
        }
    }
    $label=if($OfficialRoot){'actual 3 publisher archives and exact cold/cached folders'}else{'static and synthetic refusal checks only; pass -OfficialRoot to verify original official archives'}
    "Dwell scrcpy trust: $script:n checks passed ($label; no executable launched)."
}finally{if(Test-Path -LiteralPath $temp){Remove-Item -LiteralPath $temp -Recurse -Force}}
