$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'App/Engine.ps1')
. (Join-Path $root 'App/Inventory.ps1')
$script:n=0
function Assert($condition,[string]$label){if(-not $condition){throw $label};$script:n++}
# Exact redacted diagnostic text, no personal address, path, serial or profile.
$names=@('com.amazon.device.crashmanager','com.amazon.device.metrics','com.amazon.ftvads.deeplinking','com.fireos.usagestats.proxy')
$ops=@(foreach($p in $names){[pscustomobject]@{Kind='Package';Name=$p;Status='Refused';Error=("Fire OS kept the original state.  Exception occurred while executing 'disable-user':`njava.lang.SecurityException: Cannot disable a protected package: $p")}})
foreach($op in $ops){Assert (Test-DefinitiveOemDisableRefusal $op.Name $op.Error) 'Actual exact OEM refusal';Assert (-not (Test-DefinitiveOemDisableRefusal 'com.example.other' $op.Error)) 'Cannot transfer protection to other package'}
foreach($text in @('timeout','Permission Denial','java.lang.SecurityException: permission denied','Cannot disable a protected package: com.amazon.device.metrics','java.lang.SecurityException: Cannot disable a protected package: com.amazon.device.metrics.fake')){Assert (-not (Test-DefinitiveOemDisableRefusal 'com.amazon.device.metrics' $text)) 'Generic/incomplete/wrong package reply is not definitive'}
$identity=[pscustomobject]@{Id=('a'*64);Fingerprint='actual-device-fixture'}
$temp=Join-Path ([IO.Path]::GetTempPath()) ('dwell-refusal-test-'+[guid]::NewGuid().ToString('N'))
try{
  $dir=Join-Path $temp $identity.Id.Substring(0,16);$null=New-Item -ItemType Directory -Path $dir -Force
  $a=@($ops)+@([pscustomobject]@{Kind='Package';Name='com.example.transient';Status='Refused';Error='timeout'},[pscustomobject]@{Kind='Package';Name='com.example.ambiguous';Status='Unconfirmed';Error='java.lang.SecurityException: Cannot disable a protected package: com.example.ambiguous'})
  $null=New-Item -ItemType Directory -Path (Join-Path $dir 'one'),(Join-Path $dir 'two') -Force
  @{Identity=$identity;CreatedUtc='2026-12-29T21:11:00Z';Operations=$a}|ConvertTo-Json -Depth 8|Set-Content (Join-Path $dir 'one/changes.json')
  @{Identity=$identity;CreatedUtc='2026-12-29T21:12:00Z';Operations=@([pscustomobject]@{Kind='Package';Name='com.example.transient';Status='Done';Error=''})}|ConvertTo-Json -Depth 8|Set-Content (Join-Path $dir 'two/changes.json')
  function Read-UndoJournal([string]$p){Get-Content -LiteralPath $p -Raw|ConvertFrom-Json}
  $oem=@{};$normal=Get-KnownPackageRefusals $identity 'Disable' $temp -DefinitiveRefusals ([ref]$oem)
  Assert ($oem.Count -eq 4 -and $normal.Count -eq 4) 'Only four actual protected persist; successful later ordinary retry clears transient'
  foreach($p in $names){Assert ($oem.ContainsKey($p)) ('Exact protected '+$p)}
  Assert (-not $oem.ContainsKey('com.example.ambiguous')) 'Unconfirmed is not definitive'
  $changed=[pscustomobject]@{Id=$identity.Id;Fingerprint='different'};$oem=@{};$normal=Get-KnownPackageRefusals $changed 'Disable' $temp -DefinitiveRefusals ([ref]$oem)
  Assert ($oem.Count -eq 0 -and $normal.Count -eq 0) 'Changed firmware no stale refusal'
  $changed.Id=('b'*64);$changed.Fingerprint=$identity.Fingerprint;$oem=@{};$normal=Get-KnownPackageRefusals $changed 'Disable' $temp -DefinitiveRefusals ([ref]$oem)
  Assert ($oem.Count -eq 0 -and $normal.Count -eq 0) 'Changed device no stale refusal'
  $source=Get-Content -LiteralPath (Join-Path $root 'App/Engine.ps1') -Raw
  Assert ($source -match 'if\(\$RetryHideRefusals\)\{\$refusals=\$oemRefusals\}') 'Explicit retry keeps definitive exclusion'
  Assert ($source -match '\$trialEligible=\$false;\$canUninstall=\$false') 'Alternate experimental/removal blocked'
}finally{if(Test-Path $temp){Remove-Item -LiteralPath $temp -Recurse -Force}}
"OEM protected refusal: $script:n redacted actual reply and persistence checks passed."
