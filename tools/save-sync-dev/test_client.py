import io, tempfile, threading, unittest, zipfile
from pathlib import Path
from client import Client, pack, restore
from server import make_server
class ClientTests(unittest.TestCase):
    def test_roundtrip_and_explicit_parent(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d); server=make_server('127.0.0.1',0,root/'db','token'); thread=threading.Thread(target=server.serve_forever,daemon=True);thread.start()
            try:
                a=Client(f'http://127.0.0.1:{server.server_port}','token','rance10','pc',True); b=Client(f'http://127.0.0.1:{server.server_port}','token','rance10','pc',True)
                src=root/'src';src.mkdir();(src/'save.dat').write_bytes(b'abc'); ident=a.upload(src,[])
                self.assertEqual(b.heads()[0]['snapshot_id'],ident); target=root/'target';b.download(ident,target);self.assertEqual((target/'save.dat').read_bytes(),b'abc')
                with self.assertRaises(ValueError): b.download(ident,target)
                with self.assertRaises(ValueError): b.upload(src,[])
                (src/'save.dat').write_bytes(b'def');new=b.upload(src,[ident]);self.assertEqual(a.heads()[0]['snapshot_id'],new)
            finally:server.shutdown();server.server_close();thread.join()
    def test_traversal_and_case_collision(self):
        with tempfile.TemporaryDirectory() as d:
            for names in [('../bad',),('A/x','a/y'),('a','a/b'),('CON.txt',)]:
                buf=io.BytesIO()
                with zipfile.ZipFile(buf,'w') as z:
                    for n in names:z.writestr(n,b'x')
                with self.assertRaises(ValueError):restore(buf.getvalue(),Path(d)/'target')
                self.assertFalse((Path(d)/'target').exists())
    def test_deterministic_archive(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d);(p/'test').write_bytes(b'x');self.assertEqual(pack(p),pack(p))
if __name__=='__main__':unittest.main()
