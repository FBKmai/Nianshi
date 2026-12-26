from PIL import Image, ImageDraw
from math import hypot
from pathlib import Path
import json

out = Path('App/Assets.xcassets/AppIcon.appiconset'); out.mkdir(parents=True, exist_ok=True)
info = {'info': {'author':'xcode', 'version':1}}
(out.parent/'Contents.json').write_text(json.dumps(info))
(out/'Contents.json').write_text(json.dumps(dict(info, images=[dict(filename='Icon.png', size='1024x1024', platform='ios', idiom='universal')])))
a = Image.new('RGB',(1024,1024)); pix = a.load()
for y in range(1024):
    for x in range(1024):
        t = min(1, hypot(x-80,y-115) / 1110)
        pix[x,y] = tuple(round(u+(v-u)*t) for u,v in zip((91,184,255),(43,61,206)))
a = a.resize((3072,3072)); d=ImageDraw.Draw(a)
def bounds(x,y,r): return tuple(3*v for v in (x-r,y-r,x+r,y+r))
from math import cos, sin, radians
for angle in range(-46,250):
    t=radians(angle); d.ellipse(bounds(508+307*cos(t),519+307*sin(t),41),fill='#F6FAFF')
for x,y,r in [(654,228,69),(797,353,17)][:1]: d.ellipse(bounds(x,y,r),fill='#FFE69E')
for start,end in [((362,517),(473,623)),((473,623),(680,424))]:
    for p in range(201):
        t=p/200; d.ellipse(bounds(start[0]*(1-t)+end[0]*t,start[1]*(1-t)+end[1]*t,44),fill='#FFFFFF')
a.resize((1024,1024),Image.LANCZOS).save(out/'Icon.png')
