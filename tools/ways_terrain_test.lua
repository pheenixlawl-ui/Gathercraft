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
    else
        error("unknown part: " .. tostring(part))
    end
end
