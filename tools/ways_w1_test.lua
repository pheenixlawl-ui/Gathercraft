-- Contracts for W1 (0.2.9-w1; Sven's play test 11.12.2026, Felwood: a bow on the minimap past you and past the target
-- right in front of you, "mostly estimated" in the chat). A way of the net found from far away stayed shown up to
-- the target: its exit was the nearest square with a ridden piece, reached only by a loop, the way back up to the
-- herb estimated (faint). The 50 yd near rule and the length rule (3 times the straight line) held only for a search,
-- never for a way shown. Now both hold for a way shown at every head tick. Called by the smoke test with the part to
-- run, the mock's helpers and the S1 steps' helpers (WAYS). The net, the search and the navigation are the real ones.
--   bow       Sven's case: the bow is gone long before the target; within 50 yd the straight line on purpose
--             ("near", no hint); the hint "mostly estimated" never comes for the way with the bow (it comes for
--             the straight line "long" that takes its place: that is estimated)
--   long      the length rule while you go on: a way whose rest is more than 3 times the straight line is taken
--             back and asked for anew from where you are - here none is shorter: the straight line ("long")
--   detour    counter-probe: a real way around an obstacle (ridden, 2.4 times the straight line) stays shown all
--             the way while you follow it, to the target - within 50 yd too (luft1: a way that holds stays)
--   same      the new search after a way taken back does not take the same way again by the "same node" allowance
return function(part, env)
    local ns, WAYS, advance = env.ns, env.WAYS, env.advance
    local Core = assert(ns.WaysCore, "S1 missing")
    assert(Core.NEAR_YARDS == 50, "the core's near rule is not 50 yd")
    local sqrt = math.sqrt
    local db = ns.db
    local sync = db.sync
    local function col(x, y1, y2)
        local t = {}
        for y = y1, y2, y1 <= y2 and 1 or -1 do t[#t + 1] = { x, y } end
        return t
    end
    local function row(y, x1, x2)
        local t = {}
        for x = x1, x2, x1 <= x2 and 1 or -1 do t[#t + 1] = { x, y } end
        return t
    end
    local keep = { enabled = sync.enabled, useOff = db.waysUseOff, thread = Core.threadFactor, centre = Core.displayCentreTest, print = ns.Print }
    local printed = {}
    local function open(e, thread)
        local W = WAYS.World(e)
        sync.enabled, db.waysUseOff = false, true -- (no shared pieces: nothing is looked through)
        for i = #printed, 1, -1 do printed[i] = nil end
        ns.Print = function(t) printed[#printed + 1] = tostring(t) end
        if ns.WaysEstimatedZones then for k in pairs(ns.WaysEstimatedZones) do ns.WaysEstimatedZones[k] = nil end end
        if not thread then Core.threadFactor, Core.displayCentreTest = 0, true end
        return W
    end
    local function close(W)
        if ns.run then ns.StopRun(true) end
        sync.enabled, db.waysUseOff = keep.enabled, keep.useOff
        Core.threadFactor, Core.displayCentreTest = keep.thread, keep.centre
        ns.Print = keep.print
        W.Done()
    end
    -- what is shown now: state, result, hint, the straight line to the target, the rest of the way shown
    local function look(W, tx, ty)
        local r = W.Read()
        local x, y = W.Where()
        local air = sqrt((tx - x) ^ 2 + (ty - y) ^ 2)
        local rest = r.state == "net" and (r.points.len - r.pos) or 0
        return r, air, rest
    end
    local function where(tag, r, air, rest)
        return ("%s: state %s, result %s, hint %s, %.1f yd to the target, rest %.1f yd"):format(tag, tostring(r.state), tostring(r.result), tostring(r.hint), air, rest)
    end
    local ok, err = pcall(function()
        if part == "bow" or part == "long" or part == "same" then
            -- A: a ridden road down column 20 (rows 4 -> 30); B: column 21 (rows 18 -> 30), ridden down once with a
            -- fall, joined to A at row 30 the same way: up B is a guessed way back (faint). The herb lies 18 yd east
            -- of A, 7 yd from B's square (21,20): the search's exit. You come from 300 yd north, west of A.
            for _, thread in ipairs(part == "bow" and { false, true } or { false }) do
                local e = {}
                WAYS.Ride(e, col(20, 4, 30))
                WAYS.Ride(e, col(21, 18, 30), { count = 1, falls = 1 })
                WAYS.Ride(e, row(30, 21, 20), { count = 1, falls = 1 })
                local W = open(e, thread)
                local tx, ty = 20.5 * 25 + 18, 20.5 * 25
                local sx, sy = 19.5 * 25, 8.5 * 25
                W.Yards(sx, sy)
                W.Run({ W.Node(20, 20, 18, 0) }, 2)
                local r, air, rest = look(W, tx, ty)
                assert(r.state == "net" and rest > 800 and rest < 3 * air, "test setup: the way with the loop (857 yd, 303 yd off) not shown - " .. where("start", r, air, rest))
                local diag = ns.WaysDiag()
                local asked0 = diag.requests
                -- down the west side of A (within 25 yd of the way), then straight to the herb
                local path = {}
                for i = 0, 24 do path[#path + 1] = { sx + (500 - sx) * i / 24, sy + (470 - sy) * i / 24 } end
                for i = 1, 6 do path[#path + 1] = { 500 + 11 * i / 6, 470 + 19 * i / 6 } end
                local longSeen, nearSeen = false, false
                for i, p in ipairs(path) do
                    W.Yards(p[1], p[2])
                    advance(0.3)
                    r, air, rest = look(W, tx, ty)
                    if part == "long" and air >= 50 and r.state == "net" then
                        -- the rule: a way shown is never more than 3 times the straight line (+ how far off it you are)
                        assert(rest <= 3 * air + 26, "length rule: the way shown is more than 3 times the straight line - " .. where(("%d/%d"):format(i, #path), r, air, rest))
                    end
                    if air >= 50 and r.state ~= "net" then longSeen = true end
                    assert(not (r.state == "net" and r.hint), "W1: the hint for the way with the bow - " .. where(("%d/%d"):format(i, #path), r, air, rest))
                    if air < 50 then
                        nearSeen = true
                        assert(r.state ~= "net", "W1: within 50 yd of the target the way with the bow is still shown - " .. where(("%d/%d"):format(i, #path), r, air, rest))
                        assert(r.result == "near" and not r.hint, "W1: within 50 yd the straight line on purpose (near, no hint) - " .. where(("%d/%d"):format(i, #path), r, air, rest))
                    end
                end
                assert(nearSeen, "test setup: never within 50 yd of the target")
                if part == "long" then
                    assert(longSeen, "length rule: the way with the loop was shown all the way to 50 yd")
                    r, air, rest = look(W, tx, ty)
                end
                if part == "same" then
                    -- taken back for its length, asked anew: the same way is never shown again on the "same node"
                    -- allowance (rest + off + 50 yd) - the searches stay few, no way shown again and again
                    local asked = diag.requests - asked0
                    assert(asked <= 12, "the way taken back is asked for again and again: " .. asked .. " searches on 30 steps")
                end
                close(W)
            end
        elseif part == "detour" then
            -- A real way around an obstacle (a lake between you and the herb, nothing ridden across it): from (10,10)
            -- east to (16,10), south to (16,18), west to (10,18). The herb 10 yd south of (10,18): 210 yd straight, the
            -- way 20 squares (500 yd, 2.4 times). You ride the way itself: it stays shown until the last 50 yd.
            local e = {}
            WAYS.Ride(e, row(10, 10, 16))
            WAYS.Ride(e, col(16, 10, 18))
            WAYS.Ride(e, row(18, 16, 10))
            local W = open(e)
            local tx, ty = 10.5 * 25, 18.5 * 25 + 10
            W.At(10, 10)
            W.Run({ W.Node(10, 18, 0, 10) }, 2)
            local r, air, rest = look(W, tx, ty)
            assert(r.state == "net" and rest > 2 * air, "test setup: the way around the lake not shown - " .. where("start", r, air, rest))
            local squares = {}
            for x = 10, 16 do squares[#squares + 1] = { x, 10 } end
            for y = 11, 18 do squares[#squares + 1] = { 16, y } end
            for x = 15, 10, -1 do squares[#squares + 1] = { x, 18 } end
            local shownTo = nil
            for i, s in ipairs(squares) do
                for k = 0, 3 do
                    local nxt = squares[i + 1] or s
                    W.Yards((s[1] + 0.5 + (nxt[1] - s[1]) * k / 4) * 25, (s[2] + 0.5 + (nxt[2] - s[2]) * k / 4) * 25)
                    advance(0.3)
                    r, air, rest = look(W, tx, ty)
                    -- (closer than 25 yd the run is at the node: nothing is shown there, with or without a way)
                    if air >= 25 then
                        assert(r.state == "net", "counter-probe: the way around the obstacle was taken back - " .. where(("square %d,%d"):format(s[1], s[2]), r, air, rest))
                        shownTo = air
                    end
                end
            end
            assert(shownTo and shownTo < 50, "test setup: the ride did not come near the target (last shown at " .. tostring(shownTo) .. " yd)")
            close(W)
        else
            error("unknown part " .. tostring(part))
        end
    end)
    if not ok then
        if ns.run then ns.StopRun(true) end
        sync.enabled, db.waysUseOff = keep.enabled, keep.useOff
        Core.threadFactor, Core.displayCentreTest = keep.thread, keep.centre
        ns.Print = keep.print
        error(err, 0)
    end
end
