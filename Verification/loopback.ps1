param($Root)
$ErrorActionPreference='Stop';$rootPath=(Resolve-Path $Root).Path
. "$rootPath/App/Engine.ps1";. "$rootPath/App/Discovery.ps1"
function Update-TidyUI {}
$script:CancelRequested=$false
# Actual Windows-targeted PowerShell/.NET TCP helper; loopback only, no LAN contacted.
$listener=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
$closed=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
try{
 $listener.Start();$closed.Start()
 $open='127.0.0.1:'+$listener.LocalEndpoint.Port
 $no='127.0.0.1:'+$closed.LocalEndpoint.Port;$closed.Stop()
 if(!(Test-NetworkEndpoint $open 450)){throw 'missed live listener'}
 if(Test-NetworkEndpoint $no 450){throw 'displayed refused listener'}
 $listener.Stop()
 if(Test-NetworkEndpoint $open 450){throw 'kept stale listener'}
 $script:CancelRequested=$true;$didThrow=$false;try{Test-NetworkEndpoint $open 450|Out-Null}catch{$didThrow=$true}
 if(!$didThrow){throw 'cancel ignored'}
 'Passed 4 real loopback checks: responding, refused, respondent stopped and pre-cancelled. No LAN or TV contacted.'
}finally{$listener.Stop();$closed.Stop()}
