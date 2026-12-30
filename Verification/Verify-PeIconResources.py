"""Verify PE icon group references exact ICO entries, without executing PE."""
from pathlib import Path
import struct,sys,hashlib
from collections import Counter
def u16(b,o):return struct.unpack_from('<H',b,o)[0]
def u32(b,o):return struct.unpack_from('<I',b,o)[0]
def ico(path):
 b=Path(path).read_bytes()
 assert struct.unpack_from('<HH',b)==(0,1)
 n=u16(b,4);out={}
 for i in range(n):
  o=6+16*i;w,h,c,r,p,d,l,start=struct.unpack_from('<BBBBHHII',b,o)
  key=(w,h,c,r,p,d,l);assert key not in out and start+l<=len(b)
  out[key]=b[start:start+l]
 return out
def resources(path):
 b=Path(path).read_bytes();pe=u32(b,0x3c)
 assert b[pe:pe+4]==b'PE\0\0'
 n=u16(b,pe+6);opt=pe+24;size=u16(b,pe+20)
 magic=u16(b,opt);dd=opt+(96 if magic==0x10b else 112 if magic==0x20b else -10000)
 rva=u32(b,dd+16);length=u32(b,dd+20);assert rva and length
 sections=[]
 for i in range(n):
  o=opt+size+i*40;vs,va,rs,raw=struct.unpack_from('<IIII',b,o+8);sections.append((va,vs,rs,raw))
 def off(r,l=1):
  for va,vs,rs,raw in sections:
   if va<=r and r+l<=va+rs:
    o=raw+r-va;assert 0<=o<=len(b)-l;return o
  raise ValueError('RVA outside file-backed section')
 base=off(rva);entries={}
 def walk(rel,keys,seen):
  assert 0<=rel<=length-16 and rel not in seen
  seen=seen|{rel};o=base+rel;count=u16(b,o+12)+u16(b,o+14)
  assert rel+16+8*count<=length
  for i in range(count):
   name,child=struct.unpack_from('<II',b,o+16+8*i)
   if name&0x80000000:
    no=name&0x7fffffff;assert no+2<=length
    chars=u16(b,base+no);assert no+2+chars*2<=length
    name=b[base+no+2:base+no+2+chars*2].decode('utf-16le')
   key=keys+(name,);childrel=child&0x7fffffff
   if child&0x80000000:
    assert len(key)<3;walk(childrel,key,seen)
   else:
    assert len(key)==3 and childrel+16<=length
    data_rva,data_len=struct.unpack_from('<II',b,base+childrel)
    pos=off(data_rva,data_len);assert key not in entries
    entries[key]=b[pos:pos+data_len]
 walk(0,(),set())
 return entries
def verify(exe,iconfile):
 expected=ico(iconfile);rs=resources(exe)
 groups=[(k,v) for k,v in rs.items() if k[0]==14]
 assert len(groups)==1, f'Expected one RT_GROUP_ICON, got {len(groups)}'
 key,grp=groups[0];assert struct.unpack_from('<HH',grp)==(0,1)
 n=u16(grp,4);assert n==len(expected) and len(grp)==6+14*n
 actual={};ids=set()
 for i in range(n):
  o=6+i*14;w,h,c,r,p,d,l,id=struct.unpack_from('<BBBBHHIH',grp,o)
  k=(w,h,c,r,p,d,l);assert k in expected and k not in actual and id not in ids;ids.add(id)
  matches=[v for rk,v in rs.items() if rk[0]==3 and rk[1]==id and rk[2]==key[2]]
  assert len(matches)==1 and len(matches[0])==l and matches[0]==expected[k],f'Icon frame {w or 256} does not match'
  actual[k]=matches[0]
 assert actual==expected
 assert {k[1] for k in rs if k[0]==3}==ids, 'Unexpected unreferenced RT_ICON entries'
 print(f'PASS exact PE RT_GROUP_ICON and all {n} RT_ICON frame bytes; ICO SHA256 {hashlib.sha256(Path(iconfile).read_bytes()).hexdigest()}')
if __name__=='__main__':verify(sys.argv[1],sys.argv[2])
