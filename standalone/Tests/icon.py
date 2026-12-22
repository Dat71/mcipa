"""Generate the standalone MCIPA 1024px icon using vector geometry and stdlib PNG."""
import math, pathlib, struct, zlib

N = 1024
def inside(x,y, poly):
    return all((bx-ax)*(y-ay) - (by-ay)*(x-ax) >= 0
               for (ax,ay),(bx,by) in zip(poly,poly[1:]+poly[:1]))
def png_chunk(kind,data):
    return struct.pack(">I",len(data))+kind+data+struct.pack(">I",zlib.crc32(kind+data))

top = [(512,208),(789,355),(512,502),(235,355)]
left = [(235,374),(503,515),(503,809),(235,666)]
right = [(521,515),(789,374),(789,666),(521,809)]
stripes = [([(562,559+i*69),(739,468+i*69),(739,497+i*69),(562,588+i*69)], i) for i in range(3)]
topmark=[(510,301),(635,362),(510,428),(386,362)]
def orient(p):
    if not inside(sum(x for x,y in p)/len(p), sum(y for x,y in p)/len(p), p):
        return p[::-1]
    return p
T,L,R,M=map(orient,[top,left,right,topmark])
stripes=[(orient(p), i) for p,i in stripes]
raw=bytearray()
for y in range(N):
    raw.append(0)
    for x in range(N):
        rad=max(0,1-math.hypot(x-460,y-305)/640)
        rgb=(int(9+17*rad),int(20+43*rad),int(24+38*rad))
        if inside(x,y,T): rgb=(118,246,185)
        if inside(x,y,M): rgb=(44,145,113)
        if inside(x,y,L): rgb=(27,105,91)
        if inside(x,y,R): rgb=(52,174,124)
        for path, i in stripes:
            if inside(x,y,path): rgb=((10,87,64),(10,87,64),(162,255,210))[i]
        raw.extend(rgb)
dest=pathlib.Path(__file__).resolve().parents[1]/"App/Assets.xcassets/AppIcon.appiconset/icon.png"
dest.write_bytes(b"\x89PNG\r\n\x1a\n"+png_chunk(b"IHDR",struct.pack(">IIBBBBB",N,N,8,2,0,0,0))+png_chunk(b"IDAT",zlib.compress(raw,9))+png_chunk(b"IEND",b""))
