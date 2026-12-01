local _, ns = ...
local W = ns.WaysSync
local floor = math.floor
local function clean(text)
    return (text:gsub("[ ']", ""):gsub("[A-Z]", function(c)
        return string.char(c:byte()+32)
    end))
end
-- (0.2.5 a6, S4a-3) The code is worked out for every P and W that comes: the XOR of two bytes by a table of the
-- XOR of two half bytes (before: bit by bit, eight rounds a byte - the dearest part of a message in a flood).
local xor4 = {}
for a = 0, 15 do
    for b = 0, 15 do
        local x, bit, p, q = 0, 1, a, b
        for _ = 1, 4 do
            if p % 2 ~= q % 2 then x = x + bit end
            p, q, bit = floor(p / 2), floor(q / 2), bit * 2
        end
        xor4[a * 16 + b] = x
    end
end

-- (0.2.6 syncfix, the live test of 0.2.6-m3: every W heard "invalid", no sender code) The own realm, for a sender whose
-- name has none (the game leaves it out for the own realm): the realm of the player's full name, as W.SelfID takes it
-- for the own code, else the client's normalized realm. The client of the live test gave none by
-- GetNormalizedRealmName, while the player's full name had it - so every sender without a realm had no code.
local function OwnRealm()
    if UnitFullName then
        local _, realm = UnitFullName("player")
        if not ns.AnySecret("ways player realm", realm) and type(realm) == "string" and realm ~= "" then return realm end
    end
    local realm = GetNormalizedRealmName and GetNormalizedRealmName()
    if not ns.AnySecret("ways realm", realm) and type(realm) == "string" and realm ~= "" then return realm end
end
function W.SenderID(sender, localRealm)
    if ns.AnySecret("ways identity", sender, localRealm) or type(sender) ~= "string" then return end
    local name, realm = sender:match("^([^-]*)%-(.*)$")
    if not name then name = sender end
    -- (no realm in the name, or an empty one: the realm given, else the own)
    if realm == nil or realm == "" then
        realm = localRealm
        if realm == nil then realm = OwnRealm() end
    end
    if ns.AnySecret("ways realm", realm) or type(realm) ~= "string" then return end
    name, realm = clean(name), clean(realm)
    if name == "" or realm == "" then return end
    local bytes = name .. "-" .. realm
    local lo, hi = 0x9dc5, 0x811c
    for i=1,#bytes do
        -- (the byte XORed into the lowest byte of the hash)
        local byte = bytes:byte(i)
        local low = lo%256
        local b4, l4 = byte%16, low%16
        lo = lo - low + xor4[(low-l4)+(byte-b4)/16]*16 + xor4[l4*16+b4]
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
