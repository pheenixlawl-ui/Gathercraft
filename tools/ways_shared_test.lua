-- Contracts for S4a-4: the shared ways in the route's net (0.2.6; concept "Wege teilen" F3 §6.4, §7, §8, §9, §13;
-- F4 §F, §G; the order of 29.11.2026 and its Nachtrag 1, N1-N4, with Codex' check of the order). Called by the smoke
-- test with the part to run, the mock's helpers and the helpers of the S1 steps (WAYS). The store is filled as a
-- message's step fills it (R.Put: booked as it is written) or by real messages through the handler (the part
-- "booked"); the net is the real one, built by the real build, the navigation the real one of a farm run.
return function(part, env)
    local ns, WAYS = env.ns, env.WAYS
    local advance, slash, fire = env.advance, env.slash, env.fire
    local Core, R, WS, S = assert(ns.WaysCore, "S1 missing"), assert(ns.WaysReceive, "receiver missing"), assert(ns.WaysSync, "W module missing"), assert(ns.WaysSend, "sender missing")
    assert(R.Net and R.Copy and R.Fit and R.Listen and R.Free and R.Usage and WS.Usage, "S4a-4: the receiver's reading side for the net is missing")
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
            local junk = { zone = Z, copy = function(zone, b, keys, vals, c)
                if b ~= 3 then return c, 1 end
                for _, k in ipairs({ key(60, 10, 1, 0), key(61, 10, 1, 0) + 0.5, (10 * GRID + 62) * 9 + 4, key(1023, 10, 1, 0), -9, key(63, 0, 0, -1) }) do
                    c = c + 1
                    keys[c], vals[c] = k, 201
                end
                return c, 7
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
            -- 8. the store read in bites (R.Copy): a part longer than a bite is gone on with at the next call; when the
            -- store was written to in between, the part is read from its start again - at the third time in one go
            fresh()
            for y = 100, 139 do
                for x = 100, 139 do put(x, y, 1, 0, { codes = (x + y) % 3 == 0 and 1 or 2 }) end
            end
            local function sorted(keys, c)
                local t = {}
                for i = 1, c do t[i] = keys[i] end
                table.sort(t)
                return table.concat(t, ",")
            end
            local keys, vals, c = {}, {}, 0
            for b = 0, 255 do c = R.Copy(Z, b, keys, vals, c, {}, math.huge) end
            local want = sorted(keys, c)
            assert(c == 1067, "test setup: the pieces fit for the net: " .. c)
            -- in bites of 2 entries
            local keys2, vals2, c2, cur, calls, stopped = {}, {}, 0, {}, 0, 0
            for b = 0, 255 do
                local done
                repeat
                    local looked
                    c2, looked, done = R.Copy(Z, b, keys2, vals2, c2, cur, 2)
                    calls = calls + 1
                    assert(looked <= 3, "a bite of 2 entries looked at " .. looked)
                    if not done then stopped = stopped + 1 end
                until done
            end
            assert(sorted(keys2, c2) == want and stopped > 300, ("in bites of 2: the same pieces (%d bites stopped inside a part)"):format(stopped))
            -- between two bites of a part: a value changed or taken out elsewhere is no trouble; a NEW key in the very
            -- part being read - the part again from its start, nothing of it twice, nothing lost
            local zrec = db.waysForeign[Z]
            local function partOf(k) return floor(k * zrec.m % 16777216 / 65536) end
            -- (pieces with one code to add, sorted by the part their key falls into)
            local spare, used = {}, 0
            for x = 300, 999 do
                for y = 300, 303 do
                    local k = key(x, y, 1, 0)
                    local b = partOf(k)
                    spare[b] = spare[b] or {}
                    spare[b][#spare[b] + 1] = k
                end
            end
            local keys3, vals3, c3, restarts, atOnce, calm = {}, {}, 0, 0, 0, 0
            cur = {}
            for b = 0, 255 do
                local done, bites = nil, 0
                repeat
                    local looked
                    c3, looked, done = R.Copy(Z, b, keys3, vals3, c3, cur, 2)
                    bites = bites + 1
                    if looked > 3 then atOnce = atOnce + 1 end
                    if not done then
                        if cur.tries == 1 and bites == 2 then restarts = restarts + 1 end
                        if b % 16 == 0 and bites <= 2 and spare[b] and #spare[b] > 0 then
                            -- a new piece into this very part (one code: nothing for the net)
                            R.Put(Z, table.remove(spare[b]), 2001, 100, true, today, false)
                            used = used + 1
                        elseif b % 16 == 8 and bites == 1 then
                            -- a new piece into another part, and a piece of this part changed (a later day)
                            local other = spare[(b + 1) % 256]
                            if other and #other > 0 then R.Put(Z, table.remove(other), 2001, 100, true, today, false) end
                            local kk = cur.key
                            local p = R.Read(Z, kk)
                            R.Put(Z, kk, p.ids[1], p.cost, p.normal, today + 1, false)
                            calm = calm + 1
                            assert(cur.tries == nil, "test setup: no new start so far")
                        end
                    elseif b % 16 == 8 then
                        assert(cur.tries == nil, "a write elsewhere and a changed value: the part is gone on with")
                    end
                until done
            end
            assert(sorted(keys3, c3) == want, "with new keys between the bites: the same pieces, each once")
            assert(used >= 16 and restarts >= 8 and atOnce >= 8 and calm >= 8, ("test setup: %d new keys into the part being read, %d parts started again, %d read in one go at the third time, %d parts with writes that are no trouble"):format(used, restarts, atOnce, calm))
            -- the build in small steps with the store written to all the time: the same net
            local ctx3 = Core.New()
            local job = Core.BuildStart(ctx3, own5(), given())
            local n3 = 0
            while not job.done do
                if job.phase == Core.BUILD_FOREIGN then
                    n3 = n3 + 1
                    R.Put(Z, key(100 + n3 % 50, 401 + floor(n3 / 50), 1, 0), 2001, 100, true, today, false)
                end
                Core.BuildStep(ctx3, 2)
            end
            assert(n3 > 500 and text(ctx3.sets[ctx3.active]) == text((build(own5()))), "a build in steps of 2 with a write before every step: the net of the booked pieces")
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
            -- by the key, whatever fits later: the fourth normal (two edges), the fifth a fall (one edge)
            Core.SetLimits()
            fresh()
            for x = 19, 22 do put(x, 10, 1, 0) end
            put(23, 10, 1, 0, { fall = true, cost = 300 })
            Core.SetLimits(1000, 25)
            set = build(e)
            assert(set.foreign == 3 and set.fleft == 2, "the fourth does not fit: the fifth is not taken in its place: " .. set.foreign)
            Core.SetLimits(1000, 26)
            assert((build(e)).foreign == 4, "26: four")
            Core.SetLimits(1000, 27)
            set = build(e)
            assert(set.foreign == 5 and set.m == 27, "27: all five, the fall one edge")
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
            put(22, 99, 1, -1)  -- between two squares of yours again - behind the one that does not fit
            assert(key(50, 30, 0, 1) < key(20, 98, 0, 1) and key(20, 98, 0, 1) < key(20, 99, 0, 1) and key(20, 99, 0, 1) < key(22, 99, 1, -1), "test setup: the keys' order")
            local set = build(e)
            assert(set.n == 8000 and set.foreign == 2 and set.fleft == 2, ("8,000 squares: the piece that brings the 8,001st is left out, and what comes after it: %d squares, %d in, %d out"):format(set.n, set.foreign, set.fleft))
            assert(edge(set, 50, 30, 50, 31) ~= "none" and edge(set, 20, 98, 20, 99) ~= "none" and edge(set, 20, 99, 20, 100) == "none" and edge(set, 22, 99, 23, 98) == "none", "the first two are in, the third and the fourth not")
            -- your own 8,000: no room for a square more, a piece between your squares still fits
            fresh()
            e = field(8000, 0)
            put(50, 20, 0, 1)  -- between two squares of yours
            put(119, 20, 1, 0) -- out of your field: a square more (the larger key)
            set = build(e)
            assert(set.n == 8000 and set.foreign == 1 and set.fleft == 1 and edge(set, 50, 20, 50, 21) ~= "none", ("8,000 of yours: the piece between your squares is in, the one beyond not: %d, %d"):format(set.foreign, set.fleft))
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
            local function half()
                message(detour, B)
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
            local keys, vals, c = {}, {}, 0
            for b = 0, 255 do c = R.Copy(Z, b, keys, vals, c, {}, math.huge) end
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
            advance(2)
            revisions, builds = diag.revisions, diag.builds
            message(fallen, "Cid-Forever") -- (normal: the way back comes; a third code that is not kept, or is)
            settle()
            assert(R.Read(Z, key(60, 60, 1, 0)).normal and diag.revisions == revisions + 1, "normal now: one change for the net")
            advance(2)
            revisions = diag.revisions
            message(fallen, A, { stage = 2 })
            settle()
            assert(R.Read(Z, key(60, 60, 1, 0)).cost == 200 and diag.revisions == revisions + 1, "dearer: one change for the net")
            advance(2)
            revisions, builds = diag.revisions, diag.builds
            message(fallen, A, { stage = 1 })
            message(fallen, "Dee-Forever")
            settle()
            assert(diag.revisions == revisions and diag.builds == builds, "cheaper, or one more sender: nothing for the net")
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
                advance(3)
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
            assert(net.ready and net.shared == 0 and not net.fz and W.Read().state == "line", "Use off: your own net")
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
            local keys, vals, c = {}, {}, 0
            for b = 0, 255 do c = R.Copy(Z, b, keys, vals, c, {}, math.huge) end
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
            assert(net.ready and net.shared == 0 and not net.fz and W.Read().state == "line", "your own net")
            -- 7. your own pieces above the limits: no net, whatever is booked - and no build for it
            Core.SetLimits(10, 1000)
            ns.PathsChanged(Z, "gone")
            advance(2)
            assert(net.over == "fields" and not net.ready, "test setup: your own pieces above the limit")
            builds = diag.builds
            chain(detour)
            advance(2)
            assert(diag.builds == builds and net.over == "fields", "above the limits: a booked message builds nothing")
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
            assert(ns.WaysSource(run1) == L["Path: your ridden ways"], "the run window's line: " .. tostring(ns.WaysSource(run1)))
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
            advance(2)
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
            local shared, fz = net.shared, net.fz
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
                    -- (a net that was given the store asks for each of your 50 new pieces whether a shared piece fit
                    -- for the net lies there or against it)
                    assert(n.shared == 0 and n.fits == 100 and n.copies >= 256 * n.builds and n.copies <= 264 * n.builds, ("%s: nothing in the net; the store's parts read once a build: %d, %d asked"):format(c[1], n.copies, n.fits))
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
