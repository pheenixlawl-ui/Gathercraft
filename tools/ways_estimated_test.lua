-- Contracts for "Luftlinie" (0.2.6-luft1; concept F2, F2.1, F2.2 of 30.11.2026 with Codex' four checks of it): the
-- way to the run's target of now gets a final result from S1, its estimated stretches are drawn faint from 40 yd on,
-- the run window and the chat say so when more than half of the rest is estimated. Called by the smoke test with the
-- part to run, the mock's helpers and the helpers of the S1 steps (WAYS). The net, the search and the navigation are
-- the real ones of a farm run; the shared pieces are put into the store as a message's step puts them (R.Put).
return function(part, env)
    local ns, WAYS = env.ns, env.WAYS
    local advance = env.advance
    local Core, R, WS = assert(ns.WaysCore, "S1 missing"), assert(ns.WaysReceive, "receiver missing"), assert(ns.WaysSync, "W module missing")
    assert(R.Checking and Core.PALE_YARDS == 40 and Core.NEAR_YARDS == 50, "luft1: the receiver's R.Checking or the core's two lengths are missing")
    local db = ns.db
    local sync = db.sync
    local L = ns.L
    local GRID, Z = 1024, 1470
    local Near = WAYS.Near
    local function key(tx, ty, dx, dy) return (ty * GRID + tx) * 9 + (dy + 1) * 3 + (dx + 1) end
    local function line(x1, x2, y)
        local t = {}
        for x = x1, x2, x1 <= x2 and 1 or -1 do t[#t + 1] = { x, y } end
        return t
    end
    local diag = ns.WaysDiag()

    -- the world of these tests: the S1 steps' zone (1470), Sync on, Share off, "Use shared ways" on, an empty
    -- foreign store, the look through the store done (the net is released for the shared pieces) - nothing of the
    -- ways is still being checked
    local keep, today
    local printed = {}
    local function settle()
        local guard = 0
        while R.Work(64) > 0 do
            guard = guard + 1
            assert(guard < 2000000, "the receiver's work never ends")
        end
    end
    local function open(pieces, o)
        local W = WAYS.World(pieces)
        keep = { chan = GetChannelName, full = UnitFullName, print = ns.Print, enabled = sync.enabled, public = sync.public,
            shareOff = db.waysShareOff, useOff = db.waysUseOff, collector = db.waysCollector, today = ns.PathsToday,
            foreign = db.waysForeign, pass = db.waysPass, shared = db.waysShared, day = db.waysDay, notices = db.waysShareNotices,
            work = R.Work, thread = Core.threadFactor, centre = Core.displayCentreTest, hintOff = db.waysDonationHintOff,
            link = ns.WaysDonationLink, zoneName = ns.GetZoneName }
        GetChannelName = function(name) if name == "GathercraftSync" then return 7, name end return 0 end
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
        assert(R.Free() and not R.Checking(), "test setup: the net is released for the shared pieces, nothing is being checked")
        -- (the line shown is the centre line of the way, as in the S1 steps - unless the part wants the thread)
        if not (o and o.thread) then Core.threadFactor, Core.displayCentreTest = 0, true end
        return W
    end
    local function close(W)
        if ns.run then ns.StopRun(true) end
        Core.SetLimits()
        R.Work = keep.work
        R.Reset()
        GetChannelName, UnitFullName, ns.Print = keep.chan, keep.full, keep.print
        sync.enabled, sync.public = keep.enabled, keep.public
        db.waysShareOff, db.waysUseOff, db.waysCollector = keep.shareOff, keep.useOff, keep.collector
        ns.PathsToday = keep.today
        db.waysForeign = keep.foreign
        db.waysPass, db.waysShared, db.waysDay, db.waysShareNotices = keep.pass, keep.shared, keep.day, keep.notices
        db.waysDonationHintOff = keep.hintOff
        ns.WaysDonationLink, ns.GetZoneName = keep.link, keep.zoneName
        Core.threadFactor, Core.displayCentreTest = keep.thread, keep.centre
        R.Reset()
        WS.State()
        W.Done()
    end
    local function run(pieces, fn, o)
        local W = open(pieces, o)
        local ok, err = pcall(fn, W)
        close(W)
        if not ok then error(err, 0) end
    end
    -- a shared piece with two sender codes (fit for the net), booked at once
    local function put(tx, ty, dx, dy)
        for c = 1, 2 do R.Put(Z, key(tx, ty, dx, dy), 1000 + c, 100, true, today, false) end
    end
    -- what S1 says of the way to the target: "result direct hint"
    local function said(W)
        local r = W.Read()
        return ("%s %s %s"):format(tostring(r.result), r.direct and "direct" or "-", r.hint and "hint" or "-")
    end
    local function pieces(squares)
        local e = {}
        WAYS.Ride(e, squares)
        return e
    end
    -- your pieces are others now (as after a ride): the net is built anew from nothing
    local function repiece(W, e)
        W.Pieces(e)
        ns.PathsChanged(Z, "gone")
    end

    if part == "result" then
        -- (F2.1 §1, F2.2; Codex R2-M1, R3-M1) the final result
        -- 1. the empty zone (Hyjal): nothing to build a net of - no build, no search, and yet a final result
        run({}, function(W)
            W.At(10, 10)
            local builds, requests = diag.builds, diag.requests
            W.Run({ W.Node(16, 10) }, 8)
            assert(W.Read().state == "line" and diag.builds == builds and diag.requests == requests, "test setup: 150 yd, an empty zone - the straight line, no build, no search")
            assert(said(W) == "nonet direct hint", "150 yd in an empty zone: no net, the whole straight rest is estimated: " .. said(W))
            assert(ns.WaysSource(ns.run) == L["Path: straight line"], "the run window's line of the way stays what it was")
        end)
        -- ... 45 yd: the nearness goes first there too; exactly 50 yd: no net
        run({}, function(W)
            W.At(10, 10)
            W.Run({ W.Node(10, 10, 45, 0) }, 2)
            assert(said(W) == "near - -", "45 yd in an empty zone: near, nothing estimated, nothing said: " .. said(W))
        end)
        run({}, function(W)
            W.At(10, 10)
            W.Run({ W.Node(12, 10) }, 2)
            assert(said(W) == "nonet direct hint", "exactly 50 yd in an empty zone: no net: " .. said(W))
            -- ... both lines off (the arrow alone): the result stands, nothing is said
            db.routeLineHidden, db.routeLineMiniHidden = true, true
            advance(0.3)
            assert(said(W) == "nonet direct -", "no line drawn at all: no hint: " .. said(W))
            db.routeLineHidden = nil
            advance(0.3)
            assert(said(W) == "nonet direct hint", "the world map's line on again: the hint again: " .. said(W))
            -- ... the option off: S1 says nothing at all
            db.routeWaysOff = true
            ns.WaysOptionChanged()
            advance(0.3)
            local r = W.Read()
            assert(r.state == "none" and r.result == "other" and not r.direct and not r.hint, "the option off: no result: " .. said(W))
        end)
        -- 2. a target 45 yd along a ridden way: the search says near
        run(pieces(line(10, 20, 10)), function(W)
            W.At(10, 10)
            local requests = diag.requests
            W.Run({ W.Node(11, 10, 20, 0) }, 2)
            assert(diag.requests == requests + 1 and W.Read().state == "line", "test setup: a net, one search, the straight line")
            assert(said(W) == "near - -", "45 yd on a known way: near: " .. said(W))
        end)
        -- 3. a way of the net: "net"; the hint is the display's (part "style")
        run(pieces(line(10, 20, 10)), function(W)
            W.At(10, 10)
            W.Run({ W.Node(20, 10) }, 2)
            assert(W.Read().state == "net" and said(W) == "net - -", "a ridden way to the target: net, nothing estimated: " .. said(W))
        end)
        -- 4. many pieces, none near the way to the target: the search finds no entry
        run(pieces(line(10, 60, 100)), function(W)
            W.At(10, 10)
            local requests = diag.requests
            W.Run({ W.Node(16, 10) }, 2)
            assert(diag.requests == requests + 1 and W.Read().state == "line", "test setup: a net far off, one search")
            assert(said(W) == "noentry direct hint", "a net far from the way to the target: no entry - estimated: " .. said(W))
            -- the result stays while S1 asks anew from the next square: nothing is told in between
            W.At(11, 10, 5, 0)
            local serial = W.Read().serial
            advance(1)
            assert(diag.requests == requests + 2, "test setup: asked anew a square further")
            assert(said(W) == "noentry direct hint" and W.Read().serial == serial, "asked anew: the result never changed: " .. said(W))
        end)
        -- 5. Codex' pair (R3-M1): one piece at the start - no exit; one more, apart, at the target - parts. Standing.
        run(pieces(line(10, 11, 10)), function(W)
            W.At(10, 10)
            W.Run({ W.Node(16, 10) }, 2)
            assert(said(W) == "noexit direct hint", "150 yd, a piece at the start only: no exit - estimated: " .. said(W))
            local serial = W.Read().serial
            local e = pieces(line(10, 11, 10))
            WAYS.Ride(e, line(15, 16, 10))
            -- (the net is built anew: the result is pending until the new net's search is done - both are told)
            local seen = {}
            local told = ns.UpdateRunSource
            ns.UpdateRunSource = function(...)
                seen[#seen + 1] = ns.WaysRead(ns.run).result
                return told(...)
            end
            repiece(W, e)
            advance(1)
            ns.UpdateRunSource = told
            local order = table.concat(seen, " ")
            assert(order:find("pending", 1, true) and seen[#seen] == "parts", "the net built anew, you standing: pending, then the new result - told: " .. order)
            assert(said(W) == "parts direct hint", "a second piece apart at the target, you standing: parts - estimated as before: " .. said(W))
        end)
        -- 6. the shared pieces are still being looked through (a login, the switch): pending - then, standing,
        -- the empty zone's result; and with shared pieces that lead to the target: the way of the net
        for _, shared in ipairs({ false, true }) do
            run({}, function(W)
                if shared then
                    for x = 10, 15 do put(x, 10, 1, 0) end
                end
                R.Reset() -- (a login: the store is looked through again)
                R.Work = function() return 0 end
                assert(R.Checking() and not R.Free(), "test setup: Use on, the look through the store not done")
                W.At(10, 10)
                W.Run({ W.Node(16, 10) }, 3)
                assert(W.Read().state == "line" and said(W) == "pending - -", "the shared pieces not looked through yet: pending, nothing said: " .. said(W))
                R.Work = keep.work
                settle()
                assert(R.Free() and not R.Checking(), "test setup: released")
                advance(1)
                if shared then
                    assert(W.Read().state == "net" and said(W) == "net - -", "released, six shared pieces to the target, you standing: the way of the net: " .. said(W))
                else
                    assert(said(W) == "nonet direct hint", "released, nothing stored, you standing: no net: " .. said(W))
                end
            end)
        end
        -- ... "Use shared ways" off: nothing is checked, the empty zone is final at once
        run({}, function(W)
            R.Reset()
            R.Work = function() return 0 end
            db.waysUseOff = true
            WS.State()
            W.At(10, 10)
            W.Run({ W.Node(16, 10) }, 2)
            assert(not R.Checking() and said(W) == "nonet direct hint", "Use off: no check to wait for: " .. said(W))
        end)
        -- 7. nothing to say: your place not readable; your own pieces above the net's limits
        run(pieces(line(10, 20, 10)), function(W)
            W.At(10, 10)
            W.Run({ W.Node(16, 30) }, 2)
            assert(said(W) == "noexit direct hint", "test setup: a way that does not lead to the target: " .. said(W))
            local HBD = LibStub("HereBeDragons-2.0")
            local world = HBD.GetPlayerWorldPosition
            HBD.GetPlayerWorldPosition = function() return nil end
            advance(0.3)
            local r = W.Read()
            assert(r.result == "other" and not r.direct and not r.hint, "your place not readable: nothing is said: " .. said(W))
            HBD.GetPlayerWorldPosition = world
            advance(1)
            assert(said(W) == "noexit direct hint", "readable again: asked anew: " .. said(W))
            Core.SetLimits(5, 1000)
            repiece(W, pieces(line(10, 20, 10)))
            advance(1)
            local _, net = ns.WaysState()
            assert(net.over and said(W) == "other - -", "your own pieces above the net's limits: nothing is said of too few ways: " .. said(W))
        end)
    else
        error("unknown part: " .. tostring(part))
    end
end
