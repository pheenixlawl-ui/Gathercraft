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
