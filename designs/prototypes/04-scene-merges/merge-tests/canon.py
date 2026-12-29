"""A scene as a list of nodes that can be compared: ids of resources are replaced by what they name, and the order of nodes,
of properties and of the words in a node's header does not count."""
import re,hashlib
WORD=re.compile(r'\w+=(?:"(?:[^"\\]|\\.)*"|\[[^\]]*\]|[ES]<[^>]*>|\w+\([^)]*\)|\S+)')
def head(h):
    m=re.match(r'\[(\w+)(.*)\]$',h); return f"[{m[1]} {' '.join(sorted(WORD.findall(m[2])))}]" if m else h
def canon(x):
    t=x.decode("utf8","replace").replace("\r",""); secs=re.split(r'(?m)^(?=\[(?:gd_scene|gd_resource|ext_resource|sub_resource|node|connection|editable|resource)\b)',t)
    ext={};sub={};rest=[]
    for s in secs:
        s=s.strip()
        if not s: continue
        m=re.search(r'(?<![a-z_])id="?([^"\]\s]+)"?',s.split("\n")[0])
        if s.startswith("[ext_resource"):
            p=re.search(r'path="([^"]*)"',s); ext[m[1]]=p[1] if p else s
        elif s.startswith("[sub_resource"): sub[m[1]]=s
        elif s.startswith("[gd_"): pass
        else: rest.append(s)
    memo={}
    def res(s,dep=0):
        s=re.sub(r'ExtResource\(\s*"?([^")]+)"?\s*\)',lambda m:"E<%s>"%ext.get(m[1],"?"+m[1]),s)
        return re.sub(r'SubResource\(\s*"?([^")]+)"?\s*\)',lambda m:"S<%s>"%subh(m[1],dep+1),s)
    def subh(i,dep):
        if i in memo: return memo[i]
        if i not in sub or dep>30: return "?"+i
        b=re.sub(r'(?<![a-z_])id="?[^"\]\s]+"?',"",sub[i],count=1); memo[i]=hashlib.md5("\n".join(sorted(res(b,dep).split("\n"))).encode()).hexdigest()[:10]; return memo[i]
    out=[]
    for s in rest:
        h=res(s).split("\n"); out.append(head(h[0].replace(" ]","]"))+"|"+"|".join(sorted(l for l in h[1:] if l.strip())))
    return sorted(out)
