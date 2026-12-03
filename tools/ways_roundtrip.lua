-- Ways (0.2.6-teilen1, "Schlaues Teilen"): the round trip with two instances - a sender's mini WoW and, after it, a
-- receiver's - with the real addon code inside the mini WoW of tools/smoke_test.lua: the sender's work frame and
-- Sync.lua's own send tick put the W into the channel; every W that went is handed to the receiver's real handler
-- (CHAT_MSG_ADDON, from GathercraftSync, as another character's), at the sender's pace and on the sender's days.
--
-- Usage:
--   luajit tools/ways_roundtrip.lua <Gathercraft folder> [saved=<SavedVariables/Gathercraft.lua>] [every=3]
--                                   [days=8] [receiver=empty|one] [passes=drop|keep]
--     saved     a copy of saved data: its paths and the days its zones were sent up to are the sender's (read only;
--               it never belongs into the repository). Without it: three made-up zones.
--     every     every n-th due piece of the sender is confirmed in its own store by two other characters (0: none);
--               every tenth of those as "only fallen" - where the own piece was walked, it tells the others more
--     days      the days the sender is given at the most (4,800 steps a day)
--     receiver  empty: the receiver knows nothing; one: it holds one other character's report of every piece -
--               the sender's message is the second voice there
--     passes    keep: the passes open in the saved data are kept (passes of a build before have no phases)
--     rday      the receiver's limit of steps a day per sender (6,000; 3000: a receiver of a build before this one -
--               what goes over its day is dropped there as "over a sender's limit", message by message)
--
-- What it says: the messages and steps of first and second phases, day by day; whether any message of a second
-- phase went while work of a first phase was left that day; whether every due piece went exactly once and the
-- pieces put back went in a second phase; and what the receiver made of it - taken in, dropped by reason, and
-- whether every piece is stored there under the sender's code.
local ROOT = arg[1]
assert(ROOT, "usage: ways_roundtrip.lua <Gathercraft folder> [saved=...] [every=3] [days=8] [receiver=empty|one] [passes=drop|keep]")
local opts = { saved = "", every = 3, days = 8, receiver = "empty", passes = "drop", rday = 0 }
for i = 2, #arg do
    local k, v = arg[i]:match("^(%w+)=(.*)$")
    if k and opts[k] ~= nil then opts[k] = tonumber(v) or v end
end
local out = io.write
local floor = math.floor

-- the saved data, read in a table of its own (nothing of it becomes a global)
local saved
if opts.saved ~= "" then
    local chunk = assert(loadfile(opts.saved))
    local box = {}
    setfenv(chunk, box)
    chunk()
    saved = assert(box.GathercraftDB, "no GathercraftDB in the saved data")
    assert(type(saved.paths) == "table" and type(saved.paths.zones) == "table", "no paths in the saved data")
end

-- A fresh mini WoW: logged in as `name`, Sync on, in the public Sync channel, Share and Use on, the first notice
-- long ago
local function World(name)
    GathercraftDB, WoWFFarmDB = nil, nil
    HARNESS_ONLY = true
    arg = { ROOT }
    local H = dofile(ROOT .. "/tools/smoke_test.lua")
    local ns = H.ns
    GetChannelName = function(n) if n == "GathercraftSync" then return 7, n end return 0 end
    UnitFullName = function(u) if u == "player" then return name, "Forever" end end
    UnitName = function(u) if u == "player" then return name end end
    H.fire("ADDON_LOADED", "Gathercraft")
    H.fire("PLAYER_LOGIN")
    H.fire("PLAYER_ENTERING_WORLD")
    H.advance(5)
    local db = ns.db
    db.sync.enabled, db.sync.public = true, true
    db.waysShareOff, db.waysUseOff, db.waysCollector, db.waysForeign = nil, nil, nil, nil
    db.waysPass, db.waysShared, db.waysDay = nil, nil, nil
    -- the zones' sizes: the terrain data's where it has the zone (the mock knows only a few zones)
    local HBD = LibStub("HereBeDragons-2.0")
    local size = HBD.GetZoneSize
    HBD.GetZoneSize = function(self, map)
        local z = GathercraftTerrainData and GathercraftTerrainData.zones and GathercraftTerrainData.zones[map]
        if z and z.yw then return z.yw, z.yh end
        if map >= 9001 and map <= 9003 then return 5000, 3333 end
        if size then return size(self, map) end
        return 0, 0
    end
    local who = ns.PlayerKey()
    db.waysShareNotices = { [who] = time() - 100000 }
    local T = { H = H, ns = ns, db = db, W = ns.WaysSync, S = ns.WaysSend, R = ns.WaysReceive, said = {} }
    ns.Print = function(t) T.said[#T.said + 1] = tostring(t) end
    T.today = ns.PathsToday()
    ns.PathsToday = function() return T.today end
    function T.Frames(seconds)
        for _ = 1, floor(seconds * 60 + 0.5) do
            H.advance(1 / 60)
            T.S.Frame()
        end
    end
    T.Frames(310) -- (five minutes after the login nothing is sent)
    return T
end

---------------------------------------------------------------- the sender
local function Pack(count, cost, falls, day) return ((falls * 1024 + cost) * 256 + count) * 16384 + day end
local function Key(x, y, d) return (y * 1024 + x) * 9 + d end
local A = World("Test Player")
local S, R, W = A.S, A.R, A.W
do
    local zones = {}
    if saved then
        for zone, z in pairs(saved.paths.zones) do
            if type(z) == "table" and type(z.e) == "table" then
                local n = 0
                for _ in pairs(z.e) do n = n + 1 end
                zones[zone] = { n = n, e = z.e }
            end
        end
    else
        for zi = 1, 3 do
            local e, n = {}, 0
            for y = 10, 10 + 3 * zi do
                for x = 10, 209 do
                    e[Key(x, y, 5)] = Pack(2, (x % 7 == 0) and 300 or 100, (x % 11 == 0) and 2 or 0, 100 + (x + y) % 3)
                    n = n + 1
                end
            end
            zones[9000 + zi] = { n = n, e = e }
        end
    end
    local total, last = 0, 0
    for _, z in pairs(zones) do
        total = total + z.n
        for _, v in pairs(z.e) do
            local day = v % 16384
            if day > last then last = day end
        end
    end
    A.db.paths = { off = true, hinted = true, zones = zones, total = total }
    A.ns.PathsCount()
    A.today = last + 1
    if saved and type(saved.waysShared) == "table" then
        A.db.waysShared = {}
        for zone, mark in pairs(saved.waysShared) do A.db.waysShared[zone] = mark end
    end
    if saved and opts.passes == "keep" and type(saved.waysPass) == "table" then A.db.waysPass = saved.waysPass end
end
-- what is due at the sender: its key list per zone, ascending; every n-th confirmed by two others in its store
local due, dueN, expectLater, laterN, better = {}, 0, {}, 0, 0
do
    local marks = A.db.waysShared or {}
    for zone, z in pairs(A.db.paths.zones) do
        local w, h = A.ns.PathsGrid(zone)
        if w then
            local list = {}
            for k, v in pairs(z.e) do
                local day = v % 16384
                if W.InGrid(k, w, h) and day > (marks[zone] or -1) and day <= A.today - 1 then list[#list + 1] = k end
            end
            table.sort(list)
            due[zone] = list
            dueN = dueN + #list
        end
    end
    local c = 0
    if opts.every > 0 then
        for zone, list in pairs(due) do
            for i, k in ipairs(list) do
                if i % opts.every == 0 then
                    c = c + 1
                    local v = A.db.paths.zones[zone].e[k]
                    local fields = floor(v / 16384)
                    local count, cost, falls = fields % 256, floor(fields / 256) % 1024, floor(fields / 262144) % 256
                    local normal = not (falls >= 1 and falls == count)
                    local theirs = normal
                    if c % 10 == 0 then theirs = false end -- (they only fell there)
                    R.Put(zone, k, 11, cost, theirs, A.today)
                    R.Put(zone, k, 22, cost, theirs, A.today)
                    if normal and not theirs then
                        better = better + 1
                    else
                        expectLater[zone * 16777216 + k] = true
                        laterN = laterN + 1
                    end
                end
            end
        end
    end
end
local guard = 0
while not (R.Usable() and not R.Job()) do
    guard = guard + 1
    assert(guard < 100000, "the sender's foreign store is never looked through")
    A.Frames(0.1)
end
out(("sender: %d zones with due pieces, %d pieces due; confirmed here by two others: %d put back for the second phase expected, %d with better information of its own (first phase)\n")
    :format((function() local n = 0 for _ in pairs(due) do n = n + 1 end return n end)(), dueN, laterN, better))

-- every W that goes: its text, when, on which day, of which phase
local sent = {}
C_ChatInfo.SendAddonMessage = function(prefix, text)
    if prefix == S.PREFIX and text:sub(1, 1) == "W" then
        local later = false
        for i = 1, #S.queue do
            if S.queue[i].text == text then later = S.queue[i].later == true end
        end
        sent[#sent + 1] = { text = text, t = GetTime(), day = A.today, later = later }
    end
    return 0
end
local perDay, order = {}, 0
for day = 1, opts.days do
    local before, quiet = #sent, 0
    local firstLeft = false
    while true do
        local n = #sent
        A.Frames(10)
        if #sent == n then quiet = quiet + 10 else quiet = 0 end
        if S.Why(GetTime()) == "day" or quiet >= 200 then break end
    end
    local d = { first = 0, second = 0, firstSteps = 0, secondSteps = 0 }
    local seenLater = false
    for i = before + 1, #sent do
        local m = sent[i]
        local zone, rows, count = W.Decode(m.text)
        m.zone, m.rows, m.count = zone, rows, count
        if m.later then
            d.second, d.secondSteps, seenLater = d.second + 1, d.secondSteps + count, true
        else
            d.first, d.firstSteps = d.first + 1, d.firstSteps + count
            if seenLater then order = order + 1 end
        end
    end
    perDay[day] = d
    out(("  day %d: %d messages of first phases (%d steps), %d of second phases (%d steps); the day's account %d of %d; put back and waiting: %d\n")
        :format(day, d.first, d.firstSteps, d.second, d.secondSteps, S.DaySteps(A.today), S.LIMITS.daySteps, S.LaterAll()))
    local open = 0
    for _ in pairs(A.db.waysPass or {}) do open = open + 1 end
    if #sent == before and open == 0 then break end
    A.today = A.today + 1
end
-- every due piece once; the pieces put back in a second phase, the others in a first
local seen, twice, missing, wrongPhase, laterSent = {}, 0, 0, 0, 0
for _, m in ipairs(sent) do
    for k in pairs(m.rows) do
        local id = m.zone * 16777216 + k
        if seen[id] then twice = twice + 1 end
        seen[id] = true
        if m.later then laterSent = laterSent + 1 end
        if (expectLater[id] == true) ~= m.later then wrongPhase = wrongPhase + 1 end
    end
end
for zone, list in pairs(due) do
    for _, k in ipairs(list) do
        if not seen[zone * 16777216 + k] then missing = missing + 1 end
    end
end
local steps = 0
for _, m in ipairs(sent) do steps = steps + m.count end
-- ((0.2.6-teilen2) the messages' sizes, and the most steps the sender put into any 60 s and into any 60 s plus the
-- message that followed them - what a receiver's 60 s can hold when that message comes a little early)
do
    local most, big, win, winNext = 0, 0, 0, 0
    for i, m in ipairs(sent) do
        if m.count > most then most = m.count end
        if m.count > 160 then big = big + 1 end
        local sum, j = 0, i
        while j <= #sent and sent[j].t - m.t < 60 do
            sum = sum + sent[j].count
            j = j + 1
        end
        if sum > win then win = sum end
        if sent[j] and sent[j].day == m.day and sum + sent[j].count > winNext then winNext = sum + sent[j].count end
    end
    out(("sender, the messages: the largest %d steps, %d of %d over 160 steps; the most steps in 60 s: %d; in 60 s and the message after them: %d\n")
        :format(most, big, #sent, win, winNext))
end
out(("sender, all days: %d messages, %d steps; due pieces not sent: %d; sent twice: %d; in the wrong phase: %d (pieces put back and sent in a second phase: %d of %d); a first phase's message after a second phase's on the same day: %d\n")
    :format(#sent, steps, missing, twice, wrongPhase, laterSent, laterN, order))
A.said = {}
S.Status()
for _, line in ipairs(A.said) do
    if line:find("Ways sent today", 1, true) or line:find("Of them", 1, true) or line:find("Open passes", 1, true) then out("  sender /gcr ways: " .. line .. "\n") end
end

---------------------------------------------------------------- the receiver
local senderName = "Test Player-Forever"
local B = World("Other Player")
local S2, R2, W2 = B.S, B.R, B.W
local senderID = assert(W2.SenderID(senderName), "the receiver has no code for the sender")
if opts.rday > 0 then R2.LIMITS.daySteps = opts.rday end
if opts.receiver == "one" then
    for zone, list in pairs(due) do
        for _, k in ipairs(list) do R2.Put(zone, k, 33, 100, true, A.today) end
    end
end
local function Settle()
    local guard2 = 0
    B.Frames(0.05) -- (what came is in line: the work frame looks at it)
    while not (R2.Usable() and not R2.Job() and R2.Waiting() == 0 and S2.Queued() == 0) do
        guard2 = guard2 + 1
        assert(guard2 < 100000, "the receiver never rests")
        B.Frames(0.1)
    end
end
B.today = sent[1] and sent[1].day or B.today
Settle()
local before2 = R2.Total()
local fitBefore = 0
local lastT
local afterFirst -- the receiver's pieces of the sender when the last first-phase message of the first day is in
for i, m in ipairs(sent) do
    if m.day ~= B.today then
        B.today = m.day
        Settle()
    end
    if lastT then
        local gap = m.t - lastT
        if gap > 120 then gap = 120 end
        -- (the receiver's clock exactly as far on as the sender's was: its minute is measured by when a W comes)
        if gap > 0 then B.H.advance(gap) end
    end
    lastT = m.t
    B.H.fire("CHAT_MSG_ADDON", S2.PREFIX, m.text, "CHANNEL", senderName, nil, nil, 7, "GathercraftSync")
    Settle()
end
local got, notThere, fit = 0, 0, 0
for zone, list in pairs(due) do
    for _, k in ipairs(list) do
        local r = R2.Read(zone, k)
        local has = false
        for _, id in ipairs(r and r.ids or {}) do
            if id == senderID then has = true end
        end
        if has then got = got + 1 elseif seen[zone * 16777216 + k] then notThere = notThere + 1 end
        if R2.Fit(zone, k) then fit = fit + 1 end
    end
end
out(("receiver (%s before): %d messages taken in (%d steps); pieces stored under the sender's code: %d of %d sent; sent but not stored: %d; usable for the net there (two voices): %d\n")
    :format(opts.receiver == "one" and "one other voice for every piece" or "empty", R2.stats.taken, R2.stats.steps, got, steps, notThere, fit))
B.said = {}
R2.Status()
for _, line in ipairs(B.said) do
    if line:find("dropped", 1, true) or line:find("taken in", 1, true) then out("  receiver /gcr ways: " .. line .. "\n") end
end
local okAll = missing == 0 and twice == 0 and wrongPhase == 0 and order == 0 and (opts.rday > 0 or (notThere == 0 and R2.stats.taken == #sent))
out(okAll and "RESULT: ok\n" or "RESULT: NOT ok\n")
