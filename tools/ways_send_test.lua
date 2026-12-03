-- Contracts for S4a-2: sending the ways (0.2.5-a3, concept F3 §4/§5, F4 §A/§B/§F, F4.1, F4.2, F4.3, F4.4).
-- Called by the smoke test with the part to run and the mock's helpers.
return function(part, env)
    local ns = env.ns
    local W, S = assert(ns.WaysSync, "W module missing"), assert(ns.WaysSend, "S4a-2 sender missing")
    -- (0.2.5 a6) a message under the ways' prefix is put in line when it comes and looked at by the work frame: here
    -- the line is looked at right after the handler, as the work frame of the same frame does
    do
        local fire0 = env.fire
        env = setmetatable({ fire = function(event, ...)
            fire0(event, ...)
            if event == "CHAT_MSG_ADDON" and S.Look then S.Look() end
        end }, { __index = env })
    end
    local function key(x, y, d) return (y * 1024 + x) * 9 + d end
    local function pack(cost, falls, day, count) return ((falls * 1024 + cost) * 256 + (count or 2)) * 16384 + day end
    local keep = { grid = ns.PathsGrid, today = ns.PathsToday, db = ns.db, touched = W.WasTouched }
    local touched = {}
    local function setup(zones, today)
        local all = {}
        for zone, e in pairs(zones) do
            local n = 0
            for _ in pairs(e) do n = n + 1 end
            all[zone] = { n = n, e = e }
        end
        ns.db = { paths = { zones = all } }
        ns.PathsGrid = function(id) if id == 1434 or id == 1435 or id == 1436 or id == 1437 then return 512, 32 end end
        ns.PathsToday = function() return today end
        W.WasTouched = function(_, k) return touched[k] == true end
        for k in pairs(S.work) do S.work[k] = nil end
    end
    local function restore()
        ns.PathsGrid, ns.PathsToday, ns.db, W.WasTouched = keep.grid, keep.today, keep.db, keep.touched
        for k in pairs(S.work) do S.work[k] = nil end
        for k in pairs(touched) do touched[k] = nil end
    end
    -- a batch in one go: the passes worked through, every message "sent"; returns them and what each pass said last
    local function run(today, maxMsgs, sendIt)
        local list = S.Begin(today) or {}
        local msgs, said = {}, {}
        for _, zone in ipairs(list) do
            local z = ns.db.paths.zones[zone]
            if z then
                local guard = 0
                while S.Prepare(zone, z, 7) > 0 do guard = guard + 1 assert(guard < 100000, "prepare never ends") end
            end
            local made, guard = 0, 0
            while made < (maxMsgs or 1000) do
                guard = guard + 1
                assert(guard < 100000, "the pass never ends")
                local msg, why = S.Next(zone, 0, today)
                if msg then
                    made = made + 1
                    msgs[#msgs + 1] = msg
                    if sendIt ~= false then S.Sent(msg) end
                elseif why ~= "more" then -- ("more": the look goes on in the next bite)
                    said[zone] = why
                    if why == "done" then S.Close(zone) end
                    break
                end
            end
        end
        return msgs, said
    end
    local function decoded(msgs)
        local seen = {}
        for _, m in ipairs(msgs) do
            assert(#m.text <= 250 and m.steps <= 240, ("a message of %d bytes and %d steps"):format(#m.text, m.steps))
            local zone, rows, count = W.Decode(m.text)
            assert(zone == m.zone and count == m.steps, "the message does not decode to its keys")
            for k in pairs(rows) do
                assert(not seen[k], "a key sent twice in one pass")
                seen[k] = true
            end
            for _, k in ipairs(m.keys) do assert(rows[k], "a key of the message is not in its text") end
        end
        return seen
    end
    local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
    -- the number n with fmt:format(n) == line, or nil (any of its numbers: a translation may have others first)
    local function numberIn(line, fmt)
        for d in tostring(line):gmatch("%d+") do
            local n = tonumber(d)
            if fmt:format(n) == line then return n end
        end
    end
    local function mark(z) return ns.db.waysShared and ns.db.waysShared[z] end
    local function passOf(z) return ns.db.waysPass and ns.db.waysPass[z] end

    if part == "passes" then
        local ok, err = pcall(function()
            -- 1. 300 pieces of day 50 in a row: messages of at most 240 steps and 250 bytes, every key once,
            -- the zone closed with the mark cut - 1; nothing in the saved data before the pass began
            local e = {}
            for x = 0, 299 do e[key(x, 2, 5)] = pack(100, 0, 50) end
            setup({ [1434] = e }, 100)
            assert(ns.db.waysPass == nil and ns.db.waysShared == nil, "saved data before a pass")
            local msgs, said = run(100)
            local seen = decoded(msgs)
            assert(#msgs == 2 and count(seen) == 300, ("300 pieces in %d messages, %d keys"):format(#msgs, count(seen)))
            assert(mark(1434) == 99 and passOf(1434) == nil, "the zone is not closed with cut - 1")
            -- the same zone again on the same day: marked up to yesterday - no pass, nothing sent
            msgs = run(100)
            assert(#msgs == 0 and passOf(1434) == nil, "a closed zone was sent again")
            -- a day later, a piece written yesterday (day 100): sent; the old ones not
            e[key(0, 3, 5)] = pack(100, 0, 100)
            ns.db.paths.zones[1434].n = 301
            msgs, said = run(101)
            seen = decoded(msgs)
            assert(#msgs == 1 and count(seen) == 1 and seen[key(0, 3, 5)] and mark(1434) == 100,
                ("only the new piece goes: %d messages, %d keys, mark %s, said %s, cut %s, cursor %s, work %s"):format(#msgs, count(seen), tostring(mark(1434)), tostring(said[1434]), tostring(passOf(1434) and passOf(1434).cut), tostring(passOf(1434) and passOf(1434).cursor), tostring(S.work[1434] and S.work[1434].phase .. "/" .. S.work[1434].n)))

            -- 2. a piece touched in this session is left out where it is seen: into rest; the pass stays open;
            -- in the next session (the touch set empty) it goes, and the zone closes
            e = {}
            for x = 0, 9 do e[key(x, 2, 5)] = pack(100, 0, 50) end
            setup({ [1434] = e }, 100)
            touched[key(4, 2, 5)] = true
            msgs, said = run(100)
            seen = decoded(msgs)
            assert(count(seen) == 9 and not seen[key(4, 2, 5)], "a touched piece was sent")
            local pass = passOf(1434)
            assert(pass and #pass.rest == 1 and pass.rest[1] == key(4, 2, 5) and said[1434] == "empty" and not mark(1434),
                "the touched piece is not in rest, or the zone closed")
            touched[key(4, 2, 5)] = nil
            S.Reset() -- (a new session begins with S.Reset at the login: what the last one knew of rest is gone, 0.2.5 a4)
            msgs = run(100)
            seen = decoded(msgs)
            assert(#msgs == 1 and count(seen) == 1 and seen[key(4, 2, 5)] and msgs[1].fromRest and mark(1434) == 99,
                "rest went first and the zone closed")

            -- 3. a zone whose due pieces are all touched: no message, all into rest, the cursor at the end, open
            e = {}
            for x = 0, 9 do e[key(x, 2, 5)] = pack(100, 0, 50) touched[key(x, 2, 5)] = true end
            setup({ [1434] = e }, 100)
            msgs, said = run(100)
            pass = passOf(1434)
            assert(#msgs == 0 and #pass.rest == 10 and pass.cursor == key(9, 2, 5) and said[1434] == "empty", "all touched: no message, all in rest")
            for k in pairs(touched) do touched[k] = nil end

            -- 4. rest full (500): the cursor stops before the 501st piece that would go into it - nothing skipped
            e = {}
            for x = 0, 509 do e[key(x, 2, 5)] = pack(100, 0, 50) touched[key(x, 2, 5)] = true end
            for x = 0, 99 do e[key(x, 4, 5)] = pack(100, 0, 50) end
            setup({ [1434] = e }, 100)
            msgs, said = run(100)
            pass = passOf(1434)
            assert(#msgs == 0 and #pass.rest == 500 and pass.cursor == key(499, 2, 5) and said[1434] == "wait",
                ("rest full: %d in rest, cursor %d, %s"):format(#pass.rest, pass.cursor, tostring(said[1434])))
            -- the next session: rest goes first (at most 240 a message), then the cursor goes on
            for k in pairs(touched) do touched[k] = nil end
            msgs = run(100)
            seen = decoded(msgs)
            assert(count(seen) == 610 and mark(1434) == 99, ("after the touch: %d of 610"):format(count(seen)))

            -- 5. pieces outside the zone's grid (the last column east): never sent, not left out; the zone closes
            e = {}
            for y = 0, 9 do e[key(511, y, 5)] = pack(100, 0, 50) end
            e[key(10, 2, 5)] = pack(100, 0, 50)
            setup({ [1434] = e }, 100)
            msgs = run(100)
            seen = decoded(msgs)
            assert(count(seen) == 1 and seen[key(10, 2, 5)] and mark(1434) == 99 and passOf(1434) == nil,
                "the grid's edge was sent or held the zone open")
            -- a zone of edge pieces only never hangs
            e = {}
            for y = 0, 9 do e[key(511, y, 5)] = pack(100, 0, 50) end
            setup({ [1434] = e }, 100)
            msgs = run(100)
            assert(#msgs == 0 and mark(1434) == 99 and passOf(1434) == nil, "a zone of edge pieces only hangs")

            -- 6. a key in rest that is gone leaves rest (F4.2 Nr. 1); not left out
            e = {}
            for x = 0, 4 do e[key(x, 2, 5)] = pack(100, 0, 50) end
            setup({ [1434] = e }, 100)
            touched[key(2, 2, 5)] = true
            run(100)
            assert(#passOf(1434).rest == 1, "test setup: one key in rest")
            e[key(2, 2, 5)] = nil
            ns.db.paths.zones[1434].n = 4
            touched[key(2, 2, 5)] = nil
            msgs = run(100)
            assert(#msgs == 0 and mark(1434) == 99 and passOf(1434) == nil, "a gone key held rest")

            -- 7. rest locked (all of it touched) with free places: the cursor goes on all the same (F4.2 Nr. 2)
            e = {}
            for x = 0, 4 do e[key(x, 2, 5)] = pack(100, 0, 50) end
            setup({ [1434] = e }, 100)
            touched[key(0, 2, 5)] = true
            local list = S.Begin(100)
            local z = ns.db.paths.zones[1434]
            while S.Prepare(1434, z, 7) > 0 do end
            -- (rest gets the touched key while the cursor goes; sent are the other four)
            local m = S.Next(1434, 0, 100)
            assert(m and m.steps == 4 and #passOf(1434).rest == 1, "rest locked: the cursor did not go on")
            S.Sent(m)
            for k in pairs(touched) do touched[k] = nil end

            -- 8. the mark and cut: pieces up to the mark and from cut on are not due in this pass
            e = { [key(1, 2, 5)] = pack(100, 0, 40), [key(2, 2, 5)] = pack(100, 0, 60), [key(3, 2, 5)] = pack(100, 0, 100) }
            setup({ [1434] = e }, 100)
            ns.db.waysShared = { [1434] = 50 }
            msgs = run(100)
            seen = decoded(msgs)
            assert(count(seen) == 1 and seen[key(2, 2, 5)] and mark(1434) == 99, "the mark or cut was not kept")

            -- 9. at most 3 passes open at once; the others begin when one closes
            setup({ [1434] = { [key(1, 2, 5)] = pack(100, 0, 50) }, [1435] = { [key(1, 2, 5)] = pack(100, 0, 50) },
                [1436] = { [key(1, 2, 5)] = pack(100, 0, 50) }, [1437] = { [key(1, 2, 5)] = pack(100, 0, 50) } }, 100)
            list = S.Begin(100)
            assert(#list == 3 and list[1] == 1434 and list[3] == 1436, "more than 3 passes, or not in order")
            run(100) -- (the three close)
            run(100) -- (now the fourth begins)
            assert(mark(1437) == 99 and mark(1434) == 99, "the fourth zone never begins")
        end)
        restore()
        assert(ok, err)
    elseif part == "send" then
        -- Through Sync.lua's own send tick (one message every 1.2 s), with the switches as W.State() says
        local fire, advance = env.fire, env.advance
        local out, result = {}, 0
        local keepSend, keepState, keepEnabled, keepPublic = C_ChatInfo.SendAddonMessage, W.State, ns.db.sync.enabled, ns.db.sync.public
        local state = { send = true, generation = 1 }
        local ok, err = pcall(function()
            -- (what waits from before goes out first, then 5 s of quiet)
            advance(80)
            C_ChatInfo.SendAddonMessage = function(prefix, msg, chan, target)
                out[#out + 1] = { prefix = prefix, msg = msg, chan = chan, target = target, t = GetTime() }
                if type(result) == "function" then return result(prefix, msg) end
                return result
            end
            local db = ns.db
            local sync = db.sync
            local keepPaths, keepPass, keepShared, keepDay = db.paths, db.waysPass, db.waysShared, db.waysDay
            local today = ns.PathsToday()
            local function ways()
                local list = {}
                for _, o in ipairs(out) do if o.prefix == S.PREFIX then list[#list + 1] = o end end
                return list
            end
            local function pieces(zones)
                local all = {}
                for zone, e in pairs(zones) do
                    local n = 0
                    for _ in pairs(e) do n = n + 1 end
                    all[zone] = { n = n, e = e }
                end
                db.paths = { zones = all }
                db.waysPass, db.waysShared, db.waysDay = nil, nil, nil
                S.Reset()
            end
            ns.PathsGrid = function(id) if id >= 1434 and id <= 1437 then return 512, 32 end end
            W.State = function() return state end
            W.WasTouched = function(_, k) return touched[k] == true end
            sync.enabled, sync.public = true, true
            local inner, innerErr = pcall(function()
                -- 1. one zone of 300 pieces (two messages, 240 + 60 steps): the second waits for the 240 steps of
                -- the sliding 60 s - only under GathercraftW, only into the channel
                local e = {}
                for x = 0, 299 do e[key(x, 2, 5)] = pack(100, 0, today - 5) end
                pieces({ [1434] = e })
                advance(30)
                local w = ways()
                assert(#w == 1 and w[1].chan == "CHANNEL" and w[1].target == 5, ("after 30 s: %d ways messages"):format(#w))
                for _, o in ipairs(out) do assert(o.prefix ~= "Gathercraft" or o.msg:sub(1, 1) ~= "W", "a W under Gathercraft") end
                local first = w[1].t
                advance(28)
                assert(#ways() == 1, "the second message went inside the 60 s")
                advance(5)
                w = ways()
                assert(#w == 2 and w[2].t - first >= 60, ("the second message %.1f s after the first"):format((w[2] and w[2].t or 0) - first))
                assert(db.waysShared[1434] == today - 1 and db.waysDay.day == today and db.waysDay.steps == 300, "the zone closed, 300 steps booked")

                -- 2. three messages in the sliding 60 s at the most: four zones of a few pieces each
                out = {}
                local z4 = {}
                for zone = 1434, 1437 do
                    z4[zone] = {}
                    for x = 0, 4 do z4[zone][key(x, 2, 5)] = pack(100, 0, today - 5) end
                end
                pieces(z4)
                advance(30)
                w = ways()
                assert(#w == 3, ("three messages, not %d"):format(#w))
                local t1 = w[1].t
                advance(25)
                assert(#ways() == 3, "a fourth message inside the 60 s")
                advance(10)
                w = ways()
                assert(#w == 4 and w[4].t - t1 >= 60, "the fourth message did not go after the first left the window")

                -- 3. the day's account: 4,800 steps ((0.2.6-teilen1) 2,400 before); kept over /reload (S.Reset); another day: anew
                out = {}
                e = {}
                for x = 0, 19 do e[key(x, 2, 5)] = pack(100, 0, today - 5) end
                pieces({ [1434] = e })
                assert(S.LIMITS.daySteps == 4800, "the day's limit: 4,800 steps")
                db.waysDay = { day = today, steps = 4790 }
                advance(70)
                assert(#ways() == 0, "a message over the day's 4,800 steps went")
                S.Reset()
                advance(70)
                assert(#ways() == 0 and db.waysDay.steps == 4790, "the day's account is lost over /reload")
                local keepToday = ns.PathsToday
                ns.PathsToday = function() return today + 1 end
                advance(10)
                ns.PathsToday = keepToday
                assert(#ways() == 1 and db.waysDay.day == today + 1 and db.waysDay.steps == 20, "the next day it did not go")

                -- 4. success is the success value only: a number code, false, an error - not sent; 30 s to the
                -- next try, after 3 failures 10 min; nothing booked, the cursor not moved
                out = {}
                e = {}
                for x = 0, 9 do e[key(x, 2, 5)] = pack(100, 0, today - 5) end
                pieces({ [1434] = e })
                local codes = { 3, false, function() error("refused") end, 8 }
                local tries = 0
                result = function()
                    tries = tries + 1
                    local c = codes[tries]
                    if type(c) == "function" then return c() end
                    return c
                end
                advance(3)
                assert(tries == 1 and not db.waysDay and db.waysPass[1434].cursor == -1, "a failure was booked or moved the cursor")
                advance(25)
                assert(tries == 1, "a new try before 30 s")
                advance(7)
                assert(tries == 2, "no new try after 30 s")
                advance(33)
                assert(tries == 3, "the third try")
                advance(120)
                assert(tries == 3, "a try within the 10 min pause after three failures")
                advance(500)
                assert(tries == 4, "no try after the pause")
                result = 0
                advance(40)
                assert(db.waysDay and db.waysDay.steps == 10 and db.waysShared[1434] == today - 1, "the success after the failures")

                -- 5. right before it goes: a piece changed since the message was made, one touched, one gone, one
                -- of today - the message goes without them; changed and touched into rest, gone not. ((0.2.6-teilen4,
                -- V2) The one of today not either: written after the pass began, it is the next pass's - from rest it
                -- went with this pass and with the next one again, the same bytes.)
                out = {}
                e = {}
                for x = 0, 9 do e[key(x, 2, 5)] = pack(100, 0, today - 5) end
                pieces({ [1434] = e })
                state.generation = state.generation + 1
                local made
                for _ = 1, 50 do
                    S.Work(64)
                    if S.queue[1] then made = S.queue[1] break end
                end
                assert(made and made.steps == 10, "test setup: a message made")
                e[key(1, 2, 5)] = pack(150, 0, today - 5)
                touched[key(2, 2, 5)] = true
                e[key(3, 2, 5)] = nil
                db.paths.zones[1434].n = 9
                e[key(4, 2, 5)] = pack(100, 0, today)
                -- (looked at right after the first message: the changed piece is in rest and sendable from there -
                -- it goes in the next message)
                for _ = 1, 100 do
                    if #ways() > 0 then break end
                    advance(0.1)
                end
                w = ways()
                assert(#w == 1, ("the message did not go: queue %d, rebuilt %d, out %d"):format(#S.queue, S.stats.rebuilt, #out))
                local _, rows, n = W.Decode(w[1].msg)
                assert(n == 6 and not rows[key(1, 2, 5)] and not rows[key(2, 2, 5)] and not rows[key(3, 2, 5)] and not rows[key(4, 2, 5)],
                    ("the checked message: %d steps"):format(n))
                local rest = db.waysPass[1434].rest
                assert(#rest == 2 and S.InRest(db.waysPass[1434], key(1, 2, 5)) and S.InRest(db.waysPass[1434], key(2, 2, 5))
                    and not S.InRest(db.waysPass[1434], key(4, 2, 5)), ("rest after the check: %d"):format(#rest))
                touched[key(2, 2, 5)] = nil

                -- 6. the generation: a message made before /gcr paths clear (or any change of the switches) never goes
                out = {}
                e = {}
                for x = 0, 9 do e[key(x, 2, 5)] = pack(100, 0, today - 5) end
                pieces({ [1434] = e })
                made = nil
                for _ = 1, 50 do
                    S.Work(64)
                    if S.queue[1] then made = S.queue[1] break end
                end
                assert(made, "test setup: a message made")
                state.generation = state.generation + 1
                db.paths = { zones = {} }
                advance(10)
                assert(#ways() == 0, "a message of the generation before went")

                -- 7. nodes first: with a node message waiting, and for 5 s after one, no ways message
                out = {}
                e = {}
                for x = 0, 9 do e[key(x, 2, 5)] = pack(100, 0, today - 5) end
                pieces({ [1434] = e })
                state.generation = state.generation + 1
                ns.SyncShare(1412, { id = "o1731", type = "ore", x = 0.5, y = 0.5, item = 2770 })
                advance(1.3)
                local nodeAt
                for _, o in ipairs(out) do if o.prefix == "Gathercraft" then nodeAt = nodeAt or o.t end end
                assert(nodeAt and #ways() == 0, "test setup: the node message went first")
                advance(3)
                assert(#ways() == 0, "a ways message within 5 s of a node message")
                advance(5)
                w = ways()
                assert(#w == 1 and w[1].t - nodeAt >= 5, "the ways message did not follow 5 s after the node message")
            end)
            db.paths, db.waysPass, db.waysShared, db.waysDay = keepPaths, keepPass, keepShared, keepDay
            S.Reset()
            if not inner then error(innerErr, 0) end
        end)
        C_ChatInfo.SendAddonMessage, W.State = keepSend, keepState
        ns.db.sync.enabled, ns.db.sync.public = keepEnabled, keepPublic
        restore()
        assert(ok, err)
    elseif part == "batch" then
        -- (0.2.6 syncfix; the live test of 0.2.6-m3, 01.12.2026: "Ways sent today: 0 of 2400", "Sending ways: on", three
        -- open passes) A pass left open from an earlier day closes with nothing due and is opened anew at once - its
        -- pieces of yesterday are due now; it is worked in the same batch, and the zones without a pass get theirs.
        -- Before: a zone whose pass closed was done for the day - the pass opened anew took one of the three places
        -- and was never worked; with three such passes nothing went until the next day (and then the same again).
        -- Through Sync.lua's own send tick and the work frame, as the game runs them.
        local fire, advance = env.fire, env.advance
        local out = {}
        local keepSend, keepState, keepEnabled, keepPublic = C_ChatInfo.SendAddonMessage, W.State, ns.db.sync.enabled, ns.db.sync.public
        local state = { send = true, generation = 1 }
        local ok, err = pcall(function()
            advance(80)
            C_ChatInfo.SendAddonMessage = function(prefix, msg, chan, target)
                out[#out + 1] = { prefix = prefix, msg = msg, chan = chan, target = target, t = GetTime() }
                return 0
            end
            local db = ns.db
            local sync = db.sync
            local keepPaths, keepPass, keepShared, keepDay = db.paths, db.waysPass, db.waysShared, db.waysDay
            local today = ns.PathsToday()
            ns.PathsGrid = function(id) if id >= 1434 and id <= 1437 then return 512, 32 end end
            W.State = function() return state end
            W.WasTouched = function(_, k) return touched[k] == true end
            sync.enabled, sync.public = true, true
            local inner, innerErr = pcall(function()
                -- three zones with pieces of yesterday, each with a pass left open from yesterday (its cut: yesterday;
                -- the zone sent up to the day before yesterday's day before); a fourth zone, never sent, pieces of five
                -- days ago - as the saved data of the live test
                local zones = {}
                for zone = 1434, 1436 do
                    local e = {}
                    for x = 0, 9 do e[key(x, 2, 5)] = pack(100, 0, today - 1) end
                    zones[zone] = { n = 10, e = e }
                end
                local e = {}
                for x = 0, 9 do e[key(x, 3, 5)] = pack(100, 0, today - 5) end
                zones[1437] = { n = 10, e = e }
                db.paths = { zones = zones }
                db.waysPass, db.waysShared, db.waysDay = {}, {}, nil
                for zone = 1434, 1436 do
                    db.waysPass[zone] = { cut = today - 1, cursor = -1, rest = {} }
                    db.waysShared[zone] = today - 3
                end
                S.Reset()
                local function ways(zone)
                    local n = 0
                    for _, o in ipairs(out) do
                        if o.prefix == S.PREFIX and (not zone or W.Decode(o.msg) == zone) then n = n + 1 end
                    end
                    return n
                end
                advance(120)
                local list = {}
                for zone in pairs(db.waysPass) do list[#list + 1] = zone end
                table.sort(list)
                assert(ways() == 4, ("four ways messages - the three zones of yesterday and the one never sent - not %d (open passes: %s; %s)"):format(
                    ways(), table.concat(list, ", "), table.concat({ ways(1434), ways(1435), ways(1436), ways(1437) }, "/")))
                for zone = 1434, 1437 do
                    assert(ways(zone) == 1 and db.waysShared[zone] == today - 1, ("zone %d: %d messages, sent up to %s"):format(zone, ways(zone),
                        tostring(db.waysShared[zone])))
                end
                assert(next(db.waysPass) == nil, "passes left open: " .. table.concat(list, ", "))
                assert(db.waysDay and db.waysDay.steps == 40, "the day's steps: " .. tostring(db.waysDay and db.waysDay.steps))
                -- a pass opened today closes for the day: no pass again, nothing more goes
                advance(120)
                assert(ways() == 4 and next(db.waysPass) == nil, "a zone sent today was opened again")
            end)
            db.paths, db.waysPass, db.waysShared, db.waysDay = keepPaths, keepPass, keepShared, keepDay
            S.Reset()
            if not inner then error(innerErr, 0) end
        end)
        C_ChatInfo.SendAddonMessage, W.State = keepSend, keepState
        ns.db.sync.enabled, ns.db.sync.public = keepEnabled, keepPublic
        restore()
        assert(ok, err)
    elseif part == "grenzen" then
        -- (0.2.6-grenzen1) The day's limit of the sending: 4,800 steps - exactly at it a message goes, one step over it
        -- does not; the window (3 messages, 240 steps in 60 s) unchanged. Through Sync.lua's send tick.
        local advance = env.advance
        local out = {}
        local keepSend, keepState, keepEnabled, keepPublic = C_ChatInfo.SendAddonMessage, W.State, ns.db.sync.enabled, ns.db.sync.public
        local state = { send = true, generation = 1, enabled = true, public = true, joined = true, share = true }
        local ok, err = pcall(function()
            advance(80)
            C_ChatInfo.SendAddonMessage = function(prefix, msg, chan, target)
                out[#out + 1] = { prefix = prefix, msg = msg }
                return 0
            end
            local db = ns.db
            local sync = db.sync
            local keepPaths, keepPass, keepShared, keepDay = db.paths, db.waysPass, db.waysShared, db.waysDay
            local today = ns.PathsToday()
            local function ways()
                local n = 0
                for _, o in ipairs(out) do if o.prefix == S.PREFIX then n = n + 1 end end
                return n
            end
            local function pieces(n, steps)
                local e = {}
                for x = 0, n - 1 do e[key(x, 2, 5)] = pack(100, 0, today - 5) end
                db.paths = { zones = { [1434] = { n = n, e = e } } }
                db.waysPass, db.waysShared = nil, nil
                db.waysDay = { day = today, steps = steps }
                S.Reset()
            end
            ns.PathsGrid = function(id) if id >= 1434 and id <= 1437 then return 512, 32 end end
            W.State = function() return state end
            W.WasTouched = function(_, k) return touched[k] == true end
            sync.enabled, sync.public = true, true
            local fails = {}
            local function check(c, t) if not c then fails[#fails + 1] = t end end
            local inner, innerErr = pcall(function()
                check(S.LIMITS.daySteps == 4800, "the day's limit: " .. tostring(S.LIMITS.daySteps) .. " (wanted 4,800)")
                check(S.LIMITS.windowMsgs == 3 and S.LIMITS.windowSteps == 240 and S.LIMITS.window == 60, "the window changed")
                -- 20 pieces beside 4,780: exactly 4,800 - it goes
                out = {}
                pieces(20, 4780)
                advance(70)
                check(ways() == 1 and db.waysDay.steps == 4800, ("20 beside 4,780: %d messages, %d steps"):format(ways(), db.waysDay.steps))
                check(S.Why(GetTime()) == "day", "at 4,800 the sending does not say 'day': " .. tostring(S.Why(GetTime())))
                -- 21 pieces beside 4,780: 4,801 - nothing goes
                out = {}
                pieces(21, 4780)
                advance(70)
                check(ways() == 0 and db.waysDay.steps == 4780, ("21 beside 4,780: %d messages, %d steps"):format(ways(), db.waysDay.steps))
                check(S.Why(GetTime()) ~= "day", "at 4,780 the sending says 'day'")
            end)
            db.paths, db.waysPass, db.waysShared, db.waysDay = keepPaths, keepPass, keepShared, keepDay
            S.Reset()
            if not inner then error(innerErr, 0) end
            assert(#fails == 0, #fails .. " case(s) wrong:\n" .. table.concat(fails, "\n"))
        end)
        C_ChatInfo.SendAddonMessage, W.State = keepSend, keepState
        ns.db.sync.enabled, ns.db.sync.public = keepEnabled, keepPublic
        restore()
        W.State()
        assert(ok, err)
    elseif part == "fair" then
        -- (0.2.6 m4b) The passes in turn: the zone that has waited longest goes first - the one sent the longest ago (its
        -- mark, saved: over logins too), a zone never sent before all. Before: the smallest map number with pieces due -
        -- who rides more than 2,400 steps a day in a zone of a small number kept a zone of a larger one out for good.
        -- 3,000 new steps a day in zone 1434, zone 1437 with 1,000 pieces of ten days ago: 1437 goes within a few days.
        -- The day's limit (2,400) and the sending itself unchanged. Through Sync.lua's send tick and the work frame.
        -- (0.2.6-grenzen1, Codex' V5 of teilen2) With 4,800 a day 3,000 new steps did not tell the right order from the
        -- map number's: now 6,000 due steps a day in a rotating set of at most 8,000 in the zone (500 x 16 squares), the
        -- day's account checked on every day against the limit; 21 minutes a day (4,800 at 240 a minute).
        local advance = env.advance
        local out = {}
        local keepSend, keepState, keepEnabled, keepPublic = C_ChatInfo.SendAddonMessage, W.State, ns.db.sync.enabled, ns.db.sync.public
        local keepToday = ns.PathsToday
        local state = { send = true, generation = 1 }
        local ok, err = pcall(function()
            advance(80)
            C_ChatInfo.SendAddonMessage = function(prefix, msg, chan, target)
                out[#out + 1] = { prefix = prefix, msg = msg, t = GetTime() }
                return 0
            end
            local db = ns.db
            local sync = db.sync
            local keepPaths, keepPass, keepShared, keepDay = db.paths, db.waysPass, db.waysShared, db.waysDay
            local day = keepToday()
            ns.PathsToday = function() return day end
            ns.PathsGrid = function(id) if id >= 1434 and id <= 1437 then return 512, 32 end end
            W.State = function() return state end
            W.WasTouched = function(_, k) return touched[k] == true end
            sync.enabled, sync.public = true, true
            local inner, innerErr = pcall(function()
                local small, big = {}, {}
                for i = 0, 999 do big[key(i % 500, 20 + math.floor(i / 500), 5)] = pack(100, 0, day - 10) end
                db.paths = { zones = { [1434] = { n = 0, e = small }, [1437] = { n = 1000, e = big } } }
                db.waysPass, db.waysShared, db.waysDay = nil, nil, nil
                S.Reset()
                local function ways(zone)
                    local n = 0
                    for _, o in ipairs(out) do
                        if o.prefix == S.PREFIX and W.Decode(o.msg) == zone then n = n + 1 end
                    end
                    return n
                end
                local row = 0
                local firstBig
                for d = 1, 5 do
                    -- yesterday's 3,000 new steps in the small zone
                    for _ = 1, 6000 do
                        small[key(row % 500, math.floor(row / 500) % 16, 5)] = pack(100, 0, day - 1)
                        row = row + 1
                    end
                    local n = 0
                    for _ in pairs(small) do n = n + 1 end
                    db.paths.zones[1434].n = n
                    db.paths.zones[1434].e = small
                    state.generation = state.generation + 1
                    -- (every other day a new session, as at a login: the order holds over it - the marks are saved)
                    if d % 2 == 0 then S.Reset() end
                    advance(1260) -- (21 minutes: the day's 4,800 steps go in 20)
                    if not firstBig and ways(1437) > 0 then firstBig = d end
                    -- (0.2.6-kanal1, Codex' check of m4b) the day's limit every day, not only on the last
                    assert(db.waysDay and db.waysDay.steps <= S.LIMITS.daySteps, ("day %d: %s steps, over %d"):format(d, tostring(db.waysDay and db.waysDay.steps), S.LIMITS.daySteps))
                    day = day + 1
                end
                assert(firstBig and firstBig <= 3, ("zone 1437 (old pieces) not sent within 3 days - first on day %s; zone 1434 %d messages, 1437 %d"):format(
                    tostring(firstBig), ways(1434), ways(1437)))
            end)
            db.paths, db.waysPass, db.waysShared, db.waysDay = keepPaths, keepPass, keepShared, keepDay
            S.Reset()
            if not inner then error(innerErr, 0) end
        end)
        C_ChatInfo.SendAddonMessage, W.State, ns.PathsToday = keepSend, keepState, keepToday
        ns.db.sync.enabled, ns.db.sync.public = keepEnabled, keepPublic
        restore()
        assert(ok, err)
    elseif part == "transitions" then
        -- Every line of F4 §F's column "Senden" (with F4.1 Nr. 3), with the real W.State(): the switches, the
        -- channel, a login; also while a zone is being sorted. Whatever happens, no key goes twice and at the
        -- end every one has gone.
        local fire, advance = env.fire, env.advance
        local out = {}
        local db = ns.db
        local sync = db.sync
        local keep = { send = C_ChatInfo.SendAddonMessage, chan = GetChannelName, enabled = sync.enabled, public = sync.public,
            shareOff = db.waysShareOff, useOff = db.waysUseOff, collector = db.waysCollector, notices = db.waysShareNotices,
            paths = db.paths, pass = db.waysPass, shared = db.waysShared, day = db.waysDay, clock = S.clock }
        local ok, err = pcall(function()
            advance(80)
            C_ChatInfo.SendAddonMessage = function(prefix, msg, chan, target)
                out[#out + 1] = { prefix = prefix, msg = msg, t = GetTime() }
                return 0
            end
            local channel = 5
            GetChannelName = function(name) if name == "GathercraftSync" then return channel, name end return 0 end
            local today = ns.PathsToday()
            ns.PathsGrid = function(id) if id == 1434 then return 512, 32 end end
            W.WasTouched = function(_, k) return touched[k] == true end
            -- 600 pieces: three messages (240, 240, 120); with 240 steps in 60 s they take two minutes and more
            local e = {}
            for y = 2, 4 do for x = 0, 199 do e[key(x, y, 5)] = pack(100, 0, today - 5) end end
            db.paths = { zones = { [1434] = { n = 600, e = e } } }
            db.waysPass, db.waysShared, db.waysDay = nil, nil, nil
            sync.enabled, sync.public = true, true
            db.waysShareOff, db.waysUseOff, db.waysCollector = nil, nil, nil
            db.waysShareNotices = { [ns.PlayerKey()] = time() - 700 }
            -- a login 5 minutes ago (W.State: the first send not before)
            fire("PLAYER_LOGIN")
            advance(301)
            local sent = {}
            local function take()
                for _, o in ipairs(out) do
                    if o.prefix == S.PREFIX and not o.counted then
                        o.counted = true
                        local _, rows = W.Decode(o.msg)
                        for k in pairs(rows) do
                            assert(not sent[k], "a key went twice")
                            sent[k] = true
                        end
                    end
                end
                return count(sent)
            end
            local function quiet(seconds, why)
                local before = take()
                advance(seconds)
                assert(take() == before, why .. ": a ways message went")
            end
            -- the first message goes
            advance(10)
            local first = take()
            assert(first >= 200 and first <= 240, ("the first message: %d keys"):format(first))
            -- Share off (on purpose): nothing waits, nothing goes; the pass stays saved
            db.waysShareOff = true
            ns.WaysSync.Refresh()
            quiet(130, "Share off")
            assert(#S.queue == 0 and db.waysPass[1434] and db.waysPass[1434].cursor >= 0, "Share off: the queue is kept, or the pass is gone")
            -- Share on: on at the saved pass (the notice is older than 10 min, the login older than 5 min)
            db.waysShareOff = nil
            ns.WaysSync.Refresh()
            advance(10)
            assert(take() > first and take() < 600, ("Share on: on at the cursor, %d keys"):format(take()))
            -- the channel gone (not on purpose): it waits; back, it goes on - nothing lost, nothing twice
            channel = 0
            quiet(130, "the channel gone")
            assert(db.waysPass[1434], "the channel gone: the pass is gone")
            channel = 5
            advance(10)
            assert(take() == 600 and db.waysShared[1434] == today - 1, ("the channel back: %d keys, the zone %s"):format(take(), tostring(db.waysShared[1434])))
            -- public sharing off, Sync off: nothing goes; Sync on again with Share off: still nothing (F4.1 Nr. 3)
            for x = 0, 99 do e[key(x, 6, 5)] = pack(100, 0, today) end -- (written after the mark: of a later day)
            db.paths.zones[1434].n = 700
            ns.PathsToday = function() return today + 1 end
            sync.public = false
            quiet(70, "public sharing off")
            sync.public, sync.enabled = true, false
            quiet(70, "Sync off")
            db.waysShareOff = true
            sync.enabled = true
            quiet(70, "Sync on again with Share off")
            db.waysShareOff = nil
            advance(10)
            assert(take() == 700, ("Sync on again with Share on: %d keys"):format(take()))
            -- while a zone is being sorted (the work frame given one operation a frame): Share off, then on
            local big = {}
            for y = 8, 17 do for x = 0, 199 do big[key(x, y, 5)] = pack(100, 0, today) end end
            db.paths.zones[1435] = { n = 2000, e = big }
            ns.PathsGrid = function(id) if id == 1434 or id == 1435 then return 512, 32 end end
            ns.PathsToday = function() return today + 2 end
            -- (the work driven by hand, a piece of 64 at a time, until a zone is half collected or sorted)
            local busy = false
            for _ = 1, 400 do
                S.Work(64)
                for _, wk in pairs(S.work) do if wk.phase ~= "ready" then busy = true end end
                if busy then break end
            end
            assert(busy and not (db.waysShared and db.waysShared[1435]), "test setup: a zone is being sorted")
            db.waysShareOff = true
            quiet(30, "Share off while sorting")
            db.waysShareOff = nil
            for _ = 1, 40 do advance(30) end
            assert(take() == 2700 and db.waysShared[1435] == today + 1, ("after the sorting: %d keys"):format(take()))
            -- a login (/reload): the pass goes on at its cursor, but not before 5 min after the login
            for x = 0, 99 do e[key(x, 7, 5)] = pack(100, 0, today + 2) end
            db.paths.zones[1434].n = 800
            ns.PathsToday = function() return today + 3 end
            advance(10)
            assert(take() == 2700 + 100, "test setup: the new pieces went")
            for x = 100, 199 do e[key(x, 7, 5)] = pack(100, 0, today + 3) end
            ns.PathsToday = function() return today + 4 end
            fire("PLAYER_LOGIN")
            quiet(290, "within 5 min of a login")
            advance(30)
            assert(take() == 2700 + 200, ("after 5 min: %d keys"):format(take()))
        end)
        C_ChatInfo.SendAddonMessage, GetChannelName, S.clock = keep.send, keep.chan, keep.clock
        sync.enabled, sync.public = keep.enabled, keep.public
        db.waysShareOff, db.waysUseOff, db.waysCollector, db.waysShareNotices = keep.shareOff, keep.useOff, keep.collector, keep.notices
        db.paths, db.waysPass, db.waysShared, db.waysDay = keep.paths, keep.pass, keep.shared, keep.day
        S.Reset()
        restore()
        assert(ok, err)
    elseif part == "channel" then
        -- (0.2.5 a4, R1 H1) The number of GathercraftSync is read at the transport itself, for P and for W: renumbered
        -- in the running game from 5 to 7 (no new join, Sync still keeps 5), both go to 7; the number gone (no
        -- channel), nothing goes out - neither a W nor the ping
        local fire, advance, slash = env.fire, env.advance, env.slash
        local db = ns.db
        local sync = db.sync
        local L = ns.L
        local out, printed = {}, {}
        local keep = { send = C_ChatInfo.SendAddonMessage, chan = GetChannelName, print = ns.Print, full = UnitFullName,
            enabled = sync.enabled, public = sync.public, shareOff = db.waysShareOff, useOff = db.waysUseOff,
            collector = db.waysCollector, notices = db.waysShareNotices, paths = db.paths, pass = db.waysPass,
            shared = db.waysShared, day = db.waysDay }
        local ok, err = pcall(function()
            C_ChatInfo.SendAddonMessage = function(prefix, msg, chan, target)
                out[#out + 1] = { prefix = prefix, msg = msg, chan = chan, target = target, t = GetTime() }
                return 0
            end
            ns.Print = function(t) printed[#printed + 1] = t end
            UnitFullName = function(u) if u == "player" then return "Test Player", "Forever" end end
            local channel = 5
            GetChannelName = function(name) if name == "GathercraftSync" then return channel, name end return 0 end
            local today = ns.PathsToday()
            ns.PathsGrid = function(id) if id == 1434 then return 512, 32 end end
            W.WasTouched = function() return false end
            -- 720 pieces: three W of 240, a minute apart at the most (240 steps in 60 s)
            local e = {}
            for y = 2, 4 do for x = 0, 239 do e[key(x, y, 5)] = pack(100, 0, today - 5) end end
            db.paths = { zones = { [1434] = { n = 720, e = e } } }
            db.waysPass, db.waysShared, db.waysDay = nil, nil, nil
            sync.enabled, sync.public = true, true
            db.waysShareOff, db.waysUseOff, db.waysCollector = nil, nil, nil
            db.waysShareNotices = { [ns.PlayerKey()] = time() - 700 }
            fire("PLAYER_LOGIN") -- (Sync joins and keeps 5)
            advance(301)
            local function count(kind, target)
                local n = 0
                for _, o in ipairs(out) do
                    if o.prefix == S.PREFIX and o.msg:byte(1) == kind and (target == nil or o.target == target) then n = n + 1 end
                end
                return n
            end
            local Wb, Pb = 87, 80
            advance(10)
            assert(count(Wb) == 1 and count(Wb, 5) == 1, ("test setup: the first W to 5 (%d W, %d to 5)"):format(count(Wb), count(Wb, 5)))
            -- renumbered: GathercraftSync is 7 now - the next W goes to 7, none to 5
            channel = 7
            advance(130)
            assert(count(Wb) >= 2 and count(Wb, 5) == 1 and count(Wb, 7) == count(Wb) - 1,
                ("renumbered to 7: %d W in all, %d to 5, %d to 7"):format(count(Wb), count(Wb, 5), count(Wb, 7)))
            -- the ping goes to 7 as well (Share off, Use on: only the ping goes)
            db.waysShareOff = true
            ns.WaysSync.Refresh()
            advance(70)
            local n = #printed
            slash("ways ping")
            assert(printed[n + 1] == L["Ways ping sent. Another character with this build in the public Sync channel sees it in /gcr ways (pings seen)."]
                and count(Pb) == 1 and count(Pb, 7) == 1, ("renumbered to 7: the ping said %s, %d P, %d to 7"):format(tostring(printed[n + 1]), count(Pb), count(Pb, 7)))
            -- the number gone: nothing goes out, neither a W nor the ping
            channel = 0
            db.waysShareOff = nil
            ns.WaysSync.Refresh()
            local all = #out
            advance(130)
            n = #printed
            slash("ways ping")
            local ways = 0
            for i = all + 1, #out do if out[i].prefix == S.PREFIX then ways = ways + 1 end end
            assert(ways == 0 and printed[n + 1] == L["Ways ping not sent: you are not in the public Sync channel."],
                ("no channel: %d ways messages, the ping said %s"):format(ways, tostring(printed[n + 1])))
        end)
        C_ChatInfo.SendAddonMessage, GetChannelName, ns.Print, UnitFullName = keep.send, keep.chan, keep.print, keep.full
        sync.enabled, sync.public = keep.enabled, keep.public
        db.waysShareOff, db.waysUseOff, db.waysCollector, db.waysShareNotices = keep.shareOff, keep.useOff, keep.collector, keep.notices
        db.paths, db.waysPass, db.waysShared, db.waysDay = keep.paths, keep.pass, keep.shared, keep.day
        S.Reset()
        restore()
        assert(ok, err)
    elseif part == "frame" then
        -- (0.2.5 a4, R1 M3) WaysSync at most 0.5 ms in a frame, frame by frame by a fine clock - not from averaged
        -- costs: the work frame (S.Frame) and the coordinator's tick (R2-M2: Sync.lua's real SendNext - the take with
        -- its check before sending, the transport, the result) in the same frame, in either order; the game's clock
        -- (GetTime) a frame on at each frame. Codex' case: 244 keys in rest after the cursor (touched: they wait there) and
        -- 256 smaller touched keys the cursor puts into rest, so rest is full at 500; the zone sorted, 600 due keys
        -- between. And 8,000 keys collected and sorted frame by frame. 15 runs each, the JIT off (the game's Lua has
        -- none), the memory collected before each run and not during its frames. The frame's CPU time (the thread's
        -- own, Windows' QueryThreadCycleTime) is held to 0.5 ms; the wall clock is noted beside it. A call of
        -- Prepare(..., 64) books 65 at the most (64 keys and a change of phase) - Codex saw up to 8,000.
        local fire, advance, note = env.fire, env.advance, env.note or function() end
        local db = ns.db
        local sync = db.sync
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
        local out = {}
        local keep = { send = C_ChatInfo.SendAddonMessage, enabled = sync.enabled, public = sync.public, shareOff = db.waysShareOff,
            useOff = db.waysUseOff, collector = db.waysCollector, notices = db.waysShareNotices, paths = db.paths,
            pass = db.waysPass, shared = db.waysShared, day = db.waysDay, clock = S.clock, getTime = GetTime }
        local jitOn = jit and jit.status and jit.status()
        local ok, err = pcall(function()
            C_ChatInfo.SendAddonMessage = function(prefix, msg) out[#out + 1] = prefix return 0 end
            local today = ns.PathsToday()
            ns.PathsGrid = function(id) if id == 1434 or id == 1435 then return 512, 64 end end
            W.WasTouched = function(_, k) return touched[k] == true end
            sync.enabled, sync.public = true, true
            db.waysShareOff, db.waysUseOff, db.waysCollector = nil, nil, nil
            db.waysShareNotices = { [ns.PlayerKey()] = time() - 700 }
            db.paths, db.waysShared, db.waysPass, db.waysDay = { zones = {} }, nil, nil, nil
            fire("PLAYER_LOGIN")
            advance(301)
            S.clock = Wall -- (as the game's debugprofilestop: a fine wall clock)
            if jit and jit.off then jit.off() end
            local old = pack(100, 0, today - 5)
            -- (0.2.5 a5, R2-M2) the real coordinator: Sync.lua's send tick (SendNext - the node queue, then the take, the
            -- transport, the result), as the mock's timer list has it
            -- (Sync.lua's timers are wrapped for /gcr perf: the wrapper is what the game calls, Sync.lua's own function
            -- is its upvalue fn)
            local function fromSync(fn)
                local info = debug.getinfo(fn, "S")
                if info and info.source:find("[/\\]Sync%.lua$") then return true end
                for i = 1, 20 do
                    local name, v = debug.getupvalue(fn, i)
                    if not name then break end
                    if name == "fn" and type(v) == "function" then return fromSync(v) end
                end
                return false
            end
            local tick
            for _, t in ipairs(env.timers or {}) do
                if not t.cancelled and t.every == 1.2 and fromSync(t.fn) then tick = t.fn end
            end
            assert(tick, "test setup: Sync.lua's send tick not found")
            -- one frame as the game has it at the worst: the work frame and the coordinator's tick in the same frame - the
            -- work frame first, or (first) the tick; the game's clock a frame on
            local frameT = GetTime()
            GetTime = function() return frameT end
            local tickFirst = false
            local function frame()
                frameT = frameT + 1 / 60
                local w0, c0 = Wall(), Cycles()
                if tickFirst then
                    tick()
                    S.Frame()
                else
                    S.Frame()
                    tick()
                end
                return Wall() - w0, (Cycles() - c0) / perMs
            end
            -- (R2-M2: each frame by itself - every frame of all 15 runs is held to 0.5 ms, by the thread's CPU time and by
            -- the wall clock; the runs with a frame over it counted. A frame over 0.5 ms by the wall clock whose thread
            -- was off the CPU for 0.1 ms or more of it - the machine's other work (the game, other runs) - is counted
            -- apart with its numbers, not as the code's: its CPU time is held to the limit as every frame's is)
            -- (0.2.5 a7, S4a-3 R1-M2) noted apart, each the most in one frame of a run - the least, the median and the most
            -- of the 15 runs: the CPU time, the wall time counted (the frames not set apart), the raw wall time (all)
            local function runs(name, build, frames, done)
                local wallMax, rawMax, cpuMax, worst, worstWall, overC, overW = {}, {}, {}, 0, 0, 0, 0
                local off, offWall, offCpu = 0, 0, 0
                for rep = 1, 15 do
                    build()
                    collectgarbage("collect")
                    collectgarbage("stop")
                    local wm, raw, cm, wOver = 0, 0, 0, false
                    for _ = 1, frames do
                        local wt, ct = frame()
                        if wt > raw then raw = wt end
                        if ct > cm then cm = ct end
                        if wt > 0.5 and wt - ct >= 0.1 then
                            off = off + 1
                            if wt > offWall then offWall, offCpu = wt, ct end
                        else
                            if wt > wm then wm = wt end
                            if wt > 0.5 then
                                wOver = true
                                if wt > worstWall then worstWall = wt end
                            end
                        end
                        if done() then break end
                    end
                    collectgarbage("restart")
                    assert(done(), name .. ": test setup: not done in " .. frames .. " frames")
                    wallMax[rep], rawMax[rep], cpuMax[rep] = wm, raw, cm
                    if cm > worst then worst = cm end
                    if cm > 0.5 then overC = overC + 1 end
                    if wOver then overW = overW + 1 end
                end
                table.sort(wallMax)
                table.sort(rawMax)
                table.sort(cpuMax)
                note("MEASURE S4a-2 frame: " .. name .. ":", ("CPU %.3f/%.3f/%.3f, wall counted %.3f/%.3f/%.3f, wall raw %.3f/%.3f/%.3f"):format(
                    cpuMax[1], cpuMax[8], cpuMax[15], wallMax[1], wallMax[8], wallMax[15], rawMax[1], rawMax[8], rawMax[15]))
                note("MEASURE S4a-2 frame: " .. name .. ", over 0.5 ms:", ("%d/%d of 15 runs (CPU / wall counted); set apart %d frames%s"):format(
                    overC, overW, off, off > 0 and (", the most %.3f wall with %.3f CPU"):format(offWall, offCpu) or ""))
                return worst, worstWall, overC, overW
            end
            local results = {}
            -- Codex' case
            local high, eA = {}, {}
            local function buildA()
                for k in pairs(touched) do touched[k] = nil end
                eA = {}
                local n = 0
                for x = 0, 255 do local k = key(x, 1, 5) eA[k] = old touched[k] = true n = n + 1 end
                for y = 10, 12 do for x = 0, 199 do eA[key(x, y, 5)] = old n = n + 1 end end
                high = {}
                for x = 0, 243 do local k = key(x, 40, 5) eA[k] = old touched[k] = true high[#high + 1] = k n = n + 1 end
                table.sort(high)
                db.paths = { zones = { [1434] = { n = n, e = eA } } }
                db.waysShared, db.waysDay = nil, nil
                db.waysPass = { [1434] = { cut = today, cursor = -1, rest = high } }
                S.Reset()
                local guard = 0
                while S.Prepare(1434, db.paths.zones[1434], 4096) > 0 do guard = guard + 1 assert(guard < 1000, "prepare never ends") end
            end
            local function doneA()
                -- (rest full at 500, and the due keys after the touched ones made into a message - or sent already by the
                -- coordinator's tick: the window of 60 s holds the next ones back, the clock does not move in these frames)
                local p = db.waysPass and db.waysPass[1434]
                return p and #p.rest == 500 and (#S.queue > 0 or S.stats.sent > results.sent0)
            end
            local function sentA() results.sent0 = S.stats.sent buildA() end
            results[#results + 1] = { "the full rest (244 + 256)", runs("the full rest (244 + 256)", sentA, 400, doneA) }
            -- 8,000 keys collected and sorted
            local function buildB()
                for k in pairs(touched) do touched[k] = nil end
                local e = {}
                for y = 0, 39 do for x = 0, 199 do e[key(x, y, 5)] = old end end
                db.paths = { zones = { [1435] = { n = 8000, e = e } } }
                db.waysShared, db.waysDay = nil, { day = today, steps = S.LIMITS.daySteps } -- (the day full: only the sorting works)
                db.waysPass = nil
                S.Reset()
            end
            local function doneB() return S.work[1435] and S.work[1435].phase == "ready" end
            results[#results + 1] = { "8,000 keys sorted", runs("8,000 keys sorted", buildB, 2000, doneB) }
            -- (R2-M2) Codex' two cases: the saved cursor at -1, 500 old pieces in rest that may go, and a key touched in
            -- this session after the cursor but before all of rest; the zone sorted as it is in the game; then real frames
            -- up to the first message the coordinator sent with success. The pieces of rest in two rows of 250 (chains
            -- of one W each), or apart - two grid cells between them in x and y, 180 in a row (each a chain of its own:
            -- about 41 in a W)
            local function buildRest(apart)
                for k in pairs(touched) do touched[k] = nil end
                local e, rest = {}, {}
                local k0 = key(0, 1, 5)
                e[k0] = old
                touched[k0] = true
                if apart then
                    for i = 0, 499 do
                        local k = key(2 * (i % 180), 10 + 2 * math.floor(i / 180), 5)
                        e[k] = old
                        rest[#rest + 1] = k
                    end
                else
                    for y = 5, 6 do for x = 0, 249 do local k = key(x, y, 5) e[k] = old rest[#rest + 1] = k end end
                end
                table.sort(rest)
                db.paths = { zones = { [1434] = { n = 501, e = e } } }
                db.waysShared, db.waysDay = nil, nil
                db.waysPass = { [1434] = { cut = today, cursor = -1, rest = rest } }
                S.Reset()
                results.sent0 = S.stats.sent
                local guard = 0
                while S.Prepare(1434, db.paths.zones[1434], 4096) > 0 do guard = guard + 1 assert(guard < 1000, "prepare never ends") end
            end
            local function doneRest() return S.stats.sent > results.sent0 end
            results[#results + 1] = { "500 in rest, in chains", runs("500 in rest, in chains", function() buildRest(false) end, 600, doneRest) }
            results[#results + 1] = { "500 in rest, apart", runs("500 in rest, apart", function() buildRest(true) end, 600, doneRest) }
            -- (the same with the coordinator's tick before the work frame in each frame: the frame after a send)
            tickFirst = true
            results[#results + 1] = { "500 in rest, in chains, the tick first", runs("500 in rest, in chains, the tick first", function() buildRest(false) end, 600, doneRest) }
            results[#results + 1] = { "500 in rest, apart, the tick first", runs("500 in rest, apart, the tick first", function() buildRest(true) end, 600, doneRest) }
            tickFirst = false
            -- a call of Prepare(..., 64) books 65 at the most
            buildB()
            local most, calls = 0, 0
            local z = db.paths.zones[1435]
            while true do
                local used = S.Prepare(1435, z, 64)
                if used == 0 then break end
                calls = calls + 1
                if used > most then most = used end
                assert(calls < 100000, "prepare never ends")
            end
            note("MEASURE S4a-2 R1 frame: Prepare(..., 64) on 8,000 keys", ("%d calls, the most booked in one %d"):format(calls, most))
            assert(most <= 65, ("a call of Prepare(..., 64) booked %d"):format(most))
            -- a call of S.Next looks at SCAN_MAX keys of rest and SCAN_MAX after the cursor at the most (each key it
            -- looks at is asked whether it lies in the map grid): Codex' case, rest 244 and then 500 keys
            buildA()
            -- (not counted: the encoder's own questions while a message is made)
            local looks, mostLooks, keepGrid, keepEncode, encoding = 0, 0, W.InGrid, W.EncodeStep, false
            W.InGrid = function(...) if not encoding then looks = looks + 1 end return keepGrid(...) end
            W.EncodeStep = function(...) encoding = true local r = keepEncode(...) encoding = false return r end
            local okL, errL = pcall(function()
                for _ = 1, 400 do
                    looks = 0
                    local m, why = S.Next(1434, 0, today)
                    if looks > mostLooks then mostLooks = looks end
                    if m then S.Sent(m) elseif why ~= "more" then break end
                end
            end)
            W.InGrid, W.EncodeStep = keepGrid, keepEncode
            if not okL then error(errL, 0) end
            note("MEASURE S4a-2 R1 frame: the most keys one call of S.Next looked at (rest 244, then 500)", mostLooks)
            assert(mostLooks > 0 and mostLooks <= 2 * S.SCAN_MAX, ("a call of S.Next looked at %d keys"):format(mostLooks))
            -- (R2-M2) no frame over 0.5 ms in any run of the four cases, by CPU time and by the wall clock
            local bad = {}
            for _, r in ipairs(results) do
                local name, cpu, wall, overC, overW = r[1], r[2], r[3], r[4], r[5]
                if overC > 0 or overW > 0 then
                    bad[#bad + 1] = ("%s: %d/%d runs over, the most %.3f / %.3f ms"):format(name, overC, overW, cpu, wall)
                end
            end
            assert(#bad == 0, "a frame of WaysSync over 0.5 ms (CPU/wall) - " .. table.concat(bad, "; "))
        end)
        collectgarbage("restart")
        if jitOn and jit.on then jit.on() end
        C_ChatInfo.SendAddonMessage, S.clock, GetTime = keep.send, keep.clock, keep.getTime
        sync.enabled, sync.public = keep.enabled, keep.public
        db.waysShareOff, db.waysUseOff, db.waysCollector, db.waysShareNotices = keep.shareOff, keep.useOff, keep.collector, keep.notices
        db.paths, db.waysPass, db.waysShared, db.waysDay = keep.paths, keep.pass, keep.shared, keep.day
        S.Reset()
        restore()
        assert(ok, err)
    elseif part == "encoder" then
        -- (0.2.5 a4, R1 M3) The encoder besides its packets says which keys it wrote, in their order, and how many of
        -- them the first packet holds - the sender takes that instead of decoding its first W. On 500 random sets
        -- (chains, scattered pieces): every packet decodes, all of them hold every piece in the grid once, and the
        -- first packet holds exactly the keys and the count the encoder says.
        local seed = 2611
        local function rand(n)
            seed = (seed * 16807) % 2147483647
            return seed % n
        end
        local DIRS = { 0, 1, 2, 3, 5, 6, 7, 8 }
        local keepGrid = ns.PathsGrid
        ns.PathsGrid = function(id) if id == 1434 then return 512, 64 end end
        local okE, errE = pcall(function()
            local multi = 0
            for case = 1, 500 do
                local edges, x, y = {}, rand(512), rand(64)
                for _ = 1, 1 + rand(400) do
                    local d = DIRS[rand(8) + 1]
                    local count = 1 + rand(5)
                    edges[(y * 1024 + x) * 9 + d] = pack(({ 100, 150, 200, 300 })[rand(4) + 1], rand(4) == 0 and rand(count + 1) or 0, 1000 + rand(50), count)
                    if case % 3 == 0 then x, y = rand(512), rand(64) else x, y = x + d % 3 - 1, y + math.floor(d / 3) - 1 end
                    if x < 0 or x > 511 or y < 0 or y > 63 then x, y = rand(512), rand(64) end
                end
                local list, order, firstN = W.Encode(1434, edges)
                assert(list and #list >= 1 and type(order) == "table" and type(firstN) == "number", "case " .. case .. ": no packets or no list of keys")
                local all = {}
                for i, text in ipairs(list) do
                    local zone, rows = W.Decode(text)
                    assert(zone == 1434 and rows, ("case %d: packet %d does not decode"):format(case, i))
                    for k in pairs(rows) do assert(not all[k], "case " .. case .. ": a key in two packets") all[k] = true end
                end
                for k in pairs(edges) do
                    assert((all[k] == true) == W.InGrid(k, 512, 64), "case " .. case .. ": a piece in the grid not sent, or one outside sent")
                end
                local _, rows, count = W.Decode(list[1])
                local inFirst = {}
                for i = 1, firstN do inFirst[order[i]] = true end
                assert(count == firstN, ("case %d: the first packet holds %d, the encoder says %d"):format(case, count, firstN))
                for k in pairs(rows) do assert(inFirst[k], "case " .. case .. ": a key of the first packet the encoder does not name") end
                if #list > 1 then multi = multi + 1 end
            end
            assert(multi > 100, "test setup: few sets in more than one packet (" .. multi .. ")")
        end)
        ns.PathsGrid = keepGrid
        if not okE then error(errE, 0) end
    elseif part == "reload" then
        -- (0.2.5 a4, R1 M5) The 60 s between two pings hold over a /reload too, without saved data: a client freshly
        -- loaded waits 60 s from its load before its first ping. Ping, /reload, a ping 25 s later: not sent, with
        -- the reason (once a minute - try again in 35 s); 61 s after the load: sent.
        local advance = env.advance
        local db = ns.db
        local sync = db.sync
        local out = {}
        local keep = { send = C_ChatInfo.SendAddonMessage, full = UnitFullName, print = ns.Print, enabled = sync.enabled,
            public = sync.public, shareOff = db.waysShareOff, useOff = db.waysUseOff, collector = db.waysCollector }
        local ok, err = pcall(function()
            C_ChatInfo.SendAddonMessage = function(prefix, msg) out[#out + 1] = { prefix = prefix, msg = msg } return 0 end
            UnitFullName = function(u) if u == "player" then return "Test Player", "Forever" end end
            ns.Print = function() end
            -- (Share off, Use on: only the ping goes)
            db.waysShareOff, db.waysUseOff, db.waysCollector = true, nil, nil
            sync.enabled, sync.public = true, true
            local function pings()
                local n = 0
                for _, o in ipairs(out) do if o.prefix == S.PREFIX and o.msg == "P" then n = n + 1 end end
                return n
            end
            advance(70)
            local what = S.Ping()
            assert(what == "sent" and pings() == 1, "test setup: the first ping " .. tostring(what))
            -- the /reload: the sender loaded anew now - its own memory, the same saved data (its own work frame idle:
            -- no db of its own; the shared /gcr ways command stays this session's)
            local command = W.Command
            local fresh = setmetatable({ db = false }, { __index = ns })
            assert(loadfile(env.root .. "/WaysSend.lua"))("Gathercraft", fresh)
            W.Command = command
            local F = rawget(fresh, "WaysSend")
            assert(F and F ~= S, "test setup: a sender of its own")
            advance(25)
            local w, secs = F.Ping()
            assert(w == "wait" and secs and secs >= 34 and secs <= 36 and pings() == 1,
                ("a ping 25 s after the /reload: %s %s, %d pings sent"):format(tostring(w), tostring(secs), pings()))
            advance(36)
            w = F.Ping()
            assert(w == "sent" and pings() == 2, ("61 s after the load: %s, %d pings sent"):format(tostring(w), pings()))
        end)
        C_ChatInfo.SendAddonMessage, UnitFullName, ns.Print = keep.send, keep.full, keep.print
        sync.enabled, sync.public = keep.enabled, keep.public
        db.waysShareOff, db.waysUseOff, db.waysCollector = keep.shareOff, keep.useOff, keep.collector
        restore()
        assert(ok, err)
    elseif part == "chain" then
        -- (0.2.5 a4, R1 M4) The keys gathered for a message whose making is put off (defer: made at the start of the
        -- next frame) are looked at again right before they are encoded: one touched or with another value in
        -- between is not in the message but in rest; one gone is in neither. (Codex: two due keys, one touched in
        -- between - the W held both, rest was empty.)
        -- (a step that fails leaves the profile as it was: the steps after it run on the real one)
        local okT, errT = pcall(function()
            local today = 20000 % 16384
            local old = pack(100, 0, today - 5)
            local function case(what, change)
                local e = {}
                local k1, k2, k3 = key(10, 3, 5), key(11, 3, 5), key(12, 3, 5)
                e[k1], e[k2], e[k3] = old, old, old
                setup({ [1434] = e }, today)
                local z = ns.db.paths.zones[1434]
                S.Begin(today)
                local guard = 0
                while S.Prepare(1434, z, 64) > 0 do guard = guard + 1 assert(guard < 1000, "prepare never ends") end
                local msg, why = S.Next(1434, 0, today, true)
                assert(not msg and why == "make", what .. ": test setup: the making put off, " .. tostring(why))
                change(e, k2)
                msg, why = S.Next(1434, 0, today)
                assert(msg, what .. ": no message: " .. tostring(why))
                local _, rows, count = W.Decode(msg.text)
                local inMsg = rows and rows[k2] ~= nil
                local inRest = S.InRest(passOf(1434), k2)
                restore()
                return count, inMsg, inRest, #msg.keys
            end
            local count, inMsg, inRest, n = case("touched", function(_, k) touched[k] = true end)
            assert(count == 2 and n == 2 and not inMsg and inRest, ("touched in between: %d keys in the W, the key in it %s, in rest %s"):format(count, tostring(inMsg), tostring(inRest)))
            count, inMsg, inRest, n = case("changed", function(e, k) e[k] = pack(120, 0, today - 5) end)
            assert(count == 2 and n == 2 and not inMsg and inRest, ("changed in between: %d keys in the W, the key in it %s, in rest %s"):format(count, tostring(inMsg), tostring(inRest)))
            count, inMsg, inRest, n = case("gone", function(e, k) e[k] = nil end)
            assert(count == 2 and n == 2 and not inMsg and not inRest, ("gone in between: %d keys in the W, the key in it %s, in rest %s"):format(count, tostring(inMsg), tostring(inRest)))
            count, inMsg, inRest, n = case("unchanged", function() end)
            assert(count == 3 and n == 3 and inMsg and not inRest, ("nothing in between: %d keys in the W"):format(count))
            -- rest full (500 touched pieces after them, waiting): the key touched in between can go into no rest - the
            -- message ends before it, and the cursor stops there
            do
                local e = {}
                local k1, k2, k3 = key(10, 3, 5), key(11, 3, 5), key(12, 3, 5)
                e[k1], e[k2], e[k3] = old, old, old
                local rest = {}
                for y = 8, 9 do for x = 0, 249 do local k = key(x, y, 5) e[k] = old touched[k] = true rest[#rest + 1] = k end end
                table.sort(rest)
                setup({ [1434] = e }, today)
                ns.db.waysPass = { [1434] = { cut = today, cursor = -1, rest = rest } }
                local z = ns.db.paths.zones[1434]
                local guard = 0
                while S.Prepare(1434, z, 64) > 0 do guard = guard + 1 assert(guard < 1000, "prepare never ends") end
                local msg, why
                for _ = 1, 100 do
                    msg, why = S.Next(1434, 0, today, true)
                    if why ~= "more" then break end -- (SCAN_MAX keys looked at a bite, in rest and after the cursor)
                end
                assert(not msg and why == "make", "rest full: test setup: the making put off, " .. tostring(why))
                touched[k2] = true
                msg, why = S.Next(1434, 0, today)
                local pass = passOf(1434)
                assert(msg and #msg.keys == 1 and msg.keys[1] == k1 and msg.last == k2 - 1 and not S.InRest(pass, k2),
                    ("rest full: the message %s, its last %s (wanted %d)"):format(msg and table.concat(msg.keys, ",") or tostring(why), tostring(msg and msg.last), k2 - 1))
                S.Sent(msg)
                for _ = 1, 100 do
                    msg, why = S.Next(1434, 0, today)
                    if why ~= "more" then break end -- (rest looked at again after a send, in bites)
                end
                assert(not msg and why == "wait" and pass.cursor == k2 - 1, ("rest full: after it %s, the cursor %d"):format(tostring(msg and "a message" or why), pass.cursor))
                restore()
            end
        end)
        restore()
        if not okT then error(errT, 0) end
    elseif part == "restfirst" then
        -- (0.2.5 a4, R1 M2) Codex' case: the saved cursor at -1, a full rest of 500 old pieces that may go, all of
        -- them after the cursor, and a smaller key touched in this session right after the cursor (it can go into no
        -- full rest: the cursor stops before it). The rest goes first - not "wait"; then every key goes exactly
        -- once, also with a /reload between a message made and sent (once from the rest, once from the cursor).
        -- (a step that fails leaves the profile as it was: the steps after it run on the real one)
        local okT, errT = pcall(function()
            local today = 20000 % 16384
            local e, restKeys = {}, {}
            local old = pack(100, 0, today - 5)
            local k0 = key(0, 1, 5)
            e[k0] = old
            for x = 1, 99 do e[key(x, 1, 5)] = old end
            for y = 5, 6 do for x = 0, 249 do local k = key(x, y, 5) e[k] = old restKeys[#restKeys + 1] = k end end
            table.sort(restKeys)
            setup({ [1434] = e }, today)
            ns.db.waysPass = { [1434] = { cut = today, cursor = -1, rest = restKeys } }
            touched[k0] = true
            local z = ns.db.paths.zones[1434]
            local sent = {}
            local function prepare()
                local guard = 0
                while S.Prepare(1434, z, 64) > 0 do guard = guard + 1 assert(guard < 100000, "prepare never ends") end
            end
            local function reload(free)
                -- (a new session: what was in memory is gone - the work, the touched pieces; the saved data stays.
                -- The small key is touched again in it, unless free: then it may go)
                S.Reset()
                for k in pairs(touched) do touched[k] = nil end
                if not free then touched[k0] = true end
                prepare()
            end
            S.Begin(today)
            prepare()
            -- 1. Codex' case: a message from the rest, not "wait"
            local msg, why
            for _ = 1, 20 do
                msg, why = S.Next(1434, 0, today)
                if why ~= "more" then break end -- (rest is looked at in bites, R1 M3)
            end
            assert(msg and msg.fromRest, ("a full rest of 500 that may go, the cursor blocked: %s"):format(tostring(msg and "a message" or why)))
            -- 2. the /reload between made and sent: the message from the rest is lost, nothing moved
            reload()
            local function drive(limit, dropOne)
                local dropped = false
                for _ = 1, limit do
                    local m, w = S.Next(1434, 0, today)
                    if m then
                        if dropOne and not dropped and dropOne(m) then
                            dropped = true
                            reload()
                        else
                            for _, k in ipairs(m.keys) do sent[k] = (sent[k] or 0) + 1 end
                            S.Sent(m)
                        end
                    elseif w ~= "more" then
                        return w, dropped
                    end
                end
                return "limit", dropped
            end
            -- the rest first, then the cursor; a message from the cursor lost by a /reload too (touched again after it)
            local w, dropped = drive(10000, function(m) return not m.fromRest end)
            assert(dropped, "test setup: no message from the cursor was made")
            w = drive(10000)
            -- the touched key waits in the rest; in a new session it goes and the pass closes
            assert(not sent[k0] and (w == "empty" or w == "wait"), ("the touched key: sent %s, the pass said %s"):format(tostring(sent[k0]), tostring(w)))
            reload(true)
            w = drive(10000)
            assert(w == "done", "the pass did not close: " .. tostring(w))
            S.Close(1434)
            local n, twice = 0, 0
            for k in pairs(e) do
                if sent[k] == 1 then n = n + 1 elseif sent[k] then twice = twice + 1 end
            end
            assert(n == 600 and twice == 0 and mark(1434) == today - 1, ("every key once: %d of 600 once, %d more often, the mark %s"):format(n, twice, tostring(mark(1434))))
            restore()
        end)
        restore()
        if not okT then error(errT, 0) end
    elseif part == "origin" then
        -- (0.2.5 a4, R1 M1) A P or W counts ("pings seen", "ways") only when the event's own channel fields say it
        -- came from GathercraftSync as it is now: its number (localID, the 7th field) is the one GathercraftSync has,
        -- or its name (the 8th) is GathercraftSync, and no field names another channel. Another channel: counted
        -- apart as "other"; neither field readable: apart as "unknown" - never a hit. Through the real handler.
        local fire = env.fire
        local db = ns.db
        local sync = db.sync
        local keep = { chan = GetChannelName, full = UnitFullName, print = ns.Print, enabled = sync.enabled, public = sync.public,
            shareOff = db.waysShareOff, useOff = db.waysUseOff, collector = db.waysCollector }
        local ok, err = pcall(function()
            GetChannelName = function(name) if name == "GathercraftSync" then return 7, name end return 0 end
            UnitFullName = function(u) if u == "player" then return "Test Player", "Forever" end end
            ns.Print = function() end
            sync.enabled, sync.public = true, true
            db.waysShareOff, db.waysUseOff, db.waysCollector = nil, nil, nil
            local h = S.heard
            local function at() return { ways = h.ways, pings = h.pings, echo = h.echo, other = h.other or 0, unknown = h.unknown or 0 } end
            local function event(text, who, localID, name)
                local a = at()
                fire("CHAT_MSG_ADDON", S.PREFIX, text, "CHANNEL", who, nil, nil, localID, name)
                local b = at()
                return ("ways %+d pings %+d echo %+d other %+d unknown %+d"):format(b.ways - a.ways, b.pings - a.pings, b.echo - a.echo,
                    b.other - a.other, b.unknown - a.unknown)
            end
            local OTHER, ME = "Other Player-Forever", "Test Player-Forever"
            local W1 = "WAAWaAoFAg"
            local cases = {
                -- the right channel: by number and name, by the name alone, by the number alone
                { "P", OTHER, 7, "GathercraftSync", "ways +0 pings +1 echo +0 other +0 unknown +0", "P, number and name of GathercraftSync" },
                { W1, OTHER, 7, "GathercraftSync", "ways +1 pings +0 echo +0 other +0 unknown +0", "W, number and name of GathercraftSync" },
                { "P", OTHER, nil, "GathercraftSync", "ways +0 pings +1 echo +0 other +0 unknown +0", "P, the name alone" },
                { "P", OTHER, 7, nil, "ways +0 pings +1 echo +0 other +0 unknown +0", "P, the number alone" },
                { "P", OTHER, nil, "7. GathercraftSync", "ways +0 pings +1 echo +0 other +0 unknown +0", "P, the name with its number" },
                { "P", ME, 7, "GathercraftSync", "ways +0 pings +0 echo +1 other +0 unknown +0", "the own echo" },
                -- another channel: by number, by name, the two fields disagreeing
                { "P", OTHER, 5, "Trade", "ways +0 pings +0 echo +0 other +1 unknown +0", "P from another channel" },
                { W1, OTHER, 5, "Trade", "ways +0 pings +0 echo +0 other +1 unknown +0", "W from another channel" },
                { "P", OTHER, 5, nil, "ways +0 pings +0 echo +0 other +1 unknown +0", "P, another number" },
                { "P", OTHER, nil, "Trade", "ways +0 pings +0 echo +0 other +1 unknown +0", "P, another name" },
                { "P", OTHER, 7, "Trade", "ways +0 pings +0 echo +0 other +1 unknown +0", "P, the number of GathercraftSync and another name" },
                { "P", OTHER, 5, "GathercraftSync", "ways +0 pings +0 echo +0 other +1 unknown +0", "P, another number and the name of GathercraftSync" },
                { "P", OTHER, nil, "5. GathercraftSync", "ways +0 pings +0 echo +0 other +1 unknown +0", "P, the name with another number" },
                -- neither field readable: unknown, never a hit (the own echo neither)
                { "P", OTHER, nil, nil, "ways +0 pings +0 echo +0 other +0 unknown +1", "P, no channel fields" },
                { W1, OTHER, nil, "", "ways +0 pings +0 echo +0 other +0 unknown +1", "W, an empty name" },
                { "P", ME, nil, nil, "ways +0 pings +0 echo +0 other +0 unknown +1", "the own echo, no channel fields" },
            }
            for _, c in ipairs(cases) do
                local got = event(c[1], c[2], c[3], c[4])
                assert(got == c[5], ("%s: %s (wanted %s)"):format(c[6], got, c[5]))
            end
        end)
        GetChannelName, UnitFullName, ns.Print = keep.chan, keep.full, keep.print
        sync.enabled, sync.public = keep.enabled, keep.public
        db.waysShareOff, db.waysUseOff, db.waysCollector = keep.shareOff, keep.useOff, keep.collector
        restore()
        assert(ok, err)
    elseif part == "listonly" then
        -- (0.2.6-kanal1, Codex' check of m4b, M1) GathercraftSync only in the channel list (/6), GetChannelName says none
        -- (the tester's login): the sending used the list's number since m4b, the receiving still asked GetChannelName
        -- alone and dropped a P or W from /6 as "unknown". Now the receiving reads the same number as the sending; where
        -- a message came from is still told by the event's own fields. Codex' probe through the real handler: a foreign
        -- P and W on /6 - a ping seen and a way heard; the control: the same from another channel stays "other".
        local fire = env.fire
        local db = ns.db
        local sync = db.sync
        local keep = { chan = GetChannelName, list = GetChannelList, full = UnitFullName, print = ns.Print, enabled = sync.enabled,
            public = sync.public, shareOff = db.waysShareOff, useOff = db.waysUseOff, collector = db.waysCollector }
        local ok, err = pcall(function()
            GetChannelName = function() return 0 end
            GetChannelList = function() return 1, "General", false, 2, "Trade", false, 6, "GathercraftSync", false end
            UnitFullName = function(u) if u == "player" then return "Test Player", "Forever" end end
            ns.Print = function() end
            sync.enabled, sync.public = true, true
            db.waysShareOff, db.waysUseOff, db.waysCollector = nil, nil, nil
            local h = S.heard
            local function at() return { ways = h.ways, pings = h.pings, echo = h.echo, other = h.other or 0, unknown = h.unknown or 0 } end
            local function event(text, who, localID, name)
                local a = at()
                fire("CHAT_MSG_ADDON", S.PREFIX, text, "CHANNEL", who, nil, nil, localID, name)
                local b = at()
                return ("ways %+d pings %+d echo %+d other %+d unknown %+d"):format(b.ways - a.ways, b.pings - a.pings, b.echo - a.echo,
                    b.other - a.other, b.unknown - a.unknown)
            end
            local OTHER, ME = "Other Player-Forever", "Test Player-Forever"
            local W1 = "WAAWaAoFAg"
            assert(W.State().joined == true and ns.SyncWayChannel() == 6, "test setup: /6 from the list for the sending and /gcr ways")
            local cases = {
                { "P", OTHER, 6, "GathercraftSync", "ways +0 pings +1 echo +0 other +0 unknown +0", "a foreign P on /6, only in the list" },
                { W1, OTHER, 6, "GathercraftSync", "ways +1 pings +0 echo +0 other +0 unknown +0", "a foreign W on /6, only in the list" },
                { "P", OTHER, 6, nil, "ways +0 pings +1 echo +0 other +0 unknown +0", "a foreign P, the number 6 alone" },
                { "P", ME, 6, "GathercraftSync", "ways +0 pings +0 echo +1 other +0 unknown +0", "the own echo on /6" },
                -- the control: another channel stays another channel
                { "P", OTHER, 2, "Trade", "ways +0 pings +0 echo +0 other +1 unknown +0", "a P from Trade (/2)" },
                { W1, OTHER, 2, "Trade", "ways +0 pings +0 echo +0 other +1 unknown +0", "a W from Trade (/2)" },
                { "P", OTHER, 6, "Trade", "ways +0 pings +0 echo +0 other +1 unknown +0", "the number 6 and another name" },
            }
            local fails = {}
            for _, c in ipairs(cases) do
                local got = event(c[1], c[2], c[3], c[4])
                if got ~= c[5] then fails[#fails + 1] = ("%s: %s (wanted %s)"):format(c[6], got, c[5]) end
            end
            -- nothing in the list either: a W dropped as "unknown", as before
            GetChannelList = function() return 1, "General", false, 2, "Trade", false end
            local R = ns.WaysReceive
            local d0 = R.dropped.unknown or 0
            local got = event(W1, OTHER, 6, "GathercraftSync")
            local d1 = R.dropped.unknown or 0
            if got ~= "ways +0 pings +0 echo +0 other +0 unknown +0" or d1 - d0 ~= 1 then
                fails[#fails + 1] = ("GathercraftSync nowhere: %s, W dropped as unknown %+d (wanted +1)"):format(got, d1 - d0)
            end
            assert(#fails == 0, #fails .. " case(s) wrong:\n" .. table.concat(fails, "\n"))
        end)
        GetChannelName, GetChannelList, UnitFullName, ns.Print = keep.chan, keep.list, keep.full, keep.print
        sync.enabled, sync.public = keep.enabled, keep.public
        db.waysShareOff, db.waysUseOff, db.waysCollector = keep.shareOff, keep.useOff, keep.collector
        restore()
        W.State()
        assert(ok, err)
    elseif part == "foreign" then
        -- (0.2.5 a5, R2-M1) Where a P or W came from (and whether its sender is blocked) is asked before anything that
        -- learns who oneself is: a message from another channel, or from a blocked player, moments after the own one
        -- with the same text never makes its sender "oneself". Codex' case through the real handler: the own short
        -- name "Test", Share off and Use on; the own P on GathercraftSync (7), at once a P of "Test Fern-Forever" on
        -- Trade (5) - other +1; 12 s later a P of the same player on 7 - a ping seen, not the own echo. The control
        -- "Test Elm-Forever" on 7: a ping seen. The same for a W; and a blocked player within the 10 s: nothing
        -- counted while blocked, a ping seen once he is no longer blocked.
        local advance = env.advance
        local db = ns.db
        local sync = db.sync
        local keep = { chan = GetChannelName, full = UnitFullName, name = UnitName, print = ns.Print, enabled = sync.enabled,
            public = sync.public, shareOff = db.waysShareOff, useOff = db.waysUseOff, collector = db.waysCollector }
        local ASH = "Test Ash-Forever"
        local ok, err = pcall(function()
            GetChannelName = function(name) if name == "GathercraftSync" then return 7, name end return 0 end
            UnitFullName = function(u) if u == "player" then return "Test", "Forever" end end
            UnitName = function(u) if u == "player" then return "Test" end return keep.name(u) end
            ns.Print = function() end
            sync.enabled, sync.public = true, true
            db.waysShareOff, db.waysUseOff, db.waysCollector = true, nil, nil
            local h = S.heard
            local function at() return { ways = h.ways, pings = h.pings, echo = h.echo, other = h.other, unknown = h.unknown } end
            local function event(text, who, localID, name)
                local a = at()
                env.fire("CHAT_MSG_ADDON", S.PREFIX, text, "CHANNEL", who, nil, nil, localID, name)
                local b = at()
                return ("ways %+d pings %+d echo %+d other %+d unknown %+d"):format(b.ways - a.ways, b.pings - a.pings, b.echo - a.echo,
                    b.other - a.other, b.unknown - a.unknown)
            end
            local function expect(got, want, what) assert(got == want, ("%s: %s (wanted %s)"):format(what, got, want)) end
            -- (the own message as the coordinator notes it when it goes)
            local function own(text) ns.SyncWaySent(text) end
            -- 1. the P (Codex' case)
            advance(11)
            own("P")
            expect(event("P", "Test Fern-Forever", 5, "Trade"), "ways +0 pings +0 echo +0 other +1 unknown +0", "a P of Test Fern on Trade right after the own P")
            advance(12)
            expect(event("P", "Test Fern-Forever", 7, "GathercraftSync"), "ways +0 pings +1 echo +0 other +0 unknown +0", "a P of Test Fern on GathercraftSync 12 s later")
            expect(event("P", "Test Elm-Forever", 7, "GathercraftSync"), "ways +0 pings +1 echo +0 other +0 unknown +0", "the control: a P of Test Elm on GathercraftSync")
            -- 2. the same for a W
            local W1 = "WAAWaAoFAg"
            own(W1)
            expect(event(W1, "Test Oak-Forever", 5, "Trade"), "ways +0 pings +0 echo +0 other +1 unknown +0", "the own W's text from Test Oak on Trade right after it")
            advance(12)
            expect(event(W1, "Test Oak-Forever", 7, "GathercraftSync"), "ways +1 pings +0 echo +0 other +0 unknown +0", "a W of Test Oak on GathercraftSync 12 s later")
            -- 3. a blocked player within the 10 s (on the right channel): nothing counted, nothing learned
            own("P")
            sync.blocked[ASH] = true
            expect(event("P", ASH, 7, "GathercraftSync"), "ways +0 pings +0 echo +0 other +0 unknown +0", "a P of the blocked Test Ash right after the own P")
            sync.blocked[ASH] = nil
            advance(12)
            expect(event("P", ASH, 7, "GathercraftSync"), "ways +0 pings +1 echo +0 other +0 unknown +0", "a P of Test Ash, no longer blocked, 12 s later")
        end)
        GetChannelName, UnitFullName, UnitName, ns.Print = keep.chan, keep.full, keep.name, keep.print
        sync.blocked[ASH] = nil
        sync.enabled, sync.public = keep.enabled, keep.public
        db.waysShareOff, db.waysUseOff, db.waysCollector = keep.shareOff, keep.useOff, keep.collector
        restore()
        assert(ok, err)
    elseif part == "heardlog" then
        -- (0.2.5 a5) /gcr ways heard: the last five P/W messages heard, through the real handler and the real command -
        -- kind, distribution, the channel fields, GathercraftSync's number now, what each counted as, the types of the
        -- event's fields 5-9; the oldest of six is gone; no name, no recipient, no content in what it says; a value that
        -- cannot be read "not readable"; a blocked player's not kept; after a /reload: nothing. Its texts translated.
        local fire, slash = env.fire, env.slash
        local db = ns.db
        local sync = db.sync
        local L = ns.L
        local printed = {}
        local keep = { chan = GetChannelName, full = UnitFullName, print = ns.Print, enabled = sync.enabled, public = sync.public,
            shareOff = db.waysShareOff, useOff = db.waysUseOff, collector = db.waysCollector, secret = rawget(_G, "issecretvalue") }
        local OTHER, ME, BLOCKED, TARGET = "Other Player-Forever", "Test Player-Forever", "Blocked Heard-Forever", "Some Target-Forever"
        local W1 = "WAAWaAoFAg"
        local ok, err = pcall(function()
            GetChannelName = function(name) if name == "GathercraftSync" then return 7, name end return 0 end
            UnitFullName = function(u) if u == "player" then return "Test Player", "Forever" end end
            ns.Print = function(t) printed[#printed + 1] = t end
            sync.enabled, sync.public = true, true
            db.waysShareOff, db.waysUseOff, db.waysCollector = nil, nil, nil
            -- (0.2.5 a6: the switches are set in the saved data alone here, in the frame the messages come in - the state
            -- is read once after it, as every frame's work does; a W that comes in the very frame of such a change,
            -- before the state is read, is dropped as aborted: see the receiver's test "S4a-3: arrival")
            W.State()
            local function event(text, who, dist, localID, name, f5, f6, f9)
                fire("CHAT_MSG_ADDON", S.PREFIX, text, dist or "CHANNEL", who, f5, f6, localID, name, f9)
            end
            event("P", OTHER, "CHANNEL", 5, "Trade")                    -- (the oldest: gone at the end)
            event(W1, OTHER, "CHANNEL", 7, "GathercraftSync")
            event("P", ME, "CHANNEL", 7, "GathercraftSync")
            event("P", OTHER, "CHANNEL")
            event("P", OTHER, "GUILD")
            local n0 = #S.heardLog
            sync.blocked[BLOCKED] = true
            event("P", BLOCKED, "CHANNEL", 7, "GathercraftSync")
            sync.blocked[BLOCKED] = nil
            assert(#S.heardLog == n0 and S.heardLog[#S.heardLog].distribution == "GUILD", "a blocked player's message was kept")
            -- (a channel number that cannot be read; a recipient-like 5th field, numbers in the 6th and 9th)
            _G.issecretvalue = function(v) return v == 99 end
            event("P", OTHER, "CHANNEL", 99, nil, TARGET, 0, 0)
            _G.issecretvalue = keep.secret
            printed = {}
            slash("ways heard")
            local nr, none = L["not readable"], L["not joined"]
            local line = L["  %d. %s, %s, channel %s / %s, GathercraftSync now %s: %s; fields 5-9: %s"]
            -- (0.2.6 syncdiag) under each message its text's length and its first 5 characters
            local text = L["     text: %d characters, begins %s"]
            local want = {
                (L["Ways heard: the last %d P/W messages looked at, the newest first (kept in memory only). Messages turned away for a full window, full places or a burst are only counted (see /gcr ways):"]):format(5),
                line:format(1, "P", "CHANNEL", nr, "-", "7", "unknown", "string, number, " .. nr .. ", nil, number"), text:format(1, "P"),
                line:format(2, "P", "GUILD", "-", "-", "7", "other", "nil, nil, nil, nil, nil"), text:format(1, "P"),
                line:format(3, "P", "CHANNEL", "-", "-", "7", "unknown", "nil, nil, nil, nil, nil"), text:format(1, "P"),
                line:format(4, "P", "CHANNEL", "7", "GathercraftSync", "7", "self", "nil, nil, number, string, nil"), text:format(1, "P"),
                line:format(5, "W", "CHANNEL", "7", "GathercraftSync", "7", "foreign, waiting", "nil, nil, number, string, nil"), -- (0.2.5 a6: with what became of the W)
                text:format(10, "WAAWa"),
            }
            assert(#printed == #want, ("/gcr ways heard said %d lines, not %d: %s"):format(#printed, #want, table.concat(printed, " | ")))
            for i = 1, #want do assert(printed[i] == want[i], ("line %d: %s (wanted %s)"):format(i, tostring(printed[i]), want[i])) end
            for _, l in ipairs(printed) do
                for _, w in ipairs({ OTHER, ME, BLOCKED, TARGET, "Other Player", "Test Player", "Some Target", W1 }) do
                    assert(not l:find(w, 1, true), "a name or the content in what it says: " .. l)
                end
            end
            -- GathercraftSync not joined: its number "not joined"
            GetChannelName = function() return 0 end
            event("P", OTHER, "CHANNEL", 7, "GathercraftSync")
            printed = {}
            S.HeardCommand()
            assert(printed[2] == line:format(1, "P", "CHANNEL", "7", "GathercraftSync", none, "unknown", "nil, nil, number, string, nil"),
                "GathercraftSync not joined: " .. tostring(printed[2]))
            -- the help names it
            printed = {}
            slash("ways help")
            local helpText = L["  /gcr ways heard   - the last five P/W messages heard (kept in memory only)"]
            local found = false
            for _, l in ipairs(printed) do if l == helpText then found = true end end
            assert(found, "the help does not name /gcr ways heard")
            -- after a /reload: nothing (memory only)
            local command = W.Command
            local fresh = setmetatable({ db = false }, { __index = ns })
            assert(loadfile(env.root .. "/WaysSend.lua"))("Gathercraft", fresh)
            W.Command = command
            local F = rawget(fresh, "WaysSend")
            assert(F and F ~= S, "test setup: a sender of its own")
            printed = {}
            F.HeardCommand()
            assert(#printed == 1 and printed[1] == L["Ways heard: nothing since the load (kept in memory only)."], "after a /reload: " .. table.concat(printed, " | "))
            -- the texts in every translation, with the same placeholders
            local keys = { "Ways heard: nothing since the load (kept in memory only).",
                "Ways heard: the last %d P/W messages looked at, the newest first (kept in memory only). Messages turned away for a full window, full places or a burst are only counted (see /gcr ways):",
                "  %d. %s, %s, channel %s / %s, GathercraftSync now %s: %s; fields 5-9: %s", "not readable",
                "     text: %d characters, begins %s",
                "  /gcr ways heard   - the last five P/W messages heard (kept in memory only)" }
            for lang, dict in pairs(ns.Locales) do
                for _, k in ipairs(keys) do
                    local tr = dict[k]
                    assert(type(tr) == "string" and tr ~= "" and tr ~= k, ("%s: %q not translated"):format(lang, k))
                    local function marks(s) local m = {} for x in s:gmatch("%%[ds]") do m[#m + 1] = x end return table.concat(m) end
                    assert(marks(tr) == marks(k), ("%s: %q has other placeholders"):format(lang, k))
                end
            end
        end)
        _G.issecretvalue = keep.secret
        GetChannelName, UnitFullName, ns.Print = keep.chan, keep.full, keep.print
        sync.blocked[BLOCKED] = nil
        sync.enabled, sync.public = keep.enabled, keep.public
        db.waysShareOff, db.waysUseOff, db.waysCollector = keep.shareOff, keep.useOff, keep.collector
        restore()
        assert(ok, err)
    elseif part == "rebuild" then
        -- (0.2.5 a5, R2-M3) A message made anew after the check before sending (its making put off to the next bite)
        -- looks at its keys again right before they are encoded, as every message does: touched, of today, gone or
        -- with another value since - not in the message; touched, of today or changed: in rest. Codex' case: a
        -- message of A, B and C; A touched; the take drops it (A into rest, B and C kept for the new one); then B
        -- touched; then the work. The new message holds only C, B is in rest; only C goes; A and B in the next session.
        local keepState = W.State
        local state = { send = true, generation = 1 }
        local okT, errT = pcall(function()
            local today = 20000 % 16384
            local old = pack(100, 0, today - 5)
            local A, B, C = key(10, 3, 5), key(11, 3, 5), key(12, 3, 5)
            local e = { [A] = old, [B] = old, [C] = old }
            setup({ [1434] = e }, today)
            W.State = function() return state end
            S.Reset()
            local function work()
                for _ = 1, 200 do
                    S.Work(64)
                    if S.queue[1] then return S.queue[1] end
                end
            end
            local function rows(text) local _, r, n = W.Decode(text) return r or {}, n or 0 end
            local made = work()
            assert(made and made.steps == 3, "test setup: a message of A, B and C")
            touched[A] = true
            local now = GetTime() + 1 -- (the coordinator's tick in a later frame than the one that made it)
            assert(S.Take(now) == nil and #S.queue == 0 and S.Job() and S.Job().rebuild, "test setup: the take drops the message for a new one")
            touched[B] = true
            local q = work()
            assert(q and q.text, "the new message was not made")
            local r, n = rows(q.text)
            local pass = passOf(1434)
            assert(n == 1 and r[C] and not r[B] and #q.keys == 1, ("the new message holds %d keys (B in it: %s)"):format(n, tostring(r[B] ~= nil)))
            assert(S.InRest(pass, A) and S.InRest(pass, B), ("rest after it: A %s, B %s"):format(tostring(S.InRest(pass, A)), tostring(S.InRest(pass, B))))
            local text = S.Take(now)
            assert(text == q.text, "the new message did not go")
            S.Result(true, now)
            -- the next session: A and B go from rest, the pass closes
            S.Reset()
            for k in pairs(touched) do touched[k] = nil end
            local sent = {}
            for _ = 1, 20 do
                local m = work()
                if not m then break end
                now = now + 61
                local t = S.Take(now)
                assert(t, "a message of the next session did not go")
                for k in pairs(rows(t)) do sent[k] = (sent[k] or 0) + 1 end
                S.Result(true, now)
            end
            assert(sent[A] == 1 and sent[B] == 1 and not sent[C] and mark(1434) == today - 1,
                ("the next session: A %s, B %s, C %s, the mark %s"):format(tostring(sent[A]), tostring(sent[B]), tostring(sent[C]), tostring(mark(1434))))
            -- (R2-M2) a key touched while the message is being made in bites (its keys looked at already, the encoding
            -- under way): the bite that would put the message into the queue looks again - not in the message, in rest
            S.Reset()
            for k in pairs(touched) do touched[k] = nil end
            local e2 = {}
            for x = 0, 239 do e2[key(x, 3, 5)] = old end
            setup({ [1434] = e2 }, today)
            S.Reset()
            local T = key(100, 3, 5)
            local j
            for _ = 1, 200 do
                S.Work(64)
                j = S.Job()
                if j and j.phase == "make" then break end
            end
            assert(j and j.phase == "make" and not j.rebuild, "test setup: a message of 240 keys being made")
            touched[T] = true
            local m = work()
            assert(m, "the message was not made")
            local r = rows(m.text)
            local inMsg = r[T] ~= nil or m.values[T] ~= nil
            assert(not inMsg and S.InRest(passOf(1434), T) and m.steps >= 200,
                ("touched while it was made: in the message %s, in rest %s, %d steps"):format(tostring(inMsg), tostring(S.InRest(passOf(1434), T)), m.steps))
        end)
        W.State = keepState
        S.Reset()
        restore()
        if not okT then error(errT, 0) end
    elseif part == "keepfree" then
        -- (0.2.5 a5, R2-M2) The work frame keeps free what the coordinator spent in its frame, and foresees a bite as dear
        -- as BITE_MS at the least - by a clock the test moves: each reading a fixed step on (each bite as long as it).
        -- Bites of 0.08 ms: three in a frame (0.24, then 0.32 would be over FRAME_MS); with 0.08 ms of the coordinator's
        -- in the same frame two; with its 0.08 ms in the frame before, three. Bites of 0.01 ms: not up to FRAME_MS, but
        -- to FRAME_MS less BITE_MS (20, not 30).
        -- (0.2.5 a7, S4a-3 R1-M2) The reserve: no bite begins later than 0.2 ms into the frame - so a bite twice as
        -- dear as the dearest foreseen (0.2 ms in place of BITE_MS), at the last moment a bite may begin, still ends by
        -- 0.4 ms of the frame, and 0.1 ms of the 0.5 ms are left for what the frame's own clock does not see.
        local keepState, keepClock = W.State, S.clock
        local state = { send = true, generation = 1 }
        local okK, errK = pcall(function()
            local today = 20000 % 16384
            local e = {}
            for y = 0, 39 do for x = 0, 199 do e[key(x, y, 5)] = pack(100, 0, today - 5) end end
            setup({ [1435] = e }, today)
            ns.PathsGrid = function(id) if id == 1435 then return 512, 64 end end
            ns.db.waysDay = { day = today, steps = S.LIMITS.daySteps } -- (the day full: the sorting is the frames' work)
            W.State = function() return state end
            local t, step, reads = 0, 0.08, 0
            -- (dearAt: the reading after which the clock goes on by dear - the bite that begins then is that long)
            local dearAt, dear, began, first, last = nil, 0, 0, 0, 0
            S.clock = function()
                local v = t
                reads = reads + 1
                if reads == 1 then first = v end
                last = v
                if reads == dearAt then
                    began = v - first
                    t = t + dear
                else
                    t = t + step
                end
                return v
            end
            local function bites()
                reads = 0
                S.Frame()
                return reads - 1
            end
            local function fresh()
                S.Reset()
                for _ = 1, 3 do S.Work(64) end -- (the sorting under way)
            end
            -- (0.2.5 a6, S4a-3: what a message that came or the coordinator cost earlier at this same time of the mock is
            -- not this test's - a frame clears it; and the receiver, which takes turns with the sender in the frame, has
            -- seen this test's state by then and has nothing to do: its turns read no clock)
            S.Frame()
            fresh()
            local now = GetTime()
            step = 0.08
            local b0 = bites()
            S.Take(now)
            local b1 = bites()
            S.Take(now - 1)
            local b2 = bites()
            assert(b0 == 3 and b1 == 2 and b2 == 3, ("bites of 0.08 ms: %d alone, %d after 0.08 ms of the coordinator in the frame, %d after it in the frame before"):format(b0, b1, b2))
            step = 0.01
            local b3 = bites()
            local want = math.floor((S.FRAME_MS - S.BITE_MS) / 0.01 + 0.5)
            assert(b3 >= want - 1 and b3 <= want + 1, ("bites of 0.01 ms: %d in a frame (wanted %d, one more or less by rounding)"):format(b3, want))
            -- (R1-M2) the reserve. The last bite of such a frame, 0.2 ms dear: when it began, when the frame's work ended
            assert(S.BITE_MS == 0.1, "test setup: the dearest bite foreseen is " .. S.BITE_MS)
            dearAt, dear = b3, 0.2
            local b4 = bites()
            dearAt = nil
            local ended = last - first
            assert(b4 == b3 and began > 0.15 and began <= 0.2 + 1e-9,
                ("the last bite of a frame of small bites began at %.3f ms (%d bites; the latest a bite may begin: 0.2 ms)"):format(began, b4))
            assert(ended <= 0.4 + 1e-9, ("a bite of 0.2 ms at the last moment: the frame's work ended at %.3f ms (held: 0.4 ms)"):format(ended))
            -- (and the same with messages that came in the frame: each foreseen at ARRIVE_MS, the last bite that much earlier)
            -- (this part's saved data has no Sync switches: for the ten messages it has them, on)
            ns.db.sync = { enabled = true, public = true, blocked = {} }
            for i = 1, 10 do S.Heard("X", "CHANNEL", "Junk" .. i .. "-Forever", 7, "GathercraftSync") end
            ns.db.sync = nil
            reads = 0
            dearAt, dear = 1000, 0
            S.Frame()
            local b5 = reads - 1
            local wantCame = math.floor((S.FRAME_MS - S.BITE_MS - 10 * S.ARRIVE_MS) / 0.01 + 0.5)
            dearAt = nil
            assert(b5 >= wantCame - 1 and b5 <= wantCame + 1 and b5 < b3,
                ("bites of 0.01 ms with 10 messages that came in the frame: %d (wanted %d; %d without them)"):format(b5, wantCame, b3))
        end)
        W.State, S.clock = keepState, keepClock
        S.Reset()
        restore()
        if not okK then error(errK, 0) end
    elseif part == "secret" then
        -- (0.2.5 a5, R2-N1) Where the game has its protection API (issecretvalue), the encoder asks it for every key and
        -- value itself: one marked as protected - even a number that can still be compared - makes no W, as the check
        -- piece by piece of before. Without the API (as in Classic) the fast pass is as it was.
        local keepGrid, keepSecret = ns.PathsGrid, rawget(_G, "issecretvalue")
        ns.PathsGrid = function(id) if id == 1434 then return 512, 64 end end
        local okS, errS = pcall(function()
            local today = 20000 % 16384
            local edges = {}
            for x = 0, 9 do edges[key(x, 3, 5)] = pack(100, 0, today - 5) end
            local k5 = key(5, 3, 5)
            edges[k5] = pack(150, 0, today - 5) -- (a value of its own: marked alone)
            _G.issecretvalue = nil
            local plain = W.Encode(1434, edges)
            assert(plain and #plain == 1, "test setup: without the API the ten pieces make one W")
            local mark
            _G.issecretvalue = function(v) return mark ~= nil and v == mark end
            local list = W.Encode(1434, edges)
            assert(list and #list == 1 and list[1] == plain[1], "with the API and nothing protected: not the same W")
            mark = k5
            assert(W.Encode(1434, edges) == nil, "a key marked as protected: a W was made")
            mark = edges[k5]
            assert(W.Encode(1434, edges) == nil, "a value marked as protected: a W was made")
            -- the sender's message never holds the protected piece (as before: it is made of the keys before it)
            local keys, values = {}, {}
            for k, v in pairs(edges) do keys[#keys + 1], values[k] = k, v end
            table.sort(keys)
            for _, m in ipairs({ k5, edges[k5] }) do
                mark = m
                local msg = S.Make(1434, keys, values, 0, false, nil)
                local inMsg = false
                if msg then
                    local _, rows = W.Decode(msg.text)
                    inMsg = (rows and rows[k5] ~= nil) or msg.values[k5] ~= nil
                end
                assert(not inMsg, (m == k5 and "a protected key" or "a protected value") .. " in the sender's message")
            end
            mark = nil
            local msg = S.Make(1434, keys, values, 0, false, nil)
            assert(msg and msg.steps == 10, "nothing protected: not one message of the ten pieces")
        end)
        _G.issecretvalue = keepSecret
        ns.PathsGrid = keepGrid
        if not okS then error(errS, 0) end
    elseif part == "notice" then
        -- The first notice (F3 §10): once per character, its time saved; the first ways message not before
        -- 10 min after it and 5 min after the login, also over /reload; with Share off: nothing at all
        local fire, advance = env.fire, env.advance
        local db = ns.db
        local sync = db.sync
        local printed, out = {}, {}
        local keep = { print = ns.Print, send = C_ChatInfo.SendAddonMessage, enabled = sync.enabled, public = sync.public,
            shareOff = db.waysShareOff, notices = db.waysShareNotices, paths = db.paths, pass = db.waysPass, shared = db.waysShared, day = db.waysDay }
        local ok, err = pcall(function()
            advance(80)
            ns.Print = function(t) printed[#printed + 1] = t end
            C_ChatInfo.SendAddonMessage = function(prefix, msg)
                out[#out + 1] = { prefix = prefix, msg = msg, t = GetTime() }
                return 0
            end
            local function notices()
                local n = 0
                for _, t in ipairs(printed) do if t == ns.L[S.NOTICE] then n = n + 1 end end
                return n
            end
            local function ways()
                local n = 0
                for _, o in ipairs(out) do if o.prefix == S.PREFIX then n = n + 1 end end
                return n
            end
            local today = ns.PathsToday()
            ns.PathsGrid = function(id) if id == 1434 then return 512, 32 end end
            local function pieces()
                local e = {}
                for x = 0, 9 do e[key(x, 2, 5)] = pack(100, 0, today - 5) end
                db.paths = { zones = { [1434] = { n = 10, e = e } } }
                db.waysPass, db.waysShared, db.waysDay = nil, nil, nil
            end
            sync.enabled, sync.public = true, true
            -- 1. a character that never saw it: one notice once the channel is joined, its time saved
            db.waysShareOff, db.waysShareNotices = nil, nil
            pieces()
            fire("PLAYER_LOGIN")
            advance(20)
            local who = ns.PlayerKey()
            assert(notices() == 1 and type(db.waysShareNotices) == "table" and type(db.waysShareNotices[who]) == "number",
                ("the first notice: %d, saved %s"):format(notices(), tostring(db.waysShareNotices and db.waysShareNotices[who])))
            local noticeAt = db.waysShareNotices[who]
            assert(math.abs(noticeAt - time()) <= 20, "the notice's time is not the time it was shown")
            -- 2. not before 10 min after the notice: a /reload at 8 min - then not before 5 min after it (13 min)
            advance(460)
            assert(ways() == 0, "a ways message within 10 min of the notice")
            fire("PLAYER_LOGIN")
            local reloadAt = time()
            advance(20)
            assert(notices() == 1, "the notice again after a /reload")
            advance(250)
            assert(ways() == 0 and time() - reloadAt < 300, "a ways message within 5 min of the /reload")
            advance(60)
            assert(ways() == 1 and time() - noticeAt >= 600, ("the first ways message: %d, %d s after the notice"):format(ways(), time() - noticeAt))
            -- 3. Share off before the first login ("off = today"): no notice, no ways message, nothing new saved
            printed, out = {}, {}
            db.waysShareOff, db.waysShareNotices = true, nil
            pieces()
            local function snapshot()
                local keys = {}
                for k in pairs(db) do keys[#keys + 1] = tostring(k) end
                table.sort(keys)
                return table.concat(keys, ",")
            end
            local before = snapshot()
            fire("PLAYER_LOGIN")
            advance(900)
            assert(notices() == 0 and ways() == 0, "Share off: a notice or a ways message")
            assert(snapshot() == before and db.waysShareNotices == nil and db.waysPass == nil and db.waysShared == nil and db.waysDay == nil,
                "Share off: something new in the saved data")
            -- 4. Share on but not in the public channel: no notice (it says the character is seen there)
            db.waysShareOff = nil
            local chan = GetChannelName
            GetChannelName = function() return 0 end
            local inner, innerErr = pcall(function()
                fire("PLAYER_LOGIN")
                advance(60)
                assert(notices() == 0 and db.waysShareNotices == nil, "a notice without the public channel")
            end)
            GetChannelName = chan
            if not inner then error(innerErr, 0) end
            -- 5. the old S4a-1 hint is gone everywhere; the notice has its nine translations, each with both "›"
            -- (0.2.5 a4, Sven 26.11.) and its way there names the section and the switch as they are labelled - in
            -- English and in every translation: "› Sharing › Share ridden ways." (the tab's name, Options, as the
            -- translations write it in such paths)
            local SEP = " \226\128\186 "
            assert(S.NOTICE:sub(-(#SEP + #"Sharing" + #SEP + #"Share ridden ways." )) == SEP .. "Sharing" .. SEP .. "Share ridden ways.",
                "the notice does not name the switch as it is labelled: " .. S.NOTICE)
            for lang, dict in pairs(ns.Locales) do
                for k in pairs(dict) do assert(not tostring(k):find("This build sends no ways", 1, true), lang .. ": the old hint is still there") end
                local t = dict[S.NOTICE]
                assert(type(t) == "string" and t ~= "" and t ~= S.NOTICE and select(2, t:gsub("\226\128\186", "")) == 2 and t:find("10", 1, true),
                    lang .. ": the notice is not translated")
                local section, switch = dict["Sharing"], dict["Share ridden ways"]
                assert(type(section) == "string" and type(switch) == "string" and t:find(SEP .. section .. SEP .. switch, 1, true),
                    ("%s: the notice does not name the section and the switch as they are labelled (%s, %s): %s"):format(lang, tostring(section), tostring(switch), t))
            end
        end)
        ns.Print, C_ChatInfo.SendAddonMessage = keep.print, keep.send
        sync.enabled, sync.public = keep.enabled, keep.public
        db.waysShareOff, db.waysShareNotices = keep.shareOff, keep.notices
        db.paths, db.waysPass, db.waysShared, db.waysDay = keep.paths, keep.pass, keep.shared, keep.day
        S.Reset()
        restore()
        assert(ok, err)
    elseif part == "receive" then
        -- (part 9, F4.3 §3 and §5, F4.4 §1-2) No receiving yet. GathercraftW is only counted - from the public
        -- channel, never from a blocked player, the own echo apart; nothing saved, nothing answered. With Share,
        -- Use and the collector off: not registered in a fresh session, and after switching off dropped first
        -- of all. A W under Gathercraft ends right after the prefix: Codex' 39-plus-1 probe imports at once.
        local fire, advance = env.fire, env.advance
        local db = ns.db
        local sync = db.sync
        local WTEXT = "WAAWaAoFAg"
        local regs, out, printed = {}, {}, {}
        local counts = {}
        for k, v in pairs(sync.counts or {}) do counts[k] = v end
        local keep = { reg = C_ChatInfo.RegisterAddonMessagePrefix, send = C_ChatInfo.SendAddonMessage, print = ns.Print,
            full = UnitFullName, chan = GetChannelName, enabled = sync.enabled, public = sync.public,
            shareOff = db.waysShareOff, useOff = db.waysUseOff, collector = db.waysCollector }
        local fresh
        local maps = { 2531, 2532, 2533, 2534, 2535 }
        local ok, err = pcall(function()
            C_ChatInfo.RegisterAddonMessagePrefix = function(p) regs[#regs + 1] = p return true end
            C_ChatInfo.SendAddonMessage = function(prefix, msg) out[#out + 1] = { prefix = prefix, msg = msg } return 0 end
            ns.Print = function(t) printed[#printed + 1] = t end
            UnitFullName = function(u) if u == "player" then return "Test Player", "Forever" end end
            sync.enabled, sync.public = true, true
            local function msg(prefix, text, who, dist)
                fire("CHAT_MSG_ADDON", prefix, text, dist or "CHANNEL", who, nil, nil, nil, "GathercraftSync")
            end
            local function regsW()
                local n = 0
                for _, p in ipairs(regs) do if p == S.PREFIX then n = n + 1 end end
                return n
            end
            local function waysOut()
                local n = 0
                for _, o in ipairs(out) do if o.prefix == S.PREFIX then n = n + 1 end end
                return n
            end
            local h = S.heard
            local function heard() return { ways = h.ways, pings = h.pings, echo = h.echo, misaddressed = h.misaddressed } end
            local function moved(a, what)
                local b = heard()
                return ("ways %+d, pings %+d, echo %+d, misaddressed %+d (%s)"):format(b.ways - a.ways, b.pings - a.pings,
                    b.echo - a.echo, b.misaddressed - a.misaddressed, what)
            end
            local function same(a, b) return a.ways == b.ways and a.pings == b.pings and a.echo == b.echo and a.misaddressed == b.misaddressed end
            local function snapshot()
                local keys = {}
                for k, v in pairs(db) do keys[#keys + 1] = tostring(k) .. "=" .. type(v) end
                table.sort(keys)
                local w = {}
                for _, k in ipairs({ "waysPass", "waysShared", "waysDay", "waysShareNotices" }) do
                    local t = db[k]
                    if type(t) == "table" then
                        local inner = {}
                        for a, b in pairs(t) do inner[#inner + 1] = tostring(a) .. ":" .. tostring(type(b) == "table" and "t" or b) end
                        table.sort(inner)
                        w[#w + 1] = k .. "{" .. table.concat(inner, ",") .. "}"
                    end
                end
                return table.concat(keys, ",") .. "|" .. table.concat(w, ";")
            end
            local stats = ns.SyncStatsRef
            assert(type(stats) == "table" and type(stats.dropped) == "number", "test setup: Sync's statistics")
            local function peers()
                local n = 0
                for _ in pairs(stats.peers) do n = n + 1 end
                return n
            end

            -- 1. a fresh session, Share, Use and the collector off: GathercraftW is never registered
            advance(2)
            assert(S.Registered(), "test setup: this session registered the prefix (Share on)")
            db.waysShareOff, db.waysUseOff, db.waysCollector = true, true, nil
            local fdb = { waysShareOff = true, waysUseOff = true, sync = { enabled = true, public = true, blocked = {} } }
            fresh = setmetatable({ db = fdb }, { __index = ns })
            -- (the second file wraps the shared /gcr ways command for its ping: this session keeps its own)
            local command = W.Command
            assert(loadfile(env.root .. "/WaysSend.lua"))("Gathercraft", fresh)
            W.Command = command
            local F = rawget(fresh, "WaysSend")
            assert(F and F ~= S and ns.WaysSend == S, "test setup: a second sender of its own")
            fire("PLAYER_LOGIN")
            advance(30)
            assert(regsW() == 0 and not F.Registered(), "all off, a fresh session: GathercraftW registered")
            -- the same session, the collector on: registered, once; off again: not again
            fdb.waysCollector = true
            advance(2)
            assert(regsW() == 1 and F.Registered(), ("the collector on: %d registrations"):format(regsW()))
            fdb.waysCollector = nil
            advance(2)
            assert(regsW() == 1, "registered again")
            rawset(fresh, "db", false)

            -- 2. registered (this session), then all off: P and W are dropped first of all - nothing counted,
            -- sent, printed or saved, no node counter or peer moved
            local before, sentBefore, printedBefore, heardBefore = snapshot(), #out, #printed, heard()
            local receivedBefore, peersBefore = stats.received, peers()
            for i = 1, 5 do
                msg(S.PREFIX, "P", "Other" .. i .. "-Forever")
                msg(S.PREFIX, WTEXT, "Other" .. i .. "-Forever")
                msg(S.PREFIX, "P", "Test Player-Forever")
            end
            assert(same(heard(), heardBefore), "all off: " .. moved(heardBefore, "counted"))
            assert(#out == sentBefore and #printed == printedBefore, "all off: something sent or printed")
            assert(snapshot() == before, "all off: something new saved")
            assert(stats.received == receivedBefore and peers() == peersBefore, "all off: a node counter or the peer list moved")

            -- 3. Use on (Share and the collector off): counted - the W and P of others, the own echo apart;
            -- nothing answered, nothing saved, no node counter or peer
            db.waysUseOff = nil
            before, sentBefore, heardBefore = snapshot(), #out, heard()
            msg(S.PREFIX, WTEXT, "Other1-Forever")
            msg(S.PREFIX, "P", "Other2-Forever")
            msg(S.PREFIX, "P", "Test Player-Forever")
            msg(S.PREFIX, WTEXT, "Test Player-Forever")
            local now = heard()
            assert(now.ways == heardBefore.ways + 1 and now.pings == heardBefore.pings + 1 and now.echo == heardBefore.echo + 1
                and now.misaddressed == heardBefore.misaddressed, "Use on: " .. moved(heardBefore, "one W, one P, one own echo"))
            assert(#out == sentBefore and snapshot() == before, "Use on: something sent or saved")
            assert(stats.received == receivedBefore and peers() == peersBefore, "Use on: a node counter or the peer list moved")
            -- not counted: a blocked player, the guild, public sharing off, Sync off, the channel not joined,
            -- the own identity not certain
            heardBefore = heard()
            sync.blocked["Blocked-Forever"] = true
            msg(S.PREFIX, "P", "Blocked-Forever")
            sync.blocked["Blocked-Forever"] = nil
            msg(S.PREFIX, "P", "Other3-Forever", "GUILD")
            sync.public = false
            msg(S.PREFIX, "P", "Other4-Forever")
            sync.public, sync.enabled = true, false
            msg(S.PREFIX, "P", "Other5-Forever")
            sync.enabled = true
            GetChannelName = function() return 0 end
            msg(S.PREFIX, "P", "Other6-Forever")
            GetChannelName = keep.chan
            UnitFullName = function() end
            msg(S.PREFIX, "P", "Other7-Forever")
            UnitFullName = function(u) if u == "player" then return "Test Player", "Forever" end end
            assert(same(heard(), heardBefore), "counted where it may not: " .. moved(heardBefore, "nothing"))
            -- the echo of an own ways text from a two-part name the client does not know yet: the own echo
            heardBefore = heard()
            local name = UnitName
            UnitName = function(u) if u == "player" then return "Test" end return name(u) end
            UnitFullName = function(u) if u == "player" then return "Test", "Forever" end end
            local okEcho, errEcho = pcall(function()
                ns.SyncWaySent("P")
                msg(S.PREFIX, "P", "Test Earthroot-Forever")
                assert(h.echo == heardBefore.echo + 1 and h.pings == heardBefore.pings, "a two-part name: " .. moved(heardBefore, "one own echo"))
            end)
            UnitName = name
            UnitFullName = function(u) if u == "player" then return "Test Player", "Forever" end end
            if not okEcho then error(errEcho, 0) end

            -- 4. (F4.4 §1) a W under Gathercraft ends right after the prefix: Codex' probe on this client - in one
            -- second 39 node messages (two reports of the probe's spot, 37 of others), then the third report
            local function probe(map, withW)
                advance(1.5)
                sync.pending[map], sync.pending[map + 1] = nil, nil
                local id = "o99" .. map
                local entry = ("N:%d;%s,h,5000,5000,2447"):format(map, id)
                msg("Gathercraft", entry, "ProbeA-Forever")
                msg("Gathercraft", entry, "ProbeB-Forever")
                local p = sync.pending[map] and sync.pending[map][1]
                assert(p and p.rc == 2 and not ns.FindNode(map, id, 0.5, 0.5, 1), "probe setup: two reports waiting")
                for i = 1, 37 do
                    msg("Gathercraft", ("N:%d;o99%d%02d,h,%d,1000,2447"):format(map + 1, map, i, 500 + i * 250), "Filler" .. i .. "-Forever")
                end
                local dropped, mis = stats.dropped, h.misaddressed
                if withW then msg("Gathercraft", WTEXT, "ProbeC-Forever") end
                msg("Gathercraft", entry, "ProbeC-Forever")
                return ns.FindNode(map, id, 0.5, 0.5, 1) ~= nil, stats.dropped - dropped, h.misaddressed - mis
            end
            local imported, lost = probe(2531, false)
            assert(imported and lost == 0, "the 40 node messages alone: the spot not imported at once")
            local imported2, lost2, mis2 = probe(2533, true)
            assert(imported2 and lost2 == 0 and mis2 == 1, ("a W under Gathercraft before the third report: imported %s, %d lost in the node budget, %d misaddressed")
                :format(tostring(imported2), lost2, mis2))
            -- (F4.3 §5) 40 node messages and 10 W under the own prefix in one second: every node message through,
            -- the 10 W counted (their own window comes with S4a-3)
            advance(1.5)
            local dropped0, ways0 = stats.dropped, h.ways
            for i = 1, 10 do msg(S.PREFIX, WTEXT, "Wsender" .. i .. "-Forever") end
            for i = 1, 40 do msg("Gathercraft", ("N:2535;o99253%02d,h,%d,2000,2447"):format(i, 240 * i), "Node" .. i .. "-Forever") end
            assert(stats.dropped == dropped0 and h.ways - ways0 == 10 and #(sync.pending[2535] or {}) == 40,
                ("40 N and 10 W: %d lost, %d W counted, %d reports waiting"):format(stats.dropped - dropped0, h.ways - ways0, #(sync.pending[2535] or {})))
        end)
        C_ChatInfo.RegisterAddonMessagePrefix, C_ChatInfo.SendAddonMessage, ns.Print = keep.reg, keep.send, keep.print
        UnitFullName, GetChannelName = keep.full, keep.chan
        sync.enabled, sync.public = keep.enabled, keep.public
        db.waysShareOff, db.waysUseOff, db.waysCollector = keep.shareOff, keep.useOff, keep.collector
        if fresh then rawset(fresh, "db", false) end
        for _, m in ipairs(maps) do
            sync.pending[m] = nil
            if ns.db.nodes then ns.db.nodes[m] = nil end
        end
        if sync.counts then
            for k in pairs(sync.counts) do sync.counts[k] = counts[k] end
        end
        restore()
        assert(ok, err)
    elseif part == "ping" then
        -- (part 10, F4.4 §3) /gcr ways ping: only with Sync, the public channel and Share or Use on; through the
        -- coordinator with the nodes first - busy is said, never queued or sent later; one attempt in a sliding
        -- 60 s, a refused one too; no way steps, nothing saved; the own echo reported once
        local fire, advance, slash = env.fire, env.advance, env.slash
        local db = ns.db
        local sync = db.sync
        local L = ns.L
        local out, printed = {}, {}
        local answer = 0
        local keep = { send = C_ChatInfo.SendAddonMessage, print = ns.Print, full = UnitFullName, chan = GetChannelName,
            random = math.random, enabled = sync.enabled, public = sync.public, shareOff = db.waysShareOff,
            useOff = db.waysUseOff, collector = db.waysCollector, nodes = ns.db.nodes[1412] and #ns.db.nodes[1412] }
        local ok, err = pcall(function()
            C_ChatInfo.SendAddonMessage = function(prefix, msg)
                out[#out + 1] = { prefix = prefix, msg = msg, t = GetTime() }
                if answer == "error" then error("refused by the mock") end
                return answer
            end
            ns.Print = function(t) printed[#printed + 1] = t end
            UnitFullName = function(u) if u == "player" then return "Test Player", "Forever" end end
            -- Share off, Use on: the automatic sending sends nothing, only the ping goes (the live test's setup)
            db.waysShareOff, db.waysUseOff, db.waysCollector = true, nil, nil
            sync.enabled, sync.public = true, true
            local function pings()
                local n = 0
                for _, o in ipairs(out) do if o.prefix == S.PREFIX then n = n + 1 end end
                return n
            end
            local function said() return printed[#printed] end
            local function ping(want, why)
                local n = #printed
                slash("ways ping")
                assert(#printed == n + 1 and said() == want, ("%s: said %s"):format(why, tostring(printed[n + 1])))
            end
            local function snapshot()
                local w = {}
                for _, k in ipairs({ "waysPass", "waysShared", "waysDay", "waysShareNotices" }) do
                    local t = db[k]
                    local inner = {}
                    if type(t) == "table" then
                        for a, b in pairs(t) do inner[#inner + 1] = tostring(a) .. ":" .. tostring(type(b) == "table" and "t" or b) end
                    end
                    table.sort(inner)
                    w[#w + 1] = k .. "=" .. type(t) .. "{" .. table.concat(inner, ",") .. "}"
                end
                return table.concat(w, ";")
            end
            advance(10)
            local before = snapshot()
            -- 1. not switched on enough: the reason, nothing sent, no attempt used up
            sync.enabled = false
            ping(L["Ways ping not sent: Sync is off."], "Sync off")
            sync.enabled, sync.public = true, false
            ping(L["Ways ping not sent: the public channel is off."], "the public channel off")
            sync.public = true
            GetChannelName = function() return 0 end
            ping(L["Ways ping not sent: you are not in the public Sync channel."], "not in the channel")
            GetChannelName = keep.chan
            db.waysUseOff = true
            ping(L["Ways ping not sent: Share ridden ways and Use shared ways are both off."], "Share and Use off")
            db.waysUseOff = nil
            assert(pings() == 0, "sent where it may not")
            -- 2. node messages wait: busy - not sent, and not later either; just after a node message: busy too
            local node = { id = "o1645", name = "Silverleaf", type = "herb", x = 0.37, y = 0.58, count = 1, last = time() }
            table.insert(ns.db.nodes[1412], node)
            math.random = function() return 0 end -- (the channel's load may not skip this harvest)
            ns.SyncShare(1412, node)
            math.random = keep.random
            ping(L["Ways ping: busy, try again later."], "node messages waiting")
            -- (every node message gone, the last one less than 5 s ago: only the quiet after it holds the ping)
            for _ = 1, 40 do
                if ns.SyncQueued() == 0 then break end
                advance(0.1)
            end
            local lastNode
            for _, o in ipairs(out) do if o.prefix == "Gathercraft" then lastNode = o.t end end
            assert(ns.SyncQueued() == 0 and lastNode and GetTime() - lastNode < 4, "test setup: node messages still waiting, or none went")
            ping(L["Ways ping: busy, try again later."], ("a node message %.1f s ago"):format(GetTime() - lastNode))
            advance(30)
            assert(pings() == 0, "a busy ping went later")
            -- 3. free: sent, once; the tick after it waits; its echo reported once; no way steps, nothing saved
            ping(L["Ways ping sent. Another character with this build in the public Sync channel sees it in /gcr ways (pings seen)."], "free")
            assert(pings() == 1 and out[#out].msg == "P", "the ping did not go, or not as P")
            local sentAt = out[#out].t
            local node2 = { id = "o1646", name = "Silverleaf", type = "herb", x = 0.39, y = 0.56, count = 1, last = time() }
            table.insert(ns.db.nodes[1412], node2)
            math.random = function() return 0 end
            ns.SyncShare(1412, node2)
            math.random = keep.random
            advance(3)
            local after
            for _, o in ipairs(out) do if o.prefix == "Gathercraft" and o.t >= sentAt and not after then after = o.t end end
            assert(after and after - sentAt >= 1.2 - 1e-6, ("the next message %s s after the ping"):format(tostring(after and after - sentAt)))
            local echoes = S.heard.echo
            local n = #printed
            fire("CHAT_MSG_ADDON", S.PREFIX, "P", "CHANNEL", "Test Player-Forever", nil, nil, nil, "GathercraftSync")
            assert(S.heard.echo == echoes + 1 and #printed == n + 1 and said() == L["Ways ping: your own echo arrived."],
                ("the echo not reported: echo %+d, %d lines, said %s"):format(S.heard.echo - echoes, #printed - n, tostring(printed[n + 1])))
            fire("CHAT_MSG_ADDON", S.PREFIX, "P", "CHANNEL", "Test Player-Forever", nil, nil, nil, "GathercraftSync")
            assert(#printed == n + 1, "the echo reported twice")
            -- 4. twice in 60 s: one attempt
            advance(20)
            local waitText = L["Ways ping: once a minute - try again in %d s."]
            slash("ways ping")
            local wait = numberIn(said(), waitText)
            assert(pings() == 1 and wait and wait >= 30 and wait <= 40,
                ("a second ping within 60 s: %d sent, said %s"):format(pings(), tostring(said())))
            -- 5. refused by the game: said with the reason, the minute used up - no second call
            advance(45)
            answer = Enum.SendAddonMessageResult.ChannelThrottle
            ping(L["Ways ping not sent: the game refused it (%s)."]:format("ChannelThrottle"), "refused")
            assert(pings() == 2, "the refused ping was not tried")
            advance(5)
            slash("ways ping")
            assert(pings() == 2 and numberIn(said(), waitText), "after a refused ping: tried again within the minute")
            -- an error thrown: refused, the minute used up as well
            advance(60)
            answer = "error"
            ping(L["Ways ping not sent: the game refused it (%s)."]:format("error"), "an error")
            advance(5)
            slash("ways ping")
            assert(pings() == 3, "after an error: tried again within the minute")
            answer = 0
            -- the ping books no way steps and saves nothing
            assert(snapshot() == before, "the ping changed the saved data: " .. snapshot())
            -- 6. the help names the ping
            n = #printed
            slash("ways help")
            local named = false
            for i = n + 1, #printed do
                if printed[i] == L["  /gcr ways ping    - one test message to the public channel (once a minute)"] then named = true end
            end
            assert(named, "the help does not name the ping")
        end)
        C_ChatInfo.SendAddonMessage, ns.Print, UnitFullName, GetChannelName = keep.send, keep.print, keep.full, keep.chan
        math.random = keep.random
        sync.enabled, sync.public = keep.enabled, keep.public
        db.waysShareOff, db.waysUseOff, db.waysCollector = keep.shareOff, keep.useOff, keep.collector
        local list = ns.db.nodes[1412]
        if list and keep.nodes then
            for i = #list, keep.nodes + 1, -1 do table.remove(list, i) end
        end
        restore()
        assert(ok, err)
    elseif part == "status" then
        -- (part 7) /gcr ways: today's steps of the day's limit, the open passes, the sending on / waiting and
        -- why / paused / at the day's limit, what was heard; /gcr perf has its own part "WaysSync"
        local fire, advance, slash = env.fire, env.advance, env.slash
        local db = ns.db
        local sync = db.sync
        local L = ns.L
        local printed = {}
        local answer = 0
        local tries = 0 -- (0.2.7 wege1) ways messages handed to the game
        -- (0.2.7 wege2, Codex' check of wege1, M1) the answer false marked as one the game does not let be read - only
        -- the answer of that one send, until its result is booked (S.Result); nothing else is secret meanwhile
        local secretFalse, secretNow = false, false
        local keepResult, keepSecret = S.Result, rawget(_G, "issecretvalue")
        local keep = { inst = IsInInstance, send = C_ChatInfo.SendAddonMessage, print = ns.Print, chan = GetChannelName, enabled = sync.enabled,
            public = sync.public, shareOff = db.waysShareOff, useOff = db.waysUseOff, collector = db.waysCollector,
            notices = db.waysShareNotices, paths = db.paths, pass = db.waysPass, shared = db.waysShared, day = db.waysDay }
        local ok, err = pcall(function()
            C_ChatInfo.SendAddonMessage = function(prefix)
                if prefix == S.PREFIX then
                    tries = tries + 1
                    if secretFalse and answer == false then secretNow = true end
                end
                return answer
            end
            ns.Print = function(t) printed[#printed + 1] = t end
            IsInInstance = function() return false, "none" end
            local function show()
                for i = #printed, 1, -1 do printed[i] = nil end
                slash("ways")
                return printed
            end
            local function has(text, why)
                local lines = show()
                for _, l in ipairs(lines) do if l == text then return end end
                error(("%s: no line %q in %s"):format(why, text, table.concat(lines, " / ")), 2)
            end
            local function waits(reason, why) has(L["Sending ways: waits - %s."]:format(L[reason]), why) end
            local who = ns.PlayerKey()
            local today = ns.PathsToday()
            ns.PathsGrid = function(id) if id == 1434 or id == 1435 then return 512, 32 end end
            W.WasTouched = function(_, k) return touched[k] == true end
            local e = {}
            for x = 0, 99 do e[key(x, 2, 5)] = pack(100, 0, today - 5) end
            db.paths = { zones = { [1434] = { n = 100, e = e } } }
            db.waysPass, db.waysShared, db.waysDay = nil, nil, nil
            db.waysShareOff, db.waysUseOff, db.waysCollector = nil, nil, nil
            sync.enabled, sync.public = true, true
            -- 1. why it waits, in the order the conditions are looked at
            sync.enabled = false
            waits("Sync is off", "Sync off")
            sync.enabled, sync.public = true, false
            waits("the public channel is off", "the public channel off")
            sync.public = true
            GetChannelName = function() return 0 end
            waits("not in the public Sync channel", "not in the channel")
            GetChannelName = keep.chan
            db.waysShareOff = true
            waits("Share ridden ways is off", "Share off")
            db.waysShareOff = nil
            db.waysShareNotices = { [who] = time() - 100 }
            waits("less than 10 minutes since the first notice", "the notice 100 s ago")
            db.waysShareNotices = { [who] = time() - 700 }
            fire("PLAYER_LOGIN")
            waits("less than 5 minutes since the login", "a login just now")
            -- 2. on: the passes open, today's steps
            -- (5 min after the login it may send; the message is made and goes a few ticks later)
            advance(301)
            has(L["Sending ways: on."], "on")
            advance(15)
            assert(S.DaySteps(today) > 0, ("test setup: nothing sent (%d sent in all, %d waiting, why %s)"):format(
                S.stats.sent, #S.queue, tostring((S.Why(GetTime())))))
            has(L["Ways sent today: %d of %d steps."]:format(S.DaySteps(today), S.LIMITS.daySteps), "today's steps")
            has(L["Open passes: none."], "the pass done")
            db.waysPass = { [1434] = { cut = today, cursor = -1, rest = {} }, [1435] = { cut = today, cursor = -1, rest = {} } }
            local names = { (ns.GetZoneName and ns.GetZoneName(1434)) or "1434", (ns.GetZoneName and ns.GetZoneName(1435)) or "1435" }
            has(L["Open passes: %d (%s)."]:format(2, table.concat(names, ", ")), "two passes open")
            db.waysPass = nil
            -- 3. at the day's limit
            db.waysDay = { day = today, steps = S.LIMITS.daySteps }
            has(L["Sending ways: the day's limit is reached."], "the day's limit")
            has(L["Ways sent today: %d of %d steps."]:format(S.LIMITS.daySteps, S.LIMITS.daySteps), "today's steps at the limit")
            db.waysDay = nil
            -- 4. a failed send: trying again; three: paused
            for x = 0, 99 do e[key(x, 3, 5)] = pack(100, 0, today) end
            db.paths.zones[1434].n = 200
            ns.PathsToday = function() return today + 1 end
            answer = Enum.SendAddonMessageResult.AddonMessageThrottle
            -- (0.2.7 wege1, Sven 02.12.2026) in an instance or a battleground nothing is handed to the game - no
            -- failed sends, no pause; /gcr ways says why. Out again: it sends at once.
            local triesBefore, failedBefore, sentBefore = tries, S.stats.failed, S.stats.sent
            for _, kind in ipairs({ "party", "raid", "pvp", "arena" }) do
                IsInInstance = function() return true, kind end
                waits("you are in an instance or a battleground", "in an instance (" .. kind .. ")")
                advance(40)
                assert(tries == triesBefore and S.stats.failed == failedBefore and S.stats.sent == sentBefore,
                    ("in an instance (%s): %d ways messages handed to the game, %d failed, %d sent"):format(kind,
                        tries - triesBefore, S.stats.failed - failedBefore, S.stats.sent - sentBefore))
            end
            assert(not S.Pause(GetTime()), "in an instance, and a pause or a retry began")
            IsInInstance = function() return false, "none" end
            local before = S.stats.failed
            for _ = 1, 20 do
                if S.stats.failed > before then break end
                advance(1)
            end
            assert(S.stats.failed == before + 1, "test setup: no failed send")
            local lines = show()
            local found
            for _, l in ipairs(lines) do
                local n = numberIn(l, L["Sending ways: trying again in %d s after a failed send."])
                if n and n >= 25 and n <= 30 then found = true end
            end
            assert(found, "one failed send: " .. table.concat(lines, " / "))
            -- (0.2.7 wege1) out of the instance it went at once (well before the 40 s of a retry); the game's answer
            -- to a failed send stands in /gcr ways, by its name
            assert(tries > triesBefore, "out of the instance: nothing handed to the game")
            has(L["Failed sends this session: %d, the game's last answer: %s."]:format(S.stats.failed, "AddonMessageThrottle"),
                "the game's answer to the failed send")
            assert(S.stats.lastResult == "AddonMessageThrottle", "stats.lastResult: " .. tostring(S.stats.lastResult))
            -- (0.2.7 wege2, Codex' check of wege1, M1) the old boolean answer false that cannot be read: "?" - its
            -- readability is asked before any compare; a readable false stays "error"
            S.Result = function(...)
                keepResult(...)
                secretNow = false
            end
            _G.issecretvalue = function(v)
                if v == false and secretNow then return true end
                if keepSecret then return keepSecret(v) end
                return false
            end
            secretFalse, answer = true, false
            local f2 = S.stats.failed
            for _ = 1, 60 do
                if S.stats.failed > f2 then break end
                advance(1)
            end
            secretFalse = false
            _G.issecretvalue, S.Result = keepSecret, keepResult
            assert(S.stats.failed == f2 + 1 and not secretNow, "test setup: no failed send with the answer false the game does not let be read")
            assert(S.stats.lastResult == "?", "an answer false that cannot be read: stats.lastResult is " .. tostring(S.stats.lastResult) .. ", not ?")
            has(L["Failed sends this session: %d, the game's last answer: %s."]:format(S.stats.failed, "?"), "an answer that cannot be read")
            -- ... a readable false: "error", as an error caught in the send
            f2 = S.stats.failed
            for _ = 1, 60 do
                if S.stats.failed > f2 then break end
                advance(1)
            end
            assert(S.stats.failed == f2 + 1, "test setup: no failed send with a readable false")
            assert(S.stats.lastResult == "error", "a readable false: stats.lastResult is " .. tostring(S.stats.lastResult) .. ", not error")
            answer = Enum.SendAddonMessageResult.AddonMessageThrottle
            for _ = 1, 120 do
                if S.stats.failed >= before + 3 then break end
                advance(1)
            end
            assert(S.stats.failed == before + 3, "test setup: not three failed sends")
            lines, found = show(), nil
            for _, l in ipairs(lines) do
                local n = numberIn(l, L["Sending ways: paused for %d s after three failed sends."])
                if n and n >= 590 and n <= 600 then found = true end
            end
            assert(found, "three failed sends: " .. table.concat(lines, " / "))
            answer = 0
            -- 5. what was heard
            local h = S.heard
            has(L["Heard: %d ways, %d pings seen, %d own echoes, %d misaddressed W."]:format(h.ways, h.pings, h.echo, h.misaddressed), "heard")
            -- 6. /gcr perf on: its own part "WaysSync", with calls
            for i = #printed, 1, -1 do printed[i] = nil end
            slash("perf on")
            advance(5)
            slash("perf off")
            local line
            for _, l in ipairs(printed) do if l:find("WaysSync ", 1, true) then line = l end end
            local calls = line and tonumber(line:match("WaysSync [%d%.]+ ms %([%d%.]+ ms/s, longest [%d%.]+ ms, (%d+) calls%)"))
            assert(calls and calls > 0, "/gcr perf: no part WaysSync, or no call booked to it")
        end)
        C_ChatInfo.SendAddonMessage, ns.Print, GetChannelName, IsInInstance = keep.send, keep.print, keep.chan, keep.inst
        _G.issecretvalue, S.Result = keepSecret, keepResult
        sync.enabled, sync.public = keep.enabled, keep.public
        db.waysShareOff, db.waysUseOff, db.waysCollector, db.waysShareNotices = keep.shareOff, keep.useOff, keep.collector, keep.notices
        db.paths, db.waysPass, db.waysShared, db.waysDay = keep.paths, keep.pass, keep.shared, keep.day
        S.Reset()
        restore()
        assert(ok, err)
    elseif part == "budget" then
        -- (part 8, F3 §5.4) WaysSync at most 0.5 ms a frame all in all, in bites, no garbage at rest; (F4 §H) 8,000
        -- pieces over four day budgets with a change behind the cursor; (F3 §13) the sliding 60 s over many
        -- minute boundaries, never 241 steps in one message, never more than the day's 2,400
        local fire, advance, note = env.fire, env.advance, env.note or function() end
        local db = ns.db
        local sync = db.sync
        local out = {}
        local keep = { send = C_ChatInfo.SendAddonMessage, enabled = sync.enabled, public = sync.public, shareOff = db.waysShareOff,
            useOff = db.waysUseOff, collector = db.waysCollector, notices = db.waysShareNotices, paths = db.paths,
            pass = db.waysPass, shared = db.waysShared, day = db.waysDay, clock = S.clock, frame = S.Frame, take = S.Take,
            inGrid = W.InGrid }
        local ok, err = pcall(function()
            C_ChatInfo.SendAddonMessage = function(prefix, msg) out[#out + 1] = { prefix = prefix, msg = msg, t = GetTime() } return 0 end
            local today = ns.PathsToday()
            ns.PathsGrid = function(id) if id == 1434 or id == 1435 then return 512, 64 end end
            W.WasTouched = function(_, k) return touched[k] == true end
            sync.enabled, sync.public = true, true
            db.waysShareOff, db.waysUseOff, db.waysCollector = nil, nil, nil
            db.waysShareNotices = { [ns.PlayerKey()] = time() - 700 }
            db.paths, db.waysShared, db.waysPass, db.waysDay = { zones = {} }, nil, nil, nil
            fire("PLAYER_LOGIN")
            advance(301)

            -- 0. every key once: a key in rest ahead of the cursor waits there - the cursor's look skips it, rest sends
            -- it once the cursor has passed it
            do
                local e0 = {}
                for x = 0, 9 do e0[key(x, 2, 5)] = pack(100, 0, today - 5) end
                local keepDb = ns.db
                ns.db = { paths = { zones = { [1434] = { n = 10, e = e0 } } }, waysPass = { [1434] = { cut = today, cursor = -1, rest = { key(5, 2, 5) } } } }
                for k in pairs(S.work) do S.work[k] = nil end
                local okRun, errRun = pcall(function()
                    local msgs = run(today)
                    local seen = decoded(msgs)
                    assert(count(seen) == 10, ("a key in rest ahead of the cursor: %d keys sent"):format(count(seen)))
                end)
                ns.db = keepDb
                for k in pairs(S.work) do S.work[k] = nil end
                if not okRun then error(errRun, 0) end
            end
            -- (0.2.5 a5, R2-M2) a message is made in bites: the work's calls give a job first and the message a few bites
            -- later; the coordinator does not take it in the frame that made it, it takes it in a later one
            do
                local e0 = {}
                for x = 0, 9 do e0[key(x, 2, 5)] = pack(100, 0, today - 5) end
                db.paths = { zones = { [1434] = { n = 10, e = e0 } } }
                db.waysShared, db.waysPass, db.waysDay = nil, nil, nil
                S.Reset()
                local sawJob = false
                for _ = 1, 200 do
                    if #S.queue > 0 then break end
                    S.Work(64)
                    if S.Job() then sawJob = true end
                end
                assert(sawJob and #S.queue == 1 and #S.queue[1].keys == 10 and not S.Job(),
                    ("the message in bites: a job %s, %d messages"):format(tostring(sawJob), #S.queue))
                local now = S.queue[1].madeAt
                assert(now and S.Take(now) == nil and #S.queue == 1, "the coordinator took the message in the frame that made it")
                -- the check right before sending makes no message: a piece of it changed - a job of the others, made in
                -- bites by the work frame (nothing encoded in the coordinator's take)
                local encodes, realBegin = 0, W.EncodeBegin
                W.EncodeBegin = function(...) encodes = encodes + 1 return realBegin(...) end
                e0[key(3, 2, 5)] = pack(150, 0, today - 5)
                local text = S.Take(now + 1)
                W.EncodeBegin = realBegin
                assert(text == nil and encodes == 0 and #S.queue == 0 and S.Job() and S.Job().rebuild,
                    ("the check before sending: text %s, %d encoded"):format(tostring(text), encodes))
                for _ = 1, 50 do
                    if #S.queue > 0 then break end
                    S.Work(64)
                end
                assert(S.queue[1] and not S.Job() and #S.queue[1].keys == 9, "the rebuild not made anew")
                S.Reset()
                db.paths, db.waysPass = { zones = {} }, nil
            end
            -- the same through the frame itself: with a clock that stands still a frame works until Work says 0 - the
            -- zone sorted and the message made in bites in one frame; the coordinator takes it in a later frame
            do
                local e0 = {}
                for x = 0, 9 do e0[key(x, 2, 5)] = pack(100, 0, today - 5) end
                db.paths = { zones = { [1434] = { n = 10, e = e0 } } }
                db.waysShared, db.waysPass, db.waysDay = nil, nil, nil
                S.Reset()
                local keepClock = S.clock
                S.clock = function() return 0 end
                local okF, errF = pcall(function()
                    S.Frame()
                    assert(S.work[1434] and S.work[1434].phase == "ready" and #S.queue == 1 and S.queue[1].madeAt == GetTime(),
                        ("the frame that sorted the zone: %s, %d messages"):format(tostring(S.work[1434] and S.work[1434].phase), #S.queue))
                    assert(S.Take(GetTime()) == nil, "the coordinator took the message in the frame that made it")
                    assert(S.Take(GetTime() + 1 / 60), "the coordinator did not take the message in the next frame")
                    S.Result(true, GetTime() + 1 / 60)
                end)
                S.clock = keepClock
                S.Reset()
                db.paths, db.waysPass, db.waysDay = { zones = {} }, nil, nil
                if not okF then error(errF, 0) end
            end
            -- a full message of 240 keys in two chains (two W): the first W is the message - one encoding
            do
                local keys, values = {}, {}
                for x = 0, 199 do keys[#keys + 1] = key(x, 0, 5) end
                for x = 0, 39 do keys[#keys + 1] = key(x, 1, 5) end
                table.sort(keys)
                for _, k in ipairs(keys) do values[k] = pack(100, 0, today - 5) end
                local encodes, realBegin = 0, W.EncodeBegin
                W.EncodeBegin = function(...) encodes = encodes + 1 return realBegin(...) end
                local m = S.Make(1434, keys, values, 0, false, keys[#keys])
                W.EncodeBegin = realBegin
                local _, rows, n = W.Decode(m.text)
                assert(encodes == 1 and n == m.steps and n >= 230 and rows[keys[n]] and not rows[keys[n + 1]],
                    ("a message of 240 keys: %d encodings, %d steps"):format(encodes, n or -1))
            end

            -- 1. a zone of 6,000 pieces with 3 of them due: looked through in bites of at most SCAN_MAX keys, the
            -- three in one message (the frames do nothing here: the bites by hand, the checks of each counted)
            local t = 0
            S.clock = function() t = t + 1 return t end
            local e = {}
            local n = 0
            for y = 0, 29 do for x = 0, 199 do e[key(x, y, 5)] = pack(100, 0, today - 10) n = n + 1 end end
            for _, k in ipairs({ key(10, 3, 5), key(100, 15, 5), key(190, 28, 5) }) do e[k] = pack(100, 0, today - 2) end
            db.paths = { zones = { [1434] = { n = n, e = e } } }
            db.waysShared = { [1434] = today - 5 }
            S.Reset() -- (as a /reload: a new batch sees the zone)
            local calls, most = 0, 0
            W.InGrid = function(...) calls = calls + 1 return keep.inGrid(...) end
            for _ = 1, 6000 do
                calls = 0
                S.Work(64)
                if calls > most then most = calls end
                if #S.queue > 0 then break end
            end
            W.InGrid = keep.inGrid
            assert(#S.queue == 1 and #S.queue[1].keys == 3, ("6,000 pieces, 3 due: %d messages, %s keys"):format(#S.queue, tostring(S.queue[1] and #S.queue[1].keys)))
            assert(most <= S.SCAN_MAX + 10, ("one bite looked at %d keys"):format(most))
            note("MEASURE S4a-2 budget: the most keys looked at in one bite (6,000 pieces, 3 due)", most)

            -- 2. 8,000 pieces, all due: over four day budgets, a piece changed behind the cursor on the second day
            -- goes once more - in the next pass, not in this one. The frames timed with the real clock.
            S.Reset()
            S.clock = function() return os.clock() * 1000 end
            local e2 = {}
            n = 0
            for y = 0, 39 do for x = 0, 199 do e2[key(x, y, 5)] = pack(100, 0, today - 5) n = n + 1 end end
            db.paths = { zones = { [1435] = { n = n, e = e2 } } }
            db.waysShared, db.waysPass, db.waysDay = nil, nil, nil
            out = {}
            local realFrame, realTake = S.Frame, S.Take
            local day, days = today, 1
            local changed = key(5, 0, 5)
            local sent, again, perDay, movedOn = {}, 0, {}, false
            local seenOut = 0
            local list = {}
            local function take()
                for i = seenOut + 1, #out do
                    local o = out[i]
                    if o.prefix == S.PREFIX then
                        assert(#o.msg <= 250, "a W of more than 250 bytes")
                        local zone, rows, count = W.Decode(o.msg)
                        assert(zone == 1435 and count and count <= 240, ("a W of %s steps"):format(tostring(count)))
                        list[#list + 1] = { t = o.t, steps = count }
                        perDay[day] = (perDay[day] or 0) + count
                        for k in pairs(rows) do
                            if sent[k] then
                                assert(k == changed and db.waysShared and db.waysShared[1435], "a key went twice in one pass")
                                again = again + 1
                            else
                                sent[k] = true
                            end
                        end
                    end
                end
                seenOut = #out
            end
            for _ = 1, 80 do
                advance(60)
                take()
                if count(sent) == 8000 and again == 1 then break end
                -- the next day: no message of up to 240 steps fits into the day's account any more; or the pass is
                -- done (the changed piece goes in the next pass - a zone begins once a day)
                local full = S.DaySteps(day) > S.LIMITS.daySteps - S.MSG_STEPS
                local closed = count(sent) == 8000 and db.waysShared and db.waysShared[1435] ~= nil and not movedOn
                if full or closed then
                    if closed then movedOn = true end
                    day, days = day + 1, days + 1
                    ns.PathsToday = function() return day end
                    if days == 2 then e2[changed] = pack(150, 0, day) end
                end
            end
            S.Frame, S.Take = realFrame, realTake
            -- (0.2.6-grenzen1: 8,000 steps take as many days as the day's limit asks - 4 with 2,400, 2 with 4,800)
            assert(count(sent) == 8000 and again == 1 and days >= math.ceil(8000 / S.LIMITS.daySteps),
                ("8,000 pieces: %d sent, the changed one %d times again, %d days (pass %s, rest %s, mark %s, today %d, why %s)"):format(count(sent), again, days,
                tostring(db.waysPass and db.waysPass[1435] and db.waysPass[1435].cursor), tostring(db.waysPass and db.waysPass[1435] and #db.waysPass[1435].rest),
                tostring(db.waysShared and db.waysShared[1435]), day - today, tostring((S.Why(GetTime())))))
            for d, steps in pairs(perDay) do assert(steps <= S.LIMITS.daySteps, ("day %d: %d steps"):format(d, steps)) end
            -- the sliding 60 s, over every minute boundary of the run: 3 messages and 240 steps at the most
            for i, m in ipairs(list) do
                local msgs, steps = 0, 0
                for j = i, 1, -1 do
                    if m.t - list[j].t >= 60 then break end
                    msgs, steps = msgs + 1, steps + list[j].steps
                end
                assert(msgs <= 3 and steps <= 240, ("at %.1f s: %d messages, %d steps in 60 s"):format(m.t, msgs, steps))
            end
            -- 3. at rest (everything sent, nothing due) and waiting (a message made, the day full): no garbage
            -- (with the JIT off, as the game's Lua 5.1 has none: LuaJIT takes memory from the same heap for the traces
            -- it records, a few bytes a call on average - not garbage of this code)
            local function garbage(why)
                local jitOn = jit and jit.status and jit.status()
                if jit and jit.off then jit.off() end
                for _ = 1, 100 do -- (warm: what a first frame makes once is not the steady state)
                    S.Frame()
                    S.Take(GetTime())
                end
                collectgarbage("collect")
                collectgarbage("stop")
                local kb = collectgarbage("count")
                for _ = 1, 1000 do
                    S.Frame()
                    S.Take(GetTime())
                end
                local made = collectgarbage("count") - kb
                collectgarbage("restart")
                if jitOn and jit.on then jit.on() end
                note("MEASURE S4a-2 budget: garbage in 1,000 frames and takes, " .. why .. " (KB)", ("%.2f"):format(made))
                assert(made < 1, ("%s: %.2f KB garbage in 1,000 frames"):format(why, made))
            end
            -- (at rest: the second pass looked through to its end and closed; (0.2.6 syncfix) a pass opened anew at
            -- once - pieces of a day before still due - is worked in the same batch and closes for the day: no pass
            -- left, or the zone done for this batch)
            local function atRest()
                return #S.queue == 0 and db.waysShared[1435] and (S.run.seen[1435] or not (db.waysPass and db.waysPass[1435]))
            end
            for _ = 1, 120 do
                if atRest() then break end
                advance(1)
            end
            assert(atRest(), "test setup: not at rest")
            garbage("at rest")
            -- (waiting: pieces the open pass covers - after its zone's mark, before its cut)
            local p3, m3 = db.waysPass and db.waysPass[1435], db.waysShared[1435]
            local pday = p3 and p3.cut - 1 or day
            assert(pday > m3, "test setup: no day between the mark and the cut")
            for x = 0, 99 do e2[key(x, 50, 5)] = pack(100, 0, pday) end
            db.paths.zones[1435].n = 8100
            day = day + 1
            ns.PathsToday = function() return day end
            db.waysDay = { day = day, steps = S.LIMITS.daySteps }
            for _ = 1, 30 do
                if #S.queue > 0 then break end
                advance(1)
            end
            assert(#S.queue == 1, ("test setup: no message waiting (%d; mark %s, pass %s, why %s)"):format(#S.queue,
                tostring(db.waysShared and db.waysShared[1435]), tostring(db.waysPass and db.waysPass[1435] and db.waysPass[1435].cut),
                tostring((S.Why(GetTime())))))
            garbage("waiting at the day's limit")
            assert(#S.queue == 1, "the waiting message went past the day's limit")

            -- 4. the cost of each kind of bite, each timed over many repetitions (the clock here knows whole ms), the JIT
            -- off (closer to the game's Lua 5.1) and on: making a full message, a look of SCAN_MAX keys, a bite of the
            -- sorting, the check right before sending (the coordinator's take)
            local ffi = require("ffi")
            pcall(ffi.cdef, "int QueryPerformanceCounter(int64_t *); int QueryPerformanceFrequency(int64_t *);")
            local qc = ffi.new("int64_t[1]")
            ffi.C.QueryPerformanceFrequency(qc)
            local freq = tonumber(qc[0])
            local function Wall() ffi.C.QueryPerformanceCounter(qc) return tonumber(qc[0]) * 1000 / freq end
            local keys240, values240 = {}, {}
            for x = 0, 199 do keys240[#keys240 + 1] = key(x, 0, 5) end
            for x = 0, 39 do keys240[#keys240 + 1] = key(x, 1, 5) end
            table.sort(keys240)
            for _, k in ipairs(keys240) do values240[k] = e2[k] end
            -- (the least of three runs: what the machine's other work adds is not the code's cost)
            local function cost(fn, reps)
                local best
                for _ = 1, 3 do
                    local a = os.clock()
                    for _ = 1, reps do fn() end
                    local c = (os.clock() - a) * 1000 / reps
                    if not best or c < best then best = c end
                end
                return best
            end
            local function costs()
                local c = {}
                c.make = cost(function() S.Make(1435, keys240, values240, 0, false, keys240[#keys240]) end, 300)
                c.encode = cost(function() W.Encode(1435, values240) end, 300)
                local text1 = W.Encode(1435, values240)[1]
                c.decode = cost(function() W.Decode(text1) end, 300)
                c.parts = #W.Encode(1435, values240)
                local msg = S.Make(1435, keys240, values240, 0, false, keys240[#keys240])
                db.waysPass = db.waysPass or {}
                db.waysPass[1435] = db.waysPass[1435] or { cut = day + 1, cursor = -1, rest = {} }
                c.recheck = cost(function() S.Recheck(msg, day + 1) end, 3000)
                -- (a look through pieces none of which is due: SCAN_MAX keys a bite)
                db.waysShared = db.waysShared or {}
                local keepMark, keepCut = db.waysShared[1435], db.waysPass[1435].cut
                db.waysShared[1435], db.waysPass[1435].cut = day + 5, day + 6
                local guard = 0
                while S.Prepare(1435, db.paths.zones[1435], 4096) > 0 do guard = guard + 1 assert(guard < 1000, "prepare never ends") end
                c.scan = cost(function() db.waysPass[1435].cursor = -1 S.Next(1435, 0, day + 7) end, 1000)
                db.waysShared[1435], db.waysPass[1435].cut = keepMark, keepCut
                -- (sorting 8,000 keys in bites of 64)
                local bites, total = 0, 0
                for _ = 1, 3 do
                    S.work[1435] = nil
                    local a = os.clock()
                    while S.Prepare(1435, db.paths.zones[1435], 64) > 0 do bites = bites + 1 end
                    total = total + (os.clock() - a) * 1000
                end
                c.sort = total / bites
                db.waysPass[1435].cursor = -1
                -- (0.2.5 a5, R2-M2) the dearest bite of a message of 240 keys made in bites (the work frame's job): each
                -- bite by a fine clock, the median of 15 makings for each bite, the dearest of them - after 5 makings
                -- not timed (with the JIT on, its compiling of the first ones is not the code's cost)
                for _ = 1, 5 do
                    local j = S.NewJob(1435, keys240, values240, 0, false, keys240[#keys240])
                    while not j.done do S.JobStep(j, 64, day + 1) end
                end
                local perBite = {}
                for rep = 1, 15 do
                    local j = S.NewJob(1435, keys240, values240, 0, false, keys240[#keys240])
                    local b = 0
                    while not j.done do
                        local t0 = Wall()
                        S.JobStep(j, 64, day + 1)
                        b = b + 1
                        perBite[b] = perBite[b] or {}
                        perBite[b][rep] = Wall() - t0
                        assert(b < 1000, "the job never ends")
                    end
                    assert(j.msg and j.msg.steps >= 230, "test setup: the job made no message of the 240 keys")
                end
                c.bite, c.bites = 0, #perBite
                for _, list in ipairs(perBite) do
                    table.sort(list)
                    local m = list[math.ceil(#list / 2)]
                    if m > c.bite then c.bite = m end
                end
                -- (and by count, not by the clock: no bite of it looks at more than its 64 pieces - each piece the
                -- encoder takes is asked whether it lies in the map grid)
                local inGrid, looks, most = W.InGrid, 0, 0
                local j = S.NewJob(1435, keys240, values240, 0, false, keys240[#keys240])
                W.InGrid = function(...) looks = looks + 1 return inGrid(...) end
                local okC, errC = pcall(function()
                    while not j.done do
                        looks = 0
                        S.JobStep(j, 64, day + 1)
                        if looks > most then most = looks end
                    end
                end)
                W.InGrid = inGrid
                if not okC then error(errC, 0) end
                c.looks = most
                return c
            end
            local on = jit and jit.status and jit.status()
            local cj = costs()
            if jit and jit.off then jit.off() end
            local ci = costs()
            if jit and jit.on and on then jit.on() end
            note("MEASURE S4a-2 budget: ms per bite, JIT on - make", ("%.4f"):format(cj.make), "scan", ("%.4f"):format(cj.scan), "sort", ("%.4f"):format(cj.sort),
                "check before sending", ("%.4f"):format(cj.recheck), "encode", ("%.4f"):format(cj.encode), "decode", ("%.4f"):format(cj.decode), "W", cj.parts)
            note("MEASURE S4a-2 budget: ms per bite, JIT off - make", ("%.4f"):format(ci.make), "scan", ("%.4f"):format(ci.scan), "sort", ("%.4f"):format(ci.sort),
                "check before sending", ("%.4f"):format(ci.recheck))
            S.work[1435] = nil
            db.waysPass = nil
            note("MEASURE S4a-2 budget: the dearest bite of a message made in bites (ms)", ("JIT off %.4f, on %.4f, %d bites"):format(ci.bite, cj.bite, ci.bites))
            note("MEASURE S4a-2 budget: the most pieces one bite of a message made in bites looked at", ci.looks)
            assert(ci.looks > 0 and ci.looks <= 64 and cj.looks <= 64, ("a bite of a message made in bites looked at %d pieces"):format(math.max(ci.looks, cj.looks)))
            -- (0.2.5 a5, R2-M2) a frame at the most: a bite begins while the frame's time so far, the dearest bite of the
            -- frame (BITE_MS at the least) and what the coordinator spent in it fit into FRAME_MS - so FRAME_MS less
            -- BITE_MS and one bite; a message is made in bites (no bite makes a whole one); the coordinator's check before
            -- sending takes a made message, never in the frame that made it - in a frame without the work frame's work
            -- (a message waits: nothing to do) or with the work frame after it, which keeps its time free
            local function worst(c) return math.max(S.FRAME_MS - S.BITE_MS + math.max(S.BITE_MS, c.scan, c.sort, c.bite), c.recheck) end
            note("MEASURE S4a-2 budget: a frame at the most (ms), JIT off", ("%.3f"):format(worst(ci)), "JIT on", ("%.3f"):format(worst(cj)))
            assert(worst(ci) <= 0.5 and worst(cj) <= 0.5, ("a frame of WaysSync up to %.3f ms (JIT off), %.3f ms (JIT on)"):format(worst(ci), worst(cj)))

        end)
        C_ChatInfo.SendAddonMessage = keep.send
        S.clock, S.Frame, S.Take, W.InGrid = keep.clock, keep.frame, keep.take, keep.inGrid
        sync.enabled, sync.public = keep.enabled, keep.public
        db.waysShareOff, db.waysUseOff, db.waysCollector, db.waysShareNotices = keep.shareOff, keep.useOff, keep.collector, keep.notices
        db.paths, db.waysPass, db.waysShared, db.waysDay = keep.paths, keep.pass, keep.shared, keep.day
        S.Reset()
        restore()
        assert(ok, err)
    end
end
