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
end
function W.WasTouched(mapID,key)
    local all = session()
    return all and all[mapID] and all[mapID][key] or false
end

local L = ns.L
local state = { generation = 0 }
local owner, loggedAt
local flags = {share="waysShareOff",use="waysUseOff",collector="waysCollector"}
function W.State()
    local db = ns.db or {}
    local sync = db.sync
    local enabled = sync and sync.enabled == true or false
    local public = sync and sync.public == true or false
    local share, use, collector = not db.waysShareOff, not db.waysUseOff, db.waysCollector == true
    local channel
    if enabled and public and GetChannelName then channel = GetChannelName("GathercraftSync") end
    local joined = not ns.AnySecret("ways channel",channel) and type(channel)=="number" and channel>0
    if owner~=db or state.enabled~=enabled or state.public~=public or state.joined~=joined
        or state.share~=share or state.use~=use or state.collector~=collector then
        state.generation=state.generation+1
    end
    owner=db
    state.enabled,state.public,state.joined=enabled,public,joined
    state.share,state.use,state.collector=share,use,collector
    state.expire=enabled and (use or collector)
    state.useForeign=enabled and use
    state.receive=state.expire and public and joined and W.SelfID() ~= nil
    -- Eligibility only. There is no transport or foreign store in S4a-1.
    local who=ns.PlayerKey()
    local seen=who and db.waysShareNotices and db.waysShareNotices[who]
    state.send=enabled and public and joined and share and loggedAt~=nil and type(seen)=="number"
        and GetTime()-loggedAt>=300 and time()-seen>=600
    return state
end

local function notice()
    local s=W.State()
    if not loggedAt or not (s.share and s.enabled and s.public) then return end
    local who=ns.PlayerKey()
    if not who then return end
    local db=ns.db
    if db.waysShareNotices and db.waysShareNotices[who] then return end
    db.waysShareNotices=db.waysShareNotices or {}
    db.waysShareNotices[who]=time()
    ns.Print(L["Way sharing is on. This build sends no ways. Shared ways from earlier days carry a sender code; your character is visible in the channel. Turn off in Options > Sharing."])
end
function W.Refresh()
    W.State()
    notice()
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
        -- No foreign records yet. Invalidate any caller holding an earlier generation.
        state.generation=state.generation+1
    elseif cmd~="" then
        ns.Print(L["  /gcr ways         - way counts; collector on or off"])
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
        ns.Print((L["Own ways: %d. Outside the map grid: %d. Shared ways: 0."]):format(total,outside))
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
