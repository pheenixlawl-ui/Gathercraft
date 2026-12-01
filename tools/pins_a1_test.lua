-- (0.2.6 A1) The world map pins of one map only, the spot of the kinds sharing a place, the shared OnLeave: the
-- tests of the concept "Speicher 0.2.6" (Fassung 2 A1 §7, Nachtrag 2.1 §1-§5; Codex rounds 1-3, 29.11.2026).
-- Called by tools/smoke_test.lua, one step per part: assert(loadfile(ROOT .. "/tools/pins_a1_test.lua"))()(part, H).
--
-- The rule (Pins.lua): with the world map open on a zone or below, exactly the node pins of that map and of the maps
-- whose parent chain in HereBeDragons' own map table leads to it are registered (with the grey reports of them); on a
-- continent, the world, no map: none; the map closed: none (0.2.6-karte1: the closing takes all of ours off in one
-- call); before the first opening after the login: none. The minimap as before: the zone you are in. A dirty map (an import done, a grey report, a change while
-- closed, a build broken off) is finished in portions of at most 2 ms of A1 work a frame.
--
-- The world of these tests: maps 9100 (a zone) with 9101 (a micro map below it) and 9102 (a floor: known to
-- HereBeDragons by the map group only), 9200 and 9300 (two more zones), 9400 (a zone with only grey reports below it:
-- 9401) - none with known spawn points; all on the mock's continent "Other" (0), like zone 9500 where you stand (a map
-- of these steps only: the continent of a map is kept once worked out, and other steps change the mock's map info).
local A, A2, B, C, D = 9100, 9101, 9102, 9200, 9300
local E, E1 = 9400, 9401
local HERE = 9500
local CONTINENT = 1414 -- (Kalimdor in the mock: a continent map)
local REF, TREF = "Gathercraft", "GathercraftTarget"

return function(part, H)
    local ns, fire, advance, player, profs = H.ns, H.fire, H.advance, H.player, H.profs
    local HBDcore = LibStub("HereBeDragons-2.0")
    local P = LibStub("HereBeDragons-Pins-2.0")
    local maps = { A, A2, B, C, D, E, E1, HERE }
    local keep = { nodes = {}, pending = {}, map = player.map, x = player.x, y = player.y, getMap = rawget(WorldMapFrame, "GetMapID"),
        shown = WorldMapFrame:IsShown(), mapData = rawget(HBDcore, "mapData"), info = C_Map.GetMapInfo, clock = ns.PinsClock,
        add = P.AddWorldMapIconMap, rem = P.RemoveWorldMapIcon, all = P.RemoveAllWorldMapIcons, world = ns.db.worldPinsHidden,
        mini = ns.db.miniPinsHidden, ore = { profs[2][2], profs[2][3] }, glow = ns.PlanGlowFor, chests = ns.db.chestsHidden, print = ns.Print }
    for _, m in ipairs(maps) do
        keep.nodes[m] = ns.db.nodes[m]
        keep.pending[m] = ns.db.sync.pending[m]
    end

    -- HereBeDragons' own map table: 9101 below 9100 (also the game's children list), 9102 below 9100 by the map group
    -- only (as HereBeDragons finds floors); the map types from the game's map info
    HBDcore.mapData = {
        [A] = { parent = 0, mapType = 3 }, [A2] = { parent = A, mapType = 5 }, [B] = { parent = A, mapType = 4 },
        [C] = { parent = 0, mapType = 3 }, [D] = { parent = 0, mapType = 3 }, [E] = { parent = 0, mapType = 3 },
        [E1] = { parent = E, mapType = 5 }, [CONTINENT] = { parent = 947, mapType = 2 }, [947] = { parent = 0, mapType = 1 },
    }
    if ns.PinsMapIndexReset then ns.PinsMapIndexReset() end
    C_Map.GetMapInfo = function(id)
        if id == A2 or id == E1 then return { mapID = id, name = "Micro" .. id, mapType = 5, parentMapID = id == A2 and A or E } end
        if id == B then return { mapID = id, name = "Floor" .. id, mapType = 4, parentMapID = 0 } end
        return keep.info(id)
    end
    -- the clock of the A1 work: it goes on only by what HereBeDragons is given to do (a pin registered 1/16 ms)
    local fake = 0
    local cost = { add = 0, all = 0 }
    ns.PinsClock = function() return fake end
    P.AddWorldMapIconMap = function(self, ref, ...) if ref == REF then fake = fake + cost.add end return keep.add(self, ref, ...) end
    P.RemoveAllWorldMapIcons = function(self, ref, ...) if ref == REF then fake = fake + cost.all end return keep.all(self, ref, ...) end

    local function N(id, name, kind, x, y, src) return { id = id, name = name, type = kind, x = x, y = y, count = 1, last = 1, source = src } end
    local function Reg() return HBD_WORLD.reg[REF] or {} end
    local function Count(m)
        local n = 0
        for icon in pairs(Reg()) do if m == nil or icon.mapID == m then n = n + 1 end end
        return n
    end
    local function Adds() return HBD_WORLD.adds[REF] or 0 end
    local function Kinds(pin)
        if not pin then return nil end
        if pin.spot then return pin.spot.others end
        return pin.others or (pin.othersOf and pin.othersOf.others)
    end
    -- the world map opened on m, as the game does it (shown - the hook sees it - or another map while open)
    local function Show(m)
        WorldMapFrame.GetMapID = function() return m end
        if WorldMapFrame:IsShown() and ns.PinsWorldState and ns.PinsWorldState().opened then
            WorldMapFrame:OnMapChanged()
        else
            if WorldMapFrame:IsShown() then WorldMapFrame:Hide() end
            WorldMapFrame:Show()
        end
    end
    local function Close() if WorldMapFrame:IsShown() then WorldMapFrame:Hide() end end
    local function State() return ns.PinsWorldState and ns.PinsWorldState() or {} end
    -- frames until the world map has no work left (each advance runs the frames at least once)
    local function Done()
        -- (up to 0.2.5 there is no such state: every pin is built at once - the part's own checks decide)
        if not ns.PinsWorldState then advance(2) return end
        for _ = 1, 400 do
            if State().complete then return end
            advance(0.5)
        end
        error("the world map's pins never got complete: " .. tostring(State().dirty) .. " maps dirty")
    end
    -- (0.2.6-karte2, Codex' check of karte1, M1) the frame after the opening: the opening's first portion comes in it
    -- (a timer of one frame, so that the clock goes on and the frames' OnUpdate runs)
    local function NextFrame()
        C_Timer.After(0.001, function() end)
        advance(0.001)
    end
    local function Stand(m, x, y)
        player.map, player.x, player.y = m, x or 0.5, y or 0.5
        fire("ZONE_CHANGED_NEW_AREA") advance(1)
    end
    local function Rebuild() ns.NotifyNodesChanged() advance(1) end
    -- (R3) HereBeDragons and the world map's canvas as in the game (HereBeDragons-Pins-2.0.lua, Blizzard's MapCanvas): a
    -- registered pin of the map shown is acquired - its icon parented to a pin of the library and shown (the library
    -- does it also while the map is hidden); taken off: hidden, parented back. The map hidden: every icon seen loses its
    -- sight (OnHide, its own shown flag stays); shown: they are seen again (OnShow), and the library's refresh lets go of
    -- all and acquires them again - before our work of the opening ("before"), after it ("after") or not ("none").
    function H.Canvas(order)
        local c = { reg = {}, acq = {}, map = nil, open = false, calls = { add = 0, rem = 0, all = 0 } }
        local add, rem, all, getMap = P.AddWorldMapIconMap, P.RemoveWorldMapIcon, P.RemoveAllWorldMapIcons, rawget(WorldMapFrame, "GetMapID")
        local function Show(icon)
            if icon.__shown then return end
            if c.open then icon:Show() else rawset(icon, "__shown", true) end
        end
        local function Hide(icon)
            if not icon.__shown then return end
            if c.open then icon:Hide() else rawset(icon, "__shown", false) end
        end
        local function Acquire(icon)
            local pin = { icon = icon }
            c.acq[icon] = pin
            icon:SetParent(pin)
            Show(icon)
        end
        local function Release(icon)
            local pin = c.acq[icon]
            if not pin then return end
            c.acq[icon], pin.icon = nil, nil
            Hide(icon)
            icon:SetParent(UIParent)
        end
        local function Handle(icon) if c.map and c.reg[icon] == c.map then Acquire(icon) end end
        local function Refresh()
            for icon in pairs(c.acq) do Release(icon) end
            for icon in pairs(c.reg) do
                -- (0.2.6-karte2, Codex' check of karte1 M1: the library's work for a pin it acquires in its refresh)
                if c.acquireCost and c.map and c.reg[icon] == c.map then c.acquireCost(icon) end
                Handle(icon)
            end
        end
        -- (0.2.6-karte2) the refresh of an opening: the provider's (timed by /gcr perf's hook) when the test gives one
        local function DoRefresh() if c.viaProvider then c.viaProvider:RefreshAllData(true) else Refresh() end end
        P.AddWorldMapIconMap = function(self, ref, icon, m, ...)
            local r = add(self, ref, icon, m, ...)
            if ref == REF and r ~= false then
                c.calls.add = c.calls.add + 1
                c.reg[icon] = m
                Handle(icon)
            end
            return r
        end
        P.RemoveWorldMapIcon = function(self, ref, icon, ...)
            if ref == REF and c.reg[icon] then
                c.calls.rem = c.calls.rem + 1
                c.reg[icon] = nil
                Release(icon)
            end
            return rem(self, ref, icon, ...)
        end
        P.RemoveAllWorldMapIcons = function(self, ref, ...)
            if ref == REF then
                c.calls.all = c.calls.all + 1
                for icon in pairs(c.reg) do Release(icon) end
                c.reg = {}
            end
            return all(self, ref, ...)
        end
        c.Refresh = Refresh -- (0.2.6-karte1: the library's refresh on its own events, the map open)
        -- (0.2.6-m1c) a pin's look in sight: its face (m1c), or (0.2.6-karte2) its kind's holder and its icon shown
        function c.LookSeen(icon)
            local face, holder = rawget(icon, "face"), rawget(icon, "lookHolder")
            if face then return face:IsVisible() end
            if holder then return holder:IsVisible() and rawget(icon.icon, "__shown") ~= false end
            return true
        end
        function c.Close()
            if not WorldMapFrame:IsShown() then return end
            c.open = false
            for icon in pairs(c.acq) do
                if icon.__shown and icon.__scripts.OnHide then icon.__scripts.OnHide(icon) end -- (out of sight, still "shown")
            end
            WorldMapFrame:Hide()
        end
        function c.Open(m)
            c.map = m
            WorldMapFrame.GetMapID = function() return m end
            c.open = true
            for icon in pairs(c.acq) do
                if icon.__shown and icon.__scripts.OnShow then icon.__scripts.OnShow(icon) end -- (in sight again)
            end
            if order == "before" then DoRefresh() end
            if WorldMapFrame:IsShown() then
                if WorldMapFrame.OnMapChanged then WorldMapFrame:OnMapChanged() end
            else
                WorldMapFrame:Show()
            end
            if order == "after" then DoRefresh() end
        end
        -- (0.2.6-m1c, R4-M1) seen: acquired, shown, the map open - and its look in sight (a world map pin's textures are
        -- in a frame of its own under its kind's holder: Pins.lua's face)
        function c.Seen(n)
            for icon, pin in pairs(c.acq) do
                if icon.node == n and pin.icon == icon and icon.__shown and c.open and c.LookSeen(icon) then return true end
            end
            return false
        end
        function c.Count(list)
            local k = 0
            for _, n in ipairs(list) do if c.Seen(n) then k = k + 1 end end
            return k
        end
        function c.Restore()
            P.AddWorldMapIconMap, P.RemoveWorldMapIcon, P.RemoveAllWorldMapIcons = add, rem, all
            WorldMapFrame.GetMapID = getMap
        end
        return c
    end

    local ok, err = pcall(function()
        for _, m in ipairs(maps) do
            ns.db.nodes[m] = nil
            ns.db.sync.pending[m] = nil
        end
        ns.db.worldPinsHidden, ns.db.miniPinsHidden = nil, nil
        Close()
        Stand(HERE)
        Rebuild()

        if part == "login" then
            -- §2 Nr. 5: after the login, before the world map is opened: no node pin on it; the minimap as before
            ns.db.nodes[HERE] = { N("o1618", "Peacebloom", "herb", 0.50, 0.50), N("o1731", "Copper Vein", "ore", 0.51, 0.50) }
            ns.db.nodes[A] = { N("o1617", "Silverleaf", "herb", 0.40, 0.40) }
            WorldMapFrame:Show() -- (shown, but no opening since the login: the mock's map starts shown)
            fire("PLAYER_LOGIN") advance(15)
            assert(Count() == 0, ("after the login, before the world map was opened: %d of our pins on it"):format(Count()))
            assert(ns.WorldPinCount() == 0, "the world map pin count is not 0 before the first opening")
            local mini = 0
            for icon in pairs(HBD_MINI.reg[REF] or {}) do if icon.mapID == HERE then mini = mini + 1 end end
            assert(mini == 2, ("the minimap of the zone you are in has %d pins, want 2"):format(mini))
            -- opened early, while the login still waits: the pins are right once it is done
            fire("PLAYER_LOGIN")
            Show(A) advance(0.2)
            assert(Count() == 0, "opened while the login waits: pins before the login's build")
            advance(15) Done()
            assert(Count(A) == 1 and Count() == 1, ("opened during the login: %d pins of A, %d in all, want 1/1"):format(Count(A), Count()))

        elseif part == "maps" then
            -- §2 Nr. 1-4, F2.1 §1: the maps of the zone shown, the continent, the world, no map, closed and opened again
            ns.db.nodes[A] = { N("o1618", "Peacebloom", "herb", 0.30, 0.30), N("o1617", "Silverleaf", "herb", 0.32, 0.30) }
            ns.db.nodes[A2] = { N("o1731", "Copper Vein", "ore", 0.50, 0.50) }           -- (a micro map below A)
            ns.db.nodes[B] = { N("o1620", "Mageroyal", "herb", 0.60, 0.60) }             -- (a floor below A, by the group only)
            ns.db.nodes[C] = { N("o1621", "Briarthorn", "herb", 0.20, 0.70) }
            Show(A) Done()
            assert(Count(A) == 2 and Count(A2) == 1 and Count(B) == 1 and Count() == 4,
                ("A shown: %d of A, %d of its micro map, %d of its floor, %d in all - want 2/1/1/4"):format(Count(A), Count(A2), Count(B), Count()))
            assert(State().root == A and State().below == 2, "A shown: not A with its two maps below")
            -- the micro map itself: its own pin only (nothing is below it)
            Show(A2) Done()
            assert(Count(A2) == 1 and Count() == 1, ("the micro map shown: %d pins, want its 1"):format(Count()))
            -- another zone: only its pins
            Show(C) Done()
            assert(Count(C) == 1 and Count() == 1, ("C shown: %d pins in all, want 1"):format(Count()))
            -- the continent and the world: none, in one call
            local rm = HBD_WORLD.rmAll[REF] or 0
            Show(CONTINENT) Done()
            assert(Count() == 0, ("the continent shown: %d of our pins on it"):format(Count()))
            assert((HBD_WORLD.rmAll[REF] or 0) == rm + 1, "the continent: our pins were not taken off in one call")
            Show(A) Done()
            Show(947) Done()
            assert(Count() == 0, "the world map shown: our pins on it")
            -- no map: none
            Show(A) Done()
            Show(nil) Done()
            assert(Count() == 0, "no map: our pins stayed")
            -- closed: (0.2.6-karte1, Sven's live test of m3) all of ours off the library in one call - the next opening would
            -- show everything the library holds at once, in its frame -; the same map opened again: exactly its pins again,
            -- in the opening's window, with the frames of before (none made new)
            Show(A) Done()
            local n, adds, all0, frames = Count(), Adds(), HBD_WORLD.rmAll[REF] or 0, #H.allFrames
            Close() advance(2)
            assert(Count() == 0 and (HBD_WORLD.rmAll[REF] or 0) == all0 + 1,
                ("closed: %d pins registered (want 0), %d calls that take all off (want 1)"):format(Count(), (HBD_WORLD.rmAll[REF] or 0) - all0))
            Show(A) Done()
            assert(Adds() == adds + n and Count() == n and #H.allFrames == frames,
                ("A opened again: %d pins added (want %d), %d registered, %d frames made new (want 0)"):format(Adds() - adds, n, Count(), #H.allFrames - frames))
            -- the world map pins switched off: none, also on the zone
            ns.db.worldPinsHidden = true Rebuild() Done()
            assert(Count() == 0, "world map pins off: pins stayed")
            ns.db.worldPinsHidden = nil Rebuild() Done()
            assert(Count() == n, "world map pins on again: not the zone's pins")

        elseif part == "spots" then
            -- F2 §4, Codex M4: you in A, the world map A -> B -> A, then you go to C while it shows B: in every view one
            -- pin for Copper/Tin, both kinds in its tooltip, its colour and plan ring right, the minimap's gaps kept
            profs[2][2], profs[2][3] = 110, 150 -- (Mining 110/150: Copper grey, Tin yellow - the spot is yellow)
            local function Pair(m, x, y)
                local cu, tin = N("o1731", "Copper Vein", "ore", x, y, "questie"), N("o1732", "Tin Vein", "ore", x, y, "questie")
                ns.db.nodes[m] = ns.db.nodes[m] or {}
                table.insert(ns.db.nodes[m], cu) table.insert(ns.db.nodes[m], tin)
                return cu, tin
            end
            local cuA, tinA = Pair(HERE, 0.50, 0.50)
            local cuB, tinB = Pair(C, 0.40, 0.40)
            local cuC, tinC = Pair(D, 0.60, 0.60)
            Rebuild()
            local function WorldPins(m)
                local out = {}
                for icon in pairs(Reg()) do if icon.mapID == m then out[#out + 1] = icon end end
                return out
            end
            local function MiniPin(node)
                for icon in pairs(HBD_MINI.reg[REF] or {}) do if icon.node == node or (Kinds(icon) and Kinds(icon)[1] == node) then return icon end end
            end
            local tips = {}
            local keepAdd = GameTooltip.AddLine
            GameTooltip.AddLine = function(_, t) tips[#tips + 1] = t end
            local function SaysBoth(pin, other)
                for i = #tips, 1, -1 do tips[i] = nil end
                pin.__scripts.OnEnter(pin)
                -- (the line of the kinds sharing the spot, in the language of the test: zhCN and zhTW have a full-width colon)
                local line = ns.L["Shared spawn point, can also be: "]
                for _, t in ipairs(tips) do if t:find(other, 1, true) and t:find(line, 1, true) then return true end end
                return false
            end
            local function MiniSaysBoth(node, other)
                local lines = {}
                ns.AddNodeTooltipLines({ AddLine = function(_, t) lines[#lines + 1] = t end, AddDoubleLine = function() end }, node)
                for _, t in ipairs(lines) do if t:find(other, 1, true) then return true end end
                return false
            end
            local function Check(m, cu, tin, what)
                local w = WorldPins(m)
                assert(#w == 1, ("%s: %d world map pins for the Copper/Tin spot, want 1"):format(what, #w))
                local pin = w[1]
                assert(pin.node == cu and Kinds(pin) and #Kinds(pin) == 1 and Kinds(pin)[1] == tin, what .. ": the world map pin is not the spot of both kinds")
                assert(pin.level == "yellow", what .. ": the world map pin's colour is " .. tostring(pin.level) .. ", want yellow (Tin)")
                assert(SaysBoth(pin, "Tin Vein"), what .. ": its tooltip does not name Tin")
                assert(not pin.spot or (pin.spot.mapID == m and pin.spot.world == pin and pin.spot.node == pin.node), what .. ": the pin's spot is another one")
            end
            local function CheckMini(cu, tin, what)
                local m = MiniPin(cu)
                assert(m and Kinds(m) and Kinds(m)[1] == tin, what .. ": the minimap pin is not the spot of both kinds")
                assert(m.level == "yellow", what .. ": the minimap pin's colour is " .. tostring(m.level))
                assert(MiniSaysBoth(cu, "Tin Vein"), what .. ": the minimap tooltip does not name Tin")
                local gap = false
                ns.EachMinimapPinSpot(function(wx, wy)
                    local ex, ey = HBDcore:GetWorldCoordinatesFromZone(cu.x, cu.y, player.map)
                    if math.abs(wx - ex) < 0.01 and math.abs(wy - ey) < 0.01 then gap = true end
                end)
                assert(gap, what .. ": the route line has no gap at the minimap pin")
            end
            Stand(HERE, 0.50, 0.505) -- (17 yd from the spot: its minimap pin is registered)
            Show(HERE) Done()
            Check(HERE, cuA, tinA, "you in A, map A") CheckMini(cuA, tinA, "you in A, map A")
            Show(C) Done()
            Check(C, cuB, tinB, "you in A, map B") CheckMini(cuA, tinA, "you in A, map B")
            assert(#WorldPins(HERE) == 0, "map B: pins of A on the world map")
            Show(HERE) Done()
            Check(HERE, cuA, tinA, "you in A, map A again") CheckMini(cuA, tinA, "you in A, map A again")
            Show(C) Done()
            Stand(D, 0.60, 0.605)
            Check(C, cuB, tinB, "you in C, map B") CheckMini(cuC, tinC, "you in C, map B")
            assert(not MiniPin(cuA), "you in C: a minimap pin of A")
            -- the plan ring: only Tin of the spot is wanted - the ring is gold on both maps
            ns.PlanGlowFor = function(n) return (n == tinB or n == tinC) and 1 or 0 end
            ns.PlanPinsChanged()
            local pin = WorldPins(C)[1]
            local c = pin.ring and pin.ring.__color
            assert(c and c[1] == 1 and math.abs(c[2] - 0.82) < 0.01, "the plan ring of the world map's spot is not gold")
            c = MiniPin(cuC).ring.__color
            assert(c and c[1] == 1 and math.abs(c[2] - 0.82) < 0.01, "the plan ring of the minimap's spot is not gold")
            ns.PlanGlowFor = keep.glow ns.PlanPinsChanged()
            -- the world map pins off and on: the minimap keeps its spot
            ns.db.worldPinsHidden = true Rebuild()
            CheckMini(cuC, tinC, "world map pins off")
            ns.db.worldPinsHidden = nil Rebuild() Done()
            Check(C, cuB, tinB, "world map pins on again") CheckMini(cuC, tinC, "world map pins on again")
            -- the spot's first kind moves a bit, then goes: one pin all along
            cuB.x = cuB.x + 0.0004
            ns.NotifyNodesChanged("update", C, cuB) advance(1) Done()
            Check(C, cuB, tinB, "its first kind moved")
            for i = #ns.db.nodes[C], 1, -1 do if ns.db.nodes[C][i] == cuB then table.remove(ns.db.nodes[C], i) end end
            Rebuild() Done()
            local w = WorldPins(C)
            assert(#w == 1 and w[1].node == tinB and not (Kinds(w[1]) and #Kinds(w[1]) > 0), "its first kind gone: not one pin of Tin alone")
            -- every pin frame in one place only: none registered twice, each with its own spot
            local seen = {}
            for icon in pairs(Reg()) do
                assert(not seen[icon], "a world map pin registered twice")
                seen[icon] = true
                assert(not icon.spot or icon.spot.world == icon, "a world map pin points at a spot that is not its own")
            end
            for icon in pairs(HBD_MINI.reg[REF] or {}) do
                assert(not seen[icon], "one frame on the world map and the minimap")
                assert(not icon.spot or icon.spot.mini == icon, "a minimap pin points at a spot that is not its own")
            end
            GameTooltip.AddLine = keepAdd

        elseif part == "grouping" then
            -- F2.1 §4: the rule of before - Copper/Tin of the known spawn points at one place: one pin; an own Copper and
            -- a known Tin at one place: two; Copper and Tin 12 yd apart: two; the first kind filtered: Tin carries the spot
            local cu, tin = N("o1731", "Copper Vein", "ore", 0.30, 0.30, "questie"), N("o1732", "Tin Vein", "ore", 0.30, 0.30, "questie")
            local own, tin2 = N("o1731", "Copper Vein", "ore", 0.50, 0.50), N("o1732", "Tin Vein", "ore", 0.50, 0.50, "questie")
            local cu3, tin3 = N("o1731", "Copper Vein", "ore", 0.70, 0.70, "questie"), N("o1732", "Tin Vein", "ore", 0.70 + 12 / 5000, 0.70, "questie")
            ns.db.nodes[C] = { cu, tin, own, tin2, cu3, tin3 }
            Show(C) Done()
            local function PinOf(n)
                for icon in pairs(Reg()) do if icon.node == n then return icon end end
            end
            assert(Count(C) == 5, ("C: %d pins, want 5 (one for the known Copper/Tin)"):format(Count(C)))
            assert(PinOf(cu) and Kinds(PinOf(cu)) and Kinds(PinOf(cu))[1] == tin and not PinOf(tin), "the known Copper/Tin at one place: not one pin")
            assert(PinOf(own) and PinOf(tin2) and not Kinds(PinOf(own)), "an own Copper and a known Tin at one place went together")
            assert(PinOf(cu3) and PinOf(tin3), "Copper and Tin 12 yd apart went together")
            -- the first kind filtered out (chests off is no filter for ore - the grey Copper hidden is): Tin carries it
            profs[2][2], profs[2][3] = 110, 150
            ns.db.hideGreyNodes = true Rebuild() Done()
            assert(not PinOf(cu) and PinOf(tin) and PinOf(tin).level == "yellow", "grey Copper hidden: Tin does not carry the spot with its colour")
            ns.db.hideGreyNodes = nil

        elseif part == "partial" then
            -- F2.1 §2 (Codex R2-M2): a build closed when part of it is done stays dirty; opened again, it is finished -
            -- 100 different pins; nothing is registered while closed. (0.2.6-karte1: the closing takes ours off the library in
            -- one call - also the part built -, so each opening registers the map's pins again, with the frames of before)
            cost.add = 1 / 8 -- (16 pins a frame in the 2 ms, 44 in the opening's window)
            local list = {}
            for i = 1, 100 do list[i] = N("o1618", "Peacebloom", "herb", 0.05 + (i % 10) * 0.09, 0.05 + math.floor(i / 10) * 0.09) end
            ns.db.nodes[C] = list
            local adds = Adds()
            Show(C)
            assert(Count(C) == 0, ("the frame of the opening registered %d, want none (Codex M1: its first portion in the next frame)"):format(Count(C)))
            NextFrame()
            local first = Count(C)
            assert(first > 0 and first < 100, ("the first frame after the opening registered %d of 100"):format(first))
            Close()
            local closedAt = Count(C)
            assert(closedAt == 0, ("closed during the build: %d of the %d built still registered"):format(closedAt, first))
            advance(5)
            assert(Count(C) == closedAt, ("closed during the build: %d more registered while closed"):format(Count(C) - closedAt))
            assert(not State().complete, "a build broken off counts as complete")
            Show(C) Done()
            local seen, n = {}, 0
            for icon in pairs(Reg()) do if icon.mapID == C and not seen[icon.node] then seen[icon.node] = true n = n + 1 end end
            assert(n == 100 and Count(C) == 100, ("opened again: %d different pins, %d registered, want 100"):format(n, Count(C)))
            assert(Adds() - adds == first + 100, ("the build added %d pins for 100 (and the %d of the first frame)"):format(Adds() - adds, first))
            Close() advance(1)
            adds = Adds()
            local frames = #H.allFrames
            Show(C) Done()
            assert(Adds() - adds == 100 and Count(C) == 100 and #H.allFrames == frames,
                ("the next warm opening: %d pins added (want the 100 again), %d registered, %d frames made new (want 0)"):format(Adds() - adds,
                    Count(C), #H.allFrames - frames))
            -- a change while it is worked on keeps the map dirty: a node added during the build is in it
            Rebuild()
            local late = N("o1621", "Briarthorn", "herb", 0.97, 0.97)
            table.insert(ns.db.nodes[C], late)
            ns.NotifyNodesChanged("add", C, late)
            Done()
            assert(Count(C) == 101, ("a node added during the build: %d pins, want 101"):format(Count(C)))
            cost.add = 0

        elseif part == "import" then
            -- F2 §3, F2.1 §2 (Codex M5, R2-M2): the import of a zone is done without the word "zone" (no new point, a zone
            -- loaded already, none without known spawn points) - the pins are right all the same; a map below the one
            -- shown gets its first node: 0 -> 1, the word twice: still 1; a node gone or switched off comes not back
            ns.db.nodes[A] = { N("o1618", "Peacebloom", "herb", 0.30, 0.30) }
            Show(A) Done()
            assert(Count(A) == 1 and Count(A2) == 0, "A shown: not its one pin")
            local child = N("o1731", "Copper Vein", "ore", 0.50, 0.50)
            ns.db.nodes[A2] = { child } -- (as an import writes it - no word to the pins yet)
            ns.ImportQuestieZone(A2, true) -- (no known spawn points there: the import is done at once, no "zone")
            Done()
            assert(Count(A2) == 1, ("the map below got its first node, import done: %d pins of it, want 1"):format(Count(A2)))
            local adds = Adds()
            ns.ImportQuestieZone(A2, true) Done()
            assert(Count(A2) == 1 and Adds() == adds, "the import done twice: another pin")
            -- gone (deleted), and the kind switched off: nothing comes back
            ns.db.nodes[A2] = {}
            Rebuild() Done()
            ns.ImportQuestieZone(A2, true) Done()
            assert(Count(A2) == 0, "a node deleted came back with the next import word")
            ns.db.nodes[A2] = { child }
            ns.db.chestsHidden = keep.chests
            local hide = ns.HiddenByProfession
            ns.HiddenByProfession = function(n) return n == child end
            Rebuild() Done()
            ns.ImportQuestieZone(A2, true) Done()
            ns.HiddenByProfession = hide
            assert(Count(A2) == 0, "a node switched off came back with the next import word")
            Rebuild() Done()
            -- A -> B -> C, and closed during a build: nothing late. (R3: 200 pins - 12.5 ms of work; the opening's first
            -- portion may take up to 5.5 ms now, variant B: with 80 pins, 5 ms, there was no build left to close in)
            cost.add = 1 / 16
            local big = {}
            for i = 1, 200 do big[i] = N("o1618", "Peacebloom", "herb", 0.02 + (i % 15) * 0.065, 0.02 + math.floor(i / 15) * 0.07) end
            ns.db.nodes[C] = big
            ns.db.nodes[D] = { N("o1620", "Mageroyal", "herb", 0.40, 0.40) }
            Show(C)
            Show(D) Done()
            assert(Count(C) == 0 and Count(D) == 1, ("A -> B -> C: %d pins of B left, %d of C"):format(Count(C), Count(D)))
            advance(3)
            assert(Count(C) == 0, "a build of B registered late")
            Show(C) Close() advance(3)
            local closed = Count(C)
            assert(closed < #big, "closed during the build: it went on")
            Show(D) Done()
            assert(Count(C) == 0 and Count(D) == 1, "opened on another map after a build closed: pins of the old one")
            cost.add = 0

        elseif part == "grey" then
            -- F2.1 §1 (Codex R2-M1): a floor known by the map group only, and a map below with only a grey report (no
            -- node list): the grey pin shows on the zone; the report gone, or another continent: none
            local report = { id = "o1622", type = "herb", x = 0.47, y = 0.47, item = 2453, rc = 1 }
            ns.db.nodes[E] = { N("o1618", "Peacebloom", "herb", 0.30, 0.30) }
            ns.db.nodes[E1] = nil
            ns.db.sync.pending[E1] = { report }
            Show(E) Done()
            assert(Count(E1) == 1 and State().grey == 1, ("the map below with a grey report only: %d grey pins on the zone, want 1"):format(Count(E1)))
            ns.db.sync.pending[E1] = {}
            if ns.OnPendingChanged then ns.OnPendingChanged(E1, report, "remove") end
            Done()
            assert(Count(E1) == 0 and State().grey == 0, "the report gone: its grey pin stayed")
            ns.db.sync.pending[E1] = { report }
            ns.OnPendingChanged(E1, report, "add") Done()
            assert(Count(E1) == 1, "the report back: no grey pin")
            -- another continent with the map still open: the grey pin goes (its continent is no longer yours)
            Stand(1412) advance(1) Done()
            assert(Count(E1) == 0, "another continent, the map still on the zone: the grey pin stayed")
            Stand(HERE) advance(1) Done()
            assert(Count(E1) == 1, "back on its continent: the grey pin is not there")
            -- the floor by the map group only: its node shows on the zone (A with B)
            ns.db.nodes[B] = { N("o1620", "Mageroyal", "herb", 0.60, 0.60) }
            Show(A) Done()
            assert(Count(B) == 1, "the floor known by the map group only: its pin is not on the zone")
            -- the continent open: no pin of ours, also no grey one
            Show(CONTINENT) Done()
            assert(Count() == 0, "the continent: our pins on it")

        elseif part == "minimap" then
            -- F2.1 §2: you in A, the world map on B (open, then closed): a change in A reaches the minimap of A
            ns.db.nodes[HERE] = { N("o1618", "Peacebloom", "herb", 0.50, 0.50) }
            ns.db.nodes[C] = { N("o1617", "Silverleaf", "herb", 0.40, 0.40) }
            Stand(HERE, 0.50, 0.502) Rebuild()
            local function Mini(n) for icon in pairs(HBD_MINI.reg[REF] or {}) do if icon.node == n then return icon end end end
            Show(C) Done()
            local new = N("o1731", "Copper Vein", "ore", 0.501, 0.50)
            table.insert(ns.db.nodes[HERE], new)
            ns.NotifyNodesChanged("add", HERE, new) advance(1)
            assert(Mini(new), "the world map on B: a node new in A has no minimap pin")
            assert(Count(HERE) == 0, "the world map on B: a node new in A got a world map pin")
            Close()
            local new2 = N("o1620", "Mageroyal", "herb", 0.499, 0.50)
            table.insert(ns.db.nodes[HERE], new2)
            ns.NotifyNodesChanged("add", HERE, new2) advance(1)
            assert(Mini(new2), "the world map closed: a node new in A has no minimap pin")
            new2.x = new2.x + 0.0002
            ns.NotifyNodesChanged("update", HERE, new2) advance(1)
            assert(Mini(new2) and Mini(new2).node == new2, "the world map closed: a node moved in A lost its minimap pin")

        elseif part == "held" then
            -- F2.1 §4: spots only for the maps of the world map's zone and the zone you are in - through several zones,
            -- the spots and the pools stay as big as the biggest of them
            for i, m in ipairs({ A, C, D, E }) do
                local list = {}
                for k = 1, 10 * i do list[k] = N("o1618", "Peacebloom", "herb", 0.02 + (k % 10) * 0.09, 0.02 + math.floor(k / 10) * 0.09) end
                ns.db.nodes[m] = list
            end
            ns.db.nodes[HERE] = { N("o1617", "Silverleaf", "herb", 0.5, 0.5) }
            Rebuild()
            -- (the pool may hold frames of the steps before: it must not grow beyond them and the biggest zone here)
            local total0 = State().free + State().reg
            local most = 0
            for _ = 1, 3 do
                for _, m in ipairs({ A, C, D, E }) do
                    Show(m) Done()
                    local s = State()
                    if s.reg > most then most = s.reg end
                    -- (A has its two maps below: no nodes there)
                    assert(s.held <= 1 + s.maps, ("%d maps held for the world map's %d and yours"):format(s.held, s.maps))
                    assert(s.spots <= s.reg + 1, ("%d spots held for %d pins and yours"):format(s.spots, s.reg))
                end
            end
            local s = State()
            assert(most == 40, ("the biggest zone had %d pins registered, want 40"):format(most))
            assert(s.free + s.reg <= math.max(total0, most), ("the pool of world map pins grew to %d for at most %d shown (%d before)"):format(s.free + s.reg, most, total0))
            Close()

        elseif part == "budget" then
            -- F2 §3, F2.1 §3: a cold dense zone in portions of at most 2 ms of A1 work a frame, HereBeDragons' calls in it;
            -- the zone -> the continent in one call; a filter switch; the measurement's numbers for /gcr perf
            -- (R3, Sven's variant B: the opening's frames may take up to 6 ms for 0.5 s - the window; frames at 60 a second, so
            -- that the window holds the frames it holds in the game)
            cost.add, cost.all = 1 / 16, 0.5
            local fps = C_Timer.NewTicker(1 / 60, function() end)
            local list = {}
            for i = 1, 1800 do list[i] = N("o1618", "Peacebloom", "herb", (i % 45) / 45, math.floor(i / 45) / 45) end
            ns.db.nodes[C] = list
            Rebuild()
            if ns.PinsPerf then ns.PinsPerf(true) end
            Show(C) Done()
            assert(Count(C) == 1800, ("the dense zone: %d pins, want 1800"):format(Count(C)))
            local st = ns.PinsPerfStats()
            assert(st.peak <= 2.0 + 1e-9, ("a frame took %.3f ms of A1 work (limit 2.0)"):format(st.peak))
            assert(st.over == 0, st.over .. " frames over 2 ms")
            local w = st.win or { frames = 0, peak = 0, over = 0 }
            assert(w.peak <= 6.0 + 1e-9 and w.over == 0, ("a frame of the opening's window took %.3f ms of A1 work (limit 6.0), %d over"):format(w.peak, w.over))
            assert(st.doneFrames and st.doneFrames >= 20, ("the dense zone was done in %s frames: not in portions"):format(tostring(st.doneFrames)))
            Show(CONTINENT) Done()
            assert(Count() == 0, "the continent after the dense zone: pins left")
            ns.db.chestsHidden = not keep.chests Rebuild() Done()
            ns.db.chestsHidden = keep.chests Rebuild() Done()
            st = ns.PinsPerfStats()
            assert(st.peak <= 2.0 + 1e-9 and st.over == 0, ("after the switches: largest frame %.3f ms, %d over"):format(st.peak, st.over))
            local line = ns.PinsPerf()
            -- (the build took its plan: of the 2 ms outside the window or of the 6 ms in it; the piece says both as counted)
            w = st.win or { frames = 0, peak = 0, over = 0 }
            assert(st.peak >= 1.0 or w.peak >= 5.0, ("the build did not take its plan: largest frame %.2f ms, in the window %.2f ms"):format(st.peak, w.peak))
            assert(line:find(("largest frame %.2f ms (limit 2.0)"):format(st.peak), 1, true), "the perf piece: " .. line)
            assert(line:find(("the opening's window: %d frames, largest %.2f ms (limit 6.0 for 0.5 s)"):format(w.frames, w.peak), 1, true), "the perf piece: " .. line)
            fps:Cancel()
            cost.add, cost.all = 0, 0

        elseif part == "unchanged" then
            -- F2 §2: the run target, its line and the head have their own refs - the world map's changes leave them
            ns.db.nodes[HERE] = { N("o1618", "Peacebloom", "herb", 0.52, 0.50), N("o1617", "Silverleaf", "herb", 0.56, 0.50) }
            Stand(HERE, 0.50, 0.50) Rebuild()
            ns.StartRun("herb", HERE) advance(2)
            assert(ns.run and ns.run.target, "test setup: no run target")
            local function Target() local n = 0 for _ in pairs(HBD_WORLD.reg[TREF] or {}) do n = n + 1 end return n end
            local t0 = Target()
            assert(t0 == 1, "test setup: the target's world map pin is not registered")
            local tw = select(1, ns.RouteTargetPins())
            Show(C) Done() Show(CONTINENT) Done() Show(HERE) Done() Close()
            assert(Target() == 1 and select(1, ns.RouteTargetPins()) == tw, "the world map's changes touched the run target's pin")
            ns.StopRun() advance(1)

        elseif part == "diag" then
            -- F2 §6, F2.1 §5: /gcr perf counts our registered node pins - "(last shown map)" while the map is closed -,
            -- the grey ones apart; /gcr mapdiag status: the map registered, its maps below, the generation, the pool
            ns.db.nodes[A] = { N("o1618", "Peacebloom", "herb", 0.30, 0.30) }
            ns.db.sync.pending[A2] = { { id = "o1622", type = "herb", x = 0.47, y = 0.47, item = 2453, rc = 1 } }
            Show(A) Done()
            local said = {}
            local keepPrint = ns.Print
            ns.Print = function(t) said[#said + 1] = t end
            ns.MapDiagCommand("status")
            Close()
            ns.MapDiagCommand("status")
            ns.Print = keepPrint
            local all = table.concat(said, "\n")
            assert(all:find(("registered map %d"):format(A), 1, true) and all:find("2 maps below", 1, true), "mapdiag status: not the map registered with its maps below: " .. all)
            assert(all:find("ours 2 (grey 1)", 1, true) and all:find("generation ", 1, true) and all:find("free frames ", 1, true)
                and all:find("dirty maps 0", 1, true) and all:find("complete: yes", 1, true), "mapdiag status: the counts: " .. all)
            -- (0.2.6-karte1) closed: none of ours on the library - the closing took them off
            assert(all:find("ours 0 (grey 0)", 1, true) and all:find("(map closed: none on the library)", 1, true),
                "mapdiag status with the map closed: not none on the library: " .. all)
            local line = ns.PinsPerf()
            assert(line:find("world map pins: ours 0 (grey 0) (map closed: none on the library)", 1, true), "the perf piece: " .. line)
            -- (R1, Codex' deviation 5) the fields stay English keys, also in German; there a line of its own says what
            -- they are, for /gcr mapdiag status and for the perf piece - in no other language
            assert(all:find("waiting to go 0", 1, true), "mapdiag status: the pins waiting to go: " .. all)
            local german = all:find("die Felder (sie bleiben englisch)", 1, true)
            local perf = ns.PinsPerfExplain and ns.PinsPerfExplain()
            -- (0.2.6-m1b) every language but English has the two lines now (translated, the fields English): each says
            -- its own; English none (its fields need no line)
            local loc = ({ enGB = "enUS", esMX = "esES" })[GetLocale()] or GetLocale()
            local KEYM = "mapdiag A1, the fields (they stay English): registered map = the map whose node pins are on the world map; maps below = its micro maps and floors; ours = our node pins on the map, grey = of them grey reports; generation = counts every change of the map and every rebuild; free frames = pins kept for reuse; dirty maps = maps with work left; waiting to go = pins without a spot, hidden, still on the map; complete = nothing left to do."
            if loc == "deDE" then
                assert(german, "deDE: no German line that explains the mapdiag fields: " .. all)
                assert(perf and perf:find("die Felder der Weltkarten-Pins (sie bleiben englisch)", 1, true), "deDE: the perf piece's fields not explained")
            elseif loc == "enUS" then
                assert(not german and not all:find("the fields (they stay English)", 1, true), "a line explaining the mapdiag fields in " .. GetLocale())
                assert(not perf, "the perf piece's fields explained in " .. GetLocale())
            else
                local own = ns.Locales[loc] and ns.Locales[loc][KEYM]
                assert(own and own ~= KEYM and all:find(own, 1, true), loc .. ": no line in the language that explains the mapdiag fields: " .. all)
                assert(not german and not all:find(KEYM, 1, true), loc .. ": the German or the English line instead of the language's")
                assert(perf and not perf:find("Gathercraft perf, the world map pins' fields", 1, true) and perf:find("A1 work =", 1, true),
                    loc .. ": the perf piece's fields not explained in the language")
            end

        elseif part == "booking" then
            -- Codex M2 (R1): every way on and off the world map goes through one booking, and only what the library took
            -- counts. 1. /gcr mapdiag noquestie before the map is opened, the zone opened complete, then off: the pin is on
            -- the map and counted; the continent shown: none of ours on it, none counted (the frame is off it before it
            -- goes into the pool)
            local dup = HBD_WORLD.dup[REF] or 0
            ns.db.nodes[C] = { N("o1731", "Copper Vein", "ore", 0.40, 0.40, "questie") }
            ns.Print = function() end
            ns.MapDiagCommand("noquestie")
            Show(C) Done()
            assert(Count(C) == 0 and State().reg == 0, ("noquestie: %d on the map, %d counted, want 0/0"):format(Count(C), State().reg))
            ns.MapDiagCommand("off")
            ns.Print = keep.print
            assert(Count(C) == 1 and State().reg == 1 and ns.WorldPinCount() == 1,
                ("mapdiag off: %d on the map, %d counted (%d for /gcr perf), want 1/1/1"):format(Count(C), State().reg, ns.WorldPinCount()))
            Show(CONTINENT) Done()
            assert(Count() == 0 and State().reg == 0, ("the continent after mapdiag off: %d of ours on the map, %d counted, want 0/0"):format(Count(), State().reg))
            -- 2. the library refuses the fifth (it says false: no coordinates for the map): four on the map, four counted
            local list = {}
            for i = 1, 5 do list[i] = N("o1618", "Peacebloom", "herb", 0.10 * i, 0.50) end
            ns.db.nodes[D] = list
            local calls, inner = 0, P.AddWorldMapIconMap
            P.AddWorldMapIconMap = function(self, ref, icon, ...)
                if ref == REF then
                    calls = calls + 1
                    if calls == 5 then return false end -- (as the library does: nothing kept)
                end
                return inner(self, ref, icon, ...)
            end
            Show(D) Done()
            assert(Count(D) == 4 and State().reg == 4 and ns.WorldPinCount() == 4,
                ("the fifth refused: %d on the map, %d counted (%d for /gcr perf), want 4/4/4"):format(Count(D), State().reg, ns.WorldPinCount()))
            -- the continent and back: none left, then all five (the library takes them now), none registered twice
            Show(CONTINENT) Done()
            assert(Count() == 0 and State().reg == 0, ("the continent: %d on the map, %d counted"):format(Count(), State().reg))
            Show(D) Done()
            assert(Count(D) == 5 and State().reg == 5, ("D again: %d on the map, %d counted, want 5/5"):format(Count(D), State().reg))
            for icon in pairs(Reg()) do
                assert(icon.spot and icon.spot.world == icon, "a frame on the map that is no spot's pin (in the pool?)")
            end
            assert((HBD_WORLD.dup[REF] or 0) == dup, "a pin registered again while it was on the map")

        elseif part == "closed" then
            -- Codex M4 (R1): with the world map closed no call to the library for our world map pins - a filter switch, a
            -- node moved, new or deleted, a rebuild, another continent only mark the maps; the minimap at once. Opened:
            -- exactly what the filters let through, by the difference - an unchanged pin keeps its registration, a pin of
            -- the old state is never seen (the library shows all it holds when the map opens, before our work).
            -- The library as on the map: a registered pin of the map shown is held and shown; the opening lets go of all
            -- it holds and shows them again; taken off: hidden.
            local onMap, calls, per = {}, { add = 0, rem = 0, all = 0 }, {}
            local shownMap
            local add, rem, all = P.AddWorldMapIconMap, P.RemoveWorldMapIcon, P.RemoveAllWorldMapIcons
            P.AddWorldMapIconMap = function(self, ref, icon, m, ...)
                local r = add(self, ref, icon, m, ...)
                if ref == REF then
                    calls.add, per[icon] = calls.add + 1, (per[icon] or 0) + 1
                    onMap[icon] = m
                    if WorldMapFrame:IsShown() and shownMap == m then icon:Hide() icon:Show() end
                end
                return r
            end
            P.RemoveWorldMapIcon = function(self, ref, icon, ...)
                if ref == REF then
                    calls.rem, per[icon] = calls.rem + 1, (per[icon] or 0) + 1
                    if onMap[icon] then onMap[icon] = nil icon:Hide() end
                end
                return rem(self, ref, icon, ...)
            end
            P.RemoveAllWorldMapIcons = function(self, ref, ...)
                if ref == REF then
                    calls.all = calls.all + 1
                    for icon in pairs(onMap) do onMap[icon] = nil icon:Hide() end
                end
                return all(self, ref, ...)
            end
            local function Open(m)
                shownMap = m
                WorldMapFrame.GetMapID = function() return m end
                for icon in pairs(onMap) do icon:Hide() end
                for icon, mm in pairs(onMap) do if mm == m then icon:Show() end end
            end
            local herb, chest = N("o1618", "Peacebloom", "herb", 0.50, 0.50), N("o2843", "Battered Chest", "chest", 0.501, 0.50)
            local ore, gone = N("o1731", "Copper Vein", "ore", 0.499, 0.50), N("o1617", "Silverleaf", "herb", 0.502, 0.50)
            ns.db.nodes[HERE] = { herb, chest, ore, gone }
            ns.db.chestsHidden = nil
            Stand(HERE, 0.50, 0.5005) Rebuild()
            Open(HERE) Show(HERE) Done()
            local function PinOf(n) for icon in pairs(Reg()) do if icon.node == n then return icon end end end
            local function Mini(n) for icon in pairs(HBD_MINI.reg[REF] or {}) do if icon.node == n then return icon end end end
            assert(Count(HERE) == 4 and PinOf(chest) and Mini(chest), "test setup: the four pins of the zone")
            local fHerb, fChest, fOre, fGone = PinOf(herb), PinOf(chest), PinOf(ore), PinOf(gone)
            -- (0.2.6-karte1) the closing: all of ours off the library in one call, then nothing more while closed
            local all0, rem0 = calls.all, calls.rem
            Close() advance(1)
            assert(calls.all == all0 + 1 and calls.rem == rem0 and Count(HERE) == 0,
                ("the closing: %d calls that take all off (want 1), %d single ones, %d still registered"):format(calls.all - all0, calls.rem - rem0, Count(HERE)))
            calls.add, calls.rem, calls.all = 0, 0, 0
            for k in pairs(per) do per[k] = nil end
            -- Codex' probe: only the chest filter, and the usual word of a change
            ns.db.chestsHidden = true
            ns.NotifyNodesChanged() advance(1)
            assert(calls.add == 0 and calls.rem == 0 and calls.all == 0,
                ("closed, the chest filter: %d registered, %d taken off, %d all off in one call - want none"):format(calls.add, calls.rem, calls.all))
            assert(Count(HERE) == 0, "closed, the chest filter: a pin of ours on the library")
            assert(not Mini(chest), "closed, the chest filter: the minimap kept the chest (it changes at once)")
            -- a node moved 12 yd, a new one, one deleted (the word of a rebuild), another continent and back
            ore.x = ore.x + 12 / 5000
            ns.NotifyNodesChanged("update", HERE, ore) advance(1)
            local new = N("o1620", "Mageroyal", "herb", 0.498, 0.50)
            table.insert(ns.db.nodes[HERE], new)
            ns.NotifyNodesChanged("add", HERE, new) advance(1)
            table.remove(ns.db.nodes[HERE], 4) -- (Silverleaf)
            ns.NotifyNodesChanged() advance(1)
            Stand(1412) Stand(HERE, 0.50, 0.5005)
            assert(calls.add == 0 and calls.rem == 0 and calls.all == 0,
                ("closed, moved / new / deleted / another continent: %d registered, %d taken off, %d all off - want none"):format(calls.add, calls.rem, calls.all))
            assert(Mini(new) and not Mini(gone) and not Mini(chest), "closed: the minimap did not follow at once")
            -- opened: the library shows what it holds first - nothing of the old state is seen
            Open(HERE)
            for _, f in ipairs({ fChest, fGone, fOre }) do
                assert(not f:IsShown(), ("opened: a pin of the old state is seen (%s)"):format(tostring(f.node and f.node.name)))
            end
            Show(HERE)
            -- (0.2.6-karte1: a frame of before may carry another node now - a pin of the pool -, so by what each shown pin is:
            -- none of the chest, the deleted one, or the ore where it was)
            for _, f in ipairs(H.allFrames) do
                local n = rawget(f, "isWorld") and f.__shown and rawget(f, "node")
                if n and not rawget(f, "isTarget") then
                    assert(n ~= chest and n ~= gone and not (n == ore and rawget(f, "regX") ~= ore.x),
                        ("opened: a pin of the old state seen after the first portion (%s)"):format(tostring(n.name)))
                end
            end
            Done()
            assert(Count(HERE) == 3 and PinOf(herb) and PinOf(ore) and PinOf(new) and not PinOf(chest) and not PinOf(gone),
                ("opened: %d pins, want exactly the herb, the moved ore and the new one"):format(Count(HERE)))
            for _, f in ipairs({ PinOf(herb), PinOf(ore), PinOf(new) }) do
                assert(per[f] == 1, ("opened: a pin registered %d times, want once"):format(per[f] or 0))
            end
            assert(PinOf(herb):IsShown() and PinOf(new):IsShown() and PinOf(ore):IsShown(), "opened: a pin of the zone is not shown")
            -- (0.2.6-karte1: the opening registers the map's pins again - nothing of ours was on the library to take off)
            assert(calls.all == 0 and calls.add == 3 and calls.rem == 0,
                ("opened: %d registered (want 3: the herb, the ore where it is now, the new one), %d taken off (want 0), %d all off (want 0)"):format(calls.add, calls.rem, calls.all))
            assert(State().complete and State().reg == 3 and State().waiting == 0, "opened: not complete, or a pin still waiting")
            -- the continent open: none of ours at once (the one exception: the open map goes to none)
            Show(CONTINENT)
            assert(Count() == 0 and State().reg == 0, ("the continent opened: %d of ours left"):format(Count()))
            -- Codex R2-M3: opened again within the 0.3 s before the rebuild comes - the chest is never seen, at 0.10 s and
            -- at 0.15 s; complete with exactly the three others; the rebuild's timer after it changes nothing
            ns.db.chestsHidden = nil
            ns.NotifyNodesChanged() advance(1)
            Open(HERE) Show(HERE) Done()
            local fChest2 = PinOf(chest)
            assert(Count(HERE) == 4 and fChest2 and fChest2:IsShown(), "R2-M3, test setup: the four pins, the chest shown")
            -- (0.2.6-karte1: the chest's frame may carry another node after the closing - by what the shown pins are)
            local function ChestSeen()
                for _, f in ipairs(H.allFrames) do
                    if rawget(f, "isWorld") and f.__shown and rawget(f, "node") == chest then return true end
                end
                return false
            end
            Close() advance(1)
            calls.add, calls.rem, calls.all = 0, 0, 0
            ns.db.chestsHidden = true
            ns.NotifyNodesChanged() advance(0.10)
            assert(calls.add == 0 and calls.rem == 0 and calls.all == 0, "R2-M3: closed, before the rebuild: a call to the library")
            Open(HERE) Show(HERE) -- (0.10 s after the word: the rebuild's 0.3 s are not over)
            assert(not ChestSeen(), "R2-M3: opened 0.10 s after the chest filter - the chest is seen")
            advance(0.05)
            assert(not ChestSeen(), "R2-M3: 0.15 s after the chest filter - the chest is seen")
            Done()
            assert(Count(HERE) == 3 and not PinOf(chest) and State().complete,
                ("R2-M3: opened within the wait: %d pins, the chest %s - want the three others"):format(Count(HERE), PinOf(chest) and "registered" or "gone"))
            local adds = calls.add
            advance(1) Done()
            assert(Count(HERE) == 3 and not PinOf(chest) and not ChestSeen() and calls.add == adds,
                "R2-M3: the rebuild's timer after the opening changed the map")
            P.AddWorldMapIconMap, P.RemoveWorldMapIcon, P.RemoveAllWorldMapIcons = add, rem, all

        elseif part == "removal" then
            -- Codex M1 (R1): a report removed while the build goes on - the build reads its list on and takes the one
            -- that moved up; before "complete" the map's pins are counted against what the library holds. 100 grey
            -- reports on a map below the zone (no node list), the zone opened, the first report removed the usual way
            -- after the first portion: exactly the 99 others on the map; then closed and opened again in between, and
            -- the word given twice
            cost.add = 1 / 16 -- (about 23 pins a frame in the 1.5 ms planned)
            local reports = {}
            local function Fill()
                for i = 1, 100 do
                    reports[i] = { id = "o1622", type = "herb", x = 0.05 + (i % 10) * 0.09, y = 0.05 + math.floor(i / 10) * 0.09,
                        item = 2453, rc = 1, n = i }
                end
                local list = {}
                for i = 1, 100 do list[i] = reports[i] end
                ns.db.sync.pending[E1] = list
                ns.db.nodes[E], ns.db.nodes[E1] = {}, nil
            end
            local function Exactly(what, gone)
                local seen, n = {}, 0
                for icon in pairs(Reg()) do
                    local p = icon.node and icon.node.pendingReport
                    assert(p and icon.mapID == E1, what .. ": a pin on the map that is no report of the map below")
                    assert(not seen[p], what .. ": two pins for report " .. tostring(p.n))
                    seen[p] = true
                    n = n + 1
                end
                for i = 1, 100 do
                    local p = reports[i]
                    if gone[i] then
                        assert(not seen[p], ("%s: the removed report %d still has its pin"):format(what, i))
                    else
                        assert(seen[p], ("%s: report %d has no pin (%d pins of %d)"):format(what, i, n, 100 - #gone))
                    end
                end
                assert(n == 99 and State().grey == 99 and State().reg == 99 and State().complete,
                    ("%s: %d pins, %d grey, %d counted, complete %s - want 99"):format(what, n, State().grey, State().reg, tostring(State().complete)))
            end
            local function First(what)
                NextFrame() -- (karte2, Codex M1: the opening's first portion in the frame after it)
                local first = Count(E1)
                assert(first >= 10 and first < 100, ("%s: the first portion registered %d of 100"):format(what, first))
                local p = table.remove(ns.db.sync.pending[E1], 1)
                ns.OnPendingChanged(E1, p, "remove")
                return first
            end
            -- (opened from closed, as Codex did: a change of the map while it is open also brings the import's word for the
            -- zone - Starter.lua - and the zone's new work starts the map below anew)
            local function Start() Show(CONTINENT) Done() Close() Fill() Rebuild() Show(E) end
            -- 1. removed after the first portion
            Start()
            local first = First("removed during the build")
            Done()
            Exactly(("removed after %d registered"):format(first), { [1] = true })
            -- 2. the same, closed and opened again after the removal
            Start()
            First("closed after the removal")
            Close() advance(2)
            Show(E) Done()
            Exactly("closed after the removal and opened again", { [1] = true })
            -- 3. the word given twice
            Start()
            local p1 = reports[1]
            First("the word twice")
            ns.OnPendingChanged(E1, p1, "remove")
            Done()
            Exactly("the word twice", { [1] = true })
            cost.add = 0

        elseif part == "pendinggap" then
            -- Codex R2-M1: a report removed from the list while the build reads it, one that never became a spot - kept off
            -- by a node found there (FindNode) or by the profession filter. The build reads the list on from where it was:
            -- the report behind it must not be skipped. 100 grey reports on a map below the zone, the first kept off, the
            -- search 0.25 ms on the test's clock (a few reports a frame); after five read, the first removed the usual way:
            -- exactly the 99 others as grey pins (and the node found, if there is one)
            local reports, searches = {}, 0
            local find, hide = ns.FindNode, ns.HiddenByProfession
            local function Fill(found)
                for i = 1, 100 do
                    reports[i] = { id = "o1622", type = "herb", x = 0.05 + (i % 10) * 0.09, y = 0.05 + math.floor(i / 10) * 0.09,
                        item = 2453, rc = 1, n = i }
                end
                local list = {}
                for i = 1, 100 do list[i] = reports[i] end
                ns.db.sync.pending[E1] = list
                ns.db.nodes[E] = {}
                -- (the node found where report 1 is: one of your own, the same kind)
                ns.db.nodes[E1] = found and { N("o1622", "Bruiseweed", "herb", reports[1].x, reports[1].y) } or nil
            end
            local function Probe(what, found)
                Show(CONTINENT) Done() Close()
                Fill(found)
                ns.FindNode = function(...)
                    searches = searches + 1
                    fake = fake + 0.25
                    return find(...)
                end
                if not found then
                    -- (report 1 kept off by the profession filter: its pin node has no spot)
                    ns.HiddenByProfession = function(n) return (n.pendingReport == reports[1]) or hide(n) end
                end
                local ok, err = pcall(function()
                    Rebuild()
                    searches = 0
                    Show(E) NextFrame() -- (karte2, Codex M1: the opening's first portion in the frame after it)
                    assert(searches >= 3 and searches < 100, ("%s: the first portion read %d of the 100 reports"):format(what, searches))
                    local p = table.remove(ns.db.sync.pending[E1], 1)
                    ns.OnPendingChanged(E1, p, "remove")
                    Done()
                    local seen, grey, other = {}, 0, 0
                    for icon in pairs(Reg()) do
                        local r = icon.node and icon.node.pendingReport
                        if r then
                            assert(not seen[r], what .. ": two pins for report " .. tostring(r.n))
                            seen[r], grey = true, grey + 1
                        else
                            other = other + 1
                        end
                    end
                    for i = 2, 100 do
                        assert(seen[reports[i]], ("%s: report %d has no pin (%d grey, %d found)"):format(what, i, grey, other))
                    end
                    assert(not seen[reports[1]], what .. ": the removed report has its pin")
                    assert(grey == 99 and other == (found and 1 or 0) and State().grey == 99 and State().complete,
                        ("%s: %d grey and %d found, %d counted grey, complete %s - want 99 and %d"):format(what, grey, other, State().grey,
                            tostring(State().complete), found and 1 or 0))
                end)
                ns.FindNode, ns.HiddenByProfession = find, hide
                assert(ok, err)
            end
            Probe("report 1 kept off by a node found there", true)
            Probe("report 1 kept off by the profession filter", false)

        elseif part == "regroup" then
            -- Codex M5 (R1): after a single change the kinds sharing a spot are grouped anew where it was and where it is -
            -- the rule of a build (known spawn points only, the same type, another name, within 10 yd of the spot's first
            -- kind) - at once, without a rebuild, the same as a rebuild gives: Copper moved 12 yd and back, Copper harvested
            -- (an own node now), Copper filtered, Tin moved 12 yd and back; on the world map and the minimap
            local function PinOf(n) for icon in pairs(Reg()) do if icon.node == n then return icon end end end
            local function MiniOf(n) for icon in pairs(HBD_MINI.reg[REF] or {}) do if icon.node == n then return icon end end end
            -- what the pins are: first kind -> the others, on the world map and the minimap
            local function Groups()
                local out = {}
                for what, reg in pairs({ world = Reg(), mini = HBD_MINI.reg[REF] or {} }) do
                    for icon in pairs(reg) do
                        if icon.node and icon.mapID == HERE then
                            local names = {}
                            for _, o in ipairs(Kinds(icon) or {}) do names[#names + 1] = o.name end
                            table.sort(names)
                            out[#out + 1] = what .. ":" .. icon.node.name .. "(" .. tostring(icon.node.source) .. ")+" .. table.concat(names, ",")
                        end
                    end
                end
                table.sort(out)
                return table.concat(out, " ")
            end
            local cu, tin
            local function Pair()
                cu, tin = N("o1731", "Copper Vein", "ore", 0.50, 0.50, "questie"), N("o1732", "Tin Vein", "ore", 0.50, 0.50, "questie")
                ns.db.nodes[HERE] = { cu, tin }
                Stand(HERE, 0.50, 0.5005) Rebuild()
                Show(HERE) Done()
                assert(Count(HERE) == 1 and PinOf(cu) and Kinds(PinOf(cu)) and Kinds(PinOf(cu))[1] == tin, "test setup: one pin for Copper and Tin")
            end
            -- a change the usual way, then at once: the pins, no rebuild, and the same as a rebuild after it
            local function Change(what, node, want, check)
                local gen = State().gen
                ns.NotifyNodesChanged("update", HERE, node) advance(0.1)
                assert(State().gen == gen, what .. ": a rebuild")
                assert(Count(HERE) == want, ("%s: %d world map pins at once, want %d"):format(what, Count(HERE), want))
                if check then check(what) end
                local now = Groups()
                Rebuild() Done()
                assert(Groups() == now, ("%s: not what a rebuild gives - at once %s, rebuilt %s"):format(what, now, Groups()))
            end
            local function Alone(n)
                return function(what)
                    for _, pin in ipairs({ PinOf(n), MiniOf(n) }) do
                        assert(pin and not (Kinds(pin) and #Kinds(pin) > 0), ("%s: %s has no pin of its own"):format(what, n.name))
                    end
                end
            end
            local function Both(what) Alone(cu)(what) Alone(tin)(what) end
            -- 1. Copper, the spot's first kind, 12 yd away: two pins at once; back: one again, Copper first
            Pair()
            cu.x = 0.50 + 12 / 5000
            Change("Copper moved 12 yd", cu, 2, Both)
            cu.x = 0.50
            Change("Copper moved back", cu, 1, function(what)
                local pin = PinOf(cu)
                assert(pin and Kinds(pin) and Kinds(pin)[1] == tin and not PinOf(tin), what .. ": not one pin, Copper first")
                assert(MiniOf(cu) and Kinds(MiniOf(cu)) and Kinds(MiniOf(cu))[1] == tin, what .. ": the minimap pin is not the spot of both")
            end)
            -- 2. Copper harvested: an own node now (it never shares a spot) - Tin carries its spot alone, its colour Tin's
            profs[2][2], profs[2][3] = 110, 150 -- (Mining 110/150: Copper grey, Tin yellow)
            Pair()
            cu.source, cu.count = nil, cu.count + 1
            Change("Copper harvested", cu, 2, function(what)
                Both(what)
                assert(PinOf(tin).level == "yellow" and PinOf(cu).level ~= "yellow", what .. ": the pins' colours are not their own kinds'")
            end)
            -- 3. Copper filtered (a filter of its own, the usual word): Tin carries the spot alone
            Pair()
            local hide = ns.HiddenByProfession
            ns.HiddenByProfession = function(n) return n == cu or hide(n) end
            local ok3, err3 = pcall(Change, "Copper filtered", cu, 1, function(what)
                assert(PinOf(tin) and not PinOf(cu) and not (Kinds(PinOf(tin)) and #Kinds(PinOf(tin)) > 0), what .. ": Tin does not carry the spot alone")
                assert(MiniOf(tin) and not MiniOf(cu), what .. ": the minimap does not show Tin alone")
            end)
            ns.HiddenByProfession = hide
            assert(ok3, err3)
            -- 4. Tin, a kind sharing the spot, 12 yd away and back
            Pair()
            tin.x = 0.50 + 12 / 5000
            Change("Tin moved 12 yd", tin, 2, Both)
            tin.x = 0.50
            Change("Tin moved back", tin, 1, function(what)
                assert(PinOf(cu) and Kinds(PinOf(cu)) and Kinds(PinOf(cu))[1] == tin, what .. ": not one pin, Copper first")
            end)

        elseif part == "framesum" then
            -- Codex M3 (R1): every A1 entry point is in the frame's A1 work, a larger loop goes in portions. Codex' probe:
            -- the zone you are in open on the world map, 50 nodes, the profession filter 0.25 ms a call on the test's
            -- clock, a rebuild - every check counted, in portions (no frame over 2 ms); with the minimap pins off and on
            -- (then the zone you are in in portions too). /gcr perf on besides: HereBeDragons' refresh of the world map by
            -- a hook, the frame time, the time until complete; the hook goes with the end of the minute.
            local list = {}
            for i = 1, 50 do list[i] = N("o1618", "Peacebloom", "herb", 0.02 + (i % 10) * 0.09, 0.05 + math.floor(i / 10) * 0.09) end
            ns.db.nodes[HERE] = list
            local hide, checks = ns.HiddenByProfession, 0
            local function Probe(what, mini)
                ns.db.miniPinsHidden = (not mini) or nil
                Stand(HERE, 0.5, 0.5) Rebuild() Show(HERE) Done()
                assert(Count(HERE) == 50, ("%s, test setup: %d pins of 50"):format(what, Count(HERE)))
                ns.HiddenByProfession = function(n)
                    checks = checks + 1
                    fake = fake + 0.25
                    return hide(n)
                end
                ns.PinsPerf(true)
                checks = 0
                local ok, err = pcall(function() Rebuild() Done() end)
                ns.HiddenByProfession = hide
                if ns.PinsPerfStop then ns.PinsPerfStop() end
                assert(ok, err)
                local st = ns.PinsPerfStats()
                assert(checks >= 50, ("%s: %d checks of the filter, want 50 or more"):format(what, checks))
                assert(st.total >= checks * 0.25 - 1e-6, ("%s: the filter took %.2f ms, A1 counted %.2f ms (largest frame %.2f, %d over)")
                    :format(what, checks * 0.25, st.total, st.peak, st.over))
                assert(st.over == 0 and st.peak <= 2.0 + 1e-9, ("%s: largest frame %.2f ms, %d over 2 ms - not in portions"):format(what, st.peak, st.over))
                assert(st.frames >= 7, ("%s: %.2f ms of work in %d frames - not in portions"):format(what, st.total, st.frames))
                assert(Count(HERE) == 50 and State().complete, ("%s: %d pins after the rebuild, want 50"):format(what, Count(HERE)))
                if mini then
                    local _, zone = ns.MiniPinCounts()
                    assert(zone == 50, ("%s: %d minimap pins in the zone, want 50"):format(what, zone))
                end
            end
            Probe("the minimap pins off", false)
            Probe("the minimap pins on", true)
            -- /gcr perf on's other fields (the library's provider as HereBeDragons has it: RefreshAllData(fromOnShow))
            local keepProv = rawget(P, "worldmapProvider")
            local prov = {}
            function prov.RefreshAllData() fake = fake + 3 end
            local orig = prov.RefreshAllData
            P.worldmapProvider = prov
            local ok, err = pcall(function()
                ns.PinsPerf(true)
                assert(prov.RefreshAllData ~= orig, "perf on: no hook on HereBeDragons' refresh of the world map")
                Close() advance(1)
                Rebuild() -- (closed: the map's work waits for the opening)
                prov:RefreshAllData(true) -- (the map's own refresh when it opens, before our work)
                Show(HERE) advance(0.5) Done() -- (a frame goes by after the opening)
                local line = ns.PinsPerf()
                assert(line:find("HereBeDragons' refresh of the world map: 1 times, largest 3.00 ms, 3.0 ms in all, at the last opening 3.00 ms", 1, true),
                    "the refresh in the perf piece: " .. line)
                local st = ns.PinsPerfStats()
                local ft = st.frameTime
                assert(ft and ft.n > 0 and ft.max >= 3 - 1e-9 and ft.mapMax >= 3 - 1e-9, "the frame time: " .. line)
                assert(ft.open and ft.open >= 3 - 1e-9, "the frame of the opening: " .. line)
                assert(line:find("frame time: largest ", 1, true) and line:find("the frame of the last opening ", 1, true), "the frame time in the piece: " .. line)
                assert(st.doneMs and line:find("the last build complete after ", 1, true), "the time until complete: " .. line)
                -- the minute's end takes the hook away (Perf.lua)
                ns.Print = function() end
                ns.PerfCommand("on")
                assert(prov.RefreshAllData ~= orig, "/gcr perf on: no hook")
                ns.PerfCommand("off")
                ns.Print = keep.print
                assert(prov.RefreshAllData == orig, "/gcr perf off: the hook on HereBeDragons' refresh stayed")
            end)
            ns.Print = keep.print
            if ns.PinsPerfStop then ns.PinsPerfStop() end
            P.worldmapProvider = keepProv
            assert(ok, err)

        elseif part == "zonejob" then
            -- R1 (Codex M3): the zone you are in is built in portions (its minimap pins); the world map opened on another
            -- zone meanwhile stops only the world map's own work - the zone you are in is finished all the same
            local list = {}
            for i = 1, 50 do list[i] = N("o1618", "Peacebloom", "herb", 0.495 + (i % 10) * 0.001, 0.495 + math.floor(i / 10) * 0.002) end
            ns.db.nodes[HERE] = list
            ns.db.nodes[C] = { N("o1617", "Silverleaf", "herb", 0.40, 0.40) }
            Close() Stand(HERE, 0.5, 0.5) Rebuild()
            local _, zone0 = ns.MiniPinCounts()
            assert(zone0 == 50, ("test setup: %d minimap pins in the zone, want 50"):format(zone0))
            local hide = ns.HiddenByProfession
            ns.HiddenByProfession = function(n)
                fake = fake + 0.25 -- (the filter 0.25 ms a call: about 6 nodes a frame)
                return hide(n)
            end
            local ok, err = pcall(function()
                -- (the rebuild and its first portion: exactly at the rebuild's 0.3 s - the frame of the rebuild and the one after
                -- it; the mock makes a frame only when a timer runs, and timers of other steps can fall into a later 0.05 s)
                ns.NotifyNodesChanged() advance(0.3)
                local _, part1 = ns.MiniPinCounts()
                assert(part1 > 0 and part1 < 50, ("the zone's first portion: %d minimap pins of 50 - not in portions"):format(part1))
                Show(C) -- (the world map on another zone: another map, another generation of its own work)
                Done()
                advance(10)
                local _, zone = ns.MiniPinCounts()
                assert(zone == 50, ("the world map opened on another zone during the zone's portions: %d minimap pins of 50"):format(zone))
                assert(Count(C) == 1, "the world map's zone has not its pin")
            end)
            ns.HiddenByProfession = hide
            assert(ok, err)

        elseif part == "regroup3" then
            -- Codex R2-M4: after a single change every spot is what a full rebuild on the same data gives - its first kind and
            -- its other kinds, on the world map and the minimap. Codex' probe: Copper, Tin, Silver in this order at 0, 9 and
            -- 18 yd on a line (Copper carries Tin, Silver alone), Copper moved to 120 yd: Tin carries Silver, as a rebuild
            -- does it. Then random places (a fixed seed; 30 rounds, 10 nodes in 24 x 8 yd: many of them within 10 yd of each
            -- other): moved, harvested, filtered, back - each change against a rebuild.
            local function Key(n) return ("%s(%s)@%.4f,%.4f"):format(n.name, tostring(n.source), n.x, n.y) end
            local function Groups()
                local out = {}
                for what, reg in pairs({ world = Reg(), mini = HBD_MINI.reg[REF] or {} }) do
                    for icon in pairs(reg) do
                        if icon.node and icon.mapID == HERE then
                            local names = {}
                            for _, o in ipairs(Kinds(icon) or {}) do names[#names + 1] = Key(o) end
                            table.sort(names)
                            out[#out + 1] = what .. ":" .. Key(icon.node) .. "+" .. table.concat(names, ",")
                        end
                    end
                end
                table.sort(out)
                return table.concat(out, " ")
            end
            local function Build(list)
                ns.db.nodes[HERE] = list
                Stand(HERE, 0.50, 0.50) Rebuild()
                Show(HERE) Done()
            end
            local function Against(what)
                local now = Groups()
                Rebuild() Done()
                local rebuilt = Groups()
                assert(now == rebuilt, ("%s: not what a rebuild gives -\n  at once  %s\n  rebuilt  %s"):format(what, now, rebuilt))
            end
            local function Change(what, node)
                local gen = State().gen
                ns.NotifyNodesChanged("update", HERE, node) advance(0.1) Done()
                assert(State().gen == gen, what .. ": a rebuild")
                Against(what)
            end
            -- 1. Codex' probe
            local cu = N("o1731", "Copper Vein", "ore", 0.50, 0.50, "questie")
            local tin = N("o1732", "Tin Vein", "ore", 0.50 + 9 / 5000, 0.50, "questie")
            local ag = N("o1733", "Silver Vein", "ore", 0.50 + 18 / 5000, 0.50, "questie")
            Build({ cu, tin, ag })
            assert(Groups():find("world:" .. Key(cu) .. "+" .. Key(tin), 1, true), "test setup: Copper does not carry Tin: " .. Groups())
            cu.x = 0.50 + 120 / 5000
            Change("Copper moved to 120 yd", cu)
            assert(Groups():find("world:" .. Key(tin) .. "+" .. Key(ag), 1, true), "Copper moved to 120 yd: Tin does not carry Silver: " .. Groups())
            -- 2. random places, a fixed seed (a generator of its own: math.random stays as the other steps have it)
            local state = 20261129
            local function Rand()
                state = (state * 1103515245 + 12345) % 2147483648
                return state / 2147483648
            end
            local NAMES = { { "o1731", "Copper Vein" }, { "o1732", "Tin Vein" }, { "o1733", "Silver Vein" } }
            local hide, off = ns.HiddenByProfession, {}
            ns.HiddenByProfession = function(n) return off[n] or hide(n) end
            local ok, err = pcall(function()
                for round = 1, 30 do
                    local list = {}
                    for i = 1, 10 do
                        local k = NAMES[1 + math.floor(Rand() * 3)]
                        list[i] = N(k[1], k[2], "ore", 0.50 + (Rand() * 24 - 12) / 5000, 0.50 + (Rand() * 8 - 4) / 3333, "questie")
                    end
                    for k in pairs(off) do off[k] = nil end
                    Build(list)
                    for step = 1, 6 do
                        local n = list[1 + math.floor(Rand() * #list)]
                        local r = Rand()
                        local what
                        if r < 0.5 then
                            n.x = n.x + (Rand() * 30 - 15) / 5000
                            what = "moved"
                        elseif r < 0.65 then
                            n.source, n.count = nil, n.count + 1
                            what = "harvested"
                        elseif r < 0.85 then
                            off[n] = not off[n] or nil
                            what = off[n] and "filtered" or "unfiltered"
                        else
                            n.y = n.y + (Rand() * 30 - 15) / 3333
                            what = "moved north/south"
                        end
                        Change(("round %d, change %d: %s %s"):format(round, step, n.name, what), n)
                    end
                end
            end)
            ns.HiddenByProfession = hide
            assert(ok, err)

        elseif part == "teardown" then
            -- Codex R2-M2: what a rebuild lets go is taken down within the frame's 2 ms too - the old spots, the minimap
            -- pins. Codex' probe: the zone you are in with 50 minimap pins near you, the world map open on it, a rebuild;
            -- each call to the library that takes a minimap pin off 0.08 ms on the test's clock: every call counted, no
            -- frame over 2 ms (in portions), afterwards 50 minimap pins and 50 world map pins, none of them twice. The
            -- same with a zone change (the zone before's minimap pins)
            local list = {}
            for i = 1, 50 do list[i] = N("o1618", "Peacebloom", "herb", 0.495 + (i % 10) * 0.001, 0.495 + math.floor(i / 10) * 0.002) end
            ns.db.nodes[HERE] = list
            Stand(HERE, 0.5, 0.5) Rebuild()
            Show(HERE) Done()
            local near = ns.MiniPinCounts()
            assert(near == 50 and Count(HERE) == 50, ("test setup: %d minimap pins near you, %d on the world map - want 50/50"):format(near, Count(HERE)))
            local rem, calls = P.RemoveMinimapIcon, 0
            P.RemoveMinimapIcon = function(self, ref, ...)
                if ref == REF then
                    calls = calls + 1
                    fake = fake + 0.08
                end
                return rem(self, ref, ...)
            end
            local function Pool()
                local seen = {}
                for icon in pairs(HBD_MINI.reg[REF] or {}) do
                    assert(not seen[icon], "a minimap pin registered twice")
                    seen[icon] = true
                end
            end
            local ok, err = pcall(function()
                ns.PinsPerf(true)
                calls = 0
                Rebuild() Done() advance(2)
                local st = ns.PinsPerfStats()
                assert(calls >= 50, ("the rebuild took %d minimap pins off the library, want 50"):format(calls))
                assert(st.total >= calls * 0.08 - 1e-6, ("%d calls of 0.08 ms, A1 counted %.2f ms"):format(calls, st.total))
                assert(st.over == 0 and st.peak <= 2.0 + 1e-9, ("the rebuild's taking down: largest frame %.2f ms, %d over 2 ms - not in portions"):format(st.peak, st.over))
                assert(st.frames >= 3, ("%.2f ms in %d frames - not in portions"):format(st.total, st.frames))
                local n2, z2 = ns.MiniPinCounts()
                assert(n2 == 50 and z2 == 50 and Count(HERE) == 50 and State().complete,
                    ("after the rebuild: %d near, %d in the zone, %d on the world map, complete %s - want 50/50/50"):format(n2, z2, Count(HERE), tostring(State().complete)))
                Pool()
                -- a zone change on the same continent: the minimap pins of the zone before in portions too
                ns.PinsPerf(true)
                calls = 0
                Stand(A, 0.5, 0.5) advance(2)
                st = ns.PinsPerfStats()
                assert(calls >= 50 and st.over == 0 and st.peak <= 2.0 + 1e-9,
                    ("a zone change: %d minimap pins off, largest frame %.2f ms, %d over"):format(calls, st.peak, st.over))
                Stand(HERE, 0.5, 0.5) advance(2)
                n2, z2 = ns.MiniPinCounts()
                assert(n2 == 50 and z2 == 50, ("back in the zone: %d near, %d in the zone"):format(n2, z2))
                Pool()
            end)
            P.RemoveMinimapIcon = rem
            if ns.PinsPerfStop then ns.PinsPerfStop() end
            assert(ok, err)
            -- the world map from a dense zone to the continent and to another zone: none of ours on the continent at once
            -- (one call); the frames of the zone before go into the pool in portions too - each frame's work 0.02 ms on
            -- the test's clock (its Hide): 300 frames, 6 ms, no frame over 2 ms
            local big = {}
            for i = 1, 300 do big[i] = N("o1618", "Peacebloom", "herb", 0.02 + (i % 20) * 0.045, 0.02 + math.floor(i / 20) * 0.06) end
            ns.db.nodes[C] = big
            ns.db.nodes[D] = { N("o1617", "Silverleaf", "herb", 0.40, 0.40) }
            Show(C) Done()
            assert(Count(C) == 300, ("test setup: %d pins of 300"):format(Count(C)))
            local costly = {}
            local ok2, err2 = pcall(function()
                for _, to in ipairs({ CONTINENT, D }) do
                    if Count(C) == 0 then Show(C) Done() end
                    for icon in pairs(Reg()) do
                        costly[#costly + 1] = icon
                        icon.Hide = function(self)
                            fake = fake + 0.02
                            return getmetatable(self).__index(self, "Hide")(self)
                        end
                    end
                    ns.PinsPerf(true)
                    Show(to)
                    assert(Count(C) == 0, ("the world map on %d: %d pins of the zone before on it at once"):format(to, Count(C)))
                    Done() advance(2)
                    local st = ns.PinsPerfStats()
                    assert(st.total >= 300 * 0.02 - 1e-6, ("the world map on %d: the frames' work %.2f ms counted, want 6.00 or more"):format(to, st.total))
                    assert(st.over == 0 and st.peak <= 2.0 + 1e-9,
                        ("the world map on %d: largest frame %.2f ms, %d over 2 ms - the frames of the zone before not in portions"):format(to, st.peak, st.over))
                    assert(State().complete and State().free >= 300, ("the world map on %d: %d frames in the pool, complete %s"):format(to, State().free, tostring(State().complete)))
                    for _, icon in ipairs(costly) do rawset(icon, "Hide", nil) end
                    costly = {}
                end
                assert(Count(D) == 1, "the other zone has not its pin")
            end)
            for _, icon in ipairs(costly) do rawset(icon, "Hide", nil) end
            if ns.PinsPerfStop then ns.PinsPerfStop() end
            assert(ok2, err2)

        elseif part == "switch" then
            -- 0.2.6 (a player's wish, 30.11.2026): the nodes on the world map on / off by the key, the button on the world
            -- map, /gcr worldpins and the option - one switch. The map open: off in the same frame, on in portions within
            -- 2 ms; closed: no call to the library; the continent none; the minimap as it is; the option shows the state;
            -- right-click: the options on the map's page; no button where there is no map frame to put it on
            local list, near = {}, {}
            for i = 1, 60 do list[i] = N("o1618", "Peacebloom", "herb", 0.05 + (i % 10) * 0.09, 0.05 + math.floor(i / 10) * 0.15) end
            for i = 1, 20 do near[i] = N("o1617", "Silverleaf", "herb", 0.495 + (i % 5) * 0.001, 0.495 + math.floor(i / 5) * 0.002) end
            ns.db.nodes[C], ns.db.nodes[HERE] = list, near
            ns.db.worldPinsHidden = nil
            Close() Stand(HERE, 0.5, 0.5) Rebuild()
            Show(C) Done() advance(1) -- (after the opening's window: the switch's work is planned with the 2 ms)
            assert(Count(C) == 60, ("test setup: %d of 60 pins on the open map"):format(Count(C)))
            local _, mini0 = ns.MiniPinCounts()
            local b = ns.PinsWorldButton()
            assert(b, "no button on the world map")
            -- the option's box (the page "Map & minimap")
            local box
            for _, f in ipairs(H.allFrames or {}) do
                if f.__kind == "FontString" and f.__text == ns.L["Show nodes on the world map"] then
                    local p = f.__pts and (f.__pts.LEFT or f.__pts.TOPLEFT)
                    if p and p[1] and p[1].__kind == "CheckButton" then box = p[1] end
                end
            end
            assert(box, "test setup: the box of the option Show nodes on the world map")
            ns.OpenOptionsAt("map")
            local ok, err = pcall(function()
                cost.add = 0.13
                local ways = {
                    { "the key", function() Gathercraft_WorldPins() end },
                    { "the button", function() b.__scripts.OnClick(b, "LeftButton") end },
                    { "/gcr worldpins", function() SlashCmdList.GATHERCRAFT("worldpins") end },
                    { "the option", function() box:SetChecked(not box:GetChecked()) box.__scripts.OnClick(box) end },
                }
                for _, way in ipairs(ways) do
                    local what = way[1]
                    way[2]()
                    assert(ns.db.worldPinsHidden == true and Count(C) == 0, ("%s, off: %d pins on the open map in the same frame"):format(what, Count(C)))
                    assert(box:GetChecked() == false, what .. ", off: the option still shows on")
                    ns.PinsPerf(true)
                    way[2]()
                    assert(not ns.db.worldPinsHidden and box:GetChecked() == true, what .. ", on: the setting or the option does not say on")
                    Done()
                    local st = ns.PinsPerfStats()
                    assert(Count(C) == 60 and st.over == 0 and st.peak <= 2.0 + 1e-9 and st.frames >= 2,
                        ("%s, on: %d of 60 pins, %d frames, largest %.2f ms, %d over 2 ms"):format(what, Count(C), st.frames, st.peak, st.over))
                    local _, mini = ns.MiniPinCounts()
                    assert(mini == mini0, ("%s: %d minimap pins in the zone, before %d"):format(what, mini, mini0))
                end
                -- /gcr worldpins off / on: as said, twice the same stays
                SlashCmdList.GATHERCRAFT("worldpins off") SlashCmdList.GATHERCRAFT("worldpins off")
                assert(ns.db.worldPinsHidden == true and Count(C) == 0, "/gcr worldpins off twice: not off")
                SlashCmdList.GATHERCRAFT("worldpins on") SlashCmdList.GATHERCRAFT("worldpins on") Done()
                assert(not ns.db.worldPinsHidden and Count(C) == 60, "/gcr worldpins on twice: not on")
                -- the map closed: no call to the library; the next opening decides
                Close()
                local W = HBD_WORLD
                local calls = function() return (W.adds[REF] or 0) + (W.rmOne[REF] or 0) + (W.rmAll[REF] or 0) end
                local c0 = calls()
                Gathercraft_WorldPins()
                advance(1)
                assert(calls() == c0 and ns.db.worldPinsHidden == true, ("off with the map closed: %d calls to the library"):format(calls() - c0))
                Show(C)
                assert(Count(C) == 0, ("opened after off: %d pins at once"):format(Count(C)))
                Done() Close()
                c0 = calls()
                Gathercraft_WorldPins()
                advance(1)
                assert(calls() == c0 and not ns.db.worldPinsHidden, ("on with the map closed: %d calls to the library"):format(calls() - c0))
                Show(C) Done()
                assert(Count(C) == 60, ("opened after on: %d of 60 pins"):format(Count(C)))
                -- the continent: none, off and on
                Show(CONTINENT) Done()
                Gathercraft_WorldPins() Gathercraft_WorldPins() Done()
                assert(Count() == 0, ("the continent, off and on: %d of ours on it"):format(Count()))
                Show(C) Done()
                -- right-click: the options on the map's page
                ns.ShowOptionsSection("general")
                assert(not box.__parent.__shown, "test setup: the map's page still shown")
                b.__scripts.OnClick(b, "RightButton")
                assert(box.__parent.__shown and box:GetChecked() == true, "right-click: not the options on the map's page")
                -- no map frame to put it on: no button, no error
                assert(ns.PinsWorldButton({}) == false, "a button on a frame that is no map frame")
                -- (0.2.6-m1c, Codex' M1) only on the game's own world map: a working map frame of another addon in its
                -- place (OtherAddonMap: a frame, a canvas, a map ID, data providers) gets none, without an error
                local function MapLike(name)
                    local f = CreateFrame("Frame", nil, UIParent)
                    f.ScrollContainer = CreateFrame("Frame", nil, f)
                    f.GetMapID = function() return C end
                    f.AddDataProvider = function() end
                    f.GetName = function() return name end
                    return f
                end
                local other = MapLike("OtherAddonMap")
                other:Show()
                local okOther, made = pcall(ns.PinsWorldButton, other)
                assert(okOther and made == false, "a button on another addon's map frame (OtherAddonMap): " .. tostring(made))
                -- one that calls itself WorldMapFrame but is not the map the map library put its pins on: none either
                local keepProv = P.worldmapProvider
                P.worldmapProvider = { GetMap = function() return WorldMapFrame end }
                local twin = MapLike("WorldMapFrame")
                local okTwin, madeTwin = pcall(ns.PinsWorldButton, twin)
                P.worldmapProvider = keepProv
                assert(okTwin and madeTwin == false, "a button on a frame named WorldMapFrame that is not the library's map: " .. tostring(madeTwin))
                -- the game's map hidden, another addon's own window shown: no button on that window
                Close()
                local window = MapLike("OpenMapLikeWindow")
                window:Show()
                assert(GathercraftWorldPinsButton == b and b.__parent == WorldMapFrame, "the button is not the one on the game's world map")
                for _, f in ipairs(H.allFrames or {}) do
                    assert(not (f.__kind == "Button" and f.__parent == window), "a button on another addon's own window")
                end
                -- the game's own map (as the tests' map: its name, a map canvas): a button as before
                local mine = ns.PinsWorldButton(WorldMapFrame)
                assert(mine and mine.__parent == WorldMapFrame, "no button on the game's own world map")
                Show(C) Done()
            end)
            cost.add = 0
            ns.db.worldPinsHidden = nil
            if ns.ToggleOptions then ns.ToggleOptions() end -- (the options window closed again)
            assert(ok, err)

        elseif part == "cost" then
            -- R3 (cost per pin): /gcr perf counts what the pins of a build cost, by part; a pin its build gives colour and
            -- alpha is not coloured a second time by its show hook; a pin taken again, or one from the pool, with the same
            -- look keeps it - size, icon, ring set only for another look (another pin size: anew, another icon: anew). The
            -- library and the map's canvas as in the game: a pin registered is shown at once (its show hook runs)
            Show(CONTINENT) Done() Close() -- (none of ours registered before the canvas is there)
            local cv = H.Canvas("none")
            local list, mine = {}, {}
            for i = 1, 50 do
                list[i] = N("o1618", "Peacebloom", "herb", 0.05 + (i % 10) * 0.09, 0.05 + math.floor(i / 10) * 0.18)
                mine[list[i]] = true
            end
            ns.db.nodes[C] = list
            local glows, size, allPins = 0, ns.db.pinSize, ns.db.allGatherPins
            local ok, err = pcall(function()
                ns.PlanGlowFor = function(n)
                    if mine[n] then glows = glows + 1 end
                    return nil
                end
                ns.PinsPerf(true)
                cv.Open(C) NextFrame() -- (50 pins, no time on the test's clock: all of them in the opening's first portion, the frame after it)
                assert(Count(C) == 50, ("test setup: %d of 50 pins in the opening's first portion"):format(Count(C)))
                -- the colour passes of a pin: its ring's colour (Tint, when it has a ring) and its alpha (SetAlpha) ask the
                -- plan run once each
                local one
                for icon in pairs(Reg()) do one = icon break end
                local k = (one.ring and one.ring:IsShown()) and 2 or 1
                assert(glows == 50 * k, ("50 pins built: %d colour passes, want %d - colour and alpha once a pin (the show hook a second time?)"):format(glows, 50 * k))
                Done()
                local st = ns.PinsPerfStats()
                local c = st.cost
                assert(c and c.n == 50, ("the pins made: %s counted, want 50"):format(tostring(c and c.n)))
                local line = ns.PinsPerf()
                assert(line:find("the pins made: 50 pins, ", 1, true), "the perf piece without the pins made: " .. line)
                -- a rebuild with the map open, nothing changed: every pin taken again with its look
                ns.PinsPerf(true)
                Rebuild() Done()
                st = ns.PinsPerfStats()
                assert(st.cost.n == 50 and st.cost.same == 50,
                    ("a rebuild without a change: %d pins taken again, %d of them with their look kept - want 50, 50"):format(st.cost.n, st.cost.same))
                -- another pin size: every look anew, the new size on every pin
                ns.db.pinSize = 21
                ns.PinsPerf(true)
                Rebuild() Done()
                st = ns.PinsPerfStats()
                local sized = 0
                for icon in pairs(Reg()) do if icon.node and mine[icon.node] and icon:GetWidth() == 21 then sized = sized + 1 end end
                assert(st.cost.same == 0 and sized == 50, ("the pin size 21: %d looks kept, %d of 50 pins 21 wide"):format(st.cost.same, sized))
                ns.db.pinSize = size
                Rebuild() Done()
                -- the frames into the pool, then another type (another icon - these nodes have no item): a frame from the
                -- pool gets the new icon
                local herbIcon = rawget(one.icon, "__tex")
                cv.Open(CONTINENT) Done()
                local other = {}
                for i = 1, 50 do other[i] = N("o1731", "Copper Vein", "ore", 0.05 + (i % 10) * 0.09, 0.05 + math.floor(i / 10) * 0.18) end
                ns.db.nodes[C] = other
                ns.db.allGatherPins = true -- (whatever the professions of the test's player: every ore shown)
                Rebuild()
                cv.Open(C) Done()
                local ores, wrong = 0, 0
                for icon in pairs(Reg()) do
                    if icon.node and icon.node.type == "ore" then
                        ores = ores + 1
                        if rawget(icon.icon, "__tex") == herbIcon then wrong = wrong + 1 end
                    end
                end
                assert(ores == 50 and wrong == 0 and herbIcon ~= nil, ("another type from the pool: %d of 50 ore pins, %d with the herb's icon"):format(ores, wrong))
            end)
            ns.PlanGlowFor = keep.glow
            cv.Restore()
            ns.db.pinSize, ns.db.allGatherPins = size, allPins
            if ns.PinsPerfStop then ns.PinsPerfStop() end
            assert(ok, err)

        elseif part == "window" then
            -- R3, Sven's decision of 29.11. (variant B): after the opening of the world map, or another map on the open
            -- one, the world map's work may take up to 6 ms of a frame for 0.5 s (planned to 5.5 ms), then 2 ms again;
            -- all other work keeps its 2 ms - a filter (a rebuild, also one within the window: it ends it), an import in
            -- the background, the zone you are in and its minimap pins. 600 pins, each registration 0.13 ms on the test's
            -- clock (Sven's 890 pins live: 116.8 ms of work), 60 frames a second; /gcr perf counts the window apart.
            local fps = C_Timer.NewTicker(1 / 60, function() end)
            local madd, mcalls = P.AddMinimapIconMap, {}
            local wadd0 = P.AddWorldMapIconMap
            local ok, err = pcall(function()
                local function Frames(limit)
                    for _ = 1, limit or 600 do
                        if State().complete then return end
                        advance(1 / 60)
                    end
                end
                local function Field(n, x0, y0)
                    local l = {}
                    for i = 1, n do l[i] = N("o1618", "Peacebloom", "herb", x0 + (i % 30) * 0.03, y0 + math.floor(i / 30) * 0.03) end
                    return l
                end
                ns.db.nodes[C] = Field(600, 0.01, 0.01)
                ns.db.nodes[D] = Field(600, 0.02, 0.02)
                ns.db.chestsHidden = true
                Show(CONTINENT) Done() Close()
                cost.add = 0.13
                -- 1. the opening of a dense map: in the window, complete within its 0.5 s
                ns.PinsPerf(true)
                Show(C) Frames()
                local st = ns.PinsPerfStats()
                local w = st.win or { frames = 0, peak = 0, over = 0, total = 0 } -- (before R3 there is no window)
                assert(Count(C) == 600 and State().complete, ("the opening: %d of 600 pins"):format(Count(C)))
                assert(st.doneIn and st.doneIn <= 0.5 + 1e-9,
                    ("the opening: 600 pins (78 ms of work) complete after %s s, want 0.5 s or less (the window: %d frames, largest %.2f ms)"):format(
                        tostring(st.doneIn and ("%.3f"):format(st.doneIn)), w.frames, w.peak))
                assert(w.frames >= 2 and w.peak > 2.0 and w.peak <= 6.0 + 1e-9 and w.over == 0,
                    ("the opening's window: %d frames, largest %.2f ms, %d over 6 ms - want more than 2 ms, at most 6"):format(w.frames, w.peak, w.over))
                assert(st.peak <= 2.0 + 1e-9 and st.over == 0, ("the opening, frames after the window: largest %.2f ms, %d over 2 ms"):format(st.peak, st.over))
                local line = ns.PinsPerf()
                assert(line:find("the opening's window: " .. w.frames .. " frames, largest ", 1, true) and line:find("(limit 6.0 for 0.5 s)", 1, true),
                    "the perf piece without the window: " .. line)
                -- 2. a filter on the open map after the window: 300 chests come, at 2 ms, no frame of a window
                advance(1)
                local chests = {}
                for i = 1, 300 do chests[i] = N("o2843", "Battered Chest", "chest", 0.015 + (i % 30) * 0.03, 0.015 + math.floor(i / 30) * 0.03) end
                for _, n in ipairs(chests) do table.insert(ns.db.nodes[C], n) end
                ns.PinsPerf(true)
                ns.db.chestsHidden = nil
                ns.NotifyNodesChanged() advance(0.3) Frames()
                st = ns.PinsPerfStats()
                assert(Count(C) == 900 and st.win.frames == 0 and st.peak <= 2.0 + 1e-9 and st.over == 0,
                    ("chests on, the map open: %d of 900 pins, %d frames of a window, largest %.2f ms, %d over 2 ms"):format(Count(C), st.win.frames, st.peak, st.over))
                assert(st.doneFrames and st.doneFrames >= 20, ("chests on: 300 pins (39 ms) in %s frames - not at 2 ms"):format(tostring(st.doneFrames)))
                -- 3. a rebuild within the window ends it: the map opened again, the chest box off at once
                Close()
                ns.db.chestsHidden = true
                ns.NotifyNodesChanged()
                Show(C) -- (the rebuild asked for is done at the opening: then the window)
                advance(0.1)
                ns.db.chestsHidden = nil
                ns.NotifyNodesChanged() advance(0.3) -- (the rebuild, 0.4 s after the opening)
                ns.PinsPerf(true)
                Frames()
                st = ns.PinsPerfStats()
                assert(Count(C) == 900 and st.win.frames == 0 and st.peak <= 2.0 + 1e-9 and st.over == 0,
                    ("a rebuild within the window: %d of 900 pins, then %d frames of a window, largest %.2f ms, %d over 2 ms"):format(Count(C), st.win.frames, st.peak, st.over))
                -- 4. another map on the open one: a window of its own
                advance(1)
                ns.PinsPerf(true)
                Show(D) Frames()
                st = ns.PinsPerfStats()
                assert(Count(D) == 600 and st.doneIn and st.doneIn <= 0.5 + 1e-9 and st.win.frames >= 2 and st.win.peak <= 6.0 + 1e-9 and st.win.over == 0,
                    ("another map on the open one: %d of 600 pins, complete after %s s, window %d frames, largest %.2f ms, %d over"):format(
                        Count(D), tostring(st.doneIn), st.win.frames, st.win.peak, st.win.over))
                -- (0.2.6-m1c, Codex R4-M2 of round 5) a control clock of the test's own: the registrations of each frame, by
                -- the test's 0.13 ms each - the ones of the import apart; Gathercraft's own count is checked beside it
                local wadd = P.AddWorldMapIconMap
                local reg = {}
                local lateNodes = {}
                P.AddWorldMapIconMap = function(self, ref, icon, ...)
                    if ref == REF then
                        local at = GetTime()
                        local r = reg[at]
                        if not r then r = { all = 0, late = 0 } reg[at] = r end
                        r.all = r.all + 1
                        if icon and icon.node and lateNodes[icon.node] then r.late = r.late + 1 end
                    end
                    return wadd(self, ref, icon, ...)
                end
                -- every frame with a registration of the import: at most 2 ms by the control clock; returns the frames
                -- with work of the opening and the frames with the import's
                local function Control(what)
                    local open, late, lateMs = 0, 0, 0
                    for _, r in pairs(reg) do
                        local ms = r.all * 0.13
                        if r.late > 0 then
                            late = late + 1
                            if ms > lateMs then lateMs = ms end
                            assert(ms <= 2.0 + 1e-9, ("%s: a frame with the import's pins takes %.2f ms by the control clock (%d pins, %d of the import)"):format(what, ms, r.all, r.late))
                        else
                            open = open + 1
                            assert(ms <= 6.0 + 1e-9, ("%s: a frame of the opening takes %.2f ms by the control clock"):format(what, ms))
                        end
                    end
                    return open, late, lateMs
                end
                -- 4b. Codex R4-M2: an import that comes within the window, the map's own build done - its work at 2 ms, not
                -- counted as the window's
                Close()
                ns.db.nodes[D] = Field(600, 0.02, 0.02)
                ns.db.nodes[A] = {}
                Show(A) Frames() Close() -- (another map first: D opened cold)
                local openAt = GetTime()
                Show(D) Frames()
                assert(Count(D) == 600 and State().complete, ("R4-M2, test setup: %d of 600 pins of D"):format(Count(D)))
                advance(1 / 60)
                assert(GetTime() - openAt < 0.5, ("R4-M2, test setup: the build of D took %.2f s, the window is over"):format(GetTime() - openAt))
                local late200 = Field(200, 0.025, 0.025)
                for _, n in ipairs(late200) do table.insert(ns.db.nodes[D], n) lateNodes[n] = true end
                wipe(reg)
                ns.PinsPerf(true)
                ns.PinsZoneReady(D) Frames()
                st = ns.PinsPerfStats()
                assert(Count(D) == 800 and st.win.frames == 0 and st.peak <= 2.0 + 1e-9 and st.over == 0,
                    ("R4-M2, an import within the window: %d of 800 pins, %d frames counted as the window's (largest %.2f ms), largest frame %.2f ms, %d over 2 ms"):format(
                        Count(D), st.win.frames, st.win.peak, st.peak, st.over))
                assert(st.builds >= 200 and st.frames >= 10, ("R4-M2, an import within the window: %d pins built in %d frames - not in portions of 2 ms"):format(st.builds, st.frames))
                local o4b, l4b = Control("R4-M2, an import after the build, within the window")
                assert(o4b == 0 and l4b >= 13, ("R4-M2, an import after the build: %d frames of the opening, %d of the import by the control clock"):format(o4b, l4b))
                -- 4c. (0.2.6-m1c, Codex R4-M2 of round 5) the import comes WHILE the opening builds: D with 600 pins, at 505
                -- seen 200 more come and the zone's word - the opening's work stays bound to the 600 it found; the 200 are
                -- built at 2 ms by the control clock and by Gathercraft's count, not counted as the window's
                Close()
                ns.db.nodes[D] = Field(600, 0.02, 0.02)
                Show(A) Frames() Close() -- (another map first: D opened cold)
                wipe(reg) wipe(lateNodes)
                ns.PinsPerf(true)
                openAt = GetTime()
                Show(D)
                for _ = 1, 600 do
                    if Count(D) >= 505 then break end
                    advance(1 / 60)
                end
                local seen = Count(D)
                assert(seen >= 505 and seen < 600 and GetTime() - openAt < 0.5,
                    ("R4-M2 4c, test setup: %d of 600 seen after %.2f s - want 505 or more, not all, within the window"):format(seen, GetTime() - openAt))
                late200 = Field(200, 0.025, 0.025)
                for _, n in ipairs(late200) do table.insert(ns.db.nodes[D], n) lateNodes[n] = true end
                ns.PinsZoneReady(D) Frames()
                st = ns.PinsPerfStats()
                assert(Count(D) == 800 and State().complete, ("R4-M2 4c, an import while the opening builds: %d of 800 pins"):format(Count(D)))
                local o4c, l4c, lms = Control("R4-M2 4c, an import while the opening builds")
                assert(l4c >= 13, ("R4-M2 4c: the import's 200 pins in %d frames - not in portions of 2 ms"):format(l4c))
                assert(st.peak <= 2.0 + 1e-9 and st.over == 0 and st.win.peak <= 6.0 + 1e-9 and st.win.over == 0,
                    ("R4-M2 4c: normal frames largest %.2f ms (%d over 2), the window's largest %.2f ms (%d over 6)"):format(st.peak, st.over, st.win.peak, st.win.over))
                assert(st.win.frames <= o4c + 1, ("R4-M2 4c: %d frames counted as the window's, the opening had work in %d - the import's frames counted as the window's"):format(
                    st.win.frames, o4c))
                P.AddWorldMapIconMap = wadd
                -- 5. an import in the background, the map open, after the window: at 2 ms
                ns.db.nodes[D] = Field(600, 0.02, 0.02)
                ns.NotifyNodesChanged() advance(0.3) Frames()
                advance(1)
                for _, n in ipairs(Field(200, 0.025, 0.025)) do table.insert(ns.db.nodes[D], n) end
                ns.PinsPerf(true)
                ns.PinsZoneReady(D) Frames()
                st = ns.PinsPerfStats()
                assert(Count(D) == 800 and st.win.frames == 0 and st.peak <= 2.0 + 1e-9 and st.over == 0,
                    ("an import, the map open: %d of 800 pins, %d frames of a window, largest %.2f ms, %d over 2 ms"):format(Count(D), st.win.frames, st.peak, st.over))
                -- 6. the zone you are in: into a zone with 120 nodes near you, the map opened while its minimap pins (0.08 ms
                -- each on the test's clock) are made - they keep the 2 ms in the window too
                Close()
                ns.db.nodes[HERE] = {}
                for i = 1, 120 do ns.db.nodes[HERE][i] = N("o1617", "Silverleaf", "herb", 0.495 + (i % 12) * 0.001, 0.495 + math.floor(i / 12) * 0.001) end
                Stand(A, 0.5, 0.5)
                P.AddMinimapIconMap = function(self, ref, ...)
                    if ref == REF then
                        fake = fake + 0.08
                        local at = GetTime()
                        mcalls[at] = (mcalls[at] or 0) + 1
                    end
                    return madd(self, ref, ...)
                end
                player.map, player.x, player.y = HERE, 0.5, 0.5
                fire("ZONE_CHANGED_NEW_AREA")
                for _ = 1, 120 do
                    if next(mcalls) then break end
                    advance(1 / 60)
                end
                assert(next(mcalls), "the zone you are in: no minimap pin made within 2 s")
                local openAt = GetTime()
                Show(C)
                for _ = 1, 120 do advance(1 / 60) end
                local most, total, inWindow = 0, 0, 0
                for at, k in pairs(mcalls) do
                    total = total + k
                    if at >= openAt and at < openAt + 0.5 then -- (the frame of the opening with it)
                        inWindow = inWindow + k
                        if k > most then most = k end
                    end
                end
                -- (0.2.6-m3) 26 or more: more than one frame's worth at 2 ms (25 pins) is left for the window. It was 50 -
                -- but how many pins are made BEFORE the opening depends on the mock: it calls the frame scripts at every
                -- timer's time, and the tickers earlier steps of a whole run left behind fall into the one frame before
                -- the opening as they happen to (three calls there with 19 pins each, seen in the whole run of 0.2.6-m3;
                -- alone, and in the whole run of 0.2.6-m2, one or two). Each call keeps its 2 ms - that is what counts.
                assert(total >= 120 and inWindow >= 26, ("the zone you are in: %d minimap pins registered, %d of them in the opening's window - want 120, 26 or more"):format(total, inWindow))
                assert(most * 0.08 <= 2.0 + 0.08 + 1e-9, ("the zone you are in, in the opening's window: %d minimap pins in one frame (%.2f ms) - not at 2 ms"):format(most, most * 0.08))
            end)
            P.AddMinimapIconMap = madd
            P.AddWorldMapIconMap = wadd0
            fps:Cancel()
            cost.add = 0
            ns.db.chestsHidden = keep.chests
            if ns.PinsPerfStop then ns.PinsPerfStop() end
            assert(ok, err)

        elseif part == "keep" then
            -- Codex R3-M1: a rebuild of the map shown keeps the pins still to be seen as they are - no Hide for them, no
            -- call to the library, the new build takes each one again where it is; what is not to be seen any more is
            -- hidden in the frame of the rebuild, before it is drawn. Codex' probe: 300 Peacebloom pins on the map shown,
            -- the chest box switched, each Hide 0.02 ms on the test's clock: no Hide, no frame over 2 ms, the same 300
            -- registrations. The map closed: the first opening after the switch shows them at once, before any work.
            Show(CONTINENT) Done() Close() -- (none of ours registered before the canvas is there)
            Stand(HERE, 0.5, 0.5)
            local c = H.Canvas("none")
            local hid, costly = {}, {}
            local ok, err = pcall(function()
                local herbs, chests, list = {}, {}, {}
                for i = 1, 300 do herbs[i] = N("o1618", "Peacebloom", "herb", 0.02 + (i % 20) * 0.045, 0.02 + math.floor(i / 20) * 0.06) list[i] = herbs[i] end
                ns.db.nodes[C] = list
                ns.db.chestsHidden = nil
                c.Open(C) Done()
                assert(c.Count(herbs) == 300, ("test setup: %d of 300 herbs seen"):format(c.Count(herbs)))
                -- every Hide of a registered pin costs 0.02 ms on the test's clock and is written down
                local function Costly()
                    for icon in pairs(c.reg) do
                        if not costly[icon] then
                            costly[icon] = true
                            icon.Hide = function(self)
                                hid[self] = (hid[self] or 0) + 1
                                fake = fake + 0.02
                                return getmetatable(self).__index(self, "Hide")(self)
                            end
                        end
                    end
                end
                local function HidOf(nodes)
                    local want, k = {}, 0
                    for _, n in ipairs(nodes) do want[n] = true end
                    for icon, times in pairs(hid) do if icon.node and want[icon.node] then k = k + times end end
                    return k
                end
                local function Regs()
                    local s, k = {}, 0
                    for icon in pairs(c.reg) do s[icon], k = true, k + 1 end
                    return s, k
                end
                -- 1. the map open: the chest box off, and on again (no chest on the map: every herb is still to be seen)
                for _, off in ipairs({ true, false }) do
                    local what = off and "chests off" or "chests on"
                    Costly()
                    wipe(hid)
                    local before = Regs()
                    local adds, rems = c.calls.add, c.calls.rem
                    ns.PinsPerf(true)
                    ns.db.chestsHidden = off or nil
                    ns.NotifyNodesChanged() advance(0.3) -- (the rebuild and its frame)
                    assert(c.Count(herbs) == 300, ("%s, the map open: %d of 300 herbs seen in the frame of the rebuild"):format(what, c.Count(herbs)))
                    Done() advance(2)
                    local st = ns.PinsPerfStats()
                    assert(HidOf(herbs) == 0, ("%s, the map open: %d Hide calls for the 300 herbs still to be seen, want none"):format(what, HidOf(herbs)))
                    assert(st.over == 0 and st.peak <= 2.0 + 1e-9, ("%s, the map open: largest frame %.2f ms, %d over 2 ms"):format(what, st.peak, st.over))
                    local after, k = Regs()
                    for icon in pairs(before) do assert(after[icon], what .. ", the map open: a herb's registration went") end
                    assert(k == 300 and c.calls.add == adds and c.calls.rem == rems,
                        ("%s, the map open: %d registrations, %d calls to register, %d to take off - want 300, none, none"):format(what, k, c.calls.add - adds, c.calls.rem - rems))
                    assert(c.Count(herbs) == 300 and State().complete, ("%s, the map open: %d of 300 herbs seen at the end"):format(what, c.Count(herbs)))
                end
                -- 2. what is not to be seen any more goes in the frame of the rebuild: 20 chests among them, chests off
                for i = 1, 20 do chests[i] = N("o2843", "Battered Chest", "chest", 0.04 + i * 0.045, 0.97) list[#list + 1] = chests[i] end
                ns.NotifyNodesChanged() advance(1) Done()
                assert(c.Count(chests) == 20 and c.Count(herbs) == 300, ("test setup: %d of 20 chests, %d of 300 herbs seen"):format(c.Count(chests), c.Count(herbs)))
                Costly()
                wipe(hid)
                ns.PinsPerf(true)
                ns.db.chestsHidden = true
                ns.NotifyNodesChanged() advance(0.3)
                assert(c.Count(chests) == 0, ("chests off, the map open: %d of 20 chests seen in the frame of the rebuild, want none"):format(c.Count(chests)))
                assert(c.Count(herbs) == 300, ("chests off, the map open: %d of 300 herbs seen in the frame of the rebuild"):format(c.Count(herbs)))
                Done() advance(2)
                local st = ns.PinsPerfStats()
                assert(HidOf(herbs) == 0 and st.over == 0, ("chests off with 20 chests: %d Hide calls for herbs, %d frames over 2 ms"):format(HidOf(herbs), st.over))
                for icon in pairs(c.reg) do assert(icon.node and icon.node.type ~= "chest", "a chest still registered at the end") end
                assert(c.Count(herbs) == 300 and c.Count(chests) == 0, "chests off: not the 300 herbs alone at the end")
                -- 3. a bigger change takes a node away and moves another: their pins go in the frame of the rebuild, the
                -- other 298 stay as they are
                local gone, moved = herbs[5], herbs[6]
                local oldX = moved.x
                for i = #list, 1, -1 do if list[i] == gone then table.remove(list, i) end end
                moved.x = moved.x + 0.01
                -- (the moved one's pin seen where it was: its frame registered there; the build may place it anew at once)
                local function SeenWhere(n, x)
                    for icon in pairs(c.acq) do
                        if icon.node == n and icon.regX == x and c.Seen(n) then return true end
                    end
                    return false
                end
                local others = {}
                for _, n in ipairs(herbs) do if n ~= gone and n ~= moved then others[#others + 1] = n end end
                Costly()
                wipe(hid)
                ns.NotifyNodesChanged() advance(0.3)
                assert(not c.Seen(gone) and not SeenWhere(moved, oldX), ("a node gone, one moved: in the frame of the rebuild the gone one seen %s, the moved one's pin seen where it was %s"):format(tostring(c.Seen(gone)), tostring(SeenWhere(moved, oldX))))
                assert(c.Count(others) == 298, ("a node gone, one moved: %d of the other 298 seen in the frame of the rebuild"):format(c.Count(others)))
                Done() advance(2)
                assert(SeenWhere(moved, moved.x) and not c.Seen(gone) and c.Count(others) == 298 and HidOf(others) == 0,
                    ("a node gone, one moved, at the end: moved seen %s, gone seen %s, %d of 298 others seen, %d Hide calls for them"):format(
                        tostring(c.Seen(moved)), tostring(c.Seen(gone)), c.Count(others), HidOf(others)))
                -- 4. the map closed: the chest box on, the first opening shows the herbs at once - before any work of ours -,
                -- the chests with the work; off again: the herbs at once, no chest
                c.Close()
                ns.db.chestsHidden = nil
                ns.NotifyNodesChanged() advance(1)
                c.Open(C) NextFrame() -- (karte2, Codex M1: the opening's first portion in the frame after it)
                assert(c.Count(others) == 298 and c.Seen(moved),
                    ("chests on with the map closed, the first opening before any work: %d of 299 herbs seen"):format(c.Count(others) + (c.Seen(moved) and 1 or 0)))
                Done()
                assert(c.Count(chests) == 20 and c.Count(others) == 298, ("chests on with the map closed, after the opening's work: %d of 20 chests, %d of 298 herbs"):format(c.Count(chests), c.Count(others)))
                c.Close()
                ns.db.chestsHidden = true
                ns.NotifyNodesChanged() advance(1)
                c.Open(C) NextFrame() -- (karte2, Codex M1: the opening's first portion in the frame after it)
                assert(c.Count(others) == 298 and c.Count(chests) == 0,
                    ("chests off with the map closed, the first opening before any work: %d of 298 herbs, %d chests seen"):format(c.Count(others), c.Count(chests)))
                Done()
                assert(c.Count(others) == 298 and c.Count(chests) == 0, "chests off with the map closed: not the herbs alone after the work")
                -- 5. the check in the frame's budget, as Codex' probe M3 (R1): the filter 0.25 ms a call on the test's clock
                -- (the Hide calls cost nothing here, as there): 50 herbs and 5 chests shown, the chest box off with the map
                -- open - no frame over 2 ms, no chest seen in the frame of the rebuild, all 50 herbs seen at the end
                for icon in pairs(costly) do rawset(icon, "Hide", nil) end
                costly = {}
                local few, box = {}, {}
                for i = 1, 50 do few[i] = N("o1618", "Peacebloom", "herb", 0.05 + (i % 10) * 0.09, 0.05 + math.floor(i / 10) * 0.18) end
                for i = 1, 5 do box[i] = N("o2843", "Battered Chest", "chest", 0.10 + i * 0.15, 0.97) end
                local l2 = {}
                for _, n in ipairs(few) do l2[#l2 + 1] = n end
                for _, n in ipairs(box) do l2[#l2 + 1] = n end
                ns.db.nodes[C] = l2
                ns.db.chestsHidden = nil
                c.Open(C) ns.NotifyNodesChanged() advance(1) Done() -- (the nodes of before off the map: a rebuild)
                assert(c.Count(few) == 50 and c.Count(box) == 5, ("the check in the budget, test setup: %d of 50 herbs, %d of 5 chests"):format(c.Count(few), c.Count(box)))
                local filter, checks = ns.HiddenByProfession, 0
                ns.HiddenByProfession = function(n)
                    checks = checks + 1
                    fake = fake + 0.25
                    return filter(n)
                end
                local ok5, err5 = pcall(function()
                    ns.PinsPerf(true)
                    ns.db.chestsHidden = true
                    ns.NotifyNodesChanged() advance(0.3)
                    assert(c.Count(box) == 0, ("the check in the budget: %d chests seen in the frame of the rebuild"):format(c.Count(box)))
                    Done() advance(2)
                    local st5 = ns.PinsPerfStats()
                    assert(st5.over == 0 and st5.peak <= 2.0 + 1e-9, ("the check in the budget: largest frame %.2f ms, %d over 2 ms (%d filter checks)"):format(st5.peak, st5.over, checks))
                    assert(c.Count(few) == 50 and c.Count(box) == 0, ("the check in the budget, at the end: %d of 50 herbs, %d chests seen"):format(c.Count(few), c.Count(box)))
                end)
                ns.HiddenByProfession = filter
                assert(ok5, err5)
                -- 6. Codex R4-M1: the filters looked at only for the kind whose filters changed. 300 herbs shown, only the
                -- chest box switched, each Hide 0.02 ms and each call of the (unchanged) profession filter 0.01 ms: all 300
                -- seen in the frame of the rebuild, no Hide, no frame over 2 ms; with 20 chests shown and the chest box
                -- off, the chests go in the frame of the rebuild and the herbs stay
                local h6, ch6, l6 = {}, {}, {}
                for i = 1, 300 do h6[i] = N("o1618", "Peacebloom", "herb", 0.02 + (i % 20) * 0.045, 0.02 + math.floor(i / 20) * 0.06) l6[i] = h6[i] end
                for i = 1, 20 do ch6[i] = N("o2843", "Battered Chest", "chest", 0.04 + i * 0.045, 0.97) end
                ns.db.nodes[C] = l6
                ns.db.chestsHidden = nil
                c.Open(C) ns.NotifyNodesChanged() advance(1) Done()
                assert(c.Count(h6) == 300, ("R4-M1, test setup: %d of 300 herbs seen"):format(c.Count(h6)))
                local filter6, checks6 = ns.HiddenByProfession, 0
                ns.HiddenByProfession = function(n)
                    checks6 = checks6 + 1
                    fake = fake + 0.01
                    return filter6(n)
                end
                local ok6, err6 = pcall(function()
                    for _, off in ipairs({ true, false }) do
                        local what = off and "chests off" or "chests on"
                        Costly()
                        wipe(hid)
                        ns.PinsPerf(true)
                        ns.db.chestsHidden = off or nil
                        ns.NotifyNodesChanged() advance(0.3)
                        assert(c.Count(h6) == 300 and HidOf(h6) == 0,
                            ("R4-M1, %s, the filter 0.01 ms a call: %d of 300 herbs seen in the frame of the rebuild, %d of them hidden"):format(what, c.Count(h6), HidOf(h6)))
                        Done() advance(2)
                        local st6 = ns.PinsPerfStats()
                        assert(st6.over == 0 and st6.peak <= 2.0 + 1e-9 and HidOf(h6) == 0 and c.Count(h6) == 300,
                            ("R4-M1, %s: largest frame %.2f ms, %d over 2 ms, %d herbs hidden, %d of 300 seen (%d filter calls)"):format(what, st6.peak, st6.over, HidOf(h6), c.Count(h6), checks6))
                    end
                    -- the opposite case: chests that are not wanted any more go in the frame of the rebuild
                    for _, n in ipairs(ch6) do l6[#l6 + 1] = n end
                    ns.NotifyNodesChanged() advance(1) Done()
                    assert(c.Count(ch6) == 20, ("R4-M1, test setup: %d of 20 chests seen"):format(c.Count(ch6)))
                    Costly()
                    wipe(hid)
                    ns.PinsPerf(true)
                    ns.db.chestsHidden = true
                    ns.NotifyNodesChanged() advance(0.3)
                    assert(c.Count(ch6) == 0 and c.Count(h6) == 300 and HidOf(h6) == 0,
                        ("R4-M1, 20 chests and the chest box off: in the frame of the rebuild %d chests seen, %d of 300 herbs, %d herbs hidden"):format(c.Count(ch6), c.Count(h6), HidOf(h6)))
                    Done() advance(2)
                    local st6 = ns.PinsPerfStats()
                    assert(st6.over == 0 and st6.peak <= 2.0 + 1e-9, ("R4-M1, 20 chests off: largest frame %.2f ms, %d over 2 ms"):format(st6.peak, st6.over))
                    -- 7. (0.2.6-m1c, Codex R4-M1 of round 5) 160 chests seen, both costs on (each Hide 0.02 ms, each call
                    -- of the filter 0.01 ms): the chest box off - in the frame of the rebuild every herb seen, no chest
                    -- seen, no frame over 2 ms (the Hide calls alone of 160 pins are 3.2 ms: the kind goes in one change,
                    -- its pins one by one in the frames after); on again - the 160 back, no frame over 2 ms
                    local ch7 = {}
                    for i = 1, 160 do ch7[i] = N("o2843", "Battered Chest", "chest", 0.015 + (i % 20) * 0.045, 0.05 + math.floor(i / 20) * 0.06) end
                    for _, n in ipairs(ch6) do for k = #l6, 1, -1 do if l6[k] == n then table.remove(l6, k) end end end
                    for _, n in ipairs(ch7) do l6[#l6 + 1] = n end
                    ns.db.chestsHidden = nil
                    ns.NotifyNodesChanged() advance(1) Done()
                    assert(c.Count(ch7) == 160 and c.Count(h6) == 300, ("R4-M1 160, test setup: %d of 160 chests, %d of 300 herbs seen"):format(c.Count(ch7), c.Count(h6)))
                    for _, off in ipairs({ true, false }) do
                        local what = off and "160 chests, the chest box off" or "160 chests, the chest box on again"
                        Costly()
                        wipe(hid)
                        ns.PinsPerf(true)
                        ns.db.chestsHidden = off or nil
                        ns.NotifyNodesChanged() advance(0.3)
                        if off then
                            assert(c.Count(ch7) == 0 and c.Count(h6) == 300 and HidOf(h6) == 0,
                                ("R4-M1, %s: in the frame of the rebuild %d chests seen, %d of 300 herbs, %d herbs hidden"):format(what, c.Count(ch7), c.Count(h6), HidOf(h6)))
                        end
                        Done() advance(2)
                        local st7 = ns.PinsPerfStats()
                        assert(st7.over == 0 and st7.peak <= 2.0 + 1e-9, ("R4-M1, %s: largest frame %.2f ms, %d over 2 ms (%d Hide calls)"):format(what, st7.peak, st7.over, HidOf(ch7)))
                        assert(c.Count(h6) == 300 and c.Count(ch7) == (off and 0 or 160), ("R4-M1, %s, at the end: %d of 300 herbs, %d chests seen"):format(what, c.Count(h6), c.Count(ch7)))
                    end
                end)
                ns.HiddenByProfession = filter6
                ns.db.chestsHidden = nil
                assert(ok6, err6)
                -- the continent: none of ours at once
                c.Open(CONTINENT)
                assert(c.Count(h6) == 0, ("the world map on the continent: %d herbs seen at once"):format(c.Count(h6)))
                Done()
            end)
            for icon in pairs(costly) do rawset(icon, "Hide", nil) end
            c.Restore()
            if ns.PinsPerfStop then ns.PinsPerfStop() end
            ns.db.chestsHidden = nil
            assert(ok, err)

        elseif part == "reopen" then
            -- R3 (Sven's live test of pins3, 29.11.: "after the chest box I have to open the map twice for the pins to
            -- load"): after every filter switch the FIRST opening shows all pins that are wanted - with the map closed and
            -- open, opened, closed and opened again; the library and the map's canvas as in the game, the library's
            -- refresh at the opening before our work, after it or not at all
            local Canvas = H.Canvas
            for _, order in ipairs({ "before", "after", "none" }) do
                Show(CONTINENT) Done() Close() -- (none of ours registered before the canvas is there)
                local c = Canvas(order)
                local ok, err = pcall(function()
                    local herbs, chests, list = {}, {}, {}
                    for i = 1, 30 do herbs[i] = N("o1618", "Peacebloom", "herb", 0.40 + (i % 6) * 0.03, 0.40 + math.floor(i / 6) * 0.03) list[#list + 1] = herbs[i] end
                    for i = 1, 5 do chests[i] = N("o2843", "Battered Chest", "chest", 0.60 + i * 0.02, 0.60) list[#list + 1] = chests[i] end
                    ns.db.nodes[HERE] = list
                    ns.db.chestsHidden = nil
                    Stand(HERE, 0.5, 0.5) Rebuild()
                    c.Close() c.Open(HERE) Done()
                    local function Seen(what, wantChests)
                        for _, n in ipairs(herbs) do
                            assert(c.Seen(n), ("%s, refresh %s: a herb not seen (%d of 30 herbs seen)"):format(what, order, c.Count(herbs)))
                        end
                        local sc = c.Count(chests)
                        assert(sc == (wantChests and 5 or 0), ("%s, refresh %s: %d chests seen, want %d"):format(what, order, sc, wantChests and 5 or 0))
                    end
                    Seen("test setup", true)
                    -- 1. the chest box off with the map closed, then the first opening
                    c.Close()
                    ns.db.chestsHidden = true
                    ns.NotifyNodesChanged() advance(1)
                    c.Open(HERE) Done()
                    Seen("chests off with the map closed, the first opening", false)
                    c.Close() c.Open(HERE) Done()
                    Seen("... closed and opened again", false)
                    -- 2. back on with the map closed
                    c.Close()
                    ns.db.chestsHidden = nil
                    ns.NotifyNodesChanged() advance(1)
                    c.Open(HERE) Done()
                    Seen("chests on with the map closed, the first opening", true)
                    -- 3. with the map open
                    ns.db.chestsHidden = true
                    ns.NotifyNodesChanged() advance(1) Done()
                    Seen("chests off with the map open", false)
                    c.Close() c.Open(HERE) Done()
                    Seen("chests off with the map open, closed and opened", false)
                    ns.db.chestsHidden = nil
                    ns.NotifyNodesChanged() advance(1) Done()
                    Seen("chests on with the map open", true)
                    -- 4. opened within the rebuild's 0.3 s
                    c.Close()
                    ns.db.chestsHidden = true
                    ns.NotifyNodesChanged() advance(0.1)
                    c.Open(HERE) Done()
                    Seen("chests off, opened within the wait", false)
                    ns.db.chestsHidden = nil
                end)
                c.Restore()
                assert(ok, err)
            end

        elseif part == "karte" then
            -- (0.2.6-karte1, Sven's live test of m3, 01.12.2026: Azshara, 722 of our pins, the world map stood about a second
            -- at EVERY opening - the frame 533 ms, our show hook 107.6 ms, the library's refresh 27 ms, the A1 work 0.04 ms;
            -- with /gcr worldpins off it did not.) The library and the map's canvas as in the game (H.Canvas, order
            -- "before"): every pin of ours the library holds when the map shows comes into sight (its OnShow), and the
            -- library's refresh lets go of it (OnHide) and acquires it again (OnShow) - all of it in the opening's frame,
            -- none of it our A1 work. The rule of the window (R3, Sven's variant B): an opening's frame has at most 6 ms of
            -- the world map's work - the library's work for our pins in it. The test's clock: a registration 0.13 ms
            -- (Sven's pins3: 890 pins, 116.8 ms of work); the library's work for one of our pins at an opening 0.06 ms -
            -- into sight 0.01, let go 0.01, acquired 0.03, shown 0.01 (in the game: 27 ms for 1,731 pins' refresh, our
            -- show hook 107.6 ms for 722).
            local Canvas = H.Canvas
            local fps = C_Timer.NewTicker(1 / 60, function() end)
            local keepProv = rawget(P, "worldmapProvider")
            local FMT = getmetatable(UIParent)
            local idx = FMT.__index
            local c
            local ok, err = pcall(function()
                local function Frames(limit)
                    for _ = 1, limit or 600 do
                        if State().complete then return end
                        advance(1 / 60)
                    end
                end
                local list = {}
                for i = 1, 600 do list[i] = N("o1618", "Peacebloom", "herb", 0.05 + (i % 30) * 0.03, 0.05 + math.floor(i / 30) * 0.04) end
                ns.db.nodes[HERE] = list
                ns.db.chestsHidden = nil
                Show(CONTINENT) Done() Close() -- (none of ours registered before the canvas is there)
                c = Canvas("before")
                Stand(HERE, 0.5, 0.5) Rebuild()
                cost.add = 0.13
                c.Open(HERE) Frames()
                assert(c.Count(list) == 600, ("test setup: %d of 600 pins seen after the first opening"):format(c.Count(list)))
                -- the pins of ours the library holds (acquired) - each of them is the library's work at an opening
                local function Held()
                    local n = 0
                    for icon in pairs(c.acq) do if Reg()[icon] then n = n + 1 end end
                    return n
                end
                -- 1. closed and opened again, three times: the opening's frame has the library's work for our pins in it
                for round = 1, 3 do
                    c.Close() advance(1)
                    local held = Held()
                    ns.PinsPerf(true)
                    local f0 = fake
                    c.Open(HERE)
                    local opening = fake - f0 + held * 0.06 -- (our work of the frame on the test's clock, and the library's)
                    assert(opening <= 6.0 + 1e-9,
                        ("opening %d: its frame has %.2f ms of the world map's work - the library's for %d of our pins it holds (%.2f ms) and ours (%.2f ms); want at most 6 ms")
                            :format(round, opening, held, held * 0.06, fake - f0))
                    Frames()
                    local st = ns.PinsPerfStats()
                    assert(c.Count(list) == 600 and State().complete, ("opening %d: %d of 600 pins seen"):format(round, c.Count(list)))
                    assert(st.doneIn and st.doneIn <= 0.5 + 1e-9 and st.win and st.win.peak <= 6.0 + 1e-9 and st.win.over == 0,
                        ("opening %d: 600 pins complete after %s s, the window's largest frame %.2f ms (%d over 6 ms); want 0.5 s, 6 ms"):format(round,
                            tostring(st.doneIn and ("%.3f"):format(st.doneIn)), st.win and st.win.peak or -1, st.win and st.win.over or -1))
                end
                -- 1b. (0.2.6-karte2, Codex' check of karte1, M1) the library's refresh at the opening BEFORE our hook and AFTER
                -- it, booked for real: the provider's refresh, timed by /gcr perf's hook, 0.06 ms for each pin of ours it
                -- acquires. Every frame of the opening's window - the library's work in it - has at most 6 ms, none over 2 ms
                -- after it; all 600 within 0.5 s. (After our hook, karte1's first portion of 42 pins met the refresh: 7.98 ms.)
                for _, order in ipairs({ "before", "after" }) do
                    if ns.PinsPerfStop then ns.PinsPerfStop() end -- (the hook off the provider before another one comes)
                    c.Close() advance(1)
                    c.Restore()
                    c = Canvas(order)
                    local prov = { GetMap = function() return WorldMapFrame end }
                    local co = c
                    function prov.RefreshAllData() co.Refresh() end
                    P.worldmapProvider = prov
                    c.viaProvider = prov
                    c.acquireCost = function() fake = fake + 0.06 end
                    c.Open(HERE) Frames()
                    for round = 1, 3 do
                        c.Close() advance(1)
                        ns.PinsPerf(true)
                        c.Open(HERE)
                        Frames()
                        local st = ns.PinsPerfStats()
                        assert(c.Count(list) == 600 and State().complete, ("refresh %s, opening %d: %d of 600 pins seen"):format(order, round, c.Count(list)))
                        assert(st.win and st.win.peak <= 6.0 + 1e-9 and st.win.over == 0 and st.over == 0,
                            ("refresh %s, opening %d: the window's largest frame %.2f ms (%d over 6 ms), %d frames over 2 ms after it, the library's work %.2f ms; want at most 6 ms")
                                :format(order, round, st.win and st.win.peak or -1, st.win and st.win.over or -1, st.over or -1, st.library and st.library.ms or -1))
                        assert(st.doneIn and st.doneIn <= 0.5 + 1e-9, ("refresh %s, opening %d: complete after %s s, want 0.5"):format(order, round,
                            tostring(st.doneIn and ("%.3f"):format(st.doneIn))))
                    end
                    c.viaProvider, c.acquireCost = nil, nil
                    if ns.PinsPerfStop then ns.PinsPerfStop() end
                    P.worldmapProvider = keepProv
                end
                -- 2. the closing: all of ours off the library in ONE call (one by one the library goes over every pin of the map
                -- for each), the frames kept for the next opening; closed, nothing more goes to the library
                local all0, rem0, add0 = c.calls.all, c.calls.rem, c.calls.add
                c.Close() advance(1)
                assert(c.calls.all == all0 + 1 and c.calls.rem == rem0 and Held() == 0 and Count(HERE) == 0,
                    ("the closing: %d calls that take all off, %d single ones, %d of ours still held, %d registered"):format(c.calls.all - all0,
                        c.calls.rem - rem0, Held(), Count(HERE)))
                ns.db.chestsHidden = true
                ns.NotifyNodesChanged() advance(1)
                ns.db.chestsHidden = nil
                ns.NotifyNodesChanged() advance(1)
                assert(c.calls.all == all0 + 1 and c.calls.rem == rem0 and c.calls.add == add0,
                    ("closed: a filter switch went to the library (%d adds, %d single removals)"):format(c.calls.add - add0, c.calls.rem - rem0))
                c.Open(HERE) Frames()
                assert(c.Count(list) == 600, ("after the closed filter switch: %d of 600 seen"):format(c.Count(list)))
                -- 3. the library's work for our pins is in the A1 measurement: its refresh of the open map (on its own events,
                -- not ours) - timed by the hook while /gcr perf is on, 0.03 ms a pin of ours - and, measuring or not, the
                -- scripts of our pins it runs outside our work (here: their mouse, 0.005 ms a pin each time they are shown)
                FMT.__index = function(t, k)
                    if k == "EnableMouse" and rawget(t, "isWorld") then
                        local fn = idx(t, k)
                        return function(self, ...) fake = fake + 0.005 return fn(self, ...) end
                    end
                    return idx(t, k)
                end
                local prov = { GetMap = function() return WorldMapFrame end }
                function prov.RefreshAllData() fake = fake + 0.03 * Held() c.Refresh() end
                P.worldmapProvider = prov
                advance(1)
                ns.PinsPerf(true)
                prov:RefreshAllData(false)
                advance(1 / 60)
                local st = ns.PinsPerfStats()
                local lib = st.library
                assert(lib and lib.ms >= 600 * 0.035 - 1e-6,
                    ("the library's refresh with 600 of ours: %s ms of its work in the A1 measurement, want %.1f (0.03 + 0.005 a pin)"):format(
                        tostring(lib and ("%.2f"):format(lib.ms)), 600 * 0.035))
                assert(st.over >= 1 and (st.overWhere.library or 0) >= 1 and st.peak >= 600 * 0.035 - 1e-6,
                    ("the frame of the refresh: %d over 2 ms (by the library: %s), largest %.2f ms"):format(st.over, tostring(st.overWhere.library), st.peak))
                local line = ns.PinsPerf()
                assert(line:find("the library's work for our pins: ", 1, true), "the perf piece without the library's work: " .. line)
                -- not measuring (no hook on the refresh): the scripts it runs outside our work still count in the frame's A1 work
                if ns.PinsPerfStop then ns.PinsPerfStop() end
                P.worldmapProvider = { GetMap = function() return WorldMapFrame end }
                ns.PinsPerf(true)
                ns.PinsPerfStop()
                c.Refresh()
                st = ns.PinsPerfStats()
                assert(st.library.ms >= 600 * 0.005 * 0.99 and st.library.n >= 600,
                    ("the library's refresh unmeasured: %.2f ms of our pins' scripts in %d calls booked, want %.1f in 600 or more"):format(st.library.ms,
                        st.library.n, 600 * 0.005))
            end)
            FMT.__index = idx
            P.worldmapProvider = keepProv
            if ns.PinsPerfStop then ns.PinsPerfStop() end
            fps:Cancel()
            if c then c.Close() c.Restore() end
            cost.add = 0
            assert(ok, err)

        elseif part == "oneframe" then
            -- (0.2.6-karte2; Sven's live test of m3 in The Barrens: since m1c a world map pin had three frames of its own - the
            -- pin, its face under its kind's holder, a frame inside it for the ring's inset - pins3 one.) Wanted: one frame of
            -- its own a pin; its look (icon, ring, mask) is drawn by its kind's holder; a whole kind off still in the frame of
            -- the switch (Codex R4-M1 of round 5); a pin of the pool that comes with another kind shows under that kind.
            local Canvas = H.Canvas
            local c
            local ok, err = pcall(function()
                local herbs, chests, list = {}, {}, {}
                for i = 1, 200 do herbs[i] = N("o1618", "Peacebloom", "herb", 0.05 + (i % 20) * 0.045, 0.05 + math.floor(i / 20) * 0.08) list[#list + 1] = herbs[i] end
                for i = 1, 100 do chests[i] = N("o2843", "Battered Chest", "chest", 0.07 + (i % 20) * 0.045, 0.09 + math.floor(i / 20) * 0.08) list[#list + 1] = chests[i] end
                ns.db.nodes[HERE] = list
                ns.db.chestsHidden, ns.db.worldPinStyle = nil, nil -- (the pins with their ring: the look of the most)
                Show(CONTINENT) Done() Close()
                c = Canvas("before")
                Stand(HERE, 0.5, 0.5) Rebuild()
                local frames0 = 0
                for _, f in ipairs(H.allFrames) do if f.__kind == "Frame" then frames0 = frames0 + 1 end end
                c.Open(HERE) Done()
                assert(c.Count(herbs) == 200 and c.Count(chests) == 100, ("test setup: %d herbs, %d chests seen"):format(c.Count(herbs), c.Count(chests)))
                local pins, extra, parents = 0, 0, {}
                local frames1 = 0
                for _, f in ipairs(H.allFrames) do if f.__kind == "Frame" then frames1 = frames1 + 1 end end
                for icon in pairs(Reg()) do
                    pins = pins + 1
                    if rawget(icon, "face") then extra = extra + 1 end
                    if rawget(icon, "inner") then extra = extra + 1 end
                    parents[icon.icon.__parent] = true
                end
                local np = 0
                for _ in pairs(parents) do np = np + 1 end
                assert(extra == 0, ("%d frames of their own besides the pins (faces, inner frames) for %d pins, want 0"):format(extra, pins))
                assert(frames1 - frames0 <= pins + 12, ("the build made %d frames for %d pins, want one a pin (and the holders)"):format(frames1 - frames0, pins))
                assert(np <= 6, ("the looks of %d pins are drawn by %d frames, want the kinds' holders"):format(pins, np))
                -- a whole kind off with the map open: no chest in sight in the frame of the switch, the herbs stay
                ns.db.chestsHidden = true
                ns.NotifyNodesChanged() advance(0.3)
                assert(c.Count(chests) == 0 and c.Count(herbs) == 200, ("chests off: %d chests, %d herbs in sight"):format(c.Count(chests), c.Count(herbs)))
                Done()
                -- back on: pins of the pool come with the chests' kind and show under it
                ns.db.chestsHidden = nil
                ns.NotifyNodesChanged() advance(0.3) Done()
                assert(c.Count(chests) == 100 and c.Count(herbs) == 200, ("chests on again: %d chests, %d herbs in sight"):format(c.Count(chests), c.Count(herbs)))
                for icon in pairs(Reg()) do
                    local holder = rawget(icon, "lookHolder")
                    if holder and icon.node then
                        assert(holder.gcKind == icon.node.type, ("a %s pin drawn by the holder of %s"):format(icon.node.type, tostring(holder.gcKind)))
                    end
                end
            end)
            if c then c.Close() c.Restore() end
            assert(ok, err)

        elseif part == "alpha" then
            -- (0.2.6-karte2, V1; Sven's live test of m3 in The Barrens: with the map open and 1,991 of our pins, 190 of
            -- 2,838 frames over 33 ms) The pass every 3 s sets every shown world map pin's alpha - its frame, its look, its
            -- icon - also when nothing changed: each set is a call into the game. Wanted: a pass with nothing changed makes
            -- no call that sets alpha or colour on our pins; a node that goes on cooldown changes its own pin only, to the
            -- dimmed alpha, once.
            local Canvas = H.Canvas
            local FMT = getmetatable(UIParent)
            local idx = FMT.__index
            local c
            local keepCool = ns.IsOnCooldown
            local ok, err = pcall(function()
                local list = {}
                for i = 1, 300 do list[i] = N("o1618", "Peacebloom", "herb", 0.05 + (i % 20) * 0.045, 0.05 + math.floor(i / 20) * 0.06) end
                ns.db.nodes[HERE] = list
                Show(CONTINENT) Done() Close()
                c = Canvas("before")
                Stand(HERE, 0.5, 0.5) Rebuild()
                c.Open(HERE) Done()
                assert(c.Count(list) == 300, ("test setup: %d of 300 seen"):format(c.Count(list)))
                -- the regions of our world map pins: the frame, its look (0.2.6-m1c), icon and ring
                local ours = {}
                local pinOf = {}
                for icon in pairs(Reg()) do
                    for _, r in ipairs({ icon, rawget(icon, "face") or false, rawget(icon, "icon") or false, rawget(icon, "ring") or false }) do
                        if r then ours[r] = true pinOf[r] = icon end
                    end
                end
                local SETS = { SetAlpha = true, SetVertexColor = true, SetTexture = true, SetDesaturated = true }
                local calls, by = 0, {}
                FMT.__index = function(t, k)
                    if SETS[k] and ours[t] then
                        calls = calls + 1
                        by[pinOf[t]] = (by[pinOf[t]] or 0) + 1
                    end
                    return idx(t, k)
                end
                ns.PinsUpdateAlpha() -- (whatever the build left: set now)
                calls, by = 0, {}
                ns.PinsUpdateAlpha()
                assert(calls == 0, ("the 3-second pass with nothing changed: %d calls that set alpha or colour on our 300 pins, want 0"):format(calls))
                -- one node goes on cooldown: its pin, and no other, gets the dimmed alpha
                local hot = list[17]
                ns.IsOnCooldown = function(n) if n == hot then return true end return keepCool(n) end
                calls, by = 0, {}
                ns.PinsUpdateAlpha()
                local touched, pinHot = 0, nil
                for p in pairs(by) do touched = touched + 1 end
                for icon in pairs(Reg()) do if icon.node == hot then pinHot = icon end end
                assert(pinHot and touched == 1 and by[pinHot] and by[pinHot] <= 4,
                    ("a node on cooldown: %d pins touched (want only its own), its own %s calls"):format(touched, tostring(pinHot and by[pinHot])))
                assert(math.abs((pinHot:GetAlpha() or 1) - 0.35 * 0.75) < 0.02 or (pinHot:GetAlpha() or 1) < 0.75,
                    ("the pin on cooldown has alpha %s"):format(tostring(pinHot:GetAlpha())))
                calls, by = 0, {}
                ns.PinsUpdateAlpha()
                assert(calls == 0, ("the next pass, the cooldown unchanged: %d calls, want 0"):format(calls))
            end)
            FMT.__index = idx
            ns.IsOnCooldown = keepCool
            if c then c.Close() c.Restore() end
            assert(ok, err)

        elseif part == "onleave" then
            -- F2 §5: one OnLeave for all node pins (not one function a pin)
            ns.db.nodes[C] = { N("o1618", "Peacebloom", "herb", 0.30, 0.30), N("o1617", "Silverleaf", "herb", 0.40, 0.40) }
            ns.db.nodes[HERE] = { N("o1620", "Mageroyal", "herb", 0.50, 0.50) }
            Stand(HERE, 0.50, 0.502) Rebuild()
            Show(C) Done()
            local fns = {}
            for icon in pairs(Reg()) do fns[icon.__scripts.OnLeave] = true end
            for icon in pairs(HBD_MINI.reg[REF] or {}) do fns[icon.__scripts.OnLeave] = true end
            local n = 0
            for f in pairs(fns) do n = n + 1 assert(type(f) == "function", "a pin without OnLeave") end
            assert(n == 1, ("%d OnLeave functions for the pins, want 1"):format(n))
        else
            error("no such part: " .. tostring(part))
        end
    end)
    -- everything as it was
    Close()
    for _, m in ipairs(maps) do
        ns.db.nodes[m] = keep.nodes[m]
        ns.db.sync.pending[m] = keep.pending[m]
    end
    profs[2][2], profs[2][3] = keep.ore[1], keep.ore[2]
    ns.db.worldPinsHidden, ns.db.miniPinsHidden, ns.db.chestsHidden, ns.db.hideGreyNodes = keep.world, keep.mini, keep.chests, nil
    ns.PlanGlowFor = keep.glow
    P.AddWorldMapIconMap, P.RemoveWorldMapIcon, P.RemoveAllWorldMapIcons = keep.add, keep.rem, keep.all
    ns.Print = function() end
    if ns.MapDiagCommand then ns.MapDiagCommand("off") end -- (a step that switched /gcr mapdiag on)
    ns.Print = keep.print
    ns.PinsClock = keep.clock
    C_Map.GetMapInfo = keep.info
    HBDcore.mapData = keep.mapData
    if ns.PinsMapIndexReset then ns.PinsMapIndexReset() end
    WorldMapFrame.GetMapID = keep.getMap
    if ns.run then ns.StopRun() end
    player.map, player.x, player.y = keep.map, keep.x, keep.y
    fire("ZONE_CHANGED_NEW_AREA") advance(1)
    ns.NotifyNodesChanged() advance(2)
    if keep.shown then WorldMapFrame:Show() end
    if not ok then error(err, 0) end
end
