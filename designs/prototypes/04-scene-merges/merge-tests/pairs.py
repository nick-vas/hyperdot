"""Rebuild merges from pairs of successive commits to one scene, and run them through git and gdmerge.
   python3 pairs.py <gdmerge> <repository> <out.jsonl>      (gdmerge 0.3.6, git, Python 3)
   DRIVER=scene-merge.sh python3 pairs.py ...      also runs our driver; gdmerge must then be on PATH
Versions of one scene: A, then B (one commit), then C (the next commit to that scene).
1. git takes B's change out of C, which gives a second branch T.  Cannot: the pair is "git-conflict", and gdmerge gets the
   same three files. Nobody knows the right answer there, so only "conflict", "check passes" and "check fails" are counted.
   "late" and "child first": the merged file lists a node before its parent, so Godot 4.8 loses its place.
2. Otherwise B and T are merged over A. The answer should be C, which is known."""
import collections,json,os,re,subprocess,sys,tempfile
from canon import canon
GD,repo,out=sys.argv[1:4]
def git(*a): return subprocess.run(["git","-C",repo,*a],capture_output=True).stdout
d=tempfile.mkdtemp(); p=lambda k:f"{d}/{k}.tscn"
def put(k,x): open(p(k),"wb").write(x)
def check(k): return subprocess.run([GD,"check",p(k)],capture_output=True).returncode==0
def nodes(k): return [("." if not q else n if q=="." else q+"/"+n,q) for n,q in
    re.findall(r'(?m)^\[node name="([^"]*)"(?:[^\n]*? parent="([^"]*)")?',open(p(k),errors="replace").read())]
def late(k):                # nodes that stand before their own parent: Godot 4.8 then moves them to the root, and gdmerge's check says nothing
    at={}
    for i,(n,q) in enumerate(nodes(k)): at.setdefault(n,i)
    return sum(at.get(q,-1)>i for i,(n,q) in enumerate(nodes(k)))
def siblings(k):            # who stands in which order under each parent: drawing and layout follow it
    r=collections.defaultdict(list)
    for n,q in nodes(k): r[q].append(n)
    return r
def by_git(ours,base,theirs):
    r=subprocess.run(["git","merge-file","-p",p(ours),p(base),p(theirs)],capture_output=True); return r.returncode==0,r.stdout
def by_gdmerge(ours,base,theirs):
    put("R",open(p(ours),"rb").read()); r=subprocess.run([GD,"merge",p(base),p("R"),p(theirs)],capture_output=True)
    return r.returncode==0,open(p("R"),"rb").read()
def by_driver(ours,base,theirs):
    put("R",open(p(ours),"rb").read()); r=subprocess.run(["sh",os.environ["DRIVER"],p(base),p("R"),p(theirs),"7","x.tscn"],capture_output=True)
    return r.returncode==0,open(p("R"),"rb").read()
cat=subprocess.Popen(["git","-C",repo,"cat-file","--batch"],stdin=subprocess.PIPE,stdout=subprocess.PIPE)
def blob(c,f):
    cat.stdin.write(f"{c}:{f}\n".encode()); cat.stdin.flush(); h=cat.stdout.readline().split()
    if h[-1:]==[b"missing"] or len(h)!=3: return b""
    x=cat.stdout.read(int(h[2])); cat.stdout.read(1); return x
hist=collections.defaultdict(list); c=None
for l in git("-c","core.quotepath=off","log","--no-merges","--diff-filter=M","--format=@%H","--name-only","--","*.tscn").decode().split("\n"):
    if l.startswith("@"): c=l[1:]
    elif l: hist[l].append(c)
with open(out,"w") as o:
    for f,cs in sorted(hist.items()):
        for C,B in zip(cs,cs[1:]):
            a,b,c=blob(B+"^",f),blob(B,f),blob(C,f)
            if not(a and b and c) or any(b"format=3" not in x[:200] for x in(a,b,c)): continue
            for k,x in zip("ABC",(a,b,c)): put(k,x)
            r=dict(f=f,B=B[:8],C=C[:8],ids=all(b"unique_id=" in x for x in(a,b,c)),bad_in=[k for k in "ABC" if not check(k)])
            ok,t=by_git("A","B","C"); r["split"]=ok
            if not ok:
                m,x=by_gdmerge("A","B","C"); r["gdmerge"]="conflict" if not m else "passes" if check("R") else "fails"; r["late"]=late("R") if m else 0
                if "DRIVER" in os.environ:
                    m,x=by_driver("A","B","C"); r["driver"]="conflict" if not m else "fails" if not check("R") else "child first" if late("R") else "passes"
            else:
                put("T",t); r["T_ok"]=check("T")
                for tool,go in(("git",by_git),("gdmerge",by_gdmerge),("driver",by_driver))[:3 if "DRIVER" in os.environ else 2]:
                    m,x=go("B","A","T"); put("X",x)
                    r[tool]="conflict" if not m else "fails" if not check("X") else "child first" if late("X") else "differs" if canon(x)!=canon(c) else "same" if siblings("X")==siblings("C") else "same, other order"
                    r[tool+"_h"]=hash(str(canon(x))) if m else 0
            o.write(json.dumps(r)+"\n")
