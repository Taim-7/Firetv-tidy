$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot
. (Join-Path $root 'App/Engine.ps1')
. (Join-Path $root 'App/Discovery.ps1')
$script:count=0
function Check([bool]$OK,[string]$Name){if(-not $OK){throw $Name};$script:count++}
function Make-Reply([uint32]$Cmd,[uint32]$Arg0,[uint32]$Arg1,[byte[]]$Payload,[switch]$BadChecksum,[switch]$BadMagic) {
    $h=New-Object byte[] 24;$sum=[uint32]0;foreach($b in $Payload){$sum+=$b}
    if($BadChecksum){$sum++}
    $magic=($Cmd -bxor [uint32]::MaxValue);if($BadMagic){$magic=0}
    $fields=@($Cmd,$Arg0,$Arg1,[uint32]$Payload.Length,$sum,$magic)
    for($i=0;$i -lt 6;$i++){[BitConverter]::GetBytes([uint32]$fields[$i]).CopyTo($h,4*$i)}
    return (Read-DiscoveryAdbHeader $h)
}
$hello=New-DiscoveryAdbHello
Check ($hello.Length -eq 31 -and [BitConverter]::ToUInt32($hello,0) -eq 0x4e584e43 -and [BitConverter]::ToUInt32($hello,12) -eq 7) 'hello packet'
$cnxn=[uint32]0x4e584e43;$auth=[uint32]0x48545541
$tv=[Text.Encoding]::ASCII.GetBytes("device::ro.product.model=AFTSS;ro.product.name=firetv;`0")
$header=Make-Reply $cnxn 0x01000000 4096 $tv
$noNull=[Text.Encoding]::ASCII.GetBytes('device::ro.product.model=AFTSS;');Check ((Read-DiscoveryAdbReply (Make-Reply $cnxn 0x01000000 4096 $noNull) $noNull) -ceq 'Fire TV reported') 'modern banner without NUL'
$internalNull=[Text.Encoding]::ASCII.GetBytes("device::ro.product.model=AFTSS;`0x=1;");Check ((Read-DiscoveryAdbReply (Make-Reply $cnxn 0x01000000 4096 $internalNull) $internalNull) -ceq 'Invalid') 'embedded NUL rejected'
Check ((Read-DiscoveryAdbReply $header $tv) -ceq 'Fire TV reported') 'reported AFT model'
$generic=[Text.Encoding]::ASCII.GetBytes("device::ro.product.model=Pixel;ro.product.name=phone;`0")
Check ((Read-DiscoveryAdbReply (Make-Reply $cnxn 0x01000000 4096 $generic) $generic) -ceq 'Other ADB') 'non-TV model excluded'
$falseManufacturer=[Text.Encoding]::ASCII.GetBytes("device::ro.product.model=AFTSS;ro.product.manufacturer=Other;`0")
Check ((Read-DiscoveryAdbReply (Make-Reply $cnxn 0x01000000 4096 $falseManufacturer) $falseManufacturer) -ceq 'Other ADB') 'contradictory manufacturer excluded'
$token=New-Object byte[] 20
Check ((Read-DiscoveryAdbReply (Make-Reply $auth 1 0 $token) $token) -ceq 'Approval required') 'AUTH not labelled Fire TV'
Check ($null -eq (Make-Reply $auth 2 0 $token)) 'AUTH response from wrong direction rejected'
Check ($null -eq (Make-Reply $cnxn 0x01000000 4096 $tv -BadMagic)) 'invalid magic'
Check ((Read-DiscoveryAdbReply (Make-Reply $cnxn 0x01000000 4096 $tv -BadChecksum) $tv) -eq 'Invalid') 'invalid checksum'
$oversize=New-Object byte[] 4097;Check ($null -eq (Make-Reply $cnxn 0x01000000 4096 $oversize)) 'payload capped'
$duplicate=[Text.Encoding]::ASCII.GetBytes("device::ro.product.model=AFTSS;ro.product.model=Pixel;`0")
Check ((Read-DiscoveryAdbReply (Make-Reply $cnxn 0x01000000 4096 $duplicate) $duplicate) -eq 'Invalid') 'duplicate identity key'
$scope=New-DiscoveryScope '192.168.10.2' 23
Check ((Get-DiscoveryTargets @($scope)).Count -eq 509) 'bounded /23 includes adjacent block'
Check (Test-InDiscoveryScope '192.168.11.200' @($scope)) 'neighbor block'
Check (-not (Test-InDiscoveryScope '192.168.12.20' @($scope))) 'outside selected subnet'
Check (-not (Test-InDiscoveryScope '8.8.8.8' @($scope))) 'public excluded'
$script:CancelRequested=$false;$script:AdbPath='fixture';$script:queries=@()
function Invoke-Adb($AdbArguments,$TimeoutSeconds,[switch]$AllowFailure) {
 $script:queries+=@($AdbArguments -join ' ');$ep=$AdbArguments[1]
 if ($AdbArguments[-1] -eq 'get-state') {
   $state=if($ep -eq '192.168.10.5:5555'){'offline'}else{'device'}
   return [pscustomobject]@{Code=0;Out=$state;Error=''}
 }
 $manufacturer=if($ep -eq '192.168.10.4:5555'){'Other'}else{'Amazon'}
 if ($AdbArguments[-1] -eq 'ro.product.model') {return [pscustomobject]@{Code=0;Out='AFTSS';Error=''}}
 return [pscustomobject]@{Code=0;Out=$manufacturer;Error=''}
}
$lines="192.168.10.3:5555 device model:AFTSS`n192.168.10.4:5555 device model:AFTSS`n192.168.10.5:5555 device model:AFTSS`n192.168.10.6:5555 device model:Pixel`n192.168.12.2:5555 device model:AFTSS`n192.168.10.7:5555 unauthorized model:AFTSS"
$r=@(Get-VerifiedFireTVAdbEndpoints $lines @($scope) '')
Check (($r -join ',') -ceq '192.168.10.3:5555') 'only live confirmed manufacturer/model'
Check ($script:queries.Count -eq 7 -and -not ($script:queries -match '10.6|12.2|10.7')) 'only known in-scope authorized sessions queried'
function Set-TidyProgress($x){}
function Update-TidyUI{}
function Write-TidyLog($x){}
function Get-LocalDiscoveryScopes {@($scope,(New-DiscoveryScope '192.168.20.2' 24))}
$script:AdbPath='';$script:scanScope=@()
function Invoke-TcpDiscovery($Scopes,$ExpectedKey){$script:scanScope=@($Scopes|ForEach-Object Address);return @('192.168.20.3:5555')}
$refused=$false;try{$null=Find-NetworkTVEndpoints}catch{$refused=$true};Check ($refused -and -not $script:scanScope.Count) 'multiple LANs never scanned automatically'
$r=@(Find-NetworkTVEndpoints -SelectedScope (New-DiscoveryScope '192.168.20.2' 24))
Check (($script:scanScope -join ',') -ceq '192.168.20.2' -and $script:LastDiscovery.SourceAddress -ceq '192.168.20.2') 'only selected interface and subnet'
$script:LastDiscovery.VerifiedAdb=@('192.168.10.3:5555','192.168.20.3:5555')
$r=@(Confirm-NetworkTVEndpoints @('192.168.10.3:5555','192.168.020.003:5555','192.168.20.3:5555','8.8.8.8:5555'))
Check (($r -join ',') -ceq '192.168.20.3:5555') 'outside selected subnet excluded; canonical duplicate deduped'
"Dwell discovery protocol: $script:count checks passed"
