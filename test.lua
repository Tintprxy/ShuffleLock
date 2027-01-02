package.path="shufflelock.koplugin/?.lua;"..package.path
local m=package.loaded
local ffi=require("ffi")
ffi.libc="gnu"
ffi.loadlib=function(name,v)
    return ffi.load("lib"..name..".so."..(name=="crypto" and "3" or v))
end
m.rapidjson={encode=encode,decode=parse}
m.json=m.rapidjson
m["ssl.https"]={tcp=function(t)
    assert(t.verify=="peer")
    return function() error("mock TLS") end
end}
local function noop() end
local c,ui={limit=20,hours=0}, {menu={registerToMainMenu=noop}}
m["apps/reader/readerui"]={instance=ui}
m["datastorage"]={getSettingsDir=function() return tmp end}
m["luasettings"]={open=function() return {data=c,flush=noop} end}
m["libs/libkoreader-lfs"]={attributes=stat,mkdir=mkdir,symlinkattributes=attr,
    dir=function(path)
        local entries,i=files(path),0
        return function() i=i+1 return entries[i] end
    end}
m["ui/widget/container/widgetcontainer"]={extend=function(_,t) return t end}
m["ui/widget/infomessage"]={new=noop}
m["ui/widget/confirmbox"]={new=function(_,o) o.ok_callback() end}
m.logger={warn=noop,info=noop}
local function original() return "cover" end
local saver={setup=original}
m["ui/screensaver"]=saver
G_reader_settings={isTrue=function() return true end,readSetting=function() return "white" end}
local function width() return 1264 end
local function height() return 1680 end
m.device={screen={getWidth=height,getHeight=width}}
m["ui/renderimage"]={renderImageData=function(_,data)
    assert(decode(data))
    return {free=noop,getWidth=width,getHeight=height}
end}
local online=true
m["ui/network/manager"]={isWifiOn=function() return online end,isConnected=function() return online end}
local now=2000000000
os.time=function() return now end
local queue={}
m["ui/uimanager"]={show=noop,unschedule=function(_,fn) queue[fn]=nil end,
    scheduleIn=function(_,delay,fn) queue[fn]=delay end}
local function drain()
    for i=1,600 do
        local f,delay=next(queue)
        if not f or delay>30 then return end
        queue[f]=nil f()
    end
    error("unbounded fetch loop")
end
m["ffi/util"]={runInSubProcess=function(fn) fn() return 5 end,isSubProcessDone=function() return true end}
m.socketutil={set_timeout=noop}
local n,calls=1,0
m["socket.http"]={request=function(r)
    if r.url:find("/info") then r.sink('{"author":"Artist"}') return 1,200,{} end
    calls=calls+1
    if n==0 then return nil,"timeout" end
    if r.url:find("random") then
        assert(r.url:find("1264/1680"))
        return 1,302,{location="https://fastly.picsum.photos/id/"..n.."/example"}
    end
    if n==999 then r.sink("<html>") else
        local file=assert(io.open(tmp.."/"..n,"rb"))
        local data=file:read("*a") file:close()
        r.sink(data)
    end
    if n~=999 then n=n+1 end
    return 1,200,{}
end}
local valid,err=pcall(require("shufflelock_image"),mono,1264,1680)
assert(not valid and err:match("three%-component"))
local p=dofile("shufflelock.koplugin/main.lua")
p.ui=ui p:init()
local menu={} p:addToMainMenu(menu)
local items=menu.shufflelock.sub_item_table
items[1].callback()
assert(saver:setup()=="cover")
local function wake() p:onResume() drain() end
assert(c.limit==50)
wake()
assert(#c.files==50 and calls==100 and c.updated==now)
assert(saver:setup("poweroff")=="cover")
local before=calls
for cycle=1,3 do
    local seen={}
    for i=1,50 do
        local last=c.last
        saver:setup()
        assert(not seen[c.last] and c.last~=last)
        seen[c.last]=true
        assert(saver.show_message and saver.screensaver_background=="white")
        p:onSuspend()
        online=cycle~=2
        wake()
    end
end
now=now+604799
p:onNetworkConnected()
items[5].sub_item_table[2].callback()
assert(calls==before and select(2,next(queue))==1)
online=false now=now+1
wake() assert(calls==before)
online=true
for _,i in ipairs({0,999,1}) do
    now=now+20 n=i p:onNetworkConnected() drain()
    assert(#c.nextSet==0 and #c.files==50)
end
now=now+20 n=51
p:onNetworkConnected()
while #c.nextSet<17 do
    local f=assert(next(queue))
    queue[f]=nil f()
end
p:onSuspend() drain()
online=false wake()
assert(#c.nextSet==17 and c.files[1].name=="picsum-1.jpg")
saver:setup() assert(tonumber(c.last:match("%d+"))<=50)
-- Simulate a KOReader restart while the replacement is incomplete.
items[9].callback()
p=dofile("shufflelock.koplugin/main.lua")
p.ui=ui p:init() p:addToMainMenu(menu)
items=menu.shufflelock.sub_item_table
items[1].callback()
online=true n=67 now=now+3600
p:onNetworkConnected() drain()
assert(#c.files==50 and #c.nextSet==0 and c.updated==now)
for i=1,50 do
    assert(not stat(tmp.."/shufflelock/picsum-"..i..".jpg"))
    assert(c.files[i].name=="picsum-"..(50+i)..".jpg")
end
local file=assert(io.open(tmp.."/shufflelock/picsum-51.jpg","rb"))
local src=assert(io.open(tmp.."/51","rb"))
assert(file:read("*a")==src:read("*a"))
file:close() src:close()
items[5].sub_item_table[3].callback()
assert(#c.files==0 and not c.updated)
items[9].callback()
assert(saver.setup==original and not c.enabled)
print("PASS: migration, 150 shuffled sleeps, 7-day boundary, offline, timeout, invalid JPEG, duplicate IDs, resume, batch replacement, RGB bytes, clear and restore")

local sources=require("shufflelock_sources")
local function choice()
    local pair=sources.choose(c,true,{})
    if pair then return unpack(pair) end
end
assert(c.wifi and c.days==7 and c.layout=="Portrait" and c.sources.picsum)
items[3].sub_item_table[2].callback()
assert(not choice())
items[3].sub_item_table[3].sub_item_table[3].callback()
assert(not choice()) -- no keyword filtering on Picsum
c.sources.commons=true
local key,term=choice()
assert(key=="commons" and term=="mountains")
items[3].sub_item_table[1].callback()
local seen={}
for _,src in ipairs(sources.order) do c.sources[src]=true end
for i=1,300 do seen[choice()]=true end
for _,src in ipairs(sources.order) do assert(seen[src]) end
assert(sources.choose(c,false,{})[1]=="folders")
c.categories={Galaxies=true}
for i=1,30 do
    local k,q=choice()
    assert((k=="commons" or k=="nasa") and q=="galaxy")
end
c.categories={["Custom search keywords"]=true}
c.keywords="red & blue"
local payload,expected,detail
m["socket.http"].request=function(r)
    if r.url:find("/objects/") then r.sink(encode(detail))
    elseif r.headers.accept=="application/json" then
        assert(r.url:find(expected,1,true) and r.url:find("red%20%26%20blue",1,true))
        r.sink(encode(payload))
    else
        r.sink("image")
    end
    return 1,200,{}
end
local function fetch(src)
    c.sources={[src]=true}
    local k,q=choice()
    assert(k==src and q==c.keywords)
    local item,data=sources.fetch(k,q,c,1264,1680,"n",{list={},page=1},{})
    assert(data=="image" and item.title=="Title" and item.creator=="Artist" and item.credit~="")
    return item
end
expected="commons.wikimedia.org"
local meta={Artist={value="<span>Artist</span>"},LicenseShortName={value="CC BY-SA 4.0"}}
payload={query={pages={{pageid=4,title="File:Title",imageinfo={{mime="image/jpeg",
    thumburl="https://thumb.wikimedia.org/a.jpg",extmetadata=meta}}}}}}
assert(fetch("commons").credit:find("by%-sa/4.0"))
meta.LicenseShortName.value="Unknown"
assert(not pcall(fetch,"commons"))
expected="api.artic.edu"
payload={data={{title="Title",artist_display="Artist",id=8,image_id="a-b",is_public_domain=true}}}
fetch("artic")
payload.data[1].is_public_domain=false
assert(not pcall(fetch,"artic"))
expected="v1.1/search"
payload={objectIDs={11}}
detail={title="Title",artistDisplayName="Artist",isPublicDomain=true,primaryImageSmall="https://images.metmuseum.org/a.jpg"}
fetch("met")
detail.isPublicDomain=false
assert(not pcall(fetch,"met"))
expected="images-api.nasa.gov"
local record={title="Galaxy",nasa_id="ABC",media_type="image",secondary_creator="NASA/JPL-Caltech"}
payload={collection={items={{data={record},links={{href="https://images-assets.nasa.gov/image/ABC/ABC~medium.jpg"}}}}}}
c.sources={nasa=true}
local function nasa() return sources.fetch("nasa",c.keywords,c,1264,1680,"n",{list={},page=1},{}) end
assert(nasa().credit:find("Courtesy"))
record.secondary_creator="External"
assert(not pcall(nasa))
m["socket.http"].request=function() return 1,429,{["retry-after"]="3600"} end
local success,why=pcall(nasa)
assert(not success and why=="throttled 3600")
m["socket.http"].request=function(r) r.sink("{") return 1,200,{} end
assert(not pcall(nasa))
print("PASS: mixed sources, all/clear, categories, custom queries, credit and license filters, malformed JSON and rate limiting")

-- Exercise offline, local-only rotation with simulated device authentication.
online=false
c.sources,c.categories,c.folders,c.limit={folders=true},{["Local wallpapers"]=true},tmp,1
local input=assert(io.open(tmp.."/1","rb"))
local bytes=input:read("*a") input:close()
local file=assert(io.open(tmp.."/owned.jpg","wb")) file:write(bytes) file:close()
items[1].callback() drain()
assert(#c.files==1 and c.files[1].title=="owned.jpg")
local locked=true
local function authenticate(code)
    if code=="test" then locked=false end
end
m.device.screen_saver_lock=true
local running=m["ffi/util"].runInSubProcess
local pending
m["ffi/util"].runInSubProcess=function(fn) pending=fn return 6 end
items[5].sub_item_table[2].callback()
local scheduled=next(queue)
queue[scheduled]=nil scheduled()
assert(pending)
saver:setup()
assert(saver.image_file==tmp.."/shufflelock/"..c.files[1].name)
p:onSuspend() p:onResume()
authenticate("wrong")
assert(locked and m.device.screen_saver_lock and pending)
authenticate("test")
assert(not locked)
pending() drain()
items[5].sub_item_table[3].callback()
assert(stat(tmp.."/owned.jpg").size==#bytes and #c.files==0)
print("PASS: offline folders, manual replacement, local original retained, simulated locked sleep/wake with a pending worker")
