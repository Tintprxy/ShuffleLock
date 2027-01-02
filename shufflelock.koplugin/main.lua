local UI = require("ui/uimanager")
local Device = require("device")
local Network = require("ui/network/manager")
local Saver = require("ui/screensaver")
local Info = require("ui/widget/infomessage")
local Process = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local log = require("logger")
local validate = require("shufflelock_image")
local Sources = require("shufflelock_sources")
local Updates = require("shufflelock_updates")
local json = require("rapidjson")
local pools,cooldown = {},{}
local Plugin = require("ui/widget/container/widgetcontainer"):extend{ name = "shufflelock" }

-- Shared by reader and file manager instances.
local dir = require("datastorage"):getSettingsDir().."/shufflelock/"
local settings = require("luasettings"):open(dir:sub(1,-2)..".lua")
local c = settings.data
c.files = c.files or {}
local DAY = 86400
-- Upgrade the old rotating cache into a first, incomplete collection.
if not c.weekly then
    c.weekly, c.updated, c.hours, c.limit = true, nil, nil, 50
end
c.nextSet = c.nextSet or {}
c.deck = c.deck or {}
c.layout = c.layout or "Portrait"
c.sources = c.sources or {[c.provider or "picsum"]=true}
c.categories = c.categories or {Random=true}
c.days = c.days or 7
c.fit = c.fit or "Crop"
c.color = c.color or "Color"
if c.unique == nil then c.unique = true end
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

local function owned(name)
    return name:match("^picsum%-%d+%.jpg$") or name:match("^sl%-%d+%-%d+%.jpg$")
end

local function usable(f)
    if not owned(f.name) then return false end
    local a = lfs.attributes(dir..f.name)
    return a and a.size == f.size and a.modification == f.time
end

local function discard(files)
    for _,f in ipairs(files) do if owned(f.name) then os.remove(dir..f.name) end end
end

local function prune(files)
    for i = #files,1,-1 do
        if not usable(files[i]) then
            if owned(files[i].name) then os.remove(dir..files[i].name) end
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
    return c.refresh or #c.nextSet > 0 or (c.updated and os.time() - c.updated >= c.days*DAY)
end

local function due()
    return replacing() or #c.files < c.limit
end

local function schedule(delay)
    UI:unschedule(attempt)
    if sleeping or not c.enabled or (c.manualOnly and not manual) then return end
    if not due() then
        manual = false
        delay = math.max(1,c.updated + c.days*DAY - os.time())
    end
    UI:scheduleIn(delay,attempt)
end

local function commit(j)
    local marker = assert(io.open(j.path..".ok","r"), "download or validation failed")
    local raw = marker:read("*a")
    marker:close()
    local result = assert(json.decode(raw))
    pools[j.key] = result.pool
    if result.retry then cooldown[j.provider] = os.time()+result.retry end
    local item = assert(result.item,"no usable image")
    local name = "sl-"..j.nonce..".jpg"
    if j.provider=="picsum" and c.unique then name="picsum-"..item.id..".jpg" end
    local target = replacing() and c.nextSet or c.files
    if c.unique then
        for _,set in ipairs({c.files,c.nextSet}) do
            -- A finite local library may be reused between generations.
            if j.provider~="folders" or set==target then
                for _,f in ipairs(set) do
                    if f.name==name or f.hash==item.hash or (f.provider==j.provider and f.id==item.id) then
                        duplicates = duplicates + 1
                        return
                    end
                end
            end
        end
    end
    assert(not lfs.attributes(dir..name) and os.rename(j.path,dir..name))
    local a = assert(lfs.attributes(dir..name))
    item.name,item.size,item.time,item.provider=name,a.size,a.modification,j.provider
    table.insert(target,item)
    duplicates = 0
    local old
    if #target == c.limit then
        prune(target)
        if #target == c.limit then
            if target == c.nextSet then
                old = c.files
                c.files,c.nextSet = target,{}
            end
            c.updated,c.deck,c.refresh = os.time(),{},nil
            pools = {}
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
    if j.cancel then schedule(2) return end
    if not ok then
        cooldown[j.provider]=math.max(cooldown[j.provider] or 0,os.time()+12)
    end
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
    local online=not c.wifi or (Network:isWifiOn() and Network:isConnected())
    local choice=Sources.choose(c,online,cooldown)
    if not choice then
        if manual then
            notice(online and "No available source for these categories" or "Wi-Fi is disconnected")
            manual=false
        end
        schedule(60)
        return
    end
    local provider,term=unpack(choice)
    local w,h = Device.screen:getWidth(), Device.screen:getHeight()
    w,h = math.min(w,h),math.max(w,h)
    if c.layout == "Landscape" then w,h = h,w
    elseif c.layout == "Square" then h = w end
    local nonce = os.time().."-"..math.random(999999)
    local j = {start=os.time(), provider=provider, key=provider.."|"..term, nonce=nonce, path=dir..nonce..".part"}
    lfs.mkdir(dir:sub(1,-2))
    j.pid = Process.runInSubProcess(function()
        guarded(function()
            local pool=pools[j.key] or {list={},page=1}
            local result={pool=pool}
            local ok,err=pcall(function()
                local used={}
                if c.unique then
                    for _,set in ipairs({c.files,c.nextSet}) do
                        if provider~="folders" or set==(replacing() and c.nextSet or c.files) then
                            for _,f in ipairs(set) do
                                if f.provider==provider then used[f.id]=true end
                            end
                        end
                    end
                end
                local item,data=Sources.fetch(provider,term,c,w,h,nonce,pool,used)
                item.hash=Updates.sha256(data)
                validate(data,w,h,c,j.path,provider=="picsum" and c.fit=="Crop")
                item.presentation=c.fit.." · "..c.color.." · "..c.layout
                result.item=item
            end)
            if not ok then
                result.retry=tonumber(tostring(err):match("^throttled (%d+)"))
                log.warn("ShuffleLock: skipped image from",provider)
            end
            local marker=assert(io.open(j.path..".ok","w"))
            assert(marker:write(assert(json.encode(result))))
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
            for name in lfs.dir(dir) do
                if name:match("^%d+%-%d+%.part$") or name:match("^%d+%-%d+%.part%.ok$") then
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

-- Keep the active collection intact when preferences invalidate a pending batch.
local function changed()
    stop()
    pools={}
    discard(c.nextSet)
    c.nextSet={}
    c.refresh=#c.files>0
    save()
    schedule(2)
end

local function options(title,key,values,labels)
    local items={}
    for i,v in ipairs(values) do
        items[i]={
            text=labels and labels[i] or tostring(v),
            checked_func=function() return c[key]==v end,
            callback=function()
                if key=="days" then
                    c.manualOnly=v==0
                    if v>0 then c.days=v end
                    manual=false
                    save()
                    schedule(2)
                elseif c[key]~=v then
                    c[key]=v
                    changed()
                end
            end,
        }
        if key=="days" then
            items[i].checked_func=function() return (c.manualOnly and 0 or c.days)==v end
        end
    end
    return {text=title,sub_item_table=items}
end

local function toggle(label,group,key)
    return {text=label,keep_menu_open=true,
        checked_func=function() return c[group][key]==true end,
        callback=function() c[group][key]=not c[group][key] changed() end}
end

local function edit(label,key)
    return {text=label,callback=function()
        local dialog
        dialog=require("ui/widget/inputdialog"):new{
            title=label,input=c[key] or "",allow_newline=key=="folders",
            buttons={{
                {text="Cancel",callback=function() UI:close(dialog) end},
                {text="Save",is_enter_default=true,callback=function()
                    local value=dialog:getInputText()
                    if key=="keywords" and #value>200 then notice("Use at most 200 bytes") return end
                    c[key]=value
                    if key=="keywords" then c.categories["Custom search keywords"]=value~="" end
                    UI:close(dialog)
                    changed()
                end},
            }},
        }
        UI:show(dialog)
        dialog:onShowKeyboard()
    end}
end

local function categories()
    local items={}
    local function all(value)
        for _,group in ipairs(Sources.groups) do
            for i=2,#group do c.categories[group[i][1]]=value end
        end
        changed()
    end
    items[1]={text="Select all categories",callback=function() all(true) end}
    items[2]={text="Clear selections",callback=function() all(false) end}
    for _,group in ipairs(Sources.groups) do
        local sub={}
        for i=2,#group do
            local label=group[i][1]
            sub[#sub+1]=toggle(label,"categories",label)
        end
        items[#items+1]={text=group[1],sub_item_table=sub}
    end
    items[#items+1]=edit("Edit custom search keywords","keywords")
    return items
end

local function information()
    local f=find(c.files,c.last)
    if not f then notice("No current wallpaper in cache") return end
    UI:show(require("ui/widget/textviewer"):new{
        title=f.title or f.name,
        text=table.concat({Sources.names[f.provider or "picsum"],f.creator or "",
            f.credit or "Unsplash",f.presentation or ""},"\n"),
    })
end

function Plugin:addToMainMenu(menu)
    local sources={}
    for _,key in ipairs(Sources.order) do
        sources[#sources+1]=toggle(Sources.names[key],"sources",key)
    end
    sources[#sources+1]=edit("Absolute folder paths, one per line","folders")
    menu.shufflelock={text="ShuffleLock",sub_item_table={
        {text="Enable ShuffleLock",checked_func=function() return c.enabled==true end,
            callback=function() enable(not c.enabled) end},
        {text="Wallpaper sources",sub_item_table=sources},
        {text="Image categories",sub_item_table=categories()},
        {text="Wallpaper preferences",sub_item_table={
            options("Orientation","layout",{"Portrait","Landscape","Square"}),
            options("Color mode","color",{"Color","Grayscale","Either"}),
            options("Image fitting","fit",{"Crop","Fit","Stretch"},{"Center crop","Fit with white borders","Stretch"}),
            options("Collection size","limit",{1,5,10,20,50}),
            options("Refresh interval","days",{1,3,7,14,30,0},{"Daily","3 days","7 days","14 days","30 days","Manual only"}),
            {text="Wi-Fi only",checked_func=function() return c.wifi end,
                callback=function() stop() c.wifi=not c.wifi save() schedule(2) end},
            {text="Avoid duplicate images",checked_func=function() return c.unique end,
                callback=function() c.unique=not c.unique changed() end},
        }},
        {text="Collection management",sub_item_table={
            {text_func=function()
                return ("Active: %d · Next: %d · Target: %d"):format(#c.files,#c.nextSet,c.limit)
            end,callback=function()
                notice(c.updated and os.date("Last completed %Y-%m-%d %H:%M",c.updated) or "First collection in progress")
            end},
            {text="Refresh or resume collection",callback=function()
                if not c.enabled then notice("Enable ShuffleLock first") return end
                if not due() then c.refresh=true save() end
                manual,failures,duplicates=true,0,0
                schedule(1)
            end},
            {text="Clear wallpaper cache",callback=function()
                UI:show(require("ui/widget/confirmbox"):new{
                    text="Remove cached copies and pending downloads?",
                    ok_callback=function()
                        stop()
                        discard(c.files)
                        discard(c.nextSet)
                        c.files,c.nextSet,c.deck,pools={},{},{},{}
                        c.updated,c.last,c.refresh=nil,nil,nil
                        save()
                    end,
                })
            end},
            {text="Restore previous plugin version",callback=function() Updates.rollback(self.path) end},
        }},
        {text="Current wallpaper information",callback=information},
        {text="Check for updates",callback=function() Updates.check(self.path,self.version) end},
        {text="Installed version "..(self.version or "unknown"),enabled=false},
        {text="Restore previous screensaver settings",callback=function() enable(false) end},
    }}
end
return Plugin
