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
    local floor = math.floor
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
        -- (the chat call's zones of the session: a test begins as after a login)
        if ns.WaysEstimatedZones then
            for k in pairs(ns.WaysEstimatedZones) do ns.WaysEstimatedZones[k] = nil end
        end
        db.waysDonationHintOff = nil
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
        -- ... a net of your own that is ready while the shared pieces are still looked through: what its search
        -- says is not final either (a shared way may yet lead to the target)
        run(pieces(line(10, 60, 100)), function(W)
            R.Reset()
            R.Work = function() return 0 end
            W.At(10, 10)
            W.Run({ W.Node(16, 10) }, 3)
            local _, net, req = ns.WaysState()
            assert(net.ready and not req.active and R.Checking(), "test setup: your net ready, its search done, the store not looked through")
            assert(said(W) == "pending - -", "a search done while the shared pieces are being looked through: pending: " .. said(W))
            R.Work = keep.work
            settle()
            advance(1)
            assert(said(W) == "noentry direct hint", "released, nothing shared: the search's result is final: " .. said(W))
        end)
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
    elseif part == "style" then
        -- (F2 §2; Codex M2, M3) the faint stretches of the way shown, and the faint straight line
        local world, mini, wh = ns.RouteWaysHead()
        local PALE, ALPHA = Core.PALE_YARDS, ns.ROUTE_PALE_ALPHA
        assert(ALPHA == 0.35 and ns.ROUTE_DOT_ALPHA == 0.9, "the two alphas of the line's dots")
        -- the style as text: "a-b a-b" in the drawing's yards
        local function style(W)
            local r = W.Read()
            local st, t = r.style, {}
            if r.state ~= "net" then return r.state end
            for i = 1, st.n do t[#t + 1] = ("%.1f-%.1f"):format(st.a[i], st.b[i]) end
            return table.concat(t, " ")
        end
        -- the dots of the way shown against its style: every dot inside a faint stretch is faint and stands on an
        -- even place of the dots' distance, every other dot is not faint; on both maps the same. Returns faint, all.
        local function dots(W)
            local r = W.Read()
            local st = r.style
            assert(not wh.job and wh.pub == r.pub and wh.srev == r.srev, "the dots are placed for the way and the style of now")
            local faint, all = 0, 0
            for i = wh.first, wh.n do
                local d = world[i]
                local inside = false
                for k = 1, st.n do
                    if d.arc >= st.a[k] and d.arc < st.b[k] then inside = true end
                end
                assert(d.pale == inside and mini[i].pale == inside, ("the dot at %.1f yd: faint %s, inside a faint stretch %s"):format(d.arc, tostring(d.pale), tostring(inside)))
                if inside then
                    faint = faint + 1
                    assert(floor(d.arc / wh.spacing + 0.5) % 2 == 0, ("a faint dot on an odd place: %.1f yd"):format(d.arc))
                end
                all = all + 1
            end
            return faint, all
        end
        -- the straight head's dots: how many, how many of them faint (both maps the same)
        local function head()
            local hw, hm, n = ns.RouteStraightHead()
            local faint = 0
            for i = 1, n do
                assert(hw[i].pale == hm[i].pale, "the two maps' dots differ")
                if hw[i].pale then faint = faint + 1 end
            end
            return n, faint
        end
        -- two ridden edges (10,10) -> (12,10): 50 yd of known way
        local two = pieces(line(10, 12, 10))
        -- 1. Codex' probe: 45 yd to the first square, 50 yd known, 45 yd from the last square - 90 of 140 yd
        run(two, function(W)
            WorldMapFrame:Show()
            W.At(10, 10, -45, 0)
            W.Run({ W.Node(12, 10, 45, 0) }, 2)
            local r = W.Read()
            assert(r.state == "net" and Near(r.yards, 140) and r.percent == 0, ("test setup: a way of 140 yd, nothing guessed in the net: %s"):format(tostring(r.yards)))
            assert(style(W) == "0.0-45.0 95.0-140.0", "the bits from you and to the node, 45 yd each, are faint: " .. style(W))
            assert(said(W) == "net - hint", "90 of 140 yd estimated: the hint: " .. said(W))
            local faint, all = dots(W)
            assert(faint >= 2 and all - faint >= 3, ("faint dots on the two bits, others between them: %d of %d"):format(faint, all))
            -- riding on: at the known stretch's start 45 of 95 yd are estimated - no hint any more; told
            local serial = r.serial
            W.At(10, 10)
            advance(0.5)
            assert(said(W) == "net - -" and W.Read().serial > serial, "45 of the 95 yd left: less than half - no hint: " .. said(W))
            -- on the last bit all of the rest is estimated again
            W.At(12, 10, 10, 0)
            advance(0.5)
            assert(said(W) == "net - hint", "35 of 35 yd left: the hint again: " .. said(W))
        end)
        -- 2. the 40 yd: a bit of 39.9 yd is drawn as ever, exactly 40 yd and 40.1 yd faint
        for _, c in ipairs({ { 39.9, "" }, { 40, "0.0-40.0" }, { 40.1, "0.0-40.1" } }) do
            run(two, function(W)
                W.At(10, 10, -c[1], 0)
                W.Run({ W.Node(12, 10) }, 2)
                assert(W.Read().state == "net" and style(W) == c[2], ("%s yd to the first square: '%s'"):format(c[1], style(W)))
                local faint = dots(W)
                assert((faint > 0) == (c[2] ~= ""), ("%s yd: %d faint dots"):format(c[1], faint))
            end)
        end
        -- 3. the half: 25 yd ridden, two guessed connectors (50 yd), 25 yd ridden. From the first square's middle
        -- exactly half of the rest is estimated - no hint; 0.1 yd before it less than half; 0.1 yd along more
        local halfway = pieces(line(10, 11, 10))
        WAYS.Ride(halfway, { { 12, 10 }, { 12, 11 } })
        WAYS.Ride(halfway, line(13, 14, 10))
        for _, c in ipairs({ { -0.1, false }, { 0, false } }) do
            run(halfway, function(W)
                W.At(10, 10, c[1], 0)
                W.Run({ W.Node(14, 10) }, 2)
                local r = W.Read()
                assert(r.state == "net" and r.percent == 50 and style(W) == ("%.1f-%.1f"):format(25 - c[1], 75 - c[1]), ("test setup: %s yd before the middle, 50 of 100 yd guessed: %s, '%s'"):format(c[1], said(W), style(W)))
                assert(r.hint == c[2], ("%s yd before the middle: hint %s"):format(c[1], tostring(r.hint)))
                if c[1] == 0 then
                    W.At(10, 10, 0.1, 0)
                    advance(0.3)
                    assert(Near(W.Read().pos, 0.1) and W.Read().hint == true, ("0.1 yd along: 50 of 99.9 yd - the hint (at %s)"):format(tostring(W.Read().pos)))
                end
            end)
        end
        -- 4. guessed connectors: two of them one after the other are one stretch of 50 yd - faint; two of them with
        -- a ridden edge between are two gaps of 25 yd - drawn as ever. (Forwards and back.)
        local joined, apart = pieces(line(10, 12, 10)), pieces(line(10, 12, 10))
        WAYS.Ride(joined, { { 13, 10 }, { 13, 11 } })
        WAYS.Ride(joined, line(14, 16, 10))
        WAYS.Ride(apart, line(13, 14, 10))
        WAYS.Ride(apart, line(15, 16, 10))
        for _, c in ipairs({ { joined, 10, 16, "50.0-100.0", 33 }, { joined, 16, 10, "50.0-100.0", 33 }, { apart, 10, 16, "", 33 }, { apart, 16, 10, "", 33 } }) do
            run(c[1], function(W)
                W.At(c[2], 10)
                W.Run({ W.Node(c[3], 10) }, 2)
                local r = W.Read()
                assert(r.state == "net" and Near(r.yards, 150) and r.percent == c[5], ("test setup: 150 yd, two of six edges guessed: %s yd, %s%%"):format(tostring(r.yards), tostring(r.percent)))
                assert(style(W) == c[4], ("from %d to %d: '%s'"):format(c[2], c[3], style(W)))
                assert(said(W) == "net - -", "a third of the way: no hint: " .. said(W))
                dots(W)
            end)
        end
        -- 5. no usable way: the straight line is faint on both maps from 40 yd on, with every second dot; near: as ever
        run({}, function(W)
            WorldMapFrame:Show()
            W.At(10, 10)
            W.Run({ W.Node(16, 10) }, 2)
            assert(said(W) == "nonet direct hint", "test setup: 150 yd, an empty zone")
            local n, faint = head()
            assert(n > 0 and faint == n, ("150 yd without a way: every dot of the straight line faint: %d of %d"):format(faint, n))
            -- the same line with the option off: as ever, about twice the dots
            db.routeWaysOff = true
            ns.WaysOptionChanged()
            advance(0.5)
            local n0, faint0 = head()
            assert(faint0 == 0 and n0 >= 2 * n - 1 and n0 <= 2 * n + 2, ("the option off: no faint dot, twice the dots: %d (faint %d) against %d"):format(n0, faint0, n))
            db.routeWaysOff = nil
            ns.WaysOptionChanged()
            advance(0.5)
            assert(select(2, head()) == n, "the option on again: faint again")
            -- nearer than 40 yd the rest is drawn as ever (the result stays until S1 asks anew - there is no net here)
            W.At(16, 10, -45, 0)
            advance(0.5)
            assert(said(W) == "near - -" and select(2, head()) == 0, "45 yd left in the empty zone: near, no faint dot: " .. said(W))
        end)
        -- 6. the stand probe (F2.1 §1): the result becomes final while you stand - the line is drawn anew at once
        run({}, function(W)
            WorldMapFrame:Show()
            R.Reset()
            R.Work = function() return 0 end
            W.At(10, 10)
            W.Run({ W.Node(16, 10) }, 2)
            local n, faint = head()
            assert(said(W) == "pending - -" and n > 0 and faint == 0, ("the shared pieces not looked through: the line as ever: %d faint of %d"):format(faint, n))
            R.Work = keep.work
            settle()
            advance(0.3)
            local n1, faint1 = head()
            assert(said(W) == "nonet direct hint" and faint1 == n1 and n1 > 0 and n1 < n, ("final while you stand: the line faint at once: %d faint of %d (before %d dots)"):format(faint1, n1, n))
            -- ... and final no more (the switch off and on: looked through again): as ever at once
            R.Work = function() return 0 end
            R.Reset()
            advance(0.3)
            local n2, faint2 = head()
            assert(said(W) == "pending - -" and faint2 == 0 and n2 == n, ("not final any more, you standing: as ever at once: %d faint of %d"):format(faint2, n2))
        end)
        -- 7. the kinds change, the drawing does not (a check of the rest: ridden -> the guessed way back): nothing
        -- of it is seen before the style is made anew; then the dots are placed anew for the same way
        run(pieces(line(10, 14, 10)), function(W)
            WorldMapFrame:Show()
            W.At(10, 10)
            W.Run({ W.Node(14, 10) }, 2)
            assert(W.Read().state == "net" and style(W) == "" and dots(W) == 0, "test setup: 100 yd of ridden way, nothing faint")
            local nav = ns.WaysState()
            local disp = ns.WaysDisplay()
            local r = W.Read()
            local pub, srev = r.pub, r.srev
            local kind = nav.core.cf.kind
            kind[4], kind[5] = Core.GREV, Core.GREV -- (the second and third edge of the net, as the check writes them while it goes on)
            advance(0.5)
            assert(W.Read().srev == srev and style(W) == "" and dots(W) == 0, "kinds not confirmed yet: nothing of them is shown")
            assert(disp.StyleMake() == false, "the estimated stretches not found anew: the style is the same")
            disp.StyleScan() -- (what the check does when it is done and the rest is kept)
            assert(disp.StyleMake() == true, "the style made anew says that it changed")
            assert(W.Read().srev == srev + 1 and W.Read().pub == pub and style(W) == "25.0-75.0", "the same way, another style: " .. style(W))
            advance(0.5)
            local faint, all = dots(W)
            assert(faint >= 1 and faint < all, ("the dots placed anew for the same way: %d faint of %d"):format(faint, all))
            assert(disp.StyleMake() == false and W.Read().srev == srev + 1, "made again without a change: no new revision")
            -- the world map closed and opened, the minimap's line off: no dot keeps a colour that is not the style's
            WorldMapFrame:Hide()
            advance(0.3)
            WorldMapFrame:Show()
            db.routeLineMiniHidden = true
            advance(0.5)
            dots(W)
        end)
        -- 8. shared pieces let into the net are known ways; taken away again, no way is left - faint
        run({}, function(W)
            WorldMapFrame:Show()
            for x = 10, 15 do put(x, 10, 1, 0) end
            W.At(10, 10)
            W.Run({ W.Node(16, 10) }, 2)
            assert(W.Read().state == "net" and style(W) == "" and said(W) == "net - -", "six shared pieces to the target: a known way, nothing faint: " .. said(W))
            db.waysUseOff = true
            WS.State()
            advance(0.5)
            assert(said(W) == "nonet direct hint" and select(2, head()) > 0, "Use off: no way left - the straight line, faint: " .. said(W))
        end)
        -- 9. the thread (the game's drawing): the bit from you lies on it where the raw way's yards lie
        local bend = pieces(line(10, 14, 10))
        WAYS.Ride(bend, { { 14, 10 }, { 14, 11 }, { 14, 12 }, { 14, 13 }, { 14, 14 } })
        run(bend, function(W)
            WorldMapFrame:Show()
            W.At(10, 10, -45, 0)
            W.Run({ W.Node(14, 14) }, 3)
            local r = W.Read()
            local disp = ns.WaysDisplay()
            assert(r.state == "net" and disp.kind == "thread" and not r.straight, ("test setup: a way of the net, its thread shown: %s, %s"):format(r.state, tostring(disp.kind)))
            local st = r.style
            assert(st.n == 1 and st.a[1] == 0 and Near(st.b[1], 45), ("the thread: the bit from you, 45 yd, is its one faint stretch: %s"):format(style(W)))
            assert(said(W) == "net - -", "45 yd of the thread's length estimated: no hint: " .. said(W))
            local faint, all = dots(W)
            assert(faint >= 1 and faint < all, ("faint dots on the bit from you: %d of %d"):format(faint, all))
        end, { thread = true })
        -- ... and a way whose thread is given up: the straight line is shown, as with the option off - S1 says
        -- nothing about it (a drawing given up is no missing way)
        run(pieces(line(10, 12, 10)), function(W)
            WorldMapFrame:Show()
            Core.threadFactor = 0
            W.At(10, 10, -45, 0)
            W.Run({ W.Node(12, 10, 45, 0) }, 3)
            local r = W.Read()
            assert(r.state == "net" and r.straight, "test setup: a way of the net, shown as the straight line")
            local n, faint = head()
            assert(said(W) == "other - -" and n > 0 and faint == 0, ("a way found, its drawing given up: nothing said, nothing faint: %s, %d of %d"):format(said(W), faint, n))
        end, { thread = true })
    elseif part == "window" then
        -- (F2 §3, F2.1 §2; Codex M4) the run window's line "Way to the current target is mostly estimated."
        local panel = GathercraftPanel
        local est, shared, source = assert(panel.estText, "the run window has no line for the estimated way"), panel.sharedText, panel.sourceText
        local KEY = "Way to the current target is mostly estimated."
        local TEXT = L[KEY]
        -- (0.2.6-m1b) every language has the line now: German word for word, the others their own translation (not the
        -- English any more), English the key
        local loc = ({ enGB = "enUS", esMX = "esES" })[GetLocale()] or GetLocale()
        local own = loc ~= "enUS" and ns.Locales[loc] and ns.Locales[loc][KEY]
        assert(TEXT == (loc == "deDE" and "Weg zum aktuellen Ziel ist überwiegend geschätzt." or own or KEY), "the line's text: " .. tostring(TEXT))
        assert(loc == "enUS" or (own and own ~= KEY), loc .. ": the line is not translated")
        local keepLeft = ns.WaysSharedLeft
        local function lines()
            return ("%s %s %s h%d y%d"):format(source:IsShown() and "source" or "-", shared:IsShown() and "shared" or "-", est:IsShown() and "estimated" or "-", panel:GetHeight(), panel.estY)
        end
        local ok, err = pcall(function()
            run({}, function(W)
                W.At(10, 10)
                W.Run({ W.Node(16, 10) }, 2)
                assert(said(W) == "nonet direct hint" and ns.WaysHint(ns.run) == true, "test setup: 150 yd, an empty zone")
                assert(est:GetText() == TEXT and lines() == "source - estimated h120 y41", "the whole window: the line above the way's line, the window as high as ever: " .. lines())
                -- together with "Some shared ways left out.": both are seen, the window is one line higher
                ns.WaysSharedLeft = function() return true end
                ns.UpdateRunSource()
                assert(lines() == "source shared estimated h131 y52", "both lines: one above the other, 11 px more: " .. lines())
                ns.WaysSharedLeft = keepLeft
                ns.UpdateRunSource()
                assert(lines() == "source - estimated h120 y41", "the shared ways' line gone: as before: " .. lines())
                -- the slim window, the hidden window, fishing: no line
                db.panelCompact = true
                ns.PanelLayout()
                assert(not est:IsShown() and not source:IsShown() and panel:GetHeight() == 32, "the slim window has no such line: " .. lines())
                db.panelCompact = nil
                ns.PanelLayout()
                assert(lines() == "source - estimated h120 y41", "the whole window again: " .. lines())
                db.runPanelHidden = true
                ns.UpdateRunSource()
                assert(not est:IsShown(), "the window hidden: no line")
                db.runPanelHidden = nil
                panel.fishing = true
                ns.UpdateRunSource()
                assert(not est:IsShown(), "fishing: no line")
                panel.fishing = nil
                ns.UpdateRunSource()
                assert(est:IsShown(), "test setup: shown again")
                -- no line drawn at all (the arrow alone): no line in the window; a line on again: there again
                db.routeLineHidden, db.routeLineMiniHidden = true, true
                advance(0.3)
                assert(lines() == "source - - h120 y41", "both map lines off: nothing is said: " .. lines())
                db.routeLineMiniHidden = nil
                advance(0.3)
                assert(est:IsShown(), "the minimap's line on: the line again")
                -- near the target: gone at once (told by S1, no tick of the window)
                W.At(16, 10, -45, 0)
                advance(0.3)
                assert(said(W) == "near - -" and lines() == "source - - h120 y41", "45 yd left: no line: " .. lines())
                -- the option off: no line at all
                W.At(10, 10)
                advance(0.3)
                assert(est:IsShown(), "test setup: far again")
                db.routeWaysOff = true
                ns.WaysOptionChanged()
                advance(0.3)
                assert(lines() == "- - - h120 y41", "the option off: neither line: " .. lines())
            end)
            -- a way of the net that is mostly estimated (Codex' 90 of 140 yd): the same line, beside "Path: ridden ways"
            run(pieces(line(10, 12, 10)), function(W)
                W.At(10, 10, -45, 0)
                W.Run({ W.Node(12, 10, 45, 0) }, 2)
                assert(source:GetText() == L["Path: ridden ways"] and lines() == "source - estimated h120 y41", "90 of 140 yd: the line with the way's source: " .. lines())
                W.At(10, 10)
                advance(0.5)
                assert(lines() == "source - - h120 y41", "45 of 95 yd left: the line is gone: " .. lines())
            end)
            -- the run's end: nothing stays
            assert(not est:IsShown() and not source:IsShown(), "after the run: no line")
        end)
        ns.WaysSharedLeft = keepLeft
        panel.fishing = nil
        if not ok then error(err, 0) end
    elseif part == "chat" then
        -- (F2 §4, F2.1 §2; Codex N1, R2-M2) the chat call: once a zone and session, by the switch of the donation's hint
        assert(ns.WaysEstimatedCall and ns.WaysEstimatedZones, "the chat call is missing")
        local WITH = L["Your way to the current target in %s is mostly estimated. Ride there with Gathercraft and donate your ways (Options > Sharing) to improve routes for everyone."]
        local WITHOUT = L["Your way to the current target in %s is mostly estimated. Ride there with Gathercraft to improve your routes."]
        if GetLocale() == "deDE" then
            assert(WITH == "Dein Weg zum aktuellen Ziel in %s ist überwiegend geschätzt. Reite dort mit Gathercraft und spende deine Wege (Optionen > Teilen), damit die Routen für alle besser werden."
                and WITHOUT == "Dein Weg zum aktuellen Ziel in %s ist überwiegend geschätzt. Reite dort mit Gathercraft, damit deine Routen besser werden.", "the German texts")
        end
        -- the calls among what was printed (a run prints lines of its own): how many, and the last one
        local function calls()
            local n, last = 0, nil
            for _, line in ipairs(printed) do
                if line:find("Hyjal", 1, true) then n, last = n + 1, line end
            end
            return n, last
        end
        local hints = db.waysDonationHints
        -- 1. the empty zone, 150 yd: nothing while the shared pieces are still looked through; then exactly one call
        run({}, function(W)
            ns.GetZoneName = function(mapID) return mapID == Z and "Hyjal" or "?" end
            ns.WaysDonationLink = function() return "https://example.org/form" end
            R.Reset()
            R.Work = function() return 0 end
            W.At(10, 10)
            W.Run({ W.Node(16, 10) }, 3)
            assert(said(W) == "pending - -" and calls() == 0, "the result not final: the chat is still")
            R.Work = keep.work
            settle()
            advance(1)
            assert(said(W) == "nonet direct hint" and calls() == 1 and select(2, calls()) == WITH:format("Hyjal"), "final: one call, with the zone's name: " .. tostring(select(2, calls())))
            advance(5)
            W.At(11, 10)
            advance(2)
            assert(calls() == 1, "riding on: no second call")
            -- the next run in the same zone, the same session: none
            ns.StopRun(true)
            advance(0.5)
            W.Run({ W.Node(16, 10) }, 2)
            assert(said(W) == "nonet direct hint" and calls() == 1, "another run in the same zone: no second call")
            assert(db.waysDonationHints == hints, "the marker of the hint after 2,000 path steps is not touched")
        end)
        -- 2. no form linked: the call without the donation; near, and no line drawn: none
        run({}, function(W)
            ns.GetZoneName = function() return "Hyjal" end
            ns.WaysDonationLink = function() return nil end
            W.At(10, 10)
            W.Run({ W.Node(10, 10, 45, 0) }, 2)
            assert(said(W) == "near - -" and calls() == 0, "a near target: no call")
            ns.StopRun(true)
            db.routeLineHidden, db.routeLineMiniHidden = true, true
            W.Run({ W.Node(16, 10) }, 2)
            assert(said(W) == "nonet direct -" and calls() == 0, "no line drawn: no call")
            db.routeLineHidden = nil
            advance(0.5)
            assert(calls() == 1 and select(2, calls()) == WITHOUT:format("Hyjal"), "a line drawn, no form: the call without the donation: " .. tostring(select(2, calls())))
        end)
        -- 3. the switch "Donation hint in chat" off: nothing, and the zone is not used up; on: the call
        run({}, function(W)
            ns.GetZoneName = function() return "Hyjal" end
            db.waysDonationHintOff = true
            W.At(10, 10)
            W.Run({ W.Node(16, 10) }, 2)
            assert(said(W) == "nonet direct hint" and calls() == 0 and next(ns.WaysEstimatedZones) == nil, "the switch off: no call, the zone not used up (the maps and the window say it all the same)")
            db.waysDonationHintOff = nil
            advance(0.5)
            assert(calls() == 1, "the switch on: the call")
        end)
        -- 4. Codex' pair: no exit, then parts - the same zone, one call in all
        run(pieces(line(10, 11, 10)), function(W)
            ns.GetZoneName = function() return "Hyjal" end
            W.At(10, 10)
            W.Run({ W.Node(16, 10) }, 2)
            assert(said(W) == "noexit direct hint" and calls() == 1, "no exit: the call")
            local e = pieces(line(10, 11, 10))
            WAYS.Ride(e, line(15, 16, 10))
            repiece(W, e)
            advance(1)
            assert(said(W) == "parts direct hint" and calls() == 1, "parts in the same zone: no second call")
        end)
        -- 5. a way of the net that is mostly estimated (90 of 140 yd), many pieces elsewhere in the zone: the call
        -- is about this way - the same with them and without
        local busy = pieces(line(10, 12, 10))
        for y = 100, 129 do WAYS.Ride(busy, line(10, 59, y)) end
        for _, e in ipairs({ pieces(line(10, 12, 10)), busy }) do
            run(e, function(W)
                ns.GetZoneName = function() return "Hyjal" end
                W.At(10, 10, -45, 0)
                W.Run({ W.Node(12, 10, 45, 0) }, 3)
                local r = W.Read()
                assert(r.state == "net" and Near(r.yards, 140) and said(W) == "net - hint", ("%d pieces: 90 of 140 yd: %s"):format(db.paths.total, said(W)))
                assert(calls() == 1, "one call")
            end)
        end
        -- 6. zones: A, B, A again - one call each zone; the game's zone counts (S1 gives it), nothing else
        for k in pairs(ns.WaysEstimatedZones) do ns.WaysEstimatedZones[k] = nil end
        local keepPrint, keepName = ns.Print, ns.GetZoneName
        local said2 = {}
        ns.Print = function(t) said2[#said2 + 1] = t end
        ns.GetZoneName = function(mapID) return "zone " .. mapID end
        local a, b, c, d = ns.WaysEstimatedCall(Z), ns.WaysEstimatedCall(Z + 1), ns.WaysEstimatedCall(Z), ns.WaysEstimatedCall(nil)
        ns.Print, ns.GetZoneName = keepPrint, keepName
        for k in pairs(ns.WaysEstimatedZones) do ns.WaysEstimatedZones[k] = nil end
        assert(a == true and b == true and c == false and d == false and #said2 == 2 and said2[1]:find("zone " .. Z, 1, true) and said2[2]:find("zone " .. (Z + 1), 1, true),
            "A, B, A again, no zone: two calls")
    elseif part == "legend" then
        -- (F2 §5) the legend: the two switches of the line say what faint means and where the checked part ends;
        -- the option of the ridden ways names the shared ways too
        local f = assert(io.open(env.root .. "/Options.lua", "rb"))
        local src = f:read("*a")
        f:close()
        local FAINT, PREVIEW = "Faint: estimated course or unconfirmed direction.", "Beyond the next target: preview, not checked."
        local SHARED = "Shared ways that are let in are used too."
        for _, label in ipairs({ "Show route line", "Route line on the minimap" }) do
            local a = assert(src:find('AddCheck("' .. label .. '"', 1, true), "the switch " .. label)
            local b = assert(src:find("AddCheck(", a + 10, true) or src:find("AddLineLength()", a, true))
            local own = src:sub(a, b)
            assert(own:find(FAINT, 1, true) and own:find(PREVIEW, 1, true), label .. ": the tooltip has the two lines of the legend")
        end
        local a = assert(src:find('AddCheck("Route line and arrow follow your ridden paths"', 1, true))
        local own = src:sub(a, assert(src:find("AddHint(", a, true)))
        assert(own:find(SHARED, 1, true) and own:find("Uses the ways you have ridden yourself.", 1, true), "the option of the ridden ways names the shared ways let in")
        if GetLocale() == "deDE" then
            assert(L[FAINT] == "Blass: geschätzter Verlauf oder unbestätigte Richtung." and L[PREVIEW] == "Hinter dem nächsten Ziel: Vorschau, nicht geprüft."
                and L[SHARED] == "Zugelassene geteilte Wege werden ebenfalls genutzt.", "the German texts of the legend")
        else
            -- (0.2.6-m1b) the other languages have their own texts now (not the English any more); English the keys
            local loc = ({ enGB = "enUS", esMX = "esES" })[GetLocale()] or GetLocale()
            local t = loc ~= "enUS" and ns.Locales[loc] or {}
            for _, key in ipairs({ FAINT, PREVIEW, SHARED }) do
                assert(L[key] == (t[key] or key), loc .. ": the legend's text is not the language's: " .. tostring(L[key]))
                assert(loc == "enUS" or (t[key] and t[key] ~= key), loc .. ": the legend's text is not translated: " .. key)
            end
        end
    elseif part == "border" then
        -- (Codex' check of the build, M1; order T2 Nachtrag 2 part C) the 50 yd of "near" on the way: with a net in
        -- use and no way of it to the target, the nearness counts at once - not only at the next search, a square
        -- further. A net far off: no entry.
        local far = function() return pieces(line(10, 60, 100)) end
        -- 1. Codex' first: 60 yd, no entry - faint, said; 15 yd on (45 yd): near at once, without a search
        run(far(), function(W)
            W.At(10, 10)
            W.Run({ W.Node(12, 10, 10, 0) }, 2)
            assert(said(W) == "noentry direct hint" and ns.WaysHint(ns.run), "test setup: 60 yd, a net far off: no entry - estimated: " .. said(W))
            local requests = diag.requests
            W.At(10, 10, 15, 0)
            advance(0.5)
            assert(said(W) == "near - -", "15 yd on, 45 yd to the target: near, nothing estimated: " .. said(W))
            assert(not ns.WaysHint(ns.run), "... the run window's line is gone")
            assert(diag.requests == requests, "... at once: no search was needed for it")
            -- ... a step back within the 50 yd: still near
            W.At(10, 10, 12, 0)
            advance(0.5)
            assert(said(W) == "near - -", "48 yd: near: " .. said(W))
        end)
        -- 2. Codex' second: 45 yd, near; 10 yd away from the target (55 yd): looked at anew, exactly once - no entry
        run(far(), function(W)
            W.At(10, 10, 15, 0)
            W.Run({ W.Node(12, 10, 10, 0) }, 2)
            assert(said(W) == "near - -", "test setup: 45 yd: near: " .. said(W))
            local requests = diag.requests
            W.At(10, 10, 5, 0)
            advance(0.5)
            assert(said(W) == "noentry direct hint", "10 yd away, 55 yd to the target: looked at anew - no entry, estimated: " .. said(W))
            assert(diag.requests == requests + 1, "... by one search: " .. (diag.requests - requests))
            advance(2)
            assert(diag.requests == requests + 1 and said(W) == "noentry direct hint", "... and no more while you stand: " .. (diag.requests - requests))
            -- ... in again and out again: once more, one search
            W.At(10, 10, 15, 0)
            advance(0.5)
            assert(said(W) == "near - -" and diag.requests == requests + 1, "in again: near, no search: " .. said(W))
            W.At(10, 10, 4, 0)
            advance(0.5)
            assert(said(W) == "noentry direct hint" and diag.requests == requests + 2, "out again: one more search: " .. said(W))
        end)
        -- 3. exactly 50 yd is not near: from 60 yd to it nothing changes; from 45 yd to it: looked at anew
        run(far(), function(W)
            W.At(10, 10)
            W.Run({ W.Node(12, 10, 10, 0) }, 2)
            local requests = diag.requests
            W.At(10, 10, 10, 0)
            advance(0.5)
            assert(said(W) == "noentry direct hint" and diag.requests == requests, "from 60 to exactly 50 yd: not near, nothing asked: " .. said(W))
            W.At(10, 10, 15, 0)
            advance(0.5)
            assert(said(W) == "near - -", "45 yd: near: " .. said(W))
            W.At(10, 10, 10, 0)
            advance(0.5)
            assert(said(W) == "noentry direct hint" and diag.requests == requests + 1, "from 45 to exactly 50 yd: looked at anew, no entry: " .. said(W))
        end)
        -- 4. a way of the net that is shown and still holds keeps its rules: within 50 yd of the target it stays
        run(pieces(line(10, 20, 10)), function(W)
            W.At(10, 10)
            W.Run({ W.Node(20, 10) }, 2)
            assert(W.Read().state == "net" and said(W) == "net - -", "test setup: a ridden way to the target")
            local requests = diag.requests
            for x = 11, 18 do
                W.At(x, 10)
                advance(0.3)
            end
            W.At(18, 10, 12, 0)
            advance(0.5)
            assert(W.Read().state == "net" and said(W) == "net - -" and diag.requests == requests, "38 yd before the target on the way shown: the way of the net, as before: " .. said(W))
        end)
        -- 5. the empty zone's own rule is what it was (nothing to build a net of: the nearness by your place)
        run({}, function(W)
            W.At(10, 10)
            W.Run({ W.Node(12, 10, 10, 0) }, 2)
            assert(said(W) == "nonet direct hint", "60 yd in an empty zone: " .. said(W))
            W.At(10, 10, 15, 0)
            advance(0.5)
            assert(said(W) == "near - -", "45 yd in an empty zone: " .. said(W))
            W.At(10, 10, 5, 0)
            advance(0.5)
            assert(said(W) == "nonet direct hint", "55 yd in an empty zone: " .. said(W))
        end)
    else
        error("unknown part: " .. tostring(part))
    end
end
