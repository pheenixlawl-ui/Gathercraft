local ADDON_NAME, ns = ...
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })

---------------------------------------------------------------------------
-- Minimap button, options window and key bindings
---------------------------------------------------------------------------
local PIN_SIZE_MIN, PIN_SIZE_MAX, PIN_SIZE_DEFAULT = 8, 24, 14

local function FishingHidden()
    return not ns.run and ns.db.fishPanelHidden and ns.FishingSession and ns.FishingSession()
end
local function ToggleRun()
    if ns.run then
        ns.StopRun()
    elseif FishingHidden() then
        ns.StopFishing(true) -- the fishing window is hidden: this is how it ends
    else
        ns.StartHereRun() -- your zone, your gathering professions
    end
end

---------------------------------------------------------------------------
-- Options window
---------------------------------------------------------------------------
local options = CreateFrame("Frame", "GathercraftOptions", UIParent, "BackdropTemplate")
options:SetSize(740, 556) -- standalone; in the main window it fills the Options tab
options:SetPoint("CENTER")
options:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 16,
    insets = { left = 4, right = 4, top = 4, bottom = 4 },
})
options:SetBackdropColor(0, 0, 0, 0.9)
options:SetFrameStrata("DIALOG")
options:SetClampedToScreen(true)
options:SetMovable(true)
options:EnableMouse(true)
options:RegisterForDrag("LeftButton")
options:SetScript("OnDragStart", options.StartMoving)
options:SetScript("OnDragStop", options.StopMovingOrSizing)
options:Hide()
tinsert(UISpecialFrames, "GathercraftOptions")

local title = options:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("TOPLEFT", 14, -12)
ns.LText(title, "Gathercraft - Options")

local close = CreateFrame("Button", nil, options, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -2, -2)

---------------------------------------------------------------------------
-- Layout: a list of sections on the left, the chosen section on the right
-- (one column, a title and a short line on what it is about)
---------------------------------------------------------------------------
local TITLE_FONT = "Fonts\\MORPHEUS.TTF"
local GOLD = { 1, 0.82, 0.30 }
local EMBER = { 0.42, 0.10, 0.04 }
local NAV_W, NAV_H, NAV_GAP = 160, 30, 4
local FOOTER_H = 60
-- A page more: one line here, and a Section("key") block where the pages
-- are filled (the list on the left follows this order).
local SECTIONS = {
    { key = "map", name = "Map & minimap", icon = "Interface\\Icons\\INV_Misc_Spyglass_02",
      desc = "How Gathercraft shows nodes on the world map and the minimap." },
    { key = "runs", name = "Farm runs", icon = "Interface\\Icons\\Ability_Tracking",
      desc = "What a farm run goes for and how it shows you the way." },
    { key = "level", name = "Leveling", icon = "Interface\\Icons\\Trade_Herbalism",
      desc = "While you level: which nodes still give skill-ups, at a glance." },
    { key = "sync", name = "Sharing", icon = "Interface\\Icons\\INV_Letter_15",
      desc = "Share the spots you find with other Gathercraft players – and get theirs." },
    { key = "alerts", name = "Rares & prices", icon = "Interface\\Icons\\Ability_Warrior_BattleShout",
      desc = "Warnings for rare mobs, and auction prices where you need them." },
    -- (v0.1.23 P4: the four fishing switches stood at the end of General and were not found there)
    { key = "fishing", name = "Fishing", icon = "Interface\\Icons\\Trade_Fishing",
      desc = "The fish key, the fishing window and your bobber." },
    { key = "general", name = "General", icon = "Interface\\Icons\\INV_Misc_Gear_01",
      desc = "Language, minimap button and the rest." },
}

local nav = CreateFrame("Frame", nil, options)
nav:SetWidth(NAV_W)
local content = CreateFrame("Frame", nil, options)
local navLine = options:CreateTexture(nil, "ARTWORK")
navLine:SetWidth(1)
navLine:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.25)

-- top: below the title when standalone, right at the top inside the main window
local function Layout(top)
    nav:ClearAllPoints()
    nav:SetPoint("TOPLEFT", options, "TOPLEFT", 14, top)
    nav:SetPoint("BOTTOMLEFT", options, "BOTTOMLEFT", 14, FOOTER_H + 6)
    navLine:ClearAllPoints()
    navLine:SetPoint("TOPLEFT", nav, "TOPRIGHT", 12, 0)
    navLine:SetPoint("BOTTOMLEFT", nav, "BOTTOMRIGHT", 12, 0)
    content:ClearAllPoints()
    content:SetPoint("TOPLEFT", nav, "TOPRIGHT", 28, 0)
    content:SetPoint("BOTTOMRIGHT", options, "BOTTOMRIGHT", -16, FOOTER_H + 6)
end
Layout(-44)

local navButtons, sectionPages = {}, {}
local function StyleNav(b, selected)
    if selected then
        b:SetBackdropColor(EMBER[1], EMBER[2], EMBER[3], 1)
        b:SetBackdropBorderColor(GOLD[1], GOLD[2], GOLD[3], 1)
        b.text:SetTextColor(1, 0.95, 0.8)
    else
        b:SetBackdropColor(0.10, 0.09, 0.08, 1)
        b:SetBackdropBorderColor(0.40, 0.38, 0.35, 1)
        b.text:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
    end
end

-- Pages of checks and hints only (Leveling) flow: each row gets the height
-- its text needs, worked out again when the language or the width changes
-- (a translation may wrap once more)
local function Reflow(p)
    if not p.rows then return end
    local y = p.rowsTop
    for _, r in ipairs(p.rows) do
        local h = r.fs and r.fs:GetStringHeight() or 0
        if r.holder then
            -- a row of buttons (< value >): always one line high
            r.holder:SetPoint("TOPLEFT", r.x, y)
            y = y - r.h
        elseif r.cb then
            r.cb:SetPoint("TOPLEFT", r.x, y)
            y = y - math.max(26, h + 12)
        else
            r.fs:SetPoint("TOPLEFT", r.x + 30, y + 2)
            y = y - math.max(16, h + 5)
        end
    end
end

local function ShowSection(key)
    if not sectionPages[key] then key = SECTIONS[1].key end
    if ns.db then ns.db.optionsSection = key ~= SECTIONS[1].key and key or nil end
    for k, page in pairs(sectionPages) do
        page:SetShown(k == key)
        StyleNav(navButtons[k], k == key)
    end
    Reflow(sectionPages[key])
end
ns.ShowOptionsSection = ShowSection

local syncStatus, UpdateSyncStatus -- the Sharing section's status lines (below)
local controls = {}
-- Labels in front of +/- and < > controls; long translations get the
-- smaller font instead of running into the buttons
local fitLabels = {}
local LABEL_WIDTH = 150
local CONTROL_X = 160
local VALUE_W = 100 -- the value between < > or - +, the same everywhere so the buttons line up
-- (0.2.6-karte1, Sven's live test of m3: a long translation, a larger font) buttons with a long label: as wide as it
local fitButtons = {}
local function FitButton(b, base)
    b.gcBaseW = base
    fitButtons[#fitButtons + 1] = b
end
local function FitLabels()
    for _, fs in ipairs(fitLabels) do
        fs:SetFontObject(GameFontHighlight)
        if (fs:GetStringWidth() or 0) > LABEL_WIDTH then fs:SetFontObject(GameFontHighlightSmall) end
    end
    for _, b in ipairs(fitButtons) do
        local fs = b.GetFontString and b:GetFontString()
        local w = fs and fs.GetStringWidth and fs:GetStringWidth()
        if type(w) == "number" then b:SetWidth(math.max(b.gcBaseW, math.ceil(w) + 20)) end
    end
end

local page -- the section the Add* functions below fill
local colX, nextY = 0, 0

local usedHeight = {} -- section key -> how far its controls go down (px)
ns.OptionsUsedHeight = function() return usedHeight end
local function Section(key, flow)
    if page and page.key then usedHeight[page.key] = -nextY end
    local index, info
    for i, section in ipairs(SECTIONS) do
        if section.key == key then index, info = i, section end
    end
    page = CreateFrame("Frame", nil, content)
    page.key = info.key
    page:SetAllPoints(content)
    page:Hide()
    sectionPages[info.key] = page

    local head = page:CreateFontString(nil, "OVERLAY")
    head:SetFont(TITLE_FONT, 18, "")
    head:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
    head:SetShadowColor(0, 0, 0, 1)
    head:SetShadowOffset(1, -1)
    head:SetPoint("TOPLEFT", 0, -2)
    ns.LText(head, info.name)
    local line = page:CreateTexture(nil, "ARTWORK")
    line:SetHeight(1)
    line:SetPoint("TOPLEFT", 0, -26)
    line:SetPoint("TOPRIGHT", 0, -26)
    line:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.35)
    local desc = page:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    desc:SetPoint("TOPLEFT", 0, -34)
    desc:SetPoint("RIGHT", page, "RIGHT", 0, 0)
    desc:SetJustifyH("LEFT")
    ns.LText(desc, info.desc)

    local b = CreateFrame("Button", nil, nav, "BackdropTemplate")
    b:SetSize(NAV_W, NAV_H)
    b:SetPoint("TOPLEFT", 0, -(index - 1) * (NAV_H + NAV_GAP))
    b:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        edgeSize = 10,
        insets = { left = 2, right = 2, top = 2, bottom = 2 },
    })
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetSize(18, 18)
    b.icon:SetPoint("LEFT", 8, 0)
    b.icon:SetTexture(info.icon)
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.text = b:CreateFontString(nil, "OVERLAY")
    b.text:SetFont(TITLE_FONT, 14, "")
    b.text:SetPoint("LEFT", b.icon, "RIGHT", 7, -1)
    b.text:SetPoint("RIGHT", b, "RIGHT", -4, -1)
    b.text:SetJustifyH("LEFT")
    ns.LText(b.text, info.name)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetPoint("TOPLEFT", 3, -3)
    hl:SetPoint("BOTTOMRIGHT", -3, 3)
    hl:SetColorTexture(1, 0.8, 0.3, 0.12)
    b:SetScript("OnClick", function() ShowSection(info.key) end)
    navButtons[info.key] = b

    colX, nextY = 0, -62
    if flow then
        page.rows, page.rowsTop = {}, nextY
        page:SetScript("OnSizeChanged", Reflow)
    end
end

local function AddHeader(text)
    nextY = nextY - 6
    local fs = page:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    fs:SetPoint("TOPLEFT", colX + 2, nextY)
    ns.LText(fs, text)
    if page.rows then page.rows[#page.rows + 1] = { holder = fs, x = colX + 2, h = 26 } end
    nextY = nextY - 20
end

-- a grey line under the control above it. (0.2.6-karte1, Sven's live test of m3: General in frFR and ptBR - the line
-- wrapped and lay behind the button below it; his game has larger fonts, a long translation does the same.) On a page
-- whose rows do not flow it stays one line - a longer one is cut ("...") instead of lying over the row below -, or it
-- gets room for the lines asked for (lines: 2 - the rows below start after them)
local function AddHint(text, lines)
    local fs = page:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    fs:SetPoint("TOPLEFT", colX + 30, nextY + 2)
    fs:SetPoint("RIGHT", page, "RIGHT", 0, 0)
    fs:SetJustifyH("LEFT")
    ns.LText(fs, text)
    if page.rows then
        page.rows[#page.rows + 1] = { fs = fs, x = colX }
    elseif lines and lines > 1 then
        if fs.SetMaxLines then fs:SetMaxLines(lines) end
        nextY = nextY - 14 * (lines - 1)
    else
        fs:SetWordWrap(false)
    end
    nextY = nextY - 16
end

-- A row of buttons (< value >) on a page whose rows flow (Leveling): its
-- parts hang on a holder that Reflow moves with the rows above it. nil on
-- the other pages (0.2.2: the questing block moved to Leveling).
local function ControlHolder()
    if not page.rows then return nil end
    local holder = CreateFrame("Frame", nil, page)
    holder:SetSize(1, 1)
    page.rows[#page.rows + 1] = { holder = holder, h = 30, x = colX }
    return holder
end

-- get() returns the current state, set(on) changes it; tip (0.2.4 a16): the
-- keys of the lines of its tooltip, under the label (nil: no tooltip)
local function AddCheck(label, get, set, tip)
    local cb = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
    cb:SetSize(24, 24)
    cb:SetPoint("TOPLEFT", colX, nextY)
    local fs = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    if page.rows then
        -- may wrap: up to the right edge, its first line next to the box
        fs:SetPoint("TOPLEFT", cb, "TOPRIGHT", 4, -5)
        fs:SetPoint("RIGHT", page, "RIGHT", 0, 0)
        fs:SetJustifyH("LEFT")
        page.rows[#page.rows + 1] = { cb = cb, fs = fs, x = colX }
    else
        fs:SetPoint("LEFT", cb, "RIGHT", 4, 0)
    end
    ns.LText(fs, label)
    cb:SetScript("OnClick", function(self)
        set(self:GetChecked() and true or false)
        options:Refresh()
    end)
    if tip then
        cb:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(L[label], 1, 0.82, 0)
            for _, key in ipairs(tip) do GameTooltip:AddLine(L[key], 1, 1, 1, true) end
            GameTooltip:Show()
        end)
        cb:SetScript("OnLeave", GameTooltip_Hide)
    end
    cb.get, cb.label = get, fs
    controls[#controls + 1] = cb
    nextY = nextY - 26
    return cb
end

-- Farm runs: how close you must get before the arrow moves to the next node
local arriveText
local function AddArrive()
    local label = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("TOPLEFT", colX + 6, nextY - 4)
    ns.LText(label, "Next node at")
    fitLabels[#fitLabels + 1] = label

    local minus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    minus:SetSize(24, 20)
    minus:SetPoint("TOPLEFT", colX + CONTROL_X, nextY)
    minus:SetText("-")

    arriveText = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    arriveText:SetPoint("LEFT", minus, "RIGHT", 6, 0)
    arriveText:SetWidth(VALUE_W)

    local plus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    plus:SetSize(24, 20)
    plus:SetPoint("LEFT", arriveText, "RIGHT", 6, 0)
    plus:SetText("+")

    local hint = page:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("TOPLEFT", colX + 6, nextY - 24)
    ns.LText(hint, "Close enough to see whether the node is there")

    local function Change(delta)
        local lo, hi = ns.ARRIVE_LIMITS[1], ns.ARRIVE_LIMITS[2]
        ns.db.arriveDist = math.max(lo, math.min(hi, ns.ArriveDistance() + delta))
        options:Refresh()
    end
    minus:SetScript("OnClick", function() Change(-5) end)
    plus:SetScript("OnClick", function() Change(5) end)
    nextY = nextY - 44
end

-- (0.2.3 P4) Farm runs: how far Find Herbs / Find Minerals shows nodes on the
-- minimap (SearchRange.lua). On Rares & prices for now - the farm runs' page is
-- full, and General keeps its three free rows (v0.1.23 P4); it moves with the
-- options' new pages (P7b).
local searchText
local function AddSearchRange()
    local label = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("TOPLEFT", colX + 6, nextY - 4)
    ns.LText(label, "Search range")
    fitLabels[#fitLabels + 1] = label

    local minus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    minus:SetSize(24, 20)
    minus:SetPoint("TOPLEFT", colX + CONTROL_X, nextY)
    minus:SetText("-")

    searchText = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    searchText:SetPoint("LEFT", minus, "RIGHT", 6, 0)
    searchText:SetWidth(VALUE_W)

    local plus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    plus:SetSize(24, 20)
    plus:SetPoint("LEFT", searchText, "RIGHT", 6, 0)
    plus:SetText("+")

    local hint = page:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("TOPLEFT", colX + 6, nextY - 24)
    ns.LText(hint, "How far Find Herbs shows nodes (ore: assumed the same)")

    local function Change(delta)
        local lo, hi = ns.SEARCH_LIMITS[1], ns.SEARCH_LIMITS[2]
        local v = math.max(lo, math.min(hi, ns.SearchRange() + delta))
        ns.db.searchRange = v ~= ns.SEARCH_LIMITS[3] and v or nil
        options:Refresh()
    end
    minus:SetScript("OnClick", function() Change(-10) end)
    plus:SetScript("OnClick", function() Change(10) end)
    nextY = nextY - 44
end

local pinSizeText
local function AddPinSize()
    local label = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("TOPLEFT", colX + 6, nextY - 4)
    ns.LText(label, "Pin size")
    fitLabels[#fitLabels + 1] = label

    local minus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    minus:SetSize(24, 20)
    minus:SetPoint("TOPLEFT", colX + CONTROL_X, nextY)
    minus:SetText("-")

    pinSizeText = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    pinSizeText:SetPoint("LEFT", minus, "RIGHT", 6, 0)
    pinSizeText:SetWidth(VALUE_W)

    local plus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    plus:SetSize(24, 20)
    plus:SetPoint("LEFT", pinSizeText, "RIGHT", 6, 0)
    plus:SetText("+")

    local function Change(delta)
        local size = (ns.db.pinSize or PIN_SIZE_DEFAULT) + delta
        ns.db.pinSize = math.max(PIN_SIZE_MIN, math.min(PIN_SIZE_MAX, size))
        ns.NotifyNodesChanged() -- rebuilds the pins
        options:Refresh()
    end
    minus:SetScript("OnClick", function() Change(-2) end)
    plus:SetScript("OnClick", function() Change(2) end)
    nextY = nextY - 30
end

-- Language: < name >, applies at once (a few texts after a reload)
local languageText
local function AddLanguage()
    local minus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    minus:SetSize(24, 20)
    minus:SetPoint("TOPLEFT", colX + 6, nextY)
    minus:SetText("<")

    languageText = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    languageText:SetPoint("LEFT", minus, "RIGHT", 6, 0)
    languageText:SetWidth(170)

    local plus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    plus:SetSize(24, 20)
    plus:SetPoint("LEFT", languageText, "RIGHT", 6, 0)
    plus:SetText(">")

    local reload = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    reload:SetSize(90, 20)
    reload:SetPoint("LEFT", plus, "RIGHT", 10, 0)
    ns.LText(reload, "Reload UI")
    FitButton(reload, 90) -- (0.2.6-karte1: ruRU, koKR are longer)
    reload:SetScript("OnClick", function() ReloadUI() end)

    local hint = page:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("TOPLEFT", colX + 6, nextY - 24)
    ns.LText(hint, "Most texts change at once, all of them after a reload")

    local function Change(delta)
        local list, index = ns.UsableLanguages and ns.UsableLanguages() or ns.LANGUAGES, 1
        for i, lang in ipairs(list) do
            if lang.code == (ns.db.language or "auto") then index = i end
        end
        index = (index - 1 + delta) % #list + 1
        ns.db.language = list[index].code
        ns.ApplyLanguage()
        options:Refresh()
    end
    minus:SetScript("OnClick", function() Change(-1) end)
    plus:SetScript("OnClick", function() Change(1) end)
    nextY = nextY - 44
end

-- Route goal: < Auto | Skill-ups | Gold | Nodes >, explained in the tooltip
local GOALS = {
    { code = "auto", name = "Auto", tip = "Skill-ups while nodes here still level you, then gold." },
    { code = "skill", name = "Skill-ups", tip = "Prefers nodes that still give skill-ups." },
    { code = "gold", name = "Gold", tip = "Prefers what sells best (your auction house scan)." },
    { code = "nodes", name = "Nodes", tip = "Every node the same: as many nodes as possible." },
}
local goalText
local function CurrentGoal()
    for i, g in ipairs(GOALS) do
        if g.code == (ns.db.routeGoal or "auto") then return g, i end
    end
    return GOALS[1], 1
end
local function AddRouteGoal()
    local label = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("TOPLEFT", colX + 6, nextY - 4)
    ns.LText(label, "Route goal")
    fitLabels[#fitLabels + 1] = label

    local minus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    minus:SetSize(24, 20)
    minus:SetPoint("TOPLEFT", colX + CONTROL_X, nextY)
    minus:SetText("<")

    goalText = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    goalText:SetPoint("LEFT", minus, "RIGHT", 6, 0)
    goalText:SetWidth(VALUE_W)

    local plus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    plus:SetSize(24, 20)
    plus:SetPoint("LEFT", goalText, "RIGHT", 6, 0)
    plus:SetText(">")

    local function Tip(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(L["Route goal"], 1, 0.82, 0)
        GameTooltip:AddLine(L[CurrentGoal().tip], 1, 1, 1, true)
        GameTooltip:AddLine(L["Nodes you can't gather yet are never part of a route."], 0.7, 0.7, 0.7, true)
        GameTooltip:Show()
    end
    local function Change(delta)
        local _, index = CurrentGoal()
        index = (index - 1 + delta) % #GOALS + 1
        ns.db.routeGoal = GOALS[index].code
        if ns.RouteGoalChanged then ns.RouteGoalChanged() end
        options:Refresh()
        if GameTooltip:IsOwned(minus) or GameTooltip:IsOwned(plus) then Tip(delta < 0 and minus or plus) end
    end
    minus:SetScript("OnClick", function() Change(-1) end)
    plus:SetScript("OnClick", function() Change(1) end)
    for _, b in ipairs({ minus, plus }) do
        b:SetScript("OnEnter", Tip)
        b:SetScript("OnLeave", GameTooltip_Hide)
    end
    nextY = nextY - 30
end

-- Route type: < Smart | Loop >, explained in the tooltip
local ROUTE_MODES = {
    { code = "smart", name = "Smart",
      tip = "Plans live: always rides to what most likely has a node right now." },
    { code = "loop", name = "Loop",
      tip = "One fixed round through all spawn points, ridden again and again like in farming guides. Where many players farm and spots come back fast, the round gets shorter and stays in the dense part. Empty or hard to reach points are left out until they can have a node again." },
}
local modeText
local function CurrentMode()
    return ns.db.routeMode == "loop" and ROUTE_MODES[2] or ROUTE_MODES[1], ns.db.routeMode == "loop" and 2 or 1
end
local function AddRouteMode()
    local label = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("TOPLEFT", colX + 6, nextY - 4)
    ns.LText(label, "Route type")
    fitLabels[#fitLabels + 1] = label

    local minus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    minus:SetSize(24, 20)
    minus:SetPoint("TOPLEFT", colX + CONTROL_X, nextY)
    minus:SetText("<")

    modeText = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    modeText:SetPoint("LEFT", minus, "RIGHT", 6, 0)
    modeText:SetWidth(VALUE_W)

    local plus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    plus:SetSize(24, 20)
    plus:SetPoint("LEFT", modeText, "RIGHT", 6, 0)
    plus:SetText(">")

    local function Tip(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(L["Route type"], 1, 0.82, 0)
        GameTooltip:AddLine(L[CurrentMode().tip], 1, 1, 1, true)
        GameTooltip:Show()
    end
    local function Change()
        local _, index = CurrentMode()
        ns.db.routeMode = index == 1 and "loop" or nil
        if ns.RouteModeChanged then ns.RouteModeChanged() end
        options:Refresh()
        if GameTooltip:IsOwned(minus) or GameTooltip:IsOwned(plus) then
            Tip(GameTooltip:IsOwned(minus) and minus or plus)
        end
    end
    for _, b in ipairs({ minus, plus }) do
        b:SetScript("OnClick", Change)
        b:SetScript("OnEnter", Tip)
        b:SetScript("OnLeave", GameTooltip_Hide)
    end
    nextY = nextY - 30
end

-- Minimap pin style: < Ring only | Subtle | Normal >, explained in the tooltip
local MINI_STYLES = {
    { code = "ring", name = "Ring only" },
    { code = "subtle", name = "Subtle" },
    { code = "normal", name = "Normal" },
}
local function MiniStyleIndex()
    local code = ns.MiniPinStyle and ns.MiniPinStyle() or "ring"
    for i, s in ipairs(MINI_STYLES) do if s.code == code then return i end end
    return 1
end
local miniStyleText
local function AddMiniStyle()
    local label = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("TOPLEFT", colX + 6, nextY - 4)
    ns.LText(label, "Minimap style")
    fitLabels[#fitLabels + 1] = label

    local minus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    minus:SetSize(24, 20)
    minus:SetPoint("TOPLEFT", colX + CONTROL_X, nextY)
    minus:SetText("<")

    miniStyleText = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    miniStyleText:SetPoint("LEFT", minus, "RIGHT", 6, 0)
    miniStyleText:SetWidth(VALUE_W)

    local plus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    plus:SetSize(24, 20)
    plus:SetPoint("LEFT", miniStyleText, "RIGHT", 6, 0)
    plus:SetText(">")

    local function Tip(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(L["Minimap style"], 1, 0.82, 0)
        GameTooltip:AddLine(L["Ring only: just a coloured ring, no icon. The yellow dot of the game's herb and mineral tracking shows in the middle."], 1, 1, 1, true)
        GameTooltip:AddLine(L["Subtle: a silver ring around a smaller, see-through icon. What the game's herb and mineral tracking shows right now stands out."], 1, 1, 1, true)
        GameTooltip:AddLine(L["The next node of a farm run is always shown with a gold ring."], 0.7, 0.7, 0.7, true)
        GameTooltip:Show()
    end
    local function Change(self)
        -- saved by name, so a choice stays even when the default changes
        local i = MiniStyleIndex() + (self == minus and -1 or 1)
        if i < 1 then i = #MINI_STYLES elseif i > #MINI_STYLES then i = 1 end
        ns.db.miniPinStyle = MINI_STYLES[i].code
        ns.NotifyNodesChanged() -- rebuilds the pins
        options:Refresh()
        if GameTooltip:IsOwned(minus) or GameTooltip:IsOwned(plus) then Tip(GameTooltip:IsOwned(minus) and minus or plus) end
    end
    minus:SetScript("OnClick", Change)
    plus:SetScript("OnClick", Change)
    for _, b in ipairs({ minus, plus }) do
        b:SetScript("OnEnter", Tip)
        b:SetScript("OnLeave", GameTooltip_Hide)
    end
    nextY = nextY - 30
end

-- The minimap's shape, for the place of the herbs/minerals button (v0.1.21
-- T5): < Auto | Round | Square >. Auto saves nothing.
local SHAPES = {
    { name = "Auto" },
    { code = "round", name = "Round" },
    { code = "square", name = "Square" },
}
local SHAPE_W = 80
local shapeText
local function ShapeIndex()
    local code = ns.db and ns.db.minimapShape
    for i, s in ipairs(SHAPES) do if s.code == code then return i end end
    return 1
end

-- World map pin style: < Normal | Ring >
local worldStyleText
local function AddWorldStyle()
    local label = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("TOPLEFT", colX + 6, nextY - 4)
    ns.LText(label, "World map style")
    fitLabels[#fitLabels + 1] = label

    local minus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    minus:SetSize(24, 20)
    minus:SetPoint("TOPLEFT", colX + CONTROL_X, nextY)
    minus:SetText("<")

    worldStyleText = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    worldStyleText:SetPoint("LEFT", minus, "RIGHT", 6, 0)
    worldStyleText:SetWidth(VALUE_W)

    local plus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    plus:SetSize(24, 20)
    plus:SetPoint("LEFT", worldStyleText, "RIGHT", 6, 0)
    plus:SetText(">")

    local function Tip(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(L["World map style"], 1, 0.82, 0)
        GameTooltip:AddLine(L["Ring: each icon sits in a thin silver ring, like on the minimap."], 1, 1, 1, true)
        GameTooltip:Show()
    end
    local function Change()
        -- ring is the default (nil); "normal" has to be chosen
        ns.db.worldPinStyle = ns.RingedWorldMap() and "normal" or nil
        ns.NotifyNodesChanged() -- rebuilds the pins
        options:Refresh()
        if GameTooltip:IsOwned(minus) or GameTooltip:IsOwned(plus) then Tip(GameTooltip:IsOwned(minus) and minus or plus) end
    end
    minus:SetScript("OnClick", Change)
    plus:SetScript("OnClick", Change)
    for _, b in ipairs({ minus, plus }) do
        b:SetScript("OnEnter", Tip)
        b:SetScript("OnLeave", GameTooltip_Hide)
    end
    nextY = nextY - 30
end

-- Questing mode radius: < 75 yd >  (50, 75, 100)
local questRadiusText
local function AddQuestRadius()
    local holder = ControlHolder() -- (on Leveling since 0.2.2: its rows flow)
    local label = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    if holder then
        label:SetPoint("TOPLEFT", holder, "TOPLEFT", 6, -4)
    else
        label:SetPoint("TOPLEFT", colX + 6, nextY - 4)
    end
    ns.LText(label, "Questing radius")
    fitLabels[#fitLabels + 1] = label

    local minus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    minus:SetSize(24, 20)
    if holder then
        minus:SetPoint("TOPLEFT", holder, "TOPLEFT", CONTROL_X, 0)
    else
        minus:SetPoint("TOPLEFT", colX + CONTROL_X, nextY)
    end
    minus:SetText("<")

    questRadiusText = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    questRadiusText:SetPoint("LEFT", minus, "RIGHT", 6, 0)
    questRadiusText:SetWidth(VALUE_W)

    local plus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    plus:SetSize(24, 20)
    plus:SetPoint("LEFT", questRadiusText, "RIGHT", 6, 0)
    plus:SetText(">")

    local function Tip(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(L["Questing radius"], 1, 0.82, 0)
        GameTooltip:AddLine(L["How far around you the questing mode lights nodes you can gather."], 1, 1, 1, true)
        GameTooltip:Show()
    end
    local function Change(delta)
        local list, i = ns.QUEST_RADII or { 50, 75, 100 }, 2
        for k, r in ipairs(list) do if r == (ns.QuestRadius and ns.QuestRadius() or 75) then i = k end end
        i = math.max(1, math.min(#list, i + delta))
        ns.db.questRadius = list[i] ~= 75 and list[i] or nil -- 75 is the default
        if ns.UpdateQuestRings then ns.UpdateQuestRings() end
        options:Refresh()
    end
    minus:SetScript("OnClick", function() Change(-1) end)
    plus:SetScript("OnClick", function() Change(1) end)
    for _, b in ipairs({ minus, plus }) do
        b:SetScript("OnEnter", Tip)
        b:SetScript("OnLeave", GameTooltip_Hide)
    end
    nextY = nextY - 30
end

-- Minimap opacity: - 60% +  (steps of 10%, 20% .. 100%)
local miniAlphaText
local function AddMiniAlpha()
    local label = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("TOPLEFT", colX + 6, nextY - 4)
    ns.LText(label, "Minimap opacity")
    fitLabels[#fitLabels + 1] = label

    local minus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    minus:SetSize(24, 20)
    minus:SetPoint("TOPLEFT", colX + CONTROL_X, nextY)
    minus:SetText("-")

    miniAlphaText = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    miniAlphaText:SetPoint("LEFT", minus, "RIGHT", 6, 0)
    miniAlphaText:SetWidth(VALUE_W)

    local plus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    plus:SetSize(24, 20)
    plus:SetPoint("LEFT", miniAlphaText, "RIGHT", 6, 0)
    plus:SetText("+")

    local function Tip(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(L["Minimap opacity"], 1, 0.82, 0)
        GameTooltip:AddLine(L["How visible Gathercraft's pins on the minimap are. Lower: what the game's tracking shows right now stands out more."], 1, 1, 1, true)
        GameTooltip:AddLine(L["The next node of a farm run is always shown with a gold ring."], 0.7, 0.7, 0.7, true)
        GameTooltip:Show()
    end
    local function Change(delta)
        local pct = math.floor((ns.db.miniPinAlpha or 1) * 100 + 0.5) + delta
        pct = math.max(20, math.min(100, pct))
        ns.db.miniPinAlpha = pct < 100 and pct / 100 or nil
        ns.NotifyNodesChanged() -- rebuilds the pins
        options:Refresh()
    end
    minus:SetScript("OnClick", function() Change(-10) end)
    plus:SetScript("OnClick", function() Change(10) end)
    for _, b in ipairs({ minus, plus }) do
        b:SetScript("OnEnter", Tip)
        b:SetScript("OnLeave", GameTooltip_Hide)
    end
    nextY = nextY - 30
end

-- A row < value > of a few named choices (0.2.2: the tooltip rows of Map &
-- minimap). list: { { code = ..., name = "..." }, ... }, the first is the
-- default; get() returns the code now, set(code) saves it; lines: the keys
-- of the explanation in its tooltip.
local choiceRows = {} -- each shows its value (Refresh)
local function AddChoice(labelKey, list, get, set, lines)
    local label = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("TOPLEFT", colX + 6, nextY - 4)
    ns.LText(label, labelKey)
    fitLabels[#fitLabels + 1] = label

    local minus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    minus:SetSize(24, 20)
    minus:SetPoint("TOPLEFT", colX + CONTROL_X, nextY)
    minus:SetText("<")

    local value = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    value:SetPoint("LEFT", minus, "RIGHT", 6, 0)
    value:SetWidth(VALUE_W)

    local plus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    plus:SetSize(24, 20)
    plus:SetPoint("LEFT", value, "RIGHT", 6, 0)
    plus:SetText(">")

    local function Index()
        local code = get()
        for i, c in ipairs(list) do if c.code == code then return i end end
        return 1
    end
    local function Tip(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(L[labelKey], 1, 0.82, 0)
        for _, key in ipairs(lines) do GameTooltip:AddLine(L[key], 1, 1, 1, true) end
        GameTooltip:Show()
    end
    local function Change(self)
        local i = Index() + (self == minus and -1 or 1)
        if i < 1 then i = #list elseif i > #list then i = 1 end
        set(list[i].code)
        options:Refresh()
        if GameTooltip:IsOwned(minus) or GameTooltip:IsOwned(plus) then Tip(GameTooltip:IsOwned(minus) and minus or plus) end
    end
    minus:SetScript("OnClick", Change)
    plus:SetScript("OnClick", Change)
    for _, b in ipairs({ minus, plus }) do
        b:SetScript("OnEnter", Tip)
        b:SetScript("OnLeave", GameTooltip_Hide)
    end
    choiceRows[#choiceRows + 1] = function() value:SetText(L[list[Index()].name]) end
    nextY = nextY - 30
end

-- World map pins: their tooltip < Always | With Shift > (0.2.2 P1, Pins.lua)
local WORLD_TIPS = {
    { name = "Always" },
    { code = "shift", name = "With Shift" },
}
local function AddWorldTip()
    AddChoice("World map tooltip", WORLD_TIPS,
        function() return ns.db.worldPinTip == "shift" and "shift" or nil end,
        function(code)
            ns.db.worldPinTip = code
            if ns.WorldPinTipChanged then ns.WorldPinTipChanged() end
        end,
        { "With Shift: the pins let the mouse through to what lies below them, such as quest symbols. Hold Shift to point at a pin." })
end

-- Our minimap tooltip: < Always | With Shift | Never > (0.2.2 P1, Core.lua)
local MINI_TIPS = {
    { name = "Always" },
    { code = "shift", name = "With Shift" },
    { code = "never", name = "Never" },
}
local function AddMiniTip()
    AddChoice("Minimap tooltip", MINI_TIPS,
        function()
            local mode = ns.db.miniPinTip
            return (mode == "shift" or mode == "never") and mode or nil
        end,
        function(code)
            ns.db.miniPinTip = code
            if ns.UpdateMinimapTooltip then ns.UpdateMinimapTooltip() end
        end,
        { "With Shift: Gathercraft's tooltip on the minimap shows only while you hold Shift. Never: it does not show.",
          "Learning the nodes you point at works with every setting." })
end

-- Route line look: a color swatch (click: next, right-click: back) and < style >
local lineSwatch, lineStyleText
local function Cycle(list, code, delta)
    local index = 1
    for i, e in ipairs(list) do
        if e.code == code then index = i end
    end
    return list[(index - 1 + delta) % #list + 1].code
end
-- Route line length: < Whole route | Next 10 points | Off >, both maps.
-- Not chosen: by route type (Smart: next 10, Loop: whole route).
local LINE_LENGTHS = {
    { code = "all", name = "Whole route" },
    { code = "next10", name = "Next 10 points" },
    { code = "off", name = "Off" },
}
local lineLengthText
local function LineLengthIndex()
    local code = ns.RouteLineLength and ns.RouteLineLength() or "next10"
    for i, e in ipairs(LINE_LENGTHS) do if e.code == code then return i end end
    return 2
end
local function AddLineLength()
    local label = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("TOPLEFT", colX + 6, nextY - 4)
    ns.LText(label, "Route line shows")
    fitLabels[#fitLabels + 1] = label

    local minus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    minus:SetSize(24, 20)
    minus:SetPoint("TOPLEFT", colX + CONTROL_X, nextY)
    minus:SetText("<")

    lineLengthText = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    lineLengthText:SetPoint("LEFT", minus, "RIGHT", 6, 0)
    lineLengthText:SetWidth(VALUE_W)
    lineLengthText:SetWordWrap(false)

    local plus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    plus:SetSize(24, 20)
    plus:SetPoint("LEFT", lineLengthText, "RIGHT", 6, 0)
    plus:SetText(">")

    local function Tip(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(L["Route line shows"], 1, 0.82, 0)
        GameTooltip:AddLine(L["On the world map and the minimap. Until you choose: Smart routes show the next 10 points, loops the whole round."], 1, 1, 1, true)
        GameTooltip:Show()
    end
    local function Change(self)
        local i = LineLengthIndex() + (self == minus and -1 or 1)
        if i < 1 then i = #LINE_LENGTHS elseif i > #LINE_LENGTHS then i = 1 end
        ns.db.routeLineLength = LINE_LENGTHS[i].code
        if ns.RedrawRouteLine then ns.RedrawRouteLine() end
        options:Refresh()
        if GameTooltip:IsOwned(minus) or GameTooltip:IsOwned(plus) then Tip(GameTooltip:IsOwned(minus) and minus or plus) end
    end
    for _, b in ipairs({ minus, plus }) do
        b:SetScript("OnClick", Change)
        b:SetScript("OnEnter", Tip)
        b:SetScript("OnLeave", GameTooltip_Hide)
    end
    nextY = nextY - 30
end

local function AddRouteLineLook()
    local label = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("TOPLEFT", colX + 6, nextY - 4)
    ns.LText(label, "Route line")
    fitLabels[#fitLabels + 1] = label

    lineSwatch = CreateFrame("Button", nil, page, "BackdropTemplate")
    lineSwatch:SetSize(20, 20)
    lineSwatch:SetBackdrop({ edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 8,
        insets = { left = 2, right = 2, top = 2, bottom = 2 } })
    lineSwatch.tex = lineSwatch:CreateTexture(nil, "ARTWORK")
    lineSwatch.tex:SetPoint("TOPLEFT", 3, -3)
    lineSwatch.tex:SetPoint("BOTTOMRIGHT", -3, 3)
    lineSwatch.tex:SetColorTexture(1, 1, 1)
    lineSwatch:RegisterForClicks("LeftButtonUp", "RightButtonUp")

    local minus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    minus:SetSize(24, 20)
    minus:SetPoint("TOPLEFT", colX + CONTROL_X, nextY)
    minus:SetText("<")
    lineStyleText = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    lineStyleText:SetPoint("LEFT", minus, "RIGHT", 6, 0)
    lineStyleText:SetWidth(VALUE_W)
    local plus = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    plus:SetSize(24, 20)
    plus:SetPoint("LEFT", lineStyleText, "RIGHT", 6, 0)
    plus:SetText(">")
    lineSwatch:SetPoint("LEFT", plus, "RIGHT", 12, 0)

    local function Changed()
        if ns.RedrawRouteLine then ns.RedrawRouteLine() end
        options:Refresh()
    end
    lineSwatch:SetScript("OnClick", function(self, button)
        ns.db.routeLineColor = Cycle(ns.ROUTE_LINE_COLORS, ns.RouteLineColor().code, button == "RightButton" and -1 or 1)
        Changed()
        if GameTooltip:IsOwned(self) then self:GetScript("OnEnter")(self) end
    end)
    lineSwatch:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(L["Route line color"], 1, 0.82, 0)
        GameTooltip:AddLine(L[ns.RouteLineColor().name], 1, 1, 1)
        GameTooltip:AddLine(L["Click: next color, right-click: back"], 0.7, 0.7, 0.7, true)
        GameTooltip:Show()
    end)
    lineSwatch:SetScript("OnLeave", GameTooltip_Hide)
    minus:SetScript("OnClick", function()
        ns.db.routeLineStyle = Cycle(ns.ROUTE_LINE_STYLES, ns.RouteLineStyle().code, -1)
        Changed()
    end)
    plus:SetScript("OnClick", function()
        ns.db.routeLineStyle = Cycle(ns.ROUTE_LINE_STYLES, ns.RouteLineStyle().code, 1)
        Changed()
    end)
    nextY = nextY - 30
end

function options:Refresh()
    FitLabels()
    UpdateSyncStatus()
    for _, cb in ipairs(controls) do
        cb:SetChecked(cb.get())
        if cb.dim then
            -- ((t2a) a switch that does nothing while another one is off: dimmed, not to be clicked)
            local off = cb.dim()
            cb:SetAlpha(off and 0.4 or 1)
            if cb.label then cb.label:SetAlpha(off and 0.4 or 1) end
            if cb.SetEnabled then cb:SetEnabled(not off) end
        end
    end
    if arriveText and ns.ArriveDistance then
        arriveText:SetText(ns.ArriveDistance() .. L[" yd"])
    end
    if searchText and ns.SearchRange then
        searchText:SetText(ns.SearchRange() .. L[" yd"])
    end
    if lineSwatch and ns.RouteLineColor then
        local rgb = ns.RouteLineColor().rgb
        lineSwatch.tex:SetColorTexture(rgb[1], rgb[2], rgb[3])
        lineStyleText:SetText(L[ns.RouteLineStyle().name])
    end
    if goalText then
        goalText:SetText(L[CurrentGoal().name])
    end
    if modeText then
        modeText:SetText(L[CurrentMode().name])
    end
    if lineLengthText then
        lineLengthText:SetText(L[LINE_LENGTHS[LineLengthIndex()].name])
    end
    if miniStyleText then
        miniStyleText:SetText(L[MINI_STYLES[MiniStyleIndex()].name])
    end
    if shapeText then
        shapeText:SetText(L[SHAPES[ShapeIndex()].name])
    end
    if worldStyleText then
        worldStyleText:SetText(L[ns.RingedWorldMap() and "Ring" or "Normal"])
    end
    if questRadiusText then
        questRadiusText:SetText((L["%d yd"]):format(ns.QuestRadius and ns.QuestRadius() or 75))
    end
    if miniAlphaText then
        miniAlphaText:SetText(("%d%%"):format(math.floor((ns.db.miniPinAlpha or 1) * 100 + 0.5)))
    end
    if pinSizeText then
        pinSizeText:SetText(tostring(ns.db.pinSize or PIN_SIZE_DEFAULT))
    end
    for _, show in ipairs(choiceRows) do show() end
    if languageText then
        local name = ns.db.language or "auto"
        for _, lang in ipairs(ns.LANGUAGES) do
            if lang.code == name then name = lang.code == "auto" and L[lang.name] or lang.name end
        end
        languageText:SetText(name)
    end
    -- also after a language change (that calls Refresh)
    for _, p in pairs(sectionPages) do Reflow(p) end
end
options:SetScript("OnShow", options.Refresh)

-- Sharing section: what happened so far (so you see that it works)
syncStatus = nil
UpdateSyncStatus = function()
    if not (syncStatus and ns.SyncSummary and ns.db and ns.db.sync) then return end
    if not ns.db.sync.enabled then
        syncStatus:SetText(L["Sharing is off."])
        return
    end
    local peers, received, waiting, joined = ns.SyncSummary()
    local lines = {
        (L["Gathercraft players seen in the last hour: %d"]):format(peers),
        (L["Spots received this session: %d"]):format(received),
        (L["Received from other players: %d spots (%d new)"]):format(ns.SyncCounts and ns.SyncCounts() or 0,
            ns.SyncCounts and select(2, ns.SyncCounts()) or 0),
        -- a public spot needs this many different players (guild and friends count at once)
        (L["Waiting for confirmation by %d different players: %d"]):format(ns.SYNC_CONFIRMATIONS or 3, waiting),
    }
    if ns.db.sync.public and not joined then
        lines[#lines + 1] = "|cffff8040" .. L["Not in the sharing channel yet (it is joined up to 30 seconds after login)."] .. "|r"
    end
    syncStatus:SetText(table.concat(lines, "\n"))
end

local function Build()
    Section("map")
    AddCheck("Show nodes on the world map",
        function() return not ns.db.worldPinsHidden end,
        function(on)
            -- (0.2.6: the same switch as the key, the button on the world map and /gcr worldpins - Pins.lua)
            if ns.SetWorldPins then
                ns.SetWorldPins(on)
            else
                ns.db.worldPinsHidden = not on or nil
                ns.NotifyNodesChanged()
            end
        end)
    AddCheck("Show nodes on the minimap",
        function() return not ns.db.miniPinsHidden end,
        function(on)
            ns.db.miniPinsHidden = not on or nil
            ns.NotifyNodesChanged()
        end)
    AddCheck("Show chests",
        function() return not ns.db.chestsHidden end,
        function(on)
            ns.db.chestsHidden = not on or nil
            ns.NotifyNodesChanged()
        end)
    AddCheck("Hide zones and materials unticked in the Zones tab",
        function() return ns.db.mapFollowsZones end,
        function(on)
            ns.db.mapFollowsZones = on or nil
            ns.NotifyNodesChanged()
        end)
    AddCheck("Only show nodes my professions can gather",
        function() return not ns.db.allGatherPins end,
        function(on)
            ns.db.allGatherPins = not on or nil
            ns.NotifyNodesChanged()
        end)
    AddCheck("Learn nodes you point at on the minimap",
        function() return not ns.db.minimapLearnOff end,
        function(on) ns.db.minimapLearnOff = not on or nil end)
    AddHint("Hover a herb or vein on the minimap: Gathercraft remembers the spot.")
    nextY = nextY - 4
    AddWorldStyle()
    AddMiniStyle()
    AddMiniAlpha()
    AddPinSize()
    AddWorldTip() -- (0.2.2 P1)
    AddMiniTip()

    Section("runs")
    AddRouteMode()
    AddRouteGoal()
    nextY = nextY - 4
    -- v0.1.19 (Q6): during farm runs and the questing mode (Fishing.lua)
    AddCheck("Mark the node you walk towards (one at a time)",
        function() return ns.db.gatherMark end,
        function(on)
            ns.db.gatherMark = on or nil
            if not on then ns.db.gatherKey = nil end -- the key needs the mark
            if ns.UpdateGatherHelp then ns.UpdateGatherHelp("option") end
        end)
    AddCheck("Fish key gathers the marked node",
        function() return ns.db.gatherKey end,
        function(on)
            ns.db.gatherKey = on or nil
            if on then ns.db.gatherMark = true end -- it needs the mark
            if ns.UpdateGatherHelp then ns.UpdateGatherHelp("option") end
        end)
    AddCheck("Show Gathercraft arrow during farm runs",
        function() return not ns.db.arrowHidden end,
        function(on)
            ns.db.arrowHidden = not on
            if ns.UpdateArrow then ns.UpdateArrow() end
            if ns.RouteArrowChanged then ns.RouteArrowChanged() end
        end)
    AddCheck("Show a summary when a run ends",
        function() return not ns.db.summaryOff end,
        function(on) ns.db.summaryOff = not on end)
    AddCheck("Hide the run window",
        function() return ns.db.runPanelHidden end,
        function(on) ns.db.runPanelHidden = on or nil end)
    AddHint("Stop: right-click the minimap button or /gcr stop. Skip: /gcr skip or a key binding.")
    nextY = nextY - 4
    AddArrive()
    -- (0.2.6-luft1; concept "Luftlinie" F2 §5) the legend of the line, as the two switches' tooltip: what faint
    -- means, and that only the way to the next target is checked
    AddCheck("Show route line",
        function() return not ns.db.routeLineHidden end,
        function(on)
            if (not ns.db.routeLineHidden) ~= on then ns.ToggleRouteLine("world") end
        end,
        { "Faint: estimated course or unconfirmed direction.",
          "Beyond the next target: preview, not checked." })
    AddCheck("Route line on the minimap",
        function() return not ns.db.routeLineMiniHidden end,
        function(on)
            if (not ns.db.routeLineMiniHidden) ~= on then ns.ToggleRouteLine("mini") end
        end,
        { "Faint: estimated course or unconfirmed direction.",
          "Beyond the next target: preview, not checked." })
    AddLineLength()
    nextY = nextY - 4
    AddRouteLineLook()

    Section("level", true) -- (long translations: rows flow)
    AddCheck("Color pins by skill-up chance",
        function() return not ns.db.skillColorsOff end,
        function(on)
            ns.db.skillColorsOff = not on or nil
            ns.NotifyNodesChanged()
        end)
    AddHint("|cffff8040Orange|r every time · |cffffff00yellow|r likely · |cff40ff40green|r sometimes · |cff999999grey|r never · |cffff5555red|r skill too low")
    AddHint("Like at the trainer. Only below skill 300, on pins with a ring (the default map styles).")
    AddCheck("Hide nodes that give no more skill-ups",
        function() return ns.db.hideGreyNodes end,
        function(on)
            ns.db.hideGreyNodes = on or nil
            ns.NotifyNodesChanged()
        end)
    AddHint("Handy while you level - turn it off when you farm for gold.")
    AddCheck("Remind me to visit the trainer (5 points before the end of a rank)",
        function() return not ns.db.trainerRemindOff end,
        function(on) ns.db.trainerRemindOff = not on end)
    -- v0.1.19: nearby nodes you can gather get a gold ring (Quest.lua). Here
    -- since 0.2.2 (Sven, 21.11.2026): Map & minimap makes room for the
    -- tooltip choices.
    AddCheck("Questing mode",
        function() return ns.QuestModeOn and ns.QuestModeOn() end,
        function(on) if ns.SetQuestMode then ns.SetQuestMode(on) end end)
    AddQuestRadius()
    AddCheck("Arrow to the nearest gold ring",
        function() return ns.db.questArrow end,
        function(on)
            ns.db.questArrow = on or nil
            if ns.UpdateArrow then ns.UpdateArrow() end
        end)

    Section("sync")
    AddCheck("Share nodes with other players",
        function() return ns.db.sync and ns.db.sync.enabled end,
        function(on) ns.SyncCommand(on and "on" or "off"); ns.WaysSync.Refresh() end)
    -- (0.2.4 a16: one line in every language - this page has fixed rows; the old text ran over the next row)
    -- (0.2.5 a10: not "only" - with the ways' sync your ridden ways can be shared too)
    AddHint("Node spots are shared, minimap spots once you harvest them.")
    AddCheck("Public channel (off = guild and friends only)",
        function() return ns.db.sync and ns.db.sync.public end,
        function(on)
            if ns.db.sync.public ~= on then ns.SyncCommand("public"); ns.WaysSync.Refresh() end
        end)
    AddCheck("Tell me in chat when spots of other players arrive",
        function() return (ns.db.sync and ns.db.sync.announceOn) == true end,
        function(on)
            -- (turning it off also throws away a line that waits: Sync.lua)
            ns.SyncSetAnnounce(on)
        end)
    -- (v0.1.22 W7) not shared at all - it stands here because this page has
    -- the room: Farm runs and General are full to the last row
    AddHeader("Paths")
    AddCheck("Record the paths I ride",
        function() return ns.PathsEnabled ~= nil and ns.PathsEnabled() end,
        function(on) if ns.PathsSetEnabled then ns.PathsSetEnabled(on) end end)
    -- (0.2.5 a10, Codex' check of the merge, M1) what the paths are for; whether they go to other players is the
    -- switch "Share ridden ways" and its tooltip's
    AddHint("Your ridden paths make the route line follow real ways.")
    -- (0.2.4 S1) The route line's head and the arrow follow the paths you rode
    -- (Ways.lua). On unless turned off (Sven, 22.11.2026); saved as
    -- routeWaysOff = true when off - that name stays when the switch moves.
    -- It stands here for now, under the paths it uses: Farm runs is full to
    -- the last row (436 of 440 px); with the new pages of 0.3 it goes there.
    -- Off, the way shown is gone in the same frame (Ways.lua) and the line
    -- is drawn as before.
    -- (0.2.4 a16, Sven 27.11.) One short line under it - its three lines lay
    -- over each other on this page of fixed rows; they are its tooltip now,
    -- the height warning with them.
    AddCheck("Route line and arrow follow your ridden paths",
        function() return not ns.db.routeWaysOff end,
        function(on)
            ns.db.routeWaysOff = not on or nil
            if ns.WaysOptionChanged then ns.WaysOptionChanged() end
            -- (0.2.6-terrain2) the terrain's loader follows this switch too (Terrain.lua)
            if ns.TerrainOptionChanged then ns.TerrainOptionChanged() end
        end,
        { "Uses the ways you have ridden yourself. Gaps between them are guessed.",
          "Shared ways that are let in are used too.",
          "The run window shows the guessed share, without the first and last yards (always straight).",
          "Without height, a way may cross under a bridge or into a cave." })
    AddHint("Gaps are guessed. The run window shows the guessed share.")
    -- (0.2.4 a16, Sven 27.11.) The donation of the ways (0.2.3) is back here,
    -- under the paths it gives: on Fishing (a6) it was in the way. With the
    -- one line above, this page goes down to 432 of 440 px.
    local donationY = nextY
    AddCheck("Donation hint in chat",
        function() return not ns.db.waysDonationHintOff end,
        function(on) ns.WaysDonationHintSet(on) end)
    local share = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    share:SetSize(240, 24)
    share:SetPoint("TOPLEFT", colX + 6, nextY)
    ns.LText(share, "Share my ways...")
    share:SetScript("OnClick", function() ns.OpenWaysDonation() end)
    share:SetShown(ns.WaysDonationLink() ~= nil)
    page:HookScript("OnShow", function() share:SetShown(ns.WaysDonationLink() ~= nil) end)
    nextY = nextY - 28
    -- (0.2.5 S4a-1; the merge of the release 0.2.4, 28.11.2026) The two switches of the ways' sharing stand to the
    -- right of the donation's two rows - a second column at 264 px (the button ends at 246, the longest label of the switch at 250): the page has no row
    -- left for them (432 of 440 px, see above), and the release's rows stay where they are. Their explanations
    -- are in their tooltips.
    local function WaysCheck(label, detail, field)
        local cb = AddCheck(label, function() return ns.WaysSync.State()[field] end,
            function(on) ns.WaysSync.Set(field, on) end)
        cb:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(L[detail], nil, nil, nil, nil, true)
            GameTooltip:Show()
        end)
        cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    local afterDonation = nextY
    nextY, colX = donationY, 264
    WaysCheck("Share ridden ways", "Shares the ways you rode on earlier days with other Gathercraft players. A pseudonymous sender code is stored with them, and players in the channel can see which character sends. Turn off to stop sharing.", "share")
    WaysCheck("Use shared ways", "Use ways reported by at least two other characters. Reports can be wrong. Your own ways take priority.", "use")
    nextY, colX = afterDonation, 0
    -- what sharing did so far, kept up to date while the section is open
    nextY = nextY - 10
    AddHeader("Right now")
    syncStatus = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    syncStatus:SetPoint("TOPLEFT", colX + 6, nextY)
    syncStatus:SetPoint("RIGHT", page, "RIGHT", 0, 0)
    syncStatus:SetJustifyH("LEFT")
    nextY = nextY - 76 -- four lines and the channel note
    local statusElapsed = 0
    page:SetScript("OnUpdate", function(_, elapsed)
        statusElapsed = statusElapsed + elapsed
        if statusElapsed < 2 then return end
        statusElapsed = 0
        UpdateSyncStatus()
    end)

    Section("alerts")
    AddHeader("Rares")
    AddCheck("Alert when a rare shows up (sound + warning)",
        function() return ns.db.rareAlert ~= false end,
        function(on) ns.db.rareAlert = on end)
    AddCheck("Announcer shouts \"RARE!\"",
        function() return ns.db.rareAnnouncer ~= false end,
        function(on) ns.db.rareAnnouncer = on end)
    AddCheck("Also play the raid warning sound",
        function() return ns.db.rareSound end,
        function(on) ns.db.rareSound = on end)
    nextY = nextY - 6
    AddHeader("Prices")
    AddCheck("Price alerts in chat (hot items you gather)",
        function() return ns.db.priceAlerts ~= false end,
        function(on) ns.db.priceAlerts = on end)
    AddCheck("Gathercraft info in item tooltips",
        function() return ns.db.tooltipPrices ~= false end,
        function(on)
            ns.db.tooltipPrices = on
            -- off: nothing is shown and nothing is built for it; on: built again
            if ns.ItemTooltipSetEnabled then ns.ItemTooltipSetEnabled(on) end
        end)
    AddHint("Prices, the last 14 days, spawn points and recipes. Hold Shift for more.")
    -- (v0.1.23 P5) Prices.lua: at most once in the server's 15 minutes
    AddCheck("Scan the auction house automatically when I open it",
        function() return not ns.db.autoScanOff end,
        function(on) ns.db.autoScanOff = not on or nil end)
    -- (0.2.3 P4) the search range of the farm runs, and its ring on the minimap
    -- (off by default): here for now, see AddSearchRange
    nextY = nextY - 6
    AddHeader("Farm runs")
    AddSearchRange()
    AddCheck("Show the search range on the minimap during farm runs",
        function() return ns.db.searchRing end,
        function(on)
            ns.db.searchRing = on or nil
            if ns.SearchRangeCheck then ns.SearchRangeCheck() end
        end)
    -- (0.2.6 T1, Gelände) On unless turned off; saved as routeTerrainOff = true when off. Since 0.2.6-terrain2 the
    -- terrain's loader follows it (off: nothing unpacked, Terrain.lua). (T2) The stretches of the way that are only
    -- estimated go round steep slopes and deep water with it (Ways.lua): switched, what the terrain shows comes or
    -- goes at once. Here under Farm runs, as the search range: the run pages are full (Farm runs 436, Sharing 432 of
    -- 440 px) - (T2, Nachtrag 1) also for the row under "Route line and arrow follow your ridden paths", where it
    -- belongs: a row is 26 px, that page has 8 left, in every language. So it stays here and is dimmed and cannot
    -- be clicked while that switch is off - without it nothing is searched.
    AddCheck("Route around terrain (estimated)",
        function() return not ns.db.routeTerrainOff end,
        function(on)
            ns.db.routeTerrainOff = not on or nil
            -- (the loader first: off, the squares go; on, the zone is asked for - then what S1 shows)
            if ns.TerrainOptionChanged then ns.TerrainOptionChanged() end
            if ns.WaysTerrainChanged then ns.WaysTerrainChanged() end
        end).dim = function() return ns.db.routeWaysOff == true end

    Section("fishing", true) -- (a line under each switch: rows flow)
    AddCheck("Fish key applies a lure when the pole has none",
        function() return ns.db.fishLure ~= false end,
        function(on) ns.db.fishLure = on end)
    AddHint("One press puts a lure from your bags on the pole, the next one casts.")
    AddCheck("Hide the fishing window",
        function() return ns.db.fishPanelHidden end,
        function(on) ns.db.fishPanelHidden = on or nil end)
    AddHint("The small window with your catch and gold per hour while you fish. The catch is counted all the same.")
    AddCheck("Mark my bobber",
        function() return ns.db.fishMarkBobber ~= false end,
        function(on) ns.db.fishMarkBobber = on end)
    AddHint("The game's own icon above your bobber while your line is out. Afterwards your setting is back.")
    AddCheck("Louder bobber splash while fishing",
        function() return ns.db.fishLoudSplash end,
        function(on) ns.db.fishLoudSplash = on or nil end)
    AddHint("Sound effects at full volume, music and ambience quiet, while your line is out. Afterwards your volumes are back.")
    -- (the donation of the ways stood here from 0.2.4 a6 to a15: it is on Sharing again, Sven 27.11.2026)

    Section("general")
    AddHeader("Language")
    AddLanguage()
    AddHeader("Other") -- (no gap above since 0.1.19: room for the skinning log)
    AddCheck("Minimap button",
        function() return not ns.db.minimapHidden end,
        function(on)
            ns.db.minimapHidden = not on
            ns.UpdateMinimapButton()
        end)
    -- here since 0.1.19 (Sven, 08.11.): Map & minimap makes room for the questing mode
    AddCheck("Herbs / minerals switch button",
        function() return not ns.db.trackButtonHidden end,
        function(on)
            ns.db.trackButtonHidden = not on or nil
            if ns.UpdateTrackButton then ns.UpdateTrackButton() end
        end)
    AddHint("Next to the minimap, when you know both: one click switches your tracking.", 2) -- (0.2.6-karte1: two lines' room)
    do
        local macro = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
        macro:SetSize(180, 22)
        macro:SetPoint("TOPLEFT", colX + 30, nextY)
        -- the minimap's shape, for the button's place (v0.1.21 T5): on the
        -- same row, right of the macro button - the page has no row to spare
        local more = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
        more:SetSize(24, 20)
        more:SetPoint("TOPRIGHT", page, "TOPRIGHT", 0, nextY - 1)
        more:SetText(">")
        more.gcShapeStep = 1
        shapeText = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        shapeText:SetPoint("RIGHT", more, "LEFT", -6, 0)
        shapeText:SetWidth(SHAPE_W)
        shapeText.gcShapeValue = true
        local less = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
        less:SetSize(24, 20)
        less:SetPoint("RIGHT", shapeText, "LEFT", -6, 0)
        less:SetText("<")
        less.gcShapeStep = -1
        local shapeLabel = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        shapeLabel:SetPoint("LEFT", macro, "RIGHT", 10, 0)
        shapeLabel:SetPoint("RIGHT", less, "LEFT", -6, 0)
        shapeLabel:SetJustifyH("RIGHT")
        if shapeLabel.SetWordWrap then shapeLabel:SetWordWrap(false) end
        ns.LText(shapeLabel, "Minimap shape")
        local function ShapeTip(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(L["Minimap shape"], 1, 0.82, 0)
            GameTooltip:AddLine(L["Where the herbs/minerals button sits. Auto: round, unless your UI addon tells Gathercraft another shape. Pick Square if the button sits inside a square minimap."], 1, 1, 1, true)
            GameTooltip:Show()
        end
        local function ShapeChange(self)
            local i = ShapeIndex() + self.gcShapeStep
            if i < 1 then i = #SHAPES elseif i > #SHAPES then i = 1 end
            ns.db.minimapShape = SHAPES[i].code
            if ns.UpdateTrackButton then ns.UpdateTrackButton() end -- (in a fight: after it)
            options:Refresh()
        end
        for _, b in ipairs({ less, more }) do
            b:SetScript("OnClick", ShapeChange)
            b:SetScript("OnEnter", ShapeTip)
            b:SetScript("OnLeave", GameTooltip_Hide)
        end
        ns.LText(macro, "Put it on an action bar")
        FitButton(macro, 180) -- (0.2.6-karte1: frFR, esES, itIT, ruRU are longer; the shape's label gives way)
        macro:SetScript("OnClick", function() if ns.TrackMacro then ns.TrackMacro() end end)
        macro:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(L["Put it on an action bar"], 1, 0.82, 0)
            GameTooltip:AddLine(L["Creates the macro \"GC Tracking\" and puts it on your cursor. Works with the button hidden too."], 1, 1, 1, true)
            GameTooltip:Show()
        end)
        macro:SetScript("OnLeave", GameTooltip_Hide)
        nextY = nextY - 28
    end
    -- (v0.1.23 P3) a switch of the farm runs - it stands here because their
    -- page is full to the last row, and this one has room since the fishing
    -- switches have a page of their own
    AddCheck("Ping when I reach a route point",
        function() return not ns.db.routePingOff end,
        function(on) ns.db.routePingOff = not on or nil end)
    AddCheck("Record crafting skill-ups (helps improve the skill plan)",
        function() return not ns.db.craftLogOff end,
        function(on)
            ns.db.craftLogOff = not on or nil
            if ns.CraftLogBreak then ns.CraftLogBreak() end -- nothing open lives on past the switch
        end)
    AddCheck("Record skinning (helps build skinning areas)",
        function() return not ns.db.skinLogOff end,
        function(on) ns.db.skinLogOff = not on or nil end)
    AddCheck("Debug output (chat tab \"Gathercraft\")",
        function() return ns.db.debug end,
        function(on)
            ns.db.debug = on
            if ns.ShowDebugTab then ns.ShowDebugTab() end
        end)

    usedHeight[page.key] = -nextY
    ShowSection(ns.db.optionsSection)

    -- footer: key bindings and credits, below a thin line
    local line = options:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(1, 0.82, 0, 0.25)
    line:SetHeight(1)
    line:SetPoint("BOTTOMLEFT", 16, 52)
    line:SetPoint("BOTTOMRIGHT", -16, 52)

    -- (0.2.6-karte1, Sven's live test of m3: frFR - the key line lay over the credits, the credits' end was cut off by
    -- the Discord button.) Each line stays one line (a longer one is cut, "..."), the key line ends before the button,
    -- the button stands above a credits line of a larger font too
    local discord = CreateFrame("Button", nil, options, "UIPanelButtonTemplate")
    discord:SetSize(110, 22)
    discord:SetPoint("BOTTOMRIGHT", -16, 29)
    discord:SetText("Discord")
    discord:SetScript("OnClick", function() ns.ShowDiscord() end)

    local keys = options:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    keys:SetPoint("BOTTOMLEFT", 16, 32)
    keys:SetPoint("BOTTOMRIGHT", discord, "BOTTOMLEFT", -8, 3)
    keys:SetJustifyH("LEFT")
    keys:SetWordWrap(false)
    ns.LText(keys, "Key bindings: Esc > Options > Keybindings > AddOns > Gathercraft")

    local credits = options:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    credits:SetPoint("BOTTOMLEFT", 16, 14)
    credits:SetPoint("BOTTOMRIGHT", -16, 14)
    credits:SetJustifyH("LEFT")
    credits:SetWordWrap(false)
    ns.LText(credits, "Gathercraft by pheenixlawl · GPLv3  ·  Data: Questie, SkillUp Forever (cjber)  ·  Map pins: HereBeDragons")
end

-- Discord invite: a small popup with the link ready to copy (Ctrl+C)
local DISCORD = "https://discord.gg/Q6kH368qGC"
ns.DISCORD = DISCORD
function ns.ShowDiscord()
    if StaticPopupDialogs and StaticPopup_Show then
        StaticPopupDialogs.GATHERCRAFT_DISCORD = StaticPopupDialogs.GATHERCRAFT_DISCORD or {
            text = "",
            button1 = OKAY or "OK",
            hasEditBox = true,
            editBoxWidth = 260,
            timeout = 0,
            whileDead = true,
            hideOnEscape = true,
            preferredIndex = 3,
            OnShow = function(self)
                local eb = self.editBox or self.EditBox or (self.GetEditBox and self:GetEditBox())
                if eb then
                    eb:SetText(DISCORD)
                    eb:SetFocus()
                    eb:HighlightText()
                end
            end,
            EditBoxOnEnterPressed = function(self) self:GetParent():Hide() end,
            EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
        }
        StaticPopupDialogs.GATHERCRAFT_DISCORD.text = L["Join the Gathercraft Discord – press Ctrl+C to copy the link:"]
        StaticPopup_Show("GATHERCRAFT_DISCORD")
    end
    if ns.Print then ns.Print("Discord: " .. DISCORD) end
end

-- Puts the options into a tab of the main window
ns.EmbedOptions = function(parent)
    options:SetParent(parent)
    options:ClearAllPoints()
    options:SetAllPoints(parent)
    options:SetBackdrop(nil)
    options:SetMovable(false)
    options:SetScript("OnDragStart", nil)
    options:SetScript("OnDragStop", nil)
    options:SetFrameStrata(parent:GetFrameStrata())
    title:Hide()
    close:Hide()
    Layout(-4)
    tDeleteItem(UISpecialFrames, "GathercraftOptions")
    return options
end

local function ToggleOptions()
    options:SetShown(not options:IsShown())
end
-- (0.2.6) the window shows a switch changed elsewhere (the key, the button on the world map, a slash command)
ns.OptionsRefresh = function() if options:IsShown() then options:Refresh() end end
-- (0.2.6) the window open on one of its pages (the button on the world map, right-click: the map's page)
ns.OpenOptionsAt = function(key)
    options:Show()
    ShowSection(key)
    options:Refresh()
end

---------------------------------------------------------------------------
-- Minimap button
---------------------------------------------------------------------------
local ICON = "Interface\\AddOns\\" .. ADDON_NAME .. "\\Media\\IconRound" -- round: fills the minimap button

-- LibDataBroker launcher + LibDBIcon: works with the plain minimap and with
-- ElvUI, minimap button collectors and broker displays like Titan Panel
local LDB = LibStub("LibDataBroker-1.1", true)
local DBIcon = LibStub("LibDBIcon-1.0", true)

local launcher = LDB and LDB:NewDataObject(ADDON_NAME, {
    type = "launcher",
    text = "Gathercraft",
    icon = ICON,
    OnClick = function(_, mouse)
        if mouse == "RightButton" and IsControlKeyDown and IsControlKeyDown() then
            if ns.ToggleQuestMode then ns.ToggleQuestMode() end
        elseif mouse == "RightButton" then
            ToggleRun()
        elseif IsShiftKeyDown() then
            ns.ToggleOptions()
        elseif ns.ToggleMain then
            ns.ToggleMain()
        else
            ns.ToggleZones()
        end
    end,
    OnTooltipShow = function(tooltip)
        tooltip:AddLine("Gathercraft")
        tooltip:AddLine(L["Left-click: open Gathercraft"], 1, 1, 1)
        tooltip:AddLine(ns.run and L["Right-click: stop farm run"] or FishingHidden() and L["Right-click: stop fishing"]
            or L["Right-click: start farm run"], 1, 1, 1)
        tooltip:AddLine(L["Shift-click: options"], 1, 1, 1)
        local quest = ns.QuestModeOn and ns.QuestModeOn()
        tooltip:AddLine(L["Ctrl + right-click: questing mode"] .. " " .. (quest and ("|cff00ff00" .. L["on"] .. "|r")
            or ("|cff999999" .. L["off"] .. "|r")), 1, 1, 1)
        tooltip:AddLine(L["Drag: move button"], 0.6, 0.6, 0.6)
    end,
})

local registered = false
local function UpdateMinimapButton()
    if not (launcher and DBIcon) then return end
    local db = ns.db
    if not db.minimap then
        -- take over the settings of the old self-made button
        db.minimap = { hide = db.minimapHidden or false, minimapPos = db.minimapAngle and (db.minimapAngle % 360) or 220 }
    end
    db.minimap.hide = db.minimapHidden or false
    if not registered then
        DBIcon:Register(ADDON_NAME, launcher, db.minimap)
        registered = true
        -- a bit bigger than the default so the round emblem fills the ring
        if DBIcon.SetButtonIcon then
            DBIcon:SetButtonIcon(ADDON_NAME, ICON, 22, "CENTER", 0, 0)
        end
    end
    if db.minimap.hide then DBIcon:Hide(ADDON_NAME) else DBIcon:Show(ADDON_NAME) end
end

---------------------------------------------------------------------------
-- Key bindings (see Bindings.xml)
---------------------------------------------------------------------------
BINDING_HEADER_GATHERCRAFT = "Gathercraft"
local function BindingNames()
    BINDING_NAME_GATHERCRAFT_TOGGLERUN = L["Start / stop farm run"]
    BINDING_NAME_GATHERCRAFT_SKIP = L["Skip current node (empty)"]
    BINDING_NAME_GATHERCRAFT_ZONES = L["Zones and materials window"]
    BINDING_NAME_GATHERCRAFT_QUEST = L["Questing mode on / off"]
    BINDING_NAME_GATHERCRAFT_WORLDPINS = L["Show / hide nodes on the world map"]
end
BindingNames()
table.insert(ns.languageListeners, BindingNames)

function Gathercraft_ToggleRun() ToggleRun() end
function Gathercraft_Skip() ns.SkipNode() end
function Gathercraft_Zones() ns.ToggleZones() end
-- (0.2.6) nodes on the world map on / off - the option "Show nodes on the world map" (Pins.lua)
function Gathercraft_WorldPins() if ns.SetWorldPins then ns.SetWorldPins() end end

---------------------------------------------------------------------------
-- Init
---------------------------------------------------------------------------
local loader = CreateFrame("Frame")
loader:RegisterEvent("PLAYER_LOGIN")
loader:SetScript("OnEvent", function()
    Build()
    UpdateMinimapButton()
end)

ns.ToggleOptions = ns.ToggleOptions or ToggleOptions
ns.UpdateMinimapButton = UpdateMinimapButton
