import pathlib, socket, struct, subprocess, threading, time
ROOT=pathlib.Path(__file__).resolve().parents[1]
PWSH='/tmp/tidy28-tools/powershell/pwsh'
def frame(cmd,a,b,p, corrupt=False):
    c=int.from_bytes(cmd,'little');return struct.pack('<6I',c,a,b,len(p),sum(p)+(1 if corrupt else 0),c^0xffffffff)+p
CNXN=lambda p:frame(b'CNXN',0x01000000,4096,p)
cases={
 'tv': CNXN(b'device::ro.product.model=AFTSS;ro.product.name=firetv;\0'),
 'slow_tv': CNXN(b'device::ro.product.model=AFTMM;\0'),
 'auth': frame(b'AUTH',1,0,b'Q'*20),
 'phone': CNXN(b'device::ro.product.model=Pixel;\0'),
 'generic': b'HTTP/1.1 200 OK\r\n\r\nnot adb',
 'bad':frame(b'CNXN',0x01000000,4096,b'device::ro.product.model=AFTSS;\0',True),
 'silent':None,
}
servers={};received={}
def serve(k,s,answer):
    s.settimeout(5)
    try:
        c,_=s.accept()
        with c:
            c.settimeout(2)
            data=b''
            while len(data)<31:
                piece=c.recv(31-len(data))
                if not piece:break
                data+=piece
            received[k]=data
            if answer is not None:
                if k=='slow_tv':time.sleep(.15);c.sendall(answer[:7]);time.sleep(.08);c.sendall(answer[7:])
                else:c.sendall(answer)
                try:received[k]+=c.recv(4096)
                except OSError:pass
            else:time.sleep(1.5)
    except OSError:pass
    finally:s.close()
for k,a in cases.items():
 s=socket.socket();s.bind(('127.0.0.1',0));s.listen();servers[k]=s.getsockname()[1]
 threading.Thread(target=serve,args=(k,s,a),daemon=True).start()
args=','.join("'127.0.0.1:%d'"%port for port in servers.values())
script=f"""
$ErrorActionPreference='Stop'
. '{ROOT}/App/Engine.ps1';. '{ROOT}/App/Discovery.ps1'
$script:CancelRequested=$false
$script:LastDiscovery=[pscustomobject]@{{VerifiedAdb=@();PendingApproval=@()}}
function Update-TidyUI {{}}
$r=@(Confirm-NetworkTVEndpoints @({args}) -ScanAll)
[string]::Join(',', $r)
[string]::Join(',', $script:LastDiscovery.PendingApproval)
$script:LastDiscovery | Add-Member -NotePropertyName ProtocolConfirmed -NotePropertyValue $r -Force
$script:LastDiscovery | Add-Member -NotePropertyName ProbeComplete -NotePropertyValue $true -Force
$reuse=@(Confirm-NetworkTVEndpoints @({args}))
if(($reuse -join ',') -cne ($r -join ',')){{throw 'Cached completed protocol result was not reused'}}
"""
t=time.monotonic();q=subprocess.run([PWSH,'-NoProfile','-NonInteractive','-Command',script],capture_output=True,text=True,check=True);dt=time.monotonic()-t
a=q.stdout.strip().splitlines()
assert a==[','.join('127.0.0.1:%d'%servers[k] for k in ('tv','slow_tv')),f"127.0.0.1:{servers['auth']}"],(a,q.stderr)
for k in cases:
 assert received[k]==bytes.fromhex('434E584E00000001001000000700000032020000BCB1A7B1686F73743A3A00'),(k,received.get(k))
print(f'Isolated protocol fixture: baseline TCP would list 7/7 open ports; single pass identifies 2/2 actual model reports, rejects 4 non-TV/invalid/silent, marks 1 AUTH unconfirmed. Completed protocol results reused without a second connection. No credentials or ADB commands sent; {dt:.2f}s including PowerShell startup.')
