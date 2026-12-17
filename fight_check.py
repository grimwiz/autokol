# Design-time check of the fight model (autokol_tasks.ash) against both accounts' session logs since 2026-11-21:
# monster to-hit by margin, our weapon attack by margin, Saucestorm/Saucegeyser against the formula's base.
# Usage: python3 fight_check.py <dir holding monsters.txt and items.txt unzipped from the KoLmafia jar> <KoLmafia folder>...
# Each KoLmafia folder's sessions/<character>_2026*.txt are read, the character from its saveState in GLOBAL_prefs.txt.
import re,glob,collections,statistics as st,sys,os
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
