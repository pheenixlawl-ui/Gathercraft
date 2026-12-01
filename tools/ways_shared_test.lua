-- Contracts for S4a-4: the shared ways in the route's net (0.2.6; concept "Wege teilen" F3 §6.4, §7, §8, §9, §13;
-- F4 §F, §G; the order of 29.11.2026 and its Nachtrag 1, N1-N4, with Codex' check of the order). Called by the smoke
-- test with the part to run, the mock's helpers and the helpers of the S1 steps (WAYS). The store is filled as a
-- message's step fills it (R.Put: booked as it is written) or by real messages through the handler (the part
-- "booked"); the net is the real one, built by the real build, the navigation the real one of a farm run.
return function(part, env)
    local ns, WAYS = env.ns, env.WAYS
    local advance, slash, fire = env.advance, env.slash, env.fire
    local Core, R, WS, S = assert(ns.WaysCore, "S1 missing"), assert(ns.WaysReceive, "receiver missing"), assert(ns.WaysSync, "W module missing"), assert(ns.WaysSend, "sender missing")
    assert(R.Net and R.Copy and R.Fit and R.Listen and R.Free and R.Usage and R.FitKeys and WS.Usage, "S4a-4: the receiver's reading side for the net is missing")
    local db = ns.db
    local sync = db.sync
    local L = ns.L
    local floor = math.floor
    local GRID, Z = 1024, 1470
    local Near = WAYS.Near
    local OBS, REV, CON, GREV, FALL, UNSURE, FOREIGN = Core.OBS, Core.REV, Core.CON, Core.GREV, Core.FALL, Core.UNSURE, Core.FOREIGN
    assert(FOREIGN == 32, "the flag of a shared piece's edge")
    local function key(tx, ty, dx, dy) return (ty * GRID + tx) * 9 + (dy + 1) * 3 + (dx + 1) end
    local function back(k)
        local dir = k % 9
        return ((k - dir) / 9 + ((dir - dir % 3) / 3 - 1) * GRID + dir % 3 - 1) * 9 + 8 - dir
    end
    local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
    local function line(x1, x2, y)
        local t = {}
        for x = x1, x2, x1 <= x2 and 1 or -1 do t[#t + 1] = { x, y } end
        return t
    end
    local function column(x, y1, y2)
        local t = {}
        for y = y1, y2, y1 <= y2 and 1 or -1 do t[#t + 1] = { x, y } end
        return t
    end
    local function join(...)
        local t = {}
        for _, list in ipairs({ ... }) do
            for _, sq in ipairs(list) do
                local last = t[#t]
                if not (last and last[1] == sq[1] and last[2] == sq[2]) then t[#t + 1] = sq end
            end
        end
        return t
    end

    -- the world of these tests: the S1 steps' zone (1470), Sync on, in the public Sync channel, Share off (nothing is
    -- sent), Use on, the collector off, an empty foreign store, a new session of the receiver - and the look through
    -- the store done: the net is released for the shared pieces
    local keep, today
    local printed = {}
    local function settle()
        local guard = 0
        while R.Work(64) > 0 do
            guard = guard + 1
            assert(guard < 2000000, "the receiver's work never ends")
        end
    end
    local channel = 7
    local function open(pieces)
        local W = WAYS.World(pieces)
        keep = { chan = GetChannelName, full = UnitFullName, print = ns.Print, enabled = sync.enabled, public = sync.public,
            shareOff = db.waysShareOff, useOff = db.waysUseOff, collector = db.waysCollector, today = ns.PathsToday,
            foreign = db.waysForeign, pass = db.waysPass, shared = db.waysShared, day = db.waysDay, notices = db.waysShareNotices,
            work = R.Work, net = R.Net, fit = R.Fit, copy = R.Copy, thread = Core.threadFactor, centre = Core.displayCentreTest, limits = {} }
        for k, v in pairs(R.LIMITS) do keep.limits[k] = v end
        channel = 7
        GetChannelName = function(name) if name == "GathercraftSync" then return channel, name end return 0 end
        UnitFullName = function(u) if u == "player" then return "Test Player", "Forever" end end
        for i = #printed, 1, -1 do printed[i] = nil end
        ns.Print = function(t) printed[#printed + 1] = t end
        sync.enabled, sync.public = true, true
        db.waysShareOff, db.waysUseOff, db.waysCollector = true, nil, nil
        today = keep.today()
        ns.PathsToday = function() return today end
        db.waysForeign = nil
        R.Reset()
        settle()
        assert(R.Free(), "test setup: the net is released for the shared pieces")
        -- (the line shown is the centre line of the way, as in the S1 steps: no thread, no straight line)
        Core.threadFactor, Core.displayCentreTest = 0, true
        return W
    end
    local function close(W)
        if ns.run then ns.StopRun(true) end
        Core.SetLimits()
        R.Work, R.Net, R.Fit, R.Copy = keep.work, keep.net, keep.fit, keep.copy
        R.Reset()
        GetChannelName, UnitFullName, ns.Print = keep.chan, keep.full, keep.print
        sync.enabled, sync.public = keep.enabled, keep.public
        db.waysShareOff, db.waysUseOff, db.waysCollector = keep.shareOff, keep.useOff, keep.collector
        ns.PathsToday = keep.today
        for k, v in pairs(keep.limits) do R.LIMITS[k] = v end
        db.waysForeign = keep.foreign
        db.waysPass, db.waysShared, db.waysDay, db.waysShareNotices = keep.pass, keep.shared, keep.day, keep.notices
        Core.threadFactor, Core.displayCentreTest = keep.thread, keep.centre
        R.Reset()
        WS.State()
        W.Done()
    end
    local function run(pieces, fn)
        local W = open(pieces)
        local ok, err = pcall(fn, W)
        close(W)
        if not ok then error(err, 0) end
    end
    -- the store empty again, the net released as before
    local function fresh()
        db.waysForeign = nil
        R.Reset()
        settle()
        assert(R.Free(), "test setup: released again")
    end
    -- a shared piece from (tx, ty) into its neighbour, put in as a message's step is and booked at once: o.codes (2:
    -- fit for the net), o.cost (100), o.fall, o.day, o.from (other senders)
    local function put(tx, ty, dx, dy, o)
        o = o or {}
        local k = key(tx, ty, dx, dy)
        for c = 1, o.codes or 2 do
            R.Put(Z, k, 1000 + c + (o.from or 0), o.cost or 100, not o.fall, o.day or today, db.waysCollector == true)
        end
        return k
    end
    local function chain(squares, o)
        for i = 1, #squares - 1 do
            local a, b = squares[i], squares[i + 1]
            put(a[1], a[2], b[1] - a[1], b[2] - a[2], o)
        end
    end
    -- what a build is given: the receiver's reading side (nil: not released, or nothing stored for the zone)
    local function given()
        if R.Net(Z) then return { zone = Z, copy = R.Copy } end
    end
    local function build(e, f)
        local ctx = Core.New()
        if f == nil then f = given() end
        local set, over = Core.Build(ctx, e, f or nil)
        return set, over, ctx
    end
    -- everything of a set as one text; strip: without the mark of the shared pieces' edges
    local function text(set, strip)
        local t = { set.n, set.m, set.nCon, set.partsObs, set.parts }
        for i = 1, set.n do t[#t + 1] = ("%d:%d:%d:%d"):format(set.key[i], set.first[i], set.hasIn[i], set.part[i]) end
        t[#t + 1] = set.first[set.n + 1]
        for i = 1, set.m do
            local flag = set.flag[i]
            if strip then flag = flag % FOREIGN end
            t[#t + 1] = ("%d:%.9f:%d"):format(set.to[i], set.cost[i], flag)
        end
        return table.concat(t, " ")
    end
    -- the edge from square a to square b as text: "none", or "cost flag" ("2x ..." should there ever be two)
    local function edge(set, ax, ay, bx, by)
        local n, cost, flag = WAYS.Edge(set, ax, ay, bx, by)
        if n == 0 then return "none" end
        return (n == 1 and "" or n .. "x ") .. ("%.2f %d"):format(cost, flag)
    end
    local function own5()
        local e = {}
        WAYS.Ride(e, line(10, 14, 10))
        WAYS.Ride(e, line(18, 22, 10))
        return e
    end
    local SQ2 = math.sqrt(2)

    -- a W of one chain through the squares, written here on its own: o.stage (0-3), o.fall
    local ALPHA = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    local function sym(n) return ALPHA:sub(n + 1, n + 1) end
    local function num(n, len)
        local s = ""
        for _ = 1, len do
            s = sym(n % 64) .. s
            n = floor(n / 64)
        end
        return s
    end
    local function wtext(squares, o)
        local c = { num((squares[1][1] * 1024 + squares[1][2]) * 16, 4) }
        for i = 1, #squares - 1 do
            local dir = (squares[i + 1][2] - squares[i][2] + 1) * 3 + squares[i + 1][1] - squares[i][1] + 1
            local r = dir < 4 and dir or dir - 1
            c[#c + 1] = sym(r * 8 + (o and o.stage or 0) * 2 + (o and o.fall and 1 or 0))
        end
        return "WA" .. num(Z, 3) .. table.concat(c)
    end
    -- a message under the ways' prefix through the real handler, from GathercraftSync, and the look at the line
    local function message(squares, who, o)
        fire("CHAT_MSG_ADDON", S.PREFIX, wtext(squares, o), "CHANNEL", who, nil, nil, 7, "GathercraftSync")
        S.Look()
    end
    local function state()
        local nav, net, req, ctx = ns.WaysState()
        return nav, net, req, ctx
    end
    local function inUse()
        local _, _, _, ctx = ns.WaysState()
        return ctx and ctx.active ~= 0 and ctx.sets[ctx.active] or nil
    end
    local diag = ns.WaysDiag()
    -- all the zone's pieces fit for the net as the reader gives them (in bites of `most`; without it in one go):
    -- the keys, how many, and the bites it took
    local function readAll(most)
        local keys, vals, c, cur, bites = {}, {}, 0, {}, 0
        local done
        repeat
            local looked
            c, looked, done = R.Copy(Z, keys, vals, c, cur, most or math.huge)
            bites = bites + 1
            assert(not most or looked <= most + 1, "a bite of " .. tostring(most) .. " looked at " .. looked)
        until done
        return keys, c, bites
    end
    -- S1's work frame alone, frame by frame at times of its own (no timer runs, no tick, no reader), until `stop()`
    -- says so; returns the frames it took (nil: not within `limit`)
    local function workUntil(stop, limit)
        local work = select(7, ns.WaysState())
        local step = work:GetScript("OnUpdate")
        local keepTime, clock = GetTime, GetTime()
        GetTime = function() return clock end
        local frames
        local ok, err = pcall(function()
            for i = 1, limit or 20000 do
                if stop() then
                    frames = i - 1
                    return
                end
                clock = clock + 1 / 65536
                step(work, 1 / 65536)
            end
            if stop() then frames = limit or 20000 end
        end)
        GetTime = keepTime
        if not ok then error(err, 0) end
        return frames
    end

    if part == "net" then
        -- (F3 §6.4) which shared pieces are in the net and as what
        run(nil, function()
            local bridge = line(14, 18, 10)
            local base = text((build(own5(), false)))
            assert(not R.Net(Z) and text((build(own5()))) == base, "nothing stored: nothing given, the net is your own")
            -- 1. one sender code: never in the net
            chain(bridge, { codes = 1 })
            assert(R.Net(Z) and R.Count() == 4, "test setup: four pieces with one code, the net may read them")
            local set = build(own5())
            assert(text(set) == base and set.foreign == 0 and set.fleft == 0 and set.fown == 0, "one code: the net is your own, piece for piece")
            assert(edge(set, 14, 10, 15, 10) == "none", "one code: no edge")
            -- 2. two codes, normal: both directions, as a normal piece of your own - marked as shared
            chain(bridge)
            set = build(own5())
            assert(set.foreign == 4 and set.fleft == 0 and set.fown == 0 and set.partsObs == 1, ("four shared pieces in the net: %d, one part: %d"):format(set.foreign, set.partsObs))
            assert(edge(set, 14, 10, 15, 10) == ("%.2f %d"):format(25, OBS + FOREIGN), "the ridden direction: " .. edge(set, 14, 10, 15, 10))
            assert(edge(set, 15, 10, 14, 10) == ("%.2f %d"):format(25, REV + FOREIGN), "its way back: " .. edge(set, 15, 10, 14, 10))
            local asOwn = own5()
            WAYS.Ride(asOwn, bridge)
            assert(text(set, true) == text((build(asOwn, false))) and text(set) ~= text(set, true), "but for the mark the net is the one of the same pieces ridden yourself")
            -- 3. the cost (1.0, 1.5, 2.0, 3.0 times the length), a fall (down only, in the direction reported), a diagonal
            fresh()
            put(14, 10, 1, 0, { cost = 150 })
            put(15, 10, 1, 0, { cost = 200 })
            put(16, 10, 1, 0, { cost = 300, fall = true })
            put(17, 10, 1, 0)
            put(22, 10, 1, 1, { cost = 150 })
            set = build(own5())
            assert(set.foreign == 5, "five in the net: " .. set.foreign)
            assert(edge(set, 14, 10, 15, 10) == ("%.2f %d"):format(37.5, OBS + FOREIGN) and edge(set, 15, 10, 14, 10) == ("%.2f %d"):format(37.5, REV + FOREIGN), "1.5 times: " .. edge(set, 14, 10, 15, 10))
            assert(edge(set, 15, 10, 16, 10) == ("%.2f %d"):format(50, OBS + FOREIGN), "2.0 times: " .. edge(set, 15, 10, 16, 10))
            assert(edge(set, 16, 10, 17, 10) == ("%.2f %d"):format(75, OBS + FALL + FOREIGN), "the fall, 3.0 times: " .. edge(set, 16, 10, 17, 10))
            assert(edge(set, 17, 10, 16, 10) == "none", "a fall has no way back: " .. edge(set, 17, 10, 16, 10))
            assert(edge(set, 22, 10, 23, 11) == ("%.2f %d"):format(25 * SQ2 * 1.5, OBS + FOREIGN) and edge(set, 23, 11, 22, 10) == ("%.2f %d"):format(25 * SQ2 * 1.5, REV + FOREIGN),
                "the diagonal: " .. edge(set, 22, 10, 23, 11))
            asOwn = own5()
            WAYS.Piece(asOwn, 14, 10, 1, 0, { cost = 150 })
            WAYS.Piece(asOwn, 15, 10, 1, 0, { cost = 200 })
            WAYS.Piece(asOwn, 16, 10, 1, 0, { cost = 300, count = 2, falls = 2 })
            WAYS.Piece(asOwn, 17, 10, 1, 0)
            WAYS.Piece(asOwn, 22, 10, 1, 1, { cost = 150 })
            assert(text(set, true) == text((build(asOwn, false))), "the net of the same pieces ridden yourself (a fall: fallen twice of two rides)")
            -- 4. two shared pieces against each other: each its own edge, no way back beside it
            fresh()
            put(40, 10, 1, 0)
            put(41, 10, -1, 0, { cost = 200 })
            put(50, 10, 1, 0)
            put(51, 10, -1, 0, { cost = 300, fall = true })
            set = build(own5())
            assert(set.foreign == 4, "four in the net")
            assert(edge(set, 40, 10, 41, 10) == ("%.2f %d"):format(25, OBS + FOREIGN) and edge(set, 41, 10, 40, 10) == ("%.2f %d"):format(50, OBS + FOREIGN),
                "two normal ones against each other: " .. edge(set, 40, 10, 41, 10) .. " / " .. edge(set, 41, 10, 40, 10))
            assert(edge(set, 50, 10, 51, 10) == ("%.2f %d"):format(25, OBS + FOREIGN) and edge(set, 51, 10, 50, 10) == ("%.2f %d"):format(75, OBS + FALL + FOREIGN),
                "a normal one and a fall against it: " .. edge(set, 50, 10, 51, 10) .. " / " .. edge(set, 51, 10, 50, 10))
            -- 5. a zone you have no piece in: a net of the shared pieces alone
            set = build({})
            assert(set and set.foreign == 4 and set.n == 4 and set.m == 4, "none of your own: the shared pieces' net")
            -- 6. what is no piece is no piece (the reading side given by hand: only what it writes is looked at)
            local junk = { zone = Z, copy = function(zone, keys, vals, c)
                for _, k in ipairs({ key(60, 10, 1, 0), key(61, 10, 1, 0) + 0.5, (10 * GRID + 62) * 9 + 4, key(1023, 10, 1, 0), -9, key(63, 0, 0, -1) }) do
                    c = c + 1
                    keys[c], vals[c] = k, 201
                end
                return c, 7, true
            end }
            set = build(own5(), junk)
            assert(set.foreign == 1 and edge(set, 60, 10, 61, 10) == ("%.2f %d"):format(25, OBS + FOREIGN), "one piece of six entries: " .. set.foreign)
            -- 7. in small steps the same net as in one go; without shared pieces not one step more than before
            fresh()
            chain(bridge)
            put(30, 30, 1, 0, { fall = true, cost = 200 })
            local whole = text((build(own5())))
            local function steps(f)
                local ctx = Core.New()
                local job = Core.BuildStart(ctx, own5(), f)
                local seen, most = {}, 0
                while not job.done do
                    seen[job.phase] = true
                    if job.phase > most then most = job.phase end
                    Core.BuildStep(ctx, 3)
                end
                return text(ctx.sets[ctx.active]), count(seen), most, ctx
            end
            local t, n, most, ctx = steps(given())
            assert(t == whole and most > Core.BUILD_PHASES and Core.BUILD_FOREIGN == Core.BUILD_PHASES + 1, "in steps of 3: the same net; the phases of the shared pieces were worked in")
            t, n, most = steps(nil)
            assert(t == base and n == Core.BUILD_PHASES and most == Core.BUILD_PHASES, ("without shared pieces: the phases of before, %d of %d"):format(n, Core.BUILD_PHASES))
            -- the same lists again, without and with: nothing of the build before stays
            local set2 = Core.Build(ctx, own5(), nil)
            assert(text(set2) == base and set2.foreign == 0 and set2.fleft == 0 and set2.fown == 0, "after a net with shared pieces: your own net, nothing left over")
            set2 = Core.Build(ctx, own5(), given())
            assert(text(set2) == whole, "and with them again")
            -- 8. the store read in bites (R.Copy; R2-M1): the receiver keeps the keys of the zone's pieces fit for the
            -- net as a list; the reader goes through it from its place on - every piece once, however the pieces lie in
            -- the store's parts, nothing cut off
            fresh()
            for y = 100, 139 do
                for x = 100, 139 do put(x, y, 1, 0, { codes = (x + y) % 3 == 0 and 1 or 2 }) end
            end
            local function sorted(keys, c, without, with)
                local t = {}
                for i = 1, c do
                    if not (without and without[keys[i]]) then t[#t + 1] = keys[i] end
                end
                for k in pairs(with or {}) do t[#t + 1] = k end
                table.sort(t)
                for i = 2, #t do assert(t[i] ~= t[i - 1], "a piece is given twice") end
                return table.concat(t, ",")
            end
            local keys, c = readAll()
            local want = sorted(keys, c)
            assert(c == 1067 and R.FitKeys(Z) == 1067 and R.Count() == 1600, ("test setup: 1,600 pieces, 1,067 of them fit for the net, each in the zone's list: %d, %s"):format(c, tostring(R.FitKeys(Z))))
            -- in bites of 7: the same pieces
            local keys2, c2, bites = readAll(7)
            assert(sorted(keys2, c2) == want and bites >= 150, ("in bites of 7: the same pieces, %d bites"):format(bites))
            -- between two bites the store is written to
            local zrec = db.waysForeign[Z]
            local function partOf(k) return floor(k * zrec.m % 16777216 / 65536) end
            local keys3, vals3, c3, cur, came, gone, n3 = {}, {}, 0, {}, {}, {}, 0
            local again = 0
            local done
            repeat
                c3, _, done = R.Copy(Z, keys3, vals3, c3, cur, 7)
                n3 = n3 + 1
                if not done then
                    local nextKey = cur.list[cur.i + 1]
                    if n3 % 20 == 5 then
                        -- a piece booked as fit for the net meanwhile: it stands at the list's end and is read too
                        local k = put(300 + n3, 300, 1, 0)
                        came[k] = true
                    elseif n3 % 20 == 10 then
                        -- a piece with one code: never given
                        put(300 + n3, 301, 1, 0, { codes = 1 })
                    elseif n3 % 20 == 15 then
                        -- the piece read next gets a later day: given as it is
                        local q = R.Read(Z, nextKey)
                        R.Put(Z, nextKey, q.ids[1], q.cost, q.normal, today + 1, false)
                    elseif n3 % 20 == 0 then
                        -- the piece read next is taken out (as the look through the store takes an old one): not given
                        local b = partOf(nextKey)
                        zrec.e[b][nextKey] = nil
                        if zrec.i[b] then zrec.i[b][nextKey] = nil end
                        zrec.n = zrec.n - 1
                        gone[nextKey] = true
                        -- (every second one comes again with one code - its key stands in the list still: not given)
                        if n3 % 40 == 0 then
                            R.Put(Z, nextKey, 4242, 100, true, today, false)
                            again = again + 1
                        end
                    end
                end
            until done
            assert(count(came) >= 5 and count(gone) >= 5 and again >= 2, ("test setup: %d pieces came, %d were taken out during the read, %d of them came again with one code"):format(count(came), count(gone), again))
            assert(sorted(keys3, c3) == sorted(keys, c, gone, came), "with writes between the bites: every booked piece once - those that came too, none of those taken out")
            -- a look through the whole store ends while a read goes on (the lists are made anew): the read begins
            -- anew - nothing twice, nothing lost
            local keys4, vals4, c4, restarts = {}, {}, 0, 0
            cur, n3 = {}, 0
            repeat
                local before = c4
                c4, _, done = R.Copy(Z, keys4, vals4, c4, cur, 7)
                if c4 < before then restarts = restarts + 1 end
                n3 = n3 + 1
                if n3 == 30 then
                    assert(not done and c4 > 100, "test setup: the read is on its way")
                    WS.Set("share", true) -- (a change of the switches that takes nothing from the net: the store is looked through again)
                    settle()
                    assert(R.Free() and R.FitKeys(Z) == c3, ("test setup: the lists are made anew: %s keys"):format(tostring(R.FitKeys(Z))))
                end
            until done
            WS.Set("share", false)
            settle()
            assert(restarts == 1 and sorted(keys4, c4) == sorted(keys3, c3), ("the read began anew once and gave every piece once: %d times, %d pieces"):format(restarts, c4))

            -- Codex' probe (R2-M1): a zone whose multiplier is 1 - 600 pieces side by side lie in ONE part of the store
            fresh()
            local keepRandom = math.random
            math.random = function(a) return a or 0 end
            for x = 100, 699 do put(x, 448, 1, 0) end
            math.random = keepRandom
            zrec = db.waysForeign[Z]
            assert(zrec.m == 1 and count(zrec.e) == 1 and count(select(2, next(zrec.e))) == 600, ("test setup: the multiplier 1, one part with 600 pieces: m %s, %d parts"):format(tostring(zrec.m), count(zrec.e)))
            local keys6, c6 = readAll()
            assert(c6 == 600 and R.FitKeys(Z) == 600, "the reader gives 600 of 600: " .. c6)
            set = build(own5())
            assert(set.foreign == 600 and set.fleft == 0 and set.fown == 0, ("600 of 600 in the net: %d (left out %d)"):format(set.foreign, set.fleft))
            -- ... and with the read broken into bites of 5, a booking before every step of the build
            local ctx6 = Core.New()
            local job = Core.BuildStart(ctx6, own5(), given())
            local steps6, more = 0, 0
            while not job.done do
                if job.phase == Core.BUILD_FOREIGN then
                    steps6 = steps6 + 1
                    if steps6 % 4 == 0 then
                        -- a piece booked as fit for the net into the same part
                        put(100 + steps6, 449, 1, 0)
                        more = more + 1
                    else
                        put(100 + steps6, 450, 1, 0, { codes = 1 })
                    end
                end
                Core.BuildStep(ctx6, 5)
            end
            local set6 = ctx6.sets[ctx6.active]
            assert(steps6 >= 120 and more >= 30, ("test setup: the read took %d steps, %d pieces were booked as fit meanwhile"):format(steps6, more))
            local missing = 0
            for x = 100, 699 do
                if edge(set6, x, 448, x + 1, 448) == "none" then missing = missing + 1 end
            end
            assert(missing == 0 and set6.foreign == 600 + more and set6.fleft == 0, ("a read broken by bookings: 600 of 600 in the net, and the %d booked meanwhile: %d missing, %d in the net"):format(more, missing, set6.foreign))
            assert(text(set6) == text((build(own5()))), "the net of a build in steps of 5 with a booking before every step is the net of the booked pieces")
            -- the lists at the zone's limit: only pieces with one code are pushed out - no key comes into the list
            -- twice, and the list holds the zone's pieces fit for the net, each once
            fresh()
            local keepZone = R.LIMITS.zone
            R.LIMITS.zone = 30
            for x = 1, 20 do put(100 + x, 200, 1, 0) end
            for x = 1, 10 do put(100 + x, 201, 1, 0, { codes = 1 }) end
            for x = 1, 15 do put(100 + x, 202, 1, 0, { codes = x <= 5 and 2 or 1 }) end
            R.LIMITS.zone = keepZone
            local keys7, c7 = readAll()
            local all7, capable7 = R.Count()
            sorted(keys7, c7)
            assert(all7 == 30 and capable7 == 25 and c7 == 25 and R.FitKeys(Z) == 25 and R.stats.evicted >= 15,
                ("a zone at its limit, 15 pieces pushed out: 25 pieces fit for the net, each once in the list: %d of %d stored, %d read, %s in the list"):format(capable7, all7, c7, tostring(R.FitKeys(Z))))
            -- the store cleared: the lists are empty, and filled anew
            R.Clear()
            assert(R.FitKeys(Z) == 0 and select(2, readAll()) == 0 and R.Free(), ("the store cleared: no key in the zone's list: %s"):format(tostring(R.FitKeys(Z))))
            put(100, 200, 1, 0)
            put(101, 200, 1, 0, { codes = 1 })
            assert(R.FitKeys(Z) == 1 and select(2, readAll()) == 1, ("a piece fit for the net after it: one key in the list, one piece read: %s"):format(tostring(R.FitKeys(Z))))
            -- a key the reader gives twice is taken once
            local twice = { zone = Z, copy = function(zone, keys, vals, c)
                for _, k in ipairs({ key(60, 10, 1, 0), key(62, 10, 1, 0), key(60, 10, 1, 0) }) do
                    c = c + 1
                    keys[c], vals[c] = k, 201
                end
                return c, 3, true
            end }
            set = build(own5(), twice)
            assert(set.foreign == 2 and WAYS.Edge(set, 60, 10, 61, 10) == 1 and WAYS.Edge(set, 61, 10, 60, 10) == 1, ("a key given twice: one piece, one edge each way: %d pieces"):format(set.foreign))

            -- 9. (0.2.6-s4a4-4, Codex R3-M1) the candidates' squares: one list a stage. The squares' list and the
            -- three lists of the choice are written in four stages - no step of the phase makes two lists longer
            -- (0.2.6-t2a: the four lists get their length before the stages, in steps of their own - one list a step;
            -- the stages' own steps make none longer)
            fresh()
            for x = 30, 69 do put(x, 300, 1, 0) end
            local SQ = Core.BUILD_FOREIGN + 5
            local ctx9 = Core.New()
            local S9 = ctx9.S
            local function stepped(bite, new)
                local job = Core.BuildStart(ctx9, own5(), given())
                local stages, steps, bad = {}, 0, nil
                while not job.done do
                    Core.BuildReady(ctx9) -- ((0.2.6-luft2) the phase's work, not a list's length before it)
                    local at, stage = job.phase == SQ, job.stage
                    local l1, l2, l3, l4 = #S9.gs, #S9.gnew, #S9.gb, #S9.gacc
                    Core.BuildStep(ctx9, bite)
                    if at then
                        if stage ~= 8 then steps = steps + 1 end
                        stages[stage] = (stages[stage] or 0) + 1
                        local grew = (#S9.gs > l1 and 1 or 0) + (#S9.gnew > l2 and 1 or 0) + (#S9.gb > l3 and 1 or 0) + (#S9.gacc > l4 and 1 or 0)
                        if grew > 1 then bad = ("stage %d: %d lists longer in one step"):format(stage, grew) end
                        if stage ~= 8 and grew ~= 0 then bad = ("stage %d: a list got longer while the stage worked"):format(stage) end
                        if new and stage == 8 and grew ~= 1 and (#S9.gacc < 80) then bad = ("stage 8: %d lists longer in a step in new lists"):format(grew) end
                    end
                end
                return ctx9.sets[ctx9.active], stages, steps, bad
            end
            local set9, stages9, steps9, bad9 = stepped(7, true)
            assert(not bad9, bad9)
            assert(stages9[0] == 6 and stages9[1] == 6 and stages9[2] == 6 and stages9[3] == 6 and steps9 == 24,
                ("40 candidates in bites of 7: four stages of 6 steps each: %s/%s/%s/%s, %d steps"):format(tostring(stages9[0]), tostring(stages9[1]), tostring(stages9[2]), tostring(stages9[3]), steps9))
            assert(stages9[8] and stages9[8] >= 4, "the four lists' lengths in steps of their own, before the stages: " .. tostring(stages9[8]))
            assert(#S9.gs == 80 and #S9.gnew == 80 and #S9.gb == 80 and #S9.gacc == 80, ("the lists' lengths: 80 squares' places, and as many for each list of the choice (40 used): %d, %d, %d, %d"):format(#S9.gs, #S9.gnew, #S9.gb, #S9.gacc))
            assert(set9.foreign == 40 and set9.fleft == 0 and text(set9) == text((build(own5()))), ("the net of the build in bites is the net of a build in one go: %d shared pieces"):format(set9.foreign))
            -- ... and every build starts the three lists of the choice at 0: a second build in the same lists, with
            -- other candidates before the 40 (theirs are other places now) and limits that leave most of them out
            for x = 30, 35 do put(x, 290, 1, 0) end
            put(14, 10, 1, 0)
            put(22, 10, 1, 0)
            Core.SetLimits(24, 1000)
            local setB, stagesB, _, badB = stepped(7)
            local fine = not badB and stagesB[3] and setB.foreign == 12 and setB.fleft == 36 and text(setB) == text((build(own5())))
            local got = ("%d shared pieces, %d left out"):format(setB.foreign, setB.fleft)
            Core.SetLimits()
            assert(fine, "a second build in the same lists, 24 squares at the most: the net of a build in new lists (12 pieces, 36 left out): " .. (badB or got))
        end)

    elseif part == "lengths" then
        -- (0.2.6-luft2; the order "S1-Grundbau portionieren") The build's lists get their length before a phase
        -- writes them: one list a step, and the place that makes Lua move a list (behind a power of two, from 1,024
        -- places on) in a step that writes nothing else. The phases' work makes no list longer. The net is the same.
        assert(Core.BuildReady, "S1 has no BuildReady")
        local own = {}
        -- 45 x 30 squares ridden back and forth (1,350 squares, about 2,700 edges), and three rows beside them
        -- with no piece across: guessed connectors
        for y = 0, 29 do
            WAYS.Ride(own, line(y % 2 == 0 and 10 or 54, y % 2 == 0 and 54 or 10, 10 + y))
            if y < 29 then WAYS.Ride(own, { { y % 2 == 0 and 54 or 10, 10 + y }, { y % 2 == 0 and 54 or 10, 11 + y } }) end
        end
        for y = 0, 2 do WAYS.Ride(own, line(55, 70, 10 + 2 * y)) end
        run(own, function(W)
            for x = 80, 99 do put(x, 60, 1, 0) end -- (shared pieces too: the build goes through its phases twice)
            local whole = text((build(own)))
            local ctx = Core.New()
            local S, Q = ctx.S, ctx.Q
            local function watched(set)
                return { S.pk, S.pv, S.tk, S.tv, S.fc, S.ft, S.pf, S.pt, S.pr, S.mask, S.deg, S.uf, S.psz, S.cA, S.cB, S.cD,
                    set.key, set.x, set.y, set.hasIn, set.first, set.to, set.cost, set.flag, set.part,
                    Q.seen, Q.g, Q.f, Q.par, Q.pedge, Q.hpos, Q.heap }
            end
            local names = { "pk", "pv", "tk", "tv", "fc", "ft", "pf", "pt", "pr", "mask", "deg", "uf", "psz", "cA", "cB", "cD",
                "key", "x", "y", "hasIn", "first", "to", "cost", "flag", "part", "seen", "g", "f", "par", "pedge", "hpos", "heap" }
            -- one build in steps of `bite`: returns the steps in which a list got longer, those that wrote a place
            -- behind a power of two alone, and the longest list
            local function stepped(bite)
                local job = Core.BuildStart(ctx, own, given())
                local lists = watched(job.set)
                local len = {}
                for k = 1, #lists do len[k] = #lists[k] end
                local grew, alone, longest, steps = 0, 0, 0, 0
                while not job.done do
                    local ready = Core.BuildReady(ctx)
                    local phase, stage = job.phase, job.stage
                    Core.BuildStep(ctx, bite)
                    steps = steps + 1
                    assert(steps < 400000, "the build ends")
                    local changed, which, from, to = 0, nil, nil, nil
                    for k = 1, #lists do
                        local n = #lists[k]
                        if n ~= len[k] then
                            assert(n > len[k], names[k] .. " got shorter")
                            changed, which, from, to = changed + 1, names[k], len[k], n
                            len[k] = n
                            if n > longest then longest = n end
                        end
                    end
                    if changed > 0 then
                        grew = grew + 1
                        local where = ("phase %d, stage %d: %s from %d to %d"):format(phase, stage, which, from, to)
                        assert(changed == 1, "more than one list longer in a step - " .. where)
                        -- only a step of the lists' lengths makes a list longer: stage 8, or the sort's own stage 1
                        assert((not ready and stage == 8) or stage == 1, "a list got longer while a phase worked - " .. where)
                        -- behind a power of two, from 1,024 places on: that place alone; up to it: no further
                        local p = 1024
                        while p < from do p = p * 2 end
                        if from >= 1024 and p == from then
                            assert(to == from + 1, "the place that moves the list is not written alone - " .. where)
                            alone = alone + 1
                        elseif to > 1024 then
                            assert(to <= p, "a step went past the place that moves the list - " .. where)
                        end
                    end
                end
                return ctx.sets[ctx.active], grew, alone, longest
            end
            local set, grew, alone, longest = stepped(50)
            assert(text(set) == whole and set.n >= 1350 and set.m >= 2048 and set.nCon >= 3 and set.foreign == 20,
                ("the net of the build in steps is the net of a build in one go: %d squares, %d edges, %d connectors, %d shared"):format(set.n, set.m, set.nCon, set.foreign))
            assert(grew > 40 and alone >= 20 and longest >= 2048, ("test setup: lists got longer in %d steps, %d of them wrote the one place behind a power of two; the longest list %d"):format(grew, alone, longest))
            -- the next two builds write into the other set and then into lists that are long enough: nothing grows
            stepped(50)
            local set3, grew3 = stepped(50)
            assert(grew3 == 0 and text(set3) == whole, ("a build into lists that are long enough makes none longer: %d steps did"):format(grew3))
            -- a large step is as careful as a small one
            ctx = Core.New()
            S, Q = ctx.S, ctx.Q
            local set4, _, alone4 = stepped(100000)
            assert(text(set4) == whole and alone4 >= 20, "in steps of 100,000: the same net, the same places alone: " .. alone4)
        end)

    elseif part == "lengths2" then
        -- (0.2.6-t2a; the order T2, "the two collector steps") The same for the shared pieces' first lists: the
        -- reader of the store (the build's phase BUILD_FOREIGN: the keys and the values, two lists that grew
        -- together) and the candidates' squares (BUILD_FOREIGN + 5: the squares' list, and the three lists of the
        -- choice). With a large store a step of each took 0.25 - 0.32 ms where 0.25 ms is the rule. Now their
        -- lists get their length first - one list a step, the place behind a power of two alone - and the phases'
        -- work makes none longer. The net is the same.
        local F = assert(Core.BUILD_FOREIGN, "no phases of the shared pieces")
        local own = {}
        WAYS.Ride(own, line(10, 30, 10))
        run(own, function(W)
            -- 5,000 shared pieces fit for the net, in rows
            for y = 20, 69 do
                for x = 10, 109 do put(x, y, 1, 0) end
            end
            local whole = text((build(own)))
            local ctx = Core.New()
            local S = ctx.S
            local lists = { S.gk, S.gv, S.gs, S.gnew, S.gb, S.gacc }
            local names = { "gk", "gv", "gs", "gnew", "gb", "gacc" }
            local function stepped(bite)
                local job = Core.BuildStart(ctx, own, given())
                local len = {}
                for k = 1, #lists do len[k] = #lists[k] end
                local grew, alone, steps = 0, 0, 0
                while not job.done do
                    local ready = Core.BuildReady(ctx)
                    local phase, stage = job.phase, job.stage
                    Core.BuildStep(ctx, bite)
                    steps = steps + 1
                    assert(steps < 400000, "the build ends")
                    local changed, which, from, to = 0, nil, nil, nil
                    for k = 1, #lists do
                        local n = #lists[k]
                        if n ~= len[k] then
                            changed, which, from, to = changed + 1, names[k], len[k], n
                            len[k] = n
                        end
                    end
                    if changed > 0 and (phase == F or phase == F + 5) then
                        grew = grew + 1
                        local where = ("phase %d, stage %d: %s from %d to %d"):format(phase, stage, which, from, to)
                        assert(changed == 1, "more than one list longer in a step - " .. where)
                        assert(not ready and stage == 8, "a list got longer while the phase worked - " .. where)
                        local p = 1024
                        while p < from do p = p * 2 end
                        if from >= 1024 and p == from then
                            assert(to == from + 1, "the place that moves the list is not written alone - " .. where)
                            alone = alone + 1
                        elseif to > 1024 then
                            assert(to <= p, "a step went past the place that moves the list - " .. where)
                        end
                    end
                end
                return ctx.sets[ctx.active], grew, alone
            end
            local set, grew, alone = stepped(50)
            assert(text(set) == whole and set.foreign == 5000, ("the net of the build in steps is the net of a build in one go: %d shared pieces"):format(set.foreign or -1))
            assert(#S.gk >= 5000 and #S.gs >= 10000 and grew > 20 and alone >= 12, ("test setup: the two phases' lists got longer in %d steps, %d of them wrote the one place behind a power of two"):format(grew, alone))
            stepped(50)
            local set3, grew3 = stepped(50)
            assert(grew3 == 0 and text(set3) == whole, ("a build into lists that are long enough makes none longer: %d steps did"):format(grew3))
            ctx = Core.New()
            S = ctx.S
            lists = { S.gk, S.gv, S.gs, S.gnew, S.gb, S.gacc }
            local set4, _, alone4 = stepped(100000)
            assert(text(set4) == whole and alone4 >= 12, "in steps of 100,000: the same net, the same places alone: " .. alone4)
        end)

    elseif part == "priority" then
        -- (F4 §G, Nachtrag 1 N3) your own edges come first - the edges the net really has: ridden, way back, guessed
        -- way back. A shared piece adds an edge only from a square to a neighbour where you have none.
        run(nil, function()
            local function own()
                local e = {}
                WAYS.Piece(e, 10, 10, 1, 0)                              -- A: ridden 10 -> 11 (way back 11 -> 10)
                WAYS.Piece(e, 20, 10, 1, 0, { cost = 150 })              -- B: ridden 20 -> 21 at 1.5
                WAYS.Piece(e, 30, 10, 1, 0, { count = 1, falls = 1 })    -- C: a fall seen once 30 -> 31 (guessed way back)
                WAYS.Piece(e, 40, 10, 1, 0, { count = 2, falls = 2 })    -- D: a sure fall 40 -> 41 (no way back)
                WAYS.Piece(e, 50, 10, 1, 0, { count = 2, falls = 2 })    -- E: a sure fall 50 -> 51
                WAYS.Piece(e, 60, 10, 1, 0, { count = 2, falls = 2 })    -- F: a sure fall 60 -> 61
                WAYS.Piece(e, 70, 10, 1, 0)                              -- G: ridden 70 -> 71 ...
                WAYS.Piece(e, 71, 10, -1, 0, { cost = 200 })             --    and 71 -> 70 ridden too
                return e
            end
            local base = build(own(), false)
            local was = {}
            for _, c in ipairs({ { 10, 11 }, { 11, 10 }, { 20, 21 }, { 21, 20 }, { 30, 31 }, { 31, 30 }, { 40, 41 }, { 41, 40 }, { 50, 51 }, { 51, 50 },
                { 60, 61 }, { 61, 60 }, { 70, 71 }, { 71, 70 } }) do
                was[c[1] .. ">" .. c[2]] = edge(base, c[1], 10, c[2], 10)
            end
            assert(was["11>10"] == ("%.2f %d"):format(25, REV) and was["21>20"] == ("%.2f %d"):format(37.5, REV) and was["31>30"]:match(" " .. GREV .. "$")
                and was["41>40"] == "none" and was["40>41"]:match(" " .. (OBS + FALL) .. "$"), "test setup: your own net's edges")
            -- the shared pieces, each at another cost than yours
            put(10, 10, 1, 0, { cost = 300 })                 -- A, the same key
            put(21, 10, -1, 0, { cost = 300 })                -- B, against it: where your way back is
            put(31, 10, -1, 0, { cost = 300 })                -- C, against it: where your guessed way back is
            put(41, 10, -1, 0, { cost = 200 })                -- D, against your sure fall: ridden up there by two others
            put(51, 10, -1, 0, { cost = 300, fall = true })   -- E, against your sure fall, reported as a fall itself
            put(60, 10, 1, 0, { cost = 150 })                 -- F, the same key as your sure fall, reported as normal
            put(70, 10, 1, 0, { cost = 300 })                 -- G, the same key ...
            put(71, 10, -1, 0, { cost = 300 })                --    and the other one's
            local set = build(own())
            -- your own edges: every one as it was - cost, kind, direction, yours
            for pair, e in pairs(was) do
                local a, b = pair:match("(%d+)>(%d+)")
                local now = edge(set, tonumber(a), 10, tonumber(b), 10)
                if e ~= "none" then assert(now == e, ("your edge %s was %s and is %s"):format(pair, e, now)) end
            end
            -- D: the shared piece ridden up your fall is in, at its cost, as a shared ridden edge; your fall stays the
            -- one edge down (no way back of the shared piece beside it)
            assert(edge(set, 41, 10, 40, 10) == ("%.2f %d"):format(50, OBS + FOREIGN), "up your sure fall, ridden by two others: " .. edge(set, 41, 10, 40, 10))
            assert(edge(set, 40, 10, 41, 10) == was["40>41"], "your fall down: " .. edge(set, 40, 10, 41, 10))
            -- E: reported as a fall against your fall: one way, as reported
            assert(edge(set, 51, 10, 50, 10) == ("%.2f %d"):format(75, OBS + FALL + FOREIGN), "a shared fall against your fall: " .. edge(set, 51, 10, 50, 10))
            -- F: the same key as your sure fall: left alone - and no way back is made out of it
            assert(edge(set, 61, 10, 60, 10) == "none", "your fall, reported as normal by others: no way up out of that report: " .. edge(set, 61, 10, 60, 10))
            assert(set.foreign == 2 and set.fown == 6 and set.fleft == 0, ("two shared pieces in the net, six your own pieces stand for, none left out: %d, %d, %d"):format(set.foreign, set.fown, set.fleft))
            assert(set.m == base.m + 2, "two edges more than your own net: " .. set.m - base.m)

            -- Any pieces of yours and any shared ones (a seed): every edge of your own net is in the joint net as it
            -- was; every other edge between two squares is a shared piece's, where you had none; nothing else changes
            local seed = 20261129
            local function rnd(n)
                seed = (seed * 1103515245 + 12345) % 2147483648
                return floor(seed / 65536) % n
            end
            local DX = { -1, 0, 1, -1, 1, -1, 0, 1 }
            local DY = { -1, -1, -1, 0, 0, 1, 1, 1 }
            local checked, added = 0, 0
            for round = 1, 30 do
                fresh()
                local e = {}
                for _ = 1, 60 do
                    local d = rnd(8) + 1
                    local kind = rnd(4)
                    WAYS.Piece(e, 100 + rnd(9), 100 + rnd(9), DX[d], DY[d],
                        kind == 0 and { count = 2, falls = 2, cost = 200 } or kind == 1 and { count = 1, falls = 1 } or { cost = 100 + 50 * rnd(2) })
                end
                for _ = 1, 60 do
                    local d = rnd(8) + 1
                    put(100 + rnd(9), 100 + rnd(9), DX[d], DY[d], { cost = ({ 100, 150, 200, 300 })[rnd(4) + 1], fall = rnd(3) == 0, codes = rnd(4) == 0 and 1 or 2 })
                end
                local mine, both = build(e, false), build(e)
                local function edges(set, skipCon)
                    local t = {}
                    for i = 1, set.n do
                        for at = set.first[i], set.first[i + 1] - 1 do
                            local flag = set.flag[at]
                            if not (skipCon and flag == CON) then
                                local k = set.key[i] * 1048576 + set.key[set.to[at]]
                                assert(t[k] == nil or flag == CON or t[k]:match(" " .. CON .. "$"), "two edges from one square to the same neighbour")
                                if t[k] == nil or flag ~= CON then t[k] = ("%.9f %d"):format(set.cost[at], flag) end
                            end
                        end
                    end
                    return t
                end
                local a, b = edges(mine, true), edges(both, true)
                for k, v in pairs(a) do
                    assert(b[k] == v, ("round %d: your edge %d is %s with the shared pieces (was %s)"):format(round, k, tostring(b[k]), v))
                    checked = checked + 1
                end
                for k, v in pairs(b) do
                    if a[k] == nil then
                        local flag = tonumber(v:match(" (%d+)$"))
                        assert(flag >= FOREIGN, ("round %d: an edge more that is no shared piece's: %s"):format(round, v))
                        local from, to = floor(k / 1048576), k % 1048576
                        local d
                        for i = 1, 8 do
                            if from + DY[i] * GRID + DX[i] == to then d = (DY[i] + 1) * 3 + DX[i] + 1 end
                        end
                        local direct, other = R.Read(Z, from * 9 + d), R.Read(Z, to * 9 + 8 - d)
                        if flag % FOREIGN == REV then
                            assert(other and #other.ids >= 2 and other.normal and (direct == nil or #direct.ids < 2), ("round %d: a shared way back without its normal piece"):format(round))
                        else
                            assert(direct and #direct.ids >= 2, ("round %d: a shared edge without its piece"):format(round))
                            assert((flag % FOREIGN == OBS) == direct.normal, ("round %d: the kind of a shared edge"):format(round))
                        end
                        added = added + 1
                    end
                end
                assert(both.foreign + both.fown + both.fleft > 0, "test setup: pieces fit for the net")
            end
            assert(checked > 1000 and added > 300, ("test setup: %d own edges compared, %d shared ones looked at"):format(checked, added))
        end)

    elseif part == "limits" then
        -- (F3 §8, F4 §G, Nachtrag 1 N4) 8,000 squares and 20,000 edges for all together: yours first, all of them; then
        -- the shared pieces by their key, as far as they fit; the collector's codes change nothing
        run(nil, function()
            local e = {}
            WAYS.Ride(e, line(10, 19, 10)) -- 10 squares, 9 pieces, 18 edges
            local function east() for x = 19, 28 do put(x, 10, 1, 0) end end
            east()
            local set = build(e)
            assert(set.foreign == 10 and set.fleft == 0 and set.n == 20 and set.m == 38, "no limit in the way: all ten")
            local all = text(set)
            -- the squares: 14 - your ten and four more
            Core.SetLimits(14, 1000)
            set = build(e)
            assert(set.foreign == 4 and set.fleft == 6 and set.n == 14, ("14 squares: four shared pieces, six left out: %d, %d"):format(set.foreign, set.fleft))
            assert(edge(set, 22, 10, 23, 10) ~= "none" and edge(set, 23, 10, 24, 10) == "none", "the four with the smallest keys")
            local four = text(set)
            Core.SetLimits(10, 1000)
            set = build(e)
            assert(set.foreign == 0 and set.fleft == 10 and text(set) == text((build(e, false))), "your own squares fill the limit: your own net, all ten left out")
            Core.SetLimits(9, 1000)
            local none, over = build(e)
            local none2, over2 = build(e, false)
            assert(none == nil and over == "fields" and none2 == nil and over2 == "fields", "your own pieces above the limit: no net, with shared pieces or without - as before")
            -- the edges: yours 18, a normal shared piece 2
            Core.SetLimits(1000, 24)
            local ctx0
            set, over, ctx0 = build(e)
            assert(set.foreign == 3 and set.fleft == 7 and set.m == 24, ("24 edges: three: %d (%d edges)"):format(set.foreign, set.m))
            assert(ctx0.job.tries == 0, "counted right at the choice: nothing chosen again (a piece and its way back are two edges)")
            Core.SetLimits(1000, 25)
            set, over, ctx0 = build(e)
            assert(set.foreign == 3 and set.m == 24 and ctx0.job.tries == 0, "25 edges: the fourth needs two - still three")
            Core.SetLimits(1000, 17)
            none, over = build(e)
            assert(none == nil and over == "edges", "your own edges above the limit: no net, as before")
            -- (R1, Claude's decision) a piece that does not fit is left out and the next one in the order of the keys is
            -- looked at: 24 of 25 edges are taken, the next normal piece needs two, the fall after it one - the fall is in
            Core.SetLimits()
            fresh()
            for x = 19, 22 do put(x, 10, 1, 0) end                 -- four normal ones in a row
            put(22, 10, 0, 1, { fall = true, cost = 300 })          -- a fall down from the row's fourth square (the next key)
            assert(key(22, 10, 1, 0) < key(22, 10, 0, 1), "test setup: the fall's key comes after the fourth normal piece's")
            Core.SetLimits(1000, 25)
            set, over, ctx0 = build(e)
            assert(set.foreign == 4 and set.fleft == 1 and set.m == 25 and ctx0.job.tries == 0,
                ("25 edges: three normal pieces, the fourth left out, the fall after it taken: %d pieces, %d edges"):format(set.foreign, set.m))
            assert(edge(set, 21, 10, 22, 10) ~= "none" and edge(set, 22, 10, 23, 10) == "none" and edge(set, 22, 10, 22, 11) == ("%.2f %d"):format(75, OBS + FALL + FOREIGN),
                "the fall is in, the piece before it is not: " .. edge(set, 22, 10, 22, 11))
            Core.SetLimits(1000, 26)
            set = build(e)
            assert(set.foreign == 4 and set.m == 26 and edge(set, 22, 10, 23, 10) ~= "none" and edge(set, 22, 10, 22, 11) == "none", "26 edges: the four normal ones, the fall has no room")
            Core.SetLimits(1000, 27)
            set = build(e)
            assert(set.foreign == 5 and set.m == 27, "27: all five, the fall one edge")
            -- the squares are booked only for the pieces taken: a piece that needs two squares is left out, the next
            -- one, which needs one, takes the last square
            Core.SetLimits()
            fresh()
            put(30, 5, 1, 0)                                        -- the smallest key: two squares of its own
            for x = 19, 22 do put(x, 10, 1, 0) end
            Core.SetLimits(11, 1000)                                -- (your ride has ten squares)
            set, over, ctx0 = build(e)
            assert(set.n == 11 and set.foreign == 1 and set.fleft == 4 and edge(set, 19, 10, 20, 10) ~= "none" and edge(set, 30, 5, 31, 5) == "none",
                ("11 squares: the piece with two squares is left out, the next one takes the eleventh: %d squares, %d pieces"):format(set.n, set.foreign))
            Core.SetLimits(12, 1000)
            set = build(e)
            assert(set.n == 12 and set.foreign == 1 and edge(set, 30, 5, 31, 5) ~= "none" and edge(set, 19, 10, 20, 10) == "none", "12 squares: the first piece takes both, nothing is left for the others")
            -- a square of a piece left out is not in the net: the next piece that needs it has to bring it
            Core.SetLimits()
            fresh()
            put(19, 9, 1, 0)     -- (19,9) -> (20,9): two squares of its own - left out
            put(19, 10, 1, -1)   -- your (19,10) -> (20,9): the square (20,9) again - taken, with that square
            put(19, 10, 1, 0)    -- your (19,10) -> (20,10): one square more - no room
            assert(key(19, 9, 1, 0) < key(19, 10, 1, -1) and key(19, 10, 1, -1) < key(19, 10, 1, 0), "test setup: the keys' order")
            Core.SetLimits(11, 1000)
            set, over, ctx0 = build(e)
            assert(set and set.n == 11 and set.foreign == 1 and set.fleft == 2 and edge(set, 19, 10, 20, 9) ~= "none" and edge(set, 19, 10, 20, 10) == "none",
                ("the square of the piece left out is booked with the piece that is taken: %s squares, %s pieces"):format(tostring(set and set.n), tostring(set and set.foreign)))
            -- a fall taken at the row's end starts a part of its own beside the row: a connector, two edges more than
            -- counted - the choice is made again with less room. The result always fits; it is not the most that could.
            Core.SetLimits()
            fresh()
            for x = 19, 22 do put(x, 10, 1, 0) end
            put(23, 10, 1, 0, { fall = true, cost = 300 })
            Core.SetLimits(1000, 25)
            set, over, ctx0 = build(e)
            assert(set and set.m <= 25 and ctx0.job.tries == 1, ("the fall beside the row: chosen again once, within the limit: %d edges, %d times"):format(set.m, ctx0.job.tries))
            assert(set.foreign == 3 and set.m == 23 and edge(set, 23, 10, 24, 10) ~= "none" and edge(set, 21, 10, 22, 10) == "none", ("two normal pieces and the fall, 23 edges: %d pieces, %d edges"):format(set.foreign, set.m))
            Core.SetLimits(1000, 27)
            set = build(e)
            assert(set.foreign == 5 and set.m == 27, "27 edges: all five (the fall hangs on the row, no connector)")
            -- two shared pieces against each other count two edges, not four
            Core.SetLimits()
            fresh()
            put(19, 10, 1, 0)
            put(20, 10, -1, 0)
            put(20, 10, 1, 0)
            Core.SetLimits(1000, 20)
            set, over, ctx0 = build(e)
            assert(set.foreign == 2 and set.m == 20 and set.fleft == 1 and ctx0.job.tries == 0, ("the pair fits into two edges, the third piece not: %d pieces, %d edges"):format(set.foreign, set.m))
            Core.SetLimits(1000, 19)
            set, over, ctx0 = build(e)
            assert(set.foreign == 0 and set.m == 18 and set.fleft == 3 and ctx0.job.tries == 0, ("19 edges: the first of the pair needs two (its way back, while the other one is not taken): none: %d pieces, %d edges"):format(set.foreign, set.m))
            -- the order they were stored in, and 2 or 8 sender codes: the same choice
            Core.SetLimits()
            fresh()
            east()
            Core.SetLimits(14, 1000)
            assert(text((build(e))) == four, "test setup: the same choice again")
            Core.SetLimits()
            fresh()
            for x = 28, 19, -1 do put(x, 10, 1, 0) end
            Core.SetLimits(14, 1000)
            assert(text((build(e))) == four, "stored the other way round: the same four")
            Core.SetLimits()
            for _, many in ipairs({ { 24, 28 }, { 19, 23 } }) do
                db.waysForeign = nil
                db.waysCollector = true
                R.Reset()
                settle()
                for x = 19, 28 do put(x, 10, 1, 0, { codes = (x >= many[1] and x <= many[2]) and 8 or 2 }) end
                assert(#R.Read(Z, key(many[1], 10, 1, 0)).ids == 8 and #R.Read(Z, key(many[1] == 24 and 19 or 28, 10, 1, 0)).ids == 2, "test setup: 8 codes and 2 codes")
                Core.SetLimits(14, 1000)
                assert(text((build(e))) == four, ("8 codes on the pieces %d to %d: the same four by their key"):format(many[1], many[2]))
                Core.SetLimits()
                assert(text((build(e))) == all, "and without a limit all ten")
            end
            db.waysCollector = nil

            -- the guessed connectors count as edges: known only when the net is put together - the choice is made again
            fresh()
            e = {}
            WAYS.Ride(e, line(100, 120, 10)) -- 21 squares, 40 edges
            for x = 100, 118, 2 do put(x, 11, 0, 1) end -- ten pieces beside it, each a part of its own: a connector each
            Core.SetLimits(1000, 80)
            set = build(e)
            assert(set.foreign == 10 and set.m == 80 and set.nCon == 10, "80 edges: all ten with their connectors")
            Core.SetLimits(1000, 60)
            local ctx
            set, over, ctx = build(e)
            assert(set and set.m <= 60, "never above the limit")
            assert(set.foreign == 5 and set.fleft == 5 and set.m == 60 and set.nCon == 5 and ctx.job.tries == 1,
                ("60 edges: five with their connectors, chosen again once: %d pieces, %d edges, %d times"):format(set.foreign, set.m, ctx.job.tries))
            assert(edge(set, 108, 11, 108, 12) ~= "none" and edge(set, 110, 11, 110, 12) == "none", "the five with the smallest keys")
            -- taking shared pieces away can make more edges (your own parts get their guessed connectors back): after
            -- four more choices your own net alone
            Core.SetLimits()
            fresh()
            e = {}
            for x = 100, 129 do WAYS.Piece(e, x, 10, 0, 1) end -- 30 bits side by side: 60 edges, 29 connectors
            local alone = build(e, false)
            assert(alone.m == 118 and alone.nCon == 29, "test setup: your own net has 118 edges")
            for x = 100, 119 do put(x, 5, 0, 1, { fall = true }) end  -- 20 falls side by side (19 connectors among them)
            for x = 100, 128 do put(x, 10, 1, 0, { fall = true }) end -- 29 falls that join your bits (no connector needed)
            Core.SetLimits(1000, 147)
            set = build(e)
            assert(set.foreign == 49 and set.m == 147, "147 edges: all 49")
            Core.SetLimits(1000, 118)
            set, over, ctx = build(e)
            assert(set and text(set) == text(alone), "118 edges: your own net, edge for edge")
            assert(set.foreign == 0 and set.fleft == 49 and ctx.job.fdrop and ctx.job.tries == 5, ("all 49 left out after four more choices: %d, %d, %d"):format(set.foreign, set.fleft, ctx.job.tries))
        end)
        -- the real limits: exactly 8,000 / 8,001 squares and 20,000 / 20,001 edges
        run(nil, function()
            -- a ride back and forth through 100 x h squares from (20, 20), `links` more pieces between its rows, the
            -- last `falls` of them sure falls (one edge), the others normal (two)
            local function field(squares, links, falls)
                local e, list = {}, {}
                for i = 0, squares - 1 do
                    local y = floor(i / 100)
                    local x = i % 100
                    if y % 2 == 1 then x = 99 - x end
                    list[#list + 1] = { 20 + x, 20 + y }
                end
                WAYS.Ride(e, list)
                local rows = floor(squares / 100)
                local n = 0
                for y = 0, rows - 2 do
                    for x = 1, 98 do
                        if n < links then
                            n = n + 1
                            WAYS.Piece(e, 20 + x, 20 + y, 0, 1, n > links - (falls or 0) and { count = 2, falls = 2 } or nil)
                        end
                    end
                end
                assert(n == links, "test setup: room for the links")
                return e
            end
            -- squares: 7,999 of yours - one shared piece brings the 8,000th, the next one the 8,001st
            local e = field(7999, 0)
            local mine = build(e, false)
            assert(mine.n == 7999 and mine.m == 15996, "test setup: 7,999 squares")
            -- (by their keys: the four in this order)
            put(50, 30, 0, 1)   -- between two squares of yours
            put(20, 98, 0, 1)   -- from your square (20, 98) to (20, 99): the 8,000th
            put(20, 99, 0, 1)   -- on to (20, 100): the 8,001st
            put(22, 99, 1, -1)  -- between two squares of yours again - behind the one that does not fit: taken (R1)
            assert(key(50, 30, 0, 1) < key(20, 98, 0, 1) and key(20, 98, 0, 1) < key(20, 99, 0, 1) and key(20, 99, 0, 1) < key(22, 99, 1, -1), "test setup: the keys' order")
            local set = build(e)
            assert(set.n == 8000 and set.foreign == 3 and set.fleft == 1, ("8,000 squares: the piece that brings the 8,001st is left out, the one after it between your squares is in: %d squares, %d in, %d out"):format(set.n, set.foreign, set.fleft))
            assert(edge(set, 50, 30, 50, 31) ~= "none" and edge(set, 20, 98, 20, 99) ~= "none" and edge(set, 20, 99, 20, 100) == "none" and edge(set, 22, 99, 23, 98) ~= "none", "the first two and the fourth are in, the third not")
            -- your own 8,000: no room for a square more, a piece between your squares still fits
            fresh()
            e = field(8000, 0)
            put(50, 20, 0, 1)  -- between two squares of yours
            put(119, 20, 1, 0) -- out of your field: a square more (the larger key)
            put(50, 30, 0, 1)  -- between two squares of yours, behind the one that does not fit
            set = build(e)
            assert(set.n == 8000 and set.foreign == 2 and set.fleft == 1 and edge(set, 50, 20, 50, 21) ~= "none" and edge(set, 50, 30, 50, 31) ~= "none" and edge(set, 119, 20, 120, 20) == "none",
                ("8,000 of yours: the pieces between your squares are in, the one beyond not: %d, %d"):format(set.foreign, set.fleft))
            e[key(119, 20, 1, 0)] = WAYS.Pack(1, 100, 0, 0, 300)
            local none, over = build(e)
            assert(none == nil and over == "fields", "8,001 squares of your own: no net, as before")
            -- edges: 19,998 of yours - a normal shared piece makes 20,000; with 19,999 of yours it is left out, a fall fits
            fresh()
            e = field(8000, 2000) -- 7,999 + 2,000 pieces, two edges each
            mine = build(e, false)
            assert(mine.m == 19998, "test setup: 19,998 edges: " .. mine.m)
            put(50, 98, 0, 1)
            set = build(e)
            assert(set.m == 20000 and set.foreign == 1 and set.fleft == 0, "20,000 edges: the normal piece with its way back is in")
            e = field(8000, 2001, 1) -- one edge more of yours: a sure fall
            mine = build(e, false)
            assert(mine.m == 19999, "test setup: 19,999 edges: " .. mine.m)
            set = build(e)
            assert(set.m == 19999 and set.foreign == 0 and set.fleft == 1 and text(set) == text(mine), "20,001 would be one too many: left out, your net as it was")
            fresh()
            put(50, 98, 0, 1, { fall = true })
            set = build(e)
            assert(set.m == 20000 and set.foreign == 1, "a shared fall (one edge) fits")
            e = field(8000, 2001) -- 20,000 of your own
            assert((build(e, false)).m == 20000, "test setup: 20,000 edges of your own")
            set = build(e)
            assert(set.m == 20000 and set.foreign == 0 and set.fleft == 1, "20,000 of yours: no edge more")
            e = field(8000, 2002, 1)
            none, over = build(e)
            assert(none == nil and over == "edges", "20,001 edges of your own: no net, as before")
            -- a connector comes with the shared piece (a part of its own beside your net): two edges more
            fresh()
            e = field(7900, 2099) -- 15,798 + 4,198 = 19,996
            assert((build(e, false)).m == 19996, "test setup: 19,996 edges")
            put(120, 20, 1, 0) -- beside your square (119, 20), not joined to it
            set = build(e)
            assert(set.m == 20000 and set.foreign == 1 and set.nCon == 1, ("a piece, its way back and its connector: 20,000: %d edges"):format(set.m))
            e = field(7900, 2100)
            mine = build(e, false)
            local ctx
            set, over, ctx = build(e)
            assert(set.m == 19998 and set.foreign == 0 and set.fleft == 1 and text(set) == text(mine) and ctx.job.tries == 1,
                "with the connector it would be 20,002: left out when the net was put together, your net as it was")
            -- a connector of yours goes when a shared piece joins the two parts: the piece takes its two edges
            fresh()
            e = field(7900, 2099)
            WAYS.Piece(e, 120, 20, 1, 0) -- a bit of yours beside your field: a connector between them
            mine = build(e, false)
            assert(mine.m == 20000 and mine.nCon == 1, "test setup: 20,000 edges with one connector: " .. mine.m)
            put(119, 20, 1, 0) -- joins the two
            set = build(e)
            assert(set.m == 20000 and set.nCon == 0 and set.foreign == 1 and edge(set, 119, 20, 120, 20):match(" " .. (OBS + FOREIGN) .. "$"),
                ("the shared piece in the connector's place: %d edges, %d connectors"):format(set.m, set.nCon))
        end)
        -- a way of your own stays your way with shared pieces around it that do not fit
        run(WAYS.U(), function(W)
            Core.SetLimits(35, 1000) -- (the U has 30 squares)
            W.At(10, 10)
            W.Run({ W.Node(10, 20) }, 2)
            local own = W.Way()
            local way = W.Read()
            local yards, cost = way.yards, way.cost
            assert(way.state == "net" and own == "263,263 513,263 513,513 263,513", "test setup: the U's way: " .. own)
            ns.StopRun(true)
            for x = 40, 80 do put(x, 40, 1, 0) end
            for y = 11, 19 do put(12, y, 0, 1, { cost = 300 }) end -- a dear way through the U's middle: does not reach across (limit)
            W.Run({ W.Node(10, 20) }, 2)
            local _, net = state()
            assert(net.shared > 0 and net.left > 0, ("test setup: shared pieces in the net and left out: %d, %d"):format(net.shared, net.left))
            way = W.Read()
            assert(way.state == "net" and W.Way() == own and Near(way.yards, yards) and Near(way.cost, cost), "your way is the way it was: " .. W.Way())
        end)

    elseif part == "booked" then
        -- (Nachtrag 1 N1, Codex Muss 1) only what is booked is read: a message being taken in is not seen until its
        -- last step is done - not by a build in between, not when it is taken back
        local e = {}
        WAYS.Ride(e, line(10, 20, 10))
        WAYS.Ride(e, line(30, 40, 10))
        local detour = join(column(20, 10, 14), line(20, 30, 14), column(30, 14, 10)) -- 18 pieces around the gap
        run(e, function(W)
            local A, B = "Ada-Forever", "Bea-Forever"
            assert(WS.SenderID(A) and WS.SenderID(B) and WS.SenderID(A) ~= WS.SenderID(B), "test setup: two sender codes")
            local first = key(20, 10, 0, 1)
            W.At(10, 10)
            local target = W.Node(40, 10)
            W.Run({ target }, 2)
            local nav, net, req, ctx = state()
            assert(W.Read().state == "line" and net.ready and net.shared == 0, "test setup: a gap in your net - the straight line")
            -- the first sender: 18 pieces with one code, booked
            local revisions, builds, invalid = diag.revisions, diag.builds, diag.invalid
            message(detour, A)
            settle()
            assert(R.Count() == 18 and #R.Read(Z, first).ids == 1, "test setup: the first report is booked: " .. R.Count())
            assert(diag.revisions == revisions and diag.builds == builds, "one code: nothing for the net")
            advance(1)
            assert(W.Read().state == "line", "one code: the straight line")
            -- the second sender's message, taken in in small bites: stopped in its middle
            local function half(who, o)
                message(detour, who or B, o)
                local guard = 0
                repeat
                    R.Work(1)
                    guard = guard + 1
                    assert(guard < 100000, "the message is never taken in")
                until R.Job() and R.Job().phase == "take" and R.Job().i > 6
                local job = R.Job()
                assert(job.i <= 18, "test setup: stopped in the middle: " .. job.i)
                return job
            end
            local job = half()
            -- the store has two codes on the first pieces now - written, not booked
            local s = db.waysForeign[Z]
            local raw
            for _, t in pairs(s.e) do raw = raw or t[first] end
            assert(raw and floor(raw / 131072) % 16 == 2, "test setup: the first piece is written with two codes")
            -- what is read: one code, as booked
            assert(not R.Fit(Z, first), "R.Fit: not fit for the net while the message is not booked")
            local _, c = readAll()
            assert(c == 0, "R.Copy: no piece fit for the net while the message is not booked: " .. c)
            assert(diag.revisions == revisions, "nothing told while the message is being taken in")
            -- S1 builds in between (the receiver held meanwhile): nothing of the message is in the net
            R.Work = function() return 0 end
            ns.PathsChanged(Z, "gone")
            advance(2)
            nav, net, req, ctx = state()
            assert(net.ready and net.shared == 0 and W.Read().state == "line", "a build in between: none of the pieces written is in the net: " .. net.shared)
            assert(R.Job() == job, "test setup: the message is still being taken in")
            -- the Sync channel is lost (Use stays on): the message is taken back - never usable
            builds = diag.builds
            channel = 0
            R.Work = keep.work
            advance(2)
            assert(R.Job() == nil and #R.Read(Z, first).ids == 1 and R.dropped.aborted >= 1, "the channel lost: the message is taken back")
            assert(diag.revisions == revisions and diag.builds == builds and W.Read().state == "line" and net.shared == 0, "taken back: nothing told, nothing built, nothing usable")
            channel = 7
            advance(2)
            -- the same again, to its end: one change for the net, all of the message's pieces at once
            job = half()
            R.Work = function() return 0 end
            ns.PathsChanged(Z, "gone")
            advance(2)
            assert(net.ready and net.shared == 0 and W.Read().state == "line", "a build in between again: still none")
            revisions, builds, invalid = diag.revisions, diag.builds, diag.invalid
            R.Work = keep.work
            settle()
            assert(R.Job() == nil and #R.Read(Z, first).ids == 2 and R.Fit(Z, first), "the message is booked")
            assert(diag.revisions == revisions + 1 and diag.builds == builds + 1 and diag.invalid == invalid, ("booked: one new build in the background for all 18 pieces: %d told, %d builds"):format(diag.revisions - revisions, diag.builds - builds))
            assert(net.building and net.ready, "the net in use stays in use until the new one is done")
            advance(2)
            assert(net.shared == 18 and W.Read().state == "net" and W.Way():find(",363 ", 1, true), "the way across the gap: " .. W.Way())
            -- the same message again, a day later (the day alone is new): nothing for the net
            revisions, builds = diag.revisions, diag.builds
            local way = W.Way()
            today = today + 1
            advance(2) -- (the day's look through the store, and S1's own look at the new day: a new net at once)
            local dayBuilds = diag.builds - builds
            assert(W.Read().state == "net" and W.Way() == way and R.Free(), "a new day: the way across the gap as before")
            revisions, builds = diag.revisions, diag.builds
            message(detour, A)
            message(detour, B)
            settle()
            assert(R.Read(Z, first).day == today and R.stats.taken >= 4, "test setup: the repeats are booked, the day is new")
            assert(diag.revisions == revisions and diag.builds == builds, ("a repeat with a later day: nothing told, no build (the new day itself: %d)"):format(dayBuilds))
            -- normal now, and dearer: one change each message
            local fallen = line(60, 66, 60)
            message(fallen, A, { fall = true })
            message(fallen, B, { fall = true })
            settle()
            advance(12)
            revisions, builds = diag.revisions, diag.builds
            message(fallen, "Cid-Forever") -- (normal: the way back comes; a third code that is not kept, or is)
            settle()
            assert(R.Read(Z, key(60, 60, 1, 0)).normal and diag.revisions == revisions + 1, "normal now: one change for the net")
            advance(12)
            assert(diag.builds == builds + 1, "and one build for it")
            revisions, builds = diag.revisions, diag.builds
            message(fallen, A, { stage = 2 })
            settle()
            assert(R.Read(Z, key(60, 60, 1, 0)).cost == 200 and diag.revisions == revisions + 1, "dearer: one change for the net")
            advance(12)
            assert(diag.builds == builds + 1, "and one build for it")
            revisions, builds = diag.revisions, diag.builds
            message(fallen, A, { stage = 1 })
            message(fallen, "Dee-Forever")
            settle()
            assert(diag.revisions == revisions and diag.builds == builds, "cheaper, or one more sender: nothing for the net")
            -- (R2-M1, the reader by the list) a message that makes pieces fit for the net dearer, stopped in its
            -- middle: every piece is read as it is booked - with the cost of before - until the message is booked
            advance(12)
            local function costs()
                local keys, vals, c, cur = {}, {}, 0, {}
                local done
                repeat c, _, done = R.Copy(Z, keys, vals, c, cur, 5) until done
                local dear = 0
                for i = 1, c do
                    if vals[i] >= 400 then dear = dear + 1 end
                end
                return c, dear
            end
            local all0, dear0 = costs()
            assert(all0 == 24 and dear0 == 6, ("test setup: 24 pieces fit for the net, the 6 of the fall at 2.0: %d, %d"):format(all0, dear0))
            job = half(A, { stage = 2 })
            assert(R.Read(Z, first).cost == 200 and R.Read(Z, key(30, 11, 0, -1)).cost == 100, "test setup: the first piece is written dearer, the last not yet")
            local all1, dear1 = costs()
            assert(all1 == all0 and dear1 == dear0, ("a message half taken in that makes pieces dearer: read as booked (%d pieces, %d at 2.0)"):format(all1, dear1))
            settle()
            local all2, dear2 = costs()
            assert(R.Job() == nil and all2 == all0 and dear2 == dear0 + 18, ("booked: all 18 dearer at once: %d pieces, %d at 2.0"):format(all2, dear2))
        end)
        -- the store cleared, or other saved data, while a way is searched for and while it is drawn; a late word
        run(e, function(W)
            chain(detour)
            W.At(10, 10)
            local target = W.Node(40, 10)
            W.Run({ target }, 2)
            local nav, net, req = state()
            assert(W.Read().state == "net" and net.shared == 18, "test setup: the way across the gap")
            local function refill()
                chain(detour)
                advance(12) -- ((R1) a build for booked pieces begins 10 s after the one before at the earliest)
                assert(W.Read().state == "net" and net.shared == 18, "test setup: the way across the gap again: " .. W.Read().state .. " " .. net.shared)
            end
            -- while a search is on its way
            W.Clock("search")
            W.At(10, 10, 0, -30)
            advance(0.1)
            assert(req.active, "test setup: a search is on its way")
            local dropped, cancelled = diag.dropped, diag.cancelled
            slash("ways clear")
            assert(not req.active and diag.cancelled == cancelled + 1, "clear: the search is given up in the same frame")
            assert(W.Read().state == "line" and ns.WaysArrow(ns.run, W.World(W.Where())) == nil, "and nothing is shown")
            W.Clock("fast")
            advance(2)
            assert(W.Read().state == "line" and net.shared == 0, "after it: the straight line")
            refill()
            -- while the line's dots are being placed (the draw clock: a way's dots come in pieces)
            W.Clock("draw")
            W.extra = 0
            W.At(10, 10, 0, -30)
            local guard = 0
            repeat
                advance(0.05)
                guard = guard + 1
            until (W.Read().state == "net" and ns.RouteWaysDrawer.Pending()) or guard > 200
            assert(W.Read().state == "net", "test setup: a way is shown, its dots being placed")
            db.waysForeign = { [Z] = { n = 0, m = 12345, e = {}, i = {} } } -- (other saved data: another store)
            assert(W.Read().state == "line" and ns.WaysArrow(ns.run, W.World(W.Where())) == nil, "another store: taken back by the first read")
            W.Clock("fast")
            advance(2)
            assert(W.Read().state == "line" and net.shared == 0, "after it: the straight line")
            -- a word that comes late: "new" after Use was turned off (the collector goes on taking in)
            db.waysCollector = true
            WS.Set("use", false)
            advance(2)
            local revisions, builds = diag.revisions, diag.builds
            chain(detour, { from = 50 })
            advance(2)
            assert(diag.revisions == revisions and diag.builds == builds and net.shared == 0 and W.Read().state == "line", "Use off: what is booked for the collector is nothing for the net")
        end)

    elseif part == "switches" then
        -- (F4 §F, Nachtrag 1 N2) S1's own look at the switches
        local e = {}
        WAYS.Ride(e, line(10, 20, 10))
        WAYS.Ride(e, line(30, 40, 10))
        local detour = join(column(20, 10, 14), line(20, 30, 14), column(30, 14, 10))
        run(e, function(W)
            chain(detour)
            W.At(10, 10)
            W.Run({ W.Node(40, 10) }, 2)
            local nav, net = state()
            assert(W.Read().state == "net" and net.shared == 18, "test setup: the way across the gap")
            local way = W.Way()
            -- 1. what changes nothing for S1: the same way, the same net, nothing asked or built anew
            local function same(what, change, undo)
                local builds, requests, invalid, rev, epoch, serial = diag.builds, diag.requests, diag.invalid, net.rev, net.epoch, W.Read().serial
                local gen = WS.Generation()
                change()
                assert(W.Read().state == "net" and W.Way() == way, what .. ": the way at once")
                advance(3)
                assert(WS.Generation() ~= gen, "test setup: " .. what .. " is a change of the switches' state")
                assert(R.Free() and R.Usable(), "test setup: " .. what .. ": the look through the store ran anew")
                assert(W.Read().state == "net" and W.Way() == way, what .. ": the way afterwards")
                assert(diag.builds == builds and diag.requests == requests and diag.invalid == invalid and net.rev == rev and net.epoch == epoch and W.Read().serial == serial,
                    ("%s: nothing built (%d), asked (%d) or taken back (%d)"):format(what, diag.builds - builds, diag.requests - requests, diag.invalid - invalid))
                if undo then same(what .. ", back", undo) end
            end
            same("the Sync channel lost", function() channel = 0 end, function() channel = 7 end)
            same("Share on", function() WS.Set("share", true) end, function() WS.Set("share", false) end)
            same("the collector on", function() WS.Set("collector", true) end, function() WS.Set("collector", false) end)
            same("the public sharing off", function() sync.public = false end, function() sync.public = true end)
            -- the collector's codes: six more on every piece, then cut to the two smallest when it is off again -
            -- the pieces are fit for the net as before: nothing for the net
            WS.Set("collector", true)
            advance(3)
            local b8, r8, i8 = diag.builds, diag.revisions, diag.invalid
            for i = 1, #detour - 1 do
                local p, q = detour[i], detour[i + 1]
                for c = 3, 8 do R.Put(Z, key(p[1], p[2], q[1] - p[1], q[2] - p[2]), 1000 + c, 100, true, today, true) end
            end
            assert(#R.Read(Z, key(20, 10, 0, 1)).ids == 8, "test setup: eight codes on a piece")
            WS.Set("collector", false)
            advance(3)
            assert(#R.Read(Z, key(20, 10, 0, 1)).ids == 2, "test setup: cut to two codes by the look through the store")
            assert(diag.builds == b8 and diag.revisions == r8 and diag.invalid == i8 and W.Read().state == "net" and W.Way() == way and net.shared == 18,
                ("eight codes and back to two: nothing built (%d), told (%d) or taken back (%d)"):format(diag.builds - b8, diag.revisions - r8, diag.invalid - i8))
            -- a net built right after such a change, before the store is looked through again: with the shared pieces
            -- (the release holds - it is not R.Usable)
            R.Work = function() return 0 end
            channel = 0
            WS.State()
            assert(not R.Usable() and R.Free(), "test setup: the channel lost - the look is to run anew, the release holds")
            ns.PathsChanged(Z, "gone")
            advance(2)
            assert(net.ready and net.shared == 18 and W.Read().state == "net" and W.Way() == way, "a net built meanwhile has the shared pieces: " .. net.shared)
            channel = 7
            R.Work = keep.work
            advance(3)
            assert(R.Usable() and W.Read().state == "net" and W.Way() == way, "test setup: the channel back")
            -- Use turned off in the saved data alone (nobody told the switches' state): gone by the first read as well
            local inv = diag.invalid
            db.waysUseOff = true
            assert(W.Read().state == "line" and diag.invalid == inv + 1, "Use off in the saved data alone: the way is taken back by the first read")
            db.waysUseOff = nil
            advance(3)
            assert(W.Read().state == "net" and W.Way() == way, "test setup: Use on again, the way again after the look")
            -- 2. Use off: gone in the same frame, by whoever reads first
            local invalid = diag.invalid
            WS.Set("use", false)
            assert(W.Read().state == "line" and diag.invalid == invalid + 1, "Use off: the way is taken back by the first read")
            assert(ns.WaysSource(ns.run) == L["Path: straight line"] and ns.WaysArrow(ns.run, W.World(W.Where())) == nil, "the run window and the arrow: the straight line")
            advance(2)
            assert(net.ready and net.shared == 0 and not net.pub.fz and W.Read().state == "line", "Use off: your own net")
            -- 3. Use on: not before the store is looked through; then one new build
            R.Work = function() return 0 end
            WS.Set("use", true)
            advance(2)
            assert(not R.Free(), "test setup: no release before the look is done")
            ns.PathsChanged(Z, "gone") -- (a new net meanwhile: without the shared pieces)
            advance(2)
            assert(net.ready and net.shared == 0 and W.Read().state == "line", "Use on, the store not looked through yet: no shared piece in a net")
            local builds, revisions = diag.builds, diag.revisions
            R.Work = keep.work
            advance(3)
            assert(R.Free() and net.shared == 18 and W.Read().state == "net" and W.Way() == way, "after the look: the way across the gap again")
            assert(diag.builds == builds + 1 and diag.revisions == revisions + 1, ("one new build: %d"):format(diag.builds - builds))
            -- off and on again between two frames: the release is gone, also when nothing read in between
            WS.Set("use", false)
            WS.Set("use", true)
            assert(not R.Free(), "off and on: no release")
            assert(W.Read().state == "line", "off and on at once: the way is taken back")
            advance(3)
            assert(W.Read().state == "net" and W.Way() == way, "and given again after the look")
            -- 4. Sync off and on: the same
            invalid = diag.invalid
            sync.enabled = false
            assert(W.Read().state == "line" and diag.invalid == invalid + 1, "Sync off: the way is taken back by the first read")
            advance(2)
            assert(net.ready and net.shared == 0 and W.Read().state == "line", "Sync off: your own net")
            R.Work = function() return 0 end
            sync.enabled = true
            advance(2)
            ns.PathsChanged(Z, "gone")
            advance(2)
            assert(not R.Free() and net.shared == 0 and W.Read().state == "line", "Sync on, the store not looked through yet: none")
            R.Work = keep.work
            advance(3)
            assert(net.shared == 18 and W.Read().state == "net" and W.Way() == way, "Sync on, after the look: the way again")
            -- 5. other saved data's store: at once
            local store = db.waysForeign
            db.waysForeign = { [Z] = store[Z] }
            assert(W.Read().state == "line", "another store table: the way is taken back")
            db.waysForeign = store
            advance(3)
            ns.StopRun(true)
            W.Run({ W.Node(40, 10) }, 2)
            assert(W.Read().state == "net" and W.Way() == way, "test setup: the way again")
        end)
        -- the days: 90 days old is in the net, 91 days old never - also before the look through the store has come to it
        run(e, function(W)
            chain(detour, { day = today - 90 })
            W.At(10, 10)
            W.Run({ W.Node(40, 10) }, 2)
            local nav, net = state()
            assert(W.Read().state == "net" and net.shared == 18, "90 days old: in the net")
            local way = W.Way()
            -- the next day, the look through the store held back: the first tick builds anew, without them
            R.Work = function() return 0 end
            today = today + 1
            local invalid = diag.invalid
            advance(0.5)
            assert(diag.invalid == invalid + 1 and W.Read().state == "line", "91 days old: taken back at the first tick of the day")
            advance(2)
            assert(net.ready and net.shared == 0 and R.Count() == 18, "91 days old and still stored: in no net")
            local _, c = readAll()
            assert(c == 0, "R.Copy gives none of them")
            R.Work = keep.work
            advance(3)
            assert(R.Count() == 0 and W.Read().state == "line", "the look through the store took them out")
            assert(diag.invalid == invalid + 1, ("a net of today never had them: the look taking out 18 old pieces builds nothing anew: %d"):format(diag.invalid - invalid - 1))
            -- an expired piece goes out of a net in use in the very frame the look takes it
            today = today - 1
            fresh()
            chain(detour, { day = today - 90 })
            for x = 50, 60 do put(x, 50, 1, 0) end
            ns.StopRun(true)
            W.Run({ W.Node(40, 10) }, 2)
            nav, net = state()
            assert(W.Read().state == "net" and net.shared == 29, "test setup: the way again")
            -- (the day turns between two ticks: the receiver's look comes first here)
            today = today + 1
            invalid = diag.invalid
            settle()
            assert(R.Count() == 11 and diag.invalid > invalid, "the look took the 18 out and said so")
            assert(W.Read().state == "line", "expired: the way is taken back in the same frame")
            advance(2)
            assert(net.ready and net.shared == 11 and W.Read().state == "line", "the net without them, the others stay")
        end)

    elseif part == "changes" then
        -- (F3 §8, Nachtrag 1 N2) whose edge it is changes at once; your own new pieces are counted as before
        local e = {}
        WAYS.Ride(e, line(10, 20, 10))
        WAYS.Ride(e, line(30, 40, 10))
        local detour = join(column(20, 10, 14), line(20, 30, 14), column(30, 14, 10))
        run(e, function(W)
            chain(detour)
            W.At(10, 10)
            W.Run({ W.Node(40, 10) }, 2)
            local nav, net = state()
            assert(W.Read().state == "net" and net.shared == 18, "test setup: the way across the gap")
            local way = W.Way()
            local zone = db.paths.zones[Z]
            local function mine(k, v)
                if v and W.e[k] == nil then zone.n = zone.n + 1 elseif not v and W.e[k] ~= nil then zone.n = zone.n - 1 end
                W.e[k] = v
            end
            -- 1. a new piece of your own somewhere else: counted, the net in use stays (50 of them for a new build)
            local builds, invalid, fresh0 = diag.builds, diag.invalid, net.fresh
            for i = 1, 10 do
                local k = key(60 + i, 80, 1, 0)
                mine(k, WAYS.Pack(1, 100, 0, 0, 300))
                ns.PathsChanged(Z, "new", k)
            end
            assert(net.fresh == fresh0 + 10 and diag.builds == builds and diag.invalid == invalid and W.Read().state == "net" and W.Way() == way, "ten new pieces of yours: counted, nothing else")
            -- also where a shared piece with one code lies
            put(70, 90, 1, 0, { codes = 1 })
            mine(key(70, 90, 1, 0), WAYS.Pack(1, 100, 0, 0, 300))
            ns.PathsChanged(Z, "new", key(70, 90, 1, 0))
            assert(net.fresh == fresh0 + 11 and diag.invalid == invalid, "your piece where a shared one has one code: counted as any")
            -- 2. your new piece with the key of a shared piece in the net: yours at once
            local k1 = key(20, 10, 0, 1)
            mine(k1, WAYS.Pack(1, 150, 0, 0, 300))
            ns.PathsChanged(Z, "new", k1)
            assert(diag.invalid == invalid + 1, "the same key: nothing found before counts")
            assert(W.Read().state == "line" and ns.WaysArrow(ns.run, W.World(W.Where())) == nil, "taken back in the same frame")
            advance(2)
            local set = inUse()
            assert(W.Read().state == "net" and net.shared == 17 and net.covered == 1, ("the net anew: 17 shared pieces, one yours: %d, %d"):format(net.shared, net.covered))
            assert(edge(set, 20, 10, 20, 11) == ("%.2f %d"):format(37.5, OBS) and edge(set, 20, 11, 20, 10) == ("%.2f %d"):format(37.5, REV), "the edge is yours, at your cost: " .. edge(set, 20, 10, 20, 11))
            -- 3. your new piece against a shared piece in the net: your way back takes its place at once
            local k2 = key(20, 12, 0, -1) -- (against the shared 20,11 -> 20,12)
            invalid = diag.invalid
            mine(k2, WAYS.Pack(1, 200, 0, 0, 300))
            ns.PathsChanged(Z, "new", k2)
            assert(diag.invalid == invalid + 1 and W.Read().state == "line", "against it: at once as well")
            advance(2)
            set = inUse()
            assert(net.shared == 16 and net.covered == 2 and edge(set, 20, 11, 20, 12) == ("%.2f %d"):format(50, REV) and edge(set, 20, 12, 20, 11) == ("%.2f %d"):format(50, OBS),
                "your piece and its way back: " .. edge(set, 20, 11, 20, 12))
            -- 4. your piece goes: the shared piece's edge again (Paths tells "gone": at once, as before)
            invalid = diag.invalid
            mine(k1, nil)
            ns.PathsChanged(Z, "gone")
            assert(diag.invalid == invalid + 1 and W.Read().state == "line", "your piece gone: at once")
            advance(2)
            set = inUse()
            assert(net.shared == 17 and edge(set, 20, 10, 20, 11) == ("%.2f %d"):format(25, OBS + FOREIGN), "the shared piece's edge again: " .. edge(set, 20, 10, 20, 11))
            -- 5. a shared piece that is new where your way back is (not in the net: yours stands for it): one new build
            -- in the background, your edge stays
            builds, invalid = diag.builds, diag.invalid
            put(11, 10, -1, 0, { cost = 300 })
            assert(diag.builds == builds + 1 and diag.invalid == invalid and W.Read().state == "net", "a shared piece fit for the net: a new build in the background")
            advance(2)
            set = inUse()
            assert(edge(set, 11, 10, 10, 10) == ("%.2f %d"):format(25, REV) and net.covered == 2, "your way back stays yours: " .. edge(set, 11, 10, 10, 10))
            -- 6. /gcr ways clear: at once
            invalid = diag.invalid
            slash("ways clear")
            assert(diag.invalid == invalid + 1 and W.Read().state == "line" and R.Count() == 0, "clear: taken back in the same frame")
            advance(2)
            assert(net.ready and net.shared == 0 and not net.pub.fz and W.Read().state == "line", "your own net")
            -- 7. your own pieces above the limits: no net, whatever is booked - and no build for it
            Core.SetLimits(10, 1000)
            ns.PathsChanged(Z, "gone")
            advance(2)
            assert(net.over == "fields" and not net.ready, "test setup: your own pieces above the limit")
            builds = diag.builds
            chain(detour)
            advance(12) -- (also when the 10 s since the last build for a booked message are over)
            assert(diag.builds == builds and net.over == "fields", "above the limits: a booked message builds nothing")
        end)
        -- (R1 M2, Codex' check of the build) a new piece of yours takes the way back at once only where it takes the
        -- place of a shared piece's edge in the net in use
        local e2 = {}
        WAYS.Ride(e2, line(10, 20, 10))
        WAYS.Ride(e2, line(30, 40, 10))
        run(e2, function(W)
            chain(detour)
            put(80, 80, 1, 0, { day = today - 91 })   -- far off: two codes, 91 days old - stored (the look has not come to it), in no net
            put(90, 90, 1, 0)                           -- far off: fit for the net, left out at the limits (below)
            put(11, 10, -1, 0, { cost = 300 })          -- where your way back is: your edge stands for it
            Core.SetLimits(39, 1000)                    -- (your 22 squares and the detour's 17)
            W.At(10, 10)
            W.Run({ W.Node(40, 10) }, 2)
            local nav, net, req, ctx = state()
            assert(W.Read().state == "net" and net.shared == 18 and net.left == 1 and net.covered == 1, ("test setup: the detour in the net, one piece left out, one covered: %d, %d, %d"):format(net.shared, net.left, net.covered))
            assert(R.Read(Z, key(80, 80, 1, 0)) and #R.Read(Z, key(80, 80, 1, 0)).ids == 2, "test setup: the old piece is stored with two codes")
            local way = W.Way()
            local zone = db.paths.zones[Z]
            local function mine(k)
                zone.n = zone.n + 1
                W.e[k] = WAYS.Pack(1, 100, 0, 0, 300)
                ns.PathsChanged(Z, "new", k)
            end
            -- (whatever the store says of the key: the net in use is what counts)
            R.Fit = function() return true end
            for _, c in ipairs({
                { "a shared piece too old for any net", key(80, 80, 1, 0) },
                { "a shared piece left out at the limits", key(90, 90, 1, 0) },
                { "the piece against one left out", key(91, 90, -1, 0) },
                { "a shared piece your own way back stands for", key(11, 10, -1, 0) },
                { "no shared piece at all", key(70, 60, 1, 0) },
            }) do
                local invalid, fresh0, builds = diag.invalid, net.fresh, diag.builds
                mine(c[2])
                assert(diag.invalid == invalid and net.fresh == fresh0 + 1 and diag.builds == builds, ("your new piece on the key of %s: counted as any (%d taken back, %d builds)"):format(c[1], diag.invalid - invalid, diag.builds - builds))
                assert(W.Read().state == "net" and W.Way() == way, c[1] .. ": the way stays")
            end
            R.Fit = keep.fit
            -- (no limit from here on: all of the detour is in the net again, with your new pieces beside it - and a
            -- shared fall, far off)
            put(50, 50, 1, 0, { fall = true })
            Core.SetLimits()
            ns.PathsChanged(Z, "gone")
            advance(2)
            assert(W.Read().state == "net" and W.Way() == way and net.shared == 19 and net.left == 0, ("test setup: no limit any more: %d shared pieces"):format(net.shared))
            -- the control: where the net in use has the shared piece's edge - at once (the store is not asked)
            R.Fit = function() return false end
            local invalid = diag.invalid
            mine(key(20, 13, 0, 1))
            assert(diag.invalid == invalid + 1 and W.Read().state == "line", "your new piece on a shared edge of the net in use: at once")
            invalid = diag.invalid
            advance(2)
            mine(key(30, 12, 0, 1)) -- (against the shared 30,13 -> 30,12: your way back takes its place)
            assert(diag.invalid == invalid + 1 and W.Read().state == "line", "your new piece against a shared edge of the net in use: at once")
            advance(2)
            -- ... and against a shared fall: it has the one edge, down - your way back would stand exactly there
            assert(edge(inUse(), 50, 50, 51, 50) == ("%.2f %d"):format(25, OBS + FALL + FOREIGN) and edge(inUse(), 51, 50, 50, 50) == "none", "test setup: the shared fall is in the net, one way")
            invalid = diag.invalid
            mine(key(51, 50, -1, 0))
            assert(diag.invalid == invalid + 1 and W.Read().state == "line", "your new piece against a shared fall of the net in use: at once")
            R.Fit = keep.fit
            advance(2)
            assert(edge(inUse(), 50, 50, 51, 50) == ("%.2f %d"):format(25, REV) and edge(inUse(), 51, 50, 50, 50) == ("%.2f %d"):format(25, OBS), "the fall's place is your way back now: " .. edge(inUse(), 50, 50, 51, 50))
            assert(W.Read().state == "net" and net.shared == 16, "test setup: the net again, three edges yours now")
            way = W.Way()
            -- a build going on that has taken a shared piece the net in use does not have: the build begins again,
            -- the net in use and the way stay
            advance(12) -- (the last build for a booked piece began less than 10 s ago: the next one would wait)
            W.Clock("build")
            local builds = diag.builds
            put(95, 95, 1, 0)
            assert(diag.builds == builds + 1 and net.building and net.ready, "test setup: a booked piece, its build in the background")
            local guard = 0
            while net.building and not ctx.job.fchosen and guard < 2000 do
                advance(0.05)
                guard = guard + 1
            end
            assert(net.building and ctx.job.fchosen and Core.BuildTakes(ctx, key(95, 95, 1, 0)) == true, "test setup: the build has made its choice and taken the piece")
            local stale
            stale, builds, invalid = diag.stale, diag.builds, diag.invalid
            mine(key(95, 95, 1, 0))
            assert(diag.stale == stale + 1 and diag.builds == builds + 1 and diag.invalid == invalid and net.building, "your new piece on a shared piece the build has taken: the build begins again")
            assert(W.Read().state == "net" and W.Way() == way, "the net in use and the way stay")
            -- your piece somewhere else while a build goes on: nothing begins again
            guard = 0
            while net.building and ctx.job.phase == 1 and guard < 2000 do
                advance(0.05)
                guard = guard + 1
            end
            assert(net.building and ctx.job.phase > 1, "test setup: the build is past its copy of your pieces")
            stale, builds = diag.stale, diag.builds
            mine(key(75, 60, 1, 0))
            assert(diag.stale == stale and diag.builds == builds, "your piece elsewhere: the build goes on")
            -- (R2-M2) before the build has made its choice: your piece's key is remembered and the build is asked when
            -- it is done. It has taken the shared piece there: its net is not used, one more build - the control.
            W.Clock("fast")
            advance(12) -- (the build goes to its end, and 10 s pass)
            W.Clock("search")
            builds = diag.builds
            put(97, 97, 1, 0)
            assert(diag.builds == builds + 1 and net.building and net.ready, "test setup: a booked piece, its build in the background")
            workUntil(function() return not net.building or ctx.job.phase >= Core.BUILD_FOREIGN end)
            assert(net.building and not ctx.job.fchosen and ctx.job.phase >= Core.BUILD_FOREIGN and Core.BuildTakes(ctx, key(97, 97, 1, 0)) == nil,
                ("test setup: a build reading the shared pieces, its choice not made yet (phase %d)"):format(ctx.job.phase))
            stale, builds, invalid = diag.stale, diag.builds, diag.invalid
            way = W.Way()
            mine(key(76, 60, 1, 0)) -- (a piece of yours where nothing is shared: remembered too - the build is asked for every key)
            mine(key(98, 97, -1, 0)) -- (against the booked piece 97,97 -> 98,97: the net in use has no edge there)
            assert(diag.stale == stale and diag.builds == builds and diag.invalid == invalid and net.nMarks == 2 and net.building, "the choice not made yet: the keys are remembered, the build goes on")
            workUntil(function() return not net.building or ctx.job.fchosen end)
            assert(net.building and Core.BuildTakes(ctx, key(98, 97, -1, 0)) == true, "test setup: the build has made its choice and taken the shared piece")
            assert(diag.stale == stale and diag.builds == builds, "still going on: it is asked when it is done")
            W.Clock("fast")
            advance(2)
            assert(diag.stale == stale + 1 and diag.builds == builds + 1 and diag.invalid == invalid, ("the build that took the piece is not used, one more build: %d not used, %d builds, %d taken back"):format(diag.stale - stale, diag.builds - builds, diag.invalid - invalid))
            assert(not net.building and net.nMarks == 0 and W.Read().state == "net" and W.Way() == way, "the net in use and the way stayed all the time")
            local set = inUse()
            assert(net.ready and edge(set, 97, 97, 98, 97) == ("%.2f %d"):format(25, REV) and edge(set, 98, 97, 97, 97) == ("%.2f %d"):format(25, OBS) and edge(set, 95, 95, 96, 95) == ("%.2f %d"):format(25, OBS),
                "the net at the end: the edges are yours: " .. edge(set, 97, 97, 98, 97))
        end)
        -- (R2-M2) Codex' probe: 22 squares of yours and the detour's 17 fill the 39; a piece far off is left out at the
        -- limit. Another far booking begins a build; before its choice a piece of yours comes on the key of the piece
        -- left out: nothing begins again - the build leaves that piece out again
        local e3 = {}
        WAYS.Ride(e3, line(10, 20, 10))
        WAYS.Ride(e3, line(30, 40, 10))
        run(e3, function(W)
            chain(detour)
            put(90, 90, 1, 0)
            Core.SetLimits(39, 1000)
            W.At(10, 10)
            W.Run({ W.Node(40, 10) }, 2)
            local nav, net, req, ctx = state()
            assert(W.Read().state == "net" and net.shared == 18 and net.left == 1, ("test setup: the detour in the net, the far piece left out: %d, %d"):format(net.shared, net.left))
            local way = W.Way()
            advance(12)
            W.Clock("search")
            local builds = diag.builds
            put(95, 95, 1, 0)
            assert(diag.builds == builds + 1 and net.building and net.ready, "test setup: another far booking, its build in the background")
            workUntil(function() return not net.building or ctx.job.phase >= Core.BUILD_FOREIGN end)
            assert(net.building and not ctx.job.fchosen and ctx.job.phase >= Core.BUILD_FOREIGN and R.Fit(Z, key(90, 90, 1, 0)), "test setup: the build reads the shared pieces, its choice not made; the far piece is fit for the net as such")
            local stale, invalid = diag.stale, diag.invalid
            builds = diag.builds
            db.paths.zones[Z].n = db.paths.zones[Z].n + 1
            W.e[key(90, 90, 1, 0)] = WAYS.Pack(1, 100, 0, 0, 300)
            ns.PathsChanged(Z, "new", key(90, 90, 1, 0))
            assert(net.nMarks == 1 and diag.builds == builds and diag.stale == stale, "the key is remembered, nothing begins again")
            workUntil(function() return not net.building or ctx.job.fchosen end)
            assert(net.building and Core.BuildTakes(ctx, key(90, 90, 1, 0)) == false, "test setup: the build has made its choice - the far piece is left out")
            W.Clock("fast")
            advance(3)
            assert(diag.builds == builds and diag.stale == stale and diag.invalid == invalid, ("no build more: %d builds, %d not used, %d taken back"):format(diag.builds - builds, diag.stale - stale, diag.invalid - invalid))
            assert(not net.building and net.ready and net.shared == 18 and net.left == 2 and W.Read().state == "net" and W.Way() == way, ("the build's net is in use, the way as before: %d shared pieces, %d left out"):format(net.shared, net.left))
            -- many pieces of yours where the build takes no shared piece: still no build more (it would never get
            -- done). (Your piece 90,90 has two squares more: the limit 41 keeps the detour in the net.)
            Core.SetLimits(41, 1000)
            advance(12)
            W.Clock("search")
            builds, stale = diag.builds, diag.stale
            put(96, 96, 1, 0)
            workUntil(function() return not net.building or ctx.job.phase >= Core.BUILD_FOREIGN end)
            assert(net.building and not ctx.job.fchosen, "test setup: one more build, its choice not made")
            builds = diag.builds
            for i = 1, 10 do
                local k = key(10 + i, 10, -1, 0) -- (your line the other way: no square more)
                W.e[k] = WAYS.Pack(1, 100, 0, 0, 300)
                ns.PathsChanged(Z, "new", k)
            end
            assert(net.nMarks == 10 and diag.builds == builds, "ten keys remembered: " .. net.nMarks)
            W.Clock("fast")
            advance(3)
            assert(net.shared == 18 and net.left == 2 and net.covered == 1, ("the build's net: the detour, two far pieces left out, the third is yours: %d, %d, %d"):format(net.shared, net.left, net.covered))
            assert(diag.builds == builds and diag.stale == stale and not net.building and W.Read().state == "net" and W.Way() == way,
                ("ten pieces of yours during the build, none where it took a shared piece: no build more (%d builds, %d not used, building %s, %s, the way %s)"):format(diag.builds - builds, diag.stale - stale, tostring(net.building), tostring(W.Read().state), tostring(W.Way() == way)))
        end)

    elseif part == "route" then
        -- (the order: "Route") a way fit for the net across a gap of your own net is used by the line and the arrow;
        -- without it, and locked again, the straight line
        local e = {}
        WAYS.Ride(e, line(10, 20, 10))
        WAYS.Ride(e, line(30, 40, 10))
        local detour = join(column(20, 10, 14), line(20, 30, 14), column(30, 14, 10))
        local asOwn = {}
        for k, v in pairs(e) do asOwn[k] = v end
        WAYS.Ride(asOwn, detour)
        local wantWay, wantYards, wantCost
        run(asOwn, function(W)
            W.At(10, 10)
            W.Run({ W.Node(40, 10) }, 2)
            local way = W.Read()
            assert(way.state == "net", "test setup: the way with the pieces ridden yourself")
            wantWay, wantYards, wantCost = W.Way(), way.yards, way.cost
            assert(wantWay == "263,263 513,263 513,363 763,363 763,263 1013,263", "test setup: around the gap: " .. wantWay)
        end)
        run(e, function(W)
            W.At(10, 10)
            local target = W.Node(40, 10)
            local run1 = W.Run({ target }, 2)
            local nav, net = state()
            assert(W.Read().state == "line" and ns.WaysSource(run1) == L["Path: straight line"], "without shared pieces: the straight line")
            assert(ns.WaysArrow(run1, W.World(W.Where())) == nil, "the arrow turns to the node")
            -- the shared way: the line and the arrow follow it
            chain(detour)
            advance(2)
            local way = W.Read()
            assert(way.state == "net" and way.source == "net" and W.Way() == wantWay, "with the shared way: around the gap: " .. W.Way())
            assert(Near(way.yards, wantYards) and Near(way.cost, wantCost) and way.guessed == 0, "as long and as dear as the same pieces ridden yourself")
            assert(W.NavWay() == wantWay, "the navigation's way too")
            assert(ns.WaysSource(run1) == L["Path: ridden ways"], "the run window's line: " .. tostring(ns.WaysSource(run1)))
            assert(run1.target == target, "the run rides to the same node")
            -- the arrow: 30 yd ahead along the way - at the corner into the shared way it turns south, not to the node
            W.At(20, 10, -10, 0)
            advance(0.3)
            local ax, ay = ns.WaysArrow(run1, W.World(W.Where()))
            local zx, zy = W.World(512.5, 282.5)
            assert(ax and math.abs(ax - zx) < 0.5 and math.abs(ay - zy) < 0.5, ("the arrow 10 yd before the corner points 20 yd down the shared way: %s, %s"):format(tostring(ax and ax - (zx - 512.5)), tostring(ay)))
            -- riding it: followed to its end, nothing asked anew
            local requests = diag.requests
            for _, sq in ipairs(detour) do
                W.At(sq[1], sq[2])
                advance(0.3)
                assert(W.Read().state == "net", ("on the shared way at %d,%d"):format(sq[1], sq[2]))
            end
            assert(diag.requests == requests, "riding the shared way: no new request: " .. diag.requests - requests)
            -- locked again: the straight line at once, and afterwards
            W.At(10, 10)
            advance(1)
            assert(W.Read().state == "net", "test setup: the way from the start again")
            WS.Set("use", false)
            assert(W.Read().state == "line" and ns.WaysArrow(run1, W.World(W.Where())) == nil, "Use off: the straight line and the arrow to the node")
            advance(2)
            assert(W.Read().state == "line" and ns.WaysSource(run1) == L["Path: straight line"], "and it stays so")
        end)
        -- a dear shared way beside a way of your own: the cheaper one is taken
        local u = {}
        WAYS.Ride(u, join(line(10, 16, 10), column(16, 10, 20), line(16, 10, 20))) -- 22 pieces: 550 yd
        run(u, function(W)
            for y = 10, 19 do put(10, y, 0, 1, { cost = 300 }) end -- straight down from the start to the node: 250 yd at 3.0
            W.At(10, 10)
            W.Run({ W.Node(10, 20) }, 2)
            assert(W.Read().state == "net" and W.Way() == "263,263 413,263 413,513 263,513" and Near(W.Read().cost, 550), "250 yd at 3.0 against your 550 yd: your way: " .. W.Way())
            ns.StopRun(true)
            fresh()
            for y = 10, 19 do put(10, y, 0, 1, { cost = 200 }) end
            W.Run({ W.Node(10, 20) }, 2)
            assert(W.Read().state == "net" and W.Way() == "263,263 263,513" and Near(W.Read().cost, 500), "250 yd at 2.0: the shared way: " .. W.Way())
        end)
        -- a zone you have no piece in: the navigation starts with the shared net alone
        run(nil, function(W)
            db.paths.zones[Z] = nil
            ns.PathsCount()
            assert(ns.PathsZone(Z) == nil, "test setup: no pieces of your own in the zone, no table")
            chain(line(10, 20, 10))
            W.At(10, 10)
            local run1 = W.Run({ W.Node(20, 10) }, 2)
            local nav, net = state()
            assert(net.ready and net.shared == 10 and W.Read().state == "net" and W.Way() == "263,263 513,263", "a net of the shared pieces alone: " .. tostring(W.Way()))
            -- and when the first shared pieces come while the run goes on
            ns.StopRun(true)
            fresh()
            run1 = W.Run({ W.Node(20, 10) }, 2)
            nav, net = state()
            assert(not net.ready and not net.building and W.Read().state == "line", "nothing of yours, nothing shared: no net")
            chain(line(10, 20, 10), { codes = 1 })
            advance(2)
            assert(not net.ready and W.Read().state == "line", "one code: no net")
            local builds = diag.builds
            put(10, 10, 1, 0)
            advance(2)
            assert(net.ready and net.shared == 1 and diag.builds == builds + 1, "the first piece fit for the net: the net is built, without 50 pieces of your own")
            chain(line(10, 20, 10))
            advance(12) -- ((R1) the build for the pieces booked after the first begins 10 s after it)
            assert(net.shared == 10 and W.Read().state == "net" and W.Way() == "263,263 513,263", "and the way: " .. tostring(W.Way()))
        end)

    elseif part == "off" then
        -- (F3 §2a "Aus = heute") Use off, or nothing fit for the net: S1 is what it was - the same net, the same way,
        -- the same work, nothing asked of the receiver but once at a build
        local function ride(W, setup)
            setup()
            local out = {}
            local nets, fits, copies = 0, 0, 0
            R.Net = function(...) nets = nets + 1 return keep.net(...) end
            R.Fit = function(...) fits = fits + 1 return keep.fit(...) end
            R.Copy = function(...) copies = copies + 1 return keep.copy(...) end
            local builds0, requests0, invalid0, revisions0 = diag.builds, diag.requests, diag.invalid, diag.revisions
            -- (the fast clock: a build and a search are done within a frame - how many frames the mock makes of a
            -- third of a second depends on its other timers, the work must not)
            W.Clock("fast")
            W.At(10, 10)
            local A = W.Node(10, 20)
            local run1 = W.Run({ A }, 2)
            local path = join(line(10, 20, 10), column(20, 10, 20), line(20, 12, 20)) -- (it ends before the node: the run goes on)
            for i, sq in ipairs(path) do
                W.At(sq[1], sq[2], i % 7 == 3 and 9 or 0, i % 5 == 2 and -8 or 0)
                if i == 12 then
                    -- (new pieces of yours on the way: counted towards the next build)
                    for j = 1, 50 do
                        local k = key(60 + j, 60, 1, 0)
                        W.e[k] = WAYS.Pack(1, 100, 0, 0, 300)
                        ns.PathsChanged(Z, "new", k)
                    end
                end
                advance(0.3)
                local way = W.Read()
                local ax, ay = ns.WaysArrow(run1, W.World(W.Where()))
                out[#out + 1] = ("%d %s %s %.3f %.3f %d %s %s %s"):format(i, way.state, W.Way(), way.yards, way.cost, way.percent,
                    tostring(ns.WaysSource(run1)), ax and ("%.2f,%.2f"):format(ax, ay) or "node", tostring(run1.target == A))
            end
            for j = 1, 50 do W.e[key(60 + j, 60, 1, 0)] = nil end
            local nav, net, _, ctx = state()
            assert(nav and ns.run == run1 and ctx and ctx.active ~= 0, "test setup: the run goes on, a net is in use")
            out[#out + 1] = text(ctx.sets[ctx.active])
            -- (the operations S1 counts depend on how many frames the mock makes of the ride - its other timers set
            -- that; they are compared frame for frame by tools/ways_shared_sim.lua, which makes its own frames)
            out[#out + 1] = ("builds %d requests %d invalid %d revisions %d"):format(diag.builds - builds0, diag.requests - requests0, diag.invalid - invalid0, diag.revisions - revisions0)
            local shared, fz = net.shared, net.pub.fz
            ns.StopRun(true)
            R.Net, R.Fit, R.Copy = keep.net, keep.fit, keep.copy
            return table.concat(out, "\n"), { nets = nets, fits = fits, copies = copies, builds = diag.builds - builds0, shared = shared, fz = fz }
        end
        local function full()
            for y = 11, 19 do put(10, y, 0, 1) end          -- a short cut through the U
            for x = 30, 90 do put(x, 30, 1, 0) end
            put(10, 10, 1, 0, { cost = 300 })               -- on your own pieces
            put(20, 12, 0, -1, { cost = 300 })
        end
        -- the first line in which two rides differ
        local function differ(a, b)
            local la, lb = {}, {}
            for l in (a .. "\n"):gmatch("(.-)\n") do la[#la + 1] = l end
            for l in (b .. "\n"):gmatch("(.-)\n") do lb[#lb + 1] = l end
            for i = 1, math.max(#la, #lb) do
                if la[i] ~= lb[i] then return ("line %d: %s -- with nothing stored: %s"):format(i, tostring(la[i]):sub(1, 200), tostring(lb[i]):sub(1, 200)) end
            end
            return "no line"
        end
        local base, used
        run(WAYS.U(), function(W)
            base, used = ride(W, function() end)
            assert(used.shared == 0 and not used.fz and used.fits == 0 and used.copies == 0, "test setup: the ride with nothing stored")
            assert(base:find("net 263,263 513,263", 1, true) and used.builds == 2, "test setup: the ride follows your U, a second net is built on the way: " .. used.builds)
        end)
        run(WAYS.U(), function(W)
            local again = ride(W, function() end)
            assert(again == base, "test setup: the same ride twice is the same: " .. differ(again, base))
        end)
        for _, c in ipairs({
            { "Use off, the store full", function() full() WS.Set("use", false) end },
            { "Sync off, the store full", function() full() sync.enabled = false end },
            { "Use off, the collector on, the store full", function() db.waysCollector = true WS.State() settle() full() WS.Set("use", false) end },
            { "Use on, only pieces with one code", function() for y = 11, 19 do put(10, y, 0, 1, { codes = 1 }) end end, true },
        }) do
            run(WAYS.U(), function(W)
                local got, n = ride(W, c[2])
                if not c[3] then
                    assert(got == base, c[1] .. ": the ride is not what it is with nothing stored: " .. differ(got, base))
                    assert(n.fits == 0 and n.copies == 0 and n.nets == n.builds and not n.fz, ("%s: the receiver is asked once a build and nothing else: %d Net for %d builds, %d Fit, %d Copy"):format(c[1], n.nets, n.builds, n.fits, n.copies))
                else
                    -- (the store is read at a build; everything shown and counted is the same)
                    assert(got == base, c[1] .. ": the ride is not what it is with nothing stored: " .. differ(got, base))
                    -- ((R1 M2) your new pieces are looked up in the net in use, not in the store: nothing is asked)
                    assert(n.shared == 0 and n.fits == 0 and n.copies == n.builds, ("%s: nothing in the net; the reader is asked once a build (the list of the pieces fit for the net is empty): %d, %d asked"):format(c[1], n.copies, n.fits))
                end
            end)
        end
        -- the counter-proof: with Use on the same store changes the ride
        run(WAYS.U(), function(W)
            local got, n = ride(W, full)
            assert(got ~= base and n.shared > 0 and n.copies > 0, "Use on: the short cut is taken")
        end)

    elseif part == "status" then
        -- (the order: "Diagnose", F3 §8 "some shared ways left out") the run window's hint and /gcr ways - pieces, not edges
        local e = {}
        WAYS.Ride(e, line(10, 20, 10))
        run(e, function(W)
            local hint = GathercraftPanel.sharedText
            assert(hint and hint.__text == L["Some shared ways left out."], "the run window has the hint's line")
            assert(L["Some shared ways left out."] ~= nil and L["Shared pieces in the network: %d (left out: %d, covered by your own: %d)."] ~= nil, "the two texts")
            -- (R1) the way's line names no owner: the way may lead over ways others rode
            assert(ns.Locales.deDE["Path: ridden ways"] == "Weg: gerittene Wege" and ns.Locales.deDE["Path: ridden ways (%d%% guessed)"] == "Weg: gerittene Wege (%d%% geraten)",
                "the German line of the way: " .. tostring(ns.Locales.deDE["Path: ridden ways"]))
            for _, lang in ipairs({ "deDE", "esES", "frFR", "itIT", "koKR", "ptBR", "ruRU", "zhCN", "zhTW" }) do
                assert(ns.Locales[lang]["Path: ridden ways"] and ns.Locales[lang]["Path: ridden ways (%d%% guessed)"] and not ns.Locales[lang]["Path: your ridden ways"], lang .. ": the way's line under its new key")
            end
            local function says(a, b, c)
                for i = #printed, 1, -1 do printed[i] = nil end
                slash("ways")
                local want = (L["Shared pieces in the network: %d (left out: %d, covered by your own: %d)."]):format(a, b, c)
                for _, t in ipairs(printed) do
                    if t == want then return true end
                end
                return false, table.concat(printed, " | ")
            end
            assert(says(0, 0, 0), "/gcr ways without a run: 0, 0, 0")
            for x = 20, 29 do put(x, 10, 1, 0) end       -- ten on from your ride's end
            put(10, 10, 1, 0, { cost = 300 })            -- two your own pieces stand for
            put(12, 10, -1, 0)
            put(50, 50, 1, 0, { codes = 1 })             -- one code: counts nowhere
            W.At(10, 10)
            local run1 = W.Run({ W.Node(20, 10) }, 2)
            local nav, net = state()
            assert(net.shared == 10 and net.left == 0 and net.covered == 2 and not hint:IsShown(), "no limit in the way: ten in the net, two covered, no hint")
            local shownLine = GathercraftPanel.sourceText:GetText()
            assert(shownLine == L["Path: ridden ways"] and not shownLine:lower():find("your", 1, true) and not shownLine:lower():find("deine", 1, true), "the way's line: " .. tostring(shownLine))
            assert(says(10, 0, 2), "/gcr ways: 10, 0, 2")
            -- at the limit: the hint under the way's line, the numbers in /gcr ways
            Core.SetLimits(14, 1000) -- (your ride has 11 squares)
            ns.PathsChanged(Z, "gone")
            advance(2)
            assert(net.shared == 3 and net.left == 7 and net.covered == 2, ("14 squares: three in, seven left out, two covered: %d, %d, %d"):format(net.shared, net.left, net.covered))
            assert(GathercraftPanel.sourceText:IsShown() and hint:IsShown(), "the hint is shown with the way's line")
            assert(says(3, 7, 2), "/gcr ways: 3, 7, 2")
            -- (where it stands: the mock keeps no points - UI.lua's own lines)
            local ui = assert(io.open(env.root .. "/UI.lua", "rb")):read("*a")
            assert(ui:find('sourceText:SetPoint("BOTTOMLEFT", 10, 30)', 1, true) and ui:find('sharedText:SetPoint("BOTTOMLEFT", 10, 41)', 1, true)
                and ui:find('sharedText:SetWordWrap(false)', 1, true), "one line (11 px) above the way's line, one line high")
            -- the slim line and the hidden window: no hint
            db.panelCompact = true
            ns.PanelLayout()
            assert(not hint:IsShown(), "the slim line: no hint")
            db.panelCompact = nil
            ns.PanelLayout()
            assert(hint:IsShown(), "the whole window: the hint again")
            -- Use off: the hint goes with the net it was about
            WS.Set("use", false)
            W.Read()
            assert(not hint:IsShown(), "Use off: the hint is gone at once")
            advance(2)
            assert(says(0, 0, 0) and not hint:IsShown(), "your own net: 0, 0, 0")
            WS.Set("use", true)
            advance(3)
            assert(hint:IsShown() and says(3, 7, 2), "Use on, after the look: the hint again")
            -- no limit any more: the hint goes
            Core.SetLimits()
            ns.PathsChanged(Z, "gone")
            advance(2)
            assert(net.shared == 10 and net.left == 0 and not hint:IsShown(), "no limit: no hint")
            Core.SetLimits(14, 1000)
            ns.PathsChanged(Z, "gone")
            advance(2)
            assert(hint:IsShown(), "test setup: the hint again")
            ns.StopRun(true)
            assert(not hint:IsShown() and says(0, 0, 0), "the run stopped: no hint")
        end)
        -- the texts in German, and the hint's width in both languages
        local keepLang = db.language
        local ok, err = pcall(function()
            for _, lang in ipairs({ "enUS", "deDE" }) do
                db.language = lang
                ns.ApplyLanguage()
                local hint = GathercraftPanel.sharedText
                local shown = hint.__text
                assert(shown == ns.L["Some shared ways left out."], lang .. ": the hint is in the language")
                if lang == "deDE" then
                    assert(shown == "Einige geteilte Wege ausgelassen.", "the German hint: " .. tostring(shown))
                    assert(ns.L["Shared pieces in the network: %d (left out: %d, covered by your own: %d)."] == "Geteilte Stücke im Wegenetz: %d (ausgelassen: %d, von eigenen überdeckt: %d).", "the German line of /gcr ways")
                end
                -- (GameFontDisableSmall: about 5.5 px a letter at the most; the line is 320 px wide)
                assert(#shown * 5.5 <= 320, ("%s: the hint fits the run window: %d letters"):format(lang, #shown))
            end
        end)
        db.language = keepLang
        ns.ApplyLanguage()
        if not ok then error(err, 0) end
    elseif part == "stamps" then
        -- (R1 M1, Codex' check of the build) the net in use and the build going on each have their own stamp: a build
        -- begun after midnight never makes the net in use, built yesterday, a net of today
        local e = {}
        WAYS.Ride(e, line(10, 20, 10))
        WAYS.Ride(e, line(30, 40, 10))
        local detour = join(column(20, 10, 14), line(20, 30, 14), column(30, 14, 10))
        for _, first in ipairs({ "the head's tick", "a reader" }) do
            run(e, function(W)
                -- Codex' probe: 18 pieces needed for the way, 90 days old; the way of the net is shown
                chain(detour, { day = today - 90 })
                W.At(10, 10)
                local run1 = W.Run({ W.Node(40, 10) }, 2)
                local nav, net = state()
                assert(W.Read().state == "net" and net.shared == 18 and net.pub.fz and net.pub.day == today, "test setup: the way across the gap, the net stamped with today")
                -- the look through the store is held; the day turns; before the first tick of the day another piece
                -- is booked with two codes (as a message's last step books it)
                R.Work = function() return 0 end
                today = today + 1
                local invalid, builds = diag.invalid, diag.builds
                put(70, 70, 1, 0)
                assert(diag.invalid == invalid and diag.builds == builds + 1 and net.building and net.ready, "test setup: the booking begins a build in the background")
                assert(net.bld.day == today and net.pub.day == today - 1, ("the build has the new day, the net in use keeps its own: %s, %s"):format(tostring(net.bld.day), tostring(net.pub.day)))
                local px, py = W.World(W.Where())
                if first == "the head's tick" then
                    -- the real tick, with a place and an instance that can be read
                    ns.WaysTick(run1, px, py, run1.instance)
                    assert(diag.invalid == invalid + 1, "the first tick of the day takes the net of yesterday back")
                end
                assert(W.Read().state == "line" and ns.WaysArrow(run1, px, py) == nil, first .. ": line and arrow of yesterday's net are gone")
                assert(diag.invalid == invalid + 1 and ns.WaysSource(run1) == L["Path: straight line"], first .. ": taken back once, the run window says the straight line")
                advance(2)
                assert(net.ready and net.shared == 1 and net.pub.day == today and W.Read().state == "line" and R.Count() == 19,
                    ("the net of today: the piece of today in it, none of the 18 that are 91 days old (still stored): %d"):format(net.shared))
            end)
        end
        -- the night turns while the FIRST build goes on (no net in use yet)
        for _, how in ipairs({ "only the work goes on", "a tick comes" }) do
            run(e, function(W)
                chain(detour, { day = today - 90 })
                W.Clock("search") -- (a frame has room for one small step: the build goes over hundreds of frames)
                W.At(10, 10)
                local run1 = W.Run({ W.Node(40, 10) }, 0.3)
                local nav, net, req, ctx = state()
                assert(net.building and not net.ready and net.bld.fz and net.bld.day == today and not net.pub.fz, "test setup: the first build goes on, stamped with today")
                R.Work = function() return 0 end
                today = today + 1
                local stale, builds, invalid = diag.stale, diag.builds, diag.invalid
                if how == "a tick comes" then
                    ns.WaysTick(run1, W.World(W.Where()), nil, run1.instance)
                else
                    -- no tick and no reader: the work frame alone, at times of its own (a frame is one value of the game's clock)
                    local work = select(7, ns.WaysState())
                    local step = work:GetScript("OnUpdate")
                    local keepTime, clock = GetTime, GetTime()
                    GetTime = function() return clock end
                    local ok, err = pcall(function()
                        local guard = 0
                        repeat
                            clock = clock + 1 / 4096
                            step(work, 1 / 4096)
                            guard = guard + 1
                        until diag.stale > stale or not net.building or guard > 12000
                    end)
                    GetTime = keepTime
                    if not ok then error(err, 0) end
                end
                assert(diag.stale == stale + 1 and not net.ready and diag.invalid == invalid, how .. ": the build of yesterday is never used")
                assert(net.building and net.bld.day == today and diag.builds == builds + 1, how .. ": a build of today has begun in its place")
                W.Clock("fast")
                advance(2)
                assert(net.ready and net.shared == 0 and net.pub.day == today and W.Read().state == "line" and R.Count() == 18, how .. ": its net has none of the pieces that are 91 days old")
            end)
        end
        -- a build that ends when Use was turned off and on meanwhile (the release is another one): not used either
        run(e, function(W)
            chain(detour)
            W.At(10, 10)
            W.Run({ W.Node(40, 10) }, 2)
            local nav, net = state()
            assert(net.shared == 18, "test setup: the net with the shared way")
            W.Clock("search")
            ns.StopRun(true)
            local run2 = W.Run({ W.Node(40, 10) }, 0.3)
            nav, net = state()
            assert(net.building and not net.ready and net.bld.fz, "test setup: a first build goes on")
            R.Work = function() return 0 end
            WS.Set("use", false)
            WS.Set("use", true)
            local stale = diag.stale
            ns.WaysTick(run2, W.World(W.Where()), nil, run2.instance)
            assert(diag.stale == stale + 1 and net.building and not net.bld.fz, "the build begun before Use off and on is begun again - without shared pieces, the release is not given yet")
            W.Clock("fast")
            advance(2)
            assert(net.ready and net.shared == 0 and W.Read().state == "line", "its net is your own")
            R.Work = keep.work
            advance(3)
            assert(net.shared == 18 and W.Read().state == "net", "after the look through the store: the shared way again")
        end)

    elseif part == "spacing" then
        -- (R1, Claude's decision on Nr. 1) builds asked for by booked messages begin 10 s apart at the least
        local e = {}
        WAYS.Ride(e, line(10, 20, 10))
        WAYS.Ride(e, line(30, 40, 10))
        local detour = join(column(20, 10, 14), line(20, 30, 14), column(30, 14, 10))
        assert(select(7, ns.WaysLimits()) == 10, "the least time between two such builds is 10 s")
        run(e, function(W)
            W.At(10, 10)
            local run1 = W.Run({ W.Node(40, 10) }, 2)
            local nav, net = state()
            assert(W.Read().state == "line" and net.ready and net.sAt == nil, "test setup: a gap in your net, no build for a booked message yet")
            -- 1. the first way fit for the net: its build at once; what is booked after it waits - and is read by that
            -- build all the same (it reads the store as it is)
            local builds = diag.builds
            chain(detour)
            assert(diag.builds == builds + 1 and net.building and net.pending, "the first booked piece: a build at once; the others wait")
            advance(2)
            assert(net.shared == 18 and W.Read().state == "net", "the first build has all that was booked when it read")
            assert(diag.builds == builds + 1 and net.pending, "what waits: no build yet")
            advance(7.5)
            assert(diag.builds == builds + 1 and net.pending, "9.5 s after the first build began: still none")
            advance(1)
            assert(diag.builds == builds + 2 and not net.pending, "10 s after it: the one build for all that waited")
            advance(12)
            assert(diag.builds == builds + 2, "and no more")
            -- 2. 30 s of bookings a second apart: builds 10 s apart, with what is booked by then; the last state arrives
            local starts, shared, clock, last, was = {}, {}, 0, diag.builds, net.building
            for s = 1, 30 do
                put(100 + s, 100, 1, 0)
                for _ = 1, 10 do
                    if diag.builds ~= last then
                        last = diag.builds
                        starts[#starts + 1] = clock
                    end
                    if was and not net.building then shared[#shared + 1] = net.shared end
                    was = net.building
                    advance(0.1)
                    clock = clock + 0.1
                end
            end
            for _ = 1, 150 do
                if diag.builds ~= last then
                    last = diag.builds
                    starts[#starts + 1] = clock
                end
                if was and not net.building then shared[#shared + 1] = net.shared end
                was = net.building
                advance(0.1)
                clock = clock + 0.1
            end
            local said = ("builds began at %s s, their nets had %s shared pieces"):format(table.concat(starts, ", "), table.concat(shared, ", "))
            assert(#starts == 4 and #shared == 4, "four builds for 30 bookings: " .. said)
            assert(starts[1] < 0.15, "the first at once: " .. said)
            for i = 2, 4 do
                assert(starts[i] - starts[i - 1] >= 10 - 0.001 and starts[i] - starts[i - 1] < 10.3, "10 s apart: " .. said)
            end
            assert(starts[4] < 30.4, "no wait begins anew with a booking: the last build begins 30 s after the first: " .. said)
            assert(shared[1] >= 19 and shared[2] >= 18 + 10 and shared[2] > shared[1] and shared[3] >= 18 + 20 and shared[3] > shared[2] and shared[4] == 48,
                "the states in between arrive, and the last one: " .. said)
            assert(not net.pending and net.shared == 48, "nothing waits at the end")
            -- 3. what is at once stays at once, whatever was built a moment ago
            put(139, 100, 1, 0)
            advance(2)
            put(140, 100, 1, 0)
            assert(net.pending and net.shared == 49, "test setup: a booking waits (the last build began less than 10 s ago)")
            local invalid = diag.invalid
            WS.Set("use", false)
            assert(W.Read().state == "line" and diag.invalid == invalid + 1, "Use off: at once")
            -- the release is not a booking: its build does not wait
            builds = diag.builds
            WS.Set("use", true)
            advance(3)
            assert(net.shared == 50 and W.Read().state == "net" and diag.builds >= builds + 1, "Use on: after the look through the store, without 10 s more")
            put(141, 100, 1, 0)
            assert(net.pending, "test setup: a booking waits again")
            invalid = diag.invalid
            slash("ways clear")
            assert(W.Read().state == "line" and diag.invalid == invalid + 1 and not net.pending, "clear: at once, and nothing waits")
        end)
        -- 4. the run's end and another zone drop what waits
        run(e, function(W)
            chain(detour)
            W.At(10, 10)
            local run1 = W.Run({ W.Node(40, 10) }, 2)
            local nav, net = state()
            put(100, 100, 1, 0)
            advance(2)
            put(101, 100, 1, 0)
            assert(net.pending and net.sAt, "test setup: a booking waits for its build")
            ns.StopRun(true)
            assert(not net.pending and net.sAt == nil, "the run stopped: nothing waits")
            local builds = diag.builds
            run1 = W.Run({ W.Node(40, 10) }, 2)
            nav, net = state()
            advance(12)
            assert(diag.builds == builds + 1 and net.shared == 20, ("the new run: its one build, with all that is booked: %d builds"):format(diag.builds - builds))
            put(102, 100, 1, 0)
            advance(2)
            put(103, 100, 1, 0)
            assert(net.pending, "test setup: a booking waits again")
            -- you leave the zone (the node lies on another map now)
            env.player.map = Z + 1
            advance(0.5)
            assert(net.mapID == nil and not net.pending and net.sAt == nil, "another zone: nothing waits")
            builds = diag.builds
            env.player.map = Z
            advance(12)
            assert(net.mapID == Z and diag.builds == builds + 1 and net.shared == 22, ("back in the zone: one build, with all that is booked: %d builds"):format(diag.builds - builds))
        end)

    elseif part == "timeout" then
        -- (Codex' check, Nr. 9) a build gives up after 5 s - each choice of the shared pieces made again has its own 5 s
        run(nil, function(W)
            local e = {}
            WAYS.Ride(e, line(100, 120, 10))
            W.Pieces(e)
            for x = 100, 118, 2 do put(x, 11, 0, 1) end
            Core.SetLimits(1000, 60) -- (the connectors bring the net above the limit once: the choice is made again)
            local _, _, _, _, BUILD_SECONDS = ns.WaysLimits()
            assert(BUILD_SECONDS == 5, "a build gives up after 5 s")
            W.Clock("search") -- (a frame has room for one small step: the build goes over hundreds of frames)
            W.At(100, 10)
            local run1 = W.Run({ W.Node(120, 10) }, 0.3)
            local nav, net, req, ctx = state()
            local job = ctx.job
            assert(net.building and not net.ready and job.tries == 0, "test setup: the first choice is being worked on")
            local work = select(7, ns.WaysState())
            local step = work:GetScript("OnUpdate")
            -- the game's clock is held from here on (no timer runs, only the work frame): t0 is when the build began
            local keepTime, t0 = GetTime, net.t0
            local clock = GetTime()
            GetTime = function() return clock end
            local ok, err = pcall(function()
                local function frame(at)
                    clock = at
                    step(work, 0.001)
                end
                -- the first choice at 4.875 s: still within its 5 s
                frame(t0 + 4.875)
                assert(net.building and net.over == nil and job.tries == 0, "4.875 s: the build goes on")
                -- frames a millionth of a second apart, until the choice is made again
                local at, guard = t0 + 4.875, 0
                repeat
                    at = at + 1 / 1048576
                    frame(at)
                    guard = guard + 1
                until job.tries > 0 or not net.building or guard > 20000
                assert(job.tries == 1 and net.building, ("test setup: the choice was made again once (after %d frames)"):format(guard))
                assert(at - t0 < 5 and net.t0 == at, "the choice made again begins its own 5 s: " .. net.t0 - t0)
                local t1 = net.t0
                -- 0.25 s later - more than 5 s after the build began: it goes on
                frame(t1 + 0.25)
                assert(net.building and net.over == nil and clock - t0 > 5, "5.125 s after the build began, 0.25 s after the new choice: the build goes on")
                -- exactly 5 s after the new choice: still allowed
                frame(t1 + 5)
                assert(clock - t1 == 5 and net.building and net.over == nil and job.tries == 1, "5.0 s after the new choice: the build goes on")
                -- a little more: given up
                local late = diag.late
                frame(t1 + 5 + 1 / 128)
                assert(not net.building and not net.ready and net.over == "time" and diag.late == late + 1, "5.008 s after the new choice: the build is given up")
            end)
            GetTime = keepTime
            if not ok then error(err, 0) end
        end)

    elseif part == "alone" then
        -- (Nr. 3) the build that ends with your own net alone, after four more choices, is counted and said
        run(nil, function(W)
            local e = {}
            for x = 100, 129 do WAYS.Piece(e, x, 10, 0, 1) end        -- 30 bits side by side: 60 edges, 29 connectors
            W.Pieces(e)
            for x = 100, 119 do put(x, 5, 0, 1, { fall = true }) end  -- 20 falls side by side
            for x = 100, 128 do put(x, 10, 1, 0, { fall = true }) end -- 29 falls that join your bits
            Core.SetLimits(1000, 118)
            local alone = diag.alone
            W.At(100, 10)
            local run1 = W.Run({ W.Node(129, 11) }, 3)
            local nav, net, req, ctx = state()
            assert(net.ready and net.shared == 0 and net.left == 49 and ctx.job.tries == 5, ("your own net alone, 49 shared pieces left out: %d in, %d out"):format(net.shared, net.left))
            assert(diag.alone == alone + 1, "counted once: " .. diag.alone - alone)
            assert(GathercraftPanel.sharedText:IsShown(), "the run window says that shared ways were left out")
            assert(ns.WaysPerf():find(("; shared ways: %d booked changes, %d builds begun again or not used, %d times your own net alone at the edges' limit"):format(diag.revisions, diag.stale, diag.alone), 1, true),
                "/gcr perf on says it: " .. ns.WaysPerf():sub(-140))
            assert(W.Read().state == "net", "your own way is shown")
            -- with room for all of them: none left out, nothing counted
            Core.SetLimits(1000, 147)
            ns.PathsChanged(Z, "gone")
            advance(2)
            assert(net.shared == 49 and net.left == 0 and diag.alone == alone + 1 and not GathercraftPanel.sharedText:IsShown(), "147 edges: all 49 in")
        end)

    elseif part == "paths" then
        -- (Nachtrag 1 N2) Paths tells the key of a piece that is new - a real ride, the real recording
        local P = env.PathsWorld()
        local heard = {}
        local ok, err = pcall(function()
            ns.PathsListen(function(mapID, kind, k) heard[#heard + 1] = { mapID, kind, k } end)
            P.Start(100, 50)
            P.Go(1, 0, 150)
            local news = {}
            for _, h in ipairs(heard) do
                if h[2] == "new" then
                    assert(h[1] == 1412 and type(h[3]) == "number", "a new piece is told with its zone and its key")
                    news[h[3]] = true
                end
            end
            for tx = 100, 104 do
                assert(P.Piece(tx, 50, 1, 0) == 1, "test setup: the piece " .. tx .. " -> " .. tx + 1 .. " was learned")
                assert(news[key(tx, 50, 1, 0)], "the new piece " .. tx .. " -> " .. tx + 1 .. " was told with its key")
            end
            -- ridden again: nothing new, no key
            local n = #heard
            P.Start(100, 50)
            P.Go(1, 0, 150)
            for i = n + 1, #heard do assert(heard[i][2] ~= "new", "a piece ridden again is not told as new") end
        end)
        ns.PathsListen(nil)
        P.Done()
        if not ok then error(err, 0) end
    else
        error("unknown part " .. tostring(part))
    end
end
