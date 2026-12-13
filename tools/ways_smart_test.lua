-- Contracts for "Schlaues Teilen" (0.2.6-teilen1; concept of 01.12.2026: F1 §2-§4, F2, F2.1, F2.2, F2.3, and Codex'
-- checks, rounds 1 to 5): pieces that two other characters have confirmed here are sent after the others, never left
-- out; the day's limits 4,800 (sent) and 6,000 (taken in, per sender).
-- Called by the smoke test with the part to run and the mock's helpers. Everything goes through the sender's own
-- work (S.Work), its take and its result - as the work frame and Sync.lua's coordinator call them.
return function(part, env)
    local ns = env.ns
    local W, S, R = assert(ns.WaysSync), assert(ns.WaysSend), assert(ns.WaysReceive)
    local function key(x, y, d) return (y * 1024 + x) * 9 + d end
    local function pack(cost, falls, day, count) return ((falls * 1024 + cost) * 256 + (count or 2)) * 16384 + day end
    local keep = { grid = ns.PathsGrid, today = ns.PathsToday, db = ns.db, touched = W.WasTouched, state = W.State,
        self = W.SelfID, getTime = GetTime, print = ns.Print, limits = {} }
    for k, v in pairs(R.LIMITS) do keep.limits[k] = v end
    local touched, printed = {}, {}
    local gridOff = {} -- (zones whose size the map does not give now)
    local TODAY = 5000
    local ME, B, C, D = 7001, 11, 22, 33 -- sender codes: the own one and three other characters'
    -- the switches as W.State() says them: Sync, the public channel, Share and Use on
    local state = { send = true, generation = 1, usage = 1, enabled = true, public = true, joined = true, share = true,
        use = true, collector = false, expire = true, useForeign = true, receive = true }
    local clockAt = 0 -- (the frames' time: GetTime; the tests move it)
    -- (the coordinator's time: its takes, and - N1 - the time the sender asks its window's room at, S.now)
    local coord, sendOk = 100000, true
    local function setup(zones, today)
        TODAY = today or TODAY
        local all = {}
        for zone, e in pairs(zones) do
            local n = 0
            for _ in pairs(e) do n = n + 1 end
            all[zone] = { n = n, e = e }
        end
        ns.db = { paths = { zones = all }, sync = { enabled = true, public = true }, waysShareNotices = {} }
        for k in pairs(gridOff) do gridOff[k] = nil end
        -- ((0.2.9-w2) and three end zones: Un'Goro, Eastern Plaguelands, Azshara)
        ns.PathsGrid = function(id) if (id >= 1434 and id <= 1441 or id == 1449 or id == 1423 or id == 1447) and not gridOff[id] then return 512, 64 end end
        ns.PathsToday = function() return TODAY end
        W.WasTouched = function(_, k) return touched[k] == true end
        W.State = function() return state end
        W.SelfID = function() return ME end
        ns.Print = function(t) printed[#printed + 1] = tostring(t) end
        GetTime = function() return keep.getTime() + clockAt end
        S.now = function() return coord end
        state.send, state.use, state.useForeign, state.collector, state.expire = true, true, true, false, true
        state.generation = state.generation + 1
        for k in pairs(touched) do touched[k] = nil end
        R.Reset()
        S.Reset()
    end
    local function restore()
        ns.PathsGrid, ns.PathsToday, ns.db, W.WasTouched, W.State, W.SelfID = keep.grid, keep.today, keep.db, keep.touched, keep.state, keep.self
        GetTime, ns.Print = keep.getTime, keep.print
        S.now = nil
        for k, v in pairs(keep.limits) do R.LIMITS[k] = v end
        R.Reset()
        S.Reset()
        W.State()
    end
    -- the foreign store looked through (R.Usable()), nothing being taken in
    local function look()
        local guard = 0
        while not (R.Usable() and not R.Job() and R.Waiting() == 0) do
            guard = guard + 1
            assert(guard < 100000, "the foreign store is never looked through")
            R.Work(100000)
        end
    end
    -- a piece confirmed here by the characters `ids`
    local function confirm(zone, k, ids, cost, normal, day)
        for _, id in ipairs(ids) do R.Put(zone, k, id, cost or 100, normal ~= false, day or TODAY) end
    end
    -- The sender's work until it rests, then the coordinator's take: the message that went (or was refused), or nil.
    -- Every take is 61 s after the last one unless `at` says the coordinator's time (the window is its own test).
    local function work()
        local idle, guard = 0, 0
        while idle < 3 do
            guard = guard + 1
            assert(guard < 400000, "the sender's work never rests")
            if S.Work(64) == 0 then
                idle = idle + 1
                clockAt = clockAt + 0.02 -- (a new frame)
            else
                idle = 0
            end
        end
    end
    local function take(at)
        coord = at or (coord + 61)
        local text
        for _ = 1, 3 do
            text = S.Take(coord)
            if text then break end
            work()
        end
        if not text then return nil end
        local msg = S.queue[1]
        for i = 1, #S.queue do if S.queue[i].text == text then msg = S.queue[i] end end
        local copy = { text = text, zone = msg.zone, steps = msg.steps, later = msg.later, fromRest = msg.fromRest, keys = {} }
        for i, k in ipairs(msg.keys) do copy.keys[i] = k end
        S.Result(sendOk, coord)
        copy.ok = sendOk
        return copy
    end
    local function pump(at)
        work()
        return take(at)
    end
    local function drain(most)
        local msgs = {}
        while #msgs < (most or 1000) do
            local m = pump()
            if not m then break end
            msgs[#msgs + 1] = m
        end
        return msgs
    end
    local function keysOf(msgs, laterOnly)
        local seen, n = {}, 0
        for _, m in ipairs(msgs) do
            if laterOnly == nil or (m.later == true) == laterOnly then
                for _, k in ipairs(m.keys) do
                    assert(not seen[k], "a key sent twice")
                    seen[k], n = true, n + 1
                end
            end
        end
        return seen, n
    end
    local function passOf(z) return ns.db.waysPass and ns.db.waysPass[z] end
    local function mark(z) return ns.db.waysShared and ns.db.waysShared[z] end
    local function laterN(z) local p = passOf(z) return p and type(p.later) == "table" and #p.later or 0 end
    local function has(list, k) for _, v in ipairs(list or {}) do if v == k then return true end end return false end
    local function run(fn)
        local ok, err = pcall(fn)
        restore()
        if not ok then error(err, 0) end
    end

    -- ((0.2.9-w2) the end zones of these tests (as the sender has them; 0.2.8 had none - the tests' own list then)
    local ENDS = S.END_ZONES or { [1449] = true, [1423] = true, [1447] = true }
    -- ((0.2.9-w2) n pieces of an earlier day in a zone, none confirmed: rows of 500 from row y0 on)
    local function many(n, y0)
        local e = {}
        for i = 0, n - 1 do e[key(i % 500, y0 + math.floor(i / 500), 5)] = pack(100, 0, TODAY - 5) end
        return e
    end
    local function zonesOf(msgs)
        local t = {}
        for i, m in ipairs(msgs) do t[i] = m.zone end
        return t
    end
    local function stepsBy(msgs)
        local ends, others = 0, 0
        for _, m in ipairs(msgs) do
            if m.ok then
                if ENDS[m.zone] then ends = ends + m.steps else others = others + m.steps end
            end
        end
        return ends, others
    end

    if part == "ends" then
        -- (0.2.9-w2) Sven's case: a player with many pieces in start zones and a few in end zones shares on his first
        -- day the end zones' pieces first - all of them before the first piece of another zone. Three end zones, four
        -- others: the end zones hold two of the three places while the others wait; the third end zone gets a place
        -- when one of the two closes, still before the others' pass is worked.
        run(function()
            setup({ [1434] = many(600, 0), [1435] = many(600, 0), [1436] = many(600, 0), [1437] = many(600, 0),
                [1449] = many(100, 10), [1423] = many(100, 10), [1447] = many(100, 10) }, TODAY)
            look()
            work()
            local ends, others = 0, 0
            for zone, pass in pairs(ns.db.waysPass or {}) do
                if not pass.resting then
                    if ENDS[zone] then ends = ends + 1 else others = others + 1 end
                end
            end
            assert(ends == 2 and others == 1, ("two places for end zones, one for another zone while the others wait: %d end, %d other"):format(ends, others))
            local msgs = drain(40)
            local lastEnd, firstOther = 0, nil
            for i, m in ipairs(msgs) do
                if ENDS[m.zone] then lastEnd = i elseif not firstOther then firstOther = i end
            end
            local e, o = stepsBy(msgs)
            assert(e == 300, ("all 300 pieces of the end zones went: %d"):format(e))
            assert(firstOther and lastEnd < firstOther, ("the end zones' pieces before any other's: the last end zone's message %d, the first other's %s (%s)")
                :format(lastEnd, tostring(firstOther), table.concat(zonesOf(msgs), " ")))
            assert(o > 0, "the others go on after the end zones")
        end)
    elseif part == "share" or part == "starve" or part == "places" or part == "endure" or part == "random" or part == "noends" or part == "noends-dump" then
        -- (0.2.9-a4, Codex' check of a3: M1-M3) The other zones' turn and the places, over days.
        -- A new day as a login: the sender and the reader begin anew with what is saved.
        local function nextDay()
            TODAY = TODAY + 1
            S.Reset()
            R.Reset()
            look()
        end
        -- the pieces of a message that went are ridden again today: due again tomorrow
        local function ridden(m)
            local e = ns.db.paths.zones[m.zone].e
            for _, k in ipairs(m.keys) do e[k] = pack(100, 0, TODAY) end
        end
        -- The places: never all three with end zones while another zone waits for one - a pass of it rests (and its
        -- zone has a size), or it has no pass and may have pieces due.
        local function places(tag)
            local ends, others, waits = 0, 0, nil
            for zone, pass in pairs(ns.db.waysPass or {}) do
                if not pass.resting then
                    if ENDS[zone] then ends = ends + 1 else others = others + 1 end
                elseif not pass.nogrid and not ENDS[zone] then
                    waits = zone
                end
            end
            for zone in pairs(ns.db.paths.zones) do
                if not ENDS[zone] and not passOf(zone) and not (mark(zone) and mark(zone) >= TODAY - 1) then waits = zone end
            end
            assert(not (ends >= 3 and waits), ("%s: the end zones hold all three places while zone %s waits for one"):format(tag, tostring(waits)))
            return ends, others
        end
        -- the longest row of messages of end zones, and of other zones
        local function rows(msgs)
            local e, o, eMax, oMax = 0, 0, 0, 0
            for _, m in ipairs(msgs) do
                if ENDS[m.zone] then e, o = e + 1, 0 else e, o = 0, o + 1 end
                if e > eMax then eMax = e end
                if o > oMax then oMax = o end
            end
            return eMax, oMax
        end

        if part == "share" then
            -- The others' share: end zones with more pieces than two days (12,000), another zone with 4,000, all in
            -- their first phase. Of four messages one is the other zone's - from the first day's first messages on,
            -- over the day's end, and on a day whose limit is never reached.
            run(function()
                setup({ [1449] = many(6000, 0), [1423] = many(6000, 0), [1434] = many(4000, 0) }, TODAY)
                look()
                local all = {}
                for day = 1, 2 do
                    local msgs = drain(100)
                    local e, o = stepsBy(msgs)
                    local text = ("day %d: %d end, %d other (%s)"):format(day, e, o, table.concat(zonesOf(msgs), " "))
                    assert(e + o > 4800 - S.MSG_STEPS and e + o <= 4800, "the day's 4,800 steps went - " .. text)
                    assert(o >= 960 and o <= 1440, "about a quarter of the day's steps is the other zone's - " .. text)
                    assert(ENDS[msgs[1].zone] or day > 1, "the first day begins with an end zone - " .. text)
                    for _, m in ipairs(msgs) do all[#all + 1] = m end
                    TODAY = TODAY + 1
                    look() -- (a new day: the store is looked through anew, as the frame's receiver turn does)
                end
                local eMax, oMax = rows(all)
                assert(eMax == 3 and oMax == 1, ("three messages of end zones, then one of another zone, over both days: rows of %d and %d (%s)")
                    :format(eMax, oMax, table.concat(zonesOf(all), " ")))
            end)
            -- a day of few messages (the limit far away): the same turn
            run(function()
                setup({ [1449] = many(6000, 0), [1434] = many(4000, 0) }, TODAY)
                look()
                local msgs = drain(8)
                local t = table.concat(zonesOf(msgs), " ")
                assert(t == "1449 1449 1449 1434 1449 1449 1449 1434", "eight messages, far from the day's limit: " .. t)
            end)
            -- The phases are as before (Codex' M3): a first phase goes before a second one, whatever the zone - 300
            -- pieces nobody confirmed in another zone before 200 confirmed ones in an end zone.
            run(function()
                local e1449 = many(200, 0)
                setup({ [1434] = many(300, 0), [1449] = e1449 }, TODAY)
                for k in pairs(e1449) do confirm(1449, k, { B, C }, 100, true, TODAY - 5) end
                look()
                local msgs = drain(20)
                local lastOther, firstEnd
                for i, m in ipairs(msgs) do
                    if ENDS[m.zone] then firstEnd = firstEnd or i else lastOther = i end
                end
                local e, o = stepsBy(msgs)
                assert(e == 200 and o == 300 and lastOther < firstEnd, ("first phases before second ones: %d end, %d other (%s)"):format(e, o, table.concat(zonesOf(msgs), " ")))
            end)
        elseif part == "starve" then
            -- Codex' M1, first case: 30 pieces in an end zone, ridden again every day; 20 in another zone. One message a
            -- day goes. (a3: the other zone's first message on day 61, when more than one message went; 0.2.8: day 2.)
            run(function()
                local e1423 = many(30, 0)
                setup({ [1423] = e1423, [1434] = many(20, 0) }, TODAY)
                look()
                local first, e, o, days = nil, 0, 0, {}
                for day = 1, 60 do
                    local m = pump()
                    if m then
                        if ENDS[m.zone] then e = e + m.steps else o, first = o + m.steps, first or day end
                        days[#days + 1] = m.zone
                    end
                    work() -- (the sender works on: the next message is made ahead)
                    for k in pairs(e1423) do e1423[k] = pack(100, 0, TODAY) end
                    nextDay()
                end
                assert(first and first <= 2 and o == 20, ("one message a day for 60 days: the other zone's 20 pieces went on day %s (2 at the latest): %d end, %d other (%s)")
                    :format(tostring(first), e, o, table.concat(days, " ", 1, math.min(#days, 8))))
                assert(e >= 30 * 55, ("the end zone goes on every other day: %d"):format(e))
            end)
            -- Codex' M1, second case: 4,000 pieces in an end zone, 1,000 of them ridden again every day in turn; 100 in
            -- another zone; three messages a day. (a3: 42,956 / 0 after 60 days; 0.2.8: the 100 on the first day.)
            run(function()
                local e1449, list = many(4000, 0), {}
                for i = 0, 3999 do list[i + 1] = key(i % 500, math.floor(i / 500), 5) end
                setup({ [1449] = e1449, [1434] = many(100, 0) }, TODAY)
                look()
                local first, e, o = nil, 0, 0
                for day = 1, 60 do
                    for _ = 1, 3 do
                        local m = pump()
                        if m then
                            if ENDS[m.zone] then e = e + m.steps else o, first = o + m.steps, first or day end
                        end
                    end
                    work()
                    local from = ((day - 1) % 4) * 1000
                    for i = from + 1, from + 1000 do e1449[list[i]] = pack(100, 0, TODAY) end
                    nextDay()
                end
                assert(first and first <= 2 and o == 100, ("three messages a day for 60 days: the other zone's 100 pieces went on day %s (2 at the latest): %d end, %d other")
                    :format(tostring(first), e, o))
                assert(e > 35000, ("the end zone has nearly all the messages: %d"):format(e))
            end)
        elseif part == "places" then
            -- Codex' M2: three end zones with 6,000 pieces each, another zone with 200 pieces that two others confirmed
            -- (its pass is in its second phase at once). After every message, and after every login, over three
            -- days: the end zones never hold all three places while the other zone waits for one.
            run(function()
                local e1434 = many(200, 0)
                setup({ [1423] = many(6000, 0), [1447] = many(6000, 0), [1449] = many(6000, 0), [1434] = e1434 }, TODAY)
                for k in pairs(e1434) do confirm(1434, k, { B, C }, 100, true, TODAY - 5) end
                look()
                for day = 1, 3 do
                    work()
                    places(("day %d, after the login"):format(day))
                    local n, booked = 0, 0
                    while true do
                        local m = pump()
                        if not m then break end
                        n, booked = n + 1, booked + m.steps
                        places(("day %d, after message %d (%d steps booked)"):format(day, n, booked))
                    end
                    assert(booked > 4800 - S.MSG_STEPS, ("day %d: the day's steps went (%d)"):format(day, booked))
                    local p = passOf(1434)
                    assert(p and not p.resting, ("day %d: the other zone holds its place at the day's end"):format(day))
                    nextDay()
                end
            end)
            -- Passes brought along (Codex' M3, "already in 0.2.8"): three end zones in their first phase hold all the
            -- places - no other zone had pieces. Then another zone has 1,500 pieces due: with the next login one end
            -- zone's pass rests, the other zone has a place and the day's first message; the pass that rests keeps
            -- its cursor and comes back when the other zone is done.
            run(function()
                setup({ [1423] = many(6000, 0), [1447] = many(6000, 0), [1449] = many(6000, 0) }, TODAY)
                look()
                local msgs = drain(3)
                assert(#msgs == 3, "test setup: three messages on the first day")
                work()
                local ends = places("day 1")
                assert(ends == 3, ("test setup: the three end zones hold all places: %d"):format(ends))
                ns.db.paths.zones[1434] = { n = 1500, e = many(1500, 0) }
                nextDay()
                work()
                local e2, o2 = places("day 2, after the login")
                assert(e2 == 2 and o2 == 1, ("day 2: two places for end zones, one for the other zone: %d and %d"):format(e2, o2))
                local rests
                for zone, pass in pairs(ns.db.waysPass) do
                    if pass.resting then rests = zone end
                end
                assert(rests and ENDS[rests] and passOf(rests).phase ~= 2 and passOf(rests).cut == TODAY - 1,
                    "day 2: one end zone's pass rests, kept as it was (its first phase, its day)")
                local first = pump()
                assert(first and first.zone == 1434, ("day 2: the first message is the other zone's: %s"):format(tostring(first and first.zone)))
                places("day 2, after the first message")
                local day2 = drain(100)
                for i = 1, #day2 do places("day 2, message " .. (i + 1)) end
                -- the other zone done: the pass that rested comes back
                local guard = 0
                while passOf(1434) do
                    guard = guard + 1
                    assert(guard < 6, "the other zone's 1,500 pieces never went")
                    nextDay()
                    drain(100)
                end
                work()
                assert(passOf(rests) and not passOf(rests).resting, "the end zone's pass that rested has its place again when the other zone is done")
            end)
        elseif part == "endure" then
            -- 62 days: two end zones (3,000 pieces each) and three other zones (150 each); every piece that went is
            -- ridden again the same day, so every zone has pieces due every day; six messages a day go (1,440 steps
            -- at the most - a3's turn near the day's limit never came). Every other zone sends again and again: none
            -- waits longer than six days, and the end zones keep most of the messages.
            run(function()
                local others = { 1434, 1435, 1436 }
                setup({ [1449] = many(3000, 0), [1423] = many(3000, 0), [1434] = many(150, 0), [1435] = many(150, 0), [1436] = many(150, 0) }, TODAY)
                look()
                local DAYS = 62
                local last, gap, count, steps = {}, {}, {}, {}
                for _, z in ipairs(others) do last[z], gap[z], count[z], steps[z] = 0, 0, 0, 0 end
                local nEnd, nOther, all = 0, 0, {}
                for day = 1, DAYS do
                    local sent = {}
                    for _ = 1, 6 do
                        local m = pump()
                        if m then
                            sent[#sent + 1], all[#all + 1] = m, m
                            if ENDS[m.zone] then
                                nEnd = nEnd + 1
                            else
                                nOther = nOther + 1
                                if day - last[m.zone] > gap[m.zone] then gap[m.zone] = day - last[m.zone] end
                                last[m.zone], count[m.zone], steps[m.zone] = day, count[m.zone] + 1, steps[m.zone] + m.steps
                            end
                            places(("day %d"):format(day))
                        end
                    end
                    work()
                    for _, m in ipairs(sent) do ridden(m) end
                    nextDay()
                end
                local t = {}
                for _, z in ipairs(others) do
                    if DAYS + 1 - last[z] > gap[z] then gap[z] = DAYS + 1 - last[z] end
                    t[#t + 1] = ("%d: %d messages, %d steps, longest wait %d days"):format(z, count[z], steps[z], gap[z])
                end
                local text = ("%d days, %d messages of end zones, %d of others; %s"):format(DAYS, nEnd, nOther, table.concat(t, "; "))
                if env.note then env.note("MEASURE smart endure: " .. text) end
                for _, z in ipairs(others) do
                    assert(count[z] >= 20 and gap[z] <= 6, "every other zone sends again and again - " .. text)
                end
                assert(nEnd + nOther == DAYS * 6, "six messages went every day - " .. text)
                assert(nOther * 4 >= nEnd + nOther and nEnd >= nOther * 2, "one message in four at the least is another zone's, most are the end zones' - " .. text)
                local eMax = rows(all)
                assert(eMax <= 3, ("never more than three messages of end zones in a row: %d - "):format(eMax) .. text)
            end)
        elseif part == "random" then
            -- Random runs with fixed seeds, 30 days each: one to three end zones and one to four other zones, 100 to
            -- 2,000 pieces each; in every second run the pieces of some zones are confirmed by two others (second
            -- phases); one to eight messages a day; the pieces that went are ridden again. After every message and
            -- every login the places hold. Without second phases every zone has pieces due every morning: then no
            -- two days in a row go by without a message of another zone, and none with four messages or more.
            local endList, otherList = { 1449, 1423, 1447 }, { 1434, 1435, 1436, 1437 }
            local runs, worst = 0, 0
            for seed = 1, 24 do
                run(function()
                    local state = seed * 7919
                    local function rnd(n) state = (state * 1103515245 + 12345) % 2147483648 return math.floor(state / 65536) % n + 1 end
                    local zones, mixed, confirmed = {}, seed % 2 == 0, {}
                    for i = 1, rnd(3) do zones[endList[i]] = many(rnd(20) * 100, 0) end
                    for i = 1, rnd(4) do zones[otherList[i]] = many(rnd(20) * 100, 0) end
                    setup(zones, TODAY)
                    if mixed then
                        for zone, e in pairs(zones) do
                            if rnd(3) == 1 then
                                confirmed[zone] = true
                                for k in pairs(e) do confirm(zone, k, { B, C }, 100, true, TODAY - 5) end
                            end
                        end
                    end
                    look()
                    local dry = 0
                    for day = 1, 30 do
                        work()
                        places(("seed %d, day %d, after the login"):format(seed, day))
                        local sent, nOther = {}, 0
                        for _ = 1, rnd(8) do
                            local m = pump()
                            if m then
                                sent[#sent + 1] = m
                                if not ENDS[m.zone] then nOther = nOther + 1 end
                                places(("seed %d, day %d, message %d"):format(seed, day, #sent))
                            end
                        end
                        if not mixed then
                            local text = ("seed %d, day %d (%s)"):format(seed, day, table.concat(zonesOf(sent), " "))
                            assert(#sent > 0, "no message went - " .. text)
                            assert(nOther > 0 or #sent < 4, "four messages or more, none of another zone - " .. text)
                            dry = nOther > 0 and 0 or dry + 1
                            if dry > worst then worst = dry end
                            assert(dry < 2, "two days in a row without a message of another zone - " .. text)
                        end
                        work()
                        for _, m in ipairs(sent) do ridden(m) end
                        nextDay()
                    end
                    runs = runs + 1
                end)
            end
            if env.note then env.note(("MEASURE smart random: %d runs of 30 days, at the most %d day(s) in a row without a message of another zone"):format(runs, worst)) end
        else
            -- (0.2.9-w2) Without pieces in end zones everything is as before: the same messages in the same order, with
            -- the end zones' list and without it (as 0.2.8 had none); on a day of more than 3,600 steps too.
            -- (0.2.9-a4) ... and over three more days of five messages each, the pieces that went ridden again; with a
            -- count of end zones' messages left over in the day's account from an earlier day as well ("noends-dump":
            -- the same text as an error, to compare it with the one an export of 0.2.8 gives).
            local function day(left)
                setup({ [1434] = many(1500, 0), [1435] = many(1500, 0), [1436] = many(1500, 0), [1437] = many(900, 0) }, TODAY)
                if left then ns.db.waysDay = { day = TODAY - 1, steps = 480, ends = 5, endsDay = TODAY - 1 } end
                look()
                local msgs, last = {}, drain(100)
                for _, m in ipairs(last) do msgs[#msgs + 1] = m end
                for _ = 1, 3 do
                    for _, m in ipairs(last) do ridden(m) end
                    nextDay()
                    last = drain(5)
                    for _, m in ipairs(last) do msgs[#msgs + 1] = m end
                    work()
                end
                local t = {}
                for i, m in ipairs(msgs) do t[i] = m.zone .. ":" .. m.steps .. ":" .. (m.keys[1] or 0) end
                return table.concat(t, " ")
            end
            local now, before, left
            run(function() now = day() end)
            if part == "noends-dump" then error("NOENDS " .. now, 0) end
            run(function() left = day(true) end)
            local saved = {}
            local list = S.END_ZONES or {} -- (0.2.8: none)
            for k, v in pairs(list) do saved[k] = v list[k] = nil end
            local ok, err = pcall(function() run(function() before = day() end) end)
            for k, v in pairs(saved) do list[k] = v end
            if not ok then error(err, 0) end
            assert(now == before and #now > 0, "without end zones the messages differ from 0.2.8's order:\n" .. now .. "\n" .. before)
            assert(left == now, "without end zones a count left over from an earlier day changes the messages:\n" .. left .. "\n" .. now)
        end
    elseif part == "tiers" then
        -- F2 §1, F2.2 P2/P3, F2.3 P2: which due pieces go first (step 1), which wait for the second phase (step 2).
        -- One zone, one piece a case; what the first phase sends says the step.
        local function case(name, own, foreign, expect, opts)
            opts = opts or {}
            local k = key(10, 2, 5)
            local e = { [k] = own, [key(200, 2, 5)] = pack(100, 0, TODAY - 5) } -- (a second piece: the pass has work in any case)
            setup({ [1434] = e }, TODAY)
            if opts.before then opts.before(k) end
            for _, f in ipairs(foreign) do R.Put(f.zone or 1434, f.key or k, f.id, f.cost or 100, f.normal ~= false, f.day or TODAY) end
            look()
            if opts.after then opts.after(k) end
            local first = pump()
            assert(first and not first.later, name .. ": test setup: a message of the first phase")
            local inFirst = has(first.keys, k)
            assert(inFirst == (expect == 1), ("%s: the piece is step %d - %s"):format(name, expect, inFirst and "but it went in the first phase" or "but it was put back"))
            if expect == 2 then
                assert(passOf(1434) and has(passOf(1434).later, k) and not mark(1434), name .. ": put back - kept in the pass's list, the zone not closed")
                local second = pump()
                assert(second and second.later and has(second.keys, k), name .. ": the piece put back goes in the second phase - it is never left out")
            end
            drain()
            assert(mark(1434) == TODAY - 1 and passOf(1434) == nil, name .. ": the zone closes after both phases")
        end
        run(function()
            local normal, fall = pack(100, 0, TODAY - 5), pack(100, 2, TODAY - 5)
            case("no code", normal, {}, 1)
            case("one code", normal, { { id = B } }, 1)
            case("two codes, nothing better", normal, { { id = B }, { id = C } }, 2)
            case("three codes (the two smallest kept)", normal, { { id = B }, { id = C }, { id = D } }, 2)
            -- (i) the own piece normal, the others' only a fall (Codex round 1 M2)
            case("own normal, theirs only a fall", normal, { { id = B, normal = false }, { id = C, normal = false } }, 1)
            -- (Codex round 4 R4-M1, F2.3 P2) ... also with the own cost lower: theirs "fall, 300", own "normal, 100"
            case("own normal 100, theirs only a fall 300", normal, { { id = B, normal = false, cost = 300 }, { id = C, normal = false, cost = 300 } }, 1)
            -- (control) theirs normal 300, own normal 100: a lower own cost alone gives no turn before the others
            case("own normal 100, theirs normal 300", normal, { { id = B, cost = 300 }, { id = C, cost = 300 } }, 2)
            -- (ii) the own cost step higher at the same walking (Codex round 2 R2-M3)
            case("own normal 300, theirs normal 100", pack(300, 0, TODAY - 5), { { id = B }, { id = C } }, 1)
            -- the same step of the wire (100 and 120 are both step 0): no turn before the others
            case("own 120, theirs 100: the same step", pack(120, 0, TODAY - 5), { { id = B }, { id = C } }, 2)
            -- the own piece only a fall, theirs normal: nothing the receiver would learn
            case("own only a fall, theirs normal", fall, { { id = B }, { id = C } }, 2)
            case("own only a fall, theirs only a fall", fall, { { id = B, normal = false }, { id = C, normal = false } }, 2)
            -- the other direction of the same square, another square, another zone: not this piece
            case("the other direction confirmed", normal, { { id = B, key = key(10, 2, 3) }, { id = C, key = key(10, 2, 3) } }, 1)
            case("another zone confirmed", normal, { { id = B, zone = 1435 }, { id = C, zone = 1435 } }, 1)
            -- the same character twice is one code; the own code never counts
            case("one character twice", normal, { { id = B }, { id = B } }, 1)
            case("the own code and one other", normal, { { id = ME }, { id = B } }, 1)
            -- 90 days old: still a confirmation; 91: none (Codex rounds 1, 4, 5)
            case("confirmed 90 days ago", normal, { { id = B, day = TODAY - 90 }, { id = C, day = TODAY - 90 } }, 2)
            case("confirmed 91 days ago", normal, { { id = B, day = TODAY - 91 }, { id = C, day = TODAY - 91 } }, 1)
            -- (F2.2 P3) Use off: nothing counts, whatever the store holds - with the collector on (it goes on taking
            -- in) and with both off (the store stays as it is: Codex round 1 M3, round 2 R2-M4)
            case("Use off, the collector on, the store full", normal, { { id = B }, { id = C } }, 1, { after = function()
                state.use, state.useForeign, state.collector = false, false, true
                ns.db.waysUseOff, ns.db.waysCollector = true, true
            end })
            case("Use off, the collector off, the store kept", normal, { { id = B }, { id = C } }, 1, { after = function()
                state.use, state.useForeign, state.collector, state.expire = false, false, false, false
                ns.db.waysUseOff = true
                assert(R.Read(1434, key(10, 2, 5)) and #R.Read(1434, key(10, 2, 5)).ids == 2, "test setup: the store keeps its pieces with the switches off")
            end })
        end)

    elseif part == "phases" then
        run(function()
            -- 1. A zone of 40 due pieces, every second one confirmed here by two others. The first phase sends the 20
            -- others; the 20 confirmed ones are kept in the pass (later, ascending), the phase is saved, the zone is
            -- not closed. The second phase sends exactly those 20; then the mark.
            local e, conf, free = {}, {}, {}
            for x = 0, 39 do
                local k = key(x, 2, 5)
                e[k] = pack(100, 0, TODAY - 5)
                if x % 2 == 0 then conf[#conf + 1] = k else free[#free + 1] = k end
            end
            setup({ [1434] = e }, TODAY)
            for _, k in ipairs(conf) do confirm(1434, k, { B, C }) end
            look()
            local m1 = pump()
            assert(m1 and not m1.later and m1.steps == 20, ("the first phase: one message of the 20 pieces not confirmed, not %s"):format(m1 and m1.steps or "none"))
            for _, k in ipairs(free) do assert(has(m1.keys, k), "a piece not confirmed is missing in the first phase") end
            local p = passOf(1434)
            assert(p and laterN(1434) == 20 and not mark(1434), "the confirmed pieces are kept in the pass, the zone is open")
            for i = 2, 20 do assert(p.later[i - 1] < p.later[i], "later is not ascending") end
            assert(ns.db.waysDay.steps == 20, "only what was sent is booked: " .. tostring(ns.db.waysDay.steps))
            -- (the phase is in the saved data: a new session goes on in the second phase, with the same list)
            work()
            assert(p.phase == 2, "the first phase over: phase 2 saved in the pass, not " .. tostring(p.phase))
            S.Reset()
            R.Reset()
            local m2 = pump()
            assert(m2 and m2.later and m2.steps == 20, "the second phase: the 20 pieces put back, after a new session")
            for _, k in ipairs(conf) do assert(has(m2.keys, k), "a piece put back is missing in the second phase") end
            work()
            assert(mark(1434) == TODAY - 1 and passOf(1434) == nil and ns.db.waysDay.steps == 40, "the mark only after the second phase; 40 steps booked")
            assert(pump() == nil, "something more went")

            -- 2. a zone of confirmed pieces only: the first phase sends nothing and books nothing, the zone stays
            -- open; the second phase sends all of them, then the mark (never closed with pieces left out)
            e = {}
            for x = 0, 9 do e[key(x, 2, 5)] = pack(100, 0, TODAY - 5) end
            setup({ [1434] = e }, TODAY)
            for k in pairs(e) do confirm(1434, k, { B, C }) end
            look()
            work()
            assert(passOf(1434) and passOf(1434).phase == 2 and laterN(1434) == 10 and not mark(1434) and ns.db.waysDay == nil,
                "a zone of confirmed pieces only: nothing sent, nothing booked, not closed")
            local m = pump()
            assert(m and m.later and m.steps == 10, "... and all of them go in the second phase")
            work()
            assert(mark(1434) == TODAY - 1, "... then the mark")

            -- 3. the step is taken when the message is put together; a piece put back stays put back and is sent in
            -- the second phase whatever became of its confirmation (F2.1 M1: no new look in the second phase)
            e = {}
            for x = 0, 5 do e[key(x, 2, 5)] = pack(100, 0, TODAY - 5) end
            setup({ [1434] = e }, TODAY)
            confirm(1434, key(0, 2, 5), { B, C })
            confirm(1434, key(1, 2, 5), { B, C })
            look()
            m = pump()
            assert(m and m.steps == 4 and laterN(1434) == 2, "test setup: four sent, two put back")
            R.Clear() -- (their confirmations are gone)
            look()
            m = pump()
            assert(m and m.later and m.steps == 2 and has(m.keys, key(0, 2, 5)) and has(m.keys, key(1, 2, 5)), "put back, the confirmation gone: sent in the second phase all the same")
            work()
            assert(mark(1434) == TODAY - 1, "the zone closed")
            -- ... and a piece sent in the first phase is not sent again when it is confirmed afterwards
            e = {}
            for x = 0, 5 do e[key(x, 2, 5)] = pack(100, 0, TODAY - 5) end
            setup({ [1434] = e }, TODAY)
            confirm(1434, key(0, 2, 5), { B, C })
            look()
            m = pump()
            assert(m and m.steps == 5, "test setup: five sent")
            for x = 1, 5 do confirm(1434, key(x, 2, 5), { B, C }) end
            look()
            local rest = drain()
            local _, n = keysOf(rest)
            assert(n == 1 and rest[1].later and has(rest[1].keys, key(0, 2, 5)), ("only the piece put back goes in the second phase, not %d"):format(n))

            -- 4. a piece of later that is gone leaves the list; one touched in this session waits in it (as rest's)
            e = {}
            for x = 0, 3 do e[key(x, 2, 5)] = pack(100, 0, TODAY - 5) end
            setup({ [1434] = e }, TODAY)
            for k in pairs(e) do confirm(1434, k, { B, C }) end
            look()
            work()
            assert(laterN(1434) == 4, "test setup: four put back")
            ns.db.paths.zones[1434].e[key(0, 2, 5)] = nil
            ns.db.paths.zones[1434].n = 3
            touched[key(1, 2, 5)] = true
            m = pump()
            assert(m and m.later and m.steps == 2 and not has(m.keys, key(0, 2, 5)) and not has(m.keys, key(1, 2, 5)), "the piece gone and the piece touched are not sent")
            work()
            p = passOf(1434)
            assert(p and #p.later == 1 and p.later[1] == key(1, 2, 5) and not mark(1434), "the touched piece waits in the list, the one gone left it; the zone stays open")
            touched[key(1, 2, 5)] = nil
            S.Reset()
            m = pump()
            assert(m and m.later and m.steps == 1, "a new session: the piece that waited goes")
            work()
            assert(mark(1434) == TODAY - 1, "the zone closed")
        end)

    elseif part == "restart" then
        run(function()
            -- (Codex round 2 R2-M1, round 3) Three due pieces A < B < C, all confirmed by two others at the change of
            -- phase. Two histories with the same cursor, the same rest and ahead: in I, B and C went in the first
            -- phase and A was put back; in II, A and C went and B was put back. After a new session the second phase
            -- sends A in I and B in II - what it sends is in the saved list, not in the store's state of now.
            local kA, kB, kC = key(1, 2, 5), key(2, 2, 5), key(3, 2, 5)
            for _, put in ipairs({ kA, kB }) do
                local e = { [kA] = pack(100, 0, TODAY - 5), [kB] = pack(100, 0, TODAY - 5), [kC] = pack(100, 0, TODAY - 5) }
                setup({ [1434] = e }, TODAY)
                confirm(1434, put, { B, C })
                look()
                local m = pump()
                assert(m and m.steps == 2 and not has(m.keys, put), "test setup: the two pieces not confirmed went")
                work()
                -- (now all three are confirmed: the store alone no longer says which one is still to send)
                for _, k in ipairs({ kA, kB, kC }) do confirm(1434, k, { B, C }) end
                local p = passOf(1434)
                assert(p.cursor == kC and #p.rest == 0 and p.ahead == nil and p.phase == 2, "test setup: the same saved state but for the list")
                S.Reset()
                R.Reset()
                look()
                -- a send that fails keeps the key in the list (and books nothing)
                sendOk = false
                m = pump()
                sendOk = true
                assert(m and m.later and m.steps == 1 and m.keys[1] == put and laterN(1434) == 1 and ns.db.waysDay.steps == 2, "a failed send: the key stays in the list")
                clockAt = clockAt + 700 -- (after the pause for a failed send)
                coord = coord + 700
                m = pump()
                assert(m and m.later and m.steps == 1 and m.keys[1] == put, "after the new session the second phase sends exactly the piece put back")
                work()
                assert(mark(1434) == TODAY - 1 and passOf(1434) == nil and ns.db.waysDay.steps == 3, "the zone closed, three steps booked")
            end

            -- A mixed message that fails (Codex round 1 M4): key 10 must go, key 20 is confirmed, the send of 10
            -- fails. Nothing is lost and nothing counted twice: 10 stays due, 20 stays in the list once.
            local k10, k20, k30 = key(10, 2, 5), key(20, 2, 5), key(30, 2, 5)
            local e = { [k10] = pack(100, 0, TODAY - 5), [k20] = pack(100, 0, TODAY - 5), [k30] = pack(100, 0, TODAY - 5) }
            setup({ [1434] = e }, TODAY)
            confirm(1434, k20, { B, C })
            look()
            sendOk = false
            local m = pump()
            sendOk = true
            assert(m and has(m.keys, k10) and has(m.keys, k30) and not has(m.keys, k20), "test setup: the message of 10 and 30")
            local p = passOf(1434)
            assert(p.cursor < k10 and laterN(1434) == 1 and ns.db.waysDay == nil, "the failed send moved the cursor or booked steps")
            -- (a new session and a new day: looked at again - 20 is in the list already, once)
            S.Reset()
            R.Reset()
            TODAY = TODAY + 1
            look()
            clockAt, coord = clockAt + 700, coord + 700
            local all = drain()
            local seen, n = keysOf(all)
            assert(n == 3 and seen[k10] and seen[k20] and seen[k30], ("every piece once after the failed send, a new session and a new day: %d keys"):format(n))
            assert(ns.db.waysDay.day == TODAY and ns.db.waysDay.steps == 3, "three steps booked on the day they went")
        end)

    elseif part == "limits" then
        run(function()
            -- (F2.1 M1, Codex round 3) later holds 2,000 keys a zone and 10,000 in all. With the list full, one more
            -- confirmed piece is not put back: it goes in the first phase as any other. Nothing is lost.
            assert(S.LATER_ZONE == 2000 and S.LATER_ALL == 10000, "the limits of the list: 2,000 a zone, 10,000 in all")
            local function zone(n, y0)
                local e = {}
                for i = 0, n - 1 do e[key(i % 500, y0 + math.floor(i / 500), 5)] = pack(100, 0, TODAY - 5) end
                return e
            end
            -- 1. 2,002 confirmed pieces in one zone: 2,000 put back, 2 sent in the first phase
            local e = zone(2002, 2)
            setup({ [1434] = e }, TODAY)
            for k in pairs(e) do confirm(1434, k, { B, C }) end
            look()
            local m = pump()
            assert(m and not m.later and m.steps == 2 and laterN(1434) == 2000, ("2,002 confirmed pieces: 2,000 put back, 2 sent at once - not %s sent, %d put back"):format(m and m.steps or "none", laterN(1434)))
            -- ... (Codex round 3) and when that send fails, the piece too many is still due after a new session
            e = zone(2001, 2)
            setup({ [1434] = e }, TODAY)
            for k in pairs(e) do confirm(1434, k, { B, C }) end
            look()
            sendOk = false
            m = pump()
            sendOk = true
            assert(m and m.steps == 1 and laterN(1434) == 2000, "test setup: the one too many, its send failed")
            local over = m.keys[1]
            S.Reset()
            R.Reset()
            look()
            clockAt, coord = clockAt + 700, coord + 700
            m = pump()
            assert(m and has(m.keys, over), "after the failed send and a new session the piece too many is due again")
            -- 2. the limit of all: the list of another pass holds 9,999 keys already (a pass that rests), this zone
            -- has two confirmed pieces - one is put back, the other goes in the first phase
            e = zone(2, 2)
            setup({ [1434] = e }, TODAY)
            for k in pairs(e) do confirm(1434, k, { B, C }) end
            look()
            local big = {}
            for i = 1, 9999 do big[i] = i * 9 + 5 end
            ns.db.waysPass = { [1439] = { cut = TODAY, cursor = 99999999, rest = {}, phase = 2, later = big, resting = true } }
            m = pump()
            assert(m and m.zone == 1434 and not m.later and m.steps == 1 and laterN(1434) == 1, ("9,999 keys put back elsewhere: one more put back, the other sent - %s sent, %d put back"):format(m and m.steps or "none", laterN(1434)))
        end)

    elseif part == "order" then
        run(function()
            -- 1. (F2 §1) the first phase of every zone before the second phase of any: two zones, each with pieces
            -- not confirmed and confirmed ones. All messages of first phases go before the first one of a second.
            local z = {}
            for zone = 1434, 1435 do
                z[zone] = {}
                for x = 0, 9 do z[zone][key(x, 2, 5)] = pack(100, 0, TODAY - 5) end
            end
            setup(z, TODAY)
            for zone = 1434, 1435 do
                for x = 0, 4 do confirm(zone, key(x, 2, 5), { B, C }) end
            end
            look()
            local msgs = drain()
            assert(#msgs == 4, ("four messages - two first phases, two second ones - not %d"):format(#msgs))
            assert(not msgs[1].later and not msgs[2].later and msgs[3].later and msgs[4].later and msgs[1].zone ~= msgs[2].zone,
                "the first phase of both zones before the second phase of either")
            local _, n = keysOf({ msgs[1], msgs[3] })
            assert(mark(1434) == TODAY - 1 and mark(1435) == TODAY - 1, "both zones closed")

            -- 2. (F2.1 M2, Codex round 2 R2-M2 and round 3) Three zones are in their second phase and hold the three
            -- places; a fourth zone has pieces due for a first phase. It gets a place in the next work frame: the
            -- pass of the second phase that waited shortest rests - its phase, cursor and list stay saved - and comes
            -- back when no first phase waits. Also with a message of a second phase made already: it does not go
            -- before the fourth zone's first phase.
            z = {}
            for zone = 1434, 1436 do
                z[zone] = {}
                for x = 0, 4 do z[zone][key(x, 2, 5)] = pack(100, 0, TODAY - 5) end
            end
            setup(z, TODAY)
            for zone = 1434, 1436 do
                for k in pairs(z[zone]) do confirm(zone, k, { B, C }) end
            end
            look()
            work()
            for zone = 1434, 1436 do
                assert(passOf(zone) and passOf(zone).phase == 2 and laterN(zone) == 5, "test setup: three zones in their second phase")
            end
            -- (a message of a second phase is made and waits: no take yet)
            local waiting = S.queue[1]
            assert(waiting and waiting.later, "test setup: a message of a second phase made and waiting")
            -- the fourth zone: ten pieces of yesterday, none confirmed - a new day's batch finds it
            local e4 = {}
            for x = 0, 9 do e4[key(x, 3, 5)] = pack(100, 0, TODAY - 5) end
            ns.db.paths.zones[1437] = { n = 10, e = e4 }
            S.Reset() -- (a new session: the batch begins anew; the passes are the saved ones)
            work()
            local p4 = passOf(1437)
            assert(p4 and not p4.resting, "the fourth zone has no pass: three second phases hold the places")
            local resting, active = 0, 0
            for zone = 1434, 1437 do
                local p = passOf(zone)
                if p and p.resting then resting = resting + 1 elseif p then active = active + 1 end
            end
            assert(resting == 1 and active == 3, ("one pass of a second phase rests, three are active: %d rest, %d active"):format(resting, active))
            local rested
            for zone = 1434, 1436 do if passOf(zone).resting then rested = zone end end
            assert(passOf(rested).phase == 2 and laterN(rested) == 5, "the pass that rests keeps its phase and its list")
            local m = pump()
            assert(m and m.zone == 1437 and not m.later and m.steps == 10, "the fourth zone's first phase goes before any second phase")
            local others = drain()
            local zonesSeen = {}
            for _, o in ipairs(others) do
                assert(o.later, "after the first phase only second phases are left")
                zonesSeen[o.zone] = true
            end
            assert(zonesSeen[1434] and zonesSeen[1435] and zonesSeen[1436], "the pass that rested came back and went")
            for zone = 1434, 1437 do assert(mark(zone) == TODAY - 1 and passOf(zone) == nil, "every zone closed: " .. zone) end
            -- (a pass in its first phase never gives its place: four zones of first phases - three open, the fourth waits)
            z = {}
            for zone = 1434, 1437 do
                z[zone] = {}
                for x = 0, 299 do z[zone][key(x, 2, 5)] = pack(100, 0, TODAY - 5) end
            end
            setup(z, TODAY)
            look()
            work()
            local openN = 0
            for zone = 1434, 1437 do
                local p = passOf(zone)
                if p then
                    openN = openN + 1
                    assert(not p.resting, "a pass of a first phase rests")
                end
            end
            assert(openN == 3, "three passes open at the most: " .. openN)

            -- 3. (F2.2 P1, Codex round 4) A message of a second phase goes only with room to send: it is made (20
            -- steps); the window has two messages and 220 steps - it would fit exactly. Then a first phase's work
            -- comes (12 steps): that message goes first, the one of the second phase waits for the window and is not
            -- thrown away; its keys stay in the list until it is sent.
            local e1 = {}
            for x = 0, 19 do e1[key(x, 2, 5)] = pack(100, 0, TODAY - 5) end
            setup({ [1434] = e1 }, TODAY)
            for k in pairs(e1) do confirm(1434, k, { B, C }) end
            look()
            -- (two messages in the window: 110 steps each, of a zone that closes with them)
            local e0 = {}
            for x = 0, 219 do e0[key(x, 5, 5)] = pack(100, 0, TODAY - 5) end
            ns.db.paths.zones[1436] = { n = 220, e = e0 }
            local keepSteps = S.MSG_STEPS
            local t0 = coord + 1000
            -- (the zone 1436 in two messages: its first phase, 220 pieces not confirmed, the second message 1 s later)
            local a = pump(t0)
            assert(a and a.zone == 1436 and not a.later, "test setup: the first message in the window")
            local used = a.steps
            if used < 220 then
                local b = pump(t0 + 1)
                assert(b and b.zone == 1436 and used + b.steps == 220, "test setup: the second message in the window")
            end
            work()
            local q = S.queue[1]
            assert(q and q.later and q.steps == 20 and q.zone == 1434, "test setup: the message of the second phase is made and waits")
            -- a first phase's work comes: 12 pieces of yesterday in another zone (a new batch finds them)
            local e2 = {}
            for x = 0, 11 do e2[key(x, 3, 5)] = pack(100, 0, TODAY - 5) end
            ns.db.paths.zones[1435] = { n = 12, e = e2 }
            S.run.list = nil -- (as a pass that closes does: the batch looks for zones again)
            for k in pairs(S.run.seen) do S.run.seen[k] = nil end
            local m3 = pump(t0 + 2)
            if a.steps == 220 then
                -- (one message of 220: the window has room for two more messages - the first phase's goes, then
                -- 232 of 240 steps are used: the second phase's 20 do not fit)
                assert(m3 and m3.zone == 1435 and not m3.later and m3.steps == 12, "the first phase's message goes first")
            else
                assert(m3 and m3.zone == 1435 and not m3.later and m3.steps == 12, "the first phase's message goes first")
            end
            assert(pump(t0 + 3) == nil, "the second phase's message went into a window without room")
            assert(laterN(1434) == 20, "its keys stay in the list while it waits")
            local m4 = pump(t0 + 70)
            assert(m4 and m4.later and m4.zone == 1434 and m4.steps == 20, "the window free again: the second phase's message goes - it was not thrown away")
            work()
            assert(mark(1434) == TODAY - 1, "the zone closed")
            -- ... and with only 10 steps of the day left, a message of 20 steps of a second phase waits
            setup({ [1434] = e1 }, TODAY)
            for k in pairs(e1) do confirm(1434, k, { B, C }) end
            look()
            ns.db.waysDay = { day = TODAY, steps = S.LIMITS.daySteps - 10 }
            assert(pump() == nil and laterN(1434) == 20, "10 steps of the day left: the 20 steps of the second phase wait, in the list")
            TODAY = TODAY + 1
            local m5 = pump()
            assert(m5 and m5.later and m5.steps == 20, "the next day: they go")
        end)

    elseif part == "reader" then
        run(function()
            -- (F2.3 P3, Codex rounds 2 R2-M4, 4 and 5) Only confirmations booked for good count. While a message is
            -- being taken in, the raw store shows two reporters for a piece that has one booked: the step is not taken
            -- from it - it waits a work frame. After the take-in is given up one is left: step 1. After it ends well
            -- both are booked: step 2. The look at the store waits at 5.00 s and gives step 1 after 5.01 s - without
            -- reading the store.
            local k1, k2 = key(10, 2, 5), key(11, 2, 5)
            local function world()
                local e = { [k1] = pack(100, 0, TODAY - 5), [k2] = pack(100, 0, TODAY - 5), [key(200, 2, 5)] = pack(100, 0, TODAY - 5) }
                setup({ [1434] = e }, TODAY)
                R.Put(1434, k1, B, 100, true, TODAY)
                look()
            end
            -- a W of the character C with the pieces k1 and k2, taken in step by step
            local function offer()
                local text = assert(S.Make(1434, { k1, k2 }, { [k1] = pack(100, 0, TODAY - 5), [k2] = pack(100, 0, TODAY - 5) }, 0, false, k2)).text
                R.Offer(text, C, nil, GetTime(), R.Stamp(GetTime()))
                assert(R.Waiting() == 1, "test setup: the W is taken into the buffer")
                local guard = 0
                -- (until its first piece is written and the second is not: the raw store has two reporters for k1)
                repeat
                    guard = guard + 1
                    assert(guard < 10000, "test setup: the take-in never writes its first piece")
                    R.Work(1)
                until R.Job() and R.Read(1434, k1) and #R.Read(1434, k1).ids == 2
                assert(R.Job() and R.Usable(), "test setup: a message being taken in, the store released")
                assert(not R.Fit(1434, k1), "test setup: the booked view has one reporter")
            end
            -- 1. given up: never step 2
            world()
            offer()
            local reads, read = 0, R.Confirmed
            assert(type(read) == "function", "no R.Confirmed: the booked, valid view of a piece for the sender")
            R.Confirmed = function(...)
                reads = reads + 1
                return read(...)
            end
            local keepWork = R.Work
            for _ = 1, 20 do
                assert(S.Work(64) ~= nil)
                clockAt = clockAt + 0.02
            end
            assert(#S.queue == 0 and laterN(1434) == 0 and reads == 0, ("while the message is taken in: no step taken, the store not read (%d reads, %d put back)"):format(reads, laterN(1434)))
            R.Reset() -- (the take-in is given up: what it wrote is taken back)
            look()
            assert(#R.Read(1434, k1).ids == 1, "test setup: one reporter left after the take-in was given up")
            local m = pump()
            R.Confirmed = read
            assert(m and not m.later and has(m.keys, k1) and has(m.keys, k2), "after the take-in was given up: step 1, sent in the first phase")
            -- 2. ended well: both booked - step 2
            world()
            offer()
            for _ = 1, 5 do
                S.Work(64)
                clockAt = clockAt + 0.02
            end
            assert(#S.queue == 0 and laterN(1434) == 0, "while the message is taken in: nothing decided")
            look()
            assert(R.Fit(1434, k1), "test setup: both reporters booked")
            m = pump()
            assert(m and not m.later and not has(m.keys, k1) and has(m.keys, k2) and has(passOf(1434).later, k1), "after the take-in ended: step 2 for the piece with two reporters booked")
            -- 3. the reader blocked for long: at 5.00 s it still waits, after 5.01 s the pieces are step 1 - and the
            -- store was never read for it (R.Usable() false: a new day's look through the store that does not end)
            world()
            confirm(1434, k1, { C })
            look()
            assert(R.Fit(1434, k1), "test setup: k1 confirmed by two")
            local usable = R.Usable
            R.Usable = function() return false end
            reads = 0
            R.Confirmed = function(...)
                reads = reads + 1
                return read(...)
            end
            S.Work(64) S.Work(64) S.Work(64)
            local t0 = clockAt
            local function at(s)
                clockAt = t0 + s
                for _ = 1, 6 do S.Work(64) end
            end
            at(2.5)
            assert(#S.queue == 0 and not S.Job(), "2.5 s: it waits")
            at(5.0)
            assert(#S.queue == 0 and not S.Job() and reads == 0, "5.00 s: it still waits, the store not read")
            at(5.01)
            work()
            R.Usable, R.Confirmed = usable, read
            local q = S.queue[1]
            assert(q and not q.later and has(q.keys, k1) and reads == 0, "after 5.01 s: step 1 - sent rather too much than too little - and the store never read")
            assert(laterN(1434) == 0, "nothing was put back")
            -- 4. Use off: no waiting at all (the reader does not matter)
            world()
            confirm(1434, k1, { C })
            look()
            state.use, state.useForeign = false, false
            R.Usable = function() return false end
            S.Work(64)
            work()
            R.Usable = usable
            q = S.queue[1]
            assert(q and has(q.keys, k1), "Use off: step 1 at once, no waiting for the reader")
            -- 5. (F2.2 P3) the switch changed in the middle of a pass: what is put back stays put back and goes in the
            -- second phase; pieces put together after the change are step 1
            local e = {}
            for x = 0, 499 do e[key(x, 2, 5)] = pack(100, 0, TODAY - 5) end
            setup({ [1434] = e }, TODAY)
            for x = 0, 499 do confirm(1434, key(x, 2, 5), { B, C }) end
            look()
            -- (the first bites put the first pieces back; then Use goes off)
            local guard = 0
            while laterN(1434) == 0 do
                guard = guard + 1
                assert(guard < 1000, "test setup: nothing is ever put back")
                S.Work(64)
            end
            local putBack = laterN(1434)
            assert(putBack > 0 and putBack < 500, "test setup: the pass is in the middle of its first phase: " .. putBack)
            state.use, state.useForeign = false, false
            state.generation = state.generation + 1
            local all = drain()
            local seen, n = keysOf(all)
            local _, nLater = keysOf(all, true)
            assert(n == 500 and nLater == putBack, ("Use off mid-pass: all 500 go, the %d put back before in the second phase (%d there)"):format(putBack, nLater))
            assert(mark(1434) == TODAY - 1, "the zone closed")
        end)

    elseif part == "day" then
        run(function()
            -- (F1 §2) the day's limit of sending: 4,800 steps; the window as it was (3 messages, 240 steps in 60 s)
            local L = S.LIMITS
            assert(L.daySteps == 4800 and L.windowSteps == 240 and L.windowMsgs == 3 and L.window == 60, "the sender's limits: 4,800 a day, 240 steps and 3 messages in 60 s")
            local e = {}
            for x = 0, 19 do e[key(x, 2, 5)] = pack(100, 0, TODAY - 5) end
            -- 4,780 sent: a message of 20 steps fits exactly (4,800)
            setup({ [1434] = e }, TODAY)
            look()
            ns.db.waysDay = { day = TODAY, steps = 4780 }
            local m = pump()
            assert(m and m.steps == 20 and ns.db.waysDay.steps == 4800, "4,780 + 20 = 4,800: it goes")
            -- 4,781 sent: the same message would make 4,801 - it waits; the next day it goes
            setup({ [1434] = e }, TODAY)
            look()
            ns.db.waysDay = { day = TODAY, steps = 4781 }
            assert(pump() == nil and ns.db.waysDay.steps == 4781, "4,781 + 20 = 4,801: it waits, nothing booked")
            assert(S.Why(GetTime()) == nil, "not the day's limit yet: 4,781 of 4,800")
            ns.db.waysDay.steps = 4800
            assert(S.Why(GetTime()) == "day", "at 4,800 the day's limit is said")
            TODAY = TODAY + 1
            m = pump()
            assert(m and m.steps == 20 and ns.db.waysDay.day == TODAY and ns.db.waysDay.steps == 20, "the next day: it goes, the account begins anew")
            -- the old limit is no limit any more: 2,400 sent, 20 more go
            setup({ [1434] = e }, TODAY)
            look()
            ns.db.waysDay = { day = TODAY, steps = 2400 }
            m = pump()
            assert(m and m.steps == 20, "2,400 sent: more goes (the limit was 2,400)")
            -- (the receiver's limits: its own tests, parts "quota" and "jitter" of the receiving - 6,000 a day per sender,
            -- 480 in 60 s since 0.2.6-teilen3; 60,000 in all since 0.2.8-geteilt1, 30,000 before)
            assert(R.LIMITS.daySteps == 6000 and R.LIMITS.minuteSteps == 480 and R.LIMITS.accounts == 200 and R.LIMITS.zone == 8000 and R.LIMITS.total == 60000,
                "the receiver's limits: 6,000 a day and 480 in 60 s per sender; 200 senders, 8,000 a zone as they were and 60,000 in all")
        end)

    elseif part == "upgrade" then
        run(function()
            -- (Codex round 2 R2-M1, "Upgrade") A pass left open by a build before this one has no phase: it ends as
            -- it began - every due piece sent as it comes, the mark at its end, nothing put back. The next pass of
            -- the zone has its phases.
            local e = {}
            for x = 0, 9 do e[key(x, 2, 5)] = pack(100, 0, TODAY - 5) end
            setup({ [1434] = e }, TODAY)
            for k in pairs(e) do confirm(1434, k, { B, C }) end
            look()
            ns.db.waysPass = { [1434] = { cut = TODAY, cursor = key(3, 2, 5), rest = {} } }
            ns.db.waysDay = { day = TODAY, steps = 100 } -- (steps sent today by the build before: no step known)
            local m = pump()
            assert(m and not m.later and m.steps == 6 and laterN(1434) == 0, "the old pass goes on as it began: the six pieces after its cursor, none put back")
            work()
            assert(mark(1434) == TODAY - 1 and passOf(1434) == nil, "... and closes with the mark")
            -- the day's line: 106 sent, none of them counted as confirmed elsewhere
            assert(ns.db.waysDay.steps == 106 and (ns.db.waysDay.later or 0) == 0, "the day's account: 106 steps, 0 of a second phase")
            -- the next day's pass of the zone has its phases
            TODAY = TODAY + 1
            e[key(50, 2, 5)] = pack(100, 0, TODAY - 1)
            ns.db.paths.zones[1434].n = 11
            confirm(1434, key(50, 2, 5), { B, C })
            look()
            work()
            assert(passOf(1434) and passOf(1434).phase == 2 and laterN(1434) == 1, "the next pass: its piece confirmed is put back")
        end)

    elseif part == "status" then
        run(function()
            -- (F2 §1 "Diagnose"; Codex' check of 0.2.6-teilen2, V3) /gcr ways: what was sent today, of it sent first
            -- and sent after it was held back, and the pieces held back that wait - the phases of the sending, not
            -- what a piece is worth (a piece sent first because the list was full is not "new or better"). Steps are
            -- booked when they went, once - a failed send, a message made anew, a new session and a new day count
            -- nothing twice (Codex round 1 M4).
            local e = {}
            for x = 0, 9 do e[key(x, 2, 5)] = pack(100, 0, TODAY - 5) end
            setup({ [1434] = e }, TODAY)
            for x = 0, 3 do confirm(1434, key(x, 2, 5), { B, C }) end
            look()
            local function lines()
                for i = #printed, 1, -1 do printed[i] = nil end
                S.Status()
                return table.concat(printed, "\n")
            end
            local L = ns.L
            local function want(sent, first, second, waiting, where)
                local text = lines()
                local a = (L["Ways sent today: %d of %d steps."]):format(sent, 4800)
                local b = (L["  Of them sent first: %d, held back and sent later: %d. Held back and waiting: %d."]):format(first, second, waiting)
                assert(text:find(a, 1, true), where .. ": no line '" .. a .. "' in:\n" .. text)
                assert(text:find(b, 1, true), where .. ": no line '" .. b .. "' in:\n" .. text)
            end
            want(0, 0, 0, 0, "before anything")
            sendOk = false
            pump()
            sendOk = true
            want(0, 0, 0, 4, "a failed send")
            clockAt, coord = clockAt + 700, coord + 700
            S.Reset()
            R.Reset()
            look()
            local m = pump()
            assert(m and m.steps == 6, "test setup: the first phase went")
            want(6, 6, 0, 4, "after the first phase")
            m = pump()
            assert(m and m.later and m.steps == 4, "test setup: the second phase went")
            want(10, 6, 4, 0, "after the second phase")
            S.Reset()
            want(10, 6, 4, 0, "after a new session")
            TODAY = TODAY + 1
            want(0, 0, 0, 0, "the next day")
            -- (Codex' probe) 2,002 pieces, all confirmed and none better: 2,000 are held back, two go at once because
            -- the list is full - "sent first: 2", and nothing says they were new or better
            local big = {}
            for i = 0, 2001 do big[key(i % 500, 2 + math.floor(i / 500), 5)] = pack(100, 0, TODAY - 5) end
            setup({ [1434] = big }, TODAY)
            for k in pairs(big) do confirm(1434, k, { B, C }) end
            look()
            m = pump()
            assert(m and m.steps == 2, "test setup: two pieces went at once")
            want(2, 2, 0, 2000, "the list full")
            local text = lines()
            assert(not text:lower():find("new or better", 1, true) and not text:lower():find("confirmed elsewhere", 1, true), "the line still says what the pieces are worth:\n" .. text)
            -- every language has the line, with its three numbers
            for _, loc in ipairs({ "deDE", "esES", "frFR", "itIT", "koKR", "ptBR", "ruRU", "zhCN", "zhTW" }) do
                local f = assert(io.open(env.root .. "/Locales/" .. loc .. ".lua", "rb"))
                local text = f:read("*a")
                f:close()
                local at = text:find('["  Of them sent first: %d, held back and sent later: %d. Held back and waiting: %d."] = "', 1, true)
                assert(at, loc .. ": the line is not translated")
                local line = text:match('= "([^\r\n]*)",', at)
                local n = select(2, tostring(line):gsub("%%d", ""))
                assert(n == 3, loc .. ": the line has " .. n .. " numbers, not 3: " .. tostring(line))
            end
        end)

    elseif part == "frame" then
        -- (F1 §4 "Zeit", Codex round 1 point 5) No frame of WaysSync above 0.5 ms - the work frame and the coordinator's
        -- take and result together -, also with the foreign store full (at its limit: 60,000 pieces since 0.2.8-geteilt1,
        -- 30,000 before) and a zone of 8,000 own pieces:
        -- the look at the store for every due piece, pieces put back by the hundred, the list's merges, the second
        -- phase's look through the list; and with W of other characters coming meanwhile. By the thread's CPU time, the
        -- JIT off (the game's Lua has none), the memory collected before a run and not during its frames - as the
        -- frame test of the receiving measures.
        local ffi = require("ffi")
        pcall(ffi.cdef, "int QueryPerformanceCounter(int64_t *); int QueryPerformanceFrequency(int64_t *);")
        pcall(ffi.cdef, "void *GetCurrentThread(void); int QueryThreadCycleTime(void *, uint64_t *);")
        local qc, cyc, me = ffi.new("int64_t[1]"), ffi.new("uint64_t[1]"), ffi.C.GetCurrentThread()
        ffi.C.QueryPerformanceFrequency(qc)
        local freq = tonumber(qc[0])
        local function Wall() ffi.C.QueryPerformanceCounter(qc) return tonumber(qc[0]) * 1000 / freq end
        local function Cycles() ffi.C.QueryThreadCycleTime(me, cyc) return tonumber(cyc[0]) end
        local perMs = 0
        for _ = 1, 10 do
            local w0, c0 = Wall(), Cycles()
            while Wall() - w0 < 20 do end
            local r = (Cycles() - c0) / (Wall() - w0)
            if r > perMs then perMs = r end
        end
        local jitOn = jit and jit.status and jit.status()
        local keepClock = S.clock
        run(function()
            local results = {}
            for _, case in ipairs({ "all due pieces confirmed", "every third confirmed, W coming" }) do
                local cpuMost, wallMost, over, frames, setApart = 0, 0, 0, 0, 0
                for rep = 1, 5 do
                    -- 8,000 own pieces: 6,000 sent long ago (not due), 2,000 due
                    local e, due = {}, {}
                    for y = 2, 17 do
                        for x = 0, 499 do
                            local k = key(x, y, 5)
                            if (x + y) % 4 == 0 then
                                e[k] = pack(100, 0, TODAY - 5)
                                due[#due + 1] = k
                            else
                                e[k] = pack(100, 0, TODAY - 50)
                            end
                        end
                    end
                    setup({ [1434] = e }, TODAY)
                    ns.db.waysShared = { [1434] = TODAY - 20 }
                    assert(#due == 2000, "test setup: 2,000 due pieces: " .. #due)
                    table.sort(due)
                    for i, k in ipairs(due) do
                        if case == "all due pieces confirmed" or i % 3 == 0 then confirm(1434, k, { B, C }) end
                    end
                    local fill = R.LIMITS.total - R.Total()
                    local z, x, y = 1435, 0, 2
                    while fill > 0 do
                        R.Put(z, key(x, y, 5), B, 100, true, TODAY)
                        fill = fill - 1
                        x = x + 1
                        if x == 500 then x, y = 0, y + 1 end
                        if y == 18 then z, y = z + 1, 2 end
                    end
                    look()
                    assert(R.Total() == R.LIMITS.total, "test setup: the store full: " .. R.Total())
                    -- the W that come in the second case: ten of 60 steps each, of ten other characters, into zone 1436
                    local incoming = {}
                    if case ~= "all due pieces confirmed" then
                        for i = 1, 10 do
                            local mk, mv = {}, {}
                            for s = 0, 59 do
                                local k = key(s + 60 * (i % 5), 2 + i, 5)
                                mk[#mk + 1], mv[k] = k, pack(100, 0, TODAY - 5)
                            end
                            incoming[i] = assert(S.Make(1436, mk, mv, 0, false, mk[#mk])).text
                        end
                    end
                    S.clock = Wall
                    if jit and jit.off then
                        jit.off()
                        jit.flush()
                    end
                    collectgarbage("collect")
                    collectgarbage("stop")
                    local sentLater, came, finished = 0, 0, false
                    local ok, err = pcall(function()
                        for f = 1, 20000 do
                            clockAt = clockAt + 1 / 60
                            local w0, c0 = Wall(), Cycles()
                            if incoming[1] and f % 61 == 0 and came < #incoming then
                                came = came + 1
                                if R.Arrive(GetTime()) then R.Offer(incoming[came], 100 + came, nil, GetTime(), R.Stamp(GetTime())) end
                            end
                            S.Frame()
                            if f % 60 == 0 then
                                coord = coord + 61
                                local text = S.Take(coord)
                                if text then
                                    local later = false
                                    for i = 1, #S.queue do if S.queue[i].text == text then later = S.queue[i].later == true end end
                                    S.Result(true, coord)
                                    if later then sentLater = sentLater + 1 end
                                end
                            end
                            local wall, cpu = Wall() - w0, (Cycles() - c0) / perMs
                            if wall > 0.5 and wall - cpu >= 0.1 then
                                setApart = setApart + 1 -- (the thread was off the CPU: the machine's other work)
                            elseif wall > wallMost then
                                wallMost = wall
                            end
                            if cpu > cpuMost then cpuMost = cpu end
                            if cpu > 0.5 then over = over + 1 end
                            if sentLater >= 2 and came >= #incoming and R.Waiting() == 0 and not R.Job() then
                                finished, frames = true, f
                                break
                            end
                        end
                    end)
                    collectgarbage("restart")
                    if jitOn and jit and jit.on then jit.on() end
                    S.clock = keepClock
                    assert(ok, err)
                    assert(finished, case .. ": test setup: two messages of the second phase never went")
                    local p = passOf(1434)
                    assert(p and p.phase == 2, case .. ": test setup: the pass is in its second phase")
                end
                results[#results + 1] = { case = case, cpu = cpuMost, wall = wallMost, over = over, frames = frames, apart = setApart }
                -- (the numbers first: the mock cuts a note at a fixed length. 8,000 own pieces, 2,000 due and spread, the
                -- store full at its limit, 5 runs)
                env.note("MEASURE smart frame", ("%s: %.3f ms CPU, %.3f wall, %d over 0.5 ms, %d apart, %d frames"):format(
                    case == "all due pieces confirmed" and "all confirmed" or "third + W", cpuMost, wallMost, over, setApart, frames))
            end
            for _, r in ipairs(results) do
                assert(r.over == 0, ("%s: %d frames of WaysSync over 0.5 ms by the CPU time, the most %.3f ms"):format(r.case, r.over, r.cpu))
            end
        end)

    elseif part == "roundtrip" then
        -- The two instances: tools/ways_roundtrip.lua (a sender's and a receiver's mini WoW, one after the other).
        -- Here, in one instance, the same contract in small: what the sender sends in its two phases, taken in by
        -- the receiving side of this instance as another character's - every piece arrives once, 0 invalid.
        run(function()
            local e, conf = {}, {}
            for x = 0, 59 do
                e[key(x, 2, 5)] = pack(100, 0, TODAY - 5)
                if x % 3 == 0 then conf[key(x, 2, 5)] = true end
            end
            setup({ [1434] = e }, TODAY)
            for k in pairs(conf) do confirm(1434, k, { B, C }) end
            look()
            local msgs = drain()
            local first, nFirst = keysOf(msgs, false)
            local second, nSecond = keysOf(msgs, true)
            assert(nFirst == 40 and nSecond == 20, ("40 pieces in the first phase, 20 in the second: %d / %d"):format(nFirst, nSecond))
            for k in pairs(conf) do assert(second[k] and not first[k], "a confirmed piece went in the first phase") end
            -- the receiver: a store of its own (empty), the sender is the character 7001 there
            R.Clear()
            look()
            local before = R.Total()
            for i, m in ipairs(msgs) do
                clockAt = clockAt + 30
                assert(R.Arrive(GetTime()), "test setup: the receiver's window")
                R.Offer(m.text, ME, nil, GetTime(), R.Stamp(GetTime()))
                assert(R.Waiting() == 1, "the W is not taken into the buffer: " .. i)
                look()
            end
            local got = 0
            for k in pairs(e) do
                local r = R.Read(1434, k)
                assert(r and #r.ids == 1 and r.ids[1] == ME, "a piece did not arrive under the sender's code")
                got = got + 1
            end
            assert(got == 60 and R.Total() - before == 60, "every piece arrived once: " .. got)
        end)

    elseif part == "grid" then
        -- (Codex' check of 0.2.6-teilen2, B1) The zone's size is not known for a while (Paths.lua allows that): no key
        -- can be looked at then - none may be taken for gone, nothing may close. Before: every key was "outside the
        -- grid", a key put back left the list as if its piece were gone, the pass closed and the mark was set - the
        -- piece was never sent, on no later day either.
        run(function()
            local k = key(10, 2, 5)
            -- 1. Codex' probe: one piece, confirmed by two others, put back; phase 2 and the list are saved. A new
            -- session, and the map gives no size: the list and the mark stay. The size back: the piece goes, once.
            setup({ [1434] = { [k] = pack(100, 0, TODAY - 5) } }, TODAY)
            confirm(1434, k, { B, C })
            look()
            work()
            assert(passOf(1434) and passOf(1434).phase == 2 and laterN(1434) == 1, "test setup: the piece put back, phase 2")
            S.Reset()
            R.Reset()
            look()
            gridOff[1434] = true
            assert(pump() == nil, "a message went for a zone without a size")
            assert(passOf(1434) and laterN(1434) == 1 and passOf(1434).later[1] == k and not mark(1434),
                ("without the zone's size: the list and the mark stay (pass %s, %d put back, mark %s)"):format(tostring(passOf(1434) ~= nil), laterN(1434), tostring(mark(1434))))
            gridOff[1434] = nil
            clockAt = clockAt + 15
            local m = pump()
            assert(m and m.later and m.steps == 1 and m.keys[1] == k, "the size is back: the piece put back goes")
            work()
            assert(mark(1434) == TODAY - 1 and passOf(1434) == nil and ns.db.waysDay.steps == 1, "... once, and the zone closes")
            -- ... and on no later day again
            TODAY = TODAY + 1
            S.Reset()
            assert(pump() == nil and ns.db.waysDay.steps == 1, "the piece went again on the next day")
            -- the same over a day's change and a new session while the size is missing (Codex: "0 messages" for good)
            setup({ [1434] = { [k] = pack(100, 0, TODAY - 5) } }, TODAY)
            confirm(1434, k, { B, C })
            look()
            work()
            gridOff[1434] = true
            S.Reset()
            work()
            TODAY = TODAY + 1
            S.Reset()
            R.Reset()
            look()
            work()
            assert(laterN(1434) == 1 and not mark(1434), "a day and a session without the size: the list and the mark stay")
            gridOff[1434] = nil
            S.Reset()
            m = pump()
            assert(m and m.later and m.keys[1] == k, "the size back after a day: the piece goes")
            -- 2. a zone whose size is not known from the start: nothing is sent, nothing closed, no mark; the size
            -- there: all of it goes once
            local e = {}
            for x = 0, 9 do e[key(x, 2, 5)] = pack(100, 0, TODAY - 5) end
            setup({ [1434] = e }, TODAY)
            look()
            gridOff[1434] = true
            assert(pump() == nil and not mark(1434), "a zone without a size was sent or closed")
            gridOff[1434] = nil
            clockAt = clockAt + 15
            local all = drain()
            local seen, n = keysOf(all)
            assert(n == 10 and mark(1434) == TODAY - 1, ("the size there: the ten pieces go once (%d)"):format(n))
            -- 3. the size goes in the middle of a first phase: the cursor stays, nothing closes; back: the rest goes
            e = {}
            for i = 0, 599 do e[key(i % 300, 2 + math.floor(i / 300), 5)] = pack(100, 0, TODAY - 5) end
            setup({ [1434] = e }, TODAY)
            look()
            m = pump()
            assert(m and m.steps > 0 and passOf(1434), "test setup: the first message of 600 pieces")
            local cursor = passOf(1434).cursor
            gridOff[1434] = true
            S.Drop(false) -- (what was made for the zone is made anew: the size is asked for when a message is made)
            assert(pump() == nil and passOf(1434) and passOf(1434).cursor == cursor and not mark(1434), "the size gone mid-pass: the cursor moved or the zone closed")
            gridOff[1434] = nil
            clockAt = clockAt + 15
            all = drain()
            all[#all + 1] = m
            seen, n = keysOf(all)
            assert(n == 600 and mark(1434) == TODAY - 1, ("the size back: every piece once (%d of 600)"):format(n))
            -- 4. zones without a size hold no place: three of them with passes, a fourth with its size and pieces due
            -- - it is sent
            local z = {}
            for zone = 1434, 1437 do
                z[zone] = {}
                for x = 0, 4 do z[zone][key(x, 2, 5)] = pack(100, 0, TODAY - 5) end
            end
            setup(z, TODAY)
            look()
            ns.db.waysPass = {}
            for zone = 1434, 1436 do
                ns.db.waysPass[zone] = { cut = TODAY, cursor = -1, rest = {}, phase = 1 }
                gridOff[zone] = true
            end
            m = pump()
            assert(m and m.zone == 1437 and m.steps == 5, "three passes of zones without a size hold the places: the fourth zone is not sent")
            for zone = 1434, 1436 do
                assert(passOf(zone) and passOf(zone).cursor == -1 and not mark(zone), "a pass of a zone without a size was worked or closed: " .. zone)
                gridOff[zone] = nil
            end
            clockAt = clockAt + 15
            all = drain()
            n = 0
            local zonesSent = {}
            for _, o in ipairs(all) do
                n = n + o.steps
                zonesSent[o.zone] = (zonesSent[o.zone] or 0) + o.steps
            end
            assert(n == 15 and zonesSent[1434] == 5 and zonesSent[1435] == 5 and zonesSent[1436] == 5, "the three zones go when their size is there: " .. n)
            -- 5. a piece really taken out of the own ways leaves the list - as before (its own test)
            setup({ [1434] = { [k] = pack(100, 0, TODAY - 5), [key(11, 2, 5)] = pack(100, 0, TODAY - 5) } }, TODAY)
            confirm(1434, k, { B, C })
            confirm(1434, key(11, 2, 5), { B, C })
            look()
            work()
            assert(laterN(1434) == 2, "test setup: two pieces put back")
            ns.db.paths.zones[1434].e[k] = nil
            ns.db.paths.zones[1434].n = 1
            m = pump()
            assert(m and m.later and m.steps == 1 and m.keys[1] == key(11, 2, 5), "the piece that is there goes, the one taken out does not")
            work()
            assert(mark(1434) == TODAY - 1 and passOf(1434) == nil, "the piece taken out left the list: the zone closes")
            -- 6. a piece outside a size that IS known is never sent and holds nothing - as before
            setup({ [1434] = { [k] = pack(100, 0, TODAY - 5), [key(600, 2, 5)] = pack(100, 0, TODAY - 5) } }, TODAY)
            look()
            all = drain()
            seen, n = keysOf(all)
            assert(n == 1 and seen[k] and mark(1434) == TODAY - 1, "a piece outside the known size: not sent, the zone closes")
            -- 7. (Codex' check of 0.2.7-teilen6, R2-M1) The size goes between two steps of the work, nothing made
            -- anew by hand (case 3 without S.Drop): the zone was taken for done for the day - 240 of 600 went, the
            -- look every ten seconds never began. Now it waits and goes on when the size is back.
            e = {}
            for i = 0, 599 do e[key(i % 300, 2 + math.floor(i / 300), 5)] = pack(100, 0, TODAY - 5) end
            setup({ [1434] = e }, TODAY)
            look()
            m = pump()
            assert(m and m.steps > 0 and passOf(1434), "test setup: the first message of 600 pieces")
            cursor = passOf(1434).cursor
            gridOff[1434] = true
            assert(pump() == nil and passOf(1434) and passOf(1434).cursor == cursor and not mark(1434), "the size gone between two steps: the cursor moved or the zone closed")
            assert(S.gridWaits, "the size gone between two steps: the sender does not know that a zone waits for its size")
            gridOff[1434] = nil
            -- (the batch was set up when the size was found gone; the frames of the work since then are well under 1 s)
            clockAt = clockAt + 9
            work()
            assert(#S.queue == 0 and not S.Job(), "the size back, 9 s: looked again before the ten seconds")
            clockAt = clockAt + 1.5
            all = drain()
            all[#all + 1] = m
            seen, n = keysOf(all)
            assert(n == 600 and mark(1434) == TODAY - 1, ("the size back without a new session: every piece once (%d of 600)"):format(n))
            -- 8. (R2-M1, the second way in) A message is made and waits; then the size goes: it is not handed to the
            -- channel, nothing is booked, its pieces stay where they were. The size back: they go, once.
            -- a) a second phase's message of 50 pieces
            e = {}
            for x = 0, 49 do e[key(x, 2, 5)] = pack(100, 0, TODAY - 5) end
            setup({ [1434] = e }, TODAY)
            for kk in pairs(e) do confirm(1434, kk, { B, C }) end
            look()
            work()
            assert(S.queue[1] and S.queue[1].later and S.queue[1].steps == 50, "test setup: the message of the second phase is made")
            gridOff[1434] = true
            m = pump()
            assert(m == nil, "a message made before went out for a zone without a size")
            assert(laterN(1434) == 50 and passOf(1434) and not mark(1434) and (not ns.db.waysDay or ns.db.waysDay.steps == 0),
                ("without the size: nothing booked, the 50 stay in the list (%d)"):format(laterN(1434)))
            gridOff[1434] = nil
            clockAt = clockAt + 15
            all = drain()
            seen, n = keysOf(all, true)
            assert(n == 50 and laterN(1434) == 0 and ns.db.waysDay.steps == 50, ("the size back: the 50 go once, in the second phase (%d)"):format(n))
            -- b) a first phase's message of 10 pieces
            e = {}
            for x = 0, 9 do e[key(x, 2, 5)] = pack(100, 0, TODAY - 5) end
            setup({ [1434] = e }, TODAY)
            look()
            work()
            assert(S.queue[1] and not S.queue[1].later and S.queue[1].steps == 10, "test setup: the message of the first phase is made")
            gridOff[1434] = true
            assert(pump() == nil and passOf(1434) and passOf(1434).cursor == -1 and not mark(1434) and (not ns.db.waysDay or ns.db.waysDay.steps == 0),
                "a first phase's message made before went out for a zone without a size, or the cursor moved")
            gridOff[1434] = nil
            clockAt = clockAt + 15
            all = drain()
            seen, n = keysOf(all)
            assert(n == 10 and mark(1434) == TODAY - 1 and ns.db.waysDay.steps == 10, ("the size back: the ten go once (%d)"):format(n))
            -- c) ... and while a message is being made (a job in its first bite): none comes of it, the zone is not
            -- done for the day - with the size back all of it goes
            e = {}
            for i = 0, 599 do e[key(i % 300, 2 + math.floor(i / 300), 5)] = pack(100, 0, TODAY - 5) end
            setup({ [1434] = e }, TODAY)
            look()
            local guard = 0
            while not S.Job() do
                guard = guard + 1
                assert(guard < 10000, "test setup: no message is ever being made")
                S.Work(64)
            end
            gridOff[1434] = true
            assert(pump() == nil and passOf(1434) and passOf(1434).cursor == -1 and not mark(1434), "the size gone while a message was made: sent, or the cursor moved")
            gridOff[1434] = nil
            clockAt = clockAt + 15
            all = drain()
            seen, n = keysOf(all)
            assert(n == 600 and mark(1434) == TODAY - 1, ("the size back after a message being made: every piece once (%d of 600)"):format(n))
            -- 9. (Codex' check of 0.2.7-teilen7, B1) The size is gone only while the message's encoding is begun, and
            -- back before the work's next step: what the failed step was for was asked a step later, of the size of
            -- then - the reason was lost. The reason is noted where the encoding fails.
            local function untilNone(what)
                gridOff[1434] = true
                local g = 0
                while S.Job() and not (S.Job().m and S.Job().m.phase == "none") do
                    g = g + 1
                    assert(g < 10000, what .. ": test setup: the encoding never begins")
                    S.Work(64)
                end
                assert(S.Job() and S.Job().m and S.Job().m.phase == "none", what .. ": test setup: no encoding failed for the size")
                gridOff[1434] = nil
            end
            -- a) 600 pieces, the first message being made
            e = {}
            for i = 0, 599 do e[key(i % 300, 2 + math.floor(i / 300), 5)] = pack(100, 0, TODAY - 5) end
            setup({ [1434] = e }, TODAY)
            look()
            guard = 0
            while not S.Job() do
                guard = guard + 1
                assert(guard < 10000, "test setup: no message is ever being made")
                S.Work(64)
            end
            untilNone("9a")
            all = drain()
            seen, n = keysOf(all)
            assert(n == 600 and mark(1434) == TODAY - 1, ("the size gone for the encoding's start only: every piece once (%d of 600)"):format(n))
            -- b) 50 pieces made in the first phase, one taken out: made anew at the take - the size gone for that
            -- encoding's start only. Before: the cursor passed the 49, the zone closed with its mark, none ever went.
            e = {}
            for x = 0, 49 do e[key(x, 2, 5)] = pack(100, 0, TODAY - 5) end
            setup({ [1434] = e }, TODAY)
            look()
            work()
            assert(S.queue[1] and not S.queue[1].later and S.queue[1].steps == 50, "test setup: the message of 50 is made")
            ns.db.paths.zones[1434].e[key(7, 2, 5)] = nil
            ns.db.paths.zones[1434].n = 49
            coord = coord + 61
            assert(S.Take(coord) == nil and S.Job() and S.Job().rebuild, "test setup: the message is made anew")
            untilNone("9b")
            S.Work(64)
            assert(passOf(1434) and passOf(1434).cursor == -1 and not mark(1434), "the size gone while a message was made anew: the cursor moved or the zone closed")
            all = drain()
            seen, n = keysOf(all)
            assert(n == 49 and mark(1434) == TODAY - 1, ("the size gone while a message was made anew: the 49 go once (%d of 49)"):format(n))
            -- 10. All the moments at once: the size is gone for `len` calls (1, 3, 25) of the sender (its work's steps and the
            -- coordinator's takes, counted through), beginning at every call of a whole run in turn - before, while
            -- and after a message is made, made anew, taken. Whenever it is gone: every piece that may go goes once,
            -- and the zone closes with its mark. Four worlds: a first phase; one with a message made anew (a piece
            -- changed - it goes from rest - and one taken out); a second phase; one with its message made anew.
            local function driven(world, from, len, hook)
                world()
                local step, msgs, calm, hooked = 0, {}, 0, false
                local function tick()
                    step = step + 1
                    gridOff[1434] = (len > 0 and step >= from and step < from + len) or nil
                end
                while calm < 3 do
                    local idle, g = 0, 0
                    while idle < 3 do
                        g = g + 1
                        assert(g < 400000, "the sender's work never rests")
                        tick()
                        if S.Work(64) == 0 then
                            idle = idle + 1
                            clockAt = clockAt + 0.02
                        else
                            idle = 0
                        end
                        if hook and not hooked and S.queue[1] then
                            hooked = true
                            hook(S.queue[1])
                        end
                    end
                    coord = coord + 61
                    tick()
                    local text = S.Take(coord)
                    if text then
                        local msg = S.queue[1]
                        for i = 1, #S.queue do if S.queue[i].text == text then msg = S.queue[i] end end
                        local copy = { zone = msg.zone, steps = msg.steps, later = msg.later, keys = {} }
                        for i, kk in ipairs(msg.keys) do copy.keys[i] = kk end
                        S.Result(true, coord)
                        msgs[#msgs + 1] = copy
                        calm = 0
                    elseif not S.Job() and step >= from + len then
                        calm = calm + 1
                    end
                    clockAt = clockAt + 11 -- (a zone that waits for its size is looked for every ten seconds)
                end
                gridOff[1434] = nil
                return msgs, step
            end
            local function pieces(count)
                local t = {}
                for i = 0, count - 1 do t[key(1 + (i * 7) % 300, 2 + i % 9, (i * 3) % 4)] = pack(100, 0, TODAY - 5) end
                return t
            end
            local function change(msg)
                local zz = ns.db.paths.zones[1434]
                zz.e[msg.keys[3]] = pack(150, 0, TODAY - 4)
                zz.e[msg.keys[5]] = nil
                zz.n = zz.n - 1
            end
            local worlds = {
                { "a first phase", function() setup({ [1434] = pieces(150) }, TODAY) look() end },
                { "a first phase, a message made anew", function() setup({ [1434] = pieces(150) }, TODAY) look() end, change },
                { "a second phase", function()
                    local t = pieces(100)
                    setup({ [1434] = t }, TODAY)
                    for kk in pairs(t) do confirm(1434, kk, { B, C }) end
                    look()
                end },
                { "a second phase, a message made anew", function()
                    local t = pieces(100)
                    setup({ [1434] = t }, TODAY)
                    for kk in pairs(t) do confirm(1434, kk, { B, C }) end
                    look()
                end, change },
            }
            local bad, cases = {}, 0
            for _, wd in ipairs(worlds) do
                local base, steps = driven(wd[2], 0, 0, wd[3])
                local _, n0 = keysOf(base)
                assert(n0 >= 99 and mark(1434) == TODAY - 1 and not passOf(1434), ("test setup: %s - %d pieces went, the zone closed"):format(wd[1], n0))
                for _, len in ipairs({ 1, 3, 25 }) do
                    for from = 1, steps do
                        local got = driven(wd[2], from, len, wd[3])
                        local okKeys, _, nn = pcall(keysOf, got)
                        cases = cases + 1
                        if not okKeys or nn ~= n0 or mark(1434) ~= TODAY - 1 or passOf(1434) then
                            bad[#bad + 1] = ("%s, gone for %d from call %d: %s of %d%s"):format(wd[1], len, from, okKeys and nn or "a key twice", n0,
                                mark(1434) == TODAY - 1 and "" or ", no mark")
                        end
                    end
                end
            end
            assert(#bad == 0, ("the size gone for a moment: %d of %d moments lose pieces - %s"):format(#bad, cases, table.concat(bad, "; ", 1, math.min(#bad, 6))))
        end)

    elseif part == "rest" then
        -- (Codex' check of 0.2.6-teilen2, V1) What rest holds and may go again takes its step as any piece does; and
        -- what may go as first work goes before any second phase's message - also when it waits in the rest of a
        -- pass that is in its second phase. With the own sender code not known a piece is step 1.
        run(function()
            local k1, k2, k3 = key(1, 2, 5), key(2, 2, 5), key(3, 2, 5)
            -- 1. Codex' probe: a piece left out (touched) is in rest; a new day and session - now two others have
            -- confirmed it: step 2. It is put back, not sent from rest in the first phase.
            local e = { [k1] = pack(100, 0, TODAY - 5), [k2] = pack(100, 0, TODAY - 5), [k3] = pack(100, 0, TODAY - 5) }
            setup({ [1434] = e }, TODAY)
            look()
            touched[k1] = true
            local m = pump()
            assert(m and m.steps == 2 and has(passOf(1434).rest, k1), "test setup: two sent, the touched piece in rest")
            touched[k1] = nil
            TODAY = TODAY + 1
            S.Reset()
            R.Reset()
            confirm(1434, k1, { B, C })
            look()
            assert(S.Tier(1434, k1, e[k1]) == 2, "test setup: the piece is step 2 now")
            local all = drain()
            assert(#all == 1 and all[1].later and not all[1].fromRest and all[1].keys[1] == k1,
                ("a piece of rest that is step 2 goes in the second phase, not from rest in the first (%d messages, later %s, from rest %s)"):format(#all, tostring(all[1] and all[1].later), tostring(all[1] and all[1].fromRest)))
            assert(mark(1434) and passOf(1434) == nil, "the zone closed")
            -- ... a piece of rest that is step 1 goes from rest, as before
            e = { [k1] = pack(100, 0, TODAY - 5), [k2] = pack(100, 0, TODAY - 5) }
            setup({ [1434] = e }, TODAY)
            look()
            touched[k1] = true
            m = pump()
            touched[k1] = nil
            S.Reset()
            m = pump()
            assert(m and m.fromRest and not m.later and m.keys[1] == k1, "a piece of rest that is not confirmed goes from rest")
            -- 2. two passes in their second phase are saved: zone 1434 with pieces put back; zone 1435 with pieces put
            -- back and one piece in rest that may go again and is not confirmed. That piece is first work: it goes
            -- before any message of a second phase - of either zone.
            local z = { [1434] = {}, [1435] = {} }
            for x = 0, 4 do
                z[1434][key(x, 2, 5)] = pack(100, 0, TODAY - 5)
                z[1435][key(x, 2, 5)] = pack(100, 0, TODAY - 5)
            end
            local kR = key(9, 2, 5)
            z[1435][kR] = pack(100, 0, TODAY - 5)
            setup(z, TODAY)
            for zone = 1434, 1435 do
                for x = 0, 4 do confirm(zone, key(x, 2, 5), { B, C }) end
            end
            look()
            touched[kR] = true
            ns.db.waysDay = { day = TODAY, steps = S.LIMITS.daySteps } -- (the day is full: nothing goes yet)
            work()
            assert(passOf(1434).phase == 2 and passOf(1435).phase == 2 and has(passOf(1435).rest, kR) and laterN(1434) == 5 and laterN(1435) == 5,
                "test setup: two passes in their second phase, a piece in the rest of the second")
            touched[kR] = nil
            TODAY = TODAY + 1
            S.Reset()
            R.Reset()
            look()
            all = drain()
            assert(#all == 3, "three messages - the rest's piece and two second phases - not " .. #all)
            assert(all[1].zone == 1435 and all[1].fromRest and not all[1].later and all[1].keys[1] == kR,
                ("the piece of rest goes first (the first message: zone %d, from rest %s, later %s)"):format(all[1].zone, tostring(all[1].fromRest), tostring(all[1].later)))
            assert(all[2].later and all[3].later, "then the second phases")
            -- 3. the own sender code is not known: a piece with two codes in the store, one of them the own, must not
            -- count as confirmed by two others - with the code not known every piece is step 1
            for _, case in ipairs({ { ME, B }, { B, C } }) do
                e = { [k1] = pack(100, 0, TODAY - 5), [k2] = pack(100, 0, TODAY - 5) }
                setup({ [1434] = e }, TODAY)
                confirm(1434, k1, case)
                look()
                W.SelfID = function() return nil end
                m = pump()
                assert(m and not m.later and has(m.keys, k1) and laterN(1434) == 0, ("the own code not known, the codes %d and %d stored: step 1"):format(case[1], case[2]))
            end
            -- 4. (0.2.6-teilen5) the same for a pass that RESTS: four passes in their second phase, three hold the
            -- places, the fourth rests - and has a piece in rest that may go again and is not confirmed. That piece
            -- is first work too: it goes before any second phase's message, though its pass has no place. The pass
            -- keeps resting: its pieces put back wait for a place as before.
            z = {}
            for zone = 1434, 1437 do
                z[zone] = {}
                for x = 0, 4 do z[zone][key(x, 2, 5)] = pack(100, 0, TODAY - 5) end
            end
            z[1437][kR] = pack(100, 0, TODAY - 5)
            setup(z, TODAY)
            look()
            ns.db.waysPass = {}
            for zone = 1434, 1437 do
                local later = {}
                for x = 0, 4 do later[#later + 1] = key(x, 2, 5) end
                ns.db.waysPass[zone] = { cut = TODAY, cursor = 1024 * 1024 * 9, rest = {}, phase = 2, later = later }
            end
            ns.db.waysPass[1437].rest = { kR }
            ns.db.waysPass[1437].resting = true
            m = pump()
            assert(m and m.zone == 1437 and m.fromRest and not m.later and m.keys[1] == kR,
                ("the piece in the rest of a resting pass goes first (the first message: zone %s, from rest %s, later %s)"):format(tostring(m and m.zone), tostring(m and m.fromRest), tostring(m and m.later)))
            assert(passOf(1437) and passOf(1437).resting and laterN(1437) == 5 and #passOf(1437).rest == 0, "the resting pass rests on: its pieces put back wait, its rest is empty")
            all = drain()
            n = 0
            for _, o in ipairs(all) do
                assert(o.later, "after the rest's piece only second phases")
                n = n + o.steps
            end
            assert(n == 20 and not passOf(1437) and mark(1437) == TODAY - 1, ("the four zones' pieces put back go, the resting pass takes a free place and closes (%d of 20 steps)"):format(n))
        end)

    elseif part == "reride" then
        -- (Codex' check of 0.2.6-teilen2, V2) A piece put back is ridden again before it was sent. It went twice,
        -- byte for byte the same: the old pass sent the new value from its list and closed with its old mark, the
        -- next pass took the same value again. A piece written after the pass began is not this pass's any more - it
        -- comes with the next one: once for that ride. A ride after that makes it due again.
        run(function()
            local k = key(10, 2, 5)
            local function count()
                local n = 0
                for i = 1, 6 do
                    S.Reset()
                    R.Reset()
                    look()
                    for _, m in ipairs(drain()) do
                        if has(m.keys, k) then n = n + 1 end
                    end
                    TODAY = TODAY + 1
                end
                return n
            end
            -- 1. Codex' probe: put back, ridden again today before the second phase sent it
            setup({ [1434] = { [k] = pack(100, 0, TODAY - 5) } }, TODAY)
            confirm(1434, k, { B, C })
            look()
            work()
            assert(passOf(1434).phase == 2 and laterN(1434) == 1, "test setup: the piece put back")
            ns.db.paths.zones[1434].e[k] = pack(100, 0, TODAY, 3) -- (ridden again today: another count, today's day)
            touched[k] = true
            assert(pump() == nil, "ridden today: it waits")
            touched[k] = nil
            TODAY = TODAY + 1
            local n = count()
            assert(n == 1, ("a piece put back and ridden again before it went: sent %d times in the six days after (once for that ride)"):format(n))
            -- ... a ride after that makes it due again: once more
            ns.db.paths.zones[1434].e[k] = pack(100, 0, TODAY - 1, 4)
            n = count()
            assert(n == 1, "a later ride: due again, once - not " .. n)
            -- 2. the same with a piece of a first phase's message made and not sent: ridden again, it went from rest
            -- and with the next pass again
            local k2 = key(20, 2, 5)
            setup({ [1434] = { [k] = pack(100, 0, TODAY - 5), [k2] = pack(100, 0, TODAY - 5) } }, TODAY)
            look()
            work()
            assert(S.queue[1] and has(S.queue[1].keys, k), "test setup: a message with the piece is made")
            ns.db.paths.zones[1434].e[k] = pack(100, 0, TODAY, 3)
            touched[k] = true
            local m = pump()
            assert(m and has(m.keys, k2) and not has(m.keys, k), "test setup: the message goes without the piece ridden again")
            touched[k] = nil
            TODAY = TODAY + 1
            n = count()
            assert(n == 1, ("a piece of a message made and ridden again before it went: sent %d times (once for that ride)"):format(n))
        end)

    elseif part == "dense" then
        -- (Codex' check of 0.2.6-teilen2, V4) The load test with the due pieces side by side: 2,000 due pieces in four
        -- rows of 500 among 8,000 own pieces, the foreign store full (at its limit), and the addon's own functions for the
        -- state (W.State), the own sender code (W.SelfID) and the touch (W.WasTouched) - a look at 64 keys in a row
        -- takes the step of every one of them. No frame of WaysSync above 0.5 ms by the thread's CPU time, the JIT off,
        -- the collector held; two series of five runs each case.
        local ffi = require("ffi")
        pcall(ffi.cdef, "int QueryPerformanceCounter(int64_t *); int QueryPerformanceFrequency(int64_t *);")
        pcall(ffi.cdef, "void *GetCurrentThread(void); int QueryThreadCycleTime(void *, uint64_t *);")
        local qc, cyc, me = ffi.new("int64_t[1]"), ffi.new("uint64_t[1]"), ffi.C.GetCurrentThread()
        ffi.C.QueryPerformanceFrequency(qc)
        local freq = tonumber(qc[0])
        local function Wall() ffi.C.QueryPerformanceCounter(qc) return tonumber(qc[0]) * 1000 / freq end
        local function Cycles() ffi.C.QueryThreadCycleTime(me, cyc) return tonumber(cyc[0]) end
        local perMs = 0
        for _ = 1, 10 do
            local w0, c0 = Wall(), Cycles()
            while Wall() - w0 < 20 do end
            local r = (Cycles() - c0) / (Wall() - w0)
            if r > perMs then perMs = r end
        end
        local jitOn = jit and jit.status and jit.status()
        local keepClock = S.clock
        -- the real saved data and the real state: what this part changes of it, as it was
        local db = keep.db
        local sync = db.sync
        local was = { paths = db.paths, pass = db.waysPass, shared = db.waysShared, day = db.waysDay, foreign = db.waysForeign,
            shareOff = db.waysShareOff, useOff = db.waysUseOff, collector = db.waysCollector, notices = db.waysShareNotices,
            enabled = sync.enabled, public = sync.public, chan = GetChannelName, full = UnitFullName }
        local ok, err = pcall(function()
            GetChannelName = function(name) if name == "GathercraftSync" then return 7, name end return 0 end
            UnitFullName = function(u) if u == "player" then return "Test Player", "Forever" end end
            ns.PathsGrid = function(id) if id >= 1434 and id <= 1441 then return 512, 64 end end
            ns.PathsToday = function() return TODAY end
            ns.Print = function() end
            sync.enabled, sync.public = true, true
            db.waysShareOff, db.waysUseOff, db.waysCollector = nil, nil, nil
            db.waysShareNotices = { [ns.PlayerKey()] = time() - 100000 }
            -- (the frames' clock is the test's own: no timer of the mock runs, Sync.lua's send tick takes nothing; five
            -- minutes after the login)
            -- (far on: a step before may have left the login's time on a clock of its own - five minutes after
            -- the login in any case, and nothing of the session is touched for the steps after this one)
            clockAt = clockAt + 1000000
            GetTime = function() return keep.getTime() + clockAt end
            local st = W.State()
            assert(st.send and st.useForeign and W.SelfID(), ("test setup: the real state sends and uses shared ways, the own code is known (send %s, use %s, code %s; enabled %s, public %s, joined %s, share %s)"):format(
                tostring(st.send), tostring(st.useForeign), tostring(W.SelfID()), tostring(st.enabled), tostring(st.public), tostring(st.joined), tostring(st.share)))
            -- (0.2.6-teilen5) What the times below depend on, counted - the same on every machine: whether the store
            -- can be read (R.Job, R.Usable - and with it the state and the own sender code, asked at the same place)
            -- is asked once for a bite of work, not for every key. The due rows side by side, all confirmed: before,
            -- each of the 2,000 steps taken asked anew (2,000 asks and more); a bite takes 16 steps at the most now.
            -- (The times alone were not red on the sender before on every machine: 0.32 to 0.40 ms here.)
            do
                local e, due = {}, {}
                for y = 2, 17 do
                    for x = 0, 499 do
                        local k = key(x, y, 5)
                        if y >= 6 and y <= 9 then
                            e[k] = pack(100, 0, TODAY - 5)
                            due[#due + 1] = k
                        else
                            e[k] = pack(100, 0, TODAY - 50)
                        end
                    end
                end
                db.paths = { zones = { [1434] = { n = 8000, e = e } } }
                db.waysPass, db.waysDay, db.waysForeign = nil, nil, nil
                db.waysShared = { [1434] = TODAY - 20 }
                R.Reset()
                S.Reset()
                for _, k in ipairs(due) do confirm(1434, k, { B, C }) end
                look()
                local real = { state = W.State, self = W.SelfID, job = R.Job, usable = R.Usable, confirmed = R.Confirmed }
                local n = { state = 0, self = 0, job = 0, usable = 0, confirmed = 0 }
                W.State = function(...) n.state = n.state + 1 return real.state(...) end
                W.SelfID = function(...) n.self = n.self + 1 return real.self(...) end
                R.Job = function(...) n.job = n.job + 1 return real.job(...) end
                R.Usable = function(...) n.usable = n.usable + 1 return real.usable(...) end
                R.Confirmed = function(...) n.confirmed = n.confirmed + 1 return real.confirmed(...) end
                local steps, frames = 0, 0
                local okCount, errCount = pcall(function()
                    for f = 1, 4000 do
                        clockAt = clockAt + 1 / 60
                        S.Frame()
                        frames = f
                        if S.LaterAll() >= 2000 then break end
                    end
                end)
                W.State, W.SelfID, R.Job, R.Usable, R.Confirmed = real.state, real.self, real.job, real.usable, real.confirmed
                assert(okCount, errCount)
                steps = n.confirmed
                env.note("MEASURE smart dense asks", ("%d steps taken in %d frames; asked: store busy %d, store readable %d, state %d, own code %d"):format(
                    steps, frames, n.job, n.usable, n.state, n.self))
                assert(S.LaterAll() >= 2000 and steps >= 2000, ("test setup: the 2,000 due pieces were looked at and put back (%d put back, %d steps taken)"):format(S.LaterAll(), steps))
                assert(n.job * 4 <= steps and n.usable * 4 <= steps, ("asked for every key, not once for a bite of work: %d steps taken, the store asked %d and %d times (a quarter of the steps at the most)"):format(
                    steps, n.job, n.usable))
            end
            local results = {}
            for series = 1, 2 do
                for _, case in ipairs({ "all due pieces confirmed", "every third confirmed, W coming" }) do
                    local cpuMost, wallMost, over, frames, apart = 0, 0, 0, 0, 0
                    for rep = 1, 5 do
                        -- 8,000 own pieces in 16 rows of 500; the rows 5 to 8 are due, the others sent long ago
                        local e, due = {}, {}
                        for y = 2, 17 do
                            for x = 0, 499 do
                                local k = key(x, y, 5)
                                if y >= 6 and y <= 9 then
                                    e[k] = pack(100, 0, TODAY - 5)
                                    due[#due + 1] = k
                                else
                                    e[k] = pack(100, 0, TODAY - 50)
                                end
                            end
                        end
                        table.sort(due)
                        assert(#due == 2000)
                        db.paths = { zones = { [1434] = { n = 8000, e = e } } }
                        db.waysPass, db.waysDay, db.waysForeign = nil, nil, nil
                        db.waysShared = { [1434] = TODAY - 20 }
                        R.Reset()
                        S.Reset()
                        for i, k in ipairs(due) do
                            if case == "all due pieces confirmed" or i % 3 == 0 then confirm(1434, k, { B, C }) end
                        end
                        local fill = R.LIMITS.total - R.Total()
                        local z, x, y = 1435, 0, 2
                        while fill > 0 do
                            R.Put(z, key(x, y, 5), B, 100, true, TODAY)
                            fill = fill - 1
                            x = x + 1
                            if x == 500 then x, y = 0, y + 1 end
                            if y == 18 then z, y = z + 1, 2 end
                        end
                        look()
                        assert(R.Total() == R.LIMITS.total, "test setup: the store full: " .. R.Total())
                        local incoming = {}
                        if case ~= "all due pieces confirmed" then
                            for i = 1, 10 do
                                local mk, mv = {}, {}
                                for s = 0, 59 do
                                    local k = key(s + 60 * (i % 5), 2 + i, 5)
                                    mk[#mk + 1], mv[k] = k, pack(100, 0, TODAY - 5)
                                end
                                incoming[i] = assert(S.Make(1436, mk, mv, 0, false, mk[#mk])).text
                            end
                        end
                        S.clock = Wall
                        if jit and jit.off then
                            jit.off()
                            jit.flush()
                        end
                        collectgarbage("collect")
                        collectgarbage("stop")
                        local sentLater, came, finished = 0, 0, false
                        local okRun, errRun = pcall(function()
                            for f = 1, 20000 do
                                clockAt = clockAt + 1 / 60
                                local w0, c0 = Wall(), Cycles()
                                if incoming[1] and f % 61 == 0 and came < #incoming then
                                    came = came + 1
                                    if R.Arrive(GetTime()) then R.Offer(incoming[came], 100 + came, nil, GetTime(), R.Stamp(GetTime())) end
                                end
                                S.Frame()
                                if f % 60 == 0 then
                                    coord = coord + 61
                                    local text = S.Take(coord)
                                    if text then
                                        local later = false
                                        for i = 1, #S.queue do if S.queue[i].text == text then later = S.queue[i].later == true end end
                                        S.Result(true, coord)
                                        if later then sentLater = sentLater + 1 end
                                    end
                                end
                                local wall, cpu = Wall() - w0, (Cycles() - c0) / perMs
                                if wall > 0.5 and wall - cpu >= 0.1 then
                                    apart = apart + 1
                                elseif wall > wallMost then
                                    wallMost = wall
                                end
                                if cpu > cpuMost then cpuMost = cpu end
                                if cpu > 0.5 then over = over + 1 end
                                if sentLater >= 2 and came >= #incoming and R.Waiting() == 0 and not R.Job() then
                                    finished, frames = true, f
                                    break
                                end
                            end
                        end)
                        collectgarbage("restart")
                        if jitOn and jit and jit.on then jit.on() end
                        S.clock = keepClock
                        assert(okRun, errRun)
                        assert(finished, case .. ": test setup: two messages of the second phase never went")
                    end
                    results[#results + 1] = { case = case, series = series, cpu = cpuMost, over = over }
                    -- (the numbers first: the mock cuts a note at a fixed length. 2,000 due pieces in four rows of 8,000,
                    -- the store full at its limit, the real state and code, 5 runs)
                    env.note("MEASURE smart dense", ("s%d %s: %.3f ms CPU, %.3f wall, %d over 0.5 ms, %d apart, %d frames"):format(
                        series, case == "all due pieces confirmed" and "all confirmed" or "third + W", cpuMost, wallMost, over, apart, frames))
                end
            end
            for _, r in ipairs(results) do
                assert(r.over == 0, ("series %d, %s: %d frames of WaysSync over 0.5 ms by the CPU time, the most %.3f ms"):format(r.series, r.case, r.over, r.cpu))
            end
        end)
        S.clock = keepClock
        GetChannelName, UnitFullName = was.chan, was.full
        db.paths, db.waysPass, db.waysShared, db.waysDay, db.waysForeign = was.paths, was.pass, was.shared, was.day, was.foreign
        db.waysShareOff, db.waysUseOff, db.waysCollector, db.waysShareNotices = was.shareOff, was.useOff, was.collector, was.notices
        sync.enabled, sync.public = was.enabled, was.public
        restore()
        if not ok then error(err, 0) end

    elseif part == "room" then
        run(function()
            -- (Codex' check of 0.2.6-teilen2, N1; F2.2 P1) A message of a second phase is not even put together
            -- without room to send it: the day's account full, or not enough of it left; the window full of
            -- messages, or of steps. Before, it was made and waited in the queue - work done ahead. Nothing is made
            -- here means: in no bite a job of a second phase, no message of one in the queue. The pieces stay in the
            -- list, the pass stays open, and with room again the message is made and goes.
            local function quiet(what)
                for _ = 1, 400 do
                    S.Work(64)
                    local j = S.Job()
                    assert(not (j and j.later), what .. ": a message of the second phase is being put together")
                    for i = 1, #S.queue do assert(not S.queue[i].later, what .. ": a message of the second phase was put together and waits") end
                    clockAt = clockAt + 0.02
                end
            end
            local e1 = {}
            for x = 0, 19 do e1[key(x, 2, 5)] = pack(100, 0, TODAY - 5) end
            local function world()
                setup({ [1434] = e1 }, TODAY)
                for k in pairs(e1) do confirm(1434, k, { B, C }) end
                look()
            end
            -- 1. the day is full (Codex' case: 4,800 of 4,800)
            world()
            ns.db.waysDay = { day = TODAY, steps = S.LIMITS.daySteps }
            -- (... and the list is not even looked through: no piece is asked for while the pass is in its second phase)
            local asked = 0
            W.WasTouched = function(_, k)
                local pass = passOf(1434)
                if pass and pass.phase == 2 then asked = asked + 1 end
                return touched[k] == true
            end
            quiet("the day full")
            assert(asked == 0, ("the day full: %d pieces of the list looked at"):format(asked))
            assert(pump() == nil and #S.queue == 0 and not S.Job(), "the day full: nothing goes, nothing waits made")
            local p = passOf(1434)
            assert(p and p.phase == 2 and laterN(1434) == 20, "the day full: the pass stays open in its second phase, its 20 pieces in the list")
            assert(ns.db.waysDay.steps == S.LIMITS.daySteps, "the day full: nothing booked")
            TODAY = TODAY + 1
            local m = pump()
            assert(m and m.later and m.steps == 20, "the next day: the message is put together and goes")
            work()
            assert(not passOf(1434) and laterN(1434) == 0, "... and the pass closes")
            -- 2. 10 steps of the day left, 20 to send: not put together either (the message would not fit)
            world()
            ns.db.waysDay = { day = TODAY, steps = S.LIMITS.daySteps - 10 }
            quiet("10 steps of the day left")
            assert(pump() == nil and #S.queue == 0 and not S.Job() and laterN(1434) == 20, "10 steps of the day left: the 20 wait in the list, nothing made")
            -- ... 20 left: it fits exactly, it is made and goes
            ns.db.waysDay.steps = S.LIMITS.daySteps - 20
            m = pump()
            assert(m and m.later and m.steps == 20 and ns.db.waysDay.steps == S.LIMITS.daySteps, "20 steps of the day left: the 20 go")
            -- 3. the window has no room for its steps: 230 of 240 used by a first phase, 20 to send
            world()
            local e0 = {}
            for x = 0, 229 do e0[key(x, 5, 5)] = pack(100, 0, TODAY - 5) end
            ns.db.paths.zones[1436] = { n = 230, e = e0 }
            local t0 = coord + 1000
            local a = pump(t0)
            assert(a and a.zone == 1436 and not a.later, "test setup: the first message in the window")
            local used, sentN = a.steps, 1
            if used < 230 then
                local b = pump(t0 + 1)
                assert(b and b.zone == 1436 and used + b.steps == 230, "test setup: the second message in the window")
                sentN = 2
            end
            assert(sentN < S.LIMITS.windowMsgs, "test setup: the window has room for one more message")
            quiet("230 of 240 steps of the window used")
            assert(pump(t0 + 3) == nil and #S.queue == 0 and not S.Job() and laterN(1434) == 20, "230 of 240 steps used: the 20 wait in the list, nothing made")
            m = pump(t0 + 70)
            assert(m and m.later and m.zone == 1434 and m.steps == 20, "the window free again: the message is put together and goes")
            -- 4. the window has no room for a message: three messages of first phases in it (15 steps in all)
            world()
            for zone = 1435, 1437 do
                local e = {}
                for x = 0, 4 do e[key(x, 5, 5)] = pack(100, 0, TODAY - 5) end
                ns.db.paths.zones[zone] = { n = 5, e = e }
            end
            t0 = coord + 1000
            for i = 0, 2 do
                local f = pump(t0 + i)
                assert(f and not f.later and f.steps == 5, "test setup: three messages of first phases in the window")
            end
            quiet("three messages in the window")
            assert(pump(t0 + 3) == nil and #S.queue == 0 and not S.Job() and laterN(1434) == 20, "three messages in the window: the 20 wait in the list, nothing made")
            m = pump(t0 + 70)
            assert(m and m.later and m.zone == 1434 and m.steps == 20, "the window free again: the message is put together and goes")
            -- 5. with room all along nothing waits: the message of the second phase is made at once (as before)
            world()
            work()
            local q = S.queue[1]
            assert(q and q.later and q.steps == 20, "room to send: the message of the second phase is made at once")
            -- 6. room for a part: only as many pieces are put together as fit now - 50 to send, 30 of the day left:
            -- 30 go today, 20 stay in the list and go the next day
            local e5 = {}
            for x = 0, 49 do e5[key(x, 2, 5)] = pack(100, 0, TODAY - 5) end
            local function world5()
                setup({ [1434] = e5 }, TODAY)
                for k in pairs(e5) do confirm(1434, k, { B, C }) end
                look()
            end
            world5()
            ns.db.waysDay = { day = TODAY, steps = S.LIMITS.daySteps - 30 }
            m = pump()
            assert(m and m.later and m.steps == 30 and ns.db.waysDay.steps == S.LIMITS.daySteps, "30 steps of the day left, 50 to send: 30 go - " .. tostring(m and m.steps))
            quiet("the day full after the part")
            assert(pump() == nil and laterN(1434) == 20, "... and 20 stay in the list")
            TODAY = TODAY + 1
            m = pump()
            assert(m and m.later and m.steps == 20 and laterN(1434) == 0, "the next day: the other 20 go")
            -- ... and in the window: 200 of 240 steps used, 50 to send - 40 go now, 10 when the window is free
            world5()
            e0 = {}
            for x = 0, 199 do e0[key(x, 5, 5)] = pack(100, 0, TODAY - 5) end
            ns.db.paths.zones[1436] = { n = 200, e = e0 }
            t0 = coord + 1000
            a = pump(t0)
            assert(a and a.zone == 1436 and not a.later and a.steps == 200, "test setup: one message of 200 steps in the window")
            m = pump(t0 + 2)
            assert(m and m.later and m.steps == 40, "200 of 240 steps used, 50 to send: 40 go - " .. tostring(m and m.steps))
            quiet("the window full after the part")
            assert(pump(t0 + 3) == nil and laterN(1434) == 10, "... and 10 stay in the list")
            m = pump(t0 + 70)
            assert(m and m.later and m.steps == 10, "the window free again: the other 10 go")
            -- 7. a message holds fewer pieces than are gathered (its bytes): the pieces gathered beyond it do not
            -- ask for room - three messages of a second phase go in one window while their steps fit
            local e7, n7 = {}, 0
            for y = 2, 40, 2 do
                for x = 0, 500, 37 do
                    e7[key(x + y % 7, y, (x + y) % 8)] = pack(100, 0, TODAY - 5)
                    n7 = n7 + 1
                end
            end
            setup({ [1434] = e7 }, TODAY)
            for k in pairs(e7) do confirm(1434, k, { B, C }) end
            look()
            t0 = coord + 1000
            local m1 = pump(t0)
            assert(m1 and m1.later, "test setup: a message of the second phase")
            assert(m1.steps <= 110 and n7 >= 240, ("test setup: a message that holds fewer pieces than are gathered (%d of %d)"):format(m1.steps, n7))
            local m2 = pump(t0 + 1)
            assert(m2 and m2.later, ("a second message of the second phase in the same window (the first had %d steps)"):format(m1.steps))
            assert(m1.steps + m2.steps <= S.LIMITS.windowSteps, "the window's steps")
            -- 8. (Codex' check of 0.2.7-teilen6, R2-M2) "At least 20 steps or all" also holds for the message that
            -- goes: 50 to send, 20 of the day left - 20 are put together; one of them is ridden again before the
            -- message goes (it is the next pass's). Before: the message went with 19, 30 more could have gone. Now a
            -- piece moves up: 20 go, the day is full.
            local function small(change, left, what)
                world5()
                ns.db.waysDay = { day = TODAY, steps = S.LIMITS.daySteps - 20 }
                work()
                local made = S.queue[1]
                assert(made and made.later and made.steps == 20, "test setup: 20 of the 50 are put together")
                local k = made.keys[7]
                change(k)
                local sent = pump()
                assert(sent and sent.later and sent.steps == 20 and not has(sent.keys, k),
                    ("%s: %s steps went - at least 20, or all that may go"):format(what, tostring(sent and sent.steps)))
                assert(ns.db.waysDay.steps == S.LIMITS.daySteps and laterN(1434) == left, ("%s: the day full, %d left in the list (%d)"):format(what, left, laterN(1434)))
                TODAY = TODAY + 1
                local rest = drain()
                local _, n = keysOf(rest, true)
                assert(n == left and laterN(1434) == 0, ("%s: the next day the other %d go (%d)"):format(what, left, n))
            end
            small(function(k) ns.db.paths.zones[1434].e[k] = pack(100, 0, TODAY) end, 29, "one of the 20 ridden again")
            small(function(k)
                ns.db.paths.zones[1434].e[k] = nil
                ns.db.paths.zones[1434].n = ns.db.paths.zones[1434].n - 1
            end, 29, "one of the 20 taken out")
            -- ... a message that holds all that may go is sent smaller than 20: all 20 of the list put together, one
            -- ridden again - 19 go
            world()
            work()
            q = S.queue[1]
            assert(q and q.later and q.steps == 20, "test setup: the 20 are put together")
            ns.db.paths.zones[1434].e[q.keys[7]] = pack(100, 0, TODAY)
            m = pump()
            assert(m and m.later and m.steps == 19, "all of the list in the message, one ridden again: the 19 go - " .. tostring(m and m.steps))
            -- ... and 19 in the list with 19 steps of the day left: they go
            local e19 = {}
            for x = 0, 18 do e19[key(x, 2, 5)] = pack(100, 0, TODAY - 5) end
            setup({ [1434] = e19 }, TODAY)
            for k in pairs(e19) do confirm(1434, k, { B, C }) end
            look()
            ns.db.waysDay = { day = TODAY, steps = S.LIMITS.daySteps - 19 }
            m = pump()
            assert(m and m.later and m.steps == 19 and ns.db.waysDay.steps == S.LIMITS.daySteps, "19 in the list, 19 of the day left: they go")
            -- 9. (Codex' check of 0.2.7-teilen7, N1) "At least 20 steps or all" through every way a message gets
            -- smaller. The rule, asked of every message of a second phase at the moment it is handed to the channel:
            -- it has 20 steps at the least, or it holds every piece of the list that may go now (there, not touched,
            -- not of today). A message is cut by the room (window, day), by its bytes (the first W of the pieces
            -- gathered), and by pieces that fall out - taken out, ridden again, touched - while it is looked at
            -- (the job's first look), while it is made, or when it waits made. All of them, in turn and together.
            local function mayGo()
                local p, zz, c = passOf(1434), ns.db.paths.zones[1434], 0
                if p and type(p.later) == "table" then
                    for _, kk in ipairs(p.later) do
                        local v = zz and zz.e[kk]
                        if v and not touched[kk] and v % 16384 <= TODAY - 1 then c = c + 1 end
                    end
                end
                return c
            end
            local broken
            local function send()
                work()
                coord = coord + 61
                local text
                for _ = 1, 3 do
                    text = S.Take(coord)
                    if text then break end
                    work()
                end
                if not text then return nil end
                local msg = S.queue[1]
                for i = 1, #S.queue do if S.queue[i].text == text then msg = S.queue[i] end end
                local copy = { steps = msg.steps, later = msg.later, keys = {} }
                for i, kk in ipairs(msg.keys) do copy.keys[i] = kk end
                local can = mayGo()
                if msg.later and msg.steps < 20 and msg.steps ~= can and not broken then
                    broken = ("%d steps went, %d may go"):format(msg.steps, can)
                end
                S.Result(true, coord)
                return copy
            end
            local function sendAll()
                local msgs = {}
                for _ = 1, 1000 do
                    local sm = send()
                    if not sm then break end
                    msgs[#msgs + 1] = sm
                end
                return msgs
            end
            -- (pieces apart from each other: a chain each, 41 of them fill a W)
            local function apart(count)
                local t = {}
                for i = 0, count - 1 do t[key(1 + 4 * (i % 50), 2 + math.floor(i / 50), 5)] = pack(100, 0, TODAY - 5) end
                return t
            end
            local OPS = {
                out = function(kk)
                    local zz = ns.db.paths.zones[1434]
                    zz.e[kk] = nil
                    zz.n = zz.n - 1
                end,
                ridden = function(kk) ns.db.paths.zones[1434].e[kk] = pack(100, 0, TODAY) end,
                touched = function(kk) touched[kk] = true end,
            }
            local WORLDS = {
                { "100 apart, the day free", 100, 0 },
                { "50 apart, 20 of the day left", 50, 20 },
                { "30 apart, the day free", 30, 0 },
                { "60 apart, 45 of the day left", 60, 45 },
            }
            local badCuts, nCuts = {}, 0
            for _, wd in ipairs(WORLDS) do
                for _, moment in ipairs({ "made", "check", "make" }) do
                    for opName, op in pairs(OPS) do
                        local tried, cutAt = {}, 1
                        -- (the cuts: by the number of keys the message or the job holds - found in the first run)
                        local cuts = { 1 }
                        while cuts[cutAt] do
                            local cut = cuts[cutAt]
                            cutAt = cutAt + 1
                            local t = apart(wd[2])
                            setup({ [1434] = t }, TODAY)
                            for kk in pairs(t) do confirm(1434, kk, { B, C }) end
                            look()
                            if wd[3] > 0 then ns.db.waysDay = { day = TODAY, steps = S.LIMITS.daySteps - wd[3] } end
                            broken = nil
                            local list
                            if moment == "made" then
                                work()
                                assert(S.queue[1] and S.queue[1].later, "test setup: a message of the second phase waits made")
                                list = S.queue[1].keys
                            else
                                local g = 0
                                while not (S.Job() and S.Job().later and (moment == "check" or S.Job().phase == "make")) do
                                    g = g + 1
                                    assert(g < 100000 and not S.queue[1], "test setup: no message of the second phase is being made")
                                    S.Work(64)
                                end
                                list = moment == "check" and S.Job().keys or S.Job().m.keys
                            end
                            local count = #list
                            if not tried.set then
                                tried.set = true
                                for _, c in ipairs({ 2, 21, 22, count - 20, count - 19, count - 1, count }) do
                                    local known = false
                                    for _, c0 in ipairs(cuts) do known = known or c0 == c end
                                    if c >= 1 and c <= count and not known then cuts[#cuts + 1] = c end
                                end
                            end
                            local picked = {}
                            for i = 1, cut do picked[i] = list[i] end
                            for _, kk in ipairs(picked) do op(kk) end
                            local msgs = sendAll()
                            TODAY = TODAY + 1
                            look() -- (the foreign store's own work of the new day: a piece's step can be asked again)
                            for _, sm in ipairs(sendAll()) do msgs[#msgs + 1] = sm end
                            local okKeys, seen, n = pcall(keysOf, msgs)
                            -- (a piece ridden again is the next pass's: it leaves the list and goes the next day, in
                            -- that pass - once; one taken out never goes; one touched waits in the list)
                            local want = opName == "ridden" and wd[2] or wd[2] - cut
                            local leftWant = opName == "touched" and cut or 0
                            if opName == "ridden" then picked = {} end
                            local say
                            if not okKeys then say = "a piece went twice"
                            elseif broken then say = broken
                            elseif n ~= want then say = ("%d of %d went"):format(n, want)
                            elseif laterN(1434) ~= leftWant then say = ("%d left in the list, not %d"):format(laterN(1434), leftWant)
                            else
                                for _, kk in ipairs(picked) do if seen[kk] then say = "a piece that fell out went" end end
                            end
                            nCuts = nCuts + 1
                            if say then badCuts[#badCuts + 1] = ("%s, %d %s while %s: %s"):format(wd[1], cut, opName, moment, say) end
                            TODAY = TODAY - 1
                        end
                    end
                end
            end
            assert(#badCuts == 0, ("at least 20 steps or all: %d of %d cuts break it - %s"):format(#badCuts, nCuts, table.concat(badCuts, "; ", 1, math.min(#badCuts, 6))))
            -- 10. ... and the bytes alone: a long way whose chain crosses the keys' order. One way runs down the map
            -- (60 steps) and on along its lower edge (200): one chain. The first W of the pieces gathered is full of
            -- it (240 steps) - and holds only the first of the keys in order: the second, a piece of its own in the
            -- upper row, is not in it. Before, the message was that one step. Now a message of a second phase is not
            -- made smaller than 20 steps by its bytes: any 20 steps fit into one W (124 bytes at the most).
            local down = {}
            for y = 2, 61 do down[key(10, y, 7)] = pack(100, 0, TODAY - 5) end
            for x = 10, 209 do down[key(x, 62, 5)] = pack(100, 0, TODAY - 5) end
            down[key(300, 2, 5)] = pack(100, 0, TODAY - 5)
            setup({ [1434] = down }, TODAY)
            for kk in pairs(down) do confirm(1434, kk, { B, C }) end
            look()
            broken = nil
            local dm = sendAll()
            local _, dn = keysOf(dm, true)
            local least = math.huge
            for i = 1, #dm - 1 do if dm[i].steps < least then least = dm[i].steps end end
            assert(dn == 261 and not broken and least >= 20, ("a chain across the keys' order: every message of the second phase has 20 steps at the least (%s; the smallest %s; %d of 261)"):format(tostring(broken), tostring(least), dn))
            -- ... and 20 pieces apart from each other in a W of their own, with exactly 20 of the day left
            local t20 = apart(40)
            setup({ [1434] = t20 }, TODAY)
            for kk in pairs(t20) do confirm(1434, kk, { B, C }) end
            look()
            ns.db.waysDay = { day = TODAY, steps = S.LIMITS.daySteps - 20 }
            m = pump()
            assert(m and m.later and m.steps == 20 and #m.text <= 124, "20 pieces apart: one W of 124 bytes at the most - " .. tostring(m and #m.text))
            -- 11. "All" is said of the list as it was looked through. 25 pieces of the list are put together, all
            -- that may go; 30 more wait in rest (touched). They may go again and are put back into the list while
            -- the message waits; then 6 of the 25 are taken out: 19 are not "all" any more - 20 at the least go.
            -- (In the game a touched piece stays touched for the session; the mark is taken off here by hand.)
            local t11, hold11 = apart(55), {}
            setup({ [1434] = t11 }, TODAY)
            for kk in pairs(t11) do confirm(1434, kk, { B, C }) end
            for i = 25, 54 do
                local kk = key(1 + 4 * (i % 50), 2 + math.floor(i / 50), 5)
                touched[kk], hold11[#hold11 + 1] = true, kk
            end
            look()
            work()
            q = S.queue[1]
            assert(q and q.later and q.steps == 25 and #passOf(1434).rest == 30, "test setup: 25 put together, 30 in rest")
            for _, kk in ipairs(hold11) do touched[kk] = nil end
            for i = 1, 6 do OPS.out(q.keys[i]) end
            broken = nil
            local m11 = send()
            assert(m11 and m11.later and m11.steps >= 20 and not broken, ("pieces put back while the message waited: %s steps went (%s)"):format(tostring(m11 and m11.steps), tostring(broken)))
            local all11 = sendAll()
            all11[#all11 + 1] = m11
            local _, n11 = keysOf(all11)
            assert(n11 == 49 and not broken, ("... and all 49 go once (%d)"):format(n11))
            -- 12. (Codex' check of 0.2.7-teilen8, M1) ... and when the list only grows: 19 put together, all that may
            -- go; 30 more wait in rest (touched). They may go again and are put back while the message waits - none
            -- of its 19 keys changes (a piece ridden today elsewhere makes the sender look through rest again). The
            -- 19 are not "all" any more: before, 19 + 30 went. Now the list's count of changes is compared once
            -- more right before the message is handed on: it is put together anew, nothing booked.
            local t12, hold12 = apart(49), {}
            setup({ [1434] = t12 }, TODAY)
            for kk in pairs(t12) do confirm(1434, kk, { B, C }) end
            for i = 19, 48 do
                local kk = key(1 + 4 * (i % 50), 2 + math.floor(i / 50), 5)
                touched[kk], hold12[#hold12 + 1] = true, kk
            end
            look()
            work()
            q = S.queue[1]
            assert(q and q.later and q.steps == 19 and #passOf(1434).rest == 30, "test setup: 19 put together, 30 in rest")
            for _, kk in ipairs(hold12) do touched[kk] = nil end
            ns.db.paths.zones[1434].e[key(400, 30, 5)] = pack(100, 0, TODAY)
            ns.db.paths.zones[1434].n = 50
            work()
            assert(mayGo() == 49 and #passOf(1434).rest == 0, ("test setup: 49 of the list may go, none in rest (%d, %d)"):format(mayGo(), #passOf(1434).rest))
            broken = nil
            local m12 = send()
            assert(m12 and m12.later and m12.steps >= 20 and not broken, ("the list grew while the message of 19 waited: %s steps went (%s)"):format(tostring(m12 and m12.steps), tostring(broken)))
            assert(ns.db.waysDay.steps == m12.steps, "... and only what went is booked")
            local all12 = sendAll()
            all12[#all12 + 1] = m12
            local _, n12 = keysOf(all12, true)
            assert(n12 == 49 and not broken, ("... and all 49 go once (%d)"):format(n12))
            -- ... a message of 19 that IS all of the list goes as it is, also after the list was looked at again
            local t12b = apart(19)
            setup({ [1434] = t12b }, TODAY)
            for kk in pairs(t12b) do confirm(1434, kk, { B, C }) end
            look()
            work()
            assert(S.queue[1] and S.queue[1].later and S.queue[1].steps == 19, "test setup: the 19 of the list put together")
            broken = nil
            m = send()
            assert(m and m.later and m.steps == 19 and not broken, "19 that are all of the list: they go")
            -- 13. (Codex' check of 0.2.7-teilen8, P5) The minimum after a part is cut again by three quarters. 24
            -- pieces; the 22nd has a saved cost below 100 (damaged data: the recorder writes 100 at the least) - the
            -- encoder refuses it. No W of the 24; cut to 18 the message would be smaller than 20 while 21 good pieces
            -- are there. The first 20 go.
            local t13 = apart(24)
            t13[key(1 + 4 * 21, 2, 5)] = pack(99, 0, TODAY - 5)
            setup({ [1434] = t13 }, TODAY)
            for kk in pairs(t13) do confirm(1434, kk, { B, C }) end
            look()
            local m13 = pump()
            assert(m13 and m13.later and m13.steps == 20, ("a damaged piece among 24: the first message has %s steps, not 20"):format(tostring(m13 and m13.steps)))
        end)

    else
        error("unknown part: " .. tostring(part))
    end
end
