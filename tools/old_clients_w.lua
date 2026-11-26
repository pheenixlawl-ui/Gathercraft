-- tools/old_clients_w.lua <this tree> <client> [quick]
-- (0.2.5 S4a-2, F4.3 §5, F4.4 §4) Codex' probe "alte Clients vertragen W" as a fixed regression test.
--
-- <client> is the folder of a Gathercraft to test as the receiver: an export of v0.2.2 (b1d0ac7), of 0.2.3
-- (14eef34) or this tree. It is loaded with its own mock (its tools/smoke_test.lua as HARNESS_ONLY, a fresh
-- profile each time), logged in and in the public channel. Every message goes as CHAT_MSG_ADDON with the
-- distribution CHANNEL through its registered event handler - also under GathercraftW, which the game would
-- not even hand to a client that did not register it (the worst case: delivered all the same).
--
--   1. The 39-plus-1 probe: in one second 39 node messages (two reports of the probe's spot by two players,
--      37 of other spots), then the third report by a third player. In the W variants the third player sends
--      one valid W (made by this tree's WaysWire.lua) right before it.
--        - only the 40 node messages:          the spot imported at once, nothing lost in the node budget;
--        - the W under GathercraftW (S4a-2):   the same - green;
--        - the W under Gathercraft (counter-probe): on 0.2.2 and 0.2.3 the third report is lost - red, as
--          Codex found (on this tree the W ends at the prefix: imported at once).
--   2. 30 minutes: 1, 3 and 12 senders, each with 3 W a minute (seconds 0, 20 and 40) under GathercraftW, and
--      90 node messages (one spot a minute, three reporters): every one of the 30 spots imported, nothing
--      waiting, no message lost in the node budget, nobody blocked, no Lua error, no other node.
--   ("quick": part 2 with 5 minutes instead of 30.)
--
-- Prints one line per case and "old clients W: ok" or "old clients W: FAILED"; nothing is written.
local ROOT, CLIENT, QUICK = arg[1], arg[2], arg[3] == "quick"
local write, flush = io.write, function() io.stdout:flush() end -- (the mock takes print for its log)
assert(ROOT and CLIENT, "usage: old_clients_w.lua <this tree> <client> [quick]")

local function Load(root)
    GathercraftDB, WoWFFarmDB = nil, nil
    HARNESS_ONLY = true
    local keepArg = arg
    arg = { root }
    local h = dofile(root .. "/tools/smoke_test.lua")
    arg = keepArg
    HARNESS_ONLY = nil
    assert(type(h) == "table" and h.ns and h.fire, "no mock in " .. root)
    assert(#h.errors == 0, "loading " .. root .. ": " .. table.concat(h.errors, "; "))
    return h
end

-- the W texts, made by this tree's WaysWire.lua: the single step of the concept and a full message
local function Ways()
    local h = Load(ROOT)
    local ns = h.ns
    ns.PathsGrid = function() return 512, 32 end
    local function key(x, y, d) return (y * 1024 + x) * 9 + d end
    local function pack(cost, falls, day, count) return ((falls * 1024 + cost) * 256 + (count or 2)) * 16384 + day end
    local e = {}
    for x = 0, 239 do e[key(x, 2, 5)] = pack(100, 0, 20000) end
    local list = assert(ns.WaysSync.Encode(1434, e), "no W made")
    local long = list[1]
    assert(type(long) == "string" and long:byte(1) == 87, "the W is not a W")
    local single = "WAAWaAoFAg"
    local _, _, n = ns.WaysSync.Decode(single)
    assert(n == 1, "the concept's single W does not decode")
    return { single, long }
end

-- Sync's own statistics of the client (a local in Sync.lua: found as an upvalue of what reads it)
local function Stats(ns)
    if ns.SyncStatsRef then return ns.SyncStatsRef end
    local fn = ns.SyncSummary
    for i = 1, 60 do
        local name, v = debug.getupvalue(fn, i)
        if not name then break end
        if name == "stats" and type(v) == "table" and v.dropped then return v end
    end
    error("Sync's statistics not found")
end

local function Client()
    local h = Load(CLIENT)
    h.fire("ADDON_LOADED", "Gathercraft")
    h.fire("PLAYER_LOGIN")
    h.fire("PLAYER_ENTERING_WORLD")
    h.advance(15) -- (in the public channel 8 s after the login)
    local ns = h.ns
    assert(ns.db and ns.db.sync and ns.db.sync.enabled and ns.db.sync.public, "Sync or the public channel off")
    local function msg(prefix, text, who)
        h.fire("CHAT_MSG_ADDON", prefix, text, "CHANNEL", who, nil, nil, nil, "GathercraftSync")
    end
    return h, ns, msg, Stats(ns)
end

local failed = false
local function Say(ok, text)
    write(("%s %s\n"):format(ok and "  ok  " or "  FAIL", text))
    flush()
    if not ok then failed = true end
end

local W = Ways()

-- 1. the 39-plus-1 probe
local function Probe(prefix, wText)
    local h, ns, msg, stats = Client()
    h.advance(1.5) -- (a new receive window)
    local map, id = 2531, "o992531"
    local entry = ("N:%d;%s,h,5000,5000,2447"):format(map, id)
    msg("Gathercraft", entry, "ProbeA-Forever")
    msg("Gathercraft", entry, "ProbeB-Forever")
    for i = 1, 37 do
        msg("Gathercraft", ("N:%d;o99%d%02d,h,%d,1000,2447"):format(map + 1, map, i, 500 + i * 250), "Filler" .. i .. "-Forever")
    end
    local dropped = stats.dropped
    if prefix then msg(prefix, wText, "ProbeC-Forever") end
    msg("Gathercraft", entry, "ProbeC-Forever")
    local imported = ns.FindNode(map, id, 0.5, 0.5, 1) ~= nil
    local blocked = next(ns.db.sync.blocked or {}) ~= nil
    -- (a client with S4a-2 lets a misaddressed W end at the prefix: there the counter-probe imports at once)
    return imported, stats.dropped - dropped, blocked, ns.WaysSend ~= nil and ns.WaysSend.Misaddressed ~= nil
end
local imported, lost, _, newClient = Probe(nil)
Say(imported and lost == 0, ("only the 40 node messages: imported %s, %d lost in the node budget"):format(tostring(imported), lost))
for i, wText in ipairs(W) do
    local what = i == 1 and "the single W" or ("a full W (%d bytes)"):format(#wText)
    local imp, l, b = Probe("GathercraftW", wText)
    Say(imp and l == 0 and not b, ("%s under GathercraftW before the third report: imported %s, %d lost, blocked %s"):format(what, tostring(imp), l, tostring(b)))
    imp, l, b = Probe("Gathercraft", wText)
    if newClient then
        Say(imp and l == 0 and not b, ("counter-probe, %s under Gathercraft: imported %s, %d lost (a client with S4a-2: it ends at the prefix)"):format(what, tostring(imp), l))
    else
        Say(not imp and l == 1, ("counter-probe, %s under Gathercraft: imported %s, %d lost (red, as Codex found)"):format(what, tostring(imp), l))
    end
end

-- 2. 30 minutes with 1, 3 and 12 senders of W under GathercraftW, and 90 node messages
local MINUTES = QUICK and 5 or 30
for _, senders in ipairs({ 1, 3, 12 }) do
    local h, ns, msg, stats = Client()
    local dropped, ways, nodesBefore = stats.dropped, 0, 0
    for _, list in pairs(ns.db.nodes or {}) do nodesBefore = nodesBefore + #list end
    local base = 2600
    for minute = 0, MINUTES - 1 do
        for second = 0, 59 do
            if second % 20 == 0 then
                for s = 1, senders do
                    msg("GathercraftW", W[(minute + s) % 2 + 1], "Wsender" .. s .. "-Forever")
                    ways = ways + 1
                end
            end
            if second == 10 or second == 30 or second == 50 then
                local who = ({ [10] = "Rep1-Forever", [30] = "Rep2-Forever", [50] = "Rep3-Forever" })[second]
                msg("Gathercraft", ("N:%d;o99%d,h,%d,%d,2447"):format(base, 2600 + minute, 1000 + minute * 250, 3000), who)
            end
            h.advance(1)
        end
    end
    local found = 0
    for minute = 0, MINUTES - 1 do
        if ns.FindNode(base, "o99" .. (2600 + minute), (1000 + minute * 250) / 10000, 0.3, 1) then found = found + 1 end
    end
    local nodesAfter = 0
    for _, list in pairs(ns.db.nodes or {}) do nodesAfter = nodesAfter + #list end
    local pending = 0
    for _, list in pairs(ns.db.sync.pending or {}) do pending = pending + #list end
    local blocked = next(ns.db.sync.blocked or {}) ~= nil
    Say(found == MINUTES and nodesAfter - nodesBefore == MINUTES and pending == 0 and stats.dropped == dropped and not blocked and #h.errors == 0,
        ("%d min, %d W senders (%d W), %d N: %d of %d spots, %d new nodes, %d waiting, %d lost, blocked %s, %d Lua errors"):format(
            MINUTES, senders, ways, MINUTES * 3, found, MINUTES, nodesAfter - nodesBefore, pending, stats.dropped - dropped, tostring(blocked), #h.errors))
end

write(("old clients W (%s): %s\n"):format(CLIENT, failed and "FAILED" or "ok"))
flush()
if failed then error("old clients W: FAILED", 0) end
