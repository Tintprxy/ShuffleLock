-- Bound dimensions before invoking the native decoder in the worker.
local function word(s,i) return s:byte(i)*256+s:byte(i+1) end
local function dimensions(data)
    if data:sub(1,8)=="\137PNG\r\n\26\n" then
        assert(data:sub(13,16)=="IHDR" and data:sub(-8,-5)=="IEND","incomplete PNG")
        return word(data,17)*65536+word(data,19),word(data,21)*65536+word(data,23),data:byte(26)~=0 and data:byte(26)~=4
    end
    assert(data:sub(1,2)=="\255\216" and data:sub(-2)=="\255\217","incomplete JPEG")
    local i=3
    while i+9<=#data and data:byte(i)==255 do
        local marker,len=data:byte(i+1),word(data,i+2)
        assert(len>=2 and i+1+len<=#data,"bad JPEG segment")
        if marker==192 or marker==194 then
            local n=data:byte(i+9)
            assert(n==1 or n==3)
            return word(data,i+7),word(data,i+5),n==3,true
        end
        i=i+2+len
    end
    error("unsupported JPEG")
end

local function decode(data,w,h)
    local bb=assert(require("ui/renderimage"):renderImageData(data,#data,false),"decode failed")
    assert(bb:getWidth()==w and bb:getHeight()==h,"decoder size mismatch")
    return bb
end

return function(data,w,h,c,path,exact)
    local x,y,color,jpeg=dimensions(data)
    assert(x>0 and y>0 and x*y<=12000000 and math.max(x,y)<=8192,"unsafe dimensions")
    if not c or c.color=="Color" then assert(color,"expected three-component color image") end
    if exact or not c then assert(x==w and y==h and jpeg,"wrong image dimensions") end
    local bb=decode(data,x,y)
    if not c then bb:free() return end
    if jpeg and x==w and y==h and c.color~="Grayscale" then
        local out=assert(io.open(path,"wb"))
        assert(out:write(data))
        assert(out:close())
        bb:free()
        return
    end
    local BB=require("ffi/blitbuffer")
    local target=BB.new(w,h,c.color=="Grayscale" and BB.TYPE_BB8 or BB.TYPE_BBRGB24)
    target:fill(BB.COLOR_WHITE)
    local dw,dh=w,h
    local view=bb
    if c.fit=="Fit" then
        local scale=math.min(w/x,h/y)
        dw,dh=math.max(1,math.floor(x*scale)),math.max(1,math.floor(y*scale))
    elseif c.fit=="Crop" then
        local cw,ch=math.max(1,math.min(x,math.floor(y*w/h))),math.max(1,math.min(y,math.floor(x*h/w)))
        view=bb:viewport(math.floor((x-cw)/2),math.floor((y-ch)/2),cw,ch)
    end
    local scaled=assert(require("ui/renderimage"):scaleBlitBuffer(view,dw,dh,false))
    target:blitFrom(scaled,math.floor((w-dw)/2),math.floor((h-dh)/2),0,0,dw,dh)
    if scaled~=view then scaled:free() end
    bb:free()
    target:writeJPG(path,90)
    target:free()
    local file=assert(io.open(path,"rb"))
    local output=file:read(6291457)
    file:close()
    assert(#output<=6291456)
    local ow,oh=dimensions(output)
    assert(ow==w and oh==h)
    decode(output,w,h):free()
end
