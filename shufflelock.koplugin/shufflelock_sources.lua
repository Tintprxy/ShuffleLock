local Update = require("shufflelock_updates")
local json = require("json")
local fs = require("libs/libkoreader-lfs")
local M = {
    names = {picsum="Lorem Picsum", commons="Wikimedia Commons", nasa="NASA Image and Video Library",
        artic="Art Institute of Chicago", met="Metropolitan Museum of Art Open Access", folders="Local wallpaper folders"},
    order = {"picsum","commons","nasa","artic","met","folders"},
    groups = {
        {"Photography", {"Nature","nature"}, {"Landscapes","landscape"}, {"Mountains","mountains"},
            {"Forests","forest"}, {"Oceans and waterfalls","ocean","waterfall"}, {"Animals and wildlife","wildlife"},
            {"Flowers and plants","flowers","plants"}, {"Architecture","architecture"},
            {"Cities and street photography","city","street photography"}, {"Black and white photography","black and white photography"}},
        {"Space", {"Galaxies","galaxy"}, {"Nebulae","nebula"}, {"Planets","planet"}, {"Stars","stars"},
            {"Space exploration","space exploration"}},
        {"Artwork", {"Classical paintings","classical painting"}, {"Renaissance art","renaissance"},
            {"Impressionism","impressionism"}, {"Japanese woodblock prints","Japanese woodblock"},
            {"Abstract art","abstract art"}, {"Historical illustrations","illustration"}, {"Portraits","portrait"}},
        {"Other", {"Random"}, {"Custom search keywords"}, {"Local wallpapers"}},
    },
}
local function pick(t)
    if #t>0 then return t[math.random(#t)] end
end

-- Choose a source first so a larger vocabulary doesn't get extra weight.
function M.choose(c,online,cooldown)
    local choices={}
    for _,key in ipairs(M.order) do
        local terms,any={},{}
        if c.sources[key] and (online or key=="folders") and (cooldown[key] or 0)<=os.time() then
            if key=="folders" then
                if c.categories["Local wallpapers"] or c.categories.Random then terms={""} end
            elseif key=="picsum" then
                if c.categories.Random then terms={""} end
            else
                for i=1,3 do
                    if key=="commons" or (key=="nasa" and i==2) or (i==3 and key~="nasa") then
                        local group=M.groups[i]
                        for j=2,#group do
                            local item=group[j]
                            local term=item[math.random(2,#item)]
                            any[#any+1]=term
                            if c.categories[item[1]] then terms[#terms+1]=term end
                        end
                    end
                end
                if c.categories.Random then terms[#terms+1]=pick(any) end
                if c.categories["Custom search keywords"] and (c.keywords or ""):find("%S") then
                    terms[#terms+1]=c.keywords
                end
            end
            if #terms>0 then choices[#choices+1]={key,pick(terms)} end
        end
    end
    return pick(choices)
end

local function escape(s)
    return (s:gsub("[^%w_.~-]",function(a) return ("%%%02X"):format(a:byte()) end))
end
local function get(url,accept,max)
    local host=assert(url:match("^https://([%w.%-]+)/"))
    assert(not url:find("[%s%c]"))
    local headers={accept=accept,["user-agent"]="ShuffleLock/1.2.0 (https://github.com/Tintprxy/ShuffleLock)"}
    if host=="api.artic.edu" then headers["AIC-User-Agent"]="ShuffleLock (https://github.com/Tintprxy/ShuffleLock/issues)" end
    local chunks,n={},0
    require("socketutil"):set_timeout(6,18)
    local ok,status,h=require("socket.http").request{
        url=url, headers=headers, redirect=false,create=Update.connection(host),
        sink=function(part)
            if part then
                n=n+#part
                if n>max then return nil,"response too large" end
                chunks[#chunks+1]=part
            end
            return 1
        end,
    }
    assert(ok,"request failed")
    if status==429 or status==503 then
        error("throttled "..math.max(900,tonumber(h and h["retry-after"]) or 3600),0)
    end
    return table.concat(chunks),status,h
end
local function query(url)
    local body,status=get(url,"application/json",1048576)
    assert(status==200,"search failed")
    local r=json.decode(body)
    assert(type(r)=="table" and not r.error,"invalid search response")
    return r
end
local function clean(s)
    if type(s)~="string" or #s>4096 then return "" end
    return (s:gsub("<.->",""):gsub("&amp;","&"):gsub("%s+"," "))
end
local function candidate(id,title,artist,credit,url,w,h)
    return {id=tostring(id),title=clean(title),creator=clean(artist),credit=credit,url=url,w=w,h=h}
end

local search={}
function search.commons(q,page)
    local r=query("https://commons.wikimedia.org/w/api.php?action=query&format=json&generator=search&gsrnamespace=6&gsrlimit=20"..
        (page>1 and "&gsroffset="..(page-1)*20 or "").."&gsrsearch="..q.."%20filetype%3Abitmap&prop=imageinfo&iiprop=url%7Cextmetadata%7Cmime&iiurlwidth=1280&iiextmetadatafilter=LicenseShortName%7CArtist")
    local list={}
    for _,p in pairs(r.query.pages) do
        local f=(p.imageinfo or {})[1] or {}
        local a=f.extmetadata or {}
        local license=(a.LicenseShortName or {}).value or ""
        local artist=clean((a.Artist or {}).value)
        local kind,v=license:match("^CC (BY%-?S?A?) ([234]%.0)$")
        local url=f.thumburl or f.url or ""
        if kind and (kind=="BY" or kind=="BY-SA") and artist~="" then
            license=license.." https://creativecommons.org/licenses/"..kind:lower().."/"..v.."/"
        elseif license~="CC0" and license~="Public domain" then license=nil end
        if license and f.mime=="image/jpeg" and (url:match("^https://upload%.wikimedia%.org/") or
            url:match("^https://thumb%.wikimedia%.org/")) then
            list[#list+1]=candidate(p.pageid,p.title:sub(6),artist,license.."\nhttps://commons.wikimedia.org/?curid="..p.pageid,
                url,f.thumbwidth,f.thumbheight)
        end
    end
    return list,r["continue"]~=nil
end

local credits={NASA="NASA",["NASA/JPL-Caltech"]="Courtesy NASA/JPL-Caltech",
    ["NASA/JPL/Caltech"]="Courtesy NASA/JPL-Caltech",["NASA/JPL/California Institute of Technology"]="Courtesy NASA/JPL-Caltech"}
function search.nasa(q,page)
    local r=query("https://images-api.nasa.gov/search?media_type=image&q="..q.."&page_size=100&page="..page)
    local list={}
    for _,item in ipairs(r.collection.items) do
        local d=item.data[1]
        local credit=credits[d.secondary_creator]
        local desc=(clean(d.title).." "..clean(d.description)):lower()
        if credit and d.media_type=="image" and not desc:find("copyright") and not desc:find("©")
            and not desc:find("insignia") and not desc:find("logo") and not desc:find("third.party") then
            for _,l in ipairs(item.links or {}) do
                if l.href:match("^https://images%-assets%.nasa%.gov/image/[%w._%-]+/[%w._%-]+~medium%.jpg$") then
                    list[#list+1]=candidate(d.nasa_id,d.title,d.secondary_creator,credit.." · "..d.nasa_id,l.href,l.width,l.height)
                    break
                end
            end
        end
    end
    return list,#r.collection.items==100
end

function search.artic(q,page)
    local r=query("https://api.artic.edu/api/v1/artworks/search?q="..q.."&query%5Bterm%5D%5Bis_public_domain%5D=true&limit=50&page="..
        page.."&fields=id,title,artist_display,is_public_domain,image_id,thumbnail")
    local list={}
    for _,d in ipairs(r.data) do
        if d.is_public_domain==true and type(d.image_id)=="string" and d.image_id:match("^[%x%-]+$") then
            local t=d.thumbnail or {}
            list[#list+1]=candidate(d.id,d.title,d.artist_display,"CC0 · https://www.artic.edu/artworks/"..d.id,
                "https://www.artic.edu/iiif/2/"..d.image_id.."/full/843,/0/default.jpg",t.width,t.height)
        end
    end
    return list,#r.data==50
end

local met="https://collectionapi.metmuseum.org/public/collection/"
function search.met(q,page)
    local r=query(met.."v1.1/search?hasImages=true&q="..q.."&limit=100&offset="..(page-1)*100)
    local list={}
    for _,id in ipairs(r.objectIDs) do
        if type(id)=="number" then list[#list+1]={id=tostring(id)} end
    end
    return list,#list==100
end
local function object(id)
    local d=query(met.."v1/objects/"..id)
    if d.isPublicDomain==true and (d.primaryImageSmall or ""):match("^https://images%.metmuseum%.org/") then
        return candidate(id,d.title,d.artistDisplayName,"CC0 · The Met · "..id,d.primaryImageSmall)
    end
end
local function localImage(c,used)
    local paths={}
    for folder in (c.folders or ""):gmatch("[^\n]+") do
        if folder:sub(1,1)=="/" and fs.attributes(folder,"mode")=="directory" then
            for file in fs.dir(folder) do
                local path=folder.."/"..file
                if (file:lower():match("%.jpe?g$") or file:lower():match("%.png$"))
                    and not used[path] and fs.symlinkattributes(path,"mode")=="file" then
                    paths[#paths+1]=path
                end
            end
        end
    end
    local path=assert(pick(paths),"no unused local wallpaper")
    local input=assert(io.open(path,"rb"))
    local data=input:read(6291457)
    input:close()
    assert(data and #data<=6291456)
    return candidate(path,path:match("[^/]+$"),nil,path),data
end

function M.fetch(key,term,c,w,h,nonce,pool,used)
    if key=="folders" then return localImage(c,used) end
    if key=="picsum" then return require("shufflelock_picsum")(get,query,w,h,nonce,c.fit) end
    if #pool.list==0 then
        local list,more=search[key](escape(term),pool.page)
        pool.page=more and pool.page<10 and pool.page+1 or 1
        for _,item in ipairs(list) do
            if not used[item.id] then pool.list[#pool.list+1]=item end
        end
    end
    for _=1,3 do
        local list=pool.list
        if #list==0 then break end
        local index=math.random(#list)
        for i=1,3 do
            local a=list[index]
            if not a.w or not a.h or (a.w<a.h)==(w<h) then break end
            index=math.random(#list)
        end
        local item=table.remove(list,index)
        if key=="met" then item=object(item.id) end
        if item then
            local data,status=get(item.url,"image/jpeg",6291456)
            assert(status==200,"image unavailable")
            item.url=nil
            return item,data
        end
    end
    error("no eligible image in this batch")
end
return M
