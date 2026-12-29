"""python3 pairs_sum.py a.jsonl b.jsonl ...   Totals of what pairs.py wrote."""
import collections,json,sys
R=[json.loads(l) for f in sys.argv[1:] for l in open(f)]
C=collections.Counter
print(len(R),"pairs;",sum(r["split"] for r in R),"git can take apart,",sum(not r["split"] for r in R),"it cannot")
for name,sel in(("all",R),("no unique ids",[r for r in R if not r["ids"]]),("unique ids",[r for r in R if r["ids"]])):
    y=[r for r in sel if r["split"]]; n=[r for r in sel if not r["split"]]
    bad=[r for r in y if r["bad_in"]]; k=[r for r in y if not r["bad_in"]]
    print("==",name,len(sel)); print(" split: input already fails check:",len(bad),"| git's own branch T fails check:",sum(not r["T_ok"] for r in k),"| kept:",len([r for r in k if r["T_ok"]]))
    k=[r for r in k if r["T_ok"]]
    for t in("git","gdmerge","driver"): print("  ",t,dict(C(r.get(t) for r in k)))
    print("   gdmerge differs from C but equals git:",sum(r["gdmerge"]=="differs" and r["gdmerge_h"]==r["git_h"] for r in k))
    print("   git: conflict here and gdmerge same:",sum(r["git"]=="conflict" and r["gdmerge"]=="same" for r in k))
    print(" not split: inputs fine:",dict(C(r["gdmerge"] for r in n if not r["bad_in"])),"| an input already fails:",dict(C(r["gdmerge"] for r in n if r["bad_in"])))
print("not split, check passes, child before its parent:",sum(not r["split"] and r["late"]>0 and r["gdmerge"]=="passes" for r in R))
print("not split, inputs fine, our driver:",dict(C(r.get("driver") for r in R if not r["split"] and not r["bad_in"])))
