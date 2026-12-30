package.path="shufflelock.koplugin/?.lua;"..package.path
local m=package.loaded
local function noop() end
local c,ui={}, {menu={registerToMainMenu=noop}}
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
local queue={}
m["ui/uimanager"]={show=noop,unschedule=function(_,fn) queue[fn]=nil end,
    scheduleIn=function(_,_,fn) queue[fn]=true end}
local function drain()
    while next(queue) do local f=next(queue) queue[f]=nil f() end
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
    if n==99 then r.sink("<html>") else
        local file=assert(io.open(tmp.."/"..n,"rb"))
        local data=file:read("*a") file:close()
        r.sink(data)
    end
    return 1,200,{}
end}
local p=dofile("shufflelock.koplugin/main.lua")
p.ui=ui p:init()
local menu={} p:addToMainMenu(menu)
local items=menu.shufflelock.sub_item_table
items[1].callback()
assert(saver:setup()=="cover")
local function wake() p:onResume() drain() end
for i=1,25 do
    n=i wake()
    assert(#c.files==math.min(i,20))
    saver:setup()
    assert(saver.image_file==tmp.."/shufflelock/picsum-"..i..".jpg")
    assert(saver.show_message and saver.screensaver_background=="white")
    p:onSuspend()
end
assert(not stat(tmp.."/shufflelock/picsum-1.jpg"))
assert(saver:setup("poweroff")=="cover")
for _,i in ipairs({0,99,25}) do n=i wake() assert(#c.files==20 and c.files[1].name=="picsum-25.jpg") end
items[5].sub_item_table[1].callback()
assert(#c.files==2)
online=false
local before=calls
for i=1,50 do
    wake() local last=c.last saver:setup() assert(c.last~=last) p:onSuspend()
end
assert(calls==before)
items[8].callback()
online=true n=1 wake() saver:setup() assert(c.last=="picsum-1.jpg")
online=false wake() assert(saver:setup()=="cover")
wake() saver:setup() assert(c.last=="picsum-1.jpg")
items[9].callback()
assert(saver.setup==original and not c.enabled)
items[8].callback()
assert(#c.files==0)
print("PASS: downloads, timeout, invalid data, duplicates, eviction, offline rotation, settings and clear")
