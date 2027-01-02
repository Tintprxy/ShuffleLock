package.path=base.."/?.lua;"..package.path
local m=package.loaded
local U=require("shufflelock_updates")
local I=require("shufflelock_install")
local fs=m["libs/libkoreader-lfs"]
fs.attributes=attr
m["ffi/util"].purgeDir=purge
local function read(p)
    local f=assert(io.open(p,"rb"))
    local s=f:read("*a")
    f:close()
    return s
end
local path=tmp.."/shufflelock.koplugin"
mkdir(path)
for _,file in ipairs({"main.lua","_meta.lua"}) do
    local out=assert(io.open(path.."/"..file,"wb"))
    out:write("return {old=true}")
    out:close()
end
local original=read(path.."/main.lua")
local data={tag_name="v1.2.0",body="Release notes",assets={{name="ShuffleLock.zip",id=2,size=#archive,digest="sha256:"..digest}}}
assert(U.sha256(archive)==digest)
assert(U.selectRelease(data,"1.2.0")~="ok")
data.prerelease=true
assert(U.selectRelease(data,"1.1.0")~="ok")
data.prerelease=false
data.draft=true
assert(U.selectRelease(data,"1.1.0")~="ok")
data.draft=false
assert(U.selectRelease(data,"1.1.0")=="ok")
assert(not pcall(I.apply,path,read(tmp.."/unsafe"),"1.2.0"))
assert(not attr(tmp.."/escape.lua","mode"))
assert(not pcall(I.apply,path,archive,"1.2.1"))
local rename=os.rename
local failed=false
os.rename=function(a,b)
    if a:find("%.stage$") then failed=true return nil end
    return rename(a,b)
end
assert(not pcall(I.apply,path,archive,"1.2.0"))
assert(failed and read(path.."/main.lua")==original and not I.latest(path))
os.rename=rename
local open=io.open
io.open=function(p,mode) return open(p=="data/ca-bundle.crt" and "/etc/ssl/certs/ca-certificates.crt" or p,mode) end
local message,accept,restart,notes
m["ui/uimanager"].askForRestart=function() restart=true end
m["ui/widget/infomessage"].new=function(_,t) message=t.text end
m["ui/network/manager"].runWhenConnected=function(_,f) f() end
m["ui/trapper"]={
    wrap=function(_,f) f() end,
    confirm=function(_,text)
        if text==data.body then notes=true else assert(notes) end
        return accept
    end,
    dismissableRunInSubprocess=function(_,f) return true,f() end,
}
local checksum="bad"
local redirect="https://example.org/bad"
m["socket.http"].request=function(o)
    assert(o.create and not o.redirect)
    if o.url:match("/latest$") then o.sink(encode(data))
    elseif o.url:match("/assets/3$") then o.sink(checksum.."  ShuffleLock.zip\n")
    elseif o.url:match("/assets/2$") then return 1,302,{location=redirect}
    else o.sink(archive) end
    return 1,200
end
U.check(path,"1.1.0")
assert(notes and not I.latest(path))
accept=true
U.check(path,"1.1.0")
assert(message:find("Redirect"))
redirect="https://release-assets.githubusercontent.com/asset"
data.assets[1].digest="sha256:"..string.rep("0",64)
U.check(path,"1.1.0")
assert(message:find("verification failed") and not I.latest(path))
data.assets[1].digest="sha256:"..digest
data.assets[2]={name="ShuffleLock.zip.sha256",size=82,id=3}
U.check(path,"1.1.0")
assert(message:find("Conflicting") and not I.latest(path))
checksum=digest
U.check(path,"1.1.0")
assert(restart and read(I.latest(path).."/main.lua")==original,message)
assert(read(path.."/main.lua")==read("shufflelock.koplugin/main.lua"))
I.apply(path)
assert(read(path.."/main.lua")==original)
print("PASS: real ZIP, SHA-256, release metadata, notes, cancel, redirect, wrong hash/version, traversal, failed swap recovery, backup, restart prompt and rollback")

-- Exercise the pinned KOReader BlitBuffer with a Pillow-backed JPEG codec.
local ffi=require("ffi")
local BB=require("ffi/blitbuffer")
m["ffi/util"].idiv=function(a,b) return math.floor(a/b) end
m["ffi/jpeg"]={encodeToFile=function(p,ptr,w,h,n)
    assert(n==3)
    saveRGB(p,ffi.string(ptr,w*h*n),w,h)
end}
m["ui/renderimage"]={
    renderImageData=function(_,data)
        local w,h,bytes=loadRGB(data)
        return BB.fromstring(w,h,BB.TYPE_BBRGB24,bytes)
    end,
    scaleBlitBuffer=function(_,bb,w,h) return bb:scale(w,h) end,
}
for _,fit in ipairs({"Fit","Crop","Stretch"}) do
    local target=tmp.."/"..fit..".jpg"
    require("shufflelock_image")(sample,40,60,{fit=fit,color="Grayscale"},target,false)
    checkRGB(target,fit)
end
print("PASS: KOReader BlitBuffer scaling, grayscale, crop, fit, stretch and PNG import")
