import json, sys, re, shutil
from pathlib import Path
from PIL import Image,ImageDraw
p=Path(sys.argv[1]); shots={}
for q in (p/'Screens',p/'WideScreens'):
 if not (q/'manifest.json').exists():continue
 index=json.loads((q/'manifest.json').read_text('utf8'))
 for x in index:
    for f in x['attachments']:
        name=f['suggestedHumanReadableName'].split('_')[0]; path=q/f['exportedFileName']
        if not re.match(r'\d+-',name) or not path.exists():continue
        shots[name]=path
(p/'UI').mkdir(exist_ok=True)
for n,path in shots.items():shutil.copyfile(path,p/'UI'/(n+'.png'))
for idx in range(0,len(shots),6):
    board=Image.new('RGB',(1200,1260),'#bcc4ce');d=ImageDraw.Draw(board)
    for j,(name,f) in enumerate(sorted(shots.items())[idx:idx+6]):
        a=Image.open(f);size=a.size;a.thumbnail((389,595),Image.LANCZOS);x,y=(j%3)*400,(j//3)*630; board.paste(a,(x+(400-a.width)//2,y+20)); d.text((x+10,y+3),name+' '+str(size),fill='black');
    board.save(p/('board%d.png'%(idx//6)))
print('Screens:',len(shots))

