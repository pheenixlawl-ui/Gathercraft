local _, ns = ...
local W = ns.WaysSync
local floor = math.floor
local Wrap = ns.PerfWrap or function(_, fn) return fn end
---------------------------------------------------------------------------
-- (0.2.5 S4a-2) Sending the ways you rode on earlier days (concept "Wege
-- teilen" F3 §4, F4 §A, F4.1 Nr. 1-2, F4.2 Nr. 1-2).
--
--   A pass per zone, kept in the saved data: waysPass[zone] = {cut, cursor,
--   rest}. cut is the day the pass began and stays until it is done, over
--   logins and days. A piece is due when its day is after the zone's mark
--   (waysShared[zone]) and not after cut - 1, or when its key is in rest.
--   The pass goes through the zone's keys in ascending order: first the keys
--   in rest, then the keys after cursor.
--   A piece touched in this session (W.WasTouched) is left out where it is
--   seen - when the keys are looked at, when a message is made and right
--   before it is sent: its key goes into rest (500 at the most). The cursor
--   may go past keys in rest, past keys that are gone and past pieces outside
--   the zone's map grid (never sent, not left out); it stops before a key
--   that should go into a full rest. It moves only when a message is done:
--   sent with success, or all of its keys gone into rest.
--   Done: the cursor at the end and rest empty -> waysShared[zone] = cut - 1.
--   At most 3 passes open at once.
--   Nothing is written into the saved data before a pass begins - with
--   sharing off, nothing at all ("off = today").
---------------------------------------------------------------------------
local S = {}
ns.WaysSend = S
local REST_MAX, OPEN_MAX, MSG_STEPS = 500, 3, 240
local QUEUE_MAX = 10
S.REST_MAX, S.OPEN_MAX, S.MSG_STEPS, S.QUEUE_MAX = REST_MAX, OPEN_MAX, MSG_STEPS, QUEUE_MAX

local function Today() return ns.PathsToday() end
local function Zones()
    local p = ns.db and ns.db.paths
    return p and p.zones
end
-- the saved tables, made only when a pass begins
local function Passes(make)
    local db = ns.db
    if not db then return end
    if make and type(db.waysPass) ~= "table" then db.waysPass = {} end
    return type(db.waysPass) == "table" and db.waysPass or nil
end
local function Marks(make)
    local db = ns.db
    if not db then return end
    if make and type(db.waysShared) ~= "table" then db.waysShared = {} end
    return type(db.waysShared) == "table" and db.waysShared or nil
end

-- In memory, per session: the keys of a zone's pass in ascending order (a snapshot taken when the pass is
-- worked on first; keys written later are touched, or of today - due in the next pass), sorted in pieces
local work = {}  -- zone -> { keys = {...}, n, phase = "collect"/"sort"/"ready", ... }
local queue = {} -- the messages made, in the order they are sent: { text, zone, keys, values, steps, fromRest, last, gen }
S.queue, S.work = queue, work

local function InRest(pass, key)
    local rest = pass.rest
    for i = 1, #rest do if rest[i] == key then return true end end
    return false
end
local function AddRest(pass, key)
    local rest = pass.rest
    if InRest(pass, key) then return true end
    if #rest >= REST_MAX then return false end
    -- (sorted, ascending)
    local i = #rest
    while i >= 1 and rest[i] > key do rest[i + 1] = rest[i]; i = i - 1 end
    rest[i + 1] = key
    return true
end
local function DropRest(pass, key)
    local rest = pass.rest
    for i = 1, #rest do
        if rest[i] == key then table.remove(rest, i) return end
    end
end
S.AddRest, S.DropRest, S.InRest = AddRest, DropRest, InRest

-- Is the piece key (value v) of the zone (grid w x h) sendable now? true; or false and why:
-- "gone", "grid" (never sent, not left out), "later" (not due in this pass), "left" (left out: rest)
local function Check(zone, pass, mark, key, v, w, h, fromRest, today)
    if v == nil then return false, "gone" end
    if not W.InGrid(key, w, h) then return false, "grid" end
    local day = v % 16384
    if fromRest then
        if day > today - 1 or W.WasTouched(zone, key) then return false, "left" end
        return true
    end
    if (mark and day <= mark) or day > pass.cut - 1 then return false, "later" end
    if W.WasTouched(zone, key) or day >= today then return false, "left" end
    return true
end
S.Check = Check

-- The keys of the zone into its pass's list, then sorted: a few pieces of work at a time.
-- (A new key in the zone while they are collected - the count changes - starts it again.)
local function Prepare(zone, z, budget)
    local wk = work[zone]
    if not wk or wk.source ~= z.e then
        wk = { keys = {}, n = 0, phase = "collect", at = nil, count = z.n, source = z.e, tmp = {} }
        work[zone] = wk
    end
    local used = 0
    if wk.phase == "collect" then
        if wk.count ~= z.n then wk.n, wk.at, wk.count = 0, nil, z.n end
        local keys, e = wk.keys, z.e
        local k = wk.at
        while used < budget do
            k = next(e, k)
            if k == nil then
                -- (the change of phase is a piece of work too: the caller goes on until a call does nothing)
                wk.phase, wk.width, wk.i = "sort", 1, 1
                used = used + 1
                break
            end
            wk.n = wk.n + 1
            keys[wk.n] = k
            used = used + 1
        end
        wk.at = k
        return used
    end
    if wk.phase == "sort" then
        -- bottom-up merge sort: runs of width merged from keys into tmp, then the lists change places
        local n, a, b = wk.n, wk.keys, wk.tmp
        while used < budget do
            local width = wk.width
            if width >= n then
                wk.phase = "ready"
                for i = n + 1, #a do a[i] = nil end
                return used + 1
            end
            local lo = wk.i
            local mid, hi = lo + width, lo + 2 * width
            if mid > n + 1 then mid = n + 1 end
            if hi > n + 1 then hi = n + 1 end
            local i, j, o = lo, mid, lo
            while i < mid and j < hi do
                if a[i] <= a[j] then b[o] = a[i]; i = i + 1 else b[o] = a[j]; j = j + 1 end
                o = o + 1
            end
            while i < mid do b[o] = a[i]; i = i + 1; o = o + 1 end
            while j < hi do b[o] = a[j]; j = j + 1; o = o + 1 end
            used = used + (hi - lo)
            if hi > n then
                wk.keys, wk.tmp, a, b = b, a, b, a
                wk.width, wk.i = width * 2, 1
            else
                wk.i = hi
            end
        end
        return used
    end
    return 0
end
S.Prepare = Prepare

-- The first index of the sorted keys after the cursor
local function After(keys, n, cursor)
    local lo, hi = 1, n + 1
    while lo < hi do
        local m = floor((lo + hi) / 2)
        if keys[m] <= cursor then lo = m + 1 else hi = m end
    end
    return lo
end

-- One message of the pass: up to 240 due keys whose chains fit into one W (250 bytes). Returns the message,
-- or nil and what the pass does now: "done" (closed), "wait" (rest full, nothing sendable), "work" (keys not
-- sorted yet), "empty" (nothing due now, the pass stays open).
local function Encode(zone, edges, n)
    local list = W.Encode(zone, edges)
    return list and #list == 1 and list[1] or nil, list and #list or 0
end
local function Make(zone, keys, values, gen, fromRest, last)
    -- (fewer keys until their chains are one W: chains of a part are never longer than the chains of all)
    local n = #keys
    while n > 0 do
        local edges = {}
        for i = 1, n do edges[keys[i]] = values[keys[i]] end
        local text = Encode(zone, edges, n)
        if text then
            local mk, mv = {}, {}
            for i = 1, n do mk[i], mv[keys[i]] = keys[i], values[keys[i]] end
            return { text = text, zone = zone, keys = mk, values = mv, steps = n, fromRest = fromRest,
                last = (n == #keys) and last or keys[n], gen = gen }
        end
        n = floor(n * 3 / 4)
    end
end
S.Make = Make

function S.Next(zone, gen, today)
    local zones = Zones()
    local z = zones and zones[zone]
    local passes = Passes(false)
    local pass = passes and passes[zone]
    if not pass then return nil, "none" end
    local marks = Marks(false)
    local mark = marks and marks[zone]
    local w, h = ns.PathsGrid(zone)
    -- 1. rest first: its keys that are gone leave it; the ones sendable now go out
    if #pass.rest > 0 then
        local keys, values = {}, {}
        local i = 1
        while i <= #pass.rest and #keys < MSG_STEPS do
            local key = pass.rest[i]
            local v = z and z.e[key]
            local ok, why = Check(zone, pass, mark, key, v, w, h, true, today)
            if why == "gone" or why == "grid" then
                table.remove(pass.rest, i)
            else
                if ok then keys[#keys + 1], values[key] = key, v end
                i = i + 1
            end
        end
        if #keys > 0 then return Make(zone, keys, values, gen, true, nil) end
    end
    -- 2. then the keys after the cursor, while rest has room
    if not z then
        -- (the zone has no pieces any more)
        if #pass.rest == 0 then return nil, "done" end
        return nil, "empty"
    end
    local wk = work[zone]
    if not wk or wk.phase ~= "ready" or wk.source ~= z.e then return nil, "work" end
    local sorted, n = wk.keys, wk.n
    local i = After(sorted, n, pass.cursor)
    local keys, values = {}, {}
    local passedTo = pass.cursor
    while i <= n and #keys < MSG_STEPS do
        local key = sorted[i]
        local v = z.e[key]
        local ok, why = Check(zone, pass, mark, key, v, w, h, false, today)
        if ok then
            keys[#keys + 1], values[key] = key, v
        elseif why == "left" then
            if not InRest(pass, key) and not AddRest(pass, key) then break end -- (rest is full: the cursor stops before it)
        end
        passedTo = key
        i = i + 1
    end
    if #keys > 0 then return Make(zone, keys, values, gen, false, passedTo) end
    -- nothing due after the cursor up to where the look stopped
    pass.cursor = passedTo
    if i > n then
        if #pass.rest == 0 then return nil, "done" end
        return nil, "empty"
    end
    return nil, "wait"
end

-- A pass is done: the mark, and the pass is gone
function S.Close(zone)
    local passes = Passes(false)
    local pass = passes and passes[zone]
    if not pass then return end
    Marks(true)[zone] = pass.cut - 1
    passes[zone] = nil
    work[zone] = nil
end

-- A message is done: sent with success (ok), or not (back into the queue, nothing moves)
function S.Sent(msg)
    local passes = Passes(false)
    local pass = passes and passes[msg.zone]
    if not pass then return end
    if msg.fromRest then
        -- (the keys sent leave rest, in one go over it)
        local sent, rest, o = {}, pass.rest, 0
        for _, key in ipairs(msg.keys) do sent[key] = true end
        for i = 1, #rest do
            local key = rest[i]
            rest[i] = nil
            if not sent[key] then o = o + 1 rest[o] = key end
        end
    elseif msg.last and msg.last > pass.cursor then
        pass.cursor = msg.last
    end
end

-- The passes of a batch: open ones first, then zones with due pieces as new ones (3 open at the most)
function S.Begin(today)
    local zones = Zones()
    if not zones then return end
    local list = {}
    local passes = Passes(false)
    local open = 0
    for zone in pairs(passes or {}) do open = open + 1 end
    local candidates = {}
    for zone in pairs(zones) do
        if not (passes and passes[zone]) then candidates[#candidates + 1] = zone end
    end
    table.sort(candidates)
    local marks = Marks(false)
    for _, zone in ipairs(candidates) do
        if open >= OPEN_MAX then break end
        -- (a zone marked up to yesterday has nothing due; one with nothing due closes at once)
        local mark = marks and marks[zone]
        if not (mark and mark >= today - 1) then
            Passes(true)[zone] = { cut = today, cursor = -1, rest = {} }
            open = open + 1
        end
    end
    for zone in pairs(Passes(false) or {}) do list[#list + 1] = zone end
    table.sort(list)
    return list
end

S.Wrap = Wrap

