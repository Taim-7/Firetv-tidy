from PIL import Image,ImageDraw
from pathlib import Path
import sys,random
new=Image.open(sys.argv[1]);old=Image.open(sys.argv[2])
def navy(c):r,g,b,a=c;return a>128 and 8<=r<=42 and 18<=g<=58 and 32<=b<=90 and b-g>=10
def blue(c):r,g,b,a=c;return a>128 and 30<=r<=155 and 85<=g<=205 and b>=160 and b-g>=28
def pale(c):r,g,b,a=c;return a>128 and r>=155 and g>=180 and b>=210 and b-r>=10
def evaluate(actual,reference):
 a=list(actual.convert('RGBA').get_flattened_data());ref=list(reference.convert('RGBA').get_flattened_data());area=len(a)
 n=sum(map(navy,a));bl=sum(map(blue,a));pa=sum(map(pale,a));core=match=art=matchart=0
 for c,e in zip(a,ref):
  if e[3]<220:continue
  core+=1;near=c[3]>128 and all(abs(c[i]-e[i])<=42 for i in range(3));match+=near
  if blue(e) or pale(e):art+=1;matchart+=near
 yes=(n>=area//7 and bl>=max(3,area//13) and pa>=max(2,area//100) and core>=area//2 and art>=max(5,area//15) and match*100>=core*80 and matchart*100>=art*65)
 return yes,(n,bl,pa,match,core,matchart,art)
for n in sorted(x[0] for x in new.ico.sizes()):
 im=new.ico.getimage((n,n));before=old.ico.getimage((n,n))
 ok,counts=evaluate(im,im);assert ok,(n,counts)
 assert not evaluate(before,im)[0],f'Old passed {n}'
 # Exact same palette distribution, but shuffled positions must fail shape.
 pix=list(im.convert('RGBA').get_flattened_data());random.Random(n).shuffle(pix);bad=Image.new('RGBA',(n,n));bad.putdata(pix)
 assert not evaluate(bad,im)[0],f'Shuffled passed {n}'
 # Slight shell roundtrip RGB shifts, alpha preserved.
 delta=im.convert('RGBA').point([min(255,i+8) for i in range(256)]*3+list(range(256)))
 assert evaluate(delta,im)[0],f'Small differences failed {n}'
 print(n,counts,'positive, old/shuffled negative, bounded-rounding positive')
print('PASS all ten source frame thresholds; 40 cases, modeled artwork verifier, not System.Drawing native')
