local ADDON_NAME, ns = ...
local Wrap = ns.PerfWrap or function(_, fn) return fn end -- (/gcr perf on, Perf.lua: measured only while it is on)
local C_Timer = (C_Timer and ns.PerfTimers) and ns.PerfTimers("UI") or C_Timer -- (/gcr perf on: every timer of this file)
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })

---------------------------------------------------------------------------
-- Farm panel (during a run) + Gathercraft arrow
--   Panel: what matters while farming: time, nodes gathered, nodes per
--   hour, gold per hour, skill points; the next node is the small print.
--   Arrow: our own navigation arrow pointing at the next node.
---------------------------------------------------------------------------
local HBD = LibStub and LibStub("HereBeDragons-2.0", true)
local MEDIA = "Interface\\AddOns\\" .. ADDON_NAME .. "\\Media\\"
local TITLE_FONT = "Fonts\\MORPHEUS.TTF"
local GOLD = { 1, 0.82, 0.30 }
local ARRIVE_YARDS = 12
local FILTER_LABELS = { herb = "Herbs", ore = "Ores", both = "Herbs + Ores", chest = "Chests" }

local function Skin(frame)
    frame:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 32, edgeSize = 14,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    frame:SetBackdropColor(0.10, 0.08, 0.07, 0.92)
    frame:SetBackdropBorderColor(GOLD[1], GOLD[2], GOLD[3], 0.9)
end

local function Movable(frame, key)
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relPoint, x, y = self:GetPoint()
        ns.db[key] = { point = point, relPoint = relPoint, x = x, y = y }
    end)
end

local function Restore(frame, key)
    local pos = ns.db and ns.db[key]
    if pos then
        frame:ClearAllPoints()
        frame:SetPoint(pos.point, UIParent, pos.relPoint, pos.x, pos.y)
    end
end

---------------------------------------------------------------------------
-- Run stats
---------------------------------------------------------------------------
local stats -- { run = <run table>, start, nodes, value, skillStart }

local function TotalSkill()
    local sum = 0
    for _, t in ipairs({ "herb", "ore", "fish" }) do
        sum = sum + (ns.GetSkill(t) or 0)
    end
    return sum
end

-- "item:2770" (a skill plan's farm run) reads as the item's name
ns.RunFilterLabel = function(filter)
    -- a plan run ("Farm for plan"): "Plan: Smelting 75"
    if filter and filter:sub(1, 5) == "plan:" and ns.PlanRunLabel then return ns.PlanRunLabel(filter) or filter end
    local item = filter and tonumber(filter:match("^item:(%d+)$"))
    if item then return ns.ItemName and ns.ItemName(item) or filter end
    return filter
end

local function RunStats()
    local run = ns.run
    if not run then
        stats = nil
        return
    end
    if not stats or stats.run ~= run then
        stats = { run = run, start = run.startedAt or GetTime(), nodes = 0, value = 0, skillStart = TotalSkill() }
    end
    -- a run resumed right after login: professions are known a moment later
    if stats.skillStart == 0 then stats.skillStart = TotalSkill() end
    return stats
end

-- What the run brought so far (for the summary when it ends, Welcome.lua)
ns.RunSnapshot = function()
    local run, s = ns.run, stats
    if not (run and s and s.run == run) then return end
    local label = FILTER_LABELS[run.filter or ""] and L[FILTER_LABELS[run.filter]] or ns.RunFilterLabel(run.filter)
    local mapID = run.zone or (C_Map and C_Map.GetBestMapForUnit and ns.PlayerMap())
    local snap = {
        label = label, zoneName = mapID and ns.GetZoneName(mapID), elapsed = GetTime() - s.start,
        nodes = s.nodes, value = s.value, valueSource = s.source,
        skill = math.max(0, TotalSkill() - s.skillStart),
    }
    -- (0.2.3 P3: riding time, the run's zone, filter, goal and way - RunHistory.lua)
    if ns.RunHistoryFill then ns.RunHistoryFill(snap, run) end
    return snap
end

table.insert(ns.gatherListeners, Wrap("UI", function(node, p)
    local s = RunStats()
    if s then
        s.nodes = s.nodes + 1
        s.value = s.value + (p and p.value or 0)
        s.source = ns.BetterPriceSource(s.source, p and p.valueSource)
    end
end))

---------------------------------------------------------------------------
-- Farm panel
---------------------------------------------------------------------------
local panel = CreateFrame("Frame", "GathercraftPanel", UIParent, "BackdropTemplate")
panel:SetSize(340, 120)
panel:SetPoint("CENTER", UIParent, "CENTER", 0, 200)
Skin(panel)
Movable(panel, "ui")
panel:Hide()

local emblem = panel:CreateTexture(nil, "OVERLAY")
emblem:SetSize(26, 26)
emblem:SetPoint("TOPLEFT", 8, -7)
emblem:SetTexture(MEDIA .. "IconRound")

-- Title and time share the top line: the time has a fixed place (wide
-- enough for "1:23:45") right before the "-" button, the title ends a few
-- pixels before the time and is cut with "..." (Sven, 08.11.: "Herbs + Ores
-- · Hillsbrad Foothills" ran into the time). Placed in Layout() below.
local CLOCK_WIDTH = 70
local title = panel:CreateFontString(nil, "OVERLAY")
title:SetFont(TITLE_FONT, 16, "")
title:SetTextColor(unpack(GOLD))
title:SetJustifyH("LEFT")
title:SetWordWrap(false)
title:SetPoint("LEFT", emblem, "RIGHT", 6, 0)
panel.title = title

local clock = panel:CreateFontString(nil, "OVERLAY")
clock:SetFont(TITLE_FONT, 16, "")
clock:SetTextColor(1, 0.95, 0.85)
clock:SetJustifyH("RIGHT")
clock:SetWordWrap(false)
clock:SetWidth(CLOCK_WIDTH)
clock:SetPoint("TOPRIGHT", -10, -11)
panel.clock = clock

-- A cut title shows the whole of it in a tooltip; dragging the title still
-- moves the window
local titleHit = CreateFrame("Frame", nil, panel)
titleHit:SetPoint("TOPLEFT", title, "TOPLEFT")
titleHit:SetPoint("BOTTOMRIGHT", title, "BOTTOMRIGHT")
titleHit:EnableMouse(true)
titleHit:RegisterForDrag("LeftButton")
titleHit:SetScript("OnDragStart", function() panel:StartMoving() end)
titleHit:SetScript("OnDragStop", function()
    local stop = panel:GetScript("OnDragStop")
    if stop then stop(panel) end
end)
titleHit:SetScript("OnEnter", function(self)
    if not (title.IsTruncated and title:IsTruncated()) then return end
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine(title:GetText(), 1, 1, 1)
    GameTooltip:Show()
end)
titleHit:SetScript("OnLeave", GameTooltip_Hide)
panel.titleHit = titleHit

-- Four big numbers: gathered, per hour, gold per hour, skill points
local cells, cellLabels = {}, {}
for i, label in ipairs({ "gathered", "per hour", "gold / h", "skill" }) do
    local value = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    value:SetPoint("TOP", panel, "TOPLEFT", 8 + (i - 0.5) * 81, -40)
    local text = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    text:SetPoint("TOP", value, "BOTTOM", 0, -1)
    ns.LText(text, label)
    cells[i], cellLabels[i] = value, text
end

local nextText = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
nextText:SetPoint("BOTTOMLEFT", 10, 12)
nextText:SetWidth(212)
nextText:SetJustifyH("LEFT")
nextText:SetWordWrap(false)
panel.nextText = nextText

-- (0.2.4 S1) What the line's head and the arrow follow right now: "Path:
-- your ridden ways", "... (12% guessed)" or "Path: straight line" - one small
-- grey line above the next node. In the whole window only: the slim line has
-- no room for it, a hidden window shows nothing. With the option off there is
-- no such line. The text is Ways.lua's and is kept there until the way
-- changes; here it is set only when it is another one than the one shown.
local sourceText = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
sourceText:SetPoint("BOTTOMLEFT", 10, 30)
sourceText:SetPoint("RIGHT", panel, "RIGHT", -10, 0)
sourceText:SetJustifyH("LEFT")
sourceText:SetWordWrap(false)
sourceText:Hide()
panel.sourceText = sourceText
-- (0.2.6, S4a-4; concept "Wege teilen" F3 §8) A second small line right above it, only while the net of the run left
-- shared pieces out at its limits (8,000 squares, 20,000 edges): "Some shared ways left out." It has the 11 px between
-- the numbers' labels and the line above; shown only with that line.
local sharedText = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
sharedText:SetPoint("BOTTOMLEFT", 10, 41)
sharedText:SetPoint("RIGHT", panel, "RIGHT", -10, 0)
sharedText:SetJustifyH("LEFT")
sharedText:SetWordWrap(false)
ns.LText(sharedText, "Some shared ways left out.")
sharedText:Hide()
panel.sharedText = sharedText
-- (0.2.6-luft1; concept "Luftlinie" F2 §3, F2.1 §2) A third small line: "Way to the current target is mostly
-- estimated." - while S1's final result says that more than half of what is left to the target is estimated (and
-- drawn faint on the maps). It stands where the shared ways' line stands; when both are due it stands above that
-- one and the whole window is 11 px higher for the time (panel.estY: 41 or 52). Only with the way's line, so only in
-- the whole window: not in the slim one, not hidden, not while fishing.
local estText = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
estText:SetPoint("BOTTOMLEFT", 10, 41)
estText:SetPoint("RIGHT", panel, "RIGHT", -10, 0)
estText:SetJustifyH("LEFT")
estText:SetWordWrap(false)
ns.LText(estText, "Way to the current target is mostly estimated.")
estText:Hide()
panel.estText, panel.estY = estText, 41
local shownSource
local function UpdateSource()
    local text
    local run = ns.run
    if run and ns.WaysSource and ns.db and not ns.db.runPanelHidden and not ns.db.panelCompact and not panel.fishing then
        text = ns.WaysSource(run)
    end
    if text ~= shownSource then
        shownSource = text
        sourceText:SetText(text or "")
        sourceText:SetShown(text ~= nil)
    end
    local left = text ~= nil and ns.WaysSharedLeft ~= nil and ns.WaysSharedLeft(run) or false
    if left ~= sharedText:IsShown() then sharedText:SetShown(left) end
    local est = text ~= nil and ns.WaysHint ~= nil and ns.WaysHint(run) or false
    if est ~= estText:IsShown() then estText:SetShown(est) end
    local y = (est and left) and 52 or 41
    if y ~= panel.estY then
        panel.estY = y
        estText:ClearAllPoints()
        estText:SetPoint("BOTTOMLEFT", 10, y)
        estText:SetPoint("RIGHT", panel, "RIGHT", -10, 0)
    end
    -- (the whole window only: the slim one has its own height)
    if not (ns.db and ns.db.panelCompact) then
        local h = y == 52 and 131 or 120
        if panel:GetHeight() ~= h then panel:SetHeight(h) end
    end
end
ns.UpdateRunSource = UpdateSource

local stopButton = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
stopButton:SetSize(52, 20)
stopButton:SetPoint("BOTTOMRIGHT", -8, 8)
ns.LText(stopButton, "Stop")
stopButton:SetScript("OnClick", function()
    if panel.fishing then
        ns.StopFishing(true)
        panel:Hide()
    else
        ns.StopRun()
    end
end)

local skipButton = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
skipButton:SetSize(52, 20)
skipButton:SetPoint("RIGHT", stopButton, "LEFT", -4, 0)
ns.LText(skipButton, "Skip")
skipButton:SetScript("OnClick", function() ns.SkipNode() end)

-- "-" / "+": one slim line (title, time, next node and distance, Skip,
-- Stop) or the full panel. Remembered (ns.db.panelCompact), the same for
-- farm runs and fishing.
local compactButton = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
compactButton:SetSize(20, 20)
panel.compactButton = compactButton

local function Layout()
    local compact = ns.db and ns.db.panelCompact
    for i = 1, #cells do
        cells[i]:SetShown(not compact)
        cellLabels[i]:SetShown(not compact)
    end
    emblem:ClearAllPoints()
    title:ClearAllPoints()
    clock:ClearAllPoints()
    nextText:ClearAllPoints()
    stopButton:ClearAllPoints()
    skipButton:ClearAllPoints()
    compactButton:ClearAllPoints()
    if compact then
        panel:SetSize(450, 32)
        emblem:SetSize(20, 20)
        emblem:SetPoint("LEFT", 6, 0)
        title:SetPoint("LEFT", emblem, "RIGHT", 4, 0)
        title:SetWidth(100)
        compactButton:SetPoint("RIGHT", -6, 0)
        stopButton:SetPoint("RIGHT", compactButton, "LEFT", -4, 0)
        skipButton:SetPoint("RIGHT", stopButton, "LEFT", -4, 0)
        clock:SetPoint("RIGHT", skipButton, "LEFT", -6, 0)
        -- the next node fills what is left between title and time
        nextText:SetPoint("LEFT", title, "RIGHT", 6, 0)
        nextText:SetPoint("RIGHT", clock, "LEFT", -6, 0)
        nextText:SetWidth(0)
        compactButton:SetText("+")
    else
        panel:SetSize(340, 120)
        emblem:SetSize(26, 26)
        emblem:SetPoint("TOPLEFT", 8, -7)
        compactButton:SetPoint("TOPRIGHT", -6, -8)
        clock:SetPoint("RIGHT", compactButton, "LEFT", -6, 0)
        title:SetPoint("LEFT", emblem, "RIGHT", 6, 0)
        title:SetPoint("RIGHT", clock, "LEFT", -6, 0)
        title:SetWidth(0)
        nextText:SetPoint("BOTTOMLEFT", 10, 12)
        nextText:SetWidth(212)
        stopButton:SetPoint("BOTTOMRIGHT", -8, 8)
        skipButton:SetPoint("RIGHT", stopButton, "LEFT", -4, 0)
        compactButton:SetText("-")
    end
    UpdateSource() -- (0.2.4 S1: only the whole window has the line about the way)
end
ns.PanelLayout = Layout
compactButton:SetScript("OnClick", function()
    ns.db.panelCompact = not ns.db.panelCompact or nil
    Layout()
end)
compactButton:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine(ns.db.panelCompact and L["Show the whole panel"] or L["One slim line"], 1, 1, 1)
    GameTooltip:Show()
end)
compactButton:SetScript("OnLeave", GameTooltip_Hide)

local function Clock(elapsed)
    local e = math.floor(elapsed)
    if e >= 3600 then
        return ("%d:%02d:%02d"):format(math.floor(e / 3600), math.floor(e % 3600 / 60), e % 60)
    end
    return ("%d:%02d"):format(math.floor(e / 60), e % 60)
end

-- No farm run but fishing: the same panel shows the fishing session
local function UpdateFishingPanel(f)
    local elapsed = GetTime() - f.start
    local hours = math.max(elapsed / 3600, 1 / 60)
    ns.LText(title, "Fishing")
    clock:SetText(Clock(elapsed))
    cells[1]:SetText(f.catches)
    cellLabels[1]:SetText(L["caught"])
    cells[2]:SetText(math.floor(f.catches / hours + 0.5))
    cells[3]:SetText(ns.Money and ns.Money(f.value / hours, true) or "-")
    cellLabels[3]:SetText(f.source == "vendor" and L["gold / h (vendor)"] or L["gold / h"])
    local now = ns.GetSkill("fish") or 0
    cells[4]:SetText((L["|cff55ff55+%d|r"]):format(math.max(0, now - (f.skillStart or now))))
    local lure = ns.LureTimeLeft and ns.LureTimeLeft()
    nextText:SetText(lure and (L["|cffaaaaaaLure:|r %d min left  |cffaaaaaa· worth %s|r"]):format(math.ceil(lure / 60), ns.Money(f.value))
        or (L["|cffaaaaaaNo lure  · worth|r %s"]):format(ns.Money and ns.Money(f.value) or "-"))
    skipButton:Hide()
    if not panel:IsShown() then panel:Show() end
    -- (0.2.9-b, F1) the first time the window shows the catch by itself: one line says where it is turned off (the
    -- switch has been there since 0.1.17, a player on CurseForge did not find it). Once per saved profile.
    -- (0.2.9-d, Codex' M2) The occasion is the first fishing content you see, not the window's opening: it may be
    -- open already for a farm run and turn to the catch when the run stops.
    if not ns.db.fishPanelHint then
        ns.db.fishPanelHint = true
        ns.Print((L["The fishing window opens by itself while you fish. Turn it off: Options \226\128\186 %s \226\128\186 %s."]):format(L["Fishing"], L["Hide the fishing window"]))
    end
end

local function UpdatePanel()
    local run = ns.run
    -- (the plan's materials under the window belong to a plan run only)
    if ns.PlanPanelUpdate and not (run and run.plan) then ns.PlanPanelUpdate(nil) end
    UpdateSource() -- (0.2.4 S1)
    if not run then
        RunStats()
        local f = ns.FishingSession and ns.FishingSession()
        if f then
            panel.fishing = true
            -- "Hide the fishing window" (Options): the session goes on without it
            if ns.db.fishPanelHidden then
                if panel:IsShown() then panel:Hide() end
                return
            end
            UpdateFishingPanel(f)
            return
        end
        panel.fishing = nil
        if panel:IsShown() then panel:Hide() end
        return
    end
    panel.fishing = nil
    -- the numbers count from the start of the run, shown or not (Codex M1:
    -- hidden from the start, they began with the first gather)
    local s = RunStats()
    -- "Hide the run window" (Options): arrow, target ring and minimap guide on
    if ns.db.runPanelHidden then
        if panel:IsShown() then panel:Hide() end
        if ns.PlanPanelUpdate then ns.PlanPanelUpdate(nil) end
        return
    end
    skipButton:Show()
    cellLabels[1]:SetText(L["gathered"])
    local elapsed = GetTime() - s.start
    local hours = math.max(elapsed / 3600, 1 / 60)

    local label = FILTER_LABELS[run.filter or ""] and L[FILTER_LABELS[run.filter]] or ns.RunFilterLabel(run.filter)
    if run.zone then label = (label and (label .. " · ") or "") .. ns.GetZoneName(run.zone) end
    title:SetText(L["Farm run"] .. (label and ("  |cffaaaaaa" .. label .. "|r") or ""))
    if elapsed >= 3600 then
        local e = math.floor(elapsed)
        clock:SetText(("%d:%02d:%02d"):format(math.floor(e / 3600), math.floor(e % 3600 / 60), e % 60))
    else
        local e = math.floor(elapsed)
        clock:SetText(("%d:%02d"):format(math.floor(e / 60), e % 60))
    end
    cells[1]:SetText(s.nodes)
    cells[2]:SetText(math.floor(s.nodes / hours + 0.5))
    cells[3]:SetText(ns.Money and ns.Money(s.value / hours, true) or "-")
    cellLabels[3]:SetText(s.source == "vendor" and L["gold / h (vendor)"] or L["gold / h"])
    cells[4]:SetText((L["|cff55ff55+%d|r"]):format(math.max(0, TotalSkill() - s.skillStart)))

    local left = run.path and #run.path or 0
    local t = run.target
    if t then
        local dist = ns.DistanceToTarget()
        nextText:SetText((L["|cffaaaaaaNext:|r %s  |cffaaaaaa%s · %d left|r"]):format(
            t.name, dist and (L["%d yd"]):format(math.floor(dist)) or "?", left))
        -- (0.2.3 P4) the target in the search range (SearchRange.lua): the arrow
        -- still shows its name and distance
        if run.inSearchRange then nextText:SetText("|cff59d9ff" .. L["In search range - no yellow dot? Press Skip."] .. "|r") end
        skipButton:Enable()
    else
        local wait = run.nextRespawn and run.nextRespawn - time()
        if wait and wait > 0 then
            local s = math.ceil(wait)
            nextText:SetText((L["|cffaaaaaaWaiting for respawns · next in ~%s|r"]):format(("%d:%02d"):format(math.floor(s / 60), s % 60)))
        else
            nextText:SetText((L["|cffaaaaaaWaiting for respawns · round %d|r"]):format(run.round or 1))
        end
        if run.plan and run.held then nextText:SetText("|cffaaaaaa" .. L["Waiting for your plan ..."] .. "|r") end
        skipButton:Disable()
    end
    if not panel:IsShown() then panel:Show() end
    -- a plan run: its materials under the window; in the slim line "Plan 3/5"
    if run.plan and ns.PlanPanelUpdate then
        local slim = ns.PlanPanelUpdate(panel, ns.db.panelCompact)
        if slim and ns.db.panelCompact then title:SetText(slim) end
    end
end

---------------------------------------------------------------------------
-- Gathercraft arrow
---------------------------------------------------------------------------
local arrowFrame = CreateFrame("Frame", "GathercraftArrow", UIParent)
arrowFrame:SetSize(80, 100)
arrowFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 300)
Movable(arrowFrame, "arrowPos")
arrowFrame:Hide()

local arrow = arrowFrame:CreateTexture(nil, "ARTWORK")
arrow:SetSize(64, 64)
arrow:SetPoint("TOP", 0, 0)
arrow:SetTexture(MEDIA .. "Arrow")

local arrowDist = arrowFrame:CreateFontString(nil, "OVERLAY")
arrowDist:SetFont(TITLE_FONT, 15, "OUTLINE")
arrowDist:SetTextColor(1, 0.95, 0.85)
arrowDist:SetPoint("TOP", arrow, "BOTTOM", 0, -2)

local arrowName = arrowFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
arrowName:SetPoint("TOP", arrowDist, "BOTTOM", 0, -1)

-- Questing mode (Quest.lua), when its arrow is switched on: the nearest ring
local function QuestArrowTarget()
    if not (HBD and ns.QuestArrowNode) then return end
    local n, mapID = ns.QuestArrowNode() -- (not "x and f()": that keeps one value)
    if not (n and mapID) then return end
    local wx, wy, instance = HBD:GetWorldCoordinatesFromZone(n.x, n.y, mapID)
    local px, py, here = HBD:GetPlayerWorldPosition()
    if not (wx and px) or instance ~= here then return end
    local facing = ns.Readable(GetPlayerFacing and GetPlayerFacing(), "position")
    if not facing then return end
    local angle, dist = HBD:GetWorldVector(instance, px, py, wx, wy)
    if not angle then return end
    return angle - facing, dist, n
end

local function ArrowTarget()
    local run = ns.run
    if not run then return QuestArrowTarget() end
    if not (HBD and run.targetPoint and run.target) or ns.db.arrowHidden then return end
    local px, py, instance = HBD:GetPlayerWorldPosition()
    if not px or instance ~= run.instance then return end
    local facing = ns.Readable(GetPlayerFacing and GetPlayerFacing(), "position")
    if not facing then return end -- no facing info (e.g. in instances)
    local angle, dist = HBD:GetWorldVector(instance, px, py, run.targetPoint.wx, run.targetPoint.wy)
    if not angle then return end
    -- (0.2.4 S1) Only the arrow's angle follows the way along the paths you
    -- rode (Ways.lua): it turns to the point 30 yd ahead on that way. The
    -- distance, the name, "Here!" and the arrival stay with the node itself.
    -- No way of the net (or the option off): the angle is the node's, as before.
    if ns.WaysArrow then
        local ax, ay = ns.WaysArrow(run, px, py)
        if ax then
            local along = HBD:GetWorldVector(instance, px, py, ax, ay)
            if along then angle = along end
        end
    end
    return angle - facing, dist, run.target
end

local elapsedArrow = 0
local function ArrowTick(self)
    local rot, dist, node = ArrowTarget()
    if not rot then
        self:Hide()
        return
    end
    arrow:SetRotation(rot)
    if dist <= ARRIVE_YARDS then
        arrow:SetVertexColor(0.55, 1, 0.55)
        ns.LText(arrowDist, "Here!")
    else
        arrow:SetVertexColor(1, 1, 1)
        arrowDist:SetText((L["%d yd"]):format(math.floor(dist)))
    end
    arrowName:SetText(node.name)
end
arrowFrame:SetScript("OnUpdate", function(self, elapsed)
    elapsedArrow = elapsedArrow + elapsed
    if elapsedArrow < 0.03 then return end
    elapsedArrow = 0
    ArrowTick(self)
end)
-- (0.2.4 a8, Codex N2, S1.1 F4.2) Ways.lua shows another geometry for the way (a change of what is shown): the
-- arrow takes the new direction in this frame, not at its next tick - the maps and the arrow show one display
ns.ArrowNow = function()
    if arrowFrame:IsShown() then
        elapsedArrow = 0
        ArrowTick(arrowFrame)
    end
end

local function UpdateArrow()
    if ArrowTarget() then
        if not arrowFrame:IsShown() then arrowFrame:Show() end
    elseif arrowFrame:IsShown() then
        arrowFrame:Hide()
    end
end
ns.UpdateArrow = UpdateArrow

---------------------------------------------------------------------------
-- Init
---------------------------------------------------------------------------
local loader = CreateFrame("Frame")
loader:RegisterEvent("PLAYER_LOGIN")
loader:SetScript("OnEvent", function()
    Layout()
    Restore(panel, "ui")
    Restore(arrowFrame, "arrowPos")
    C_Timer.NewTicker(0.25, function()
        UpdatePanel()
        UpdateArrow()
    end)
end)
-- (/gcr perf on: the scripts above, measured while it is on)
arrowFrame:SetScript("OnUpdate", Wrap("UI", arrowFrame:GetScript("OnUpdate")))
loader:SetScript("OnEvent", Wrap("UI", loader:GetScript("OnEvent")))
