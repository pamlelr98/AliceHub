"""AliceHub LAN v1 development server. Stores opaque immutable save payloads."""
import argparse, hashlib, hmac, json, os, re, secrets, sqlite3, ssl, threading, uuid
from contextlib import closing
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit, parse_qs

MAX_PAYLOAD = 32 * 1024 * 1024
MAX_MANIFEST = 64 * 1024
KEY = re.compile(r'[a-zA-Z0-9_-]{1,80}\Z')
SHA = re.compile(r'[0-9a-f]{64}\Z')

class APIError(Exception):
    def __init__(self, code, message): self.code, self.message = code, message

def need(ok, code, message):
    if not ok: raise APIError(code, message)

def valid_uuid(value):
    try: return isinstance(value, str) and str(uuid.UUID(value)) == value
    except (ValueError, AttributeError, TypeError): return False

def digest(data): return hashlib.sha256(data).hexdigest()

class Server(ThreadingHTTPServer):
    daemon_threads = True
    def __init__(self, address, db, token):
        self.db, self.token = str(db), token
        self.slots = threading.BoundedSemaphore(8)
        with closing(self.connect()) as c:
            c.executescript('''CREATE TABLE IF NOT EXISTS payloads(g TEXT,f TEXT,id TEXT,body BLOB NOT NULL,PRIMARY KEY(g,f,id));
                CREATE TABLE IF NOT EXISTS snapshots(seq INTEGER PRIMARY KEY,g TEXT,f TEXT,id TEXT,manifest BLOB NOT NULL,UNIQUE(g,f,id));''')
        super().__init__(address, Handler)
    def connect(self): return sqlite3.connect(self.db, timeout=10)
    def process_request(self, request, address):
        if not self.slots.acquire(blocking=False):
            self.shutdown_request(request); return
        try: super().process_request(request,address)
        except BaseException: self.slots.release(); raise
    def process_request_thread(self, request, address):
        try: super().process_request_thread(request,address)
        finally: self.slots.release()

class Handler(BaseHTTPRequestHandler):
    def setup(self):
        self.request.settimeout(15)
        super().setup()
    def log_message(self, fmt, *args): pass
    def send_bytes(self, code, body, kind='application/json'):
        self.send_response(code); self.send_header('Content-Type',kind)
        self.send_header('Content-Length',str(len(body))); self.send_header('Cache-Control','no-store'); self.end_headers(); self.wfile.write(body)
    def send_json(self, code, obj): self.send_bytes(code,json.dumps(obj,separators=(',',':')).encode())
    def read_body(self, cap):
        n = self.headers.get('Content-Length','')
        need(not self.headers.get('Transfer-Encoding') and n.isascii() and n.isdecimal() and len(n)<=10,400,'invalid length')
        n=int(n); need(0<n<=cap,413,'invalid body size')
        body=self.rfile.read(n); need(len(body)==n,400,'incomplete body'); return body
    def do_GET(self): self.run(False)
    def do_PUT(self): self.run(True)
    def run(self, put):
        try: self.route(put)
        except APIError as e: self.send_json(e.code,{'error':e.message})
        except (ValueError, UnicodeError): self.send_json(400,{'error':'invalid input'})
        except sqlite3.Error: self.send_json(503,{'error':'storage unavailable'})
        except (OSError, TimeoutError): self.close_connection=True
    def route(self, put):
        url=urlsplit(self.path)
        if not put and url.path=='/health': return self.send_json(200,{'version':1,'ready':True})
        auth=self.headers.get('Authorization','').encode('utf-8')
        need(hmac.compare_digest(auth,('Bearer '+self.server.token).encode()),401,'unauthorized')
        p=url.path.split('/')
        need(len(p) in (6,7) and p[:3]==['','v1','games'],404,'unknown endpoint')
        g,f,kind=p[3:6]; need(KEY.fullmatch(g) and KEY.fullmatch(f),400,'invalid channel')
        if not put and kind=='snapshots' and len(p)==6:
            q=parse_qs(url.query); limit=int(q.get('limit',['50'])[0]); cursor=int(q.get('cursor',['0'])[0]); need(1<=limit<=100 and 0<=cursor<2**63,400,'invalid page')
            with closing(self.server.connect()) as c:
                rows=c.execute('SELECT seq,manifest FROM snapshots WHERE g=? AND f=? AND seq>? ORDER BY seq LIMIT ?', (g,f,cursor,limit+1)).fetchall()
            return self.send_json(200,{'snapshots':[json.loads(x[1]) for x in rows[:limit]],'next_cursor':rows[limit-1][0] if len(rows)>limit else None})
        need(len(p)==7 and kind in ('payloads','snapshots'),404,'unknown endpoint')
        ident=p[6]; need(valid_uuid(ident),400,'invalid snapshot id'); key=(g,f,ident)
        if not put:
            need(kind=='payloads',404,'unknown endpoint')
            with closing(self.server.connect()) as c:
                row=c.execute('SELECT p.body FROM payloads p JOIN snapshots s ON p.g=s.g AND p.f=s.f AND p.id=s.id WHERE p.g=? AND p.f=? AND p.id=?',key).fetchone()
            need(row is not None,404,'not published'); return self.send_bytes(200,row[0],'application/octet-stream')
        body=self.read_body(MAX_PAYLOAD if kind=='payloads' else MAX_MANIFEST)
        if kind=='snapshots':
            m=json.loads(body); need(isinstance(m,dict),400,'invalid manifest')
            parents=m.get('parent_ids'); size=m.get('payload_size'); sha=m.get('payload_sha256')
            need(type(m.get('schema_version')) is int and m['schema_version']==1 and (m.get('game_id'),m.get('format'),m.get('snapshot_id'))==key and isinstance(parents,list) and len(parents)<=16 and all(valid_uuid(x) for x in parents) and len(set(parents))==len(parents) and ident not in parents and type(size) is int and 0<size<=MAX_PAYLOAD and isinstance(sha,str) and SHA.fullmatch(sha),400,'invalid manifest')
            body=json.dumps(m,sort_keys=True,separators=(',',':'),allow_nan=False).encode()
        with closing(self.server.connect()) as c, c:
            c.execute('BEGIN IMMEDIATE')
            table,col=('payloads','body') if kind=='payloads' else ('snapshots','manifest')
            row=c.execute(f'SELECT {col} FROM {table} WHERE g=? AND f=? AND id=?',key).fetchone()
            if row:
                need(row[0]==body,409,'immutable id'); code=200
            else:
                if kind=='snapshots':
                    payload=c.execute('SELECT body FROM payloads WHERE g=? AND f=? AND id=?',key).fetchone()
                    need(payload and len(payload[0])==size and digest(payload[0])==sha,409,'missing or invalid payload')
                    for parent in parents: need(c.execute('SELECT 1 FROM snapshots WHERE g=? AND f=? AND id=?',(g,f,parent)).fetchone(),409,'unknown parent')
                c.execute(f'INSERT INTO {table}(g,f,id,{col}) VALUES(?,?,?,?)',(*key,body)); code=201
        self.send_json(code,{'id':ident})

def make_server(host,port,db,token):
    need(bool(token),400,'token required'); return Server((host,port),db,token)

def main():
    parser=argparse.ArgumentParser(description=__doc__); parser.add_argument('--host',default='127.0.0.1'); parser.add_argument('--port',type=int,default=8765); parser.add_argument('--data-dir',type=Path,default=Path(os.getenv('LOCALAPPDATA',str(Path.home()))) / 'AliceHubSaveServer'); parser.add_argument('--cert'); parser.add_argument('--key'); parser.add_argument('--allow-insecure-test',action='store_true'); args=parser.parse_args()
    if bool(args.cert)!=bool(args.key): parser.error('provide both --cert and --key')
    if args.host not in ('127.0.0.1','localhost') and not args.cert and not args.allow_insecure_test: parser.error('LAN requires TLS or explicit --allow-insecure-test (synthetic data only)')
    args.data_dir.mkdir(parents=True,exist_ok=True); token=os.environ.get('ALICEHUB_LAN_TOKEN') or secrets.token_urlsafe(32)
    server=make_server(args.host,args.port,args.data_dir/'saves.sqlite3',token)
    if args.cert:
        context=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); context.load_cert_chain(args.cert,args.key); server.socket=context.wrap_socket(server.socket,server_side=True)
    print(f'Listening on {args.host}:{server.server_port}; pairing token: {token}',flush=True)
    try: server.serve_forever()
    except KeyboardInterrupt: pass
    finally: server.server_close()
if __name__=='__main__': main()
