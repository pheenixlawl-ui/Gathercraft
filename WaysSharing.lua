local _, ns = ...
local W = ns.WaysSync
-- The set tracks writes even while Share is off: enabling it later must
-- still exclude everything touched in this login. Nothing here is saved.
local profile, paths, touched
local function session()
    local db = ns.db
    if db ~= profile or (db and db.paths) ~= paths then
        profile, paths, touched = db, db and db.paths, {}
    end
    return touched
end
function ns.WaysTouched(mapID, key)
    local all = session()
    if not all or type(mapID) ~= "number" or type(key) ~= "number" or key ~= key then return end
    local zone = all[mapID]
    if not zone then zone = {}; all[mapID] = zone end
    zone[key] = true
    -- (0.2.8-geteilt2) the shared ways' order of pieces to push out: this piece and the one the other way may be yours now
    local R = ns.WaysReceive
    if R and R.Touched then R.Touched(mapID, key) end
end
function W.WasTouched(mapID,key)
    local all = session()
    return all and all[mapID] and all[mapID][key] or false
end

local L = ns.L
-- (0.2.6, S4a-4) usage: counts every change of "Sync on and Use on" and of the saved data W.State() comes to see -
-- the route's net is released for the shared pieces at one count and holds only while it stays (WaysReceive.lua)
local state = { generation = 0, usage = 0 }
-- Dropping all own paths invalidates even packets encoded before the clear.
function W.OwnPathsCleared()
    state.generation = state.generation + 1
end
local owner, loggedAt
local flags = {share="waysShareOff",use="waysUseOff",collector="waysCollector"}
function W.State()
    local db = ns.db or {}
    local sync = db.sync
    local enabled = sync and sync.enabled == true or false
    local public = sync and sync.public == true or false
    local share, use, collector = not db.waysShareOff, not db.waysUseOff, db.waysCollector == true
    local channel
    -- (0.2.6 m4b) the number as Sync.lua takes it: the game's, else the channel list's
    if enabled and public and GetChannelName then
        channel = ns.SyncChannelNumber and ns.SyncChannelNumber() or GetChannelName("GathercraftSync")
    end
    local joined = not ns.AnySecret("ways channel",channel) and type(channel)=="number" and channel>0
    if owner~=db or state.enabled~=enabled or state.public~=public or state.joined~=joined
        or state.share~=share or state.use~=use or state.collector~=collector then
        state.generation=state.generation+1
    end
    if owner~=db or state.useForeign~=(enabled and use) then state.usage=state.usage+1 end
    owner=db
    state.enabled,state.public,state.joined=enabled,public,joined
    state.share,state.use,state.collector=share,use,collector
    state.expire=enabled and (use or collector)
    state.useForeign=enabled and use
    state.receive=state.expire and public and joined and W.SelfID() ~= nil
    -- Eligibility only: the transport is WaysSend.lua's, the foreign store WaysReceive.lua's.
    local who=ns.PlayerKey()
    local seen=who and db.waysShareNotices and db.waysShareNotices[who]
    state.send=enabled and public and joined and share and loggedAt~=nil and type(seen)=="number"
        and GetTime()-loggedAt>=300 and time()-seen>=600
    return state
end

-- (0.2.5 a6) The generation as W.State() left it last - nothing read anew.
function W.Generation()
    return state.generation
end
-- (0.2.6, S4a-4) The usage count as W.State() left it last - nothing read anew.
function W.Usage()
    return state.usage
end

-- The real first notice and its timestamp belong to the transport in S4a-2.
function W.Refresh()
    W.State()
end
function W.Set(which,on)
    local field=flags[which]
    if not field or not ns.db then return end
    if which=="collector" then ns.db[field]=on or nil else ns.db[field]=not on or nil end
    W.Refresh()
end

function W.Command(rest)
    local cmd=(rest or ""):lower():match("^%s*(.-)%s*$")
    if cmd=="collector on" or cmd=="collector off" then
        W.Set("collector",cmd=="collector on")
        ns.Print(cmd=="collector on" and L["Way collector on."] or L["Way collector off."])
    elseif cmd=="clear" then
        -- (0.2.5 a6, S4a-3) The foreign store goes; whoever holds an earlier generation - a message waiting or
        -- being taken in - is invalid.
        state.generation=state.generation+1
        local gone = ns.WaysReceive and ns.WaysReceive.Clear() or 0
        ns.Print((L["Shared ways deleted: %d."]):format(gone))
    elseif cmd~="" then
        ns.Print(L["  /gcr ways         - way counts; collector on or off"])
        ns.Print(L["  /gcr ways clear   - delete the shared ways taken in from others"])
    else
        local total,outside,unknown=0,0,0
        local p=ns.db and ns.db.paths
        for zone,z in pairs(p and p.zones or {}) do
            local w,h=ns.PathsGrid(zone)
            for k in pairs(z.e) do
                total=total+1
                if not w then unknown=unknown+1
                elseif not W.InGrid(k,w,h) then outside=outside+1 end
            end
        end
        -- (0.2.7 wege1) the limit of the own pieces beside their number (Paths.lua: the longest unused go there)
        local limit=ns.PathsLimits and ns.PathsLimits() or 0
        ns.Print((L["Own ways: %d of at most %d. Outside the map grid: %d."]):format(total,limit,outside))
        if unknown>0 then ns.Print((L["Ways with unknown map size: %d."]):format(unknown)) end
    end
end
local frame=CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("CHANNEL_UI_UPDATE")
frame:SetScript("OnEvent",function(_,event)
    if event=="PLAYER_LOGIN" then
        loggedAt=GetTime()
        profile,paths,touched=nil,nil,nil
        state.generation=state.generation+1
    end
    if ns.db then W.Refresh() end
end)
