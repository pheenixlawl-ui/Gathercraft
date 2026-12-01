-- Ways (0.2.6, S4a-4): the route's net with and without shared pieces - a ride played frame by frame with the real
-- addon code inside the mini WoW of tools/smoke_test.lua (mode sim), and what the shared pieces cost (mode measure).
--
-- Usage:
--   luajit tools/ways_shared_sim.lua <Gathercraft folder> mode=sim [variant=own|off|on|relock|grow|all] [seed=1] [requests=40]
--   luajit tools/ways_shared_sim.lua <Gathercraft folder> mode=measure [case=own|store|collector|limit|copy|all|terrain|gaps] [requests=30] [gc=run|stop]
--
-- sim: a made-up zone - two fields of ridden squares with a gap between them and a long ridden way around it; nodes
-- by the seed, one after another. Every frame is made here (60 a second), the addon's clock goes by the operations
-- it counts: the same input gives the same output, to the count of its work. The variants:
--   own      nothing stored (it runs on a Gathercraft before S4a-4 as well: the comparison "before / after")
--   off      the foreign store full, "Use shared ways" off (before S4a-4: the store full - it was never read)
--   on       the store full, Use on: the way across the gap
--   relock   as on; after half of the nodes Use off
--   grow     the way across the gap has one sender code; after a quarter of the nodes the second sender's message
-- own and off must give the same lines; on must not. Each line: the node, the way of the navigation (its corners,
-- yards, cost, guessed share), the line shown and where the arrow points.
--
-- measure: the performance counter is the clock. What the numbers are worth: LuaJIT without its compiler is the
-- nearest thing to the game's Lua on this computer, and several times faster than it; the maps are the mock's.
-- The frame sums show that the rules hold (S1: no frame above 1.0 ms, no step above 0.25 ms by the addon's own
-- count; the ways' sync: no frame above 0.5 ms), not what a frame costs in the game.
-- (0.2.6-s4a4-2) Every build step, every S1 work frame and every sync frame is timed by two clocks: the wall clock
-- (what the addon itself counts by) and the thread's CPU time (Windows' QueryThreadCycleTime, set by a busy loop).
-- A step long by the wall clock and short by the CPU time is one the computer did not run the thread in. gc=stop
-- holds the garbage collector after the store is filled: what is long with gc=run and not with gc=stop is its work.
-- case=copy times the store's reader alone (R.Copy) on zones of 31, 200, 600 and 5,000 pieces.
-- (0.2.6-s4a4-3) What counts is the thread's CPU time; the wall clock is shown beside it. The build's steps: 0.25 ms,
-- single steps up to 0.30 ms - one in 1,000 at the most; S1's frame 1.0 ms and the sync's frame 0.5 ms without such
-- a margin (the collector: 0.5 / 1.5 / 0.75 ms). The steps above 0.25 and above 0.30 ms are counted by each clock.
-- (0.2.6-s4a4-4, Codex R3-M1) ... and those above 0.50 ms. For the longest step of a phase by the CPU time the tool
-- says where it began: the place in the phase's list (job.i), the units it did, the phase's stage. The phase of the
-- shared candidates' squares (BUILD_FOREIGN + 5) is always shown, with every one of its steps above 0.20 ms.
-- (0.2.6-luft2) The steps of S1's other work - the search (kinds 100 + phase), a way's points (200), the check of a
-- rest (201), the dots (202, 203), the thread (204) - are timed the same way, through the core's M.mark; S1's work
-- frames above 1.0 ms are shown with the kinds of their steps. case=long: a ridden stair of 400 steps that turns at
-- every middle, ways of up to 10,000 yd on it.
-- (0.2.6-t2, Sven's live test of m3: steps of 1.0 and 2.1 ms in the game) slow=5: both clocks go five times as
-- fast - the addon sees a Lua five times as slow as this one, and sets its steps by that. dot=0.06: placing a dot
-- of the line on a map costs that many ms of the clocks (in the game it is HereBeDragons' work and the frames'; the
-- mock's costs nothing), taking one off a third of it; conv=0.004: a point put into world yards.
local ROOT = arg[1]
assert(ROOT, "usage: ways_shared_sim.lua <Gathercraft folder> mode=sim|measure [...]")
local opts = { mode = "sim", variant = "all", case = "all", seed = 1, requests = 40, gc = "run", slow = 1, dot = 0, conv = 0 }
for i = 2, #arg do
    local k, v = arg[i]:match("^(%w+)=(.+)$")
    if k and opts[k] ~= nil then opts[k] = tonumber(v) or v end
end
if jit then jit.off() end
local out = io.write
local floor, sqrt, max = math.floor, math.sqrt, math.max
local GRID, Z, OFF = 1024, 1470, 100000
local ZW, ZH = 12000, 8000

local Clock, Cpu
do
    local ok, ffi = pcall(require, "ffi")
    if ok and ffi then
        ffi.cdef("int QueryPerformanceCounter(int64_t *); int QueryPerformanceFrequency(int64_t *);")
        local c = ffi.new("int64_t[1]")
        ffi.C.QueryPerformanceFrequency(c)
        local freq = tonumber(c[0])
        Clock = function()
            ffi.C.QueryPerformanceCounter(c)
            return tonumber(c[0]) * 1000 / freq
        end
        -- the thread's CPU time in ms: its cycles, by the most cycles a wall-clock ms of a busy loop gave in 10 tries
        -- (a try the thread was not run in gives fewer)
        if opts.mode == "measure" and pcall(ffi.cdef, "void *GetCurrentThread(void); int QueryThreadCycleTime(void *, uint64_t *);") then
            local cyc, me = ffi.new("uint64_t[1]"), ffi.C.GetCurrentThread()
            local function Cycles()
                ffi.C.QueryThreadCycleTime(me, cyc)
                return tonumber(cyc[0])
            end
            local perMs = 0
            for _ = 1, 10 do
                local w0, c0 = Clock(), Cycles()
                while Clock() - w0 < 20 do end
                local r = (Cycles() - c0) / (Clock() - w0)
                if r > perMs then perMs = r end
            end
            Cpu = function() return Cycles() / perMs end
        end
    else
        Clock = function() return os.clock() * 1000 end
    end
    Cpu = Cpu or Clock
end
-- (slow, dot, conv) the clocks the addon and the tool read: the real ones times `slow`, and what the maps' work costs
local EXTRA = 0
MAPCALLS = 0 -- (dots placed on and taken off the maps, counted by the mock's functions)
if opts.slow ~= 1 or opts.dot > 0 or opts.conv > 0 then
    local wall, cpu, slow = Clock, Cpu, opts.slow
    Clock = function() return wall() * slow + EXTRA end
    Cpu = function() return cpu() * slow + EXTRA end
end

local function Pack(count, cost, falls) return ((falls * 1024 + cost) * 256 + count) * 16384 + 300 end
local function Key(tx, ty, dx, dy) return (ty * GRID + tx) * 9 + (dy + 1) * 3 + (dx + 1) end
local function Own(e, tx, ty, dx, dy, falls) e[Key(tx, ty, dx, dy)] = falls and Pack(2, 100, 2) or Pack(1, 100, 0) end
-- a ride back and forth through w x h squares from (ox, oy)
local function Field(e, ox, oy, w, h)
    for y = 0, h - 1 do
        for x = 0, w - 2 do
            if y % 2 == 0 then Own(e, ox + x, oy + y, 1, 0) else Own(e, ox + x + 1, oy + y, -1, 0) end
        end
        if y < h - 1 then Own(e, y % 2 == 0 and ox + w - 1 or ox, oy + y, 0, 1) end
    end
    return e
end

-- A fresh mini WoW: logged in, in the zone, Sync on, in the public Sync channel, Share off (nothing is sent)
local function World(e)
    GathercraftDB, WoWFFarmDB = nil, nil
    HARNESS_ONLY = true
    arg = { ROOT }
    local H = dofile(ROOT .. "/tools/smoke_test.lua")
    local ns, player = H.ns, H.player
    local HBD = LibStub("HereBeDragons-2.0")
    HBD.GetZoneSize = function(_, map) if map >= Z and map <= Z + 9 then return ZW, ZH end return 0, 0 end
    HBD.GetWorldCoordinatesFromZone = function(_, x, y) EXTRA = EXTRA + opts.conv return x * ZW + OFF, y * ZH, 1 end
    HBD.GetPlayerWorldPosition = function() return player.x * ZW + OFF, player.y * ZH, 1 end
    H.profs[1][2], H.profs[1][3], H.profs[2][2], H.profs[2][3] = 300, 300, 300, 300
    GetChannelName = function(name) if name == "GathercraftSync" then return 7, name end return 0 end
    UnitFullName = function(u) if u == "player" then return "Test Player", "Forever" end end
    H.fire("ADDON_LOADED", "Gathercraft")
    player.map, player.x, player.y = Z, 0.5, 0.5
    H.fire("PLAYER_LOGIN")
    H.fire("PLAYER_ENTERING_WORLD")
    H.advance(5)
    local db = ns.db
    db.sync.enabled, db.sync.public = true, true
    db.waysShareOff, db.waysUseOff, db.waysCollector, db.waysForeign = true, nil, nil, nil
    debugprofilestop = function() return 0 end -- (the planner always finishes its plan)
    local pieces = 0
    for _ in pairs(e) do pieces = pieces + 1 end
    db.paths = { off = true, hinted = true, zones = { [Z] = { n = pieces, e = e } }, total = pieces }
    ns.PathsCount()
    WorldMapFrame:Show()
    local P = LibStub("HereBeDragons-Pins-2.0")
    for _, name in ipairs({ "AddMinimapIconWorld", "AddWorldMapIconWorld", "RemoveMinimapIcon", "RemoveWorldMapIcon", "RemoveAllWorldMapIcons", "RemoveAllMinimapIcons" }) do
        local cost = name:find("^Add") and opts.dot or opts.dot / 3
        P[name] = function()
            EXTRA = EXTRA + cost
            MAPCALLS = MAPCALLS + 1
        end
    end
    local T = { H = H, ns = ns, player = player, db = db, pieces = pieces, R = ns.WaysReceive, S = ns.WaysSend, WS = ns.WaysSync }
    local work = select(7, ns.WaysState())
    local workFn = work:GetScript("OnUpdate")
    T.frames, T.over, T.syncOver, T.syncPeak = 0, 0, 0, 0
    -- (the thread's CPU time of the same: the sync frames above 0.5 ms and the longest; S1's work frames above 1.0 ms)
    T.syncCpuOver, T.syncCpuPeak, T.workOver, T.workPeak, T.workCpuOver, T.workCpuPeak, T.workFrames, T.syncFrames = 0, 0, 0, 0, 0, 0, 0, 0
    -- one frame of a sixtieth of a second: the ways' sync, S1's work, the arrow; returns what S1 took by its own count
    function T.Frame()
        H.advance(1 / 60)
        if T.S and T.S.Frame then
            local c0, t0 = Cpu(), Clock()
            T.S.Frame()
            local ms, cms = Clock() - t0, Cpu() - c0
            T.syncFrames = T.syncFrames + 1
            if ms > T.syncPeak then T.syncPeak = ms end
            if ms > 0.5 then T.syncOver = T.syncOver + 1 end
            if cms > T.syncCpuPeak then T.syncCpuPeak = cms end
            if cms > 0.5 then T.syncCpuOver = T.syncCpuOver + 1 end
        end
        if work:IsShown() then
            local c0, t0 = Cpu(), Clock()
            workFn(work, 1 / 60)
            local ms, cms = Clock() - t0, Cpu() - c0
            T.workFrames = T.workFrames + 1
            if ms > T.workPeak then T.workPeak = ms end
            if ms > 1.0 then T.workOver = T.workOver + 1 end
            if cms > T.workCpuPeak then T.workCpuPeak = cms end
            if cms > 1.0 then
                T.workCpuOver = T.workCpuOver + 1
                if T.OnLongFrame then T.OnLongFrame(cms) end
            end
        end
        GathercraftArrow:GetScript("OnUpdate")(GathercraftArrow, 1 / 60)
        T.frames = T.frames + 1
        local _, sum = ns.WaysDiag()
        if sum > 1.0 then T.over = T.over + 1 end
        return sum
    end
    function T.Place(tx, ty) player.x, player.y = (tx + 0.5) * 25 / ZW, (ty + 0.5) * 25 / ZH end
    function T.Node(tx, ty)
        return { id = "o1731", name = "Copper Vein", type = "ore", x = (tx + 0.5) * 25 / ZW, y = (ty + 0.5) * 25 / ZH, count = 3, last = 1 }
    end
    -- the run's node set by hand (as a plan does), frames until its way is found and drawn (or it is the straight line)
    function T.Settle(limit)
        local n, ms = 0, 0
        local nav, net, req
        repeat
            ms = ms + T.Frame()
            n = n + 1
            nav, net, req = ns.WaysState()
        until n >= (limit or 600) or (nav and ns.run and nav.node == ns.run.target and nav.asked and not req.active and not net.building
            and not select(3, ns.RouteWaysHead()).job)
        return n, ms
    end
    function T.Start(fx, fy, tx, ty)
        T.Place(fx, fy)
        db.nodes[Z] = { T.Node(tx, ty) }
        ns.StartRun("ore", Z)
        assert(ns.run and ns.run.target, "no run")
        return ns.run
    end
    function T.Target(fx, fy, tx, ty)
        local run = ns.run
        T.Place(fx, fy)
        local node = T.Node(tx, ty)
        local wx, wy = HBD:GetWorldCoordinatesFromZone(node.x, node.y, Z)
        db.nodes[Z][1] = node
        run.target, run.targetPoint = node, { node = node, mapID = Z, wx = wx, wy = wy }
        run.targetBest, run.progressBest, run.lastX = nil, nil, nil
        run.path[1], run.pointsDirty = run.targetPoint, true
    end
    -- a shared piece put into the store as a message's step is, booked at once (codes: how many senders)
    function T.Put(zone, tx, ty, dx, dy, codes, cost, fall, from)
        local today = ns.PathsToday()
        for c = 1, codes do
            T.R.Put(zone, Key(tx, ty, dx, dy), 1000 + c + (from or 0), cost or 100, not fall, today, db.waysCollector == true)
        end
    end
    -- frames until the look through the store is done (30 at the least; with Use and the collector off there is none)
    function T.Looked(limit)
        local n = 0
        local resting = db.waysUseOff and db.waysCollector ~= true
        repeat
            T.Frame()
            n = n + 1
        until n >= (limit or 6000) or (n >= 30 and T.R.Pass().run == nil and (resting or T.R.Usable()))
        return n
    end
    return T
end

---------------------------------------------------------------------------
-- sim
---------------------------------------------------------------------------
local function SimPieces()
    local e = {}
    Field(e, 20, 20, 20, 10) -- field A: x 20-39, y 20-29
    Field(e, 50, 20, 20, 10) -- field B: x 50-69, y 20-29
    -- (every third column ridden down as well: ways across the rows)
    for _, ox in ipairs({ 20, 50 }) do
        for x = 1, 18, 3 do
            for y = 20, 28 do Own(e, ox + x, y, 0, 1) end
        end
    end
    -- the long way around the gap: from A's lower edge down, east, up to B's lower edge
    for y = 29, 36 do Own(e, 35, y, 0, 1) end
    for x = 35, 54 do Own(e, x, 37, 1, 0) end
    for y = 37, 30, -1 do Own(e, 55, y, 0, -1) end
    return e
end
local function SimStore(T, bridge)
    -- the way across the gap, row 25: from A's edge (39, 25) to B's edge (50, 25)
    for x = 39, 49 do T.Put(Z, x, 25, 1, 0, bridge) end
    -- on your own pieces and against them (never in the net), a fall inside A (down only), pieces with one code
    for x = 20, 30 do T.Put(Z, x, 20, 1, 0, 2, 300) end
    for x = 21, 30 do T.Put(Z, x, 22, -1, 0, 2, 300) end
    for y = 20, 28 do T.Put(Z, 25, y, 0, 1, 2, 150, true) end
    for x = 39, 49 do T.Put(Z, x, 27, 1, 0, 1) end
    -- another zone
    for x = 10, 200 do T.Put(Z + 1, x, 10, 1, 0, 2) end
end
local function Sim(variant)
    local T = World(SimPieces())
    local ns, db = T.ns, T.db
    local d = ns.WaysDiag()
    local base = d.ops
    ns.WaysClock = function() return (d.ops - base) * 0.0001 end
    T.S.clock = function() return 0 end -- (the ways' sync does all it has to do in the frame it is asked)
    if variant ~= "own" then SimStore(T, variant == "grow" and 1 or 2) end
    if variant == "off" then
        db.waysUseOff = true
        T.WS.Refresh()
    end
    T.Looked()
    local seed = opts.seed * 7919 + 17
    local function Rand(n)
        seed = (seed * 16807) % 2147483647
        return seed % n
    end
    local function Square(inB)
        return (inB and 50 or 20) + Rand(20), 20 + Rand(10)
    end
    local lines = {}
    local function Line(i, run)
        local nav = ns.WaysState()
        local way = ns.WaysRead(run)
        local t = { ("%s %s node %.5f,%.5f"):format(tostring(i), way.state, run.target.x, run.target.y) }
        if way.state ~= "net" then
            local ctx = select(4, ns.WaysState())
            t[#t + 1] = "why " .. tostring(ctx and ctx.q.reason)
        end
        if nav and nav.core.state == "net" and way.state == "net" then
            local b = nav.core.front
            local p = {}
            for j = 1, b.n do p[j] = ("%.1f,%.1f"):format(b.wx[j] - OFF, b.wy[j]) end
            t[#t + 1] = ("way %s yards %.3f cost %.3f guessed %.3f %d%%"):format(table.concat(p, " "), b.yards, b.cost, b.guess, b.percent)
            p = {}
            for j = 1, way.n do p[j] = ("%.1f,%.1f"):format(way.points.wx[j] - OFF, way.points.wy[j]) end
            t[#t + 1] = "line " .. table.concat(p, " ")
        end
        local px, py = T.player.x * ZW + OFF, T.player.y * ZH
        local ax, ay = ns.WaysArrow(run, px, py)
        t[#t + 1] = "arrow " .. (ax and ("%.1f,%.1f"):format(ax - OFF, ay) or "node")
        t[#t + 1] = "says " .. tostring(ns.WaysSource(run))
        lines[#lines + 1] = table.concat(t, " | ")
    end
    local fx, fy = Square(false)
    local tx, ty = Square(true)
    local run = T.Start(fx, fy, tx, ty)
    T.Settle(3000)
    Line(0, run)
    for i = 1, opts.requests do
        if variant == "relock" and i == floor(opts.requests / 2) + 1 then T.WS.Set("use", false) end
        if variant == "grow" and i == floor(opts.requests / 4) + 1 then
            for x = 39, 49 do T.Put(Z, x, 25, 1, 0, 2) end
        end
        -- (across the gap, inside field A, inside field B - in turn)
        local kind = i % 3
        fx, fy = Square(kind == 2)
        tx, ty = Square(kind ~= 1)
        T.Target(fx, fy, tx, ty)
        T.Settle(600)
        Line(i, run)
        -- a few frames of riding towards the way's second corner
        local nav = ns.WaysState()
        if nav and nav.core.state == "net" and nav.core.front.n >= 2 then
            local b = nav.core.front
            for f = 1, 12 do
                local k = f / 24
                T.player.x = (b.wx[1] + (b.wx[2] - b.wx[1]) * k - OFF) / ZW
                T.player.y = (b.wy[1] + (b.wy[2] - b.wy[1]) * k) / ZH
                T.Frame()
            end
            Line(i + 0.5, run)
        end
    end
    local _, net, _, ctx = ns.WaysState()
    local set = ctx and ctx.active ~= 0 and ctx.sets[ctx.active]
    out(("variant %s, seed %d, %d nodes\n"):format(variant, opts.seed, opts.requests))
    out(table.concat(lines, "\n"), "\n")
    out(("net %s squares %s edges %s parts\n"):format(tostring(set and set.n), tostring(set and set.m), tostring(set and set.parts)))
    out(("work: %d operations, %d requests, %d given up, %d late, %d dropped, %d builds, %d over the limits, %d taken back at once; %d frames, %d above 1.0 ms\n")
        :format(d.ops - base, d.requests, d.cancelled, d.late, d.dropped, d.builds, d.over, d.invalid, T.frames, T.over))
    if set and set.foreign then
        out(("shared pieces in the net: %d (left out: %d, covered by your own: %d)\n"):format(net.shared, net.left, net.covered))
    end
    ns.StopRun(true)
end

---------------------------------------------------------------------------
-- measure
---------------------------------------------------------------------------
local function Stat(list)
    local n = #list
    if n == 0 then return 0, 0, 0 end
    local s, sum = {}, 0
    for i = 1, n do
        s[i] = list[i]
        sum = sum + list[i]
    end
    table.sort(s)
    return sum / n, s[max(1, math.ceil(n * 0.9))], s[n]
end
-- a W of one chain east from (tx, ty), n steps, written here on its own
local ALPHA = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local function Sym(n) return ALPHA:sub(n + 1, n + 1) end
local function Num(n, len)
    local s = ""
    for _ = 1, len do
        s = Sym(n % 64) .. s
        n = floor(n / 64)
    end
    return s
end
local function Wtext(tx, ty, n)
    return "WA" .. Num(Z, 3) .. Num((tx * 1024 + ty) * 16, 4) .. Sym(32):rep(n)
end
local CASES = {
    own = "your own net alone, nothing stored",
    store = "30,000 shared pieces in four zones (8,000 in this one), half of them fit for the net",
    collector = "the collector's store: 200,000 pieces in four zones (50,000 in this one), half of them fit for the net",
    limit = "your own net at the limits (8,000 squares, about 19,000 edges) and 2,000 shared pieces between its squares",
    long = "a ridden stair of 400 steps that turns at every middle (10,000 yd), nothing stored: long ways along it",
}
local function Measure(case)
    local e = {}
    -- (the stair's square number k, from 0: east, south, east, ...)
    local function Stair(k) return 20 + floor((k + 1) / 2), 20 + floor(k / 2) end
    if case == "long" then
        for k = 0, 399 do
            local x, y = Stair(k)
            if k % 2 == 0 then Own(e, x, y, 1, 0) else Own(e, x, y, 0, 1) end
        end
    elseif case == "limit" then
        Field(e, 20, 20, 100, 80)
        for x = 0, 99, 5 do
            for y = 0, 78 do if not ((x == 0 and y % 2 == 1)) then Own(e, 20 + x, 20 + y, 0, 1) end end
        end
    else
        Field(e, 20, 20, 60, 40)
        for x = 5, 55, 5 do
            for y = 0, 38 do Own(e, 20 + x, 20 + y, 0, 1) end
        end
    end
    local T = World(e)
    local ns, db, R, S = T.ns, T.db, T.R, T.S
    ns.WaysClock = Clock
    S.clock = Clock
    local d = ns.WaysDiag()
    -- the build's steps by their phase: the longest of each, and how many took more than 0.25 ms
    local Core = ns.WaysCore
    local stepMax, stepOver, stepN, stepCpuMax, stepCpuOver = {}, {}, {}, {}, {}
    local over30, cpuOver30, over50, cpuOver50 = 0, 0, 0, 0
    local stepAt, sqSteps = {}, {}
    local SQ = Core.BUILD_FOREIGN and Core.BUILD_FOREIGN + 5
    local buildStep = Core.BuildStep
    Core.BuildStep = function(ctx, budget)
        local phase = ctx.job.phase
        local i0, stage0 = ctx.job.i or 0, ctx.job.stage or 0
        local c0, t0 = Cpu(), Clock()
        local used = buildStep(ctx, budget)
        local ms, cms = Clock() - t0, Cpu() - c0
        if ms > 0.50 then over50 = over50 + 1 end
        if cms > 0.50 then cpuOver50 = cpuOver50 + 1 end
        if cms > (stepCpuMax[phase] or 0) then stepAt[phase] = ("stage %d, begun at %d, %d units"):format(stage0, i0, used - 1) end
        if phase == SQ and cms > 0.20 then
            sqSteps[#sqSteps + 1] = ("stage %d at %d, %d units: %.3f / %.3f ms"):format(stage0, i0, used - 1, ms, cms)
        end
        stepN[phase] = (stepN[phase] or 0) + 1
        if ms > (stepMax[phase] or 0) then stepMax[phase] = ms end
        if ms > 0.25 then stepOver[phase] = (stepOver[phase] or 0) + 1 end
        if ms > 0.30 then over30 = over30 + 1 end
        if cms > 0.30 then cpuOver30 = cpuOver30 + 1 end
        if cms > (stepCpuMax[phase] or 0) then stepCpuMax[phase] = cms end
        if cms > 0.25 then stepCpuOver[phase] = (stepCpuOver[phase] or 0) + 1 end
        return used
    end
    -- (0.2.6-luft2) every step of S1's work by its kind (the build's steps are the phases above, here kind 0)
    local kN, kMax, kOver, kAt = {}, {}, {}, {}
    local mc, frameKinds, longFrames = nil, {}, {}
    -- (0.2.6-t2) ... and by the addon's own count (what /gcr perf shows as "longest step"): the longest step of
    -- each kind, its units and the calls to the maps made inside it; the ways in from outside (kind nil) as well
    local aMax, aAt, aCalls = {}, {}, MAPCALLS
    T.aMax, T.aAt = aMax, aAt
    Core.mark = function(kind, used, ms)
        local c = Cpu()
        do
            local k = kind == nil and "in" or kind
            if type(k) == "string" or k >= 0 then
                if ms and ms > (aMax[k] or 0) then aMax[k], aAt[k] = ms, ("%s units, %d map calls"):format(tostring(used), MAPCALLS - aCalls) end
            end
            aCalls = MAPCALLS
        end
        if kind == -4 then
            frameKinds = {}
        elseif kind and kind >= 0 then
            -- ((0.2.6-t2a, Codex' N1 of the base build's check) the kind without its stage: a build's phase with a stage
            -- (8013) is the build's, not the search's
            local m = kind % 1000
            local k = m >= 200 and m or (m >= 100 and 100 or 0)
            local cms = c - (mc or c)
            kN[k] = (kN[k] or 0) + 1
            if cms > (kMax[k] or 0) then kMax[k], kAt[k] = cms, ("kind %d, %d units"):format(kind, used) end
            if cms > 0.25 then kOver[k] = (kOver[k] or 0) + 1 end
            frameKinds[#frameKinds + 1] = ("%d:%.2f"):format(kind, cms)
        elseif kind == -1 then
            T.lastFrameKinds = table.concat(frameKinds, " ")
        end
        mc = Cpu()
    end
    T.OnLongFrame = function(cms) if #longFrames < 12 then longFrames[#longFrames + 1] = ("%.3f ms [%s]"):format(cms, T.lastFrameKinds or "?") end end
    out(("\ncase %s: %s\n"):format(case, CASES[case]))
    -- the store
    local t0 = Clock()
    local stored, fit = 0, 0
    if case == "store" or case == "collector" then
        local rowLen, rows = 100, 80
        if case == "collector" then
            db.waysCollector = true
            T.WS.Refresh()
            rowLen, rows = 200, 250
        end
        for zi = 0, 3 do
            local n = (case == "store" and zi == 3) and 60 or rows
            for y = 0, n - 1 do
                local codes = y % 2 == 0 and (case == "collector" and (y % 4 == 0 and 8 or 2) or 2) or 1
                for x = 0, rowLen - 1 do
                    T.Put(Z + zi, 20 + x, 20 + y, 1, 0, codes)
                    stored = stored + 1
                    if codes >= 2 and zi == 0 then fit = fit + 1 end
                end
            end
        end
    elseif case == "limit" then
        for y = 0, 78 do
            for x = 1, 97, 4 do
                if stored < 2000 then
                    T.Put(Z, 20 + x, 20 + y, 1, 1, 2)
                    stored, fit = stored + 1, fit + 1
                end
            end
        end
    end
    if opts.gc == "stop" then
        collectgarbage("collect")
        collectgarbage("stop")
    end
    local pieces, capable, zones = R.Count()
    out(("  stored: %d shared pieces in %d zones, %d fit for the net (%d of them in this zone); %d pieces of your own (filling the store took %.0f ms here, not a frame's work)\n")
        :format(pieces, zones, capable, fit, T.pieces, Clock() - t0))
    -- the look through the store (a login, a change of the switches, a new day): until the net is released
    db.sync.enabled = false
    T.WS.Refresh()
    T.Frame()
    db.sync.enabled = true
    T.WS.Refresh()
    T.syncPeak, T.syncOver = 0, 0
    local f0 = T.frames
    T.Looked(200000)
    out(("  the look through the store: %d frames (%.1f s at 60 frames a second); the ways' sync: largest frame %.3f ms, frames above 0.5 ms: %d\n")
        :format(T.frames - f0, (T.frames - f0) / 60, T.syncPeak, T.syncOver))
    local lookPeak, lookOver = T.syncPeak, T.syncOver
    -- cold: the run starts, the net is built, the first way found and drawn
    if opts.gc ~= "stop" then collectgarbage("collect") end
    local kb0 = collectgarbage("count")
    local run
    if case == "long" then
        local x1, y1 = Stair(398)
        run = T.Start(20, 20, x1, y1)
    else
        run = T.Start(25, 25, 60, 50)
    end
    d.peak, d.step = 0, 0
    local buildFrames, buildMs = 0, 0
    local _, net = ns.WaysState()
    repeat
        buildMs = buildMs + T.Frame()
        buildFrames = buildFrames + 1
        _, net = ns.WaysState()
    until buildFrames >= 6000 or (net and (net.ready or net.over) and not net.building)
    local buildPeak, buildStep = d.peak, d.step
    local _, _, _, ctx = ns.WaysState()
    local set = ctx and ctx.active ~= 0 and ctx.sets[ctx.active]
    out(("  the net: %s\n"):format(set and ("%d squares, %d edges, %d parts; shared pieces in it: %d, left out at the limits: %d, covered by your own: %d; the shared pieces chosen again: %d times")
        :format(set.n, set.m, set.parts, set.foreign or 0, set.fleft or 0, set.fown or 0, ctx.job.tries or 0) or ("none (" .. tostring(net.over) .. ")")))
    out(("  cold, until the net can be used: %d frames (%.2f s), %.1f ms of S1 work; largest frame %.3f ms, longest step %.3f ms\n")
        :format(buildFrames, buildFrames / 60, buildMs, buildPeak, buildStep))
    d.peak, d.step = 0, 0
    local n, ms = T.Settle(3000)
    out(("  the first way found and drawn: %d frames more, %.1f ms; largest frame %.3f ms, longest step %.3f ms (%s)\n")
        :format(n, ms, d.peak, d.step, ns.WaysRead(run).state))
    if opts.gc ~= "stop" then collectgarbage("collect") end
    out(("  memory: %.0f KB more than before the run (the net's lists, the search's, the build's work lists%s)\n"):format(collectgarbage("count") - kb0, opts.gc == "stop" and "; the collector held: with all that was let go" or ""))
    -- warm: new nodes again and again
    local seed = 4711
    local function Rand(k)
        seed = (seed * 16807) % 2147483647
        return seed % k
    end
    local fw, fh = (case == "limit") and 100 or 60, (case == "limit") and 80 or 40
    local msList, frameList, states = {}, {}, {}
    d.peak, d.step = 0, 0
    for _ = 1, opts.requests do
        if case == "long" then
            -- (two places on the stair, at least 100 steps apart)
            local a = Rand(300)
            local b = a + 100 + Rand(300 - a)
            if Rand(2) == 1 then a, b = b, a end
            local ax, ay = Stair(a)
            local bx, by = Stair(b)
            T.Target(ax, ay, bx, by)
        else
            T.Target(20 + Rand(fw), 20 + Rand(fh), 20 + Rand(fw), 20 + Rand(fh))
        end
        local fr, m = T.Settle(600)
        msList[#msList + 1], frameList[#frameList + 1] = m, fr
        local s = ns.WaysRead(run).state
        states[s] = (states[s] or 0) + 1
    end
    local mMean, mP90, mMax = Stat(msList)
    local fMean, fP90, fMax = Stat(frameList)
    out(("  warm, %d new nodes: %d ways of the net, %d straight lines; S1 work per node: mean %.2f ms, 9 of 10 under %.2f ms, at most %.2f ms; frames until the way is drawn: mean %.1f, at most %d; largest frame %.3f ms, longest step %.3f ms\n")
        :format(opts.requests, states.net or 0, states.line or 0, mMean, mP90, mMax, fMean, fMax, d.peak, d.step))
    -- a message of another character is taken in while the run goes on: 200 steps, twice (the second sender's makes
    -- the pieces fit for the net: one new build in the background)
    if case ~= "own" and case ~= "limit" and case ~= "long" then
        local text = Wtext(150, 300, 200)
        local builds, revisions = d.builds, d.revisions or 0
        d.peak, d.step = 0, 0
        local peak0, over0 = T.syncPeak, T.syncOver
        T.syncPeak, T.syncOver = 0, 0
        local f1 = T.frames
        for _, who in ipairs({ "Ada-Forever", "Bea-Forever" }) do
            T.H.fire("CHAT_MSG_ADDON", S.PREFIX, text, "CHANNEL", who, nil, nil, 7, "GathercraftSync")
            local guard = 0
            repeat
                T.Frame()
                guard = guard + 1
            until guard > 3000 or (R.Waiting() == 0 and R.Job() == nil and S.Queued and S.Queued() == 0)
        end
        local taken = T.frames - f1
        local _, net2 = ns.WaysState()
        local guard = 0
        repeat
            T.Frame()
            guard = guard + 1
        until guard > 6000 or not net2.building
        local p = R.Read(Z, Key(150, 300, 1, 0))
        local why = {}
        for k, v in pairs(R.dropped) do
            if v > 0 then why[#why + 1] = k .. " " .. v end
        end
        table.sort(why)
        out(("  (taken in: %d messages, %d steps; not stored at the limits: %d, pushed out: %d; dropped: %s)\n")
            :format(R.stats.taken, R.stats.steps, R.stats.full, R.stats.evicted, #why > 0 and table.concat(why, ", ") or "none"))
        out(("  two messages of 200 steps taken in (%s): %d frames; the ways' sync: largest frame %.3f ms, frames above 0.5 ms: %d; new builds for them: %d (told: %d), done %d frames later; S1 meanwhile: largest frame %.3f ms, longest step %.3f ms\n")
            :format(p and (#p.ids .. " codes on the first piece") or "not stored", taken, T.syncPeak, T.syncOver, d.builds - builds, (d.revisions or 0) - revisions, guard, d.peak, d.step))
        T.syncPeak, T.syncOver = max(T.syncPeak, peak0), T.syncOver + over0
    end
    do
        local t, total, over, cpuOver, longest, cpuLongest = {}, 0, 0, 0, 0, 0
        local where = {}
        for phase = 1, 40 do
            if stepN[phase] then
                total = total + stepN[phase]
                over = over + (stepOver[phase] or 0)
                cpuOver = cpuOver + (stepCpuOver[phase] or 0)
                if stepMax[phase] > longest then longest = stepMax[phase] end
                if stepCpuMax[phase] > cpuLongest then cpuLongest = stepCpuMax[phase] end
                if stepOver[phase] or stepCpuOver[phase] then
                    t[#t + 1] = ("phase %d: wall %d, CPU %d of %d, the longest %.3f / %.3f ms"):format(phase, stepOver[phase] or 0, stepCpuOver[phase] or 0, stepN[phase], stepMax[phase], stepCpuMax[phase])
                    where[#where + 1] = ("phase %d: %.3f ms CPU, %s"):format(phase, stepCpuMax[phase], stepAt[phase] or "?")
                end
            end
        end
        out(("  the build's steps: %d in all; above 0.25 ms by the wall clock: %d (the longest %.3f ms), by the thread's CPU time: %d (the longest %.3f ms)%s\n")
            :format(total, over, longest, cpuOver, cpuLongest, #t > 0 and (" (" .. table.concat(t, "; ") .. ")") or ""))
        out(("  the steps' margin (0.25 ms; single steps to 0.30 ms, 1 in 1,000 at the most): by the thread's CPU time %d above 0.25 ms (%.2f in 1,000), %d above 0.30 ms; by the wall clock %d above 0.25 ms (%.2f in 1,000), %d above 0.30 ms\n")
            :format(cpuOver, total > 0 and cpuOver * 1000 / total or 0, cpuOver30, over, total > 0 and over * 1000 / total or 0, over30))
        out(("  the steps above 0.50 ms: by the thread's CPU time %d, by the wall clock %d\n"):format(cpuOver50, over50))
        if #where > 0 then out(("  where the longest step by the CPU time began, the phases with a step above 0.25 ms: %s\n"):format(table.concat(where, "; "))) end
        if SQ and stepN[SQ] then
            out(("  the candidates' squares (phase %d): %d steps, the longest %.3f ms wall, %.3f ms CPU (%s); its steps above 0.20 ms CPU: %s\n")
                :format(SQ, stepN[SQ], stepMax[SQ], stepCpuMax[SQ], stepAt[SQ] or "?", #sqSteps > 0 and table.concat(sqSteps, "; ") or "none"))
        end
        local Fz = Core.BUILD_FOREIGN
        if Fz and stepN[Fz] then
            out(("  the store's reader (phase %d): %d steps, the longest %.3f ms wall, %.3f ms CPU\n"):format(Fz, stepN[Fz], stepMax[Fz], stepCpuMax[Fz]))
        end
        do
            local names = { [0] = "the build", [100] = "the search", [200] = "a way's points", [201] = "the check of a rest", [202] = "the dots", [203] = "dots taken off", [204] = "the thread" }
            local t2, all, over = {}, 0, 0
            for _, k in ipairs({ 0, 100, 200, 201, 202, 203, 204 }) do
                if kN[k] then
                    all, over = all + kN[k], over + (kOver[k] or 0)
                    t2[#t2 + 1] = ("%s %d steps, %d above 0.25 ms, the longest %.3f ms (%s)"):format(names[k], kN[k], kOver[k] or 0, kMax[k], kAt[k])
                end
            end
            out(("  every step of S1 by the thread's CPU time: %d in all, %d above 0.25 ms - %s\n"):format(all, over, table.concat(t2, "; ")))
            out(("  S1's work frames above 1.0 ms by the thread's CPU time, with their steps (kind:ms): %s\n"):format(#longFrames > 0 and table.concat(longFrames, " | ") or "none"))
        end
        Core.mark = nil
        out(("  S1's work frames: %d; above 1.0 ms by the wall clock: %d (the longest %.3f ms), by the thread's CPU time: %d (the longest %.3f ms)\n")
            :format(T.workFrames, T.workOver, T.workPeak, T.workCpuOver, T.workCpuPeak))
        out(("  the sync's frames: %d; above 0.5 ms by the wall clock: %d (the longest %.3f ms), by the thread's CPU time: %d (the longest %.3f ms)\n")
            :format(T.syncFrames, T.syncOver, T.syncPeak, T.syncCpuOver, T.syncCpuPeak))
    end
    if opts.gc == "stop" then collectgarbage("restart") end
    do
        local ks, o = {}, select(5, ns.WaysState())
        for k, v in pairs(o) do if k >= 200 and k < 1000 then ks[#ks + 1] = k .. "=" .. v end end
        table.sort(ks)
        out(("  the settings of the kinds from 200 on (units a step): %s; line options: world hidden %s, minimap hidden %s, length %s\n"):format(table.concat(ks, " "), tostring(db.routeLineHidden), tostring(db.routeLineMiniHidden), tostring(ns.RouteLineLength and ns.RouteLineLength())))
    end
    do
        local ks = {}
        for k in pairs(T.aMax) do ks[#ks + 1] = k end
        table.sort(ks, function(a, b) return T.aMax[a] > T.aMax[b] end)
        local t3 = {}
        for i = 1, math.min(8, #ks) do t3[#t3 + 1] = ("kind %s %.3f ms (%s)"):format(tostring(ks[i]), T.aMax[ks[i]], T.aAt[ks[i]]) end
        out(("  the longest steps by the addon's own count, by kind: %s\n"):format(table.concat(t3, "; ")))
    end
    out(("  the maps: %d dots placed or taken off; the addon's own count: largest frame %.3f ms, longest step %.3f ms\n"):format(MAPCALLS, d.peak, d.step))
    out(("  in all: %d frames, S1 above 1.0 ms: %d; counted by the addon: %d requests, %d given up, %d late, %d dropped, %d builds, %d over the limits\n")
        :format(T.frames, T.over, d.requests, d.cancelled, d.late, d.dropped, d.builds, d.over))
    ns.StopRun(true)
    if opts.gc == "stop" then collectgarbage("restart") end
end

-- The store's reader alone (R.Copy; 0.2.6-s4a4-3: by the zone's list of keys) on a zone of n pieces, each with two
-- sender codes: bites of `most` keys (the build's steps ask for 32 at first and for what fits 0.125 ms then). Once
-- with the zone's multiplier 1 - the pieces side by side lie in ONE part of the store then (Codex' case, R2-M1) -
-- and once with the multiplier the zone got by chance.
local function CopyCase()
    local T = World({})
    local R, db = T.R, T.db
    out("\ncase copy: the store's reader alone, a zone of n pieces (two sender codes each)\n")
    if not (R.Copy and R.FitKeys) then
        out("  (this Gathercraft has no reader by the zone's list)\n")
        return
    end
    T.Looked(600)
    for _, one in ipairs({ true, false }) do
        for _, n in ipairs({ 31, 200, 600, 5000 }) do
            R.Clear()
            local keep = math.random
            if one then math.random = function(a) return a or 0 end end
            for i = 0, n - 1 do T.Put(Z, 100 + i % 800, 600 + floor(i / 800), 1, 0, 2) end
            math.random = keep
            local zrec = db.waysForeign[Z]
            local parts, largest = 0, 0
            for _, part in pairs(zrec.e) do
                local k = 0
                for _ in pairs(part) do k = k + 1 end
                parts = parts + 1
                if k > largest then largest = k end
            end
            assert(not one or zrec.m == 1, "the zone's multiplier is not 1")
            for _, most in ipairs({ 32, 128, 400 }) do
                local wall, cpu, bites, given = 0, 0, 0, 0
                for round = 1, 200 do
                    local keys, vals, c, cur, done = {}, {}, 0, {}, nil
                    local b = 0
                    repeat
                        local c0, t0 = Cpu(), Clock()
                        local looked
                        c, looked, done = R.Copy(Z, keys, vals, c, cur, most)
                        local ms, cms = Clock() - t0, Cpu() - c0
                        b = b + 1
                        if round > 1 then
                            if ms > wall then wall = ms end
                            if cms > cpu then cpu = cms end
                        end
                    until done
                    bites, given = b, c
                end
                out(("  multiplier %-8s n = %4d in %3d parts (the largest %4d), the list %4d keys; bites of %3d: %3d bites, %4d of %4d given; the longest bite of 199 reads: %.3f ms wall, %.3f ms CPU\n")
                    :format(one and "1," or tostring(zrec.m) .. ",", n, parts, largest, R.FitKeys(Z) or -1, most, bites, given, n, wall, cpu))
            end
        end
    end
end

-- (0.2.6-t2a) case=terrain / case=gaps: the ways around terrain (Ways.lua's M.ter, WaysTerrain.lua) on the real squares
-- of Hyjal (2482, 139 x 93 squares, unpacked by Terrain.lua's own loader and read through its ns.TerrainClass), under
-- the zone of this tool. terrain: no piece of yours - every node gets a search from you to it (the squares of both by
-- chance). gaps: a row of ridden pairs with two guessed connectors between each two - a way of the net with eight
-- stretches to search. Every step of the terrain's work (kinds 210 the stretches looked for, 211 the search, 212 its
-- lists' lengths, 213 the way back, 214 the smoothing, 215 the world points, 216 the one list) by the thread's CPU
-- time, as S1's other steps; S1's work frames.
local function TerrainCase(case)
    local e = {}
    if case == "gaps" then
        for x = 22, 112, 3 do
            Own(e, x, 55, 1, 0)
            Own(e, x + 2, 55, 0, 1)
        end
    end
    local T = World(e)
    local ns, db = T.ns, T.db
    local Core = ns.WaysCore
    local TR = assert(Core.ter, "no terrain part in this Gathercraft")
    local HBD = LibStub("HereBeDragons-2.0")
    out(("\ncase %s: %s\n"):format(case, case == "gaps" and "a way of the net with guessed connectors (eight stretches searched), Hyjal's squares" or "no piece of yours: every node searched from you to it, Hyjal's squares"))
    -- Hyjal's squares, unpacked by the loader itself
    local z = assert(GathercraftTerrainData.zones[2482], "no data of Hyjal")
    local size, clock = HBD.GetZoneSize, ns.TerrainClock
    HBD.GetZoneSize = function(self, m)
        if m == 2482 then return z.yw, z.yh end
        return size(self, m)
    end
    ns.TerrainClock = function() return 0 end
    assert(ns.TerrainRequest(2482), "Hyjal is not taken")
    local guard = 0
    while not ns.TerrainReady(2482) do
        guard = guard + 1
        assert(guard < 100000)
        ns.TerrainTick()
    end
    HBD.GetZoneSize, ns.TerrainClock = size, clock
    local class = ns.TerrainClass
    ns.TerrainReady = function(m) return m == Z end
    ns.TerrainRequest = function(m) return m == Z end
    ns.TerrainClass = function(m, x, y, dir)
        if m ~= Z then return nil end
        return class(2482, x, y, dir)
    end
    ns.WaysClock = Clock
    local d, td = ns.WaysDiag(), TR.d
    local names = { [210] = "the stretches looked for", [211] = "the search", [212] = "its lists' lengths", [213] = "the way back", [214] = "the smoothing",
        [215] = "the world points", [216] = "the one list" }
    local kN, kMax, kOver, kAt, others, otherMax, otherOver = {}, {}, {}, {}, 0, 0, 0
    -- (0.2.6-t2e, Codex' check of t2d R2-M3) S1's other steps by their kind as well (the build 0, the search 100,
    -- 200 to 204); every step above 0.25 ms with its kind, its units, the calls to the maps made in it and the
    -- collector's memory before and after (less after: the collector worked in it); gc=stop holds the collector here
    -- too, and the tool says what collectgarbage("isrunning") answers at the start, after every node and at the end.
    local oN, oMax, oOver, oAt = {}, {}, {}, {}
    local overs, oversN, shrunk = {}, 0, 0
    local mc, frameKinds, longFrames = nil, {}, {}
    local mapAt, kbAt = MAPCALLS, collectgarbage("count")
    Core.mark = function(kind, used, ms)
        local c = Cpu()
        local kb = collectgarbage("count")
        if kind == -4 then
            frameKinds = {}
        elseif kind and kind >= 0 then
            local cms = c - (mc or c)
            if kind >= 210 and kind <= 216 then
                kN[kind] = (kN[kind] or 0) + 1
                if cms > (kMax[kind] or 0) then kMax[kind], kAt[kind] = cms, ("%d units"):format(used) end
                if cms > 0.25 then kOver[kind] = (kOver[kind] or 0) + 1 end
            else
                local m = kind % 1000
                local k = m >= 200 and m or (m >= 100 and 100 or 0)
                oN[k] = (oN[k] or 0) + 1
                if cms > (oMax[k] or 0) then oMax[k], oAt[k] = cms, ("kind %d, %d units, %d map calls"):format(kind, used, MAPCALLS - mapAt) end
                if cms > 0.25 then oOver[k] = (oOver[k] or 0) + 1 end
                others = others + 1
                if cms > otherMax then otherMax = cms end
                if cms > 0.25 then otherOver = otherOver + 1 end
            end
            if cms > 0.25 then
                oversN = oversN + 1
                if kb < kbAt then shrunk = shrunk + 1 end
                if #overs < 40 then
                    overs[#overs + 1] = ("%d: %.3f ms, %d units, %d map calls, memory %+.0f KB"):format(kind, cms, used, MAPCALLS - mapAt, kb - kbAt)
                end
            end
            frameKinds[#frameKinds + 1] = ("%d:%.2f"):format(kind, cms)
        elseif kind == -1 then
            T.lastFrameKinds = table.concat(frameKinds, " ")
        end
        mapAt, kbAt = MAPCALLS, collectgarbage("count")
        mc = Cpu()
    end
    local gcStates = {}
    local function GcState()
        local ok, running = pcall(collectgarbage, "isrunning")
        gcStates[#gcStates + 1] = ok and tostring(running) or "?"
    end
    if opts.gc == "stop" then
        collectgarbage("collect")
        collectgarbage("stop")
    end
    GcState()
    T.OnLongFrame = function(cms) if #longFrames < 12 then longFrames[#longFrames + 1] = ("%.3f ms [%s]"):format(cms, T.lastFrameKinds or "?") end end
    -- frames until the terrain has nothing more to do for the node of now (5 at the least)
    local function Settle(limit)
        local n = 0
        repeat
            T.Frame()
            n = n + 1
            local open = TR.Count()
        until n >= limit or (n >= 5 and not (TR.cur or TR.scan or TR.conv or TR.comp) and open == 0 and not select(3, ns.WaysState()).active
            and not select(2, ns.WaysThread()) and not select(2, ns.WaysState()).building)
        return n
    end
    local seed = 4711
    local function Rand(k)
        seed = (seed * 16807) % 2147483647
        return seed % k
    end
    local frames, shownN, lineN = {}, 0, 0
    d.peak, d.step = 0, 0
    if case == "gaps" then
        T.Start(22, 55, 113, 55)
        frames[1] = Settle(3000)
        GcState()
        for i = 2, opts.requests do
            -- (from a pair's first square to a pair's second, eight pairs or more apart)
            local a = Rand(20)
            local b = a + 8 + Rand(22 - a)
            if Rand(2) == 1 then
                T.Target(22 + 3 * a, 55, 23 + 3 * b, 55)
            else
                T.Target(23 + 3 * b, 55, 22 + 3 * a, 55)
            end
            frames[i] = Settle(3000)
            GcState()
            if ns.WaysDisplay().kind == "ter" then shownN = shownN + 1 else lineN = lineN + 1 end
        end
    else
        T.Start(42, 55, 85, 55)
        frames[1] = Settle(3000)
        for i = 2, opts.requests do
            T.Target(15 + Rand(110), 15 + Rand(65), 15 + Rand(110), 15 + Rand(65))
            frames[i] = Settle(3000)
            GcState()
            if TR.shownDirect then shownN = shownN + 1 else lineN = lineN + 1 end
        end
    end
    local fMean, fP90, fMax = Stat(frames)
    out(("  %d nodes: %d with a way around terrain shown at the end, %d without; frames until the terrain's work for a node is done: mean %.1f, 9 of 10 under %d, at most %d\n")
        :format(opts.requests, shownN, lineN, fMean, fP90, fMax))
    out(("  the terrain's count: %d searches - %d found, %d no way (exhausted), %d at the limit, %d out of time (2 s), %d stamp invalid, %d dropped with their target; %d squares taken off the lists, %d the most in one search; %d stretches shown\n")
        :format(td.searches, td.found, td.exhausted, td.limit, td.time, td.stale, td.discarded, td.pops, td.most, td.shown))
    local t2, all, over = {}, 0, 0
    for k = 210, 216 do
        if kN[k] then
            all, over = all + kN[k], over + (kOver[k] or 0)
            t2[#t2 + 1] = ("%s (%d) %d steps, %d above 0.25 ms, the longest %.3f ms (%s)"):format(names[k], k, kN[k], kOver[k] or 0, kMax[k], kAt[k])
        end
    end
    out(("  every step of the terrain's work by the thread's CPU time: %d in all, %d above 0.25 ms - %s\n"):format(all, over, table.concat(t2, "; ")))
    out(("  S1's other steps meanwhile: %d, %d above 0.25 ms, the longest %.3f ms\n"):format(others, otherOver, otherMax))
    do
        local onames = { [0] = "the build", [100] = "the search", [200] = "a way's points", [201] = "the check of a rest", [202] = "the dots", [203] = "dots taken off", [204] = "the thread" }
        local t3 = {}
        for _, k in ipairs({ 0, 100, 200, 201, 202, 203, 204 }) do
            if oN[k] then t3[#t3 + 1] = ("%s (%d) %d steps, %d above 0.25 ms, the longest %.3f ms (%s)"):format(onames[k], k, oN[k], oOver[k] or 0, oMax[k], oAt[k]) end
        end
        out(("  S1's other steps by kind: %s\n"):format(table.concat(t3, "; ")))
        local running, held = 0, 0
        for _, s in ipairs(gcStates) do
            if s == "true" then running = running + 1 elseif s == "false" then held = held + 1 end
        end
        out(("  the collector, asked for %s: collectgarbage(\"isrunning\") said true %d times and false %d times (at the start and after each of the %d nodes)\n")
            :format(opts.gc == "stop" and "held" or "running", running, held, #gcStates - 1))
        out(("  the steps above 0.25 ms by the thread's CPU time: %d in all, %d of them with less memory after than before (the collector freed in them); the first %d (kind: time, units, calls to the maps, memory): %s\n")
            :format(oversN, shrunk, #overs, #overs > 0 and table.concat(overs, " | ") or "none"))
    end
    out(("  S1's work frames above 1.0 ms by the thread's CPU time, with their steps (kind:ms): %s\n"):format(#longFrames > 0 and table.concat(longFrames, " | ") or "none"))
    Core.mark = nil
    out(("  S1's work frames: %d; above 1.0 ms by the wall clock: %d (the longest %.3f ms), by the thread's CPU time: %d (the longest %.3f ms); by the addon's own count: largest frame %.3f ms, longest step %.3f ms\n")
        :format(T.workFrames, T.workOver, T.workPeak, T.workCpuOver, T.workCpuPeak, d.peak, d.step))
    ns.StopRun(true)
end

if opts.mode == "sim" then
    local list = opts.variant == "all" and { "own", "off", "on", "relock", "grow" } or { opts.variant }
    for _, v in ipairs(list) do Sim(v) end
else
    out(("Ways with shared pieces, measured %s with %s\n"):format(os.date("%Y-%m-%d %H:%M"), jit and (jit.version .. ", without its compiler") or _VERSION))
    out(("clocks: the wall clock and the thread's CPU time; the garbage collector %s\n"):format(opts.gc == "stop" and "held after the store is filled" or "runs"))
    local list = opts.case == "all" and { "own", "store", "collector", "limit", "long", "copy" } or { opts.case }
    for _, c in ipairs(list) do
        if c == "copy" then CopyCase() elseif c == "terrain" or c == "gaps" then TerrainCase(c) else Measure(c) end
    end
end
