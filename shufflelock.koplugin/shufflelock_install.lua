-- SPDX-License-Identifier: AGPL-3.0-only
-- Only touch the installed plugin and fresh siblings on its filesystem.
local fs = require("libs/libkoreader-lfs")
local M = {}
local folder = "shufflelock.koplugin"
local function mode(path)
    return fs.symlinkattributes(path, "mode")
end

local function write(path, bytes)
    assert(not mode(path))
    local f = assert(io.open(path, "wb"))
    local ok = f:write(bytes)
    assert(f:close() and ok)
    assert(fs.attributes(path,"size") == #bytes)
end

local function unpack(zip, dst, version)
    local reader = require("ffi/archiver").Reader:new()
    assert(reader:open(zip))
    local seen, total, count = {},0,0
    local ok,err = pcall(function()
        for e in reader:iterate() do
            if e.mode=="directory" and e.path==folder.."/" then goto continue end
            local file = e.path:match("^shufflelock%.koplugin/(.+)$")
            assert(file and e.mode == "file" and not seen[file:lower()])
            seen[file:lower()] = true
            assert(file:match("^[%w_-]+%.lua$") or file=="LICENSE" or file=="README.md")
            local size = tonumber(e.size)
            total, count = total+size, count+1
            assert(size>0 and size<=4194304 and total<=33554432 and count<=1000)
            local bytes = assert(reader:extractToMemory(e.index))
            assert(#bytes==size)
            if file:match("%.lua$") then
                assert(bytes:byte(1)~=27 and loadstring(bytes,"@"..file))
            end
            if file=="_meta.lua" then
                assert(bytes:match('version%s*=%s*"([%d.]+)"')==version)
            end
            write(dst.."/"..file,bytes)
            ::continue::
        end
        assert(not reader.err and seen["main.lua"] and seen["_meta.lua"]
            and seen["shufflelock_sources.lua"] and seen["shufflelock_image.lua"]
            and seen["shufflelock_picsum.lua"] and seen["shufflelock_install.lua"] and seen["shufflelock_updates.lua"])
    end)
    reader:close()
    assert(ok,err)
end

local function validate(path)
    assert(path:sub(-#folder-1)=="/"..folder and mode(path)=="directory")
end

function M.latest(path)
    local newest
    local parent = path:match("^(.*)/shufflelock%.koplugin$")
    if not parent or not fs.symlinkattributes then return end
    for file in fs.dir(parent) do
        if file:match("^shufflelock%.koplugin%.backup%-%d+$") then
            local full=parent.."/"..file
            if mode(full)=="directory" and (not newest or newest<full) then newest=full end
        end
    end
    return newest
end

function M.apply(path, data, version)
    validate(path)
    local previous=M.latest(path)
    if not data then
        assert(previous and loadfile(previous.."/main.lua") and loadfile(previous.."/_meta.lua"))
    end
    local id=math.max(os.time(),1+(tonumber(previous and previous:match("(%d+)$")) or 0))
    local backup=path..".backup-"..string.format("%012d",id)
    if not data then
        assert(os.rename(path,backup))
        if not os.rename(previous,path) then
            assert(os.rename(backup,path),"USB recovery required: "..backup)
            error("Rollback failed. Current version restored.")
        end
        return backup
    end
    local stage=backup..".stage"
    while mode(stage) do stage=stage.."-" end
    assert(not mode(backup))
    assert(fs.mkdir(stage))
    local ok,err=pcall(function()
        local zip=stage.."/update.zip"
        write(zip,data)
        unpack(zip,stage,version)
        assert(os.remove(zip))
        for _,name in ipairs({"main.lua","_meta.lua"}) do
            assert(mode(stage.."/"..name)=="file" and loadfile(stage.."/"..name))
        end
        assert(os.rename(path,backup))
        if not os.rename(stage,path) then
            if not os.rename(backup,path) then
                error("USB recovery required: "..backup)
            end
            error("Install failed. Previous version restored.")
        end
    end)
    if not ok then
        pcall(function() require("ffi/util").purgeDir(stage) end)
        error(err)
    end
    return backup
end
return M
