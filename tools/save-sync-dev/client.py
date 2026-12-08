"""Manual LAN snapshot client; never overwrite an existing save directory."""
import argparse, hashlib, io, json, os, re, ssl, uuid, zipfile, stat, tempfile, shutil
from pathlib import Path, PurePosixPath
from urllib.request import Request, build_opener, HTTPSHandler, HTTPRedirectHandler
from urllib.parse import urlsplit, urlencode

LIMIT = 32 * 1024 * 1024
MAX_FILES = 4096
KEY = re.compile(r'[a-zA-Z0-9_-]{1,80}\Z')
BAD = re.compile(r'[<>:"\\|?*\x00-\x1f]')
RESERVED = {'CON','PRN','AUX','NUL',*(f'COM{i}' for i in range(1,10)),*(f'LPT{i}' for i in range(1,10))}

def sha(data): return hashlib.sha256(data).hexdigest()
def check_path(name):
    parts=name.split('/')
    if any(not p or p.startswith('.') or p.endswith((' ','.')) or BAD.search(p) or p.split('.')[0].upper() in RESERVED for p in parts):
        raise ValueError('unsafe save path: '+name)
    return parts

def check_names(names):
    seen={}; files=set()
    for name in names:
        parts=check_path(name)
        for i in range(1,len(parts)+1):
            path='/'.join(parts[:i]); folded=path.casefold()
            if folded in seen and seen[folded]!=path: raise ValueError('case collision')
            seen[folded]=path
            if i<len(parts) and folded in files: raise ValueError('file/directory collision')
        folded=name.casefold()
        if folded in files or any(p.startswith(folded+'/') for p in seen): raise ValueError('duplicate or prefix collision')
        files.add(folded)

def pack(root):
    root=Path(root)
    if root.is_symlink() or not root.is_dir(): raise ValueError('select a real save directory')
    entries=[]; total=0
    for p in root.rglob('*'):
        if p.is_symlink() or getattr(p,'is_junction',lambda:False)(): raise ValueError('links are not supported')
        if p.is_dir(): continue
        if not p.is_file(): raise ValueError('not a regular file')
        name=p.relative_to(root).as_posix(); check_path(name)
        before=p.stat(); total+=before.st_size
        if total>LIMIT or len(entries)>=MAX_FILES: raise ValueError('save exceeds limits')
        with p.open('rb') as f: data=f.read(before.st_size+1)
        after=p.stat()
        if len(data)!=before.st_size or (before.st_size,before.st_mtime_ns)!=(after.st_size,after.st_mtime_ns): raise ValueError('save changed during capture; exit game')
        entries.append((name,data))
    if not entries: raise ValueError('no save files')
    check_names([n for n,_ in entries]); out=io.BytesIO()
    with zipfile.ZipFile(out,'w',zipfile.ZIP_STORED) as z:
        for name,data in sorted(entries): z.writestr(zipfile.ZipInfo(name),data)
    data=out.getvalue()
    if len(data)>LIMIT: raise ValueError('archive exceeds limit')
    return data

def restore(data,target):
    target=Path(target).absolute()
    if target.exists() or target.is_symlink(): raise ValueError('restore target already exists; choose a new directory')
    if len(data)>LIMIT: raise ValueError('archive exceeds limit')
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        entries=z.infolist(); check_names([e.filename for e in entries])
        if not entries or len(entries)>MAX_FILES or sum(e.file_size for e in entries)>LIMIT: raise ValueError('archive exceeds limits')
        if any(e.is_dir() or stat.S_ISLNK(e.external_attr>>16) or e.flag_bits&1 for e in entries): raise ValueError('unsupported archive entry')
        target.parent.mkdir(parents=True,exist_ok=True)
        # Reserve destination atomically; never replace a user directory.
        target.mkdir(); complete=False
        try:
            for e in entries:
                p=target.joinpath(*check_path(e.filename)); p.parent.mkdir(parents=True,exist_ok=True)
                with z.open(e) as src,p.open('xb') as dst:
                    remaining=e.file_size
                    while remaining:
                        b=src.read(min(65536,remaining))
                        if not b: raise ValueError('truncated archive')
                        dst.write(b); remaining-=len(b)
                    if src.read(1): raise ValueError('oversized archive')
            complete=True
        finally:
            if not complete: shutil.rmtree(target)

class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self,*args,**kwargs): return None

class Client:
    def __init__(self,base,token,game,fmt,synthetic=False,ca=None):
        u=urlsplit(base)
        if u.scheme not in ('http','https') or not u.hostname or u.username or u.password or u.query or u.fragment or u.path not in ('','/'): raise ValueError('invalid server origin')
        if u.scheme=='http' and not synthetic: raise ValueError('HTTPS required unless using synthetic test data')
        if not token or not KEY.fullmatch(game) or not KEY.fullmatch(fmt): raise ValueError('invalid token or channel')
        self.base=base.rstrip('/')+'/v1/games/'+game+'/'+fmt+'/'; self.token=token; self.game=game; self.fmt=fmt
        self.opener=build_opener(NoRedirect(),HTTPSHandler(context=ssl.create_default_context(cafile=ca)))
    def call(self,path,data=None,cap=LIMIT):
        req=Request(self.base+path,data=data,method='GET' if data is None else 'PUT',headers={'Authorization':'Bearer '+self.token})
        with self.opener.open(req,timeout=15) as r:
            result=r.read(cap+1)
            if len(result)>cap: raise ValueError('response exceeds limit')
            return result
    def listing(self):
        out=[]; cursor=0; ids=set()
        for _ in range(1000):
            p=json.loads(self.call('snapshots?'+urlencode({'limit':50,'cursor':cursor})))
            for m in p['snapshots']:
                ident=m['snapshot_id']
                if ident in ids or str(uuid.UUID(ident))!=ident or m['game_id']!=self.game or m['format']!=self.fmt: raise ValueError('invalid listing')
                ids.add(ident); out.append(m)
            n=p['next_cursor']
            if n is None:
                if any(parent not in ids for m in out for parent in m['parent_ids']): raise ValueError('incomplete history')
                return out
            if type(n) is not int or n<=cursor: raise ValueError('invalid pagination')
            cursor=n
        raise ValueError('too many snapshots')
    def heads(self):
        listing=self.listing(); parents={p for m in listing for p in m['parent_ids']}
        return [m for m in listing if m['snapshot_id'] not in parents]
    def upload(self,root,parents):
        heads=self.heads(); ids={m['snapshot_id'] for m in heads}
        if set(parents)!=ids or len(set(parents))!=len(parents): raise ValueError('explicitly select all current heads to publish a resolution; refresh status first')
        data=pack(root); ident=str(uuid.uuid4())
        m=dict(schema_version=1,game_id=self.game,format=self.fmt,snapshot_id=ident,parent_ids=parents,payload_size=len(data),payload_sha256=sha(data))
        self.call('payloads/'+ident,data); self.call('snapshots/'+ident,json.dumps(m).encode()); return ident
    def download(self,ident,target):
        matches=[m for m in self.listing() if m['snapshot_id']==ident]
        if len(matches)!=1: raise ValueError('snapshot not found')
        m=matches[0]; data=self.call('payloads/'+ident)
        if len(data)!=m['payload_size'] or sha(data)!=m['payload_sha256']: raise ValueError('payload verification failed')
        restore(data,target)

def main():
    p=argparse.ArgumentParser(description=__doc__); p.add_argument('--server',required=True); p.add_argument('--game',required=True); p.add_argument('--format',required=True); p.add_argument('--synthetic-test',action='store_true'); p.add_argument('--ca'); sub=p.add_subparsers(dest='action',required=True)
    sub.add_parser('status'); up=sub.add_parser('upload'); up.add_argument('directory'); up.add_argument('--parent',action='append',default=[]); down=sub.add_parser('download'); down.add_argument('snapshot'); down.add_argument('new_directory'); a=p.parse_args()
    token=os.environ.get('ALICEHUB_LAN_TOKEN') or __import__('getpass').getpass('Pairing token: ')
    c=Client(a.server,token,a.game,a.format,a.synthetic_test,a.ca)
    if a.action=='status': print(json.dumps(c.heads(),indent=2))
    elif a.action=='upload': print(c.upload(a.directory,a.parent))
    else: c.download(a.snapshot,a.new_directory); print('Verified snapshot restored to new directory. Active saves untouched.')
if __name__=='__main__': main()
