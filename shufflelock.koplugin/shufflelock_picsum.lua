local Picsum = { name = "Lorem Picsum" }

-- Only accept Picsum's own HTTPS image redirects. Keep the photo ID
-- across sizes so a different crop doesn't count as a new photograph.
function Picsum.fetch(w, h, nonce)
    local http = require("socket.http")
    require("socketutil"):set_timeout(6, 18)
    local url = ("https://picsum.photos/%d/%d.jpg?random=%s"):format(w, h, nonce)
    local id
    for _ = 1, 4 do
        local chunks, size = {}, 0
        local ok, code, headers = http.request{
            url = url, redirect = false,
            headers = { Accept = "image/jpeg" },
            sink = function(chunk)
                if chunk then
                    size = size + #chunk
                    if size > 6291456 then return nil, "image too large" end
                    chunks[#chunks+1] = chunk
                end
                return 1
            end,
        }
        assert(ok, tostring(code))
        if code == 200 then
            id = headers["picsum-id"] or id
            assert(id and id:match("^%d+$") and #id <= 12, "missing photo ID")
            return id, table.concat(chunks)
        end
        url = headers.location
        assert(code >= 301 and code <= 308 and url and
            (url:match("^https://fastly%.picsum%.photos/") or
             url:match("^https://picsum%.photos/")), "unexpected HTTP response "..code)
        id = url:match("/id/(%d+)/") or id
    end
    error("too many redirects")
end

return Picsum
