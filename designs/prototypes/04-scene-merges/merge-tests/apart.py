"""Random edits where the two sides' changes always fit together: each side edits its own half of the nodes. git against gdmerge.
   python3 apart.py <gdmerge> <seed> <count>      (gdmerge 0.3.6, git, Python 3)
Scenes have 5 to 31 nodes with resources and connections, and no unique ids. The answer is side A's edits, then side B's."""
import collections,copy,json,random,re,subprocess,sys,tempfile
GD,SEED,N=sys.argv[1],int(sys.argv[2]),int(sys.argv[3]); W=tempfile.mkdtemp()
# scene model: nodes: dict path-> {type,parent,props{},order}; props may hold ('ext',path,type) or ('sub',key)
def base(r):
    n=r.randint(4,30); nodes=collections.OrderedDict(); nodes['.']=dict(type='Node2D',props={})
    for i in range(n):
        par=r.choice(list(nodes)); p=(('' if par=='.' else par+'/')+'N%d'%i)
        pr={'position':'Vector2(%d, %d)'%(r.randint(0,999),r.randint(0,999))}
        t=r.choice(['Node2D','Sprite2D','CollisionShape2D'])
        if t=='Sprite2D' : pr['texture']=('ext','res://t%d.svg'%r.randint(0,4),'Texture2D')
        if t=='CollisionShape2D': pr['shape']=('sub','RectangleShape2D','size','Vector2(%d, 9)'%r.randint(1,99),'b%d'%i)
        nodes[p]=dict(type=t,props=pr)
    return dict(nodes=nodes,conns=set())
def dump(s,salt,r):
    ext=collections.OrderedDict(); sub=collections.OrderedDict()
    for p,n in s['nodes'].items():
        for v in n['props'].values():
            if isinstance(v,tuple) and v[0]=='ext': ext.setdefault(v[1:], None)
            if isinstance(v,tuple) and v[0]=='sub': sub.setdefault(v[1:], None)
    for i,k in enumerate(ext): ext[k]='%d_%s'%(i+1,s['ids'].setdefault(k,salt+str(i)))
    for k in sub: sub[k]='%s_%s'%(k[0],s['ids'].setdefault(k,salt+k[3]))
    o=['[gd_scene load_steps=%d format=3 uid="uid://cabc%s"]\n'%(len(ext)+len(sub)+1,'x')]
    for k,i in ext.items(): o.append('[ext_resource type="%s" path="%s" id="%s"]'%(k[1],k[0],i))
    if ext:o.append('')
    for k,i in sub.items(): o+=['[sub_resource type="%s" id="%s"]'%(k[0],i),'%s = %s'%(k[1],k[2]),'']
    for p,n in s['nodes'].items():
        if p=='.': h='[node name="Root" type="Node2D"]'
        else:
            a,_,b=p.rpartition('/'); h='[node name="%s" type="%s" parent="%s"]'%(b,n['type'],a or '.')
        o.append(h)
        for k,v in n['props'].items():
            if isinstance(v,tuple): v=('ExtResource("%s")'%ext[v[1:]]) if v[0]=='ext' else 'SubResource("%s")'%sub[v[1:]]
            o.append('%s = %s'%(k,v))
        o.append('')
    for c in sorted(s['conns']): o.append('[connection signal="%s" from="%s" to="." method="%s"]'%c)
    return '\n'.join(o).rstrip('\n')+'\n'
def parse(t):
    ext={};sub={};nodes={};conns=set();cur=None
    for l in t.split('\n'):
        m=re.match(r'\[(\w+)(.*)\]$',l)
        if m:
            a=dict(re.findall(r'(\w+)="([^"]*)"',m[2])); k=m[1]
            if k=='ext_resource':
                if a['id'] in ext: return 'dup ext id'
                ext[a['id']]=(a['path'],a['type']); cur=None
            elif k=='sub_resource':
                if a['id'] in sub: return 'dup sub id'
                cur=sub[a['id']]={'_t':a['type']}
            elif k=='node':
                p='.' if 'parent' not in a else (a['name'] if a['parent']=='.' else a['parent']+'/'+a['name'])
                if p in nodes: return 'dup node'
                if p!='.' and (p.rpartition('/')[0] or '.') not in nodes: return 'node before its parent, or without one'
                cur=nodes[p]={'_t':a.get('type')}
            elif k=='connection': conns.add((a['signal'],a['from'],a['method']));cur=None
            else: cur=None
        elif ' = ' in l and cur is not None:
            k,v=l.split(' = ',1); cur[k]=v
        elif l.startswith(('<<<<','====','>>>>')): return 'markers'
    for p,n in nodes.items():
        for k,v in list(n.items()):
            m=re.match(r'(Ext|Sub)Resource\("(.*)"\)',str(v))
            if m:
                d=ext if m[1]=='Ext' else sub
                if m[2] not in d: return 'dangling id'
                n[k]=repr(ext[m[2]]) if m[1]=='Ext' else repr(sorted(sub[m[2]].items()))
    return dict(nodes=nodes,conns=conns)
def edit(s,r,side,free,log):
    k=r.choice(['add','addtex','move','prop','del','conn','retex','addshape'])
    ns=s['nodes']
    if k in('add','addtex','addshape'):
        par=r.choice([p for p in ns if p=='.' or p in free['base']]); 
        nm='%s%d'%(side,len(log)); p=('' if par=='.' else par+'/')+nm
        t={'add':'Node2D','addtex':'Sprite2D','addshape':'CollisionShape2D'}[k]; pr={'position':'Vector2(%d, 1)'%r.randint(0,999)}
        if k=='addtex': pr['texture']=('ext','res://new_%s%d.svg'%(side,r.randint(0,2)),'Texture2D')
        if k=='addshape': pr['shape']=('sub','RectangleShape2D','size','Vector2(%d, 7)'%r.randint(1,99),nm)
        free['keep'].add(par); op=('add',p,dict(type=t,props=pr))
    else:
        c=[p for p in sorted(free['own']) if p in ns and p!='.']
        if not c: return
        p=r.choice(c)
        if k=='move': op=('set',p,'position','Vector2(%d, 2)'%r.randint(0,999))
        elif k=='prop': op=('set',p,'z_index',str(r.randint(1,99)))
        elif k=='retex':
            if ns[p]['type']!='Sprite2D': return
            op=('set',p,'texture',('ext','res://swap_%s.svg'%side,'Texture2D'))
        elif k=='conn': free['keep'].add(p); op=('conn',('visibility_changed',p,'_on_%s%d'%(side,len(log))))
        else:
            if any(q.startswith(p+'/') for q in ns) or p in free['keep'] or p in free['otherkeep']: return
            op=('del',p)
    log.append(op); apply(s,op)
def apply(s,op):
    if op[0]=='add':
        # insert after last descendant of parent, as the editor does
        par=op[1].rpartition('/')[0]; it=list(s['nodes'].items()); idx=len(it)
        if par:
            idx=max(i for i,(q,_) in enumerate(it) if q==par or q.startswith(par+'/'))+1
        it.insert(idx,(op[1],copy.deepcopy(op[2]))); s['nodes']=collections.OrderedDict(it)
    elif op[0]=='set': s['nodes'][op[1]]['props'][op[2]]=op[3]
    elif op[0]=='del': del s['nodes'][op[1]]; s['conns']={c for c in s['conns'] if c[1]!=op[1]}
    else: s['conns'].add(op[1])
res=collections.defaultdict(collections.Counter)
for it in range(N):
    seed=SEED*100000+it; r=random.Random(seed); b=base(r); b['ids']={}; tb=dump(b,'b',r)
    names=[p for p in b['nodes'] if p!='.']; r.shuffle(names); h=len(names)//2
    A=copy.deepcopy(b);B=copy.deepcopy(b);la=[];lb=[]; keepA=set();keepB=set()
    fa=dict(own=set(names[:h]),base=set(names[:h]),keep=keepA,otherkeep=keepB); fb=dict(own=set(names[h:]),base=set(names[h:]),keep=keepB,otherkeep=keepA)
    for _ in range(r.randint(1,6)): edit(A,r,'A',fa,la)
    for _ in range(r.randint(1,6)): edit(B,r,'B',fb,lb)
    # same short ids on both sides now and then, as two editors can produce
    salt='n'; ta=dump(A,salt if it%2 else 'a',r); tbb=dump(B,salt if it%2 else 'z',r)
    M=copy.deepcopy(A); ok=True
    for op in lb: apply(M,op)
    if any(p!='.' and (p.rpartition('/')[0] or '.') not in M['nodes'] for p in M['nodes']): continue
    want=parse(dump(M,'m',r)); assert isinstance(want,dict),want
    for nm,x in(('b',tb),('o',ta),('t',tbb)): open(W+'/%s.tscn'%nm,'w').write(x)
    out={}
    p=subprocess.run(['git','merge-file','-p',W+'/o.tscn',W+'/b.tscn',W+'/t.tscn'],capture_output=True,text=True); out['git']=(p.returncode,p.stdout)
    open(W+'/g.tscn','w').write(ta); p=subprocess.run([GD,'merge',W+'/b.tscn',W+'/g.tscn',W+'/t.tscn'],capture_output=True,text=True); g=open(W+'/g.tscn').read(); out['gdmerge']=(p.returncode,g if g!=ta or not p.stdout else p.stdout)
    for k,(rc,t) in out.items():
        q=parse(t)
        if rc!=0: v='conflict'
        elif isinstance(q,str): v='SILENT BROKEN: '+q
        elif q==want: v='correct'
        else: v='SILENT WRONG'
        res[k][v]+=1
print(json.dumps(res))
