#!/usr/bin/env python3
"""Parse KoLmafia's ChoiceAdventures.java (github.com/kolmafia/kolmafia, src/main/java/net/sourceforge/kolmafia/session/)
into autokol_nc_map.json: every choice adventure and spoiler with its options and the items they give. Run from a
folder holding kolsrc/ChoiceAdventures.java."""
import re,json,sys
src=open('kolsrc/ChoiceAdventures.java',encoding='utf-8').read()
def balanced(s,i):
    depth=0;j=i;inq=False
    while j<len(s):
        c=s[j]
        if inq:
            if c=='\\': j+=2; continue
            if c=='"': inq=False
        else:
            if c=='"': inq=True
            elif c=='(': depth+=1
            elif c==')':
                depth-=1
                if depth==0: return j
        j+=1
    return -1
out=[]
for m in re.finditer(r'//\s*([^\n]*)\n\s*new Choice(?:Adventure|Spoiler)\(',src):
    title=m.group(1).strip()
    start=src.index('(',m.end()-1)
    end=balanced(src,start)
    body=re.sub(r'//[^\n]*','',src[start+1:end])
    idm=re.match(r'\s*(\d+)\s*,\s*"([^"]*)"\s*,\s*"([^"]*)"',body)
    idm2=re.match(r'\s*(\d+)\s*,\s*"([^"]*)"\s*,\s*(?:new|SKIP)',body)
    if idm: cid,group,zone=int(idm.group(1)),idm.group(2),idm.group(3)
    elif idm2: cid,group,zone=int(idm2.group(1)),idm2.group(2),idm2.group(2)
    else: continue
    opts=[]
    for om in re.finditer(r'new ChoiceOption\(',body):
        os_=om.end()-1; oe=balanced(body,os_)
        args=re.findall(r'"((?:[^"\\]|\\.)*)"',body[os_:oe])
        opts.append(args)
    out.append({'id':cid,'title':title,'group':group,'zone':zone,'options':opts})
json.dump(out,open('nc_map.json','w'),indent=0)
print(len(out),'choice adventures;', sum(1 for c in out for o in c['options'] if len(o)>1),'options naming an item')
zones={}
for c in out: zones.setdefault(c['zone'],[]).append(c)
for z in ["Whitey's Grove","The Black Forest","The Spooky Forest","The Haunted Kitchen","The Haunted Billiards Room","The Haunted Conservatory","Cobb's Knob Barracks","The Dark Neck of the Woods","The Daily Dungeon","The Sleazy Back Alley","The Haunted Pantry","The Outskirts of Cobb's Knob"]:
    for c in zones.get(z,[]):
        print(f"{z} | {c['id']} {c['title']}: " + " / ".join(f"{i+1}:{o[0]}" + (f" [{o[1]}]" if len(o)>1 else "") for i,o in enumerate(c['options']))[:400])
