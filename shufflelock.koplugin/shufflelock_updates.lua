-- SPDX-License-Identifier: AGPL-3.0-only
-- Adapted for ShuffleLock from Tintprxy/CustomKoCharms.
local UI=require("ui/uimanager")
local Install=require("shufflelock_install")
local M={}
local api="https://api.github.com/repos/Tintprxy/ShuffleLock/releases"
local filename="ShuffleLock.zip"
local limit=12*1024*1024
local pending

local function info(text)
    UI:show(require("ui/widget/infomessage"):new{text=text})
end

local function version(s)
    local a,b,c=tostring(s):match("^v?(%d+)%.(%d+)%.(%d+)$")
    if a and #a<5 and #b<5 and #c<5 then return a*1e8+b*1e4+c end
end

-- KOReader 2026.07.1 ships LuaSec 1.3.2 without ssl.checkhostname.
-- Require a trusted chain in LuaSec, then verify the actual leaf against
-- the requested host in LibreSSL before returning from connect to LuaSocket.
local logger=require("logger")
local ca="data/ca-bundle.crt"
local function detail(e)
    if type(e)=="table" then e=e[1] end
    return (tostring(e):gsub("https?://%S+","[URL]"):gsub("%?%S+","[query]")
        :gsub("[%c]"," ")):sub(1,220)
end

local function log(level,msg)
    logger[level]("[ShuffleLock update]",detail(msg))
end

local function fail(stage,reason)
    error(stage..": "..detail(reason),0)
end

local function dependency(name)
    local ok,m=pcall(require,name)
    if not ok then fail("Missing module "..name,m) end
    return m
end

local ffi,crypto
local function loadCrypto()
    if crypto then return end
    ffi=dependency("ffi")
    ffi.cdef[[
        void *BIO_new_mem_buf(const void *, int);
        int BIO_free(void *);
        void *PEM_read_bio_X509(void *, void **, void *, void *);
        int X509_check_host(void *, const char *, size_t, unsigned int, char **);
        void X509_free(void *);
        unsigned char *SHA256(const unsigned char *, size_t, unsigned char *);
    ]]
    local ok,lib=pcall(ffi.loadlib,"crypto","57")
    if not ok or not lib then fail("Cannot load libcrypto.so.57",lib) end
    for _,name in ipairs({"BIO_new_mem_buf","BIO_free","PEM_read_bio_X509",
                           "X509_check_host","X509_free","SHA256"}) do
        local found,fn=pcall(function() return lib[name] end)
        if not found or not fn then fail("Missing libcrypto function",name) end
    end
    crypto=lib
end

local function verifyHost(sock,host)
    local leaf=sock:getpeercertificate()
    if not leaf then fail("TLS "..host,"no peer certificate") end
    local pem=leaf:pem()
    if not pem then fail("TLS "..host,"cannot export certificate") end
    local bio=crypto.BIO_new_mem_buf(pem,#pem)
    if bio==nil then fail("TLS "..host,"cannot allocate certificate buffer") end
    local cert=crypto.PEM_read_bio_X509(bio,nil,nil,nil)
    crypto.BIO_free(bio)
    if cert==nil then fail("TLS "..host,"cannot parse certificate") end
    -- X509_CHECK_FLAG_NO_PARTIAL_WILDCARDS
    local match=crypto.X509_check_host(cert,host,#host,4,nil)
    crypto.X509_free(cert)
    if match~=1 then fail("TLS "..host,"certificate hostname mismatch") end
end

local function connection(https,expected)
    local factory=https.tcp{verify="peer",cafile=ca,protocol="any",
        options={"all","no_sslv2","no_sslv3","no_tlsv1","no_tlsv1_1"}}
    return function()
        local conn=factory()
        local connect=conn.connect
        function conn:connect(host,port)
            if host~=expected or tonumber(port)~=443 then
                fail("Unexpected TLS endpoint",host)
            end
            local ok,err=connect(self,host,port)
            if not ok then return nil,err end
            local checked,why=pcall(verifyHost,self.sock,host)
            if not checked then
                self.sock:close()
                error(why,0)
            end
            return 1
        end
        return conn
    end
end

local function get(url,asset)
    require("socketutil"):set_timeout(6,18)
    local https=dependency("ssl.https")
    local http=dependency("socket.http")
    if type(https.tcp)~="function" then fail("LuaSec","missing https.tcp") end
    if http.PROXY then fail("Network","proxy mode unsupported for verified updates") end
    local f,err=io.open(ca,"rb")
    if not f then fail("CA bundle",err) end
    f:close()
    loadCrypto()
    for i=1,2 do
        -- A transport may mutate headers. Never carry those across hosts.
        local headers={["user-agent"]="ShuffleLock/1.2.0",accept=asset and
            "application/octet-stream" or "application/vnd.github+json"}
        local host=url:match("^https://([%w.%-]+)/")
        if not ((i==1 and host=="api.github.com") or
            (i==2 and asset and (host=="release-assets.githubusercontent.com"
             or host=="objects.githubusercontent.com"))) or url:find("[%c%s]") then
            fail("Redirect","rejected untrusted GitHub URL")
        end
        log("info","HTTPS "..host.." with "..ca)
        local chunks,n={},0
        local ok,status,h=http.request{
            url=url,method="GET",headers=headers,redirect=false,
            create=connection(https,host),
            sink=function(part)
                if part then
                    n=n+#part
                    if n>(asset and limit or 524288) then return nil,"response too large" end
                    chunks[#chunks+1]=part
                end
                return 1
            end,
        }
        if not ok then fail("HTTPS "..host,status) end
        log("info",host.." HTTP "..status.." ("..n.." bytes)")
        if status==200 then return "ok",table.concat(chunks) end
        if not (asset and i==1 and status==302) then
            local hint=status==403 and " (check GitHub rate limit)" or ""
            fail(host,"HTTP "..status..hint)
        end
        url=h and h.location or ""
    end
end

local function sha256(bytes)
    loadCrypto()
    local digest=ffi.new("unsigned char[32]")
    if crypto.SHA256(bytes,#bytes,digest)==nil then fail("SHA-256","libcrypto failed") end
    return (ffi.string(digest,32):gsub(".",function(c) return ("%02x"):format(c:byte()) end))
end

function M.selectRelease(r,current)
    if type(r)~="table" then return "Invalid release metadata." end
    local v=version(r.tag_name)
    if not v or r.draft or r.prerelease then return "Invalid stable release." end
    if v<=assert(version(current)) then return "ShuffleLock is up to date." end
    local checksum
    for _,a in ipairs(r.assets or {}) do
        if a.name==filename..".sha256" and type(a.id)=="number" and a.size<=1024 then
            checksum=api.."/assets/"..string.format("%.0f",a.id)
        end
    end
    for _,a in ipairs(r.assets or {}) do
        if a.name==filename and a.size>0 and a.size<=limit then
            local hash=(a.digest or ""):match("^sha256:(%x+)$")
                or (r.body or ""):match("SHA256: (%x+)")
            if hash and #hash==64 and type(a.id)=="number" then
                return "ok",{name=r.tag_name:gsub("^v",""),hash=hash:lower(),checksum=checksum,
                    notes=r.body or "No release notes.",size=a.size,url=api.."/assets/"..string.format("%.0f",a.id)}
            end
        end
    end
    return "Missing package or checksum."
end

local function apply(path,bytes,v)
    if pending then return info("Restart KOReader first.") end
    local ok,result=pcall(Install.apply,path,bytes,v)
    if not ok then
        log("warn","Installation failed: "..detail(result))
        return info("Installation failed. "..detail(result))
    end
    log("info","Installed. Backup "..result)
    pending=true
    UI:askForRestart("ShuffleLock installed. Backup saved at "..result..". Restart KOReader now?")
end

local function run(task,label)
    local trap=require("ui/trapper")
    local done,status,value=trap:dismissableRunInSubprocess(function()
        local ok,s,v=pcall(task)
        if ok then return s,v end
        return label.." "..detail(s)
    end,label)
    if not done then return "cancel" end
    status=status or label.." No result from KOReader subprocess."
    log(status=="ok" and "info" or "warn",status=="ok" and label.." ok" or status)
    return status,value
end

function M.check(path,current)
    if pending then return info("Restart KOReader first.") end
    log("info","Checking from "..current)
    require("ui/network/manager"):runWhenConnected(function()
        local trap=require("ui/trapper")
        trap:wrap(function()
            local status,release=run(function()
                local s,json=get(api.."/latest",false)
                if s~="ok" then return s end
                local ok,r=pcall(dependency("json").decode,json)
                if not ok or type(r)~="table" then fail("GitHub metadata","invalid JSON") end
                return M.selectRelease(r,current)
            end,"Checking GitHub Releases…")
            if status=="cancel" then return end
            if status~="ok" then return info(status) end
            local start=1
            while start<=#release.notes do
                local after=start+550
                while release.notes:sub(after,after):find("[\128-\191]") do after=after+1 end
                if not trap:confirm(release.notes:sub(start,after-1),"Cancel","Continue") then return end
                start=after
            end
            if not trap:confirm("Download and install ShuffleLock "..release.name..
                "? A backup will be kept. Restart required.","Cancel","Install") then return end
            local result,bytes=run(function()
                if release.checksum then
                    local _,line=get(release.checksum,true)
                    local expected=line:match("^(%x+)%s+%*?ShuffleLock%.zip%s*$")
                    if not expected or expected:lower()~=release.hash then
                        return "Conflicting SHA-256 checksums. No files changed."
                    end
                end
                local s,data=get(release.url,true)
                if s~="ok" then return s end
                if #data~=release.size then
                    return "Size verification failed. Expected "..release.size..", received "..#data
                end
                if sha256(data)~=release.hash then
                    return "SHA-256 verification failed. No files changed."
                end
                return "ok",data
            end,"Downloading and verifying…")
            if result=="cancel" then return end
            if result~="ok" then return info("Download failed: "..result) end
            apply(path,bytes,release.name)
        end)
    end)
end

function M.rollback(path)
    if not Install.latest(path) then return info("No backup found.") end
    UI:show(require("ui/widget/confirmbox"):new{
        text="Restore the previous plugin and restart KOReader?",
        ok_text="Restore",ok_callback=function() apply(path) end})
end

M.sha256=sha256
function M.connection(host)
    loadCrypto()
    return connection(dependency("ssl.https"),host)
end
return M
