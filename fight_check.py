# Design-time check of the fight model (autokol_tasks.ash) against both accounts' session logs since 2026-11-21:
# monster to-hit by margin, our weapon attack by margin, Saucestorm/Saucegeyser against the formula's base, the hits we
# take against the wiki's damage formula by Damage Absorption, and item drops against rate x (1 + item drop).
# Usage: python3 fight_check.py <dir holding monsters.txt, items.txt, equipment.txt and modifiers.txt unzipped from the
# KoLmafia jar's data folder> <KoLmafia folder>...
# Each KoLmafia folder's sessions/<character>_2026*.txt are read, the character from its saveState in GLOBAL_prefs.txt.
import re,glob,collections,statistics as st,sys,os,math
S=sys.argv[1]
def accounts(folders):
    for d in folders:
        g=open(os.path.join(d,'settings','GLOBAL_prefs.txt'),errors='replace').read()
        for u in re.findall(r'^saveState\.([^=]+)=',g,re.M):
            yield u, os.path.join(d,'sessions',u+'_2026*.txt')
mons={}
for l in open(S+'/monsters.txt',errors='replace'):
    p=l.rstrip('\n').split('\t')
    if len(p)<4: continue
    a=re.search(r'Atk: (-?\d+) Def: (-?\d+) HP: (-?\d+)',p[3])
    if a: mons[p[0].lower()]=(int(a[1]),int(a[2]),int(a[3]),'BOSS' in p[3])
wtype={}
for l in open(S+'/items.txt',errors='replace'):
    p=l.rstrip('\n').split('\t')
    if len(p)>4 and p[4].startswith('weapon'): wtype[p[1].lower()]=p[4]
def rollhits(x,r=5):
    w=a=0
    for t in range(-5,6):
        for u in range(-r,r+1):
            a+=1; w+=(x+u>=t)
    return w/a
STUN={"SOUL BUBBLE","CLUB FOOT","SHIELDBUTT","KNEEBUTT","DISCO DANCE OF DOOM","CURSE OF WEAKSAUCE","ENTANGLING NOODLES","ACCORDION BASH","STEAL ACCORDION"}
monhit=collections.defaultdict(lambda:[0,0,0.0]); atk=collections.defaultdict(lambda:[0,0.0,0.0,0]); spell=collections.defaultdict(list)
fights=0
for acct,pat in accounts(sys.argv[2:]):
    for f in sorted(glob.glob(pat)):
        if f[-12:-4] < "20261121": continue
        stats=None; ml=0; weapon=""; mon=None; rounds={}; acts={}; lose={}; dmg=collections.defaultdict(int)
        def finish():
            global fights
            if not (mon and stats and mon in mons and acts): return
            a,d,hp,boss=mons[mon]; A=a+ml; D=d+ml
            mus,mys,mox=stats
            fights+=1
            last=max(list(acts)+[0])
            for r,act in acts.items():
                # monster's swing this round, unless it died or was stunned by our action
                if r<last and act not in STUN:
                    m=A-mox; k=max(-15,min(15,round(m/3)*3)); c=monhit[k]; c[0]+=1; c[1]+= (r+1) in lose; c[2]+=rollhits(m,5+max(0,mox-200)//20)
                if act=="ATTACK":
                    wt=wtype.get(weapon,"")
                    stat=mox if "ranged" in wt else mus
                    m=stat-D; k=max(-15,min(15,round(m/3)*3)); c=atk[k]; c[0]+=1; c[1]+=dmg.get(r+1,0); c[3]+= (dmg.get(r+1,0)==0); c[2]+=(1-1/22)*(rollhits(m,5+max(0,D-200)//20)*0.91+0.09)
                elif act in ("SAUCESTORM","SAUCEGEYSER") and (r+1) in dmg:
                    base=2*min(50,22+mys//5) if act=="SAUCESTORM" else 65+int(0.4*mys)
                    spell[act].append((dmg[r+1],base))
        for l in open(f,errors='replace'):
            m=re.match(r'> \[INFO\] mus: (\d+)([+-]\d+)\. mys: (\d+)([+-]\d+)\. mox: (\d+)([+-]\d+)',l)
            if m: stats=(int(m[1])+int(m[2]),int(m[3])+int(m[4]),int(m[5])+int(m[6])); continue
            m=re.match(r'> \[INFO\] ML: (-?\d+)',l)
            if m: ml=int(m[1]); continue
            m=re.search(r'weapon=\[([^\]]*)\]',l)
            if m and l.startswith('> [INFO] equipment'): weapon=m[1].lower(); continue
            m=re.match(r'Encounter: (.*)',l)
            if m:
                finish(); mon=m[1].strip().lower(); acts={}; lose={}; dmg=collections.defaultdict(int); continue
            m=re.match(r'Round (\d+): (.*)',l)
            if not m or mon is None: continue
            r=int(m[1]); t=m[2]
            a2=re.match(r'\w+ (attacks|casts (.*))!',t)
            if a2 and not t.startswith('You'):
                acts[r]="ATTACK" if a2[1]=="attacks" else a2[2]
            elif t.startswith('You lose') and 'hit point' in t: lose[r]=1
            else:
                d=re.match(r'.* takes (\d+) damage',t)
                if d: dmg[r]+=int(d[1])
        finish()
print("fights read:",fights)
print("\nMONSTER TO-HIT (its attack+ML minus our buffed Moxie):\n margin rounds  seen  model")
for k in sorted(monhit):
    n,h,p=monhit[k]
    if n>=20: print(f" {k:>4}  {n:6d}  {h/n:5.2f}  {p/n:5.2f}")
print("\nOUR WEAPON ATTACK (hit stat minus defence+ML): damage the monster took the next round\n margin rounds  mean-dmg  no-damage  model-miss")
for k in sorted(atk):
    n,d,p,z=atk[k]
    if n>=10: print(f" {k:>4}  {n:6d}  {d/n:8.1f}  {z/n:8.2f}  {1-p/n:8.2f}")
for s_,L in spell.items():
    ratio=[d/b for d,b in L if b>0]
    print(f"\n{s_}: {len(L)} casts; damage over the formula's base: median {st.median(ratio):.2f}, 10th pct {sorted(ratio)[len(ratio)//10]:.2f}, 90th {sorted(ratio)[9*len(ratio)//10]:.2f}")

# ---- the hits we take, and item drops (user, 2026-12-22: "Use the data collected from runs to improve the model based on
# measurements"). Each hit from a physical, non-boss monster with fixed stats is set against the wiki's formula before
# absorption (its attack + ML, less its delevels this fight, over our buffed Moxie, + 22.5% of the attack, - Damage
# Reduction), by the Damage Absorption on at the time: armour power (hat, shirt, pants, shield), item modifiers and the
# effects gained in the log. Passive skills aren't in the logs, so DA and DR are a little under and the share comes out a
# little over. Drops: every plain-rate drop of a won fight at autoscend's logged item drop bonus.
mdrops={}
for l in open(S+'/monsters.txt',errors='replace'):
    p=l.rstrip('\n').split('\t')
    if len(p)<4 or p[0].lower() not in mons: continue
    elem=bool(re.search(r'\bE: \w+',p[3])) or any(e!='none' for e in re.findall(r'EA: (\w+)',p[3]))
    L=[]
    for d in p[4:]:
        m=re.match(r'(.*) \(([a-z]*)(\d+)\)$',d)
        if m: L.append((m[1].lower(),m[2],int(m[3])))
    mdrops[p[0].lower()]=(elem,L)
power={}; kind={}; sect=""
for l in open(S+'/equipment.txt',errors='replace'):
    if l.startswith('#'): sect=l.lower(); continue
    p=l.rstrip('\n').split('\t')
    if len(p)>=2 and p[1].isdigit():
        power[p[0].lower()]=int(p[1])
        kind[p[0].lower()]='armour' if any(k in sect for k in ('hats','pants','shirts')) or (len(p)>3 and p[3].startswith('shield')) else ''
mods=collections.defaultdict(dict)
for l in open(S+'/modifiers.txt',errors='replace'):
    p=l.rstrip('\n').split('\t')
    if len(p)<3: continue
    for key in ('Damage Absorption','Damage Reduction'):
        m=re.search(key+r': \+?(-?\d+)',p[2])
        if m: mods[(p[0],p[1].lower())][key]=int(m[1])
def wiki_absorb(da): return min(0.9,max(0.0,(math.sqrt(max(0,da)*10)-10)/100))
hits=[]; dropE=collections.defaultdict(float); dropO=collections.defaultdict(int); dropN=collections.defaultdict(int)
for acct,pat in accounts(sys.argv[2:]):
    for f in sorted(glob.glob(pat)):
        if f[-12:-4] < "20261121": continue
        mox=None; ml=0; equip={}; effects=set(); item=None; mon=None; loss=collections.defaultdict(list); got=collections.Counter(); won=False; atkdrop=[]
        def finish2():
            if not (mon and mon in mons and mox is not None): return
            a,d,hp,boss=mons[mon]; elem,L=mdrops[mon]
            da=sum(power.get(i,0) for i in equip.values() if kind.get(i)); dr=0
            for src,names in (('Item',equip.values()),('Effect',effects)):
                for i in names:
                    da+=mods.get((src,i),{}).get('Damage Absorption',0); dr+=mods.get((src,i),{}).get('Damage Reduction',0)
            if not elem and not boss:
                for r,lost in loss.items():
                    A=max(1,a+ml-sum(v for rr,v in atkdrop if rr<=r))
                    raw=max(0,A-mox)+0.225*A-dr
                    if raw>=20: hits.append((acct,raw,max(lost),da))
            if won and item is not None:
                for name,flag,rate in L:
                    if flag!='' or rate<=0 or rate>=100: continue
                    p=min(1.0,rate/100*(1+item/100)); b=min(9,int(p*10))
                    o=1 if got[name]>0 else 0
                    if o: got[name]-=1
                    dropE[b]+=p; dropN[b]+=1; dropO[b]+=o
        for l in open(f,errors='replace'):
            m=re.match(r'> \[INFO\] mus: (\d+)([+-]\d+)\. mys: (\d+)([+-]\d+)\. mox: (\d+)([+-]\d+)',l)
            if m: mox=int(m[5])+int(m[6]); continue
            m=re.match(r'> \[INFO\] ML: (-?\d+)',l)
            if m: ml=int(m[1]); continue
            m=re.match(r'> \[INFO\] Meat Drop: [-\d.]+\s+Item Drop: ([-\d.]+)',l)
            if m: item=float(m[1]); continue
            if l.startswith('> [INFO] equipment'):
                equip={k:v.lower() for k,v in re.findall(r'([\w-]+)=\[([^\]]*)\]',l)}; continue
            m=re.match(r'You acquire an effect: (.*?) \(',l)
            if m: effects.add(m[1].lower()); continue
            m=re.match(r'You lose an effect: (.*)',l)
            if m: effects.discard(m[1].strip().lower()); continue
            m=re.match(r'Encounter: (.*)',l)
            if m:
                finish2(); mon=m[1].strip().lower(); loss=collections.defaultdict(list); got=collections.Counter(); won=False; atkdrop=[]; continue
            m=re.match(r'You acquire an item: (.*?)( \(\d+\))?$',l)
            if m and mon: got[m[1].strip().lower()]+=1; continue
            m=re.match(r'Round (\d+): (.*)',l)
            if not m or mon is None: continue
            r=int(m[1]); t=m[2]
            if 'wins the fight' in t: won=True
            a2=re.match(r'You lose (\d+) hit point',t)
            if a2: loss[r].append(int(a2[1])); continue
            a2=re.search(r'drops (\d+) attack power',t)
            if a2: atkdrop.append((r,int(a2[1])))
        finish2()
print(f"\nHITS TAKEN against the wiki's formula before absorption, by Damage Absorption ({len(hits)} hits):")
print("    DA      hits  hit/formula  wiki's 1-absorbed  share of the wiki's absorption seen")
for lo,hi in ((0,50),(50,150),(150,300),(300,450),(450,600),(600,800),(800,5000)):
    L=[h for h in hits if lo<=h[3]<hi]
    if len(L)<15: continue
    med=st.median(h[2]/h[1] for h in L); w=st.median(wiki_absorb(h[3]) for h in L)
    print(f" {lo:4d}-{hi:<4d} {len(L):6d}  {med:8.2f}  {1-w:12.2f}  {(1-med)/w if w>0.05 else float('nan'):16.2f}")
num=den=0
for acct,raw,lost,da in hits:
    w=wiki_absorb(da)
    if w>=0.2 and lost/raw<=2: num+=(1-lost/raw)*w; den+=w*w
if den: print(f" least squares, where the wiki absorbs 20% or more: {num/den:.2f} of the wiki's absorption (AUTOKOL_DA_EFFECT)")
print("\nITEM DROPS, plain rates on won fights, by the chance rate x (1 + item drop) gives:\n  chance     drops  expected   seen  seen/expected")
for b in sorted(dropN):
    print(f" {b*10:3d}-{b*10+10:<3d}% {dropN[b]:7d}  {dropE[b]:8.1f} {dropO[b]:6d}  {dropO[b]/dropE[b]:8.2f}")

# ---- hits taken in fights that carry an AUTOKOL_FIGHT line (autokol_logFightState: the scripts other than autoscend),
# by zone, against the wiki's formula at the top of its roll (25% of the attack) with the Damage Absorption, Damage
# Reduction, Moxie and Monster Level KoLmafia counted just before the fight (user, 2026-12-28: "test the model against
# results ... maybe its a swim or depth thing"). The line counts for the next turn in its zone only. Pressure is the
# wiki's penalty for the zone (wiki_cache Underwater_adventuring.md); diver is the Better Diver worn.
PRESSURE={"the briny deeps":25,"the brinier deepers":50,"the sunken party yacht":50,"the briniest deepests":75,"an octopus's garden":100,
    "the wreck of the edgar fitzsimmons":100,"madness reef":100,"the mer-kin outpost":100,"the skate park":100,"the coral corral":100,
    "the ice hole":150,"mer-kin colosseum":150,"mer-kin library":150,"mer-kin gymnasium":150,"mer-kin elementary school":150,
    "the marinara trench":200,"anemone mine":200,"the dive bar":200,"the caliginous abyss":200}
zh=collections.defaultdict(list)
seahits=[]
for acct,pat in accounts(sys.argv[2:]):
    for f in sorted(glob.glob(pat)):
        if f[-12:-4] < "20261228": continue
        pend=cur=None; mon=None
        for l in open(f,errors='replace'):
            m=re.match(r'(?:> )?AUTOKOL_FIGHT \S+ \| (.*?) \| DA ([-\d.]+) DR ([-\d.]+) Mox (-?\d+) Mus (-?\d+) ML ([-\d.]+) diver ([-\d.]+)',l)
            if m: pend=(m[1].lower(),float(m[2]),float(m[3]),int(m[4]),float(m[6]),float(m[7])); continue
            m=re.match(r'\[\d+\] (.*)',l)
            if m:
                cur=pend if pend and pend[0]==m[1].strip().lower() else None; pend=None; mon=None; continue
            m=re.match(r'Encounter: (.*)',l)
            if m: mon=m[1].strip().lower(); continue
            m=re.match(r'Round \d+: You lose (\d+) hit point',l)
            if m and cur and mon in mons and not mons[mon][3] and not mdrops[mon][0]:
                zone,da,dr,mox,ml,diver=cur; A=mons[mon][0]+ml
                top=(max(0,A-mox)+0.25*A-dr)*(1-wiki_absorb(da))
                if top>=10:
                    zh[(zone,int(diver))].append(int(m[1])/top)
                    # for the fit below: its attack only (a hit well under the formula's lowest roll is something else,
                    # such as a pufferfish's spines), in a zone whose pressure is known
                    low=(max(0,A-mox)+0.2*A-dr)*(1-wiki_absorb(da))
                    if zone in PRESSURE and int(m[1])>=0.8*low: seahits.append((PRESSURE[zone],A,mox,da,dr,int(m[1])))
print(f"\nHITS TAKEN in AUTOKOL_FIGHT fights, over the formula's biggest hit ({sum(len(v) for v in zh.values())} hits):")
print("  pressure diver  hits    min  median    max  zone")
for (zone,diver),L in sorted(zh.items(),key=lambda kv:(PRESSURE.get(kv[0][0],0),kv[0])):
    print(f"  {PRESSURE.get(zone,0):7d}% {diver:5d} {len(L):5d}  {min(L):5.2f}  {st.median(L):6.2f}  {max(L):5.2f}  {zone}")
# ---- the Moxie pressure takes away (AUTOKOL_PRESSURE_MOXIE, autokol_common.ash): the c that best fits those hits when the
# formula's Moxie is Moxie - c x pressure, never under 0, at the middle of its roll; "inside" counts hits within the
# formula's roll (20% to 25% of the attack), 3% either side.
def seafit(c,factor=1.0):
    e=n=0
    for P,A,mox,da,dr,h in seahits:
        g=max(0,mox-c*P); k=(1-wiki_absorb(da))*factor
        lo=(max(0,A-g)+0.2*A-dr)*k; hi=(max(0,A-g)+0.25*A-dr)*k
        if lo<=0: continue
        e+=math.log(h/((lo+hi)/2))**2; n+=(lo*0.97<=h<=hi*1.03)
    return math.sqrt(e/max(1,len(seahits))),n
if seahits:
    best=min((seafit(x/20)[0],x/20) for x in range(0,61))
    print(f"\nMOXIE LOST TO PRESSURE, fitted to {len(seahits)} of those hits (rms error of the hit, hits inside the formula's roll):")
    for name,c,f in (("the wiki's formula",0,1.0),("every sea hit x 1.6",0,1.6),(f"Moxie - {best[1]:.2f} x pressure (best fit)",best[1],1.0)):
        r,n=seafit(c,f); print(f"  {name:42s} {100*r:5.1f}%  {n}/{len(seahits)}")

