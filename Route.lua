local ADDON_NAME, ns = ...
local Wrap = ns.PerfWrap or function(_, fn) return fn end -- (/gcr perf on, Perf.lua: measured only while it is on)
local C_Timer = (C_Timer and ns.PerfTimers) and ns.PerfTimers("Route") or C_Timer -- (/gcr perf on: every timer of this file)
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })

---------------------------------------------------------------------------
-- Live routing and farm runs
--   The route is always planned from the player's current position through
--   all remaining nodes of this round (checked zones/kinds in /gcr zones, on
--   the current continent). It is re-planned whenever something changes:
--   arriving at a node, harvesting, skipping, new nodes. Marker and route
--   line always come from the same plan.
---------------------------------------------------------------------------
local HBD = LibStub and LibStub("HereBeDragons-2.0", true)
local HBDPins = LibStub and LibStub("HereBeDragons-Pins-2.0", true)

local ARRIVE_DEFAULT = 25    -- yards: close enough to see whether the node is there
local ARRIVE_MIN, ARRIVE_MAX = 10, 40
local SKIP_TIME = 300        -- seconds a skipped (empty) node stays out of runs
local EMPTY_GRACE = 25       -- seconds after arriving: no harvest by then = the node wasn't there
local EMPTY_NEAR = 30        -- yards: a harvest this close counts for the node we arrived at
local GATHER_WAIT = 15       -- seconds: a gather started this recently near the node is waited for
local WAIT_RETRY = 5         -- seconds between retries while all nodes are on cooldown
local WAIT_GIVE_UP = 600     -- nothing to ride to for this long: the run stops
local TICK = 0.5             -- seconds between arrival checks
local MAX_ROUTE_NODES = 800  -- more nodes: only the nearest ones are planned
local OPT_BUDGET_MS = 150    -- max time spent improving a plan
local QUICK_BUDGET_MS = 10   -- same for automatic re-plans while moving (keeps the game smooth)
local REPLAN_MOVE = 50       -- yards moved since the last plan before re-planning
local QUICK_MAX_NODES = 100  -- automatic re-plans only look at the nearest nodes
local REPLAN_INTERVAL = 10   -- seconds between automatic re-plans while moving
local DETOUR_YARDS = 150     -- this much further from the target than you already were: new target
local DETOUR_AVOID = 60      -- seconds the old target isn't picked first again after a detour
-- Can't get there (a cliff, a waterfall: the route only knows straight lines):
-- moving all the time, but not getting closer to the target
local STUCK_SECONDS = 25     -- this long without getting closer ...
local STUCK_MOVED = 40       -- ... while walking at least this far: hard to reach from here
local PROGRESS_YARDS = 8     -- closer by this much = progress
local STUCK_SLACK = 20       -- further than the best distance by more than this = walking away, not stuck
local STUCK_STEP = 1         -- yards per check: less = standing still ...
local STUCK_IDLE = 2         -- ... for longer than this many seconds (doesn't count)
local REACH_FORGET = 24 * 3600 -- reachable again for a day: its "hard to reach" count starts over
local TELEPORT_YARDS = 30    -- further than this in one check (half a second): not walking
local UNREACH_BASE = 15 * 60 -- left out this long, doubling each time it happens again ...
local UNREACH_MAX = 4 * 3600 -- ... up to this long
local MAX_DOTS = 1200         -- world map; long routes get a bit wider spacing
local MINI_DOTS = 400        -- minimap: only the part around you ...
local MINI_YARDS = 600       -- ... this far (the line is drawn again as you ride)
local LINE_REF = ADDON_NAME .. "Route"
local HEAD_REF = ADDON_NAME .. "RouteHead" -- the part from you to the next node
local HEAD_TICK = 0.1        -- seconds between updates of that part
local HEAD_MOVE = 1.5        -- yards moved before it is drawn again
local HEAD_MAX_DOTS = 150
-- (0.2.6-luft1; concept "Luftlinie" F2 §2) an estimated stretch of the way to the target, 40 yd or longer: the same
-- colour, fainter, every second dot (Ways.lua says which stretches; the yards are its M.PALE_YARDS)
local PALE_YARDS = ns.WaysCore and ns.WaysCore.PALE_YARDS or 40
local DOT_ALPHA, PALE_ALPHA = 0.9, 0.35
ns.ROUTE_DOT_ALPHA, ns.ROUTE_PALE_ALPHA = DOT_ALPHA, PALE_ALPHA

-- Route line look (Options): colors and styles
local LINE_COLORS = {
    { code = "gold", name = "Golden", rgb = { 1, 0.82, 0.2 } },
    { code = "white", name = "White", rgb = { 1, 1, 1 } },
    { code = "green", name = "Green", rgb = { 0.35, 1, 0.35 } },
    { code = "cyan", name = "Cyan", rgb = { 0.25, 0.9, 1 } },
    { code = "purple", name = "Purple", rgb = { 0.8, 0.45, 1 } },
    { code = "red", name = "Red", rgb = { 1, 0.3, 0.3 } },
    { code = "orange", name = "Orange", rgb = { 1, 0.55, 0.1 } },
}
-- map/minimap dot size in pixels, yards between dots (near you / further away)
local LINE_STYLES = {
    { code = "dots", name = "Dots", map = 5, mini = 4, near = 25, far = 25 },
    { code = "fine", name = "Fine dots", map = 3, mini = 3, near = 10, far = 15 },
    -- (0.2.8-linie6) the line in three strengths: thin and thick are saved as the line ("line") with routeLineWidth -
    -- 0.2.7 and older know dots, fine, line and big only and take an unknown style for their first (the dots)
    -- ((0.2.8-linie9, Sven's play test of linie8) line: the world map draws these as a line (RouteOverlay.lua); the dot
    -- styles as dots, as 0.2.7 did)
    { code = "thin", name = "Thin line", map = 3, mini = 2, near = 4, far = 12, line = true },
    { code = "line", name = "Line", map = 4, mini = 3, near = 4, far = 12, line = true },
    { code = "thick", name = "Thick line", map = 6, mini = 4, near = 4, far = 12, line = true },
    { code = "big", name = "Big dots", map = 8, mini = 6, near = 40, far = 40 },
}
local function Pick(list, code)
    for _, e in ipairs(list) do
        if e.code == code then return e end
    end
    return list[1]
end
local function LineColor() return Pick(LINE_COLORS, ns.db.routeLineColor) end
local LineStyle
do
    -- (0.2.8-b1: LINE_WIDTHS in a block with the two that read it - with the re-plan's measuring (perf3) and the
    -- line (linie6) together the main chunk had 201 locals, one more than Lua takes, and the file did not load)
    local LINE_WIDTHS = { thin = true, thick = true }
    function LineStyle() -- default: a solid line
        local code = ns.db.routeLineStyle or "line"
        if code == "line" and LINE_WIDTHS[ns.db.routeLineWidth] then code = ns.db.routeLineWidth end
        return Pick(LINE_STYLES, code)
    end
    -- the style chosen (Options): thin and thick as the line with their width, every other without one
    function ns.SetRouteLineStyle(code)
        if LINE_WIDTHS[code] then
            ns.db.routeLineStyle, ns.db.routeLineWidth = "line", code
        else
            ns.db.routeLineStyle, ns.db.routeLineWidth = code, nil
        end
    end
end
ns.ROUTE_LINE_COLORS, ns.ROUTE_LINE_STYLES = LINE_COLORS, LINE_STYLES
ns.RouteLineColor, ns.RouteLineStyle = LineColor, LineStyle

-- Spawn point learning: every spawn point gets a chance of having a node.
--   * learned per point: how often it had something when you came by
--     (hits / misses, starts at about 1 in 3)
--   * a point found empty a moment ago has almost no chance; it comes back
--     slowly (nodes respawn somewhere of their kind, maybe here)
-- The route leaves out points whose chance is too small for the detour.
local TUNE = {
    emptyRest = 120,   -- seconds an empty point stays out for sure (no ping-pong)
    refill = 600,      -- seconds: time scale for an empty point's chance to come back
    priorHits = 1,     -- a new point counts as 1 hit in 3 visits
    priorVisits = 3,
    minChance = 0.08,  -- points below this chance are left out
    prune = 1.6,       -- leave out a point when its detour per expected node is this many times the route's
    learn = true,
    freeAfterDetour = true,
    loopRejoin = 2,    -- loop, after a detour: 0 = keep going, 1 = nearest point, 2 = nearest of the next part
    loopAdapt = true,  -- loop: shorter round where nodes come back fast (measured, see LoopAdapt)
    loopAdaptMin = 30, -- ... once this many spawn points were passed a second time
    loopAdaptEvery = 120, -- seconds between checks
    loopStep = 1.6,    -- the round grows or shrinks by at most this factor at a time
    loopMinShare = 0.4, -- never shorter than this share of the points
    loopFast = 0.5,    -- points refill within this share of a round: shorter round
    loopSlow = 1.0,    -- still filling after a whole round: longer round
    loopRemember = 3 * 3600, -- seconds a shorter round is remembered for the zone
    collectCheck = false, -- (0.2.4 a2, the tests) every collect of a farm run against a full collect
    refine = true,     -- (0.2.4 a2 part B) a Smart plan's 2-opt and Untangle in bites after the target is chosen
    fastPasses = 2,    -- ... whole 2-opt passes in its quick part before the target is chosen (a count)
}
ns.RouteTune = TUNE
-- (0.2.4 a2, the tests) with TUNE.collectCheck every collect of a farm run is
-- compared with a full collect: how many, how many of them took zones of
-- before, and what differed
ns.RouteCollectCheck = { checks = 0, partial = 0, bad = {} }

local ticker
local headTicker
local preview -- plan shown with /gcr route (no run)
local Plan    -- forward declaration
local MarkEmpty
local learnStays = {} -- nodes with a learnStay (MarkEmpty), looked at while you move

---------------------------------------------------------------------------
-- World coordinates (yards, work across zone borders)
---------------------------------------------------------------------------
local function PlayerWorld()
    return HBD:GetPlayerWorldPosition()
end

local function WDist(ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    return math.sqrt(dx * dx + dy * dy)
end

local function PDist(a, b)
    return WDist(a.wx, a.wy, b.wx, b.wy)
end

---------------------------------------------------------------------------
-- Planning
---------------------------------------------------------------------------
local TYPE_FILTERS = { herb = true, ore = true }
-- "item:2770": every node that gives this item (any language, rich and poor
-- variants too) - the skill planner's farm runs use it
local itemFilters = {}
local function IsPlanFilter(filter)
    return type(filter) == "string" and filter:sub(1, 5) == "plan:"
end
local function FilterItem(filter)
    local item = itemFilters[filter]
    if item == nil then
        item = tonumber(filter:match("^item:(%d+)$")) or false
        itemFilters[filter] = item
    end
    return item
end
local function NodeItem(n)
    if n.item then return n.item end
    local kinds = GathercraftQuestieData and GathercraftQuestieData.kinds
    local kind = kinds and n.id and kinds[n.id]
    return kind and kind[2]
end
local function MatchesFilter(n, filter)
    -- chests are map icons only, never part of a route
    if n.type == "chest" then return false end
    if not filter then return true end
    if filter == "both" then return n.type == "herb" or n.type == "ore" end
    if TYPE_FILTERS[filter] then return n.type == filter end -- no string work per node
    -- a plan run (PlanFarm.lua): the node's kind against the plan's
    -- materials - never the item a node says it gave, never a name
    if IsPlanFilter(filter) then return ns.PlanRunMatches ~= nil and ns.PlanRunMatches(n, filter) end
    local item = FilterItem(filter)
    if item then return NodeItem(n) == item end
    return n.type == filter or n.name:lower():find(filter, 1, true)
end

-- World coordinates per node, cached (weak keys: deleted nodes drop out)
local worldCache = setmetatable({}, { __mode = "k" })
local function WorldPos(n, mapID)
    local c = worldCache[n]
    if c and c.x == n.x and c.y == n.y and c.mapID == mapID then
        return c.wx, c.wy, c.inst
    end
    local wx, wy, inst = HBD:GetWorldCoordinatesFromZone(n.x, n.y, mapID)
    worldCache[n] = { x = n.x, y = n.y, mapID = mapID, wx = wx, wy = wy, inst = inst }
    return wx, wy, inst
end

-- All checked nodes on the given continent (or in one zone only)
-- capital cities belong to the zone around them (Core.lua)
local CITY_ZONE = ns.CITY_ZONE

-- Zones picked for one run (Zones tab) that lie far apart: the route takes
-- the group of neighbouring zones you are in (or the nearest one) instead of
-- zigzagging across the continent. Two zones belong together when their
-- nodes come within GROUP_LINK yards of each other somewhere.
local GROUP_LINK = 700
-- zones you can ride between (map IDs), on top of nodes close together
local NEIGHBOURS = {
    -- Kalimdor
    { 1411, 1413 }, { 1412, 1413 }, { 1413, 1440 }, { 1413, 1442 }, { 1413, 1445 }, { 1413, 1441 },
    { 1440, 1439 }, { 1440, 1448 }, { 1440, 1442 }, { 1440, 1447 }, { 1448, 1452 }, { 1448, 1450 },
    { 1452, 1450 }, { 1442, 1443 }, { 1443, 1444 }, { 1444, 1441 }, { 1441, 1446 }, { 1446, 1449 },
    { 1449, 1451 },
    -- Eastern Kingdoms
    { 1429, 1436 }, { 1429, 1431 }, { 1429, 1433 }, { 1436, 1431 }, { 1431, 1434 }, { 1431, 1430 },
    { 1431, 1433 }, { 1433, 1428 }, { 1430, 1435 }, { 1435, 1419 }, { 1428, 1427 }, { 1427, 1418 }, { 1427, 1432 },
    { 1418, 1432 }, { 1432, 1426 }, { 1432, 1437 }, { 1437, 1417 }, { 1417, 1424 }, { 1417, 1425 },
    { 1424, 1416 }, { 1424, 1421 }, { 1424, 1425 }, { 1416, 1422 }, { 1421, 1420 }, { 1420, 1422 },
    { 1422, 1423 },
}
local function ZoneGroups(points)
    local parent = {}
    local function find(z)
        while parent[z] ~= z do
            parent[z] = parent[parent[z]]
            z = parent[z]
        end
        return z
    end
    local cells = {}
    for _, p in ipairs(points) do
        parent[p.mapID] = parent[p.mapID] or p.mapID
        local cx, cy = math.floor(p.wx / GROUP_LINK), math.floor(p.wy / GROUP_LINK)
        local key = cx .. ":" .. cy
        local cell = cells[key]
        if not cell then cell = {} cells[key] = cell end
        cell[p.mapID] = cell[p.mapID] or {}
        table.insert(cell[p.mapID], p)
    end
    for _, pair in ipairs(NEIGHBOURS) do
        local a, b = pair[1], pair[2]
        if parent[a] and parent[b] and find(a) ~= find(b) then parent[find(a)] = find(b) end
    end
    -- neighbouring cells: zones with nodes close together are joined
    for key, cell in pairs(cells) do
        local cx, cy = key:match("^(-?%d+):(-?%d+)$")
        cx, cy = tonumber(cx), tonumber(cy)
        for dx = -1, 1 do
            for dy = -1, 1 do
                local other = cells[(cx + dx) .. ":" .. (cy + dy)]
                if other then
                    for zoneA, listA in pairs(cell) do
                        for zoneB, listB in pairs(other) do
                            if zoneA ~= zoneB and find(zoneA) ~= find(zoneB) then
                                local near = false
                                for _, a in ipairs(listA) do
                                    for _, b in ipairs(listB) do
                                        if PDist(a, b) <= GROUP_LINK then near = true break end
                                    end
                                    if near then break end
                                end
                                if near then parent[find(zoneA)] = find(zoneB) end
                            end
                        end
                    end
                end
            end
        end
    end
    local groups = {}
    for zone in pairs(parent) do
        local root = find(zone)
        groups[root] = groups[root] or {}
        groups[root][zone] = true
    end
    return groups
end

-- The group this run uses: yours (the zone you stand in, a capital counts as
-- its zone), else the one with the node nearest to you. Returns the zones of
-- the group and the zones left out.
local function PickGroup(points, px, py)
    local groups = ZoneGroups(points)
    local count = 0
    for _ in pairs(groups) do count = count + 1 end
    if count <= 1 then return nil end
    local here = ns.GetPlayerPos and ns.GetPlayerPos()
    here = here and CITY_ZONE[here] or here
    local chosen
    for _, zones in pairs(groups) do
        if here and zones[here] then chosen = zones end
    end
    if not chosen then
        local bestD
        for _, p in ipairs(points) do
            local d = WDist(px, py, p.wx, p.wy)
            if not bestD or d < bestD then
                bestD = d
                for _, zones in pairs(groups) do
                    if zones[p.mapID] then chosen = zones end
                end
            end
        end
    end
    local left = {}
    for _, zones in pairs(groups) do
        if zones ~= chosen then
            for zone in pairs(zones) do left[#left + 1] = zone end
        end
    end
    return chosen, left
end

-- What a run takes: its zone (or the zones not switched off), and nodes that
-- match its filter, are picked in the Zones tab and not parked
local function ZoneTaken(mapID, zone)
    return (not zone or mapID == zone) and (zone or not ns.db.disabledZones[mapID])
end
local function NodeTaken(n, mapID, filter, quick, noKinds)
    return MatchesFilter(n, filter) and (quick or ns.IsNodeEnabled(n, mapID, noKinds)) and not (ns.IsParked and ns.IsParked(n))
end
-- (0.2.3 lauf-last B4) the zones with an unticked kind (Zones tab), by the
-- part of the key before its first ":": the key of a node's kind in a zone
-- is "<map>:<kind>" (Core.lua IsNodeEnabled), so in any other zone no node's
-- key can be there. Looked at once a collect. nil: a key that is no text -
-- then every node is looked at, as before.
local function KindZones()
    local zones = {}
    for key in pairs(ns.db.disabledKinds) do
        if type(key) ~= "string" then return nil end
        local z = key:match("^([^:]*):")
        if z then zones[z] = true end
    end
    return zones
end
-- (0.2.3 lauf-last B5) HereBeDragons gives a zone's instance (its continent)
-- from the zone alone, not from the place in it: a zone on another continent,
-- or one it has no map data for, has no node a collect can take - its nodes
-- are not looked at one by one (a run in The Barrens went over every node of
-- the Eastern Kingdoms too, at every harvest).
local function ZoneOn(mapID, instance)
    local wx, _, inst = HBD:GetWorldCoordinatesFromZone(0.5, 0.5, mapID)
    return wx ~= nil and inst == instance
end

-- quick = a run started where you are: your Zones tab selection doesn't count
-- Every point a new table: the preview, "Best place to farm" and the tests'
-- look at what a full collect gives (quiet: without learning the stays of
-- empty visits, see CollectRun). A farm run collects with CollectRun below.
local function CollectPoints(filter, instance, zone, quick, quiet)
    local points = {}
    local kindZones = not quick and KindZones() or nil
    for mapID, nodes in pairs(ns.db.nodes) do
        if ZoneTaken(mapID, zone) and ZoneOn(mapID, instance) then
            local noKinds = kindZones and not kindZones[tostring(mapID)] or nil
            for _, n in ipairs(nodes) do
                if NodeTaken(n, mapID, filter, quick, noKinds) then
                    local wx, wy, inst = WorldPos(n, mapID)
                    if wx and inst == instance then
                        points[#points + 1] = { node = n, mapID = mapID, wx = wx, wy = wy }
                        if n.learnStay and not quiet then learnStays[n] = true end
                    end
                end
            end
        end
    end
    return points
end

-- (0.2.4 a2) A farm run's points, collected again only where something
-- changed. Every harvest of the target collects the run's points again (a
-- guess can move): with Sven's data 5,175 points in The Barrens, 3-6 ms
-- without the JIT. Now the run keeps the points of each zone with the count
-- of changes the zone had then (Core.lua NodesTouched, counted for every
-- change of a node or a zone): a zone whose count, list or length is the
-- same gives its points of before, any other is collected again as
-- CollectPoints does it. Collected in full when anything else changed (the
-- count of everything), on another continent, after a parked node changed
-- (Sync.lua tells RouteNodeListChanged), and always for a plan run (what
-- counts for it is the plan's). The list is the one a full collect gives:
-- the zones in the order of pairs now, each zone's points in its list's
-- order (the tests compare the two at every collect).
--   (0.2.3 lauf-last B3) the run's own store of its points: a node's point
--   of the last collect is taken again when it is in the same zone at the
--   same place - thousands of new tables each time otherwise. A point is
--   only ever read for these and for what is written to it before it is
--   read (kind, d). A node twice in one collect gets a point of its own
--   each time, as before.
--   (R1 M1, Codex 23.11.2026) How long it lives is bound, also under the
--   rules of Lua 5.1 (a point holds its node, so weak keys never let a
--   removed node go): a zone collected again keeps only the nodes it took,
--   a zone no longer taken goes with its entries, and StopRun lets go of
--   the whole store.
--   keep = { of = node -> point, at = node -> number of the collect that
--   took it, zones = mapID -> the zone's points (with the version, list and
--   length they were taken at), all = the count of everything, instance,
--   n = number of the collect; full, again, kept: what the last one did;
--   scratch: the list a zone is collected into, kept from collect to collect }
local function CollectRun(run, instance)
    local keep = run.keepPoints
    if not keep then
        keep = { of = {}, at = {}, zones = {}, n = 0, scratch = {} }
        run.keepPoints = keep
    end
    local all, versions = ns.NodeVersions()
    local full = (run.plan or run.collectFull or keep.all ~= all or keep.instance ~= instance) and true or false
    run.collectFull = nil
    keep.all, keep.instance, keep.n = all, instance, keep.n + 1
    local gen, of, at, zones = keep.n, keep.of, keep.at, keep.zones
    local filter, quick = run.filter, run.quick
    local kindZones = not quick and KindZones() or nil
    local points, again, kept = {}, 0, 0
    for mapID, nodes in pairs(ns.db.nodes) do
        if ZoneTaken(mapID, run.zone) and ZoneOn(mapID, instance) then
            local seg, ver = zones[mapID], versions[mapID] or 0
            if full or not seg or seg.ver ~= ver or seg.list ~= nodes or seg.len ~= #nodes then
                -- (into a list kept from collect to collect, then into the zone's own: no new tables but new points)
                local s, m = keep.scratch, 0
                local noKinds = kindZones and not kindZones[tostring(mapID)] or nil
                for _, n in ipairs(nodes) do
                    if NodeTaken(n, mapID, filter, quick, noKinds) then
                        local wx, wy, inst = WorldPos(n, mapID)
                        if wx and inst == instance then
                            local p = of[n]
                            if not (p and p.mapID == mapID and p.wx == wx and p.wy == wy and at[n] ~= gen) then
                                p = { node = n, mapID = mapID, wx = wx, wy = wy }
                                of[n] = p
                            end
                            at[n] = gen
                            m = m + 1
                            s[m] = p
                            if n.learnStay then learnStays[n] = true end
                        end
                    end
                end
                -- the zone's nodes of before that it did not take again go from the store
                if seg then
                    for i = 1, seg.k do
                        local n = seg[i].node
                        if at[n] ~= gen then of[n], at[n] = nil, nil end
                    end
                else
                    seg = { k = 0 }
                    zones[mapID] = seg
                end
                for i = 1, m do seg[i] = s[i] end
                for i = m + 1, seg.k do seg[i] = nil end
                for i = 1, m do s[i] = nil end
                seg.k, seg.ver, seg.list, seg.len = m, ver, nodes, #nodes
                again = again + 1
            else
                kept = kept + 1
            end
            seg.seen = gen
            for i = 1, seg.k do points[#points + 1] = seg[i] end
        end
    end
    -- zones no longer taken (or gone) go with their entries
    for mapID, seg in pairs(zones) do
        if seg.seen ~= gen then
            for i = 1, seg.k do
                local n = seg[i].node
                if at[n] ~= gen then of[n], at[n] = nil, nil end
            end
            zones[mapID] = nil
        end
    end
    keep.full, keep.again, keep.kept = full, again, kept
    return points
end

local function NearestNeighbor(points, sx, sy)
    local remaining = {}
    for i, p in ipairs(points) do remaining[i] = p end
    local path = {}
    local cx, cy = sx, sy
    while #remaining > 0 do
        local bestI, bestD = 1, math.huge
        for i, p in ipairs(remaining) do
            local d = WDist(cx, cy, p.wx, p.wy)
            if d < bestD then bestI, bestD = i, d end
        end
        local p = remaining[bestI]
        remaining[bestI] = remaining[#remaining]
        remaining[#remaining] = nil
        path[#path + 1] = p
        cx, cy = p.wx, p.wy
    end
    return path
end

-- 2-opt for an open path whose first point (the player) stays fixed; with
-- first = 2 the second point (the node the arrow points at) stays too
local function TwoOptOpen(t, budget, first)
    local n = #t
    if n < 4 then return end
    local startTime = debugprofilestop()
    local improved = true
    while improved do
        improved = false
        for i = first or 1, n - 2 do
            local a, b = t[i], t[i + 1]
            for j = i + 2, n do
                local c, e = t[j], t[j + 1]
                local delta = PDist(a, c) - PDist(a, b)
                if e then
                    delta = delta + PDist(b, e) - PDist(c, e)
                end
                if delta < -0.01 then
                    local l, r = i + 1, j
                    while l < r do
                        t[l], t[r] = t[r], t[l]
                        l, r = l + 1, r - 1
                    end
                    b = t[i + 1]
                    improved = true
                end
            end
            if debugprofilestop() - startTime > (budget or OPT_BUDGET_MS) then return end
        end
    end
end

---------------------------------------------------------------------------
-- What a node is worth to this run (route goal, Options)
--   skill : nodes that still give skill-ups (orange > yellow > green > grey)
--   gold  : what the material sells for (own scan, else Auctionator/TSM)
--   nodes : every node the same
--   auto  : skill-ups while any node here still levels you, then gold
-- Nodes you can't gather yet (skill too low, profession not learned) are
-- never part of a route.
---------------------------------------------------------------------------
local GOALS = { auto = true, skill = true, gold = true, nodes = true }
local GOAL_NAMES = { skill = "Skill-ups", gold = "Gold", nodes = "Nodes" }

local function Goal()
    local g = ns.db.routeGoal
    return GOALS[g] and g or "auto"
end

-- mine = your own skill (skill-ups go by it), effective = with gear/buff bonuses
-- (decides what you can gather at all)
local function SkillChance(mine, req, effective)
    if not req then return 0.5 end
    local d = mine - req
    if d < 0 then
        -- above your own skill: only with a bonus, and then it's orange
        if effective and effective >= req then return 1 end
        return nil -- can't gather
    end
    if d < 25 then return 1 end
    if d < 50 then return 0.75 end
    if d < 100 then return 0.25 end
    return 0
end

-- Weights per kind for the given points: weights[kindKey] = 0 (skip) or > 0
-- (0.2.9-b, a player on CurseForge: with the goal Skill-ups the route still went to Silverleaf and Peacebloom that
-- give no skill-ups any more) With the goal "skill" CHOSEN (Options) a kind that gives no skill-up (grey, or the
-- profession at its cap) counts 0: it is left out. "auto" keeps such nodes when they are right on the way (0.1), as
-- before; "gold" and "nodes" never asked. A kind whose requirement is not known (new Forever nodes) stays, as
-- before. When no kind is left by that, the weights are "gold"'s - the run goes on instead of ending; the goal
-- returned says so. plan (a plan run, PlanFarm.lua): what you can gather counts, grey or not - the chosen goal is
-- not asked.
local function KindWeights(points, plan)
    local skills, maxed, effective = {}, {}, {}
    for _, t in ipairs({ "herb", "ore" }) do
        local rank, maxRank, eff
        if ns.GetSkill then rank, maxRank, eff = ns.GetSkill(t) end
        skills[t] = rank
        effective[t] = eff or rank
        -- at the cap (until you train): nodes still pay, but give no skill-ups
        maxed[t] = rank and maxRank and maxRank > 0 and rank >= maxRank
    end
    -- no profession found at all: the client hides it, don't filter
    local filterProfs = skills.herb or skills.ore
    local kinds, list = {}, {}
    for _, p in ipairs(points) do
        local n = p.node
        local key = n.id or n.name
        p.kind = key
        if not kinds[key] then
            local k = { node = n }
            local mine = skills[n.type]
            if not mine then
                k.skill = not filterProfs and 0.5 or nil
            else
                -- 0 = requirement unknown (new Forever nodes): don't treat them as grey
                local req = ns.RequiredSkill and ns.RequiredSkill(n.id, n.name)
                if req == 0 then req = nil end
                k.skill = SkillChance(mine, req, effective[n.type])
                if k.skill and maxed[n.type] then k.skill = 0 end
            end
            if k.skill and n.item and ns.GetPrice then k.price = ns.GetPrice(n.item) end
            kinds[key] = k
            list[#list + 1] = k
        end
    end
    local goal = Goal()
    local strict = goal == "skill" and not plan
    if goal == "auto" then
        goal = "gold"
        for _, k in ipairs(list) do
            if k.skill and k.skill >= 0.25 then goal = "skill" break end
        end
    end
    local prices = {}
    for _, k in ipairs(list) do
        if k.skill and k.price and k.price > 0 then prices[#prices + 1] = k.price end
    end
    table.sort(prices)
    local median = prices[math.ceil(#prices / 2)]
    if strict then
        -- (0.2.9-b) nothing here gives a skill-up: by gold, the run does not end for it
        local any = false
        for _, k in ipairs(list) do
            if k.skill and k.skill > 0 then any = true break end
        end
        if not any then goal, strict = "gold", false end
    end
    local weights = {}
    for key, k in pairs(kinds) do
        local w
        if not k.skill then
            w = 0
        elseif goal == "skill" then
            if strict then
                w = k.skill -- (0.2.9-b) the goal chosen: grey is left out
            else
                w = math.max(k.skill, 0.1) -- grey: only when it is right on the way
            end
        elseif goal == "gold" then
            w = (k.price and median) and math.max(0.2, math.min(5, k.price / median)) or 1
        else
            w = 1
        end
        weights[key] = w
    end
    return weights, goal
end

-- Chance (0..1) that a spawn point has a node right now
local LEARN_WINDOW = 20 -- only the latest ~20 visits count: spawn points can change
local UP_FRESH = 180 -- seconds: seen up on the minimap this recently = it is there
local function Chance(n, now)
    if n.upAt and now - n.upAt < UP_FRESH then return 1 end
    local hits, misses = n.hits or 0, n.misses or 0
    if not TUNE.learn then hits, misses = 0, 0 end
    if hits + misses > LEARN_WINDOW then
        local f = LEARN_WINDOW / (hits + misses)
        hits, misses = hits * f, misses * f
    end
    local c = (hits + TUNE.priorHits) / (hits + misses + TUNE.priorVisits)
    if n.emptyAt then
        c = c * (1 - math.exp(-math.max(0, now - n.emptyAt) / TUNE.refill))
    end
    return c
end
ns.NodeChance = function(n) return Chance(n, time()) end

-- Can the route go there now? (minChance false: also unlikely points)
local function Available(p, run, now, minChance)
    if ns.IsOnCooldown(p.node) or run.visited[p.node] or run.checkingSet[p.node] then return false end
    if p.node.unreachUntil and p.node.unreachUntil > now then return false end
    local w = run.weights and run.weights[p.kind] or 1
    if w <= 0 then return false end
    local c = Chance(p.node, now)
    p.chance = c * w -- expected value of going there
    return not minChance or c >= TUNE.minChance
end

-- (0.2.5 a10) Open at all - Available's loose rule (minChance false: also unlikely points), as a pure question: it
-- writes nothing, not even p.chance (that stays the plan's). The same exclusions in the same order as Available,
-- with `checking` for the nodes being checked (Skip: from run.checking itself). Keep the two alike. (Available
-- keeps its own lines: it runs for every point of every plan.)
local function OpenAtAll(p, run, now, checking)
    if ns.IsOnCooldown(p.node) or run.visited[p.node] or checking[p.node] then return false end
    if p.node.unreachUntil and p.node.unreachUntil > now then return false end
    local w = run.weights and run.weights[p.kind] or 1
    return w > 0
end

-- Leave out points that cost more riding per expected node than the route
-- as a whole. A pass removes at most a quarter of the points, so one bad
-- estimate never empties the route.
local function Prune(path, sx, sy)
    if TUNE.prune <= 0 or #path < 4 then return path end
    for _ = 1, 3 do
        local length, expected, cx, cy = 0, 0, sx, sy
        for _, p in ipairs(path) do
            length = length + WDist(cx, cy, p.wx, p.wy)
            expected = expected + (p.chance or 1)
            cx, cy = p.wx, p.wy
        end
        if expected <= 0 then return path end
        local limit = TUNE.prune * length / expected
        local keep, removed, maxRemove = {}, 0, math.floor(#path / 4)
        local px, py = sx, sy
        for i, p in ipairs(path) do
            local nx = path[i + 1]
            local detour = WDist(px, py, p.wx, p.wy)
            if nx then detour = detour + PDist(p, nx) - WDist(px, py, nx.wx, nx.wy) end
            if removed < maxRemove and i > 1 and detour / math.max(p.chance or 1, 0.01) > limit then
                removed = removed + 1 -- skip it: the next point is reached from px, py
            else
                keep[#keep + 1] = p
                px, py = p.wx, p.wy
            end
        end
        if removed == 0 then return keep end
        path = keep
    end
    return path
end

-- Only the maxNodes points nearest to (px, py)
local function NearestPoints(points, px, py, maxNodes)
    if #points > maxNodes then
        -- Too many nodes: only plan through the nearest ones. Grow a circle
        -- until it holds enough of them, so we never sort thousands of nodes.
        for _, p in ipairs(points) do
            p.d = WDist(px, py, p.wx, p.wy)
        end
        local radius, near = 400, nil
        repeat
            near = {}
            for _, p in ipairs(points) do
                if p.d <= radius then near[#near + 1] = p end
            end
            radius = radius * 2
        until #near >= maxNodes or radius > 100000
        if #near == 0 then
            -- everything is very far away (another zone of a huge continent): take them all
            for _, p in ipairs(points) do near[#near + 1] = p end
        end
        table.sort(near, function(a, b) return a.d < b.d end)
        for i = #near, maxNodes + 1, -1 do
            near[i] = nil
        end
        points = near
    end
    return points
end

-- The path as you see it, after the target was kept or picked, points were
-- left out (Prune) and moved: untangled once more, the target stays first.
-- Without this the line could cross itself and zigzag (seen in Hillsbrad).
local function Untangle(path, px, py, budget)
    if #path < 3 then return end
    table.insert(path, 1, { wx = px, wy = py })
    TwoOptOpen(path, budget, 2)
    table.remove(path, 1)
end

-- Plans the best path from (px, py) through the given points
local function PlanPath(points, px, py, budget, maxNodes)
    points = NearestPoints(points, px, py, maxNodes or MAX_ROUTE_NODES)
    local path = NearestNeighbor(points, px, py)
    table.insert(path, 1, { wx = px, wy = py }) -- fixed start: the player
    TwoOptOpen(path, budget)
    table.remove(path, 1)
    path = Prune(path, px, py)

    local length, cx, cy = 0, px, py
    for _, p in ipairs(path) do
        length = length + WDist(cx, cy, p.wx, p.wy)
        cx, cy = p.wx, p.wy
    end
    return path, length
end

---------------------------------------------------------------------------
-- Loop (Options → Farm runs → Route type): one fixed round through all
-- spawn points you can gather, ridden in the same direction again and again,
-- like the routes in farming guides. Planned once; new spawn points go in
-- where they cost the least, so the order never jumps around. Points that
-- can't have a node right now (harvested, found empty, hard to reach) are
-- left out of the line until they can, but keep their place in the round.
---------------------------------------------------------------------------
local LOOP_BUDGET_MS = 300 -- planned once, so it may take a bit longer

local function LoopMode()
    return ns.db.routeMode == "loop"
end

-- 2-opt for a closed round (the last point leads back to the first)
local function TwoOptClosed(t, budget)
    local n = #t
    if n < 4 then return end
    local startTime = debugprofilestop()
    local improved = true
    while improved do
        improved = false
        for i = 1, n - 2 do
            local a, b = t[i], t[i + 1]
            -- for i = 1 the last edge (t[n] -> t[1]) touches a: leave it out
            for j = i + 2, (i == 1) and n - 1 or n do
                local c, e = t[j], t[j % n + 1]
                if PDist(a, c) + PDist(b, e) - PDist(a, b) - PDist(c, e) < -0.01 then
                    local l, r = i + 1, j
                    while l < r do
                        t[l], t[r] = t[r], t[l]
                        l, r = l + 1, r - 1
                    end
                    b = t[i + 1]
                    improved = true
                end
            end
            if debugprofilestop() - startTime > budget then return end
        end
    end
end

-- Points that belong into the loop: every one you can gather
local function LoopCandidates(points, weights)
    local list = {}
    for _, p in ipairs(points) do
        if (weights[p.kind] or 1) > 0 then list[#list + 1] = p end
    end
    return list
end

-- Length of a closed round through the given points
local function TourLength(tour)
    local length = 0
    for i, p in ipairs(tour) do
        local q = tour[i % #tour + 1]
        length = length + PDist(p, q)
    end
    return length
end

local LOOP_MIN_POINTS = 8
local LOOP_NEAR = 800 -- yards: a point of the round this close = you are still at the round
local GATHER_SECONDS = 5

-- The order in which points leave the round when it gets shorter: always the
-- one that costs the longest detour (lonely points first, dense parts stay).
-- Returns the nodes in that order and the round's length after each step.
local function TrimOrder(tour)
    local n = #tour
    local prev, nxt, sav, alive = {}, {}, {}, {}
    for i = 1, n do prev[i], nxt[i], alive[i] = (i - 2) % n + 1, i % n + 1, true end
    local function Saving(i)
        local a, b = tour[prev[i]], tour[nxt[i]]
        return PDist(a, tour[i]) + PDist(tour[i], b) - PDist(a, b)
    end
    for i = 1, n do sav[i] = Saving(i) end
    local length = TourLength(tour)
    local order, lengths = {}, { [0] = length }
    for k = 1, n - LOOP_MIN_POINTS do
        local bi, bs
        for i = 1, n do
            if alive[i] and (not bs or sav[i] > bs) then bi, bs = i, sav[i] end
        end
        alive[bi] = false
        local a, b = prev[bi], nxt[bi]
        nxt[a], prev[b] = b, a
        length = length - bs
        sav[a], sav[b] = Saving(a), Saving(b)
        order[k], lengths[k] = tour[bi].node, length
    end
    return order, lengths
end

-- The zone most points of a round are in (to remember its round size)
local function MainZone(tour)
    local count, best, bestN = {}, nil, 0
    for _, p in ipairs(tour) do
        count[p.mapID] = (count[p.mapID] or 0) + 1
        if count[p.mapID] > bestN then best, bestN = p.mapID, count[p.mapID] end
    end
    return best
end

local function IndexLoop(run, byNode)
    run.loopIndex = {}
    local tour = {}
    for i, node in ipairs(run.loop) do
        run.loopIndex[node] = i
        tour[i] = byNode[node]
    end
    run.loopLength = TourLength(tour)
end

-- Builds the round, or brings it up to date with the node list: points that
-- are gone drop out, new ones are put in where they cost the least detour.
local LoopSetSize -- below

local function UpdateLoop(run, points, px, py)
    local byNode = {}
    for _, p in ipairs(points) do byNode[p.node] = p end
    local kept = {}
    for _, node in ipairs(run.loop or {}) do
        if byNode[node] then kept[#kept + 1] = node end
    end
    local candidates = LoopCandidates(points, run.weights)
    if #kept < 2 or #kept < #(run.loop or {}) / 2 then
        -- new run, another continent, or most of it is gone: plan it fresh
        local tour = NearestNeighbor(NearestPoints(candidates, px, py, MAX_ROUTE_NODES), px, py)
        TwoOptClosed(tour, LOOP_BUDGET_MS)
        run.loop = {}
        for i, p in ipairs(tour) do run.loop[i] = p.node end
        run.loopPos, run.loopSteps = nil, 0
        -- for a shorter round later (LoopAdapt): the full round, which points
        -- leave first, and what you see while riding
        run.loopFull, run.loopFullSet, run.loopOut, run.loopPts = {}, {}, {}, {}
        for i, p in ipairs(tour) do
            run.loopFull[i], run.loopPts[i] = p.node, p
            run.loopFullSet[p.node] = true
        end
        if #tour > LOOP_MIN_POINTS then
            run.loopTrim, run.loopTrimLen = TrimOrder(tour)
        else
            run.loopTrim, run.loopTrimLen = nil, nil
        end
        run.loopN0, run.loopSize = #tour, #tour
        run.loopKey = (MainZone(tour) or 0) .. ":" .. tostring(run.filter)
        run.loopStats, run.lastPass, run.harvestAt, run.pending = { h1 = 0, n1 = 0, rev = {} }, {}, {}, {}
        -- this zone was busy a little while ago: start with the shorter round
        -- (said once per run: a fresh plan on the way doesn't repeat it)
        local saved = ns.db.loopShort
        local known = saved and saved[run.loopKey]
        if known and time() - known.at >= TUNE.loopRemember then
            saved[run.loopKey], known = nil, nil
        end
        if TUNE.loopAdapt and run.loopTrim and known then
            local m = math.max(LOOP_MIN_POINTS, math.floor(#tour * known.share + 0.5))
            if m < #tour and LoopSetSize(run, m) and not run.loopShortSaid then
                run.loopShortSaid = true
                ns.Print((L["Loop: this zone was busy a short while ago, the round starts shorter (%d of %d spawn points)."]):format(m, #tour))
            end
        end
        IndexLoop(run, byNode)
        return
    end
    local inLoop = {}
    for _, node in ipairs(kept) do inLoop[node] = true end
    local lastNode = run.loopPos and run.loop[run.loopPos]
    -- only points close to the round: a spot in a far zone of the continent
    -- would stretch the round across the map
    local maxCost = math.max(500, 3 * (run.loopLength or 0) / math.max(1, #run.loop))
    for _, p in ipairs(candidates) do
        if not inLoop[p.node] and #kept < MAX_ROUTE_NODES and not (run.loopOut and run.loopOut[p.node]) then
            local bestI, bestCost
            for i = 1, #kept do
                local a, b = byNode[kept[i]], byNode[kept[i % #kept + 1]]
                local cost = PDist(a, p) + PDist(p, b) - PDist(a, b)
                if not bestCost or cost < bestCost then bestI, bestCost = i, cost end
            end
            if bestCost <= maxCost then
                table.insert(kept, bestI + 1, p.node)
                inLoop[p.node] = true
                -- new spots stay in the round when it gets shorter: next to
                -- their neighbour in the full round
                if run.loopFull and not run.loopFullSet[p.node] then
                    local at = #run.loopFull
                    for i, node in ipairs(run.loopFull) do
                        if node == kept[bestI] then at = i break end
                    end
                    table.insert(run.loopFull, at + 1, p.node)
                    table.insert(run.loopPts, p)
                    run.loopFullSet[p.node] = true
                end
            end
        end
    end
    run.loop = kept
    IndexLoop(run, byNode)
    -- the point you reached last keeps its place in the round
    run.loopPos = lastNode and run.loopIndex[lastNode] or nil
end

-- Passes: every time you come close to a spawn point of the round (for
-- whatever reason: the route, a node on your minimap, a quest) it counts as
-- looked at: harvested within a short while = it was up. Later passes of the
-- same point show how fast points come back.
local PASS_YARDS = 40
local PASS_WAIT = 25
local function LoopPasses(run, px, py)
    if not run.loopPts then return end
    local now, st = time(), run.loopStats
    for _, p in ipairs(run.loopPts) do
        local node = p.node
        local started = run.pending[node]
        if started then
            local hit = (run.harvestAt[node] or 0) >= started - 2
            if hit or now - started >= PASS_WAIT then
                run.pending[node] = nil
                local last = run.lastPass[node]
                if not last then
                    st.n1 = st.n1 + 1
                    if hit then st.h1 = st.h1 + 1 end
                else
                    st.rev[#st.rev + 1] = { t = started - last, hit = hit }
                    if #st.rev > 400 then table.remove(st.rev, 1) end
                end
                run.lastPass[node] = now
            end
        elseif math.abs(p.wx - px) <= PASS_YARDS and math.abs(p.wy - py) <= PASS_YARDS
            and WDist(px, py, p.wx, p.wy) <= PASS_YARDS
            and (not run.lastPass[node] or now - run.lastPass[node] > 60)
            and not (run.skipUntil and run.skipUntil[node] and now < run.skipUntil[node]) then
            -- (0.2.5 a10: a spot you skipped says nothing until the skip is over - see SkipNode)
            run.pending[node] = now
        end
    end
end

-- Where many players farm, a gathered point is soon back to what it can be
-- (someone else takes the rest anyway): a shorter round through the dense
-- part, ridden more often, brings more - like the small loops in farming
-- guides. Where you farm alone, points need long to fill again: the whole
-- round. Measured, not guessed: the share of passes with a harvest, by time
-- since your last pass there, is fitted to
--   P(t) = A * (1 - e^(-t / fill))
-- Filled well within a round: shorter. Still filling after a whole round:
-- longer. One step at a time, so the next passes show whether it was right.
-- (0.2.8-perf3) whether there is anything to fit: the round's passes, enough of them - asked by the fit itself and
-- by /gcr perf on's stand-in for it, which counts a size reckoned only when the fit really runs
local function LoopAdaptDue(run)
    return TUNE.loopAdapt and run.loopTrim and #run.loopStats.rev >= TUNE.loopAdaptMin
end
local function LoopAdapt(run)
    if not LoopAdaptDue(run) then return end
    local st = run.loopStats
    -- the passes by time since the one before (log scale bins)
    local bins = {}
    for _, r in ipairs(st.rev) do
        local b = math.max(1, math.min(16, math.floor(math.log(math.max(r.t, 60) / 60) / math.log(1.5)) + 1))
        local bin = bins[b]
        if not bin then bin = { n = 0, h = 0, t = 0 } bins[b] = bin end
        bin.n, bin.t = bin.n + 1, bin.t + r.t
        if r.hit then bin.h = bin.h + 1 end
    end
    local bestA, bestK, bestLL
    for ia = 1, 20 do
        local A = ia / 20
        for ik = 0, 40 do
            local k = 1 / (60 * 360 ^ (ik / 40)) -- fills within 1 minute ... 6 hours
            local ll = 0
            for _, bin in pairs(bins) do
                local p = math.min(math.max(A * (1 - math.exp(-k * bin.t / bin.n)), 0.001), 0.999)
                ll = ll + bin.h * math.log(p) + (bin.n - bin.h) * math.log(1 - p)
            end
            if not bestLL or ll > bestLL then bestA, bestK, bestLL = A, k, ll end
        end
    end
    local speed = (run.rideTime or 0) > 30 and run.rideDist / run.rideTime or 11
    local n0 = run.loopN0
    local length = run.loopTrimLen[n0 - run.loopSize] or run.loopLength or 0
    local round = length / speed + run.loopSize * bestA * GATHER_SECONDS
    local fill = 1 / bestK
    local size = run.loopSize
    if fill < round * TUNE.loopFast then
        size = math.max(math.floor(n0 * TUNE.loopMinShare + 0.5), math.floor(run.loopSize / TUNE.loopStep + 0.5))
    elseif fill > round * TUNE.loopSlow then
        size = math.min(n0, math.floor(run.loopSize * TUNE.loopStep + 0.5))
    end
    size = math.max(LOOP_MIN_POINTS, size)
    ns.Debug(("loop: %d points, a pass finds a node %d%% of the time at most, refills in ~%d min, round %d min"):format(
        run.loopSize, bestA * 100, fill / 60, round / 60))
    if math.abs(size - run.loopSize) <= 0.1 * run.loopSize then
        -- still short: remembered a while longer
        if run.loopSize < n0 and ns.db.loopShort and ns.db.loopShort[run.loopKey] then
            ns.db.loopShort[run.loopKey].at = time()
        end
        return
    end
    local shorter = size < run.loopSize
    if not LoopSetSize(run, size) then return end
    ns.Print((shorter
        and L["Loop: spots come back fast here (many players?) - shorter round through the dense part: %d of %d spawn points."]
        or L["Loop: spots come back slowly here - the round takes in more again: %d of %d spawn points."]):format(size, n0))
    -- remembered for the zone and what you farm: the next run starts like this
    ns.db.loopShort = ns.db.loopShort or {}
    ns.db.loopShort[run.loopKey] = size < n0 and { share = size / n0, at = time() } or nil
    return true
end

-- The round with m points: the full round minus the first m points of the
-- trim order, ridden from the point nearest to you
LoopSetSize = function(run, m)
    local byNode = {}
    for _, p in ipairs(run.points) do byNode[p.node] = p end
    local removed = {}
    for k = 1, run.loopN0 - m do removed[run.loopTrim[k]] = true end
    run.loopOut = removed -- left out on purpose: not put back in on the way
    local tour = {}
    for _, node in ipairs(run.loopFull) do
        if not removed[node] and byNode[node] then tour[#tour + 1] = byNode[node] end
    end
    if #tour < LOOP_MIN_POINTS then return end
    TwoOptClosed(tour, LOOP_BUDGET_MS)
    run.loop = {}
    for i, p in ipairs(tour) do run.loop[i] = p.node end
    IndexLoop(run, byNode)
    run.loopSize = m
    run.loopPos, run.loopLeft, run.loopSteps = nil, nil, 0
    run.target, run.targetPoint = nil, nil
    return true
end

-- The path for a loop run: one full round ahead, starting after the point
-- you reached last (or the nearest one when you (re)join the round)
local function LoopPath(run, open, px, py)
    local loop, n = run.loop, #run.loop
    local openNode = {}
    for _, p in ipairs(open) do openNode[p.node] = p end
    local pos = run.loopPos
    if not pos then
        -- after a detour: the nearest point of the next part of the round
        -- (not one you already passed), else the nearest at all
        local from = run.loopLeft
        local best, bd, bestAhead, bdAhead
        for i, node in ipairs(loop) do
            local p = openNode[node]
            if p then
                local d = WDist(px, py, p.wx, p.wy)
                if not bd or d < bd then best, bd = i, d end
                local avoid = node == run.avoidFirst and time() < (run.avoidUntil or 0)
                if from and not avoid and (i - from) % n <= n / 3 and (not bdAhead or d < bdAhead) then
                    bestAhead, bdAhead = i, d
                end
            end
        end
        best = bestAhead or best
        run.loopLeft = nil
        if not best then return {}, 0 end
        pos = (best - 2) % n + 1 -- the point before it: it is next
        run.loopPos = pos
    end
    local path, length, cx, cy = {}, 0, px, py
    for k = 1, n do
        local p = openNode[loop[(pos + k - 1) % n + 1]]
        if p then
            path[#path + 1] = p
            length = length + WDist(cx, cy, p.wx, p.wy)
            cx, cy = p.wx, p.wy
        end
    end
    return path, length
end

-- Reached the target of a loop run: move on along the round. Once you are
-- all the way round, a new round starts (its points count as open again).
local function LoopReached(run, node)
    local i = run.loopIndex and run.loopIndex[node]
    if not i then return end
    local n = #run.loop
    if run.loopPos then
        run.loopSteps = (run.loopSteps or 0) + (i - run.loopPos) % n
    end
    run.loopPos = i
    if (run.loopSteps or 0) >= n then
        run.loopSteps = run.loopSteps - n
        wipe(run.visited)
        run.visited[node] = true
        local msg = (L["Round %d complete, starting round %d."]):format(run.round, run.round + 1)
        if time() - (run.roundSaidAt or 0) >= 120 then
            ns.Print(msg)
            run.roundSaidAt = time()
        else
            ns.Debug(msg)
        end
        run.round = run.round + 1
    end
end

local function CountZones(points)
    local zones, count = {}, 0
    for _, p in ipairs(points) do
        if not zones[p.mapID] then
            zones[p.mapID] = true
            count = count + 1
        end
    end
    return count
end

---------------------------------------------------------------------------
-- Route line (dots on world map and minimap)
---------------------------------------------------------------------------
local freeDots, usedDots = {}, {}

-- On the minimap the line lies right above the map, below every pin (the
-- pins sit one level higher, Pins.lua)
local function BelowPins(dot)
    local parent = dot.mini and dot:GetParent()
    local level = parent and parent.GetFrameLevel and parent:GetFrameLevel()
    if level then dot:SetFrameLevel(level + 1) end
end

local function GetDot(size, rgb, mini)
    local dot = table.remove(freeDots)
    if not dot then
        dot = CreateFrame("Frame", nil, UIParent)
        dot:EnableMouse(false)
        dot.tex = dot:CreateTexture(nil, "ARTWORK")
        dot.tex:SetAllPoints()
        dot.tex:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask")
        dot:HookScript("OnShow", BelowPins)
    end
    dot.mini = mini
    dot.tex:SetVertexColor(rgb[1], rgb[2], rgb[3], 0.9)
    dot:SetSize(size, size)
    usedDots[#usedDots + 1] = dot
    return dot
end

-- Route line on the minimap (Options, its own switch since 0.1.17) and on
-- the world map. Up to 0.1.16 one switch hid both: see MigrateLineSwitch.
-- How much of the route the line shows (Options): the whole route, the next
-- 10 points, or nothing. Not chosen: the next 10 points. (Up to 0.2.5 a loop
-- showed its whole round when not chosen; since 0.2.6 - Sven's order for m4,
-- his live test of m3: the whole round on the open world map is the most work
-- of the line - loops too show the next 10 points. A choice saved stays.)
local LINE_NEXT = 10
local LINE_LENGTHS = { all = true, next10 = true, off = true }
local function LineLength()
    local v = ns.db.routeLineLength
    if LINE_LENGTHS[v] then return v end
    return "next10"
end
ns.RouteLineLength = LineLength

local function WorldLineShown() return not ns.db.routeLineHidden end
-- (0.2.2 W5) the line's world map dots only while the world map is open: the game's
-- map takes a pin for every dot added, also while it is closed (diagnosis of
-- 22.11.2026, part A 1.5); opened, the line is drawn (the hooks at the end)
local function WorldMapOpen() return not (WorldMapFrame and WorldMapFrame.IsShown) or WorldMapFrame:IsShown() and true or false end
local function MiniLineShown() return not ns.db.routeLineMiniHidden end

-- The minimap line stops a little before each pin, so no node is ever
-- covered: gap = half the pin plus a few pixels, in yards at the zoom now
--   (0.2.3 lauf-last B1) Asked 10 times a second while you ride (the head):
--   the pins near you go into one list kept for it, its entries used again,
--   and the test is one function - no tables, no function made per call.
--   What it says is the same as before. The list holds until the next call:
--   each caller uses the test right away (DrawHead, DrawLine).
local MINI_GAP_PX = 3
local near, nearN = {}, 0 -- { wx, wy, r * r } of the pins near you, the first nearN in use
local nearX, nearY, nearReach2, nearYPP
local function NoteSpot(wx, wy, size)
    local dx, dy = wx - nearX, wy - nearY
    if dx * dx + dy * dy <= nearReach2 then
        local r = (size / 2 + MINI_GAP_PX) * nearYPP
        nearN = nearN + 1
        local s = near[nearN]
        if not s then
            s = {}
            near[nearN] = s
        end
        s[1], s[2], s[3] = wx, wy, r * r
    end
end
local function MiniClear(x, y)
    for i = 1, nearN do
        local s = near[i]
        local dx, dy = x - s[1], y - s[2]
        if dx * dx + dy * dy < s[3] then return false end
    end
    return true
end
local function MiniGapTest(px, py)
    local ypp = ns.MinimapYardsPerPixel and ns.MinimapYardsPerPixel()
    if not (ypp and ns.MinimapPinSpots) then return nil end
    local reach = MINI_YARDS + 50
    nearX, nearY, nearReach2, nearYPP, nearN = px, py, reach * reach, ypp, 0
    if ns.EachMinimapPinSpot then
        ns.EachMinimapPinSpot(NoteSpot)
    else
        for _, s in ipairs(ns.MinimapPinSpots()) do NoteSpot(s.wx, s.wy, s.px) end
    end
    return MiniClear
end

local ClearHead, ClearStraight -- below
-- (0.2.6-karte2, V2; Sven's live test of m3 in The Barrens: a loop run, the world map open, the picture stood about
-- every second) A loop run's whole round on the open world map: each node reached drew all of the line anew - every dot
-- off the library in one call and on again (up to 1,200). The round does not change while you ride it: its dots sit at
-- fixed places along it, from the loop's first point on (not from the next node), and stay on the map; the part no
-- longer ahead - reached - has its dots' textures hidden (no call to the library), the rest stays where it is.
-- (0.2.6-karte3, Codex' M1 of m4) Only for a path the round can show (ns.RouteRound.Fits): each point of the path in
-- the round and the next one its next point there. A path that leaves the round - the whole round's stand-ins while
-- the shorter round is harvested, a target skipped or on cooldown in the middle - is drawn as any path (DrawLine),
-- as up to m3: the line is always the planned path. Drawn anew, off in one call and on again, only for another round (a new or shortened loop, a node
-- moved), another look of the line (style, colour, size), another world; off with the map's closing, as all of the line.
-- (Route.lua's main chunk is at Lua's 200 locals: the round's state and its two functions in one table of the namespace)
ns.RouteRound = { sig = nil, dots = {}, miniOld = {}, worldOld = {} }
-- (0.2.6-karte3, Sven's measurement on m4 in Winterspring: a loop of 575 nodes, the world map open, "Whole route" -
-- 1,605 world map pins, ~1,030 of them the line's, 256 of 8,347 frames over 33 ms, Route longest 41.6 ms)
--   (a) LINE_PX: the line's world map dots at least this many dot widths apart on the screen; HEAD_PX: the head's world
--       map dots set anew only after this many screen pixels moved; ZOOM: the zoom changed by more than this factor -
--       the line drawn anew. Yards a screen pixel: the map's size over its canvas at its scale (nil without them: as
--       before, the spacing in yards alone)
--   (b) BUDGET: the line's world map dots put on the map in portions of at most this many ms a frame (as A1)
ns.RouteRound.LINE_PX, ns.RouteRound.HEAD_PX, ns.RouteRound.ZOOM, ns.RouteRound.BUDGET = 4, 2, 1.3, 2
-- ((0.2.6-karte3, Codex' M3 of m4c) RESERVE: of the 2 ms a frame at most BUDGET - RESERVE planned - a dearer call than
-- the dearest so far, or one the library makes longer, still stays under 2 ms)
ns.RouteRound.RESERVE = 0.5
-- ((Codex' check of the fix 3e7b137) FREE: a further dot in the same frame only while this much of the BUDGET is still
-- free - a dear call seen before and coming again (blocks of 0.8 ms after many cheap ones) stays inside the 2 ms; the
-- guess alone, halved at every frame, let 66 cheap dots and a dear one into a frame: 2.12 ms)
ns.RouteRound.FREE = 0.8
function ns.RouteRound.YardsPerPixel()
    local f = WorldMapFrame
    if not (f and f.GetCanvasScale and f.GetCanvas and f.GetMapID) then return nil end
    local okS, scale = pcall(f.GetCanvasScale, f)
    local okC, canvas = pcall(f.GetCanvas, f)
    local id = f:GetMapID()
    if not (okS and okC and type(scale) == "number" and scale > 0 and canvas and canvas.GetWidth and id) then return nil end
    local w = canvas:GetWidth()
    local yards = HBD and HBD.GetZoneSize and HBD:GetZoneSize(id)
    if not (yards and yards > 0) and C_Map and C_Map.GetMapWorldSize then yards = C_Map.GetMapWorldSize(id) end
    if not (type(w) == "number" and w > 0 and type(yards) == "number" and yards > 0) then return nil end
    return yards / (w * scale)
end
-- (a) the world map spacing of the line: as before, and at least LINE_PX dot widths on the screen
function ns.RouteRound.Spacing(style, length, ypp)
    local s = math.max(style.far, length / MAX_DOTS)
    if ypp then s = math.max(s, ns.RouteRound.LINE_PX * style.map * ypp) end
    return s
end
-- (b) the queue of the line's world map dots: x, y and the round's part (false: a dot of the path drawer) in a row;
-- put on the map from the first, at most BUDGET ms a frame, in the drawing's frame and then by a frame of its own
ns.RouteRound.q, ns.RouteRound.qi, ns.RouteRound.ahead = {}, 1, {}
function ns.RouteRound.Queue(x, y, seg)
    local q = ns.RouteRound.q
    if not q[1] then ns.RouteRound.costMax = 0 end -- ((M3) a new drawing: its calls' costs anew)
    q[#q + 1], q[#q + 2], q[#q + 3] = x, y, seg or false
end
function ns.RouteRound.QueueOff()
    local RR = ns.RouteRound
    wipe(RR.q)
    RR.qi = 1
    -- ((0.2.8-linie10) not while the minimap's job waits; (0.2.9-l1) nor the world map's job or its old dots)
    if RR.driver and not RR.mini and not RR.wjob and not RR.worldOld[1] then RR.driver:Hide() end
end
-- ((0.2.9-l1) work waits: dots queued, the minimap's job, the world map's job, its old dots - the overlay's step calls
-- Work at its end while it does)
function ns.RouteRound.Busy()
    local RR = ns.RouteRound
    return (RR.qi <= #RR.q and RR.qArgs ~= nil) or RR.mini ~= nil or RR.wjob ~= nil or RR.worldOld[1] ~= nil
end
-- ((0.2.8-linie10) the frame's account begun - one rule for the dots, the minimap's job, a drawing of the line and the
-- overlay (O.Account): a new frame, the account from 0, the guess of a call halved)
function ns.RouteRound.Begin()
    local RR = ns.RouteRound
    local frame = GetTime()
    if RR.workFrame ~= frame then
        RR.workFrame, RR.workSpent, RR.workBegun = frame, 0, false
        RR.costMax = (RR.costMax or 0) / 2
    end
    return RR
end
function ns.RouteRound.Work()
    local RR = ns.RouteRound
    local q, a = RR.q, RR.qArgs
    -- (the budget is the frame's: called again in the same frame - by the drawing and the driver - it goes on from what
    -- was spent; the first dot of a frame always comes)
    -- ((Codex' release check of m7, M3) whether a dot of this frame was begun is held per frame: the first waiting dot
    -- of a frame comes whatever the guess - after one dear call (over the 1.5 ms planned) no dot of a new frame came
    -- and the drawing stood, its driver shown. The guess of the next call halves with each new frame, so one dear call
    -- does not leave the rest of the job at a dot a frame; a dearer one raises it again at once)
    RR.Begin()
    -- ((Codex' M3 of m4c) the next call guessed as the dearest of this drawing so far, also when called again in the
    -- frame; at most BUDGET - RESERVE planned)
    local t0, limit = debugprofilestop(), RR.BUDGET - RR.RESERVE
    -- ((0.2.9-l1) a dot queued first; none waiting, a unit of the world map's job queues the next ones)
    while (a and RR.qi <= #q) or RR.wjob do
        local now = debugprofilestop()
        if RR.workBegun and (RR.workSpent + (now - t0) + (RR.costMax or 0) > limit
            or RR.BUDGET - (RR.workSpent + (now - t0)) < RR.FREE) then break end
        RR.workBegun = true
        if a and RR.qi <= #q then
            local i = RR.qi
            RR.qi = i + 3
            local dot = GetDot(a.size, a.rgb)
            local seg = q[i + 2]
            if seg then
                usedDots[#usedDots] = nil -- (the round's own, not the drawing's of a moment)
                dot.seg, dot.on = seg, RR.ahead[seg] == true
                dot.tex:SetShown(dot.on)
                RR.dots[#RR.dots + 1] = dot
            end
            HBDPins:AddWorldMapIconWorld(LINE_REF, dot, a.instance, q[i], q[i + 1], a.flag)
        else
            RR.WorldUnit()
            a = RR.qArgs
        end
        local cost = debugprofilestop() - now
        if cost > (RR.costMax or 0) then RR.costMax = cost end
    end
    -- ((0.2.8-linie10) then the minimap's line, in the same account)
    if RR.mini then RR.MiniWork(t0, limit) end
    -- ((0.2.9-l1) the world map's dots of before, once the new ones stand (none come: at once)
    if RR.worldOld[1] and not RR.wjob and RR.qi > #q then RR.WorldOldWork(t0, limit) end
    RR.workSpent = RR.workSpent + (debugprofilestop() - t0)
    if RR.qi > #q and not RR.wjob then RR.QueueOff() end
    if RR.qi <= #q or RR.mini or RR.wjob or RR.worldOld[1] then RR.DriverOn() end
end
-- ((0.2.9-l1, the rest of Codex' M1 of linie9 - as in 0.2.7, a style of dots reckoned the world map's dots of the whole
-- path in the call: 800 places, up to 5.5 ms in the model's frame) The world map's dots of the line in portions, one
-- unit a call (Work, in the frames' account). The job (DrawLine):
--   "len"  the length of the path, 50 places a unit - the dots' spacing, as before;
--   "walk" the dots at that spacing along the path, 50 places a unit, into the queue (Work puts them on the map) - the
--          same places as before.
function ns.RouteRound.WorldUnit()
    local RR = ns.RouteRound
    local j = RR.wjob
    if j.round then return RR.RoundUnit(j) end
    local path = j.path
    local n = #path
    local last = math.min(n, j.i + 49)
    if j.phase == "len" then
        local cx, cy, len = j.cx, j.cy, j.len
        for i = j.i, last do
            local p = path[i]
            local bx, by = p.wx, p.wy
            len = len + WDist(cx, cy, bx, by)
            cx, cy = bx, by
        end
        j.cx, j.cy, j.len, j.i = cx, cy, len, last + 1
        if last >= n then
            j.phase, j.i, j.along = "walk", 2, 0
            j.spacing = RR.Spacing(j.style, len, j.ypp)
            j.nextAt = j.spacing
            j.cx, j.cy = path[1].wx, path[1].wy
        end
        return
    end
    -- ((0.2.6-karte3, Codex' M2 of m4c) fill: a part between two nodes whose every sample fell within 6 yd of them gets
    -- one dot in its middle - thinned on the world map, nodes about one spacing apart left whole connections bare)
    local along, nextAt, spacing, cx, cy, fill = j.along, j.nextAt, j.spacing, j.cx, j.cy, j.fill
    for i = j.i, last do
        local p = path[i]
        local bx, by = p.wx, p.wy
        local seg = WDist(cx, cy, bx, by)
        local placed = false
        while nextAt < along + seg do
            local d = nextAt - along
            local t = seg > 0 and d / seg or 0
            -- keep the node pins themselves clear
            if d > 6 and seg - d > 6 then
                RR.Queue(cx + (bx - cx) * t, cy + (by - cy) * t)
                placed = true
            end
            nextAt = nextAt + spacing
        end
        if fill and not placed and seg > 12 then RR.Queue((cx + bx) / 2, (cy + by) / 2) end
        along = along + seg
        cx, cy = bx, by
    end
    j.along, j.nextAt, j.cx, j.cy, j.i = along, nextAt, cx, cy, last + 1
    if last >= n then RR.wjob = nil end
end
-- ((0.2.9-l1) a loop run's whole round (RouteRound.Draw), one unit a call:
--   "sig"  its signature, 50 places a unit - the same as before: unchanged, nothing to draw (the job ends); changed, the
--          round's dots so far stay until the new ones stand (RouteRound.worldOld);
--   "len"  its length, 50 of its parts a unit;
--   "walk" its dots along it, 50 parts a unit, into the queue with their part (shown as the part ahead says) - the same
--          places as before.
function ns.RouteRound.RoundUnit(j)
    local RR = ns.RouteRound
    local pts, n = j.pts, j.n
    local last = math.min(n, j.i + 49)
    if j.phase == "sig" then
        local parts = j.parts
        for i = j.i, last do
            local p = pts[i]
            parts[#parts + 1] = p and (("%.1f,%.1f"):format(p.wx, p.wy)) or "-"
        end
        j.i = last + 1
        if last < n then return end
        local sig = table.concat(parts, "|")
        if RR.sig == sig then
            RR.wjob = nil
            return
        end
        if RR.dots[1] or RR.qi <= #RR.q then
            local old = RR.worldOld
            for _, dot in ipairs(RR.dots) do old[#old + 1] = dot end
            wipe(RR.dots)
            RR.QueueOff()
        end
        RR.sig = sig
        RR.qArgs = { size = j.style.map, rgb = j.rgb, instance = j.instance, flag = j.flag }
        j.phase, j.i, j.len = "len", 1, 0
        return
    elseif j.phase == "len" then
        local len = j.len
        for i = j.i, last do
            local a, b = pts[i], pts[i % n + 1]
            if a and b then len = len + WDist(a.wx, a.wy, b.wx, b.wy) end
        end
        j.len, j.i = len, last + 1
        if last >= n then
            j.phase, j.i, j.along = "walk", 1, 0
            j.spacing = RR.Spacing(j.style, len, j.ypp)
            j.nextAt = j.spacing
        end
        return
    end
    local along, nextAt, spacing = j.along, j.nextAt, j.spacing
    for i = j.i, last do
        local a, b = pts[i], pts[i % n + 1]
        if a and b then
            local ax, ay, bx, by = a.wx, a.wy, b.wx, b.wy
            local seg = WDist(ax, ay, bx, by)
            local placed = false
            while nextAt < along + seg do
                local d = nextAt - along
                -- keep the node pins themselves clear
                if d > 6 and seg - d > 6 then
                    local t = seg > 0 and d / seg or 0
                    RR.Queue(ax + (bx - ax) * t, ay + (by - ay) * t, i)
                    placed = true
                end
                nextAt = nextAt + spacing
            end
            -- ((Codex' M2 of m4c) thinned, every sample of this part fell within 6 yd of its nodes: one dot in its
            -- middle, so no connection between two nodes goes without one)
            if not placed and seg > 12 then RR.Queue((ax + bx) / 2, (ay + by) / 2, i) end
            along = along + seg
        end
    end
    j.along, j.nextAt, j.i = along, nextAt, last + 1
    if last >= n then RR.wjob = nil end
end
-- ((0.2.9-l1) the world map's dots of the line before (ClearLine, Draw kept them: RouteRound.worldOld) off the map once
-- the new ones stand: first all of them out of sight, 200 a unit (RouteRound.oldHid of them so far) - no frame with both
-- drawings for longer than that; then off the map, one a unit (the library goes through every pin on the map for each)
function ns.RouteRound.WorldOldWork(t0, limit)
    local RR = ns.RouteRound
    local old = RR.worldOld
    while old[1] do
        local now = debugprofilestop()
        if RR.workBegun and (RR.workSpent + (now - t0) + (RR.costMax or 0) > limit
            or RR.BUDGET - (RR.workSpent + (now - t0)) < RR.FREE) then return end
        RR.workBegun = true
        local hid = RR.oldHid or 0
        if hid < #old then
            local last = math.min(#old, hid + 200)
            for i = hid + 1, last do old[i]:Hide() end
            RR.oldHid = last
        else
            local dot = old[#old]
            old[#old] = nil
            RR.oldHid = #old
            HBDPins:RemoveWorldMapIcon(LINE_REF, dot)
            dot:Hide()
            dot.tex:Show()
            dot.seg, dot.on = nil, nil
            freeDots[#freeDots + 1] = dot
        end
        local cost = debugprofilestop() - now
        if cost > (RR.costMax or 0) then RR.costMax = cost end
    end
end
-- ((0.2.9-l1) the old dots back into the pool at once - a RemoveAllWorldMapIcons of the line took them off the map)
function ns.RouteRound.WorldOldOff()
    local old = ns.RouteRound.worldOld
    ns.RouteRound.oldHid = 0
    for i = #old, 1, -1 do
        local dot = old[i]
        old[i] = nil
        dot:Hide()
        dot.tex:Show()
        dot.seg, dot.on = nil, nil
        freeDots[#freeDots + 1] = dot
    end
end
function ns.RouteRound.DriverOn()
    local RR = ns.RouteRound
    if not RR.driver then
        RR.driver = CreateFrame("Frame")
        -- ((0.2.8-linie8) while the overlay's step runs on the open world map, the dots wait for it: it calls Work at its
        -- end, after the head, the check of the pins and the line - one order a frame from one account)
        RR.driver:SetScript("OnUpdate", Wrap("Route", function()
            local O = ns.RouteOverlay
            if O and O.DrivesRound and O.DrivesRound() then return end
            ns.RouteRound.Work()
        end))
    end
    RR.driver:Show()
end
-- (0.2.6-karte3) the path the round can show: every point of it in the round, each next one its next point there
function ns.RouteRound.Fits(run, path)
    local idx, n = run.loopIndex, #run.loop
    if not idx or not idx[path[1].node] then return false end
    for k = 1, #path - 1 do
        local i, j = idx[path[k].node], idx[path[k + 1].node]
        if not j or j ~= i % n + 1 then return false end
    end
    return true
end
-- the round's dots back into the pool (they are off the world map: the caller took them off)
function ns.RouteRound.Off()
    local round = ns.RouteRound
    for _, dot in ipairs(round.dots) do
        dot:Hide()
        dot.tex:Show()
        dot.seg, dot.on = nil, nil
        freeDots[#freeDots + 1] = dot
    end
    wipe(round.dots)
    round.sig = nil
end
-- (0.2.4 S1) keepWays: the dots of a way along your paths stay (the line is drawn again right away;
-- whoever draws it decides about them). (0.2.6-karte2, V2) keepRound: the round's dots on the world map stay
-- ((0.2.8-linie10) part: "world" the world map's dots only, "mini" the minimap's only (DrawLine); drawn anew (keepWays),
-- the minimap's dots of the line stay on it until the new ones stand (ns.RouteRound.miniOld, MiniWork)
local function ClearLine(keepWays, keepRound, part)
    if not HBDPins then return end
    -- (0.2.8) the overlay line's groups (RouteOverlay.lua) with it: all of them when nothing is kept
    if not keepWays and ns.RouteOverlay then ns.RouteOverlay.ClearAll() end
    local round = ns.RouteRound
    local old -- ((0.2.9-l1) the world map's dots kept until the new ones stand: RouteRound.worldOld)
    if part ~= "mini" then
        -- ((0.2.8-linie9, Codex' check of linie8) the line drawn anew (keepWays): the overlay's head line stays until
        -- DrawHead below hands the new one - its step replaces it, the old one shown until then (no frame without a head);
        -- where no head comes, DrawHead clears it (ClearHead), and DrawLine's ClearAll goes first where the world map has
        -- no line. ((0.2.8-linie10) the world map's part only: the head's minimap dots stay)
        if keepWays then ClearStraight(true, part == "world") else ClearHead() end
        -- (0.2.6-karte3) the round kept - but the path's own drawer had its dots on the world map (Next 10 before, the
        -- stand-ins of the whole round, a target skipped): all off first, the round drawn anew
        if not keepRound or round.plain then
            round.wjob = nil
            if keepWays then
                -- ((0.2.9-l1) drawn anew (the map opened, closed, its zoom, the look): the world map's dots stay on it
                -- until the new ones stand, then off in portions (RouteRound.worldOld, WorldOldWork) - up to 0.2.8 all
                -- of them in the call (with 800 places 2.2 ms in the model's frame at the map's closing)
                old = round.worldOld
                for _, dot in ipairs(round.dots) do old[#old + 1] = dot end
                wipe(round.dots)
                round.sig = nil
            else
                HBDPins:RemoveAllWorldMapIcons(LINE_REF)
                round.WorldOldOff()
                if round.dots[1] or round.sig then round.Off() end
            end
            round.QueueOff() -- ((b) the dots not yet on the map go with the others)
            round.plain = nil
        end
    end
    local k = 0
    for _, dot in ipairs(usedDots) do
        if dot.mini then
            if part == "world" or not keepWays then -- (nothing kept: MiniOff below)
                k = k + 1
                usedDots[k] = dot
            else
                round.miniOld[#round.miniOld + 1] = dot
            end
        elseif part == "mini" then
            k = k + 1
            usedDots[k] = dot
        elseif old then
            old[#old + 1] = dot
        else
            dot:Hide()
            freeDots[#freeDots + 1] = dot
        end
    end
    if old and old[1] then round.DriverOn() end
    for i = #usedDots, k + 1, -1 do usedDots[i] = nil end
    if not keepWays then round.MiniOff() end
end

-- Length of the part of segment a-b that lies within r of the point o
local function LengthInside(ax, ay, bx, by, ox, oy, r)
    local dx, dy = bx - ax, by - ay
    local len2 = dx * dx + dy * dy
    if len2 == 0 then return 0 end
    local fx, fy = ax - ox, ay - oy
    local b = 2 * (fx * dx + fy * dy)
    local c = fx * fx + fy * fy - r * r
    local disc = b * b - 4 * len2 * c
    if disc <= 0 then return 0 end
    local sq = math.sqrt(disc)
    local t1 = math.max(0, (-b - sq) / (2 * len2))
    local t2 = math.min(1, (-b + sq) / (2 * len2))
    if t2 <= t1 then return 0 end
    return (t2 - t1) * math.sqrt(len2)
end

-- ((0.2.8-linie10, Codex' M1 of linie9) The minimap's line in portions, in the frames' account (called by Work, after the
-- world map's dots; its rule: a unit only while there is room - the first of a frame always). The job (DrawLine):
--   "len"  the length of the path within MINI_YARDS of you, 50 places a unit - the dots' spacing, as up to linie9;
--   "walk" the dots at that spacing along the whole path, as up to linie9 (the same places), one dot a unit; a part of
--          the path out of the minimap's reach only counted on (50 a unit) - up to linie9 every place along it was
--          looked at;
--   "old"  the dots of the line before (ClearLine kept them, RouteRound.miniOld) off the minimap, one a unit - no frame
--          without the minimap's line while it is drawn anew.
function ns.RouteRound.MiniWork(t0, limit)
    local RR = ns.RouteRound
    local j = RR.mini
    local path, px, py = j.path, j.px, j.py
    local mini2 = MINI_YARDS * MINI_YARDS
    while RR.mini == j do
        local now = debugprofilestop()
        if RR.workBegun and (RR.workSpent + (now - t0) + (RR.costMax or 0) > limit
            or RR.BUDGET - (RR.workSpent + (now - t0)) < RR.FREE) then return end
        RR.workBegun = true
        if j.phase == "len" then
            local n = #path
            local last = math.min(n, j.i + 49)
            local cx, cy, len = j.cx, j.cy, j.len
            for i = j.i, last do
                local p = path[i]
                local bx, by = p.wx, p.wy
                len = len + LengthInside(cx, cy, bx, by, px, py, MINI_YARDS)
                cx, cy = bx, by
            end
            j.cx, j.cy, j.len, j.i = cx, cy, len, last + 1
            if last >= n then
                j.phase, j.i, j.along = "walk", 2, 0
                j.spacing = math.max(j.near, len / MINI_DOTS)
                j.nextAt = j.spacing
                j.cx, j.cy = path[1].wx, path[1].wy
            end
        elseif j.phase == "walk" then
            local added = false
            for _ = 1, 50 do
                local i = j.i
                if i > #path then
                    j.phase = "old"
                    break
                end
                local p = path[i]
                local bx, by = p.wx, p.wy
                local cx, cy = j.cx, j.cy
                local seg = WDist(cx, cy, bx, by)
                local stop = j.along + seg
                -- (out of the minimap's reach: no dot of it there - the places along it only counted on)
                if j.nextAt < stop and LengthInside(cx, cy, bx, by, px, py, MINI_YARDS) == 0 then
                    j.nextAt = j.nextAt + math.ceil((stop - j.nextAt) / j.spacing) * j.spacing
                end
                while j.nextAt < stop do
                    local d = j.nextAt - j.along
                    j.nextAt = j.nextAt + j.spacing
                    -- keep the node pins themselves clear
                    if d > 6 and seg - d > 6 then
                        local t = seg > 0 and d / seg or 0
                        local x, y = cx + (bx - cx) * t, cy + (by - cy) * t
                        local ox, oy = x - px, y - py
                        if ox * ox + oy * oy <= mini2 then
                            local ok, g = true, j.gap
                            if g then
                                for k = 1, #g, 3 do
                                    local dx, dy = x - g[k], y - g[k + 1]
                                    if dx * dx + dy * dy < g[k + 2] then
                                        ok = false
                                        break
                                    end
                                end
                            end
                            if ok then
                                HBDPins:AddMinimapIconWorld(LINE_REF, GetDot(j.size, j.rgb, true), j.instance, x, y, false)
                                added = true
                                break
                            end
                        end
                    end
                end
                if added and j.nextAt < stop then break end -- (this part of the path goes on in the next unit)
                j.along, j.cx, j.cy, j.i = stop, bx, by, i + 1
                if added then break end
            end
        else
            local old = RR.miniOld
            local dot = old[#old]
            if not dot then
                RR.mini = nil
                return
            end
            old[#old] = nil
            HBDPins:RemoveMinimapIcon(LINE_REF, dot)
            dot:Hide()
            freeDots[#freeDots + 1] = dot
        end
        local cost = debugprofilestop() - now
        if cost > (RR.costMax or 0) then RR.costMax = cost end
    end
end
-- ((0.2.8-linie10) the minimap's line off at once (no line any more, the route ended): its dots, the old ones, the job)
function ns.RouteRound.MiniOff()
    local RR = ns.RouteRound
    if not HBDPins then return end
    HBDPins:RemoveAllMinimapIcons(LINE_REF)
    for _, dot in ipairs(RR.miniOld) do
        dot:Hide()
        freeDots[#freeDots + 1] = dot
    end
    wipe(RR.miniOld)
    local k = 0
    for _, dot in ipairs(usedDots) do
        if dot.mini then
            dot:Hide()
            freeDots[#freeDots + 1] = dot
        else
            k = k + 1
            usedDots[k] = dot
        end
    end
    for i = #usedDots, k + 1, -1 do usedDots[i] = nil end
    RR.mini = nil
end

-- The part from you to the next node: drawn on its own and kept up to date
-- while you move (HEAD_TICK), the rest only when the route is planned
local headWorld, headMini = {}, {}
local function MakeDot(mini)
    local dot = CreateFrame("Frame", nil, UIParent)
    dot:EnableMouse(false)
    dot.tex = dot:CreateTexture(nil, "ARTWORK")
    dot.tex:SetAllPoints()
    dot.tex:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask")
    dot.mini = mini
    if mini then dot:HookScript("OnShow", BelowPins) end
    return dot
end
local headShown = 0
local headOnMap = false -- (0.2.2 W5) head dots are on the world map now

---------------------------------------------------------------------------
-- (0.2.4 S1) The head along the ways you rode. Ways.lua finds the way and
-- says when one is shown (ns.WaysRead); here its dots are drawn.
--   Dots of their own (never the straight head's), HEAD_MAX_DOTS on each
--   map at the most - as many as the straight head has: all of them can be
--   hidden in one frame. They sit at fixed places along the way: as you
--   ride, the ones behind you are hidden and nothing is moved. They are
--   placed anew - from you outwards, a few per step of Ways.lua's work -
--   when a new way is shown, at its next bend, after 50 yd, and when the
--   line's look, the minimap zoom or the world map change.
--   32 segments ahead of you on the minimap, 48 on the world map; where
--   the line ends before the node, the rest follows as you ride. No
--   straight bit is made up to close the gap.
--   Taking a way back: every dot's texture is hidden at once, in the same
--   frame. (HereBeDragons shows a pin's frame again by itself - on the
--   minimap at every move, on the world map whenever it opens. A hidden
--   texture stays hidden.) Taking the hidden dots off the maps follows in
--   small steps.
---------------------------------------------------------------------------
local WAYS_REF = ADDON_NAME .. "RouteWays"
local WAYS_REDRAW = 50             -- yards along the way before its dots are placed anew
local WAYS_MINI, WAYS_MAP = 32, 48 -- segments ahead of you that are drawn
local waysWorld, waysMini = {}, {}
-- top: the dots that may be shown (1..top); n: the dots of the drawing that is done; first: the first of
-- them not behind you; reg: the minimap dots HereBeDragons knows (1..reg); worldReg: it knows world map
-- dots; job: dots are being placed (i: so far, arc: the next one's place, s: the segment it lies on);
-- pub: the way they belong to
local wh = { top = 0, n = 0, first = 1, reg = 0, worldReg = false, job = false, i = 0, arc = 0, s = 1, pub = -1, seg = 0, at = 0,
    spacing = 0, near = 0, endArc = 0, miniArc = 0, world = false, mini = false, instance = 0 }

-- every dot hidden, now (Ways.lua calls this when it takes a way back)
local function WaysHideRaw()
    if ns.RouteOverlay then ns.RouteOverlay.Clear("ways") end
    for i = 1, wh.top do
        waysWorld[i].tex:Hide()
        waysMini[i].tex:Hide()
    end
    wh.top, wh.n, wh.first, wh.job, wh.pub, wh.half = 0, 0, 1, false, -1, nil
    -- (the straight head is drawn at the next head tick, as it was)
    local run = ns.run
    if run then run.headX = nil end
    if (wh.reg > 0 or wh.worldReg) and ns.WaysWork then ns.WaysWork() end
end
-- the same from here: its time counts for the frame like all of S1
local function WaysHide()
    local t0 = ns.WaysNow()
    WaysHideRaw()
    ns.WaysSpend(ns.WaysNow() - t0)
end

-- 2: dots are to be placed; 1: hidden dots are to come off the maps; false: nothing
local function WaysPending()
    if wh.job then return 2 end
    if wh.reg > wh.top or (wh.worldReg and not (wh.top > 0 and wh.world)) then return 1 end
    return false
end

-- One step of Ways.lua's work: up to `ops` dots placed, or hidden dots taken off the maps
local function WaysStep(ops)
    if wh.job then
        local run = ns.run
        local way = run and ns.WaysRead(run)
        if not (way and way.state == "net" and not way.straight and way.pub == wh.pub) then
            wh.job, wh.half = false, nil
            return 1
        end
        if wh.i == 0 and wh.world and wh.worldReg then
            -- (as the straight head does it: off the world map in one call before they are added again -
            -- added while still on it, each would hold one more of the map's pins)
            HBDPins:RemoveAllWorldMapIcons(WAYS_REF)
            wh.worldReg = false
            return 1
        end
        local b = way.points
        local px, py = PlayerWorld()
        local clear = wh.mini and px and MiniGapTest(px, py)
        local style, rgb = LineStyle(), LineColor().rgb
        local showFlag = HBD_PINS_WORLDMAP_SHOW_PARENT or 1
        local wx, wy, cum, n = b.wx, b.wy, b.cum, b.n
        local i, arc, s, spacing, stop = wh.i, wh.arc, wh.s, wh.spacing, wh.endArc
        -- ((luft1) the faint stretches, gone through by an index as the dots go forwards)
        local st = way.style
        local sa, sb, sn, si = st and st.a, st and st.b, st and st.n or 0, wh.si
        local used, free = 0, 0
        -- ((0.2.6-t2e) the dot the step before put on the world map alone: on the minimap now, its second call)
        if wh.half then
            local m = waysMini[wh.half]
            HBDPins:AddMinimapIconWorld(WAYS_REF, m, wh.instance, wh.hx, wh.hy, false)
            if wh.half > wh.reg then wh.reg = wh.half end
            m.tex:Show()
            wh.half = nil
            used = 1
        end
        while used < ops do
            -- (0.2.4 a7, S1.1 B1) no more points put into world yards in this step than Ways.lua allows (16)
            if ns.WaysMapFull and ns.WaysMapFull() then break end
            if arc >= stop or i >= HEAD_MAX_DOTS then
                -- done: what is left of the drawing before goes
                for j = i + 1, wh.top do
                    waysWorld[j].tex:Hide()
                    waysMini[j].tex:Hide()
                end
                wh.n, wh.top, wh.first, wh.job = i, i, 1, false
                break
            end
            while si <= sn and sb[si] <= arc do si = si + 1 end
            local pale = si <= sn and sa[si] <= arc
            if pale and math.floor(arc / spacing + 0.5) % 2 == 1 then
                -- (a faint stretch has every second dot - by the dot's place, so it never moves as you ride)
                arc = arc + spacing
            else
            while s < n - 1 and cum[s + 1] < arc do s = s + 1 end
            local len = cum[s + 1] - cum[s]
            local t = len > 0 and (arc - cum[s]) / len or 0
            local x, y = wx[s] + (wx[s + 1] - wx[s]) * t, wy[s] + (wy[s + 1] - wy[s]) * t
            -- ((0.2.6-t2, Sven's live test of m3) A step's work is counted in calls to the maps, not in dots: a
            -- dot on both maps is two pieces of work, one on a single map one. A dot that no longer fits into the
            -- step waits for the next one - but a step always places one dot. A dot that does not exist yet is
            -- made first, two pieces of work of its own: made in one step, put on the maps in the next if need be.
            -- A dot on no map (the world map closed, beyond the minimap's reach) is no piece of work - it cost
            -- next to nothing, and counted, a row of them made the step's setting grow until 16 and more dots
            -- were put on the maps in one step; eight of them at the most in a step.)
            -- ((t2d R2-M2) ... and only where the step has room: after a dot put on both maps in a step of three
            -- pieces, the next dot's frames are made in the step after, not in the one piece left. (t2e) Frame by
            -- frame: each of the two is one piece of work, so a step of one piece makes one.)
            if not waysWorld[i + 1] then
                if used > 0 and used + 1 > ops then break end
                waysWorld[i + 1] = MakeDot()
                used = used + 1
                if used >= ops then break end
            end
            if not waysMini[i + 1] then
                if used > 0 and used + 1 > ops then break end
                waysMini[i + 1] = MakeDot(true)
                used = used + 1
                if used >= ops then break end
            end
            local onMini = wh.mini and arc <= wh.miniArc and (not clear or clear(x, y))
            local cost = (wh.world and 1 or 0) + (onMini and 1 or 0)
            -- ((t2e) a step of one piece of work and a dot for both maps: the world map now, the minimap in the
            -- next step (wh.half) - one call a step where the clock leaves room for no more)
            local later = false
            if cost == 0 then
                if free >= 8 then break end
                free = free + 1
            elseif used > 0 and used + cost > ops then
                break
            elseif cost == 2 and ops < 2 then
                later = true
            end
            i = i + 1
            local w, m = waysWorld[i], waysMini[i]
            w:SetSize(style.map, style.map)
            m:SetSize(style.mini, style.mini)
            local alpha = pale and PALE_ALPHA or DOT_ALPHA
            w.tex:SetVertexColor(rgb[1], rgb[2], rgb[3], alpha)
            m.tex:SetVertexColor(rgb[1], rgb[2], rgb[3], alpha)
            w.arc, w.pale, m.pale = arc, pale, pale
            if wh.world then
                HBDPins:AddWorldMapIconWorld(WAYS_REF, w, wh.instance, x, y, showFlag)
                wh.worldReg = true
                w.tex:Show()
            else
                w.tex:Hide()
            end
            if onMini and not later then
                HBDPins:AddMinimapIconWorld(WAYS_REF, m, wh.instance, x, y, false)
                if i > wh.reg then wh.reg = i end
                m.tex:Show()
            else
                m.tex:Hide()
                if later then wh.half, wh.hx, wh.hy = i, x, y end
            end
            if i > wh.top then wh.top = i end
            arc = arc + spacing
            used = used + (later and 1 or cost)
            if later then break end
            end
        end
        wh.i, wh.arc, wh.s, wh.si = i, arc, s, si
        return used + 1
    end
    -- nothing to place: the hidden dots come off the maps
    local used = 0
    while wh.reg > wh.top and used < ops do
        HBDPins:RemoveMinimapIcon(WAYS_REF, waysMini[wh.reg])
        wh.reg = wh.reg - 1
        used = used + 1
    end
    if used == 0 and wh.worldReg and not (wh.top > 0 and wh.world) then
        HBDPins:RemoveAllWorldMapIcons(WAYS_REF)
        wh.worldReg = false
    end
    return used + 1
end

-- The dots of the way shown are placed (anew), from you outwards
local function WaysStart(way, instance)
    local b = way.points
    local near = LineStyle().near
    if way.pub ~= wh.pub or near ~= wh.near then
        -- another way (or another look): never two mixed - what is there goes first
        if wh.top > 0 or wh.job then WaysHideRaw() end
        wh.pub, wh.near = way.pub, near
        local last = way.seg + WAYS_MAP
        if last > b.n then last = b.n end
        -- as the straight head: the style's distance, wider when 150 dots would not reach
        wh.spacing = math.max(near, (b.cum[last] - way.pos) / HEAD_MAX_DOTS)
    end
    -- (0.2.8) on the open world map the overlay draws the way as a line (RouteOverlay.lua); its dots there only when it
    -- says "dots" (V2.5)
    wh.world, wh.mini, wh.instance = WorldLineShown() and WorldMapOpen() and ns.RouteWaysOverlay(way, instance) == "dots",
        MiniLineShown(), instance
    local last, lastMini = way.seg + WAYS_MAP, way.seg + WAYS_MINI
    if last > b.n then last = b.n end
    if lastMini > b.n then lastMini = b.n end
    -- (the node's own pin stays clear, as with the straight head)
    wh.endArc, wh.miniArc = math.min(b.cum[last], b.len - 6), b.cum[lastMini]
    wh.arc = (math.floor((way.pos + 4) / wh.spacing) + 1) * wh.spacing
    wh.i, wh.s, wh.job, wh.half = 0, way.seg, true, nil
    wh.si, wh.srev = 1, way.srev
    wh.seg, wh.at = way.seg, way.pos
    if ns.WaysWork then ns.WaysWork() end
end

-- At a head tick while a way is shown: the dots behind you go; placed anew when it is time
local function WaysUpdate(run, way, px, py, instance)
    if not (WorldLineShown() or MiniLineShown()) or LineLength() == "off" then
        if wh.top > 0 or wh.job then WaysHideRaw() end
        return
    end
    if way.pub ~= wh.pub then
        -- a new way: the straight head goes, the way's dots come
        run.headX, run.headY, run.headTarget = px, py, run.targetPoint
        ClearStraight()
        return WaysStart(way, instance)
    end
    -- ((luft1) the same way, other faint stretches (a check of the rest changed the kinds): the dots anew)
    if way.srev ~= wh.srev then return WaysStart(way, instance) end
    -- (0.2.8) the way as a line on the open world map: handed at each tick - the overlay carries it forward or draws it
    -- anew (V2.2a); gone over to the dots, they are placed as before
    if not wh.world and WorldLineShown() and WorldMapOpen() and ns.RouteWaysOverlay(way, instance) == "dots" then
        return WaysStart(way, instance)
    end
    if wh.job then return end
    local pos = way.pos + 4
    while wh.first <= wh.n and waysWorld[wh.first].arc < pos do
        waysWorld[wh.first].tex:Hide()
        waysMini[wh.first].tex:Hide()
        wh.first = wh.first + 1
    end
    if way.seg ~= wh.seg or way.pos - wh.at >= WAYS_REDRAW then WaysStart(way, instance) end
end
ns.RouteWaysDrawer = { Hide = WaysHideRaw, Pending = WaysPending, Step = WaysStep }
ns.RouteWaysHead = function() return waysWorld, waysMini, wh end -- (the tests, /gcr perf)
ns.RouteStraightHead = function() return headWorld, headMini, headShown end -- (the tests)
-- (0.2.8) the way of S1 handed to the overlay line: "line", "wait" or "dots" (RouteOverlay.lua)
-- (handed at every head tick while the map is open: one table filled anew, no garbage)
ns.RouteWaysOverlay = (function()
    local d = {}
    return function(way, instance)
        local O = ns.RouteOverlay
        local style = LineStyle()
        -- ((0.2.8-linie9) a style of dots: the way's dots, as 0.2.7)
        if not O or not style.line then return "dots" end
        d.way, d.near, d.instance, d.rgb, d.size = way, style.near, instance, LineColor().rgb, style.map
        d.style, d.alpha, d.pale = style.code, DOT_ALPHA, PALE_ALPHA
        return O.Take("ways", d)
    end
end)()
-- (0.2.8, V2.5) a group of the line goes over from dots to the line: every dot of it off the world map in one call, its
-- dots still queued dropped - the minimap's dots stay
function ns.RouteDotsOff(name)
    if not HBDPins then return end
    if name == "route" then
        local round = ns.RouteRound
        HBDPins:RemoveAllWorldMapIcons(LINE_REF)
        round.wjob = nil -- ((0.2.9-l1) its job and its old dots with them)
        round.WorldOldOff()
        round.QueueOff()
        if round.dots[1] or round.sig then round.Off() end
        round.plain = nil
    elseif name == "head" then
        if headOnMap then HBDPins:RemoveAllWorldMapIcons(HEAD_REF) headOnMap = false end
        for i = 1, headShown do headWorld[i]:Hide() end
    elseif name == "ways" then
        if wh.worldReg then HBDPins:RemoveAllWorldMapIcons(WAYS_REF) wh.worldReg = false end
        wh.world = false
        for i = 1, wh.top do waysWorld[i].tex:Hide() end
    end
end

-- ((0.2.8-linie10) worldOnly: the head's world map dots only - its minimap dots stay (DrawHead with miniToo false)
ClearStraight = function(keepLine, worldOnly)
    if not HBDPins then return end
    if ns.RouteOverlay and not keepLine then ns.RouteOverlay.Clear("head") end
    -- (0.2.2 W5) in one call, and only when there are some: each call goes over every pin the map holds
    if headOnMap then HBDPins:RemoveAllWorldMapIcons(HEAD_REF) headOnMap = false end
    for i = 1, headShown do
        if not worldOnly then
            HBDPins:RemoveMinimapIcon(HEAD_REF, headMini[i])
            headMini[i]:Hide()
        end
        headWorld[i]:Hide()
    end
    if not worldOnly then headShown = 0 end
end
ClearHead = function()
    ClearStraight()
    -- (0.2.4 S1) and the dots of a way along your paths, at once
    if wh.top > 0 or wh.job then WaysHide() end
end
-- ((0.2.6-karte3) (c) worldToo false: the minimap's dots only - the world map's stay as they are, see UpdateHead)
-- ((0.2.8-linie10) miniToo false: the world map's only - the minimap's stay as they are (the world map opened, closed)
local function DrawHead(px, py, instance, worldToo, miniToo)
    if worldToo == nil then worldToo = true end
    if miniToo == nil then miniToo = true end
    local run = ns.run
    local tp = run and run.targetPoint
    if not (HBDPins and tp and px) or not (WorldLineShown() or MiniLineShown()) or LineLength() == "off" then return ClearHead() end
    run.headX, run.headY, run.headTarget = px, py, tp
    -- (0.2.4 S1) a way along your own paths is shown (Ways.lua): its dots
    -- instead of the straight ones. Otherwise everything below is as it was.
    local way = ns.WaysRead and ns.WaysRead(run)
    -- (0.2.4 a9: while the way's thread is made, Ways.lua shows the straight line - drawn here as before)
    if way and way.state == "net" and not way.straight then
        local t0 = ns.WaysNow()
        ClearStraight()
        WaysStart(way, instance)
        ns.WaysSpend(ns.WaysNow() - t0)
        run.headPale = false
        return
    end
    if wh.top > 0 or wh.job then WaysHide() end
    local style, rgb = LineStyle(), LineColor().rgb
    local world, mini = WorldLineShown() and WorldMapOpen(), MiniLineShown()
    if worldToo then run.headWX, run.headWY = px, py end
    local clear = mini and miniToo and MiniGapTest(px, py)
    local shownBefore = headShown
    local seg = WDist(px, py, tp.wx, tp.wy)
    local spacing = math.max(style.near, seg / HEAD_MAX_DOTS)
    -- ((a) on the world map every k-th of these dots: at least one dot width apart on the screen)
    local ypp = world and ns.RouteRound.YardsPerPixel()
    local every = ypp and math.max(1, math.ceil(style.map * ypp / spacing)) or 1
    -- ((luft1) S1's final result: no usable way leads to the target - the straight rest is estimated, faint from 40 yd on)
    local pale = way ~= nil and way.direct == true and seg >= PALE_YARDS
    local alpha = DOT_ALPHA
    if pale then spacing, alpha = spacing * 2, PALE_ALPHA end
    run.headPale = pale
    -- (0.2.8) on the open world map the head is a piece of line of the overlay (RouteOverlay.lua); its dots there only
    -- when it says "dots"
    local headLine = false
    if world and worldToo and ns.RouteOverlay and style.line then
        headLine = ns.RouteOverlay.Take("head", { px = px, py = py, tx = tp.wx, ty = tp.wy, instance = instance, rgb = rgb,
            size = style.map, style = style.code, alpha = alpha }) ~= "dots"
    end
    -- (0.2.2 W5) the head's world map dots off in one call before they are added
    -- again: added while still on the map, each would hold one more of its pins
    -- ((0.2.6-karte3) (c) and only when they are drawn anew: worldToo)
    -- ((0.2.8-linie8) and only when they are added again: the overlay draws the head's line at the start of its next
    -- step - until then its old dots stay (the overlay takes them off when its line begins: RouteDotsOff), no frame
    -- without a head)
    if worldToo and headOnMap and not headLine then HBDPins:RemoveAllWorldMapIcons(HEAD_REF) headOnMap = false end
    local keepOld = headLine and headOnMap -- (the old world map dots shown as they are, not hidden below)
    local showFlag = HBD_PINS_WORLDMAP_SHOW_PARENT or 1
    local n, d = 0, spacing
    while d < seg - 6 do
        if d > 4 then
            n = n + 1
            local w, m = headWorld[n], headMini[n]
            if not w then
                w, m = MakeDot(), MakeDot(true)
                headWorld[n], headMini[n] = w, m
            end
            w:SetSize(style.map, style.map)
            w.tex:SetVertexColor(rgb[1], rgb[2], rgb[3], alpha)
            w.pale = pale
            if miniToo then
                m:SetSize(style.mini, style.mini)
                m.tex:SetVertexColor(rgb[1], rgb[2], rgb[3], alpha)
                m.pale = pale
            end
            local t = d / seg
            local x, y = px + (tp.wx - px) * t, py + (tp.wy - py) * t
            if world and worldToo and not headLine and (n - 1) % every == 0 then HBDPins:AddWorldMapIconWorld(HEAD_REF, w, instance, x, y, showFlag) headOnMap = true
            elseif worldToo and not keepOld then w:Hide() end
            if not miniToo then
                if n > shownBefore then m:Hide() end -- (a new one, never on the minimap)
            elseif mini and (not clear or clear(x, y)) then HBDPins:AddMinimapIconWorld(HEAD_REF, m, instance, x, y, false)
            else HBDPins:RemoveMinimapIcon(HEAD_REF, m) m:Hide() end
        end
        d = d + spacing
    end
    for i = n + 1, headShown do
        if miniToo then
            HBDPins:RemoveMinimapIcon(HEAD_REF, headMini[i])
            headMini[i]:Hide()
        end
        if worldToo and not keepOld then headWorld[i]:Hide() end
    end
    headShown = (keepOld or not miniToo) and math.max(n, headShown) or n
end
local function UpdateHead()
    local run = ns.run
    if not (run and run.targetPoint and run.path) then
        -- (0.2.4 S1) no target: no way of your net either (Ways.lua lets go of what it had)
        if run and ns.WaysTick then ns.WaysTick(run) end
        return
    end
    local px, py, instance = PlayerWorld()
    -- (0.2.4 S1) the one place that asks for a way along the paths you rode
    -- (Ways.lua): here, ten times a second, whether the line is drawn or not.
    -- The line and the arrow only read what is shown. With the option off
    -- this does nothing.
    if ns.WaysTick then ns.WaysTick(run, px, py, instance) end
    if not px or instance ~= run.instance then return end
    -- ((0.2.6-karte3) (a) the zoom changed: the line's world map dots drawn anew for it - the head with them. (Codex' M1
    -- of m4c: before the way of the net, which leaves here - with it shown the zoom was never looked at))
    local RR = ns.RouteRound
    if RR.ypp and WorldLineShown() and WorldMapOpen() then
        local ypp = RR.YardsPerPixel()
        if ypp and (ypp > RR.ypp * RR.ZOOM or ypp * RR.ZOOM < RR.ypp) and ns.RedrawRouteLine then return ns.RedrawRouteLine("world") end
    end
    -- (0.2.4 S1) a way is shown: its dots are looked after instead of the straight head
    local way = ns.WaysRead and ns.WaysRead(run)
    if way and way.state == "net" and not way.straight then
        local t0 = ns.WaysNow()
        WaysUpdate(run, way, px, py, instance)
        ns.WaysSpend(ns.WaysNow() - t0)
        return
    end
    -- ((luft1) the straight head is drawn again when its look changes, also while you stand: S1's result became
    -- final, or is final no more)
    local pale = way ~= nil and way.direct == true and WDist(px, py, run.targetPoint.wx, run.targetPoint.wy) >= PALE_YARDS
    local same = run.headTarget == run.targetPoint and run.headPale == pale
    if same and run.headX and WDist(px, py, run.headX, run.headY) < HEAD_MOVE then return end
    -- ((c) the world map's head dots: anew for another target or look, or moved HEAD_PX screen pixels - riding they
    -- were taken off and put on ten times a second, each RemoveAll going over every pin the map holds)
    local ypp = WorldLineShown() and WorldMapOpen() and RR.YardsPerPixel()
    local worldToo = not same or not run.headWX
        or WDist(px, py, run.headWX, run.headWY) >= math.max(HEAD_MOVE, ypp and RR.HEAD_PX * ypp or 0)
    DrawHead(px, py, instance, worldToo)
end

-- (0.2.6-karte2, V2) the round of a loop run on the open world map: drawn once (see `round` above), then only the part
-- ahead shown - the loop's segments from each point of the path to the next. A point is where the run has it (its
-- points); the round's look and places are its mark: another mark, another drawing
function ns.RouteRound.Draw(run, path, instance, style, rgb, showFlag)
    local round = ns.RouteRound
    local at = {}
    for _, p in ipairs(run.points or {}) do at[p.node] = p end
    local loop, n = run.loop, #run.loop
    local ypp = round.yppNow
    local pts = {}
    for i = 1, n do pts[i] = at[loop[i]] end
    -- ((0.2.9-l1, the rest of Codex' M1 of linie9) the round's signature, its length and its dots a job in portions
    -- (RouteRound.WorldUnit) - up to 0.2.8 in the call: 800 places read three times over. A round still being drawn
    -- (its signature taken, its dots coming) is drawn anew from the start; its dots so far stay until the new ones stand
    local j = round.wjob
    if j and j.round and j.phase ~= "sig" then
        local old = round.worldOld
        for _, dot in ipairs(round.dots) do old[#old + 1] = dot end
        wipe(round.dots)
        round.sig = nil
        round.wjob = nil
        round.QueueOff()
    end
    round.wjob = { round = true, phase = "sig", pts = pts, n = n, i = 1, style = style, ypp = ypp, rgb = rgb,
        instance = instance, flag = showFlag, parts = { tostring(loop), n, tostring(instance), tostring(style.code), style.map,
        style.far, rgb[1], rgb[2], rgb[3], ypp and ("%.3f"):format(ypp) or "-" } }
    -- the part ahead: from each point of the path to the next, along the round
    local idx, ahead = run.loopIndex, {}
    for k = 1, #path - 1 do
        local i, j = idx and idx[path[k].node], idx and idx[path[k + 1].node]
        if i and j and i ~= j then
            local s = i
            repeat
                ahead[s] = true
                s = s % n + 1
            until s == j
        end
    end
    for _, dot in ipairs(round.dots) do
        local on = ahead[dot.seg] == true
        if dot.on ~= on then
            dot.on = on
            dot.tex:SetShown(on)
        end
    end
    round.ahead = ahead -- ((b) the dots still in the queue are shown by it when they come)
    round.Work()
end

-- (0.2.8) the round's targets in its order and the part ahead (segment -> true), as RouteRound.Draw finds them; gives
-- the points, the part ahead, true (a round)
function ns.RouteRound.RoundOf(run, path)
    local at = {}
    for _, p in ipairs(run.points or {}) do at[p.node] = p end
    local loop, n = run.loop, #run.loop
    local pts = {}
    for i = 1, n do pts[i] = at[loop[i]] or {} end
    local idx, ahead = run.loopIndex, {}
    for k = 1, #path - 1 do
        local i, j = idx and idx[path[k].node], idx and idx[path[k + 1].node]
        if i and j and i ~= j then
            local s = i
            repeat
                ahead[s] = true
                s = s % n + 1
            until s == j
        end
    end
    return pts, ahead, true
end

-- Draws the path: (you ->) first node -> ... -> last node. The part from you
-- to the first node is the head (above).
--   World map: the same spacing all the way, so the line never falls apart
--   at the far end; a very long round only gets a bit wider spacing.
--   Minimap: only the part around you (the rest isn't visible there anyway,
--   and the line is drawn again as you ride), dense.
-- ((0.2.8-linie10, Codex' M1 of linie9: the whole redraw at the world map's opening and closing drew the minimap's line
-- too, in the call - 800 places and its dots, 5.435 ms in the model's frame, 1.201 ms of it in the account) part: nil
-- all of the line, "world" the world map's part only (the map opened, closed, its zoom; the overlay gone over to the
-- dots) - the minimap's dots stay as they are, "mini" the minimap's part only (its zoom). The minimap's line, where it is
-- drawn anew, is a job in portions in the frames' account (ns.RouteRound.MiniWork): its old dots stay until the new ones
-- stand. The drawing's own time is booked in the frame's account (ns.RouteRound.Begin)
local function DrawLine(path, length, instance, px, py, part)
    local RR = ns.RouteRound.Begin()
    local t0, s0 = debugprofilestop(), RR.workSpent
    RR.DrawLine1(path, length, instance, px, py, part)
    RR.workSpent = s0 + (debugprofilestop() - t0)
end
function ns.RouteRound.DrawLine1(path, length, instance, px, py, part)
    local world = part ~= "mini"
    -- (0.2.6-karte2, V2) a loop run's whole round on the open world map: kept (ns.RouteRound.Draw)
    local run = ns.run
    local keepRound = world and run ~= nil and run.loopMode and run.loop ~= nil and #run.loop > 1 and path == run.path and #path > 0
        and LineLength() == "all" and WorldLineShown() and WorldMapOpen() and ns.RouteRound.Fits(run, path) or false
    ClearLine(true, keepRound, part)
    -- (0.2.8) the world map's line hidden (or none at all): the overlay's groups go
    -- ((0.2.8-linie9) and for a style of dots: the world map's dots of 0.2.7)
    if world and ns.RouteOverlay and (not WorldLineShown() or not path or #path == 0 or LineLength() == "off" or not LineStyle().line) then
        ns.RouteOverlay.ClearAll()
    end
    if not path or #path == 0 or not (WorldLineShown() or MiniLineShown()) or LineLength() == "off" then
        -- (0.2.4 S1) no line: the dots of a way along your paths go too (DrawHead below looks after them otherwise)
        if wh.top > 0 or wh.job then WaysHide() end
        -- ((0.2.8-linie10) and the minimap's, at once - as up to linie9)
        ns.RouteRound.MiniOff()
        return
    end
    if LineLength() == "next10" and #path > LINE_NEXT then
        local cut = {}
        for i = 1, LINE_NEXT do cut[i] = path[i] end
        path = cut
    end
    DrawHead(px, py, instance, world, part ~= "world")
    local style, rgb = LineStyle(), LineColor().rgb
    local RR = ns.RouteRound
    if world then
        local showFlag = HBD_PINS_WORLDMAP_SHOW_PARENT or 1
        -- (0.2.8) on the open world map the route is drawn by the overlay as pieces of line (RouteOverlay.lua): the shown
        -- part of the route - Next 10, the whole route, a loop's round with its part ahead; its dots only when it says "dots"
        local routeLine = false
        if WorldLineShown() and WorldMapOpen() and ns.RouteOverlay and style.line then
            local d = { instance = instance, rgb = rgb, size = style.map, style = style.code, alpha = DOT_ALPHA, choice = LineLength(), points = path }
            if keepRound then d.points, d.ahead, d.round = RR.RoundOf(run, path) end
            routeLine = ns.RouteOverlay.Take("route", d) ~= "dots"
        end
        -- ((a) the zoom the world map dots are drawn for: UpdateHead draws them anew when it changes)
        RR.yppNow = WorldLineShown() and WorldMapOpen() and not routeLine and RR.YardsPerPixel() or nil
        RR.ypp = RR.yppNow
        if routeLine then
            RR.plain = nil -- (the overlay draws it; no dots of the route on the world map)
        elseif keepRound then
            RR.Draw(run, path, instance, style, rgb, showFlag)
        elseif WorldLineShown() and WorldMapOpen() then
            -- dots at fixed distances along the whole path (not per segment) - ((0.2.9-l1) its length and their places a
            -- job in portions (RouteRound.WorldUnit), begun here in the frames' account
            RR.plain = true -- (0.2.6-karte3: see ClearLine)
            RR.qArgs = { size = style.map, rgb = rgb, instance = instance, flag = showFlag }
            RR.wjob = { phase = "len", path = path, i = 2, cx = path[1].wx, cy = path[1].wy, len = 0, style = style,
                ypp = RR.yppNow, fill = RR.yppNow ~= nil }
            RR.Work()
        end
    end
    if part ~= "world" then
        -- ((0.2.8-linie10) the minimap's dots: a job in portions (MiniWork) - the length of the path near you first (their
        -- spacing), then the dots, then the old ones off; the pins near you as they are now (the gap test's list is used
        -- again by the head ten times a second: copied)
        if MiniLineShown() then
            local gap
            if MiniGapTest(px, py) then
                gap = {}
                for k = 1, nearN do
                    local s = near[k]
                    gap[#gap + 1], gap[#gap + 2], gap[#gap + 3] = s[1], s[2], s[3]
                end
            end
            RR.mini = { phase = "len", path = path, i = 2, cx = path[1].wx, cy = path[1].wy, len = 0, px = px, py = py,
                instance = instance, size = style.mini, rgb = rgb, near = style.near, gap = gap }
        else
            RR.mini = RR.miniOld[1] and { phase = "old" } or nil
        end
        if RR.mini then RR.DriverOn() end
    end
end

---------------------------------------------------------------------------
-- Target marks: our gold-ringed pin on map and minimap (Pins.lua) always;
-- the game's own waypoint only when our arrow is off. Otherwise it would
-- replace (and at the end clear) a waypoint the player set himself.
---------------------------------------------------------------------------
local ourWaypoint -- { mapID, x, y } of the waypoint we set, or nil

local function IsOurWaypoint()
    if not ourWaypoint then return false end
    local p = C_Map.GetUserWaypoint and C_Map.GetUserWaypoint()
    if not C_Map.GetUserWaypoint then return true end -- can't check: assume ours
    local pos = p and p.position
    return pos ~= nil and p.uiMapID == ourWaypoint.mapID
        and math.abs(pos.x - ourWaypoint.x) < 0.001 and math.abs(pos.y - ourWaypoint.y) < 0.001
end

local function ClearOurWaypoint()
    if IsOurWaypoint() then ns.ClearWaypoint() end
    ourWaypoint = nil
end

local function SetGameWaypoint(mapID, node)
    if not (ns.db.arrowHidden and ns.SetWaypoint) then return end
    local run = ns.run
    if ourWaypoint and not IsOurWaypoint() and run then
        -- you set a waypoint of your own during the run: leave it alone
        run.ownWaypoint = true
    end
    ourWaypoint = nil
    if run and run.ownWaypoint then return end
    if ns.SetWaypoint(mapID, node.x, node.y) then
        ourWaypoint = { mapID = mapID, x = node.x, y = node.y }
    end
end

local function MarkTarget(mapID, node)
    if ns.SetRouteTarget then ns.SetRouteTarget(mapID, node) end
    SetGameWaypoint(mapID, node)
end

local function ClearTargetMarks()
    if ns.ClearRouteTarget then ns.ClearRouteTarget() end
    ClearOurWaypoint()
end

-- Bonuses from gear and buffs (gloves, Goldthorn Tea...) change what you can
-- gather: notice them during a run
local SKILL_CHECK = 5 -- seconds
local function BonusSignature()
    local parts = {}
    for _, t in ipairs({ "herb", "ore" }) do
        local rank, eff
        if ns.GetSkill then rank, _, eff = ns.GetSkill(t) end
        parts[#parts + 1] = tostring((eff or 0) - (rank or 0))
    end
    return table.concat(parts, ":")
end

---------------------------------------------------------------------------
-- (0.2.4 a2 part B) The plan's improvement in small bites
--   A plan used to improve its path in one go: 2-opt (up to 10 ms of a
--   quick plan), then Untangle (another 10 ms) - in the frame of the
--   arrival or the harvest, the larger part of the hitch then. Now:
--   - the quick part chooses the target at once, as before: the nearest
--     points, the nearest neighbour, and the moves of 2-opt's first row
--     (the only ones that can change the first point) while they improve -
--     a count of moves, not a time, so the game and the route simulator
--     (whose clock stands still) choose alike;
--   - the rest goes in bites, at most FRAME_MS of planning work in a frame
--     (a frame = one GetTime() value; the plan's own work in that frame
--     counts): 2-opt with the target fixed, Prune, Untangle, then the line.
--     Each procedure keeps its budget (10 ms for a quick plan, 150 for the
--     first one), only spread over frames. The target never changes by it.
--   - the line shows the quick plan until the bites are done, then the
--     improved one: one change.
--   - a new plan, a stop, another continent: the bites of the old plan are
--     dropped (a mark per plan, as in S1's ways) and never shown.
--   A Loop run's round is planned as before (its path is the round).
--   TUNE.refine false: the plan in one go, as before.
---------------------------------------------------------------------------
-- (one local only: Route.lua's main chunk is near Lua's 200 locals)
local Refine = {
    FRAME_MS = 1.0,
    -- (0.2.4 r2, Codex H-M1) the work of the bites goes in pieces of PIECE steps: the j of a row
    -- of 2-opt and Untangle, the points of Prune's passes and of the take-over's lists. A piece
    -- starts only while twice the time of the last whole piece of its kind still fits before
    -- the frame's limit (FIRST_MS before a job has one; the first piece of a frame with no other
    -- planning work always, so the work goes on): a bite ends where it must, also in the middle
    -- of a row or of Prune, and the next one goes on there - the same moves, the same choices
    PIECE = 16, FIRST_MS = 0.1,
    job = nil,             -- the bites under way
    frameAt = nil, frameMs = 0, depth = 0, -- the planning work of the frame now
    stats = { started = 0, done = 0, same = 0, dropped = 0, slices = 0, maxSlice = 0, maxFrame = 0, firstRow = 0 }, -- (the tests)
}
-- the clock of the bites: the game's, or the tests' (ns.RouteClock)
function Refine.Clock() return (ns.RouteClock or debugprofilestop)() end
-- lists kept from plan to plan (the bites: one job at a time; the plan's open points), emptied when taken
Refine.bufs = { {}, {}, {} }
function Refine.Take(k)
    local b = Refine.bufs[k]
    for i = #b, 1, -1 do b[i] = nil end
    return b
end

-- The moves of 2-opt's first row (t[1] the start, fixed), again while they
-- improve: what of 2-opt can change the first point (the target), and no more
function Refine.FirstRow(t)
    local n = #t
    if n < 4 then return end
    while Refine.Row(t, 1, n) do Refine.stats.firstRow = Refine.stats.firstRow + 1 end
end

-- One row of 2-opt for the point t[i] - TwoOptOpen's inner loop: the same
-- moves in the same order, the distances worked out here as PDist does it
-- (the same numbers, without two calls for each of them). from, to: a piece
-- of the row, its j (a row in pieces makes the same moves as in one go: what
-- it goes on with is in t itself, the point after t[i])
function Refine.Row(t, i, n, from, to)
    local sqrt = math.sqrt
    local a, b = t[i], t[i + 1]
    local ax, ay = a.wx, a.wy
    local bx, by = b.wx, b.wy
    local dx, dy = bx - ax, by - ay
    local dab = sqrt(dx * dx + dy * dy)
    local improved = false
    for j = from or i + 2, to or n do
        local c, e = t[j], t[j + 1]
        local cx, cy = c.wx, c.wy
        dx, dy = cx - ax, cy - ay
        local delta = sqrt(dx * dx + dy * dy) - dab
        if e then
            local ex, ey = e.wx, e.wy
            dx, dy = ex - bx, ey - by
            local dbe = sqrt(dx * dx + dy * dy)
            dx, dy = ex - cx, ey - cy
            delta = delta + dbe - sqrt(dx * dx + dy * dy)
        end
        if delta < -0.01 then
            local l, r = i + 1, j
            while l < r do
                t[l], t[r] = t[r], t[l]
                l, r = l + 1, r - 1
            end
            b = t[i + 1]
            bx, by = b.wx, b.wy
            dx, dy = bx - ax, by - ay
            dab = sqrt(dx * dx + dy * dy)
            improved = true
        end
    end
    return improved
end

-- One pass of 2-opt over the rows from the second on (the first point stays):
-- true when a move was made
function Refine.Pass(t)
    local n = #t
    if n < 5 then return false end
    local improved = false
    for i = 2, n - 2 do
        if Refine.Row(t, i, n) then improved = true end
    end
    return improved
end

-- The quick part of PlanPath: the nearest points, the nearest neighbour, the first row
function Refine.FastPath(points, px, py, _, maxNodes)
    points = NearestPoints(points, px, py, maxNodes or MAX_ROUTE_NODES)
    local path = NearestNeighbor(points, px, py)
    table.insert(path, 1, { wx = px, wy = py })
    Refine.FirstRow(path)
    -- two whole passes over the other rows, each followed by the first row
    -- again (a count, not a time): the order behind can change what is best
    -- first. Only for a quick plan (100 points): the first plan of a run (800)
    -- would take too long for it - its first row alone chooses.
    if #path <= QUICK_MAX_NODES + 1 then
        for _ = 1, TUNE.fastPasses do
            if not Refine.Pass(path) then break end
            Refine.FirstRow(path)
        end
    end
    table.remove(path, 1)
    local length, cx, cy = 0, px, py
    for _, p in ipairs(path) do
        length = length + WDist(cx, cy, p.wx, p.wy)
        cx, cy = p.wx, p.wy
    end
    return path, length
end

-- (0.2.4 r2, Codex H-M1) Whether a piece of this kind may start now (see PIECE above),
-- and the time of a piece done: kept when it was a whole one
function Refine.Fits(job, kind, now, deadline)
    if job.first then
        job.first = false
        return true
    end
    return now + 2 * (job.ms[kind] or Refine.FIRST_MS) < deadline
end
function Refine.Took(job, kind, steps, ms)
    if steps >= Refine.PIECE then job.ms[kind] = ms end
end

-- Bites of TwoOptOpen: the same moves in the same order, its rows in pieces
-- (a row cut where a bite ends goes on at its j in the next one), until the
-- procedure's budget (the time of its pieces, looked at after each piece) is
-- used. true: done; false: the deadline
function Refine.Opt(job, o, deadline)
    local t, n = o.t, #o.t
    if n < 4 then return true end
    local clock = Refine.Clock
    local now = clock()
    while true do
        if o.i > n - 2 then
            if not o.improved then return true end
            o.improved, o.i = false, o.first
        end
        if not Refine.Fits(job, "row", now, deadline) then return false end
        local i = o.i
        local from = o.j or i + 2
        local to = math.min(n, from + Refine.PIECE - 1)
        if Refine.Row(t, i, n, from, to) then o.improved = true end
        if to < n then o.j = to + 1 else o.i, o.j = i + 1, nil end
        local t1 = clock()
        Refine.Took(job, "row", to - from + 1, t1 - now)
        o.used = o.used + (t1 - now)
        now = t1
        if o.used > o.budget then return true end
    end
end

function Refine.Drop(why)
    if Refine.job then
        Refine.stats.dropped = Refine.stats.dropped + 1
        if ns.db and ns.db.debug then ns.Debug("plan: the improvement of the last plan dropped (" .. why .. ")") end
    end
    Refine.job = nil
    if Refine.frame then Refine.frame:Hide() end
    -- (0.2.4 r1, Codex H-N1) nothing works with the lists any more (a new plan fills them
    -- anew when it takes them): they keep no points or nodes, the tables themselves stay
    Refine.Free(1, 3)
end
-- (0.2.4 r2, Codex H-N1) Lists nothing works with any more keep no points (the tables stay):
-- the job's two (1, 2) when a new plan comes, also one with no bites, and when the improved
-- path is shown; the open points (3) after the plan; all three at a drop
function Refine.Free(first, last)
    for k = first, last do Refine.Take(k) end
end

-- The plan's own work counts for its frame (Plan's wrapper)
function Refine.Note(ms)
    local now = GetTime()
    if Refine.frameAt ~= now then Refine.frameAt, Refine.frameMs = now, 0 end
    Refine.frameMs = Refine.frameMs + ms
    if Refine.frameMs > Refine.stats.maxFrame then Refine.stats.maxFrame = Refine.frameMs end
end

-- After a plan: its path (the target first) is improved in bites. keep: the
-- target was kept from before (2-opt then orders what follows it, from it)
function Refine.Start(run, path, keep, px, py, instance, quick)
    Refine.job = nil
    Refine.Free(1, 2)
    if #path < 3 then return end
    local job = { run = run, gen = run.planGen, instance = instance, px = px, py = py, keep = keep and true or false,
        budget = quick and QUICK_BUDGET_MS or OPT_BUDGET_MS, phase = 1, ms = {} }
    -- the 2-opt of PlanPath: from the kept target over the rest, or from you
    -- with the target fixed (in lists kept from plan to plan: no new garbage)
    job.me = { wx = px, wy = py }
    local t = Refine.Take(1)
    if keep then
        t[1] = { wx = path[1].wx, wy = path[1].wy }
        for i = 2, #path do t[i] = path[i] end
        job.opt = { t = t, first = 1, i = 1, improved = false, used = 0, budget = job.budget }
    else
        t[1] = job.me
        for i = 1, #path do t[i + 1] = path[i] end
        job.opt = { t = t, first = 2, i = 2, improved = false, used = 0, budget = job.budget }
    end
    -- the quick path: the improved one is written into it when it is shown
    job.target, job.quick = path[1], path
    Refine.job = job
    Refine.stats.started = Refine.stats.started + 1
    Refine.frame:Show()
end

-- A frame's bites (the work frame's OnUpdate)
function Refine.Step()
    local job = Refine.job
    if not job then Refine.frame:Hide() return end
    local run = job.run
    if ns.run ~= run then return Refine.Drop("the run stopped") end
    if run.planGen ~= job.gen then return Refine.Drop("a new plan") end
    local _, _, inst = PlayerWorld()
    if inst ~= job.instance then return Refine.Drop("another continent") end
    local now = GetTime()
    if Refine.frameAt ~= now then Refine.frameAt, Refine.frameMs = now, 0 end
    -- the line is drawn in a frame of its own, with no other planning work in it
    if job.phase == 4 then
        if Refine.frameMs == 0 then Refine.Show(job) end
        return
    end
    local avail = Refine.FRAME_MS - Refine.frameMs
    if avail <= 0.05 then return end
    local clock = Refine.Clock
    local t0 = clock()
    local deadline = t0 + avail
    -- (0.2.4 r2, Codex H-M1) all of it in pieces (see PIECE above): 2-opt; the take-over with
    -- Prune at the start of a bite of its own, as before, then Untangle while its pieces fit
    job.first = Refine.frameMs == 0
    while true do
        if job.phase == 1 then
            if Refine.Opt(job, job.opt, deadline) then job.phase = 2 end
            break
        elseif job.phase == 2 then
            if not Refine.TakeOver(job, deadline) then break end
            job.phase = 3
        elseif job.phase == 3 then
            if Refine.Opt(job, job.opt, deadline) then job.phase = 4 end
            break
        else
            break
        end
    end
    local spent = clock() - t0
    Refine.stats.slices = Refine.stats.slices + 1
    if spent > Refine.stats.maxSlice then Refine.stats.maxSlice = spent end
    Refine.frameMs = Refine.frameMs + spent
    if Refine.frameMs > Refine.stats.maxFrame then Refine.stats.maxFrame = Refine.frameMs end
end

-- Prune, as after PlanPath's 2-opt: what follows the kept target from it,
-- or the whole path from you; then Untangle's list, from you, the target
-- fixed. Phase 2. (0.2.4 r2, Codex H-M1) in pieces, each stage going on
-- where the last bite left it: "copy" the list after the start, Prune's
-- passes ("sum" of the lengths and chances, "keep": the same sums in the
-- same order and the same choices as Prune in one go), "fill" Untangle's
-- list. true: done; false: the deadline
function Refine.TakeOver(job, deadline)
    local k = job.take
    if not k then
        k = { stage = "copy", i = 2, path = Refine.Take(2) }
        if job.keep then k.sx, k.sy = job.target.wx, job.target.wy else k.sx, k.sy = job.px, job.py end
        job.take = k
    end
    local clock = Refine.Clock
    local now = clock()
    while k.stage do
        local kind = k.stage
        if not Refine.Fits(job, kind, now, deadline) then return false end
        local steps = Refine.Piece[kind](job, k)
        local t1 = clock()
        Refine.Took(job, kind, steps, t1 - now)
        now = t1
    end
    job.take = nil
    return true
end
Refine.Piece = {}
-- (each piece: its steps from k.i on; at the end of its stage the next one; the number of steps)
function Refine.Piece.copy(job, k)
    local t, path = job.opt.t, k.path
    local first, last = k.i, math.min(#t, k.i + Refine.PIECE - 1)
    for i = first, last do path[#path + 1] = t[i] end
    k.i = last + 1
    if k.i > #t then
        if TUNE.prune <= 0 or #path < 4 then k.stage, k.i = "fill", 1 else k.pass = 1 Refine.PassStart(k) end
    end
    return last - first + 1
end
-- a pass of Prune starts: its sums from the start
function Refine.PassStart(k)
    k.stage, k.i, k.length, k.expected, k.cx, k.cy = "sum", 1, 0, 0, k.sx, k.sy
end
function Refine.Piece.sum(_, k)
    local path = k.path
    local first, last = k.i, math.min(#path, k.i + Refine.PIECE - 1)
    local length, expected, cx, cy = k.length, k.expected, k.cx, k.cy
    for i = first, last do
        local p = path[i]
        length = length + WDist(cx, cy, p.wx, p.wy)
        expected = expected + (p.chance or 1)
        cx, cy = p.wx, p.wy
    end
    k.length, k.expected, k.cx, k.cy = length, expected, cx, cy
    k.i = last + 1
    if k.i > #path then
        if expected <= 0 then
            k.stage, k.i = "fill", 1
        else
            k.limit = TUNE.prune * length / expected
            k.keep, k.removed, k.maxRemove, k.px, k.py = {}, 0, math.floor(#path / 4), k.sx, k.sy
            k.stage, k.i = "keep", 1
        end
    end
    return last - first + 1
end
function Refine.Piece.keep(_, k)
    local path, keep = k.path, k.keep
    local n = #path
    local first, last = k.i, math.min(n, k.i + Refine.PIECE - 1)
    local removed, maxRemove, limit, px, py = k.removed, k.maxRemove, k.limit, k.px, k.py
    for i = first, last do
        local p, nx = path[i], path[i + 1]
        local detour = WDist(px, py, p.wx, p.wy)
        if nx then detour = detour + PDist(p, nx) - WDist(px, py, nx.wx, nx.wy) end
        if removed < maxRemove and i > 1 and detour / math.max(p.chance or 1, 0.01) > limit then
            removed = removed + 1 -- skip it: the next point is reached from px, py
        else
            keep[#keep + 1] = p
            px, py = p.wx, p.wy
        end
    end
    k.removed, k.px, k.py = removed, px, py
    k.i = last + 1
    if k.i > n then
        k.path, k.keep = keep, nil
        if removed == 0 or k.pass == 3 then k.stage, k.i = "fill", 1 else k.pass = k.pass + 1 Refine.PassStart(k) end
    end
    return last - first + 1
end
function Refine.Piece.fill(job, k)
    local u = k.u
    if not u then
        -- (the 2-opt list is copied: Untangle's list is made in its table)
        u = Refine.Take(1)
        u[1] = job.me
        if job.keep then u[2] = job.target end
        k.u, k.base = u, #u
    end
    local path, base = k.path, k.base
    local first, last = k.i, math.min(#path, k.i + Refine.PIECE - 1)
    for i = first, last do u[base + i] = path[i] end
    k.i = last + 1
    if k.i > #path then
        job.opt = { t = u, first = 2, i = 2, improved = false, used = 0, budget = job.budget }
        k.stage = nil
    end
    return last - first + 1
end

-- The improved path replaces the quick one: one change of the line.
-- (0.2.4 r1, Codex H-M1) its work counts from the first step on, also when
-- the order is the same and nothing is drawn.
function Refine.Show(job)
    local t0 = Refine.Clock()
    local run = job.run
    local t = job.opt.t
    local path = job.quick
    Refine.job = nil
    Refine.frame:Hide()
    if t[2] ~= job.target or run.target ~= job.target.node or run.path ~= path then
        Refine.Note(Refine.Clock() - t0)
        return Refine.Drop("the target or the path is another")
    end
    -- written into the quick path's list (the run's path): no new list; the
    -- same order as the quick path: nothing to show again
    local n, old = #t - 1, #path
    local same = n == old
    for i = 1, n do
        if path[i] ~= t[i + 1] then same = false end
        path[i] = t[i + 1]
    end
    for i = old, n + 1, -1 do path[i] = nil end
    if same then
        Refine.stats.done, Refine.stats.same = Refine.stats.done + 1, Refine.stats.same + 1
        Refine.Free(1, 2)
        Refine.Note(Refine.Clock() - t0)
        return
    end
    local length, cx, cy = 0, job.px, job.py
    for _, p in ipairs(path) do
        length = length + WDist(cx, cy, p.wx, p.wy)
        cx, cy = p.wx, p.wy
    end
    run.path, run.length = path, length
    run.zones = CountZones(path)
    run.targetPoint = path[1]
    DrawLine(path, length, job.instance, job.px, job.py)
    Refine.stats.done = Refine.stats.done + 1
    Refine.Free(1, 2)
    Refine.Note(Refine.Clock() - t0)
end
Refine.frame = CreateFrame("Frame")
Refine.frame:Hide()
Refine.frame:SetScript("OnUpdate", Wrap("Route", function() Refine.Step() end))
ns.RouteRefine = function() return Refine end -- (the tests)

---------------------------------------------------------------------------
-- Farm run
---------------------------------------------------------------------------
local function StopRun(silent, summary)
    -- what the run brought: a summary when you stop it (or it gives up),
    -- not when a new run replaces it
    local snapshot = (not silent or summary) and ns.run and ns.RunSnapshot and ns.RunSnapshot()
    -- the saved run goes - unless another character saved it: that one stays
    -- for it (Core.lua takes it up only on its own character)
    local saved = ns.db.activeRun
    if saved and (saved.owner == nil or saved.owner == ns.PlayerKey()) then ns.db.activeRun = nil end
    if ticker then
        ticker:Cancel()
        ticker = nil
    end
    if headTicker then
        headTicker:Cancel()
        headTicker = nil
    end
    ClearLine()
    preview = nil
    if ns.run then
        local wasPlan = ns.run.plan
        -- (0.2.3 lauf-last R1 M1) the store of its points goes now, after the
        -- snapshot above: the run itself may still be held (the run history)
        ns.run.keepPoints = nil
        -- (0.2.4 a2 part B) and the bites of its last plan
        Refine.Drop("the run stopped")
        ns.run = nil
        -- (0.2.4 S1) the run's way along your paths goes with it, in this frame
        if ns.WaysRunChanged then ns.WaysRunChanged() end
        if wasPlan and ns.PlanRunStopped then ns.PlanRunStopped() end
        if ns.UpdateGatherHelp then ns.UpdateGatherHelp("run stop") end
        ClearTargetMarks()
        if not silent then
            ns.Print(L["Run stopped."])
        end
    end
    -- (0.2.3 P3) the run goes into the history of its zone, whether a summary shows or not
    if snapshot and ns.RunHistoryAdd then snapshot.best = ns.RunHistoryAdd(snapshot) end
    if snapshot and ns.ShowRunSummary then ns.ShowRunSummary(snapshot) end
end

-- (Re-)plans the run from the player's current position
-- (0.2.8-perf1) why: what caused it, a word of the caller - read only by /gcr perf on's stand-in for Plan (below)
Plan = function(quick, why)
    local run = ns.run
    if not run then return end
    -- (0.2.4 a2 part B) this plan's mark: the bites of an older plan are dropped
    run.planGen = (run.planGen or 0) + 1
    run.lastTry = time()
    run.planPending = nil

    local px, py, instance = PlayerWorld()
    if not px then return end -- no position right now, retry later

    -- The node list only changes when the database changes: reuse it
    -- (rebuilding thousands of entries on every plan makes the game hitch)
    -- a plan run: what the plan needs now (a change collects the nodes anew)
    if run.plan and ns.PlanRunRefresh then ns.PlanRunRefresh(run) end
    if not run.points or run.pointsDirty or run.pointsInstance ~= instance then
        -- (B3: the run's points kept by node; R1 M1: bound, let go at StopRun;
        -- 0.2.4 a2: only the zones that changed are collected again)
        run.points = CollectRun(run, instance)
        if TUNE.collectCheck then
            -- (the tests) the list a full collect gives, compared point by point
            local whole, c = CollectPoints(run.filter, instance, run.zone, run.quick, true), ns.RouteCollectCheck
            local same = #whole == #run.points
            for i = 1, #whole do
                local a, b = whole[i], run.points[i]
                if not (b and a.node == b.node and a.mapID == b.mapID and a.wx == b.wx and a.wy == b.wy) then same = false break end
            end
            c.checks = c.checks + 1
            if not run.keepPoints.full then c.partial = c.partial + 1 end
            if not same then
                c.bad[#c.bad + 1] = ("%d points collected, a full collect gives %d (%s, %d zones again, %d kept)"):format(#run.points, #whole,
                    run.keepPoints.full and "full" or "zones that changed", run.keepPoints.again, run.keepPoints.kept)
            end
        end
        -- picked zones far apart: the group of neighbouring zones near you.
        -- Chosen once; again on another continent, when you are in a picked
        -- zone outside it (a flight), or when nothing of it is left.
        if not run.zone and not run.quick then
            local here = ns.GetPlayerPos and ns.GetPlayerPos()
            here = here and CITY_ZONE[here] or here
            local function Filter()
                local kept = {}
                for _, p in ipairs(run.points) do
                    if run.groupZones[p.mapID] then kept[#kept + 1] = p end
                end
                return kept
            end
            local stale = not run.groupDone or run.pointsInstance ~= instance
            local kept
            if not stale and run.groupZones then
                if here and not run.groupZones[here] then
                    for _, p in ipairs(run.points) do
                        if p.mapID == here then stale = true break end
                    end
                end
                if not stale then
                    kept = Filter()
                    stale = #kept == 0
                end
            end
            if stale then
                local zones, left = PickGroup(run.points, px, py)
                run.groupZones, run.groupDone = zones or false, true
                local sig
                if zones and left and #left > 0 then
                    local names = {}
                    for i, zone in ipairs(left) do names[i] = ns.GetZoneName(zone) end
                    table.sort(names)
                    sig = table.concat(names, ", ")
                    if sig ~= run.groupSaid then
                        local shown = {}
                        for i = 1, math.min(4, #names) do shown[i] = names[i] end
                        ns.Print((L["Some picked zones are far from here (%s): this run stays near you. Start a run there when you are there."]):format(
                            table.concat(shown, ", ") .. (#names > 4 and ", ..." or "")))
                    end
                end
                run.groupSaid = sig
                kept = zones and Filter() or nil
            end
            if kept then run.points = kept end
        end
        run.pointsDirty, run.pointsInstance = false, instance
        run.importAt = nil -- imports waiting to be taken in are in now
        run.pointsChanged = true
        run.loopDirty = true
    end
    local points = run.points
    run.total = #points
    if run.plan then
        -- A plan run never ends from an empty route or from "nothing you
        -- can gather": its state is worked out from the plan (success,
        -- blocked, waiting, plan unknown) before those two ways - and it
        -- ends itself, once (PlanFarm.lua).
        if not run.weights or run.pointsChanged or time() - (run.weightsAt or 0) > 30 then
            -- what you can gather counts 1, the rest 0: no gold, no skill-ups
            local weights = KindWeights(points, true)
            for key, w in pairs(weights) do weights[key] = w > 0 and 1 or 0 end
            run.weights, run.goal = weights, "plan"
            run.weightsAt, run.pointsChanged = time(), nil
            run.loopDirty = true
        end
        local verdict = ns.PlanRunJudge and ns.PlanRunJudge(run, points, run.weights) or "hold"
        if verdict == "end" then return end -- (it has stopped the run)
        if verdict ~= "go" then
            -- waiting for the bags or the plan: nothing is steered to, nothing ends
            run.target, run.targetPoint, run.path = nil, nil, nil
            ClearLine()
            ClearTargetMarks()
            run.held = true
            return
        end
        run.held = nil
    end
    if #points == 0 then
        ns.Print(run.zone and (L["No matching nodes in "] .. ns.GetZoneName(run.zone) .. ".")
            or L["No matching nodes on this continent (check /gcr zones)."])
        StopRun()
        return
    end
    -- weights change with your skill and prices: refresh now and then
    if not run.weights or run.pointsChanged or time() - (run.weightsAt or 0) > 30 then
        run.weights, run.goal = KindWeights(points)
        run.weightsAt, run.pointsChanged = time(), nil
        run.loopDirty = true
        local any = false
        for _, w in pairs(run.weights) do
            if w > 0 then any = true break end
        end
        if not any then
            ns.Print(L["You can't gather any of these nodes yet (skill too low or profession not learned)."])
            StopRun()
            return
        end
    end

    -- nodes reached a moment ago are still being checked: not open, not new
    run.checkingSet = run.checkingSet or {}
    wipe(run.checkingSet)
    for _, c in ipairs(run.checking) do run.checkingSet[c.node] = true end

    -- (0.2.4 a2 part B) the open points in a list kept from plan to plan:
    -- nothing keeps it after the plan (a plan that plans again returns at once;
    -- 0.2.4 r2: emptied after the plan, see Plan's wrapper)
    local open, now = Refine.Take(3), time()
    for _, p in ipairs(points) do
        if Available(p, run, now, true) then open[#open + 1] = p end
    end
    -- only unlikely points left: better those than standing still
    if #open == 0 then
        for _, p in ipairs(points) do
            if Available(p, run, now, false) then open[#open + 1] = p end
        end
    end

    run.openN = #open -- (0.2.8-perf1: for /gcr perf on, the open points this plan chose from)

    -- Round finished: start a new one, if a node can follow after it
    if #open == 0 and next(run.visited) then
        for _, p in ipairs(points) do
            if not ns.IsOnCooldown(p.node) and not run.checkingSet[p.node] and (run.weights[p.kind] or 1) > 0 then
                wipe(run.visited)
                run.loopSteps = 0
                local msg = (L["Round %d complete, starting round %d."]):format(run.round, run.round + 1)
                -- tiny runs (one zone, one herb) finish rounds quickly: say it only now and then
                if time() - (run.roundSaidAt or 0) >= 120 then
                    ns.Print(msg)
                    run.roundSaidAt = time()
                else
                    ns.Debug(msg)
                end
                run.round = run.round + 1
                return Plan(quick)
            end
        end
    end

    -- Everything on cooldown: wait (CheckArrival retries, and gives up after
    -- WAIT_GIVE_UP). The farm panel counts down to the next expected respawn.
    if #open == 0 then
        run.target, run.targetPoint, run.path = nil, nil, nil
        ClearLine()
        if not run.waiting then
            ns.Print(L["All nodes on the route are on cooldown. Waiting for respawns..."])
            ClearTargetMarks()
        end
        run.waiting = true
        run.waitingSince = run.waitingSince or now
        local soonest
        for _, p in ipairs(points) do
            local untilT = p.node.emptyUntil
            if untilT and untilT > now and (run.weights[p.kind] or 1) > 0 then
                soonest = math.min(soonest or untilT, untilT)
            end
        end
        run.nextRespawn = soonest
        return
    end
    run.waiting, run.waitingSince, run.nextRespawn = nil, nil, nil

    local path, length
    -- (0.2.4 a2 part B) a Smart plan: the quick part here, 2-opt and Untangle in bites after it
    local refine = TUNE.refine and not run.loopMode
    local PathOf = refine and Refine.FastPath or PlanPath
    local kept
    if run.loopMode then
        -- Loop: the fixed round (see above), brought up to date when the
        -- node list or what you can gather changed
        if run.loopDirty or not run.loop then
            UpdateLoop(run, points, px, py)
            run.loopDirty = nil
        end
        path, length = LoopPath(run, open, px, py)
        run.loopIdle = nil
        if #path == 0 then
            -- the round's points are checked or unlikely: unlikely ones of the
            -- round before anything else; all checked: the next round
            local loose, visited, near = {}, false, false
            for _, p in ipairs(points) do
                if run.loopIndex[p.node] then
                    if Available(p, run, now, false) then loose[#loose + 1] = p
                    elseif run.visited[p.node] then visited = true end
                    if not near and WDist(px, py, p.wx, p.wy) <= LOOP_NEAR then near = true end
                end
            end
            if #loose == 0 and visited then
                for _, p in ipairs(points) do
                    if run.loopIndex[p.node] and not ns.IsOnCooldown(p.node) and not run.checkingSet[p.node]
                        and not (p.node.unreachUntil and p.node.unreachUntil > now) and (run.weights[p.kind] or 1) > 0 then
                        loose[#loose + 1] = p
                    end
                end
                if #loose > 0 then
                    wipe(run.visited)
                    run.loopSteps = 0
                    run.round = run.round + 1
                end
            end
            path, length = LoopPath(run, loose, px, py)
            -- the shorter round has nothing right now (all harvested a moment
            -- ago): meanwhile the nearest points of the whole round, the
            -- shorter round stays as it is
            if #path == 0 and run.loopSize and run.loopSize < run.loopN0 then
                local other = {}
                for _, p in ipairs(open) do
                    if run.loopFullSet[p.node] then other[#other + 1] = p end
                end
                if #other > 0 then
                    path, length = PlanPath(other, px, py, QUICK_BUDGET_MS, QUICK_MAX_NODES)
                end
            end
            -- points of the round close by come back: wait for them instead
            -- of planning a new round
            run.loopIdle = #path == 0 and near or nil
        end
        if #path == 0 and #open > 0 and not run.loopIdle then
            -- only points outside the round are open (you rode to another
            -- part of the continent): plan the round fresh from here
            run.loop = nil
            UpdateLoop(run, points, px, py)
            path, length = LoopPath(run, open, px, py)
        end
    else
        -- Keep the node we are heading to: re-plans only reorder what comes after
        -- it. Otherwise a slightly shorter total route can make the arrow jump to
        -- a node behind you while you walk. A new target is picked only when you
        -- reach, harvest or skip the current one.
        local keep
        if run.target then
            for i, p in ipairs(open) do
                if p.node == run.target then
                    keep = table.remove(open, i)
                    break
                end
            end
        end
        kept = keep
        local sx, sy = px, py
        if keep then sx, sy = keep.wx, keep.wy end
        if #open == 0 then
            path, length = {}, 0
        elseif quick then
            path, length = PathOf(open, sx, sy, QUICK_BUDGET_MS, QUICK_MAX_NODES)
        else
            path, length = PathOf(open, sx, sy)
        end
        if keep then
            table.insert(path, 1, keep)
            length = length + WDist(px, py, keep.wx, keep.wy)
        elseif #path > 1 then
            -- New target: never send you far away while a node is much closer
            local nearest, nd = nil, math.huge
            for _, p in ipairs(path) do
                local d = WDist(px, py, p.wx, p.wy)
                if d < nd then nearest, nd = p, d end
            end
            local fd = WDist(px, py, path[1].wx, path[1].wy)
            if nearest ~= path[1] and fd > nd * 2.5 and fd - nd > 150 then
                for i, p in ipairs(open) do
                    if p == nearest then table.remove(open, i) break end
                end
                path, length = PathOf(open, nearest.wx, nearest.wy, quick and QUICK_BUDGET_MS or nil, quick and QUICK_MAX_NODES or nil)
                table.insert(path, 1, nearest)
                length = length + nd
            end
        end
        -- walked off for something else (a quest...): don't point back at the
        -- node you just left behind; it comes later in the path
        if not keep and #path > 1 and run.avoidFirst and path[1].node == run.avoidFirst
            and time() < (run.avoidUntil or 0) then
            table.insert(path, table.remove(path, 1))
            length = 0
            local cx, cy = px, py
            for _, p in ipairs(path) do
                length = length + WDist(cx, cy, p.wx, p.wy)
                cx, cy = p.wx, p.wy
            end
        end
    end
    if not refine and not run.loopMode and #path >= 3 then
        Untangle(path, px, py, quick and QUICK_BUDGET_MS or nil)
        length = 0
        local cx, cy = px, py
        for _, p in ipairs(path) do
            length = length + WDist(cx, cy, p.wx, p.wy)
            cx, cy = p.wx, p.wy
        end
    end
    if #path == 0 then
        -- nothing to ride to right now: wait (CheckArrival retries)
        run.target, run.targetPoint, run.path = nil, nil, nil
        run.waitingSince = run.waitingSince or time()
        ClearLine()
        ClearTargetMarks()
        return
    end
    run.path, run.length, run.instance = path, length, instance
    run.planX, run.planY = px, py
    run.zones = CountZones(path)

    local first = path[1]
    if run.target ~= first.node then
        run.target, run.targetPoint = first.node, first
        run.targetBest = WDist(px, py, first.wx, first.wy)
        run.progressBest, run.stuckFor, run.movedSince = run.targetBest, 0, 0
        MarkTarget(first.mapID, first.node)
    else
        run.targetPoint = first
    end
    run.mapID = first.mapID
    DrawLine(path, length, instance, px, py)
    if refine then Refine.Start(run, path, kept, px, py, instance, quick) end
end
-- (0.2.4 a2 part B) a plan's own work counts for the planning work of its frame
do
    local body = Plan
    Plan = function(quick, why)
        Refine.depth = Refine.depth + 1
        local t0 = Refine.depth == 1 and Refine.Clock()
        local ok, err = pcall(body, quick)
        -- (0.2.4 r2, Codex H-N1) the open points are the plan's own: nothing keeps them after it
        if t0 then
            Refine.Free(3, 3)
            Refine.Note(Refine.Clock() - t0)
        end
        Refine.depth = Refine.depth - 1
        if not ok then error(err, 0) end
    end
end

---------------------------------------------------------------------------
-- (0.2.8-perf1) /gcr perf on: the re-plan in its parts
--   Order of 05.12.2026 (the concept "Smart-Neuplanung in Portionen", step 1;
--   Codex' check of it): before anything of the re-plan is cut into pieces,
--   the game says where its time goes. For the minute of /gcr perf on:
--   - each plan by what caused it (Plan's callers name it: start, arrival,
--     harvest - the 0.3 s timer after one -, moved, skip, ...): how many, the
--     run's points, the open ones, the path's length; the time it reckoned
--     and the time it drew (the line taken off and drawn: ClearLine,
--     DrawLine), each as mean and longest; the calls into the map libraries
--     (HereBeDragons and its pins - every call of this file) and their time;
--   - the improvement after it (Refine.Step), booked to the plan that made
--     its job: its frames, their time, the longest one, what it drew at its end;
--   - (perf2) a Loop round's size reckoned anew (LoopAdapt: the fit over the
--     passes, and LoopSetSize with its 2-opt when the size changes) under
--     "loop", apart from the plan that follows a change; a route preview
--     (PreviewRoute) under "preview";
--   - the line's world map dots that come in later frames (ns.RouteRound.Work),
--     a line drawn without a plan (a redraw); (0.2.9-l3) in "line dots in
--     later frames" also the minimap's dots of the line (since 0.2.8-linie10
--     in portions), the world map's job of a style of dots and its old dots
--     taken off (since 0.2.9-l1) - every frame with such work one frame;
--   - the frame with the most of all this, in its parts, and how long the
--     client's frame lasted in which that work fell (from a frame's GetTime()
--     to the next one's) - per cause the longest such frame too.
--   Off, nothing of it runs: the functions and the two libraries are the ones
--   of before. On, measuring ones stand in their places (Plan, DrawLine,
--   ClearLine, Refine.Step, ns.RouteRound.Work, HBD, HBDPins) until the minute
--   is over. The clock is the bites' (Refine.Clock). Not in it: the line's
--   head while you ride (UpdateHead), Ways.lua's own work and library calls.
--   The run's tick apart from this (CheckArrival: the passes of a Loop round,
--   the checks of a node reached) stays in the line's "Route".
--   The measuring itself costs: two looks at the clock per library call.
--   (perf2, Codex' check of perf1) A harvest's plan is named "harvest" also
--   when the node's change asked for the timer first; the size check of a Loop
--   round is measured; a plan that ends before it looked at the open points is
--   counted as "ended early" and gives no points, and the improvement is
--   booked by its job, not by the last plan; the line dots of later frames are
--   counted by frames.
---------------------------------------------------------------------------
do
    local P = { on = false, depth = 0, drawDepth = 0, drawAcc = 0, calls = 0, callMs = 0, books = {}, frame = {}, worst = {} }
    local real = {}
    local ORDER = { "start", "arrival", "harvest", "moved", "skip", "nodes", "import", "unreachable", "left", "wait", "loop",
        "bonus", "goal", "mode", "line", "replan", "preview", "other" }
    local function Clock() return Refine.Clock() end

    -- a library seen through a counter: each call counted, its time summed
    local function Counted(t0, ...)
        P.calls = P.calls + 1
        P.callMs = P.callMs + (Clock() - t0)
        return ...
    end
    local function Proxy(lib)
        return lib and setmetatable({}, { __index = function(t, k)
            if type(lib[k]) ~= "function" then return lib[k] end
            local fn = function(_, ...) return Counted(Clock(), lib[k](lib, ...)) end
            rawset(t, k, fn)
            return fn
        end })
    end

    local function Book(why)
        local b = P.books[why]
        if not b then
            b = { n = 0, whole = 0, early = 0, collected = 0, points = 0, open = 0, path = 0, calc = 0, calcMax = 0, draw = 0, drawMax = 0,
                calls = 0, callsMax = 0, callMs = 0, callMsMax = 0, impN = 0, imp = 0, impMax = 0, impDraw = 0, len = 0,
                sizeN = 0, sizeChanged = 0, size = 0, sizeMax = 0 }
            P.books[why] = b
        end
        return b
    end

    -- the frame now is over: the one with the most work stays; the client's frame it fell in, per cause the longest
    local function Close()
        local f = P.frame
        if not f.at then return end
        for _, why in ipairs(f.whys) do
            local b = Book(why)
            if f.len and f.len > b.len then b.len = f.len end
        end
        local sum = f.calc + f.draw + f.improve + f.dots
        if sum > (P.worst.sum or -1) then
            local w = P.worst
            w.sum, w.calc, w.draw, w.improve, w.dots, w.len = sum, f.calc, f.draw, f.improve, f.dots, f.len
            w.why = f.whys[1] and table.concat(f.whys, "+") or "no plan"
        end
        f.at = nil
    end
    -- work of this frame (a frame = one GetTime() value, as for the bites)
    local function Frame(kind, ms, why)
        local now, f = GetTime(), P.frame
        if f.at ~= now then
            -- (no look of the watching frame since: now is the frame right after it)
            if f.at and not f.len and (P.tick or 0) <= f.at then f.len = (now - f.at) * 1000 end
            Close()
            f.at, f.calc, f.draw, f.improve, f.dots, f.len, f.whys = now, 0, 0, 0, 0, nil, {}
        end
        f[kind] = f[kind] + ms
        if why then
            local has = false
            for _, w in ipairs(f.whys) do if w == why then has = true end end
            if not has then f.whys[#f.whys + 1] = why end
        end
    end

    -- the line taken off or drawn: its time, once (DrawLine clears first)
    local function Drawing(body)
        return function(...)
            if P.drawDepth > 0 then return body(...) end
            P.drawDepth = 1
            local t0 = Clock()
            local ok, err = pcall(body, ...)
            local ms = Clock() - t0
            P.drawDepth = 0
            P.drawAcc = P.drawAcc + ms
            if P.depth == 0 then
                -- not in a plan nor in its improvement: a redraw of its own (the options, the world map, a stop)
                P.redrawN, P.redraw = P.redrawN + 1, P.redraw + ms
                if ms > P.redrawMax then P.redrawMax = ms end
                Frame("draw", ms)
            end
            if not ok then error(err, 0) end
        end
    end

    local function MeasuredPlan(quick, why)
        if P.depth > 0 or not ns.run then return real.Plan(quick) end
        why = why or "other"
        P.depth = 1
        local d0, c0, m0 = P.drawAcc, P.calls, P.callMs
        -- (perf2) the numbers of the plan before are not this one's: a plan that ends before it looked at the open
        -- points (no position, a plan run on hold) leaves none; the points collected anew or not
        local before = ns.run
        local dirty = not before.points or before.pointsDirty
        before.openN = nil
        local t0 = Clock()
        local ok, err = pcall(real.Plan, quick)
        local total = Clock() - t0
        P.depth = 0
        local draw = P.drawAcc - d0
        local calc = math.max(0, total - draw)
        local calls, callMs = P.calls - c0, P.callMs - m0
        local run, b = ns.run, Book(why)
        b.n = b.n + 1
        if run == before and run.openN then
            b.whole = b.whole + 1
            b.points = b.points + (run.total or 0)
            b.open = b.open + run.openN
            b.path = b.path + (run.path and #run.path or 0)
            if dirty then b.collected = b.collected + 1 end
        else
            b.early = b.early + 1
        end
        b.calc, b.draw, b.calls, b.callMs = b.calc + calc, b.draw + draw, b.calls + calls, b.callMs + callMs
        if calc > b.calcMax then b.calcMax = calc end
        if draw > b.drawMax then b.drawMax = draw end
        if calls > b.callsMax then b.callsMax = calls end
        if callMs > b.callMsMax then b.callMsMax = callMs end
        -- (its improvement is booked to it: by the job it made - a plan that made none leaves the job of before, and
        -- that job's last steps, with the plan it came from)
        local job = Refine.job
        if job and run and job.run == run and job.gen == run.planGen then P.job, P.jobWhy = job, why end
        Frame("calc", calc, why)
        Frame("draw", draw)
        if not ok then error(err, 0) end
    end

    local function MeasuredStep()
        if P.depth > 0 or not Refine.job then return real.Step() end
        local why = Refine.job == P.job and P.jobWhy or "other"
        P.depth = 1
        local d0 = P.drawAcc
        local t0 = Clock()
        local ok, err = pcall(real.Step)
        local total = Clock() - t0
        P.depth = 0
        local draw = P.drawAcc - d0
        local calc = math.max(0, total - draw)
        local b = Book(why)
        -- (its frames: one GetTime() value each, however often the work frame is called in it)
        local now = GetTime()
        if b.impAt ~= now then b.impAt, b.impN, b.impCur = now, b.impN + 1, 0 end
        b.imp, b.impDraw, b.impCur = b.imp + calc, b.impDraw + draw, b.impCur + calc + draw
        if b.impCur > b.impMax then b.impMax = b.impCur end
        Frame("improve", calc, why)
        Frame("draw", draw)
        if not ok then error(err, 0) end
    end

    -- the line's work that waits for a later frame (inside a drawing it is the drawing's): the world map's dots, the
    -- minimap's (0.2.8-linie10), the world map's job and its old dots (0.2.9-l1) - all that RouteRound.Busy names
    local function MeasuredWork()
        if P.depth > 0 or P.drawDepth > 0 then return real.Work() end
        local RR = ns.RouteRound
        -- ((0.2.9-l3, Codex' M1 of l2) any work of the line, not the world map's queued dots alone: with the world map
        -- closed the minimap's portions were 0 frames, their time summed into one "longest" frame)
        local waiting = RR.Busy()
        local t0 = Clock()
        local ok, err = pcall(real.Work)
        local ms = Clock() - t0
        -- (perf2) its frames: one GetTime() value with work waiting each, however often it is called in it
        -- ((0.2.9-l3) a new GetTime() begins a frame of its own also when nothing waits: the time of a frame is never
        -- added to one before it)
        local now = GetTime()
        if P.dotsAt ~= now then P.dotsAt, P.dotsCur, P.dotsHad = now, 0, false end
        if waiting and not P.dotsHad then P.dotsHad, P.dotsN = true, P.dotsN + 1 end
        P.dots, P.dotsCur = P.dots + ms, P.dotsCur + ms
        if P.dotsCur > P.dotsMax then P.dotsMax = P.dotsCur end
        Frame("dots", ms)
        if not ok then error(err, 0) end
    end

    -- (perf2, Codex' M2 of perf1) a Loop round's size reckoned anew - outside Plan, before the plan that follows a
    -- change: the fit over the passes, and the round ordered anew (LoopSetSize, its closed 2-opt) when it changes
    -- (perf3, Codex' R2-M2 of perf2) only a fit that runs: the check that returns at once - a Loop just started, too
    -- few passes yet - reckons nothing and is not counted (it said "reckoned 1 times ... 0.00 ms", and it would pull
    -- the mean of a real fit down)
    local function MeasuredAdapt(run)
        if P.depth > 0 or not LoopAdaptDue(run) then return real.LoopAdapt(run) end
        P.depth = 1
        local d0 = P.drawAcc
        local t0 = Clock()
        local ok, changed = pcall(real.LoopAdapt, run)
        local total = Clock() - t0
        P.depth = 0
        local ms = math.max(0, total - (P.drawAcc - d0))
        local b = Book("loop")
        b.sizeN, b.size = b.sizeN + 1, b.size + ms
        if ok and changed then b.sizeChanged = b.sizeChanged + 1 end
        if ms > b.sizeMax then b.sizeMax = ms end
        Frame("calc", ms, "loop")
        if not ok then error(changed, 0) end
        return changed
    end
    -- (perf2) a route preview: reckoned and drawn in one go, no run's plan
    local function MeasuredPreview(...)
        if P.depth > 0 then return real.Preview(...) end
        P.depth = 1
        local d0, c0, m0 = P.drawAcc, P.calls, P.callMs
        local t0 = Clock()
        local ok, err = pcall(real.Preview, ...)
        local total = Clock() - t0
        P.depth = 0
        local draw = P.drawAcc - d0
        local calc = math.max(0, total - draw)
        local calls, callMs = P.calls - c0, P.callMs - m0
        local b = Book("preview")
        b.n, b.early = b.n + 1, b.early + 1 -- (no run: no points of one)
        b.calc, b.draw, b.calls, b.callMs = b.calc + calc, b.draw + draw, b.calls + calls, b.callMs + callMs
        if calc > b.calcMax then b.calcMax = calc end
        if draw > b.drawMax then b.drawMax = draw end
        if calls > b.callsMax then b.callsMax = calls end
        if callMs > b.callMsMax then b.callMsMax = callMs end
        Frame("calc", calc, "preview")
        Frame("draw", draw)
        if not ok then error(err, 0) end
    end

    local function Stop()
        if not P.on then return end
        P.on = false
        Plan, DrawLine, ClearLine, HBD, HBDPins = real.Plan, real.DrawLine, real.ClearLine, real.HBD, real.HBDPins
        Refine.Step, ns.RouteRound.Work = real.Step, real.Work
        LoopAdapt = real.LoopAdapt
        if ns.PreviewRoute == MeasuredPreview then ns.PreviewRoute = real.Preview end
        if P.watch then P.watch:Hide() end
        P.job, P.jobWhy = nil, nil -- (perf3, Codex: the last measured job, and its run, are let go)
    end
    local function Start()
        Stop()
        wipe(P.books)
        P.depth, P.drawDepth, P.drawAcc, P.calls, P.callMs, P.job, P.jobWhy = 0, 0, 0, 0, 0, nil, nil
        P.redrawN, P.redraw, P.redrawMax, P.dotsN, P.dots, P.dotsMax, P.dotsAt, P.dotsCur = 0, 0, 0, 0, 0, 0, nil, 0
        P.dotsHad = false
        P.frame.at, P.worst.sum, P.tick, P.frames, P.t0 = nil, nil, nil, 0, GetTime()
        real.Plan, real.DrawLine, real.ClearLine, real.HBD, real.HBDPins = Plan, DrawLine, ClearLine, HBD, HBDPins
        real.Step, real.Work = Refine.Step, ns.RouteRound.Work
        Plan, DrawLine, ClearLine = MeasuredPlan, Drawing(real.DrawLine), Drawing(real.ClearLine)
        HBD, HBDPins = Proxy(real.HBD), Proxy(real.HBDPins)
        Refine.Step, ns.RouteRound.Work = MeasuredStep, MeasuredWork
        real.LoopAdapt, real.Preview = LoopAdapt, ns.PreviewRoute
        LoopAdapt, ns.PreviewRoute = MeasuredAdapt, MeasuredPreview
        -- the client's frames: how long the one with a plan's work lasted, how long a frame lasts here
        if not P.watch then
            P.watch = CreateFrame("Frame")
            P.watch:SetScript("OnUpdate", function()
                local now, f = GetTime(), P.frame
                if P.tick ~= now then P.frames = P.frames + 1 end
                if f.at and f.at ~= now and not f.len and (P.tick or 0) <= f.at then f.len = (now - f.at) * 1000 end
                P.tick = now
            end)
        end
        P.watch:Show()
        P.on = true
    end

    local function Result()
        local f = P.frame
        if f.at and not f.len and GetTime() ~= f.at and (P.tick or 0) <= f.at then f.len = (GetTime() - f.at) * 1000 end
        Close()
        local parts = {}
        for _, why in ipairs(ORDER) do
            local b = P.books[why]
            if b and (b.n > 0 or b.impN > 0 or b.sizeN > 0) then
                local n, s = math.max(1, b.n), ("%s %dx: "):format(why, b.n)
                if b.whole > 0 then
                    s = s .. ("points %.0f, open %.0f, path %.0f, "):format(b.points / b.whole, b.open / b.whole, b.path / b.whole)
                    if b.collected > 0 then s = s .. ("points collected anew in %d, "):format(b.collected) end
                end
                if b.early > 0 and why ~= "preview" then s = s .. ("%d ended early, "):format(b.early) end
                if b.n > 0 then
                    s = s .. ("calc %.2f/%.2f ms, draw %.2f/%.2f ms, map calls %.0f/%d (%.2f/%.2f ms of calc and draw)"):format(b.calc / n, b.calcMax,
                        b.draw / n, b.drawMax, b.calls / n, b.callsMax, b.callMs / n, b.callMsMax)
                else
                    s = s .. "no plan"
                end
                -- (the round's size reckoned anew: before the plan that follows a change, not in its calc)
                if b.sizeN > 0 then
                    s = s .. (", round size reckoned %d times (%d changed it) %.2f/%.2f ms"):format(b.sizeN, b.sizeChanged, b.size / b.sizeN, b.sizeMax)
                end
                if b.impN > 0 then
                    s = s .. (", improvement %d frames %.2f ms (longest %.2f, drawing %.2f)"):format(b.impN, b.imp + b.impDraw, b.impMax, b.impDraw)
                elseif b.n > 0 then
                    s = s .. ", no improvement"
                end
                if b.n > 0 or b.sizeN > 0 then
                    s = s .. (b.len > 0 and (", its longest frame %.1f ms"):format(b.len) or ", its frame not seen")
                end
                parts[#parts + 1] = s
            end
        end
        local seconds = math.max(0, GetTime() - (P.t0 or GetTime()))
        local w = P.worst
        local worst = "no work"
        if w.sum and w.sum > 0 then
            worst = ("%.2f ms (%s: calc %.2f, draw %.2f, improvement %.2f, line dots %.2f; the client's frame %s)"):format(w.sum, w.why, w.calc,
                w.draw, w.improve, w.dots, w.len and ("%.1f ms"):format(w.len) or "not seen")
        end
        return ("re-plan (mean/longest per plan): %s; line dots in later frames: %d frames %.2f ms (longest %.2f); redraws without a plan: %d, %.2f ms (longest %.2f); costliest frame of this work %s; frames of the client: %d, mean %.1f ms"):format(
            parts[1] and table.concat(parts, " || ") or "no plan in this time", P.dotsN or 0, P.dots or 0, P.dotsMax or 0, P.redrawN or 0, P.redraw or 0,
            P.redrawMax or 0, worst, P.frames or 0, (P.frames or 0) > 0 and seconds * 1000 / P.frames or 0)
    end

    -- Perf.lua: (true) the minute starts; () its piece of the line, and the measuring ends
    ns.RoutePlanPerf = function(start)
        if start then return Start() end
        if not P.on then return "re-plan: not measured" end
        local line = Result()
        Stop()
        return line
    end
    ns.RoutePlanPerfState = function() return P end -- (the tests)
end

-- Re-plan a moment later (several changes in a row only cause one plan)
-- Spots from other players come in bursts (a zone answer is about 25
-- messages, 1.2 s apart). One this run can't use (another continent, type
-- or zone) changes nothing for it; the others are taken in together, at the
-- latest IMPORT_BUNDLE seconds after the first, however long the stream goes
-- on. Stored and shown on the map either way.
local IMPORT_BUNDLE = 10
local function ImportFor(run, mapID, node)
    if run.pointsInstance and mapID then
        if not (ZoneTaken(mapID, run.zone) and NodeTaken(node, mapID, run.filter, run.quick)) then return end
        local wx, _, inst = WorldPos(node, mapID)
        if not wx or inst ~= run.pointsInstance then return end
    end
    if run.importAt then return end
    run.importAt = time()
    C_Timer.After(IMPORT_BUNDLE, function()
        if ns.run ~= run or not run.importAt then return end -- stopped, or taken in meanwhile
        run.importAt = nil
        run.pointsDirty = true
        Plan(true, "import")
    end)
end

local function RequestPlan(kind, mapID, node)
    local run = ns.run
    if run and kind == "add" and node and node.source == "sync" then
        ImportFor(run, mapID, node)
        return
    end
    -- the node list changes when nodes are added or removed, not when one is
    -- harvested or nudged a little ("update", "harvest") - unless it is the
    -- target: a guess from the minimap can move a good bit with a new look
    if run and ((kind ~= "update" and kind ~= "harvest") or (node and node == run.target)) then
        run.pointsDirty = true
        -- the whole list changed (zones picked in the Zones tab), or a zone's known
        -- spawn points came in ("zone", 0.2.2 W3 - before it said nothing): choose the group again
        if not kind or kind == "zone" then run.groupDone = nil end
    end
    if run and not run.planPending then
        run.planPending = true
        -- (0.2.8-perf1/perf2) what asked for it, for /gcr perf on: a harvest, or the node list. The recorder tells of
        -- the node first ("update" or "add") and of the harvest after it: a harvest that comes while the timer waits
        -- names its plan (below) - Codex' M1 of perf1: seven harvests, none under "harvest"
        -- (perf3, Codex' R2-M1 of perf2) each timer its own cause: a plan at once (a skip, a goal changed) takes the
        -- mark off while this timer still waits, and the next change starts a second one - with one field of the run
        -- for both, a harvest named both. run.planReq is the timer started last, the one a harvest belongs to.
        local req = { why = kind == "harvest" and "harvest" or "nodes" }
        run.planReq = req
        C_Timer.After(0.3, function() Plan(true, req.why) end) -- quick: no hitch while you loot
    elseif run and kind == "harvest" and run.planReq then
        run.planReq.why = "harvest"
    end
end

-- A node went out of what routes may use or came back (parked by Sync.lua):
-- the node list is collected again with the next plan
ns.RouteNodeListChanged = function()
    if ns.run then
        -- (0.2.4 a2) parked or back: what a node's zone count does not say - all again
        ns.run.pointsDirty, ns.run.collectFull = true, true
    end
end

-- Found empty: out for a short while, then its chance comes back slowly.
-- mode "full": the point also learns that it was empty (see Chance), and a
--   node only others reported counts towards self-healing (Sync.lua)
-- mode "learn": learns, no self-healing (skipped by you: says little)
-- mode "rest": only the short rest (passed by on the way, or in combat:
--   you may simply not have stopped for it)
-- at: { wx, wy, inst } of the spot (self-healing counts one visit per stay there)
-- Experiment (O1): a point learns "empty" once per stay too. Standing there,
-- the route checks it again after every rest; that is not a visit of its
-- own (see learnStays). Returns true when the point learned something.
MarkEmpty = function(n, why, mode, at)
    n.upAt = nil -- seen on the minimap, but gone by now
    if ns.IsOnCooldown(n) then return end
    mode = mode or "full"
    if mode == "rest" then
        n.emptyUntil = time() + TUNE.emptyRest
        ns.Debug(("%s passed without harvest (%s): short rest only"):format(n.name, why))
        return
    end
    if n.learnStay then
        -- the same stay as the last empty visit it learned from: rest only
        n.emptyUntil = time() + TUNE.emptyRest
        learnStays[n] = true
        if mode == "full" and ns.SyncSelfHeal and ns.SyncSelfHeal(n, at) then return end
        ns.Debug(("%s still empty (%s): the same stay, rest only, nothing learned"):format(n.name, why))
        return
    end
    if at and at.wx then
        n.learnStay = { wx = at.wx, wy = at.wy, inst = at.inst }
        learnStays[n] = true
    end
    n.emptyStreak = (n.emptyStreak or 0) + 1
    n.misses = (n.misses or 0) + 1
    if (n.hits or 0) + n.misses > LEARN_WINDOW then
        n.hits, n.misses = (n.hits or 0) * 0.9, n.misses * 0.9
    end
    n.emptyAt = time()
    n.emptyUntil = time() + TUNE.emptyRest
    -- only shared by others and never there: it is parked (Sync.lua)
    if mode == "full" and ns.SyncSelfHeal and ns.SyncSelfHeal(n, at) then return true end
    ns.Debug(("%s was empty (%s, %dx in a row, chance in 10 min %d%%)"):format(n.name, why, n.emptyStreak,
        Chance(n, time() + 600) * 100))
    return true
end

-- Every check of a run: gone from the spot of a learned empty visit
-- (further than LeaveYards, like self-healing) = its next visit learns again
local function NoteLearnLeave(leave)
    if not next(learnStays) then return end
    local px, py, inst = HBD:GetPlayerWorldPosition()
    if not px then return end
    for n in pairs(learnStays) do
        local s = n.learnStay
        if not s or s.inst ~= inst or (px - s.wx) ^ 2 + (py - s.wy) ^ 2 > leave * leave then
            n.learnStay, learnStays[n] = nil, nil
        end
    end
end

-- A harvest that tells a reached node was there: the node itself, or one of
-- its kind close by (the same herb under two records). Another kind nearby
-- (a Peacebloom next to an empty Earthroot spot, a vein) says nothing about it.
local function HarvestFor(c, harvests)
    local kind = ns.KindKey(c.node)
    for _, h in ipairs(harvests) do
        if h.t >= c.at - 2 and (h.node == c.node or (h.kind == kind and WDist(h.wx, h.wy, c.wx, c.wy) <= EMPTY_NEAR)) then
            return h
        end
    end
end

-- A harvest of the node's type close by since arriving (any kind), or with
-- onlyUncertain a gather that succeeded but was not booked (no own loot)
local function NearOfType(c, harvests, onlyUncertain)
    for _, e in ipairs(harvests) do
        if e.t >= c.at - 2 and (not onlyUncertain or e.uncertain)
            and (e.node and e.node.type or e.type) == c.node.type
            and WDist(e.wx, e.wy, c.wx, c.wy) <= EMPTY_NEAR then
            return e
        end
    end
end

-- A gather of this type started close to the node a moment ago and is not
-- done yet (cast or loot still running): its result decides. Old ones count
-- no more, so a lost cast event never blocks the check.
local function GatheringAt(c)
    local p = ns.pending
    if not (p and not p.done and p.type == c.node.type and p.mapID and p.sentAt) then return end
    if GetTime() - p.sentAt > GATHER_WAIT then return end
    local wx, wy = HBD:GetWorldCoordinatesFromZone(p.x, p.y, p.mapID)
    local d = wx and WDist(wx, wy, c.wx, c.wy)
    if d and d <= EMPTY_NEAR then return d, GetTime() - p.sentAt end
end

-- the visit log (VisitLog.lua, /gcr visitlog): only writes the check down
local function VisitNote(c, result)
    if ns.VisitLogVisit then ns.VisitLogVisit(c, result) end
end

local function PointText(n, mapID)
    return ("%s [%s] map %s %.1f,%.1f"):format(n.name, tostring(n.id), tostring(mapID), (n.x or 0) * 100, (n.y or 0) * 100)
end

-- Nodes we reached a moment ago: no harvest close by = nothing was there.
-- Mark them empty so later rounds don't send you back right away. Also
-- while the run has no target (waiting for respawns): the checks still
-- come due, and a point that stays "being checked" blocks the next round.
local function CheckPending(run)
    local fighting = UnitAffectingCombat and UnitAffectingCombat("player")
    local debug = ns.db.debug
    for i = #run.checking, 1, -1 do
        local c = run.checking[i]
        if fighting then c.combat = true end
        if time() - c.at >= EMPTY_GRACE then
            local h = HarvestFor(c, run.harvests)
            local gd, gt = GatheringAt(c)
            if not h and gd then
                -- still gathering it: wait for the result (at most GATHER_WAIT)
                if debug and not c.waitSaid then
                    c.waitSaid = true
                    ns.Debug(("check %s: still gathering %d yd away (started %.1f s ago): waiting"):format(
                        PointText(c.node, c.mapID), gd, gt))
                end
            else
                table.remove(run.checking, i)
                if h then
                    VisitNote(c, "harvested")
                    if debug then
                        ns.Debug(("check %s: harvested (%s, %d yd, %d s after arriving)"):format(PointText(c.node, c.mapID),
                            h.node == c.node and "this node" or h.node.name, WDist(h.wx, h.wy, c.wx, c.wy), h.t - c.at))
                    end
                elseif not c.node.id then
                    VisitNote(c, "unclear")
                    -- a point without identity (an old "Unknown Herb"): what it is
                    -- is not known, so it learns nothing either way. A harvest of
                    -- its type close by only keeps it from being called empty.
                    local near = NearOfType(c, run.harvests)
                    if near then
                        if debug then
                            ns.Debug(("check %s: no identity; %s %d yd away: not empty, nothing learned"):format(
                                PointText(c.node, c.mapID), near.node and (near.node.name .. " harvested") or "a gather without loot",
                                WDist(near.wx, near.wy, c.wx, c.wy)))
                        end
                    else
                        if debug then
                            ns.Debug(("check %s: no identity and no %s harvest within %d yd: short rest only, nothing learned"):format(
                                PointText(c.node, c.mapID), tostring(c.node.type), EMPTY_NEAR))
                        end
                        MarkEmpty(c.node, L["nothing harvested"], "rest")
                    end
                elseif NearOfType(c, run.harvests, true) then
                    VisitNote(c, "unclear")
                    -- a gather of its type close by succeeded but could not be
                    -- booked (no loot of its own): not judged, nothing learned
                    if debug then
                        local u = NearOfType(c, run.harvests, true)
                        ns.Debug(("check %s: a %s gather without loot %d yd away: not judged, nothing learned"):format(
                            PointText(c.node, c.mapID), tostring(c.node.type), WDist(u.wx, u.wy, c.wx, c.wy)))
                    end
                else
                    if debug then
                        -- the last harvest of its kind before arriving (another record of the same herb?)
                        local kind, before = ns.KindKey(c.node), ""
                        for _, e in ipairs(run.harvests) do
                            if e.kind == kind and e.t < c.at - 2 then
                                before = (", last one of its kind %d yd away, %d s before arriving"):format(
                                    WDist(e.wx, e.wy, c.wx, c.wy), c.at - e.t)
                            end
                        end
                        ns.Debug(("check %s: no harvest of its kind within %d yd since arriving %d s ago (%s, %s%s)"):format(
                            PointText(c.node, c.mapID), EMPTY_NEAR, time() - c.at, c.target and "target" or "passed by",
                            c.combat and "combat" or "no combat", before))
                    end
                    VisitNote(c, c.target and "empty" or "passed")
                    local mode = (c.target and not c.combat) and "full" or "rest"
                    local learned = MarkEmpty(c.node, L["nothing harvested"], mode, { wx = c.wx, wy = c.wy, inst = run.instance })
                    if mode == "full" and learned then
                        run.emptied = run.emptied or {}
                        run.emptied[c.node] = time()
                    end
                end
            end
        end
    end
end

-- Self-healing (Sync.lua) counts one empty visit per stay at a spot. Gone
-- from it = further than twice the larger of the arrival radius ("Next node
-- at") and the empty check radius: moving about at the spot, also right at
-- the edge of those circles, is still the same stay.
local function LeaveYards()
    return 2 * math.max(ns.ArriveDistance(), EMPTY_NEAR)
end

local function CheckArrival()
    local run = ns.run
    if not run then return end
    if ns.SyncNoteWhere then ns.SyncNoteWhere(PlayerWorld, LeaveYards()) end
    NoteLearnLeave(LeaveYards())

    -- put on gloves or drank Goldthorn Tea: other nodes are in reach now
    if time() - (run.skillCheckAt or 0) >= SKILL_CHECK then
        run.skillCheckAt = time()
        local sig = BonusSignature()
        if run.bonusSig and sig ~= run.bonusSig then
            run.bonusSig = sig
            run.weights = nil
            Plan(true, "bonus")
            return
        end
        run.bonusSig = sig
    end

    if not run.target then
        CheckPending(run)
        if run.waitingSince and time() - run.waitingSince >= WAIT_GIVE_UP then
            ns.Print(L["Nothing to farm for 10 minutes: run stopped. Start it again any time."])
            StopRun(true, true)
            return
        end
        if time() - (run.lastTry or 0) >= WAIT_RETRY then
            Plan(true, "wait")
        end
        return
    end

    -- Time spent farming per zone (for "Best place to farm")
    if ns.CountFarmTime then
        ns.CountFarmTime(ns.GetPlayerPos(), run.filter, TICK)
    end

    local px, py, instance = PlayerWorld()
    if not px or instance ~= run.instance or not run.path then return end

    -- Walking away from the target (questing, a detour): pick a new one
    -- instead of pointing back all the time
    local tp = run.targetPoint
    local step = run.lastX and WDist(px, py, run.lastX, run.lastY) or 0
    run.lastX, run.lastY = px, py
    local jumped = step > TELEPORT_YARDS -- hearthstone, portal, a flight: not walking
    if not jumped then run.movedSince = (run.movedSince or 0) + step end
    -- riding speed (for the length of a round in minutes)
    if not jumped and step >= STUCK_STEP * TICK then
        run.rideDist, run.rideTime = (run.rideDist or 0) + step, (run.rideTime or 0) + TICK
    end
    if run.loopMode and run.loopPts then
        if not jumped then LoopPasses(run, px, py) end
        if time() - (run.adaptAt or 0) >= TUNE.loopAdaptEvery then
            run.adaptAt = time()
            if LoopAdapt(run) then
                Plan(true, "loop")
                return
            end
        end
    end
    if step >= STUCK_STEP * TICK and not jumped then run.lastMoveAt = time() end
    if tp and run.target then
        local d = WDist(px, py, tp.wx, tp.wy)
        -- moving, but not getting closer: a cliff or water is in the way
        -- (not while fighting, dead or on a flight: that movement says nothing)
        local busy = (UnitAffectingCombat and UnitAffectingCombat("player"))
            or (UnitIsDeadOrGhost and UnitIsDeadOrGhost("player")) or (UnitOnTaxi and UnitOnTaxi("player"))
        -- Stuck = walking around for a while, always about as far away as at
        -- best: running along a cliff, up and down a waterfall. Standing still
        -- doesn't count, and walking away (a quest) is the detour below.
        if busy or jumped or not run.progressBest or d < run.progressBest - PROGRESS_YARDS then
            run.progressBest, run.stuckFor, run.movedSince = d, 0, 0
        elseif d > run.progressBest + STUCK_SLACK then
            run.stuckFor, run.movedSince = 0, 0
        elseif time() - (run.lastMoveAt or 0) <= STUCK_IDLE then
            run.stuckFor = (run.stuckFor or 0) + TICK
        end
        if not (busy or jumped) and (run.stuckFor or 0) >= STUCK_SECONDS and (run.movedSince or 0) >= STUCK_MOVED
            and d > ns.ArriveDistance() * 2 then
            local node = run.target
            ns.MarkUnreachable(node)
            ns.Print((L["%s seems hard to reach from here: trying another node."]):format(node.name))
            run.avoidFirst, run.avoidUntil = node, time() + DETOUR_AVOID
            run.target, run.targetPoint, run.targetBest, run.progressBest, run.stuckFor = nil, nil, nil, nil, 0
            Plan(true, "unreachable")
            return
        end
        run.targetBest = math.min(run.targetBest or d, d)
        if d > run.targetBest + DETOUR_YARDS then
            ns.Debug(("left %s behind (%d yd): new target"):format(run.target.name, d))
            run.avoidFirst, run.avoidUntil = run.target, time() + DETOUR_AVOID
            run.target, run.targetPoint, run.targetBest = nil, nil, nil
            -- loop: join the round again where you are
            if TUNE.loopRejoin == 1 then
                run.loopPos = nil
            elseif TUNE.loopRejoin == 2 then
                run.loopLeft, run.loopPos = run.loopPos, nil
            end
            Plan(true, "left")
            return
        end
    end

    CheckPending(run)

    local fighting = UnitAffectingCombat and UnitAffectingCombat("player")
    local debug = ns.db.debug

    -- Every node of the plan you get close to counts as checked, not only the
    -- target. "Close" = where you can see whether it is there (Options).
    local arrive = ns.ArriveDistance()
    local reached, reachedTarget = false, false
    for _, p in ipairs(run.path) do
        if not run.visited[p.node] and WDist(px, py, p.wx, p.wy) <= arrive then
            run.visited[p.node] = true
            run.done = run.done + 1
            run.checking[#run.checking + 1] = { node = p.node, mapID = p.mapID, wx = p.wx, wy = p.wy, at = time(),
                target = p.node == run.target, combat = fighting or nil }
            if debug then
                ns.Debug(("reached %s at %d yd (radius %d, %s)"):format(PointText(p.node, p.mapID),
                    WDist(px, py, p.wx, p.wy), arrive, p.node == run.target and "target" or "on the way"))
            end
            reached = true
            if p.node == run.target then reachedTarget = true end
        end
    end
    if reachedTarget and run.loopMode then LoopReached(run, run.target) end
    if reached then
        -- (Options: "Ping when I reach a route point", on unless turned off - v0.1.23 P3)
        if SOUNDKIT and SOUNDKIT.MAP_PING and not ns.db.routePingOff then
            PlaySound(SOUNDKIT.MAP_PING)
        end
        Plan(true, "arrival")
        return
    end

    -- Walked away from where the last plan started: plan again from here
    if run.planX and time() - (run.lastTry or 0) >= REPLAN_INTERVAL
        and WDist(px, py, run.planX, run.planY) > REPLAN_MOVE then
        Plan(true, "moved")
    end
end

local function StartRun(filter, zone, quick)
    if not HBD then
        ns.Print(L["HereBeDragons missing, routes are not available."])
        return
    end
    filter = (filter and filter ~= "") and filter:lower() or nil
    local plan
    if IsPlanFilter(filter) then
        -- always one zone (no group of zones, no run "where you are" with its
        -- search for another zone); an unknown format is no run at all
        local here = ns.GetPlayerPos and ns.GetPlayerPos()
        zone, quick = zone or (here and CITY_ZONE[here] or here), nil
        plan = ns.PlanRunBegin and ns.PlanRunBegin(filter, zone)
        if not plan then return end
    end
    StopRun(true)
    if plan and ns.PlanRunBegun then ns.PlanRunBegun(plan) end

    ns.run = {
        startedAt = GetTime(), -- the run's numbers count from here (UI.lua RunStats)
        filter = filter,
        zone = zone,       -- only this zone (from "Best place to farm", or where you are)
        quick = quick or nil, -- started where you are: the Zones tab selection doesn't count
        visited = {},
        checking = {}, -- nodes reached, waiting to see if they get harvested
        harvests = {}, -- where we harvested during this run (recent ones)
        round = 1,
        done = 0,
        loopMode = (not plan and LoopMode()) or nil, -- a fixed round instead of planning live
        plan = plan, -- a plan run: { prof, target } (PlanFarm.lua)
    }
    -- (with the character that started it: only that one takes it up again)
    ns.db.activeRun = { filter = filter, zone = zone, quick = quick or nil, owner = ns.PlayerKey() }
    -- (0.2.4 S1) a new run: nothing found for a run before it counts (Ways.lua)
    if ns.WaysRunChanged then ns.WaysRunChanged() end
    ns.run.bonusSig = BonusSignature()
    Plan(nil, "start")
    local run = ns.run
    if not run then return end -- nothing to farm
    if ns.QuestModeOff then ns.QuestModeOff("run") end -- a run shows its own way
    if ns.UpdateGatherHelp then ns.UpdateGatherHelp("run start") end
    if run.path and run.loopMode and run.loop then
        ns.Print((L["Loop started: %d spawn points in %d zone(s), one round %d yd."]):format(
            #run.loop, run.zones, run.loopLength or 0))
    elseif run.path then
        ns.Print((L["Run started: %d nodes in %d zone(s), path %d yd."]):format(
            #run.path, run.zones, run.length) .. " " .. (L["Route goal: %s."]):format(run.plan and L["Plan"] or L[GOAL_NAMES[run.goal] or "Nodes"]))
    end
    ticker = C_Timer.NewTicker(TICK, CheckArrival)
    headTicker = C_Timer.NewTicker(HEAD_TICK, UpdateHead)
    -- the other zones of the route, in the order you get there: ask other
    -- players what they found there (Sync.lua)
    if ns.SyncQueryRouteZones and run.path then
        local zones, seen = {}, {}
        for _, p in ipairs(run.path) do
            if not seen[p.mapID] then
                seen[p.mapID] = true
                zones[#zones + 1] = p.mapID
            end
        end
        ns.SyncQueryRouteZones(zones)
    end
end

-- Overview, minimap button, key binding: a run where you are, for what you
-- can gather (Herbalism, Mining or both), whatever the Zones tab selection
-- says - that one is for runs started there. The zone you stand in when it
-- has enough nodes for a round; in a city (Thunder Bluff) or a zone without
-- nodes, the nearest zone that has them.
local HERE_MIN_NODES = 8
local function CountIn(mapID, filter)
    local count = 0
    for _, n in ipairs(ns.db.nodes[mapID] or {}) do
        if MatchesFilter(n, filter) and not (ns.IsParked and ns.IsParked(n)) then
            count = count + 1
            if count >= HERE_MIN_NODES then break end
        end
    end
    return count
end
-- herb, ore or both: the gathering professions you have
local function ProfessionFilter()
    local herb = ns.GetSkill and ns.GetSkill("herb")
    local ore = ns.GetSkill and ns.GetSkill("ore")
    if herb and not ore then return "herb" end
    if ore and not herb then return "ore" end
    return "both"
end
local function StartHereRun(filter)
    if not filter and ns.GatherProfessions then
        -- nothing to gather for sure; right after login it isn't known yet
        local herb, ore, known = ns.GatherProfessions()
        if known and not herb and not ore then
            ns.Print(L["Learn Herbalism or Mining from a trainer to start a farm run."])
            return
        end
    end
    filter = filter or ProfessionFilter()
    local mapID = ns.GetPlayerPos and ns.GetPlayerPos()
    mapID = mapID and CITY_ZONE[mapID] or mapID
    local zone = mapID and CountIn(mapID, filter) >= HERE_MIN_NODES and mapID or nil
    if not zone and HBD then
        local px, py, instance = PlayerWorld()
        local best, bestD
        if px then
            for m, nodes in pairs(ns.db.nodes) do
                if CountIn(m, filter) >= HERE_MIN_NODES then
                    for _, n in ipairs(nodes) do
                        if MatchesFilter(n, filter) then
                            local wx, wy, inst = WorldPos(n, m)
                            if wx and inst == instance then
                                local d = WDist(px, py, wx, wy)
                                if not bestD or d < bestD then best, bestD = m, d end
                            end
                        end
                    end
                end
            end
        end
        zone = best
    end
    if not zone then
        ns.Print(L["No matching nodes near you."])
        return
    end
    StartRun(filter, zone, true)
end
ns.StartHereRun = StartHereRun

-- (0.2.5 a10) Skip leaves out the group: the spawn points this close round the target (or within the arrival
-- radius, if it is larger) go with it - several spawn points at one spot, a few yards apart, are one stop for you
-- (concept "Skip überspringt die Gruppe", Fassung 2 with Nachtrag 2.1; Codex' rounds 1-4).
local SKIP_GROUP = 30 -- yards

local function SkipNode()
    local run = ns.run
    if not run or not run.target then
        ns.Print(L["No run target right now. Start one with /gcr run."])
        return
    end
    local node, tp, now = run.target, run.targetPoint, time()
    -- (0.2.5 a10) The group, worked out once and before anything is set: a circle of R round where the target is
    -- (its edge in it), no spreading over neighbours; the run's points in world yards of one instance. Smart: the
    -- run's points - also those the line does not show now - of a kind the filter weighs above 0; Loop: the points
    -- of the round you ride (left out of a shorter round on purpose: not). Each node once, however often it is a point.
    local group = {}
    if tp and tp.wx and run.points then
        local R = math.max(SKIP_GROUP, ns.ArriveDistance())
        local checking = {}
        for _, c in ipairs(run.checking) do checking[c.node] = true end
        local seen = { [node] = true }
        for _, p in ipairs(run.points) do
            local n = p.node
            if not seen[n] and (not run.loopMode or (run.loopIndex and run.loopIndex[n])) and WDist(tp.wx, tp.wy, p.wx, p.wy) <= R then
                seen[n] = true
                -- left alone altogether (nothing set, nothing logged, not counted, its pass as it is): seen up a moment
                -- ago, being checked (a real look the button does not undo), unreachable, any time out running (a
                -- harvest's, an empty visit's, an earlier skip's: one field, never shortened or made longer) or visited
                local alone = (n.upAt and now - n.upAt < UP_FRESH) or checking[n] or (n.unreachUntil and n.unreachUntil > now)
                    or (n.emptyUntil and n.emptyUntil > now) or run.visited[n]
                -- every other one that is open at all (a low chance too) is left out with the target
                if not alone and OpenAtAll(p, run, now, checking) then group[#group + 1] = n end
            end
        end
    end
    -- the target: as before, also when it was seen up a moment ago (you skip what you see but cannot get to).
    -- Out of this run for a while, but nothing learned: you may skip it for a cliff or a mob in the way, that
    -- says nothing about the node
    if ns.VisitLogLeftOut then ns.VisitLogLeftOut(node, "skipped", SKIP_TIME) end
    node.upAt = nil
    node.emptyUntil = math.max(node.emptyUntil or 0, now + SKIP_TIME)
    run.visited[node] = true
    -- its neighbours: the skip's time out, visited, one line each in the visit log - no harvest, no miss, no check,
    -- no self-healing
    for _, n in ipairs(group) do
        if ns.VisitLogLeftOut then ns.VisitLogLeftOut(n, "skipped", SKIP_TIME) end
        n.emptyUntil = now + SKIP_TIME
        run.visited[n] = true
    end
    -- Loop: nothing learned from passing them either. An open pass of the target and of each neighbour left out ends
    -- without a word (the last pass stays), and none begins until the skip is over (LoopPasses; in this run only)
    run.skipUntil = run.skipUntil or {}
    for i = 0, #group do
        local n = i == 0 and node or group[i]
        if run.pending then run.pending[n] = nil end
        run.skipUntil[n] = now + SKIP_TIME
    end
    -- (Sven, 28.11.2026) one neighbour: the singular, its own text (each language says it its own way)
    if #group == 1 then
        ns.Print((L["%s and 1 spot nearby left out for %d min."]):format(node.name, SKIP_TIME / 60))
    elseif #group > 1 then
        ns.Print((L["%s and %d spots nearby left out for %d min."]):format(node.name, #group, SKIP_TIME / 60))
    else
        ns.Print((L["%s left out for %d min."]):format(node.name, SKIP_TIME / 60))
    end
    Plan(true, "skip")
end

-- Hard to reach: left out of runs for a while, longer each time
local function MarkUnreachable(node, seconds)
    -- reached fine for a long time since: start counting again
    if node.unreachUntil and time() - node.unreachUntil > REACH_FORGET then node.reachMiss = nil end
    node.reachMiss = (node.reachMiss or 0) + 1
    seconds = seconds or math.min(UNREACH_MAX, UNREACH_BASE * 2 ^ (node.reachMiss - 1))
    if ns.VisitLogLeftOut then ns.VisitLogLeftOut(node, "unreachable", seconds) end
    node.unreachUntil = time() + seconds
    ns.Debug(("%s unreachable for %d min (%dx)"):format(node.name, seconds / 60, node.reachMiss))
    if ns.run then ns.run.pointsDirty = true end
    return seconds
end
ns.MarkUnreachable = MarkUnreachable

-- /gcr unreachable: you know you can't get there from here
local function UnreachableNode()
    local run = ns.run
    if not run or not run.target then
        ns.Print(L["No run target right now. Start one with /gcr run."])
        return
    end
    local node = run.target
    local seconds = MarkUnreachable(node, UNREACH_MAX)
    run.visited[node] = true
    run.avoidFirst, run.avoidUntil = node, time() + DETOUR_AVOID
    run.target, run.targetPoint = nil, nil
    ns.Print((L["%s left out for %d min (can't reach it)."]):format(node.name, seconds / 60))
    Plan(true, "unreachable")
end
ns.UnreachableNode = UnreachableNode

-- Called by the recorder for a gather that succeeded but was not booked (no
-- loot of its own, or loot it can't be sure of): an uncertain observation.
-- It never counts as a harvest; it only keeps a spot of its type close by
-- from being called empty.
local function OnGatherUncertain(p)
    local run = ns.run
    if not (run and p and p.mapID and p.type) then return end
    local wx, wy = HBD:GetWorldCoordinatesFromZone(p.x, p.y, p.mapID)
    if not wx then return end
    table.insert(run.harvests, { wx = wx, wy = wy, t = time(), type = p.type, uncertain = true })
    if #run.harvests > 20 then table.remove(run.harvests, 1) end
end

-- Called by the recorder after a node was harvested (it is on cooldown now)
local function OnHarvested(node, spawn, p)
    node.upAt = nil
    node.reachMiss, node.unreachUntil = nil, nil -- you got there after all
    node.emptyStreak, node.emptyAt = nil, nil -- it had something: back to normal
    node.learnStay = nil -- and a later empty visit is a new observation
    -- the same vein mined two or three times counts once
    if not spawn or node.lastHitSpawn ~= spawn then
        node.lastHitSpawn = spawn
        node.hits = (node.hits or 0) + 1
        if node.hits + (node.misses or 0) > LEARN_WINDOW then
            node.hits, node.misses = node.hits * 0.9, (node.misses or 0) * 0.9
        end
    end
    local run = ns.run
    if run then
        if run.harvestAt then run.harvestAt[node] = time() end
        run.visited[node] = true
        local px, py = PlayerWorld()
        -- where the gather started (the node is right there), else where you are now
        local hx, hy = px, py
        if p and p.mapID then
            local wx, wy = HBD:GetWorldCoordinatesFromZone(p.x, p.y, p.mapID)
            if wx then hx, hy = wx, wy end
        end
        if hx then
            table.insert(run.harvests, { wx = hx, wy = hy, t = time(), node = node, kind = ns.KindKey(node) })
            if #run.harvests > 20 then table.remove(run.harvests, 1) end
        end
        -- marked empty a moment ago, and now gathered after all (a late second
        -- try): that miss was wrong
        local emptied = run.emptied and run.emptied[node]
        if emptied then
            run.emptied[node] = nil
            if time() - emptied <= EMPTY_GRACE then
                node.misses = math.max(0, (node.misses or 1) - 1)
                ns.Debug(("%s: gathered %d s after it was marked empty: miss taken back"):format(node.name, time() - emptied))
            end
        end
        -- harvested something off the route (you saw it and rode there): the
        -- old target may be behind you now, so pick the next one fresh
        local tp = run.targetPoint
        if TUNE.freeAfterDetour and tp and node ~= run.target and px and run.planX
            and WDist(px, py, tp.wx, tp.wy) > WDist(run.planX, run.planY, tp.wx, tp.wy) then
            run.target = nil
        end
        RequestPlan("harvest")
    end
end

---------------------------------------------------------------------------
-- Preview and line toggle
---------------------------------------------------------------------------
local function PreviewRoute(filter)
    if not HBD then
        ns.Print(L["HereBeDragons missing, routes are not available."])
        return
    end
    if ns.run then
        if ns.run.path then
            ns.Print((L["Current run: %d nodes left, path %d yd."]):format(#ns.run.path, ns.run.length))
        end
        return
    end
    if preview and (filter == nil or filter == "") then
        preview = nil
        ClearLine()
        ns.Print(L["Route preview hidden."])
        return
    end

    filter = (filter and filter ~= "") and filter:lower() or nil
    if IsPlanFilter(filter) then
        ns.Print(L["A plan run has no route preview. Start it from the skill plan."])
        return
    end
    local px, py, instance = PlayerWorld()
    if not px then
        ns.Print(L["No position available here."])
        return
    end
    local open = {}
    -- same choice as a run: only nodes you can gather
    local all = CollectPoints(filter, instance)
    local weights = KindWeights(all)
    for _, p in ipairs(all) do
        if not ns.IsOnCooldown(p.node) and (weights[p.kind] or 1) > 0 then open[#open + 1] = p end
    end
    if #open == 0 then
        ns.Print(L["No available nodes on this continent (check /gcr zones)."])
        return
    end
    local path, length
    if LoopMode() then
        -- the round a loop run would ride, closed back to its start
        path = NearestNeighbor(NearestPoints(LoopCandidates(all, weights), px, py, MAX_ROUTE_NODES), px, py)
        TwoOptClosed(path, LOOP_BUDGET_MS)
        local zones = CountZones(path)
        length = TourLength(path)
        if #path > 1 then path[#path + 1] = path[1] end
        preview = { path = path, length = length, instance = instance, px = px, py = py }
        DrawLine(path, length, instance, px, py)
        ns.Print((L["Loop preview: %d spawn points in %d zone(s), one round %d yd. /gcr route again to hide."]):format(
            #path > 1 and #path - 1 or #path, zones, length))
        return
    end
    path, length = PlanPath(open, px, py)
    preview = { path = path, length = length, instance = instance, px = px, py = py }
    DrawLine(path, length, instance, px, py)
    ns.Print((L["Route preview: %d nodes in %d zone(s), path %d yd. /gcr route again to hide."]):format(
        #path, CountZones(path), length))
end

-- Options: line color or style changed, draw it again
-- ((0.2.8-linie10) part: see DrawLine - "world" the world map's part, "mini" the minimap's, nil all of it)
local function RedrawLine(part)
    local run = ns.run
    if run then
        local px, py = PlayerWorld()
        if run.path and px then DrawLine(run.path, run.length, run.instance, px, py, part) end
    elseif preview then
        DrawLine(preview.path, preview.length, preview.instance, preview.px, preview.py, part)
    end
end
ns.RedrawRouteLine = RedrawLine

-- /gcr line: both lines off when any is shown, else both on. world/mini
-- (Options) switch one of them.
local function ToggleRouteLine(which)
    if which == "world" then
        ns.db.routeLineHidden = not ns.db.routeLineHidden or nil
    elseif which == "mini" then
        ns.db.routeLineMiniHidden = not ns.db.routeLineMiniHidden or nil
    else
        local hide = WorldLineShown() or MiniLineShown()
        ns.db.routeLineHidden, ns.db.routeLineMiniHidden = hide or nil, hide or nil
        ns.Print(L["Route line "] .. (hide and L["|cffff0000hidden|r"] or L["|cff00ff00shown|r"]))
        ns.Print(L["Colour and style: Options > Farm runs > Route line."])
    end
    if ns.run then
        Plan(nil, "line")
    elseif preview then
        DrawLine(preview.path, preview.length, preview.instance, preview.px, preview.py)
    else
        ClearLine()
    end
end

-- Distance from the player to the current target (for the panel)
local function DistanceToTarget()
    local run = ns.run
    if not run or not run.targetPoint then return end
    local px, py, instance = PlayerWorld()
    if not px or instance ~= run.instance then return end
    return WDist(px, py, run.targetPoint.wx, run.targetPoint.wy)
end

---------------------------------------------------------------------------
-- Shared
---------------------------------------------------------------------------
-- Options: our arrow on or off. The game's waypoint stands in when it's off
-- (switching it off again also takes the run's waypoint over from yours).
ns.RouteArrowChanged = function()
    local run = ns.run
    if ns.db.arrowHidden then
        if run then run.ownWaypoint = nil end
        if run and run.target and run.targetPoint then SetGameWaypoint(run.targetPoint.mapID, run.target) end
    else
        ClearOurWaypoint()
    end
end

-- Options: the route goal changed, plan again with the new weights
ns.RouteGoalChanged = function()
    if ns.run then
        ns.run.weights = nil
        Plan(true, "goal")
    end
end

-- Options: Smart route or Loop. A run going on switches right away.
ns.RouteModeChanged = function()
    local run = ns.run
    if run then
        run.loopMode = LoopMode() or nil
        run.loop, run.loopPos, run.loopSteps, run.loopDirty = nil, nil, 0, nil
        run.target, run.targetPoint = nil, nil
        Plan(nil, "mode")
    elseif preview then
        preview = nil
        ClearLine()
    end
end

-- Distance at which a node counts as reached and the arrow moves on
ns.ArriveDistance = function()
    local d = ns.db and ns.db.arriveDist or ARRIVE_DEFAULT
    return math.max(ARRIVE_MIN, math.min(ARRIVE_MAX, d))
end
ns.ARRIVE_LIMITS = { ARRIVE_MIN, ARRIVE_MAX, ARRIVE_DEFAULT }

ns.StartRun = StartRun
-- for PlanFarm.lua: the nodes a plan run would take in this zone and the
-- weight of their kinds (1: you can gather it, 0: not); nil without a
-- position. nodes: the zone's nodes when they are not in ns.db.nodes yet
-- (its shipped spawn points, 0.2 B3 R1-M5) - taken by the same rules.
ns.PlanRouteCandidates = function(filter, zone, nodes)
    local px, _, instance = PlayerWorld()
    if not px then return nil end
    local points
    if nodes then
        points = {}
        for _, n in ipairs(nodes) do
            if NodeTaken(n, zone, filter, false) then
                local wx, wy, inst = WorldPos(n, zone)
                if wx and inst == instance then points[#points + 1] = { node = n, mapID = zone, wx = wx, wy = wy } end
            end
        end
    else
        points = CollectPoints(filter, instance, zone, false)
    end
    local weights = KindWeights(points, true)
    for key, w in pairs(weights) do weights[key] = w > 0 and 1 or 0 end
    return points, weights
end
-- the running run is planned anew now (the plan or the bags changed)
ns.RouteReplan = function()
    if ns.run then Plan(true, "replan") end
end
ns.StopRun = StopRun
ns.SkipNode = SkipNode
ns.PreviewRoute = PreviewRoute
ns.ToggleRouteLine = ToggleRouteLine

-- Up to 0.1.16 "Show route line" hid both maps: who had it off keeps both off
ns.MigrateLineSwitch = function()
    if ns.db.routeLineHidden and ns.db.routeLineMiniHidden == nil and not ns.db.routeLineSplit then
        ns.db.routeLineMiniHidden = true
    end
    ns.db.routeLineSplit = true
end
-- the minimap zoom changes the gap around the pins: draw the line again
local zoomWatch = CreateFrame("Frame")
zoomWatch:RegisterEvent("MINIMAP_UPDATE_ZOOM")
-- ((0.2.8-linie10) the minimap's part only)
zoomWatch:SetScript("OnEvent", Wrap("Route", function() RedrawLine("mini") end))
-- (0.2.2 W5) the world map opened: the line on it; closed: off it again
if WorldMapFrame and WorldMapFrame.HookScript then
    -- (/gcr perf on: measured as Route's, like its other handlers - 0.2.3 on 0.2.2)
    -- ((0.2.8-linie10, Codex' M1 of linie9) the world map's part only: the minimap's line is as it was - up to linie9 (and
    -- since 0.2.2) drawn anew here too, in the call)
    WorldMapFrame:HookScript("OnShow", Wrap("Route", function() RedrawLine("world") end))
    WorldMapFrame:HookScript("OnHide", Wrap("Route", function() RedrawLine("world") end))
end
ns.OnHarvested = OnHarvested
ns.OnGatherUncertain = OnGatherUncertain
ns.DistanceToTarget = DistanceToTarget
table.insert(ns.nodeListeners, Wrap("Route", RequestPlan))
