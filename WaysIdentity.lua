local _, ns = ...
local W = ns.WaysSync
local floor = math.floor
local function clean(text)
    return (text:gsub("[ ']", ""):gsub("[A-Z]", function(c)
        return string.char(c:byte()+32)
    end))
end

function W.SenderID(sender, localRealm)
    if ns.AnySecret("ways identity", sender, localRealm) or type(sender) ~= "string" then return end
    local name, realm = sender:match("^([^-]*)%-(.*)$")
    if not name then
        name = sender
        realm = localRealm
        if realm == nil and GetNormalizedRealmName then realm = GetNormalizedRealmName() end
    end
    if ns.AnySecret("ways realm", realm) or type(realm) ~= "string" then return end
    name, realm = clean(name), clean(realm)
    if name == "" or realm == "" then return end
    local bytes = name .. "-" .. realm
    local lo, hi = 0x9dc5, 0x811c
    for i=1,#bytes do
        local byte, mask = bytes:byte(i), 1
        for _=1,8 do
            if byte%2 == 1 then
                lo = lo + (floor(lo/mask)%2 == 0 and mask or -mask)
            end
            byte, mask = floor(byte/2), mask*2
        end
        -- FNV prime 0x01000193, exact in two 16-bit limbs.
        local product = lo*403
        hi, lo = (hi*403+lo*256+floor(product/65536))%65536, product%65536
    end
    return hi%256*65536+lo
end

-- (0.2.5 a6, S4a-3) The own code is asked for in every frame (W.State) and with every message that comes: it is
-- worked out anew only when the name or the realm the game gives is another one.
local ownName, ownRealm, ownID
function W.SelfID()
    if not UnitFullName then return end
    local name,realm = UnitFullName("player")
    if ns.AnySecret("ways player",name,realm) or type(name) ~= "string" or name == "" then return end
    if not realm or realm == "" then
        realm = GetNormalizedRealmName and GetNormalizedRealmName()
    end
    if ns.AnySecret("ways player realm",realm) or type(realm) ~= "string" or realm == "" then return end
    if name ~= ownName or realm ~= ownRealm then
        ownName, ownRealm, ownID = name, realm, W.SenderID(name,realm)
    end
    return ownID
end
