param(
  [Parameter(Mandatory)][string]$Exe,
  [Parameter(Mandatory)][string]$Source,
  [Parameter(Mandatory)][string]$Version
)
$ErrorActionPreference='Stop'
$Exe=[IO.Path]::GetFullPath($Exe)
$Source=[IO.Path]::GetFullPath($Source)
$plan=Get-Content (Join-Path $Source 'Windows/PayloadFiles.json') -Raw | ConvertFrom-Json
$a=[Reflection.Assembly]::LoadFile($Exe)
if ($a.GetName().Version.ToString() -cne $Version) { throw 'Incorrect assembly version' }
$t=$a.GetType('Program',$true)
$binding=[Reflection.BindingFlags]'NonPublic,Static'
$read=$t.GetMethod('ReadPackagedAssets',$binding)
$extract=$t.GetMethod('ExtractAssets',$binding)
$verify=$t.GetMethod('VerifyExtractedAssets',$binding)
$openAssets=$t.GetMethod('OpenVerifiedAssets',$binding)
$cleanup=$t.GetMethod('TryRemoveOwnedRuntime',$binding)
$bytes=$read.Invoke($null,@())
$assetIdentity=$a.GetType('PayloadIdentity',$true)
$declaredHash=$assetIdentity.GetField('Sha256',$binding).GetRawConstantValue()
$declaredCount=$assetIdentity.GetField('Files',$binding).GetRawConstantValue()
if ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant() -cne $declaredHash) { throw 'Payload hash mismatch' }
if ($declaredCount -ne $plan.Files.Count) {throw 'Payload count mismatch'}
$manifest=$assetIdentity.GetField('EntryManifest',$binding).GetRawConstantValue()
$expected=@{}
foreach($record in ($manifest -split ';')) {
  $name,$length,$digest=$record -split '\|',3
  if($expected.ContainsKey($name) -or $name -cnotin $plan.Files) {throw "Unexpected manifest name $name"}
  $sourceFile=Join-Path $Source $name
  if ((Get-Item -LiteralPath $sourceFile).Length -ne [long]$length -or
      (Get-FileHash -LiteralPath $sourceFile).Hash.ToLowerInvariant() -cne $digest) {throw "Source/manifest mismatch: $name"}
  $expected[$name]=$digest
}
if($expected.Count -ne $declaredCount) {throw 'Exact manifest count mismatch'}
$temp=Join-Path ([IO.Path]::GetTempPath()) ('tidy-verify-'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($temp)
function Assert-Refused($method,[object[]]$arguments,[string]$label) {
  $refused=$false
  try {$null=$method.Invoke($null,$arguments)} catch {
    if ($_.Exception.InnerException -is [IO.InvalidDataException] -or $_.Exception.InnerException -is [IO.IOException]) {$refused=$true} else {throw}
  }
  if (-not $refused) {throw "Expected refusal: $label"}
  Write-Output "Passed refusal: $label."
}
function New-ArchiveVariant([byte[]]$original,[string]$mode) {
  $m=[IO.MemoryStream]::new($original,$false)
  $sourceZip=[IO.Compression.ZipArchive]::new($m,[IO.Compression.ZipArchiveMode]::Read)
  $out=[IO.MemoryStream]::new()
  $dest=[IO.Compression.ZipArchive]::new($out,[IO.Compression.ZipArchiveMode]::Create,$true)
  try {
    for($i=0;$i -lt $sourceZip.Entries.Count;$i++) {
      $entry=$sourceZip.Entries[$i]
      $last=$i -eq ($sourceZip.Entries.Count-1)
      if($last -and $mode -eq 'missing') {continue}
      $name=$entry.FullName
      if($last) {
        switch($mode) {
          'traversal' {$name='App/../outside.ps1'}
          'unknown-apk' {$name='App/Unexpected.apk'}
          'unknown-ps1' {$name='App/Unexpected.ps1'}
          'duplicate' {$name=$sourceZip.Entries[0].FullName}
          'case' {$name=$name.ToUpperInvariant()}
        }
      }
      $input=$entry.Open();$b=[IO.MemoryStream]::new()
      try {$input.CopyTo($b);$content=$b.ToArray()} finally {$input.Dispose();$b.Dispose()}
      if($last -and $mode -eq 'modified') {$content[0]=$content[0] -bxor 1}
      if($last -and $mode -eq 'length') {$content=[byte[]]($content+@([byte]1))}
      $output=$dest.CreateEntry($name).Open()
      try {$output.Write($content,0,$content.Length)} finally {$output.Dispose()}
    }
  } finally {$dest.Dispose();$sourceZip.Dispose();$m.Dispose()}
  try {return ,$out.ToArray()} finally {$out.Dispose()}
}
try {
  # Invoke only the actual managed verification/extraction methods, never Main.
  $actualRoot=Join-Path $temp 'actual'
  [void][IO.Directory]::CreateDirectory($actualRoot)
  $null=$extract.Invoke($null,@([byte[]]$bytes,[string]$actualRoot))
  $null=$verify.Invoke($null,@([string]$actualRoot))
  $actual=@(Get-ChildItem $actualRoot -Recurse -File)
  if ($actual.Count -ne $plan.Files.Count) {throw 'Extracted file count mismatch'}
  foreach($entry in $actual) {
    $relative=[IO.Path]::GetRelativePath($actualRoot,$entry.FullName).Replace('\','/')
    if ($relative -cnotin $plan.Files -or (Get-FileHash $entry.FullName).Hash.ToLowerInvariant() -cne $expected[$relative]) {throw "Extracted file differs from manifest: $relative"}
  }
  $icon=$a.GetManifestResourceStream('FireTVTidy.Window.ico')
  if ($null -eq $icon) {throw 'Embedded app icon missing'}
  try {
    $iconHash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($icon))
    if ($iconHash -cne (Get-FileHash (Join-Path $Source 'Windows/FireTVTidy.ico')).Hash) {throw 'Embedded icon hash mismatch'}
  }finally{$icon.Dispose()}
  Write-Output "Passed actual compiled package verification: $declaredCount exact source manifest files, extracted byte checks, icon bytes, version $Version, archive hash $declaredHash."
  foreach($mode in @('traversal','unknown-apk','unknown-ps1','duplicate','case','missing','modified','length')) {
    [byte[]]$bad=New-ArchiveVariant $bytes $mode
    $negative=Join-Path $temp ('negative-'+$mode)
    [void][IO.Directory]::CreateDirectory($negative)
    Assert-Refused $extract @([byte[]]$bad,[string]$negative) "archive $mode"
    if ((Get-ChildItem -LiteralPath $negative -Force).Count -gt 0) {throw "Rejected archive wrote content: $mode"}
  }
  $nonEmpty=Join-Path $temp 'nonempty';[void][IO.Directory]::CreateDirectory($nonEmpty)
  $sentinel=Join-Path $nonEmpty 'keep.txt';[IO.File]::WriteAllText($sentinel,'unrelated content')
  Assert-Refused $extract @([byte[]]$bytes,[string]$nonEmpty) 'nonempty runtime'
  if([IO.File]::ReadAllText($sentinel) -cne 'unrelated content' -or (Get-ChildItem $nonEmpty -Force).Count -ne 1) {throw 'Nonempty root changed'}
  $first=Join-Path $actualRoot $plan.Files[0];$original=[IO.File]::ReadAllBytes($first)
  $changed=[byte[]]$original.Clone();$changed[0]=$changed[0] -bxor 1;[IO.File]::WriteAllBytes($first,$changed)
  Assert-Refused $verify @([string]$actualRoot) 'same-length disk mutation'
  [IO.File]::WriteAllBytes($first,$original);[IO.File]::Delete($first)
  Assert-Refused $verify @([string]$actualRoot) 'missing extracted asset'
  [IO.File]::WriteAllBytes($first,$original)
  $extra=Join-Path $actualRoot 'App/Unrelated.ps1';[IO.File]::WriteAllText($extra,'leave alone')
  Assert-Refused $verify @([string]$actualRoot) 'extra extracted asset'
  [IO.File]::Delete($extra)
  $null=$verify.Invoke($null,@([string]$actualRoot))
  $lease=$openAssets.Invoke($null,@([string]$actualRoot))
  try {
    if ($IsWindows) {
      $blocked=$false
      try {$writer=[IO.File]::Open($first,[IO.FileMode]::Open,[IO.FileAccess]::Write,[IO.FileShare]::None);$writer.Dispose()} catch [IO.IOException] {$blocked=$true}
      if(-not $blocked) {throw 'A running app asset could be opened for writing'}
      Write-Output 'Passed native Windows deny-write asset lease.'
    }
  } finally {$lease.Dispose()}
  $linkedTarget=Join-Path $temp 'outside-target';[void][IO.Directory]::CreateDirectory($linkedTarget)
  $emptyChild=Join-Path $linkedTarget 'empty';[void][IO.Directory]::CreateDirectory($emptyChild)
  $link=Join-Path $temp 'redirected-root'
  $linkMode=if($IsWindows){'Junction'}else{'SymbolicLink'}
  try {
    $null=New-Item -ItemType $linkMode -Path $link -Target $linkedTarget -ErrorAction Stop
    Assert-Refused $extract @([byte[]]$bytes,[string](Join-Path $link 'empty')) 'linked runtime ancestor'
    if((Get-ChildItem $emptyChild -Force).Count) {throw 'Linked destination changed'}
    $null=$cleanup.Invoke($null,@([string]$link,$false))
    if(-not(Test-Path -LiteralPath $linkedTarget -PathType Container)) {throw 'Cleanup touched redirected target'}
  } finally {if(Test-Path -LiteralPath $link) {Remove-Item -LiteralPath $link -Force}}
  # A byte-identical redirected App directory still fails the disk path check.
  $app=Join-Path $actualRoot 'App';$outsideApp=Join-Path $temp 'redirected-app-target'
  [IO.Directory]::Move($app,$outsideApp)
  try {
    $null=New-Item -ItemType $linkMode -Path $app -Target $outsideApp -ErrorAction Stop
    Assert-Refused $verify @([string]$actualRoot) 'linked extracted app folder'
    $null=$cleanup.Invoke($null,@([string]$actualRoot,$false))
    $preserved=@(Get-ChildItem -LiteralPath $outsideApp -File).Count
    if($preserved -ne @($plan.Files | Where-Object {$_ -like 'App/*'}).Count) {throw 'Cleanup altered linked app directory target'}
  } finally {
    if(Test-Path -LiteralPath $app) {Remove-Item -LiteralPath $app -Force}
    [IO.Directory]::Move($outsideApp,$app)
  }
  # The cleanup may have removed the separate, matching licence files before
  # encountering the redirected App path: recreate the fixture as needed.
  foreach($name in ($plan.Files | Where-Object {$_ -like 'Licences/*'})) {
    $path=Join-Path $actualRoot $name
    if(-not(Test-Path -LiteralPath $path)) {[void][IO.Directory]::CreateDirectory((Split-Path -Parent $path));[IO.File]::Copy((Join-Path $Source $name),$path)}
  }
  $null=$verify.Invoke($null,@([string]$actualRoot))
  [IO.File]::WriteAllText($extra,'leave alone')
  $null=$cleanup.Invoke($null,@([string]$actualRoot,$false))
  if([IO.File]::ReadAllText($extra) -cne 'leave alone') {throw 'Cleanup removed unrelated file'}
  foreach($name in $plan.Files) {if(Test-Path -LiteralPath (Join-Path $actualRoot $name)) {throw "Owned payload not cleaned: $name"}}
  Write-Output 'Passed safe cleanup retaining unrelated runtime content.'
}finally{[IO.Directory]::Delete($temp,$true)}
