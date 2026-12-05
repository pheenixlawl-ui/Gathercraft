local ADDON_NAME, ns = ...
local Wrap = ns.PerfWrap or function(_, fn) return fn end -- (/gcr perf on, Perf.lua: measured only while it is on)
local C_Timer = (C_Timer and ns.PerfTimers) and ns.PerfTimers("Pins") or C_Timer -- (/gcr perf on: every timer of this file)
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })

---------------------------------------------------------------------------
-- Node pins on the world map and minimap (HereBeDragons)
--   Single new/changed nodes only add or move their own pins.
--   Bigger changes (selection, pin size, deletes) rebuild everything,
--   at most once per short moment.
---------------------------------------------------------------------------
local HBD = LibStub and LibStub("HereBeDragons-2.0", true)
local HBDPins = LibStub and LibStub("HereBeDragons-Pins-2.0", true)

local WORLD_SIZE = 14
local DIM_ALPHA = 0.35   -- nodes on cooldown (just harvested)
local REF = ADDON_NAME   -- owner key for HereBeDragons
local REBUILD_DELAY = 0.3
local LOGIN_WAIT = 10 -- (0.2.2 W2) seconds the login's rebuild waits at most for the zones of before

local TYPE_ICONS = {
    herb = "Interface\\Icons\\INV_Misc_Flower_02",
    ore = "Interface\\Icons\\INV_Ore_Copper_01",
    chest = "Interface\\Icons\\INV_Box_02",
}
local TYPE_LABELS = { herb = "Herb", ore = "Ore", chest = "Chest" }
local DEFAULT_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"

-- Minimap style "subtle": a silver ring around a smaller, see-through icon,
-- so what the game's own herb/mineral tracking shows right now (or addons
-- like Node Sight) stands out against "a node usually spawns here".
-- The next node of a farm run gets a gold ring and is always shown.
local MEDIA = "Interface\\AddOns\\" .. ADDON_NAME .. "\\Media\\"
local RING_SILVER, RING_GOLD = MEDIA .. "RingSilver", MEDIA .. "RingGold"
-- "Ring only" on the minimap: the run target is a broader gold ring without
-- an icon, so the yellow dot of the game's tracking shows in its middle too
local RING_GOLD_BOLD = MEDIA .. "RingGoldBold"
local ROUND_MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local SUBTLE_ICON_ALPHA = 0.6
local TARGET_REF = ADDON_NAME .. "Target"

-- Leveling (Options → Leveling): the ring of a pin in the trainer's colour
-- for your skill, so you see at a glance what still levels you. Only while
-- the profession can still go up; nodes without a known requirement (new
-- Forever kinds) keep the silver ring. A white ring, tinted.
local RING_WHITE = MEDIA .. "RingWhite"
local SKILL_TINT = {
    orange = { 1, 0.55, 0.2 }, yellow = { 1, 0.95, 0.2 }, green = { 0.3, 0.95, 0.3 },
    grey = { 0.6, 0.6, 0.6 }, red = { 1, 0.2, 0.2 },
}
local SKILL_ORDER = { orange = 1, yellow = 2, green = 3, red = 4, grey = 5 } -- a shared spot: its best kind
local GREY_ALPHA = 0.6   -- grey nodes (no more skill-ups) step back
local MAX_SKILL = 300

local function SkillColorsOn() return not ns.db.skillColorsOff end
local function HideGrey() return ns.db.hideGreyNodes end

local function WorldPinsShown() return not ns.db.worldPinsHidden end
local function MiniPinsShown() return not ns.db.miniPinsHidden end
-- Minimap style: "ring" (only a ring, no icon: the game's yellow tracking
-- dot shows in the middle) is the default since 0.1.17; "subtle" and
-- "normal" when chosen in the options. Up to 0.1.16 subtle was the default
-- and was saved as nothing, so a saved "nothing" now means ring.
local MINI_STYLES = { normal = true, subtle = true, ring = true }
local function MiniStyle()
    local s = ns.db.miniPinStyle
    return MINI_STYLES[s] and s or "ring"
end
ns.MiniPinStyle = MiniStyle
local function SubtleMini() return MiniStyle() == "subtle" end
ns.SubtleMinimap = SubtleMini
-- "ring": without a skill colour the ring tells the kind apart
local KIND_TINT = { herb = { 0.45, 0.95, 0.75 }, ore = { 0.95, 0.75, 0.45 }, chest = { 1, 0.9, 0.5 } }
-- World map style "ring": the same silver ring, the icon stays fully visible
local function RingedWorld() return ns.db.worldPinStyle ~= "normal" end
ns.RingedWorldMap = RingedWorld

---------------------------------------------------------------------------
-- Pin frames
---------------------------------------------------------------------------
local freeWorld, freeMini = {}, {}
-- (0.2.6 A1, concept F2 §4) node -> its spot (see "Spots" below): its own, or the one it shares with other kinds
local pinsByNode = {}
local miniOn = {}        -- minimap pins in use (pin -> true)
local world -- (0.2.6 A1: the world map's state, below - a spot that goes tells a build going on, the pins' guard)
-- (0.2.6-karte1) the library's work for our world map pins outside our own work: its start, its booking (below, with
-- the A1 work)
local LibStart, LibBook
-- the other kinds at a pin's spot (Copper or Tin can spawn here), or nil
local function Others(pin)
    local spot = pin and pin.spot
    return spot and spot.others
end

-- Your skill, read once per check (not once per pin: a continent has
-- thousands), and each kind's colour for it
local skillNow = {}      -- "herb"/"ore" -> { rank, with bonus, max rank } or false
local levelCache = {}    -- kind key -> colour, or false for none
local levelArgs = {}     -- kind key -> { type, name, id } (to work it out again)
local skillSig

local function LevelKey(n) return n.type .. ":" .. tostring(n.id or n.name) end

local function ComputeLevel(nodeType, name, id)
    local skill = skillNow[nodeType]
    if not (skill and skill[1] < MAX_SKILL and ns.SkillLevel) then return false end
    -- at the end of a rank (75/75...): no skill-ups until you train, silver
    if skill[3] and skill[3] > 0 and skill[1] >= skill[3] then return false end
    return ns.SkillLevel(name, id, skill[1], skill[2]) or false
end

-- The trainer colour of one node, or nil
local function NodeLevel(n)
    if not (n and n.type) or n.type == "chest" or n.pendingReport then return nil end
    local key = LevelKey(n)
    local c = levelCache[key]
    if c == nil then
        c = ComputeLevel(n.type, n.name, n.id)
        levelCache[key], levelArgs[key] = c, { n.type, n.name, n.id }
    end
    return c or nil
end

-- Reads your skill. Returns whether a colour changed, and whether a node
-- became grey or stopped being grey (then hidden nodes have to change)
local function CheckSkills()
    local sig = ""
    for _, t in ipairs({ "herb", "ore" }) do
        local rank, maxRank, eff
        if ns.GetSkill then rank, maxRank, eff = ns.GetSkill(t) end
        if rank then
            skillNow[t] = { rank, eff or rank, maxRank }
        elseif not (ns.SkillListIncomplete and ns.SkillListIncomplete()) then
            skillNow[t] = false -- not learned (or unlearned)
        end
        -- else nothing read (a collapsed header in the skill window): keep what we knew
        local s = skillNow[t] or false
        skillNow[t] = s
        sig = sig .. t .. (s and (s[1] .. "/" .. s[2] .. "/" .. tostring(s[3])) or "-") .. ";"
    end
    if sig == skillSig then return false, false end
    skillSig = sig
    local changed, greyChanged = false, false
    for key, args in pairs(levelArgs) do
        local c = ComputeLevel(args[1], args[2], args[3])
        local old = levelCache[key]
        if c ~= old then
            changed = true
            if (c == "grey") ~= (old == "grey") then greyChanged = true end
            levelCache[key] = c
        end
    end
    return changed, greyChanged
end

local function NodeIcon(n)
    if n.item and n.type ~= "chest" then -- chest loot is random, keep the chest icon
        local icon
        if C_Item and C_Item.GetItemIconByID then
            icon = C_Item.GetItemIconByID(n.item)
        ---@diagnostic disable-next-line: deprecated -- fallback for clients without the C_ version
        elseif GetItemIcon then
            ---@diagnostic disable-next-line: deprecated
            icon = GetItemIcon(n.item)
        end
        if icon then return icon end
    end
    return TYPE_ICONS[n.type] or DEFAULT_ICON
end

-- What we know about a node, into a tooltip (GameTooltip or our own
-- minimap tooltip). under: right below the game's tooltip, which already
-- names it - a short "Gathercraft" heading instead of name and type
local function AddNodeLines(tt, n, pin, under)
    if under then
        tt:AddLine("Gathercraft", 1, 0.82, 0.3)
    else
        tt:AddLine(n.name, 1, 1, 1)
        if n.type then
            tt:AddLine(L[TYPE_LABELS[n.type] or n.type], 0.6, 0.6, 0.6)
        end
    end
    local GameTooltip = tt
    if n.pendingReport then
        GameTooltip:AddLine((L["Reported by %d player(s), not confirmed yet"]):format(n.pendingReport.rc or 1), 0.7, 0.7, 0.7)
        GameTooltip:AddLine(L["Not part of routes until you or other players confirm it."], 0.6, 0.6, 0.6, true)
    elseif (n.count or 1) > 0 then
        local count = n.count or 1
        GameTooltip:AddLine(count == 1 and L["Seen 1 time"] or (L["Seen %d times"]):format(count), 0.8, 0.8, 0.8)
    end
    if ns.SkillTooltip then
        ns.SkillTooltip(GameTooltip, n)
    end
    -- (a chest's loot is random: one item's price says nothing)
    if n.item and n.type ~= "chest" and ns.GetPrice then
        local price, source = ns.GetPrice(n.item)
        if price then
            GameTooltip:AddLine((L["Worth: %s each  |cff999999(%s)|r"]):format(ns.Money(price), source), 1, 1, 1)
        end
    end
    if n.seenOnly then
        GameTooltip:AddLine(L["Seen on the minimap: position is a rough guess until you harvest it."], 0.6, 0.9, 0.6, true)
    end
    if n.source == "sync" then
        GameTooltip:AddLine(L["Shared by other players"], 0.4, 0.8, 1)
        if ns.IsParked and ns.IsParked(n) then
            GameTooltip:AddLine(L["Always empty so far: left out of routes until someone new reports it or you harvest it."], 1, 0.5, 0.5, true)
        end
    elseif n.source == "questie" then
        GameTooltip:AddLine(L["Known spawn point (Questie data)"], 0.8, 0.7, 1)
    elseif n.source == "starter" then
        GameTooltip:AddLine(L["Gathercraft starter data (not harvested by you yet)"], 0.8, 0.7, 1)
    end
    local others = Others(pin)
    if others and #others > 0 then
        local names, seen = {}, { [n.name] = true }
        for _, o in ipairs(others) do
            if not seen[o.name] then
                seen[o.name] = true
                names[#names + 1] = o.name
            end
        end
        if #names > 0 then
            GameTooltip:AddLine(L["Shared spawn point, can also be: "] .. table.concat(names, ", "), 1, 0.82, 0.3, true)
        end
    end
    if ns.IsOnCooldown(n) then
        GameTooltip:AddLine((L["Harvested, respawn in ~%ds"]):format(n.emptyUntil - time()), 1, 0.5, 0.5)
    end
    if n.unreachUntil and n.unreachUntil > time() then
        GameTooltip:AddLine((L["Hard to reach: left out of farm runs for %d min"]):format(math.ceil((n.unreachUntil - time()) / 60)), 1, 0.6, 0.2)
    end
end

local function ShowTooltip(pin)
    local n = pin.node
    if not n then return end
    -- (0.2.6-m1c, R4-M1) a world map pin of a kind switched off (its look out of sight with its kind's holder, its own
    -- frame not yet hidden) tells nothing
    if pin.lookHolder and not pin.lookHolder:IsShown() then return end
    if n.pendingReport and ns.SyncDisplayName then
        -- the item name may have loaded since the pin was made
        n.name = ns.SyncDisplayName(n.id, n.pendingReport.item, n.type)
    end
    GameTooltip:SetOwner(pin, "ANCHOR_RIGHT")
    AddNodeLines(GameTooltip, n, pin)
    GameTooltip:Show()
end

-- Core.lua fills its own minimap tooltip with this (the kinds sharing the spot: from the node's minimap pin, as before)
function ns.AddNodeTooltipLines(tt, n, under)
    local spot = pinsByNode[n]
    AddNodeLines(tt, n, spot and spot.node == n and spot.mini or nil, under)
end

-- Pins on the same spot are drawn in a fixed order: your own finds on top,
-- shared and starter nodes below, known spawn points (Questie) at the bottom.
-- (HereBeDragons re-adds world map pins in random order on every redraw.)
local function Layer(n)
    if not n then return 1 end
    if n.pendingReport or n.source == "questie" then return 1 end
    if n.source == "sync" or n.source == "starter" then return 2 end
    return 3
end
-- Minimap pins sit one level higher: the route line lies right above the
-- minimap and below every pin (Route.lua)
local function KeepLayer(pin)
    -- (0.2.6-karte1: a world map pin shown by the library outside our work - its time is the frame's A1 work)
    local t0 = pin.isWorld and LibStart and LibStart()
    local parent = pin:GetParent()
    local level = parent and parent.GetFrameLevel and parent:GetFrameLevel()
    if level and not pin.isTarget then
        pin:SetFrameLevel(level + (pin.layer or 1) + (pin.isMini and 1 or 0))
        -- (0.2.6-m1c, R4-M1; 0.2.6-karte2) a world map pin's look is drawn by its kind's holder for its layer: at the
        -- pins' level and the layer (the layers of all kinds in their order, as the pins' own levels were)
        local lh = pin.lookHolder
        if lh then
            local want = level + (pin.layer or 1)
            if lh.gcLevel ~= want then
                lh.gcLevel = want
                lh:SetFrameLevel(want)
            end
        end
    end
    if t0 then LibBook(t0) end
end

-- World map pins: their tooltip always (the default, as before), or only
-- with Shift (0.2.2 P1; a CurseForge comment, 21.11.2026: our pins lay on
-- quest symbols and took the mouse from them). "shift": without Shift a
-- world map pin takes no mouse - what lies below it gets it -, with Shift
-- held as before. The shown world map pins are kept in a set (OnShow and
-- OnHide of our own pins); a Shift press goes over that set only, from the
-- game's MODIFIER_STATE_CHANGED - no OnUpdate, and the event is registered
-- only while the choice is "shift". EnableMouse on our own frames (no
-- secure template, nothing protected hangs on them) is allowed in combat.
local worldShown = {} -- shown world map pins (pin -> true)
local function WorldTipShift() return ns.db ~= nil and ns.db.worldPinTip == "shift" end
local function WorldMouse()
    if not WorldTipShift() then return true end
    return IsShiftKeyDown and IsShiftKeyDown() and true or false
end

-- /gcr mapdiag (0.2.3 mapdiag, the command at the end of this file): switches
-- for a measurement, this session only - nothing is saved. They are asked
-- where a world map pin of a node gets its look (Decorate), its mouse
-- (WorldPinShown) and its place on the map (AddNodePins).
local diag = {}      -- switch -> true: nomask, noring, nomouse, noquestie, nosync, noown
local diagOn = false -- any of them
local diagMouse = {} -- world map pins whose mouse nomouse took (pin -> true)
-- the source of a node for the switches: own, sync (a grey report comes from
-- other players too), questie, starter (no switch)
local function DiagSource(n)
    if n.pendingReport or n.source == "sync" then return "sync" end
    return n.source or "own"
end
local function DiagHides(n)
    local s = DiagSource(n)
    return (s == "questie" and diag.noquestie) or (s == "sync" and diag.nosync) or (s == "own" and diag.noown) or false
end
-- nomouse: the shown world map pins of nodes take no mouse (the run target's as chosen)
local function DiagMouse(pin)
    if pin.isTarget then return end
    pin:EnableMouse(false)
    diagMouse[pin] = true
end
local function DiagMouseShown()
    for pin in pairs(worldShown) do DiagMouse(pin) end
end

-- (0.2.2 P2e) the pass every 3 s (UpdateAlpha) looks at the shown world map
-- pins only: one that comes into sight gets its colour and alpha now
local RefreshPin -- (below, once Tint and SetAlpha are there)
local function WorldPinShownNow(pin)
    -- (R3, /gcr perf on) the time of this hook apart: the part of ours in a pin's registration (world.cost)
    local cost = world and world.cost
    local c0 = cost and (ns.PinsClock or debugprofilestop)()
    pin.held = true -- (the library shows it: it holds the pin on the map)
    -- (R2, Codex R2-M2: a pin of a spot of before the last rebuild waits too, before the work that takes the old spots
    -- down has come to it)
    if (pin.orphan or (pin.sgen and world and pin.sgen ~= world.rgen)) and not (world and pin.okgen == world.rgen) then
        -- (0.2.6 A1 R1, Codex M4) a pin without a spot - it waits on the map to be taken again or taken off - is never
        -- seen: the library shows every pin it holds when the map opens, before our work of the opening. (R3, Codex
        -- R3-M1) But one the last rebuild found still to be seen as it is (okgen): it stays in sight until its spot takes
        -- it again
        pin.selfHide = true
        pin:Hide()
        pin.selfHide = nil
        if cost then cost.shown = cost.shown + (ns.PinsClock or debugprofilestop)() - c0 end
        return
    end
    worldShown[pin] = true
    if pin.lookHolder then world.LookShown(pin, true) end -- (0.2.6-m1c, R4-M1; karte2: the look with the pin)
    pin:EnableMouse(WorldMouse())
    if diag.nomouse then DiagMouse(pin) end
    -- (R3) a pin its build gives its colour and alpha now (world.Attach) is not coloured a second time
    if RefreshPin and pin.node and not pin.isTarget and world.attaching ~= pin then RefreshPin(pin) end
    if cost then cost.shown = cost.shown + (ns.PinsClock or debugprofilestop)() - c0 end
end
-- (0.2.6-karte1, Sven's live test of m3 01.12.2026: the world map stood about a second at every opening) A world map
-- pin's scripts run where the library shows or hides it - in our own work (a build: booked there), or in the library's
-- (its refresh when the map shows or changes, its own events): that time is the frame's A1 work too, "library"
local function WorldPinShown(pin)
    if not pin.isWorld then return end
    local t0 = LibStart and LibStart()
    WorldPinShownNow(pin)
    if t0 then LibBook(t0) end
end
local function WorldPinHidden(pin)
    local t0 = pin.isWorld and LibStart and LibStart()
    worldShown[pin] = nil
    if pin.lookHolder then world.LookShown(pin, false) end -- (0.2.6-m1c, R4-M1; karte2: the look with the pin)
    if not pin.selfHide then pin.held = nil end -- (the library let go of it, or the map closed)
    if t0 then LibBook(t0) end
end

-- (/gcr perf on: the pins' own scripts, wrapped once - not once per pin)
local KeepLayerW, WorldPinShownW, WorldPinHiddenW = Wrap("Pins", KeepLayer), Wrap("Pins", WorldPinShown), Wrap("Pins", WorldPinHidden)
local ShowTooltipW = Wrap("Pins", ShowTooltip)
-- (0.2.6 A1, F2 §5) one OnLeave for every pin, not one function a pin (0.97 MB for the 23,561 frames of 28.11.2026)
local function HideTooltip() GameTooltip:Hide() end
local function CreatePin()
    local pin = CreateFrame("Frame", nil, UIParent)
    pin:HookScript("OnShow", KeepLayerW)
    pin:HookScript("OnShow", WorldPinShownW)
    pin:HookScript("OnHide", WorldPinHiddenW)
    pin.icon = pin:CreateTexture(nil, "OVERLAY")
    pin.icon:SetAllPoints()
    pin.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92) -- crop the icon border
    pin:EnableMouse(true)
    pin:SetScript("OnEnter", ShowTooltipW)
    pin:SetScript("OnLeave", HideTooltip)
    pin:Hide()
    return pin
end

-- /gcr mapdiag noring, nomask: a node's world map pin without its ring (it
-- is there all the same: Tint colours it, off shows it) or its round mask
local function DiagLook(pin)
    if diag.noring and pin.ring and pin.ringOn and not pin.diagRing then
        pin.ring:Hide()
        pin.diagRing = true
    end
    if diag.nomask and pin.masked then
        pin.icon:RemoveMaskTexture(pin.mask)
        pin.masked = nil
        pin.diagMask = true
    end
end

-- ring = texture of a ring around a round icon, or nil for the plain square
-- icon. Pins are reused, so this always sets every part. Call after SetSize.
local function Decorate(pin, ring)
    -- (0.2.6-m1c, R4-M1; 0.2.6-karte2) a world map pin's textures are drawn by its kind's holder (made there, anchored to
    -- the pin): the pin is the one frame of its own. The icon inside the ring by offsets from the pin's corners - in the
    -- holder's units, which differ from the pin's by the library's pin scale (1 to 1.2): at most a fifth of the inset
    local host = pin.lookHolder or pin
    if ring then
        if not pin.ring then
            pin.ring = host:CreateTexture(nil, "OVERLAY", nil, 2)
            pin.ring:SetAllPoints(pin)
        end
        pin.ring:SetTexture(ring)
        pin.ring.gcTex = ring -- (0.2.6-karte2, V1: the ring's look as Tint keeps it - PutRing)
        pin.ringOn = true
        if pin.lookHolder then pin.ring:SetShown(pin:IsVisible() and true or false) else pin.ring:Show() end
        local inset = math.max(1, math.floor((pin:GetWidth() or 12) * 0.17 + 0.5))
        pin.icon:ClearAllPoints()
        pin.icon:SetPoint("TOPLEFT", pin, "TOPLEFT", inset, -inset)
        pin.icon:SetPoint("BOTTOMRIGHT", pin, "BOTTOMRIGHT", -inset, inset)
        -- round icon inside the ring (clients without mask textures keep it square)
        if pin.mask == nil then
            pin.mask = host.CreateMaskTexture and host:CreateMaskTexture() or false
            if pin.mask then
                pin.mask:SetTexture(ROUND_MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
                pin.mask:SetAllPoints(pin.icon)
            end
        end
        if pin.mask and not pin.masked and pin.icon.AddMaskTexture then
            pin.icon:AddMaskTexture(pin.mask)
            pin.masked = true
        end
    else
        if pin.ring then pin.ring:Hide() end
        pin.ringOn = false
        pin.icon:ClearAllPoints()
        pin.icon:SetAllPoints(pin)
        if pin.masked then
            pin.icon:RemoveMaskTexture(pin.mask)
            pin.masked = nil
        end
    end
    -- (/gcr mapdiag: every part set anew above; a node's world map pin as the switches say. Only a
    -- field that is there is cleared: "= nil" would put the field into the pin, which takes memory)
    if pin.diagRing or pin.diagMask then pin.diagRing, pin.diagMask = nil, nil end
    if diagOn and pin.isWorld and not pin.isTarget then DiagLook(pin) end
end

-- The colour of a pin: its node's, or for a spot several kinds share the
-- best of them (Copper or Tin can be there: Tin levels you, so it counts)
local function PinLevel(pin)
    if not SkillColorsOn() then return nil end
    local best = NodeLevel(pin.node)
    local unknown = best == nil
    local others = Others(pin)
    for _, o in ipairs(others or {}) do
        local c = NodeLevel(o)
        if not c then
            unknown = true
        elseif not best or SKILL_ORDER[c] < SKILL_ORDER[best] then
            best = c
        end
    end
    -- grey, but an unknown kind can be there too: no verdict
    if best == "grey" and unknown then return nil end
    return best
end

-- A plan run ("Farm for plan", PlanFarm.lua) lights the nodes of its
-- materials and dims the rest - as a factor worked out HERE, every time a
-- pin gets its alpha or its ring colour, from the run as it is now. Nothing
-- of it is kept at the pin: pins are taken from a pool and used again, and
-- minimap pins come and go. No plan run: no factor, nothing changes.
--   1: a node of a material the plan still needs (any kind at a shared spot)
--   2: a kind your own gathers found such a material at ("seen"): weaker
--   0: everything else, dimmed
local PLAN_DIM_ALPHA, PLAN_SEEN_ALPHA = 0.35, 0.65
local PLAN_GOLD = { 1, 0.82, 0.1 }
local function PlanGlow(pin)
    local glowFor = ns.PlanGlowFor
    if not glowFor then return nil end
    local glow = glowFor(pin.node)
    if glow == nil or glow == 1 then return glow end
    -- (0.2.6 A1: the spot's kinds; its first kind is pin.node, on the world map and the minimap alike)
    for _, o in ipairs(Others(pin) or {}) do
        local g = glowFor(o)
        if g == 1 then return 1 end
        if g == 2 then glow = 2 end
    end
    return glow
end

-- The ring in the trainer colour (pins with a ring only). Call after Decorate.
-- (0.2.6-karte2, V1; Sven's live test of m3 in The Barrens: the map open, 1,991 of our pins, 190 of 2,838 frames over
-- 33 ms) A pin's alpha and its ring's look are set only when they change: the value last set is kept on the region.
-- The pass every 3 s goes over every shown pin; most of them have what they had - and every set is a call into the
-- game. Every alpha, ring texture and ring colour of a node pin goes through these two.
local function PutAlpha(r, a)
    if r.gcAlpha ~= a then
        r.gcAlpha = a
        r:SetAlpha(a)
    end
end
local function PutRing(ring, tex, cr, cg, cb)
    if ring.gcTex ~= tex then
        ring.gcTex = tex
        ring:SetTexture(tex)
    end
    if ring.gcR ~= cr or ring.gcG ~= cg or ring.gcB ~= cb then
        ring.gcR, ring.gcG, ring.gcB = cr, cg, cb
        ring:SetVertexColor(cr, cg, cb)
    end
end
ns.PinsPutAlpha = PutAlpha -- (the tests)

local function Tint(pin)
    if not pin or pin.isTarget then return end
    pin.level = nil
    -- (diagRing: hidden by /gcr mapdiag noring; karte2: ringOn - a world map pin's ring is hidden while the pin is)
    if not (pin.ring and (pin.ringOn or pin.diagRing)) then return end
    local level = PinLevel(pin)
    pin.level = level
    if PlanGlow(pin) == 1 then
        -- a node of the plan: a gold ring (the level stays what it is)
        PutRing(pin.ring, RING_WHITE, PLAN_GOLD[1], PLAN_GOLD[2], PLAN_GOLD[3])
        return
    end
    local kind = not level and pin.ringOnly and KIND_TINT[pin.node and pin.node.type]
    if level or kind then
        local c = level and SKILL_TINT[level] or kind
        PutRing(pin.ring, RING_WHITE, c[1], c[2], c[3])
    else
        PutRing(pin.ring, RING_SILVER, 1, 1, 1)
    end
end

-- Known spawn points (Questie / beta data) are drawn smaller and a bit
-- transparent, so your own nodes stand out and the map stays readable
local KNOWN_SCALE, KNOWN_ALPHA = 0.7, 0.75

local function Sizes(n)
    local world = ns.db.pinSize or WORLD_SIZE
    local mini = math.max(8, world - 2)
    if n and n.source then
        return math.max(7, math.floor(world * KNOWN_SCALE + 0.5)), math.max(7, math.floor(mini * 0.85 + 0.5))
    end
    return world, mini
end

-- the next node of a farm run (see below): its normal pins step aside
local target = { world = nil, mini = nil, mapID = nil, node = nil }
-- questing mode (Quest.lua): node -> its gold ring on the minimap
local questLit = {}

local PENDING_ALPHA = 0.5 -- unconfirmed reports from other players
local PARKED_ALPHA = 0.25 -- parked by self-healing (Sync.lua): always empty so far
-- Minimap opacity (Options): all minimap node pins, not the run target
local function Fade(pin, alpha)
    -- (the plan run's factor only ever multiplies: a hidden pin stays hidden)
    local glow = PlanGlow(pin)
    if glow == 0 then alpha = alpha * PLAN_DIM_ALPHA elseif glow == 2 then alpha = alpha * PLAN_SEEN_ALPHA end
    local a = alpha * (pin.isMini and (ns.db.miniPinAlpha or 1) or 1)
    PutAlpha(pin, a)
    -- (0.2.6-m1c, R4-M1; karte2) a world map pin's look is not its child: its ring takes the pin's alpha, its icon below
    if pin.lookHolder and pin.ring then PutAlpha(pin.ring, a) end
end
-- the icon's own alpha; a world map pin's icon is drawn by its kind's holder: the pin's alpha with it
local function IconAlpha(pin, f)
    PutAlpha(pin.icon, pin.lookHolder and f * (pin.gcAlpha or 1) or f)
end
local function SetAlpha(pin)
    local n = pin.node
    if not n then return end
    if n == target.node or (pin.isMini and questLit[n]) then
        PutAlpha(pin, 0) -- the bigger gold-ringed target pin stands here
        if pin.lookHolder then
            PutAlpha(pin.icon, 0)
            if pin.ring then PutAlpha(pin.ring, 0) end
        end
        return
    end
    if n.pendingReport then
        Fade(pin, PENDING_ALPHA)
        IconAlpha(pin, 1)
        return
    end
    if ns.IsParked and ns.IsParked(n) then
        Fade(pin, PARKED_ALPHA)
        IconAlpha(pin, 1)
        return
    end
    local alpha = ns.IsOnCooldown(n) and DIM_ALPHA or (n.source and KNOWN_ALPHA or 1)
    if pin.level == "grey" then alpha = alpha * GREY_ALPHA end
    Fade(pin, alpha)
    IconAlpha(pin, pin.subtle and SUBTLE_ICON_ALPHA or 1)
end
RefreshPin = function(pin)
    Tint(pin)
    SetAlpha(pin)
end

-- Minimap pins only for the zone the player is in: with known spawn data a
-- continent can hold thousands of nodes, and every minimap pin costs time
-- while moving.
local playerMap

---------------------------------------------------------------------------
-- Spots (0.2.6 A1, concept F2 §4 and F2.1 §4; Codex M4 of 29.11.2026)
--   Known spawn points that share a spot (e.g. Copper OR Tin Vein can spawn
--   there) get one pin instead of icons stacked on top of each other. The
--   kinds of a spot are an object of their own, made per map, whatever
--   frames there are: the world map's pin and the minimap's pin both point
--   at it (pin.spot), never at each other - letting a world map pin go never
--   touches the minimap, and the other way round.
--     spot = { mapID, node = the kind it is drawn as (the first in the
--              zone's order), others = { the other kinds } or nil,
--              world = its world map pin or nil, mini = its minimap pin or nil }
--     pinsByNode[node] = its spot, for every kind of it
--   The rule of before, unchanged: first the filters, then the grouping -
--   only known spawn points (Questie) of the same type and another name,
--   within 10 yd of the spot's first kind. An own and a Questie point never
--   go together for being close.
--   held[mapID] = { list = { spot, ... } in their order, grid = "cx:cy" -> { spot, ... } (the Questie ones) }
---------------------------------------------------------------------------
local SHARED_YARDS = 10
local held = {}
local function Cell(x, y) return math.floor(x * 200), math.floor(y * 200) end

local function Held(mapID)
    local h = held[mapID]
    if not h then
        h = { list = {}, grid = {} }
        held[mapID] = h
    end
    return h
end

local function FindSharedSpot(mapID, n)
    local h = held[mapID]
    if not h then return end
    local g = h.grid
    local cx, cy = Cell(n.x, n.y)
    for dx = -1, 1 do
        for dy = -1, 1 do
            for _, spot in ipairs(g[(cx + dx) .. ":" .. (cy + dy)] or {}) do
                local p = not spot.dead and spot.node
                if p and p.type == n.type and p.name ~= n.name
                    and ns.Distance(mapID, n.x, n.y, p.x, p.y) <= SHARED_YARDS then
                    return spot
                end
            end
        end
    end
end

local function AddToGrid(mapID, spot)
    local g = Held(mapID).grid
    local cx, cy = Cell(spot.node.x, spot.node.y)
    local key = cx .. ":" .. cy
    g[key] = g[key] or {}
    table.insert(g[key], spot)
    spot.cell = key -- (where it went in: the node may move before it leaves)
end

-- a spot leaves its map's books (its first kind went)
local function Unlist(spot)
    spot.dead = true
    local h = held[spot.mapID]
    if not h then return end
    local list = h.list
    for i = #list, 1, -1 do
        if list[i] == spot then
            table.remove(list, i)
            -- (0.2.6 A1 R1, Codex M1) a build of this map going on: the spots behind this one moved up - its next one
            -- is the one that is now where it was going on; and the map is looked at once more before it is done
            -- (the lists it read may have lost an entry before where it is too)
            local a, b = world and world.job, world and world.zjob
            if a and a.map == spot.mapID then
                if a.phase == 3 and i < a.i then a.i = a.i - 1 end
                a.again = true
            end
            if b and b.map == spot.mapID then -- (the zone you are in, in portions: Codex M3)
                if b.phase == 3 and i < b.i then b.i = b.i - 1 end
                b.again = true
            end
            break
        end
    end
    local cell = spot.cell and h.grid[spot.cell]
    if cell then
        for i = #cell, 1, -1 do
            if cell[i] == spot then table.remove(cell, i) break end
        end
        if #cell == 0 then h.grid[spot.cell] = nil end
    end
end
-- every spot held, map by map (fn(spot))
local function EachSpot(fn)
    for _, h in pairs(held) do
        for _, spot in ipairs(h.list) do fn(spot) end
    end
end

---------------------------------------------------------------------------
-- Minimap pins only near you (v0.1.23 P1)
--   Sven, 13.11.2026, Stranglethorn, walking: Gathercraft up to 20 % of the
--   addon time, 5 % with the minimap pins off. HereBeDragons works through
--   every registered minimap pin on each frame you move - also the ones half
--   a zone away. So every node of your zone still has its pin frame, with
--   its look and the kinds sharing its spot, but only the ones near you are
--   registered with HereBeDragons (and only those are on the screen).
--     MINI_IN / MINI_OUT: registered from 400 yd, taken off beyond 450 yd.
--       The minimap shows 233 yd at its widest zoom outdoors, a square one
--       about 330 yd into its corners; 400 leaves 70 yd for what you ride
--       until the next look. 50 yd between on and off: no flicker at the edge.
--     MINI_MOVE / MINI_EVERY: looked at again once you are 50 yd from the
--       last look, and after 2 s when you moved at all. Not while you stand.
--     MINI_CELL: the zone in squares of 150 yd, so a look goes through the
--       squares in reach and not through the zone.
---------------------------------------------------------------------------
local MINI_IN, MINI_OUT = 400, 450
local MINI_MOVE, MINI_EVERY, MINI_TICK = 50, 2, 0.5
local MINI_CELL = 150
local miniAll = {}       -- every minimap pin of your zone, near or not (pin -> true)
local miniCells = {}     -- square -> { pin, ... }
local miniCount = { near = 0, zone = 0 }
local here = {}          -- where the last look was: map, x, y, t; w, h = the zone in yards

local function ZoneYards(mapID)
    local w, h
    if C_Map.GetMapWorldSize then w, h = C_Map.GetMapWorldSize(mapID) end
    if not w or w == 0 then w, h = 1000, 1000 end -- as ns.Distance does
    return w, h
end

local function MiniCell(x, y)
    return math.floor(x * here.w / MINI_CELL) * 4096 + math.floor(y * here.h / MINI_CELL)
end

-- yards from the last look to a node, or nil when we do not know where you are
local function MiniDist(n)
    if not (here.x and n and n.x and n.y) then return nil end
    local dx, dy = (n.x - here.x) * here.w, (n.y - here.y) * here.h
    return math.sqrt(dx * dx + dy * dy)
end

-- Where you are, for the pins of mapID. False: not known, or not in that zone
local function MiniHere(mapID)
    local map, x, y = ns.GetPlayerPos()
    if here.map ~= mapID then
        here.map = mapID
        here.w, here.h = ZoneYards(mapID or 0)
        here.x, here.y = nil, nil
    end
    if not (map and x and y and map == mapID) then return false end
    here.x, here.y, here.t = x, y, GetTime()
    return true
end

local function MiniOn(m)
    if miniOn[m] then return end
    local n = m.node
    -- (0.2.2 W4) its colour and alpha now: the 3-s look only goes over the pins near you
    if RefreshPin then RefreshPin(m) end
    HBDPins:AddMinimapIconMap(REF, m, m.mapID, n.x, n.y, false, false)
    miniOn[m] = true
    miniCount.near = miniCount.near + 1
end

local function MiniOff(m)
    if not miniOn[m] then return end
    HBDPins:RemoveMinimapIcon(REF, m)
    miniOn[m] = nil
    miniCount.near = miniCount.near - 1
end

-- a pin frame leaves the zone's books (its node went, or the zone did)
local function MiniForget(m, bulk)
    MiniOff(m)
    if not miniAll[m] then return end
    miniAll[m] = nil
    miniCount.zone = miniCount.zone - 1
    local cell = not bulk and m.cell and miniCells[m.cell]
    if cell then
        for i = #cell, 1, -1 do
            if cell[i] == m then table.remove(cell, i) break end
        end
        if #cell == 0 then miniCells[m.cell] = nil end
    end
    m.cell = nil
end

-- Which pins are near now: off what is beyond MINI_OUT, on what is within
-- MINI_IN. Goes through the registered pins and the squares in reach.
local function MiniLook()
    for m in pairs(miniOn) do
        local d = MiniDist(m.node)
        if not d or d > MINI_OUT then MiniOff(m) end
    end
    if not here.x then return end
    local cx0, cx1 = math.floor((here.x * here.w - MINI_IN) / MINI_CELL), math.floor((here.x * here.w + MINI_IN) / MINI_CELL)
    local cy0, cy1 = math.floor((here.y * here.h - MINI_IN) / MINI_CELL), math.floor((here.y * here.h + MINI_IN) / MINI_CELL)
    for cx = cx0, cx1 do
        for cy = cy0, cy1 do
            local cell = miniCells[cx * 4096 + cy]
            if cell then
                for i = 1, #cell do
                    local m = cell[i]
                    if not miniOn[m] and (MiniDist(m.node) or MINI_OUT) <= MINI_IN then MiniOn(m) end
                end
            end
        end
    end
end

-- /gcr perf: how many minimap pins are registered, and how many the zone has
ns.MiniPinCounts = function() return miniCount.near, miniCount.zone end
-- one look now, whatever the clock says (the tests measure it with this)
ns.MiniPinLook = function()
    if here.map and MiniHere(here.map) then MiniLook() end
end

-- The minimap pin of a spot (only spots of the zone you are in have one, and
-- only the ones near you are registered: see above). It points at the spot,
-- which holds the kinds sharing it: linked before the colour is worked out
-- (the spot shows its best kind).
local function MakeMini(spot)
    local n, mapID = spot.node, spot.mapID
    local _, miniSize = Sizes(n)
    local m = table.remove(freeMini) or CreatePin()
    m.node, m.mapID, m.isMini, m.layer, m.spot = n, mapID, true, Layer(n), spot
    spot.mini = m
    m:EnableMouse(false) -- the game's blip below gets the mouse (Core.lua shows our tooltip)
    m:SetSize(miniSize, miniSize)
    m.icon:SetTexture(NodeIcon(n))
    m.icon:SetDesaturated(n.pendingReport and true or false)
    -- grey report pins keep their own look, so they never pass for "subtle"
    local style = MiniStyle()
    m.subtle = style == "subtle" and not n.pendingReport
    m.ringOnly = style == "ring" and not n.pendingReport
    Decorate(m, (m.subtle or m.ringOnly) and RING_SILVER or nil)
    m.icon:SetShown(not m.ringOnly)
    Tint(m)
    SetAlpha(m)
    if here.map ~= mapID then MiniHere(mapID) end
    miniAll[m] = true
    miniCount.zone = miniCount.zone + 1
    if n.x and n.y then -- (a node without a place is in no square: it is never near)
        m.cell = MiniCell(n.x, n.y)
        local cell = miniCells[m.cell]
        if not cell then
            cell = {}
            miniCells[m.cell] = cell
        end
        cell[#cell + 1] = m
    end
    local d = MiniDist(n)
    if d and d <= MINI_IN then MiniOn(m) end
    return m
end

-- the minimap pin of a spot goes back into the pool (bulk: a rebuild drops the zone's books in one go)
local function DropMini(spot, bulk)
    local m = spot.mini
    if not m then return end
    spot.mini = nil
    -- (0.2.6 A1 R2, Codex R2-M2) a pin of before a rebuild or a zone change: the work that takes them down has it
    if not miniAll[m] then return end
    MiniForget(m, bulk)
    m:Hide()
    m.node, m.spot = nil, nil
    freeMini[#freeMini + 1] = m
end

---------------------------------------------------------------------------
-- (0.2.6 A1) The world map pins of one map only (concept "Speicher 0.2.6",
-- Fassung 2 A1 §2-§3 and Nachtrag 2.1 §1-§3; Codex rounds 1-3, 29.11.2026).
--   Up to 0.2.5 every node of every loaded zone had its world map pin
--   registered with HereBeDragons (22,404 live, 28.11.2026): the library goes
--   over all of them at every refresh of the map, and each one keeps a frame,
--   its textures and the library's own table. Now only the pins of the map
--   the world map shows are registered:
--     a zone or below (zone, city, dungeon, micro map, floor): the node pins
--       of that map and of every map whose parent chain in HereBeDragons' own
--       map table leads to it (its groups and floors too) - the pins the
--       library would show on it; whether one really shows is still the
--       library's to say;
--     a continent, the world, the cosmic map, no map: none (one call);
--     the world map closed: none - the closing takes all of ours off in
--       one call (0.2.6-karte1: the library shows every pin it holds at an
--       opening, at once); opened again, the window builds them anew;
--     before the first opening after the login: none.
--   One place does it, Reconcile: it compares what is wanted (the map) with
--   what is registered and does what is missing. The maps with work to do
--   are "dirty": an import of a zone (also with no new point), a grey report,
--   a node that changed while the map was closed, a build broken off. A dirty
--   map is worked on until it is done - its nodes into spots, its grey
--   reports, then a pin for every spot that has none - in portions: all of
--   it, with HereBeDragons' calls in it, takes at most 2 ms a frame. Each
--   change of the map counts the generation up: a build of another map stops
--   and registers nothing late. A map closed while it is built stays dirty;
--   opened again, it is finished.
--   The minimap is the same as before: the zone you are in, its pins near you.
---------------------------------------------------------------------------
-- the map types (the game's Enum.UIMapType where it has one)
local MAPTYPE = (function()
    local e = (Enum and Enum.UIMapType) or {}
    return { continent = e.Continent or 2, zone = e.Zone or 3, dungeon = e.Dungeon or 4, micro = e.Micro or 5 }
end)()
local BUDGET_MS = 2.0 -- all A1 work of one frame, HereBeDragons' calls in it included (F2.1 §3)
world = {
    root = nil,     -- the map whose pins are registered (nil: none)
    maps = {},      -- root and the maps below it (map -> true)
    order = {},     -- the same in order: root first
    dirty = {},     -- maps of root with work left (map -> true)
    gen = 0,        -- counts every change of what is wanted and every full rebuild
    rgen = 0,       -- (R1) counts the full rebuilds only: the zone you are in is built anew with them, not with a change of
                    -- the world map's map
    opened = false, -- the world map was opened since the login
    job = nil,      -- the map being worked on: { map, gen, phase, i, again }
    -- (0.2.6 A1 R1, Codex M2) the one booking of our node pins on HereBeDragons' world map: Add, Remove, RemoveAll
    -- below are the only ways on and off it - the build, the single pins, a change of the map, /gcr mapdiag
    on = {},        -- the pins registered now (pin -> true): only registrations the library took
    regBy = {},     -- how many of them per map
    -- (0.2.6 A1 R1, Codex M4) pins on the map whose spot went (a node gone, filtered, moved; a rebuild; the diagnosis):
    -- hidden, they wait for a spot of their node to take them again (where they are: no call to the library) or for
    -- the map's work to take them off. While the world map is closed nothing goes to the library.
    orphans = {},   -- in the order they lost their spot (one taken again stays in it until the sweep passes)
    orphBy = {},    -- how many of them per map
    byNode = {},    -- node -> the world map pin made for it (on its spot, or waiting)
    -- (0.2.6 A1 R2, Codex R2-M2) what a rebuild or a zone change let go, taken down in portions before the new is built:
    -- { held = spots of before, dead = a rebuild's: they go / forget = maps not held any more: they go out of the books }
-- (their world map pins wait to go, or go into the pool when they are off the map), { minis = the minimap pins of before }
    down = {},
    reg = 0,        -- our node pins registered on the world map now
    proxies = 0,    -- of them grey reports
}
-- the clock of the A1 work (the tests set their own)
local function Clock() return (ns.PinsClock or debugprofilestop)() end
-- what A1 did, for /gcr perf on (PinsPerf below): the A1 work of a frame summed up
local a1 = { at = nil, sum = 0, peak = 0, frames = 0, over = 0, overWhere = {}, total = 0, overThis = false,
    depth = 0, unit = 0.02, wantAt = nil, doneIn = nil, doneFrames = nil, workFrames = 0, builds = 0, removeAll = 0 }
-- (0.2.6 A1 R1, Codex M3) for /gcr perf on besides the A1 work: HereBeDragons' refresh of the world map (timed by a
-- hook on it while it measures), the frame time (the clock between two frames), the time until a build was complete
a1.open0, a1.measuring = 0, false
a1.rf = { n = 0, max = 0, total = 0, open = nil }
a1.ft = { n = 0, max = 0, over = 0, mapMax = 0, mapOver = 0, open = nil }
-- (R3, Sven 29.11.2026: variant B) the opening of the world map, or another map on the open one: for 0.5 s the world map's
-- work may take up to 6 ms of a frame (planned with the reserve to 5.5 ms); everything else keeps its 2 ms - the zone you
-- are in and its minimap pins, the filters, the imports, the changes in the background (a rebuild ends the window).
-- /gcr perf on counts the frames of the window apart (a1.win): largest, over 6 ms
a1.openMs, a1.openFor, a1.openUntil = 6.0, 0.5, 0
a1.win = { frames = 0, peak = 0, over = 0, total = 0 }
local function Spend(what, ms)
    local now = GetTime()
    if a1.at ~= now then
        a1.at, a1.sum, a1.overThis, a1.winThis = now, 0, false, false
        a1.frames = a1.frames + 1
    end
    a1.sum = a1.sum + ms
    a1.total = a1.total + ms
    local w = a1.win
    if a1.openThis == now and not a1.winThis then
        -- (R3, variant B: a frame of the opening's window - counted apart, its limit 6 ms. R4, Codex R4-M2: only a frame
        -- in which the opening's own work ran on the window's plan; other work within the 0.5 s counts with the 2 ms)
        a1.winThis = true
        w.frames = w.frames + 1
    end
    if a1.winThis then
        w.total = w.total + ms
        if a1.sum > w.peak then w.peak = a1.sum end
        if a1.sum > a1.openMs and not a1.overThis then
            a1.overThis = true
            w.over = w.over + 1
        end
        return
    end
    if a1.sum > a1.peak then a1.peak = a1.sum end
    if a1.sum > BUDGET_MS and not a1.overThis then
        a1.overThis = true
        a1.over = a1.over + 1
        a1.overWhere[what] = (a1.overWhere[what] or 0) + 1
    end
end
-- fn as A1 work (inside another one: booked by that one)
local function Timed(what, fn, ...)
    if a1.depth > 0 then return fn(...) end
    a1.depth = 1
    local t0 = Clock()
    a1.open0 = t0
    local ok, r = pcall(fn, ...)
    a1.depth = 0
    Spend(what, Clock() - t0)
    if not ok then error(r, 0) end
    return r
end
-- (0.2.6 A1 R1, Codex M3) the A1 work of this frame up to now: what was booked, and what the work going on took so far
function a1.Spent()
    local s = a1.at == GetTime() and a1.sum or 0
    if a1.depth > 0 then s = s + (Clock() - a1.open0) end
    return s
end
-- the plan of a portion: the frame's A1 work so far and the largest unit of the last frames below the 2 ms less a
-- reserve of 0.5 ms for what is not foreseen - a step of the garbage collector, a frame made new (measured 29.11.2026 in
-- the mock with Sven's data: The Barrens cold, planned up to the 2 ms, took 2.78 ms in its largest frame)
function a1.Over() return a1.Spent() + a1.unit >= BUDGET_MS - 0.5 end
-- (R3, variant B) the plan of the world map's work: in the opening's window up to its 6 ms less the same reserve
-- (R4, Codex R4-M2) only for the work the opening or the change of the map brought: its maps (world.openWork), what it
-- takes down (d.open), its sweep (world.openSweep); work that comes later - an import, a single change - plans with the
-- 2 ms, also within the 0.5 s
function a1.OverOpen()
    if GetTime() >= a1.openUntil then return a1.Over() end
    a1.openThis = GetTime() -- (the frame is one of the window: /gcr perf counts it apart)
    return a1.Spent() + a1.unit >= a1.openMs - 0.5
end
world.openWork, world.openSweep = {}, false
-- (0.2.6-m1c, Codex R4-M2 of round 5) the opening's work is the stock the map has when the window begins: its nodes and
-- its reports then (counted), and the spots made from them. What comes later - an import also while the opening still
-- builds - is built at 2 ms: the nodes and reports behind the counted ones, the spots made from them (late), every unit
-- once the map's first pass is done (done: what is left then is the later work's)
function world.Stock(map)
    local pending = ns.db.sync and ns.db.sync.pending and ns.db.sync.pending[map]
    return { n = #(ns.db.nodes[map] or {}), p = pending and #pending or 0, late = setmetatable({}, { __mode = "k" }) }
end
-- the window begins (the opening, another map on the open one); the work it finds is its own: the maps with work left,
-- what waits to be taken down, the sweep (a change of the map adds its own maps, SetRoot)
function a1.OpenWindow()
    a1.openUntil = GetTime() + a1.openFor
    for map in pairs(world.dirty) do world.openWork[map] = world.openWork[map] or world.Stock(map) end
    for _, d in ipairs(world.down) do
        if d.held then d.open = true end
    end
    world.openSweep = true
end
-- one unit of a portion (a node into its spot - the filters, the grouping -, a pin), its time learned for the plan
function a1.Unit(fn, ...)
    local u0 = Clock()
    fn(...)
    local u = Clock() - u0
    if u > a1.unit then a1.unit = u end
end
-- (0.2.6-karte1, Sven's live test of m3: the frame of an opening 533 ms, our show hook 107.6 ms of it, the A1 work 0.04 ms)
-- The library's work for our world map pins is the frame's A1 work too: the scripts of our pins it runs outside our own
-- work (its refresh when the map shows or changes, its own events) - and, while /gcr perf on times its refresh, the
-- refresh as a whole when ours are on it (the scripts in it then go with it, not twice). Booked as "library": the frame's
-- sum has it (what is planned after it in the frame sees it), a frame over its limit counts by it, /gcr perf shows it.
a1.lib, a1.inRefresh = { n = 0, ms = 0 }, false
function a1.Library(ms)
    local l = a1.lib
    l.n, l.ms = l.n + 1, l.ms + ms
    Spend("library", ms)
end
LibStart = function()
    if a1.depth > 0 or a1.inRefresh then return nil end
    return Clock()
end
LibBook = function(t0) a1.Library(Clock() - t0) end

-- The map's type (a zone or below, or a continent and above), by the game's map info; HereBeDragons' table else
local function MapType(m)
    local ok, info = pcall(C_Map.GetMapInfo, m)
    if ok and type(info) == "table" and type(info.mapType) == "number" then return info.mapType end
    local d = HBD and HBD.mapData and HBD.mapData[m]
    return d and d.mapType
end
-- parent -> the maps right below it, from HereBeDragons' own map table (which it built with the map groups and
-- floors); made once, again when the library has another table
local mapIndex = { below = {}, of = nil }
local function Children(parent)
    local data = HBD and HBD.mapData
    if type(data) ~= "table" then return nil end
    if mapIndex.of ~= data then
        local below = {}
        mapIndex.below, mapIndex.of = below, data
        for id, d in pairs(data) do
            local p = type(d) == "table" and d.parent
            if p and p ~= 0 and p ~= id then
                below[p] = below[p] or {}
                table.insert(below[p], id)
            end
        end
        for _, list in pairs(below) do table.sort(list) end
    end
    return mapIndex.below[parent]
end
ns.PinsMapIndexReset = function() mapIndex.of = nil end -- (the tests: HereBeDragons' table changed in place)
-- The maps whose node pins the world map may show on m: m, and below a zone, dungeon or micro map every map whose
-- parent chain leads to m (HereBeDragons shows a pin on any such parent: HBD_PINS_WORLDMAP_SHOW_PARENT)
local function Relevant(m)
    local out = { m }
    local t = MapType(m)
    if t == MAPTYPE.zone or t == MAPTYPE.dungeon or t == MAPTYPE.micro then
        local seen, stack = { [m] = true }, { m }
        while #stack > 0 do
            local p = table.remove(stack)
            for _, c in ipairs(Children(p) or {}) do
                if not seen[c] then
                    seen[c] = true
                    out[#out + 1] = c
                    stack[#stack + 1] = c
                end
            end
        end
    end
    return out
end
-- the maps whose spots are held: the world map's maps and the zone you are in
local function IsHeld(mapID) return mapID ~= nil and (world.maps[mapID] or mapID == playerMap) or false end

-- the world map is open (and was opened since the login)
local function WorldOpen()
    return world.opened and WorldMapFrame ~= nil and WorldMapFrame:IsShown() and true or false
end

local driver -- (below: the frame that works on the dirty maps, frame by frame, while the world map is open)
local function ShowDriver()
    if driver and not driver:IsShown() and (world.down[1] or world.zjob or (WorldOpen() and (next(world.dirty) or #world.orphans > 0))) then
        driver:Show()
    end
end
-- a map of the world map's zone has work to do (also while it is worked on: then it stays dirty after)
local function MarkDirty(mapID)
    if not world.maps[mapID] then return end
    -- (R4, Codex R4-M2) a map whose work was done gets new work (an import, a change): not the opening's, 2 ms; one being
    -- built takes the change along in its own work
    if not world.dirty[mapID] then world.openWork[mapID] = nil end
    if not next(world.dirty) and not a1.wantAt then a1.wantAt, a1.wantClock = GetTime(), Clock() end
    world.dirty[mapID] = true
    if world.job and world.job.map == mapID then world.job.again = true end
    ShowDriver()
end

-- (0.2.6 A1 R1, Codex M2) a pin on HereBeDragons' world map where its node is. Only what the library took counts: it
-- says false when it cannot place the pin (no coordinates for the map) and keeps nothing then. Never twice: a pin
-- registered again holds one more map pin in the game - what was there goes first.
function world.Add(w)
    if w.reg then world.Remove(w) end
    local n = w.node
    w.refused = nil
    if HBDPins:AddWorldMapIconMap(REF, w, w.mapID, n.x, n.y, HBD_PINS_WORLDMAP_SHOW_PARENT or 1) == false then
        w.refused, w.refX, w.refY = true, n.x, n.y -- (not on the map: nothing to take off; not asked again there)
        return false
    end
    a1.builds = a1.builds + 1
    w.reg, w.regMap, w.regX, w.regY, w.regGrey = true, w.mapID, n.x, n.y, n.pendingReport and true or nil
    world.on[w] = true
    world.regBy[w.mapID] = (world.regBy[w.mapID] or 0) + 1
    world.reg = world.reg + 1
    if w.regGrey then world.proxies = world.proxies + 1 end
    return true
end
-- a pin off the world map (bulk: the library let go of all of ours in one call already)
function world.Remove(w, bulk)
    if not w.reg then return end
    if not bulk then HBDPins:RemoveWorldMapIcon(REF, w) end
    world.on[w] = nil
    world.regBy[w.regMap] = (world.regBy[w.regMap] or 1) - 1
    world.reg = world.reg - 1
    if w.regGrey then world.proxies = world.proxies - 1 end
    w.reg, w.regGrey = nil, nil
end
-- all of ours off the world map in one call (none registered: no call)
function world.RemoveAll()
    if next(world.on) then
        HBDPins:RemoveAllWorldMapIcons(REF)
        a1.removeAll = a1.removeAll + 1
    end
    for w in pairs(world.on) do w.reg, w.regGrey = nil, nil end
    wipe(world.on)
    wipe(world.regBy)
    world.reg, world.proxies = 0, 0
end
-- our world map pins registered with HereBeDragons (/gcr perf on): what the booking holds (0.2.6 A1 R1, Codex M2)
ns.WorldPinCount = function() return world.reg end
-- (0.2.6-karte1, Sven's live test of m3, 01.12.2026: Azshara, 722 of our pins - the world map stood about a second at
-- EVERY opening; with /gcr worldpins off it did not.) Every pin the library holds when the map shows comes into sight at
-- once, and the library's refresh lets go of it and acquires it again: all of it in the opening's frame, before any of
-- our work, our pins' scripts with it (their look, colour, mouse) - since the A1 build keeps what was registered over a
-- closing (pins3 and 0.2.4 the same; since 0.2.6-m1c a pin's look is a frame of its own, shown and hidden with it). So the
-- closing takes all of ours off the library in ONE call (one by one, the library goes over every pin of the map for each);
-- the frames stay with their spots, nothing else changes. The next opening finds none of ours on the library: its window
-- builds them again (R3, variant B: 6 ms a frame for 0.5 s) - they come within a few frames, and the opening's frame
-- keeps its 6 ms.
function world.CloseOff()
    if not world.opened then return end
    world.RemoveAll() -- (none on it: no call)
    -- (the pins that waited to go are off the library now: into the pool)
    for _, w in ipairs(world.orphans) do
        if w.orphan then world.Release(w, true) end
    end
    wipe(world.orphans)
    world.job = nil
    world.closedOff = true
end
-- the opening after a closing: the maps of the world map's zone have their pins to come again (before the window
-- begins: they are its work)
function world.Reopen()
    if not world.closedOff then return end
    world.closedOff = nil
    for map in pairs(world.maps) do world.dirty[map] = true end
    if next(world.dirty) then a1.wantAt, a1.wantClock, a1.workFrames = GetTime(), Clock(), 0 end
end

-- (0.2.6 A1 R1, Codex M4) a world map pin back into the pool: off the map first (a pin in the pool is never on it)
function world.Release(w, bulk)
    world.Remove(w, bulk)
    if w.orphan then
        w.orphan = nil
        world.orphBy[w.mapID] = (world.orphBy[w.mapID] or 1) - 1
    end
    if w.spot and w.spot.world == w then w.spot.world = nil end
    if w.node and world.byNode[w.node] == w then world.byNode[w.node] = nil end
    w:Hide()
    w.node, w.spot, w.refused, w.diagOff, w.okgen = nil, nil, nil, nil, nil
    freeWorld[#freeWorld + 1] = w
end
-- a pin that lost its spot: hidden at once, it waits on the map (no call to the library); one not on the map goes into
-- the pool right away. (R3, Codex R3-M1) One the rebuild found still to be seen as it is stays in sight: its spot of the
-- new build takes it again where it is
function world.Orphan(w)
    if w.spot and w.spot.world == w then w.spot.world = nil end
    w.spot = nil
    if not w.reg then return world.Release(w) end
    if not w.orphan then
        w.orphan = true
        world.orphBy[w.mapID] = (world.orphBy[w.mapID] or 0) + 1
        world.orphans[#world.orphans + 1] = w
    end
    if w:IsShown() and w.okgen ~= world.rgen then
        w.selfHide = true
        w:Hide()
        w.selfHide = nil
    end
end
-- (R3, Sven's live test of pins3: after the chest box the first opening missed the pins) does the library hold the pin
-- on the map? Its pin of the map's canvas is the pin's parent (HereBeDragons' OnAcquired; OnReleased parents it back
-- to UIParent). The flag "held" alone is not enough: the map closing hides every pin (OnHide) and so forgets it - a pin
-- hidden by a rebuild while the map was closed was then never shown again where the library does not acquire anew
function world.Held(w)
    if w.held then return true end
    local p = w:GetParent()
    return p ~= nil and p ~= UIParent and p.icon == w
end
-- where a world map pin is to be (the map open): off the map while /gcr mapdiag keeps its source off, else on it where
-- its node is - left as it is when it is registered there (a pin taken again shows again if the library holds it)
function world.Place(w)
    local n = w.node
    if diagOn and DiagHides(n) then
        w.diagOff = true -- (/gcr mapdiag: its source is off the map for this session)
        world.Remove(w)
        return
    end
    if w.diagOff then w.diagOff = nil end
    if w.reg and w.regMap == w.mapID and w.regX == n.x and w.regY == n.y and w.regGrey == (n.pendingReport and true or nil) then
        if not w:IsShown() and world.Held(w) then w:Show() end
        return
    end
    if not w.reg and w.refused and w.refX == n.x and w.refY == n.y then return end -- (the library said no there)
    world.Add(w)
end
-- The world map pin of a spot (the map open): its node's pin if that waits on the map - nothing for the library when it
-- is where its node is -, else one from the pool; its look anew
-- (R3, cost per pin) the look of a world map pin as one key, shared by all pins of the same look (no string, one field
-- a pin): its icon, size, grey, ring
world.looks = {}
function world.LookKey(icon, size, grey, ring)
    local a = world.looks[icon]
    if not a then
        a = {}
        world.looks[icon] = a
    end
    local k = size * 4 + (grey and 1 or 0) + (ring and 2 or 0)
    local key = a[k]
    if not key then
        key = {}
        a[k] = key
    end
    return key
end
-- (0.2.6-m1c, Codex R4-M1 of round 5) A kind (herb, ore, chest) switched off as a whole goes off the world map in ONE
-- change, in the frame of the switch: the pins of a kind can not have a frame of their own as parent - HereBeDragons
-- parents each pin to a pin of the map's canvas when it shows it, and back to UIParent when it lets go -, so a world map
-- pin's look (its icon, ring and mask) is in a frame of its own, its face: a child of its kind's holder on the map's
-- canvas, on the pin's place and size (SetAllPoints), shown and hidden with the pin, at the pin's level, its alpha the
-- pin's (the pin keeps its place on the library, its mouse and its tooltip). The holder of a kind the filters leave none
-- of is hidden at the rebuild, before the frame is drawn; its pins are taken off one by one in the frames after, in the
-- frame's 2 ms (the rebuild's portions). Minimap pins and the run target's pin keep their look in themselves.
-- (0.2.6-karte2; Sven's live test of m3 in The Barrens: since m1c three frames of its own a pin - the pin, its face, a
-- frame inside it for the ring's inset - and pins3 one) The pin is the one frame of its own: its textures are drawn by
-- the holder of its kind and layer (one frame for all of them), anchored to the pin. A kind off is still one Hide a
-- holder (its layers: one call each, in the same frame). The holders of the layers stand at the pins' level and the
-- layer (KeepLayer): own finds above shared ones above known spawn points, of every kind, as the pins' levels were.
world.holders = {}
function world.Holder(kind, layer)
    local key = kind .. "|" .. (layer or 1)
    local h = world.holders[key]
    if not h then
        local canvas = WorldMapFrame and WorldMapFrame.GetCanvas and WorldMapFrame:GetCanvas() or WorldMapFrame or UIParent
        h = CreateFrame("Frame", nil, canvas)
        h:SetAllPoints(canvas)
        h.gcKind, h.gcLayer = kind, layer or 1
        world.holders[key] = h
        -- (a holder made for a kind that is off now: hidden at once, as the rebuild hides the others)
        if world.kindOff and world.kindOff[kind] then h:Hide() end
    end
    return h
end
-- the kinds the filters leave none of now (the profession filter, the chest box): kind -> true. Read from the strings of
-- world.KindsNow (its first two fields are these two filters): no filter asked once more
function world.KindsOff(now)
    local off = {}
    for t, s in pairs(now or {}) do
        local prof, chest = s:match("^(%a+)|(%a+)|")
        if prof == "true" or chest == "true" then off[t] = true end
    end
    return off
end
-- a world map pin's look (icon, ring, mask) to the holder of its kind and layer - the first time, or when a pin of the
-- pool comes with another kind or layer: moved together (the mask taken off and put on again around the move); the icon
-- anchored to the pin (Decorate sets its inset); shown as the pin is
function world.Look(w, kind)
    local h = world.Holder(kind or "other", w.layer or 1)
    if w.lookHolder == h then return h end
    local masked = w.masked and w.mask
    if masked then w.icon:RemoveMaskTexture(w.mask) end
    for _, r in ipairs({ w.icon, w.ring or false, w.mask or false }) do
        if r then r:SetParent(h) end
    end
    if masked then w.icon:AddMaskTexture(w.mask) end
    if not w.lookHolder then
        w.icon:ClearAllPoints()
        w.icon:SetAllPoints(w)
    end
    w.lookHolder = h
    world.LookShown(w, w:IsVisible() and true or false)
    return h
end
-- the look in sight with the pin, or not (its ring only with a ring look, not while /gcr mapdiag noring hides it)
function world.LookShown(w, on)
    w.icon:SetShown(on)
    if w.ring then w.ring:SetShown(on and w.ringOn and not w.diagRing or false) end
end
function world.Attach(spot)
    local cost = world.cost
    local c0 = cost and Clock()
    local n, mapID = spot.node, spot.mapID
    local w = world.byNode[n]
    if w and w.orphan and w.mapID == mapID then
        w.orphan = nil
        world.orphBy[mapID] = (world.orphBy[mapID] or 1) - 1
    else
        w = table.remove(freeWorld)
        if not w then
            w = CreatePin()
            if cost then cost.new = cost.new + 1 end
        end
    end
    local c1 = cost and Clock()
    world.byNode[n] = w
    w.sgen, w.okgen = world.rgen, nil -- (the rebuild its spot is of: a pin of an older one waits - R2-M2)
    local worldSize = Sizes(n)
    w.node, w.mapID, w.isMini, w.layer, w.isWorld, w.spot = n, mapID, nil, Layer(n), true, spot
    world.Look(w, n.type) -- (0.2.6-m1c, R4-M1; karte2: its look drawn by its kind's holder)
    spot.world = w
    w:EnableMouse(WorldMouse()) -- (see WorldMouse: always, or with Shift)
    -- (R3, cost per pin) size, icon, grey and ring only when the pin has another look: a pin taken again or from the pool
    -- with the same look keeps it (with /gcr mapdiag on, or a pin it changed, all of it anew as before)
    local icon, grey = NodeIcon(n), n.pendingReport and true or false
    local ring = (RingedWorld() and not n.pendingReport) and RING_SILVER or nil
    local look = world.LookKey(icon, worldSize, grey, ring)
    if w.look ~= look or diagOn or w.diagRing or w.diagMask then
        w:SetSize(worldSize, worldSize)
        w.icon:SetTexture(icon)
        w.icon:SetDesaturated(grey)
        Decorate(w, ring)
        w.look = look
    elseif cost then
        cost.same = cost.same + 1
    end
    local c2 = cost and Clock()
    Tint(w)
    SetAlpha(w)
    local c3 = cost and Clock()
    world.attaching = w -- (its colour is set: the show hook leaves it)
    world.Place(w)
    world.attaching = nil
    if cost then
        local c4 = Clock()
        cost.n = cost.n + 1
        cost.take, cost.look, cost.colour, cost.place = cost.take + (c1 - c0), cost.look + (c2 - c1), cost.colour + (c3 - c2), cost.place + (c4 - c3)
    end
    return w
end
-- the pins that wait on the map and were not taken again: off it (the map open; Over: the frame's time is up)
function world.Sweep(Over)
    local list = world.orphans
    while #list > 0 do
        local w = list[#list]
        -- (R3) one taken again meanwhile is no work: only a pin taken off asks the frame's plan (after a rebuild that kept
        -- them the list holds all of them - the build's end was else counted a frame late)
        if w.orphan and Over and Over() then return false end
        list[#list] = nil
        if w.orphan then world.Release(w) end
    end
    return true
end
-- (0.2.6 A1 R2, Codex R2-M1) a list of the map changed while a build of it reads it (a grey report came or went - also
-- one that never became a spot: a node found there, the filters): the build goes over the map once more
function world.Touched(mapID)
    local a, b = world.job, world.zjob
    if a and a.map == mapID then a.again = true end
    if b and b.map == mapID then b.again = true end
end
-- (Codex M1) the pins of a map on the library that are no live spot's pin and do not wait to go yet: they wait now
function world.Recount(map)
    for w in pairs(world.on) do
        if w.regMap == map and not w.orphan and not (w.spot and w.spot.world == w and not w.spot.dead and w.sgen == world.rgen) then
            world.Orphan(w)
        end
    end
end
-- (0.2.6 A1 R2, Codex R2-M2) A rebuild or a zone change lets go of the spots and minimap pins of before; they are
-- taken down in portions within the frame's 2 ms, before the zone you are in and the world map are built anew: a world
-- map pin of an old spot waits to go (the map's work takes it again or takes it off), a minimap pin comes off the library
-- into the pool. What must not be seen is hidden at once by the rebuild itself (the world map pins shown) and by the
-- pins' guard (an old one the library shows again).
function world.DownMinis()
    if next(miniAll) then world.down[#world.down + 1] = { minis = miniAll } end
    miniAll, miniCells = {}, {}
    miniCount.zone = 0
end
function world.DownSpot(spot, d)
    local w = spot.world
    if w and w.spot == spot then
        -- (R3, Codex R3-M1 and Sven's live test: "I see the pins build every time") a rebuild's pin the map does not show
        -- now that is still to be seen as it is stays shown: the next opening shows it at once, before any work
        if d.dead and w.okgen ~= world.rgen and not WorldOpen() and w:IsShown() and world.Valid(w) then w.okgen = world.rgen end
        world.Orphan(w) -- (off the map already: into the pool)
    end
    if d.forget then
        -- (a map not held any more: its spots out of the books)
        spot.dead = true
        if pinsByNode[spot.node] == spot then pinsByNode[spot.node] = nil end
        for _, o in ipairs(spot.others or {}) do
            if pinsByNode[o] == spot then pinsByNode[o] = nil end
        end
        DropMini(spot)
    elseif d.dead then
        spot.dead = true
    end
end
function world.DownMini(m)
    MiniOff(m) -- (the one call to the library that costs)
    m:Hide()
    if m.spot and m.spot.mini == m then m.spot.mini = nil end
    m.node, m.spot, m.cell = nil, nil, nil
    freeMini[#freeMini + 1] = m
end
function world.Down(Over, OverW)
    local q = world.down
    while q[1] do
        local d = q[1]
        if d.held then
            while true do
                if not d.list then
                    local k = next(d.held, d.key)
                    if k == nil then break end
                    d.key, d.list, d.i = k, d.held[k].list, 1
                end
                while d.i <= #d.list do
                    if ((d.open and OverW) or Over)() then return false end -- (R4-M2: the window only for the opening's)
                    local spot = d.list[d.i]
                    d.i = d.i + 1
                    a1.Unit(world.DownSpot, spot, d)
                end
                d.list = nil
            end
        else
            while true do
                local m = next(d.minis, d.key)
                if m == nil then break end
                if Over() then return false end
                d.key = m
                a1.Unit(world.DownMini, m)
            end
        end
        table.remove(q, 1)
    end
    world.present = {} -- (R3-M1: the check's sets of the rebuild)
    return true
end
-- after a single change with the map open and no work left on it: what lost its spot goes off the map now
function world.Settle()
    if #world.orphans > 0 and WorldOpen() and not next(world.dirty) then Timed("node", world.Sweep) end
end

-- what keeps a node off the maps altogether (the filters come before the grouping)
local function Kept(mapID, n)
    -- the Zones tab picks what Start run farms; the map shows everything,
    -- unless the option says the map follows it too
    if ns.db.mapFollowsZones and not ns.IsNodeEnabled(n, mapID) then return false end
    if ns.HiddenByProfession(n) then return false end -- Options: only what you can gather
    if n.type == "chest" and ns.db.chestsHidden then return false end -- Options: chests off
    if HideGrey() and NodeLevel(n) == "grey" then return false end -- Options → Leveling
    return true
end

-- A node into its spot, and the spot's pins, for a map whose spots are held (the world map's maps, the zone you are
-- in): a minimap pin in the zone you are in; a world map pin for a map of the world map's zone - now, while the map
-- is open and has no work left, else its map is dirty (built in portions, or when the map is opened). noWorld: the
-- portions make the world map pins themselves.
local function AddNodePins(mapID, n, noWorld)
    if not IsHeld(mapID) then return end
    local showWorld = WorldPinsShown() and world.maps[mapID] and not noWorld
    local showMini = MiniPinsShown() and mapID == playerMap
    if not ((WorldPinsShown() and world.maps[mapID]) or showMini) then return end
    if not Kept(mapID, n) then return end -- (0.2.6 A1 R1: the filters, the dear part, only for what shows somewhere)
    if n.source == "questie" then
        local shared = FindSharedSpot(mapID, n)
        if shared then
            shared.others = shared.others or {}
            table.insert(shared.others, n)
            pinsByNode[n] = shared
            -- the spot's colour may change with the new kind
            if shared.world then Tint(shared.world) SetAlpha(shared.world) end
            if shared.mini then Tint(shared.mini) SetAlpha(shared.mini) end
            return shared
        end
    end
    local spot = { mapID = mapID, node = n }
    local h = Held(mapID)
    h.list[#h.list + 1] = spot
    pinsByNode[n] = spot
    if n.source == "questie" then AddToGrid(mapID, spot) end
    if showWorld then
        if WorldOpen() and not world.dirty[mapID] then Timed("node", world.Attach, spot) else MarkDirty(mapID) end
    end
    if showMini then MakeMini(spot) end
    return spot
end

-- Removes the pins of one node
local RequestRebuild -- forward declaration
local rebuilding = false

-- (0.2.6 A1 R1, Codex M5) The kinds sharing spots after a single change: as a build puts them, at once, no rebuild.
local group = {}
-- a spot goes with its pins (its world map pin waits on the map, hidden - Codex M4); its kinds have no spot then
function group.Drop(spot)
    if pinsByNode[spot.node] == spot then pinsByNode[spot.node] = nil end
    for _, o in ipairs(spot.others or {}) do
        if pinsByNode[o] == spot then pinsByNode[o] = nil end
    end
    spot.others = nil
    if spot.world then world.Orphan(spot.world) end
    DropMini(spot, rebuilding)
    if not rebuilding then Unlist(spot) end
end
-- kinds (node -> true) into their spots again in the zone's order - the order a build takes them in, so the first kind
-- of a spot is the same; one alone needs no order
function group.InOrder(mapID, kinds)
    local one = next(kinds)
    if one == nil then return end
    if next(kinds, one) == nil then
        AddNodePins(mapID, one)
        return
    end
    for _, n in ipairs(ns.db.nodes[mapID] or {}) do
        if kinds[n] then
            kinds[n] = nil
            AddNodePins(mapID, n)
        end
    end
    for n in pairs(kinds) do AddNodePins(mapID, n) end -- (not in the zone's list: as before, last)
end
-- a kind leaves the spot it shares (the spot stays: its first kind is the same)
function group.Leave(spot, n)
    local others = spot.others or {}
    for i = #others, 1, -1 do
        if others[i] == n then table.remove(others, i) end
    end
    pinsByNode[n] = nil
    -- the spot's colour may have come from this kind
    if spot.world then Tint(spot.world) SetAlpha(spot.world) end
    if spot.mini then Tint(spot.mini) SetAlpha(spot.mini) end
end
-- a spot of known spawn points with a kind within reach of n (10 yd): a build decides about n and it together
function group.Linked(mapID, n, spot)
    if spot.node.type ~= n.type then return false end
    if ns.Distance(mapID, n.x, n.y, spot.node.x, spot.node.y) <= SHARED_YARDS then return true end
    for _, o in ipairs(spot.others or {}) do
        if ns.Distance(mapID, n.x, n.y, o.x, o.y) <= SHARED_YARDS then return true end
    end
    return false
end
-- One node new or changed (moved, harvested - an own node now -, filtered...): where it was and where it is the spots
-- are made anew, their kinds go in again in the zone's order - the rule of a build (known spawn points only, the same
-- type, another name, within 10 yd of the spot's first kind) holds after the change too. (0.2.6 A1 R2, Codex R2-M4)
-- Which spots: its own spot with every kind of it, and every spot of known spawn points linked to one of these kinds
-- (a kind of it within 10 yd), and the ones linked to those - where it was and where it is. A build decides about
-- such a group together (who comes first carries the spot); a kind set free could else go to a spot of the group that
-- a build would have made differently (Copper, Tin, Silver at 0, 9, 18 yd: Copper away, a rebuild gives Tin with Silver).
function group.Change(mapID, node)
    local kinds, queue = { [node] = true }, { node }
    local function Take(spot)
        if not spot or spot.dead then return end
        kinds[spot.node] = true
        queue[#queue + 1] = spot.node
        for _, o in ipairs(spot.others or {}) do
            kinds[o] = true
            queue[#queue + 1] = o
        end
        group.Drop(spot)
    end
    local old = pinsByNode[node]
    if old and old.node ~= node then group.Leave(old, node) else Take(old) end
    local h = held[mapID]
    local i = 1
    while h and i <= #queue do
        local k = queue[i]
        i = i + 1
        if k.source == "questie" and k.x and k.y then
            -- (a kind of a spot is within 10 yd of its first one: the spots linked lie within 20 yd - two squares)
            local near = {}
            local cx, cy = Cell(k.x, k.y)
            for dx = -2, 2 do
                for dy = -2, 2 do
                    for _, spot in ipairs(h.grid[(cx + dx) .. ":" .. (cy + dy)] or {}) do
                        if not spot.dead and group.Linked(mapID, k, spot) then near[#near + 1] = spot end
                    end
                end
            end
            for _, spot in ipairs(near) do Take(spot) end
        end
    end
    group.InOrder(mapID, kinds)
end

-- Removes the pins of one node (a grey report that went); the other kinds of its spot, if it was their first, into
-- spots again as a build puts them (Codex M5: no rebuild)
local function RemoveNodePins(n)
    local spot = pinsByNode[n]
    if not spot then return end
    if spot.node ~= n then return group.Leave(spot, n) end
    local kinds = {}
    for _, o in ipairs(spot.others or {}) do kinds[o] = true end
    group.Drop(spot)
    if not rebuilding then group.InOrder(spot.mapID, kinds) end
end

---------------------------------------------------------------------------
-- Build / update
---------------------------------------------------------------------------
-- Every few seconds: cooldowns run out, and your skill may have gone up.
-- (0.2.2 P2e; P2d's count with Sven's saved data: 19,472 world map pins in
-- 45 zones, every one of them looked at every 3 s, the map open or not.)
-- Only the pins that can be seen now: the world map pins shown (none while
-- the map is closed) and the minimap pins of your zone. A world map pin that
-- comes into sight gets its colour and alpha then (WorldPinShown).
-- Only when your skill changed a colour (rare: a skill-up, training, a
-- profession dropped) do all world map pins, shown or not, take it at once,
-- as before.
local greyRebuild = false
local function UpdateAlpha()
    local changed, greyChanged = CheckSkills()
    -- hidden grey nodes: the pins themselves change, a moment later (not
    -- right while you loot the node that gave the point)
    if greyChanged and HideGrey() and not greyRebuild then
        greyRebuild = true
        C_Timer.After(5, function()
            greyRebuild = false
            RequestRebuild()
        end)
    end
    if changed then
        EachSpot(function(spot)
            if spot.world then
                Tint(spot.world)
                SetAlpha(spot.world)
            end
        end)
    else
        for pin in pairs(worldShown) do
            -- (the run target's pin keeps its own look: SetAlpha would hide it)
            if pin.node and not pin.isTarget then SetAlpha(pin) end
        end
    end
    -- (0.2.2 W4) the minimap pins near you (registered with HereBeDragons, the only
    -- ones the minimap shows); one that comes near gets its look then (MiniOn). A
    -- colour change still goes to every pin of the zone at once, as before.
    for m in pairs(changed and miniAll or miniOn) do
        if changed then Tint(m) end
        SetAlpha(m)
    end
end
ns.PinsUpdateAlpha = UpdateAlpha -- (the tests)

-- The plan run began, ended or needs other materials: every pin gets its
-- ring and its alpha anew, now (not with the next round a few seconds on)
ns.PlanPinsChanged = function()
    EachSpot(function(spot)
        if spot.world then
            Tint(spot.world)
            SetAlpha(spot.world)
        end
        if spot.mini then
            Tint(spot.mini)
            SetAlpha(spot.mini)
        end
    end)
end
-- a grey node the option "Hide grey nodes" keeps off the map (for the plan
-- run's line "N plan nodes hidden": the plan switches nothing on)
ns.PinHiddenGrey = function(n)
    return (HideGrey() and NodeLevel(n) == "grey") and true or false
end

-- Unconfirmed reports in zones without known spawn points (new Forever
-- zones) get grey pins. They are drawn from proxy tables, never saved, never
-- routed. Only zones of the continent you are on: a flood of reports for far
-- away maps draws nothing.
local proxies = {} -- pending report -> its pin node (rebuilt with the pins)

local function PendingEligible(mapID)
    if not (WorldPinsShown() or MiniPinsShown()) then return false end
    if ns.HasKnownSpawns and ns.HasKnownSpawns(mapID) then return false end
    local here = playerMap and ns.GetContinent(playerMap)
    return here ~= nil and ns.GetContinent(mapID) == here
end

-- (R3, Codex R3-M1) A rebuild keeps the world map pins still to be seen as they are: no Hide, no call to the library
-- (the new build takes each one again where it is); only what is not to be seen any more is hidden. Still to be seen:
-- on the library where its node is, with its grey look as its node has it, on a map of the world map's zone, its node
-- still in the map's list (a grey report: still waiting there, the zone still showing reports), not kept off by the
-- filters or /gcr mapdiag. (Whom a build makes the first kind of a spot of known spawn points is not looked at: a kind
-- coming first after a filter is the build's; the old pin stays until the build of its map is done.)
world.present = {}
-- the nodes and grey reports of a map as a set (once per rebuild and map)
function world.Present(map)
    local s = world.present[map]
    if not s then
        s = {}
        for _, n in ipairs(ns.db.nodes[map] or {}) do s[n] = true end
        local pending = ns.db.sync and ns.db.sync.pending and ns.db.sync.pending[map]
        for _, p in ipairs(pending or {}) do s[p] = true end
        world.present[map] = s
    end
    return s
end
-- (R4, Codex R4-M1) where it is and what it is - no filter: on the library where its node is, the same grey look, a map
-- of the world map's zone, its node still in the map's list (a grey report still waiting there), not off by mapdiag
function world.Placed(w)
    local n, map = w.node, w.mapID
    if not (n and w.isWorld and not w.isTarget and w.reg and w.regMap == map and w.regX == n.x and w.regY == n.y) then return false end
    local p = n.pendingReport
    if w.regGrey ~= (p and true or nil) then return false end
    if not (WorldPinsShown() and world.maps[map]) or (diagOn and DiagHides(n)) then return false end
    if p and not (p.x == n.x and p.y == n.y and PendingEligible(map)) then return false end
    return world.Present(map)[p or n] and true or false
end
function world.Valid(w) return world.Placed(w) and Kept(w.mapID, w.node) end
-- (R4, Codex R4-M1) what the filters of a kind of node (herb, ore, chest) are now, as one string: the profession filter,
-- the chest box, the grey nodes hidden with the skill of the kind, the zones the map follows. A rebuild looks at the
-- filters of a shown pin only when its kind's string is another than at the rebuild before: a switch of the chest box
-- leaves every herb and ore as it is - no check, no Hide.
function world.Keys(t)
    local k = {}
    for key, v in pairs(t or {}) do if v then k[#k + 1] = tostring(key) end end
    table.sort(k)
    return table.concat(k, ",")
end
function world.KindsNow()
    local db = ns.db
    local zones = db.mapFollowsZones and (world.Keys(db.disabledZones) .. "/" .. world.Keys(db.disabledContinents) .. "/" .. world.Keys(db.disabledKinds)) or "-"
    local s = {}
    for _, t in ipairs({ "herb", "ore", "chest" }) do
        local sk = skillNow[t]
        local grey = (HideGrey() and t ~= "chest") and (sk and (sk[1] .. "/" .. sk[2] .. "/" .. tostring(sk[3])) or tostring(sk)) or "-"
        s[t] = table.concat({ tostring(ns.HiddenByProfession({ type = t }) and true or false), tostring(t == "chest" and db.chestsHidden and true or false), grey, zones }, "|")
    end
    return s
end
-- a node changed by itself after a rebuild: the pin kept for it is not sure any more - out of sight until its spot takes
-- it again (moved, a node of ours where a grey report was, a report gone)
function world.Unsure(n)
    local w = n and world.byNode[n]
    if w and w.okgen then
        w.okgen = nil
        if w:IsShown() and not (w.spot and w.sgen == world.rgen) then
            w.selfHide = true
            w:Hide()
            w.selfHide = nil
        end
    end
end

local function AddPendingPin(mapID, p, noWorld)
    if not (p and p.x and p.y and p.type and p.type ~= "chest") then return end
    -- not where we know a node already (you picked it yourself meanwhile)
    if ns.FindNode(mapID, p.id, p.x, p.y, 10) then return end
    local proxy = proxies[p]
    if not proxy then
        -- (0.2.6 A1 R1: the one of before a rebuild, so its world map pin is taken again; anew from the report)
        proxy = world.oldProxies and world.oldProxies[p] or { source = "pending", pendingReport = p }
        proxy.id, proxy.type, proxy.x, proxy.y = p.id, p.type, p.x, p.y
        proxy.item = (p.item or 0) > 0 and p.item or nil
        proxy.name = ns.SyncDisplayName and ns.SyncDisplayName(p.id, p.item, p.type) or "?"
        proxies[p] = proxy
    end
    if not pinsByNode[proxy] then AddNodePins(mapID, proxy, noWorld) end
end

local function RemovePendingPin(p)
    local proxy = p and proxies[p]
    if proxy then
        RemoveNodePins(proxy)
        proxies[p] = nil
    end
end

-- A node of ours or from sync appeared: grey pins of the same node there go
local function RemovePendingNear(mapID, node)
    local list = ns.SyncPending and ns.SyncPending(mapID)
    if not list or not node or node.pendingReport then return end
    local old = world.oldProxies
    for _, p in ipairs(list) do
        if (proxies[p] or (old and old[p])) and p.id == node.id and ns.Distance(mapID, p.x, p.y, node.x, node.y) <= 10 then
            if proxies[p] then RemovePendingPin(p) end
            if old and old[p] then world.Unsure(old[p]) end -- (R3-M1: the pin kept over a rebuild for it)
        end
    end
end

---------------------------------------------------------------------------
-- The next node of a farm run: a bigger pin with a gold ring on the world map
-- and minimap (it sticks to the minimap edge while far away). Shown even when
-- node pins are switched off. Replaces the game's own waypoint marker.
---------------------------------------------------------------------------
local function Raise(pin)
    local parent = pin:GetParent()
    local level = parent and parent.GetFrameLevel and parent:GetFrameLevel()
    if level then pin:SetFrameLevel(level + 10) end
end

local function TargetPin()
    local pin = CreatePin()
    pin.isTarget = true
    Decorate(pin, RING_GOLD)
    -- the world map hands the pin to a new parent each time it opens
    pin:HookScript("OnShow", Raise)
    if pin.ring and pin.ring.CreateAnimationGroup then
        local pulse = pin.ring:CreateAnimationGroup()
        local fade = pulse and pulse:CreateAnimation("Alpha")
        if fade then
            fade:SetFromAlpha(1)
            fade:SetToAlpha(0.45)
            fade:SetDuration(0.8)
            pulse:SetLooping("BOUNCE")
            pin.pulse = pulse
        end
    end
    return pin
end

-- normal pins of a node: alpha again (0 while it is the target)
-- (0.2.6 A1: a kind sharing a spot - the spot's pins)
local function RefreshNodeAlpha(n)
    local spot = n and pinsByNode[n]
    if not spot then return end
    if spot.world then SetAlpha(spot.world) end
    if spot.mini then SetAlpha(spot.mini) end
end

-- (0.2.3 P4) the run target in the search range of Find Herbs / Find
-- Minerals (SearchRange.lua): a light-blue ring around its gold one - the
-- game's yellow dot should show now. Only that one pin; a new target starts
-- without it.
local SEARCH_TINT = { 0.35, 0.85, 1 }
local searchMarked = false
local function SearchMark(pin, on)
    if not pin then return end
    if on and not pin.searchMark then
        pin.searchMark = pin:CreateTexture(nil, "OVERLAY", nil, 3)
        pin.searchMark:SetTexture(RING_WHITE)
        pin.searchMark:SetPoint("CENTER")
    end
    if pin.searchMark then
        local w = pin:GetWidth() or 16
        pin.searchMark:SetSize(w * 1.45, w * 1.45)
        pin.searchMark:SetVertexColor(SEARCH_TINT[1], SEARCH_TINT[2], SEARCH_TINT[3], 1)
        if on then pin.searchMark:Show() else pin.searchMark:Hide() end
    end
end
local function SetTargetInRange(on)
    searchMarked = on and true or false
    SearchMark(target.world, searchMarked)
    SearchMark(target.mini, searchMarked)
end
ns.SetRouteTargetInRange = SetTargetInRange
ns.RouteTargetInRange = function() return searchMarked end

local function RemoveTargetPins()
    HBDPins:RemoveAllWorldMapIcons(TARGET_REF)
    HBDPins:RemoveAllMinimapIcons(TARGET_REF)
    SetTargetInRange(false)
    for _, pin in ipairs({ target.world, target.mini }) do
        if pin then
            pin:Hide()
            if pin.pulse then pin.pulse:Stop() end
        end
    end
end

-- The size of a gold ring on the minimap and whether it is bare (ring only:
-- no icon, the game's yellow tracking dot shows in its middle)
local function MiniTargetLook()
    local _, miniSize = Sizes()
    local ringOnly = MiniStyle() == "ring"
    return ringOnly and math.max(22, math.floor(miniSize * 2.2 + 0.5)) or math.max(16, math.floor(miniSize * 1.6 + 0.5)), ringOnly
end

local function PlaceTarget()
    RemoveTargetPins()
    local n, mapID = target.node, target.mapID
    if not (n and mapID and n.x and n.y) then return end
    local worldSize = Sizes()
    target.world = target.world or TargetPin()
    target.world.isWorld = true -- (the tooltip choice holds for it too)
    target.mini = target.mini or TargetPin()
    local miniTarget, ringOnly = MiniTargetLook()
    for _, pair in ipairs({ { target.world, math.floor(worldSize * 1.7 + 0.5), false }, { target.mini, miniTarget, ringOnly } }) do
        local pin, size, bare = pair[1], pair[2], pair[3]
        pin.node, pin.mapID, pin.others = n, mapID, nil
        pin:SetSize(size, size)
        Decorate(pin, bare and RING_GOLD_BOLD or RING_GOLD) -- the icon inset follows the size
        pin.icon:SetTexture(NodeIcon(n))
        pin.icon:SetDesaturated(false)
        PutAlpha(pin.icon, 1)
        pin.icon:SetShown(not bare)
        PutAlpha(pin, 1)
    end
    target.world:EnableMouse(WorldMouse())
    target.mini:EnableMouse(false) -- like all minimap pins (see AddNodePins)
    HBDPins:AddWorldMapIconMap(TARGET_REF, target.world, mapID, n.x, n.y, HBD_PINS_WORLDMAP_SHOW_PARENT or 1)
    HBDPins:AddMinimapIconMap(TARGET_REF, target.mini, mapID, n.x, n.y, false, true)
    for _, pin in ipairs({ target.world, target.mini }) do
        Raise(pin)
        if pin.pulse then pin.pulse:Play() end
    end
end

---------------------------------------------------------------------------
-- Questing mode (Quest.lua): the nodes near you that you can gather get a
-- gold ring as big as the run target's, on the minimap only. Quest.lua
-- picks them; here they are drawn. No pulse: several rings may be lit at
-- once. Always the thin gold ring (v0.1.21 T6; Sven, 10.11.2026: "der ist
-- mords dick"): in "Ring only" the run target alone has the broad one, and
-- the middle of a questing ring - the game's yellow dot - is wider.
---------------------------------------------------------------------------
local QUEST_REF = ADDON_NAME .. "Quest"
local questFree = {}
local questMap

local function QuestPin()
    local pin = table.remove(questFree)
    if pin then return pin end
    pin = CreatePin()
    pin.isTarget, pin.isQuest = true, true
    pin:HookScript("OnShow", Raise)
    return pin
end

local function LookQuest(pin, n)
    local size, bare = MiniTargetLook()
    pin.node, pin.mapID, pin.others = n, questMap, nil
    pin:SetSize(size, size)
    Decorate(pin, RING_GOLD)
    pin.icon:SetTexture(NodeIcon(n))
    pin.icon:SetDesaturated(false)
    PutAlpha(pin.icon, 1)
    pin.icon:SetShown(not bare)
    PutAlpha(pin, 1)
    pin:EnableMouse(false) -- like all minimap pins
end

local function DropQuest(n)
    local pin = questLit[n]
    if not pin then return end
    HBDPins:RemoveMinimapIcon(QUEST_REF, pin)
    pin:Hide()
    pin.node = nil
    questFree[#questFree + 1] = pin
    questLit[n] = nil
    RefreshNodeAlpha(n)
end

-- mapID and the set of nodes to light (node -> true); nil, nil: none
local function SetQuestRings(mapID, want)
    want = want or {}
    if mapID ~= questMap then
        for n in pairs(questLit) do DropQuest(n) end
        questMap = mapID
    end
    for n in pairs(questLit) do
        if not want[n] then DropQuest(n) end
    end
    if not (HBDPins and mapID) then return end
    for n in pairs(want) do
        if not questLit[n] and n.x and n.y then
            local pin = QuestPin()
            questLit[n] = pin
            LookQuest(pin, n)
            HBDPins:AddMinimapIconMap(QUEST_REF, pin, mapID, n.x, n.y, false, false)
            Raise(pin)
            RefreshNodeAlpha(n)
        end
    end
end
ns.SetQuestRings = SetQuestRings
ns.QuestRings = function() return questLit end

-- the style or pin size changed: every lit ring takes the new look
local function RestyleQuest()
    for n, pin in pairs(questLit) do
        HBDPins:RemoveMinimapIcon(QUEST_REF, pin)
        LookQuest(pin, n)
        HBDPins:AddMinimapIconMap(QUEST_REF, pin, questMap, n.x, n.y, false, false)
        Raise(pin)
    end
end

-- The minimap pin under the cursor (they let the mouse through, so the game
-- doesn't tell us): the run target first, else the one nearest the cursor
function ns.MinimapPinUnderCursor()
    local function over(pin)
        return pin and pin:IsShown() and pin.IsMouseOver and pin:IsMouseOver() and (pin:GetAlpha() or 1) > 0
    end
    if over(target.mini) then return target.mini end
    for _, pin in pairs(questLit) do -- its normal pin is hidden below it
        if over(pin) then return pin end
    end
    local cx, cy = GetCursorPosition()
    local best, bestD
    for pin in pairs(miniOn) do
        if over(pin) then
            local px, py = pin:GetCenter()
            local es = pin:GetEffectiveScale() or 1
            local d = (px and cx) and ((cx / es - px) ^ 2 + (cy / es - py) ^ 2) or 0
            if not bestD or d < bestD then best, bestD = pin, d end
        end
    end
    return best
end

local function SetRouteTarget(mapID, node)
    if target.node == node and target.mapID == mapID then return end
    local old = target.node
    target.node, target.mapID = node, mapID
    RefreshNodeAlpha(old)
    RefreshNodeAlpha(node)
    PlaceTarget()
end

local function ClearRouteTarget()
    if not target.node then return end
    local old = target.node
    target.node, target.mapID = nil, nil
    RefreshNodeAlpha(old)
    RemoveTargetPins()
end

-- (0.2.2 W2) the login's one rebuild is still to come: from the load of this file
-- on (what asks before the login is in it too) and again with each login. A rebuild
-- asked for meanwhile is dropped when its turn comes - whichever part of the addon
-- saw PLAYER_LOGIN first: the login's rebuild comes after, with everything in.
local loginHold = true

-- One map worked on until the frame's time is up: true when it is done. A job: { map, gen, phase, i, again, world }.
-- Its phases: 1 its nodes into spots (the ones that have none, in the zone's order), 2 its grey reports, 3 for a map of
-- the world map (job.world) a world map pin for every spot - the one it has where it is to be, its node's pin taken
-- again where that waits on the map, else a pin from the pool - and what the map has counted against the library
-- (Codex M1); for the zone you are in a minimap pin for every spot without one. Every unit's time goes into the plan.
-- (0.2.6-m1c, Codex R4-M2 of round 5) OverW and open (world.Stock) for the world map's maps in the opening's window: a
-- unit of the stock the map had then plans with OverW, every other unit - the later nodes and reports, the spots made
-- from them, all of it once the map's first pass is done - with Over (2 ms)
local function WorkMap(job, Over, OverW, open)
    local map = job.map
    if job.phase == 1 then
        local list = ns.db.nodes[map] or {}
        while job.i <= #list do
            local stock = open and not open.done and job.i <= open.n
            if ((stock and OverW) or Over)() then return false end
            local n = list[job.i]
            job.i = job.i + 1
            if not pinsByNode[n] then
                a1.Unit(AddNodePins, map, n, true)
                if open and not stock then
                    local s = pinsByNode[n]
                    if s and s.node == n then open.late[s] = true end
                end
            end
        end
        job.phase, job.i = 2, 1
    end
    if job.phase == 2 then
        local pending = ns.db.sync and ns.db.sync.pending and ns.db.sync.pending[map]
        -- (Codex R2-M1: the list read and its length, so that a change without a word is seen too)
        if job.i == 1 then job.plist, job.plen = pending, pending and #pending or 0 end
        if pending and PendingEligible(map) then
            while job.i <= #pending do
                local stock = open and not open.done and job.i <= open.p
                if ((stock and OverW) or Over)() then return false end
                local p = pending[job.i]
                job.i = job.i + 1
                a1.Unit(AddPendingPin, map, p, true)
                if open and not stock then
                    local pr = proxies[p]
                    local s = pr and pinsByNode[pr]
                    if s and s.node == pr then open.late[s] = true end
                end
            end
        end
        job.phase, job.i, job.n = 3, 1, 0
    end
    local h = held[map]
    local list = h and h.list or {}
    while job.i <= #list do
        local spot = list[job.i]
        local stock = open and not open.done and not open.late[spot]
        if ((stock and OverW) or Over)() then return false end
        job.i = job.i + 1
        if spot.dead then
            -- (gone meanwhile: nothing to do)
        elseif job.world then
            if WorldPinsShown() then
                -- (a pin of its own; one that is there already: where it is to be - Codex M4)
                if spot.world then a1.Unit(world.Place, spot.world) else a1.Unit(world.Attach, spot) end
                if spot.world and spot.world.reg then job.n = job.n + 1 end
            end
        elseif not (spot.mini and miniAll[spot.mini]) and map == playerMap and MiniPinsShown() then
            a1.Unit(MakeMini, spot) -- (spots the world map made before you came here have no minimap pin yet)
        end
    end
    -- (Codex R2-M1) the reports' list is still the one read, as long as when it was read: else once more (a report
    -- behind one that went may not have been read)
    local pending = ns.db.sync and ns.db.sync.pending and ns.db.sync.pending[map]
    if job.plist ~= pending or job.plen ~= (pending and #pending or 0) then job.again = true end
    -- (0.2.6 A1 R1, Codex M1) what the map really has before it counts as done: the pins of its spots on the library,
    -- against all of ours of this map there but the ones that wait to go. Not the same: the ones without a spot wait to
    -- go now, and the map is gone over once more.
    if job.world and not job.again and job.n ~= (world.regBy[map] or 0) - (world.orphBy[map] or 0) then
        world.Recount(map)
        job.again = true
    end
    return true
end

-- The work of this frame (0.2.6 A1 R1, Codex M3): the zone you are in - its spots and minimap pins, any time -, then,
-- the world map open, its dirty maps and the pins that wait to go; all of it within BUDGET_MS of the frame's A1 work
local function WorldWork()
    local open = WorldOpen()
    -- (0.2.6-karte2, Codex' check of karte1, M1) the frame of an opening, or of another map on the open one: the library
    -- refreshes the map in it - before our hook or after it, the client decides. A pin we register in that frame is one
    -- more for that refresh (after our hook, karte1's first portion of 42 pins and the refresh: 7.98 ms in the test). So
    -- the frame does no A1 work: the window's first portion comes in the next frame, the frame's 6 ms are the library's
    if open and world.openFrame == GetTime() then
        ShowDriver()
        return
    end
    if not (world.down[1] or world.zjob or (open and (next(world.dirty) or #world.orphans > 0))) then
        if driver then driver:Hide() end
        return
    end
    a1.unit = math.max(0.02, a1.unit * 0.5) -- (the largest unit of the last frames, fading)
    Timed("build", function()
        -- (R3, variant B) the world map's work with the opening's plan (6 ms in its window, else 2 ms); the zone you are in
        -- and its minimap pins always with the 2 ms
        local Over, OverW = a1.Over, a1.OverOpen
        -- (R2-M2) what a rebuild or a zone change let go first: the new is built on it
        if world.down[1] and not world.Down(Over, OverW) then return end
        local z = world.zjob
        if z then
            -- (a rebuild, another zone, the minimap pins off: started anew there, or none - a change of the world map's map
            -- stops only the world map's own work, never the zone you are in)
            if z.gen ~= world.rgen or z.map ~= playerMap or not MiniPinsShown() then
                world.zjob = nil
            elseif WorkMap(z, Over) then
                -- (a spot went while it was worked on: once more from the start)
                if z.again then z.phase, z.i, z.again = 1, 1, nil else world.zjob = nil end
            else
                return
            end
        end
        if not open then return end
        for _, map in ipairs(world.order) do
            if world.dirty[map] then
                local job = world.job
                if not (job and job.map == map and job.gen == world.gen) then
                    job = { map = map, gen = world.gen, phase = 1, i = 1, world = true }
                    world.job = job
                end
                local open = world.openWork[map]
                if not WorkMap(job, Over, OverW, open) then return end -- (R4-M2; m1c: bound to the stock of the opening)
                world.job = nil
                if open then open.done = true end -- (the first pass is done: what is left is the later work's)
                -- (a change came while it was worked on: it stays dirty, the next frame looks at it again)
                if not job.again then world.dirty[map], world.openWork[map] = nil, nil end
            end
        end
        -- (Codex M4) the maps done: the pins that wait on the map and were not taken again go off it
        if not next(world.dirty) and world.Sweep(world.openSweep and OverW or Over) then world.openSweep = false end
    end)
    if not open then
        if driver and not world.zjob and not world.down[1] then driver:Hide() end
        return
    end
    a1.workFrames = a1.workFrames + 1
    if not next(world.dirty) and #world.orphans == 0 then
        if a1.wantAt then
            a1.doneIn, a1.doneFrames = GetTime() - a1.wantAt, a1.workFrames
            a1.doneMs = Clock() - (a1.wantClock or Clock())
            a1.wantAt, a1.wantClock = nil, nil
        end
        a1.workFrames = 0
        if driver and not world.zjob and not world.down[1] then driver:Hide() end
    end
end

-- The zone you are in: its nodes into their spots with their minimap pins - in portions, the first one now (Codex M3:
-- a dense zone is not done in one frame); a map of the world map's zone is dirty, its world map pins come with its work
local function BuildSpotsNow(mapID)
    if not IsHeld(mapID) then return end
    MarkDirty(mapID)
    if mapID == playerMap and MiniPinsShown() then
        world.zjob = { map = mapID, gen = world.rgen, phase = 1, i = 1 }
        WorldWork()
        ShowDriver()
    end
end

-- What the world map is to have registered: the map it shows when it is a zone or below; none for a continent,
-- the world, the cosmic map, no map, or with the world map pins switched off
local function WantedRoot()
    if not WorldPinsShown() then return nil end
    local ok, m = pcall(WorldMapFrame.GetMapID, WorldMapFrame)
    if not ok or type(m) ~= "number" then return nil end
    local t = MapType(m)
    if type(t) ~= "number" or t <= MAPTYPE.continent then return nil end
    return m
end

-- Another map wanted: our node pins off the world map in one call, the pins back into the pool, the spots of maps
-- not held any more let go; the new map's maps are dirty
local function SetRoot(m)
    Timed("change", function()
        world.gen = world.gen + 1
        world.job = nil
        world.RemoveAll() -- (Codex M2: by the booking - what the library holds of ours, the diagnosis' too)
        -- (0.2.6 A1 R2, Codex R2-M2) the open continent is empty now; the frames of the maps before go into the pool in
        -- portions (they are off the map: nothing to see), the spots of maps not held any more out of the books with them;
        -- the pins that waited go with the sweep
        local old = world.maps
        world.root, world.maps, world.order, world.dirty = m, {}, {}, {}
        if m then
            for _, map in ipairs(Relevant(m)) do
                world.maps[map] = true
                world.order[#world.order + 1] = map
                world.dirty[map] = true
            end
            a1.wantAt, a1.wantClock, a1.workFrames = GetTime(), Clock(), 0
        end
        local gone, kept = {}, {}
        for map in pairs(old) do
            local h = held[map]
            if h then
                if not world.maps[map] and map ~= playerMap then
                    gone[map], held[map] = h, nil
                else
                    kept[map] = h
                end
            end
        end
        -- (R4, Codex R4-M2) within the window (a change of the map, an opening): its maps and what it lets go are its work
        local inWindow = GetTime() < a1.openUntil
        if inWindow then
            for map in pairs(world.dirty) do world.openWork[map] = world.openWork[map] or world.Stock(map) end
            world.openSweep = true
        end
        if next(gone) then world.down[#world.down + 1] = { held = gone, forget = true, open = inWindow } end
        if next(kept) then world.down[#world.down + 1] = { held = kept, open = inWindow } end
    end)
end

-- The one place that decides what the world map has: while it is open, the wanted map against the registered one,
-- then the work that is left (its first portion now). Closed: nothing - the marks wait (0.2.6 A1 R1, Codex M4: no
-- call to the library while it is closed - since 0.2.6-karte1 the closing has taken all of ours off in one call,
-- world.CloseOff; the pins of the old state are hidden before anything is drawn - WorldPinShown -, the rest goes).
local function Reconcile()
    if not (ns.db and HBDPins) or loginHold then return end
    if not WorldOpen() then return end
    local m = WantedRoot()
    if m ~= world.root then SetRoot(m) end
    if next(world.dirty) or #world.orphans > 0 then WorldWork() end
    ShowDriver()
end
ns.PinsReconcile = Reconcile -- (the tests)
-- (0.2.6 A1, F2 §6, F2.1 §3 and §5) /gcr perf on (Perf.lua): the world map pins as they are, and what the A1 work
-- took since the minute began - the most of it in one frame (all of it summed up: the portions, the single pins, the
-- one call that takes them all off), how many frames went over the 2 ms and by what work, the time until the last
-- build was complete. PinsPerf(true) starts the count anew.
-- (0.2.6 A1 R1, Codex M3) Besides, while it measures: HereBeDragons' refresh of the world map - the library goes over all
-- the pins it holds when the map opens or changes, outside our work - by a hook on it (where the library has one), the
-- frame time (the clock between two frames: all of the game's work, the drawing too), the time from the change until
-- the build was complete. PinsPerfStop ends the watching (Perf.lua, at the end of the minute).
-- (R3, cost per pin) what the pins a build makes cost, by part (/gcr perf on): take = a frame from the pool or new (new:
-- how many made), look = size, icon, ring and mask (same: how many kept their look), colour = colour and alpha, place =
-- the registration with the library - its own work and our show hook (shown) in it
function a1.NewCost() return { n = 0, new = 0, same = 0, take = 0, look = 0, colour = 0, place = 0, shown = 0 } end
function a1.Watch(on)
    a1.measuring = on
    world.cost = on and (world.cost or a1.NewCost()) or nil
    local prov = HBDPins and HBDPins.worldmapProvider
    if on then
        if prov and type(prov.RefreshAllData) == "function" and not a1.hookFn then
            local keep = prov.RefreshAllData
            a1.keepRefresh = keep
            a1.hookFn = function(self, ...)
                if not a1.measuring then return keep(self, ...) end
                -- (0.2.6-karte1) with ours on it, the refresh is the library's work for our pins: the frame's A1 work
                local ours = world.reg > 0 and a1.depth == 0
                local t0 = Clock()
                a1.inRefresh = ours
                local ok, err = pcall(keep, self, ...)
                a1.inRefresh = false
                local ms = Clock() - t0
                local rf = a1.rf
                rf.n, rf.total = rf.n + 1, rf.total + ms
                if ms > rf.max then rf.max = ms end
                if (...) then rf.open = ms end -- (fromOnShow: the refresh of an opening)
                if ours then a1.Library(ms) end
                if not ok then error(err, 0) end
            end
            prov.RefreshAllData = a1.hookFn
        end
        a1.lastFrame = nil
        if a1.watch then a1.watch:Show() end
    else
        if a1.hookFn and prov and prov.RefreshAllData == a1.hookFn then
            prov.RefreshAllData = a1.keepRefresh
            a1.hookFn, a1.keepRefresh = nil, nil
        end
        -- (another addon hooked it after us: ours stays in its chain and passes the call on while nothing is measured)
        if a1.watch then a1.watch:Hide() end
    end
end
ns.PinsPerfStop = function() a1.Watch(false) end
-- (Codex' deviation 5) the fields of the piece stay English keys; a language that has them explained (German) gets the
-- line before the result (Perf.lua: the result stays the last line, the one to copy)
ns.PinsPerfExplain = function()
    local key = "Gathercraft perf, the world map pins' fields (they stay English): ours = our node pins on the world map now; A1 work = what Gathercraft did for the world map pins, largest frame = the most of it in one frame, frames over = frames with more than 2 ms of it (by what work) - both without the opening's window; pins built = registrations; the last build complete after = from the change until all pins were there; the opening's window = the frames of the 0.5 s after the map opened or showed another map, when the work may take up to 6 ms of a frame; the pins made = what a pin of a build costs, by part: a frame (new ones made), its look (kept: the same look, nothing set), colour and alpha, the library's registration (with our show hook in it); HereBeDragons' refresh = the library's own pass over all its pins when the map opens or changes; frame time = the time between two frames, all of the game's work and the drawing."
    local explain = L[key]
    if explain ~= key then return explain end
end
ns.PinsPerf = function(reset)
    if reset then
        a1.peak, a1.over, a1.overWhere, a1.total, a1.frames, a1.builds, a1.removeAll = 0, 0, {}, 0, 0, 0, 0
        a1.doneIn, a1.doneFrames, a1.doneMs = nil, nil, nil
        a1.rf = { n = 0, max = 0, total = 0, open = nil }
        a1.ft = { n = 0, max = 0, over = 0, mapMax = 0, mapOver = 0, open = nil }
        a1.win = { frames = 0, peak = 0, over = 0, total = 0 }
        a1.lib = { n = 0, ms = 0 }
        world.cost = a1.NewCost()
        a1.Watch(true)
        return
    end
    local s = ns.PinsWorldState()
    local where = {}
    for _, k in ipairs({ "build", "open", "change", "node", "zone", "rebuild", "diag", "library", "close" }) do
        if a1.overWhere[k] then where[#where + 1] = k .. " " .. a1.overWhere[k] end
    end
    local done = a1.doneMs and ("%.1f ms (%d frames)"):format(a1.doneMs, a1.doneFrames or 0) or "-"
    local rf, ft = a1.rf, a1.ft
    local refresh = a1.hookFn and ("%d times, largest %.2f ms, %.1f ms in all, at the last opening %s"):format(rf.n, rf.max, rf.total,
        rf.open and ("%.2f ms"):format(rf.open) or "-") or "not measurable (the library has no hook for it)"
    local frames = ("largest %.1f ms, %d of %d frames over 33 ms; the world map open: largest %.1f ms, %d over 33 ms; the frame of the last opening %s")
        :format(ft.max, ft.over, ft.n, ft.mapMax, ft.mapOver, ft.open and ("%.1f ms"):format(ft.open) or "-")
    local w = a1.win
    local window = ("%d frames, largest %.2f ms (limit %.1f for %.1f s), %d over, %.1f ms"):format(w.frames, w.peak, a1.openMs, a1.openFor, w.over, w.total)
    local c = world.cost or a1.NewCost()
    local per = c.n > 0 and ("%.3f ms a pin"):format((c.take + c.look + c.colour + c.place) / c.n) or "-"
    local parts = ("%d pins, %s: frame %.1f ms (%d new), look %.1f ms (%d kept), colour %.1f ms, library %.1f ms (our show hook %.1f ms)")
        :format(c.n, per, c.take, c.new, c.look, c.same, c.colour, c.place, c.shown)
    -- (0.2.6-karte1) the library's work for our pins outside our own: its refresh with ours on it, their scripts it ran
    local lib = ("the library's work for our pins: %.1f ms in %d calls (its refresh with ours on it, their scripts outside our work)")
        :format(a1.lib.ms, a1.lib.n)
    -- (0.2.6-karte1) closed: none of ours on the library (the closing took them off)
    local closed = (not s.open and s.root) and (world.closedOff and " (map closed: none on the library)" or " (last shown map)") or ""
    return ("world map pins: ours %d (grey %d)%s, map %s with %d maps below, %d free frames, %d dirty maps, %d waiting to go, complete: %s, generation %d; A1 work: largest frame %.2f ms (limit %.1f), %d frames over (%s), %.1f ms in %d frames, %d pins built, %d times all taken off in one call, the last build complete after %s; the opening's window: %s; the pins made: %s; %s; HereBeDragons' refresh of the world map: %s; frame time: %s")
        :format(s.reg, s.grey, closed, tostring(s.root or "none"), s.below, s.free, s.dirty,
            s.waiting, s.complete and "yes" or "no", s.gen, a1.peak, BUDGET_MS, a1.over, #where > 0 and table.concat(where, ", ") or "none",
            a1.total, a1.frames, a1.builds, a1.removeAll, done, window, parts, lib, refresh, frames)
end
-- (the tests) the same as numbers
ns.PinsPerfStats = function()
    return { peak = a1.peak, over = a1.over, total = a1.total, frames = a1.frames, builds = a1.builds, removeAll = a1.removeAll,
        doneIn = a1.doneIn, doneFrames = a1.doneFrames, doneMs = a1.doneMs, overWhere = a1.overWhere, refresh = a1.rf,
        hooked = a1.hookFn ~= nil, frameTime = a1.ft, win = a1.win, cost = world.cost, library = a1.lib }
end

-- (0.2.6 A1, F2.1 §5) what the world map has now: for /gcr mapdiag status, /gcr perf and the tests
ns.PinsWorldState = function()
    local spots, mapsHeld = 0, 0
    for _, h in pairs(held) do
        mapsHeld = mapsHeld + 1
        spots = spots + #h.list
    end
    local dirty, waiting = 0, 0
    for _ in pairs(world.dirty) do dirty = dirty + 1 end
    for _, c in pairs(world.orphBy) do waiting = waiting + c end
    local open = WorldOpen()
    local complete = dirty == 0 and waiting == 0 and not world.down[1] and (not open or WantedRoot() == world.root)
    return { root = world.root, maps = #world.order, below = math.max(0, #world.order - 1), reg = world.reg,
        grey = world.proxies, free = #freeWorld, freeMini = #freeMini, dirty = dirty, complete = complete, gen = world.gen,
        opened = world.opened, open = open, held = mapsHeld, spots = spots, waiting = waiting, down = #world.down }
end
driver = CreateFrame("Frame")
driver:Hide()
driver:SetScript("OnUpdate", Wrap("Pins", function() WorldWork() end))
-- (Codex M3, /gcr perf on) the time between two frames, shown only while it measures
a1.watch = CreateFrame("Frame")
a1.watch:Hide()
a1.watch:SetScript("OnUpdate", function()
    local now = Clock()
    local last = a1.lastFrame
    a1.lastFrame = now
    if not last then return end
    local d, ft = now - last, a1.ft
    ft.n = ft.n + 1
    if d > ft.max then ft.max = d end
    if d > 33.3 then ft.over = ft.over + 1 end
    if WorldOpen() then
        if d > ft.mapMax then ft.mapMax = d end
        if d > 33.3 then ft.mapOver = ft.mapOver + 1 end
    end
    if ft.openPending then ft.open, ft.openPending = d, nil end
end)

-- Everything anew (the filters, the pin size, the switches, another continent...): our world map pins off in one
-- call, every pin back into its pool, every spot gone; the zone you are in at once (minimap), the world map's maps
-- in portions while it is open (0.2.6 A1)
local function Rebuild()
    if not ns.db or not HBDPins then return end
    -- (0.2.6 A1 R1, Codex M3) all of it is the frame's A1 work: the pins off their spots, the zone you are in (its
    -- first portion), the world map's first portion
    Timed("rebuild", function()
        rebuilding = true
        a1.openUntil = 0 -- (R3, variant B: the work of a rebuild keeps the 2 ms; the opening's own comes after it)
        world.openWork, world.openSweep = {}, false
        -- (0.2.6 A1 R1, Codex M4) the world map pins leave their spots and wait on the map, hidden: the map's next work
        -- takes each one again that is still wanted where it is - nothing for the library - and takes the rest off; while
        -- the map is closed nothing goes to the library. (Up to the first A1 build all of ours went off in one call here,
        -- the map open or not: 0.2.2 W1 - one by one HereBeDragons goes over every pin the map holds for each of them.)
        -- (R2, Codex R2-M2) not all of it in this frame: the old spots and the minimap pins are taken down in portions,
        -- before the new is built (world.Down). (R3, Codex R3-M1) The world map pins shown now: the ones still to be seen
        -- as they are stay (no Hide, the new build takes them again where they are), the rest is hidden at once, before
        -- the frame is drawn. (R4, Codex R4-M1) Where and what each one is - no filter, a few lookups - for all of them;
        -- the filters only for the kinds whose filters are not the ones of the rebuild before (world.KindsNow): those are
        -- the pins that may not be wanted any more. They are the frame's A1 work (Codex M3): when its time is up, the
        -- ones of these kinds not checked yet are hidden - the build shows them again where they are wanted. A pin of a
        -- kind whose filters did not change is never hidden unchecked.
        world.present = {}
        if WorldPinsShown() or MiniPinsShown() then CheckSkills() end -- (the grey nodes: the skill of now)
        local was = world.kindWas
        local now = world.KindsNow()
        world.kindWas = now
        -- (0.2.6-m1c, Codex R4-M1 of round 5) a kind the filters leave none of: its holder hidden now - one change, before
        -- the frame is drawn, every pin of the kind out of sight; a kind wanted again: its holder shown. The pins of a kind
        -- that is off are not checked and not hidden here: the rebuild's portions take them off (world.Down, 2 ms a frame)
        local off = world.KindsOff(now)
        world.kindOff = off
        for _, h in pairs(world.holders) do
            if off[h.gcKind] then
                if h:IsShown() then h:Hide() end
            elseif not h:IsShown() then
                h:Show()
            end
        end
        if WorldOpen() then
            local ng = world.rgen + 1
            local over = false
            for pin in pairs(worldShown) do
                if pin.node and not pin.isTarget and pin.lookHolder and off[pin.node.type] then
                    pin.okgen = nil -- (out of sight with its kind; off the map in the portions)
                elseif pin.node and not pin.isTarget then
                    local t = pin.node.type
                    local keep = world.Placed(pin)
                    if keep and not (was and now[t] and was[t] == now[t]) then
                        if not over and a1.Over() then over = true end
                        keep = not over and Kept(pin.mapID, pin.node)
                    end
                    if keep then
                        pin.okgen = ng
                    else
                        pin.okgen = nil
                        pin.selfHide = true
                        pin:Hide()
                        pin.selfHide = nil
                    end
                end
            end
        end
        if next(held) then world.down[#world.down + 1] = { held = held, dead = true } end
        held = {}
        world.DownMinis()
        -- (a login is a new session: nothing on the world map before its first opening - in the game nothing is registered
        -- at a login, here the tests' own logins; the maps of before are let go)
        if not world.opened then
            world.RemoveAll()
            for _, w in ipairs(world.orphans) do
                if w.orphan then world.Release(w, true) end
            end
            wipe(world.orphans)
            world.root, world.maps, world.order, world.dirty = nil, {}, {}, {}
        end
        wipe(pinsByNode)
        rebuilding = false
        MiniHere(playerMap)
        -- old reports (imported, expired) are let go here; a report still there keeps its pin node (Codex M4: its pin is
        -- taken again where it is)
        world.oldProxies, proxies = proxies, {}
        if target.node then PlaceTarget() end -- the pin size may have changed
        RestyleQuest()
        -- the world map's maps: every one of them anew (another generation: a build going on stops)
        world.gen, world.rgen = world.gen + 1, world.rgen + 1
        world.job = nil
        for map in pairs(world.maps) do world.dirty[map] = true end
        if next(world.dirty) then a1.wantAt, a1.wantClock, a1.workFrames = GetTime(), Clock(), 0 end
        if WorldPinsShown() or MiniPinsShown() then
            CheckSkills()
            if playerMap then BuildSpotsNow(playerMap) end
        end
        Reconcile()
    end)
end

-- (0.2.6 A1 R2, Codex R2-M3) a rebuild asked for is pending at once: the world map opened before its 0.3 s are over
-- does it then, before its first frame (the pins of the old filters hidden at once, the new ones in portions); the
-- timer finds it done
local rebuildPending = false
RequestRebuild = function()
    if loginHold or rebuildPending then return end
    rebuildPending = true
    C_Timer.After(REBUILD_DELAY, function()
        if not rebuildPending then return end -- (done when the world map was opened meanwhile)
        rebuildPending = false
        if loginHold then return end
        Rebuild()
    end)
end
-- (the opening of the world map) a rebuild asked for and not done yet: now
function world.RebuildDue()
    if rebuildPending and not loginHold then
        rebuildPending = false
        Rebuild()
    end
end

-- Database changed (see NotifyNodesChanged in Core.lua)
local function OnNodesChanged(kind, mapID, node)
    if not ns.db then return end
    if (kind == "add" or kind == "update") and mapID and node then
        -- "update": the position may have moved a bit. Only this node's pins
        -- are redrawn (never all of them: that would stutter while looting).
        -- (0.2.6 A1 R1, Codex M5) The kinds sharing a spot with it, where it was and where it is, are grouped anew as a
        -- build puts them - also when it moved away, became an own node with the harvest or is filtered now.
        -- (Codex M3: in the frame's A1 work, the filters and the grouping with it)
        Timed("node", function()
            world.Unsure(node) -- (R3-M1: a pin kept for it over a rebuild)
            group.Change(mapID, node)
            if node == target.node then PlaceTarget() end -- the gold ring moves with it
            RemovePendingNear(mapID, node)
            world.Settle() -- (0.2.6 A1 R1: the map open and done - a pin that lost its spot off it now)
        end)
    elseif kind == "zone" and mapID then
        -- (0.2.2 W3) the known spawn points of a zone came in (Starter.lua): in the zone you
        -- are in its nodes without a spot get one - in their order, the same a rebuild
        -- gives them - with their minimap pins; (0.2.6 A1) a map of the world map's zone gets
        -- its world map pins in portions. Other zones: nothing (no spots held there).
        -- (0.2.6 A1 R1, Codex M3) the zone you are in in portions too, the first one now
        Timed("zone", function()
            if mapID == playerMap then BuildSpotsNow(mapID) else MarkDirty(mapID) end
        end)
    else
        RequestRebuild()
    end
end

-- Into another zone of the same continent (Thunder Bluff <-> Mulgore): only
-- the minimap pins move over, the world map pins stay as they are. A full
-- rebuild would take all world map pins of every loaded zone off and on
-- again for nothing. Another continent (grey report pins depend on it) or
-- no world map pins (then the minimap pin holds a spot's kinds): rebuild.
-- (0.2.6 A1) The spots of the old zone go unless the world map holds them; the new zone gets its spots and its
-- minimap pins now, as before.
local function MovePlayerMap(old, new)
    if not old or ns.GetContinent(old) ~= ns.GetContinent(new) then
        RequestRebuild()
        return
    end
    Timed("zone", function() -- (0.2.6 A1 R1, Codex M3: in the frame's A1 work; the new zone in portions)
        -- (R2, Codex R2-M2) the minimap pins of the zone before are taken down in portions (the first ones now)
        local moved = { off = miniCount.zone, on = 0 }
        world.DownMinis()
        if held[old] and not world.maps[old] then
            world.down[#world.down + 1] = { held = { [old] = held[old] }, forget = true }
            held[old] = nil
        end
        if not MiniPinsShown() then
            WorldWork()
            ShowDriver()
            return
        end
        MiniHere(new)
        local before = miniCount.zone
        BuildSpotsNow(new)
        moved.on = miniCount.zone - before
        ns.Debug(("minimap pins: zone %s -> %s, %d off, %d on (world map pins kept)"):format(
            tostring(old), tostring(new), moved.off, moved.on))
    end)
end

-- Minimap pins near you (see MiniLook): every half second, did you move far
-- enough, or long enough ago?
local function MiniTick()
    if not (ns.db and playerMap) or miniCount.zone == 0 then return end
    local map, x, y = ns.GetPlayerPos()
    if not (map and x and y and map == playerMap and here.map == map) then return end
    if here.x then
        local dx, dy = (x - here.x) * here.w, (y - here.y) * here.h
        local moved = math.sqrt(dx * dx + dy * dy)
        if moved < MINI_MOVE and (moved == 0 or GetTime() - (here.t or 0) < MINI_EVERY) then return end
    end
    here.x, here.y, here.t = x, y, GetTime()
    MiniLook()
end

---------------------------------------------------------------------------
-- Init
---------------------------------------------------------------------------
if not (HBD and HBDPins) then
    -- Library missing: tell the user once at login and do nothing else
    local warn = CreateFrame("Frame")
    warn:RegisterEvent("PLAYER_LOGIN")
    warn:SetScript("OnEvent", function()
        ns.Print(L["|cffff5555HereBeDragons not found, map pins are disabled.|r"])
    end)
    return
end

table.insert(ns.nodeListeners, Wrap("Pins", OnNodesChanged))

-- Sync: one report arrived ("add") or left ("remove": confirmed, or the
-- oldest dropped). Only that report's pin changes, nothing is rebuilt.
-- (0.2.6 A1) in a map whose spots are held: the zone you are in, a map of the world map's zone
ns.OnPendingChanged = function(mapID, p, what)
    Timed("node", function() -- (0.2.6 A1 R1, Codex M3)
        world.Touched(mapID) -- (Codex R2-M1: a build reading the list goes over it once more, whatever became of the report)
        if what == "remove" then
            if world.oldProxies and world.oldProxies[p] then world.Unsure(world.oldProxies[p]) end -- (R3-M1)
            RemovePendingPin(p)
        elseif what == "add" and IsHeld(mapID) and PendingEligible(mapID) then
            AddPendingPin(mapID, p)
        end
        world.Settle()
    end)
end

-- (0.2.6 A1, F2 §3) Starter.lua: the import of a zone is done - also with no new point, a zone loaded already or
-- one without known spawn points. A map of the world map's zone is dirty: what it lacks is added.
ns.PinsZoneReady = function(mapID)
    if mapID then Timed("zone", MarkDirty, mapID) end
end

-- The world map: opened, closed, another map shown - all of it goes to Reconcile, none of it builds itself
if WorldMapFrame then
    WorldMapFrame:HookScript("OnShow", Wrap("Pins", function()
        world.opened = true
        if world.button == nil and world.MakeButton then world.MakeButton() end -- (0.2.6: the switch's button, once)
        if a1.measuring then a1.ft.openPending = true end -- (/gcr perf on: the frame of the opening)
        -- (0.2.6 A1 R1, Codex M3: the opening's work in the frame's A1 work; R2-M3: a rebuild asked for first)
        Timed("open", function()
            world.RebuildDue()
            world.Reopen() -- (0.2.6-karte1: the pins the closing took off come again - the window's work)
            a1.OpenWindow() -- (R3, variant B: after the rebuild asked for, which keeps its 2 ms)
            world.openFrame = GetTime() -- (0.2.6-karte2, Codex M1: its first portion in the next frame - WorldWork)
            Reconcile()
        end)
    end))
    WorldMapFrame:HookScript("OnHide", Wrap("Pins", function()
        -- (0.2.6-karte1) all of ours off the library in one call: the next opening finds none of them to show at once
        Timed("close", world.CloseOff)
        -- (no world map work while it is closed: what is left waits for the next opening; the zone you are in goes on)
        if driver and not world.zjob and not world.down[1] then driver:Hide() end
    end))
    if WorldMapFrame.OnMapChanged and hooksecurefunc then
        hooksecurefunc(WorldMapFrame, "OnMapChanged", Wrap("Pins", function()
            -- (R3, variant B: another map on the open one; R4-M2: only when it is another one - the work of the map shown
            -- keeps its plan)
            if WorldOpen() and WantedRoot() ~= world.root then
                a1.OpenWindow()
                world.openFrame = GetTime() -- (0.2.6-karte2, Codex M1: the library refreshes in this frame too)
            end
            Timed("change", Reconcile)
        end))
    end
end

-- (0.2.6, a player's wish of 30.11.2026) the nodes on the world map on / off: the key (Bindings.xml), the button on the
-- world map, /gcr worldpins and the option "Show nodes on the world map" - one switch. The map open: by the one place
-- that decides what the world map has (Reconcile) - off: all of ours off it at once, in one call; on: built in portions
-- in the frame's 2 ms. Closed: nothing for the library (the next opening decides). The minimap stays as it is.
-- on: true / false, nil = the other way round; gives what it is now
ns.SetWorldPins = function(on)
    if on == nil then on = not WorldPinsShown() end
    on = on and true or false
    if on ~= WorldPinsShown() then
        ns.db.worldPinsHidden = (not on) or nil
        Timed("change", Reconcile)
    end
    if ns.OptionsRefresh then ns.OptionsRefresh() end
    world.ButtonLook()
    return on
end
-- the button on the world map (top right on the map): click - the switch, right-click - the options on the map's page;
-- made the first time the game's world map is shown (a map addon that shows its own map instead never shows it: no
-- button, nothing else). wm: the frame to put it on (the tests); false when it cannot be made there
world.buttonIcon = "Interface\\AddOns\\" .. ADDON_NAME .. "\\Media\\IconRound"
function world.ButtonLook()
    local b = world.button
    if not b then return end
    local shown = WorldPinsShown()
    b.icon:SetDesaturated(not shown)
    b:SetAlpha(shown and 1 or 0.6)
    if GameTooltip:GetOwner() == b and b.ShowTip then b:ShowTip() end
end
-- (0.2.6-m1c, Codex' M1) the game's own world map, not the global's name alone: the frame calls itself WorldMapFrame (a
-- map addon putting a working frame of its own into the global gives it its own name), it is a map canvas (a map ID,
-- data providers), and - where the map library says which - it is the map HereBeDragons put its pins on. Anything else
-- (OtherAddonMap, the window of a map addon, a frame that only calls itself so): no button.
function world.IsGameMap(f)
    if type(f) ~= "table" or type(f.GetFrameLevel) ~= "function" or type(f.GetName) ~= "function" then return false end
    local okName, name = pcall(f.GetName, f)
    if not okName or name ~= "WorldMapFrame" then return false end
    if type(f.GetMapID) ~= "function" or type(f.AddDataProvider) ~= "function" then return false end
    local prov = HBDPins and HBDPins.worldmapProvider
    if type(prov) == "table" and type(prov.GetMap) == "function" then
        local okMap, m = pcall(prov.GetMap, prov)
        if okMap and m ~= nil and m ~= f then return false end
    end
    return true
end
function world.MakeButton(wm)
    if wm == nil and world.button ~= nil then return world.button end
    local on = wm or WorldMapFrame
    local made = false
    local ok = pcall(function()
        if type(on) ~= "table" or type(on.GetFrameLevel) ~= "function" then return end
        if not world.IsGameMap(on) then return end
        local b = CreateFrame("Button", wm and nil or "GathercraftWorldPinsButton", on)
        local anchor = (type(on.ScrollContainer) == "table" and on.ScrollContainer) or on
        b:SetSize(22, 22)
        b:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", -6, -6)
        b:SetFrameLevel((on:GetFrameLevel() or 1) + 510)
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetAllPoints()
        b.icon:SetTexture(world.buttonIcon)
        b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        b:SetScript("OnClick", function(_, button)
            if button == "RightButton" then
                if ns.OpenOptionsAt then ns.OpenOptionsAt("map") end
            else
                ns.SetWorldPins()
            end
        end)
        function b:ShowTip()
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:AddLine("Gathercraft", 1, 0.82, 0)
            GameTooltip:AddLine(WorldPinsShown() and L["Nodes on the world map: shown"] or L["Nodes on the world map: hidden"], 1, 1, 1)
            GameTooltip:AddLine(L["Click: show / hide. Right-click: options."], 0.8, 0.8, 0.8, true)
            local key = GetBindingKey and GetBindingKey("GATHERCRAFT_WORLDPINS")
            GameTooltip:AddLine(L["Key: %s"]:format(key or L["no key set (Key Bindings > AddOns > Gathercraft)"]), 0.8, 0.8, 0.8, true)
            GameTooltip:Show()
        end
        b:SetScript("OnEnter", function(self) self:ShowTip() end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        made = b
    end)
    if wm == nil then
        world.button = (ok and made) or false
        world.ButtonLook()
        return world.button
    end
    return (ok and made) or false
end
ns.PinsWorldButton = function(wm) return world.MakeButton(wm) end -- (the tests)

-- /gcr pins: all node pins (world map and minimap) off, or both on again
ns.TogglePins = function()
    local hide = WorldPinsShown() or MiniPinsShown()
    ns.db.worldPinsHidden, ns.db.miniPinsHidden = hide or nil, hide or nil
    ns.Print(L["Map pins "] .. (hide and L["|cffff0000hidden|r"] or L["|cff00ff00shown|r"]))
    Rebuild()
end

-- older versions had one switch for map and minimap
ns.MigratePinSwitches = function()
    if ns.db.pinsHidden ~= nil then
        local hidden = ns.db.pinsHidden and true or nil
        ns.db.worldPinsHidden, ns.db.miniPinsHidden = hidden, hidden
        ns.db.pinsHidden = nil
    end
end

ns.SetRouteTarget = SetRouteTarget
ns.ClearRouteTarget = ClearRouteTarget
ns.RouteTargetPins = function() return target.world, target.mini end

-- The world map tooltip choice (see WorldMouse): Shift pressed or let go
-- while it is "shift" - the shown world map pins take the mouse or let it
-- through; the tooltip of a pin that let it go goes too
local modWatch = CreateFrame("Frame")
modWatch:SetScript("OnEvent", function(_, _, key)
    if key ~= "LSHIFT" and key ~= "RSHIFT" then return end
    local on = WorldMouse()
    for pin in pairs(worldShown) do pin:EnableMouse(on) end
    if diag.nomouse then DiagMouseShown() end
    local owner = not on and GameTooltip:GetOwner()
    if owner and worldShown[owner] then GameTooltip:Hide() end
end)
-- the choice changed (Options) or the saved data is there (login): every
-- world map pin as the choice says; the event only while it is "shift"
local function ApplyWorldTip()
    if WorldTipShift() then
        modWatch:RegisterEvent("MODIFIER_STATE_CHANGED")
    else
        modWatch:UnregisterEvent("MODIFIER_STATE_CHANGED")
    end
    local on = WorldMouse()
    EachSpot(function(spot)
        if spot.world then spot.world:EnableMouse(on) end
    end)
    if target.world then target.world:EnableMouse(on) end
    if diag.nomouse then DiagMouseShown() end
end
ns.WorldPinTipChanged = ApplyWorldTip

-- Where the minimap pins are (world yards) and how big (pixels): the route
-- line leaves a little gap around each one (Route.lua)
--   (0.2.3 lauf-last B1) The head of the line asks 10 times a second while
--   you ride: fill(wx, wy, px) is called for each spot, no table is made.
--   A pin's world position is kept with the place it was worked out from
--   (map, x, y) and worked out again when that is not the same any more.
local spotWorld = setmetatable({}, { __mode = "k" }) -- pin -> { mapID, x, y, wx, wy }
local function SpotWorld(pin, mapID, x, y)
    local c = spotWorld[pin]
    if c and c.mapID == mapID and c.x == x and c.y == y then return c.wx, c.wy end
    local wx, wy = HBD:GetWorldCoordinatesFromZone(x, y, mapID)
    if wx then
        if not c then
            c = {}
            spotWorld[pin] = c
        end
        c.mapID, c.x, c.y, c.wx, c.wy = mapID, x, y, wx, wy
    end
    return wx, wy
end
ns.EachMinimapPinSpot = function(fill)
    if not (HBD and HBD.GetWorldCoordinatesFromZone) then return end
    for pin in pairs(miniOn) do
        local n = pin.node
        if n and pin.mapID then
            local wx, wy = SpotWorld(pin, pin.mapID, n.x, n.y)
            if wx then fill(wx, wy, pin:GetWidth() or 12) end
        end
    end
    local pin = target.mini
    if pin and target.node and target.mapID then
        local wx, wy = SpotWorld(pin, target.mapID, target.node.x, target.node.y)
        if wx then fill(wx, wy, pin:GetWidth() or 12) end
    end
end
-- the same as a list: { { wx, wy, px }, ... }
ns.MinimapPinSpots = function()
    local spots = {}
    ns.EachMinimapPinSpot(function(wx, wy, px) spots[#spots + 1] = { wx = wx, wy = wy, px = px } end)
    return spots
end

local loader = CreateFrame("Frame")
loader:RegisterEvent("PLAYER_LOGIN")
loader:RegisterEvent("ZONE_CHANGED_NEW_AREA")
loader:RegisterEvent("PLAYER_ENTERING_WORLD")
loader:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        ns.MigratePinSwitches()
        if ns.MigrateLineSwitch then ns.MigrateLineSwitch() end
        -- (0.2.6 A1) a login is a new session: no node pin on the world map until it is opened. What was registered
        -- goes with the login's one rebuild below (one call); until then nothing is built for the world map.
        world.opened = false
        if driver then driver:Hide() end
        playerMap = ns.GetPlayerPos()
        ApplyWorldTip() -- (the tooltip choice: the Shift event only when chosen)
        -- (0.2.2 W2) one rebuild after the login, once the zones of before are
        -- loaded (Starter.lua; at most LOGIN_WAIT s later): what asks for one
        -- until then is in it. A second, the minimap first, as before.
        loginHold = true
        local waited = 0
        local function LoginBuild()
            if ns.SpawnZonesLoading and ns.SpawnZonesLoading() and waited < LOGIN_WAIT then
                waited = waited + 0.25
                C_Timer.After(0.25, LoginBuild)
                return
            end
            loginHold = false
            Rebuild()
        end
        C_Timer.After(1, LoginBuild)
        C_Timer.NewTicker(3, UpdateAlpha) -- cooldowns run out
        C_Timer.NewTicker(MINI_TICK, MiniTick) -- minimap pins: only the ones near you
        return
    end
    -- New zone: move the minimap pins over
    C_Timer.After(0.5, function()
        local mapID = ns.GetPlayerPos()
        if mapID and mapID ~= playerMap then
            local old = playerMap
            playerMap = mapID
            MovePlayerMap(old, mapID)
        end
    end)
end)

-- /gcr pintest : why nodes of this zone have (no) pins
ns.PinTest = function()
    local mapID = ns.GetPlayerPos and ns.GetPlayerPos()
    ns.Print(("Pin check for %s (%s), world map pins: %s, minimap pins: %s (%s)"):format(tostring(mapID and ns.GetZoneName(mapID)),
        tostring(mapID), tostring(WorldPinsShown()), tostring(MiniPinsShown()), tostring(MiniStyle())))
    local stats = {}
    local sample = {}
    for _, n in ipairs((mapID and ns.db.nodes[mapID]) or {}) do
        local t = n.type or "?"
        local s = stats[t] or { total = 0, enabled = 0, pinned = 0, shared = 0 }
        stats[t] = s
        s.total = s.total + 1
        if ns.IsNodeEnabled(n, mapID) then s.enabled = s.enabled + 1 end
        local p = pinsByNode[n]
        if p and p.node == n and (p.world or p.mini) then s.pinned = s.pinned + 1 end
        if p and p.node ~= n then s.shared = s.shared + 1 end
        if not sample[t] then sample[t] = n end
    end
    for t, s in pairs(stats) do
        print(("  %s: %d nodes, %d enabled, %d with pin, %d shared"):format(t, s.total, s.enabled, s.pinned, s.shared))
        local n = sample[t]
        local p = pinsByNode[n]
        local w = p and (p.world or p.mini)
        print(("    e.g. %s id=%s key=%s item=%s icon=%s shown=%s"):format(tostring(n.name), tostring(n.id), tostring(ns.KindKey(n)),
            tostring(n.item), tostring(NodeIcon(n)), tostring(w and w:IsShown())))
    end
    local nKinds, nCont = 0, 0
    for _ in pairs(ns.db.disabledKinds or {}) do nKinds = nKinds + 1 end
    for _ in pairs(ns.db.disabledContinentKinds or {}) do nCont = nCont + 1 end
    print(("  unticked materials: %d in zones, %d on continents"):format(nKinds, nCont))
end

---------------------------------------------------------------------------
-- /gcr mapdiag (0.2.3 mapdiag; Sven, 23.11.2026: dense zones cost many
-- frames on the world map - The Barrens, about 1,800 pins shown, about 30
-- FPS less - and which part of a pin costs is not measured). Switches for a
-- measurement in the game, for the world map and our node pins only:
--   nomask     the icons without their round mask (square inside the ring)
--   noring     without the ring
--   nomouse    no mouse on the pins (no tooltip)
--   noquestie, nosync, noown   the pins of one source off the map (sync: the
--              grey reports of other players too; starter spots: no switch)
-- They go together; status says what the map shows now. For this session
-- only: nothing is saved, off or a /reload gives back what was there; a
-- zone, a zoom, a rebuild or the map opened again keep them. The minimap,
-- the run target's pins, the settings, sync and the data are not touched.
-- The calls are the ones the addon makes anyway (a rebuild, a Shift press
-- with "With Shift"): in combat it works the same.
---------------------------------------------------------------------------
local DIAG_SWITCHES = { "nomask", "noring", "nomouse", "noquestie", "nosync", "noown" }
local DIAG_KNOWN = {}
for _, k in ipairs(DIAG_SWITCHES) do DIAG_KNOWN[k] = true end

local function DiagState()
    local on = {}
    for _, k in ipairs(DIAG_SWITCHES) do if diag[k] then on[#on + 1] = k end end
    return #on > 0 and table.concat(on, " ") or "none"
end

-- the world map pins of nodes: on HereBeDragons, or off it while their
-- source is switched off. (0.2.6 A1 R1, Codex M2 and M4) Through the one booking, as a rebuild does it: every pin
-- leaves its spot and waits, hidden; the map's work takes it again - left where it is, or off the map while its source
-- is off. The map closed: nothing for the library until it is opened.
local function DiagPlace()
    Timed("diag", function() -- (Codex M3: in the frame's A1 work; the pins in portions)
        EachSpot(function(spot)
            if spot.world then world.Orphan(spot.world) end
        end)
        for map in pairs(world.maps) do MarkDirty(map) end
        Reconcile()
    end)
end

local function DiagSet(word)
    if diag[word] then return end
    diag[word] = true
    diagOn = true
    if word == "nomask" or word == "noring" then
        EachSpot(function(spot)
            if spot.world then DiagLook(spot.world) end
        end)
    elseif word == "nomouse" then
        DiagMouseShown()
        local owner = GameTooltip:GetOwner()
        if owner and diagMouse[owner] then GameTooltip:Hide() end
    else
        DiagPlace()
    end
end

-- everything as set: the rings and masks back (the pins kept for reuse too),
-- the mouse as the tooltip choice says, the pins of every source on the map
local function DiagOff()
    local sources = diag.noquestie or diag.nosync or diag.noown
    wipe(diag)
    diagOn = false
    local function Back(w)
        if w.diagRing then
            w.diagRing = nil
            if w.lookHolder then w.ring:SetShown(w:IsVisible() and true or false) else w.ring:Show() end
        end
        if w.diagMask then
            w.icon:AddMaskTexture(w.mask)
            w.masked = true
            w.diagMask = nil
        end
    end
    EachSpot(function(spot)
        if spot.world then Back(spot.world) end
    end)
    for _, w in ipairs(freeWorld) do Back(w) end
    for pin in pairs(diagMouse) do pin:EnableMouse(WorldMouse()) end
    wipe(diagMouse)
    if sources then DiagPlace() end
end

-- what the world map shows now: our node pins by source and their parts
local function DiagStatus()
    -- (0.2.6 A1, F2 §6) the map registered, its maps below, the generation, the pool - open or closed
    local s = ns.PinsWorldState()
    ns.Print(("mapdiag A1: registered map %s (%s), %d maps below%s, ours %d (grey %d), generation %d, free frames %d, dirty maps %d, waiting to go %d, complete: %s"):format(
        tostring(s.root or "none"), tostring(s.root and ns.GetZoneName and ns.GetZoneName(s.root) or "-"), s.below,
        (not s.open and s.root) and (world.closedOff and " (map closed: none on the library)" or " (last shown map)") or "", s.reg, s.grey, s.gen,
        s.free, s.dirty, s.waiting, s.complete and "yes" or "no"))
    -- (0.2.6 A1 R1, Codex' deviation 5) the fields stay English keys for a copied line; a language that has the line
    -- explained (German) says what they are below it
    local key = "mapdiag A1, the fields (they stay English): registered map = the map whose node pins are on the world map; maps below = its micro maps and floors; ours = our node pins on the map, grey = of them grey reports; generation = counts every change of the map and every rebuild; free frames = pins kept for reuse; dirty maps = maps with work left; waiting to go = pins without a spot, hidden, still on the map; complete = nothing left to do."
    local explain = L[key]
    if explain ~= key then ns.Print(explain) end
    local map = WorldMapFrame and WorldMapFrame:IsShown() and WorldMapFrame:GetMapID()
    if not map then
        ns.Print("mapdiag: the world map is closed - open it on the zone, then /gcr mapdiag status again. Switches: " .. DiagState())
        return
    end
    local by = { own = 0, sync = 0, questie = 0, starter = 0 }
    local shown, textures, masks, mouse = 0, 0, 0, 0
    for pin in pairs(worldShown) do
        local n = pin.node
        if n and not pin.isTarget then
            shown = shown + 1
            local s = DiagSource(n)
            by[s] = (by[s] or 0) + 1
            if pin.icon:IsShown() then textures = textures + 1 end
            if pin.ring and pin.ring:IsShown() then textures = textures + 1 end
            if pin.masked then masks = masks + 1 end
            if pin:IsMouseEnabled() then mouse = mouse + 1 end
        end
    end
    local hidden = 0
    EachSpot(function(spot)
        local w = spot.world
        if w and w.diagOff and w.mapID == map then hidden = hidden + 1 end
    end)
    local pool = HBDPins.worldmapPinsPool
    local okPool, inUse = false, nil
    if pool and pool.GetNumActive then okPool, inUse = pcall(pool.GetNumActive, pool) end
    ns.Print(("mapdiag, %s (%s): %d pins shown (own %d, sync %d, Questie %d, starter %d), run target %d | frames %d, textures %d, masks %d, with mouse %d | hidden by mapdiag here %d | HereBeDragons map pins in use (all addons) %s | switches: %s"):format(
        tostring(ns.GetZoneName and ns.GetZoneName(map) or map), tostring(map), shown, by.own, by.sync, by.questie, by.starter,
        (target.world and worldShown[target.world]) and 1 or 0, shown, textures, masks, mouse, hidden,
        (okPool and type(inUse) == "number") and tostring(inUse) or "not readable", DiagState()))
end

local function DiagHelp()
    ns.Print("mapdiag - switches for a measurement, world map and our node pins only, this session only (nothing is saved; off or /reload undoes them):")
    print("  /gcr mapdiag status     - the pins of the zone the world map shows: by source, frames, textures, masks, mouse; the switches on")
    print("  /gcr mapdiag nomask     - icons without their round mask (square)")
    print("  /gcr mapdiag noring     - no ring around the icons")
    print("  /gcr mapdiag nomouse    - the pins take no mouse (no tooltip)")
    print("  /gcr mapdiag noquestie  - the known spawn points (Questie) off the map")
    print("  /gcr mapdiag nosync     - the nodes of other players off the map (shared nodes, grey reports)")
    print("  /gcr mapdiag noown      - your own nodes off the map")
    print("  /gcr mapdiag off        - everything as set again")
    print("  /gcr mapdiag terrain    - the terrain data of the route: your zone's mask, the zone unpacked, its bytes and load time")
    print("  /gcr mapdiag line       - a test line over three points of the map: CreateLine or a turned texture, its time, below or over the pins; add tex, top or many; layer (the route line's level above the highlight, b: way B), cut, fresh; line status (also the route line's level, pins, groups and times), line off; line overlay off|on (the route line on the world map as the dots of 0.2.7, or as a line)")
    print("  They go together, also in one command: /gcr mapdiag nomask noring. Minimap, run target, settings, sync and data stay as they are.")
end

ns.MapDiagCommand = function(rest)
    local words = {}
    for w in (rest or ""):lower():gmatch("%S+") do words[#words + 1] = w end
    if #words == 1 and words[1] == "status" then return DiagStatus() end
    -- (0.2.7) the overlay line's probe, below
    if words[1] == "line" then return ns.MapLineProbe(words) end
    -- (0.2.6 T1) the terrain of the route: data, your zone's mask, what is unpacked (Terrain.lua); changes nothing
    if #words == 1 and words[1] == "terrain" then
        if ns.TerrainDiag then ns.TerrainDiag() end
        return
    end
    if #words == 1 and words[1] == "off" then
        DiagOff()
        if ns.MapLineProbe then ns.MapLineProbe({ "line", "off" }, true) end
        ns.Print("mapdiag off: the world map pins are as set.")
        return
    end
    local known = #words > 0
    for _, w in ipairs(words) do known = known and DIAG_KNOWN[w] or false end
    if not known then return DiagHelp() end
    for _, w in ipairs(words) do DiagSet(w) end
    ns.Print("mapdiag on: " .. DiagState() .. " - /gcr mapdiag status counts, /gcr mapdiag off undoes it.")
end

-- /gcr mapdiag line (0.2.7, Sven's order 2 of 02.12.2026; the m4c report's sketch 3): the world map line is to become
-- an overlay of its own - pieces of line on a frame in the map's canvas, not a HereBeDragons pin for every dot. Before
-- it is built, this probe says in the game whether it can be: a test line over three points of the map the world map
-- shows, with CreateLine where the client has it, else (and with "tex" always) a texture turned along the piece. It
-- says what the drawing cost, the frame level of its frame against the map's pins ("top": over them), what a change
-- of the map does (the frame still in the canvas; drawn anew for the map then shown) and counts the zooms (the width
-- set anew, the places stay); "many": 575 pieces, as many as the real line has, placed twice. For a look and a
-- measurement only: nothing is saved, the route line and the pins are not touched; off, /gcr mapdiag off or a /reload
-- take it away. Its texts stay English, as mapdiag's do. (A function of its own: Pins.lua's main chunk is at Lua's
-- 200 locals.)
-- linie2 (0.2.7, Codex' check of the overlay concept of 03.12.2026, M1/M2 and answer 5): the explored areas of the map
-- are a pin of their own (MapExplorationPinTemplate) on its type's level, over 2000, and covered linie1's frame at the
-- canvas' level + 1 everywhere. "layer" puts the frame on a level of its own right above the explored areas' type:
-- way A inserts PIN_FRAME_LEVEL_GATHERCRAFT_LINE above PIN_FRAME_LEVEL_MAP_EXPLORATION in the map's manager of pin
-- levels (once per manager; "registered before", the type missing and the method missing are told apart); way B ("b":
-- forced) takes the level above the explored areas only if no type and no pin holds it; else back to the dots - nothing
-- drawn. The pins of every kind on the map are counted (levels, strata, mouse, how many below or level with the line),
-- "cut" (with "layer" always) draws three pieces through the clickable pin nearest the middle, "fresh" new pieces of
-- line in place of the ones made before.
ns.MapLineProbe = (function()
    local LP = { lines = {}, texs = {}, cuts = { line = {}, texture = {} }, on = false, zooms = 0, zoomMax = 0 }
    local PX = 4 -- the line's width on the screen
    local CUT = 24 -- half the length of a cutting piece on the screen
    local POINTS = { { 0.25, 0.25 }, { 0.5, 0.6 }, { 0.75, 0.35 } }
    local MANY = 575
    local TYPE, EXPL = "PIN_FRAME_LEVEL_GATHERCRAFT_LINE", "PIN_FRAME_LEVEL_MAP_EXPLORATION"
    local EXPL_PIN, HBD_PIN = "MapExplorationPinTemplate", "HereBeDragonsPinsTemplate"
    local function Canvas()
        local f = WorldMapFrame
        if not f then return nil end
        local ok, c = pcall(function() return f.GetCanvas and f:GetCanvas() end)
        return (ok and c) or f
    end
    local function Zoom()
        local f = WorldMapFrame
        local ok, s = pcall(function() return f.GetCanvasScale and f:GetCanvasScale() end)
        return (ok and type(s) == "number" and s > 0) and s or 1
    end
    local function MapID()
        local ok, m = pcall(function() return WorldMapFrame:GetMapID() end)
        return ok and m or nil
    end
    -- the frame levels of the map's HereBeDragons pins (ours and other addons'): lowest, highest, how many
    local function PinLevels()
        local lo, hi, n = nil, nil, 0
        pcall(function()
            for pin in WorldMapFrame:EnumeratePinsByTemplate("HereBeDragonsPinsTemplate") do
                local l = pin:GetFrameLevel()
                n = n + 1
                if not lo or l < lo then lo = l end
                if not hi or l > hi then hi = l end
            end
        end)
        return lo, hi, n
    end
    -- every pin the map has made and keeps active, of every kind: fn(template, pin) (an error in one pin skips it)
    local function EachPin(fn)
        local pools = WorldMapFrame and WorldMapFrame.pinPools
        if type(pools) ~= "table" then return false end
        for template, pool in pairs(pools) do
            pcall(function()
                for pin in pool:EnumerateActive() do pcall(fn, template, pin) end
            end)
        end
        return true
    end
    -- the type of the manager that holds a level (its definitions and the topmost one), nil: none
    local function HeldBy(man, defs, level)
        for t, d in pairs(defs) do
            if type(d) == "table" and type(d.startLevel) == "number" and level >= d.startLevel and level < d.startLevel + (d.range or 1) then return t end
        end
        local top = man.topMostDefinition
        if type(top) == "table" and type(top.startLevel) == "number" and level >= top.startLevel and level < top.startLevel + (top.range or 1) then
            return "the topmost definition"
        end
        return nil
    end
    -- the level of our own (way A, else B), or nil and why not; says how in LP.layerSay
    local function LayerLevel()
        local f, man = WorldMapFrame, nil
        if f and type(f.GetPinFrameLevelsManager) == "function" then
            local ok, m = pcall(f.GetPinFrameLevelsManager, f)
            if ok and type(m) == "table" then man = m end
        end
        -- (0.2.8) way A is the overlay line's level: ns.MapLineLevel (RouteOverlay.lua, V1.1) - its type right above the
        -- highlight's, once per manager; the case in its words
        local say
        if not LP.forceB then
            local l, case
            if ns.MapLineLevel then l, case = ns.MapLineLevel(f) else case = "nooverlay" end
            local cases = ns.RouteOverlay and ns.RouteOverlay.CASES or {}
            say = cases[case] or tostring(case)
            if l then
                return l, ("way A: %s %s - level %d (pins of the types moved up take their new levels when the map places them again: change the map and back)"):format(TYPE, say, l)
            end
            if not man then return nil, say .. " - no manager of pin levels" end
        end
        if not man then return nil, "no manager of pin levels (WorldMapFrame:GetPinFrameLevelsManager)" end
        local defs = type(man.definitions) == "table" and man.definitions or nil
        local ex = defs and defs[EXPL]
        if defs and not ex then return nil, (say and ("way A: " .. say .. "; ") or "") .. EXPL .. " missing in the manager: no type to put the line above for way B" end
        local why = LP.forceB and "way B forced" or ("way B (" .. say .. ")")
        if not (ex and type(ex.startLevel) == "number") then return nil, why .. ": no definitions to find a free level in" end
        local level = ex.startLevel + (ex.range or 1)
        local held = HeldBy(man, defs, level)
        if not held then
            EachPin(function(t, pin) if not held and pin:GetFrameLevel() == level then held = "a pin of " .. t end end)
        end
        if held then return nil, ("%s: no free level - %d above the explored areas is held by %s"):format(why, level, held) end
        return level, ("%s: level %d above the explored areas, no type and no pin on it"):format(why, level)
    end
    -- the clickable pin to cut through: shown, taking the mouse, of another kind than the explored areas and
    -- HereBeDragons' (else one of HereBeDragons'), nearest the middle of the map
    local function CutPin()
        local best, bt, bd, hb, ht, hd
        EachPin(function(t, pin)
            local x, y = pin.normalizedX, pin.normalizedY
            if t == EXPL_PIN or type(x) ~= "number" or type(y) ~= "number" then return end
            if not (pin:IsShown() and pin:IsMouseEnabled()) then return end
            local d = (x - 0.5) ^ 2 + (y - 0.5) ^ 2
            if t == HBD_PIN then
                if not hd or d < hd then hb, ht, hd = pin, t, d end
            elseif not bd or d < bd then
                best, bt, bd = pin, t, d
            end
        end)
        if best then return best, bt end
        return hb, ht
    end
    -- the pins of every kind, counted against our frame's level (nil: not drawn): lines for the chat, a head and one a kind
    local function Inventory(level)
        local by, names = {}, {}
        local any = EachPin(function(t, pin)
            local e = by[t]
            if not e then
                e = { n = 0, shown = 0, mouse = 0, below = 0 }
                by[t] = e
                names[#names + 1] = t
            end
            e.n = e.n + 1
            local l = pin:GetFrameLevel()
            if not e.lo or l < e.lo then e.lo = l end
            if not e.hi or l > e.hi then e.hi = l end
            if pin:IsShown() then e.shown = e.shown + 1 end
            if pin:IsMouseEnabled() then e.mouse = e.mouse + 1 end
            local s = pin:GetFrameStrata()
            if e.strata == nil then e.strata = s elseif e.strata ~= s then e.strata = "mixed" end
            if level and l <= level then e.below = e.below + 1 end
        end)
        if not any then return { "no pinPools on the world map to count" } end
        table.sort(names)
        local parts, under = {}, {}
        for _, t in ipairs(names) do
            local e = by[t]
            local lv = (e.lo == e.hi) and ("level " .. tostring(e.lo)) or ("levels " .. tostring(e.lo) .. "-" .. tostring(e.hi))
            parts[#parts + 1] = ("  %s %d (shown %d, %s, strata %s, mouse %d%s)"):format(t, e.n, e.shown, lv, tostring(e.strata), e.mouse,
                level and (", below or level with the line " .. e.below) or "")
            if level and e.below > 0 and t ~= EXPL_PIN then under[#under + 1] = t end
        end
        local head
        if level and LP.holder then
            head = ("our frame at level %d, strata %s"):format(LP.holder:GetFrameLevel(), tostring(LP.holder:GetFrameStrata()))
        else
            head = "our frame not drawn"
        end
        local tail = level and ("; below or level with the line besides the explored areas: " .. (#under > 0 and table.concat(under, ", ") or "none")) or ""
        table.insert(parts, 1, ("%s; %d kinds of pins%s:"):format(head, #names, tail))
        return parts
    end
    local function HideAll()
        for _, list in ipairs({ LP.lines, LP.texs, LP.cuts.line, LP.cuts.texture }) do
            for i = 1, #list do list[i]:Hide() end
        end
    end
    -- a piece: a line where CreateLine gives one, else a texture; LP.lineState says which ("yes", "missing", "gave
    -- nothing usable")
    local function NewLine(holder)
        if type(holder.CreateLine) ~= "function" then LP.lineState = "missing" return nil end
        local ok, l = pcall(holder.CreateLine, holder, nil, "ARTWORK")
        if ok and l and l.SetStartPoint and l.SetEndPoint and l.SetThickness then LP.lineState = "yes" return l end
        LP.lineState = "gave nothing usable"
        return nil
    end
    local function Width() return PX / Zoom() end
    -- the points as offsets from the canvas' top left (map fractions times its size, y down)
    local function Place(piece, kind, ax, ay, bx, by, width, alpha)
        if kind == "line" then
            piece:SetStartPoint("TOPLEFT", LP.holder, ax, ay)
            piece:SetEndPoint("TOPLEFT", LP.holder, bx, by)
            piece:SetThickness(width)
        else
            local dx, dy = bx - ax, by - ay
            piece:ClearAllPoints()
            piece:SetSize(math.sqrt(dx * dx + dy * dy), width)
            piece:SetPoint("CENTER", LP.holder, "TOPLEFT", (ax + bx) / 2, (ay + by) / 2)
            piece:SetRotation(math.atan2(dy, dx))
        end
        piece:SetColorTexture(1, 0.82, 0, alpha)
        piece:Show()
    end
    local function Points()
        if not LP.many then return POINTS end
        -- 12 rows of 48 points, back and forth over the map: 576 points, 575 pieces
        local pts = {}
        for r = 0, 11 do
            for c = 0, 47 do
                local f = c / 47
                if r % 2 == 1 then f = 1 - f end
                pts[#pts + 1] = { 0.1 + 0.8 * f, 0.1 + 0.8 * r / 11 }
            end
        end
        return pts
    end
    -- draws the line on the canvas now; gives the pieces' kind and how many
    local function Draw()
        local canvas = Canvas()
        local holder = LP.holder
        if not holder then
            holder = CreateFrame("Frame", nil, canvas)
            LP.holder = holder
        elseif holder:GetParent() ~= canvas then
            holder:SetParent(canvas)
        end
        holder:ClearAllPoints()
        holder:SetAllPoints(canvas)
        local lo, hi = PinLevels()
        local base = canvas:GetFrameLevel()
        local level = base + 1
        LP.dots, LP.layerSay = nil, nil
        if LP.layer then
            local l, say = LayerLevel()
            LP.layerSay = say
            if not l then
                -- back to the dots: nothing of the line drawn
                HideAll()
                holder:Hide()
                LP.dots, LP.kind, LP.n, LP.points, LP.map, LP.w, LP.h, LP.cutPin = true, "dots", 0, 0, MapID(), canvas:GetWidth(), canvas:GetHeight(), nil
                return "dots", 0
            end
            level = l
        elseif LP.top then
            level = math.max(hi or base, base) + 10
        end
        holder:SetFrameLevel(level)
        holder:Show()
        local kind = "texture"
        if not LP.tex then
            -- (the client does not change in a session: the line made before is used again)
            local probe = LP.lines[1] or NewLine(holder)
            if probe then
                LP.lines[1], LP.lineState = probe, "yes"
                kind = "line"
            end
        end
        local pool, other = (kind == "line") and LP.lines or LP.texs, (kind == "line") and LP.texs or LP.lines
        local pts, w, h, width = Points(), canvas:GetWidth(), canvas:GetHeight(), Width()
        local n = #pts - 1
        for i = 1, n do
            local piece = pool[i]
            if not piece then
                piece = (kind == "line") and NewLine(holder) or holder:CreateTexture(nil, "ARTWORK")
                pool[i] = piece
            end
            local a, b = pts[i], pts[i + 1]
            -- (the three points: the second piece faint, as an estimated stretch is drawn)
            Place(piece, kind, a[1] * w, -a[2] * h, b[1] * w, -b[2] * h, width, (not LP.many and i == 2) and 0.4 or 1)
        end
        for i = n + 1, #pool do pool[i]:Hide() end
        for i = 1, #other do other[i]:Hide() end
        -- the cut: across, down and slant through the clickable pin nearest the middle (made after the line's pieces)
        local cuts, otherCuts = LP.cuts[kind], LP.cuts[(kind == "line") and "texture" or "line"]
        for i = 1, #otherCuts do otherCuts[i]:Hide() end
        local nc = 0
        LP.cutPin, LP.cutTemplate = nil, nil
        if LP.cut or LP.layer then
            local pin, t = CutPin()
            if pin then
                LP.cutPin, LP.cutTemplate = pin, t
                local px, py, d = pin.normalizedX * w, -pin.normalizedY * h, CUT / Zoom()
                local segs = { { px - d, py, px + d, py }, { px, py - d, px, py + d }, { px - d, py - d, px + d, py + d } }
                for i, s in ipairs(segs) do
                    local piece = cuts[i]
                    if not piece then
                        piece = (kind == "line") and NewLine(holder) or holder:CreateTexture(nil, "ARTWORK")
                        cuts[i] = piece
                    end
                    Place(piece, kind, s[1], s[2], s[3], s[4], width, 1)
                end
                nc = #segs
            end
        end
        for i = nc + 1, #cuts do cuts[i]:Hide() end
        LP.kind, LP.n, LP.nc, LP.points, LP.map, LP.w, LP.h = kind, n, nc, #pts, MapID(), w, h
        return kind, n
    end
    -- the lines of "layer" and "cut": the level's way, the pins counted, the pin cut through
    local function LayerLines()
        if LP.layer then
            ns.Print("mapdiag line layer: " .. tostring(LP.layerSay) .. (LP.dots and " - back to the dots: nothing drawn." or "."))
        end
        if LP.layer or LP.cut then
            for i, t in ipairs(Inventory((not LP.dots) and LP.holder and LP.holder:GetFrameLevel() or nil)) do
                ns.Print((i == 1) and ("mapdiag line pins: " .. t) or t)
            end
        end
        if LP.dots or not (LP.layer or LP.cut) then return end
        local pin = LP.cutPin
        if not pin then
            ns.Print("mapdiag line cut: no clickable pin on this map - nothing cut.")
            return
        end
        local mouse = pin:IsMouseEnabled()
        ns.Print(("mapdiag line cut: three pieces (across, down, slant) through a pin of %s at level %d (strata %s, mouse %s, at %.2f, %.2f), our frame at level %d - hover it and click it: it should lie over the line and answer.")
            :format(tostring(LP.cutTemplate), pin:GetFrameLevel(), tostring(pin:GetFrameStrata()), mouse and "yes" or "no",
            pin.normalizedX, pin.normalizedY, LP.holder:GetFrameLevel()))
    end
    local function Where()
        local lo, hi, n = PinLevels()
        local level = LP.holder:GetFrameLevel()
        local side
        if not lo then side = "no pins of HereBeDragons on the map to compare"
        elseif level < lo then side = "below the pins"
        elseif level > hi then side = "over the pins"
        else side = "among the pins" end
        return ("our frame at level %d, the map's pins (all addons) %s-%s in %d: %s"):format(level, tostring(lo or "-"), tostring(hi or "-"), n, side)
    end
    local function Report(ms)
        local how = (LP.kind == "line") and "lines (CreateLine)" or "a turned texture each"
        ns.Print(("mapdiag line: CreateLine: %s - %d pieces over %d points as %s, drawn in %.2f ms; map %s, canvas %d x %d, zoom %.2f, width %d px (%.2f in the canvas); %s.")
            :format((LP.lineState == "yes") and "yes" or ("no (" .. tostring(LP.lineState or "not tried: tex") .. ")"), LP.n, LP.points, how, ms,
            tostring(LP.map), LP.w, LP.h, Zoom(), PX, Width(), Where()))
    end
    local function Hooks()
        if LP.hooked or not (WorldMapFrame and hooksecurefunc) then return end
        LP.hooked = true
        if WorldMapFrame.OnMapChanged then
            hooksecurefunc(WorldMapFrame, "OnMapChanged", function()
                if not LP.on or not LP.holder then return end
                local was, now = LP.map, MapID()
                if was == now then return end
                local canvas = Canvas()
                local inCanvas = LP.holder:GetParent() == canvas
                local shown = LP.holder:IsShown()
                local t0 = debugprofilestop()
                Draw()
                ns.Print(("mapdiag line: map %s -> %s: our frame %s (%s), canvas now %d x %d; drawn anew for this map in %.2f ms.")
                    :format(tostring(was), tostring(now), inCanvas and "still in the canvas" or "no longer in the canvas",
                    shown and "shown" or "hidden", LP.w, LP.h, debugprofilestop() - t0))
                LayerLines()
            end)
        end
        if WorldMapFrame.OnCanvasScaleChanged then
            hooksecurefunc(WorldMapFrame, "OnCanvasScaleChanged", function()
                if not LP.on or not LP.holder then return end
                local t0, width = debugprofilestop(), Width()
                local pool = (LP.kind == "line") and LP.lines or LP.texs
                for i = 1, LP.n or 0 do
                    local piece = pool[i]
                    if piece then
                        if LP.kind == "line" then piece:SetThickness(width) else piece:SetHeight(width) end
                    end
                end
                local cuts = LP.cuts[LP.kind]
                for i = 1, (cuts and LP.nc) or 0 do
                    if LP.kind == "line" then cuts[i]:SetThickness(width) else cuts[i]:SetHeight(width) end
                end
                local ms = debugprofilestop() - t0
                LP.zooms = LP.zooms + 1
                if ms > LP.zoomMax then LP.zoomMax = ms end
            end)
        end
    end
    local function Off()
        LP.on = false
        if LP.holder then LP.holder:Hide() end
    end
    -- words: "line" and its own ones (tex, top, many / off / status); quiet: no line in chat (/gcr mapdiag off, tests)
    return function(words, quiet)
        local w2 = words[2]
        if w2 == "off" and #words == 2 then
            Off()
            if not quiet then ns.Print("mapdiag line off: the test line is gone.") end
            return
        end
        if w2 == "status" and #words == 2 then
            -- (0.2.8) the overlay line first: its level, view, the pins counted, its groups, its times
            if ns.RouteOverlay then
                for _, l in ipairs(ns.RouteOverlay.StatusLines()) do ns.Print("mapdiag line status: " .. l) end
            end
            if not (LP.on and LP.holder) then
                ns.Print("mapdiag line: no test line - /gcr mapdiag line draws one.")
                return
            end
            ns.Print(("mapdiag line status: %d pieces as %s on map %s, zooms %d (width set anew in at most %.3f ms), %s; the frame %s.")
                :format(LP.n, LP.kind, tostring(LP.map), LP.zooms, LP.zoomMax, Where(), LP.holder:IsVisible() and "visible" or "not visible (map closed?)"))
            return
        end
        -- (0.2.8) the hidden switch of the overlay line: off - the world map's line as the dots of 0.2.7
        if w2 == "overlay" and #words == 3 and (words[3] == "off" or words[3] == "on") then
            ns.db.routeOverlayOff = words[3] == "off" or nil
            ns.Print("mapdiag line overlay " .. words[3] .. (words[3] == "off" and ": the route line on the world map as dots (as 0.2.7)." or ": the route line on the world map as a line."))
            if ns.RouteOverlay and words[3] == "off" then ns.RouteOverlay.ClearAll() end
            if ns.RedrawRouteLine then ns.RedrawRouteLine() end
            return
        end
        local opts = {}
        local WORDS = { tex = true, top = true, many = true, layer = true, b = true, cut = true, fresh = true }
        for i = 2, #words do
            local o = words[i]
            if not WORDS[o] then
                ns.Print("mapdiag line: unknown word '" .. tostring(o) .. "' - /gcr mapdiag line [tex] [top] [many] [layer [b]] [cut] [fresh], line status, line off.")
                return
            end
            opts[o] = true
        end
        if opts.b and not opts.layer then
            ns.Print("mapdiag line: 'b' (way B forced) goes with 'layer' - /gcr mapdiag line layer b.")
            return
        end
        if not (WorldMapFrame and WorldMapFrame:IsShown()) then
            ns.Print("mapdiag line: the world map is closed - open it on a zone, then /gcr mapdiag line again.")
            return
        end
        LP.tex, LP.top, LP.many = opts.tex, opts.top and not opts.layer, opts.many
        LP.layer, LP.forceB, LP.cut = opts.layer, opts.b, opts.cut
        if LP.tex then LP.lineState = nil end
        if opts.fresh then
            -- new pieces for this drawing: the ones made before hidden and let go
            HideAll()
            LP.lines, LP.texs, LP.cuts = {}, {}, { line = {}, texture = {} }
        end
        Hooks()
        LP.on = true
        local t0 = debugprofilestop()
        Draw()
        local ms = debugprofilestop() - t0
        if LP.dots then
            LayerLines()
            ns.Print("mapdiag line: /gcr mapdiag line layer b forces way B, /gcr mapdiag line (without layer) draws at the canvas' level + 1; /gcr mapdiag line off.")
            return
        end
        Report(ms)
        LayerLines()
        if opts.fresh then ns.Print("mapdiag line fresh: new pieces of line for this drawing (the ones made before hidden).") end
        if LP.many then
            -- the same pieces placed again (a redraw of the line as it will be at a change of the map), and the width
            -- set anew on all of them (as at a zoom)
            local t1 = debugprofilestop()
            Draw()
            local again = debugprofilestop() - t1
            local t2, width = debugprofilestop(), Width()
            local pool = (LP.kind == "line") and LP.lines or LP.texs
            for i = 1, LP.n do
                if LP.kind == "line" then pool[i]:SetThickness(width) else pool[i]:SetHeight(width) end
            end
            ns.Print(("mapdiag line many: %d pieces placed again in %.2f ms, their width set anew in %.3f ms (the first drawing above: made and placed)."):format(LP.n, again, debugprofilestop() - t2))
        end
        ns.Print("mapdiag line: change the map or zoom - a line in chat says what happened; /gcr mapdiag line status, /gcr mapdiag line off.")
    end
end)()
-- (/gcr perf on: the event scripts above, measured while it is on)
modWatch:SetScript("OnEvent", Wrap("Pins", modWatch:GetScript("OnEvent")))
loader:SetScript("OnEvent", Wrap("Pins", loader:GetScript("OnEvent")))
