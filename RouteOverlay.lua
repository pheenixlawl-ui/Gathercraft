local ADDON_NAME, ns = ...
local Wrap = ns.PerfWrap or function(_, fn) return fn end -- (/gcr perf on, Perf.lua: measured only while it is on)

---------------------------------------------------------------------------
-- (0.2.8, the overlay line) The route line on the world map as pieces of line (CreateLine) on a frame of its own in
-- the map's canvas, in place of a HereBeDragons pin for every dot. The contract is the concept "Overlay-Linie auf der
-- Weltkarte", Fassung 1.5 (02-Uebergabe/2026-12-05_claude-code_konzept_overlay-linie_fassung1-5.md, Codex round 6:
-- Freigabe ja); the V-numbers below are its sections.
--   V1 the level: right above the map's highlight (above every surface, below every symbol) - read from the map's
--      manager of pin levels, nothing written to it ((0.2.8-linie6) a type of our own there tainted Blizzard's pins:
--      ADDON_ACTION_BLOCKED); every active pin of the map's pools outside the list of surfaces is looked at - one too
--      low (or level with the line) puts the whole view on the dots of 0.2.7.
--   V2 three groups (head, ways, route), each on a frame of its own, with its own serial: a late drawing job writes
--      nothing, a giving back always ends; a group shows one look at a time (line or dots), its frame only when no
--      old piece is shown in it.
--   V3 one account of 2 ms a frame with the dots' drawer (ns.RouteRound), the new pins' check first (up to 0.5 ms).
--   V4 pieces thinned against the map's largest zoom: never more than 1 screen pixel off; fixed shares 2/400/1,098.
-- Route.lua hands what it would have drawn as world map dots (ns.RouteOverlay.Take) and draws the dots itself only
-- when told "dots". The minimap keeps its dots. With db.routeOverlayOff (hidden) everything is as in 0.2.7.
---------------------------------------------------------------------------
local O = { groups = {}, ORDER = { "head", "ways", "route" } }
ns.RouteOverlay = O
local HBD = LibStub and LibStub("HereBeDragons-2.0", true)

-- (O.TYPE: the name of the type linie1-linie5 registered; since linie6 never registered - kept to say whether someone
-- else has it)
O.TYPE, O.ANCHOR = "PIN_FRAME_LEVEL_GATHERCRAFT_LINE", "PIN_FRAME_LEVEL_MAP_HIGHLIGHT"
-- V1.4: the known surfaces (lie below the line by design); every other template is a symbol
O.SURFACES = { MapExplorationPinTemplate = true, FogOfWarPinTemplate = true, QuestBlobPinTemplate = true,
    ScenarioBlobPinTemplate = true, MapHighlightPinTemplate = true }
O.SHARE = { head = 2, ways = 400, route = 1098 } -- V4.5 (sum 1,500)
O.PRIORITY = 0.5   -- ms: the abort threshold of the new pins' check at the start of our step (V1.5a)
O.BLOCK = 64       -- entries between two looks at the clock while a pool is copied (V1.5a)
O.RESCAN = 1       -- s: every pool looked at again while the map is open (V1.5)
O.WAYS_MAP, O.WAYS_REDRAW = 48, 50 -- as Route.lua (0.2.7): segments ahead on the world map; yards before a new drawing
O.STRATA = { BACKGROUND = 1, LOW = 2, MEDIUM = 3, HIGH = 4, DIALOG = 5, FULLSCREEN = 6, FULLSCREEN_DIALOG = 7, TOOLTIP = 8 }
O.stats = {}
local hookedMan = setmetatable({}, { __mode = "k" })

local function Clock() return debugprofilestop() end
O.Clock = Clock

---------------------------------------------------------------------------
-- V1.1/V1.2 the level: one function for the drawer and the probe (/gcr mapdiag line layer)
---------------------------------------------------------------------------
local CASES = {
    nomanager = "method missing: no GetPinFrameLevelsManager",
    noanchor = "PIN_FRAME_LEVEL_MAP_HIGHLIGHT missing in the manager's definitions",
    read = "read right above PIN_FRAME_LEVEL_MAP_HIGHLIGHT, nothing written to the map's manager",
}
O.CASES = CASES
local function Manager(map)
    map = map or WorldMapFrame
    if not (map and type(map.GetPinFrameLevelsManager) == "function") then return nil end
    local ok, man = pcall(map.GetPinFrameLevelsManager, map)
    if ok and type(man) == "table" then return man end
    return nil
end
-- gives the level (or nil), the case, the manager.
-- ((0.2.8-linie6, Sven's play test of linie4: ADDON_ACTION_BLOCKED 'Button:SetPassThroughButtons()' at the opening of the
-- map) Read only. InsertFrameLevelAbove (linie1-linie5) ran Blizzard's AddDefinition from our code: it wrote the
-- startLevel of every type above the highlight (the quest pins' among them), maxLevel and the new type - all tainted.
-- Every pin of those types that Blizzard placed then (ApplyFrameLevel -> GetValidFrameLevel reads startLevel) ran
-- tainted, and AcquirePin's protected SetPassThroughButtons was blocked. Now: the highlight's definition read (its
-- override as GetValidFrameLevel takes it), our frames set to the level right above its last one with SetFrameLevel -
-- our own frames; Blizzard's tables are not touched. That level may be the first level of a type of the map (Forever:
-- 2010, with no pin of it in the inventories); a pin there is level with the line and puts the view on the dots (V1.4,
-- as any pin too low) - the status names those types.)
function ns.MapLineLevel(map)
    local man = Manager(map)
    if not man then return nil, "nomanager" end
    local defs = man.definitions
    local d = type(defs) == "table" and defs[O.ANCHOR] or nil
    if type(d) == "table" and d.overrideType ~= nil and type(defs[d.overrideType]) == "table" then d = defs[d.overrideType] end
    if not (type(d) == "table" and type(d.startLevel) == "number") then return nil, "noanchor", man end
    local range = type(d.range) == "number" and d.range or 1
    return d.startLevel + range, "read", man
end
-- the types of the map whose levels hold level l (read only; for the status)
function O.TypesAt(man, l)
    local out = {}
    local defs = man and man.definitions
    if type(defs) ~= "table" or not l then return out end
    for t, d in pairs(defs) do
        if type(d) == "table" and type(d.startLevel) == "number" and l >= d.startLevel and l < d.startLevel + (d.range or 1) then
            out[#out + 1] = t
        end
    end
    table.sort(out)
    return out
end

---------------------------------------------------------------------------
-- the map
---------------------------------------------------------------------------
local function MapOpen() return WorldMapFrame and WorldMapFrame.IsShown and WorldMapFrame:IsShown() and true or false end
-- (no closure a call: these run at every head tick while the map is open - no garbage)
local function Canvas()
    local f = WorldMapFrame
    local get = f and f.GetCanvas
    if type(get) ~= "function" then return nil end
    local ok, c = pcall(get, f)
    return ok and type(c) == "table" and c or nil
end
local function MapID()
    local f = WorldMapFrame
    local get = f and f.GetMapID
    if type(get) ~= "function" then return nil end
    local ok, m = pcall(get, f)
    return ok and m or nil
end
local function CanvasScale()
    local f = WorldMapFrame
    local get = f and f.GetCanvasScale
    if type(get) ~= "function" then return 1 end
    local ok, s = pcall(get, f)
    return (ok and type(s) == "number" and s > 0) and s or 1
end
-- V4.1: canvas units -> real screen pixels now, and at the map's largest zoom
local function PixelsPerUnit()
    local c = Canvas()
    local eff = c and c.GetEffectiveScale and c:GetEffectiveScale() or 1
    local ph = 768
    if GetPhysicalScreenSize then
        local ok, _, h = pcall(GetPhysicalScreenSize)
        if ok and type(h) == "number" and h > 0 then ph = h end
    end
    local now = eff * ph / 768
    local sc = WorldMapFrame and WorldMapFrame.ScrollContainer
    if type(sc) ~= "table" then sc = nil end
    local maxS, minS
    if sc and type(sc.GetScaleForMaxZoom) == "function" then
        local ok, s = pcall(sc.GetScaleForMaxZoom, sc)
        if ok and type(s) == "number" and s > 0 then maxS = s end
    end
    if sc and type(sc.GetScaleForMinZoom) == "function" then
        local ok, s = pcall(sc.GetScaleForMinZoom, sc)
        if ok and type(s) == "number" and s > 0 then minS = s end
    end
    local cur = CanvasScale()
    local kmax = maxS and now / cur * maxS or nil
    return now, kmax, minS, maxS
end
O.PixelsPerUnit = PixelsPerUnit
local function KRef()
    local now, kmax = PixelsPerUnit()
    return math.max(kmax or 0, 1.3 * now), now
end

---------------------------------------------------------------------------
-- state
---------------------------------------------------------------------------
local view          -- the view now: { key, map, w, h, kref, stamp, ready, dots, why }
local holder        -- the frame of all groups (V1.6)
local L, Ldraw, strata, levelCase
local scan = { q = {}, queued = {}, marks = {}, seq = 0 }  -- V1.5/V1.5a
O.scan = scan

local function G(name)
    local g = O.groups[name]
    if not g then
        g = { name = name, serial = 0, state = "empty", objs = {}, free = {}, made = 0, returns = {}, altVisible = 0, e = 0 }
        O.groups[name] = g
    end
    return g
end
for _, n in ipairs(O.ORDER) do G(n) end
function O.Serial(name) return G(name).serial end

local function Disabled()
    if ns.db and ns.db.routeOverlayOff then return "off" end
    return nil
end

local function FrameOf(g)
    if g.frame then return g.frame end
    local f = CreateFrame("Frame", nil, holder)
    f:SetAllPoints(holder)
    f:EnableMouse(false)
    if f.EnableMouseWheel then f:EnableMouseWheel(false) end
    f:Hide()
    g.frame = f
    return f
end

-- V1.6: the level set on the holder AND every group frame (a child would otherwise get its parent's + 1), read back
local function SetLevels()
    if not (holder and L) then return end
    holder:SetFrameLevel(L)
    local top = holder:GetFrameLevel()
    for _, n in ipairs(O.ORDER) do
        local f = FrameOf(G(n))
        f:SetFrameLevel(L)
        local l = f:GetFrameLevel()
        if l > top then top = l end
    end
    Ldraw = top
    strata = holder:GetFrameStrata()
end

---------------------------------------------------------------------------
-- V2: series, giving back, showing
---------------------------------------------------------------------------
local function HolderShouldShow()
    return view and view.ready and not view.dots and MapOpen() and not O.prioHidden
end
local function ShowCheck(g)
    local f = g.frame
    if not f then return end
    local want = g.mode == "line" and HolderShouldShow() and g.altVisible == 0 and g.set and g.set > 0
        and g.stamp == (view and view.stamp)
    if want and not f:IsShown() then f:Show()
    elseif not want and f:IsShown() then f:Hide() end
end
O.ShowCheck = ShowCheck

-- a new series: the frame off in this call, the old pieces into the group's giving back (V2.5, V2.6)
-- ((0.2.8-linie4, Codex' M1 of linie3) the driver on while the map is open: it gives them back to the last one, also in
-- a view on the dots)
local function NewSeries(g)
    g.serial = g.serial + 1
    if g.frame then g.frame:Hide() end
    if #g.objs > 0 then
        local list = g.objs
        for _, o in ipairs(list) do if o.gcShown then g.altVisible = g.altVisible + 1 end end
        g.returns[#g.returns + 1] = { list = list, serial = g.serial - 1, i = 1 }
        g.objs = {}
        if O.Driver then O.Driver() end
    end
    g.pieces, g.i, g.set, g.state, g.e = nil, 1, 0, "empty", 0
    g.stamp, g.dsig = nil, nil
end
-- old pieces of some group not given back yet
local function Pending()
    for _, n in ipairs(O.ORDER) do if O.groups[n].returns[1] then return true end end
    return false
end
O.Pending = Pending
-- gives back up to `max` objects (nil: all); true when nothing is left to give back
local function GiveBack(g, max)
    local done = 0
    while g.returns[1] do
        local r = g.returns[1]
        while r.i <= #r.list do
            if max and done >= max then return false end
            local o = r.list[r.i]
            r.i = r.i + 1
            -- (only what still belongs to exactly this group and this old series: never a newer one's)
            if o.gcOwner == g.name and o.gcSerial == r.serial then
                if o.gcShown then g.altVisible = g.altVisible - 1 end
                o:Hide()
                o.gcShown, o.gcSerial = false, nil
                if o.ClearAllPoints then o:ClearAllPoints() end
                g.free[#g.free + 1] = o
            end
            done = done + 1
        end
        table.remove(g.returns, 1)
    end
    return true
end
local function Shown(o, on)
    if on then o:Show() else o:Hide() end
    o.gcShown = on and true or false
end

local function Clear(g)
    NewSeries(g)
    g.data, g.want, g.mode, g.rec, g.ahead, g.aheadKey = nil, nil, nil, nil, nil, nil
end
function O.Clear(name)
    local g = O.groups[name]
    if g and (g.data or g.pieces or #g.objs > 0 or g.mode) then Clear(g) end
end
function O.ClearAll() for _, n in ipairs(O.ORDER) do O.Clear(n) end end

---------------------------------------------------------------------------
-- the projection: world yards -> canvas units of the map shown (nil: not on this map's world)
---------------------------------------------------------------------------
local function SameWorld(instance)
    local md = HBD and HBD.mapData and view and HBD.mapData[view.map]
    if md and md.instance ~= nil and instance ~= nil and md.instance ~= instance then return false end
    return true
end
local function ToCanvas(wx, wy)
    local x, y = HBD:GetZoneCoordinatesFromWorld(wx, wy, view.map, true)
    if not x then return nil end
    return x * view.w, -y * view.h
end
-- distance of p to the segment a-b (V4.1: to the stretch, an upper bound)
local function SegDist(px, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local l2 = dx * dx + dy * dy
    local t = l2 > 0 and ((px - ax) * dx + (py - ay) * dy) / l2 or 0
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    local qx, qy = ax + dx * t - px, ay + dy * t - py
    return math.sqrt(qx * qx + qy * qy)
end
O.SegDist = SegDist

-- Douglas-Peucker on pts[i0..i1] (x, y, prot): keeps every protected point; gives the kept indices in order
local function Thin(pts, eps)
    local keep, n = { [1] = true, [#pts] = true }, #pts
    for i = 1, n do if pts[i].prot then keep[i] = true end end
    local stack = {}
    local a = 1
    for b = 2, n do
        if keep[b] then
            if b - a > 1 then stack[#stack + 1] = { a, b } end
            a = b
        end
    end
    while #stack > 0 do
        local r = table.remove(stack)
        local i0, i1 = r[1], r[2]
        local A, B = pts[i0], pts[i1]
        local best, bi = -1, nil
        for i = i0 + 1, i1 - 1 do
            local d = SegDist(pts[i].x, pts[i].y, A.x, A.y, B.x, B.y)
            if d > best then best, bi = d, i end
        end
        if bi and best > eps then
            keep[bi] = true
            stack[#stack + 1] = { i0, bi }
            stack[#stack + 1] = { bi, i1 }
        end
    end
    local out = {}
    for i = 1, n do if keep[i] then out[#out + 1] = i end end
    return out
end
O.Thin = Thin

---------------------------------------------------------------------------
-- the groups' geometry (V2.1, V4.4, V4.5): pieces { ax, ay, bx, by, alpha, ... } in canvas units
---------------------------------------------------------------------------
local Geometry = {}
-- route: one piece for every straight connection between two targets (a loop's round: its segments, with seg)
--   (the count is known at once; each piece is put into the map's units only when it is set - 1,098 of them at once
--   would be more than a frame's account, V3)
function Geometry.route(d)
    local pts = d.points
    local n = #pts
    local count = d.round and n or math.max(0, n - 1)
    if count > O.SHARE.route then return nil, count end
    local pieces = {}
    if not SameWorld(d.instance) then return pieces, 0 end
    for i = 1, count do pieces[i] = i end
    return pieces, count
end
local function RoutePiece(d, i)
    local pts = d.points
    local n = #pts
    local a, b = pts[i], pts[(i % n) + 1]
    local p = { alpha = d.alpha, seg = d.round and i or nil }
    if a and b and a.wx and b.wx then
        p.ax, p.ay = ToCanvas(a.wx, a.wy)
        p.bx, p.by = ToCanvas(b.wx, b.wy)
    end
    -- (a connection without its places: set and never shown, so the pieces stay one a connection)
    if not (p.ax and p.bx) then p.ax, p.ay, p.bx, p.by, p.none = 0, 0, 0, 0, true end
    return p
end
-- head: you -> the first target, straight; 4 yd from you, 6 yd short of the target (as its dots)
function Geometry.head(d)
    local pieces = {}
    if not SameWorld(d.instance) then return pieces, 0 end
    local dx, dy = d.tx - d.px, d.ty - d.py
    local seg = math.sqrt(dx * dx + dy * dy)
    if seg <= 10 then return pieces, 0 end
    local ax, ay = ToCanvas(d.px + dx * 4 / seg, d.py + dy * 4 / seg)
    local bx, by = ToCanvas(d.px + dx * (seg - 6) / seg, d.py + dy * (seg - 6) / seg)
    if ax and bx then pieces[1] = { ax = ax, ay = ay, bx = bx, by = by, alpha = d.alpha } end
    return pieces, 1
end
-- ways: the counted list (V4.5) from `start` to endArc, thinned (V4.1) - each piece knows its arcs a0, a1 and the
-- indices of the points it stands for (i0, i1) in g.pts
local function WaysAt(b, arc)
    local s, n = 1, b.n
    while s < n - 1 and b.cum[s + 1] < arc do s = s + 1 end
    local len = b.cum[s + 1] - b.cum[s]
    local t = len > 0 and (arc - b.cum[s]) / len or 0
    return b.wx[s] + (b.wx[s + 1] - b.wx[s]) * t, b.wy[s] + (b.wy[s + 1] - b.wy[s]) * t
end
O.WaysAt = WaysAt
function O.WaysEnd(way)
    local b = way.points
    local last = way.seg + O.WAYS_MAP
    if last > b.n then last = b.n end -- ((Codex' N1 of round 4) the window ends at the last point there is)
    return math.min(b.cum[last], b.len - 6)
end
-- the counted list: start, the buffer's points inside, the end, every style border inside a piece
function O.WaysList(way, start)
    local b, st = way.points, way.style
    local stop = O.WaysEnd(way)
    local list = {}
    if not (stop > start) then return list, stop end
    list[1] = { arc = start, prot = true }
    local at = {}
    for j = 1, b.n do
        local c = b.cum[j]
        if c > start and c < stop then
            list[#list + 1] = { arc = c, j = j }
            at[c] = list[#list]
        end
    end
    if st and st.n then
        for k = 1, st.n do
            for _, c in ipairs({ st.a[k], st.b[k] }) do
                if c and c > start and c < stop then
                    if at[c] then at[c].prot = true
                    else
                        list[#list + 1] = { arc = c, prot = true, border = true }
                        at[c] = list[#list]
                    end
                end
            end
        end
    end
    list[#list + 1] = { arc = stop, prot = true }
    table.sort(list, function(p, q) return p.arc < q.arc end)
    return list, stop
end
local function Pale(st, mid)
    if not (st and st.n) then return false end
    for k = 1, st.n do
        if st.a[k] <= mid and mid < st.b[k] then return true end
    end
    return false
end
--   (the count and the decision line or dots at once; the points put into the map's units and thinned in units of
--   the frame's account - GeoStep - before the first piece is set, V3)
function Geometry.ways(d, g)
    local way = d.way
    local list = O.WaysList(way, g.startArc or way.pos)
    local count = math.max(0, #list - 1)
    if count > O.SHARE.ways then return nil, count end
    g.pts, g.geo = list, nil
    if count == 0 or not SameWorld(d.instance) then return {}, count end
    g.geo = { phase = "proj", i = 1, s = 1 }
    return {}, count
end
-- one unit of the way's geometry: 32 points into the map's units, or one range thinned (Douglas-Peucker, eps = 1/k_ref,
-- the distance to the stretch), or the pieces made with their errors; true when the pieces are there
O.GEO_POINTS = 32
local function GeoStep(g)
    local geo, list = g.geo, g.pts
    local b = g.data.way.points
    if geo.phase == "proj" then
        local n, cum = b.n, b.cum
        local stop = math.min(#list, geo.i + O.GEO_POINTS - 1)
        for k = geo.i, stop do
            local p = list[k]
            local wx, wy
            if p.j then
                wx, wy = b.wx[p.j], b.wy[p.j]
            else
                -- (the list goes along the way: its segment found by going on from the one before)
                local s = geo.s
                while s < n - 1 and cum[s + 1] < p.arc do s = s + 1 end
                geo.s = s
                local len = cum[s + 1] - cum[s]
                local t = len > 0 and (p.arc - cum[s]) / len or 0
                wx, wy = b.wx[s] + (b.wx[s + 1] - b.wx[s]) * t, b.wy[s] + (b.wy[s + 1] - b.wy[s]) * t
            end
            p.x, p.y = ToCanvas(wx, wy)
            if not p.x then g.geo = nil return true end -- (not on this map's world: no pieces)
        end
        geo.i = stop + 1
        if geo.i > #list then
            -- the thinning: every protected point kept, the ranges between them on the stack
            local keep = { [1] = true, [#list] = true }
            for k = 1, #list do if list[k].prot then keep[k] = true end end
            local stack, a = {}, 1
            for k = 2, #list do
                if keep[k] then
                    if k - a > 1 then stack[#stack + 1] = { a, k } end
                    a = k
                end
            end
            geo.phase, geo.keep, geo.stack, geo.eps = "thin", keep, stack, 1 / view.kref
        end
        return false
    elseif geo.phase == "thin" then
        local r = table.remove(geo.stack)
        if not r then geo.phase = "pieces" return false end
        local i0, i1 = r[1], r[2]
        local A, B = list[i0], list[i1]
        local best, bi = -1, nil
        for i = i0 + 1, i1 - 1 do
            local d = SegDist(list[i].x, list[i].y, A.x, A.y, B.x, B.y)
            if d > best then best, bi = d, i end
        end
        if bi and best > geo.eps then
            geo.keep[bi] = true
            geo.stack[#geo.stack + 1] = { i0, bi }
            geo.stack[#geo.stack + 1] = { bi, i1 }
        end
        return false
    end
    -- the pieces between the kept points, each with its error (V4.2)
    local d, way = g.data, g.data.way
    local pieces, last = {}, nil
    for k = 1, #list do
        if geo.keep[k] then
            if last then
                local A, B = list[last], list[k]
                local e = 0
                for i = last + 1, k - 1 do
                    local dd = SegDist(list[i].x, list[i].y, A.x, A.y, B.x, B.y)
                    if dd > e then e = dd end
                end
                if e > g.e then g.e = e end
                pieces[#pieces + 1] = { ax = A.x, ay = A.y, bx = B.x, by = B.y, a0 = A.arc, a1 = B.arc, i0 = last, i1 = k,
                    alpha = Pale(way.style, (A.arc + B.arc) / 2) and d.pale or d.alpha }
            end
            last = k
        end
    end
    g.pieces, g.geo = pieces, nil
    return true
end

---------------------------------------------------------------------------
-- placing a piece
---------------------------------------------------------------------------
local function Thickness(g) return (g.data and g.data.size or 4) / CanvasScale() end
local function Take1(g)
    local o = table.remove(g.free)
    if o then return o end
    if g.made >= O.SHARE[g.name] then return nil end -- waits for its group's giving back (V2.6)
    local f = FrameOf(g)
    local ok, l = pcall(f.CreateLine, f, nil, "ARTWORK")
    if not (ok and l) then return nil end
    g.made = g.made + 1
    O.made = (O.made or 0) + 1
    l.gcOwner = g.name
    return l
end
local function Place(g, o, p, ax, ay)
    local f = g.frame
    o:SetStartPoint("TOPLEFT", f, ax or p.ax, ay or p.ay)
    o:SetEndPoint("TOPLEFT", f, p.bx, p.by)
    o:SetThickness(Thickness(g))
    local rgb = g.data.rgb
    o:SetColorTexture(rgb[1], rgb[2], rgb[3], p.alpha or 0.9)
end

-- ways: the rest begins at `rest` (V2.2a, 1.4/1.5): a piece up to it hidden, the cut one from the way's point at it -
-- if the cut one keeps the tolerance; false: it does not (a new drawing from rest is due)
local function CutPiece(g, p, rest)
    if p.a1 <= rest then return "hide" end
    if p.a0 >= rest then return "keep" end
    local b = g.data.way.points
    local wx, wy = WaysAt(b, rest)
    local sx, sy = ToCanvas(wx, wy)
    if not sx then return "hide" end
    -- ((0.2.8-linie4) zoomed over k_ref without a new drawing - the pieces there keep the pixel: the cut keeps it at
    -- the zoom now as well)
    local eps, e = 1 / math.max(view.kref, view.now or 0), 0
    for i = p.i0 + 1, p.i1 - 1 do
        local q = g.pts[i]
        if q.arc > rest then
            local dd = SegDist(q.x, q.y, sx, sy, p.bx, p.by)
            if dd > e then e = dd end
        end
    end
    if e > eps + 1e-9 then return false end
    if e > g.e then g.e = e end
    return "cut", sx, sy
end

-- one piece of the build set (true), or nil: no object free yet; "redraw": the ways' tolerance asks for a new drawing
local function SetOne(g)
    local o = Take1(g)
    if not o then return nil end
    local p = g.pieces[g.i]
    if type(p) == "number" then
        p = RoutePiece(g.data, p)
        g.pieces[g.i] = p
    end
    o.gcOwner, o.gcSerial = g.name, g.serial
    local show, ax, ay = true, nil, nil
    if g.name == "ways" and g.rec then
        local r, sx, sy = CutPiece(g, p, g.rec.rest)
        if r == false then
            g.free[#g.free + 1] = o
            return "redraw"
        elseif r == "hide" then show = false
        elseif r == "cut" then ax, ay = sx, sy end
    elseif g.name == "route" and p.seg then
        show = g.ahead == nil or g.ahead[p.seg] == true
    end
    if p.none then show = false end
    Place(g, o, p, ax, ay)
    Shown(o, show)
    g.objs[g.i] = o
    g.i = g.i + 1
    g.set = g.set + 1
    if g.i > #g.pieces then g.state = "done" end
    return true
end

---------------------------------------------------------------------------
-- signatures (V2.2)
---------------------------------------------------------------------------
local function Look(d) return ("%s|%s|%.3f,%.3f,%.3f|%s"):format(tostring(d.style), tostring(d.size), d.rgb[1], d.rgb[2], d.rgb[3], tostring(d.instance)) end
local Sig = {}
function Sig.route(d)
    -- (the places to a tenth of a yard, as numbers: table.concat writes them without a format call each)
    local t, floor = { Look(d), d.round and "round" or "path", d.choice or "" }, math.floor
    for _, p in ipairs(d.points) do
        if p.wx then
            t[#t + 1] = floor(p.wx * 10 + 0.5)
            t[#t + 1] = floor(p.wy * 10 + 0.5)
        else
            t[#t + 1] = "-"
        end
    end
    return table.concat(t, "|")
end
function Sig.head(d) return ("%s|%.1f,%.1f|%.1f,%.1f|%s"):format(Look(d), d.px, d.py, d.tx, d.ty, tostring(d.alpha)) end
-- (the way is handed at every head tick: its signature made anew only when its look, net way or near changed - no
-- garbage a tick)
local waysSig = {}
function Sig.ways(d)
    local c, rgb = waysSig, d.rgb
    if c.s and c.style == d.style and c.size == d.size and c.r == rgb[1] and c.g == rgb[2] and c.b == rgb[3]
        and c.instance == d.instance and c.pub == d.way.pub and c.near == d.near then return c.s end
    c.style, c.size, c.r, c.g, c.b, c.instance, c.pub, c.near = d.style, d.size, rgb[1], rgb[2], rgb[3], d.instance, d.way.pub, d.near
    c.s = ("%s|%s|%s"):format(Look(d), tostring(d.way.pub), tostring(d.near))
    return c.s
end

---------------------------------------------------------------------------
-- a new drawing of a group: the decision line or dots before the first piece (V4.5); false: dots
---------------------------------------------------------------------------
local function Begin(g, startArc)
    -- (the times of /gcr mapdiag line status: a first drawing, or one in place of pieces there were)
    local kind = (#g.objs > 0 or g.returns[1]) and "redraw" or "first"
    NewSeries(g)
    g.kind, g.statDone = kind, false
    g.startArc = startArc
    local pieces, count = Geometry[g.name](g.data, g)
    g.count = count
    if not pieces then
        g.mode = "dots"
        g.stamp, g.dsig, g.dview = view.stamp, g.want, view
        if g.name == "ways" then
            -- ((0.2.8-linie4, Codex' M4 of linie3) what the count was made for: decided anew when the window changed -
            -- V2.2a's rule, as the dots' drawer of Route.lua places its dots anew)
            local way, r = g.data.way, g.drec or {}
            r.pub, r.near, r.srev, r.seg, r.at = way.pub, g.data.near, way.srev, way.seg, way.pos
            g.drec = r
        end
        return false
    end
    if g.mode ~= "line" then
        -- dots -> line: every dot of the group off the world map in one call, its queued ones dropped (V2.5)
        if ns.RouteDotsOff then ns.RouteDotsOff(g.name) end
    end
    g.mode = "line"
    g.pieces, g.i, g.set = pieces, 1, 0
    g.state = g.geo and "geo" or ((#pieces > 0) and "build" or "done")
    g.stamp, g.dsig = view.stamp, g.want
    g.t0, g.spent, g.frames = Clock(), 0, 0
    if g.name == "ways" then
        local way = g.data.way
        local rest = (startArc and g.rec and g.rec.rest) or (way.pos + 4)
        g.rec = { pub = way.pub, near = g.data.near, srev = way.srev, seg = way.seg, at = way.pos, rest = rest }
    end
    O.stats.builds = (O.stats.builds or 0) + 1
    return true
end

-- (0.2.8-linie4, Codex' M4 of linie3) the way on the dots by its count: another style (srev), segment, net way or look,
-- or 50 yd on since the count - the window may hold fewer pieces now
local function WaysMoved(g)
    local r, way = g.drec, g.data.way
    return not r or way.pub ~= r.pub or g.data.near ~= r.near or way.srev ~= r.srev or way.seg ~= r.seg
        or way.pos - r.at >= O.WAYS_REDRAW
end
-- V2.2a: the ways' record against the way now: "redraw", "carry" or nil (nothing)
local function WaysRule(g, way)
    local r = g.rec
    if not r or way.pub ~= r.pub or g.data.near ~= r.near or way.srev ~= r.srev or way.seg ~= r.seg
        or way.pos - r.at >= O.WAYS_REDRAW then return "redraw" end
    if way.pos + 4 > r.rest then return "carry" end
    return nil
end
-- carried forward (V2.2a, 1.4): the pieces set behind `rest` hidden, the cut one moved - before the frame is shown
local function Carry(g, rest)
    g.rec.rest = rest
    for i = 1, g.i - 1 do
        local o, p = g.objs[i], g.pieces[i]
        if o and o.gcShown ~= false then
            local r, sx, sy = CutPiece(g, p, rest)
            if r == false then return false end
            if r == "hide" then Shown(o, false)
            elseif r == "cut" then o:SetStartPoint("TOPLEFT", g.frame, sx, sy) end
        end
    end
    return true
end
-- the round's part ahead carried forward (V2.2a): SetShown for each piece whose part changed
local function Ahead(g, ahead)
    g.ahead = ahead
    for i = 1, g.i - 1 do
        local o, p = g.objs[i], g.pieces[i]
        local on = ahead[p.seg] == true and not p.none
        if o.gcShown ~= on then Shown(o, on) end
    end
end

---------------------------------------------------------------------------
-- V1.5/V1.5a: the check of the pins
---------------------------------------------------------------------------
local function Pools() return WorldMapFrame and type(WorldMapFrame.pinPools) == "table" and WorldMapFrame.pinPools or nil end
-- V1.4: too low = not a surface, not surely above the line by its real strata and level (a tie is too low)
local function TooLow(tpl, pin)
    if O.SURFACES[tpl] then return false end
    local okS, s = pcall(pin.GetFrameStrata, pin)
    local okL, l = pcall(pin.GetFrameLevel, pin)
    local a, b = O.STRATA[okS and s or ""], O.STRATA[strata or ""]
    if not (a and b and okL and type(l) == "number") then return true end
    if a ~= b then return a < b end
    return l <= Ldraw
end
O.TooLow = TooLow
local entries = {}
local function Queue(tpl, acq)
    if acq then
        scan.seq = scan.seq + 1
        scan.marks[tpl] = scan.seq
    end
    local e = scan.queued[tpl]
    if e then
        if acq then e.acq = true end
        return
    end
    -- (one entry per template, used again: at most one pass of a template is queued)
    e = entries[tpl]
    if not e then e = {} entries[tpl] = e end
    e.tpl, e.acq, e.list, e.i, e.startSeq = tpl, acq, nil, nil, nil
    scan.queued[tpl] = e
    -- (the new ones first, before the quiet look of every pool)
    if acq then
        local at = 1
        while scan.q[at] and scan.q[at].acq do at = at + 1 end
        table.insert(scan.q, at, e)
    else
        scan.q[#scan.q + 1] = e
    end
end
function O.QueueAll()
    local pools = Pools()
    if not pools then return end
    for tpl in pairs(pools) do Queue(tpl, false) end
end
local function Unresolved()
    for tpl in pairs(scan.marks) do return true end
    return false
end
-- the copy of a pool's active set, all in this frame or none (V1.5a): the clock read every BLOCK entries and after the
-- last part; nil when the deadline passed
-- (one list per template, filled anew at each pass: the pass every second makes no garbage of hundreds of entries)
local lists = {}
local function Copy(pool, deadline, tpl)
    local list, n = lists[tpl], 0
    if not list then list = {} lists[tpl] = list end
    local act = type(pool) == "table" and rawget(pool, "activeObjects")
    local t0 = Clock()
    local blockT = t0
    if type(act) == "table" then
        local k = next(act)
        while k ~= nil do
            n = n + 1
            list[n] = k
            if n % O.BLOCK == 0 then
                local now = Clock()
                O.stats.lastBlock = now - blockT
                blockT = now
                if now > deadline then return nil, n end
            end
            k = next(act, k)
        end
    elseif type(pool) == "table" and pool.EnumerateActive then
        for pin in pool:EnumerateActive() do
            n = n + 1
            list[n] = pin
            if n % O.BLOCK == 0 then
                local now = Clock()
                O.stats.lastBlock = now - blockT
                blockT = now
                if now > deadline then return nil, n end
            end
        end
    end
    for i = #list, n + 1, -1 do list[i] = nil end
    local now = Clock()
    if n % O.BLOCK ~= 0 then O.stats.lastBlock = now - blockT end
    O.stats.copy = now - t0
    if now - t0 > (O.stats.copyMax or 0) then O.stats.copyMax = now - t0 end
    return list, n
end
local function ViewDots(why)
    if not view or view.dots then return end
    view.dots, view.why = true, why
    O.prioHidden = false
    if holder then holder:Hide() end
    for _, n in ipairs(O.ORDER) do
        local g = G(n)
        if g.mode == "line" then NewSeries(g) end
        g.mode = "dots"
        g.stamp = view.stamp
        g.dsig = g.want
        g.dview = view
    end
    O.needRedraw = true
end
O.ViewDots = ViewDots
-- works on the check until `deadline`; copies only when `copy` (the priority: `whole` - nothing else of this frame's
-- priority before the first copy); gives true while there is more
local function ScanWork(deadline, copy, whole)
    local fresh = whole
    while scan.q[1] and not (view and view.dots) do
        local e = scan.q[1]
        if not e.list then
            if not copy then return true end
            local pools = Pools()
            local pool = pools and pools[e.tpl]
            whole = fresh
            e.startSeq = scan.marks[e.tpl]
            if pool then
                local list, n = Copy(pool, deadline, e.tpl)
                if not list then
                    O.stats.copyAbort = (O.stats.copyAbort or 0) + 1
                    if whole then
                        -- the copy alone does not fit into the whole priority: this view on the dots (V1.5a)
                        O.stats.tooBig = { tpl = e.tpl, n = n }
                        ViewDots("big")
                        return false
                    end
                    return true -- (first in the next frame, with the whole priority)
                end
                e.list, e.i = list, 1
            else
                e.list, e.i = {}, 1
            end
        end
        fresh = false
        local c0 = Clock()
        local list = e.list
        while e.i <= #list do
            local pin = list[e.i]
            e.i = e.i + 1
            if TooLow(e.tpl, pin) then
                O.stats.low = { tpl = e.tpl, level = select(2, pcall(pin.GetFrameLevel, pin)), strata = select(2, pcall(pin.GetFrameStrata, pin)) }
                O.stats.cmp = (O.stats.cmp or 0) + (Clock() - c0)
                ViewDots("low")
                return false
            end
            if e.i % O.BLOCK == 0 and Clock() > deadline then
                O.stats.cmp = (O.stats.cmp or 0) + (Clock() - c0)
                return true
            end
        end
        O.stats.cmp = (O.stats.cmp or 0) + (Clock() - c0)
        -- this pass is done: the template is clear if no AcquirePin marked it after the pass began
        table.remove(scan.q, 1)
        scan.queued[e.tpl] = nil
        if scan.marks[e.tpl] and scan.marks[e.tpl] ~= e.startSeq then
            Queue(e.tpl, false)
            scan.queued[e.tpl].acq = true
        elseif scan.marks[e.tpl] then
            scan.marks[e.tpl] = nil
        end
        if Clock() > deadline then return scan.q[1] ~= nil end
    end
    return scan.q[1] ~= nil
end

---------------------------------------------------------------------------
-- the view (V1.5 row 1, V2.4, V2.7)
---------------------------------------------------------------------------
local hookedFns = {}
local function HookMap()
    local f = WorldMapFrame
    if not (f and hooksecurefunc) then return end
    local function Hook(name, fn)
        local cur = f[name]
        if type(cur) == "function" and hookedFns[name] ~= cur then
            hooksecurefunc(f, name, fn)
            hookedFns[name] = f[name]
        end
    end
    Hook("AcquirePin", function(_, tpl) if view and not view.dots and tpl then Queue(tpl, true) end end)
    Hook("ReapplyPinFrameLevels", function() O.levelDirty = true end)
    Hook("OnMapChanged", function() O.Stale() end)
    Hook("OnCanvasSizeChanged", function() O.Stale() end)
    Hook("OnCanvasScaleChanged", function() O.Zoomed() end)
end
local function HookManager(man)
    if not man or hookedMan[man] or not hooksecurefunc then return end
    hookedMan[man] = true
    for _, m in ipairs({ "AddFrameLevel", "InsertFrameLevelAbove", "InsertFrameLevelBelow", "SetOverride", "ClearOverride" }) do
        if type(man[m]) == "function" then hooksecurefunc(man, m, function() O.levelDirty = true end) end
    end
end

-- a view begins: the level, the frames, the stamp, the whole check before the first piece
local function ViewStart()
    if holder then holder:Hide() end
    local canvas = Canvas()
    local map = MapID()
    view = { map = map, w = canvas and canvas:GetWidth() or 0, h = canvas and canvas:GetHeight() or 0, ready = false }
    view.key = ("%s|%s|%s"):format(tostring(map), tostring(view.w), tostring(view.h))
    O.view = view
    O.prioHidden = false
    scan.q, scan.queued, scan.marks = {}, {}, {}
    local off = Disabled()
    if off then view.dots, view.why = true, off return end
    if not (canvas and map and HBD and HBD.GetZoneCoordinatesFromWorld) then view.dots, view.why = true, "nomap" return end
    local l, case, man = ns.MapLineLevel(WorldMapFrame)
    levelCase = case
    O.levelCase = case
    if not l then view.dots, view.why = true, "level" return end
    L = l
    HookManager(man)
    HookMap()
    if not holder then
        holder = CreateFrame("Frame", nil, canvas)
        holder:EnableMouse(false)
        if holder.EnableMouseWheel then holder:EnableMouseWheel(false) end
        O.holder = holder
    elseif holder:GetParent() ~= canvas then
        holder:SetParent(canvas)
    end
    holder:ClearAllPoints()
    holder:SetAllPoints(canvas)
    if type(holder.CreateLine) ~= "function" then view.dots, view.why = true, "noline" holder:Hide() return end
    SetLevels()
    view.kref, view.now = KRef()
    view.stamp = ("%s|%.5f"):format(view.key, view.kref)
    holder:Hide()
    for _, n in ipairs(O.ORDER) do if G(n).frame then G(n).frame:Hide() end end
    O.QueueAll()
    O.nextScan = GetTime() + O.RESCAN
    O.Driver()
end
-- the view of the map now (nil: closed); a new one for another map, size, or after the closing
function O.EnsureView()
    if not MapOpen() then return nil end
    local canvas = Canvas()
    -- (the map and its size compared as they are: no key string at every tick; O.Stale clears the key)
    local map, w, h = MapID(), canvas and canvas:GetWidth() or 0, canvas and canvas:GetHeight() or 0
    if not view or view.closed or not view.key or view.map ~= map or view.w ~= w or view.h ~= h
        or (view.why == "off" and not Disabled()) then
        local was = view
        ViewStart()
        O.stats.views = (O.stats.views or 0) + 1
        if was and was.stamp ~= view.stamp then
            -- another view: every group's frame off now (its data kept: drawn anew for this view once it is clear)
            for _, n in ipairs(O.ORDER) do
                local g = G(n)
                if g.frame then g.frame:Hide() end
            end
        end
        if not view.dots then O.Step(true) end
    end
    return view
end
function O.Stale()
    if view then view.key = nil end
    if MapOpen() and (G("route").data or G("head").data or G("ways").data) then
        -- ((0.2.8-linie5) the map's hook, outside our step: in the frame's account, its own part booked as the view's)
        local RR = O.Account()
        local t0, s0, st0 = Clock(), RR.workSpent, O.stepTotal
        O.EnsureView()
        local el = Clock() - t0
        RR.workSpent = s0 + el
        local f = O.Fr()
        f.view = f.view + math.max(0, el - (O.stepTotal - st0))
        O.Seen(RR)
    end
end
function O.Closed()
    if view then view.closed = true end
    if holder then holder:Hide() end
    if O.driver then O.driver:Hide() end
end

---------------------------------------------------------------------------
-- what Route.lua hands: "line" (drawn here), "wait" (not yet: nothing on the world map), "dots" (Route draws the dots)
---------------------------------------------------------------------------
O.Sig = Sig
-- (the frame's account of ns.RouteRound: one account with the dots, V3)
local function Account()
    local RR = ns.RouteRound
    local frame = GetTime()
    if RR.workFrame ~= frame then
        RR.workFrame, RR.workSpent, RR.workBegun = frame, 0, false
        RR.costMax = (RR.costMax or 0) / 2
    end
    return RR
end
O.Account = Account
-- (0.2.8-linie5, Sven's play test of linie4: "frame sum max 2.109 ms", our step at most 1.505 ms) the frame's record of
-- our work by its parts - the hand-overs of Route.lua (Take, by group), the head drawn, the check of the pins, the view
-- (a new view, the zoom), the drawing, the widths; the rest of the account is the dots' drawer's. Booked at every way
-- out of our work (a hand-over after the step too: before, only the end of a step was looked at).
-- ((0.2.8-linie8, Codex' R7-M1 of linie7) no guess any more of what may still come in a frame (Hold, the head's
-- reserve): the head is drawn in the step, first - see O.Step)
local fr = { take = 0, route = 0, head = 0, ways = 0, headDraw = 0, check = 0, view = 0, draw = 0, width = 0 }
local function Fr()
    local id = GetTime()
    if fr.id ~= id then
        fr.id, fr.take, fr.route, fr.head, fr.ways, fr.over = id, 0, 0, 0, 0, false
        fr.headDraw, fr.check, fr.view, fr.draw, fr.width = 0, 0, 0, 0, 0
    end
    return fr
end
O.Fr = Fr
-- the frame's sum looked at (at each way out of our work): its largest with its parts, the frames over the budget
local function Seen(RR)
    local f = Fr()
    local sum = RR.workSpent
    if sum > (O.stats.frameMax or 0) then
        O.stats.frameMax = sum
        local p = O.stats.frameParts or {}
        p.route, p.head, p.ways, p.check, p.view, p.draw, p.width = f.route, f.head + f.headDraw, f.ways, f.check, f.view, f.draw, f.width
        p.other = math.max(0, sum - (f.take + f.headDraw + f.check + f.view + f.draw + f.width))
        O.stats.frameParts = p
    end
    if sum > RR.BUDGET + 1e-9 and not f.over then
        f.over = true
        O.stats.over = (O.stats.over or 0) + 1
    end
end
O.Seen = Seen
O.stepTotal = 0
-- ((0.2.8-linie8) the head handed: only kept - drawn by the next step, as its first work. The answer is what the step
-- will do: "dots" at once where the dots are this view's decision (Route.lua draws them in this call), "wait" while the
-- view is not clear, else "line" - the head's old line (or its old dots) stays shown until the step has drawn the new)
local function TakeHead(g)
    if not view or view.closed then return "wait" end
    if view.dots then return O.Apply(g) end
    if not view.ready then return "wait" end
    if g.mode == "dots" and g.dsig == g.want and g.dview == view then return "dots" end
    if not (g.mode == "line" and g.dsig == g.want and g.stamp == view.stamp) then
        O.headDue = true
        O.Driver()
    end
    return "line"
end
function O.Take(name, data)
    if Disabled() then
        if O.groups[name] and (O.groups[name].mode == "line" or O.groups[name].data) then Clear(O.groups[name]) end
        return "dots"
    end
    local g = G(name)
    g.data = data
    if not MapOpen() then
        g.want = Sig[name](data)
        return "wait"
    end
    local RR = Account()
    local t0, s0, st0 = Clock(), RR.workSpent, O.stepTotal
    -- ((0.2.8-linie5) the signature in the account too: the route's goes over every point of it)
    g.want = Sig[name](data)
    O.inTake = name
    O.EnsureView()
    local r
    if name == "head" then r = TakeHead(g) else r = O.Apply(g) end
    O.inTake = nil
    -- (its time is the frame's too)
    local el = Clock() - t0
    RR.workSpent = s0 + el
    -- (a step inside it - a new view - booked its own parts)
    local own = math.max(0, el - (O.stepTotal - st0))
    local f = Fr()
    f.take = f.take + own
    f[name] = f[name] + own
    Seen(RR)
    return r
end
-- the group against the view and its data now: the same as Take's answer
function O.Apply(g)
    if not view or view.closed or not MapOpen() then return "wait" end
    if view.dots then
        if g.mode == "line" then NewSeries(g) end
        g.mode = "dots"
        return "dots"
    end
    if not view.ready then return "wait" end
    if not g.data then return "wait" end
    -- (the dots are this view's decision: a new view - the map shown again, the cause maybe gone - decides anew; the
    -- line is carried into a view of the same stamp)
    -- (the way's count anew when its window changed: a smaller one may fit the share again)
    if g.mode == "dots" and g.dsig == g.want and g.dview == view and not (g.name == "ways" and WaysMoved(g)) then return "dots" end
    if g.mode == "line" and g.dsig == g.want and g.stamp == view.stamp then
        if g.name == "ways" then
            local rule = WaysRule(g, g.data.way)
            if rule == "redraw" then
                if not Begin(g) then return "dots" end
            elseif rule == "carry" then
                if not Carry(g, g.data.way.pos + 4) then
                    O.stats.tolRedraw = (O.stats.tolRedraw or 0) + 1
                    if not Begin(g, g.rec.rest) then return "dots" end
                end
            end
        elseif g.name == "route" and g.data.ahead and g.data.ahead ~= g.ahead then
            Ahead(g, g.data.ahead)
        end
    else
        if not Begin(g) then return "dots" end
        if g.name == "route" then g.ahead = g.data.ahead end
    end
    -- the head is two pieces at most: given back and set at once (its frame never waits for a drawing)
    if g.name == "head" then O.Work(g, nil) end
    ShowCheck(g)
    O.Driver()
    return "line"
end

---------------------------------------------------------------------------
-- V3: the work of a frame - in the account of ns.RouteRound (one account with the dots)
---------------------------------------------------------------------------
local function Room(RR, t0)
    local spent = RR.workSpent + (Clock() - t0)
    if not RR.workBegun then return true end
    return spent + (RR.costMax or 0) <= RR.BUDGET - RR.RESERVE and RR.BUDGET - spent >= RR.FREE
end
O.Room = Room
local function Cost(RR, c0)
    if not RR then return end
    RR.workBegun = true
    local c = Clock() - c0
    if c > (RR.costMax or 0) then RR.costMax = c end
end
-- one group's giving back and building, while there is room (RR nil: all of it, now)
function O.Work(g, RR, t0)
    while g.returns[1] do
        if RR and not Room(RR, t0) then ShowCheck(g) return end
        local c0 = Clock()
        GiveBack(g, 16)
        Cost(RR, c0)
    end
    -- (the way's geometry first, in units of the account)
    while g.geo and g.mode == "line" and view and view.ready and not view.dots and g.stamp == view.stamp do
        if RR and not Room(RR, t0) then ShowCheck(g) return end
        local c0 = Clock()
        local done = GeoStep(g)
        Cost(RR, c0)
        if done then g.state = (#g.pieces > 0) and "build" or "done" end
    end
    if g.mode == "line" and g.pieces and g.state == "build" and view and view.ready and not view.dots and g.stamp == view.stamp then
        while g.i <= #g.pieces do
            if RR and not Room(RR, t0) then break end
            local c0 = Clock()
            local r = SetOne(g)
            Cost(RR, c0)
            if r == nil then break end -- (no object free yet: its group's giving back first)
            if r == "redraw" then
                -- (a piece set later does not keep the tolerance cut at rest: a new drawing from rest, V2.2a)
                O.stats.tolRedraw = (O.stats.tolRedraw or 0) + 1
                if not Begin(g, g.rec.rest) then O.needRedraw = true ShowCheck(g) return end
                return O.Work(g, RR, t0)
            end
        end
        if g.state == "done" and not g.statDone then
            g.statDone = true
            local s = { n = #g.pieces, frames = math.max(1, g.frames), ms = g.spent, wall = Clock() - g.t0 }
            O.stats[g.name .. "." .. g.kind] = s
            O.stats[g.name] = s
        end
    end
    ShowCheck(g)
end

-- V4.3: the error of each group against the zoom now; over a pixel: off in this call, drawn anew for it
-- ((0.2.8-linie4, Codex' M3 of linie3) a geometry not done yet is thinned against k_ref (its error at most 1/k_ref): over
-- k_ref that is more than a pixel - drawn anew for the zoom now before its first piece is shown, not after it)
local function ZoomCheck()
    if not (view and view.ready and not view.dots) then return end
    local now = PixelsPerUnit()
    view.now = now
    local over = now > view.kref * (1 + 1e-9)
    for _, n in ipairs(O.ORDER) do
        local g = G(n)
        if g.mode == "line" and ((over and g.geo) or (g.pieces and g.e * now > 1 + 1e-9)) then
            view.kref = math.max(KRef(), view.kref)
            view.stamp = ("%s|%.5f"):format(tostring(view.key), view.kref)
            O.stats.zoomRedraw = (O.stats.zoomRedraw or 0) + 1
            for _, m in ipairs(O.ORDER) do
                local h = G(m)
                if h.mode == "line" and h.data then
                    if not Begin(h, h.name == "ways" and h.startArc or nil) then O.needRedraw = true end
                    if h.name == "route" then h.ahead = h.data.ahead end
                end
            end
            return
        end
    end
end
O.ZoomCheck = ZoomCheck
-- the canvas' scale changed: the check now, before the frame is drawn; the widths in portions
function O.Zoomed()
    if not (view and view.ready and not view.dots) then return end
    -- ((0.2.8-linie5) in the frame's account: the map's hook, outside our step)
    local RR, t0 = Account(), Clock()
    ZoomCheck()
    O.widthJob = { g = 1, i = 1, spent = 0, frames = 0, biggest = 0 }
    O.stats.zooms = (O.stats.zooms or 0) + 1
    local el = Clock() - t0
    RR.workSpent = RR.workSpent + el
    local f = Fr()
    f.view = f.view + el
    Seen(RR)
end
local function WidthWork(RR, t0)
    local job = O.widthJob
    local c0 = Clock()
    job.frames = job.frames + 1
    while job.g <= #O.ORDER do
        local g = G(O.ORDER[job.g])
        local th = Thickness(g)
        while job.i <= #g.objs do
            if not Room(RR, t0) then
                local c = Clock() - c0
                job.spent = job.spent + c
                if c > job.biggest then job.biggest = c end
                return
            end
            local o = g.objs[job.i]
            if o then o:SetThickness(th) end
            job.i = job.i + 1
            RR.workBegun = true
        end
        job.g, job.i = job.g + 1, 1
    end
    local c = Clock() - c0
    job.spent = job.spent + c
    if c > job.biggest then job.biggest = c end
    O.stats.width = { ms = job.spent, frames = job.frames, biggest = job.biggest }
    O.widthJob = nil
end

-- the step of a frame (V3): ((0.2.8-linie8) the head handed since the last step first - whole, whatever it costs), the
-- new pins (priority), the rest of the check, each group's giving back and building head -> ways -> route, the widths,
-- then the dots' drawer of Route.lua (RouteRound.Work) with what is left: one order a frame from one account
function O.Step(sync)
    if not view or view.closed then
        if O.driver and not sync then O.driver:Hide() end
        return
    end
    local RR = Account()
    local t0 = Clock()
    local f = Fr()
    local chk, hd = 0, 0
    -- ((0.2.8-linie4) the hidden switch off with the map open: this view on the dots - no more checks of the pins, the
    -- old pieces given back; on again: a new view, EnsureView)
    if not view.dots and Disabled() then
        view.dots, view.why, O.prioHidden = true, "off", false
        if holder then holder:Hide() end
    end
    local c1 = Clock()
    if not view.dots then
        if O.levelDirty then
            -- (a manager's hook or ReapplyPinFrameLevels: L and L_draw anew, then the whole check, V1.5)
            O.levelDirty = false
            local l = ns.MapLineLevel(WorldMapFrame)
            if not l then ViewDots("level") else L = l SetLevels() O.QueueAll() end
        end
        -- ((0.2.8-linie8) a time ahead of the clock counts as past: the next scan never waits longer than RESCAN)
        local now = GetTime()
        if not sync and (now >= (O.nextScan or 0) or O.nextScan > now + O.RESCAN) then
            O.nextScan = now + O.RESCAN
            O.QueueAll()
        end
    end
    -- ((0.2.8-linie8, Codex' R7-M1 of linie7) 0. the head handed since the last step: drawn first and whole - its old
    -- line (or old dots) stood until now, the new one stands from now. Whatever it costs: what is after it in this frame
    -- waits for the next (it takes up the account)
    if O.headDue then
        O.headDue = false
        local g = G("head")
        if g.data then
            local h0 = Clock()
            if O.Apply(g) == "dots" then O.needRedraw = true end
            RR.workBegun = true
            hd = Clock() - h0
        end
    end
    if not view.dots then
        -- 0. the priority: the templates not clear yet, up to the threshold; still open after it - the holder off now
        -- ((0.2.8-linie4, Codex' M2 of linie3) within the frame's account: what was spent before our step counts - the
        -- threshold at most what is left of BUDGET - RESERVE (the reserve for the last block of 64 read past it); nothing
        -- left: no copy, no comparison in this frame, the line off while a new pin is not checked, the check in a frame
        -- with room. A copy is "too big" (the dots) only when the whole threshold was there for it)
        local p0 = Clock()
        local prio = math.min(O.PRIORITY, RR.BUDGET - RR.RESERVE - (RR.workSpent + (p0 - t0)))
        local more
        if prio > 0 then
            more = ScanWork(p0 + prio, true, prio >= O.PRIORITY)
        else
            more = scan.q[1] ~= nil
            O.stats.prioWait = (O.stats.prioWait or 0) + 1
        end
        local pr = Clock() - p0
        chk = Clock() - c1
        O.stats.prio = pr
        if pr > (O.stats.prioMax or 0) then O.stats.prioMax = pr end
        RR.workBegun = true
        if not view.dots then
            O.prioHidden = Unresolved()
            -- 2. the rest of the check in the account (the comparisons of copies made; no new copy)
            if more and Room(RR, t0) then
                local left = RR.BUDGET - RR.RESERVE - (RR.workSpent + (Clock() - t0))
                if left > 0 then ScanWork(Clock() + left, false) end
                O.prioHidden = Unresolved()
            end
            chk = Clock() - c1
            if not view.ready and not scan.q[1] then
                -- the view is clear: every group with data is drawn for it (or carried forward), before it is shown
                view.ready = true
                O.prioHidden = false
                for _, n in ipairs(O.ORDER) do
                    local g = G(n)
                    if g.data then
                        if O.Apply(g) == "dots" and O.inTake ~= n then O.needRedraw = true end
                    end
                end
            end
        end
    end
    if holder then
        if HolderShouldShow() then holder:Show() else holder:Hide() end
    end
    local drw, wid = 0, 0
    if view.ready and not view.dots then
        ZoomCheck()
        for _, n in ipairs(O.ORDER) do
            local g = G(n)
            local building = g.state == "build" or g.state == "geo"
            if building then g.frames = (g.frames or 0) + 1 end
            local c0 = Clock()
            O.Work(g, RR, t0)
            local w = Clock() - c0
            drw = drw + w
            if building then g.spent = (g.spent or 0) + w end
        end
        if O.widthJob then
            local c0 = Clock()
            WidthWork(RR, t0)
            wid = Clock() - c0
        end
    else
        local c0 = Clock()
        for _, n in ipairs(O.ORDER) do O.Work(G(n), RR, t0) end
        drw = Clock() - c0
    end
    local used = Clock() - t0
    RR.workSpent = RR.workSpent + used
    O.stepTotal = O.stepTotal + used
    O.stats.step = used
    if used > (O.stats.stepMax or 0) then O.stats.stepMax = used end
    f.headDraw = f.headDraw + hd
    f.check = f.check + chk
    f.draw = f.draw + drw
    f.width = f.width + wid
    f.view = f.view + math.max(0, used - hd - chk - drw - wid)
    -- ((0.2.8-linie8) last: the dots of Route.lua that wait (its drawer leaves them to this step while it runs, see
    -- O.DrivesRound) - its own rule of the account: a dot only while there is room after all of the above)
    local round = ns.RouteRound
    if not sync and round and round.q and round.qi <= #round.q and round.qArgs and round.Work then round.Work() end
    Seen(RR)
    -- the dots of a group that went over to them: Route.lua draws them (not from inside its own drawing)
    if O.needRedraw and not O.inTake and not sync then
        O.needRedraw = false
        if ns.RedrawRouteLine then ns.RedrawRouteLine() end
    end
    -- ((0.2.8-linie4, Codex' M1 of linie3) on the dots the driver goes off only once every old piece is given back)
    if O.driver and view.dots and not O.needRedraw and not Pending() then O.driver:Hide() end
end

-- ((0.2.8-linie8) whether this step runs in the frames now: then the dots' drawer of Route.lua leaves its work to it
-- (Route.lua's driver asks), so that the order of a frame is ours - head, check, groups, then the dots
function O.DrivesRound()
    return O.driver ~= nil and O.driver:IsShown() and view ~= nil and not view.closed
end
-- the frame that runs the step while the map is open
function O.Driver()
    if not O.driver then
        O.driver = CreateFrame("Frame")
        O.driver:SetScript("OnUpdate", Wrap("Route", function() O.Step() end))
    end
    if MapOpen() then O.driver:Show() end
end

---------------------------------------------------------------------------
-- events: the level at the login (V1.3), the map closed (V2.4), the UI's scale (V2.7)
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("UI_SCALE_CHANGED")
ev:RegisterEvent("DISPLAY_SIZE_CHANGED")
ev:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        -- ((0.2.8-linie6) nothing at the login any more: the level is read when a view begins - nothing to register)
    elseif view and view.ready and not view.dots then
        -- another scale of the UI: k_ref anew; a group whose error no longer fits is drawn anew (V4.3)
        view.kref = math.max(KRef(), view.kref or 0)
        ZoomCheck()
    end
end)
if WorldMapFrame and WorldMapFrame.HookScript then
    WorldMapFrame:HookScript("OnHide", function() O.Closed() end)
end

---------------------------------------------------------------------------
-- /gcr mapdiag line status (Sven's play test): the level, the view, the pins counted, the groups, the times
---------------------------------------------------------------------------
function O.StatusLines()
    local out = {}
    local function Add(s) out[#out + 1] = s end
    local l, case = L, O.levelCase
    local man = WorldMapFrame and Manager(WorldMapFrame)
    if not l and man then l, case = ns.MapLineLevel(WorldMapFrame) end
    Add(("overlay line: %s; level %s (%s), drawn at %s, strata %s; anchor %s"):format(Disabled() and "OFF (db.routeOverlayOff: the dots of 0.2.7)" or "on",
        tostring(l or "-"), tostring(case and (CASES[case] or case) or "not asked yet"), tostring(Ldraw or "-"), tostring(strata or "-"), O.ANCHOR))
    -- ((0.2.8-linie6) the map's types on the line's level: their pins would be level with it (the dots); a type of our
    -- name left by linie1-linie5 is gone after a /reload)
    if man and l then
        local at = O.TypesAt(man, Ldraw or l)
        local defs = type(man.definitions) == "table" and man.definitions or {}
        Add(("types of the map on the line's level: %s; %s"):format(#at > 0 and table.concat(at, ", ") or "none",
            defs[O.TYPE] and (O.TYPE .. " is in the manager (not from this version - a /reload clears it)") or "no type of Gathercraft in the manager"))
    end
    if not view then
        Add("view: none (the map closed or no route line drawn yet)")
    else
        local now, kmax, minS, maxS = PixelsPerUnit()
        Add(("view: map %s, canvas %d x %d, %s%s; zoom now %.2f (min %s, max %s), px a canvas unit %.3f, k_ref %.3f"):format(tostring(view.map), view.w or 0, view.h or 0,
            view.closed and "closed" or (view.dots and ("DOTS (" .. tostring(view.why) .. ")") or (view.ready and "ready" or "checking")),
            O.prioHidden and ", line hidden while new pins are checked" or "", CanvasScale(), tostring(minS or "-"), tostring(maxS or "-"), now, view.kref or 0))
        if O.stats.low then Add(("  too low: %s at level %s, strata %s"):format(tostring(O.stats.low.tpl), tostring(O.stats.low.level), tostring(O.stats.low.strata))) end
        if O.stats.tooBig then Add(("  template too big to check: %s (%d entries copied before the abort)"):format(tostring(O.stats.tooBig.tpl), O.stats.tooBig.n or 0)) end
    end
    -- the pins of every kind against our level
    local pools = Pools()
    if pools then
        local names = {}
        for t in pairs(pools) do names[#names + 1] = t end
        table.sort(names)
        Add(("pins: %d kinds"):format(#names))
        for _, t in ipairs(names) do
            local n, shown, mouse, low, lo, hi, st = 0, 0, 0, 0, nil, nil, nil
            pcall(function()
                for pin in pools[t]:EnumerateActive() do
                    n = n + 1
                    local lv = pin:GetFrameLevel()
                    if pin:IsShown() then shown = shown + 1 end
                    if pin:IsMouseEnabled() then mouse = mouse + 1 end
                    if not lo or lv < lo then lo = lv end
                    if not hi or lv > hi then hi = lv end
                    local s = pin:GetFrameStrata()
                    if st == nil then st = s elseif st ~= s then st = "mixed" end
                    if Ldraw and TooLow(t, pin) then low = low + 1 end
                end
            end)
            Add(("  %s %d (shown %d, levels %s-%s, strata %s, mouse %d%s)"):format(t, n, shown, tostring(lo or "-"), tostring(hi or "-"), tostring(st or "-"), mouse,
                O.SURFACES[t] and ", a surface" or (", too low " .. low)))
        end
    end
    -- V1.7: frames on the canvas that are no pin, at or below our level (named only)
    local canvas = Canvas()
    if canvas and canvas.GetChildren and Ldraw then
        -- ((0.2.8-linie5, Sven's 92 frames) shown and taking the mouse counted, the names of those that take it: the line
        -- takes no mouse (holder and groups EnableMouse(false), lines are regions), a click on such a frame goes to it)
        local other, shown, mouse, names = 0, 0, 0, {}
        pcall(function()
            for _, c in ipairs({ canvas:GetChildren() }) do
                if c ~= holder and not c.pinTemplate and c.GetFrameLevel and c:GetFrameLevel() <= Ldraw then
                    other = other + 1
                    if c.IsShown and c:IsShown() then
                        shown = shown + 1
                        if c.IsMouseEnabled and c:IsMouseEnabled() then
                            mouse = mouse + 1
                            if #names < 5 then
                                local nm = (c.GetName and c:GetName()) or (c.GetDebugName and c:GetDebugName())
                                names[#names + 1] = (nm and nm ~= "") and nm or "unnamed"
                            end
                        end
                    end
                end
            end
        end)
        local nm = mouse > 0 and (": " .. table.concat(names, ", ") .. (mouse > #names and ", ..." or "")) or ""
        Add(("frames on the canvas that are no pin, at or below the line: %d (shown %d, taking the mouse %d%s) - not checked: no template; the line takes no mouse, a click goes to them"):format(other, shown, mouse, nm))
    end
    for _, n in ipairs(O.ORDER) do
        local g = G(n)
        local s = O.stats[n]
        Add(("group %s: %s, %s, serial %d, pieces %d/%d (count %s, share %d), objects %d, old shown %d, error %.3f px%s"):format(n, tostring(g.mode or "-"), g.state,
            g.serial, g.set or 0, g.pieces and #g.pieces or 0, tostring(g.count or "-"), O.SHARE[n], g.made, g.altVisible, g.e * (PixelsPerUnit()),
            s and (" | last drawing: %d pieces, %.2f ms work in %d frames, %.0f ms until whole"):format(s.n, s.ms or 0, s.frames or 0, s.wall or 0) or ""))
        if n == "head" and not g.mode and g.state == "empty" then
            -- ((0.2.8-linie5, Sven's "group head: empty") while a way along your paths leads, that way is the head
            local w = G("ways")
            out[#out] = out[#out] .. ((w.data and w.mode) and "; the way along your paths is the head now (group ways)"
                or "; no head now (no target, or the line is drawn anew)")
        end
    end
    local st = O.stats
    local fp = st.frameParts or {}
    -- ((0.2.8-linie8) the head: its hand-over and its drawing at the start of the step together)
    Add(("times: frame sum max %.3f ms (hand-overs: route %.3f, ways %.3f; head %.3f; check %.3f; view %.3f; drawing %.3f; widths %.3f; others %.3f), frames over 2 ms %d"):format(
        st.frameMax or 0, fp.route or 0, fp.ways or 0, fp.head or 0, fp.check or 0, fp.view or 0, fp.draw or 0, fp.width or 0, fp.other or 0, st.over or 0))
    Add(("times: step max %.3f ms, copy last %.4f ms (max %.4f, last block %.4f), checks %.3f ms in all, widths %s, aborted copies %d, drawings anew for the zoom %d, for the tolerance %d"):format(
        st.stepMax or 0, st.copy or 0, st.copyMax or 0, st.lastBlock or 0, st.cmp or 0,
        st.width and ("%.3f ms in %d frames"):format(st.width.ms, st.width.frames) or "-", st.copyAbort or 0, st.zoomRedraw or 0, st.tolRedraw or 0))
    return out
end
