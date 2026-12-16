local ADDON_NAME, ns = ...
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })

---------------------------------------------------------------------------
-- One-button fishing
--   Bind ONE key ("Fish" under Keybindings > AddOns > Gathercraft).
--   Every key press does exactly one thing, chosen out of combat:
--     1. no fishing pole in hand  -> equip the pole from your bags
--     2. no lure on the pole      -> apply the best lure from your bags
--     3. otherwise                -> cast Fishing
--     4. while the line is out    -> the same key interacts with the bobber
--   Nothing happens without a key press: this only picks the action.
---------------------------------------------------------------------------
local BUTTON_NAME = "GathercraftFishButton"
local BINDING = "CLICK " .. BUTTON_NAME .. ":LeftButton"
local FISHING_SPELLS = { 131474, 7620, 7731, 7732, 18248 } -- newest first
local POLE_CLASS, POLE_SUBCLASS = 2, 20 -- Weapon / Fishing Pole
-- Lures, best first: item ID -> bonus; (0.2.4 a19) skill = the Fishing skill it needs - the own rank, without the
-- pole's or a lure's bonus: the game asks that one
local LURES = {
    { id = 6533, bonus = 100, skill = 100 }, -- Aquadynamic Fish Attractor
    { id = 6811, bonus = 50, skill = 50 },   -- Aquadynamic Fish Lens
    { id = 7307, bonus = 75, skill = 100 },  -- Flesh Eating Worm
    { id = 6532, bonus = 75, skill = 100 },  -- Bright Baubles
    { id = 6530, bonus = 50, skill = 50 },   -- Nightcrawlers
    { id = 6529, bonus = 25, skill = 0 },    -- Shiny Bauble
}

local button = CreateFrame("Button", BUTTON_NAME, UIParent, "SecureActionButtonTemplate")
button:RegisterForClicks("AnyUp", "AnyDown")
button:Hide()

local owner = CreateFrame("Frame") -- holds the temporary "reel in" binding
local lineOut = false

-- Does the player know this spell? IsPlayerSpell works in Forever (Ketho's
-- tools call it deprecated: newer clients moved it to C_SpellBook)
local function PlayerKnows(id)
    ---@diagnostic disable-next-line: deprecated
    if IsPlayerSpell then return IsPlayerSpell(id) and true or false end
    if C_SpellBook and C_SpellBook.IsSpellKnown then
        local ok, known = pcall(C_SpellBook.IsSpellKnown, id)
        return ok and known and true or false
    end
    return false
end

local function FishingSpell()
    for _, id in ipairs(FISHING_SPELLS) do
        if PlayerKnows(id) then return id end
    end
end

local function SpellName(id)
    if C_Spell and C_Spell.GetSpellName then return ns.Readable(C_Spell.GetSpellName(id), "spell name") end
    return GetSpellInfo and ns.Readable((GetSpellInfo(id)), "spell name")
end

local function IsPole(itemID)
    if not itemID then return false end
    local _, _, _, _, _, classID, subClassID = C_Item.GetItemInfoInstant(itemID)
    return classID == POLE_CLASS and subClassID == POLE_SUBCLASS
end

local function ItemCount(id)
    if C_Item and C_Item.GetItemCount then return C_Item.GetItemCount(id) end
    ---@diagnostic disable-next-line: deprecated -- fallback for clients without the C_ version
    return GetItemCount and GetItemCount(id) or 0
end

-- First fishing pole in the bags
local function PoleInBags()
    local numSlots = C_Container and C_Container.GetContainerNumSlots
    if not numSlots then return end
    for bag = 0, 4 do
        for slot = 1, numSlots(bag) do
            local id = C_Container.GetContainerItemID(bag, slot)
            if IsPole(id) then return id end
        end
    end
end

---------------------------------------------------------------------------
-- (0.2.4 a19; a player on Discord: Fishing 41, Nightcrawlers in the bags -
-- every press tried to put them on, the game said "You can't use that
-- item.", the key never came to the cast) A lure is taken only when the
-- Fishing skill is high enough for it; one too high is passed over - the next
-- one that can be used, else a cast without a lure - and said once a session
-- (only at a press). The skill not readable: no lure is passed over for it.
-- And whatever the table does not know (another value on Forever, any other
-- failure): when two presses in a row tried to put the same lure on and the
-- pole still has none at the next press, (0.2.4 a20, Codex' check of a19,
-- M1) that press is a cast - no other lure is looked for - and the lure step
-- pauses for all lures: two failed tries without a known reason are seldom
-- the one lure's, and the key costs two failed tries at the most. One line a
-- session, at that press. A skill-up lifts the pause (a higher Fishing rank;
-- when it cannot be read, a skill-up line), as do a /reload and a login. No
-- error text is read: only counted. One thing a press, as before.
---------------------------------------------------------------------------
local paused = false              -- (a20) the lure step paused for all lures (two presses did not put one on)
local pausedRank                  -- the Fishing rank when it paused (nil: not readable)
local tried = { id = nil, n = 0 } -- the lure the last presses in a row tried to put on, and how many presses
local told = {}                   -- lure id (or "pause") -> true: its line was said this session
-- (the tests: a new session - what a /reload leaves of it: nothing)
ns.FishKeyReset = function()
    paused, pausedRank, tried.id, tried.n = false, nil, nil, 0
    for k in pairs(told) do told[k] = nil end
end

-- the own Fishing rank (without bonuses), nil when it cannot be read
local function FishingRank()
    if not ns.GetSkill then return end
    local ok, rank = pcall(ns.GetSkill, "fish")
    if ok and type(rank) == "number" and not ns.AnySecret("fishing rank", rank) then return rank end
end

local function LureName(id)
    local name = C_Item and C_Item.GetItemNameByID and ns.Readable(C_Item.GetItemNameByID(id), "lure name")
    if not name and GetItemInfo then name = ns.Readable((GetItemInfo(id)), "lure name") end
    return name or ("item " .. id)
end

local function Tell(id, text, ...)
    if told[id] then return end
    told[id] = true
    ns.Print((L[text]):format(...))
end

-- the best lure in the bags that the Fishing skill is high enough for (not readable: any); and, when there is none,
-- the first lure in the bags the skill is too low for
local function BestLure()
    local rank, tooLow = FishingRank(), nil
    for _, lure in ipairs(LURES) do
        if ItemCount(lure.id) > 0 then
            if not rank or rank >= lure.skill then return lure.id end
            tooLow = tooLow or lure
        end
    end
    return nil, tooLow
end

local function HasLure()
    local hasMainHand = GetWeaponEnchantInfo()
    return hasMainHand
end

-- Picks what the next key press does (out of combat only); `pressed`: at the press itself (PreClick), not at an event
local function Prepare(pressed)
    if InCombatLockdown() then return end
    local mainHand = GetInventoryItemID("player", 16)
    -- (0.2.4 a20, Codex' check of a19, M2) a lure on the pole - seen at any look, an event's too - ends the row of
    -- tries: the one tried did take; when it runs out it is taken again as any other
    if IsPole(mainHand) and HasLure() then tried.id, tried.n = nil, 0 end
    if not IsPole(mainHand) then
        local pole = PoleInBags()
        if pole then
            button:SetAttribute("type", "macro")
            button:SetAttribute("macrotext", "/equip item:" .. pole)
            button.next = "equip pole"
            return
        end
    elseif ns.db.fishLure ~= false and not HasLure() and not paused then
        if pressed and tried.id and tried.n >= 2 then
            -- (0.2.4 a20, M1) two presses in a row tried this lure and the pole still has none: this press casts, and
            -- the lure step pauses for all lures
            paused, pausedRank = true, FishingRank()
            Tell("pause", "Couldn't apply %s - casting without lures until your Fishing skill goes up or you /reload.", LureName(tried.id))
            tried.id, tried.n = nil, 0
        else
            local lure, tooLow = BestLure()
            if lure then
                button:SetAttribute("type", "macro")
                button:SetAttribute("macrotext", "/use item:" .. lure .. "\n/use 16")
                button.next, button.lure = "apply lure", lure
                return
            end
            if pressed and tooLow then
                Tell(tooLow.id, "Fishing %d needed for %s - casting without that lure.", tooLow.skill, LureName(tooLow.id))
            end
        end
    end
    local spell = FishingSpell()
    if spell then
        button:SetAttribute("type", "spell")
        button:SetAttribute("spell", SpellName(spell) or spell)
        button.next = "cast"
    else
        button:SetAttribute("type", nil)
        button.next = nil
    end
end

-- (0.2.4 a20, Codex' check of a19, M3) Whether this flank of a press runs the action. The button is registered for the
-- key-down and the key-up, and PreClick comes at both; the secure action button runs a bound key's action on one of
-- them (Forever's SecureTemplates.lua, SecureActionButton_OnClick): on the key-down when the button's "useOnKeyDown"
-- says so - without it, when ActionButtonUseKeyDown is on - or when it has a "pressAndHoldAction"; else on the key-up.
-- A click without a flank (no `down`): it runs once.
local function RunsAction(down)
    if down == nil then return true end
    local onDown = button:GetAttribute("useOnKeyDown")
    if onDown == nil then
        if GetCVarBool then
            local ok, v = pcall(GetCVarBool, "ActionButtonUseKeyDown")
            onDown = ok and v and true or false
        elseif GetCVar then
            local ok, v = pcall(GetCVar, "ActionButtonUseKeyDown")
            onDown = ok and v == "1"
        end
    end
    if button:GetAttribute("pressAndHoldAction") then onDown = true end
    if down then return onDown and true or false end
    return not onDown
end

button:SetScript("PreClick", function(_, _, down)
    -- (a20) both flanks prepare the attributes; only the one that runs the action decides, counts and says something
    local runs = RunsAction(down)
    if not InCombatLockdown() then
        Prepare(runs)
        -- (0.2.4 a19) the presses in a row that try to put the same lure on; anything else begins anew
        if runs then
            if button.next == "apply lure" then
                if tried.id == button.lure then tried.n = tried.n + 1 else tried.id, tried.n = button.lure, 1 end
            else
                tried.id, tried.n = nil, 0
            end
        end
    end
    if runs and not button.next and not InCombatLockdown() then
        ns.Print(L["You don't know Fishing yet. Visit a fishing trainer first."])
    end
end)

---------------------------------------------------------------------------
-- Line out: the same key interacts with the bobber
---------------------------------------------------------------------------
local function SetReelBinding(on)
    if InCombatLockdown() then return end
    ClearOverrideBindings(owner)
    if not on then return end
    for _, key in ipairs({ GetBindingKey(BINDING) }) do
        SetOverrideBinding(owner, true, key, "INTERACTTARGET")
    end
end

-- While the line is out, the interact key must be able to reach the bobber:
-- by default "interact" only finds things about 10 yards in front of you,
-- the bobber lands further away. We widen it for the cast and put your
-- settings back afterwards.
--   What we changed is kept in the saved variables (ns.db.fishingCVars:
--   name -> { orig = your value, ours = the value we set }) while the line
--   is out. A /reload or logout with the line out: the next login puts
--   your values back. Only a setting that still has our value is put back;
--   one you changed yourself in the meantime stays as you set it (also when
--   you cast again before the line came in: your new value is the one we
--   put back). A value that could not be put back stays in the list, so the
--   next login tries again.
--   Limit: if you set exactly the value we use, nothing tells it apart from
--   ours, and your old value comes back.
--   v0.1.19 (Q6): gathering ("Mark the node you walk towards") uses the same
--   list. Each entry knows who needs it (by: fish, gather); it goes back only
--   when nobody needs it any more, so fishing and gathering never put back
--   each other's values or put one back twice. Login and logout put back
--   everything, as before.
--   A hard crash: the game writes saved variables only on logout and
--   /reload, so after a crash there may be nothing to put back. Then the
--   widened values stay until you set them again (Options > Controls, or
--   /console SoftTargetInteract ...).
local BOBBER_CVARS = { SoftTargetInteractRange = 30, SoftTargetInteractArc = 2 }
-- "Mark my bobber" (Options, on by default): the game's soft-target icon over
-- game objects, so your bobber gets a mark. Put back like the ones above.
local BOBBER_ICON = "SoftTargetIconGameObject"
-- "Louder bobber splash while fishing" (Options, off by default): effects at
-- full volume, music and ambience quieter while the line is out; put back
-- like the settings above. Round values, so the game keeps them exactly.
local SPLASH_LOUD = "1"
local SPLASH_QUIET = 0.1
local SPLASH_QUIETER = { "Sound_MusicVolume", "Sound_AmbienceVolume" }

-- the same setting value ("30" and "30.000" are the same)
local function SameValue(a, b)
    if a == b then return true end
    local x, y = tonumber(a), tonumber(b)
    return x ~= nil and x == y
end

local function SetOurs(saved, name, value, who)
    local before = GetCVar(name)
    if pcall(SetCVar, name, value) and SameValue(GetCVar(name), value) then
        saved[name] = saved[name] or { orig = before, ours = value, by = {} }
        saved[name].by[who] = true
    end
end

-- who needs an entry (entries saved before 0.1.19 were the cast's)
local function By(s)
    s.by = s.by or { fish = true }
    return s.by
end

-- one setting someone needs: still ours -> it needs it too; else set it if
-- the present value is not enough (short: whether to set it)
local function Claim(saved, name, value, who, short)
    local s = saved[name]
    if s and SameValue(GetCVar(name), s.ours) then
        By(s)[who] = true
        return
    end
    if short then SetOurs(saved, name, value, who) end
end

-- v0.1.22 (R1; Sven, 13.11.2026, live: the questing mode switched on in a
-- fight - "[ADDON_ACTION_BLOCKED] AddOn 'Gathercraft' tried to call the
-- protected function 'SetCVar()'"). The game refuses SetCVar in combat, and
-- pcall does not catch that: it is no Lua error. So in combat nothing is set
-- and nothing is put back. What was asked for is kept here - per user the
-- last wish only - and done once at the end of the fight (SettleInteract).
--   owed.fish, owed.gather: "widen" or "restore"; owed.all: put everything
--   back (a /reload or a login in a fight)
local owed = {}
local function Owe(event, who, what)
    owed[who] = what
    ns.Debug(("FISH %s for %s (%s): in combat - no setting is changed now, it follows at the end of the fight"):format(what, who, event))
end

-- debug: one setting of the saved list (what we found, what we kept)
local function DebugEntry(what, event, name, s, now, result)
    ns.Debug(("FISH %s (%s): %s orig %s, ours %s, now %s -> %s"):format(what, event, name,
        tostring(s.orig), tostring(s.ours), tostring(now), result))
end

-- who: "fish" (the line is out, default) or "gather" (Q6)
local function WidenInteract(event, who)
    who = who or "fish"
    if not (GetCVar and SetCVar and ns.db) then return end
    if InCombatLockdown() then return Owe(event, who, "widen") end
    owed[who] = nil
    ns.db.fishingCVars = ns.db.fishingCVars or {}
    local saved = ns.db.fishingCVars
    if not next(saved) then ns.Debug(("FISH start (%s): no entry of an earlier cast"):format(event)) end
    -- cast again before the last one was put back: a setting you changed
    -- since is yours now (it is what we put back, or stays if wide enough)
    for name, s in pairs(saved) do
        local now = GetCVar(name)
        if not SameValue(now, s.ours) then
            DebugEntry("start", event, name, s, now, "changed by you, yours from now on")
            saved[name] = nil
        else
            DebugEntry("start", event, name, s, now, "still ours, kept")
        end
    end
    -- 0 = off, 1 = gamepad only, 2 = keyboard/mouse only, 3 = both:
    -- the keyboard needs 2 or 3
    local mode = GetCVar("SoftTargetInteract")
    Claim(saved, "SoftTargetInteract", "3", who, mode ~= "2" and mode ~= "3")
    for name, value in pairs(BOBBER_CVARS) do
        local current = tonumber(GetCVar(name))
        Claim(saved, name, tostring(value), who, current and current < value)
    end
    -- a client without the setting answers nil: nothing to set or put back.
    -- Gathering always marks: that is what its option is for.
    local icon = (who == "gather" or ns.db.fishMarkBobber ~= false) and GetCVar(BOBBER_ICON)
    if icon then Claim(saved, BOBBER_ICON, "1", who, icon ~= "1") end
    if who == "fish" and ns.db.fishLoudSplash then
        local sfx = tonumber(GetCVar("Sound_SFXVolume"))
        Claim(saved, "Sound_SFXVolume", SPLASH_LOUD, who, sfx and sfx < 1)
        for _, name in ipairs(SPLASH_QUIETER) do
            local v = tonumber(GetCVar(name))
            Claim(saved, name, tostring(SPLASH_QUIET), who, v and v > SPLASH_QUIET)
        end
    end
    if not next(saved) then ns.db.fishingCVars = nil end
end

-- Puts back what we changed (end of the cast, or the next login after a
-- /reload with the line out). A setting you changed meanwhile stays. One
-- that could not be set stays in the list: the next login tries again.
-- who: "fish" or "gather" - only what nobody else needs goes back; nil
-- (login, logout): everything
local function RestoreInteract(event, who)
    if InCombatLockdown() then return Owe(event, who or "all", "restore") end
    if who then owed[who] = nil else owed.fish, owed.gather, owed.all = nil, nil, nil end
    local saved = ns.db and ns.db.fishingCVars
    if not saved then
        ns.Debug(("FISH restore (%s): nothing of ours to put back"):format(event))
        return
    end
    for name, s in pairs(saved) do
        local now = GetCVar(name)
        local by = By(s)
        if who then by[who] = nil end
        if who and next(by) and SameValue(now, s.ours) then
            DebugEntry("restore", event, name, s, now, "still needed (" .. (next(by)) .. "), kept")
        elseif SameValue(now, s.ours) then
            if s.orig == nil or (pcall(SetCVar, name, s.orig) and SameValue(GetCVar(name), s.orig)) then
                DebugEntry("restore", event, name, s, now, "put back")
                saved[name] = nil
            else
                DebugEntry("restore", event, name, s, now, "could not be put back, tried again at the next login")
            end
        else
            DebugEntry("restore", event, name, s, now, "changed by you, left as you set it")
            saved[name] = nil
        end
    end
    if not next(saved) then ns.db.fishingCVars = nil end
end

-- the end of a fight: what was asked for during it, each user's last wish, once
local function SettleInteract(event)
    local all, fish, gather = owed.all, owed.fish, owed.gather
    owed.all, owed.fish, owed.gather = nil, nil, nil
    if all then RestoreInteract(event) end
    for who, what in pairs({ fish = fish, gather = gather }) do
        if what == "widen" then
            WidenInteract(event, who)
        elseif not all then
            RestoreInteract(event, who)
        end
    end
end

---------------------------------------------------------------------------
-- Gathering help (v0.1.19 Q6, Sven 08.11.), both off by default, both only
-- during a farm run or the questing mode:
--   * "Mark the node you walk towards": the game's soft target marks the
--     one node in front of you (hand icon) from further away - the same four
--     settings as for the bobber, kept and put back by the list above
--   * "Fish key gathers the marked node": the key you bound to Fish does the
--     game's "interact with target" instead (like reeling in), so one press
--     gathers the marked node. It needs the mark, so it turns that on too.
--     An override binding: never kept over a /reload or logout; never
--     changed in combat (it waits for the end of the fight)
-- Nothing happens without a key press: the game only marks, the key only
-- does what you press it for.
--
-- v0.1.21 (T4; Sven, 10.11.2026: the option on, the questing mode on, at
-- the water - the Fish key did nothing. The key was "interact" for as long
-- as the mode was on, and the mode is often on for hours):
--   * a farm run: as before, the key gathers for as long as the run goes
--   * the questing mode: the key gathers only while the game marks a
--     gathering node (its soft target for interacting is a herb, a vein or
--     a chest: its object ID is in the spawn data, or the zone you are in
--     has a known entry of that ID - also one that came in by sharing);
--     with nothing marked, or a mailbox, an
--     NPC or a fishing pool, it is the Fish key
--   * what is marked is asked from the game: UnitGUID("softinteract"), a
--     look every MARK_LOOK seconds while it matters, and at once when the
--     game tells a change (PLAYER_SOFT_INTERACT_CHANGED).
--     Seen in the client (Sven, 11.11.2026, interface 16001, a Gold Vein
--     and an NPC): the event comes at every change, with the old and the
--     new GUID (nil when the mark goes); UnitGUID("softinteract") gives
--     "GameObject-0-...-<object ID>-<spawn>" for the vein and
--     "Creature-..." for the NPC. UnitExists("softinteract") is false for
--     a game object: not used. Not seen yet: herbs, chests, a mailbox, a
--     fight, several nodes side by side.
--     A client that answers nothing leaves the key the Fish key in the
--     questing mode - never worse than not gathering there.
--   * in a fight nothing changes; its end catches up. While the line is
--     out the reel binding holds the key (another owner, the same command):
--     neither clears the other.
---------------------------------------------------------------------------
local gathering = false -- our settings are claimed for gathering
local gatherOwner = CreateFrame("Frame") -- holds the gathering key
local gatherKeys = {} -- key -> true: the Fish keys that gather now

local function GatherTime()
    return ns.run ~= nil or (ns.QuestModeOn and ns.QuestModeOn()) or false
end
local function MarkWanted() return ns.db and (ns.db.gatherMark or ns.db.gatherKey) and GatherTime() end

-- What the game marks for interacting right now, if it is a gathering node
-- the recorder knows: its kind and object ID. Else nil (nothing marked, not
-- a game object, not a node, a client without the unit, a hidden value).
local function MarkedNode()
    local ok, guid = pcall(UnitGUID, "softinteract") -- (no such function, no such unit: an error, caught)
    if not ok or guid == nil or ns.AnySecret("gathering key", guid) or type(guid) ~= "string" then return nil end
    local unitType, _, _, _, _, id = strsplit("-", guid)
    if unitType ~= "GameObject" then return nil end
    id = tonumber(id)
    local kind = id and ns.GatherObjectType and ns.GatherObjectType(id)
    if kind then return kind, id end
    return nil
end
ns.GatherMarkedNode = MarkedNode -- (/gcr debug, the tests)

-- in the questing mode (no run) with the option on: the mark decides
local function MarkDecides()
    return ns.db and ns.db.gatherKey and ns.run == nil and ns.QuestModeOn and ns.QuestModeOn() and true or false
end
local function KeyWanted()
    if not (ns.db and ns.db.gatherKey) then return false end
    if ns.run ~= nil then return true end -- a farm run: as before
    if MarkDecides() then return MarkedNode() ~= nil end
    return false
end

-- the keys bound to Fish right now (none when you removed the binding)
local function FishKeys()
    local keys = {}
    for _, key in ipairs({ GetBindingKey(BINDING) }) do keys[key] = true end
    return keys
end

local function SameKeys(a, b)
    for k in pairs(a) do if not b[k] then return false end end
    for k in pairs(b) do if not a[k] then return false end end
    return true
end

-- on: the keys bound to Fish now gather. Compared by key, not by on/off, so
-- a key you rebind meanwhile (UPDATE_BINDINGS) is followed: the old one is
-- yours again, the new one gathers; none bound, none overridden (Codex
-- 09.11., B2). In combat nothing changes; the end of the fight catches up.
local function SetGatherKey(on)
    local want = on and FishKeys() or {}
    if SameKeys(want, gatherKeys) or InCombatLockdown() then return end
    ClearOverrideBindings(gatherOwner)
    for key in pairs(want) do
        SetOverrideBinding(gatherOwner, true, key, "INTERACTTARGET")
    end
    gatherKeys = want
    if ns.Debug then
        local kind, id = MarkedNode()
        ns.Debug(("GATHER key: %s (%s)"):format(next(want) and "gathers" or "the Fish key again",
            ns.run ~= nil and "farm run" or kind and (kind .. " " .. id .. " marked") or "no node marked"))
    end
end

-- the look for the mark: only while it decides (questing mode, option on)
local MARK_LOOK = 0.2
local markTicker
local function WatchMark()
    local watch = MarkDecides()
    if watch and not markTicker then
        markTicker = C_Timer.NewTicker(MARK_LOOK, function() SetGatherKey(KeyWanted()) end)
    elseif not watch and markTicker then
        markTicker:Cancel()
        markTicker = nil
    end
end
-- the game tells a change of its interact mark (if this client has the
-- event: asked for, never relied on)
pcall(gatherOwner.RegisterEvent, gatherOwner, "PLAYER_SOFT_INTERACT_CHANGED")
gatherOwner:SetScript("OnEvent", function()
    if ns.db and MarkDecides() then SetGatherKey(KeyWanted()) end
end)

local function UpdateGatherHelp(event)
    if not ns.db then return end
    event = event or "gather"
    if MarkWanted() then
        if not gathering then
            WidenInteract(event, "gather")
            gathering = true
        end
    elseif gathering then
        gathering = false
        RestoreInteract(event, "gather")
    end
    SetGatherKey(KeyWanted())
    WatchMark()
end
ns.UpdateGatherHelp = UpdateGatherHelp

local function IsFishingCast(spellID)
    if ns.AnySecret("fishing", spellID) then return false end
    for _, id in ipairs(FISHING_SPELLS) do
        if id == spellID then return true end
    end
    local name = spellID and SpellName(spellID)
    local fishing = FishingSpell()
    return name and fishing and name == SpellName(fishing)
end

-- Fishing session (see further down)
local SESSION_IDLE = 300 -- seconds without casting: the session is over
local fishing = { active = false }
-- The catch last counted (see OnFishingLoot). Apart from the session: it
-- outlives Stop on the panel and a new session.
local lootGuard = {}

local function StartFishingSession()
    fishing.active = true
    fishing.start = GetTime()
    fishing.catches, fishing.items, fishing.value = 0, 0, 0
    fishing.skillStart = ns.GetSkill and ns.GetSkill("fish") or 0
    fishing.source = nil
    fishing.pole, fishing.away = nil, nil
end

-- (0.2.9-b, F1 of the list for 0.2.9; a player on CurseForge: the fishing window stayed after the pole was put
-- away) The pole in the main hand at a cast is noted; when it is there no more - another weapon, or none - the
-- window closes at once (fishing.away: ns.FishingSession says "none"). The session's numbers are kept: a cast
-- within the idle time takes it up again, the window comes back with them. A session cast without a pole in the
-- main hand (nothing to see go) ends by the idle time alone, as before. Nothing closes while the line is out.
local function PoleAway()
    if not (fishing.active and fishing.pole) or fishing.away then return end
    if lineOut or IsPole(GetInventoryItemID("player", 16)) then return end
    fishing.away = true -- (the window's quarter-second look closes it: UI.lua)
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_LOGOUT")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("UPDATE_BINDINGS")
events:RegisterEvent("BAG_UPDATE_DELAYED")
events:RegisterEvent("CHAT_MSG_SKILL")      -- (0.2.4 a19) a skill-up lifts the pause of the lure step (a20)
events:RegisterEvent("SKILL_LINES_CHANGED")
events:RegisterUnitEvent("UNIT_INVENTORY_CHANGED", "player")
events:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_START", "player")
events:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_STOP", "player")
events:SetScript("OnEvent", function(_, event, _, _, spellID)
    if event == "UNIT_SPELLCAST_CHANNEL_START" then
        if IsFishingCast(spellID) then
            if not fishing.active or GetTime() - (fishing.last or 0) > SESSION_IDLE then StartFishingSession() end
            -- every cast, not only the first of the session: the questing
            -- mode goes off (Codex 09.11., B1); the session goes on
            if ns.QuestModeOff then ns.QuestModeOff("fishing") end
            fishing.last = GetTime()
            -- ((0.2.9-b) the pole in hand at this cast; a session set aside with the pole goes on)
            fishing.away = nil
            -- (0.2.9-d, Codex' N1) the note is this cast's own: without a pole seen now, an earlier one does not count
            fishing.pole = IsPole(GetInventoryItemID("player", 16)) and true or nil
            lootGuard.counted = false
            lineOut = true
            SetReelBinding(true)
            WidenInteract(event)
            ns.Debug(("FISH line out (spell %s), reel key: %s, interact %s range %s arc %s"):format(
                tostring(spellID), tostring(GetBindingKey(BINDING)), tostring(GetCVar("SoftTargetInteract")),
                tostring(GetCVar("SoftTargetInteractRange")), tostring(GetCVar("SoftTargetInteractArc"))))
        end
    elseif event == "UNIT_SPELLCAST_CHANNEL_STOP" then
        if lineOut then
            lineOut = false
            fishing.reeledAt = GetTime()
            SetReelBinding(false)
            RestoreInteract(event, "fish")
            C_Timer.After(0.3, Prepare)
            PoleAway() -- ((0.2.9-b) the pole went while the line was out: seen now)
        end
    elseif event == "PLAYER_LOGOUT" then
        -- logout (or /reload) with the line out or a run with the gathering
        -- help: your settings go back now, before the game saves them; what
        -- fails stays for the next login
        if ns.db and ns.db.fishingCVars then RestoreInteract(event) end
        gathering = false
    elseif event == "PLAYER_REGEN_ENABLED" then
        SettleInteract(event) -- settings asked for in the fight (the game refuses SetCVar in combat)
        SetReelBinding(lineOut)
        UpdateGatherHelp(event) -- a run or the questing mode began or ended in the fight
        Prepare()
    elseif event == "UPDATE_BINDINGS" then
        -- you changed a key (Options > Keybindings): the gathering key follows
        SetGatherKey(KeyWanted())
    elseif event == "PLAYER_LOGIN" then
        -- left over from a /reload or logout with the line out (or during a
        -- run with the gathering help): put it back
        if not lineOut and ns.db and ns.db.fishingCVars then
            ns.Debug("FISH interact settings of an earlier cast found at login: putting yours back")
            RestoreInteract(event)
        end
        gathering = false
        Prepare()
        -- a run or the questing mode going on: the gathering help again
        C_Timer.After(1, function() UpdateGatherHelp("login") end)
    elseif event == "CHAT_MSG_SKILL" or event == "SKILL_LINES_CHANGED" then
        -- (0.2.4 a19) a skill-up lifts what two presses paused (a20: the lure step): the Fishing rank higher than
        -- then - or, when it cannot be read (now or then), a skill-up line. No text of the line is read.
        if paused then
            local rank = FishingRank()
            if (rank and pausedRank and rank > pausedRank) or ((not rank or not pausedRank) and event == "CHAT_MSG_SKILL") then
                paused, pausedRank = false, nil
            end
        end
        Prepare()
    else
        if event == "UNIT_INVENTORY_CHANGED" then PoleAway() end -- (0.2.9-b)
        Prepare()
    end
end)

---------------------------------------------------------------------------
-- Fishing session: catches, catches per hour, gold per hour, skill points
--   Starts with your first cast, ends after a few idle minutes (or Stop on
--   the panel). The farm panel shows it while no farm run is going.
---------------------------------------------------------------------------

local function ReadLoot()
    local items = {}
    for slot = 1, ns.Readable(GetNumLootItems and GetNumLootItems(), "fishing") or 0 do
        local link = ns.Readable(GetLootSlotLink and GetLootSlotLink(slot), "fishing")
        local id = link and tonumber(link:match("item:(%d+)"))
        if id then
            local qty = ns.Readable(GetLootSlotInfo and select(3, GetLootSlotInfo(slot)), "fishing")
            items[#items + 1] = { id = id, qty = tonumber(qty) or 1 }
        end
    end
    return items
end

-- the same list of items, for comparing two loot events
local function LootKey(items)
    local parts = {}
    for i, it in ipairs(items) do parts[i] = it.id .. "x" .. it.qty end
    return table.concat(parts, ",")
end

-- One catch, one count. The client can report the same loot more than once
-- (LOOT_READY twice per window, seen on the live server), so:
--   - a window counts once: lootGuard.counted is set by the catch and cleared
--     by LOOT_CLOSED, or by the next cast if LOOT_CLOSED never comes
--   - LOOT_CLOSED can come before the repeat (autoloot): the same items
--     within LOOT_REPEAT seconds are the same catch, also after a new cast
-- Another catch needs a new cast and a bite, so it is never left out: other
-- items count at once, the same items count after LOOT_REPEAT.
local LOOT_REPEAT = 1.5

local function OnFishingLoot(_, event)
    local now = GetTime()
    ns.Debug(("FISH loot event %s at %.2f: %d slot(s)"):format(event, now,
        ns.Readable(GetNumLootItems and GetNumLootItems(), "fishing") or 0))
    if event == "LOOT_CLOSED" then
        lootGuard.counted = false
        return
    end
    if event == "LOOT_OPENED" then return end -- only for the debug line: catches count on LOOT_READY
    local isFish = ns.Readable(IsFishingLoot and IsFishingLoot(), "fishing")
    if not isFish and not (fishing.reeledAt and now - fishing.reeledAt < 4) then return end
    local items = ReadLoot()
    if #items == 0 then return end -- nothing to read yet: the next event has it
    fishing.reeledAt = nil
    local key = LootKey(items)
    if lootGuard.counted then
        ns.Debug("FISH repeat of the catch left out (loot window already counted)")
        return
    end
    if key == lootGuard.key and now - lootGuard.at < LOOT_REPEAT then
        ns.Debug(("FISH repeat of the catch left out (same loot %.2f s later)"):format(now - lootGuard.at))
        return
    end
    lootGuard.counted, lootGuard.key, lootGuard.at = true, key, now
    if not fishing.active then StartFishingSession() end
    local value, source = 0, nil
    if ns.LootValue then value, source = ns.LootValue(items) end
    fishing.catches = fishing.catches + 1
    for _, it in ipairs(items) do fishing.items = fishing.items + it.qty end
    fishing.value = fishing.value + value
    fishing.source = ns.BetterPriceSource(fishing.source, source)
    fishing.last = GetTime()
    if ns.AddSessionValue then ns.AddSessionValue(value, source) end
    ns.Debug(("FISH catch %d: %d item(s), worth %s"):format(fishing.catches, #items, ns.Money and ns.Money(value) or value))
end

local lootEvents = CreateFrame("Frame")
lootEvents:RegisterEvent("LOOT_READY")
lootEvents:RegisterEvent("LOOT_OPENED")
lootEvents:RegisterEvent("LOOT_CLOSED")
lootEvents:SetScript("OnEvent", OnFishingLoot)

-- Current session or nil (ended or idle too long)
ns.FishingSession = function()
    if fishing.active and GetTime() - (fishing.last or fishing.start) > SESSION_IDLE and not lineOut then
        fishing.active = false
    end
    -- ((0.2.9-b) the pole is put away: no session to show or to stop until the next cast)
    if fishing.away then return nil end
    return fishing.active and fishing or nil
end
-- Stop on the panel (or /gcr stop): the session ends, with the same summary
-- as a farm run (Welcome.lua) when it brought something
ns.StopFishing = function(summary)
    local f = ns.FishingSession()
    fishing.active = false
    -- Stop also gives back what we set for the cast (bobber mark, sounds),
    -- at once, even with the line still out (Sven, 08.11., Codex M2). The
    -- end of the cast then finds nothing of ours; a value you changed
    -- yourself meanwhile stays. The line itself is left alone.
    if ns.db and ns.db.fishingCVars then RestoreInteract("stop", "fish") end
    if not (summary and f and ns.ShowRunSummary) then return end
    local now = ns.GetSkill and ns.GetSkill("fish") or 0
    local mapID = ns.PlayerMap and ns.PlayerMap()
    ns.ShowRunSummary({
        kind = "fish", zoneName = mapID and ns.GetZoneName(mapID), elapsed = GetTime() - f.start,
        nodes = f.catches, value = f.value, valueSource = f.source,
        skill = math.max(0, now - (f.skillStart or now)),
    })
end
-- Seconds left on the lure, or nil
ns.LureTimeLeft = function()
    local has, expiration = GetWeaponEnchantInfo()
    if has and expiration then return math.floor(expiration / 1000) end
end

_G["BINDING_NAME_" .. BINDING] = "Fish (pole, lure, cast, reel in)"
ns.FishBinding = BINDING

---------------------------------------------------------------------------
-- Herbs / minerals switch: one click (or one key) switches the minimap
-- tracking between Find Herbs and Find Minerals. A normal button press, like
-- an action bar button: nothing ever switches on its own.
---------------------------------------------------------------------------
local TRACK_BUTTON = "GathercraftTrackButton"
local TRACK_BINDING = "CLICK " .. TRACK_BUTTON .. ":LeftButton"
local FIND_HERBS, FIND_MINERALS = 2383, 2580
local TRACK_ICONS = {
    [FIND_HERBS] = "Interface\\Icons\\INV_Misc_Flower_02",
    [FIND_MINERALS] = "Interface\\Icons\\Spell_Nature_Earthquake",
}

-- sits on the minimap's edge like the minimap buttons. Strata MEDIUM, well
-- above the minimap (LOW): a square minimap frame of a UI addon, drawn on
-- the minimap's own strata, does not cover it (v0.1.20 K1).
-- A child of the screen, not of the minimap (v0.1.21 T5; Sven, 10.11.2026,
-- Ellesmere UI: shown, but with an effective alpha of 0 - something that
-- goes through the minimap's children had faded it). It is only anchored to
-- the minimap; what a child got for free is done by hand below: the
-- minimap's scale, and hidden when the minimap is. Nothing is put right
-- against another addon: no alpha is ever set here.
local TRACK_STRATA = "MEDIUM"
local track = CreateFrame("Button", TRACK_BUTTON, UIParent, "SecureActionButtonTemplate")
track:RegisterForClicks("AnyUp", "AnyDown")
track:SetSize(31, 31)
track:SetFrameStrata(TRACK_STRATA)
track:SetFrameLevel((Minimap:GetFrameLevel() or 1) + 8)
track:RegisterForDrag("LeftButton")
track:Hide()
track.bg = track:CreateTexture(nil, "BACKGROUND")
track.bg:SetSize(24, 24)
track.bg:SetPoint("CENTER")
track.bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
track.icon = track:CreateTexture(nil, "ARTWORK")
track.icon:SetSize(20, 20)
track.icon:SetPoint("CENTER")
track.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
track.border = track:CreateTexture(nil, "OVERLAY")
track.border:SetSize(53, 53)
track.border:SetPoint("TOPLEFT")
track.border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
track:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

local lastTracked

local function KnowsSpell(id)
    return PlayerKnows(id)
end

-- Which of the two the minimap tracks right now (nil: something else / none)
local function ActiveTracking()
    if C_Minimap and C_Minimap.GetNumTrackingTypes and C_Minimap.GetTrackingInfo then
        for i = 1, C_Minimap.GetNumTrackingTypes() or 0 do
            local info = C_Minimap.GetTrackingInfo(i)
            local active, spellID, texture
            if type(info) == "table" then
                active, spellID, texture = info.active, info.spellID, info.texture
            else
                local _
                _, texture, active, _, _, spellID = C_Minimap.GetTrackingInfo(i)
            end
            if active and (spellID == FIND_HERBS or spellID == FIND_MINERALS) then return spellID end
        end
    end
    return lastTracked
end

-- The click switches to the other one; with only one of them known it puts
-- that one back on (after dying, for example)
local function NextTracking()
    local herbs, minerals = KnowsSpell(FIND_HERBS), KnowsSpell(FIND_MINERALS)
    if herbs and minerals then
        return ActiveTracking() == FIND_HERBS and FIND_MINERALS or FIND_HERBS
    end
    return herbs and FIND_HERBS or minerals and FIND_MINERALS or nil
end

local function PrepareTrack()
    local active = ActiveTracking()
    track.icon:SetTexture(TRACK_ICONS[active or FIND_HERBS])
    track.icon:SetDesaturated(active == nil)
    if InCombatLockdown() then return end
    local nextSpell = NextTracking()
    track.next = nextSpell
    if nextSpell then
        track:SetAttribute("type", "spell")
        track:SetAttribute("spell", SpellName(nextSpell) or nextSpell)
    else
        track:SetAttribute("type", nil)
    end
end

-- The minimap's shape. Chosen in the options (v0.1.21 T5: Round / Square),
-- else - Auto - as UI addons tell it (GetMinimapShape is their common
-- convention: "ROUND", "SQUARE", "CORNER-TOPLEFT", ...). Without the
-- function, or with anything unreadable: round, as the game's own. (A UI
-- that makes the minimap square without telling cannot be told apart here:
-- Sven's Ellesmere UI has no GetMinimapShape - hence the choice.)
local function MinimapShape()
    local choice = ns.db and ns.db.minimapShape
    if choice == "round" then return "ROUND" elseif choice == "square" then return "SQUARE" end
    local f = _G.GetMinimapShape
    local ok, shape = pcall(type(f) == "function" and f or function() end)
    return ok and type(shape) == "string" and shape:upper() or "ROUND"
end

-- On the minimap's edge at an angle (degrees, 0 = right, counter-clockwise).
-- Round minimap: a circle of half the width + 5. Any other shape (v0.1.20
-- K1): the edge of the minimap's rectangle in that direction, the same
-- 5 px outside, so the button is not drawn inside a square minimap.
local TRACK_ANGLE = 250
local function TrackOffset(angle, shape)
    local dx, dy = math.cos(angle), math.sin(angle)
    local hw = (Minimap:GetWidth() or 140) / 2 + 5
    if shape == "ROUND" then return dx * hw, dy * hw end
    local hh = (Minimap:GetHeight() or Minimap:GetWidth() or 140) / 2 + 5
    -- how far along the direction until the rectangle's edge
    local k = math.min(math.abs(dx) > 1e-6 and hw / math.abs(dx) or math.huge,
        math.abs(dy) > 1e-6 and hh / math.abs(dy) or math.huge)
    return dx * k, dy * k
end
-- The button's scale: drawn as big as a child of the minimap would be
-- (place and size are told in the minimap's own measure). Unreadable: 1.
local function TrackScale()
    local ok, s = pcall(function()
        local m, u = Minimap:GetEffectiveScale(), UIParent:GetEffectiveScale()
        if type(m) == "number" and type(u) == "number" and m > 0 and u > 0 then return m / u end
    end)
    return ok and type(s) == "number" and s or 1
end
local function PlaceTrack()
    if InCombatLockdown() then return end
    local angle = math.rad(ns.db and ns.db.trackButtonAngle or TRACK_ANGLE)
    local x, y = TrackOffset(angle, MinimapShape())
    track:SetScale(TrackScale())
    track:ClearAllPoints()
    track:SetPoint("CENTER", Minimap, "CENTER", x, y)
    track:SetFrameStrata(TRACK_STRATA)
    track:SetFrameLevel((Minimap:GetFrameLevel() or 1) + 8)
end
ns.PlaceTrackButton = PlaceTrack

-- Is the minimap on the screen? (Itself and what it sits in.)
local function MinimapVisible()
    local ok, visible = pcall(function() return Minimap:IsVisible() end)
    return not ok or (visible and true or false)
end

-- Shown when you know both (option, out of combat) and the minimap is on
-- the screen. minimapShown: told by the minimap's own show / hide below.
local function UpdateTrackButton(minimapShown)
    if InCombatLockdown() or not ns.db then return end
    if minimapShown == nil then minimapShown = MinimapVisible() end
    local show = minimapShown and not ns.db.trackButtonHidden and KnowsSpell(FIND_HERBS) and KnowsSpell(FIND_MINERALS)
    track:SetShown(show and true or false)
    PrepareTrack()
    PlaceTrack() -- the shape or size may have changed (a UI addon, a fight)
end
ns.UpdateTrackButton = function() UpdateTrackButton() end

-- The button follows the minimap: gone with it, back with it. Only listened
-- to (a hook after the minimap's own scripts), nothing on it is changed. In
-- a fight the button stays as it is - a protected frame - and the end of
-- the fight catches up (PLAYER_REGEN_ENABLED below).
if Minimap.HookScript then
    pcall(Minimap.HookScript, Minimap, "OnShow", function() UpdateTrackButton(true) end)
    pcall(Minimap.HookScript, Minimap, "OnHide", function() UpdateTrackButton(false) end)
end

track:SetScript("PreClick", function()
    if not InCombatLockdown() then PrepareTrack() end
    if not track.next and not InCombatLockdown() then
        ns.Print(L["You know neither Find Herbs nor Find Minerals yet."])
    end
end)
track:SetScript("PostClick", function()
    lastTracked = track.next
    C_Timer.After(0.3, PrepareTrack)
end)
-- Shift-drag: along the minimap's edge
track:SetScript("OnDragStart", function(self)
    if not IsShiftKeyDown() or InCombatLockdown() then return end
    self:SetScript("OnUpdate", function()
        if InCombatLockdown() then self:SetScript("OnUpdate", nil) return end
        local mx, my = Minimap:GetCenter()
        local cx, cy = GetCursorPosition()
        local scale = Minimap:GetEffectiveScale() or 1
        if not (mx and cx) then return end
        ns.db.trackButtonAngle = math.floor(math.deg(math.atan2(cy / scale - my, cx / scale - mx)) % 360 + 0.5)
        PlaceTrack()
    end)
end)
track:SetScript("OnDragStop", function(self)
    self:SetScript("OnUpdate", nil)
end)
track:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine(L["Find Herbs / Find Minerals"], 1, 0.82, 0)
    if self.next then
        GameTooltip:AddLine((L["Click: switch to %s"]):format(SpellName(self.next) or ""), 1, 1, 1)
    end
    local key = GetBindingKey(TRACK_BINDING)
    if key then GameTooltip:AddLine((L["Key: %s"]):format(GetBindingText and GetBindingText(key) or key), 0.7, 0.7, 0.7) end
    GameTooltip:AddLine(L["Shift-drag: move the button"], 0.6, 0.6, 0.6)
    GameTooltip:Show()
end)
track:SetScript("OnLeave", GameTooltip_Hide)

local trackEvents = CreateFrame("Frame")
trackEvents:RegisterEvent("PLAYER_LOGIN")
trackEvents:RegisterEvent("PLAYER_REGEN_ENABLED")
trackEvents:RegisterEvent("MINIMAP_UPDATE_TRACKING")
trackEvents:RegisterEvent("SPELLS_CHANGED")
trackEvents:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then PlaceTrack() end
    if event == "MINIMAP_UPDATE_TRACKING" then PrepareTrack() return end
    UpdateTrackButton()
end)

-- A macro for the action bar: "/click" the switch (the macro lives in your
-- macros, /macro, and on the cursor right away to drop it on a bar)
local TRACK_MACRO = "GC Tracking"
function ns.TrackMacro()
    if InCombatLockdown() then
        ns.Print(L["Not possible in combat."])
        return
    end
    if not (GetMacroIndexByName and CreateMacro) then return end
    local body = "/click " .. TRACK_BUTTON
    local index = GetMacroIndexByName(TRACK_MACRO) or 0
    if index == 0 then
        local account = GetNumMacros and GetNumMacros() or 0
        if account >= (MAX_ACCOUNT_MACROS or 120) then
            ns.Print(L["Your macro slots are full."])
            return
        end
        index = CreateMacro(TRACK_MACRO, "INV_Misc_Flower_02", body, nil) or 0
    else
        EditMacro(index, TRACK_MACRO, nil, body)
    end
    if index > 0 then
        if PickupMacro then PickupMacro(index) end
        ns.Print((L["Macro \"%s\" is on your cursor: drop it on an action bar (you also find it under /macro)."]):format(TRACK_MACRO))
    end
end

local function TrackBindingName()
    _G["BINDING_NAME_" .. TRACK_BINDING] = L["Switch Find Herbs / Find Minerals"]
end
TrackBindingName()
if ns.languageListeners then table.insert(ns.languageListeners, TrackBindingName) end
