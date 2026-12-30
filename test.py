# Run from workspace root with Python, lupa and Pillow
from lupa.luajit21 import LuaRuntime
from PIL import Image
import io, tempfile,os
with tempfile.TemporaryDirectory() as tmp:
    os.mkdir(tmp+'/shufflelock')
    lua=LuaRuntime(encoding=None)
    g=lua.globals()
    g.tmp=tmp.encode()
    def stat(path):
        if os.path.isfile(path):
            return lua.table(size=os.path.getsize(path),modification=int(os.stat(path).st_mtime))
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
