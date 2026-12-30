param($Root)
$ErrorActionPreference='Stop'
. "$Root/App/Engine.ps1";. "$Root/App/Discovery.ps1"
$script:CancelRequested=$false
function Update-TidyUI {}
$active=@();$closed=@();$answers=@();$expected=@();$checked=0
try {
 for($i=0;$i -lt 6;$i++){
  $a=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0);$a.Start();$active+=@($a)
  $answers+='127.0.0.1:'+([string]$a.LocalEndpoint.Port);$expected+=$answers[-1]
  $b=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0);$b.Start();$closed+=@($b);$answers+='127.0.0.1:'+([string]$b.LocalEndpoint.Port)
 }
 foreach($b in $closed){$b.Stop()}
 $answers+=@($expected[0],'not-an-address')
 $r=@(Confirm-NetworkTVEndpoints $answers)
 if(($r -join ',') -cne ($expected -join ',')){throw 'mixed loopback confirmation incorrect'}
 $checked++
 $active[2].Stop();$r=@(Confirm-NetworkTVEndpoints $answers)
 if($r.Count -ne 5 -or $expected[2] -cin $r){throw 'stale stopped listener still shown'}
 $checked++
 $script:CancelRequested=$true;$errorThrown=$false;try{$null=Confirm-NetworkTVEndpoints $answers}catch{$errorThrown=$true}
 if(!$errorThrown){throw 'pre-cancelled check must fail closed'};$checked++
 "Passed $checked real loopback batches: 6 responders plus 6 closed ports, duplicate/invalid endpoints ignored, stopped responder removed, cancellation fail-closed."
}finally{foreach($x in $active+$closed){$x.Stop()}}
