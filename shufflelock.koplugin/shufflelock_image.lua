-- Bound dimensions before invoking the native decoder.
local function word(s, pos)
    return s:byte(pos)*256 + s:byte(pos+1)
end

return function(data, w, h)
    assert(data:sub(1,2) == "\255\216" and data:sub(-2) == "\255\217", "incomplete JPEG")
    local i = 3
    while i+8 <= #data and data:byte(i) == 255 do
        local marker, len = data:byte(i+1), word(data,i+2)
        assert(len >= 2 and i+1+len <= #data, "bad JPEG segment")
        if marker == 192 or marker == 194 then
            assert(data:byte(i+9) == 3, "expected three-component color JPEG")
            assert(word(data,i+5) == h and word(data,i+7) == w, "wrong image dimensions")
            local bb = assert(require("ui/renderimage"):renderImageData(data,#data,false), "decode failed")
            local valid = bb:getWidth() == w and bb:getHeight() == h
            bb:free()
            assert(valid, "decoder size mismatch")
            return
        end
        i = i+2+len
    end
    error("unsupported JPEG")
end
