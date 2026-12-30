"""Dwell Manager remote emblem. Original vector geometry, rendered with Pillow.
Large position-adjusted curves with a simplified small-size directional pad.
Artwork is local and reproducible. All frame sizes are opaque, uncompressed 24-bit Windows DIBs.
"""
from pathlib import Path
from PIL import Image,ImageDraw
import io,struct,sys,hashlib

SIZES=(16,20,24,32,40,48,64,96,128,256)
def icon(n):
    # Square shell tile; a handset and two signal waves form an asymmetric mark.
    ss=8; k=n*ss/128
    im=Image.new('RGBA',(n*ss,n*ss))
    d=ImageDraw.Draw(im)
    def box(*a): return tuple(round(x*k) for x in a)
    def rr(d,a,r,fill): d.rounded_rectangle(box(*a),radius=round(r*k),fill=fill)
    def ell(d,a,fill): d.ellipse(box(*a),fill=fill)
    rr(d,(2,2,126,126),25,'#193C65')
    rr(d,(5,5,123,123),22,'#102340')
    # Two blue arcs above the sending end of the handset.
    for q,pen in ((14,5.5),(26,6)):
        d.arc(box(83-q,45-q,83+q,45+q),start=257,end=338,fill='#65B8FF',width=max(1,round(pen*k)))
    remote=Image.new('RGBA',im.size);rd=ImageDraw.Draw(remote)
    # A single clear silhouette: pale front shell, blue base and dark blue D-pad.
    rr(rd,(40,26,80,104),12,'#63AEF6')
    rr(rd,(40,25,80,71),12,'#E2F2FF')
    ell(rd,(46,35,74,63),'#203D63')
    ell(rd,(54,43,66,55),'#4F9EED')
    if n>=24:
        rr(rd,(48,69,72,75),3,'#203D63')
        rr(rd,(52,80,68,86),3,'#234469')
    else: rr(rd,(48,70,72,78),4,'#203D63')
    remote=remote.rotate(-24,resample=Image.Resampling.BICUBIC,center=(round(60*k),round(64*k)))
    im=Image.alpha_composite(im,remote)
    out=im.resize((n,n),Image.Resampling.LANCZOS)
    background=Image.new('RGBA',(n,n),'#102340')
    return Image.alpha_composite(background,out).convert('RGB')
def dib(im):
    # BITMAPINFOHEADER BI_RGB (biSizeImage=0), 24-bit BGR XOR and a 1-bit
    # all-zero AND mask. Each bottom-up row is DWORD aligned.
    n=im.width
    xor=bytearray()
    raw=im.convert('RGB').tobytes()
    pad=b'\x00'*((-n*3)%4)
    for y in range(n-1,-1,-1):
        row=raw[y*n*3:(y+1)*n*3]
        for x in range(n):r,g,b=row[x*3:x*3+3];xor.extend((b,g,r))
        xor.extend(pad)
    and_mask=bytes(((n+31)//32)*4*n)
    return struct.pack('<IiiHHIIiiII',40,n,n*2,1,24,0,0,0,0,0,0)+xor+and_mask

def make(path):
    entries=[]
    for n in SIZES:
        im=icon(n)
        content=dib(im)
        entries.append((n,content))
    offset=6+16*len(entries); buf=bytearray(struct.pack('<HHH',0,1,len(entries)))
    for n,content in entries:
        k=n if n<256 else 0
        buf+=struct.pack('<BBBBHHII',k,k,0,0,1,24,len(content),offset)
        offset+=len(content)
    for _,content in entries:buf+=content
    path.write_bytes(buf)
    icon(64).save(path.with_name('DwellManagerBrand.png'),format='PNG',optimize=False)
    print(hashlib.sha256(buf).hexdigest(),len(buf),path)
if __name__=='__main__':make(Path(sys.argv[1] if len(sys.argv)>1 else Path(__file__).with_name('FireTVTidy.ico')))
