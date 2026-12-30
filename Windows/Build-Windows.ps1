#requires -Version 7.4
[CmdletBinding()]
param(
    [string]$OutputDirectory = (Join-Path (Split-Path -Parent $PSScriptRoot) 'dist'),
    [string]$PackageCache = (Join-Path ([IO.Path]::GetTempPath()) 'FireTVTidy-build-cache')
)
$ErrorActionPreference='Stop'
if ($PSVersionTable.PSVersion.ToString() -cne '7.4.19') {throw 'Build with PowerShell 7.4.19 for the locked compiler and reference set. The installed app uses Windows PowerShell 5.1 instead.'}
$root=Split-Path -Parent $PSScriptRoot
$plan=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'PayloadFiles.json') -Raw | ConvertFrom-Json
if ($plan.Schema -ne 1 -or $plan.Files.Count -ne 27) {throw 'Expected 27 fixed app assets and licence notices.'}
$null=[IO.Directory]::CreateDirectory($PackageCache)
$nuget='https://api.nuget.org/v3-flatcontainer'
$packages=@(
    @{Short='net48';Id='microsoft.netframework.referenceassemblies.net48';Version='1.0.3';Sha='XWKgyeNadNcTQaIVvQB8BrdCNrEar6fo/de1OdQRZ9HFy0jcBSaM8IV5q64ZampsSnC8AlTsACaGZUuoFw41RA=='},
    @{Short='ps51';Id='microsoft.powershell.5.1.referenceassemblies';Version='1.0.0';Sha='XxkNJ1hmDTRa2N+ydI73iqIeGNcedf8sU3iOZjwn3Hv32vn/tQnNHlMCvJba+BtDubc25f+7UlX1RIiUXh4cIQ=='}
)
$work=Join-Path ([IO.Path]::GetTempPath()) ('tidy-build-'+[Guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($work)
try {
    $assemblies=[Collections.Generic.List[string]]::new()
    foreach ($pkg in $packages) {
        $local=Join-Path $PackageCache ($pkg.Short+'.nupkg')
        if (-not (Test-Path -LiteralPath $local -PathType Leaf)) {
            $fetch=Join-Path $work ($pkg.Short+'.nupkg')
            $url='{0}/{1}/{2}/{1}.{2}.nupkg' -f $nuget,$pkg.Id,$pkg.Version
            Invoke-WebRequest -Uri $url -OutFile $fetch -TimeoutSec 120
            $candidate=$fetch
        } else {$candidate=$local}
        $bytes=[IO.File]::ReadAllBytes($candidate)
        if ([Convert]::ToBase64String([Security.Cryptography.SHA512]::HashData($bytes)) -cne $pkg.Sha) {throw "The pinned $($pkg.Id) package checksum changed. Nothing was built."}
        if ($candidate -cne $local) {[IO.File]::Copy($candidate,$local,$false)}
        $refs=if ($pkg.Short -eq 'net48') {
            @('mscorlib.dll','System.dll','System.Core.dll','System.Windows.Forms.dll','System.IO.Compression.dll','System.IO.Compression.FileSystem.dll','System.Drawing.dll') |
                ForEach-Object {'build/.NETFramework/v4.8/'+$_}
        } else {@('lib/net461/System.Management.Automation.dll')}
        $input=[IO.Compression.ZipFile]::OpenRead($local)
        try {
            foreach ($ref in $refs) {
                $entry=$input.GetEntry($ref)
                if ($null -eq $entry) {throw "Missing reference $ref."}
                $target=Join-Path $work $entry.Name
                [IO.Compression.ZipFileExtensions]::ExtractToFile($entry,$target)
                $assemblies.Add($target)
            }
        } finally {$input.Dispose()}
    }
    $payloadPath=Join-Path $work 'AppAssets.zip'
    $manifestEntries=[Collections.Generic.List[string]]::new()
    $totalPayload=0L
    $payload=[IO.Compression.ZipFile]::Open($payloadPath,[IO.Compression.ZipArchiveMode]::Create)
    try {
        $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($name in @($plan.Files | Sort-Object -CaseSensitive)) {
            if ($name -cnotmatch '\A(?:App/[A-Za-z0-9-]+\.(?:ps1|json)|App/TidyApps\.apk|Licences/[A-Za-z0-9-]+\.txt)\z' -or -not $seen.Add($name)) {throw "Unexpected app asset: $name"}
            $source=Join-Path $root $name
            if (-not (Test-Path -LiteralPath $source -PathType Leaf)) {throw "Missing $name"}
            $data=[IO.File]::ReadAllBytes($source)
            if ($data.Length -lt 1 -or $data.Length -gt 512KB) {throw "Invalid app asset length: $name"}
            $totalPayload+=$data.Length
            if ($totalPayload -gt 2MB) {throw 'The app payload is too large.'}
            $digest=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($data)).ToLowerInvariant()
            $manifestEntries.Add(('{0}|{1}|{2}' -f $name,$data.Length.ToString([Globalization.CultureInfo]::InvariantCulture),$digest))
            $entry=$payload.CreateEntry($name,[IO.Compression.CompressionLevel]::NoCompression)
            $entry.LastWriteTime=[DateTimeOffset]::new(2000,1,1,0,0,0,[TimeSpan]::Zero)
            $stream=$entry.Open()
            try {$stream.Write($data,0,$data.Length)} finally {$stream.Dispose()}
        }
    } finally {$payload.Dispose()}

    Add-Type -Path @((Join-Path $PSHOME 'Microsoft.CodeAnalysis.dll'),(Join-Path $PSHOME 'Microsoft.CodeAnalysis.CSharp.dll'))
    if (([Microsoft.CodeAnalysis.CSharp.CSharpCompilation].Assembly.GetName().Version.ToString()) -cne '4.9.0.0') {throw 'The locked Roslyn compiler was not found.'}
    $hash=(Get-FileHash -LiteralPath $payloadPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $constants='internal static class PayloadIdentity {{ internal const string Sha256 = "{0}"; internal const int Files = {1}; internal const string EntryManifest = "{2}"; }}' -f $hash,$plan.Files.Count,($manifestEntries -join ';')
    $trees=[Microsoft.CodeAnalysis.SyntaxTree[]]@(
        [Microsoft.CodeAnalysis.CSharp.CSharpSyntaxTree]::ParseText([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Program.cs')),$null,'/_/Windows/Program.cs',[Text.Encoding]::UTF8),
        [Microsoft.CodeAnalysis.CSharp.CSharpSyntaxTree]::ParseText([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'DwellMainForm.cs')),$null,'/_/Windows/DwellMainForm.cs',[Text.Encoding]::UTF8),
        [Microsoft.CodeAnalysis.CSharp.CSharpSyntaxTree]::ParseText([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'StartMenuRegistration.cs')),$null,'/_/Windows/StartMenuRegistration.cs',[Text.Encoding]::UTF8),
        [Microsoft.CodeAnalysis.CSharp.CSharpSyntaxTree]::ParseText([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'ProfileMigration.cs')),$null,'/_/Windows/ProfileMigration.cs',[Text.Encoding]::UTF8),
        [Microsoft.CodeAnalysis.CSharp.CSharpSyntaxTree]::ParseText([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'GridCellBridge.cs')),$null,'/_/Windows/GridCellBridge.cs',[Text.Encoding]::UTF8),
        [Microsoft.CodeAnalysis.CSharp.CSharpSyntaxTree]::ParseText($constants,$null,'/_/Windows/PayloadIdentity.cs',[Text.Encoding]::UTF8)
    )
    $metadata=[Collections.Generic.List[Microsoft.CodeAnalysis.MetadataReference]]::new()
    foreach ($path in $assemblies) {$metadata.Add([Microsoft.CodeAnalysis.MetadataReference]::CreateFromFile($path))}
    $options=[Microsoft.CodeAnalysis.CSharp.CSharpCompilationOptions]::new([Microsoft.CodeAnalysis.OutputKind]::WindowsApplication)
    $options=$options.WithPlatform([Microsoft.CodeAnalysis.Platform]::X64).WithOptimizationLevel([Microsoft.CodeAnalysis.OptimizationLevel]::Release).WithDeterministic($true)
    $compiled=[Microsoft.CodeAnalysis.CSharp.CSharpCompilation]::Create('FireTV-Tidy',$trees,$metadata,$options)
    $provider={ [IO.File]::OpenRead($payloadPath) }.GetNewClosure()
    $iconPath=Join-Path $PSScriptRoot 'FireTVTidy.ico'
    $windowIconProvider={ [IO.File]::OpenRead($iconPath) }.GetNewClosure()
    $brandPath=Join-Path $PSScriptRoot 'DwellManagerBrand.png'
    $brandProvider={ [IO.File]::OpenRead($brandPath) }.GetNewClosure()
    $resources=[Microsoft.CodeAnalysis.ResourceDescription[]]@(
        [Microsoft.CodeAnalysis.ResourceDescription]::new('FireTVTidy.AppAssets.zip',[Func[IO.Stream]]$provider,$true),
        [Microsoft.CodeAnalysis.ResourceDescription]::new('FireTVTidy.Window.ico',[Func[IO.Stream]]$windowIconProvider,$false),
        [Microsoft.CodeAnalysis.ResourceDescription]::new('DwellManager.Brand.png',[Func[IO.Stream]]$brandProvider,$false)
    )
    $manifest=[IO.File]::OpenRead((Join-Path $PSScriptRoot 'app.manifest'))
    $icon=[IO.File]::OpenRead($iconPath)
    try {$win32=$compiled.CreateDefaultWin32Resources($true,$false,$manifest,$icon)} finally {$manifest.Dispose();$icon.Dispose()}
    $resultStream=[IO.File]::OpenWrite((Join-Path $work 'Dwell-Manager.exe'))
    try {$result=$compiled.Emit($resultStream,$null,$null,$win32,$resources,$null,[Threading.CancellationToken]::None)} finally {$resultStream.Dispose();$win32.Dispose()}
    if (-not $result.Success) {throw ($result.Diagnostics -join [Environment]::NewLine)}
    $null=[IO.Directory]::CreateDirectory($OutputDirectory)
    $out=Join-Path $OutputDirectory 'Dwell-Manager.exe'
    [IO.File]::Copy((Join-Path $work 'Dwell-Manager.exe'),$out,$true)
    Get-FileHash -LiteralPath $out -Algorithm SHA256
} finally { if ([IO.Directory]::Exists($work)) {[IO.Directory]::Delete($work,$true)} }
