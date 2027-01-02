# Run from workspace root with Python, lupa and Pillow
from lupa.luajit21 import LuaRuntime
from PIL import Image
import io, tempfile,os, json, shutil, zipfile, hashlib
with tempfile.TemporaryDirectory() as tmp:
    os.mkdir(tmp+'/shufflelock')
    lua=LuaRuntime(encoding=None,unpack_returned_tuples=True)
    g=lua.globals()
    g.tmp=tmp.encode()
    def loadRGB(data):
        im=Image.open(io.BytesIO(data)).convert('RGB')
        return im.width,im.height,im.tobytes()
    def checkRGB(path,fit):
        im=Image.open(path)
        assert im.size==(40,60)
        r,b,g=im.getpixel((20,30))
        assert r==g==b and 60<r<100
        assert (im.getpixel((0,0))[0]>240)==(fit==b'Fit')
    g.checkRGB=checkRGB
    g.loadRGB=loadRGB
    g.saveRGB=lambda p,data,w,h:Image.frombytes('RGB',(w,h),data).save(p,'JPEG')
    img=io.BytesIO()
    Image.new('RGB',(80,40),'red').save(img,'PNG')
    g.sample=img.getvalue()
    def attr(path,key):
        if not os.path.lexists(path): return None
        if key==b'size': return os.path.getsize(path)
        if os.path.islink(path): return b'link'
        return b'directory' if os.path.isdir(path) else b'file'
    g.attr=attr
    g.files=lambda p:lua.table_from(os.listdir(p))
    g.mkdir=lambda p:False if os.path.exists(p) else os.mkdir(p) or True
    g.purge=shutil.rmtree
    g.base=os.environ.get("KOREADER_BASE","../base").encode()
    def unpack(t):
        if isinstance(t,bytes):return t.decode()
        if hasattr(t,'items'):
            if len(t):return [unpack(t[i+1]) for i in range(len(t))]
            return {k.decode():unpack(v) for k,v in t.items()}
        return t
    g.encode=lambda t:json.dumps(unpack(t)).encode()
    def pack(obj):
        if isinstance(obj,dict):return lua.table_from({k.encode():pack(v) for k,v in obj.items()})
        if isinstance(obj,list):return lua.table_from([pack(v) for v in obj])
        return obj.encode() if isinstance(obj,str) else obj
    g.parse=lambda s:pack(json.loads(s))
    def stat(path,key=None):
        if key:return attr(path,key)
        if os.path.isfile(path):
            return lua.table_from({b'size':os.path.getsize(path),b'modification':int(os.stat(path).st_mtime)})
    g.stat=stat
    def decode(data):
        im=Image.open(io.BytesIO(data))
        im.load()
        return im.size==(1264,1680) and im.mode=='RGB'
    g.decode=decode
    for i in range(1,101):
        Image.new('RGB',(1264,1680),(i*2,32,128)).save(tmp+'/'+str(i),'JPEG',progressive=i%2==0)
    gray=io.BytesIO()
    Image.new("L",(1264,1680),128).save(gray,"JPEG")
    g.mono=gray.getvalue()
    lua.execute(open('test.lua','rb').read())
    if os.path.exists(g.base+b'/ffi/archiver.lua'):
        for name in ['archive','unsafe']:
            with zipfile.ZipFile(tmp+'/'+name,'w',zipfile.ZIP_DEFLATED) as z:
                folder='shufflelock.koplugin'
                z.write(folder)
                for file in os.listdir(folder):z.write(folder+'/'+file)
                if name=='unsafe':z.writestr(folder+'/../escape.lua','return {}')
        g.archive=open(os.getenv('PACKAGE',tmp+'/archive'),'rb').read()
        g.digest=hashlib.sha256(g.archive).hexdigest().encode()
        lua.execute(open('update_test.lua','rb').read())
    else:
        raise RuntimeError('Set KOREADER_BASE to the koreader-base checkout for archive tests')
