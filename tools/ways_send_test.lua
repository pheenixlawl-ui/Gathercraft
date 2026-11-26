-- Contracts for S4a-2: sending the ways (0.2.5-a3, concept F3 §4/§5, F4 §A/§B/§F, F4.1, F4.2, F4.3, F4.4).
-- Called by the smoke test with the part to run and the mock's helpers.
return function(part, env)
    local ns = env.ns
    local W, S = assert(ns.WaysSync, "W module missing"), assert(ns.WaysSend, "S4a-2 sender missing")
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
            for _ = 1, maxMsgs or 1000 do
                local msg, why = S.Next(zone, 0, today)
                if msg then
                    msgs[#msgs + 1] = msg
                    if sendIt ~= false then S.Sent(msg) end
                else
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
    end
end
