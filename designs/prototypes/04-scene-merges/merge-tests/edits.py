"""Random edits on both sides of a merge, judged against a known answer: git and gdmerge on the SAME scenes and edits.
   python3 edits.py <gdmerge> <count> [seed] [godotwright's dist/cli.js]
   DRIVER=scene-merge.sh python3 edits.py ...      also runs our driver; gdmerge must then be on PATH. (gdmerge 0.3.6, git, Python 3)
Each scene has 8 nodes. Each side makes 1 to 3 edits: set, add, delete, rename, move. The answer is merged field by field on
the model; when both sides changed the same thing there is no answer and the tool should ask. Every case is written twice,
with Godot's unique ids and without. "broken" is judged here, not by gdmerge, as Godot reads the file: a node whose parent is missing or comes later, or two nodes
with one path. Where gdmerge's own check disagrees, the count says so."""
import collections,os,random,re,subprocess,sys,tempfile
GD,N,seed=sys.argv[1],int(sys.argv[2]),int(sys.argv[3]) if len(sys.argv)>3 else 1; GW=sys.argv[4] if len(sys.argv)>4 else None
d=tempfile.mkdtemp(); f=lambda x:f"{d}/{x}.tscn"
def path(m,i): return "." if i==0 else m[i][0] if m[i][1]==0 else path(m,m[i][1])+"/"+m[i][0]
def under(m,i): return {i}|{y for k in m if k and m[k][1]==i for y in under(m,k)}
def write(m,name,ids):      # model: id -> [name, parent id, {property: value}]
    o=['[gd_scene format=3 uid="uid://c1"]\n']
    def w(i):
        n,p,q=m[i]
        o.append('[node name="%s" type="Node2D"%s%s]'%(n,"" if i==0 else ' parent="%s"'%path(m,p)," unique_id=%d"%(100000007+i*7919) if ids else ""))
        o.extend("%s = %s"%x for x in sorted(q.items())); o.append("")
        for k in m:
            if k and m[k][1]==i: w(k)
    w(0); open(f(name),"w").write("\n".join(o))
def edit(m,r,new):
    m={k:[v[0],v[1],dict(v[2])] for k,v in m.items()}
    for _ in range(r.randint(1,3)):
        op=r.choice(["set","set","add","del","ren","move"]); c=[k for k in m if k]; i=r.choice(c) if c else 0
        if op=="set" or not i: m[i][2][r.choice(["z_index","visible_x","rot"])]=r.randint(10,99)
        elif op=="add": new[0]+=1; m[new[0]]=["N%d"%new[0],r.choice(list(m)),{"z_index":r.randint(10,99)}]
        elif op=="del": [m.pop(k) for k in under(m,i)]
        elif op=="ren": new[0]+=1; m[i][0]="R%d"%new[0]
        else: m[i][1]=r.choice([k for k in m if k not in under(m,i)])
    return m
def answer(b,o,t):          # None: both sides changed the same thing
    R={}
    for k in set(b)|set(o)|set(t):
        B,O,T=b.get(k),o.get(k),t.get(k)
        if B is None: R[k]=O or T; continue
        if O is None or T is None:
            X=O or T
            if X is not None and X!=B: return None
            continue
        v=[]
        for a in(0,1):
            if O[a]!=B[a] and T[a]!=B[a] and O[a]!=T[a]: return None
            v.append(O[a] if O[a]!=B[a] else T[a])
        q={}
        for a in set(B[2])|set(O[2])|set(T[2]):
            x,y,z=B[2].get(a),O[2].get(a),T[2].get(a)
            if y!=x and z!=x and y!=z: return None
            u=y if y!=x else z
            if u is not None: q[a]=u
        R[k]=[v[0],v[1],q]
    for k in R:
        s=set(); i=k
        while i:
            if i in s or i not in R: return None
            s.add(i); i=R[i][1]
    ps=[path(R,k) for k in R]
    return R if len(set(ps))==len(ps) else None
def read(name):
    out=[]
    for s in re.sub(r" unique_id=\d+","",open(f(name)).read()).split("\n["):
        L=[x for x in s.split("\n") if x.strip()]
        if L and "node name=" in L[0]: out.append(L[0].lstrip("[")+"|"+"|".join(sorted(L[1:])))
    return sorted(out)
def broken(name):
    seen=set()
    for n,p in re.findall(r'\[node name="([^"]*)"[^\]]*?(?: parent="([^"]*)")?(?: unique_id=\d+)?\]',open(f(name)).read()):
        q=n if p=="." else p+"/"+n if p else "."
        if q in seen or p and p not in seen: return True
        seen.add(q)
    return False
cnt=collections.defaultdict(collections.Counter); need=0
for n in range(N):
    r=random.Random(seed*100000+n); b={0:["Root",0,{}]}
    for i in range(1,8): b[i]=["A%d"%i,r.choice(list(b)),{"z_index":1,"rot":2,"visible_x":3}]
    new=[100]; o=edit(b,r,new); t=edit(b,r,new); T=answer(b,o,t); need+=T is None
    for ids in(True,False):
        write(b,"b",ids); write(t,"t",ids)
        if T: write(T,"x",ids)
        for tool,cmd in(("gdmerge",[GD,"merge",f("b"),f("r"),f("t")]),("git",["git","merge-file",f("r"),f("b"),f("t")]),
                ("godotwright",["node",GW,"merge","--driver","--name","a.tscn",f("b"),f("r"),f("t")] if GW else None),
                ("driver",["sh",os.environ["DRIVER"],f("b"),f("r"),f("t"),"7","a.tscn"] if "DRIVER" in os.environ else None)):
            if not cmd: continue
            write(o,"r",ids)
            if subprocess.run(cmd,capture_output=True).returncode: s="asked, rightly" if T is None else "asked, not needed"
            else:
                bad=broken("r"); ok=subprocess.run([GD,"check",f("r")],capture_output=True).returncode==0
                s="broken" if bad else "should have asked" if T is None else "right" if read("r")==read("x") else "wrong"
                if bad and ok: s+=" and check passes"
                if not bad and not ok: s+=" and check fails"
            cnt[tool,ids][s]+=1
print(N,"merges, seed",seed,"-",need,"without an answer")
for k,v in cnt.items(): print(k[0],"with ids" if k[1] else "without ids",dict(sorted(v.items())))
