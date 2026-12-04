-- tools/ways_downgrade_test.lua <this tree> <client> [pieces=45000]
-- (0.2.8-geteilt1, Sven 04.12.2026) The shared ways' store over 30,000 pieces - this build keeps up to 60,000 - read by
-- an older build (<client>: an export of 0.2.7, 61a1f70, or of 0.2.6, 0bb8c5b) and back by this one. The store's
-- layout is the same in both (ns.db.waysForeign); only the limit of all and the order of pushing out differ.
--   1. This tree, its own mini WoW (its tools/smoke_test.lua as HARNESS_ONLY): a store of `pieces` pieces in 8 zones,
--      every third with two codes, put in by the receiver itself (R.Put; the limit set high for it), looked through.
--   2. The store written as the game writes saved data (a Lua table as text) and read the way the game reads it,
--      into the client's mini WoW before its ADDON_LOADED. The client logs in, looks the store through, then takes in
--      three messages of 240 new pieces each (made by this tree's encoder) through its real handler and work frame.
--      Wanted: no Lua error; every piece read; above its own limit of all each new piece pushes out one of one code
--      (the store stays at `pieces`), no piece with two codes goes; /gcr ways says its lines.
--   3. The client's store read back by this tree: no Lua error, every piece read, three more messages taken in.
-- Prints one line per check and "downgrade: ok" or "downgrade: FAILED"; nothing is written outside the mini WoWs.
local ROOT, CLIENT = arg[1], arg[2]
local PIECES = 45000
for i = 3, #arg do
    local v = arg[i]:match("^pieces=(%d+)$")
    if v then PIECES = tonumber(v) end
end
assert(ROOT and CLIENT, "usage: ways_downgrade_test.lua <this tree> <client> [pieces=45000]")
local write, flush = io.write, function() io.stdout:flush() end -- (the mock takes print for its log)
local floor = math.floor

local failed = false
local function Say(ok, text)
    write(("%s %s\n"):format(ok and "  ok  " or "  FAIL", text))
    flush()
    if not ok then failed = true end
end

-- the saved data as the game writes it: keys in order, numbers whole
local function Serialize(v, out, indent)
    out = out or {}
    indent = indent or ""
    if type(v) == "table" then
        local keys = {}
        for k in pairs(v) do keys[#keys + 1] = k end
        table.sort(keys, function(a, b)
            if type(a) ~= type(b) then return type(a) < type(b) end
            return a < b
        end)
        out[#out + 1] = "{\n"
        for _, k in ipairs(keys) do
            out[#out + 1] = indent .. "\t[" .. (type(k) == "string" and ("%q"):format(k) or ("%.17g"):format(k)) .. "] = "
            Serialize(v[k], out, indent .. "\t")
            out[#out + 1] = ",\n"
        end
        out[#out + 1] = indent .. "}"
    elseif type(v) == "string" then
        out[#out + 1] = ("%q"):format(v)
    elseif type(v) == "number" then
        out[#out + 1] = ("%.17g"):format(v)
    else
        out[#out + 1] = tostring(v)
    end
    return out
end
local function Read(text)
    local chunk = assert(loadstring("GathercraftDB = " .. text, "saved data"))
    local box = {}
    setfenv(chunk, box)
    chunk()
    return box.GathercraftDB
end

-- A mini WoW of `root`, logged in with the saved data `saved` (nil: none) - Sync on, in the public channel, Use on,
-- Share off (it sends nothing)
local function World(root, saved, name)
    GathercraftDB, WoWFFarmDB = nil, nil
    HARNESS_ONLY = true
    local keepArg = arg
    arg = { root }
    local H = dofile(root .. "/tools/smoke_test.lua")
    arg = keepArg
    HARNESS_ONLY = nil
    assert(type(H) == "table" and H.ns and H.fire, "no mock in " .. root)
    assert(#H.errors == 0, "loading " .. root .. ": " .. table.concat(H.errors, "; "))
    if saved then GathercraftDB = saved end
    GetChannelName = function(n) if n == "GathercraftSync" then return 7, n end return 0 end
    UnitFullName = function(u) if u == "player" then return name, "Forever" end end
    UnitName = function(u) if u == "player" then return name end end
    H.fire("ADDON_LOADED", "Gathercraft")
    H.fire("PLAYER_LOGIN")
    H.fire("PLAYER_ENTERING_WORLD")
    H.advance(5)
    local ns = H.ns
    local db = ns.db
    db.sync.enabled, db.sync.public = true, true
    db.waysShareOff, db.waysUseOff, db.waysCollector = true, nil, nil
    db.paths = { off = true, hinted = true, zones = {}, total = 0 }
    ns.PathsGrid = function(id) if id >= 1434 and id <= 1439 then return 512, 64 end end
    local T = { H = H, ns = ns, db = db, W = ns.WaysSync, S = ns.WaysSend, R = ns.WaysReceive, said = {} }
    ns.Print = function(t) T.said[#T.said + 1] = tostring(t) end
    local v = "?"
    for line in io.lines(root .. "/Gathercraft.toc") do v = line:match("^## Version:%s*(.-)%s*$") or v end
    T.version = v
    -- frames of the game: the clock and the ways' work frame (it does the receiver's work)
    function T.Frames(n)
        for _ = 1, n do
            H.advance(1 / 60)
            T.S.Frame()
        end
    end
    -- until the store is looked through and nothing waits (at most `most` frames)
    function T.Settle(most)
        for f = 1, most do
            if T.R.Usable() and T.R.Waiting() == 0 and not T.R.Job() then return f end
            T.Frames(1)
        end
        return nil
    end
    return T
end

local function Count(R)
    local pieces, capable = R.Count()
    return pieces, capable
end

-- 1. this tree: the store
local A = World(ROOT, nil, "Store Maker")
write(("this tree: addon version %s, limit of all %d\n"):format(A.version, A.R.LIMITS.total))
local zones = 8
local per = floor(PIECES / zones)
do
    local R = A.R
    local keepTotal = R.LIMITS.total
    R.LIMITS.total = 200000
    local today = A.ns.PathsToday()
    for z = 0, zones - 1 do
        for i = 0, per - 1 do
            local k = ((floor(i / 200) * 1024) + i % 200) * 9 + 5
            R.Put(1411 + z, k, 900, 100, true, today - i % 7, false)
            if i % 3 == 0 then R.Put(1411 + z, k, 901, 100, true, today - i % 7, false) end
        end
    end
    R.LIMITS.total = keepTotal
end
local made = A.Settle(20000)
local pieces0, capable0 = Count(A.R)
Say(made and pieces0 == per * zones and #A.H.errors == 0, ("this tree made the store: %d pieces, %d of them with two codes, looked through: %s"):format(
    pieces0, capable0, tostring(made ~= nil)))
-- the messages: three rows of 240 new pieces (this tree's encoder), in zones the store has not
local function Messages(T, y0)
    local list = {}
    for m = 1, 3 do
        local e = {}
        for x = 0, 239 do e[((y0 + m) * 1024 + x) * 9 + 5] = ((0 * 1024 + 100) * 256 + 2) * 16384 + 20000 end
        local texts = assert(T.W.Encode(1433 + m, e), "no W made")
        for _, t in ipairs(texts) do list[#list + 1] = t end
    end
    return list
end
local W1 = Messages(A, 0)
local text = table.concat(Serialize({ waysForeign = A.db.waysForeign }))
write(("the saved data: %d bytes\n"):format(#text))

-- 2. the client
local function Send(T, list, who)
    T.H.advance(1.1)
    for i, t in ipairs(list) do
        T.H.fire("CHAT_MSG_ADDON", "GathercraftW", t, "CHANNEL", ("%s%d-Forever"):format(who, i), nil, nil, 7, "GathercraftSync")
        T.Frames(1)
    end
    return T.Settle(20000)
end
local B = World(CLIENT, Read(text), "Old Client")
write(("the client: addon version %s, limit of all %d, R.Confirmed (smart sharing) %s\n"):format(B.version, B.R.LIMITS.total,
    B.R.Confirmed and "there" or "not there"))
local looked = B.Settle(20000)
local p1, c1 = Count(B.R)
Say(looked and p1 == pieces0 and c1 == capable0 and #B.H.errors == 0, ("the client read the store: %d pieces, %d with two codes, looked through: %s, Lua errors %d"):format(
    p1, c1, tostring(looked ~= nil), #B.H.errors))
local done = Send(B, W1, "Down")
local p2, c2 = Count(B.R)
local st = B.R.stats
local over = pieces0 >= B.R.LIMITS.total
Say(done and st.taken == #W1 and st.new == 720 and c2 == capable0 and #B.H.errors == 0
    and (over and (st.evicted == 720 and p2 == pieces0) or (not over and st.evicted == 0 and p2 == pieces0 + 720)),
    ("the client took in %d messages: %d new pieces, %d pushed out, %d not stored; the store %d pieces, %d with two codes (%s its limit)"):format(
        st.taken, st.new, st.evicted, st.full, p2, c2, over and "over" or "under"))
B.said = {}
local ok, err = pcall(B.R.Status)
Say(ok and #B.said >= 3 and #B.H.errors == 0, ("the client's /gcr ways: %s"):format(ok and table.concat(B.said, " / "):sub(1, 300) or tostring(err)))

-- 3. back to this tree
local back = table.concat(Serialize({ waysForeign = B.db.waysForeign }))
local C = World(ROOT, Read(back), "Back Again")
local again = C.Settle(20000)
local p3, c3 = Count(C.R)
Say(again and p3 == p2 and c3 == c2 and #C.H.errors == 0, ("this tree read the client's store back: %d pieces, %d with two codes, Lua errors %d"):format(p3, c3, #C.H.errors))
local W2 = Messages(C, 10)
local done2 = Send(C, W2, "Up")
local p4, c4 = Count(C.R)
local st2 = C.R.stats
local room = C.R.LIMITS.total - p3
local wantNew = 720
local wantOut = room >= wantNew and 0 or wantNew - room
Say(done2 and st2.taken == #W2 and st2.new == wantNew and st2.evicted == wantOut and c4 == c3 and p4 == p3 + wantNew - wantOut and #C.H.errors == 0,
    ("this tree took in %d messages: %d new, %d pushed out; the store %d pieces, %d with two codes"):format(st2.taken, st2.new, st2.evicted, p4, c4))
for _, T in ipairs({ A, B, C }) do
    for _, e in ipairs(T.H.errors) do write("  error: " .. tostring(e):sub(1, 300) .. "\n") end
end
write(failed and "downgrade: FAILED\n" or "downgrade: ok\n")
