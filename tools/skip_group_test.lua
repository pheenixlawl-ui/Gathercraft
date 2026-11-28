-- (0.2.5 a10) Skip leaves out the group of spawn points around the target: the tests 1-17 of the concept "Skip
-- überspringt die Gruppe" (Fassung 2 with Nachtrag 2.1; Codex' rounds 1-4), in Smart and in Loop. Called by
-- tools/smoke_test.lua, one step per part: assert(loadfile(ROOT .. "/tools/skip_group_test.lua"))()(part, H).
--
-- The rule (Route.lua, SkipNode): a circle of R = max(30 yd, the arrival radius) round the target, its edge in it,
-- no spreading over neighbours. Smart: the run's points of a kind the filter weighs above 0; Loop: the points of the
-- round being ridden. The target is always left out (upAt gone, its time out by the larger of the two, visited, one
-- line in the visit log). A neighbour is left alone altogether when it was seen up less than 180 s ago, is being
-- checked, unreachable, has any time out running or was visited; every other one that is open at all (the loose rule,
-- a low chance too) gets the skip's time out, visited, one line in the visit log and counts once for the message.
-- Nothing is learned: an open pass of the target and of each neighbour left out ends without a word (its last pass
-- stays), no new one begins until the skip's time is over; no harvest, no miss, no check, no self-healing. One plan.
--
-- The world: zone 1476 of the mock (5000 x 3333 yd), the spots placed in yards round its middle.
local Z = 1476
local MSG1 = "%s left out for %d min."
local MSGN = "%s and %d spots nearby left out for %d min."
-- (Sven, 28.11.2026) one neighbour: the singular, its own text - never "1 spots"
local ONE = "%s and 1 spot nearby left out for %d min."
-- the languages without a plural of their own: there the singular may read as the plural with 1
local NO_PLURAL = { koKR = true, zhCN = true, zhTW = true }

return function(part, H)
    local ns, slash, advance, player = H.ns, H.slash, H.advance, H.player
    local function At(dx, dy) return 0.5 + dx / 5000, 0.5 + dy / 3333 end
    local spotAt = {} -- spot -> { dx, dy }
    local function Spot(dx, dy, name, id, kind)
        local x, y = At(dx, dy)
        local s = { id = id or "o1731", name = name or "Copper Vein", type = kind or "ore", x = x, y = y, count = 3, last = 1 }
        spotAt[s] = { dx, dy }
        return s
    end
    local keep = { nodes = ns.db.nodes[Z], mode = ns.db.routeMode, arrive = ns.db.arriveDist, left = ns.VisitLogLeftOut,
        visit = ns.VisitLogVisit, heal = ns.SyncSelfHeal, share = ns.SyncShare, unpark = ns.SyncUnpark, query = ns.SyncQueryRouteZones,
        map = player.map, x = player.x, y = player.y, short = ns.db.loopShort, enabled = ns.db.sync.enabled, public = ns.db.sync.public,
        listeners = {} }
    for i, f in ipairs(ns.nodeListeners) do keep.listeners[i] = f end
    -- every "left out" written to the visit log, and every visit judged
    local logged, judged = {}, {}
    ns.VisitLogLeftOut = function(n, result, seconds)
        logged[#logged + 1] = { node = n, result = result, s = seconds }
        if keep.left then return keep.left(n, result, seconds) end
    end
    ns.VisitLogVisit = function(c, result)
        judged[c.node] = result
        if keep.visit then return keep.visit(c, result) end
    end
    local function Logged(n)
        local c = 0
        for _, e in ipairs(logged) do
            if e.node == n then
                assert(e.result == "skipped" and e.s == 300, ("%s: logged as %s for %s s"):format(n.name, tostring(e.result), tostring(e.s)))
                c = c + 1
            end
        end
        return c
    end
    local function Start(spots, loop, px, py)
        if ns.run then ns.StopRun(true) end
        ns.db.nodes[Z] = spots
        ns.db.routeMode = loop and "loop" or nil
        player.map = Z
        player.x, player.y = At(px, py)
        ns.StartRun("ore", Z)
        advance(1)
        local run = assert(ns.run, "test setup: no run")
        assert((run.loopMode and true or false) == (loop and true or false), "test setup: the route type")
        return run
    end
    local function PointOf(n)
        for _, p in ipairs(ns.run.points) do if p.node == n then return p end end
        error("test setup: not among the run's points: " .. tostring(n and spotAt[n] and table.concat(spotAt[n], ",")))
    end
    local function Dist(a, b)
        local pa, pb = PointOf(a), PointOf(b)
        local dx, dy = pa.wx - pb.wx, pa.wy - pb.wy
        return math.sqrt(dx * dx + dy * dy)
    end
    local function Aim(n)
        local run = ns.run
        run.target, run.targetPoint, run.targetBest = n, PointOf(n), nil
    end
    local function Name(n) return n and spotAt[n] and ("the spot at " .. spotAt[n][1] .. "," .. spotAt[n][2]) or tostring(n and n.name) end
    local function Said(from, text)
        for i = from + 1, #H.log do if H.log[i]:find(text, 1, true) then return true end end
        return false
    end
    local function Skip() local mark = #H.log slash("skip") return mark end
    -- everything of a spot the skip may not touch
    local FIELDS = { "upAt", "emptyUntil", "emptyAt", "unreachUntil", "hits", "misses", "emptyStreak", "learnStay", "seenAt" }
    local function Snap(n)
        local run = ns.run
        local s = {}
        for _, k in ipairs(FIELDS) do s[k] = n[k] end
        s.visited = run.visited[n] or false
        s.pending = run.pending and run.pending[n]
        s.lastPass = run.lastPass and run.lastPass[n]
        s.skip = run.skipUntil and run.skipUntil[n]
        s.logged = Logged(n)
        return s
    end
    local function Same(n, s, what)
        local t = Snap(n)
        for _, k in ipairs({ "upAt", "emptyUntil", "emptyAt", "unreachUntil", "hits", "misses", "emptyStreak", "learnStay", "seenAt",
            "visited", "pending", "lastPass", "skip", "logged" }) do
            assert(t[k] == s[k], ("%s (%s) was touched: %s %s -> %s"):format(Name(n), what, k, tostring(s[k]), tostring(t[k])))
        end
    end
    -- (0.2.5 a10, Codex' check of a10, M1) what a skip must not learn, field by field from a fixed list - also where
    -- it was nil before (a table with pairs() would not see a field that was not there)
    local LEARN = { "hits", "misses", "emptyStreak", "learnStay", "emptyAt" }
    local function Learned(n) local s = {} for i, k in ipairs(LEARN) do s[i] = n[k] end return s end
    local function SameLearned(n, before, what)
        for i, k in ipairs(LEARN) do
            assert(n[k] == before[i], ("%s learned from the skip (%s): %s %s -> %s"):format(Name(n), what, k, tostring(before[i]), tostring(n[k])))
        end
    end
    -- left out by the skip at `now`: visited, the skip's time out, once in the visit log, no pass, a skip mark
    local function Out(n, now, what)
        local run = ns.run
        assert(run.visited[n], ("%s (%s) is not visited"):format(Name(n), what))
        assert(n.emptyUntil == now + 300, ("%s (%s): time out until %s, wanted %d"):format(Name(n), what, tostring(n.emptyUntil and n.emptyUntil - now), 300))
        assert(Logged(n) == 1, ("%s (%s): %d lines in the visit log"):format(Name(n), what, Logged(n)))
        assert(not (run.pending and run.pending[n]), ("%s (%s): its pass still open"):format(Name(n), what))
        assert(run.skipUntil and run.skipUntil[n] == now + 300, ("%s (%s): no skip mark until %d"):format(Name(n), what, now + 300))
    end
    local function Message(from, n, count)
        local L = ns.L
        local want = count == 1 and L[ONE]:format(n.name, 5) or count > 0 and L[MSGN]:format(n.name, count, 5) or L[MSG1]:format(n.name, 5)
        assert(Said(from, want), "the skip did not say: " .. want)
        if count > 0 then assert(not Said(from, L[MSG1]:format(n.name, 5)), "the old message with neighbours left out") end
        local plural = L[MSGN]:format(n.name, 1, 5)
        if count == 1 and plural ~= want then assert(not Said(from, plural), "the plural with one neighbour: " .. plural) end
        local lines = 0
        for i = from + 1, #H.log do
            if H.log[i]:find(want, 1, true) or H.log[i]:find(L[MSG1]:format(n.name, 5), 1, true) then lines = lines + 1 end
        end
        assert(lines == 1, "the skip said it " .. lines .. " times")
    end
    local function Done()
        if ns.run then ns.StopRun(true) end
        ns.db.nodes[Z], ns.db.routeMode, ns.db.arriveDist, ns.db.loopShort = keep.nodes, keep.mode, keep.arrive, keep.short
        ns.VisitLogLeftOut, ns.VisitLogVisit, ns.SyncSelfHeal, ns.SyncShare, ns.SyncUnpark, ns.SyncQueryRouteZones =
            keep.left, keep.visit, keep.heal, keep.share, keep.unpark, keep.query
        ns.db.sync.enabled, ns.db.sync.public = keep.enabled, keep.public
        for i = #ns.nodeListeners, 1, -1 do ns.nodeListeners[i] = nil end
        for i, f in ipairs(keep.listeners) do ns.nodeListeners[i] = f end
        player.map, player.x, player.y = keep.map, keep.x, keep.y
    end

    local ok, err = pcall(function()
        if part == "smart" then
            -- Tests 1, 4, 11 and the sync: spots at 0, 8 and 15 yd, a fourth at 45 yd; a herb 10 yd off in an ore run,
            -- a vein of a kind the run weighs 0. Skip at the first from 120 yd: the three are out, the next target is
            -- the one at 45 yd; nothing learned (also after the checks would have come due), nothing sent.
            local A, B, C, D = Spot(0, 0), Spot(8, 0), Spot(0, 15), Spot(45, 0)
            local herb = Spot(0, 10, "Peacebloom", "o1618", "herb")
            local tin = Spot(-10, 0, "Tin Vein", "o1732")
            local run = Start({ A, B, C, D, herb, tin }, false, -120, 0)
            for _, p in ipairs(run.points) do assert(p.node ~= herb, "test setup: a herb in an ore run") end
            assert(math.abs(Dist(A, B) - 8) < 0.01 and math.abs(Dist(A, C) - 15) < 0.01 and math.abs(Dist(A, D) - 45) < 0.01, "test setup: the distances")
            local pTin = PointOf(tin)
            assert(pTin.kind ~= PointOf(A).kind, "test setup: tin and copper of one kind")
            Aim(A)
            run.weights[pTin.kind] = 0 -- (the filter weighs this kind 0, e.g. your skill is too low for it)
            -- B twice among the run's points: the same spot counts once
            local pB = PointOf(B)
            local dup = {}
            for k, v in pairs(pB) do dup[k] = v end
            dup.wx = dup.wx + 2
            table.insert(run.points, dup)
            local snaps = { [D] = Snap(D), [herb] = Snap(herb), [tin] = Snap(tin) }
            local learn = {}
            for _, n in ipairs({ A, B, C }) do learn[n] = Learned(n) end
            local done, heals, calls, listened = run.done, 0, 0, 0
            ns.SyncSelfHeal = function(...) heals = heals + 1 return keep.heal(...) end
            ns.SyncShare = function(...) calls = calls + 1 return keep.share(...) end
            ns.SyncUnpark = function(...) calls = calls + 1 return keep.unpark(...) end
            ns.SyncQueryRouteZones = function(...) calls = calls + 1 return keep.query(...) end
            for i, f in ipairs(keep.listeners) do ns.nodeListeners[i] = function(...) listened = listened + 1 return f(...) end end
            local sent, queued = #H.sent, ns.SyncQueued()
            local gen, plans = ns.WaysSync.State().generation, run.planGen
            local now = time()
            local mark = Skip()
            assert(run.planGen == plans + 1, ("the skip planned %d times, wanted once"):format(run.planGen - plans))
            for i = #run.points, 1, -1 do if run.points[i] == dup then table.remove(run.points, i) end end
            for i, f in ipairs(keep.listeners) do ns.nodeListeners[i] = f end
            assert(#H.sent == sent and ns.SyncQueued() == queued and calls == 0 and listened == 0, ("the skip sent or shared something: %d messages, %d queued, %d sync calls, %d node changes"):format(#H.sent - sent, ns.SyncQueued() - queued, calls, listened))
            assert(ns.WaysSync.State().generation == gen, "the skip changed the ways' sync")
            -- 1. the three are out, the next target is the one at 45 yd
            for _, n in ipairs({ A, B, C }) do Out(n, now, n == A and "the target" or "a neighbour") end
            assert(A.upAt == nil, "the target's sighting stays")
            assert(run.target == D, "the next target is " .. Name(run.target) .. ", not the one at 45 yd")
            -- 4. a herb in an ore run, a kind of weight 0, the spot at 45 yd: untouched
            for n, s in pairs(snaps) do Same(n, s, "outside the circle or the filter") end
            Message(mark, A, 2)
            -- 11. nothing learned, also once the checks would have come due; no check, no self-healing
            advance(30)
            for _, n in ipairs({ A, B, C }) do SameLearned(n, learn[n], n == A and "the target" or "a neighbour") end
            assert(run.done == done and heals == 0, ("the skip counted a visit (%d) or healed (%d)"):format(run.done - done, heals))
            for _, c in ipairs(run.checking) do assert(c.node ~= A and c.node ~= B and c.node ~= C, "a check of a skipped spot: " .. Name(c.node)) end
            -- and in the 30 s after it no node message of the zone (the zone's question "Q:" of the run's start may come)
            for i = sent + 1, #H.sent do assert(not tostring(H.sent[i]):find("N:" .. Z, 1, true), "a node message of the zone after the skip: " .. tostring(H.sent[i])) end
        elseif part == "radius" then
            -- Test 2: R = 30 with the default radius (25): a spot at exactly 30 yd is in, one at 30.5 and one at 35 yd are not;
            -- with the arrival radius 40, R = 40: both are in. Test 3: a chain 0/25/50 with R = 30 - the 50 yd one stays open.
            local A, E30, E31, P35, F = Spot(0, 0), Spot(30, 0), Spot(-30.5, 0), Spot(0, 35), Spot(200, 0)
            local run = Start({ A, E30, E31, P35, F }, false, -150, 0)
            assert(ns.ArriveDistance() == 25, "test setup: the default arrival radius")
            assert(Dist(A, E30) == 30, "test setup: not exactly 30 yd: " .. Dist(A, E30))
            assert(Dist(A, E31) > 30 and Dist(A, E31) < 30.6 and math.abs(Dist(A, P35) - 35) < 0.1, "test setup: the distances")
            Aim(A)
            local s31, s35, sF = Snap(E31), Snap(P35), Snap(F)
            local now = time()
            local mark = Skip()
            Out(A, now, "the target") Out(E30, now, "at R")
            Same(E31, s31, "0.5 yd over R") Same(P35, s35, "35 yd with R = 30") Same(F, sF, "far")
            Message(mark, A, 1)
            -- the arrival radius 40
            ns.db.arriveDist = 40
            A, E30, E31, P35, F = Spot(0, 0), Spot(30, 0), Spot(-30.5, 0), Spot(0, 35), Spot(200, 0)
            run = Start({ A, E30, E31, P35, F }, false, -150, 0)
            Aim(A)
            sF = Snap(F)
            now = time()
            mark = Skip()
            for _, n in ipairs({ A, E30, E31, P35 }) do Out(n, now, "R = 40") end
            Same(F, sF, "far")
            Message(mark, A, 3)
            ns.db.arriveDist = nil
            -- 3. the chain
            local C25, C50
            A, C25, C50 = Spot(0, 0), Spot(25, 0), Spot(50, 0)
            run = Start({ A, C25, C50 }, false, -150, 0)
            Aim(A)
            local s50 = Snap(C50)
            now = time()
            mark = Skip()
            Out(A, now, "the target") Out(C25, now, "25 yd")
            Same(C50, s50, "50 yd, 25 yd from a neighbour")
            assert(run.target == C50, "the next target is " .. Name(run.target))
            Message(mark, A, 1)
        elseif part == "far" then
            -- Test 6, Smart: a neighbour the line does not show right now (the quick plan draws the nearest 100 points,
            -- Prune leaves some out) is out too and does not come up after the next plans.
            local A, N, D = Spot(0, 0), Spot(12, 0), Spot(60, 0)
            local run = Start({ A, N, D }, false, -150, 0)
            Aim(A)
            for i = #run.path, 1, -1 do if run.path[i].node == N then table.remove(run.path, i) end end
            local now = time()
            local mark = Skip()
            Out(A, now, "the target") Out(N, now, "not on the line")
            Message(mark, A, 1)
            assert(run.target == D, "the next target is " .. Name(run.target))
            for _ = 1, 4 do
                advance(4)
                assert(run.target ~= N, "the neighbour came back as the target")
                for _, p in ipairs(run.path or {}) do assert(p.node ~= N, "the neighbour came back on the line") end
            end
            -- Test 6, Loop: a round of ten on a circle and a spot 10 yd beside one of them. Skip at the first of the
            -- two in the round's direction: the next target is the point after the pair - not the neighbour, and not
            -- a point that is nearer to you but was passed already; two regular open points follow.
            local ring = {}
            for k = 0, 9 do local a = k * math.pi / 5 ring[#ring + 1] = Spot(600 * math.cos(a), 600 * math.sin(a)) end
            local T0, N0 = ring[1], Spot(600, 10)
            local list = {}
            for _, s in ipairs(ring) do list[#list + 1] = s end
            list[#list + 1] = N0
            run = Start(list, true, 0, 0)
            local loop, n = run.loop, #run.loop
            assert(n == 11, "test setup: a round of " .. n)
            local iT, iN = run.loopIndex[T0], run.loopIndex[N0]
            assert(iT and iN and ((iN - iT) % n == 1 or (iT - iN) % n == 1), "test setup: the two spots not side by side in the round")
            local first, second = T0, N0
            if (iT - iN) % n == 1 then first, second = N0, T0 end
            local i1 = run.loopIndex[first]
            local before, B, C, X = loop[(i1 - 2) % n + 1], loop[(i1 + 1) % n + 1], loop[(i1 + 2) % n + 1], loop[(i1 - 3) % n + 1]
            -- you are 60 yd off X, the round's last reached point is the one before the pair
            local xy = spotAt[X]
            player.x, player.y = At(xy[1] * 1.1, xy[2] * 1.1)
            advance(1)
            run.loopPos = run.loopIndex[before]
            Aim(first)
            local pX, pB = PointOf(X), PointOf(B)
            local wx, wy = LibStub("HereBeDragons-2.0"):GetPlayerWorldPosition()
            assert(math.sqrt((pX.wx - wx) ^ 2 + (pX.wy - wy) ^ 2) < math.sqrt((pB.wx - wx) ^ 2 + (pB.wy - wy) ^ 2) - 300, "test setup: X is not nearer")
            now = time()
            mark = Skip()
            Out(first, now, "the target") Out(second, now, "beside it in the round")
            Message(mark, first, 1)
            assert(run.target == B, "the next target is " .. Name(run.target) .. ", not the point after the pair")
            assert(not run.visited[C] and not run.visited[X], "the points after the pair are not open")
        elseif part == "loopout" then
            -- Test 6 (a shorter round) and test 17: a dense patch of 24 and 12 lonely spots (as in the step "Loop gets
            -- shorter"), a spot T in the middle of the patch with M 12 yd and N 10 yd beside it, and a pair E/F off the
            -- patch. The round gets shorter (the passes of a busy zone) and N, E and F leave first (the trim order
            -- with them first): Skip at T leaves M out and does not touch N. Then the shorter round has nothing open:
            -- the route goes to a point of the whole round meanwhile (E or F) - Skip leaves it out as the target, the
            -- other of the pair (out of the round too) stays untouched.
            local spots = {}
            for i = 0, 23 do spots[#spots + 1] = Spot(-400 + (i % 6) * 150, -267 + math.floor(i / 6) * 100) end
            for i = 1, 12 do local a = i * math.pi / 6 spots[#spots + 1] = Spot(2000 * math.cos(a), 1333 * math.sin(a)) end
            local T = spots[15] -- (-100, -67)
            local M, N, E, F = Spot(-88, -67), Spot(-100, -57), Spot(0, 600), Spot(10, 600)
            for _, s in ipairs({ M, N, E, F }) do spots[#spots + 1] = s end
            ns.db.loopShort = nil
            local run = Start(spots, true, -25, -117) -- (90 yd from the nearest patch points)
            assert(run.loopN0 == #spots and run.loopTrim, "test setup: the whole round of " .. tostring(run.loopN0))
            -- (the trim order names the points that may leave, the round's last eight never: N, E and F first, then
            -- the others in their order)
            local order = { N, E, F }
            for _, node in ipairs(run.loopTrim) do if node ~= N and node ~= E and node ~= F then order[#order + 1] = node end end
            for i = 1, #run.loopTrim do run.loopTrim[i] = order[i] end
            local rev = {}
            for i = 1, 60 do rev[i] = { t = (i % 2 == 0) and 180 or 1800, hit = i % 5 == 0 } end
            run.loopStats.rev = rev
            run.adaptAt = 0
            advance(1)
            run.loopStats.rev = {}
            assert(run.loopSize < run.loopN0 and run.loopOut[N] and run.loopOut[E] and run.loopOut[F] and run.loopIndex[T] and run.loopIndex[M]
                and not run.loopIndex[N], "test setup: the shorter round without N, E and F, with T and M: size " .. run.loopSize)
            Aim(T)
            local sN = Snap(N)
            local now = time()
            local mark = Skip()
            Out(T, now, "the target") Out(M, now, "in the round")
            Same(N, sN, "left out of the round on purpose")
            Message(mark, T, 1)
            -- 17. the shorter round all harvested a moment ago: a stand-in of the whole round
            for _, node in ipairs(run.loop) do node.emptyUntil = time() + 900 end
            player.x, player.y = At(5, 650)
            run.target, run.targetPoint = nil, nil
            advance(6)
            local tgt = run.target
            assert(tgt == E or tgt == F, "test setup: the stand-in of the whole round is " .. Name(tgt))
            assert(run.loopOut[tgt] and not run.loopIndex[tgt], "test setup: the stand-in is in the round")
            local other = tgt == E and F or E
            local sO = Snap(other)
            now = time()
            mark = Skip()
            Out(tgt, now, "the stand-in, the target")
            Same(other, sO, "beside the stand-in, out of the round")
            Message(mark, tgt, 0)
        elseif part == "passes" then
            -- Test 7, Loop: four spots of the round within 40 yd of you, each further than the arrival radius - the
            -- target A, a neighbour T1 with a pass taken earlier, a neighbour F1 seen up 10 s ago (left alone) and K,
            -- 36 yd from A (not in the circle, the control). Their passes begin; Skip at A.
            local A, T1, F1, K = Spot(0, 0), Spot(10, 0), Spot(0, -12), Spot(36, 0)
            local list = { A, T1, F1, K }
            for k = 0, 5 do list[#list + 1] = Spot(300 + 150 * k, 200) end
            local run = Start(list, true, -300, 0)
            for _, s in ipairs({ A, T1, F1, K }) do assert(run.loopIndex[s], "test setup: not in the round") end
            run.lastPass[T1] = time() - 120
            F1.upAt = time() - 10
            player.x, player.y = At(18, -30)
            advance(1.5)
            for _, s in ipairs({ A, T1, F1, K }) do
                assert(run.pending[s] and not run.visited[s], "test setup: no pass of " .. Name(s) .. " or it was reached")
            end
            Aim(A)
            local st = run.loopStats
            local n1, h1, nrev, size = st.n1, st.h1, #st.rev, run.loopSize
            local lastT1, pF1, pK = run.lastPass[T1], run.pending[F1], run.pending[K]
            local sF1, sK = Snap(F1), Snap(K)
            local now = time()
            local mark = Skip()
            -- right after the click: the passes of A and T1 ended without a word, T1's last pass as it was; F1's and
            -- K's open as they were; nothing counted
            assert(run.pending[A] == nil and run.pending[T1] == nil, "an open pass of a skipped spot did not end")
            assert(run.lastPass[T1] == lastT1 and run.lastPass[A] == nil, "the last pass of a skipped spot changed")
            assert(run.pending[F1] == pF1 and run.pending[K] == pK, "the pass of a spot left alone changed")
            assert(st.n1 == n1 and st.h1 == h1 and #st.rev == nrev and run.loopSize == size, "the skip counted a pass")
            Out(A, now, "the target") Out(T1, now, "a neighbour")
            Same(F1, sF1, "seen up 10 s ago") Same(K, sK, "36 yd from the target")
            Message(mark, A, 1)
            -- 25 s on: F1 and K judged as before (no earlier pass of either: n1 + 1 each), A and T1 not
            advance(26)
            assert(st.n1 == n1 + 2 and st.h1 == h1 and #st.rev == nrev, ("the passes: n1 %d -> %d, rev %d -> %d"):format(n1, st.n1, nrev, #st.rev))
            assert(run.lastPass[F1] and run.lastPass[K] and run.lastPass[T1] == lastT1 and run.lastPass[A] == nil, "the last passes after 25 s")
            assert(run.pending[A] == nil and run.pending[T1] == nil, "a skipped spot's pass began again")
            -- no new pass of A and T1 while the skip lasts; from its end on as usual
            advance(now + 299 - time())
            assert(run.pending[A] == nil and run.pending[T1] == nil, "a pass of a skipped spot began before the skip's end")
            advance(2)
            assert(run.pending[A] and run.pending[T1], "no pass of the skipped spots after the skip's end")
            -- Smart: a check running at a neighbour when you skip goes on until it comes due and ends as without the skip
            local function Scenario(skip)
                local A2, C2, D2 = Spot(0, 0), Spot(25, 0), Spot(100, 0)
                local r = Start({ A2, C2, D2 }, false, -150, 0)
                player.x, player.y = At(35, -15)
                advance(1)
                local at
                for _, c in ipairs(r.checking) do if c.node == C2 then at = c.at end end
                assert(at and r.visited[C2] and not r.visited[A2], "test setup: the neighbour is not being checked")
                -- (as right after a new round: visited is emptied, the check goes on - only the check keeps it out)
                r.visited[C2] = nil
                Aim(A2)
                if skip then
                    local sC = Snap(C2)
                    local t = time()
                    Skip()
                    Out(A2, t, "the target")
                    Same(C2, sC, "being checked")
                end
                advance(30)
                for _, c in ipairs(r.checking) do assert(c.node ~= C2, "the check did not come due") end
                return { emptyUntil = C2.emptyUntil and C2.emptyUntil - at, emptyAt = C2.emptyAt and C2.emptyAt - at, hits = C2.hits,
                    misses = C2.misses, streak = C2.emptyStreak, stay = C2.learnStay ~= nil, judged = judged[C2], logged = Logged(C2) }
            end
            local plain, skipped = Scenario(false), Scenario(true)
            for _, k in ipairs({ "emptyUntil", "emptyAt", "hits", "misses", "streak", "stay", "judged", "logged" }) do
                assert(skipped[k] == plain[k], ("the neighbour's check ended otherwise with the skip: %s %s -> %s"):format(k, tostring(plain[k]), tostring(skipped[k])))
            end
            assert(plain.judged == "passed" and plain.logged == 0, "test setup: the check of the neighbour: " .. tostring(plain.judged))
        elseif part == "fresh" then
            -- Test 8: the target seen up 10 s ago is left out (its sighting gone); a neighbour seen 179 s ago is left
            -- alone, one seen 180 s ago is left out (its old sighting stays: it says nothing any more)
            local A, F179, F180, D = Spot(0, 0), Spot(10, 0), Spot(0, 12), Spot(60, 0)
            local run = Start({ A, F179, F180, D }, false, -150, 0)
            Aim(A)
            local now = time()
            A.upAt, F179.upAt, F180.upAt = now - 10, now - 179, now - 180
            local s179 = Snap(F179)
            local mark = Skip()
            Out(A, now, "the target, fresh") Out(F180, now, "seen 180 s ago")
            assert(A.upAt == nil, "the target's sighting stays")
            assert(F180.upAt == now - 180, "the old sighting of a neighbour changed")
            Same(F179, s179, "seen 179 s ago")
            Message(mark, A, 1)
        elseif part == "deadlines" then
            -- Test 9 (Loop, each with an open pass): neighbours with a short and a long time out after an empty visit,
            -- one harvested a moment ago, one visited without a time out, one unreachable - each exactly as before
            -- (the end of its time out, no line, not counted, its pass, no skip mark); one open neighbour twice among
            -- the run's points: left out and counted once; the target with a long time out of its own keeps it.
            local A, S1, S2, HC, V, U, R1 = Spot(0, 0), Spot(8, -5), Spot(-8, -5), Spot(0, 28), Spot(0, -12), Spot(15, -10), Spot(-15, -10)
            local list = { A, S1, S2, HC, V, U, R1 }
            for k = 0, 5 do list[#list + 1] = Spot(300 + 150 * k, 200) end
            local run = Start(list, true, -200, 0)
            for _, s in ipairs({ A, S1, S2, HC, V, U, R1 }) do assert(run.loopIndex[s], "test setup: not in the round") end
            -- HC harvested where it is (its cooldown, Core.lua); its check over
            player.x, player.y = HC.x, HC.y
            advance(1)
            H.fire("UNIT_SPELLCAST_SENT", "player", "Copper Vein", "skipcast1", 2575)
            H.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "skipcast1", 2575)
            H.setLoot({ { guid = "GameObject-0-1-1-1-1731-SKIP01", item = 2770, qty = 2 } })
            H.fire("LOOT_READY")
            H.setLoot({})
            advance(1)
            player.x, player.y = At(-200, 0)
            advance(30)
            assert(HC.emptyUntil and HC.emptyUntil > time() + 60 and run.visited[HC], "test setup: HC not harvested")
            for _, s in ipairs({ A, S1, S2, V, U, R1 }) do
                assert(not run.visited[s] and not s.emptyUntil, "test setup: " .. Name(s) .. " was reached")
                for _, c in ipairs(run.checking) do assert(c.node ~= s, "test setup: being checked") end
            end
            local now = time()
            S1.emptyUntil, S2.emptyUntil, U.unreachUntil = now + 120, now + 500, now + 600
            run.visited[V] = true
            for _, s in ipairs({ S1, S2, HC, V, U }) do run.pending[s] = now - 3 end
            local snaps = {}
            for _, s in ipairs({ S1, S2, HC, V, U }) do snaps[s] = Snap(s) end
            local pR = PointOf(R1)
            local dup = {}
            for k, v in pairs(pR) do dup[k] = v end
            dup.wy = dup.wy + 1
            table.insert(run.points, dup)
            A.emptyUntil = now + 900
            Aim(A)
            local mark = Skip()
            for i = #run.points, 1, -1 do if run.points[i] == dup then table.remove(run.points, i) end end
            for s, snap in pairs(snaps) do Same(s, snap, "left alone") end
            assert(S1.emptyUntil == now + 120 and S2.emptyUntil == now + 500 and V.emptyUntil == nil and U.unreachUntil == now + 600, "a time out changed")
            Out(R1, now, "twice among the points")
            assert(A.emptyUntil == now + 900 and run.visited[A] and Logged(A) == 1 and run.skipUntil[A] == now + 300 and not run.pending[A],
                "the target with a long time out of its own: until " .. tostring(A.emptyUntil - now))
            Message(mark, A, 1)
        elseif part == "lastrest" then
            -- Test 10, Loop: the group is the open rest of the round (every other point looked at this round, without a
            -- time out). After the round changes the route does not go back to it, and no visit is made up.
            local ring = {}
            for k = 0, 7 do local a = k * math.pi / 4 ring[#ring + 1] = Spot(400 * math.cos(a), 400 * math.sin(a)) end
            local A, N1, N2 = ring[1], Spot(400, 10), Spot(390, -8)
            local list = { N1, N2 }
            for _, s in ipairs(ring) do list[#list + 1] = s end
            local run = Start(list, true, 0, 0)
            for _, s in ipairs(ring) do if s ~= A then run.visited[s] = true end end
            Aim(A)
            local round, done = run.round, run.done
            local learn = {}
            for _, s in ipairs({ A, N1, N2 }) do learn[s] = Learned(s) end
            local now = time()
            local mark = Skip()
            for _, s in ipairs({ A, N1, N2 }) do
                assert(s.emptyUntil == now + 300 and Logged(s) == 1, Name(s) .. " is not out")
            end
            Message(mark, A, 2)
            assert(run.round == round + 1, ("no new round after the open rest was skipped: round %d -> %d"):format(round, run.round))
            local group = { [A] = true, [N1] = true, [N2] = true }
            assert(run.target and not group[run.target], "after the new round the route went back to " .. Name(run.target))
            assert(run.done == done, "a visit was made up")
            for _ = 1, 3 do
                advance(2)
                assert(run.target and not group[run.target], "the route went back to the group: " .. Name(run.target))
            end
            for s, l in pairs(learn) do
                SameLearned(s, l, "the open rest")
                for _, c in ipairs(run.checking) do assert(c.node ~= s, "a check of " .. Name(s)) end
                assert(s.emptyUntil and s.emptyUntil > time(), Name(s) .. ": its time out ended with the round")
            end
        elseif part == "lowchance" then
            -- Test 14: a neighbour open at all but below the least chance (20 misses) is left out and counts once; the
            -- count writes nothing - its p.chance is what it was
            local A, LC, D = Spot(0, 0), Spot(10, 0), Spot(60, 0)
            LC.misses, LC.hits = 20, 0
            local run = Start({ A, LC, D }, false, -150, 0)
            assert(ns.NodeChance(LC) < ns.RouteTune.minChance, "test setup: the chance " .. ns.NodeChance(LC))
            Aim(A)
            local pLC = PointOf(LC)
            pLC.chance = 99
            local now = time()
            local mark = Skip()
            Out(LC, now, "below the least chance")
            assert(pLC.chance == 99, "the count wrote the point's chance: " .. tostring(pLC.chance))
            assert(LC.misses == 20 and LC.hits == 0, "the low chance spot learned")
            Message(mark, A, 1)
        elseif part == "minimap" then
            -- Test 15: after the click a real sighting of a spot left out (the rule as it is: up, its time out gone) -
            -- closed until the round changes (visited), then open again; a sync confirmation of another spot left
            -- out changes neither its time out nor visited
            ns.db.sync.enabled, ns.db.sync.public = true, true
            local A, N, Q, O = Spot(0, 0), Spot(0, 12), Spot(10, 0), Spot(300, 0)
            local run = Start({ A, N, Q, O }, false, -150, 0)
            Aim(A)
            local now = time()
            Skip()
            Out(A, now, "the target") Out(N, now, "a neighbour") Out(Q, now, "a neighbour")
            assert(run.target == O, "test setup: the next target")
            ns.SeenOnMinimap(Z, N.x, N.y, "Copper Vein", 5)
            assert(N.upAt == time() and N.emptyUntil == nil, "the sighting did not work as before")
            advance(1)
            assert(run.visited[N] and run.target ~= N, "the spot seen is open before the round changes")
            for _, p in ipairs(run.path or {}) do assert(p.node ~= N, "the spot seen is on the line before the round changes") end
            local untilQ = Q.emptyUntil
            H.fire("CHAT_MSG_ADDON", "Gathercraft", "N:" .. Z .. ";o1731,o,5020,5000,2770", "CHANNEL", "Someone New", nil, nil, nil, "GathercraftSync")
            advance(1)
            assert(Q.heardBy and Q.heardBy["Someone New"], "test setup: the confirmation was not taken")
            assert(Q.emptyUntil == untilQ and run.visited[Q], "the confirmation changed the skip of the spot")
            -- the round changes: O reached (and being checked) - N open again, A and Q still out
            player.x, player.y = O.x, O.y
            advance(1)
            assert(run.target == N, "after the round changed the spot seen is not open again: " .. Name(run.target))
            assert(A.emptyUntil > time() and Q.emptyUntil > time(), "a time out of the skip ended with the round")
        elseif part == "newnode" then
            -- Test 16: a spot new in the circle after the click (your own find on the minimap, 28 yd from the target) is
            -- not left out and is planned as usual
            local A, N, D = Spot(0, 0), Spot(10, 0), Spot(300, 0)
            local run = Start({ A, N, D }, false, -150, 0)
            Aim(A)
            local now = time()
            Skip()
            Out(A, now, "the target") Out(N, now, "a neighbour")
            local x, y = At(-28, 0)
            ns.SeenOnMinimap(Z, x, y, "Copper Vein", 5)
            local new
            for _, n in ipairs(ns.db.nodes[Z]) do if n ~= A and n ~= N and n ~= D then new = n end end
            assert(new and new.seenOnly, "test setup: no new spot from the minimap")
            advance(2)
            assert(not run.visited[new] and not new.emptyUntil and Logged(new) == 0 and not (run.skipUntil and run.skipUntil[new]), "the new spot is left out")
            -- (the target you ride to stays: a plan only orders what comes after it)
            local planned = false
            for _, p in ipairs(run.path or {}) do if p.node == new then planned = true end end
            assert(planned, "the new spot is not planned: not on the line")
        elseif part == "message" then
            -- Test 12: three neighbours - "%s and 3 spots nearby left out for 5 min." (the minutes from SKIP_TIME); one -
            -- "%s and 1 spot nearby ..." (Sven, 28.11.2026: the singular, its own text); none - the message as before;
            -- every translation with its numbers in order; /gcr unreachable still only its target
            local f = assert(io.open(H.root .. "/Route.lua"))
            local src = f:read("*a") f:close()
            local skipTime = tonumber(src:match("\nlocal SKIP_TIME = (%d+)"))
            assert(skipTime == 300, "SKIP_TIME: " .. tostring(skipTime))
            assert(src:find('L["' .. MSGN .. '"]', 1, true) and src:find('L["' .. ONE .. '"]', 1, true) and src:find("SKIP_TIME / 60", 1, true),
                "Route.lua: the messages without their minutes from SKIP_TIME")
            local A, B, C, D, E = Spot(0, 0), Spot(8, 0), Spot(0, 15), Spot(-10, -10), Spot(100, 0)
            local run = Start({ A, B, C, D, E }, false, -150, 0)
            Aim(A)
            local mark = Skip()
            local L = ns.L
            assert(Said(mark, L[MSGN]:format(A.name, 3, skipTime / 60)), "the message with three neighbours")
            if H.locale == "enUS" then assert(Said(mark, "Copper Vein and 3 spots nearby left out for 5 min."), "the English message") end
            if H.locale == "deDE" then assert(Said(mark, "Copper Vein und 3 Punkte in der Nähe für 5 Min. ausgelassen."), "the German message") end
            Message(mark, A, 3)
            -- one neighbour: the singular
            local A1, B1, E1 = Spot(0, 0), Spot(8, 0), Spot(100, 0)
            run = Start({ A1, B1, E1 }, false, -150, 0)
            Aim(A1)
            mark = Skip()
            assert(Said(mark, L[ONE]:format(A1.name, skipTime / 60)), "the message with one neighbour")
            if H.locale == "enUS" then
                assert(Said(mark, "Copper Vein and 1 spot nearby left out for 5 min.") and not Said(mark, "1 spots"), "the English message with one neighbour")
            end
            if H.locale == "deDE" then
                assert(Said(mark, "Copper Vein und 1 Punkt in der Nähe für 5 Min. ausgelassen.") and not Said(mark, "1 Punkte"), "the German message with one neighbour")
            end
            Message(mark, A1, 1)
            local A2, E2 = Spot(0, 0), Spot(100, 0)
            run = Start({ A2, E2 }, false, -150, 0)
            Aim(A2)
            mark = Skip()
            Message(mark, A2, 0)
            assert(ns.Locales.deDE[MSGN] == "%s und %d Punkte in der Nähe für %d Min. ausgelassen.", "deDE: " .. tostring(ns.Locales.deDE[MSGN]))
            assert(ns.Locales.deDE[ONE] == "%s und 1 Punkt in der Nähe für %d Min. ausgelassen.", "deDE, one: " .. tostring(ns.Locales.deDE[ONE]))
            local langs = 0
            for lang, d in pairs(ns.Locales) do
                langs = langs + 1
                local tr = d[MSGN]
                local function Marks(s) local m = {} for x in s:gmatch("%%[ds]") do m[#m + 1] = x end return table.concat(m, " ") end
                assert(type(tr) == "string" and tr ~= MSGN and Marks(tr) == "%s %d %d" and not tr:find("\\", 1, true), lang .. ": the message - " .. tostring(tr))
                -- the singular: its own text with the 1 in it, the name and the minutes; where the language has a plural,
                -- not the plural with 1
                local one = d[ONE]
                assert(type(one) == "string" and one ~= ONE and Marks(one) == "%s %d" and one:find("1", 1, true) and not one:find("\\", 1, true),
                    lang .. ": the message with one neighbour - " .. tostring(one))
                assert(NO_PLURAL[lang] or one:format("X", 5) ~= tr:format("X", 1, 5), lang .. ": the singular is the plural with 1 - " .. one)
            end
            assert(langs >= 9, "test setup: the translations: " .. langs)
            -- /gcr unreachable: its own target only
            local A3, N3, D3 = Spot(0, 0), Spot(10, 0), Spot(100, 0)
            run = Start({ A3, N3, D3 }, false, -150, 0)
            Aim(A3)
            local sN = Snap(N3)
            slash("unreachable")
            assert(A3.unreachUntil and A3.unreachUntil > time() and run.visited[A3], "/gcr unreachable did not leave its target out")
            Same(N3, sN, "beside the target of /gcr unreachable")
        else
            error("unknown part " .. tostring(part))
        end
    end)
    Done()
    if not ok then error(err, 0) end
end
