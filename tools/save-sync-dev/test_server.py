import hashlib, json, tempfile, threading, unittest, urllib.request, urllib.error, uuid
from pathlib import Path
from server import make_server

class LANTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.db = Path(self.tmp.name) / 'saves.sqlite3'
        self.start()
    def start(self):
        self.server = make_server('127.0.0.1', 0, self.db, 'test-token')
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.base = 'http://127.0.0.1:%d/v1/games/rance10/pc/' % self.server.server_port
    def stop(self):
        self.server.shutdown(); self.server.server_close(); self.thread.join()
    def tearDown(self):
        self.stop(); self.tmp.cleanup()
    def call(self, path, data=None, token='test-token'):
        req = urllib.request.Request(self.base + path, data=data, method='GET' if data is None else 'PUT', headers={'Authorization': 'Bearer '+token})
        try:
            with urllib.request.urlopen(req, timeout=5) as res: return res.status, res.read()
        except urllib.error.HTTPError as e: return e.code, e.read()
    def manifest(self, ident, data, parents=()):
        return json.dumps(dict(schema_version=1, game_id='rance10', format='pc', snapshot_id=ident, parent_ids=list(parents), payload_size=len(data), payload_sha256=hashlib.sha256(data).hexdigest())).encode()
    def publish(self, data, parents=()):
        ident = str(uuid.uuid4())
        self.assertEqual(self.call('payloads/'+ident, data)[0], 201)
        self.assertEqual(self.call('snapshots/'+ident, self.manifest(ident,data,parents))[0], 201)
        return ident
    def listing(self): return json.loads(self.call('snapshots')[1])['snapshots']
    def test_two_clients_branch_and_restart(self):
        a = self.publish(b'base'); b = self.publish(b'android',[a]); c = self.publish(b'windows',[a])
        self.assertEqual({m['snapshot_id'] for m in self.listing()}, {a,b,c})
        self.stop(); self.start()
        self.assertEqual(self.call('payloads/'+b),(200,b'android'))
        self.assertEqual(self.call('payloads/'+c),(200,b'windows'))
    def test_auth_and_immutability(self):
        a = self.publish(b'old')
        self.assertEqual(self.call('snapshots',token='wrong')[0],401)
        self.assertEqual(self.call('payloads/'+a,b'old')[0],200)
        self.assertEqual(self.call('payloads/'+a,b'new')[0],409)
        self.assertEqual(self.call('payloads/'+a),(200,b'old'))
    def test_incomplete_and_invalid(self):
        a = str(uuid.uuid4()); self.call('payloads/'+a,b'partial')
        self.assertEqual(self.listing(),[])
        self.assertEqual(self.call('payloads/'+a)[0],404)
        self.assertEqual(self.call('snapshots/'+a,self.manifest(a,b'wrong'))[0],409)
        self.assertEqual(self.call('snapshots/'+a,self.manifest(a,b'partial',[str(uuid.uuid4())]))[0],409)
        self.assertEqual(self.listing(),[])
        self.assertEqual(self.call('payloads/not-a-uuid',b'a')[0],400)
    def test_pagination(self):
        a=self.publish(b'a'); b=self.publish(b'b',[a])
        page=json.loads(self.call('snapshots?limit=1')[1]); self.assertEqual(page['snapshots'][0]['snapshot_id'],a)
        page=json.loads(self.call('snapshots?limit=1&cursor='+str(page['next_cursor']))[1]); self.assertEqual(page['snapshots'][0]['snapshot_id'],b); self.assertIsNone(page['next_cursor'])
if __name__ == '__main__': unittest.main()
