-- Picsum supports random images only. Never follow a redirect to another provider.
return function(get,query,w,h,nonce,fit)
    local url=("https://picsum.photos/%d/%d.jpg?random=%s"):format(w,h,nonce)
    local id,photo
    -- A screen-sized random URL is already cropped by Picsum. For Fit and
    -- Stretch, choose an ID first and request its original aspect ratio.
    if fit and fit~="Crop" then
        local list=query("https://picsum.photos/v2/list?limit=50&page="..math.random(20))
        for _=1,4 do
            photo=list[math.random(#list)]
            if (photo.width<photo.height)==(w<h) then break end
        end
        id=assert(photo.id:match("^%d+$"))
        local scale=math.min(1,math.max(w,h)/math.max(photo.width,photo.height))
        url=("https://picsum.photos/id/%s/%d/%d.jpg"):format(id,
            math.max(1,math.floor(scale*photo.width)),math.max(1,math.floor(scale*photo.height)))
    end
    for _=1,4 do
        local data,status,headers=get(url,"image/jpeg",6291456)
        if status==200 then
            id=headers["picsum-id"] or id
            assert(id and id:match("^%d+$") and #id<=12,"missing photo ID")
            local ok,r=true,photo
            if not r then
                ok,r=pcall(query,"https://picsum.photos/id/"..id.."/info")
                if not ok and tostring(r):match("^throttled") then error(r,0) end
            end
            return {id=id,title="Photo "..id,creator=ok and type(r.author)=="string" and r.author or "",
                credit="Unsplash · https://picsum.photos/id/"..id.."/info"},data
        end
        url=headers.location
        assert(status>=301 and status<=308 and url and (url:match("^https://fastly%.picsum%.photos/")
            or url:match("^https://picsum%.photos/")),"unexpected Picsum response")
        id=url:match("/id/(%d+)/") or id
    end
    error("too many redirects")
end
