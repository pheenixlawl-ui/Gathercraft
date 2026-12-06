-- (0.2.8-linie5, Sven's play test of linie4: ADDON_ACTION_BLOCKED 'Button:SetPassThroughButtons()' when the world map
-- opens - QuestDataProvider:AddQuest -> AcquirePin ran tainted by Gathercraft) A tracer of taint for the test mock.
--   In the game every value Gathercraft's code writes - and every value Blizzard's code writes while Gathercraft's code
--   is on the stack (a Blizzard method we call) - is tainted. Blizzard's own code that later reads such a value from
--   its own tables runs tainted from then on, and a protected call after it is blocked. hooksecurefunc is the one safe
--   way in: its replacement of the method is made by the game itself, our hook runs after the original, and the
--   caller's state comes back after it.
--   Here: a watched table (the map, its canvas, the manager of pin levels and each of its definitions, the pools and
--   their pins) keeps its fields in a store of its own; every write to it is looked at. A write is tainted when a
--   function of the addon (a file under the addon's folder, not tools/) is on the stack - unless it is the mock's
--   hooksecurefunc putting its hook in. Fields of the mock's engine ("__level", "__shown": the game keeps them in C,
--   not in Lua tables) are not looked at.
--   T.Start(root): from now on; T.Watch(t, label); T.Stop(): every table back as it was, the tainted writes.
local T = {}
local watched, root, secure, writes, seen = {}, nil, 0, {}, {}
local function Norm(s) return (s or ""):gsub("\\", "/"):lower() end
-- the first function of the addon on the stack (file:line), or nil
local function AddonFrame()
    local i = 3
    while true do
        local info = debug.getinfo(i, "Sl")
        if not info then return nil end
        local src = info.source or ""
        if src:sub(1, 1) == "@" then
            local p = Norm(src:sub(2))
            if p:sub(1, #root) == root and not p:find("/tools/", #root, true) then
                return p:sub(#root + 1) .. ":" .. tostring(info.currentline)
            end
        end
        i = i + 1
    end
end
local function Record(label, k, v)
    if secure > 0 then return end
    if type(k) == "string" and k:sub(1, 2) == "__" then return end
    local where = AddonFrame()
    if not where then return end
    local key = label .. "." .. tostring(k) .. " @ " .. where
    if seen[key] then return end
    seen[key] = true
    writes[#writes + 1] = { label = label, key = tostring(k), where = where, kind = type(v) }
end
function T.Start(r)
    root = Norm(r)
    if root:sub(-1) ~= "/" then root = root .. "/" end
    writes, seen, secure = {}, {}, 0
    -- (the mock's hooksecurefunc: the game makes its replacement itself - not a write of ours)
    local hs = hooksecurefunc
    T.hs = hs
    hooksecurefunc = function(...)
        secure = secure + 1
        local ok, err = pcall(hs, ...)
        secure = secure - 1
        if not ok then error(err, 2) end
    end
end
function T.Watch(t, label)
    if type(t) ~= "table" or watched[t] then return t end
    local store = {}
    for k, v in pairs(t) do store[k] = v end
    for k in pairs(store) do rawset(t, k, nil) end
    local old = getmetatable(t)
    local oldIndex = old and old.__index
    local mt = {}
    if old then for k, v in pairs(old) do mt[k] = v end end
    mt.__index = function(s, k)
        local v = store[k]
        if v ~= nil then return v end
        if type(oldIndex) == "function" then return oldIndex(s, k) end
        if type(oldIndex) == "table" then return oldIndex[k] end
        return nil
    end
    mt.__newindex = function(_, k, v)
        Record(label, k, v)
        store[k] = v
    end
    watched[t] = { store = store, old = old }
    setmetatable(t, mt)
    return t
end
-- a table Blizzard goes over with pairs (the definitions, the pools): only its new keys looked at, its fields stay raw
function T.WatchNew(t, label)
    if type(t) ~= "table" or watched[t] then return t end
    local old = getmetatable(t)
    local mt = {}
    if old then for k, v in pairs(old) do mt[k] = v end end
    mt.__newindex = function(s, k, v)
        Record(label, k, v)
        rawset(s, k, v)
    end
    watched[t] = { store = {}, old = old }
    setmetatable(t, mt)
    return t
end
function T.Watched(t) return watched[t] ~= nil end
-- every watched table as it was (its fields raw again), the tainted writes
function T.Stop()
    for t, w in pairs(watched) do
        setmetatable(t, w.old)
        for k, v in pairs(w.store) do rawset(t, k, v) end
    end
    watched = {}
    if T.hs then hooksecurefunc, T.hs = T.hs, nil end
    return writes
end
function T.Say(list)
    local out = {}
    for _, w in ipairs(list) do out[#out + 1] = ("%s.%s (%s) by %s"):format(w.label, w.key, w.kind, w.where) end
    return table.concat(out, "; ")
end
return T
