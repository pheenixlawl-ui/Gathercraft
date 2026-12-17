-- (0.2.8-linie3) The tests of the overlay line on the world map (RouteOverlay.lua), one part a smoke step. The contract
-- is the concept "Overlay-Linie auf der Weltkarte", Fassung 1.5 (02-Uebergabe/2026-12-05_claude-code_konzept_overlay-
-- linie_fassung1-5.md); the parts follow its acceptance (section 8) and its cases V2.8 and V4.6.
--   The map here is a mock of its own, after Blizzard's code of Classic Era (Blizzard_MapCanvas): the manager of pin
--   levels (MapCanvas_PinFrameLevelsManager.lua, as it is), the pools of pins with their active sets, AcquirePin (the
--   pool, pin.pinTemplate, Show, OnAcquired, the level applied), ReapplyPinFrameLevels, a scroll container with its
--   largest zoom. Lines (CreateLine) keep their anchors, width, colour.
--   Every frame is checked at what is to be seen: the lines shown (their frames shown) with their anchors, the
--   HereBeDragons dots of each group, no piece of an old series, a group never in two looks, no piece over 1 pixel.
--   The clock is the test's own (each call to the map costs what the part says) - the real one where a part says so.
local floor, sqrt, max, min, abs = math.floor, math.sqrt, math.max, math.min, math.abs

-- Blizzard's MapCanvasPinFrameLevelsManagerMixin (Classic Era), as it is
local function NewManager()
    local MAX_FRAME_LEVEL, MIN_FRAME_LEVEL = 9000, 0
    local m = { inserts = 0 }
    m.definitions = { PIN_FRAME_LEVEL_DEFAULT = { startLevel = 2000, range = 1 } }
    m.topMostDefinition = m.definitions.PIN_FRAME_LEVEL_DEFAULT
    m.minLevel, m.maxLevel = 2000, 2000
    function m:AddDefinition(t, range, targetLevel, comparisonMod)
        if targetLevel > self:GetFrameLevelStart("PIN_FRAME_LEVEL_DEFAULT") then
            if self.maxLevel + range > MAX_FRAME_LEVEL then return false end
            for _, d in pairs(self.definitions) do
                if d.startLevel > targetLevel + comparisonMod then d.startLevel = d.startLevel + range end
            end
            self.maxLevel = self.maxLevel + range
        else
            if self.minLevel - range < MIN_FRAME_LEVEL then return false end
            for _, d in pairs(self.definitions) do
                if d.startLevel < targetLevel + comparisonMod then d.startLevel = d.startLevel - range end
            end
            self.minLevel = self.minLevel - range
        end
        self.definitions[t] = { startLevel = targetLevel, range = range }
        if self.topMostDefinition.startLevel < targetLevel then self.topMostDefinition = self.definitions[t] end
        return true
    end
    function m:AddFrameLevel(t, range)
        if self.definitions[t] or t == "PIN_FRAME_LEVEL_TOPMOST" then return false end
        return self:AddDefinition(t, range or 1, self.maxLevel + 1, 0)
    end
    function m:InsertFrameLevelAbove(t, rel, range)
        local r = self.definitions[rel]
        if not r or self.definitions[t] or t == "PIN_FRAME_LEVEL_TOPMOST" then return false end
        range = range or 1
        local target, mod
        if r.startLevel < self:GetFrameLevelStart("PIN_FRAME_LEVEL_DEFAULT") then
            target, mod = r.startLevel + r.range - range, range - r.range + 1
        else
            target, mod = r.startLevel + r.range, -1
        end
        local ok = self:AddDefinition(t, range, target, mod)
        if ok then self.inserts = self.inserts + 1 end
        return ok
    end
    function m:InsertFrameLevelBelow(t, rel, range)
        local r = self.definitions[rel]
        if not r or self.definitions[t] or t == "PIN_FRAME_LEVEL_TOPMOST" then return false end
        range = range or 1
        local target, mod
        if r.startLevel <= self:GetFrameLevelStart("PIN_FRAME_LEVEL_DEFAULT") then
            target, mod = r.startLevel - range, range
        else
            target, mod = r.startLevel, -1
        end
        return self:AddDefinition(t, range, target, mod)
    end
    function m:SetOverride(t, o)
        local d = self.definitions[t]
        if not d or not self.definitions[o] or d.overrideType == o then return false end
        d.overrideType = o
        return true
    end
    function m:ClearOverride(t)
        local d = self.definitions[t]
        if not d or not d.overrideType then return false end
        d.overrideType = nil
        return true
    end
    function m:GetFrameLevelStart(t)
        local d = self.definitions[t] or self.definitions.PIN_FRAME_LEVEL_DEFAULT
        if d.overrideType then d = self.definitions[d.overrideType] end
        return d.startLevel
    end
    function m:GetValidFrameLevel(t, index)
        local d
        if t == "PIN_FRAME_LEVEL_TOPMOST" then d = self.topMostDefinition
        else
            d = self.definitions[t] or self.definitions.PIN_FRAME_LEVEL_DEFAULT
            if d.overrideType then d = self.definitions[d.overrideType] end
        end
        return d.startLevel + max(1, min(index or 1, d.range)) - 1
    end
    return m
end
-- the types in the order Forever's map has them (the inventory of 04.12.: exploration 2002, the Plunderstorm circle
-- 2003, fog 2006, quest blob 2007, scenario blob 2008, highlight 2009, HereBeDragons 2023, quest pins 2740-, group
-- members 2920) and in Blizzard's order of Classic Era's world map
local FOREVER = { { "PIN_FRAME_LEVEL_EVENT_OVERLAY" }, { "PIN_FRAME_LEVEL_MAP_EXPLORATION" }, { "PIN_FRAME_LEVEL_PLUNDERSTORM_CIRCLE" },
    { "PIN_FRAME_LEVEL_FLIGHT_POINT_LINE" }, { "PIN_FRAME_LEVEL_DIG_SITE" }, { "PIN_FRAME_LEVEL_FOG_OF_WAR" }, { "PIN_FRAME_LEVEL_QUEST_BLOB" },
    { "PIN_FRAME_LEVEL_SCENARIO_BLOB" }, { "PIN_FRAME_LEVEL_MAP_HIGHLIGHT" }, { "PIN_FRAME_LEVEL_DUNGEON_ENTRANCE" }, { "PIN_FRAME_LEVEL_BATTLEFIELD_FLAG" },
    { "PIN_FRAME_LEVEL_FLIGHT_POINT" }, { "PIN_FRAME_LEVEL_AREA_POI" }, { "PIN_FRAME_LEVEL_VIGNETTE", 200 }, { "PIN_FRAME_LEVEL_HBD" },
    { "PIN_FRAME_LEVEL_QUEST_PIN", 180 }, { "PIN_FRAME_LEVEL_GROUP_MEMBER" } }
local BLIZZARD = { { "PIN_FRAME_LEVEL_MAP_EXPLORATION" }, { "PIN_FRAME_LEVEL_EVENT_OVERLAY" }, { "PIN_FRAME_LEVEL_GOSSIP" },
    { "PIN_FRAME_LEVEL_FOG_OF_WAR" }, { "PIN_FRAME_LEVEL_QUEST_BLOB" }, { "PIN_FRAME_LEVEL_SCENARIO_BLOB" }, { "PIN_FRAME_LEVEL_MAP_HIGHLIGHT" },
    { "PIN_FRAME_LEVEL_DUNGEON_ENTRANCE" }, { "PIN_FRAME_LEVEL_FLIGHT_POINT" }, { "PIN_FRAME_LEVEL_AREA_POI" }, { "PIN_FRAME_LEVEL_QUEST_PIN", 200 },
    { "PIN_FRAME_LEVEL_GROUP_MEMBER" } }
local SURFACE_TYPES = { PIN_FRAME_LEVEL_MAP_EXPLORATION = "MapExplorationPinTemplate", PIN_FRAME_LEVEL_FOG_OF_WAR = "FogOfWarPinTemplate",
    PIN_FRAME_LEVEL_QUEST_BLOB = "QuestBlobPinTemplate", PIN_FRAME_LEVEL_SCENARIO_BLOB = "ScenarioBlobPinTemplate",
    PIN_FRAME_LEVEL_MAP_HIGHLIGHT = "MapHighlightPinTemplate" }
local function Manager(order)
    local m = NewManager()
    for _, t in ipairs(order) do m:AddFrameLevel(t[1], t[2]) end
    return m
end

return function(part, H)
    local ns, methods, slash, log, fire, advance, note = H.ns, H.methods, H.slash, H.log, H.fire, H.advance, H.note
    local O = ns.RouteOverlay
    assert(O and ns.MapLineLevel, "no overlay line (RouteOverlay.lua: ns.RouteOverlay, ns.MapLineLevel)")
    local RR = ns.RouteRound
    local REF = { route = "GathercraftRoute", head = "GathercraftRouteHead", ways = "GathercraftRouteWays" }
    local LINES = _G.GC_OV_LINES or {}
    _G.GC_OV_LINES = LINES

    -------------------------------------------------------------------------------------------------------------------
    -- the environment of a part: the map, its manager, its pools, the clock, the frames
    -------------------------------------------------------------------------------------------------------------------
    -- ((0.2.8-linie8, Codex' R7-M1 of linie7) the test's clock only goes forward, over all parts: each part begins after
    -- the last one ended (before, each began at 7,000,000 again - a time the overlay kept from a part before lay ahead)
    local env = { T = math.max(7000000, (rawget(_G, "GC_OV_T_LAST") or 0) + 1), clk = 0, fake = true, open = true, map = 1400, W = 5000, Hh = 3333, scale = 1, ui = 1, physH = 768,
        maxZoom = 1, minZoom = 1, cost = { line = 0, hide = 0, level = 0, copy = 0, tick = 0, width = 0, head = nil, profile = nil,
            layout = 0, clean = 0, vhide = 0, point = 0 }, calls = 0, frameSums = {} }
    _G.GC_OV_ENV = env
    local W = WorldMapFrame
    local FIELDS = { "GetCanvas", "GetCanvasScale", "GetMapID", "GetPinFrameLevelsManager", "pinPools", "AcquirePin", "ReapplyPinFrameLevels",
        "OnMapChanged", "OnCanvasScaleChanged", "OnCanvasSizeChanged", "ScrollContainer", "IsShown", "RemovePin" }
    local keep = { fields = {}, getTime = GetTime, dps = debugprofilestop, phys = GetPhysicalScreenSize, line = methods.CreateLine,
        color = methods.SetColorTexture, all = methods.SetAllPoints, wheel = methods.EnableMouseWheel, setLevel = methods.SetFrameLevel,
        off = ns.db.routeOverlayOff, redraw = ns.RedrawRouteLine, getLevel = methods.GetFrameLevel, show = methods.Show, hide = methods.Hide,
        clear = methods.ClearAllPoints }
    for _, k in ipairs(FIELDS) do keep.fields[k] = rawget(W, k) end
    local function Spend(ms) if env.fake then env.clk = env.clk + ms end end
    -- the real clock: QueryPerformanceCounter where the runner has it (os.clock is 1 ms on Windows)
    local Real = keep.dps
    do
        local okFfi, ffi = pcall(require, "ffi")
        if okFfi then
            pcall(ffi.cdef, "int QueryPerformanceCounter(int64_t *c); int QueryPerformanceFrequency(int64_t *f);")
            local c, f = ffi.new("int64_t[1]"), ffi.new("int64_t[1]")
            if pcall(function() return ffi.C.QueryPerformanceFrequency(f) end) and tonumber(f[0]) > 0 then
                local freq = tonumber(f[0])
                Real = function() ffi.C.QueryPerformanceCounter(c) return tonumber(c[0]) * 1000 / freq end
                env.qpc = true
            end
        end
    end
    debugprofilestop = function()
        if env.fake then env.clk = env.clk + env.cost.tick return env.clk end
        return Real()
    end
    GetTime = function() return env.T end
    GetPhysicalScreenSize = function() return 1920, env.physH end
    -- a piece of line: its anchors, width, colour; each call to it costs env.cost.line (or the profile's cost)
    -- ((0.2.8-linie8) env.cost.head: the price of a piece of the head - it is drawn in the step now, not in its Take)
    local function Call(s)
        env.calls = env.calls + 1
        local p = env.cost.profile
        if s and env.cost.head and s.gcOwner == "head" then Spend(env.cost.head) return end
        Spend(p and p(env.calls) or env.cost.line)
    end
    -- (a line made in an earlier part is used again by the overlay: its calls go to the part now - GC_OV_CALL/HIDE)
    GC_OV_CALL = Call
    GC_OV_HIDE = function() Spend(env.cost.hide) end
    -- ((0.2.8-linie9, Sven's play test of linie8: "view 11.861 ms" with 800 pieces) the game's work for what is to be seen:
    -- a piece of line is laid out when it is in sight - at once when its anchors or width change while it is
    -- (env.cost.layout, once a frame), else when it comes into sight (a frame shown over it: env.cost.layout for a piece
    -- changed while out of sight, env.cost.clean for one that was not); a frame hidden takes each piece in sight under it
    -- from the screen (env.cost.vhide). The alpha changes nothing of it. The zoom and another map: every piece out of
    -- sight is laid out anew when it comes into sight (those in sight are laid out by the game in its own frame)
    local function InSight(o)
        local f = o
        while f and f ~= W do
            if not f.__shown then return false end
            f = f.__parent
        end
        return env.open and true or false
    end
    local function Under(o, fr)
        local f = o.__parent
        while f do
            if f == fr then return true end
            f = f.__parent
        end
        return false
    end
    local function CostsOn() return env.cost.layout > 0 or env.cost.clean > 0 or env.cost.vhide > 0 end
    env.InSight = InSight
    -- a piece's anchors or width changed: laid out now (in sight) or when it comes into sight
    local function Changed(s)
        if not CostsOn() then return end
        if InSight(s) then
            if s.__laid ~= env.T then
                s.__laid = env.T
                Spend(env.cost.layout)
            end
            s.__dirty = nil
        else
            s.__dirty = true
        end
    end
    -- every piece below `fr` (or every piece at all) out of sight: laid out anew when it comes into sight
    local function Dirty(fr)
        for _, o in ipairs(LINES) do
            if (not fr or Under(o, fr)) and not InSight(o) then o.__dirty = true end
        end
    end
    env.Dirty = Dirty
    local function Into(o)
        Spend(o.__dirty and env.cost.layout or env.cost.clean)
        o.__dirty, o.__laid = nil, env.T
    end
    env.costs = { into = 0, out = 0 }
    methods.Show = function(s)
        if not CostsOn() or s.__shown then return keep.show(s) end
        local was = InSight(s)
        keep.show(s)
        if was or not InSight(s) then return end
        if s.__kind == "Line" then Into(s) env.costs.into = env.costs.into + 1 return end
        for _, o in ipairs(LINES) do
            if Under(o, s) and InSight(o) then Into(o) env.costs.into = env.costs.into + 1 end
        end
    end
    methods.Hide = function(s)
        if not CostsOn() or not s.__shown or not InSight(s) then return keep.hide(s) end
        local n = 0
        if s.__kind == "Line" then n = 1
        else for _, o in ipairs(LINES) do if Under(o, s) and InSight(o) then n = n + 1 end end end
        keep.hide(s)
        Spend(n * env.cost.vhide)
        env.costs.out = env.costs.out + n
    end
    methods.CreateLine = function(self, _, layer)
        local o = H.newObject("Line", nil, self)
        -- (the anchors kept in one table each: the game makes no garbage here, the garbage checks count the overlay's)
        o.SetStartPoint = function(s, at, rel, x, y)
            GC_OV_CALL(s)
            GC_OV_CHANGED(s)
            local t = s.__start or {}
            t.at, t.rel, t.x, t.y = at, rel, x, y
            s.__start = t
        end
        o.SetEndPoint = function(s, at, rel, x, y)
            local t = s.__stop or {}
            t.at, t.rel, t.x, t.y = at, rel, x, y
            s.__stop = t
        end
        o.SetThickness = function(s, w) Spend(env.cost.width) GC_OV_CHANGED(s) s.__thick = w end -- ((0.2.8-linie6) a price of its own: "widths")
        o.SetColorTexture = function(s, r, g, b, a) s.__rgba = { r, g, b, a } end
        o.Hide = function(s) GC_OV_HIDE() methods.Hide(s) end
        o.Show = function(s) methods.Show(s) end
        o.ClearAllPoints = function(s) s.__start, s.__stop = nil, nil end
        LINES[#LINES + 1] = o
        env.made = (env.made or 0) + 1
        return o
    end
    -- ((0.2.8-linie9) GC_OV_CHANGED: see the game's work above; a frame anchored anew: every piece below it)
    GC_OV_CHANGED = Changed
    methods.SetAllPoints = function(s, rel)
        if rel ~= s.__all and CostsOn() then
            for _, o in ipairs(LINES) do if Under(o, s) then Changed(o) end end
        end
        s.__all = rel
    end
    -- ((0.2.8-linie9) env.childPlus: the game's level of a frame below the holder, read back - its parent's + 1)
    methods.GetFrameLevel = function(s)
        local l = keep.getLevel(s)
        if env.childPlus and O.holder and s ~= O.holder and s.__parent == O.holder then l = max(l, keep.getLevel(O.holder) + 1) end
        return l
    end
    methods.EnableMouseWheel = function(s, on) s.__wheel = on and true or false end
    -- (a child frame of a parent on another level: the game places a frame of its own level - the mock's SetFrameLevel
    -- as it is; env.childPlus: a frame below the holder gets its parent's level + 1 at the least)
    methods.SetFrameLevel = function(s, l)
        if env.childPlus and O.holder and s:GetParent() == O.holder then l = max(l, O.holder:GetFrameLevel() + 1) end
        s.__level = l
    end
    local canvas = CreateFrame("Frame", nil, W)
    canvas:SetSize(env.W, env.Hh) canvas:SetFrameLevel(3) canvas:Show()
    canvas.GetEffectiveScale = function() return env.ui * env.scale end
    env.canvas = canvas
    W.GetCanvas = function() return canvas end
    W.GetCanvasScale = function() return env.scale end
    W.GetMapID = function() return env.map end
    W.IsShown = function() return env.open end
    W.ScrollContainer = { Child = canvas, GetScaleForMaxZoom = function() return env.maxZoom end, GetScaleForMinZoom = function() return env.minZoom end }
    local man = Manager(FOREVER)
    env.man = man
    W.GetPinFrameLevelsManager = function() return env.man end
    -- the pools: each template's active set as Blizzard's pools keep it (activeObjects[pin] = true); env.slow[tpl]: a pool
    -- whose active set is read only through EnumerateActive, each entry costing env.cost.copy (the dear copy, R4-M2)
    W.pinPools = {}
    env.slow = {}
    local function Pool(tpl)
        local pool = W.pinPools[tpl]
        if pool then return pool end
        if env.slow[tpl] then
            -- (the active set read only through EnumerateActive, in the order the pins came, each entry env.cost.copy)
            local act = {}
            pool = { act = act, order = {} }
            function pool:EnumerateActive()
                local i, order = 0, self.order
                return function()
                    repeat i = i + 1 until order[i] == nil or act[order[i]]
                    if order[i] ~= nil then Spend(env.cost.copy) end
                    return order[i]
                end
            end
        else
            pool = { activeObjects = {} }
            pool.act = pool.activeObjects
            function pool:EnumerateActive() return pairs(self.activeObjects) end
        end
        pool.free = {}
        function pool:Acquire()
            local pin = table.remove(self.free)
            local new = false
            if not pin then
                pin = CreateFrame("Frame", nil, canvas)
                pin.GetFrameLevel = function(s) Spend(env.cost.level) return s.__level or 1 end
                pin:EnableMouse(false)
                new = true
            end
            self.act[pin] = true
            if self.order then self.order[#self.order + 1] = pin end
            return pin, new
        end
        function pool:Release(pin)
            self.act[pin] = nil
            pin:Hide()
            self.free[#self.free + 1] = pin
            if self.order then for i = #self.order, 1, -1 do if self.order[i] == pin then table.remove(self.order, i) end end end
        end
        W.pinPools[tpl] = pool
        return pool
    end
    -- AcquirePin as Blizzard's: the pool, pin.pinTemplate, Show, OnAcquired (its level type), the level applied
    env.acquire = function(self, tpl, levelType, level)
        local pin = Pool(tpl):Acquire()
        pin.pinTemplate, pin.owningMap = tpl, self
        pin:Show()
        pin.levelType = levelType
        pin.ApplyFrameLevel = function(p) p:SetFrameLevel(env.man:GetValidFrameLevel(p.levelType or "PIN_FRAME_LEVEL_DEFAULT")) end
        pin:ApplyFrameLevel()
        if level then pin:SetFrameLevel(level) end -- (an addon that sets its pin's level by hand)
        return pin
    end
    W.AcquirePin = env.acquire
    W.RemovePin = function(self, pin) W.pinPools[pin.pinTemplate]:Release(pin) end
    W.ReapplyPinFrameLevels = function(self)
        for _, pool in pairs(W.pinPools) do for pin in pairs(pool.act) do pin:ApplyFrameLevel() end end
    end
    W.OnMapChanged = function() end
    W.OnCanvasScaleChanged = function() end
    W.OnCanvasSizeChanged = function() end
    ns.db.routeOverlayOff = nil
    ns.RedrawRouteLine = function() env.redraws = (env.redraws or 0) + 1 end

    local function Restore()
        for _, k in ipairs(FIELDS) do rawset(W, k, keep.fields[k]) end
        GetTime, debugprofilestop, GetPhysicalScreenSize = keep.getTime, keep.dps, keep.phys
        methods.CreateLine, methods.SetColorTexture, methods.SetAllPoints = keep.line, keep.color, keep.all
        methods.EnableMouseWheel, methods.SetFrameLevel = keep.wheel, keep.setLevel
        methods.GetFrameLevel, methods.Show, methods.Hide = keep.getLevel, keep.show, keep.hide
        ns.db.routeOverlayOff = keep.off
        ns.RedrawRouteLine = keep.redraw
        GC_OV_CALL, GC_OV_HIDE, GC_OV_CHANGED = function() end, function() end, function() end
    end
    -- the overlay as after a login: nothing drawn, every old piece given back, the counts anew
    local function Reset()
        O.ClearAll()
        O.Closed()
        for _, n in ipairs(O.ORDER) do O.Work(O.groups[n], nil) end
        O.stats, O.needRedraw, O.widthJob, O.levelDirty, O.prioHidden = {}, nil, nil, nil, false
        O.headDue = nil
        RR.workFrame, RR.workSpent, RR.workBegun, RR.costMax = nil, 0, false, 0
    end

    -------------------------------------------------------------------------------------------------------------------
    -- what is to be seen
    -------------------------------------------------------------------------------------------------------------------
    local function ToCanvas(wx, wy) return (wx - (env.map - 1400) * 6000) / 5000 * canvas:GetWidth(), -(wy / 3333) * canvas:GetHeight() end
    local function K() return env.ui * env.scale * env.physH / 768 end
    -- ((0.2.8-linie9) to be seen: shown, its frames shown, and none of them at alpha 0 (the line's frames go on and off by
    -- their alpha now)
    local function Clear(o)
        local f = o
        while f do
            if (f.__alpha or 1) <= 0 then return false end
            f = f.__parent
        end
        return true
    end
    local function Visible(name)
        local out = {}
        if not env.open then return out end
        for _, o in ipairs(LINES) do
            if o.gcOwner == name and o:IsShown() and o:IsVisible() and Clear(o) then out[#out + 1] = o end
        end
        return out
    end
    local function Dots(name)
        local n = 0
        for _ in pairs(HBD_WORLD.reg[REF[name]] or {}) do n = n + 1 end
        return n
    end
    local function Count(name)
        local n = 0
        for _, o in ipairs(LINES) do if o.gcOwner == name then n = n + 1 end end
        return n
    end
    local function PieceOf(g, o)
        for i, x in ipairs(g.objs) do if x == o then return g.pieces[i], i end end
    end
    local function Near(a, b, eps) return abs(a - b) <= (eps or 1e-6) end
    local stat = { frames = 0, worstPx = 0, frameMax = 0, lineFrames = 0 }
    -- every frame: no piece of an old series, one look per group, every shown piece within a pixel (at its anchors)
    local function Check(where)
        where = where or ""
        local k = K()
        for _, name in ipairs(O.ORDER) do
            local g = O.groups[name]
            local vis = Visible(name)
            if #vis > 0 then
                assert(Dots(name) == 0, where .. ": " .. name .. " shown as line and as " .. Dots(name) .. " dots")
                assert(O.view and not O.view.dots, where .. ": " .. name .. " shown as line in a view on the dots")
            end
            for _, o in ipairs(vis) do
                assert(o.gcSerial == g.serial, where .. ": a piece of an old series of " .. name .. " shown (" .. tostring(o.gcSerial) .. " / " .. g.serial .. ")")
                local p = PieceOf(g, o)
                assert(p, where .. ": a piece of " .. name .. " shown that is not its series'")
                local s, e = o.__start, o.__stop
                assert(s and e, where .. ": a piece of " .. name .. " shown without its anchors")
                if name == "ways" and g.pts then
                    local rest = g.rec and g.rec.rest or -math.huge
                    assert(p.a1 > rest + 1e-9, where .. ": a piece of the way shown that ends at " .. p.a1 .. ", behind the rest " .. rest)
                    for i = p.i0 + 1, p.i1 - 1 do
                        local q = g.pts[i]
                        if q.arc > rest then
                            local d = O.SegDist(q.x, q.y, s.x, s.y, e.x, e.y) * k
                            if d > stat.worstPx then stat.worstPx = d end
                            assert(d <= 1 + 1e-6, where .. (": a point of the way %.3f px from its piece shown"):format(d))
                        end
                    end
                    if p.a0 < rest then
                        local wx, wy = O.WaysAt(g.data.way.points, rest)
                        local x, y = ToCanvas(wx, wy)
                        assert(Near(s.x, x, 1e-6) and Near(s.y, y, 1e-6), where .. ": the cut piece of the way does not begin at the rest")
                    else
                        assert(Near(s.x, p.ax) and Near(s.y, p.ay), where .. ": a piece of the way shown at another start")
                    end
                else
                    assert(Near(s.x, p.ax) and Near(s.y, p.ay) and Near(e.x, p.bx) and Near(e.y, p.by), where .. ": a piece of " .. name .. " shown at other anchors")
                end
                assert(o.__thick and o.__thick > 0, where .. ": a piece without its width")
            end
            if #vis > 0 then
                assert(g.e * k <= 1 + 1e-9, where .. (": %s's error %.3f px at the zoom now"):format(name, g.e * k))
                stat.lineFrames = stat.lineFrames + 1
            end
            assert(g.made <= O.SHARE[name], where .. ": " .. name .. " made " .. g.made .. " lines, over its share")
        end
        local all = 0
        for _, n in ipairs(O.ORDER) do all = all + O.groups[n].made end
        assert(all <= 1500, where .. ": " .. all .. " lines made")
        -- ((0.2.8-linie9) env.ownBudget: the part looks at the account itself, case by case - see "views")
        if env.fake and not env.ownBudget then
            assert(RR.workSpent <= RR.BUDGET + 1e-9, where .. (": the frame's account %.3f ms"):format(RR.workSpent))
        end
        if RR.workSpent > stat.frameMax then stat.frameMax = RR.workSpent end
        stat.frames = stat.frames + 1
    end
    -- one frame: what happens before our step (fn), our step (as the driver calls it), what comes after it (after), the
    -- check
    -- ((0.2.8-linie4, Codex' M1 of linie3) our step only while its driver is shown, as the game calls OnUpdate: a step
    -- called by the test in every frame would hide a driver that went off too early)
    local function Driven() return env.open and O.driver and O.driver:IsShown() end
    local function Frame(fn, where, after)
        env.T = env.T + 1 / 60
        if fn then fn() end
        if Driven() then O.Step() end
        if after then after() end
        Check(where)
    end
    local function Frames(n, fn, where)
        for i = 1, n do Frame(fn and function() fn(i) end, (where or "frame") .. " " .. i) end
    end
    local function Until(cond, limit, fn, where)
        for i = 1, limit or 600 do
            if cond() then return i - 1 end
            Frame(fn and function() fn(i) end, (where or "until") .. " " .. i)
        end
        assert(cond(), (where or "until") .. ": not reached in " .. (limit or 600) .. " frames")
        return limit
    end
    local function Close() env.open = false O.Closed() Check("closed") end
    local function Open(takes)
        env.open = true
        env.T = env.T + 1 / 60
        -- (Route.lua's redraw at the map's OnShow: every group handed again)
        for _, t in ipairs(takes or {}) do O.Take(t[1], t[2]) end
        if not takes then O.EnsureView() end
        Check("opened")
    end
    local function Said(fn, ...)
        local mark = #log
        fn()
        local out = {}
        for i = mark + 1, #log do out[#out + 1] = log[i] end
        out = table.concat(out, "\n")
        for _, w in ipairs({ ... }) do assert(out:find(w, 1, true), "no '" .. w .. "' in: " .. out) end
        return out
    end
    local function Status(...)
        local out = table.concat(O.StatusLines(), "\n")
        for _, w in ipairs({ ... }) do assert(out:find(w, 1, true), "status: no '" .. w .. "' in: " .. out) end
        return out
    end

    -------------------------------------------------------------------------------------------------------------------
    -- data as Route.lua hands it
    -------------------------------------------------------------------------------------------------------------------
    local RGB = { 0.2, 0.8, 1 }
    -- a route over n connections: n + 1 targets in a zig-zag over the map (world yards on map 1400)
    local function Route(n, shift)
        local pts = {}
        for i = 1, n + 1 do
            local row = floor((i - 1) / 40)
            local col = (i - 1) % 40
            if row % 2 == 1 then col = 39 - col end
            pts[i] = { wx = 100 + col * 120 + (shift or 0), wy = 100 + row * 50 + (i % 3) * 7 }
        end
        return { points = pts, instance = 1, rgb = RGB, size = 4, style = "line", alpha = 0.9 }
    end
    local function Head(px, py, tx, ty) return { px = px, py = py, tx = tx, ty = ty, instance = 1, rgb = RGB, size = 4, style = "line", alpha = 0.9 } end
    -- a way of S1 from world points (yards); opts: pos, seg, pub, srev, style {a, b}
    local function Way(pts, opts)
        opts = opts or {}
        local b = { n = #pts, wx = {}, wy = {}, cum = { 0 } }
        for i, p in ipairs(pts) do
            b.wx[i], b.wy[i] = p[1], p[2]
            if i > 1 then b.cum[i] = b.cum[i - 1] + sqrt((p[1] - pts[i - 1][1]) ^ 2 + (p[2] - pts[i - 1][2]) ^ 2) end
        end
        b.len = b.cum[b.n]
        local st = { a = {}, b = {}, n = 0 }
        for _, r in ipairs(opts.pale or {}) do st.n = st.n + 1 st.a[st.n], st.b[st.n] = r[1], r[2] end
        local way = { points = b, style = st, pos = opts.pos or 0, seg = opts.seg or 1, pub = opts.pub or 1, srev = opts.srev or 1 }
        return { way = way, near = 4, instance = 1, rgb = RGB, size = 4, style = "line", alpha = 0.9, pale = 0.35 }
    end
    local function Ser(name) return O.groups[name].serial end
    local function Shown(name) return #Visible(name) end
    local function Ret(name) local n = 0 for _, r in ipairs(O.groups[name].returns) do n = n + #r.list - r.i + 1 end return n end

    local ok, err = pcall(function()
        Reset()
        -- the level registered with this part's manager first (as at the login)
        if part ~= "level" then assert(ns.MapLineLevel(W), "no level") end
        if part == "time" then jit.off() end

        ---------------------------------------------------------------------------------------------------------------
        if part == "level" then
            -- V1.1/V1.2 ((0.2.8-linie6, Sven's ADDON_ACTION_BLOCKED) read right above the highlight, nothing written to the
            -- map's manager - no type of ours, no method of it called); each case apart, its own words; V1.3 nothing at the
            -- login; V1.6 the holder and every group frame at L, L_draw read back; V1.8 no mouse
            local function Case(m, want, what)
                env.man = m
                Reset()
                local l, case = ns.MapLineLevel(W)
                assert(case == want, what .. ": the case " .. tostring(case) .. ", want " .. want)
                return l
            end
            local function Same(m, what)
                local s = {}
                for t, d in pairs(m.definitions) do s[t] = d.startLevel .. "/" .. d.range end
                return function()
                    local n = 0
                    for t, d in pairs(m.definitions) do
                        n = n + 1
                        assert(s[t] == d.startLevel .. "/" .. d.range, what .. ": the definition " .. t .. " changed")
                    end
                    for _ in pairs(s) do n = n - 1 end
                    assert(n == 0 and m.inserts == 0, what .. ": a type added to the map's manager")
                end
            end
            env.man = nil
            local l, case = ns.MapLineLevel(W)
            assert(not l and case == "nomanager", "no manager: " .. tostring(case))
            assert(O.Take("route", Route(3)) == "dots", "no manager: not the dots")
            Status("method missing: no GetPinFrameLevelsManager")
            -- (the manager's methods are not used: without InsertFrameLevelAbove, and with no room left above, the same)
            local m = Manager(FOREVER)
            m.InsertFrameLevelAbove = nil
            assert(Case(m, "read", "no InsertFrameLevelAbove") == 2010, "no InsertFrameLevelAbove: not 2010")
            m = Manager(FOREVER)
            m.maxLevel = 9000
            assert(Case(m, "read", "no room above") == 2010, "no room above: not 2010")
            m = Manager({ { "PIN_FRAME_LEVEL_MAP_EXPLORATION" }, { "PIN_FRAME_LEVEL_QUEST_PIN" } })
            local same = Same(m, "no highlight")
            Case(m, "noanchor", "no highlight")
            assert(m.GetValidFrameLevel(m, "PIN_FRAME_LEVEL_MAP_HIGHLIGHT") == 2000, "the mock's manager is not the game's")
            assert(O.Take("route", Route(3)) == "dots", "no highlight: drew")
            same()
            Status("PIN_FRAME_LEVEL_MAP_HIGHLIGHT missing")
            -- a type of our old name in the manager (linie1-linie4 before a /reload, or another addon): not used, not
            -- touched - the level read all the same; the status says it is there
            m = Manager(FOREVER)
            m:AddFrameLevel(O.TYPE)
            same = Same(m, "the old type")
            assert(Case(m, "read", "the old type") == 2010, "the old type: not 2010")
            same()
            O.Take("route", Route(3))
            Frames(2)
            Status(O.TYPE .. " is in the manager (not from this version")
            -- read: right above the highlight (Forever's 2009 -> 2010, Blizzard's order the same way), above every
            -- surface; every symbol's type from L on - the first of them may begin at L itself (level with the line: a
            -- pin of it sends the view to the dots, V1.4, below)
            for _, order in ipairs({ FOREVER, BLIZZARD }) do
                m = Manager(order)
                same = Same(m, "read")
                local hl = m.definitions.PIN_FRAME_LEVEL_MAP_HIGHLIGHT.startLevel
                l = Case(m, "read", "read")
                assert(l == hl + 1, "not right above the highlight: " .. tostring(l) .. " / " .. hl)
                if order == FOREVER then assert(l == 2010, "Forever: not 2010 but " .. l) end
                for t, d in pairs(m.definitions) do
                    if SURFACE_TYPES[t] then assert(d.startLevel < l, t .. " not below the line")
                    elseif t ~= "PIN_FRAME_LEVEL_DEFAULT" and d.startLevel > 2000 and t ~= "PIN_FRAME_LEVEL_EVENT_OVERLAY"
                        and t ~= "PIN_FRAME_LEVEL_PLUNDERSTORM_CIRCLE" and t ~= "PIN_FRAME_LEVEL_FLIGHT_POINT_LINE" and t ~= "PIN_FRAME_LEVEL_DIG_SITE"
                        and t ~= "PIN_FRAME_LEVEL_GOSSIP" then
                        assert(d.startLevel >= l, t .. " (a symbol) below the line: " .. d.startLevel)
                    end
                end
                local l2, c2 = ns.MapLineLevel(W)
                assert(l2 == l and c2 == "read", "the second time: " .. tostring(c2))
                same()
            end
            -- V1.3: nothing at the login
            env.man = Manager(FOREVER)
            same = Same(env.man, "the login")
            fire("PLAYER_LOGIN")
            fire("PLAYER_LOGIN")
            same()
            -- V1.6/V1.8: the holder and the group frames at L, no mouse, no wheel; L_draw the largest read back
            Reset()
            O.Take("route", Route(3))
            Frames(2)
            local L = 2010
            assert(O.holder:GetFrameLevel() == L and O.holder.__mouse == false and O.holder.__wheel == false, "the holder: level or mouse")
            for _, n in ipairs(O.ORDER) do
                local f = O.groups[n].frame
                assert(f and f:GetFrameLevel() == L and f.__mouse == false and f.__wheel == false, n .. "'s frame: level or mouse")
            end
            assert(Shown("route") == 3, "read: the route not drawn (" .. Shown("route") .. ")")
            Status("read right above PIN_FRAME_LEVEL_MAP_HIGHLIGHT, nothing written", "level 2010", "drawn at 2010",
                "types of the map on the line's level: PIN_FRAME_LEVEL_DUNGEON_ENTRANCE", "no type of Gathercraft in the manager")
            same()
            -- a pin of the type that begins at L (here a dungeon entrance) is level with the line: the dots for the view
            W.pinPools = {}
            W:AcquirePin("DungeonEntrancePinTemplate", "PIN_FRAME_LEVEL_DUNGEON_ENTRANCE")
            Reset()
            O.Take("route", Route(3))
            Frames(3)
            assert(O.view.dots and O.view.why == "low" and Shown("route") == 0, "a pin at 2010: not the dots")
            Status("too low: DungeonEntrancePinTemplate at level 2010")
            W.pinPools = {}
            -- env.childPlus: a group frame lands at L + 1 - L_draw measures it
            Reset()
            env.childPlus = true
            env.man = Manager(FOREVER)
            O.Take("route", Route(3))
            Frames(2)
            assert(O.groups.route.frame:GetFrameLevel() == 2011, "the mock did not put the group frame at L + 1")
            Status("read right above PIN_FRAME_LEVEL_MAP_HIGHLIGHT", "drawn at 2011")
            env.childPlus = nil
            same = nil
        elseif part == "scan" then
            -- V1.4/V1.5/V1.7: the pins of every kind against the line - the surfaces allowed, every other active pin
            -- above (strata, level; a tie is too low), at the start of a view, after AcquirePin, after a manager's hook,
            -- every second
            local function Fill()
                W.pinPools = {}
                for t, tpl in pairs(SURFACE_TYPES) do W:AcquirePin(tpl, t) end
                for i = 1, 30 do W:AcquirePin("HereBeDragonsPinsTemplate", "PIN_FRAME_LEVEL_HBD") end
                for i = 1, 9 do W:AcquirePin("QuestPinTemplate", "PIN_FRAME_LEVEL_QUEST_PIN").__mouse = true end
                W:AcquirePin("GroupMembersPinTemplate", "PIN_FRAME_LEVEL_GROUP_MEMBER")
            end
            local function View(what)
                Reset()
                O.Take("route", Route(5))
                O.Take("head", Head(200, 200, 600, 300))
                Frames(3, nil, what)
            end
            -- the surfaces below the line (the highlight at 2009 too), every symbol above: the line
            Fill()
            assert(W.pinPools.MapHighlightPinTemplate.activeObjects[next(W.pinPools.MapHighlightPinTemplate.activeObjects)] and true, "no highlight pin")
            View("all above")
            assert(Shown("route") == 5 and Shown("head") == 1 and not O.view.dots, "every pin in its place: not the line")
            -- a symbol pin without mouse, shown, at 2005 (below the line): the dots for the view
            local low = W:AcquirePin("SomeAddonPinTemplate", nil, 2005)
            View("a pin at 2005")
            assert(O.view.dots and O.view.why == "low" and Shown("route") == 0 and env.redraws, "a pin at 2005: not the dots")
            Status("too low: SomeAddonPinTemplate at level 2005")
            -- hidden, but active (it would show at a zoom): the dots too
            low:Hide()
            View("a hidden pin at 2005")
            assert(O.view.dots and Shown("route") == 0, "a hidden active pin at 2005: not the dots")
            W:RemovePin(low)
            -- a tie: a pin at exactly L_draw
            local tie = W:AcquirePin("SomeAddonPinTemplate", nil, 2010)
            View("a pin at L_draw")
            assert(O.view.dots, "a pin level with the line: not the dots")
            W:RemovePin(tie)
            -- L_draw is the frame that draws: a group frame at L + 1 (env.childPlus) - a pin at 2011 is a tie
            env.childPlus = true
            tie = W:AcquirePin("SomeAddonPinTemplate", nil, 2011)
            View("a pin at 2011, the frames at 2011")
            assert(O.view.dots, "L_draw: the frame drawing at 2011 not measured")
            env.childPlus = nil
            View("a pin at 2011, the frames at 2010")
            assert(not O.view.dots and Shown("route") == 5, "a pin at 2011 over frames at 2010: not the line")
            W:RemovePin(tie)
            -- a higher strata is safe, a lower one never
            local hi = W:AcquirePin("SomeAddonPinTemplate", nil, 5)
            hi:SetFrameStrata("HIGH")
            View("a pin in HIGH")
            assert(not O.view.dots, "a pin of a higher strata: the dots")
            hi:SetFrameStrata("LOW")
            hi:SetFrameLevel(4000)
            View("a pin in LOW")
            assert(O.view.dots, "a pin of a lower strata: not the dots")
            W:RemovePin(hi)
            hi:SetFrameStrata(nil)
            -- (0.2.9; Sven's play test of 0.2.9-d: with Questie the world map showed the dots - "too low:
            -- Questie-WorldMapLayer at level 4") Questie's layer (12.21.0: one canvas-sized pin without mouse and
            -- without a drawing of its own, the parent of Questie's buttons, which keep their own level from 2016) is a
            -- surface: the line. Only that name: another addon's layer of the same make and any other symbol too low
            -- still give the dots.
            local layer = W:AcquirePin("Questie-WorldMapLayer", nil, 4)
            View("Questie's layer at 4")
            assert(not O.view.dots and Shown("route") == 5 and Shown("head") == 1, "Questie's layer at level 4: the dots, not the line")
            local other = W:AcquirePin("SomeAddon-WorldMapLayer", nil, 4)
            View("another addon's layer at 4")
            assert(O.view.dots and O.view.why == "low" and Shown("route") == 0, "another addon's layer at level 4: not the dots")
            Status("too low: SomeAddon-WorldMapLayer at level 4")
            W:RemovePin(other)
            low = W:AcquirePin("SomeAddonPinTemplate", nil, 2005)
            View("Questie's layer and a pin at 2005")
            assert(O.view.dots and O.view.why == "low" and Shown("route") == 0, "a pin at 2005 beside Questie's layer: not the dots")
            Status("too low: SomeAddonPinTemplate at level 2005")
            W:RemovePin(low)
            W:RemovePin(layer)
            View("Questie's layer gone")
            assert(not O.view.dots and Shown("route") == 5, "after Questie's layer: not the line")
            -- AcquirePin after the first check: the holder off at the latest in the next step, the dots once the pass is
            -- done; never both looks (Check every frame)
            View("before the new pin")
            assert(Shown("route") == 5, "no line before the new pin")
            Frame(function() W:AcquirePin("SomeAddonPinTemplate", nil, 2005) end, "the new pin")
            assert(Shown("route") == 0 and O.view.dots, "a new pin at 2005: the line still shown after our step")
            -- an addon sets a pin's level by hand (no hook): the dots after 1 s and its portions at the latest
            W:RemovePin(select(1, next(W.pinPools.SomeAddonPinTemplate.activeObjects)))
            View("before the level by hand")
            assert(Shown("route") == 5, "no line before the level by hand")
            local pin = next(W.pinPools.HereBeDragonsPinsTemplate.activeObjects)
            pin:SetFrameLevel(2005)
            local n = Until(function() return O.view.dots end, 90, nil, "the level by hand")
            assert(n <= 62, "the level set by hand found after " .. n .. " frames")
            pin:ApplyFrameLevel()
            -- ((0.2.8-linie6) the level read, no type of ours: the type that begins right above the highlight (Forever:
            -- 2010) is level with the line) a pin of it - here a dungeon entrance - is a tie: the dots, also when the map
            -- places it anew; gone, the line with the next view
            env.man = Manager(FOREVER)
            W.pinPools = {}
            Fill()
            local dungeon = W:AcquirePin("DungeonEntrancePinTemplate", "PIN_FRAME_LEVEL_DUNGEON_ENTRANCE")
            View("a pin on the line's level")
            assert(O.view.dots, "a pin on the line's level: a symbol level with the line not seen")
            W:ReapplyPinFrameLevels()
            env.map = 1401
            View("the next view")
            assert(O.view.dots, "the next view: the pin on the line's level not seen")
            W:RemovePin(dungeon)
            env.map = 1400
            View("back")
            assert(not O.view.dots and Shown("route") == 5, "the pin gone: not the line")
            -- a manager's hook (another addon's type right below the highlight: the highlight one up): L and L_draw anew,
            -- the whole check
            local was = O.holder:GetFrameLevel()
            Frame(function()
                env.man:InsertFrameLevelAbove("PIN_FRAME_LEVEL_SOME_ADDON", "PIN_FRAME_LEVEL_SCENARIO_BLOB")
                W:ReapplyPinFrameLevels() -- (the map places its pins on the new levels)
            end, "a type below the highlight")
            assert(O.holder:GetFrameLevel() == was + 1 and O.groups.route.frame:GetFrameLevel() == was + 1, "after the hook: L not anew")
            assert(not O.view.dots and Shown("route") == 5, "after the hook: not the line")
            -- ReapplyPinFrameLevels hooked as well
            Frame(function() W:ReapplyPinFrameLevels() end, "reapply")
            assert(Shown("route") == 5, "reapply: not the line")
            -- V1.7: a frame of an addon right on the canvas (no pin): no dots, named in the status
            local foreign = CreateFrame("Frame", nil, canvas)
            foreign:SetFrameLevel(2005)
            canvas.GetChildren = function()
                local t = {}
                for _, f in ipairs({ foreign, O.holder }) do t[#t + 1] = f end
                return unpack(t)
            end
            View("a frame on the canvas")
            assert(not O.view.dots and Shown("route") == 5, "a frame on the canvas: the dots")
            Status("no pin, at or below the line: 1")
            -- (0.2.8-linie5, Sven's play test of linie4: 92 such frames) shown ones, the ones taking the mouse and their
            -- names counted apart - the line never takes a click (no mouse on the holder, the group frames, the pieces)
            local button = CreateFrame("Button", nil, canvas)
            button:SetFrameLevel(2008)
            button:Show()
            button:EnableMouse(true)
            button.GetName = function() return "SomeAddonMapButton" end
            foreign:Hide()
            foreign:EnableMouse(false)
            canvas.GetChildren = function()
                local t = {}
                for _, f in ipairs({ foreign, button, O.holder }) do t[#t + 1] = f end
                return unpack(t)
            end
            View("a button on the canvas")
            assert(not O.view.dots and Shown("route") == 5, "a button on the canvas: the dots")
            Status("no pin, at or below the line: 2 (shown 1, taking the mouse 1: SomeAddonMapButton)", "the line takes no mouse")
            assert(O.holder.__mouse == false and O.groups.route.frame.__mouse == false, "the line's frames take the mouse")
            canvas.GetChildren = nil
        ---------------------------------------------------------------------------------------------------------------
        elseif part == "prio" then
            -- V1.5a (R3-M1): the low pin last in a big template, more than the priority holds; the rest of the account
            -- small (the head took nearly all); then more of the same template. From the frame after the request no line
            -- over the symbol; the account within 2 ms; the check done once they stop; then the dots. The other way
            -- round without the low pin: the line comes back; a pass that fits into the priority never hides it.
            env.cost.level = 0.002 -- (each pin's level read: 2 µs - 800 pins are 1.6 ms, more than the priority)
            env.slow.BigPinTemplate = true -- (in the order the pins came: the low one last)
            -- (busy: in the first `busy` frames the dots' drawer took 1.61 ms before our step - Codex' M2 of linie3)
            local function Run(lowLast, what, busy)
                Reset()
                W.pinPools = {}
                for i = 1, 400 do W:AcquirePin("BigPinTemplate", "PIN_FRAME_LEVEL_HBD") end
                O.Take("route", Route(20))
                Until(function() return O.view.ready end, 20, nil, what .. " start")
                Frames(3, nil, what)
                assert(Shown("route") == 20, what .. ": no line at first")
                local hidden, dotsAt
                for f = 1, 40 do
                    Frame(function()
                        -- (the head took 1.2 ms of this frame)
                        RR.workFrame, RR.workSpent, RR.workBegun = env.T, (busy and f <= busy) and 1.61 or 1.2, true
                        if f == 1 then
                            -- the request: 400 more of the template before our step - the low one the last of them
                            for i = 1, 399 do W:AcquirePin("BigPinTemplate", "PIN_FRAME_LEVEL_HBD") end
                            if lowLast then W:AcquirePin("BigPinTemplate", nil, 2005) else W:AcquirePin("BigPinTemplate", "PIN_FRAME_LEVEL_HBD") end
                        elseif f <= 4 then
                            W:AcquirePin("BigPinTemplate", "PIN_FRAME_LEVEL_HBD") -- (more of them come)
                        end
                    end, what .. " frame " .. f)
                    if Shown("route") == 0 and not hidden then hidden = f end
                    if O.view.dots and not dotsAt then dotsAt = f end
                    if lowLast then assert(Shown("route") == 0, what .. ": the line shown over the new symbol in frame " .. f) end
                end
                return hidden, dotsAt
            end
            local hidden, dotsAt = Run(true, "the low pin last")
            assert(dotsAt, "the low pin last: never the dots")
            note(("overlay prio: the line hidden in frame %s, the dots in frame %d, frame max %.3f ms, priority max %.3f ms"):format(tostring(hidden), dotsAt, stat.frameMax, O.stats.prioMax or 0))
            -- the other way round: no low pin - the line comes back
            stat.frameMax = 0
            hidden, dotsAt = Run(false, "no low pin")
            assert(not dotsAt and Shown("route") == 20, "no low pin: not the line at the end")
            note(("overlay prio, no low pin: the line hidden from frame %s, back at the end"):format(tostring(hidden)))
            -- (0.2.8-linie4, Codex' M2 of linie3) the account taken before our step: 1.61 ms of the dots' drawer (a profile
            -- of its own tests) in the first 10 frames - the check waits for a frame with room, the account never over
            -- 2 ms (Check, every frame), the line off over the new symbol all the while, the dots once there is room; the
            -- same without the low pin: the line back
            stat.frameMax = 0
            hidden, dotsAt = Run(true, "the low pin last, 1.61 ms before", 10)
            assert(dotsAt and stat.frameMax <= 2 + 1e-9, ("1.61 ms before: the dots in frame %s, frame max %.3f ms"):format(tostring(dotsAt), stat.frameMax))
            note(("overlay prio, 1.61 ms before our step in frames 1-10: the line hidden in frame %s, the dots in frame %d, frame max %.3f ms"):format(tostring(hidden), dotsAt, stat.frameMax))
            stat.frameMax = 0
            hidden, dotsAt = Run(false, "no low pin, 1.61 ms before", 10)
            assert(not dotsAt and Shown("route") == 20 and stat.frameMax <= 2 + 1e-9, "no low pin, 1.61 ms before: not the line at the end")
            -- the other order: our step first, then the dots' drawer (RR.Work - called by the drawing, then by its driver)
            -- with dots of 0.3 ms: the account within 2 ms in every frame, the head's line off over the new symbol, then
            -- the dots (the route over its share: its dots by RR)
            local P = LibStub("HereBeDragons-Pins-2.0")
            local add = P.AddWorldMapIconWorld
            local okB, errB = pcall(function()
                Reset()
                W.pinPools = {}
                for i = 1, 400 do W:AcquirePin("BigPinTemplate", "PIN_FRAME_LEVEL_HBD") end
                assert(O.Take("route", Route(1099)) == "dots", "order B: the route of 1,099 not the dots")
                O.Take("head", Head(200, 200, 600, 300))
                Until(function() return O.view.ready end, 20, nil, "order B start")
                Frames(3, nil, "order B")
                assert(Shown("head") == 1, "order B: no head at first")
                P.AddWorldMapIconWorld = function(self, ...) Spend(0.3) return add(self, ...) end
                RR.qArgs = { size = 4, rgb = RGB, instance = 1 }
                stat.frameMax = 0
                local dotsB, placed
                for f = 1, 40 do
                    Frame(function()
                        if f == 1 then
                            for i = 1, 60 do RR.Queue(100 + i * 10, 300) end
                            for i = 1, 399 do W:AcquirePin("BigPinTemplate", "PIN_FRAME_LEVEL_HBD") end
                            W:AcquirePin("BigPinTemplate", nil, 2005)
                        end
                    end, "order B frame " .. f, function()
                        if f == 1 or (RR.driver and RR.driver:IsShown()) then RR.Work() end
                    end)
                    assert(Shown("head") == 0, "order B: the head's line shown over the new symbol in frame " .. f)
                    if O.view.dots and not dotsB then dotsB = f end
                end
                placed = Dots("route")
                assert(dotsB and placed == 60, ("order B: the dots in frame %s, %d of 60 dots placed"):format(tostring(dotsB), placed))
                note(("overlay prio, our step before the dots' drawer: the dots in frame %d, frame max %.3f ms"):format(dotsB, stat.frameMax))
            end)
            P.AddWorldMapIconWorld = add
            RR.QueueOff()
            P:RemoveAllWorldMapIcons(REF.route)
            if not okB then error(errB, 0) end
            -- a small template: a pass fits the priority - the line never goes
            Reset()
            W.pinPools = {}
            for i = 1, 20 do W:AcquirePin("BigPinTemplate", "PIN_FRAME_LEVEL_HBD") end
            O.Take("route", Route(20))
            Until(function() return O.view.ready end, 10)
            Frames(2)
            for f = 1, 10 do
                Frame(function() W:AcquirePin("BigPinTemplate", "PIN_FRAME_LEVEL_HBD") end, "small " .. f)
                assert(Shown("route") == 20, "a pass that fits the priority hid the line in frame " .. f)
            end
            env.cost.level = 0
        ---------------------------------------------------------------------------------------------------------------
        elseif part == "copy" then
            -- V1.5a (R4-M2): the dear copy - copying the active set costs 0.01 ms an entry, the comparisons nothing; no pin
            -- too low. The clock read every 64 entries and after the last part.
            env.cost.copy = 0.01
            local function Slow(tpl, n)
                env.slow[tpl] = true
                W.pinPools[tpl] = nil
                for i = 1, n do W:AcquirePin(tpl, "PIN_FRAME_LEVEL_HBD") end
            end
            -- (1) a copy bigger than the whole priority: aborted, the holder off in the same step, the dots, the status
            W.pinPools = {}
            O.Take("route", Route(10))
            Until(function() return O.view.ready end, 5)
            Frames(2)
            assert(Shown("route") == 10, "copy 1: no line before")
            Frame(function() Slow("HugePinTemplate", 200) W:AcquirePin("HugePinTemplate", "PIN_FRAME_LEVEL_HBD") end, "copy 1")
            assert(O.view.dots and O.view.why == "big" and Shown("route") == 0, "copy 1: not the dots ('big')")
            assert(O.stats.prioMax <= O.PRIORITY + 64 * 0.01 + 1e-9, ("copy 1: the priority %.3f ms"):format(O.stats.prioMax))
            Status("template too big to check: HugePinTemplate (64 entries")
            note(("overlay copy 1: priority %.3f ms, last block %.3f ms"):format(O.stats.prioMax, O.stats.lastBlock or 0))
            -- (2) a copy that fits the priority but begins late (another template not clear before it): aborted, the
            -- holder off; first in the next frame - done there (its last part over the threshold: it counts); the line
            -- again, no dots. A: 30 entries, B: 80 entries of 0.00625 ms (0.5 ms)
            Reset()
            W.pinPools, env.slow = {}, {}
            env.cost.copy = 0.00625
            Slow("APinTemplate", 30)
            Slow("BPinTemplate", 80)
            O.Take("route", Route(10))
            Until(function() return O.view.ready end, 10, nil, "copy 2 start")
            Frames(2)
            assert(Shown("route") == 10, "copy 2: no line before")
            local abort0 = O.stats.copyAbort or 0
            Frame(function()
                W:AcquirePin("APinTemplate", "PIN_FRAME_LEVEL_HBD") -- (A first: 31 x 0.00625 = 0.19 ms)
                W:AcquirePin("BPinTemplate", "PIN_FRAME_LEVEL_HBD")
            end, "copy 2")
            assert((O.stats.copyAbort or 0) == abort0 + 1 and Shown("route") == 0 and not O.view.dots, "copy 2: not aborted with the holder off")
            Frame(nil, "copy 2 next")
            assert(Shown("route") == 10 and not O.view.dots, "copy 2: the next frame did not finish the copy")
            note(("overlay copy 2: last block %.4f ms, the copy %.3f ms"):format(O.stats.lastBlock or 0, O.stats.copy or 0))
            -- (3) with an inflow: more of the same template while it is copied - each copy done in two frames or the dots;
            -- after the inflow the check ends with the line or the dots; the holder never off for good
            local offRun, worst = 0, 0
            for f = 1, 30 do
                Frame(function() if f <= 10 then for i = 1, 5 do W:AcquirePin("BPinTemplate", "PIN_FRAME_LEVEL_HBD") end end end, "inflow " .. f)
                if Shown("route") == 0 and not O.view.dots then offRun = offRun + 1 else offRun = 0 end
                if offRun > worst then worst = offRun end
            end
            assert(O.view.dots or Shown("route") == 10, "inflow: neither the line nor the dots at the end")
            assert(worst <= 12, "inflow: the holder off " .. worst .. " frames in a row")
            -- (4) the last block incomplete: 100 entries (64 + 36) - the clock read after it too
            Reset()
            W.pinPools, env.slow = {}, {}
            env.cost.copy = 0.004
            Slow("CPinTemplate", 100)
            O.Take("route", Route(10))
            Until(function() return O.view.ready end, 10)
            assert(Near(O.stats.lastBlock, 36 * 0.004, 1e-6), ("the last incomplete block not timed: %.4f"):format(O.stats.lastBlock or -1))
            assert(O.stats.prioMax <= O.PRIORITY + 64 * 0.004 + 1e-9, "the priority over the threshold + one block")
            note(("overlay copy: copy %.4f ms, comparisons %.4f ms, frame max %.3f ms, last block %.4f ms"):format(O.stats.copy or 0, O.stats.cmp or 0, stat.frameMax, O.stats.lastBlock or 0))
        ---------------------------------------------------------------------------------------------------------------
        elseif part == "groups" then
            -- V2.2-V2.6 and V2.8: half-done drawings at a map change, a closing, a new route, a new head, a new size, a
            -- switch line <-> dots with a giving back late on purpose
            env.cost.line = 0.012 -- (a piece ~0.012 ms: ~120 a frame)
            local route = Route(575)
            -- (a) 100 of 575, closed, opened: on at 101, all 575 at the end with their anchors
            O.Take("route", route)
            Until(function() return O.groups.route.set >= 100 end, 30, nil, "to 100")
            local set = O.groups.route.set
            local first = {}
            for i = 1, set do first[i] = O.groups.route.objs[i] end
            local ser = Ser("route")
            Close()
            Frames(3, nil, "closed")
            assert(O.groups.route.set == set, "closed: work went on")
            Open({ { "route", route } })
            assert(Ser("route") == ser, "opened: drawn anew")
            Until(function() return O.groups.route.state == "done" end, 30, nil, "to 575")
            for i = 1, set do assert(O.groups.route.objs[i] == first[i], "opened: piece " .. i .. " placed anew") end
            Frame()
            assert(Shown("route") == 575 and O.groups.route.set == 575, "not all 575 shown: " .. Shown("route"))
            note("overlay groups: 100/575 closed at " .. set .. ", on at " .. (set + 1) .. ", all 575 shown")
            -- each straight connection is one piece (V4.5)
            for i = 1, 575 do
                local p = O.groups.route.pieces[i]
                local ax, ay = ToCanvas(route.points[i].wx, route.points[i].wy)
                local bx, by = ToCanvas(route.points[i + 1].wx, route.points[i + 1].wy)
                assert(Near(p.ax, ax) and Near(p.ay, ay) and Near(p.bx, bx) and Near(p.by, by), "connection " .. i .. " not one piece")
            end
            -- (b) map A -> B -> A while half done
            local r2 = Route(575, 30)
            O.Take("route", r2)
            Frames(2)
            env.map = 1401 O.Stale() Frames(2, nil, "map B")
            env.map = 1400 O.Stale()
            Until(function() return O.groups.route.state == "done" end, 30, nil, "A again")
            Frame()
            assert(Shown("route") == 575, "A -> B -> A: not all shown")
            -- (c) closed, the route changed, opened: only the new route
            local r3 = Route(300, 60)
            O.Take("route", Route(575, 90))
            Frames(2)
            Close()
            Open({ { "route", r3 } })
            Until(function() return O.groups.route.state == "done" end, 30, nil, "new route")
            Frame()
            assert(Shown("route") == 300, "a route changed while closed: " .. Shown("route") .. " shown")
            -- (d) closed, the head moved, opened: the head anew, the route goes on
            O.Take("route", route)
            O.Take("head", Head(150, 150, 300, 160))
            Frames(2)
            local rs, hs = Ser("route"), Ser("head")
            Close()
            Open({ { "head", Head(170, 150, 300, 160) }, { "route", route } })
            assert(Ser("route") == rs and Ser("head") == hs + 1, "head moved while closed: route " .. (Ser("route") - rs) .. ", head " .. (Ser("head") - hs))
            assert(Shown("head") == 1, "the new head not shown at once")
            Until(function() return O.groups.route.state == "done" end, 30)
            -- (e) another size without a zoom: a new view, drawn anew
            rs = Ser("route")
            canvas:SetSize(6000, 4000)
            Frame(function() O.Stale() end, "size")
            assert(Ser("route") == rs + 1, "a new size: not drawn anew")
            Until(function() return O.groups.route.state == "done" end, 30)
            canvas:SetSize(env.W, env.Hh)
            O.Stale()
            Until(function() return O.groups.route.state == "done" end, 30)
            -- (f) a new head while the route is half done: ((0.2.8-linie8) handed, it is kept - the old head shown until
            -- the next step draws the new one, first in it)
            O.Take("route", r2)
            Frame()
            hs = Ser("head")
            assert(O.Take("head", Head(160, 150, 320, 170)) == "line", "a new head: not the line")
            assert(Ser("head") == hs and Shown("head") == 1, "a new head: the old one not shown until the step")
            Frame(nil, "the new head")
            assert(Ser("head") == hs + 1 and Shown("head") == 1, "a new head: not drawn by the next step")
            Until(function() return O.groups.route.state == "done" end, 30)
            -- (g) the full route: 1,098 lines -> the dots (1,099) -> 1,098 again, the giving back late on purpose (each
            -- Hide dear): the old anchors never shown, the build waits for the giving back and ends, never more than
            -- 1,098 lines of the route and 1,500 in all
            env.cost.line = 0.0005
            local full = Route(1098)
            O.Take("route", full)
            Until(function() return O.groups.route.state == "done" end, 60, nil, "1098")
            Frame()
            assert(Shown("route") == 1098 and O.groups.route.made == 1098, "1,098: " .. Shown("route"))
            assert(O.Take("route", Route(1099)) == "dots", "1,099 connections: not the dots")
            assert(Shown("route") == 0, "the dots: the frame still shown")
            env.cost.hide = 0.02 -- (a giving back of 0.02 ms an object: ~75 a frame)
            assert(O.Take("route", Route(1098, 15)) == "line", "1,098 again: not the line")
            local waited = Until(function() return O.groups.route.state == "done" and Ret("route") == 0 end, 200, nil, "1098 again")
            Frame()
            assert(Shown("route") == 1098 and O.groups.route.altVisible == 0 and O.groups.route.made == 1098, "1,098 again: " .. Shown("route"))
            note("overlay groups: 1,098 -> dots -> 1,098, the giving back late: done in " .. waited .. " frames")
            env.cost.hide = 0
            -- (h) (0.2.8-linie4, Codex' M1 of linie3) 575 shown, a new symbol at 2005: the view on the dots in the frame
            -- of our step; the old pieces given back to the last one (0.015 ms each, about a hundred a frame) by the
            -- driver alone (Frame: only a driver shown runs), never shown meanwhile; the driver off after the last one
            env.cost.line = 0.0005
            O.Take("route", Route(575, 45))
            Until(function() return O.groups.route.state == "done" and Ret("route") == 0 end, 60, nil, "M1 575")
            Frame()
            assert(Shown("route") == 575, "M1: not the 575 at first (" .. Shown("route") .. ")")
            env.cost.hide = 0.015
            local low
            Frame(function() low = W:AcquirePin("SomeAddonPinTemplate", nil, 2005) end, "M1 the new symbol")
            assert(O.view.dots and Shown("route") == 0, "M1: the line shown over the new symbol")
            local left = Ret("route")
            assert(left > 0, "M1 test setup: all given back in the frame of the fall back")
            local n = Until(function() return Ret("route") == 0 end, 240, nil, "M1 giving back")
            local g = O.groups.route
            assert(#g.free == g.made and g.altVisible == 0, ("M1: %d of %d lines free, %d old shown"):format(#g.free, g.made, g.altVisible))
            Frame(nil, "M1 after the last")
            assert(not O.driver:IsShown(), "M1: the driver still on with nothing left to give back")
            note(("overlay groups: a new symbol over 575 - %d left after the frame of the fall back, all given back in %d more frames, the driver off then"):format(left, n))
            env.cost.hide, env.cost.line = 0, 0
            W:RemovePin(low)
            -- (i) (Codex' probe of V2 of linie3) a dot of the route already on the world map, the line takes the group: in
            -- the call no dot and the line, never both (with RouteDotsOff left out the dot and 5 pieces stood together)
            Reset()
            local P = LibStub("HereBeDragons-Pins-2.0")
            P:AddWorldMapIconWorld(REF.route, CreateFrame("Frame"), 1, 500, 500)
            assert(Dots("route") == 1, "V2 probe setup: no dot of the route")
            assert(O.Take("route", Route(5, 7)) == "line" and Dots("route") == 0, "V2 probe: the route's dot still on the map (" .. Dots("route") .. ")")
            Until(function() return O.groups.route.state == "done" end, 20, nil, "V2 probe")
            Frame()
            assert(Shown("route") == 5 and Dots("route") == 0, "V2 probe: " .. Shown("route") .. " pieces, " .. Dots("route") .. " dots")
            -- (j)-(l) (0.2.8-linie8, Codex' R7-M1 of linie7; before: linie5's (j), linie7's (k)) the head is kept by its
            -- Take and drawn first in the next step, whole; then the check of the pins, then the ways and the route, then
            -- the dots of Route.lua - one order a frame from one account, no reserve guessed. Together, at every
            -- strength (3/4/6) and in both orders of the head's tick (after our step - Route.lua's ticker is a timer and
            -- may come after the driver - and before it):
            --   warm: the head every 6th frame (0.9 ms) while the route of 1,098 is built;
            --   cold: 3 connections drawn, 150 calm frames, then 1,098 and the head every 6th frame (Codex' M1 of linie6);
            --   a short pause: warm head ticks, 96 calm frames (1.6 s), then the same (Codex' rest of linie6: 2.100 ms).
            -- Every frame within 2 ms (Check), all 1,098 shown, the head at most one frame late (after: drawn by the next
            -- step, before: by the step of its frame) and never a frame without it once drawn.
            local function HeadRun(tag, size, order, pre)
                Reset()
                env.cost.line, env.cost.head = 0.012, 0.9
                local function R(n) local d = Route(n, 21) d.size = size return d end
                local last, lastF, seen
                local function Tick(f)
                    last = Head(150 + f, 150, 400, 200)
                    last.size = size
                    lastF = f
                    local r = O.Take("head", last)
                    assert(r == "line", tag .. ": the head's hand-over answered " .. tostring(r))
                end
                local function Look(f)
                    if not last then return end
                    local h = O.groups.head
                    local late = order == "after" and f == lastF
                    if Shown("head") > 0 then seen = true end
                    assert(seen or late, ("%s frame %d: no head shown"):format(tag, f))
                    local cur = h.mode == "line" and h.dsig == O.Sig.head(last)
                    assert(cur or late, ("%s frame %d: the head of frame %d not drawn yet"):format(tag, f, lastF))
                end
                local function Run(n, from, where)
                    for f = from, from + n - 1 do
                        local tick = f % 6 == 0 and function() Tick(f) end or nil
                        Frame(order == "before" and tick or nil, where .. " " .. f, order == "after" and tick or nil)
                        Look(f)
                    end
                end
                O.Take("route", R(3))
                Until(function() return O.groups.route.state == "done" end, 10, nil, tag .. " start")
                if pre == "warm" or pre == "pause" then Run(30, 1, tag .. " warm") end
                if pre == "cold" then Frames(150, nil, tag .. " calm") end
                if pre == "pause" then
                    for f = 1, 96 do Frame(nil, tag .. " pause " .. f) Look(f) end
                end
                stat.frameMax = 0
                O.stats.frameMax = 0
                O.Take("route", R(1098))
                local fin
                for f = 1, 600 do
                    local tick = f % 6 == 0 and function() Tick(1000 + f) end or nil
                    Frame(order == "before" and tick or nil, tag .. " frame " .. f, order == "after" and tick or nil)
                    if lastF then Look(lastF == 1000 + f and lastF or 1000 + f) end
                    if O.groups.route.state == "done" and Ret("route") == 0 then fin = f break end
                end
                assert(fin and Shown("route") == 1098, tag .. ": the route not built (" .. Shown("route") .. ")")
                assert(stat.frameMax <= 2 + 1e-9, ("%s: frame max %.3f ms"):format(tag, stat.frameMax))
                assert(O.stats.frameMax >= stat.frameMax - 1e-9, ("%s: the status' frame sum %.3f ms, the frames' %.3f ms"):format(tag, O.stats.frameMax or 0, stat.frameMax))
                -- the last tick drawn by the next step at the latest
                Frame(nil, tag .. " last")
                Look(-1)
                return fin
            end
            for _, pre in ipairs({ "warm", "cold", "pause" }) do
                for _, order in ipairs({ "after", "before" }) do
                    for _, size in ipairs({ 3, 4, 6 }) do
                        local tag = ("%s, head %s the step, size %d"):format(pre, order, size)
                        local fin = HeadRun(tag, size, order, pre)
                        note(("overlay groups: %s - the route of 1,098 in %d frames, frame max %.3f ms"):format(tag, fin, stat.frameMax))
                    end
                end
            end
            -- the status names the frame's parts, the head with them
            Status("frame sum max", "hand-overs: route", "head", "check", "drawing", "widths")
            -- (k) a head dearer than the frame: drawn first and whole; what comes after it in its frame waits for the next
            Reset()
            env.cost.line, env.cost.head = 0.012, 2.4
            O.Take("route", Route(3, 9))
            Until(function() return O.groups.route.state == "done" end, 10, nil, "dear head start")
            O.Take("route", Route(1098, 21))
            Frame(nil, "dear head 1")
            local before = Shown("route")
            local h = Head(170, 150, 400, 200)
            O.Take("head", h)
            local RR0 = ns.RouteRound
            local ok3, err3 = pcall(Frame, nil, "dear head 2")
            assert(not ok3 and tostring(err3):find("the frame's account 2.400 ms", 1, true), "dear head: the frame not the head's alone: " .. tostring(err3))
            assert(O.groups.head.dsig == O.Sig.head(h) and Shown("head") == 1, "dear head: not drawn whole in its frame")
            assert(Shown("route") == before, ("dear head: the route went on in its frame (%d -> %d)"):format(before, Shown("route")))
            env.cost.head = 0
            Until(function() return O.groups.route.state == "done" and Ret("route") == 0 end, 200, nil, "dear head after")
            assert(Shown("route") == 1098, "dear head: the route not built after it")
            RR0.workSpent = 0
            -- (l) Codex' counter-probe of linie7 (R7-M1): the route on the dots (1,099), a way as a line; 400 pins of a slow
            -- template, then in frame 1 400 more - the last one on a normal level (the line back) or at 2005, below it
            -- (the dots); the dots' drawer of Route.lua with 480 dots waiting at 0.3 ms each, its driver shown (in the
            -- game it may run before ours in a frame); the head every 6th frame at 0.9 ms after our step. The check of
            -- the pins goes on in every frame: the way back, or the dots decided, by frame 7 as on linie6 (linie7: 106);
            -- all 480 dots placed; every frame within 2 ms
            local P = LibStub("HereBeDragons-Pins-2.0")
            local function Queue(lowLast)
                Reset()
                env.cost.line, env.cost.head = 0, 0.9
                W.pinPools = {}
                env.slow.BigPinTemplate = true
                env.cost.level = 0.002
                for i = 1, 400 do W:AcquirePin("BigPinTemplate", "PIN_FRAME_LEVEL_HBD") end
                assert(O.Take("route", Route(1099)) == "dots", "queue: the route not on the dots")
                O.Take("ways", Way({ { 10, 10 }, { 100, 30 }, { 400, 90 } }, { pos = 0, seg = 3 }))
                Until(function() return Shown("ways") > 0 end, 80, nil, "queue: the way")
                Frames(150, nil, "queue calm")
                local orig, placed = P.AddWorldMapIconWorld, 0
                P.AddWorldMapIconWorld = function(self, ...) Spend(0.3) placed = placed + 1 return orig(self, ...) end
                local okq, errq = pcall(function()
                    RR.QueueOff()
                    RR.qArgs = { size = 4, rgb = RGB, instance = 1 }
                    for j = 1, 480 do RR.Queue(100 + j * 3, 300) end
                    stat.frameMax = 0
                    local back, decided, empty, hid
                    for f = 1, 240 do
                        Frame(function()
                            if f == 1 then
                                for i = 1, 399 do W:AcquirePin("BigPinTemplate", "PIN_FRAME_LEVEL_HBD") end
                                if lowLast then W:AcquirePin("BigPinTemplate", nil, 2005) else W:AcquirePin("BigPinTemplate", "PIN_FRAME_LEVEL_HBD") end
                                RR.Work() -- (the drawing's own frame: its first dots before our step)
                            elseif RR.driver and RR.driver:IsShown() then
                                RR.driver.__scripts.OnUpdate(RR.driver, 1 / 60) -- (its driver first: it leaves the work to our step)
                            end
                        end, ("queue %s frame %d"):format(lowLast and "low" or "normal", f), f % 6 == 0 and function()
                            O.Take("head", Head(150 + f, 150, 400, 200))
                        end or nil)
                        if placed == 480 and not empty then empty = f end
                        if not hid and Shown("ways") == 0 then hid = f end
                        if not lowLast and not back and O.view.ready and not O.prioHidden and Shown("ways") > 0 then back = f end
                        if lowLast and not decided and O.view.dots then decided = f end
                        if lowLast and not decided then assert(Shown("ways") == 0, "queue low: the way shown over the new symbol in frame " .. f) end
                        if empty and (back or decided) then break end
                    end
                    assert(empty, "queue: the dots not all placed (" .. placed .. " of 480)")
                    if lowLast then
                        assert(decided and decided <= 7, "queue low: the dots decided in frame " .. tostring(decided) .. ", want 7 at the latest")
                    else
                        assert(back and back <= 7, "queue normal: the way back in frame " .. tostring(back) .. ", want 7 at the latest")
                    end
                    note(("overlay groups: the check with the dots' drawer at work (%s pin last) - the way hidden in frame %s, %s in frame %d, the 480 dots placed by frame %d, frame max %.3f ms"):format(
                        lowLast and "low" or "normal", tostring(hid), lowLast and "the dots decided" or "the way back", lowLast and decided or back, empty, stat.frameMax))
                end)
                P.AddWorldMapIconWorld = orig
                RR.QueueOff()
                RR.qArgs = nil
                P:RemoveAllWorldMapIcons(REF.route)
                env.slow.BigPinTemplate, env.cost.level = nil, 0
                W.pinPools = {}
                if not okq then error(errq, 0) end
            end
            Queue(false)
            Queue(true)
            env.cost.line, env.cost.head = 0, nil
        ---------------------------------------------------------------------------------------------------------------
        elseif part == "ways" then
            -- V2.2a, R4-M1, R5-M1 (a way unit is a canvas unit: map 1400, canvas 5000 x 3333; tolerance 1 at k_ref 1)
            env.scale, env.maxZoom = 1 / 1.3, 1
            assert(Near(O.PixelsPerUnit(), 1 / 1.3) and Near(max(1, 1.3 * O.PixelsPerUnit()), 1), "the test's zoom")
            local function Y(y) return y end
            -- Codex' case (R4-M1): straight, points at 0 and 100 yd, the line 0-94; closed at 0, opened at 40 on the
            -- same segment: one piece 44-94, the same series, the same end, nothing on 0-44
            local d = Way({ { 0, 0 }, { 100, 0 } }, { pos = 0, seg = 1 })
            O.Take("ways", d)
            Frames(2)
            assert(Shown("ways") == 1, "the way: not one piece")
            local o = Visible("ways")[1]
            assert(Near(o.__start.x, 4) and Near(o.__stop.x, 94), ("the way: %.2f-%.2f, want 4-94"):format(o.__start.x, o.__stop.x))
            local ser = Ser("ways")
            Close()
            d.way.pos = 40
            Open({ { "ways", d } })
            o = Visible("ways")[1]
            assert(Ser("ways") == ser and Shown("ways") == 1 and Near(o.__start.x, 44) and Near(o.__stop.x, 94), "reopened at 40: not 44-94 of the same series")
            -- the same with the map open: 0 -> 10 -> 25 -> 40, the start follows pos + 4, no new drawing
            O.Clear("ways")
            d = Way({ { 0, 0 }, { 100, 0 } }, { pos = 0, seg = 1 })
            O.Take("ways", d)
            ser = Ser("ways")
            for _, pos in ipairs({ 10, 25, 40 }) do
                d.way.pos = pos
                Frame(function() O.Take("ways", d) end, "ride " .. pos)
                o = Visible("ways")[1]
                assert(Ser("ways") == ser and Near(o.__start.x, pos + 4), "riding at " .. pos .. ": not carried forward")
            end
            -- riding back: the rest stays at 44, nothing comes back
            d.way.pos = 30
            Frame(function() O.Take("ways", d) end, "back")
            assert(Near(Visible("ways")[1].__start.x, 44) and Ser("ways") == ser, "riding back: the ridden part again")
            -- a piece still waiting: the build half done, the cut piece set after the carrying forward - begins at rest;
            -- one that ends before rest set and never shown
            O.Clear("ways")
            local pts = {}
            for i = 0, 40 do pts[#pts + 1] = { i * 10, (i % 2 == 0) and 0 or 5 } end -- (a zig-zag: every point kept)
            d = Way(pts, { pos = 0, seg = 1 })
            env.cost.line = 0.4 -- (a few pieces a frame)
            O.Take("ways", d)
            local g = O.groups.ways
            Frame()
            assert(g.state == "build" and g.set < 20, "the way: built in one go (" .. g.set .. ")")
            d.way.pos = g.pieces[g.set + 2].a0 + 2 -- (the rest inside a piece not set yet)
            O.Take("ways", d)
            Until(function() return g.state == "done" end, 60, nil, "waiting pieces")
            Frame()
            for i, p in ipairs(g.pieces) do
                if p.a1 <= g.rec.rest then assert(not g.objs[i]:IsShown(), "a piece before the rest shown") end
            end
            env.cost.line = 0
            -- the tolerance: a thinned piece whose cut would take a point over 1/k_ref -> a new drawing; the other way
            -- round (it holds) -> none
            O.Clear("ways")
            d = Way({ { 0, 0 }, { 40, 0 }, { 50, 0.95 }, { 70, -0.95 }, { 100, 0 }, { 110, 0 } }, { pos = 0, seg = 1 })
            O.Take("ways", d)
            Frames(2)
            ser = Ser("ways")
            assert(Shown("ways") == 1, "the tolerance: not one piece")
            d.way.pos = 50
            Frame(function() O.Take("ways", d) end, "the cut over the tolerance")
            assert(Ser("ways") > ser, "the cut over the tolerance: no new drawing")
            assert(Shown("ways") >= 1, "after the new drawing: nothing shown")
            O.Clear("ways")
            d = Way({ { 0, 0 }, { 40, 0 }, { 50, 0.95 }, { 70, -0.95 }, { 100, 0 }, { 110, 0 } }, { pos = 0, seg = 1 })
            O.Take("ways", d)
            Frames(2)
            ser = Ser("ways")
            d.way.pos = 30
            Frame(function() O.Take("ways", d) end, "the cut within the tolerance")
            assert(Ser("ways") == ser and Shown("ways") == 1, "the cut within the tolerance: drawn anew")
            -- R5-M1: Codex' bent way, you stand at 40 - exactly one new drawing, then the frame shown with exactly two
            -- pieces (43.897435, 0.9) -> (50, -0.9) -> (94, 0); more ticks at the same place: the same series
            O.Clear("ways")
            local tol0 = O.stats.tolRedraw or 0
            d = Way({ { 0, 0 }, { 40, 0 }, { 43.897435, 0.9 }, { 50, -0.9 }, { 94, 0 }, { 100, 0 } }, { pos = 40, seg = 2 })
            O.Take("ways", d)
            Frames(2, function() O.Take("ways", d) end, "R5-M1")
            assert((O.stats.tolRedraw or 0) == tol0 + 1, "R5-M1: " .. ((O.stats.tolRedraw or 0) - tol0) .. " new drawings, want one")
            local vis = Visible("ways")
            table.sort(vis, function(a, b) return a.__start.x < b.__start.x end)
            assert(#vis == 2 and O.groups.ways.frame:IsShown(), "R5-M1: " .. #vis .. " pieces shown")
            local function At(o2, x1, y1, x2, y2)
                return Near(o2.__start.x, x1, 1e-4) and Near(o2.__start.y, -y1, 1e-4) and Near(o2.__stop.x, x2, 1e-4) and Near(o2.__stop.y, -y2, 1e-4)
            end
            assert(At(vis[1], 43.897435, 0.9, 50, -0.9) and At(vis[2], 50, -0.9, 94, 0), "R5-M1: not the two pieces of Codex' counter check")
            ser = Ser("ways")
            Frames(5, function() O.Take("ways", d) end, "R5-M1 still")
            assert(Ser("ways") == ser and Shown("ways") == 2, "R5-M1: standing still drew anew")
            -- on to 45: the first piece cut to 49, it stands for no point - no new drawing
            d.way.pos = 45
            Frame(function() O.Take("ways", d) end, "R5-M1 45")
            assert(Ser("ways") == ser and (O.stats.tolRedraw or 0) == tol0 + 1, "R5-M1 at 45: drawn anew")
            -- a way whose cut fails again after riding on: each new drawing at the rest then, shown done
            O.Clear("ways")
            pts = {}
            for i = 0, 60 do pts[#pts + 1] = { 40 + i * 2, (i % 2 == 0) and 0.6 or -0.6 } end
            d = Way(pts, { pos = 40, seg = 1 })
            tol0 = O.stats.tolRedraw or 0
            for pos = 40, 100, 3 do
                d.way.pos = pos
                local s0, t0 = Ser("ways"), O.stats.tolRedraw or 0
                Frame(function() O.Take("ways", d) end, "zig-zag " .. pos)
                Frame(nil, "zig-zag " .. pos .. " b")
                assert(Shown("ways") > 0 and O.groups.ways.frame:IsShown(), "zig-zag at " .. pos .. ": the way hidden")
                -- (a new drawing for the tolerance begins at the rest then: its first point the way's at rest)
                if (O.stats.tolRedraw or 0) > t0 then
                    assert(Ser("ways") > s0 and Near(O.groups.ways.pieces[1].a0, O.groups.ways.rec.rest, 1e-9),
                        "zig-zag at " .. pos .. ": a new drawing for the tolerance not at the rest")
                end
            end
            note("overlay ways: zig-zag 40-100 yd, " .. ((O.stats.tolRedraw or 0) - tol0) .. " new drawings at the rest, worst " .. ("%.3f"):format(stat.worstPx) .. " px")
            -- changed while closed: srev, seg, 50 yd - drawn anew, nothing of the old way in the first frame; a small step
            -- - carried forward, the same series; nothing changed - nothing
            local function Closed(change, anew, what)
                O.Clear("ways")
                d = Way({ { 0, 0 }, { 100, 0 }, { 200, 0 } }, { pos = 0, seg = 1, srev = 3 })
                O.Take("ways", d)
                Frames(2)
                local s = Ser("ways")
                Close()
                change(d.way)
                Open({ { "ways", d } })
                assert((Ser("ways") > s) == anew, what .. ": " .. (anew and "not drawn anew" or "drawn anew"))
                for _, o2 in ipairs(Visible("ways")) do assert(o2.gcSerial == Ser("ways"), what .. ": an old piece in the first frame") end
            end
            Closed(function(w) w.srev = 4 end, true, "srev 3 -> 4")
            Closed(function(w) w.seg = 2 end, true, "seg 1 -> 2")
            Closed(function(w) w.pos = 50 end, true, "50 yd")
            Closed(function(w) w.pos = 20 end, false, "20 yd")
            Closed(function() end, false, "nothing")
            -- (0.2.8-linie4, Codex' M4 of linie3) the window grown small in the dots: 201 pale stretches inside it are
            -- 403 pieces - the dots; the style anew (srev) without them is one piece - the line again, the dots off only
            -- then; the same way handed again unchanged stays on the dots without a new count; so does a way that moved
            -- less than 50 yd - 50 yd on, a narrower window: decided anew
            local function Pales(from, n)
                local t = {}
                for i = 0, n - 1 do t[#t + 1] = { from + i * 4, from + 2 + i * 4 } end
                return t
            end
            O.Clear("ways")
            d = Way({ { 0, 0 }, { 1000, 0 } }, { pos = 0, seg = 1, srev = 1, pale = Pales(5, 201) })
            assert(#O.WaysList(d.way, 0) - 1 == 403, "M4 test setup: not 403 pieces")
            assert(O.Take("ways", d) == "dots", "M4: 403 pieces not the dots")
            ser = Ser("ways")
            Frames(2, function() assert(O.Take("ways", d) == "dots", "M4: unchanged, not the dots") end, "M4 unchanged")
            assert(Ser("ways") == ser, "M4: unchanged, counted anew")
            d.way.srev, d.way.style = 2, { a = {}, b = {}, n = 0 }
            assert(#O.WaysList(d.way, 0) - 1 == 1, "M4 test setup: not one piece after the new style")
            local got = O.Take("ways", d)
            Frames(4, nil, "M4 the new style")
            assert(got == "line" and Shown("ways") == 1, ("M4: the new style of one piece - %s, %d pieces shown"):format(got, Shown("ways")))
            -- the window: the borders of the pale stretches every 2 yd on 5-807, the way's point at 1,000; from 10 yd 401
            -- pieces - the dots; 10 yd on: not counted anew (as the dots' drawer, which asks again only at 50 yd); 50 yd
            -- on, from 60 yd: 376 pieces - the line
            O.Clear("ways")
            d = Way({ { 0, 0 }, { 1000, 0 }, { 2000, 0 } }, { pos = 10, seg = 1, srev = 1, pale = Pales(5, 201) })
            assert(O.Take("ways", d) == "dots", "M4: the window of 403 pieces not the dots")
            ser = Ser("ways")
            d.way.pos = 20
            assert(O.Take("ways", d) == "dots" and Ser("ways") == ser, "M4: 10 yd on, counted anew")
            d.way.pos = 60
            got = O.Take("ways", d)
            Frames(3, nil, "M4 the narrower window")
            assert(got == "line" and Shown("ways") > 0, ("M4: 50 yd on, a window of %d pieces - %s"):format(#O.WaysList(d.way, 60) - 1, got))
            -- the round's part ahead changed while closed, the round the same: carried forward before the first frame,
            -- the round's build goes on
            local round = Route(40)
            round.round = true
            local ahead = {}
            for i = 1, 10 do ahead[i] = true end
            round.ahead = ahead
            env.cost.line = 0.4
            O.Take("route", round)
            Frames(2)
            local rs, set = Ser("route"), O.groups.route.set
            assert(set < 41, "the round built in one go")
            Close()
            local ahead2 = {}
            for i = 5, 20 do ahead2[i] = true end
            round.ahead = ahead2
            Open({ { "route", round } })
            assert(Ser("route") == rs, "the round: drawn anew for its part ahead")
            for i = 1, O.groups.route.set do
                local p = O.groups.route.pieces[i]
                assert(O.groups.route.objs[i]:IsShown() == (ahead2[p.seg] == true), "the round: piece " .. i .. " not as the new part ahead")
            end
            Until(function() return O.groups.route.state == "done" end, 100)
            Frame()
            assert(Shown("route") == 16, "the round: " .. Shown("route") .. " shown, want the 16 ahead")
            env.cost.line = 0
            -- the way handed at every head tick and carried forward (Route.lua fills one table anew): no garbage - 300 ticks
            -- along a long way, the map open, the line drawn, 200 pins on the map (five passes of the check, one a
            -- second); the first ticks warm (JIT off: its traces count as memory)
            O.Clear("ways")
            for i = 1, 200 do W:AcquirePin("HereBeDragonsPinsTemplate", "PIN_FRAME_LEVEL_HBD") end
            local pts = {}
            for i = 0, 60 do pts[#pts + 1] = { i * 20, (i % 2) * 3 } end
            d = Way(pts, { pos = 0, seg = 1 })
            O.Take("ways", d)
            Frames(3)
            ser = Ser("ways")
            local gt, gs, gq = 0, 0, 0
            local function Tick(k)
                d.way.pos = k * 0.1
                local k0 = collectgarbage("count")
                O.Take("ways", d)
                local k1 = collectgarbage("count")
                env.T = env.T + 1 / 60
                if Driven() then O.Step() end
                local k2 = collectgarbage("count")
                gt, gs = gt + k1 - k0, gs + k2 - k1
            end
            jit.off()
            for k = 1, 20 do Tick(k) end
            collectgarbage("collect")
            collectgarbage("stop")
            local kb = collectgarbage("count")
            for k = 21, 320 do Tick(k) end
            local made = collectgarbage("count") - kb
            collectgarbage("restart")
            jit.on()
            Check("after the ticks")
            assert(Ser("ways") == ser, "the ticks: the way drawn anew")
            assert(made <= 0.2, ("the way handed at 300 head ticks: %.3f KB of garbage (Take %.3f, the step %.3f)"):format(made, gt, gs))
            assert((O.stats.views or 0) > 0 and O.view.ready and not O.view.dots, "the ticks: not the line")
            note(("overlay ways: 300 head ticks carried forward, %.3f KB of garbage"):format(made))
        ---------------------------------------------------------------------------------------------------------------
        elseif part == "zoom" then
            -- V4: thinned against the map's largest zoom; the error checked every frame; shares
            -- Codex' three points (0,0), (10, 0.99), (20, 0) at the zoom 1, largest 1.29: the middle stays; 1 -> 1.29
            env.maxZoom = 1.29
            local d = Way({ { 0, 0 }, { 10, 0.99 }, { 20, 0 }, { 40, 0 } }, { pos = 0, seg = 1 })
            O.Take("ways", d)
            Frames(2)
            assert(O.groups.ways.pts and #O.Thin(O.groups.ways.pts, 1 / O.view.kref) >= 3, "Codex' middle point thinned away")
            for _, s in ipairs({ 1.10, 1.20, 1.29 }) do
                env.scale = s
                Frame(function() O.Zoomed() end, "zoom " .. s)
            end
            assert((O.stats.zoomRedraw or 0) == 0, "zoom within the largest: drawn anew")
            -- the largest zoom 2.0 and a gliding zoom in small steps: within a pixel in every frame, no new drawing
            O.ClearAll()
            env.scale, env.maxZoom = 1, 2
            Reset()
            local pts = {}
            for i = 0, 200 do pts[#pts + 1] = { i * 1.5, math.sin(i / 7) * 6 } end
            d = Way(pts, { pos = 0, seg = 1 })
            O.Take("ways", d)
            Frames(2)
            for s = 1, 2.0001, 0.01 do
                env.scale = s
                Frame(function() O.Zoomed() end, ("glide %.2f"):format(s))
            end
            assert((O.stats.zoomRedraw or 0) == 0 and Shown("ways") > 0, "gliding zoom: drawn anew or hidden")
            note(("overlay zoom: gliding 1 -> 2, worst %.3f px, %d pieces for %d points"):format(stat.worstPx, #O.groups.ways.pieces, #O.groups.ways.pts))
            -- a new drawing by another UI scale, zoomed on while it is built, also over Blizzard's largest (an addon):
            -- within the pixel in every frame, no old piece shown
            env.cost.line = 0.3
            env.ui = 1.6
            Frame(function() fire("UI_SCALE_CHANGED") end, "ui scale")
            assert((O.stats.zoomRedraw or 0) >= 1, "another UI scale: not drawn anew")
            for _, s in ipairs({ 2.0, 2.2, 2.5, 3.0 }) do
                env.scale = s
                Frame(function() O.Zoomed() end, "over the largest " .. s)
            end
            Until(function() return O.groups.ways.state == "done" end, 100, nil, "after the zoom")
            Frame()
            assert(Shown("ways") > 0, "over the largest zoom: hidden at the end")
            env.cost.line, env.ui, env.scale = 0, 1, 1
            O.ClearAll()
            Reset()
            -- (0.2.8-linie4, Codex' M3 of linie3) a way handed at k_ref 1.3, zoomed to 3.0 before the first unit of its
            -- geometry: within a pixel already in the first frame a piece of it is shown (Check: every point against
            -- its piece shown, the group's error at the zoom now)
            env.maxZoom = 1
            O.Take("route", Route(3))
            Until(function() return O.view.ready end, 10, nil, "M3 view")
            assert(Near(O.view.kref, 1.3), ("M3 test setup: k_ref %.3f, want 1.3"):format(O.view.kref))
            d = Way({ { 0, 0 }, { 10, 0.6 }, { 20, 0 }, { 40, 0 } }, { pos = 0, seg = 1 })
            O.Take("ways", d)
            assert(O.groups.ways.geo and O.groups.ways.set == 0, "M3 test setup: the geometry done in the Take")
            local firstAt
            for f = 1, 20 do
                Frame(function() if f == 1 then env.scale = 3 O.Zoomed() end end, "M3 zoomed to 3.0, frame " .. f)
                if Shown("ways") > 0 then firstAt = f break end
            end
            assert(firstAt, "M3: the way not shown in 20 frames")
            note(("overlay zoom: a way handed at k_ref 1.3, zoomed to 3.0 before its geometry - shown in frame %d within a pixel (error %.3f px)"):format(firstAt, O.groups.ways.e * 3))
            env.scale, env.maxZoom = 1, 2
            O.ClearAll()
            Reset()
            -- the form: a narrow U of 1 pixel steps; pale and solid in a dense row (their borders kept)
            pts = {}
            for i = 0, 30 do pts[#pts + 1] = { 100 + i, 0 } end
            for i = 1, 3 do pts[#pts + 1] = { 130, i } end
            for i = 1, 30 do pts[#pts + 1] = { 130 - i, 3 } end
            d = Way(pts, { pos = 0, seg = 1 })
            O.Take("ways", d)
            Frames(2)
            assert(Shown("ways") >= 3, "the narrow U: " .. Shown("ways") .. " pieces")
            O.Clear("ways")
            local pale = {}
            for i = 0, 9 do pale[#pale + 1] = { 5 + i * 8, 9 + i * 8 } end
            d = Way({ { 100, 0 }, { 200, 0 } }, { pos = 0, seg = 1, pale = pale })
            O.Take("ways", d)
            Frames(2)
            local g = O.groups.ways
            local borders = 0
            for _, p in ipairs(g.pts) do if p.border then borders = borders + 1 end end
            assert(borders == 20, "pale and solid: " .. borders .. " borders counted, want 20")
            local alphas = {}
            for _, o in ipairs(Visible("ways")) do alphas[o.__rgba[4]] = true end
            assert(alphas[0.35] and alphas[0.9], "pale and solid: not both looks")
            -- the shares: a route of 1,098 connections a line, 1,099 all dots
            O.ClearAll()
            assert(O.Take("route", Route(1098)) == "line", "1,098 connections: not the line")
            assert(O.Take("route", Route(1099)) == "dots", "1,099 connections: not the dots")
            -- the way without a pale part: 400 points = 399 pieces a line, 401 = 400 a line, 402 = 401 the dots - the
            -- count the drawer's own (O.WaysList); with one inner border: 400 + 1 a line, 401 + 1 the dots
            -- (n points in the count: the start at pos 0.5, n - 2 points of the way, the end - the way's last point 6.5 yd
            -- after its point n - 1, the window up to seg + 48 = its last point)
            local function Long(n, pale2)
                local p2 = {}
                for i = 1, n - 1 do p2[i] = { i, (i % 2) * 0.01 } end
                p2[n] = { n - 1 + 6.5, 0 }
                return Way(p2, { pos = 0.5, seg = n - 48, pale = pale2 })
            end
            for _, c in ipairs({ { 400, nil, "line" }, { 401, nil, "line" }, { 402, nil, "dots" }, { 400, { { 100.5, 500 } }, "line" }, { 401, { { 100.5, 500 } }, "dots" } }) do
                O.Clear("ways")
                local w = Long(c[1], c[2])
                local list = O.WaysList(w.way, w.way.pos)
                local got = O.Take("ways", w)
                assert(got == c[3], ("%d points%s: %s (%d pieces in the count)"):format(c[1], c[2] and " + a border" or "", got, #list - 1))
            end
            O.ClearAll()
        ---------------------------------------------------------------------------------------------------------------
        elseif part == "time" then
            -- V3: one account of 2 ms; with the real clock 575 and 1,500 pieces cold and warm, the zoom + a new head + a
            -- map change in one frame; the eight profiles (the costs of 3a's drawing test) on the test's clock; under a
            -- zoom that never stops the head and the world map line both go on. The times (first drawing, redraw, width,
            -- portions) for the report.
            local T = {}
            -- (a) the profiles: each piece's first call costs what the profile says, each read of the clock its tick
            local PROFILES = {
                { "even", function() return 0.02 end, 0 },
                { "53rd", function(i) return i % 53 == 0 and 0.25 or 0.02 end, 0 },
                { "100th", function(i) return i % 100 == 0 and 0.25 or 0.02 end, 0 },
                { "4th", function(i) return i == 4 and 1.55 or 0.02 end, 0.001 },
                { "310", function(i) return (i - 1) % 310 < 4 and 0.8 or 0.02 end, 0.001 },
                { "65-85", function(i) return i >= 65 and i <= 85 and 0.8 or 0.02 end, 0.001 },
                { "50er", function(i) return (i - 1) % 50 == 0 and 0.85 or 0.0975 end, 0 },
                { "4x0.297", function(i) return (i - 1) % 5 < 4 and 0.297 or 0.820 end, 0 },
            }
            for _, pr in ipairs(PROFILES) do
                Reset()
                stat.frameMax = 0
                env.calls, env.cost.profile, env.cost.tick = 0, pr[2], pr[3]
                O.Take("route", Route(575, #T))
                local n = Until(function() return O.groups.route.state == "done" end, 2000, nil, "profile " .. pr[1])
                T[#T + 1] = ("%s %d frames, frame max %.3f ms"):format(pr[1], n, stat.frameMax)
                assert(stat.frameMax <= 2 + 1e-9, "profile " .. pr[1] .. (": a frame of %.3f ms"):format(stat.frameMax))
            end
            env.cost.profile, env.cost.tick = nil, 0
            note("overlay time, the profiles: " .. table.concat(T, "; "))
            -- (b) the real clock: 575 and 1,500 (1,098 + 400 + 2) cold (new lines) and warm (lines given back before); the
            -- test process' garbage collector stopped meanwhile (a step of it in a long run's heap took 7 ms of a frame:
            -- the collector of the whole test run, not our work - our garbage is checked by itself in "ways")
            collectgarbage("collect")
            collectgarbage("stop")
            env.fake = false
            local times = {}
            local function Measure(what, takes)
                Reset()
                stat.frameMax = 0
                local made0 = env.made or 0
                local t0 = Real()
                for _, t in ipairs(takes) do O.Take(t[1], t[2]) end
                local n = Until(function()
                    for _, t in ipairs(takes) do if O.groups[t[1]].state ~= "done" then return false end end
                    return true
                end, 3000, nil, what)
                local s = O.stats.route
                times[#times + 1] = ("%s: %d frames, %d new lines, route %.3f ms work (%d pieces), frame max %.3f ms"):format(what, n, (env.made or 0) - made0,
                    s and s.ms or 0, s and s.n or 0, stat.frameMax)
                assert(stat.frameMax <= 2.25, what .. (": a frame of %.3f ms with the real clock"):format(stat.frameMax))
            end
            local wayPts = {}
            for i = 0, 400 do wayPts[#wayPts + 1] = { 100 + i * 3, (i % 2) * 40 } end
            local function Full(shift)
                local w = Way(wayPts, { pos = 100, seg = 1 })
                w.way.seg = #wayPts -- (all 401 points in the window)
                return { { "head", Head(80, 80, 100, 100) }, { "ways", w }, { "route", Route(1098, shift) } }
            end
            assert(env.qpc, "no fine real clock (QueryPerformanceCounter) in this runner")
            local function Cold() Reset() for _, g in pairs(O.groups) do g.free, g.made = {}, 0 end end -- (no line made before)
            Cold()
            Measure("575 cold", { { "route", Route(575) } })
            Measure("575 warm", { { "route", Route(575, 3) } })
            Cold()
            Measure("1,500 cold", Full(0))
            Measure("1,500 warm", Full(5))
            -- (c) the drawing without the account, as linie1 measured it: placed in one go, cold and warm, the width alone
            local function OneGo(shift)
                Reset()
                O.EnsureView()
                O.Take("route", Route(575, shift))
                local g = O.groups.route
                local t0 = Real()
                O.Work(g, nil)
                return Real() - t0
            end
            Cold()
            local cold = OneGo(0)
            local warm = OneGo(7)
            local g = O.groups.route
            local t0 = Real()
            for _, o in ipairs(g.objs) do o:SetThickness(3) end
            local width = Real() - t0
            Frame()
            env.scale = 1.2
            Frame(function() O.Zoomed() end, "width")
            Until(function() return O.widthJob == nil end, 20)
            times[#times + 1] = ("575 in one go: cold %.3f ms, warm %.3f ms, the width alone %.3f ms; the width in portions %.3f ms in %d frames (largest %.3f ms)"):format(
                cold, warm, width, O.stats.width.ms, O.stats.width.frames, O.stats.width.biggest)
            -- (d) a zoom, a new head and a map change in one frame
            env.scale = 1
            Reset()
            stat.frameMax = 0
            for _, t in ipairs(Full(9)) do O.Take(t[1], t[2]) end
            Frames(3)
            Frame(function()
                env.scale = 1.1
                O.Zoomed()
                O.Take("head", Head(90, 80, 100, 100))
                env.map = 1401
                O.Stale()
            end, "all in one frame")
            env.map = 1400
            O.Stale()
            Until(function() return O.groups.route.state == "done" and O.groups.ways.state == "done" end, 3000)
            times[#times + 1] = ("zoom + head + map change in one frame: frame max %.3f ms"):format(stat.frameMax)
            assert(stat.frameMax <= 2.25, ("zoom + head + map change: a frame of %.3f ms"):format(stat.frameMax))
            -- (e) a zoom that never stops: the head (its tick) and the world map line both go on
            Reset()
            env.maxZoom = 2
            O.Take("route", Route(1098, 11))
            local heads, set0 = 0, O.groups.route.set
            for f = 1, 60 do
                Frame(function()
                    env.scale = 1 + (f % 20) / 20
                    O.Zoomed()
                    if f % 6 == 0 then O.Take("head", Head(80 + f, 80, 100, 100)) heads = heads + 1 end
                end, "zoom on and on " .. f)
            end
            assert(O.groups.route.set > set0 + 100 and Shown("head") == 1, "zoom on and on: the line " .. (O.groups.route.set - set0) .. " pieces on")
            times[#times + 1] = ("a zoom every frame for 60 frames: the route %d pieces on, the head drawn %d times"):format(O.groups.route.set - set0, heads)
            -- (f) the check of Forever's pins (the inventory of 04.12.: 499 HereBeDragons, 68 Questie, 9 quest pins, the
            -- surfaces, the group): a whole pass - the copies and the comparisons - with the real clock; the hook's own work
            Reset()
            W.pinPools = {}
            for t, tpl in pairs(SURFACE_TYPES) do W:AcquirePin(tpl, t) end
            for i = 1, 499 do W:AcquirePin("HereBeDragonsPinsTemplate", "PIN_FRAME_LEVEL_HBD") end
            for i = 1, 68 do W:AcquirePin("QuestieFramePinTemplate", "PIN_FRAME_LEVEL_HBD") end
            for i = 1, 9 do W:AcquirePin("QuestPinTemplate", "PIN_FRAME_LEVEL_QUEST_PIN") end
            W:AcquirePin("GroupMembersPinTemplate", "PIN_FRAME_LEVEL_GROUP_MEMBER")
            O.Take("route", Route(10))
            Until(function() return O.view.ready end, 20)
            local best = math.huge
            for r = 1, 20 do
                O.stats.prioMax = 0
                O.QueueAll()
                Frame(nil, "the whole check " .. r)
                if O.stats.prioMax < best then best = O.stats.prioMax end
            end
            assert(not O.view.dots, "Forever's pins: the dots")
            -- the hook's own cost: AcquirePin and RemovePin of a warm pool, the hooked function against the one before
            -- the hook (the same pins, no frame made), best of 5 rounds of 2,000 each
            assert(W.AcquirePin ~= env.acquire, "test setup: AcquirePin not hooked")
            local N = 2000
            local function Cycle(fn)
                local best = math.huge
                for r = 1, 5 do
                    local t1 = Real()
                    for i = 1, N do W:RemovePin(fn(W, "HereBeDragonsPinsTemplate", "PIN_FRAME_LEVEL_HBD")) end
                    local t = (Real() - t1) / N
                    if t < best then best = t end
                end
                return best
            end
            Cycle(env.acquire)
            local without = Cycle(env.acquire)
            local with = Cycle(W.AcquirePin)
            Frame()
            times[#times + 1] = ("the whole check of 585 pins (copies and comparisons): %.4f ms at best of 20 (priority 0.5 ms); AcquirePin + RemovePin of a warm pool %.2f us with our hook, %.2f us without"):format(
                best, with * 1000, without * 1000)
            env.fake = true
            for _, t in ipairs(times) do note("overlay time: " .. t) end
            H.times = times
        ---------------------------------------------------------------------------------------------------------------
        elseif part == "route" then
            -- V2.5 through Route.lua: route and head on the open world map as the overlay's line, no dot of theirs on
            -- it; the minimap's dots as 0.2.7; the hidden switch off = the dots of 0.2.7 (the same count); dots that wait
            -- in the RR queue never come once the line takes over; the fall back to the dots in the frame of the cause,
            -- every dot of 0.2.7 again; a loop's round with its part ahead carried on without a new drawing. Every
            -- frame: one look per group (Check), RR's driver and our step in it
            local HBD = LibStub("HereBeDragons-2.0")
            local kr = { run = ns.run, pos = rawget(HBD, "GetPlayerWorldPosition"), len = ns.db.routeLineLength, hid = ns.db.routeLineHidden,
                mini = ns.db.routeLineMiniHidden, tick = env.cost.tick, style = ns.db.routeLineStyle, width = ns.db.routeLineWidth }
            -- (the minimap's icons of the route by the library's calls: added in world coordinates, off one or all)
            local P = LibStub("HereBeDragons-Pins-2.0")
            local kp = { add = P.AddMinimapIconWorld, rem = P.RemoveMinimapIcon, all = P.RemoveAllMinimapIcons }
            local miniReg = {}
            P.AddMinimapIconWorld = function(self, ref, icon, ...)
                miniReg[ref] = miniReg[ref] or {}
                miniReg[ref][icon] = true
                return kp.add(self, ref, icon, ...)
            end
            P.RemoveMinimapIcon = function(self, ref, icon, ...) if miniReg[ref] then miniReg[ref][icon] = nil end return kp.rem(self, ref, icon, ...) end
            P.RemoveAllMinimapIcons = function(self, ref, ...) miniReg[ref] = {} return kp.all(self, ref, ...) end
            local ok2, err2 = pcall(function()
                ns.RedrawRouteLine = keep.redraw
                ns.db.routeLineLength, ns.db.routeLineHidden, ns.db.routeLineMiniHidden = "all", nil, nil
                local path = Route(30).points
                local len = 0
                for i = 2, #path do len = len + sqrt((path[i].wx - path[i - 1].wx) ^ 2 + (path[i].wy - path[i - 1].wy) ^ 2) end
                ns.run = { path = path, length = len, instance = 1, targetPoint = path[1] }
                HBD.GetPlayerWorldPosition = function() return path[1].wx + 30, path[1].wy + 40, 1 end
                local function Mini() local n = 0 for _ in pairs(miniReg[REF.route] or {}) do n = n + 1 end return n end
                -- ((0.2.8-linie10) and the minimap's line, drawn in portions now)
                local function Waiting() return RR.qi <= #RR.q or RR.mini ~= nil or RR.wjob ~= nil or (RR.worldOld ~= nil and RR.worldOld[1] ~= nil) end
                -- one frame of the game: RR's driver (the dots that wait), our step; the check; dots of a group drawn as
                -- a line never (want: no dot of route/head while the line takes them)
                local function F(where, noDots)
                    -- ((0.2.8-linie10) the drawer's own OnUpdate: it leaves its work to our step while that runs, as in the game -
                    -- with the minimap's job it would else spend the frame twice)
                    Frame(function() local u = RR.driver and RR.driver:IsShown() and RR.driver.__scripts.OnUpdate if u then u(RR.driver, 1 / 60) end end, where)
                    if noDots then
                        assert(Dots("route") == 0 and Dots("head") == 0, where .. ": dots of the route (" .. Dots("route") .. ") or head (" .. Dots("head") .. ") on the map while the line takes them")
                    end
                end
                local function Ready()
                    local r, h = O.groups.route, O.groups.head
                    -- ((0.2.8-linie9) and the route's signature done: until then its old line stands)
                    return O.view and O.view.ready and not O.view.dots and r.mode == "line" and r.state == "done" and h.mode == "line" and h.state == "done"
                        and not r.sigJob
                end
                local function UntilLine(where)
                    for i = 1, 120 do
                        if Ready() and not Waiting() then return i - 1 end
                        F(where .. " " .. i, true)
                    end
                    error(where .. ": the line not drawn in 120 frames")
                end
                local function UntilDots(where)
                    for i = 1, 120 do
                        if not Waiting() then return i - 1 end
                        F(where .. " " .. i)
                    end
                    error(where .. ": the dots not placed in 120 frames")
                end

                -- 1. the dots of 0.2.7 (no overlay at all): their counts on the world map and the minimap
                ns.RouteOverlay = nil
                keep.redraw()
                UntilDots("0.2.7")
                local ref = { route = Dots("route"), head = Dots("head"), mini = Mini() }
                ns.RouteOverlay = O
                assert(ref.route > 20 and ref.head > 0 and ref.mini > 0, ("test setup: the dots of 0.2.7 %d / %d / %d"):format(ref.route, ref.head, ref.mini))

                -- 2. with the overlay: route and head as a line, not one dot of theirs on the world map; the minimap's as before
                keep.redraw()
                assert(Dots("route") == 0 and Dots("head") == 0, "drawn with the overlay: the dots of 0.2.7 still on the world map")
                local n = UntilLine("the line")
                assert(Shown("route") == 30 and Shown("head") == 1, ("the line: %d pieces of the route, %d of the head (want 30, 1)"):format(Shown("route"), Shown("head")))
                assert(Mini() == ref.mini, "the minimap's dots: " .. Mini() .. ", want " .. ref.mini)
                -- (0.2.8-linie5, Sven's play test of linie4: the long straight connections look strong) as the route's dots
                -- of 0.2.7 (GetDot: alpha 0.9 for every connection, known way or not): every piece of the route at
                -- ns.ROUTE_DOT_ALPHA; pale only the head without a way (from 40 yd) and the way's pale stretches
                for _, o in ipairs(Visible("route")) do
                    assert(o.__rgba[4] == ns.ROUTE_DOT_ALPHA and ns.ROUTE_DOT_ALPHA == 0.9, "a piece of the route not at the alpha of 0.2.7's dots: " .. tostring(o.__rgba[4]))
                end
                note(("overlay route: the line through Route.lua in %d frames (30 + 1 pieces), the minimap's %d dots as 0.2.7"):format(n, ref.mini))

                -- 3. the hidden switch off: the dots of 0.2.7, the same number; on: the line again
                slash("mapdiag line overlay off")
                assert(Shown("route") == 0 and Shown("head") == 0, "overlay off: the line still shown")
                UntilDots("overlay off")
                assert(Dots("route") == ref.route and Dots("head") == ref.head and Mini() == ref.mini,
                    ("overlay off: %d / %d / %d dots, want the 0.2.7 %d / %d / %d"):format(Dots("route"), Dots("head"), Mini(), ref.route, ref.head, ref.mini))
                slash("mapdiag line overlay on")
                assert(Dots("route") == 0 and Dots("head") == 0, "overlay on: the dots still on the world map")
                UntilLine("overlay on")
                assert(Shown("route") == 30 and Shown("head") == 1, "overlay on: not the line")

                -- 3b. (0.2.8-linie9, Sven's play test of linie8: the dot styles drew a line on the world map) Fine dots,
                -- Dots, Big dots: the world map's dots of 0.2.7 (the same number as without the overlay), not one piece of
                -- line; Thin line, Line, Thick line: the line, no dot
                for _, code in ipairs({ "fine", "dots", "big" }) do
                    ns.SetRouteLineStyle(code)
                    -- ((0.2.8-linie10) the overlay's line off first: Route.lua without it does not take it off, and the
                    -- frames for the minimap's line in portions would see it beside the dots)
                    O.ClearAll()
                    ns.RouteOverlay = nil
                    keep.redraw()
                    UntilDots(code .. " without the overlay")
                    local want = { route = Dots("route"), head = Dots("head"), mini = Mini() }
                    ns.RouteOverlay = O
                    keep.redraw()
                    UntilDots(code)
                    assert(Shown("route") == 0 and Shown("head") == 0 and Shown("ways") == 0,
                        ("%s: pieces of line on the world map (route %d, head %d)"):format(code, Shown("route"), Shown("head")))
                    assert(want.route > 0 and Dots("route") == want.route and Dots("head") == want.head and Mini() == want.mini,
                        ("%s: %d / %d / %d dots, want the 0.2.7 %d / %d / %d"):format(code, Dots("route"), Dots("head"), Mini(), want.route, want.head, want.mini))
                end
                for _, code in ipairs({ "thin", "thick", "line" }) do
                    ns.SetRouteLineStyle(code)
                    keep.redraw()
                    UntilLine(code)
                    assert(Shown("route") == 30 and Shown("head") == 1 and Dots("route") == 0 and Dots("head") == 0,
                        ("%s: %d + %d pieces, %d + %d dots (want the line, no dot)"):format(code, Shown("route"), Shown("head"), Dots("route"), Dots("head")))
                end
                note("overlay route: Fine dots, Dots, Big dots as the dots of 0.2.7 on the world map; Thin line, Thick line, Line as the line")

                -- 3c. (0.2.8-linie9, Sven's play test of linie8: "the head line goes over to dots now and then") the
                -- target changes ten times, as Route.lua's plan does it (the path without the target reached, the next one
                -- the target, you near the old one, the line drawn anew): in every frame the head a line, not one dot of
                -- it on the world map (F's check), and its line back within the frame after the change
                local trip = {}
                for i = 1, #path do trip[i] = path[i] end
                for k = 1, 10 do
                    local was = trip[1]
                    table.remove(trip, 1)
                    local now = {}
                    for i = 1, #trip do now[i] = trip[i] end
                    ns.run.path, ns.run.targetPoint = now, now[1]
                    HBD.GetPlayerWorldPosition = function() return was.wx + 3, was.wy + 2, 1 end
                    keep.redraw()
                    assert(Dots("head") == 0, "target " .. k .. ": the head's dots on the world map")
                    F("target " .. k, true)
                    assert(Shown("head") == 1, ("target %d: %d pieces of the head after the frame of the change"):format(k, Shown("head")))
                    UntilLine("target " .. k)
                    assert(Shown("route") == #now - 1, ("target %d: %d pieces of the route, want %d"):format(k, Shown("route"), #now - 1))
                end
                assert((O.stats.headDots or 0) == 0, "the head answered as dots " .. tostring(O.stats.headDots) .. " times")
                note("overlay route: ten changes of the target - the head a line in every frame, back in the frame of the change")
                ns.run.path, ns.run.targetPoint = path, path[1]
                HBD.GetPlayerWorldPosition = function() return path[1].wx + 30, path[1].wy + 40, 1 end
                keep.redraw()
                UntilLine("the path again")

                -- 3d. (0.2.8-linie9, Codex' check of linie8: "the head missing for one frame after a late redraw") the
                -- whole line handed anew by Route.lua's redraw (ns.RedrawRouteLine) on the open map - after our step in
                -- the frame and before it, the same route and target, then with you moved on: at the end of every frame
                -- the head shown (its line, or its dots), never both, never none; with you moved its line at the new place
                -- by the frame after
                local function HeadOne(where)
                    local n, d = Shown("head"), Dots("head")
                    assert((n == 1 and d == 0) or (n == 0 and d > 0), ("%s: the head %d pieces, %d dots (want one of them)"):format(where, n, d))
                end
                local function Work() local u = RR.driver and RR.driver:IsShown() and RR.driver.__scripts.OnUpdate if u then u(RR.driver, 1 / 60) end end
                for _, order in ipairs({ "after", "before" }) do
                    for k = 1, 3 do
                        local where = ("redraw %s the step %d"):format(order, k)
                        if order == "after" then Frame(Work, where, keep.redraw) else Frame(function() Work() keep.redraw() end, where) end
                        HeadOne(where)
                        F(where .. ", the frame after", true)
                        HeadOne(where .. ", the frame after")
                    end
                    local px, py = path[1].wx + 30 + 60, path[1].wy + 40
                    HBD.GetPlayerWorldPosition = function() return px, py, 1 end
                    local where = "redraw " .. order .. " the step, you moved on"
                    if order == "after" then Frame(Work, where, keep.redraw) else Frame(function() Work() keep.redraw() end, where) end
                    HeadOne(where)
                    F(where .. ", the frame after", true)
                    HeadOne(where .. ", the frame after")
                    local o = Visible("head")[1]
                    local d = O.groups.head.data
                    assert(d and d.px == px and d.py == py and o.__start, where .. ": the head not at the new place")
                    HBD.GetPlayerWorldPosition = function() return path[1].wx + 30, path[1].wy + 40, 1 end
                    keep.redraw()
                    UntilLine(where .. ", back")
                end
                note("overlay route: the whole line handed anew after and before our step - the head shown at the end of every frame")

                -- 4. dots that wait in RR's queue (dear calls: a few a frame), then the line: not one of them comes later
                env.cost.tick = 0.05
                slash("mapdiag line overlay off")
                assert(Waiting() and Dots("route") > 0 and Dots("route") < ref.route, "test setup: the dots not in portions (" .. Dots("route") .. ")")
                slash("mapdiag line overlay on")
                -- ((0.2.8-linie10) the world map's queue: the minimap's job may still run)
                assert(RR.qi > #RR.q and Dots("route") == 0, "the line takes over: dots still waiting (" .. tostring(RR.qi <= #RR.q) .. ") or on the map (" .. Dots("route") .. ")")
                UntilLine("after the portions")
                for i = 1, 10 do F("after the portions, more frames " .. i, true) end
                env.cost.tick = kr.tick

                -- 5. the fall back: a symbol pin below the line comes - in the frame of our step the line is off and the
                -- dots of 0.2.7 begin; every one of them in their portions; one look in every frame (Check)
                local s0 = Ser("route")
                local low
                Frame(function() low = W:AcquirePin("SomeAddonPinTemplate", nil, 2005) end, "the pin below the line")
                assert(O.view.dots and Shown("route") == 0 and Shown("head") == 0, "a pin below the line: the line still shown after our step")
                assert(Dots("route") > 0 and Dots("head") == ref.head, "the fall back: the dots of 0.2.7 not begun in the same frame (" .. Dots("route") .. " / " .. Dots("head") .. ")")
                UntilDots("the fall back")
                assert(Dots("route") == ref.route and Mini() == ref.mini, "the fall back: " .. Dots("route") .. " dots, want " .. ref.route)
                assert(Ser("route") > s0, "the fall back: the line's series not ended")
                -- the pin gone, the map shown anew (Route.lua draws at its OnShow): the line, no dot
                W:RemovePin(low)
                Close()
                env.open = true
                keep.redraw()
                UntilLine("shown anew")
                assert(Shown("route") == 30 and Dots("route") == 0, "shown anew: not the line")

                -- 6. a loop's round (the whole round, its part ahead shown): the line of the round, the pieces ahead shown;
                -- the next target - the part ahead carried on, no new drawing
                local loop, idx, points = {}, {}, {}
                for i = 1, 6 do
                    local a = 2 * math.pi * i / 6
                    loop[i], idx["n" .. i] = "n" .. i, i
                    points[i] = { node = "n" .. i, wx = 2000 + 600 * math.cos(a), wy = 1500 + 600 * math.sin(a) }
                end
                local run = { loopMode = true, loop = loop, loopIndex = idx, points = points, instance = 1 }
                run.path = { points[2], points[3], points[4] }
                run.length, run.targetPoint = 1200, points[2]
                ns.run = run
                HBD.GetPlayerWorldPosition = function() return points[2].wx - 100, points[2].wy, 1 end
                keep.redraw()
                UntilLine("the round")
                local g = O.groups.route
                assert(#g.pieces == 6 and Shown("route") == 2, ("the round: %d pieces, %d shown (want 6, 2 ahead)"):format(#g.pieces, Shown("route")))
                s0 = Ser("route")
                run.path = { points[3], points[4] }
                run.targetPoint = points[3]
                HBD.GetPlayerWorldPosition = function() return points[3].wx - 100, points[3].wy, 1 end
                keep.redraw()
                F("the next target", true)
                assert(Ser("route") == s0 and Shown("route") == 1, ("the next target: series %d (was %d), %d shown (want 1)"):format(Ser("route"), s0, Shown("route")))
            end)
            -- (the fake run's line off every map before the run of the tests comes back)
            ns.db.routeLineLength = "off"
            pcall(keep.redraw)
            ns.run, ns.db.routeLineLength, ns.db.routeLineHidden, ns.db.routeLineMiniHidden = kr.run, kr.len, kr.hid, kr.mini
            ns.db.routeLineStyle, ns.db.routeLineWidth = kr.style, kr.width
            rawset(HBD, "GetPlayerWorldPosition", kr.pos)
            P.AddMinimapIconWorld, P.RemoveMinimapIcon, P.RemoveAllMinimapIcons = kp.add, kp.rem, kp.all
            env.cost.tick = kr.tick
            ns.RouteOverlay = O
            if not ok2 then error(err2, 0) end
        ---------------------------------------------------------------------------------------------------------------
        elseif part == "views" then
            -- (0.2.8-linie9, Sven's play test of linie8 in the Badlands, Whole route with 800 pieces: "frame sum max
            -- 13.683 ms (... route 1.696 ... view 11.861 ...)", most likely at a change of the style) the changes of the
            -- view at their real price: the game's work for what is to be seen (see InSight: a piece laid out when it is
            -- in sight and changes, else when it comes into sight - 0.014 ms, the price of Sven's 11.861 ms over 800
            -- pieces; one that did not change 0.001 ms; each taken from the screen by a frame hidden over it 0.0015 ms),
            -- each read of a place of the route 0.00025 ms (its signature: Sven's 1.696 ms of the hand-over with the
            -- 800 pieces taken from the screen). Each case alone, from a line of 800 pieces that stands whole: the style
            -- changed with the map open (Thin line -> Line -> Thick line -> Thin line), the map closed and opened (as it
            -- was; after another style; after a zoom while it was closed), zoomed with the map open, another map and
            -- back, a new pin checked (the line off while it is), a zoom while a new pin is checked. In every frame of
            -- each the account within 2 ms, the hand-over of the route within 0.3 ms, the line whole at the end
            local kc = {}
            for k, v in pairs(env.cost) do kc[k] = v end
            env.cost.line, env.cost.width, env.cost.tick = 0.004, 0.001, 0
            env.cost.layout, env.cost.clean, env.cost.vhide, env.cost.point = 0.014, 0.001, 0.0015, 0.00025
            env.maxZoom, env.minZoom = 2.5, 0.8
            W.pinPools = {}
            local ok2, err2 = pcall(function()
                -- the route as Route.lua hands it: 800 connections, the same points each time (its path), each read of
                -- a place priced
                local raw = Route(800).points
                local pts = {}
                for i, p in ipairs(raw) do
                    pts[i] = setmetatable({}, { __index = function(_, k)
                        if k == "wx" or k == "wy" then Spend(env.cost.point) end
                        return p[k]
                    end })
                end
                local SIZES = { thin = 3, line = 4, thick = 6 }
                local function Data(code)
                    return { points = pts, instance = 1, rgb = RGB, size = SIZES[code], style = code, alpha = 0.9, choice = "all" }
                end
                local res, takes = {}, {}
                local function Whole()
                    local g = O.groups.route
                    return O.view and O.view.ready and not O.view.dots and not O.prioHidden and g.state == "done" and Ret("route") == 0
                        and Shown("route") == 800
                end
                -- one case: its first frame (what happens before our step in it: `first`), then frames until the line is
                -- whole again; the largest account of them and its parts
                local function Case(what, first, limit)
                    O.stats.frameMax, O.stats.frameParts, O.stats.over = 0, nil, 0
                    env.costs.into, env.costs.out = 0, 0
                    env.ownBudget = true
                    local worst, at, n = 0, 0, 0
                    local okC, errC = pcall(function()
                        repeat
                            n = n + 1
                            Frame(n == 1 and first or nil, what .. " " .. n)
                            if n == 1 then
                                local f = O.Fr()
                                takes[#takes + 1] = { what = what, ms = f.route or 0 }
                            end
                            if RR.workSpent > worst then worst, at = RR.workSpent, n end
                        until (n > 1 and Whole()) or n >= (limit or 400)
                    end)
                    env.ownBudget = nil
                    if not okC then error(errC, 0) end
                    assert(Whole(), what .. ": the line not whole after " .. n .. " frames (" .. Shown("route") .. " pieces shown)")
                    local fp = O.stats.frameParts or {}
                    res[#res + 1] = { what = what, worst = worst, at = at, n = n, into = env.costs.into, out = env.costs.out,
                        parts = ("route %.3f, check %.3f, view %.3f, drawing %.3f, widths %.3f, others %.3f"):format(fp.route or 0, fp.check or 0,
                            fp.view or 0, fp.draw or 0, fp.width or 0, fp.other or 0) }
                end
                -- the line of 800 pieces, Thin line, standing whole
                Reset()
                O.Take("route", Data("thin"))
                Until(Whole, 400, nil, "the line of 800")

                -- 1. the style changed with the map open (Options: the minus and plus of Line style; Route.lua hands the
                -- route anew at once)
                for _, code in ipairs({ "line", "thick", "thin" }) do
                    Case("style -> " .. code, function() O.Take("route", Data(code)) end)
                end
                -- 2. the map closed and opened as it was (Route.lua hands the route again at the map's OnShow)
                Close()
                Case("opened as it was", function() env.open = true O.Take("route", Data("thin")) end)
                -- 3. closed, another style, opened
                Close()
                assert(O.Take("route", Data("line")) == "wait", "closed: the route not kept for later")
                Case("another style while closed, opened", function() env.open = true O.Take("route", Data("line")) end)
                -- 4. closed at a zoom, opened at another (the map opens at its own zoom: every piece laid out anew)
                Close()
                env.scale = 1.5
                env.Dirty()
                Case("opened at another zoom", function()
                    env.open = true
                    W:OnCanvasScaleChanged()
                    O.Take("route", Data("line"))
                end)
                -- 5. zoomed with the map open (the game lays out what is in sight; the widths in portions)
                Case("zoomed with the map open", function()
                    env.scale = 1
                    W:OnCanvasScaleChanged()
                end)
                -- 6. another map and back (the map's OnMapChanged)
                Case("another map", function()
                    env.map = 1401
                    env.Dirty()
                    W:OnMapChanged()
                end)
                Case("back to the map", function()
                    env.map = 1400
                    env.Dirty()
                    W:OnMapChanged()
                end)
                -- 7. a new pin (600 symbols of another addon, above the line, in a pool read through EnumerateActive at
                -- 0.0007 ms a pin; the dots' drawer took 1.2 ms of the frame before our step): the line off while they are
                -- checked, on again
                env.cost.copy = 0.0007
                for _, c in ipairs({ { "a new pin checked", "NewAddonPinTemplate" }, { "zoomed while a new pin is checked", "OtherAddonPinTemplate", 1.4 } }) do
                    env.slow[c[2]] = true
                    -- 8. the same with a zoom in its frame (the line off then)
                    Case(c[1], function()
                        RR.workFrame, RR.workSpent, RR.workBegun = env.T, 1.2, true
                        for i = 1, 600 do W:AcquirePin(c[2], "PIN_FRAME_LEVEL_QUEST_PIN") end
                        if c[3] then
                            env.scale = c[3]
                            W:OnCanvasScaleChanged()
                        end
                    end)
                end
                env.scale = 1
                -- the account of every frame, the hand-overs of the route
                local bad, all = {}, {}
                for _, r in ipairs(res) do
                    local s = ("%s: %d frames, max %.3f ms in frame %d (%s; pieces into sight %d, off the screen %d)"):format(r.what, r.n, r.worst, r.at, r.parts, r.into, r.out)
                    all[#all + 1] = s
                    if r.worst > RR.BUDGET + 1e-9 then bad[#bad + 1] = s end
                end
                local slow = {}
                for _, t in ipairs(takes) do
                    if t.ms > 0.3 + 1e-9 then slow[#slow + 1] = ("%s %.3f ms"):format(t.what, t.ms) end
                end
                note("overlay views: " .. table.concat(all, "; "))
                assert(#bad == 0 and #slow == 0, ("%d of %d changes of the view over 2 ms in a frame: %s | the hand-over of the route over 0.3 ms: %s"):format(
                    #bad, #res, table.concat(bad, "; "), #slow > 0 and table.concat(slow, "; ") or "none"))
                -- 9. the status names the view's parts and the route's signature (Sven's next play test)
                Status("view ", "new view ", "applied ", "holder ", "chunks shown ", "zoom ", "route signature ")
            end)
            env.ownBudget = nil
            for k, v in pairs(kc) do env.cost[k] = v end
            env.slow.NewAddonPinTemplate, env.slow.OtherAddonPinTemplate = nil, nil
            W.pinPools = {}
            env.scale, env.map, env.maxZoom, env.minZoom = 1, 1400, 1, 1
            O.ClearAll()
            if not ok2 then error(err2, 0) end
        ---------------------------------------------------------------------------------------------------------------
        elseif part == "redraw" then
            -- (0.2.8-linie10, Codex' M1 of linie9: ns.RedrawRouteLine drew the minimap's line in the call, 5.435 ms in the
            -- model's frame, 1.201 ms of it in the account; the map's hooks call it at its opening and closing) Codex' probe:
            -- a loop preview of 800 places, the first again as the 801st, Whole route, Line, the minimap's line on; the
            -- clock that runs on taken before and after a whole frame - the call, the dots' drawer, our step, in both
            -- orders (the call before our step and after it) - every whole frame within 2 ms, not only the account. The
            -- prices of "views" (a place read 0.00025 ms, a piece laid out 0.014 ms ...), a minimap icon of the library
            -- added 0.005 ms, taken off 0.002 ms (each of a RemoveAll too). Cases: the map opened, closed (its OnShow /
            -- OnHide, every hook of it), the whole line drawn anew (Options: another colour), the minimap's zoom
            -- (MINIMAP_UPDATE_ZOOM), the whole line drawn anew with the map closed. At the end of each: the line whole,
            -- the minimap's dots at the places of 0.2.7's drawing (the same count, the same places), no job waiting; in
            -- every frame of it the minimap's line shown
            local HBD = LibStub("HereBeDragons-2.0")
            local P = LibStub("HereBeDragons-Pins-2.0")
            local kr = { run = ns.run, len = ns.db.routeLineLength, hid = ns.db.routeLineHidden, mini = ns.db.routeLineMiniHidden,
                style = ns.db.routeLineStyle, width = ns.db.routeLineWidth, color = ns.db.routeLineColor,
                pos = rawget(HBD, "GetPlayerWorldPosition") }
            local kp = { add = P.AddMinimapIconWorld, rem = P.RemoveMinimapIcon, all = P.RemoveAllMinimapIcons }
            local kc = {}
            for k, v in pairs(env.cost) do kc[k] = v end
            local MINI_ADD, MINI_OFF = 0.005, 0.002
            local miniReg = {}
            P.AddMinimapIconWorld = function(self, ref, icon, instance, x, y, ...)
                Spend(MINI_ADD)
                miniReg[ref] = miniReg[ref] or {}
                miniReg[ref][icon] = { x, y }
                return kp.add(self, ref, icon, instance, x, y, ...)
            end
            P.RemoveMinimapIcon = function(self, ref, icon, ...)
                if miniReg[ref] and miniReg[ref][icon] then
                    Spend(MINI_OFF)
                    miniReg[ref][icon] = nil
                end
                return kp.rem(self, ref, icon, ...)
            end
            P.RemoveAllMinimapIcons = function(self, ref, ...)
                for _ in pairs(miniReg[ref] or {}) do Spend(MINI_OFF) end
                miniReg[ref] = {}
                return kp.all(self, ref, ...)
            end
            -- ((0.2.9-l1) a world map icon of the library priced the same: the dots of the styles of dots. Taking icons off
            -- goes through every pin of the library on the map once (worldmapProvider:RemovePinByIcon / RemovePinsByRef):
            -- 0.0001 ms a pin registered, for each RemoveWorldMapIcon and once for a RemoveAllWorldMapIcons)
            local kw = { add = P.AddWorldMapIconWorld, rem = P.RemoveWorldMapIcon, all = P.RemoveAllWorldMapIcons }
            local worldReg, ENUM = {}, 0.0001
            local function Enum()
                local n = 0
                for _, set in pairs(worldReg) do for _ in pairs(set) do n = n + 1 end end
                Spend(ENUM * n)
            end
            P.AddWorldMapIconWorld = function(self, ref, icon, ...)
                Spend(MINI_ADD)
                worldReg[ref] = worldReg[ref] or {}
                worldReg[ref][icon] = true
                -- (the library's pin shows its icon when it is acquired on the open map: worldmapProviderPin:OnAcquired)
                local r = kw.add(self, ref, icon, ...)
                if env.open then icon:Show() end
                return r
            end
            P.RemoveWorldMapIcon = function(self, ref, icon, ...)
                if worldReg[ref] and worldReg[ref][icon] then
                    Enum()
                    Spend(MINI_OFF)
                    worldReg[ref][icon] = nil
                end
                return kw.rem(self, ref, icon, ...)
            end
            P.RemoveAllWorldMapIcons = function(self, ref, ...)
                if worldReg[ref] then Enum() end
                for _ in pairs(worldReg[ref] or {}) do Spend(MINI_OFF) end
                worldReg[ref] = {}
                return kw.all(self, ref, ...)
            end
            -- the preview of Route.lua (its local, as /gcr route leaves it): set in the redraw's upvalue
            local function SetPreview(v)
                for i = 1, 200 do
                    local name = debug.getupvalue(keep.redraw, i)
                    if not name then break end
                    if name == "preview" then
                        debug.setupvalue(keep.redraw, i, v)
                        return
                    end
                end
                error("Route.lua's preview not found")
            end
            local function Hook(name)
                local f = W.__scripts and W.__scripts[name]
                assert(f, "the world map's " .. name .. " not hooked")
                f(W)
            end
            local ok2, err2 = pcall(function()
                env.cost.line, env.cost.width, env.cost.tick = 0.004, 0.001, 0
                env.cost.layout, env.cost.clean, env.cost.vhide, env.cost.point = 0.014, 0.001, 0.0015, 0.00025
                W.pinPools = {}
                ns.RedrawRouteLine = keep.redraw
                ns.run = nil
                ns.db.routeLineLength, ns.db.routeLineHidden, ns.db.routeLineMiniHidden = "all", nil, nil
                ns.db.routeLineStyle, ns.db.routeLineWidth = "line", nil
                -- 800 places, the first again at the end; each read of a place priced
                local raw = Route(800).points
                local pts = {}
                for i, p in ipairs(raw) do
                    pts[i] = setmetatable({}, { __index = function(_, k)
                        if k == "wx" or k == "wy" then Spend(env.cost.point) end
                        return p[k]
                    end })
                end
                pts[#pts] = pts[1]
                local px, py = raw[1].wx + 30, raw[1].wy + 40
                SetPreview({ path = pts, length = 0, instance = 1, px = px, py = py })
                -- 0.2.7's minimap dots of this path (Route.lua's DrawLine up to linie9): the places
                -- ((0.2.9-l1) for the style's near: Line 4, Dots 25, Fine dots 10)
                -- ((0.2.9-l1) order: the places of the path drawn, the preview's when not given)
                local want
                local function Want(near, order)
                    want = {}
                    local MY, MD = 600, 400 -- (MINI_YARDS, MINI_DOTS)
                    local function Inside(ax, ay, bx, by, ox, oy, r)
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
                    local path = order
                    if not path then
                        path = {}
                        for i = 1, #raw - 1 do path[i] = raw[i] end
                        path[#path + 1] = raw[1]
                    end
                    local miniLen, cx, cy = 0, path[1].wx, path[1].wy
                    for i = 2, #path do
                        miniLen = miniLen + Inside(cx, cy, path[i].wx, path[i].wy, px, py, MY)
                        cx, cy = path[i].wx, path[i].wy
                    end
                    local spacing = math.max(near, miniLen / MD)
                    local along, nextAt = 0, spacing
                    cx, cy = path[1].wx, path[1].wy
                    for i = 2, #path do
                        local p = path[i]
                        local seg = sqrt((p.wx - cx) ^ 2 + (p.wy - cy) ^ 2)
                        while nextAt < along + seg do
                            local d = nextAt - along
                            local t = seg > 0 and d / seg or 0
                            if d > 6 and seg - d > 6 then
                                local x, y = cx + (p.wx - cx) * t, cy + (p.wy - cy) * t
                                if (x - px) ^ 2 + (y - py) ^ 2 <= MY * MY then want[#want + 1] = { x, y } end
                            end
                            nextAt = nextAt + spacing
                        end
                        along = along + seg
                        cx, cy = p.wx, p.wy
                    end
                end
                local function MiniDots()
                    local n = 0
                    for _ in pairs(miniReg[REF.route] or {}) do n = n + 1 end
                    return n
                end
                local function MiniSame(where)
                    local got = {}
                    for _, xy in pairs(miniReg[REF.route] or {}) do got[#got + 1] = xy end
                    assert(#got == #want, ("%s: %d dots of the line on the minimap (want 0.2.7's %d)"):format(where, #got, #want))
                    local function Less(a, b) if a[1] ~= b[1] then return a[1] < b[1] end return a[2] < b[2] end
                    table.sort(got, Less)
                    local w = {}
                    for i, xy in ipairs(want) do w[i] = xy end
                    table.sort(w, Less)
                    for i = 1, #w do
                        assert(math.abs(got[i][1] - w[i][1]) < 1e-6 and math.abs(got[i][2] - w[i][2]) < 1e-6,
                            ("%s: a dot of the minimap at %.3f, %.3f (want %.3f, %.3f)"):format(where, got[i][1], got[i][2], w[i][1], w[i][2]))
                    end
                end
                local function Quiet()
                    local line
                    if not env.open then
                        line = true
                    elseif ns.db.routeLineStyle == "line" then
                        line = O.view and O.view.ready and not O.view.dots and O.groups.route.state == "done"
                            and not O.groups.route.sigJob and Ret("route") == 0 and Shown("route") == 800
                    else
                        -- ((0.2.9-l1) a style of dots: the world map's dots of 0.2.7, none of the overlay's pieces)
                        line = (RR.plain == true or RR.dots[1] ~= nil) and Shown("route") == 0 and next(worldReg[REF.route] or {}) ~= nil
                    end
                    return line and not RR.mini and RR.qi > #RR.q and not RR.wjob and not (RR.worldOld and RR.worldOld[1])
                end
                -- one frame of the game: what comes before our step (`first` in the case's first frame, then the dots'
                -- drawer by its OnUpdate - it leaves its work to our step while that runs), our step, what comes after it
                -- (`after` in the first frame); the whole frame by the clock
                -- ((0.2.9-l3, Codex' M1 of l2) probe: the dots' drawer's frames that did work, counted here by the clock -
                -- apart from /gcr perf's count: each call of the drawer that took time, its time)
                local probe
                local function Game(first, after, where)
                    local c0 = env.clk
                    Frame(function()
                        if first then first() end
                        local u = RR.driver and RR.driver:IsShown() and RR.driver.__scripts.OnUpdate
                        if u then
                            local d0 = env.clk
                            u(RR.driver, 1 / 60)
                            local ms = env.clk - d0
                            if probe and ms > 0 then
                                probe.n, probe.sum = probe.n + 1, probe.sum + ms
                                if ms > probe.max then probe.max = ms end
                            end
                        end
                    end, where, after)
                    return env.clk - c0
                end
                local res, bad = {}, {}
                local curLabel
                local function Case(what, call, order, closed)
                    what = curLabel .. ": " .. what
                    local worst, at, n, both, first = 0, 0, 0, 0, nil
                    env.ownBudget = true
                    local okC, errC = pcall(function()
                        repeat
                            n = n + 1
                            local ms
                            if n == 1 then
                                ms = Game(order == "before" and call or nil, order == "after" and call or nil, what .. " 1")
                            else
                                ms = Game(nil, nil, what .. " " .. n)
                            end
                            if ms > worst then worst, at = ms, n end
                            assert(not ns.db.routeLineMiniHidden and MiniDots() > 0, what .. " " .. n .. ": no dot of the line on the minimap")
                            -- ((0.2.9-l1) a style of dots on the open map: its dots in every frame - the map just opened,
                            -- from the frame they first come in (counted, at most 3); the old ones out of sight once the new
                            -- ones stand - counted, at most 5 frames with both, as on the minimap)
                            if env.open and curLabel ~= "line" then
                                local any = false
                                for icon in pairs(worldReg[REF.route] or {}) do
                                    if icon:IsShown() then any = true break end
                                end
                                if any and not first then first = n end
                                assert(any or (not first and what:find("the map opened", 1, true) and n <= 3),
                                    what .. " " .. n .. ": no dot of the line on the world map")
                                local old = RR.worldOld
                                if old and old[1] and not RR.wjob and RR.qi > #RR.q then
                                    for _, dot in ipairs(old) do
                                        if dot:IsShown() then both = both + 1 break end
                                    end
                                end
                            end
                        until Quiet() or n >= 300
                    end)
                    env.ownBudget = nil
                    if not okC then error(errC, 0) end
                    assert(Quiet(), what .. ": not done after " .. n .. " frames")
                    assert(both <= 5, ("%s: %d frames with the old dots and the new ones on the world map"):format(what, both))
                    MiniSame(what)
                    local s = ("%s (%s our step): %d frames, the whole frame at most %.3f ms (frame %d), %d with old and new dots%s"):format(what, order, n, worst, at, both,
                        first and first > 1 and (", the world map's dots from frame " .. first) or "")
                    res[#res + 1] = s
                    if worst > RR.BUDGET + 1e-9 then bad[#bad + 1] = s end
                end
                -- ((0.2.9-l1, the rest of Codex' M1 of linie9) the styles of dots too: on the open world map their dots of
                -- 0.2.7 - the length and the places of the whole path were reckoned in the call)
                -- ((0.2.9-l1) and a loop run's whole round with Dots (Route.lua's RouteRound.Draw): its 799 places, the round
                -- from the target onwards as the path, you beside its first place)
                for _, mode in ipairs({ "line", "dots", "fine", "round" }) do
                local style = mode == "round" and "dots" or mode
                curLabel = mode
                ns.db.routeLineStyle = style
                if mode == "round" then
                    local m = #raw - 1
                    local loop, idx, rp, rpath, order = {}, {}, {}, {}, {}
                    for i = 1, m do
                        raw[i].node = raw[i].node or ("r" .. i)
                        loop[i], idx[raw[i].node], rp[i] = raw[i].node, i, pts[i]
                    end
                    for i = 2, m do rpath[#rpath + 1], order[#order + 1] = pts[i], raw[i] end
                    rpath[#rpath + 1], order[#order + 1] = pts[1], raw[1]
                    SetPreview(nil)
                    ns.run = { loopMode = true, loop = loop, loopIndex = idx, points = rp, instance = 1, path = rpath, length = 0,
                        targetPoint = rpath[1] }
                    HBD.GetPlayerWorldPosition = function() return px, py, 1 end
                    Want(25, order)
                else
                    Want(({ line = 4, dots = 25, fine = 10 })[style])
                end
                -- the preview drawn, standing whole
                Reset()
                keep.redraw()
                Until(Quiet, 300, function() local u = RR.driver and RR.driver:IsShown() and RR.driver.__scripts.OnUpdate if u then u(RR.driver, 1 / 60) end end, "the preview " .. mode)
                MiniSame("the preview drawn " .. mode)
                for _, order in ipairs({ "before", "after" }) do
                    -- the map closed (every OnHide hook), opened (every OnShow hook)
                    Case("the map closed", function() env.open = false Hook("OnHide") end, order)
                    Case("the map opened", function() env.open = true Hook("OnShow") end, order)
                    -- the whole line drawn anew with the map open (Options: another colour)
                    Case("all of the line drawn anew", function() keep.redraw() end, order)
                    -- the minimap's zoom
                    Case("the minimap's zoom", function() fire("MINIMAP_UPDATE_ZOOM") end, order)
                    -- the whole line drawn anew with the map closed (no step: the dots' drawer's frame)
                    env.open = false
                    Hook("OnHide")
                    Until(Quiet, 300, function() local u = RR.driver and RR.driver:IsShown() and RR.driver.__scripts.OnUpdate if u then u(RR.driver, 1 / 60) end end, "closed " .. order) -- ((0.2.9-l1) the old dots go by the drawer)
                    Case("all of the line drawn anew, the map closed", function() keep.redraw() end, order)
                    -- ((0.2.9-l3, Codex' M1 of l2) the same with /gcr perf on: the line's dots of later frames - with the
                    -- map closed the minimap's alone - are counted by frames, one a frame, as the drawer's frames that did
                    -- work; the longest is the dearest of them, not their sum)
                    probe = { n = 0, sum = 0, max = 0 }
                    ns.RoutePlanPerf(true)
                    local okP, errP = pcall(Case, "all of the line drawn anew, the map closed, /gcr perf on", function() keep.redraw() end, order)
                    local perf = ns.RoutePlanPerf()
                    local got = probe
                    probe = nil
                    if not okP then error(errP, 0) end
                    local fN, fMs, fMax = perf:match("line dots in later frames: (%d+) frames ([%d.]+) ms %(longest ([%d.]+)%)")
                    assert(fN, "/gcr perf: no line dots of later frames: " .. perf)
                    local s = ("%s %s, /gcr perf on: the drawer's frames with work %d, %.2f ms, the dearest %.3f ms; /gcr perf: %s frames %s ms (longest %s)"):format(
                        curLabel, order, got.n, got.sum, got.max, fN, fMs, fMax)
                    res[#res + 1] = s
                    assert(got.n >= 2, s .. " - want a line drawn over several frames")
                    assert(tonumber(fN) == got.n and fMs == ("%.2f"):format(got.sum) and fMax == ("%.2f"):format(got.max), s)
                    env.open = true
                    Hook("OnShow")
                    Until(Quiet, 300, function() local u = RR.driver and RR.driver:IsShown() and RR.driver.__scripts.OnUpdate if u then u(RR.driver, 1 / 60) end end, "open " .. order)
                end
                end
                note("overlay redraw: " .. table.concat(res, "; "))
                assert(#bad == 0, ("%d of %d cases over 2 ms in a whole frame: %s"):format(#bad, #res, table.concat(bad, "; ")))
            end)
            env.ownBudget = nil
            -- (the preview's line off every map before the run of the tests comes back)
            ns.db.routeLineLength = "off"
            pcall(keep.redraw)
            pcall(SetPreview, nil)
            for k, v in pairs(kc) do env.cost[k] = v end
            P.AddMinimapIconWorld, P.RemoveMinimapIcon, P.RemoveAllMinimapIcons = kp.add, kp.rem, kp.all
            P.AddWorldMapIconWorld, P.RemoveWorldMapIcon, P.RemoveAllWorldMapIcons = kw.add, kw.rem, kw.all
            rawset(HBD, "GetPlayerWorldPosition", kr.pos)
            ns.run, ns.db.routeLineLength, ns.db.routeLineHidden, ns.db.routeLineMiniHidden = kr.run, kr.len, kr.hid, kr.mini
            ns.db.routeLineStyle, ns.db.routeLineWidth, ns.db.routeLineColor = kr.style, kr.width, kr.color
            env.open = true
            W.pinPools = {}
            O.ClearAll()
            if not ok2 then error(err2, 0) end
        ---------------------------------------------------------------------------------------------------------------
        elseif part == "status" then
            -- /gcr mapdiag line status: the overlay's level, view, pins, groups, times; the hidden switch
            W.pinPools = {}
            W:AcquirePin("HereBeDragonsPinsTemplate", "PIN_FRAME_LEVEL_HBD")
            W:AcquirePin("MapExplorationPinTemplate", "PIN_FRAME_LEVEL_MAP_EXPLORATION")
            O.Take("route", Route(5))
            Frames(2)
            env.maxZoom, env.minZoom = 2.5, 0.8
            local out = Said(function() slash("mapdiag line status") end, "overlay line: on", "level 2010", "view: map 1400", "min 0.8", "max 2.5",
                "HereBeDragonsPinsTemplate 1", "MapExplorationPinTemplate 1", "a surface", "group route: line, done", "times:")
            slash("mapdiag line overlay off")
            assert(ns.db.routeOverlayOff == true, "line overlay off: not saved")
            assert(O.Take("route", Route(5)) == "dots" and Shown("route") == 0, "overlay off: not the dots")
            Said(function() slash("mapdiag line status") end, "OFF")
            slash("mapdiag line overlay on")
            assert(ns.db.routeOverlayOff == nil, "line overlay on: not cleared")
            -- (0.2.8-linie5, Sven's play test of linie4: "group head: -, empty" while he saw the head) a way along your
            -- paths takes the head's place (Route.lua's ClearStraight): the status says so
            O.Take("route", Route(5))
            O.Take("head", Head(200, 200, 600, 300))
            Frames(2)
            O.Clear("head")
            O.Take("ways", Way({ { 0, 0 }, { 100, 0 } }, { pos = 0, seg = 1 }))
            Frames(2)
            Status("group head: -, empty", "the way along your paths is the head now (group ways)")
            O.Clear("ways")
            Status("group head: -, empty", "no head now")
            -- ((0.2.8-linie9) the views on the dots by cause, the head and the way handed as dots outside them)
            Status("dots: views on the dots since the login", "the head handed as dots 0 times")
        ---------------------------------------------------------------------------------------------------------------
        elseif part == "widths" then
            -- (0.2.8-linie6, Nachtrag 2 point 3) the line's strengths of Route.lua's LINE_STYLES - Thin 3, Line 4, Thick
            -- 6 px on the map (d.size): every piece has its size / the zoom, also after the zoom glided and the widths
            -- were set anew in portions (WidthWork); the account of 2 ms in every frame (Check, the test's clock: a
            -- piece 0.012 ms, a width 0.004 ms), when drawn, while zooming and when the strength changes (another look:
            -- drawn anew); the thinning within a pixel at every strength (Check) and the same pieces at every strength
            -- (its tolerance is the pixel, not the width)
            local sizes = {}
            for _, st in ipairs(ns.ROUTE_LINE_STYLES) do sizes[st.code] = st.map end
            assert(sizes.thin == 3 and sizes.line == 4 and sizes.thick == 6, ("the strengths: thin %s, line %s, thick %s"):format(
                tostring(sizes.thin), tostring(sizes.line), tostring(sizes.thick)))
            env.cost.line, env.cost.width = 0.012, 0.004
            local wayPts = {}
            for i = 0, 300 do wayPts[#wayPts + 1] = { 100 + i * 2, math.sin(i / 9) * 30 } end
            local function Data(size)
                local r, h, w = Route(575), Head(80, 80, 100, 100), Way(wayPts, { pos = 0, seg = 1 })
                w.way.seg = #wayPts -- (all points in the window)
                r.size, h.size, w.size = size, size, size
                return { { "head", h }, { "ways", w }, { "route", r } }
            end
            local function Done(takes)
                for _, t in ipairs(takes) do if O.groups[t[1]].state ~= "done" then return false end end
                return true
            end
            local function Widths(size, where)
                local want, n = size / env.scale, 0
                for _, name in ipairs(O.ORDER) do
                    for _, o in ipairs(Visible(name)) do
                        n = n + 1
                        assert(Near(o.__thick, want, 1e-9), ("%s: a piece of %s %.4f wide, want %.4f"):format(where, name, o.__thick, want))
                    end
                end
                assert(n > 0, where .. ": no piece shown")
                return n
            end
            local pieces, said = {}, {}
            for _, code in ipairs({ "thin", "line", "thick" }) do
                local size = sizes[code]
                Reset()
                env.scale, env.maxZoom = 1, 2
                stat.frameMax, stat.worstPx = 0, 0
                local takes = Data(size)
                for _, t in ipairs(takes) do O.Take(t[1], t[2]) end
                local n = Until(function() return Done(takes) end, 600, nil, code .. " drawn")
                local shown = Widths(size, code .. " drawn")
                pieces[code] = ("%d/%d/%d"):format(#O.groups.head.pieces, #O.groups.ways.pieces, #O.groups.route.pieces)
                -- the zoom glides 1 -> 2 (a zoom every frame: the widths' job begins anew each time), then stays
                for s = 1.02, 2.0001, 0.02 do
                    env.scale = s
                    Frame(function() O.Zoomed() end, ("%s glide %.2f"):format(code, s))
                end
                Until(function() return O.widthJob == nil end, 120, nil, code .. " widths")
                Widths(size, code .. " zoomed to 2")
                assert((O.stats.zoomRedraw or 0) == 0, code .. ": zoom within the largest drawn anew")
                said[#said + 1] = ("%s %d px: %d frames, %d pieces shown, frame max %.3f ms, worst %.3f px, widths %d frames"):format(
                    code, size, n, shown, stat.frameMax, stat.worstPx, O.stats.width and O.stats.width.frames or 0)
                assert(stat.frameMax <= 2 + 1e-9 and stat.worstPx <= 1 + 1e-6, code .. ": over the account or the pixel")
            end
            assert(pieces.thin == pieces.line and pieces.line == pieces.thick, ("the pieces (head/ways/route) by strength: thin %s, line %s, thick %s"):format(
                pieces.thin, pieces.line, pieces.thick))
            -- the strength changed while the map is open and zoomed (Options): every group drawn anew at the new width,
            -- in the account
            stat.frameMax = 0
            local s0 = { Ser("head"), Ser("ways"), Ser("route") }
            local takes = Data(sizes.thick)
            for _, t in ipairs(takes) do O.Take(t[1], t[2]) end
            Until(function() return Done(takes) end, 600, nil, "thick -> thick again")
            assert(Ser("route") == s0[3], "the same strength handed again: the route drawn anew")
            takes = Data(sizes.thin)
            for _, t in ipairs(takes) do O.Take(t[1], t[2]) end
            Until(function() return Done(takes) end, 600, nil, "thick -> thin")
            assert(Ser("head") ~= s0[1] and Ser("ways") ~= s0[2] and Ser("route") ~= s0[3], "another strength: not drawn anew")
            Widths(sizes.thin, "thick -> thin at the zoom 2")
            assert(stat.frameMax <= 2 + 1e-9, ("thick -> thin: a frame of %.3f ms"):format(stat.frameMax))
            note("overlay widths: " .. table.concat(said, "; ") .. (", pieces %s each; thick -> thin at zoom 2 frame max %.3f ms"):format(pieces.line, stat.frameMax))
            env.cost.line, env.cost.width = 0, 0
        ---------------------------------------------------------------------------------------------------------------
        elseif part == "taint" then
            -- (0.2.8-linie6, Sven's play test of linie4: ADDON_ACTION_BLOCKED, 'Gathercraft' called the protected
            -- Button:SetPassThroughButtons() - ToggleWorldMap -> RefreshAllDataProviders -> QuestDataProvider:AddQuest ->
            -- AcquirePin -> CheckMouseButtonPassthrough) Nothing of the map tainted by us: the map, its canvas, its scroll
            -- container, the manager of pin levels and each definition, the pools and their pins watched
            -- (tools/taint_trace.lua) through a whole evening of the line - the login, a view, the three groups, a new
            -- quest pin (Blizzard's AcquirePin, our hook after it), the zoom, a change of the map and back, the levels
            -- applied again, the status, the hidden switch off and on, the probe's layer (way A and B), the map closed.
            -- No write of ours, and none of Blizzard's code while ours is on the stack (a method of the manager we call).
            local TT = assert(loadfile(H.root .. "/tools/taint_trace.lua"))()
            env.man = Manager(FOREVER)
            W.pinPools = {}
            for t, tpl in pairs(SURFACE_TYPES) do W:AcquirePin(tpl, t) end
            for i = 1, 6 do W:AcquirePin("HereBeDragonsPinsTemplate", "PIN_FRAME_LEVEL_HBD") end
            for i = 1, 3 do W:AcquirePin("QuestPinTemplate", "PIN_FRAME_LEVEL_QUEST_PIN").__mouse = true end
            local before, nDefs = {}, 0
            for t, d in pairs(env.man.definitions) do before[t] = d.startLevel nDefs = nDefs + 1 end
            TT.Start(H.root)
            local okT, errT = pcall(function()
                TT.Watch(env.man, "manager")
                TT.WatchNew(env.man.definitions, "manager.definitions")
                for t, d in pairs(env.man.definitions) do TT.Watch(d, "definitions." .. t) end
                TT.Watch(W, "WorldMapFrame")
                TT.Watch(canvas, "canvas")
                TT.Watch(W.ScrollContainer, "ScrollContainer")
                TT.WatchNew(W.pinPools, "pinPools")
                for tpl, pool in pairs(W.pinPools) do
                    TT.Watch(pool, "pool " .. tpl)
                    for pin in pairs(pool.act) do TT.Watch(pin, "pin " .. tpl) end
                end
                fire("PLAYER_LOGIN")
                ns.MapLineLevel(W)
                O.Take("route", Route(40))
                O.Take("head", Head(200, 200, 600, 300))
                Frames(4, nil, "taint: the line")
                O.Clear("head")
                O.Take("ways", Way({ { 0, 0 }, { 100, 0 }, { 200, 50 } }, { pos = 0, seg = 1 }))
                Frames(4, nil, "taint: the way")
                -- Blizzard's QuestDataProvider: a new quest pin (our hook on AcquirePin runs after it)
                local q = W:AcquirePin("QuestPinTemplate", "PIN_FRAME_LEVEL_QUEST_PIN")
                TT.Watch(q, "pin QuestPinTemplate (new)")
                Frames(3, nil, "taint: a new quest pin")
                env.scale = 1.5
                W:OnCanvasScaleChanged()
                Frames(3, nil, "taint: zoomed")
                env.map = 1401
                W:OnMapChanged()
                Frames(3, nil, "taint: another map")
                env.map = 1400
                W:OnMapChanged()
                Frames(3, nil, "taint: back")
                W:ReapplyPinFrameLevels()
                Frames(3, nil, "taint: levels applied again")
                slash("mapdiag line status")
                slash("mapdiag line overlay off")
                Frames(2, nil, "taint: off")
                slash("mapdiag line overlay on")
                O.EnsureView()
                Frames(3, nil, "taint: on")
                slash("mapdiag line layer")
                slash("mapdiag line layer b")
                slash("mapdiag line off")
                Close()
            end)
            local list = TT.Stop()
            env.scale = 1
            if not okT then error(errT, 0) end
            assert(#list == 0, ("%d tainted writes into the map: %s"):format(#list, TT.Say(list)))
            local n = 0
            for t, d in pairs(env.man.definitions) do
                n = n + 1
                assert(before[t] == d.startLevel, ("the definition %s moved: %s -> %s"):format(t, tostring(before[t]), tostring(d.startLevel)))
            end
            assert(n == nDefs and not env.man.definitions[O.TYPE] and env.man.inserts == 0, "a type registered with the map's manager")
            note(("overlay taint: the map, canvas, scroll container, manager (%d definitions), %d pools and their pins watched - no write of ours"):format(nDefs, (function() local c = 0 for _ in pairs(W.pinPools) do c = c + 1 end return c end)()))
        end
    end)
    if part == "time" then collectgarbage("restart") end
    Reset()
    _G.GC_OV_T_LAST = env.T
    Restore()
    if part == "time" then jit.on() end
    if not ok then error(err, 0) end
end
