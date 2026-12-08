local ADDON_NAME, ns = ...
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })

---------------------------------------------------------------------------
-- First start, updates and the end of a farm run
--   Welcome     : once after a fresh install, three steps to get going
--                 (/gcr welcome shows it again)
--   What's new  : a small window once after an update, with a box "Coming
--                 next" below (/gcr news or /gcr whatsnew shows it again)
--   Run summary : when a farm run ends, what it brought - shared in guild
--                 or party chat only when you click the button
---------------------------------------------------------------------------
local MEDIA = "Interface\\AddOns\\" .. ADDON_NAME .. "\\Media\\"
local TITLE_FONT = "Fonts\\MORPHEUS.TTF"
local GOLD = { 1, 0.82, 0.30 }
local SUMMARY_MIN_SECONDS = 120 -- shorter runs (a quick try) get no summary
local SUMMARY_MIN_NODES = 1

-- Highlights per version, one line each (translated in Locales)
local WHATS_NEW = {
    ["0.1.13"] = "A skill plan with a material list (Crafting tab), a summary at the end of every farm run, and right-click farms the zone you are in.",
    ["0.1.14"] = "While you level, pins show in the trainer colour what they do for your skill (Options, page Leveling).",
    ["0.1.15"] = "Fishing: each catch is counted once – catches per hour and gold per hour were doubled before. Gathering: a herb or ore you gather right after a spell on a target (a buff, a heal, an attack) is recorded again – it was dropped before.",
    ["0.1.16"] = "Pins now show only what your professions can gather (switch it off in Options, Map & minimap). Right-click without a gathering profession tells you what to do. Gathering spells are learned more carefully, and shared finds wait 7 days for confirmation. Fixed a flood of Lua errors when casting spells in dungeons or combat. Prices now show the cheapest offer, and fresh data comes first.",
    ["0.1.17"] = "Run and fishing windows fold into one line or hide. Minimap pins are a plain ring by default, with the route line below them. Fishing marks your bobber and ends with a summary. Crafting sorts by any column.",
    ["0.1.18"] = "Skill plan: correct material amounts – crafted intermediates and all bags now counted. Sharing shows how many spots other players sent you.",
    ["0.1.19"] = "Questing mode: no route, no window – nearby nodes you can gather get a gold ring (Ctrl + right-click on the minimap button, or /gcr quest). The herbs/minerals switch is now under Options, General.",
    ["0.1.20"] = "The herbs/minerals button now sits on the edge of a square minimap too. Craft log: a Create All series counts as one block when it is clear; no green threshold is made up any more.",
    ["0.1.21"] = "Questing mode: nodes at one spot share one ring, none on a spot just harvested; thinner rings; a much lighter search. The Fish key that gathers no longer blocks fishing there: it gathers only while a node is marked. Craft log: Create All ended by moving keeps its series. New in Options, General: Minimap shape.",
    ["0.1.22"] = "Sharing: Gathercraft answers a question about a zone only when it knows clearly more. Long answers come from at most three players (up to six where some players get their own messages back late); very short answers can still come from a few more. New: it notes which ways you ride - only on this computer, nothing is sent; routes will use it later (Options, Sharing: Record the paths I ride; /gcr paths).",
    ["0.1.23"] = "Only nodes near you get a minimap pin now - less work for the game while you move. The auction house scan starts when you open the window (Options, Rares & prices). The skill plan reads your profession skill from the game itself; where that fails, opening the profession window once still does it. New: Options, Fishing - and a switch for the ping at route points (Options, General).",
    ["0.2.0"] = "The skill plan is rebuilt: have / need for every material, the chance and the crafts for each step, the nearest trainer or recipe vendor with a waypoint. New: Farm for plan starts a farm run for what your plan still needs, Where to farm lists the zones. Item tooltips of herbs, ores and reagents show the auction price and its last 14 days; hold Shift for the zone with the most spots and what uses it.",
    ["0.2.1"] = "Gathercraft windows such as the skill plan stay open over a loading screen, and the minimap tooltip sits below the game's. The shipped spots of Riverglades, Mount Hyjal and Zephras Isle no longer leave your map after 21 days. Quest objects are no longer recorded as herbs or ore.",
    ["0.2.2"] = "Lighter on the game while you farm: the route line no longer piles up world map pins, and map and minimap pins are only updated where they show. New in Options, Map & minimap: World map tooltip and Minimap tooltip - show them only with Shift, or not at all on the minimap.",
    ["0.2.3"] = "Share your ridden ways: /gcr shareways turns them into text you can send through a short form - nothing is sent by itself. Also new: smoother farm runs, your best runs per zone in the run summary, and a light-blue ring when the next node of a run is within search range.",
    ["0.2.4"] = "The route line and the arrow of a farm run follow the ways you have ridden, as a smooth line (switch: Options, Sharing, Paths). The fishing key no longer gets stuck on a lure you can't use yet. After login, the sync channel waits for General or another zone channel before it joins.",
    ["0.2.6"] = "Shared ways guide your route: ways two other characters reported fill the gaps between your own. Routes around steep slopes and deep water where no ridden way is known (estimated, drawn faint). The world map opens without freezing, and one key switches its nodes.",
    ["0.2.7"] = "Your ways are shared smartly: new information goes first, ways already reported by two other characters can follow in a second pass. Room for 60,000 of your own path pieces instead of 30,000, and chat tells you when old ones are deleted. Fewer double pins where the Questie data and a node you know meet.",
    -- (0.2.8, prepared 08.12.2026) PLATZHALTER linie7: the route line on the world map leads this entry - a line
    -- instead of dots, its width Thin line / Line / Thick line under Options, Farm routes. Written, with its nine
    -- translations, when the line is released and merged; until then the TOC does not say 0.2.8 (a test holds that).
    ["0.2.8"] = "Shared ways are stored more fairly: room for 60,000 path pieces from other players instead of 30,000. When that is full, ways you have ridden yourself make room first, then the zone that holds the most - before, zones with a low number kept almost nothing. /gcr perf on shows where a route's new plan takes its time.",
}

-- What comes next (Sven, 08.11.2026): only what is really planned, no dates;
-- one key in Locales, changed with each release
-- (0.2.4: the three points the README's "Next up" leads with)
local COMING_NEXT = "Whole route around terrain · Bridges and buildings · Planning around water"
local FEEDBACK = "Ideas or bugs? Tell us on CurseForge or Discord."

local function Version()
    if C_AddOns and C_AddOns.GetAddOnMetadata then
        return C_AddOns.GetAddOnMetadata(ADDON_NAME, "Version")
    end
    return GetAddOnMetadata and GetAddOnMetadata(ADDON_NAME, "Version")
end

---------------------------------------------------------------------------
-- A small window in the look of the main window
---------------------------------------------------------------------------
local function Card(name, width, height)
    local f = CreateFrame("Frame", name, UIParent, "BackdropTemplate")
    f:SetSize(width, height)
    f:SetPoint("CENTER", 0, 120)
    f:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Gold-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 11, top = 11, bottom = 11 },
    })
    f:SetBackdropColor(0.10, 0.08, 0.07, 0.97)
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:Hide()
    tinsert(UISpecialFrames, name)

    local glow = f:CreateTexture(nil, "BACKGROUND", nil, 1)
    glow:SetPoint("TOPLEFT", 12, -12)
    glow:SetPoint("TOPRIGHT", -12, -12)
    glow:SetHeight(64)
    glow:SetColorTexture(1, 1, 1, 1)
    if not (CreateColor and pcall(glow.SetGradient, glow, "VERTICAL",
            CreateColor(0.05, 0.02, 0.01, 0), CreateColor(0.45, 0.13, 0.04, 0.55))) then
        glow:SetColorTexture(0.45, 0.13, 0.04, 0.2)
    end

    local emblem = f:CreateTexture(nil, "OVERLAY")
    emblem:SetSize(64, 64)
    emblem:SetPoint("TOPLEFT", -12, 12)
    emblem:SetTexture(MEDIA .. "Icon")

    f.title = f:CreateFontString(nil, "OVERLAY")
    f.title:SetFont(TITLE_FONT, 22, "OUTLINE")
    f.title:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
    f.title:SetShadowColor(0, 0, 0, 1)
    f.title:SetShadowOffset(2, -2)
    f.title:SetPoint("TOPLEFT", 60, -20)

    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -6, -6)
    return f
end

ns.MakeCard = Card

---------------------------------------------------------------------------
-- Open over a loading screen (0.2.1 A4)
--   Our windows close with Escape: their names are in UISpecialFrames (the
--   cards above, the main window, the farm-for-plan windows). The game closes
--   every window of that list after each loading screen as well (UIParent,
--   PLAYER_ENTERING_WORLD: CloseAllWindows) - a hearthstone closed the skill
--   plan (Sven, live 20.11.2026). Not meant: a window of ours that was open
--   when the loading screen began is shown again right after it. Escape
--   still closes them; one closed before the loading screen stays closed.
--   Once per loading screen (0.2.1 B2): at the first moment after the game's
--   closing - LOADING_SCREEN_DISABLED after PLAYER_ENTERING_WORLD (all its
--   handlers are done by then), or one frame after PLAYER_ENTERING_WORLD (a
--   client without that event, or one sending it first), whichever comes
--   first. Then this loading screen is done: a window you close after that
--   stays closed (Codex, round 1: closed in between, it opened again).
---------------------------------------------------------------------------
local loading -- while a loading screen runs: { frames = the windows open when it began, entered = PLAYER_ENTERING_WORLD came }
local function ShowAgain(this)
    if loading ~= this then return end -- shown again already (or a newer loading screen began)
    loading = nil
    for _, f in ipairs(this.frames) do
        if not f:IsShown() then f:Show() end
    end
end
local loadingWatch = CreateFrame("Frame")
for _, event in ipairs({ "PLAYER_LEAVING_WORLD", "LOADING_SCREEN_ENABLED", "PLAYER_ENTERING_WORLD", "LOADING_SCREEN_DISABLED" }) do
    pcall(loadingWatch.RegisterEvent, loadingWatch, event) -- (an event this client doesn't know is left out)
end
loadingWatch:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LEAVING_WORLD" or event == "LOADING_SCREEN_ENABLED" then
        if loading and not loading.entered then return end -- (both come for one loading screen: the first one counts)
        local frames = {}
        for _, name in ipairs(UISpecialFrames or {}) do
            local f = type(name) == "string" and name:find("^Gathercraft") and _G[name]
            if f and f.IsShown and f:IsShown() then frames[#frames + 1] = f end
        end
        loading = { frames = frames }
        return
    end
    local this = loading
    if not this then return end
    if event == "PLAYER_ENTERING_WORLD" then
        if this.entered then return end
        this.entered = true
        -- after every handler of this event (the game closes them in its own)
        C_Timer.After(0, function() ShowAgain(this) end)
    elseif this.entered then
        ShowAgain(this) -- LOADING_SCREEN_DISABLED after PLAYER_ENTERING_WORLD
    end
end)

local function Button(parent, text, width)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width, 24)
    ns.LText(b, text)
    return b
end

---------------------------------------------------------------------------
-- Welcome
---------------------------------------------------------------------------
local STEPS = {
    { icon = "Interface\\Icons\\INV_Misc_Map_01", title = "Your map is ready",
      text = "15,000+ herb and ore spots are already on your map and minimap. The Zones tab picks what you see." },
    { icon = "Interface\\Icons\\Ability_Mount_RidingHorse", title = "Start a farm run",
      text = "Click the emblem at your minimap: Farm run - Herbs, Ores or both. Ride to the gold ring; the route plans itself." },
    { icon = "Interface\\Icons\\INV_Misc_Spyglass_02", title = "Point at the minimap",
      text = "Hover a herb or vein your tracking shows on the minimap: Gathercraft learns the spot without riding there." },
}

local welcome
local function BuildWelcome()
    welcome = Card("GathercraftWelcome", 470, 370)
    ns.LText(welcome.title, "Welcome to Gathercraft")
    local tag = welcome:CreateFontString(nil, "OVERLAY")
    tag:SetFont(TITLE_FONT, 13, "")
    tag:SetTextColor(0.85, 0.78, 0.62)
    tag:SetPoint("TOPLEFT", welcome.title, "BOTTOMLEFT", 2, -2)
    ns.LText(tag, "Gather  ·  Route  ·  Profit")

    local y = -84
    for _, step in ipairs(STEPS) do
        local icon = welcome:CreateTexture(nil, "ARTWORK")
        icon:SetSize(36, 36)
        icon:SetPoint("TOPLEFT", 26, y)
        icon:SetTexture(step.icon)
        local head = welcome:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        head:SetPoint("TOPLEFT", icon, "TOPRIGHT", 12, 0)
        head:SetJustifyH("LEFT")
        ns.LText(head, step.title)
        local text = welcome:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        text:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -4)
        text:SetWidth(360)
        text:SetJustifyH("LEFT")
        ns.LText(text, step.text)
        y = y - 72
    end

    local share = welcome:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    share:SetPoint("BOTTOMLEFT", 26, 52)
    share:SetWidth(420)
    share:SetJustifyH("LEFT")
    ns.LText(share, "Sharing is on: spots you harvest help other Gathercraft players, and theirs help you (Options - Sharing).")

    local open = Button(welcome, "Open Gathercraft", 150)
    open:SetPoint("BOTTOMRIGHT", welcome, "BOTTOM", -6, 20)
    open:SetScript("OnClick", function()
        welcome:Hide()
        local main = _G.GathercraftMain
        if ns.ToggleMain and not (main and main:IsShown()) then ns.ToggleMain("overview") end
    end)
    local ok = Button(welcome, "Got it", 150)
    ok:SetPoint("BOTTOMLEFT", welcome, "BOTTOM", 6, 20)
    ok:SetScript("OnClick", function() welcome:Hide() end)
    welcome:SetScript("OnHide", function() ns.db.welcomeSeen = true end)
end

local function ShowWelcome()
    if not welcome then BuildWelcome() end
    welcome:Show()
end
ns.ShowWelcome = ShowWelcome

---------------------------------------------------------------------------
-- What's new (v0.1.19, Q5): what this version brings, and below it, set
-- apart, what comes next. The window grows with its texts (long
-- translations).
---------------------------------------------------------------------------
local NEWS_W = 470
local news
local function BuildNews()
    news = Card("GathercraftWhatsNew", NEWS_W, 300)
    news.body = news:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    news.body:SetPoint("TOPLEFT", 26, -70)
    news.body:SetWidth(NEWS_W - 52)
    news.body:SetJustifyH("LEFT")
    local box = CreateFrame("Frame", nil, news, "BackdropTemplate")
    box:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        edgeSize = 10,
        insets = { left = 2, right = 2, top = 2, bottom = 2 },
    })
    box:SetBackdropColor(0.16, 0.12, 0.08, 0.9)
    box:SetBackdropBorderColor(GOLD[1], GOLD[2], GOLD[3], 0.6)
    box:SetWidth(NEWS_W - 40)
    news.box = box
    box.head = box:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    box.head:SetPoint("TOPLEFT", 12, -10)
    box.line = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    box.line:SetPoint("TOPLEFT", box.head, "BOTTOMLEFT", 0, -5)
    box.line:SetWidth(NEWS_W - 64)
    box.line:SetJustifyH("LEFT")
    box.feedback = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    box.feedback:SetWidth(NEWS_W - 64)
    box.feedback:SetJustifyH("LEFT")
    local ok = Button(news, "Got it", 150)
    ok:SetPoint("BOTTOM", news, "BOTTOM", 0, 20)
    ok:SetScript("OnClick", function() news:Hide() end)
    news.ok = ok
end

-- the heights follow the texts (the language may have changed)
local function LayoutNews()
    local box = news.box
    local bodyH = math.max(14, news.body:GetStringHeight() or 14)
    local lineH = math.max(12, box.line:GetStringHeight() or 12)
    local feedH = math.max(12, box.feedback:GetStringHeight() or 12)
    box.feedback:ClearAllPoints()
    box.feedback:SetPoint("TOPLEFT", box.line, "BOTTOMLEFT", 0, -8)
    local boxH = 10 + 16 + 5 + lineH + 8 + feedH + 12
    local boxTop = 70 + bodyH + 16
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", news, "TOPLEFT", 20, -boxTop)
    box:SetHeight(boxH)
    news:SetHeight(boxTop + boxH + 16 + 24 + 20)
end

local function ShowNews(v, text)
    if not news then BuildNews() end
    news.title:SetText((L["What's new in %s"]):format(v))
    news.body:SetText(L[text])
    news.box.head:SetText(L["Coming next"])
    news.box.line:SetText(L[COMING_NEXT])
    news.box.feedback:SetText(L[FEEDBACK])
    LayoutNews()
    news:Show()
end

local function WhatsNew(always)
    local v = Version()
    local text = v and WHATS_NEW[v]
    if text then
        ShowNews(v, text)
    elseif always then
        ns.Print(L["All changes: Gathercraft's page on CurseForge (Changelog)."])
    end
end
ns.WhatsNew = WhatsNew

---------------------------------------------------------------------------
-- Run summary
---------------------------------------------------------------------------
local summary, cells, cellLabels, subLine, perHourLine, bestLine, noteLine, shareGuild, shareParty
local lastSummary

-- Money as plain text: chat messages can't carry the coin icons
local function PlainMoney(copper)
    copper = math.floor((copper or 0) + 0.5)
    local g, s = math.floor(copper / 10000), math.floor(copper % 10000 / 100)
    if g > 0 then return ("%dg %ds"):format(g, s) end
    return ("%ds %dc"):format(s, copper % 100)
end

local function Duration(seconds)
    local e = math.floor(seconds)
    if e >= 3600 then
        return ("%d:%02d:%02d"):format(math.floor(e / 3600), math.floor(e % 3600 / 60), e % 60)
    end
    return ("%d:%02d"):format(math.floor(e / 60), e % 60)
end

local function ShareText(s)
    local hours = math.max(s.elapsed / 3600, 1 / 60)
    local line = s.kind == "fish" and L["[Gathercraft] Fishing: %d catches in %s (%d per hour, %s per hour, +%d skill)"]
        or L["[Gathercraft] Farm run: %d nodes in %s (%d per hour, %s per hour, +%d skill)"]
    local text = line:format(
        s.nodes, Duration(s.elapsed), math.floor(s.nodes / hours + 0.5), PlainMoney(s.value / hours), s.skill)
    if s.zoneName then text = text .. " - " .. s.zoneName end
    return (text:gsub("|", ""))
end

-- your own group or raid, not a battleground's
local HOME = LE_PARTY_CATEGORY_HOME
local function InGroup() return IsInGroup and IsInGroup(HOME) end
local function InRaid() return IsInRaid and IsInRaid(HOME) end

local function Share(chatType)
    if not lastSummary then return end
    if chatType == "GUILD" and not (IsInGuild and IsInGuild()) then return end
    if chatType ~= "GUILD" then
        if not InGroup() then return end
        chatType = InRaid() and "RAID" or "PARTY"
    end
    local text = ShareText(lastSummary)
    if C_ChatInfo and C_ChatInfo.SendChatMessage then
        C_ChatInfo.SendChatMessage(text, chatType)
    else
        ---@diagnostic disable-next-line: deprecated -- clients without C_ChatInfo.SendChatMessage
        SendChatMessage(text, chatType)
    end
    summary:Hide()
end

local function BuildSummary()
    summary = Card("GathercraftRunSummary", 430, 264)
    ns.LText(summary.title, "Farm run done")
    subLine = summary:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    subLine:SetPoint("TOPLEFT", summary.title, "BOTTOMLEFT", 2, -4)
    subLine:SetWidth(330)
    subLine:SetJustifyH("LEFT")
    subLine:SetWordWrap(false)

    cells, cellLabels = {}, {}
    for i, label in ipairs({ "gathered", "per hour", "worth", "skill" }) do
        local value = summary:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
        value:SetPoint("TOP", summary, "TOPLEFT", 20 + (i - 0.5) * 97, -86)
        local text = summary:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        text:SetPoint("TOP", value, "BOTTOM", 0, -2)
        ns.LText(text, label)
        cells[i], cellLabels[i] = value, text
    end
    perHourLine = summary:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    perHourLine:SetPoint("TOP", summary, "TOP", 0, -140)
    -- (0.2.3 P3) your best run here, and how this one stands - this computer only, never shared
    bestLine = summary:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    bestLine:SetPoint("TOP", perHourLine, "BOTTOM", 0, -8)
    bestLine:SetWidth(390)
    bestLine:SetWordWrap(true)
    noteLine = summary:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    noteLine:SetPoint("TOP", bestLine, "BOTTOM", 0, -3)
    noteLine:SetWidth(390)
    noteLine:SetWordWrap(true)

    shareGuild = Button(summary, "Share in guild", 124)
    shareGuild:SetPoint("BOTTOMLEFT", 22, 20)
    shareGuild:SetScript("OnClick", function() Share("GUILD") end)
    shareParty = Button(summary, "Share in group", 124)
    shareParty:SetPoint("LEFT", shareGuild, "RIGHT", 6, 0)
    shareParty:SetScript("OnClick", function() Share("PARTY") end)
    local close = Button(summary, "Close", 110)
    close:SetPoint("BOTTOMRIGHT", -22, 20)
    close:SetScript("OnClick", function() summary:Hide() end)
    for _, b in ipairs({ shareGuild, shareParty }) do
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(L["Posts this line in chat:"], 1, 0.82, 0)
            GameTooltip:AddLine(lastSummary and ShareText(lastSummary) or "", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", GameTooltip_Hide)
    end
end

-- (0.2.3 P3) the lines about your best runs here, from s.best (RunHistory.lua):
-- the best line ("Your best of the last 20 runs here (Gold), each on its own:
-- 120 nodes per hour, 15g per hour", or "First counted run here.") and the
-- notes (a new best, a run too short to count, this run's gold per hour from
-- known prices only). Nothing for a fishing session. (P3 R1, Codex: the best
-- values are the ones the history keeps - nodes and gold per hour each its own
-- best, not one run; a best gold per hour from a run with a price unknown is
-- "at least", apart from this run's own note.)
local GOAL_LABELS = { skill = "Skill-ups", gold = "Gold", nodes = "Nodes", plan = "Plan" }
local function BestLines(s)
    local b = s.best
    if not b or s.kind == "fish" then return end
    local function Gold(copper) return ns.Money and ns.Money(copper, true) or PlainMoney(copper) end
    local best, notes = nil, {}
    if b.first then
        best = L["First counted run here."]
    elseif b.nodes then
        local text = (b.goldUnknown or 0) > 0
            and L["Your best of the last %d runs here (%s), each on its own: %d nodes per hour, at least %s per hour (some prices unknown)"]
            or L["Your best of the last %d runs here (%s), each on its own: %d nodes per hour, %s per hour"]
        best = text:format(b.keep or ns.RUN_HISTORY_KEEP or 20, L[GOAL_LABELS[b.goal] or "Nodes"], math.floor(b.nodes + 0.5), Gold(b.gold or 0))
    end
    if b.newBest then notes[#notes + 1] = L["New personal best here!"] end
    if not b.counted then notes[#notes + 1] = (L["Not counted for your best runs: under %d minutes of riding."]):format(b.minutes or 10) end
    if (b.unknown or 0) > 0 then notes[#notes + 1] = (L["Gold per hour from known prices only (%d nodes without one)."]):format(b.unknown) end
    return best, #notes > 0 and table.concat(notes, " ") or nil
end
ns.RunSummaryBestLines = BestLines -- (the tests)

-- s = { label, zoneName, elapsed, nodes, value, valueSource, skill, kind, best }
-- kind "fish": a fishing session (nodes = catches)
local function ShowRunSummary(s)
    if not s or ns.db.summaryOff then return end
    if s.elapsed < SUMMARY_MIN_SECONDS or s.nodes < SUMMARY_MIN_NODES then return end
    if not summary then BuildSummary() end
    lastSummary = s
    local fish = s.kind == "fish"
    ns.LText(summary.title, fish and "Fishing done" or "Farm run done")
    ns.LText(cellLabels[1], fish and "caught" or "gathered")
    local hours = math.max(s.elapsed / 3600, 1 / 60)
    local parts = {}
    if s.label then parts[#parts + 1] = s.label end
    if s.zoneName then parts[#parts + 1] = s.zoneName end
    parts[#parts + 1] = Duration(s.elapsed)
    subLine:SetText(table.concat(parts, "  ·  "))
    cells[1]:SetText(s.nodes)
    cells[2]:SetText(math.floor(s.nodes / hours + 0.5))
    cells[3]:SetText(ns.Money and ns.Money(s.value, true) or PlainMoney(s.value))
    cells[4]:SetText((L["|cff55ff55+%d|r"]):format(s.skill))
    perHourLine:SetText((s.valueSource == "vendor" and L["%s per hour (vendor price)"] or L["%s per hour"]):format(
        ns.Money and ns.Money(s.value / hours, true) or PlainMoney(s.value / hours)))
    local best, notes = BestLines(s)
    bestLine:SetText(best or "")
    noteLine:SetText(notes or "")
    if IsInGuild and IsInGuild() then shareGuild:Enable() else shareGuild:Disable() end
    if InGroup() then shareParty:Enable() else shareParty:Disable() end
    summary:Show()
end
ns.ShowRunSummary = ShowRunSummary
ns.ShareRunSummary = Share

---------------------------------------------------------------------------
-- Login
---------------------------------------------------------------------------
-- new player: the welcome; after an update: one line about what's new
local function OnLogin()
    local db = ns.db
    if not db then return end
    local v = Version()
    if ns.freshInstall and not db.welcomeSeen then
        ShowWelcome()
    else
        db.welcomeSeen = true
        -- (0.2.8) once after an update - not after a test build of the same version (0.2.8-a1, 0.2.8-linie7
        -- before 0.2.8): whoever ran it has seen what is new
        local last = db.lastVersion
        local testBuild = v and type(last) == "string" and last:sub(1, #v + 1) == v .. "-"
        if v and last ~= v and not testBuild then WhatsNew() end
    end
    db.lastVersion = v
end
ns.WelcomeOnLogin = OnLogin

local loader = CreateFrame("Frame")
loader:RegisterEvent("PLAYER_LOGIN")
loader:SetScript("OnEvent", function()
    C_Timer.After(5, OnLogin)
end)
