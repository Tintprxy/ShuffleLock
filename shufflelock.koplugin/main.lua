local UI = require("ui/uimanager")
local Device = require("device")
local Network = require("ui/network/manager")
local Saver = require("ui/screensaver")
local Info = require("ui/widget/infomessage")
local Process = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local log = require("logger")
local validate = require("shufflelock_image")
local providers = { picsum = require("shufflelock_picsum") }
local Plugin = require("ui/widget/container/widgetcontainer"):extend{ name = "shufflelock" }

-- Shared by reader and file manager instances.
local dir = require("datastorage"):getSettingsDir().."/shufflelock/"
local settings = require("luasettings"):open(dir:sub(1,-2)..".lua")
local c = settings.data
c.files = c.files or {}
c.limit = c.limit or 20
c.hours = c.hours or 0
c.layout = c.layout or "Portrait"
c.provider = c.provider or "picsum"
if c.wifi == nil then c.wifi = true end
local pending, job, waiting
local function currentUI()
    return require("apps/reader/readerui").instance or require("apps/filemanager/filemanager").instance
end
local function save() settings:flush() end
local function notice(msg) UI:show(Info:new{text=msg, timeout=3}) end
local function guarded(fn)
    local ok, err = pcall(fn)
    if not ok then log.warn("ShuffleLock:", err) end
    return ok
end

local function usable(f)
    local a = lfs.attributes(dir..f.name)
    return a and a.size == f.size and a.modification == f.time
end

local function trim(limit)
    for i = #c.files, 1, -1 do
        local f = c.files[i]
        if i > limit or not usable(f) then
            if pending == f then pending = nil end
            os.remove(dir..f.name)
            table.remove(c.files,i)
        end
    end
end

local function choose()
    if pending and pending.name ~= c.last and usable(pending) then return pending end
    local choices = {}
    for _, f in ipairs(c.files) do
        if usable(f) then
            if f.name ~= c.last then choices[#choices+1] = f end
        end
    end
    if #choices > 0 then return choices[math.random(#choices)] end

end

-- Kindle calls setup BEFORE Suspend. Supply only the native image-mode
-- fields for ordinary sleep. Leave show, lock, refresh and cleanup to KOReader.
local original = Saver.setup
local function setup(s, event, ...)
    if c.enabled and not event and currentUI() then
        local ok, f = pcall(choose)
        if ok and f then
            s.ui, s.prefix = currentUI(), ""
            s.show_message = G_reader_settings:isTrue("screensaver_show_message")
            s.screensaver_background = G_reader_settings:readSetting("screensaver_img_background")
            s.screensaver_type, s.image, s.image_file = "random_image", nil, dir..f.name
            c.last, pending = f.name, nil
            return
        elseif not ok then log.warn("ShuffleLock:", f) end
        if ok then c.last = nil end -- native sleep separates two uses of a lone photo
    end
    return original(s,event,...)
end

local function install()
    if Saver.setup == original then Saver.setup = setup end
end
local function restore()
    if Saver.setup == setup then Saver.setup = original end
end

local function commit(j)
    local marker = assert(io.open(j.path..".ok","r"), "download or validation failed")
    local id = marker:read("*l")
    marker:close()
    assert(id and id:match("^%d+$"))
    local name = j.provider.."-"..id..".jpg"
    assert(name ~= c.last, "same photo as last sleep")
    assert(os.rename(j.path,dir..name))
    for i,f in ipairs(c.files) do
        if f.name == name then table.remove(c.files,i) break end
    end
    local a = assert(lfs.attributes(dir..name))
    pending = {name=name,size=a.size,time=a.modification}
    table.insert(c.files,1,pending)
    trim(c.limit)
    c.updated = os.time()
    save()
end

local function poll()
    local j = job
    if not j then return end
    if not Process.isSubProcessDone(j.pid) then
        if os.time()-j.start > 35 and not j.killed then
            j.killed = true
            Process.terminateSubProcess(j.pid)
        end
        UI:scheduleIn(0.5,poll)
        return
    end
    job = nil
    local ok = not j.cancel and guarded(function() commit(j) end)
    os.remove(j.path)
    os.remove(j.path..".ok")
    if j.manual and not j.cancel and not Device.screen_saver_mode then
        notice(ok and "Wallpaper ready" or "No new wallpaper. Check crash.log.")
    end
end

local function fetch(manual)
    if job then
        if manual then notice("Download already running") end
        return
    end
    if not manual and (not waiting or not c.enabled or Device.screen_saver_mode) then return end
    if c.wifi and (not Network:isWifiOn() or not Network:isConnected()) then
        if manual then notice("Wi-Fi is disconnected") end
        return
    end
    local w,h = Device.screen:getWidth(), Device.screen:getHeight()
    w,h = math.min(w,h),math.max(w,h)
    if c.layout == "Landscape" then w,h = h,w
    elseif c.layout == "Square" then h = w end
    local nonce = os.time().."-"..math.random(999999)
    local j = {manual=manual, start=os.time(), provider=c.provider, path=dir..nonce..".part"}
    lfs.mkdir(dir:sub(1,-2))
    j.pid = Process.runInSubProcess(function()
        guarded(function()
            local id,data = providers[j.provider].fetch(w,h,nonce)
            validate(data,w,h)
            local out = assert(io.open(j.path,"wb"))
            assert(out:write(data))
            assert(out:close())
            local marker = assert(io.open(j.path..".ok","w"))
            assert(marker:write(id))
            assert(marker:close())
        end)
    end)
    assert(j.pid and j.pid > 0,"could not start download")
    waiting, job = false, j
    UI:scheduleIn(0.5,poll)
    if manual then notice("Downloading wallpaper…") end
end

local function attempt() guarded(function() fetch(false) end) end
local cleaned
function Plugin:init()
    if not cleaned then
        cleaned = true
        guarded(function()
            if not lfs.attributes(dir) then return end
            local keep = {}
            for _,f in ipairs(c.files) do keep[f.name] = true end
            for name in lfs.dir(dir) do
                if (name:match("^picsum%-%d+%.jpg$") and not keep[name])
                    or name:match("^%d+%-%d+%.part$") or name:match("^%d+%-%d+%.part%.ok$") then
                    os.remove(dir..name)
                end
            end
        end)
    end
    self.ui.menu:registerToMainMenu(self)
    if c.enabled then install() end
end
function Plugin:onResume()
    if self.ui ~= currentUI() or not c.enabled then return end
    guarded(function()
        trim(c.limit)
        save()
        waiting = c.hours >= 0 and (#c.files == 0 or os.time()-(c.updated or 0) >= c.hours*3600)
        UI:unschedule(attempt)
        if waiting then
            UI:scheduleIn(2,attempt)
            UI:scheduleIn(12,attempt)
        end
    end)
end
function Plugin:onNetworkConnected()
    if waiting and self.ui == currentUI() then UI:scheduleIn(1,attempt) end
end
function Plugin:onSuspend()
    waiting = false
    UI:unschedule(attempt)
end


local function enable(value)
    c.enabled = value
    if value then install()
    else
        waiting = false
        if job then job.cancel = true end
        restore()
    end
    save()
end

local function options(title,key,values,labels)
    local items = {}
    for i,v in ipairs(values) do
        items[i] = {
            text = labels and labels[i] or tostring(v),
            checked_func = function() return c[key] == v end,
            callback = function()
                c[key] = v
                if key == "limit" then trim(v) end
                if key == "hours" then waiting = false end
                save()
            end,
        }
    end
    return {text=title, sub_item_table=items}
end

function Plugin:addToMainMenu(menu)
    menu.shufflelock = {text="ShuffleLock", sub_item_table={
        {text="Enable ShuffleLock", checked_func=function() return c.enabled == true end,
            callback=function() enable(not c.enabled) end},
        options("Image provider","provider",{"picsum"},{providers.picsum.name}),
        options("Refresh frequency","hours",{0,1,6,24,-1},
            {"Every wake","Hourly","Every 6 hours","Daily","Manual only"}),
        options("Image orientation and scaling","layout",{"Portrait","Landscape","Square"},
            {"Portrait · fill screen","Landscape · native fit","Square · native fit"}),
        options("Maximum cached images","limit",{2,5,10,15,20}),
        {text="Download only when Wi-Fi is connected", checked_func=function() return c.wifi end,
            callback=function() c.wifi = not c.wifi save() end},
        {text="Fetch new wallpaper now",callback=function()
            if not guarded(function() fetch(true) end) then notice("Could not start download") end
        end},
        {text="Clear wallpaper cache", callback=function()
            UI:show(require("ui/widget/confirmbox"):new{
                text="Remove all ShuffleLock wallpapers?",
                ok_callback=function()
                    if job then job.cancel = true end
                    waiting = false
                    trim(0)
                    c.updated = nil
                    save()
                end,
            })
        end},
        {text="Restore previous screensaver settings",callback=function() enable(false) end},
    }}
end
return Plugin
