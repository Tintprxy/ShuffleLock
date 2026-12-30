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
local WEEK = 7 * 24 * 60 * 60
-- Upgrade the old rotating cache into a first, incomplete collection.
if not c.weekly then
    c.weekly, c.updated, c.hours, c.limit = true, nil, nil, 50
end
c.nextSet = c.nextSet or {}
c.deck = c.deck or {}
c.layout = c.layout or "Portrait"
c.provider = c.provider or "picsum"
if c.manualOnly == nil then c.manualOnly = false end
if c.wifi == nil then c.wifi = true end
local job, sleeping, manual, attempt
local duplicates, failures = 0, 0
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

local function discard(files)
    for _,f in ipairs(files) do os.remove(dir..f.name) end
end

local function prune(files)
    for i = #files,1,-1 do
        if not usable(files[i]) then
            os.remove(dir..files[i].name)
            table.remove(files,i)
        end
    end
end

local function find(files,name)
    for _,f in ipairs(files) do
        if f.name == name then return f end
    end
end

-- Draw without replacement. At most one new shuffle per sleep.
local function choose()
    for round = 1,2 do
        while #c.deck > 0 do
            local f = find(c.files,table.remove(c.deck))
            if f and f.name ~= c.last and usable(f) then return f end
        end
        if round == 1 then
            for i,f in ipairs(c.files) do
                local j = math.random(i)
                c.deck[i] = c.deck[j]
                c.deck[j] = f.name
            end
            local n = #c.deck
            if n > 1 and c.deck[n] == c.last then
                local j = math.random(n-1)
                c.deck[n],c.deck[j] = c.deck[j],c.deck[n]
            end
        end
    end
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
            c.last = f.name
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

local function replacing()
    return #c.nextSet > 0 or (c.updated and os.time() - c.updated >= WEEK)
end

local function due()
    return replacing() or #c.files < c.limit
end

local function schedule(delay)
    UI:unschedule(attempt)
    if sleeping or not c.enabled or (c.manualOnly and not manual) then return end
    if not due() then
        manual = false
        delay = math.max(1,c.updated + WEEK - os.time())
    end
    UI:scheduleIn(delay,attempt)
end

local function commit(j)
    local marker = assert(io.open(j.path..".ok","r"), "download or validation failed")
    local id = marker:read("*l")
    marker:close()
    assert(id and id:match("^%d+$"))
    local name = j.provider.."-"..id..".jpg"
    if find(c.files,name) or find(c.nextSet,name) then
        duplicates = duplicates + 1
        return
    end
    assert(os.rename(j.path,dir..name))
    local a = assert(lfs.attributes(dir..name))
    local target = replacing() and c.nextSet or c.files
    table.insert(target,{name=name,size=a.size,time=a.modification})
    duplicates = 0
    local old
    if #target == c.limit then
        prune(target)
        if #target == c.limit then
            if target == c.nextSet then
                old = c.files
                c.files,c.nextSet = target,{}
            end
            c.updated,c.deck = os.time(),{}
            if manual and not sleeping then notice("Shuffled collection ready") end
            manual = false
        end
    end
    save()
    if old then discard(old) end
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
    if j.cancel then return end
    failures = ok and 0 or failures + 1
    if failures >= 3 or duplicates >= 12 then
        if manual and not sleeping then notice("Collection paused. Check crash.log.") end
        manual = false
        schedule(900)
    else
        schedule(ok and 2 or 15)
    end
end

local function fetch()
    if job or sleeping or not c.enabled or Device.screen_saver_mode then return end
    if not due() then schedule(1) return end
    if c.wifi and (not Network:isWifiOn() or not Network:isConnected()) then
        if manual then notice("Wi-Fi is disconnected") end
        manual = false
        return
    end
    local w,h = Device.screen:getWidth(), Device.screen:getHeight()
    w,h = math.min(w,h),math.max(w,h)
    if c.layout == "Landscape" then w,h = h,w
    elseif c.layout == "Square" then h = w end
    local nonce = os.time().."-"..math.random(999999)
    local j = {start=os.time(), provider=c.provider, path=dir..nonce..".part"}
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
    job = j
    UI:scheduleIn(0.5,poll)
end

attempt = function() guarded(fetch) end
local function check()
    prune(c.files)
    prune(c.nextSet)
    failures,duplicates = 0,0
    save()
    schedule(2)
end

local cleaned
function Plugin:init()
    if not cleaned then
        cleaned = true
        guarded(function()
            if not lfs.attributes(dir) then return end
            local keep = {}
            for _,f in ipairs(c.files) do keep[f.name] = true end
            for _,f in ipairs(c.nextSet) do keep[f.name] = true end
            for name in lfs.dir(dir) do
                if (name:match("^picsum%-%d+%.jpg$") and not keep[name])
                    or name:match("^%d+%-%d+%.part$") or name:match("^%d+%-%d+%.part%.ok$") then
                    os.remove(dir..name)
                end
            end
        end)
    end
    self.ui.menu:registerToMainMenu(self)
    if c.enabled then
        install()
        if not sleeping then guarded(check) end
    end
end
function Plugin:onResume()
    if self.ui ~= currentUI() then return end
    sleeping = false
    if c.enabled then guarded(check) end
end
function Plugin:onNetworkConnected()
    if self.ui == currentUI() then schedule(2) end
end
function Plugin:onSuspend()
    sleeping,manual = true,false
    UI:unschedule(attempt)
end

local function stop()
    manual = false
    UI:unschedule(attempt)
    if job then job.cancel = true end
end

local function enable(value)
    c.enabled = value
    if value then install() schedule(2)
    else stop() restore() end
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
                if key == "limit" then
                    stop()
                    discard(c.nextSet)
                    c.nextSet,c.deck = {},{}
                    while #c.files > v do os.remove(dir..table.remove(c.files).name) end
                    if #c.files == v and not c.updated then c.updated = os.time() end
                end
                if key == "manualOnly" then manual = false end
                schedule(2)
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
        options("Refresh frequency","manualOnly",{false,true},{"Every 7 days","Manual only"}),
        options("Image orientation and scaling","layout",{"Portrait","Landscape","Square"},
            {"Portrait · fill screen","Landscape · native fit","Square · native fit"}),
        options("Maximum cached images","limit",{5,10,20,50}),
        {text="Download only when Wi-Fi is connected", checked_func=function() return c.wifi end,
            callback=function() c.wifi = not c.wifi save() end},
        {text_func=function()
            return ("Collection: %d/%d · next: %d"):format(#c.files,c.limit,#c.nextSet)
        end, callback=function()
            notice(c.updated and ("Last completed: "..os.date("%Y-%m-%d %H:%M",c.updated)) or "First collection in progress")
        end},
        {text="Download or resume collection",callback=function()
            if not c.enabled then notice("Enable ShuffleLock first") return end
            if not due() then notice("This week's collection is complete") return end
            manual,failures,duplicates = true,0,0
            schedule(1)
        end},
        {text="Clear wallpaper cache", callback=function()
            UI:show(require("ui/widget/confirmbox"):new{
                text="Remove all ShuffleLock wallpapers?",
                ok_callback=function()
                    stop()
                    discard(c.files)
                    discard(c.nextSet)
                    c.files,c.nextSet,c.deck = {},{},{}
                    c.updated,c.last = nil,nil
                    save()
                end,
            })
        end},
        {text="Restore previous screensaver settings",callback=function() enable(false) end},
    }}
end
return Plugin
