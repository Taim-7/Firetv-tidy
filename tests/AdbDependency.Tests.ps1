#requires -Version 5.1
# Read-only trust/refusal regression. No device traffic or reviewed executable starts.
param([string]$OfficialFixtureRoot='')
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App/Engine.ps1')
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$script:count=0
function Check([bool]$Yes,[string]$Case){if(-not $Yes){throw "FAIL: $Case"};$script:count++;"PASS $Case"}
function Refuse([scriptblock]$Action,[string]$Match,[string]$Case){
    try{$null=& $Action}catch{Check ($_.Exception.Message -like ('*'+$Match+'*')) $Case;return}
    throw "FAIL: accepted $Case"
}
function Pin([string]$File){$i=Get-Item -LiteralPath $File;return @{Size=$i.Length;Sha256=(Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash.ToLowerInvariant()}}
$production=$script:ReviewedAdbReleases
Check (($production | Measure-Object).Count -eq 4) 'four publisher-reviewed release versions'
$legacy=@($production | Where-Object Version -eq '36.0.0')
Check ($legacy.Count -eq 1 -and $legacy[0].Size -eq 7138784 -and $legacy[0].Sha256 -ceq '12c2841f354e92a0eb2fd7bf6f0f9bf8538abce7bd6b060ac8349d6f6a61107c') 'user-reported 36.0.0 fixed official archive pinned'
Check ($legacy[0].Files['adb.exe'].Sha256 -ceq '1e1c2280b90b3f01ad84cd8df4858b1b1995012814f3ca8893bcc3ba3848edec' -and $legacy[0].Files.Count -eq 14) 'legacy pin includes exact ADB exe and complete 14-file manifest'
Check ((Get-ReviewedAdbRelease).Version -ceq '37.0.3') 'stable current release is selected only'
Check ((Get-ReviewedAdbRelease).Size -eq 8188601 -and (Get-ReviewedAdbRelease).Sha256 -ceq '89d108360a3bf2924d3bea837239edaccc22fd6ff5befd3787c4348a9fe4f09d') 'current official size and SHA256 pinned'
Check ((Get-ReviewedAdbRelease).Url -ceq 'https://dl.google.com/android/repository/platform-tools_r37.0.3-win.zip') 'fixed official URL, not rolling latest'
$src=Get-Content -LiteralPath (Join-Path $root 'App/Engine.ps1') -Raw
$ui=Get-Content -LiteralPath (Join-Path $root 'App/FireTV-Tidy.ps1') -Raw
$discovery=Get-Content -LiteralPath (Join-Path $root 'App/Discovery.ps1') -Raw
Check ($src -match '(?s)function Invoke-Adb \{.*?Open-ReviewedAdbPath \$script:AdbPath.*?\$info.FileName = \$verified.Path.*?Set-ReviewedAdbProcessEnvironment \$info.*?\$process.Start\(\).*?Close-ReviewedAdbPath \$verified') 'central ADB process always preceded by verified files and safe environment; closed after'
Check ($ui -match '(?s)function Get-AdbPathIssue.*?Assert-ReviewedAdbPath \$Path') 'local folder selection validates complete reviewed identity'
Check ($ui -match '(?s)function Download-Adb.*?licence.ShowDialog.*?if\(Test-Path -LiteralPath \$destination\).*?DownloadFileTaskAsync\(\[Uri\]\$release.Url.*?Expand-ReviewedAdbArchive.*?Directory\]::Move.*?Assert-ReviewedAdbPath.*?Use-AdbPath') 'explicit licence then pinned extraction, no overwrite, disk recheck'
Check ($ui -notmatch 'platform-tools-latest-windows.zip') 'rolling Google download is absent'
Check ($discovery -match "Invoke-Adb -AdbArguments @\('devices','-l'\)") 'data-driven discovery uses validated central ADB route'
$info=New-Object Diagnostics.ProcessStartInfo
foreach($n in @('ADB_SERVER_SOCKET','ADB_SERVER_PORT','ANDROID_ADB_SERVER_PORT','ANDROID_ADB_SERVER_ADDRESS')){$info.EnvironmentVariables[$n]='fixture-row'}
Set-ReviewedAdbProcessEnvironment $info
Check (@('ADB_SERVER_SOCKET','ADB_SERVER_PORT','ANDROID_ADB_SERVER_PORT','ANDROID_ADB_SERVER_ADDRESS'|Where-Object {$info.EnvironmentVariables.ContainsKey($_)}).Count -eq 0) 'ambient server redirection variables removed'
$tmp=Join-Path ([IO.Path]::GetTempPath()) ('dwell-adb-fixture-'+[Guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($tmp)
try {
    # Synthetic fixture pins are test-only and never persisted or learned by app.
    $folder=Join-Path $tmp 'official-layout';$null=[IO.Directory]::CreateDirectory($folder)
    $contents=@{'adb.exe'='fixture executable bytes';'AdbWinApi.dll'='fixture vendor file 1';'AdbWinUsbApi.dll'='fixture vendor file 2';'NOTICE.txt'='fixture notice'}
    $files=@{}
    foreach($n in $contents.Keys){$p=Join-Path $folder $n;[IO.File]::WriteAllText($p,$contents[$n]);$files[$n]=Pin $p}
    $test=[pscustomobject]@{Version='synthetic-check-only';Url='fixture';Size=0L;Sha256='';Files=$files}
    $script:ReviewedAdbReleases=@($test)
    $adb=Join-Path $folder 'adb.exe'
    $v=Open-ReviewedAdbPath $adb -Complete
    Check ($v.Handles.Count -eq 4 -and $v.Release.Version -ceq 'synthetic-check-only') 'verified folder returns handles for every pinned file'
    Close-ReviewedAdbPath $v
    [IO.File]::WriteAllText((Join-Path $folder 'package.xml'),'<sdk-manager/>');Assert-ReviewedAdbPath $adb;Check $true 'ordinary SDK Manager package.xml permitted for selected local folder'
    Refuse {Assert-ReviewedAdbPath $adb -Complete} 'unexpected file' 'freshly extracted directory must exactly match archive'
    [IO.File]::Delete((Join-Path $folder 'package.xml'))
    Refuse {Assert-ReviewedAdbPath ''} 'Get ADB' 'missing path refused'
    $dll=Join-Path $folder 'AdbWinApi.dll'
    [IO.File]::WriteAllText($dll,'fixture vendor file X')
    Refuse {Assert-ReviewedAdbPath $adb} 'has changed' 'same-size modified vendor DLL refused'
    [IO.File]::WriteAllText($dll,$contents['AdbWinApi.dll'])
    [IO.File]::Delete($dll)
    Refuse {Assert-ReviewedAdbPath $adb} 'Missing reviewed ADB file' 'missing DLL refused'
    [IO.File]::WriteAllText($dll,$contents['AdbWinApi.dll'])
    $x=Join-Path $folder 'extra.dll';[IO.File]::WriteAllText($x,'extra')
    Refuse {Assert-ReviewedAdbPath $adb} 'unexpected file' 'unknown sibling DLL refused despite valid adb.exe'
    [IO.File]::Delete($x)
    [IO.File]::WriteAllText($adb,'fixture executable byteX')
    Refuse {Assert-ReviewedAdbPath $adb} 'differs' 'same-size corrupted executable refused'
    $script:AdbPath=$adb
    Refuse {Invoke-Adb -AdbArguments @('version')} 'differs' 'actual Invoke-Adb refuses altered file before process start'
    [IO.File]::WriteAllText($adb,$contents['adb.exe'])
    $link=Join-Path $tmp 'linked-layout';$linked=$false
    try{$null=New-Item -ItemType SymbolicLink -Path $link -Target $folder -ErrorAction Stop;$linked=$true}catch{}
    if($linked){Refuse {Assert-ReviewedAdbPath (Join-Path $link 'adb.exe')} 'redirected paths' 'symlinked parent folder refused';Remove-Item -LiteralPath $link -Force}
    else{'SKIP symlink fixture (not permitted on this host)'}
    function New-FixtureZip([string]$Path,[string]$BadEntry=''){
        $stream=[IO.File]::Open($Path,[IO.FileMode]::CreateNew)
        $zip=New-Object IO.Compression.ZipArchive($stream,[IO.Compression.ZipArchiveMode]::Create,$true)
        try{
            $null=$zip.CreateEntry('platform-tools/')
            foreach($name in $contents.Keys){$entry=$zip.CreateEntry('platform-tools/'+$name);$s=$entry.Open();try{$data=[Text.Encoding]::UTF8.GetBytes($contents[$name]);$s.Write($data,0,$data.Length)}finally{$s.Dispose()}}
            if($BadEntry){$entry=$zip.CreateEntry($BadEntry);$s=$entry.Open();$s.Dispose()}
        }finally{$zip.Dispose();$stream.Dispose()}
    }
    $archive=Join-Path $tmp 'fixture.zip';New-FixtureZip $archive
    $pin=Pin $archive;$test.Size=$pin.Size;$test.Sha256=$pin.Sha256
    $destination=Join-Path $tmp 'checked-export'
    $out=Expand-ReviewedAdbArchive $archive $destination
    Check ($out -eq $destination -and @(Get-ChildItem -LiteralPath $destination -File).Count -eq 4) 'pinned archive extracts exact reviewed entries and verifies disk'
    Refuse {Expand-ReviewedAdbArchive $archive $destination} 'preserved' 'does not overwrite existing folder'
    $badHash=$test.Sha256;$test.Sha256=('0'*64)
    $badDest=Join-Path $tmp 'bad-hash'
    Refuse {Expand-ReviewedAdbArchive $archive $badDest} 'differs' 'bad archive SHA256 refuses before extraction'
    Check (-not (Test-Path -LiteralPath $badDest)) 'bad archive creates no output directory';$test.Sha256=$badHash
    $test.Size++
    Refuse {Expand-ReviewedAdbArchive $archive $badDest} 'differs' 'bad length refuses before extraction'
    $test.Size--
    foreach($entryName in @('platform-tools/../escape.exe','platform-tools/new.dll','platform-tools/adb.exe','wrongdir/adb.exe')){
        $bad=Join-Path $tmp ('bad-'+[Guid]::NewGuid().ToString('N')+'.zip');New-FixtureZip $bad $entryName
        $p=Pin $bad;$test.Size=$p.Size;$test.Sha256=$p.Sha256
        $dest=Join-Path $tmp ('reject-'+[Guid]::NewGuid().ToString('N'))
        Refuse {Expand-ReviewedAdbArchive $bad $dest} 'Unexpected Platform-Tools archive' ('hash-matching synthetic fixture with invalid entry rejected: '+$entryName)
        Check (-not (Test-Path -LiteralPath $dest)) 'invalid archive creates no output directory'
    }
    $script:ReviewedAdbReleases=$production
    $staging=Join-Path $tmp ('download-'+[Guid]::NewGuid().ToString('N'));$null=[IO.Directory]::CreateDirectory($staging)
    $unknown=Join-Path $staging 'unexpected.txt';[IO.File]::WriteAllText($unknown,'not app-owned')
    Refuse {Remove-ReviewedAdbStaging $staging} 'Unexpected ADB staging file' 'cleanup does not remove unfamiliar staging file'
    Check (Test-Path -LiteralPath $unknown) 'unfamiliar file remains after refusal'
    [IO.File]::Delete($unknown);[IO.File]::WriteAllText((Join-Path $staging 'platform-tools.zip'),'fixture staging output');Remove-ReviewedAdbStaging $staging
    Check (-not (Test-Path -LiteralPath $staging)) 'known flat ADB staging output cleaned without recursion'
    if($OfficialFixtureRoot){
        foreach($r in $production){
            $file=Join-Path $OfficialFixtureRoot ('platform-tools_r'+$r.Version+'-win.zip')
            $p=Pin $file;Check ($p.Size -eq $r.Size -and $p.Sha256 -ceq $r.Sha256) ('actual Google '+$r.Version+' archive pin')
            $d=Join-Path $tmp ('google-'+$r.Version)
            if($r.Version -ceq '37.0.3'){$null=Expand-ReviewedAdbArchive $file $d}
            else{[IO.Compression.ZipFile]::ExtractToDirectory($file,$d);$d=Join-Path $d 'platform-tools'}
            $verified=Open-ReviewedAdbPath (Join-Path $d 'adb.exe') -Complete
            try{Check ($verified.Release.Version -ceq $r.Version -and $verified.Handles.Count -eq $r.Files.Count) ('actual Google '+$r.Version+' exact extracted files validated')}finally{Close-ReviewedAdbPath $verified}
            if($r.Version -ceq '36.0.0'){
                $selected=Join-Path $d 'adb.exe'
                # Confirm exact build-label bytes without running the binary.
                $raw=[Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($selected))
                Check ($raw.Contains('13206524')) 'actual Google 36.0.0 contains the reported build ID 13206524'
                $vendor=Join-Path $d 'AdbWinApi.dll';$correct=[IO.File]::ReadAllBytes($vendor);$changed=[byte[]]$correct.Clone();$changed[100]=$changed[100] -bxor 1
                [IO.File]::WriteAllBytes($vendor,$changed)
                Refuse {Assert-ReviewedAdbPath $selected} 'has changed' 'actual 36.0.0 modified vendor DLL refused'
                [IO.File]::Delete($vendor)
                Refuse {Assert-ReviewedAdbPath $selected} 'Missing reviewed ADB file' 'actual 36.0.0 missing DLL refused'
                [IO.File]::WriteAllBytes($vendor,$correct)
                $unknown=Join-Path $d 'unexpected.dll';[IO.File]::WriteAllText($unknown,'unreviewed bytes')
                Refuse {Assert-ReviewedAdbPath $selected} 'unexpected file' 'actual 36.0.0 unknown DLL refused'
                [IO.File]::Delete($unknown)
                $link=Join-Path $tmp 'legacy-linked-folder';$linked=$false
                try{$null=New-Item -ItemType SymbolicLink -Path $link -Target $d -ErrorAction Stop;$linked=$true}catch{}
                if($linked){Refuse {Assert-ReviewedAdbPath (Join-Path $link 'adb.exe')} 'redirected paths' 'actual 36.0.0 redirected parent refused';Remove-Item -LiteralPath $link -Force}else{'SKIP native legacy symlink creation unavailable'}
                Assert-ReviewedAdbPath $selected -Complete;Check $true 'actual legacy trusted bytes restored and accepted'
            }
        }
    }else{'Official byte fixtures not included in the source distribution; pass -OfficialFixtureRoot to run the optional actual-byte checks.'}
}finally{
    $script:ReviewedAdbReleases=$production;$script:AdbPath=$null
    if(Test-Path -LiteralPath $tmp){Remove-Item -LiteralPath $tmp -Recurse -Force}
}
"PASS: $script:count ADB trust boundary assertions; no executable or network device was started."
