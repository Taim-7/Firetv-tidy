param($Root)
$ErrorActionPreference='Stop'
. "$(Resolve-Path $Root)/App/Discovery.ps1"
$script:fake=0
function Get-LocalDiscoveryScopes {
 if($script:fake -eq 2){throw 'offline'}
 if($script:fake -eq 0){return [pscustomobject]@{Address='192.168.2.2';Cidr='192.168.2.0/24'}}
 return [pscustomobject]@{Address='10.0.1.9';Cidr='10.0.1.0/24'}
}
$a=Get-TVChoiceNetworkKey;$script:fake=1;$b=Get-TVChoiceNetworkKey;$script:fake=2;$none=Get-TVChoiceNetworkKey
if(!$a -or !$b -or $a -ceq $b -or $none){throw 'network stamp failed or did not discriminate'}
$manual=Get-TVChoiceNetworkKey -AllowNoDiscoveryScope
if(!$manual -or $manual -notmatch ':manual$'){throw 'manual route context unavailable'}
'Network identity checks passed: distinguish two locations, discovery fails closed offline, manual context remains trackable; no remote traffic.'
