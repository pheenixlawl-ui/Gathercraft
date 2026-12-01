-- Contracts for the terrain T2 (0.2.6-t2a; concept "Gelände T2" F2, F2.1, F2.2, F2.3 with Codex' five checks of it and
-- the order of 30.11.2026 with its Nachtrag 1): the grid search and its smoothing (WaysTerrain.lua) and what S1
-- (Ways.lua) does with it - which stretches are searched, the jobs, the one sequence the maps, the arrow and the
-- progress read, the faint stretches, the diagnosis. Called by the smoke test with the part to run.
return function(part, env)
    local ns, WAYS = env.ns, env.WAYS
    local advance = env.advance
    local T = assert(ns.WaysTerrain, "WaysTerrain.lua is not loaded")
    local Core = assert(ns.WaysCore, "S1 missing")
    local C = ns.TERRAIN_CLASS
    local floor, sqrt, abs = math.floor, math.sqrt, math.abs
    local function dirOf(dx, dy) return (dy + 1) * 3 + dx + 1 end

    -- ------------------------------------------------------------------------------------------------------------
    -- S1 with a terrain of the test's own: the S1 steps' zone (1470, 200 x 134 squares), a farm run, the real net,
    -- search, thread and navigation; Terrain.lua's four functions are the test's (the squares free unless
    -- fake.class says otherwise; fake.has: the zone has terrain data; fake.ready: it is unpacked)
    local TR = Core.ter
    local R, WS = ns.WaysReceive, ns.WaysSync
    local db, L = ns.db, ns.L
    local Z, GRID = 1470, 1024
    local HBD = LibStub("HereBeDragons-2.0")
    local diag = ns.WaysDiag and ns.WaysDiag()
    local d = TR and TR.d
    local Near = WAYS and WAYS.Near
    local function key(tx, ty, dx, dy) return (ty * GRID + tx) * 9 + (dy + 1) * 3 + (dx + 1) end
    local function line(x1, x2, y)
        local t = {}
        for x = x1, x2, x1 <= x2 and 1 or -1 do t[#t + 1] = { x, y } end
        return t
    end
    local function pieces(squares)
        local e = {}
        if squares then WAYS.Ride(e, squares) end
        return e
    end
    local fake = {}
    local keep, today
    local function settle()
        local guard = 0
        while R.Work(64) > 0 do
            guard = guard + 1
            assert(guard < 2000000, "the receiver's work never ends")
        end
    end
    local function open(e, o)
        local W = WAYS.World(e)
        local sync = db.sync
        keep = { ready = ns.TerrainReady, request = ns.TerrainRequest, class = ns.TerrainClass, listen = ns.TerrainListen, off = db.routeTerrainOff,
            chan = GetChannelName, full = UnitFullName, print = ns.Print, enabled = sync.enabled, public = sync.public,
            shareOff = db.waysShareOff, useOff = db.waysUseOff, collector = db.waysCollector, today = ns.PathsToday,
            foreign = db.waysForeign, pass = db.waysPass, shared = db.waysShared, day = db.waysDay, notices = db.waysShareNotices,
            work = R.Work, thread = Core.threadFactor, centre = Core.displayCentreTest, hintOff = db.waysDonationHintOff,
            seconds = TR.SECONDS, step = ns.TerrainStep, driver = ns.TerrainSetDriver, enabledFn = ns.TerrainEnabled }
        GetChannelName = function(name) if name == "GathercraftSync" then return 7, name end return 0 end
        UnitFullName = function(u) if u == "player" then return "Test Player", "Forever" end end
        ns.Print = function() end
        if ns.WaysEstimatedZones then
            for k in pairs(ns.WaysEstimatedZones) do ns.WaysEstimatedZones[k] = nil end
        end
        db.waysDonationHintOff = true
        sync.enabled, sync.public = true, true
        db.waysShareOff, db.waysUseOff, db.waysCollector = true, nil, nil
        today = keep.today()
        ns.PathsToday = function() return today end
        db.waysForeign = nil
        R.Reset()
        settle()
        assert(R.Free() and not R.Checking(), "test setup: the net is released for the shared pieces")
        if o and o.centre then Core.threadFactor, Core.displayCentreTest = 0, true end
        fake.ready, fake.has, fake.class, fake.listeners, fake.requests = true, true, nil, {}, 0
        ns.TerrainReady = function(m) return m == Z and fake.has and fake.ready end
        ns.TerrainRequest = function(m)
            fake.requests = fake.requests + 1
            return m == Z and fake.has
        end
        ns.TerrainClass = function(m, x, y, dir)
            if not (m == Z and fake.has and fake.ready) then return nil end
            if x < 0 or y < 0 or x >= 200 or y >= 134 or dir == 4 then return nil end
            local dx, dy = dir % 3 - 1, (dir - dir % 3) / 3 - 1
            local qx, qy = x + dx, y + dy
            if qx < 0 or qy < 0 or qx >= 200 or qy >= 134 then return nil end
            return fake.class and fake.class(x, y, dx, dy, qx, qy) or C.free
        end
        ns.TerrainListen = function(fn) fake.listeners[#fake.listeners + 1] = fn end
        -- (the loader's two functions for S1's work frame: none unless a part gives its own - the part "loader" has the real ones)
        ns.TerrainStep, ns.TerrainSetDriver = nil, nil
        TR.listening, TR.noMask = false, nil
        TR.Unlocks()
        db.routeTerrainOff = nil
        for k in pairs(d) do d[k] = 0 end
        return W
    end
    local function close(W)
        if ns.run then ns.StopRun(true) end
        Core.SetLimits()
        R.Work = keep.work
        R.Reset()
        local sync = db.sync
        GetChannelName, UnitFullName, ns.Print = keep.chan, keep.full, keep.print
        sync.enabled, sync.public = keep.enabled, keep.public
        db.waysShareOff, db.waysUseOff, db.waysCollector = keep.shareOff, keep.useOff, keep.collector
        ns.PathsToday = keep.today
        db.waysForeign = keep.foreign
        db.waysPass, db.waysShared, db.waysDay, db.waysShareNotices = keep.pass, keep.shared, keep.day, keep.notices
        db.waysDonationHintOff = keep.hintOff
        Core.threadFactor, Core.displayCentreTest = keep.thread, keep.centre
        R.Reset()
        WS.State()
        W.Done()
        ns.TerrainReady, ns.TerrainRequest, ns.TerrainClass, ns.TerrainListen = keep.ready, keep.request, keep.class, keep.listen
        ns.TerrainStep, ns.TerrainSetDriver, ns.TerrainEnabled = keep.step, keep.driver, keep.enabledFn
        db.routeTerrainOff = keep.off
        TR.SECONDS = keep.seconds
        TR.listening, TR.noMask = false, nil
        TR.Unlocks()
    end
    local function run(e, fn, o)
        local W = open(e, o)
        local ok, err = pcall(fn, W)
        close(W)
        if not ok then error(err, 0) end
    end
    -- the zone's squares are unpacked now: Terrain.lua says so
    local function ready()
        fake.ready = true
        for _, fn in ipairs(fake.listeners) do fn("ready", Z) end
    end
    -- a shared piece with two sender codes (fit for the net), booked at once
    local function put(tx, ty, dx, dy)
        for c = 1, 2 do R.Put(Z, key(tx, ty, dx, dy), 1000 + c, 100, true, today, false) end
    end
    -- a wall: no step into or out of the squares (wx, y0..y1)
    local function wall(wx, y0, y1)
        return function(x, y, dx, dy, qx, qy)
            if (qx == wx and qy >= y0 and qy <= y1) or (x == wx and y >= y0 and y <= y1) then return C.blocked end
        end
    end
    -- what S1 says of the way to the target: "state result direct hint"
    local function said(W)
        local r = W.Read()
        return ("%s %s %s %s"):format(r.state, tostring(r.result), r.direct and "direct" or "-", r.hint and "hint" or "-")
    end
    -- the list shown in the zone's yards: xs, ys, n
    local function shown(W)
        local r = W.Read()
        assert(r.state == "net", "no way is shown: " .. said(W))
        local xs, ys = {}, {}
        for i = 1, r.n do xs[i], ys[i] = r.points.wx[i] - (Z - 1400) * 6000, r.points.wy[i] end
        return xs, ys, r.n, r
    end
    -- does the list shown touch a square of the wall (wx, y0..y1)? looked at every 2 yd
    local function touches(W, wx, y0, y1)
        local xs, ys, n = shown(W)
        for i = 1, n - 1 do
            local len = sqrt((xs[i + 1] - xs[i]) ^ 2 + (ys[i + 1] - ys[i]) ^ 2)
            local steps = math.max(1, math.ceil(len / 2))
            for s = 0, steps do
                local x, y = xs[i] + (xs[i + 1] - xs[i]) * s / steps, ys[i] + (ys[i + 1] - ys[i]) * s / steps
                local tx, ty = floor(x / 25), floor(y / 25)
                if tx == wx and ty >= y0 and ty <= y1 then return true end
            end
        end
        return false
    end
    -- the furthest the list shown is from the straight line between its ends
    local function aside(W)
        local xs, ys, n = shown(W)
        local ax, ay, bx, by = xs[1], ys[1], xs[n], ys[n]
        local len = sqrt((bx - ax) ^ 2 + (by - ay) ^ 2)
        local most = 0
        for i = 1, n do
            local off = abs((xs[i] - ax) * (by - ay) - (ys[i] - ay) * (bx - ax)) / len
            if off > most then most = off end
        end
        return most
    end
    -- you at the place `yards` along the list shown (and so many yards to its left)
    local function along(W, yards, left)
        local xs, ys, n, r = shown(W)
        local cum = r.points.cum
        local s = 1
        while s < n - 1 and cum[s + 1] < yards do s = s + 1 end
        local len = cum[s + 1] - cum[s]
        local t = len > 0 and (yards - cum[s]) / len or 0
        local ux, uy = (xs[s + 1] - xs[s]) / len, (ys[s + 1] - ys[s]) / len
        W.Yards(xs[s] + (xs[s + 1] - xs[s]) * t + (left or 0) * uy, ys[s] + (ys[s + 1] - ys[s]) * t - (left or 0) * ux)
    end
    local function world() return HBD:GetPlayerWorldPosition() end
    -- where the arrow turns to, in the zone's yards (nil: the node itself)
    local function arrow()
        local px, py = world()
        local ax, ay = ns.WaysArrow(ns.run, px, py)
        if ax then return ax - (Z - 1400) * 6000, ay end
    end

    -- a made-up terrain: w x h squares, free unless said otherwise. block(x, y, dir) may give a class for a step.
    local function grid(w, h, special)
        return function(x, y, dir)
            if x < 0 or y < 0 or x >= w or y >= h or dir == 4 then return nil end
            local dx, dy = dir % 3 - 1, (dir - dir % 3) / 3 - 1
            local qx, qy = x + dx, y + dy
            if qx < 0 or qy < 0 or qx >= w or qy >= h then return nil end
            return special and special(x, y, dx, dy, qx, qy) or C.free
        end
    end
    -- the squares of the way found, and of the smoothed way, as text
    local function way(S, smooth)
        local t = {}
        local xs, ys, n = smooth and S.qx or S.px, smooth and S.qy or S.py, smooth and S.qn or S.pn
        for i = 1, n do t[#t + 1] = xs[i] .. "," .. ys[i] end
        return table.concat(t, " ")
    end
    -- every step of a list of squares is one allowed step of the terrain (neighbours, the class not blocked)
    local function walkable(S, xs, ys, n, class)
        for i = 1, n - 1 do
            local dx, dy = xs[i + 1] - xs[i], ys[i + 1] - ys[i]
            if abs(dx) > 1 or abs(dy) > 1 or (dx == 0 and dy == 0) then return false, ("no step from %d,%d to %d,%d"):format(xs[i], ys[i], xs[i + 1], ys[i + 1]) end
            local c = class(xs[i], ys[i], dirOf(dx, dy))
            if c == nil or c == C.blocked then return false, ("a blocked step from %d,%d to %d,%d"):format(xs[i], ys[i], xs[i + 1], ys[i + 1]) end
        end
        return true
    end

    if part == "search" then
        -- (F2 §4, F2.1 R2-M4, F2.2 R3-N1) the grid search: its results and its count
        assert(T.LIMIT == 8000, "the search's limit")
        local S = T.New()
        -- 1. Codex' control: 100 x 100, a wall at x = 50 with one passage at y = 99 - found; the wall closed - the
        -- 5,000 squares on this side, exhausted
        local function wall(open)
            return grid(100, 100, function(x, y, dx, dy, qx, qy)
                if qx == 50 and not (open and qy == 99) then return C.blocked end
            end)
        end
        local result, pops = T.Run(S, 0, 49, 99, 49, wall(true))
        assert(result == "found" and pops > 3500 and pops < 8000, ("the wall with a passage: found within the limit: %s after %d squares"):format(tostring(result), pops))
        env.note("MEASURE T2 search", ("100 x 100, a wall with one passage: found after %d squares taken off the list, %d squares known, a way of %d squares"):format(pops, S.n, S.pn))
        assert(S.px[1] == 0 and S.py[1] == 49 and S.px[S.pn] == 99 and S.py[S.pn] == 49, "the way leads from the start to the target")
        assert(walkable(S, S.px, S.py, S.pn, wall(true)))
        local through = false
        for i = 1, S.pn do
            if S.px[i] == 50 then
                assert(S.py[i] == 99, "the way crosses the wall elsewhere than at the passage")
                through = true
            end
        end
        assert(through, "the way does not lead through the passage")
        result, pops = T.Run(S, 0, 49, 99, 49, wall(false))
        assert(result == "exhausted" and pops == 5000, ("the wall closed: exhausted after the 5,000 squares on this side: %s, %d"):format(tostring(result), pops))
        -- ... the tie: of two squares with the same sum the one with the larger cost so far comes first (as S1's own
        -- search) - on free ground the search goes straight to the target: as many squares taken off as the way has
        -- (the smaller cost first: 208 for these 31)
        result, pops = T.Run(S, 0, 0, 30, 12, grid(40, 40))
        assert(result == "found" and S.pn == 31 and pops == 31, ("free ground, 30 squares east and 12 south: %d squares taken off for a way of %d"):format(pops, S.pn))
        -- 2. a larger room behind a closed wall: the limit - 8,000 squares, the list not empty
        local big = grid(200, 200, function(x, y, dx, dy, qx, qy) if qx == 150 then return C.blocked end end)
        result, pops = T.Run(S, 0, 100, 199, 100, big)
        assert(result == "limit" and pops == 8000 and S.hn > 0, ("a larger room: the limit: %s, %d, %d open"):format(tostring(result), pops, S.hn))
        -- 3. the 8,000th square: a room of exactly 8,000 squares, the target beyond its wall - the list runs empty
        -- with the 8,000th: exhausted (the empty list goes first)
        local exact = grid(120, 100, function(x, y, dx, dy, qx, qy) if qx == 80 then return C.blocked end end)
        result, pops = T.Run(S, 0, 50, 119, 50, exact)
        assert(result == "exhausted" and pops == 8000 and S.hn == 0, ("exactly 8,000 squares to reach: exhausted: %s, %d"):format(tostring(result), pops))
        -- ... and the target as the 8,000th square: a way one square wide through 80 x 100 squares, row by row
        local function snake(x, y, dx, dy, qx, qy)
            -- along a row; down to the next row at its end (even rows run east, odd rows west)
            if dy == 0 then return nil end
            if dx == 0 and dy == 1 and ((y % 2 == 0 and x == 79) or (y % 2 == 1 and x == 0)) then return nil end
            return C.blocked
        end
        local snakeGrid = grid(80, 100, function(x, y, dx, dy, qx, qy)
            if dx ~= 0 and dy ~= 0 then return C.blocked end
            return snake(x, y, dx, dy, qx, qy)
        end)
        result, pops = T.Run(S, 0, 0, 0, 99, snakeGrid)
        assert(result == "found" and pops == 8000 and S.pn == 8000, ("the target as the 8,000th square taken off: found: %s, %d, a way of %d"):format(tostring(result), pops, S.pn))
        -- ... one square more (81 x 100: the target the 8,100th): the limit, the list not empty
        local snake81 = grid(81, 100, function(x, y, dx, dy, qx, qy)
            if dx ~= 0 and dy ~= 0 then return C.blocked end
            if dy == 0 then return nil end
            if dx == 0 and dy == 1 and ((y % 2 == 0 and x == 80) or (y % 2 == 1 and x == 0)) then return nil end
            return C.blocked
        end)
        result, pops = T.Run(S, 0, 0, 0, 99, snake81)
        assert(result == "limit" and pops == 8000 and S.hn > 0, ("the target beyond the 8,000th square: the limit: %s, %d"):format(tostring(result), pops))
        -- 4. only inside the zone's grid: the target outside is never reached, nothing outside is known
        result, pops = T.Run(S, 5, 5, 12, 5, grid(10, 10))
        assert(result == "exhausted" and pops == 100, ("a target outside the grid: the 100 squares, exhausted: %s, %d"):format(tostring(result), pops))
        -- 5. the costs: a diagonal is sqrt 2; steep 1.5, water 3, unknown 1.2; only down one way
        local function costOf(S2) return S2.ng[S2.goal] end
        result = T.Run(S, 0, 0, 5, 5, grid(10, 10))
        assert(result == "found" and S.pn == 6 and abs(costOf(S) - 5 * sqrt(2)) < 1e-9, "five diagonal steps cost 5 x sqrt 2: " .. tostring(costOf(S)))
        local band = function(class)
            return grid(9, 3, function(x, y, dx, dy, qx, qy) if qx == 4 and x ~= 4 then return class end end)
        end
        for _, c in ipairs({ { C.steep, 1.5 }, { C.water, 3 }, { C.unknown, 1.2 }, { C.down, 1 }, { C.free, 1 } }) do
            result = T.Run(S, 0, 1, 8, 1, band(c[1]))
            assert(result == "found" and abs(costOf(S) - (7 + c[2])) < 1e-9, ("a band of class %d across the way: 7 + %s: %s"):format(c[1], c[2], tostring(costOf(S))))
        end
        -- down in one direction only: east it is "only down", west the neighbour's own direction is blocked
        local drop = grid(9, 1, function(x, y, dx, dy, qx, qy)
            if x == 3 and qx == 4 then return C.down end
            if x == 4 and qx == 3 then return C.blocked end
        end)
        assert(T.Run(S, 0, 0, 8, 0, drop) == "found" and T.Run(S, 8, 0, 0, 0, drop) == "exhausted", "a drop: down it, never up it")
        -- 6. a known directed edge of the net makes exactly its step (F2 §3): across blocked squares one way
        local river = grid(9, 1, function(x, y, dx, dy, qx, qy) if qx == 4 or x == 4 then return C.blocked end end)
        assert(T.Run(S, 0, 0, 8, 0, river) == "exhausted" and not S.usedNet and not S.asked, "test setup: the river cannot be crossed")
        local bridgeEast = function(x, y, dir) return y == 0 and dir == dirOf(1, 0) and (x == 3 or x == 4) end
        result = T.Run(S, 0, 0, 8, 0, river, bridgeEast)
        assert(result == "found" and S.usedNet and abs(costOf(S) - 8) < 1e-9, "a ridden edge east over the river: crossed, each step at 1")
        result = T.Run(S, 8, 0, 0, 0, river, bridgeEast)
        assert(result == "exhausted" and S.asked and not S.usedNet, "the same edge does not lead west")
        -- ... and the net is not asked where the terrain is free
        result = T.Run(S, 0, 0, 8, 0, grid(9, 1), function() error("the net was asked on free ground") end)
        assert(result == "found" and not S.asked and not S.usedNet, "free ground: the net is not asked")
        -- 7. in steps of any size the same way, the same count; no step does more than it was given (and at the most one
        -- straight line of the smoothing, 2 x 24 steps, on top)
        local ref = { T.Run(S, 0, 49, 99, 49, wall(true)) }
        local refWay, refSmooth = way(S), way(S, true)
        for _, bite in ipairs({ 8, 50, 333, 5000 }) do
            local S2 = T.New()
            T.Start(S2, 0, 49, 99, 49, wall(true))
            local kinds, steps = {}, 0
            while not S2.done do
                kinds[S2.kind] = true
                local used = T.Step(S2, bite)
                steps = steps + 1
                assert(used >= 1 and used <= bite + 2 * T.SPAN, ("a step of %d did %d pieces of work"):format(bite, used))
                assert(steps < 1000000, "the search ends")
            end
            assert(S2.result == ref[1] and S2.pops == ref[2] and way(S2) == refWay and way(S2, true) == refSmooth, ("in steps of %d: the same result, count and way"):format(bite))
            assert(kinds[1] and kinds[2] and kinds[3] and kinds[4], "the four kinds of work: the search, the lists' lengths, the way back, the smoothing")
        end
        -- 8. the lists get their length before they are written: no step makes two of them longer, the place
        -- behind a power of two is written alone, a search in lists that are long enough makes none longer
        local S3 = T.New()
        local lists = { S3.nkey, S3.ng, S3.nf, S3.npar, S3.nhp, S3.heap }
        local function lengths() local t = {} for k = 1, 6 do t[k] = #lists[k] end return t end
        for round = 1, 2 do
            T.Start(S3, 0, 49, 99, 49, wall(true))
            local len, grew = lengths(), 0
            while not S3.done do
                local kind = S3.kind
                T.Step(S3, 40)
                local now, changed = lengths(), 0
                for k = 1, 6 do
                    if now[k] ~= len[k] then
                        changed = changed + 1
                        assert(kind == 2, "a list got longer in a step of the search itself")
                        local from, to = len[k], now[k]
                        local p = 1024
                        while p < from do p = p * 2 end
                        if from >= 1024 and p == from then assert(to == from + 1, "the place that moves the list is not written alone") elseif to > 1024 then assert(to <= p, "a step went past the place that moves the list") end
                    end
                end
                assert(changed <= 1, "more than one list longer in a step")
                grew = grew + changed
                len = now
            end
            assert(S3.result == "found" and (round == 1) == (grew > 0), ("search %d: lists got longer in %d steps"):format(round, grew))
        end
    elseif part == "smooth" then
        -- (F2 §5, Codex N2) the smoothing: straight where every step of the straight line is allowed and costs 1;
        -- where it would cut a blocked corner, or lead through dearer ground, the squares of the way found stay
        local S = T.New()
        -- 1. free ground: one straight stretch from the start to the target
        assert(T.Run(S, 2, 2, 14, 7, grid(20, 20)) == "found")
        assert(way(S, true) == "2,2 14,7" and S.pn >= 13, "free ground: start and target, nothing between: " .. way(S, true))
        -- ... a straight stretch bridges 24 squares at the most
        assert(T.Run(S, 0, 0, 59, 0, grid(60, 1)) == "found" and way(S, true) == "0,0 24,0 48,0 59,0", "60 squares in a row: stretches of 24: " .. way(S, true))
        -- 2. a blocked block in the way: the way goes around its corner; the smoothed way is checked step by step
        local block = grid(20, 20, function(x, y, dx, dy, qx, qy)
            if qx >= 8 and qx <= 10 and qy >= 0 and qy <= 12 then return C.blocked end
            if x >= 8 and x <= 10 and y >= 0 and y <= 12 then return C.blocked end
        end)
        assert(T.Run(S, 2, 5, 16, 5, block) == "found")
        local smooth = way(S, true)
        assert(S.qn >= 3 and S.qn < S.pn, ("around a block: a few stretches for %d squares: %s"):format(S.pn, smooth))
        for i = 1, S.qn - 1 do
            local ok = T.Clear(S, S.qx[i], S.qy[i], S.qx[i + 1], S.qy[i + 1])
            assert(ok, ("the stretch %d,%d - %d,%d crosses a step that is not allowed"):format(S.qx[i], S.qy[i], S.qx[i + 1], S.qy[i + 1]))
        end
        -- (no stretch touches the block)
        for i = 1, S.qn - 1 do
            local ax, ay, bx, by = S.qx[i], S.qy[i], S.qx[i + 1], S.qy[i + 1]
            for s = 0, 40 do
                local x, y = floor(ax + (bx - ax) * s / 40 + 0.5), floor(ay + (by - ay) * s / 40 + 0.5)
                assert(not (x >= 8 and x <= 10 and y <= 12), "a stretch leads through the block")
            end
        end
        -- 3. Codex' corner (N2): a diagonal step around a corner is blocked, the two straight steps are free - the
        -- way found takes the two steps, and the smoothing does not pull them into the blocked diagonal
        local corner = grid(6, 6, function(x, y, dx, dy, qx, qy)
            if dx ~= 0 and dy ~= 0 and ((x == 2 and y == 2) or (qx == 2 and qy == 2) or (x == 3 and y == 3) or (qx == 3 and qy == 3)) then return C.blocked end
            if (qx == 3 and qy == 2) or (x == 3 and y == 2) then return C.blocked end
        end)
        assert(T.Run(S, 2, 2, 3, 3, corner) == "found")
        assert(way(S) == "2,2 2,3 3,3" and way(S, true) == "2,2 2,3 3,3", "around the blocked corner: the two straight steps stay: " .. way(S, true))
        assert(not T.Clear(S, 2, 2, 3, 3), "the diagonal across the corner is not allowed")
        -- 4. dearer ground the way found goes around is not cut through: a pond of deep water
        local pond = grid(20, 9, function(x, y, dx, dy, qx, qy)
            if qx >= 8 and qx <= 11 and qy >= 2 and qy <= 6 then return C.water end
        end)
        assert(T.Run(S, 2, 4, 17, 4, pond) == "found")
        for i = 1, S.qn - 1 do
            local ax, ay, bx, by = S.qx[i], S.qy[i], S.qx[i + 1], S.qy[i + 1]
            for s = 0, 60 do
                local x, y = floor(ax + (bx - ax) * s / 60 + 0.5), floor(ay + (by - ay) * s / 60 + 0.5)
                assert(not (x >= 8 and x <= 11 and y >= 2 and y <= 6), "the smoothed way leads through the pond: " .. way(S, true))
            end
        end
        -- ... but through water that cannot be gone around the way leads, square by square (never a straight
        -- line of its own through it)
        local river = grid(12, 3, function(x, y, dx, dy, qx, qy) if qx == 6 then return C.water end end)
        assert(T.Run(S, 0, 1, 11, 1, river) == "found" and S.qn >= 3, "a river all across: crossed, the crossing kept as the way found: " .. way(S, true))
        -- 5. the start is the target
        assert(T.Run(S, 4, 4, 4, 4, grid(9, 9)) == "found" and S.pn == 1 and S.qn == 1 and S.pops == 1, "start and target the same square: found at once")
    elseif part == "hyjal" then
        -- (the order's probe) Hyjal 2482 with the real data: from square (42,55) to (85,55) the straight line is
        -- blocked; the search finds the way around within the limit
        local D = assert(GathercraftTerrainData, "no terrain data")
        local HBD = LibStub("HereBeDragons-2.0")
        local keepSize, keepClock = HBD.GetZoneSize, ns.TerrainClock
        local z = assert(D.zones[2482], "Hyjal's block")
        HBD.GetZoneSize = function(self, mapID)
            if mapID == 2482 then return z.yw, z.yh end
            return keepSize(self, mapID)
        end
        ns.TerrainClock = function() return 0 end
        local ok, err = pcall(function()
            assert(ns.TerrainRequest(2482), "Hyjal is not taken")
            local n = 0
            while not ns.TerrainReady(2482) do n = n + 1 assert(n < 100000) ns.TerrainTick() end
            local class = function(x, y, dir) return ns.TerrainClass(2482, x, y, dir) end
            local S = T.New()
            -- the straight line is not free
            T.Start(S, 42, 55, 85, 55, class)
            local straight, blocked = true, false
            for x = 42, 84 do
                local c = class(x, 55, dirOf(1, 0))
                if c ~= C.free then straight = false end
                if c == C.blocked then blocked = true end
            end
            assert(not straight and blocked, "test setup: the straight line from (42,55) to (85,55) is blocked somewhere")
            local result, pops = T.Run(S, 42, 55, 85, 55, class)
            assert(result == "found" and pops <= T.LIMIT, ("Hyjal: a way around: %s after %d squares"):format(tostring(result), pops))
            assert(S.ng[S.goal] > 43.5, "the way is longer than the straight line: " .. S.ng[S.goal])
            assert(walkable(S, S.px, S.py, S.pn, class))
            for i = 1, S.qn - 1 do
                -- (a stretch is a straight line over free steps, or one step of the way found as it is)
                local one = abs(S.qx[i + 1] - S.qx[i]) <= 1 and abs(S.qy[i + 1] - S.qy[i]) <= 1
                local c = one and class(S.qx[i], S.qy[i], dirOf(S.qx[i + 1] - S.qx[i], S.qy[i + 1] - S.qy[i]))
                assert((one and c ~= nil and c ~= C.blocked) or T.Clear(S, S.qx[i], S.qy[i], S.qx[i + 1], S.qy[i + 1]), "a smoothed stretch crosses a step that is not allowed")
            end
            local len = 0
            for i = 1, S.qn - 1 do len = len + sqrt((S.qx[i + 1] - S.qx[i]) ^ 2 + (S.qy[i + 1] - S.qy[i]) ^ 2) end
            env.note("MEASURE T2 Hyjal", ("(42,55) to (85,55): found after %d squares taken off the list, %d known, a way of %d squares, smoothed to %d points and %.0f yd (the straight line: %d yd)"):format(pops, S.n, S.pn, S.qn, len * 25, 43 * 25))
            -- the way back as well (the classes are directed)
            result, pops = T.Run(S, 85, 55, 42, 55, class)
            assert(result == "found", "Hyjal, the way back: " .. tostring(result))
        end)
        HBD.GetZoneSize, ns.TerrainClock = keepSize, keepClock
        assert(ok, err)
    elseif part == "direct" then
        -- (F2 §1, §2, §4; F2.1 R2-M2, R2-M5) no usable way of the net leads to the target: the straight rest is
        -- searched around terrain, and what is found is the ONE list the maps, the arrow and the progress read
        -- 1. the empty zone, 500 yd, a wall across the straight line (squares (20, 0..14)): the way around
        run({}, function(W)
            fake.class = wall(20, 0, 14)
            W.At(10, 10)
            W.Run({ W.Node(30, 10) }, 3)
            assert(said(W) == "net terrain - hint", "a way around the wall is shown, all of it estimated: " .. said(W))
            assert(d.searches == 1 and d.found == 1 and d.shown == 1 and d.pops > 0, ("one search, found, shown: %d %d %d"):format(d.searches, d.found, d.shown))
            local xs, ys, n, r = shown(W)
            assert(Near(xs[1], 262.5) and Near(ys[1], 262.5) and Near(xs[n], 762.5) and Near(ys[n], 262.5), "the list leads from you to the node")
            assert(not touches(W, 20, 0, 14), "the list shown does not touch the wall")
            assert(aside(W) > 100, ("the way around lies far off the straight line: %.0f yd"):format(aside(W)))
            assert(r.points.len > 520 and Near(r.yards, r.points.len) and r.percent == 100, "its length is the list's, all of it guessed")
            assert(ns.WaysSource(ns.run) == L["Path: estimated way around terrain"], "the run window: an estimated way around terrain")
            assert(ns.WaysHint(ns.run), "... and the line that most of the way is estimated")
            -- the style: one faint stretch, the whole list
            assert(r.style.n == 1 and r.style.a[1] == 0 and Near(r.style.b[1], r.points.len), "the whole list is drawn faint")
            -- the arrow: the point 30 yd ahead on the list
            local ax, ay = arrow()
            along(W, 30)
            local ex, ey = W.Where()
            W.At(10, 10)
            assert(ax and abs(ax - ex) < 0.01 and abs(ay - ey) < 0.01, "the arrow turns to the point 30 yd ahead on the list shown")
            -- riding along the list: the progress goes with you, nothing is taken back - far from the straight line
            local searches, pub = d.searches, r.pub
            local far = 0
            for at = 20, r.points.len - 60, 20 do
                along(W, at)
                advance(0.2)
                local now = W.Read()
                assert(now.state == "net" and abs(now.pos - at) < 0.5, ("at %d yd of the list: the progress is %.1f, the way %s"):format(at, now.pos, now.state))
                local _, y = W.Where()
                if abs(y - 262.5) > far then far = abs(y - 262.5) end
            end
            assert(far > 100 and d.searches == searches and W.Read().pub == pub, ("up to %.0f yd off the straight line: no new search, the same list"):format(far))
            -- 20 yd beside the list: still on it; 30 yd beside it: taken back at once, and searched anew from there
            along(W, r.points.len - 45, 20)
            advance(0.2)
            assert(W.Read().state == "net" and d.searches == searches, "20 yd beside the list: it stays")
            along(W, r.points.len - 45, 30)
            local px, py = world()
            ns.WaysArrow(ns.run, px, py)
            assert(W.Read().state == "line" and not TR.shownDirect, "30 yd beside the list: taken back in this frame (the arrow read it first)")
            advance(1.5)
            assert(said(W) == "net terrain - hint" and d.searches == searches + 1, "... and a new way around from where you are: " .. said(W))
            local nx, ny = shown(W)
            local hx, hy = W.Where()
            assert(Near(nx[1], hx) and Near(ny[1], hy), "the new list begins where you were")
        end)
        -- 2. free ground: found as well - the terrain's way is the straight line then, still estimated
        run({}, function(W)
            W.At(10, 10)
            W.Run({ W.Node(30, 10) }, 3)
            local xs, ys, n, r = shown(W)
            assert(said(W) == "net terrain - hint" and n == 2 and Near(r.points.len, 500), "free ground: the straight line, as a way around terrain: " .. said(W))
        end)
        -- 3. what is not searched: near; the option off; S1's option off; a zone without terrain data (a city)
        run({}, function(W)
            fake.class = wall(20, 0, 14)
            W.At(10, 10)
            W.Run({ W.Node(10, 10, 45, 0) }, 2)
            assert(said(W) == "line near - -" and d.searches == 0, "45 yd: near - no search: " .. said(W))
        end)
        run({}, function(W)
            fake.class = wall(20, 0, 14)
            db.routeTerrainOff = true
            W.At(10, 10)
            W.Run({ W.Node(30, 10) }, 3)
            assert(said(W) == "line nonet direct hint" and d.searches == 0 and fake.requests == 0, "the option off: the straight line as before, nothing asked of the terrain: " .. said(W))
            assert(ns.WaysSource(ns.run) == L["Path: straight line"])
            -- ... turned on: searched at the next head tick; turned off again: gone in that frame
            db.routeTerrainOff = nil
            ns.WaysTerrainChanged()
            advance(2)
            assert(said(W) == "net terrain - hint" and d.searches == 1, "the option on: the way around: " .. said(W))
            db.routeTerrainOff = true
            ns.WaysTerrainChanged()
            assert(said(W) == "line pending - -" or said(W) == "line nonet direct hint", "the option off: gone at once: " .. said(W))
            advance(0.3)
            assert(said(W) == "line nonet direct hint" and d.searches == 1, "... the straight line as before: " .. said(W))
            -- ... S1's own option off: nothing at all
            db.routeTerrainOff = nil
            ns.WaysTerrainChanged()
            advance(2)
            assert(W.Read().state == "net", "test setup: shown again")
            db.routeWaysOff = true
            ns.WaysOptionChanged()
            assert(W.Read().state == "none" and not TR.any and not TR.shownDirect, "S1's option off: nothing of the terrain is left")
            local searches = d.searches
            advance(2)
            assert(d.searches == searches and W.Read().state == "none", "... and nothing is searched")
        end)
        run({}, function(W)
            fake.class = wall(20, 0, 14)
            fake.has = false
            W.At(10, 10)
            W.Run({ W.Node(30, 10) }, 3)
            assert(said(W) == "line nonet direct hint" and d.searches == 0, "a zone without terrain data: the straight line as before: " .. said(W))
            assert(fake.requests <= 2, "... and the terrain is not asked at every tick: " .. fake.requests)
        end)
        -- 4. no way: the target walled in - exhausted. The straight line stays; not tried again while you stand or
        -- ride 40 yd; 60 yd from where you were: once more.
        run({}, function(W)
            fake.class = function(x, y, dx, dy, qx, qy)
                -- (the squares around (30,10) cannot be entered)
                if abs(qx - 30) <= 1 and abs(qy - 10) <= 1 and not (abs(x - 30) <= 1 and abs(y - 10) <= 1) then return C.blocked end
            end
            Core.ter.SECONDS = 1000
            W.Clock("fast")
            W.At(10, 10)
            W.Run({ W.Node(30, 10) }, 3)
            assert(said(W) == "line nonet direct hint", "no way around: the straight line as before: " .. said(W))
            assert(d.searches == 1 and d.limit + d.exhausted == 1 and d.found == 0, ("one search that failed: %d searches, %d at the limit, %d exhausted"):format(d.searches, d.limit, d.exhausted))
            advance(3)
            assert(d.searches == 1, "standing: not tried again")
            W.At(10, 10, 40, 0)
            advance(1)
            assert(d.searches == 1, "40 yd on: not tried again")
            W.At(10, 10, 60, 0)
            advance(1)
            assert(d.searches == 2, "60 yd from where you were: tried once more: " .. d.searches)
            advance(2)
            assert(d.searches == 2, "... and locked again")
        end)
        -- ... the limit: a wall from top to bottom, 20,000 squares on your side
        run({}, function(W)
            fake.class = wall(150, 0, 133)
            Core.ter.SECONDS = 1000
            W.Clock("fast")
            W.At(100, 60)
            W.Run({ W.Node(160, 60) }, 3)
            assert(said(W) == "line nonet direct hint" and d.limit == 1 and d.pops == 8000 and d.most == 8000, ("the limit: 8,000 squares, the straight line: %s, %d"):format(said(W), d.pops))
        end)
        -- ... 2 s: a search that is not done by then ends as "time" - and is locked as any failure
        run({}, function(W)
            fake.class = wall(150, 0, 133)
            W.Clock("search")
            W.At(100, 60)
            W.Run({ W.Node(160, 60) }, 4)
            assert(d.time == 1 and d.limit == 0 and said(W) == "line nonet direct hint", ("out of time: %d, %s"):format(d.time, said(W)))
            advance(3)
            assert(d.searches == 1, "... not tried again while you stand")
        end)
        -- 5. the zone's squares are still being unpacked: no failure - the straight line, and one search when
        -- Terrain.lua says they are ready
        run({}, function(W)
            fake.class = wall(20, 0, 14)
            fake.ready = false
            W.At(10, 10)
            W.Run({ W.Node(30, 10) }, 3)
            assert(said(W) == "line nonet direct hint" and d.searches == 0 and d.exhausted + d.limit + d.time == 0, "the squares not unpacked yet: waiting, no failure: " .. said(W))
            assert(TR.loading == Z, "... the section waits for them")
            ready()
            advance(1.5)
            assert(said(W) == "net terrain - hint" and d.searches == 1, "ready: searched once, shown: " .. said(W))
        end)
        -- 6. another target, the run's end: everything of the old one is dropped; a search going on shows nothing
        run({}, function(W)
            fake.class = wall(20, 0, 14)
            W.Clock("search")
            W.At(10, 10)
            local A, B = W.Node(30, 10), W.Node(10, 30)
            W.Run({ A }, 0.5)
            assert(TR.cur and d.searches == 1 and W.Read().state == "line", "test setup: the search is going on")
            local job = TR.S.job
            -- (the target is another one now)
            ns.db.nodes[Z] = { B }
            ns.StopRun(true)
            assert(not TR.any and not TR.cur and d.discarded == 1, "the run's end: the search is dropped: " .. d.discarded)
            W.Clock("fast")
            W.Run({ B }, 2)
            assert(said(W) == "net terrain - hint" and TR.S.job > job, "the new run's own search, with another number: " .. said(W))
            local xs, ys, n = shown(W)
            assert(Near(xs[n], 262.5) and Near(ys[n], 762.5), "the list leads to the new target")
        end)
        -- ... (F2.2 R3-M2, Codex' probe) two searches with the same start and target, no way of the net: the
        -- first is replaced before it is done - only the second one's number is valid, one list is shown
        run({}, function(W)
            fake.class = wall(20, 0, 14)
            W.Clock("search")
            W.At(10, 10)
            W.Run({ W.Node(30, 10) }, 0.5)
            assert(TR.cur, "test setup: the first search is going on")
            local first, base = TR.S.job, TR.base.id
            db.routeTerrainOff = true
            ns.WaysTerrainChanged()
            db.routeTerrainOff = nil
            ns.WaysTerrainChanged()
            advance(0.3)
            assert(TR.cur and TR.S.job == first + 1 and TR.secs[1].job == first + 1 and TR.base.id ~= base, "replaced: the section's valid number is the second search's")
            assert(d.discarded == 1 and d.found == 0, "the first search was dropped, nothing of it was shown")
            local pub = W.Read().pub
            W.Clock("fast")
            advance(2)
            assert(said(W) == "net terrain - hint" and d.found == 1 and d.shown == 1, "one list, the second search's: " .. said(W))
        end)
    elseif part == "way" then
        -- (F2 §1-§3; F2.1 R2-M2, R2-M3, R2-M5) a way of the net with stretches that are only estimated: those of
        -- guessed connectors and the bits from you and to the node, 40 yd or more, are searched around terrain
        local disp = ns.WaysDisplay()
        -- 25 yd ridden, two guessed connectors (50 yd), 25 yd ridden: (10,10) ... (14,10)
        local function halfway()
            local e = pieces(line(10, 11, 10))
            WAYS.Ride(e, { { 12, 10 }, { 12, 11 } })
            WAYS.Ride(e, line(13, 14, 10))
            return e
        end
        -- no step between the columns 11 and 12 in the rows 0..y1 (a cliff)
        local function cliff(y1)
            return function(x, y, dx, dy, qx, qy)
                if ((x == 11 and qx == 12) or (x == 12 and qx == 11)) and (y <= y1 or qy <= y1) then return C.blocked end
            end
        end
        -- does the list shown cross the cliff? (looked at every yard)
        local function crosses(W, y1)
            local xs, ys, n = shown(W)
            for i = 1, n - 1 do
                local len = sqrt((xs[i + 1] - xs[i]) ^ 2 + (ys[i + 1] - ys[i]) ^ 2)
                local steps = math.max(1, math.ceil(len))
                local lx, ly
                for s = 0, steps do
                    local tx, ty = floor((xs[i] + (xs[i + 1] - xs[i]) * s / steps) / 25), floor((ys[i] + (ys[i + 1] - ys[i]) * s / steps) / 25)
                    if lx and ((lx == 11 and tx == 12) or (lx == 12 and tx == 11)) and (ly <= y1 or ty <= y1) then return true end
                    lx, ly = tx, ty
                end
            end
            return false
        end
        -- 1. the way around: a cliff across the two connectors - around its end, 100 yd further south
        run(halfway(), function(W)
            fake.class = cliff(13)
            W.At(10, 10)
            W.Run({ W.Node(14, 10) }, 3)
            local xs, ys, n, r = shown(W)
            assert(said(W) == "net net - hint" and disp.kind == "ter", "the way of the net with a way around terrain in it: " .. said(W) .. " " .. disp.kind)
            assert(d.searches == 1 and d.found == 1 and d.shown == 1, ("one stretch searched, found, shown: %d %d %d"):format(d.searches, d.found, d.shown))
            assert(Near(xs[1], 262.5) and Near(ys[1], 262.5) and Near(xs[n], 362.5) and Near(ys[n], 262.5), "the list leads from you to the node")
            assert(not crosses(W, 13), "the list shown does not cross the cliff")
            assert(Near(r.yards, 100) and r.points.len > 250, ("the way of the net is 100 yd, the list drawn far longer: %.0f"):format(r.points.len))
            assert(aside(W) > 90, ("up to %.0f yd beside the straight line"):format(aside(W)))
            assert(ns.WaysSource(ns.run) == (L["Path: ridden ways (%d%% guessed)"]):format(50), "the run window's line of the way is what it was")
            -- the faint stretch: the way around, from the end of the first ridden edge to the start of the last
            local st = r.style
            assert(st.n == 1 and Near(st.a[1], 25) and Near(st.b[1], r.points.len - 25), ("faint: the way around - %.1f to %.1f of %.1f"):format(st.a[1] or -1, st.b[1] or -1, r.points.len))
            assert(ns.WaysHint(ns.run), "... most of the rest is estimated")
            -- the arrow: 30 yd ahead on the list
            local ax, ay = arrow()
            along(W, 30)
            local ex, ey = W.Where()
            W.At(10, 10)
            assert(ax and abs(ax - ex) < 0.01 and abs(ay - ey) < 0.01, "the arrow turns to the point 30 yd ahead on the list shown")
            -- riding along the list: the progress goes with you; far from the straight line nothing is taken back
            -- and nothing is asked or searched anew
            local searches, requests, pub = d.searches, diag.requests, r.pub
            local far = 0
            for at = 15, r.points.len - 30, 15 do
                along(W, at)
                advance(0.2)
                local now = W.Read()
                assert(now.state == "net" and abs(now.pos - at) < 0.5, ("at %d yd of the list: the progress is %.1f, the way %s"):format(at, now.pos, now.state))
                local _, y = W.Where()
                if abs(y - 262.5) > far then far = abs(y - 262.5) end
            end
            assert(far > 90 and d.searches == searches and diag.requests == requests and W.Read().pub == pub, ("up to %.0f yd off the straight line: the same list, nothing asked anew"):format(far))
            -- the rest of the way of the net went down with the progress (the search's rule of length reads it)
            local nav = ns.WaysState()
            assert(nav.core.rest < 30 and nav.core.rest > 20 and nav.core.on, ("30 yd before the node: the rest of the way of the net is %.1f yd"):format(nav.core.rest))
        end)
        -- ... more than 25 yd off the list: taken back in this frame, asked anew from where you are
        run(halfway(), function(W)
            fake.class = cliff(13)
            W.At(10, 10)
            W.Run({ W.Node(14, 10) }, 3)
            assert(disp.kind == "ter", "test setup: the way around is shown")
            for at = 15, 105, 15 do
                along(W, at)
                advance(0.2)
            end
            local requests = diag.requests
            along(W, 120, 20)
            advance(0.2)
            assert(W.Read().state == "net" and diag.requests == requests, "20 yd beside the list: it stays")
            along(W, 130, 30)
            local px, py = world()
            ns.WaysArrow(ns.run, px, py)
            assert(W.Read().state == "line" and not TR.any, "30 yd beside the list: taken back in this frame, with everything of the terrain")
            advance(0.5)
            assert(diag.requests == requests + 1, "... and the way is asked for anew from there")
        end)
        -- 2. the 40 yd: the bit from you and one connector together - 39.9 yd: no search; 40 yd: searched
        for _, c in ipairs({ { 14.9, 0 }, { 15, 1 } }) do
            local e = pieces({ { 9, 10 }, { 10, 10 } })
            WAYS.Ride(e, line(11, 14, 10))
            run(e, function(W)
                W.At(10, 10, 0, -c[1])
                W.Run({ W.Node(14, 10) }, 3)
                assert(W.Read().state == "net" and Near(W.Read().yards, c[1] + 100), "test setup: a way from you over the connector: " .. said(W) .. " " .. tostring(W.Read().yards))
                assert(d.searches == c[2] and (disp.kind == "ter") == (c[2] == 1), ("%s yd and a connector of 25 yd: %d searches, shown as %s"):format(c[1], d.searches, disp.kind))
            end)
        end
        -- 3. Codex' mix: 25 yd of a connector and 25 yd of the guessed way back up a fall - the guessed way back
        -- is never searched and does not count: no search, the drawing as before
        do
            local e = pieces(line(10, 11, 10))
            WAYS.Ride(e, { { 12, 10 }, { 12, 11 } })
            WAYS.Piece(e, 13, 10, -1, 0, { falls = 1 })
            WAYS.Ride(e, line(13, 15, 10))
            run(e, function(W)
                fake.class = cliff(13)
                W.At(10, 10)
                W.Run({ W.Node(15, 10) }, 3)
                local r = W.Read()
                assert(r.state == "net" and Near(r.yards, 125), "test setup: the way over the connector and up the fall: " .. said(W))
                assert(r.style.n == 1 and Near(r.style.b[1] - r.style.a[1], 50), "test setup: 50 yd of it are estimated (and faint)")
                assert(d.searches == 0 and disp.kind == "thread" and not TR.cur, "25 yd connector + 25 yd guessed way back: no search: " .. d.searches)
            end)
        end
        -- 4. several gaps (F2.1 R2-M5): three stretches of two connectors each. The nearest first; two are open at
        -- the most; the third moves up by itself; every one found comes into the one list
        do
            local e = pieces(line(10, 11, 10))
            for _, x in ipairs({ 12, 15, 18 }) do
                WAYS.Ride(e, { { x, 10 }, { x, 11 } })
                WAYS.Ride(e, line(x + 1, x + 2, 10))
            end
            run(e, function(W)
                local most, firstWait, order = 0, nil, {}
                local step = T.Step
                T.Step = function(S, budget)
                    local open, wait = TR.Count()
                    if open > most then most = open end
                    firstWait = firstWait or wait
                    if order[#order] ~= TR.cur then order[#order + 1] = TR.cur end
                    return step(S, budget)
                end
                W.At(10, 10)
                local ok, err = pcall(function()
                    W.Run({ W.Node(20, 10) }, 4)
                end)
                T.Step = step
                assert(ok, err)
                local r = W.Read()
                assert(r.state == "net" and Near(r.yards, 250) and disp.kind == "ter", "test setup: the way over three gaps: " .. said(W))
                assert(TR.nsec == 3 and d.searches == 3 and d.found == 3 and d.shown == 3, ("three stretches, each searched once and shown: %d %d %d %d"):format(TR.nsec, d.searches, d.found, d.shown))
                assert(most == 2 and firstWait == 1, ("two open at the most, the third waiting: %d, %s"):format(most, tostring(firstWait)))
                assert(order[1] == TR.secs[1] and order[2] == TR.secs[2] and order[3] == TR.secs[3] and #order == 3, "searched in their order: the nearest first")
                assert(TR.secs[1].job < TR.secs[2].job and TR.secs[2].job < TR.secs[3].job, "each with its own running number")
                assert(d.displaced == 0)
                -- (free ground: the list is as long as the way)
                assert(Near(r.points.len, 250), "free ground: the ways around are the straight stretches: " .. r.points.len)
            end)
            -- ... one of them fails (a cliff from top to bottom at the first gap): its stretch stays as it was, the
            -- others are shown; standing, it is not tried again
            run(e, function(W)
                fake.class = cliff(133)
                Core.ter.SECONDS = 1000
                W.At(10, 10)
                W.Run({ W.Node(20, 10) }, 4)
                local r = W.Read()
                assert(r.state == "net" and disp.kind == "ter", "test setup: the way over three gaps: " .. said(W))
                assert(d.searches == 3 and d.exhausted == 1 and d.found == 2 and d.shown == 2, ("the first gap has no way around, the others are shown: %d %d %d %d"):format(d.searches, d.exhausted, d.found, d.shown))
                assert(TR.secs[1].state == "failed" and crosses(W, 133), "the first stretch is drawn as it was: straight over the cliff")
                advance(3)
                assert(d.searches == 3, "standing: not tried again")
            end)
        end
        -- 4b. (Codex' build check M1) nine gaps on one way of 700 yd: no upper bound to the stretches of a way - all
        -- nine are searched one after the other, two open at the most, and all nine are shown
        do
            local e = pieces(line(10, 11, 10))
            for x = 12, 36, 3 do
                WAYS.Ride(e, { { x, 10 }, { x, 11 } })
                WAYS.Ride(e, line(x + 1, x + 2, 10))
            end
            run(e, function(W)
                local most, order = 0, {}
                local step = T.Step
                T.Step = function(S, budget)
                    local open = TR.Count()
                    if open > most then most = open end
                    if order[#order] ~= TR.cur then order[#order + 1] = TR.cur end
                    return step(S, budget)
                end
                W.At(10, 10)
                local ok, err = pcall(function()
                    W.Run({ W.Node(38, 10) }, 8)
                end)
                T.Step = step
                assert(ok, err)
                local r = W.Read()
                assert(r.state == "net" and Near(r.yards, 700) and disp.kind == "ter", "test setup: the way over nine gaps: " .. said(W))
                assert(TR.nsec == 9 and d.searches == 9 and d.found == 9 and d.shown == 9, ("nine stretches, each searched once and shown: %d %d %d %d"):format(TR.nsec, d.searches, d.found, d.shown))
                assert(most == 2 and #order == 9, ("two open at the most, searched one after the other: %d open, %d searches in a row"):format(most, #order))
                for i = 1, 9 do
                    assert(order[i] == TR.secs[i] and TR.secs[i].state == "found", "searched in their order, each found: " .. i)
                    assert(i == 1 or TR.secs[i - 1].job < TR.secs[i].job, "each with its own running number")
                end
                assert(Near(r.points.len, 700), "free ground: the one list is as long as the way: " .. r.points.len)
            end)
        end
        -- 5. the squares still being unpacked when the thread is shown: the thread stays, no failure; ready: searched
        run(halfway(), function(W)
            fake.class = cliff(13)
            fake.ready = false
            W.At(10, 10)
            W.Run({ W.Node(14, 10) }, 3)
            assert(disp.kind == "thread" and d.searches == 0 and TR.loading == Z and d.exhausted + d.limit + d.time == 0, "not unpacked yet: the thread, a section waiting, no failure")
            ready()
            advance(1)
            assert(disp.kind == "ter" and d.searches == 1, "ready: searched once, shown")
        end)
        -- 6. the option off while a way around is shown: the thread again in that frame; on again: the way around
        run(halfway(), function(W)
            fake.class = cliff(13)
            W.At(10, 10)
            W.Run({ W.Node(14, 10) }, 3)
            assert(disp.kind == "ter", "test setup")
            local gen = ns.WaysState().core.gen
            db.routeTerrainOff = true
            ns.WaysTerrainChanged()
            local r = W.Read()
            assert(r.state == "net" and disp.kind == "thread" and not TR.any and Near(r.points.len, 100), "the option off: the thread of the same way, at once")
            assert(crosses(W, 13) and r.style.n == 1 and Near(r.style.b[1] - r.style.a[1], 50), "... drawn as before the terrain: straight, its 50 yd faint")
            db.routeTerrainOff = nil
            ns.WaysTerrainChanged()
            advance(1)
            assert(disp.kind == "ter" and ns.WaysState().core.gen == gen and d.searches == 2, "on again: searched for the same way, shown")
        end)
        -- 7. another target shortly before a search is done, the generation: nothing of the old search is shown
        run(halfway(), function(W)
            fake.class = cliff(60)
            W.Clock("build")
            W.At(10, 10)
            W.Run({ W.Node(14, 10) }, 0)
            -- (step by step until the search is going on)
            local guard = 0
            while not TR.cur do
                advance(0.02)
                guard = guard + 1
                assert(guard < 500, "the search never begins")
            end
            local pub = ns.WaysRead(ns.run).pub
            ns.StopRun(true)
            assert(not TR.any and not TR.cur and d.discarded == 1 and d.found == 0, "the run's end: the search is dropped")
            advance(1)
            assert(d.shown == 0, "... nothing of it was ever shown")
        end)
    elseif part == "withdraw" then
        -- (F2 §3; Codex M3) what frees a step, and what happens when it is taken away
        local disp = ns.WaysDisplay()
        -- the way: 25 yd ridden, two connectors, 25 yd ridden (row 10). A cliff from top to bottom between the
        -- columns 11 and 12 and between 12 and 13: no way around. A crossing in row 20: pieces (11,20) -> (12,20)
        -- -> (13,20), ridden eastwards - your own, or shared ones
        local function way()
            local e = pieces(line(10, 11, 10))
            WAYS.Ride(e, { { 12, 10 }, { 12, 11 } })
            WAYS.Ride(e, line(13, 14, 10))
            return e
        end
        local function cliffs(x, y, dx, dy, qx, qy)
            if (x <= 11 and qx >= 12) or (x >= 12 and qx <= 11) or (x <= 12 and qx >= 13) or (x >= 13 and qx <= 12) then return C.blocked end
        end
        -- 1. no crossing: no way around - the drawing as before
        run(way(), function(W)
            fake.class = cliffs
            Core.ter.SECONDS = 1000
            W.At(10, 10)
            W.Run({ W.Node(14, 10) }, 3)
            assert(W.Read().state == "net" and disp.kind == "thread" and d.exhausted == 1 and d.found == 0, "the cliffs without a crossing: no way around: " .. disp.kind)
        end)
        -- 2. your own ridden crossing frees exactly its steps: the way around leads over it. "Use shared ways" off
        -- changes nothing of it
        do
            local e = way()
            WAYS.Ride(e, line(11, 13, 20))
            run(e, function(W)
                fake.class = cliffs
                Core.ter.SECONDS = 1000
                W.At(10, 10)
                W.Run({ W.Node(14, 10) }, 3)
                local xs, ys, n, r = shown(W)
                assert(disp.kind == "ter" and d.found == 1 and TR.secs[1].usedNet, "your own crossing: the way around leads over it")
                local low = 0
                for i = 1, n do if ys[i] > low then low = ys[i] end end
                assert(Near(low, 512.5), ("the list goes down to the crossing's row: %.1f"):format(low))
                local pub = r.pub
                db.waysUseOff = true
                advance(0.5)
                assert(W.Read().state == "net" and disp.kind == "ter" and W.Read().pub == pub, "shared ways off: your own crossing carries, the list stays")
            end)
            -- ... and it frees its own direction only: the way back west over the same pieces is the regular way
            -- back (ridden without a fall: known) - a crossing ridden with falls, twice, leads down only
            local f = way()
            WAYS.Piece(f, 11, 20, 1, 0, { falls = 2, count = 2 })
            WAYS.Piece(f, 12, 20, 1, 0, { falls = 2, count = 2 })
            run(f, function(W)
                fake.class = cliffs
                Core.ter.SECONDS = 1000
                -- from west to east: down the falls - found
                W.At(10, 10)
                W.Run({ W.Node(14, 10) }, 3)
                assert(disp.kind == "ter" and d.found == 1, "down the two falls eastwards: the way around leads over them")
                ns.StopRun(true)
                -- from east to west: up the falls - nothing leads there
                for k in pairs(d) do d[k] = 0 end
                W.At(14, 10)
                W.Run({ W.Node(10, 10) }, 3)
                -- ((0.2.6-t2) a kind of step starts at 8 pieces now and grows from there: the search to its limit takes
                -- some frames more of the mock's)
                for _ = 1, 40 do
                    if d.limit > 0 then break end
                    advance(0.5)
                end
                -- (the east side has more than 8,000 squares: the search ends at its limit)
                assert(W.Read().state == "net" and d.searches == 1 and d.limit == 1 and d.found == 0 and disp.kind == "thread", ("westwards the falls free nothing: %d searches, %d at the limit, %s"):format(d.searches, d.limit, disp.kind))
            end)
        end
        -- 3. Codex' counter-probe: the crossing is a shared one let in. Taken away after the list is shown ("Use
        -- shared ways" off): the way, with the way around, is gone in the frame that reads it; the net is your
        -- own again, the stretch is searched again and has no way around
        run(way(), function(W)
            fake.class = cliffs
            Core.ter.SECONDS = 1000
            put(11, 20, 1, 0)
            put(12, 20, 1, 0)
            W.At(10, 10)
            W.Run({ W.Node(14, 10) }, 3)
            assert(disp.kind == "ter" and d.found == 1 and TR.secs[1].usedNet and select(1, ns.WaysShared()) > 0, "the shared crossing: the way around leads over it")
            db.waysUseOff = true
            assert(W.Read().state == "line" and not TR.any and disp.kind ~= "ter", "shared ways off: gone with the first read, in that frame")
            advance(3)
            assert(W.Read().state == "net" and disp.kind == "thread" and d.exhausted == 1 and d.found == 1, ("your own net again: the stretch has no way around: %s, %d exhausted"):format(disp.kind, d.exhausted))
        end)
        -- ... taken away while the search goes on: the search ends, nothing of it is shown
        run(way(), function(W)
            fake.class = cliffs
            Core.ter.SECONDS = 1000
            put(11, 20, 1, 0)
            put(12, 20, 1, 0)
            W.Clock("build")
            W.At(10, 10)
            W.Run({ W.Node(14, 10) }, 0)
            local guard = 0
            while not TR.cur do
                advance(0.02)
                guard = guard + 1
                assert(guard < 500, "the search never begins")
            end
            local job = TR.S.job
            db.waysUseOff = true
            W.Read()
            assert(not TR.cur and not TR.any and d.discarded + d.stale == 1 and d.found == 0, "shared ways off during the search: it is ended")
            advance(3)
            assert(d.shown == 0 and disp.kind == "thread" and d.exhausted == 1, "... nothing of it was shown; searched again in your own net: no way around")
        end)
        -- 4. a new revision of the net while a way around that leads over an edge of the net is shown: shown no
        -- more in that frame, searched again
        do
            local e = way()
            WAYS.Ride(e, line(11, 13, 20))
            run(e, function(W)
                fake.class = cliffs
                Core.ter.SECONDS = 1000
                W.At(10, 10)
                W.Run({ W.Node(14, 10) }, 3)
                assert(disp.kind == "ter" and TR.secs[1].usedNet, "test setup: the way around over your own crossing")
                -- (the step that takes a new net into use says so: TR.NetChanged)
                local pub = W.Read().pub
                TR.NetChanged()
                assert(disp.kind == "thread" and W.Read().pub == pub + 1 and not TR.secs[1].vis and TR.secs[1].state == "open", "a new revision: the thread again at once, the stretch open for a new search: " .. disp.kind)
                advance(1)
                assert(disp.kind == "ter" and d.searches == 2 and d.found == 2, "... searched again, shown again")
                -- ... and the whole of it: 50 new pieces, the ordinary new build
                local _, net = ns.WaysState()
                local rev, seen = net.rev, nil
                for _ = 1, 50 do ns.PathsChanged(Z, "new") end
                local guard = 0
                while net.rev == rev do
                    advance(0.02)
                    guard = guard + 1
                    assert(guard < 500, "the net is never built anew")
                end
                assert(d.searches >= 1 and d.shown == 1, "test setup")
                advance(3)
                assert(W.Read().state == "net" and disp.kind == "ter" and d.searches >= 3 and d.found >= 3, ("the new build: searched again, shown again: %s, %d searches, %d found"):format(disp.kind, d.searches, d.found))
            end)
        end
    elseif part == "arrow" then
        -- (F2.1 R2-M1, F2.2 R3-M1, F2.3 R4-M1; Codex round 5; Nachtrag 2 N1) the arrow's end: the node itself only
        -- while the point 30 yd ahead lies on the last bit to the node AND on the last straight piece of the drawing
        local disp = ns.WaysDisplay()
        local rad = math.rad
        -- a list drawn from pieces { length, turn in degrees before it } (left: negative), from (x0, y0) eastwards
        local function list(x0, y0, parts, tail)
            local v = { wx = { x0 }, wy = { y0 }, cum = { 0 }, n = 1, len = 0, tail = tail or 0 }
            local dir = 0
            for _, p in ipairs(parts) do
                dir = dir + rad(p[2] or 0)
                local n = v.n + 1
                v.wx[n], v.wy[n] = v.wx[n - 1] + p[1] * math.cos(dir), v.wy[n - 1] + p[1] * math.sin(dir)
                v.cum[n] = v.cum[n - 1] + p[1]
                v.n, v.len = n, v.cum[n]
            end
            return v
        end
        local function straight(parts) return (TR.Straight(list(0, 0, parts))) end
        -- 1. the last straight piece of a list
        assert(Near(straight({ { 100 } }), 100) and Near(straight({ { 60 }, { 40 } }), 100), "a straight line: all of it")
        assert(Near(straight({ { 60 }, { 40, 90 } }), 40) and Near(straight({ { 60 }, { 40, -90 } }), 40), "a corner: from the corner on")
        assert(Near(straight({ { 60 }, { 40, 10 } }), 40), "a turn of exactly 10 degrees ends it")
        assert(Near(straight({ { 60 }, { 40, 9.9 } }), 100), "a turn of 9.9 degrees does not")
        -- two turns far apart: summed up - 6 + 6 degrees: from the one further from the node on
        assert(Near(straight({ { 50 }, { 300, 6 }, { 40, 6 } }), 340), "6 and 6 degrees, 300 yd apart: the sum ends it at the second from the node")
        assert(Near(straight({ { 50 }, { 300, 6 }, { 40, -6 } }), 340), "... left and right the same: the turns are summed up, not the direction")
        assert(Near(straight({ { 50 }, { 300, 4 }, { 40, 4 } }), 390), "4 and 4 degrees: within the 10")
        -- an arc counts as a whole: 30 degrees in four pieces (turns of 7.5 degrees, 5 yd apart) - the straight
        -- piece begins at the arc's end, although the last turn alone is below 10 degrees
        for _, sign in ipairs({ 1, -1 }) do
            local t = 7.5 * sign
            assert(Near(straight({ { 250 }, { 5, t }, { 5, t }, { 5, t }, { 35, t } }), 35), "a 30 degree arc of four pieces: the straight piece begins behind all of it")
            -- ... an arc of 8 degrees in all is no bend
            assert(Near(straight({ { 250 }, { 5, 2 * sign }, { 5, 2 * sign }, { 5, 2 * sign }, { 35, 2 * sign } }), 300), "an arc of 8 degrees in all: straight")
        end
        -- a zero piece and a point twice change nothing
        assert(Near(straight({ { 60 }, { 0, 90 }, { 40 } }), 40), "a piece of no length: the turn is the one between its neighbours")
        -- a long list: the look ends after 32 points
        local many = {}
        for i = 1, 100 do many[i] = { 3 } end
        local st, pts = TR.Straight(list(0, 0, many))
        assert(pts <= 33 and Near(st, 96), ("a hundred points in a row: looked at %d, straight from there: %s"):format(pts, tostring(st)))
        -- 2. Codex' arcs on the arrow itself: a way of 300 yd east, drawn with a 30 degree arc of four pieces from
        -- 250 to 265 yd and a last straight piece of 35 yd; the last bit to the node counts as 60 yd. The point 30
        -- yd ahead before the arc, in its middle, on its last piece: the arrow turns to the point; at the start
        -- of the straight piece and on it: to the node
        for _, sign in ipairs({ 1, -1 }) do
            run(pieces(line(10, 22, 10)), function(W)
                W.At(10, 10)
                W.Run({ W.Node(22, 10) }, 2)
                assert(W.Read().state == "net" and Near(W.Read().yards, 300), "test setup: a ridden way of 300 yd")
                local t = 7.5 * sign
                local px, py = world()
                local v = list(px, py, { { 250 }, { 5, t }, { 5, t }, { 5, t }, { 35, t } }, 60)
                ns.WaysPublishDisplay(v, "centre")
                assert(Near(disp.tail, 35), "the arrow's end on this drawing: the last 35 yd: " .. tostring(disp.tail))
                local function at(pos)
                    W.At(10, 10, pos, 0)
                    advance(0.2)
                    local wx, wy = world()
                    return ns.WaysArrow(ns.run, wx, wy)
                end
                local gen = ns.WaysState().core.gen
                for pos = 20, 180, 20 do at(pos) end
                for _, c in ipairs({ { 200, "before the old last bit", true }, { 215, "before the arc", true }, { 227, "in the middle of the arc", true },
                    { 232, "on the arc's last piece", true }, { 234.9, "at the end of the arc's last piece", true }, { 235, "at the start of the last straight piece", false },
                    { 250, "on the last straight piece", false } }) do
                    local ax, ay = at(c[1])
                    assert(ns.WaysState().core.gen == gen and disp.buf == v, "test setup: the way and its drawing are still the ones")
                    assert((ax ~= nil) == c[3], ("%s arc, the point 30 yd ahead %s (%s yd): the arrow turns to %s"):format(sign == 1 and "right" or "left", c[2], c[1] + 30, ax and "the point" or "the node"))
                    if ax then
                        -- (the point lies on the drawing, 30 yd ahead)
                        local s = 1
                        while s < v.n - 1 and v.cum[s + 1] < c[1] + 30 do s = s + 1 end
                        local f = (c[1] + 30 - v.cum[s]) / (v.cum[s + 1] - v.cum[s])
                        assert(abs(ax - (v.wx[s] + f * (v.wx[s + 1] - v.wx[s]))) < 1e-3 and abs(ay - (v.wy[s] + f * (v.wy[s + 1] - v.wy[s]))) < 1e-3, "the point lies on the drawing")
                    end
                end
            end, { centre = true })
        end
        -- 3. without any terrain (N1: the rule holds always - the option off as well): a real way with its thread,
        -- a corner at the last square's middle, the last bit to the node 24 yd. The thread leaves that bit straight
        -- (it is never drawn round: the last square's middle is fixed), so the last straight piece is the last
        -- bit and the arrow's end is where it was before T2 - TR.cut counts the drawings where it is not
        for _, off in ipairs({ false, true }) do
            run(pieces(line(10, 20, 10)), function(W)
                db.routeTerrainOff = off or nil
                local cut = TR.cut
                W.At(10, 10)
                W.Run({ W.Node(20, 10, 0, 24) }, 3)
                local r = W.Read()
                assert(r.state == "net" and disp.kind == "thread" and Near(r.points.tail, 24), "test setup: the thread of a way with a last bit of 24 yd: " .. disp.kind)
                assert(Near(disp.tail, 24) and TR.cut == cut, ("the option %s: the arrow's end is the last bit, as before: %s"):format(off and "off" or "on", tostring(disp.tail)))
                local len = r.points.len
                for at = 15, len - 24 - 31, 15 do
                    W.At(10, 10, at, 0)
                    advance(0.2)
                end
                W.At(10, 10, len - 24 - 31, 0)
                advance(0.2)
                assert(arrow() ~= nil, "the point 30 yd ahead before the last bit: the arrow turns to the point")
                W.At(10, 10, len - 24 - 29, 0)
                advance(0.2)
                assert(arrow() == nil and W.Read().state == "net", "the point in the last bit: the node, as before")
            end)
        end
    elseif part == "ride" then
        -- (F2 §6, the order's first acceptance) Codex' Hyjal probe through all of S1: the real squares of Hyjal
        -- (2482) under a run from square (42,55) to (85,55) - the way around is found, the maps' dots and the
        -- arrow are on the same list, riding it the progress goes along and nothing is taken back
        run({}, function(W)
            local Dt = assert(GathercraftTerrainData, "no terrain data")
            local z = assert(Dt.zones[2482], "Hyjal's block")
            local size, clock = HBD.GetZoneSize, ns.TerrainClock
            HBD.GetZoneSize = function(self, m)
                if m == 2482 then return z.yw, z.yh end
                return size(self, m)
            end
            ns.TerrainClock = function() return 0 end
            local ok, err = pcall(function()
                assert(keep.request(2482), "Hyjal is not taken")
                local n = 0
                while not keep.ready(2482) do
                    n = n + 1
                    assert(n < 100000)
                    ns.TerrainTick()
                end
            end)
            HBD.GetZoneSize, ns.TerrainClock = size, clock
            assert(ok, err)
            fake.class = function(x, y, dx, dy)
                local c = keep.class(2482, x, y, dirOf(dx, dy))
                if c == nil then return C.blocked end
                return c
            end
            WorldMapFrame:Show()
            W.At(42, 55)
            W.Run({ W.Node(85, 55) }, 4)
            local xs, ys, n, r = shown(W)
            assert(said(W) == "net terrain - hint", "Hyjal: the way around is shown: " .. said(W))
            assert(d.searches == 1 and d.found == 1 and d.pops == 625, ("one search, found after 625 squares: %d, %d"):format(d.searches, d.pops))
            local side = aside(W)
            assert(r.points.len > 1100 and side > 25, ("the list is longer than the 1075 yd straight and leaves the straight line: %.0f yd, %.0f yd aside"):format(r.points.len, side))
            env.note("MEASURE T2 Hyjal ride", ("(42,55) to (85,55): a list of %d points, %.0f yd (the straight line: 1075 yd), up to %.0f yd beside it"):format(n, r.points.len, side))
            -- every piece of the list makes only steps the squares allow
            local S = T.New()
            T.Start(S, 42, 55, 85, 55, function(x, y, dir) return keep.class(2482, x, y, dir) end)
            local lx, ly
            for i = 1, n - 1 do
                local len = sqrt((xs[i + 1] - xs[i]) ^ 2 + (ys[i + 1] - ys[i]) ^ 2)
                local steps = math.max(1, math.ceil(len * 2))
                for s = 0, steps do
                    local tx, ty = floor((xs[i] + (xs[i + 1] - xs[i]) * s / steps) / 25), floor((ys[i] + (ys[i + 1] - ys[i]) * s / steps) / 25)
                    if lx and (tx ~= lx or ty ~= ly) then
                        assert(abs(tx - lx) <= 1 and abs(ty - ly) <= 1, "test: a square was passed over")
                        local c = keep.class(2482, lx, ly, dirOf(tx - lx, ty - ly))
                        assert(c ~= nil and c ~= C.blocked, ("the list makes a blocked step from %d,%d to %d,%d"):format(lx, ly, tx, ty))
                    end
                    lx, ly = tx, ty
                end
            end
            -- the maps' dots: placed along this list, all of them faint
            advance(1)
            local dotsW, dotsM, wh = ns.RouteWaysHead()
            assert(not wh.job and wh.pub == r.pub and wh.n - wh.first + 1 >= 10, "the maps' dots are placed for this list")
            for i = wh.first, wh.n do
                assert(dotsW[i].pale and dotsM[i].pale and dotsW[i].arc <= r.points.len, "a dot of the way around that is not faint, or beyond the list")
            end
            -- the arrow and the progress, riding the whole of it
            local searches, pub = d.searches, r.pub
            local far = 0
            for at = 20, r.points.len - 40, 20 do
                along(W, at)
                advance(0.2)
                local now = W.Read()
                assert(now.state == "net" and abs(now.pos - at) < 0.5 and now.pub == pub, ("at %d yd of the list: the progress is %.1f, the way %s"):format(at, now.pos, now.state))
                local ax, ay = arrow()
                if at + 30 < r.points.len - r.points.tail then
                    along(W, at + 30)
                    local ex, ey = W.Where()
                    along(W, at)
                    assert(ax and abs(ax - ex) < 0.01 and abs(ay - ey) < 0.01, ("at %d yd: the arrow turns to the point 30 yd ahead on the list"):format(at))
                end
                local _, y = W.Where()
                if abs(y - 1387.5) > far then far = abs(y - 1387.5) end
            end
            assert(far > 25 and d.searches == searches, ("ridden up to %.0f yd beside the straight line: nothing taken back, nothing searched anew"):format(far))
        end)
    elseif part == "budget" then
        -- (F2 §4, F2.1 R2-M5; Nachtrag 2 part A) the terrain's work in S1's frame, and Terrain.lua's loader in it
        local FRAME, RESERVE, STEP = ns.WaysLimits()
        assert(FRAME == 1.0 and RESERVE == 0.25 and STEP == 0.25, "S1's frame, its reserve and a step's limit")
        -- 1. every step of the terrain's work is a step of S1's frame: by the clock of the steps (250 pieces of
        -- work a step) none is longer than 0.25 ms, no frame of S1 above 1.0 ms - a search over many frames
        run({}, function(W)
            fake.class = wall(150, 0, 133)
            Core.ter.SECONDS = 1000
            W.Clock("build")
            TR.S = T.New() -- (a search's lists as at the first search of a session: they get their length in steps)
            local kinds, longest, frames = {}, 0, {}
            local mark = Core.mark
            Core.mark = function(kind, used, ms)
                if kind and kind >= 210 and kind <= 216 then
                    kinds[kind] = (kinds[kind] or 0) + 1
                    if ms > longest then longest = ms end
                    frames[GetTime()] = true
                end
            end
            local peak0 = diag.peak
            diag.peak = 0
            W.At(100, 60)
            local ok, err = pcall(function() W.Run({ W.Node(160, 60) }, 6) end)
            Core.mark = mark
            assert(ok, err)
            local nframes = 0
            for _ in pairs(frames) do nframes = nframes + 1 end
            assert(d.limit == 1 and d.pops == 8000, "test setup: a search to its limit")
            assert(kinds[211] and kinds[211] > 100 and kinds[212] and nframes > 20, ("the search's steps and the steps for its lists' lengths, over many frames: %s, %s, %d frames"):format(tostring(kinds[211]), tostring(kinds[212]), nframes))
            assert(longest <= STEP + 1e-9, ("the longest step of the terrain's work: %.3f ms"):format(longest))
            assert(diag.peak <= FRAME + 1e-9, ("S1's largest frame: %.3f ms"):format(diag.peak))
            env.note("MEASURE T2 budget", ("a search to its limit (8,000 squares): %d steps of the search in %d frames, the longest step %.3f ms, S1's largest frame %.3f ms (the clock of the steps)"):format(kinds[211], nframes, longest, diag.peak))
            diag.peak = math.max(diag.peak, peak0)
        end)
        -- ... a search found: the way back, the smoothing, the world points and the list each a kind of step
        run({}, function(W)
            fake.class = wall(20, 0, 60)
            W.Clock("build")
            local kinds = {}
            local mark = Core.mark
            Core.mark = function(kind) if kind and kind >= 210 and kind <= 216 then kinds[kind] = true end end
            W.At(10, 10)
            local ok, err = pcall(function() W.Run({ W.Node(30, 10) }, 4) end)
            Core.mark = mark
            assert(ok, err)
            assert(d.found == 1 and kinds[211] and kinds[213] and kinds[214] and kinds[215] and kinds[216], "the search, the way back, the smoothing, the world points, the list: kinds of step of their own")
        end)
        -- 2. S1 goes first: while a way is asked for, a build goes on or a thread is made, the terrain's search
        -- waits - and its 2 s do not run meanwhile
        do
            local e = pieces(line(10, 11, 10))
            WAYS.Ride(e, { { 12, 10 }, { 12, 11 } })
            WAYS.Ride(e, line(13, 14, 10))
            run(e, function(W)
                fake.class = function(x, y, dx, dy, qx, qy)
                    if ((x == 11 and qx == 12) or (x == 12 and qx == 11)) and (y <= 60 or qy <= 60) then return C.blocked end
                end
                W.Clock("build")
                local order = {}
                local mark = Core.mark
                Core.mark = function(kind)
                    if kind and kind >= 0 then
                        local group = (kind >= 210 and kind <= 216) and "terrain" or (kind == 204 and "thread" or ((kind >= 100 and kind < 210 or kind > 1000 and kind % 1000 >= 100) and "request" or "other"))
                        if order[#order] ~= group then order[#order + 1] = group end
                    end
                end
                W.At(10, 10)
                local ok, err = pcall(function() W.Run({ W.Node(14, 10) }, 4) end)
                Core.mark = mark
                assert(ok, err)
                local text = table.concat(order, " ")
                local first = text:find("terrain", 1, true)
                assert(first and d.found == 1, "test setup: the stretch was searched: " .. text)
                assert(text:sub(1, first - 1):find("thread", 1, true), "the terrain's work begins after the way's thread: " .. text)
            end)
        end
        -- 3. Terrain.lua's loader (Nachtrag 2 A): driven by S1's work frame alone while a run uses S1 - once a
        -- frame, after S1's own steps, until a deadline on S1's clock: what is left of the 0.75 ms, or 1.25 ms of
        -- its own when S1 had nothing to do in that frame. (Terrain.lua has no such functions yet: the test's.)
        run({}, function(W)
            local calls, driver, lastStep = {}, nil, -1
            ns.TerrainSetDriver = function(on) driver = on end
            fake.spend = 10
            ns.TerrainStep = function(deadline)
                local now = ns.WaysNow()
                calls[#calls + 1] = { frame = GetTime(), room = deadline - now, afterS1 = lastStep == GetTime(), sum = select(2, ns.WaysDiag()) }
                -- (it works until its deadline, or less)
                local room = deadline - now
                W.extra = W.extra + (room < fake.spend and room or fake.spend)
                return true
            end
            fake.class = wall(150, 0, 133)
            Core.ter.SECONDS = 1000
            W.Clock("build")
            local late = false
            local mark = Core.mark
            Core.mark = function(kind)
                if kind and kind >= 0 then
                    lastStep = GetTime()
                    if calls[#calls] and calls[#calls].frame == GetTime() then late = true end
                end
            end
            diag.peak = 0
            W.At(100, 60)
            local ok, err = pcall(function()
                W.Run({ W.Node(160, 60) }, 1)
                assert(driver == true, "a run uses S1: its work frame drives the loader")
                assert(TR.cur, "test setup: the search is going on")
            end)
            if ok then
                ok, err = pcall(function()
                    -- while S1 works: one call a frame, after S1's steps, with what is left of its frame
                    local busy = 0
                    for i = 2, #calls do
                        assert(calls[i].frame ~= calls[i - 1].frame, "two calls of the loader in one frame")
                        if calls[i].afterS1 then
                            busy = busy + 1
                            assert(calls[i].room > 0 and calls[i].room <= FRAME - RESERVE - calls[i].sum + 1e-9, ("S1 worked: the loader gets what is left of the frame: %.3f ms after %.3f"):format(calls[i].room, calls[i].sum))
                        end
                    end
                    assert(busy > 5 and not late, ("the loader's turn comes after S1's steps (%d frames), never before one"):format(busy))
                    assert(diag.peak <= FRAME - RESERVE + 1e-9, ("S1's frame with the loader in it stays below the 0.75 ms: %.3f"):format(diag.peak))
                    -- S1 has nothing to do (the search is over, you stand): the loader's own 1.25 ms, not counted as S1's
                    W.Clock("fast")
                    advance(3)
                    assert(not TR.cur, "test setup: the search is over")
                    local n = #calls
                    diag.peak = 0
                    advance(1)
                    assert(#calls > n + 5, "the work frame goes on driving the loader while the run lasts")
                    local alone = 0
                    for i = n + 1, #calls do
                        assert(calls[i].frame ~= calls[i - 1].frame, "two calls of the loader in one frame")
                        if not calls[i].afterS1 then
                            alone = alone + 1
                            assert(Near(calls[i].room, 1.25), ("S1 idle: the loader's own portion: %.3f ms"):format(calls[i].room))
                        end
                    end
                    assert(alone > 5 and diag.peak < 0.5, ("... and its time is not S1's: %d frames, S1's largest frame %.3f ms"):format(alone, diag.peak))
                    -- the run's end: the loader is on its own again
                    n = #calls
                    ns.StopRun(true)
                    assert(driver == false, "the run's end: the loader's own frame call again")
                    advance(1)
                    assert(#calls == n, "... and S1 calls it no more")
                end)
            end
            Core.mark = mark
            assert(ok, err)
        end)
        -- ... without the two functions nothing is driven and the work frame rests when S1 is idle (the state of
        -- Terrain.lua today)
        run({}, function(W)
            W.At(10, 10)
            W.Run({ W.Node(30, 10) }, 3)
            local _, _, _, _, _, _, work = ns.WaysState()
            assert(not TR.driver and not work:IsShown(), "no ns.TerrainStep: no driver, the work frame hidden when idle")
        end)
    elseif part == "texts" then
        -- (the order's parts 8 and 9; Nachtrag 1) the player's text, the option's switch, the diagnosis
        local key = "Path: estimated way around terrain"
        -- 1. the run window's line in every language: there, its own, promising no more than an estimate - and no
        -- wider than the line about the estimated way that stands under it
        local function width(text)
            local px = 0
            for c in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do px = px + (#c >= 3 and 11 or 6) end
            return px
        end
        local langs = 0
        local most = width(ns.Locales.deDE["Way to the current target is mostly estimated."])
        for lang, dict in pairs(ns.Locales) do
            langs = langs + 1
            local text = dict[key]
            assert(type(text) == "string" and text ~= "" and text ~= key, lang .. " lacks: " .. key)
            assert(width(text) <= most, ("%s: the line is too wide: %d px (%d)"):format(lang, width(text), most))
            assert(not text:find("%d"), lang .. ": the text names a number")
        end
        assert(langs >= 9 and width(key) <= most, "the translations: " .. langs)
        for _, word in ipairs({ "estimated" }) do assert(key:find(word, 1, true), "the English text says that the way is " .. word) end
        -- 2. the switch: it stays on Alerts (the page of S1's own switch has 8 px left, a row needs 26); switched,
        -- what the terrain shows goes and comes at once; dimmed and not to be clicked while S1's switch is off
        local src = io.open(env.root .. "/Options.lua"):read("*a")
        run({}, function(W)
            fake.class = wall(20, 0, 14)
            W.At(10, 10)
            W.Run({ W.Node(30, 10) }, 3)
            assert(W.Read().state == "net" and TR.shownDirect, "test setup: a way around is shown")
            ns.ToggleOptions()
            local used = ns.OptionsUsedHeight()
            assert(used.sync and 440 - used.sync < 26, ("the page of S1's switch has no room for a row of 26 px: %s of 440 px used"):format(tostring(used.sync)))
            local cb
            for _, f in ipairs(env.allFrames) do
                if f.label and f.label.GetText and f.label:GetText() == L["Route around terrain (estimated)"] then cb = f end
            end
            assert(cb and cb.dim, "the switch, with its rule for being dimmed")
            cb:SetChecked(false)
            cb.__scripts.OnClick(cb)
            assert(db.routeTerrainOff == true and W.Read().state == "line" and not TR.any, "switched off: the way around is gone at once")
            cb:SetChecked(true)
            cb.__scripts.OnClick(cb)
            advance(2)
            assert(db.routeTerrainOff == nil and W.Read().state == "net" and TR.shownDirect, "switched on: the way around again")
            assert(cb.__alpha == 1 and cb.label.__alpha == 1, "S1's switch on: not dimmed")
            -- (S1's own switch, clicked)
            local main
            for _, f in ipairs(env.allFrames) do
                if f.label and f.label.GetText and f.label:GetText() == L["Route line and arrow follow your ridden paths"] then main = f end
            end
            assert(main, "S1's switch")
            main:SetChecked(false)
            main.__scripts.OnClick(main)
            assert(db.routeWaysOff == true, "test setup: S1's switch is off")
            assert(cb.__alpha == 0.4 and cb.label.__alpha == 0.4, "S1's switch off: the terrain's switch is dimmed")
            assert(not TR.Enabled(), "... and the terrain is not used, whatever its own switch says")
            main:SetChecked(true)
            main.__scripts.OnClick(main)
            assert(db.routeWaysOff == nil and cb.__alpha == 1, "S1's switch on again: not dimmed")
            if ns.OptionsShown and ns.OptionsShown() then ns.ToggleOptions() end
        end)
        -- 3. one place asks whether the terrain is used: Terrain.lua's own answer when it has one
        run({}, function(W)
            assert(TR.Enabled() == true, "the option on, S1 on: used")
            ns.TerrainEnabled = function() return false end
            assert(TR.Enabled() == false, "ns.TerrainEnabled, when Terrain.lua has it, decides")
            fake.class = wall(20, 0, 14)
            W.At(10, 10)
            W.Run({ W.Node(30, 10) }, 3)
            assert(W.Read().state == "line" and d.searches == 0, "... nothing is searched then")
            ns.TerrainEnabled = function() return true end
            advance(2)
            assert(W.Read().state == "net" and d.searches == 1, "... and with its yes it is")
        end)
        local code = io.open(env.root .. "/Ways.lua"):read("*a"):gsub("%-%-[^\n]*", "")
        local _, uses = code:gsub("ns%.TerrainEnabled", "")
        local _, fields = code:gsub("routeTerrainOff", "")
        assert(uses == 2 and fields <= 2, ("Ways.lua asks ns.TerrainEnabled in one function, and reads the option's field there (and for the tick's quick look): %d, %d"):format(uses, fields))
        local _, stepUses = code:gsub("ns%.TerrainStep%(", "")
        assert(stepUses == 1, "the loader is called from one place: " .. stepUses)
        -- 4. /gcr paths diag: the terrain's line - the stretches shown, the searches and how they ended, the squares
        run({}, function(W)
            fake.class = wall(20, 0, 14)
            W.At(10, 10)
            W.Run({ W.Node(30, 10) }, 3)
            local lines = {}
            local keepPrint = print
            print = function(...) lines[#lines + 1] = table.concat({ ... }, " ") end
            local ok, err = pcall(env.slash, "paths diag")
            print = keepPrint
            assert(ok, err)
            local text = table.concat(lines, "\n")
            local line = text:match("Gathercraft paths diag, terrain: [^\n]*")
            assert(line, "no line of the terrain: " .. text)
            for _, piece in ipairs({ "terrain: on", "this zone's squares: ready", "1 stretches shown around terrain", "1 searches %- 1 found, 0 no way %(exhausted%), 0 at the limit of 8000 squares, 0 out of time %(2 s%), 0 net or squares changed %(stamp invalid%), 0 dropped with their target",
                ("%d squares taken off the lists"):format(d.pops), "searching now: no" }) do
                assert(line:find(piece), "the line lacks: " .. piece .. " - " .. line)
            end
        end)
    elseif part == "loader" then
        -- (Nachtrag 2, part A - the integration test, with Terrain.lua's own loader of 0.2.6-m2) S1's work frame
        -- drives the real loader while a run uses S1. The two registered frame calls - S1's work frame and the
        -- loader's own - are called as the game calls them, in both orders; the loader unpacks Hyjal's real data.
        -- One clock for both (S1's by the work it counts, 0.0005 ms a piece; a look at the loader's clock costs
        -- 0.01 ms - it looks every 32 squares and after each row).
        local FRAME, RESERVE = ns.WaysLimits()
        local _, _, _, _, _, _, work = ns.WaysState()
        local function real(W)
            ns.TerrainReady, ns.TerrainRequest, ns.TerrainClass, ns.TerrainListen = keep.ready, keep.request, keep.class, keep.listen
            ns.TerrainStep, ns.TerrainSetDriver = keep.step, keep.driver
            assert(ns.TerrainStep and ns.TerrainSetDriver and ns.TerrainState, "Terrain.lua has no ns.TerrainStep / ns.TerrainSetDriver (0.2.6-m2)")
            local z = assert(GathercraftTerrainData.zones[2482], "Hyjal's block")
            local size = HBD.GetZoneSize
            HBD.GetZoneSize = function(self, m)
                if m == 2482 then return z.yw, z.yh end
                return size(self, m)
            end
            -- (whatever a part before left unpacked goes: the switch off and on)
            db.routeTerrainOff = true
            ns.TerrainOptionChanged()
            db.routeTerrainOff = nil
            assert(not ns.TerrainState().ready and not ns.TerrainState().job, "test setup: nothing unpacked, nothing being unpacked")
        end
        -- the clock, the loader's calls (through S1: ns.TerrainStep) and the frames
        local function bench(W)
            W.Clock("build")
            local B = { extra = 0, base = diag.ops, calls = {}, ready = {}, frames = 0, both = 0, mostFrame = 0, mostS1 = 0, portions = 0 }
            local function now() return (diag.ops - B.base) * 0.0005 + B.extra end
            B.now = now
            B.keepClock = ns.TerrainClock
            ns.WaysClock = now
            -- (B.tick: what a look at the clock costs - larger, and a zone takes more portions)
            B.tick = 0.01
            ns.TerrainClock = function()
                B.extra = B.extra + B.tick
                return now()
            end
            -- the portions the loader has done so far, by its own count
            local function count()
                local st = ns.TerrainState()
                return st.job and st.job.frames or (st.ready and st.ready.frames) or 0
            end
            -- (a frame is one value of GetTime: the mock calls the frame scripts at every timer's time as well)
            B.at, B.own = {}, 0
            local function portion(from, own)
                local did = count() - from
                if did > 0 then
                    local f = GetTime()
                    B.at[f] = (B.at[f] or 0) + did
                    if B.at[f] > 1 then B.both = B.both + 1 end
                    B.portions = B.portions + did
                    if own then B.own = B.own + did end
                end
            end
            local step = ns.TerrainStep
            ns.TerrainStep = function(deadline)
                local t0, frame = now(), GetTime()
                local sum = select(2, ns.WaysDiag())
                local from = count()
                local more = step(deadline)
                portion(from, false)
                B.calls[#B.calls + 1] = { frame = frame, room = deadline - t0, took = now() - t0, sum = sum, more = more, n = B.frames }
                return more
            end
            ns.TerrainListen(function(what, id) if what == "ready" then B.ready[#B.ready + 1] = id end end)
            local workFn = work:GetScript("OnUpdate")
            -- one frame of the game: both registered calls, the loader's own first (order 1) or S1's first (order 2);
            -- returns the portions the loader did in it (by its own count of them)
            function B.frame(order)
                advance(1 / 60)
                local t0 = now()
                local from
                if order == 1 then
                    from = count()
                    ns.TerrainTick()
                    portion(from, true)
                end
                if work:IsShown() then workFn(work, 1 / 60) end
                if order ~= 1 then
                    from = count()
                    ns.TerrainTick()
                    portion(from, true)
                end
                local spent = now() - t0
                B.frames = B.frames + 1
                if spent > B.mostFrame then B.mostFrame = spent end
            end
            B.count, B.workFn = count, workFn
            function B.done() ns.TerrainClock = B.keepClock end
            return B
        end
        local function calm(fn, B)
            local ok, err = pcall(fn)
            B.done()
            assert(ok, err)
        end

        -- 1. the loader alone: a run uses S1, S1 has nothing to do (an empty zone without terrain data of its own),
        -- Hyjal is asked for meanwhile. The loader's own frame call does nothing; S1's work frame gives it 1.25 ms
        -- a frame, once a frame, until it says "ready" - a job asked for under the driver gets there.
        run({}, function(W)
            real(W)
            local B = bench(W)
            calm(function()
                W.At(10, 10)
                W.Run({ W.Node(30, 10) }, 1)
                local st = ns.TerrainState()
                assert(TR.driver and st.driver == true and st.own == false, "a run uses S1: the loader is driven, its own frame rests")
                assert(not TR.any and d.searches == 0, "test setup: S1 has nothing to search here")
                for i = #B.calls, 1, -1 do B.calls[i] = nil end
                assert(ns.TerrainRequest(2482) and ns.TerrainState().own == false, "Hyjal is asked for: a job, and still no frame call of the loader's own")
                diag.peak = 0
                local guard = 0
                while #B.ready == 0 do
                    guard = guard + 1
                    assert(guard < 400, "the loader never gets ready under S1's work frame")
                    B.frame(guard % 2 + 1)
                end
                assert(B.ready[1] == 2482 and ns.TerrainReady(2482), "ready: Hyjal")
                local n = #B.calls
                assert(n >= 4 and B.both == 0 and B.own == 0, ("%d calls of the loader by S1, never two portions in a frame (%d), none by the loader's own frame call (%d)"):format(n, B.both, B.own))
                local most = 0
                for i = 1, n do
                    local c = B.calls[i]
                    assert(i == 1 or c.frame ~= B.calls[i - 1].frame, "two calls of the loader in one frame")
                    assert(Near(c.room, 1.25), ("S1 idle: the loader's own portion, 1.25 ms: %.3f"):format(c.room))
                    if c.took > most then most = c.took end
                end
                assert(most <= 1.25 + 0.05 and B.mostFrame <= 2.0, ("the longest portion %.3f ms, the longest frame of both %.3f ms (2 ms at the most)"):format(most, B.mostFrame))
                assert(ns.TerrainState().ready.frames == B.portions and B.portions <= n, ("every portion came through S1's call: %d portions, %d calls"):format(B.portions, n))
                assert(diag.peak < 0.25, ("the loader's time alone is not S1's: S1's largest frame %.3f ms"):format(diag.peak))
                env.note("MEASURE T2 loader alone", ("Hyjal unpacked under S1's work frame in %d frames, %d portions, the longest %.3f ms, the longest frame %.3f ms (the test's clock)"):format(guard, B.portions, most, B.mostFrame))
            end, B)
        end)

        -- 2. the loader and S1 at work, with a way taken back: a large net is being built anew in the background
        -- while Hyjal is unpacked. S1's steps come first; the loader gets what is left of the 0.75 ms and its time
        -- counts in S1's frame; taking the way back in such a frame still fits the 1.0 ms. Both orders of the two
        -- frame calls, frame by frame in turn.
        do
            local own = {}
            for y = 0, 29 do
                WAYS.Ride(own, line(y % 2 == 0 and 10 or 54, y % 2 == 0 and 54 or 10, 10 + y))
                if y < 29 then WAYS.Ride(own, { { y % 2 == 0 and 54 or 10, 10 + y }, { y % 2 == 0 and 54 or 10, 11 + y } }) end
            end
            run(own, function(W)
                real(W)
                W.At(10, 10)
                W.Run({ W.Node(40, 10) }, 3)
                assert(W.Read().state == "net", "test setup: a way of the net is shown")
                local B = bench(W)
                calm(function()
                    assert(ns.TerrainRequest(2482), "Hyjal is asked for")
                    for _ = 1, 50 do ns.PathsChanged(Z, "new") end
                    local _, net = ns.WaysState()
                    assert(net.building, "test setup: the net is being built anew")
                    diag.peak = 0
                    local guard, busy, shared, took = 0, 0, 0, false
                    while #B.ready == 0 or net.building do
                        guard = guard + 1
                        assert(guard < 3000, "never done: the loader and the build")
                        local before = #B.calls
                        B.frame(guard % 2 + 1)
                        local sum = select(2, ns.WaysDiag())
                        if net.building then busy = busy + 1 end
                        local c = B.calls[#B.calls]
                        if #B.calls > before and c.sum > 0.25 then
                            -- (S1 worked in this frame: the loader had the rest of the 0.75 ms)
                            shared = shared + 1
                            assert(c.room <= FRAME - RESERVE - c.sum + 1e-9 and c.room > 0, ("S1 worked %.3f ms: the loader gets %.3f ms"):format(c.sum, c.room))
                            assert(c.took <= c.room + 0.05, ("the loader kept its deadline: %.3f of %.3f ms"):format(c.took, c.room))
                            assert(sum <= FRAME - RESERVE + 0.05, ("S1's frame with the loader in it: %.3f ms"):format(sum))
                        end
                        assert(B.both == 0 and B.own == 0, "two portions of the loader in one frame, or one by its own frame call")
                        if not took and shared >= 3 and #B.calls > before and c.sum > 0.25 and W.Read().state == "net" then
                            -- the way is taken back in this very frame (you are 200 yd off it; the arrow reads first)
                            took = true
                            W.At(10, 18)
                            local px, py = world()
                            ns.WaysArrow(ns.run, px, py)
                            local after = select(2, ns.WaysDiag())
                            assert(W.Read().state == "line", "test setup: the way is taken back")
                            assert(after <= FRAME + 1e-9, ("S1's steps, the loader and the way taken back in one frame: %.3f ms"):format(after))
                        end
                    end
                    assert(B.ready[1] == 2482 and took and shared >= 3 and busy >= 10, ("ready; %d frames with S1 at work and the loader behind it, %d frames of the build; the way taken back in one of them: %s"):format(shared, busy, tostring(took)))
                    assert(B.both == 0 and diag.peak <= FRAME + 1e-9, ("never two portions in a frame; S1's largest frame %.3f ms"):format(diag.peak))
                    assert(ns.TerrainState().ready.frames == B.portions, "every portion came through S1's call")
                    env.note("MEASURE T2 loader with S1", ("%d frames; %d with S1's steps first and the loader in the rest; S1's largest frame %.3f ms, the longest frame of both calls %.3f ms (the test's clock)"):format(guard, shared, diag.peak, B.mostFrame))
                end, B)
            end)
        end

        -- 3. the driver goes while the loader is half done (the run ends): the loader's own frame call goes on from
        -- where the job was - no portion lost, none done twice, S1 calls it no more
        run({}, function(W)
            real(W)
            local B = bench(W)
            calm(function()
                W.At(10, 10)
                W.Run({ W.Node(30, 10) }, 1)
                -- (a look at the clock costs five times as much here: Hyjal takes some twenty portions, enough for
                -- the handovers below and the loader's own frames after them)
                B.tick = 0.05
                assert(ns.TerrainRequest(2482))
                -- (Codex' build check N1) one portion under S1's work frame, by one call of it at this very time: no
                -- time goes by, so no timer an earlier step left behind has a say in how far the job is
                local at = GetTime()
                assert(B.count() == 0 and work:IsShown(), "test setup: nothing unpacked yet, S1's work frame runs")
                -- (S1's call of this frame came before the request and found nothing to do: its turn of this frame is
                -- given back, and the calls of the run's start are not counted)
                TR.loadAt = nil
                for i = #B.calls, 1, -1 do B.calls[i] = nil end
                B.workFn(work, 1 / 60)
                local st = ns.TerrainState()
                assert(B.count() == 1 and #B.calls == 1 and st.job and st.own == false and GetTime() == at, ("test setup: one portion done under S1's work frame, the job goes on: %d portions, %d calls"):format(B.count(), #B.calls))
                local row, calls, under = st.job.row, #B.calls, B.count()
                ns.StopRun(true)
                st = ns.TerrainState()
                assert(not TR.driver and st.driver == false and st.own == true and st.job and st.job.row == row, "the run's end: the loader's own frame runs, the job where it was")
                -- (Codex' build check M2) the stop between the two calls of one frame: S1's work frame gave the loader
                -- its portion of this frame, the run ended, and the loader's own frame call follows at the same
                -- GetTime - no second portion in that frame
                ns.TerrainTick()
                st = ns.TerrainState()
                assert(GetTime() == at and B.count() == under and st.job and st.job.row == row, ("the frame of the handover: one portion, not two (%d after the loader's own call in the same frame)"):format(B.count()))
                -- (the frames from here on: GetTime alone goes on - no timer of the mock runs, every portion is one
                -- this test asks for)
                local time, shift = GetTime, 0
                GetTime = function() return time() + shift end
                local ok, err = pcall(function()
                    -- ... the next frame is its own again
                    shift = shift + 1 / 60
                    ns.TerrainTick()
                    assert(B.count() == under + 1, "the frame after the handover: the loader's own portion")
                    -- ... and the other way round: the loader did its own portion of a frame, a driver comes and
                    -- calls it with the same frame stamp - nothing; in the next frame the driver's call works
                    shift = shift + 1 / 60
                    ns.TerrainTick()
                    local own = B.count()
                    assert(own == under + 2 and ns.TerrainState().job, "test setup: the loader's own portion of this frame, the job goes on")
                    local stamp = GetTime()
                    TR.Drive(true)
                    assert(ns.TerrainState().driver == true and ns.TerrainState().own == false, "test setup: driven again")
                    B.workFn(work, 1 / 60)
                    assert(GetTime() == stamp and B.count() == own, ("the driver comes in a frame the loader has worked in: no second portion (%d, was %d)"):format(B.count(), own))
                    assert(ns.TerrainStep(B.now() + 1.25) == true and B.count() == own, "... nor through a call of ns.TerrainStep itself in that frame; it says that work is left")
                    shift = shift + 1 / 60
                    B.workFn(work, 1 / 60)
                    assert(B.count() == own + 1 and ns.TerrainState().job, "the next frame: the driver's portion")
                    -- ... and back once more in that frame: the stop between the two calls, again
                    TR.Drive(false)
                    ns.TerrainTick()
                    assert(B.count() == own + 1, "the second handover: no second portion in its frame")
                end)
                GetTime = time
                assert(ok, err)
                st = ns.TerrainState()
                assert(st.job and st.own == true and st.driver == false, "test setup: the job goes on under the loader's own frame")
                row, calls, under = st.job.row, #B.calls, B.count()
                local guard = 0
                while #B.ready == 0 do
                    guard = guard + 1
                    assert(guard < 400, "the loader never gets ready on its own")
                    B.frame(guard % 2 + 1)
                    local cur = ns.TerrainState()
                    assert(cur.ready or (cur.job and cur.job.row >= row), "the job began anew")
                    row = cur.job and cur.job.row or row
                end
                local all = ns.TerrainState().ready.frames
                -- (its own portions: counted by the loader - the mock calls its frame script at the timers' times as well)
                assert(#B.calls == calls and all > under, ("S1 called the loader no more; %d portions of its own followed the %d under S1"):format(all - under, under))
                -- ... and a new run takes the driving over again
                W.Run({ W.Node(30, 10) }, 0.2)
                assert(TR.driver and ns.TerrainState().driver == true, "a new run: driven again")
            end, B)
        end)
    else
        error("unknown part: " .. tostring(part))
    end
end
