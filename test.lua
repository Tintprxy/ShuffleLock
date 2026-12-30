package.path="shufflelock.koplugin/?.lua;"..package.path
local m=package.loaded
local function noop() end
local c,ui={limit=20,hours=0}, {menu={registerToMainMenu=noop}}
m["apps/reader/readerui"]={instance=ui}
m["datastorage"]={getSettingsDir=function() return tmp end}
m["luasettings"]={open=function() return {data=c,flush=noop} end}
m["libs/libkoreader-lfs"]={attributes=stat,mkdir=noop}
m["ui/widget/container/widgetcontainer"]={extend=function(_,t) return t end}
m["ui/widget/infomessage"]={new=noop}
m["ui/widget/confirmbox"]={new=function(_,o) o.ok_callback() end}
m.logger={warn=noop}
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
items[8].callback()
assert(calls==before and select(2,next(queue))==1)
online=false now=now+1
wake() assert(calls==before)
online=true
for _,i in ipairs({0,999,1}) do
    n=i p:onNetworkConnected() drain()
    assert(#c.nextSet==0 and #c.files==50)
end
n=51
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
items[10].callback()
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
items[9].callback()
assert(#c.files==0 and not c.updated)
items[10].callback()
assert(saver.setup==original and not c.enabled)
print("PASS: migration, 150 shuffled sleeps, 7-day boundary, offline, timeout, invalid JPEG, duplicate IDs, resume, batch replacement, RGB bytes, clear and restore")
