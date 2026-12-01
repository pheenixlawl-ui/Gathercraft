-- (0.2.6 T1, Gelände) The terrain of Data/Terrain.lua: one zone unpacked at a time, read square by square.
--
-- What the data holds. For each 25-yd square of a zone's map - the squares of Paths.lua: tx = floor(x * w / 25),
-- ty = floor(y * h / 25), w and h the zone's size in yards - and each of the 8 directions to a neighbour, a class
-- estimated from the client's terrain by a local tool (phase 1c):
--   0 free, 1 steep, 2 blocked (too steep), 3 only down (a safe drop in this direction; the way back up is the
--   neighbour's own direction, blocked there), 4 deep water (swimming), 5 unknown (a hole in the terrain, no data).
-- The directions are Paths.lua's, dir = (dy + 1) * 3 + (dx + 1): 0 NW, 1 N, 2 NE, 3 W, 5 E, 6 SW, 7 S, 8 SE
-- (4 is the square itself: no class). Cities and zones without data have none: nil, and T2 keeps the route as it is.
--
-- The format (format 1; own code, no third-party library). Per zone the data string is a bit stream, 6 bits per
-- character of the base64 alphabet, the highest bit first:
--   D (8 bits), D dictionary values (24 bits each), the code lengths (4 bits each) of the D + 43 symbols of one
--   canonical Huffman code (as deflate: shorter codes first, codes of one length in the order of their symbols),
--   then tokens over the squares row by row (ty 0..h-1, tx 0..w-1); no token runs on into the next row:
--     0 .. D-1      VAL  one square, the dictionary's value i
--     D             ESC  one square, its 24-bit value follows
--     D+1 .. D+21   REP  n squares more of the last value (the row's square before)
--     D+22 .. D+42  UP   n squares as the row above
--   n by its length class c = 0..20: LEN_BASE[c] + LEN_EXTRA[c] extra bits, as deflate's lengths.
-- A square's value holds its 8 classes, 3 bits each, slot k = 0..7 for the directions 0 1 2 3 5 6 7 8:
-- value = sum(class_k * 8^k). In the stream the four backward slots (k 0..3: NW, N, NE, W) are 0 when the class is
-- the one the square before has in the opposite direction (SE of the square up left, S of the one above, SW of the
-- one up right, E of the one to the left), else class + 1. The stream ends with its last token (the rest of the
-- last character is 0).
-- Unpacked, a zone is one string per row, 3 bytes per square (its value, the low byte first); a class is one look
-- into that string, no table per square. The Barrens, the largest zone (406 x 271), is 330,078 bytes.
--
-- The loader unpacks the zone needed - the player's zone (here), or the zone a route's target is in
-- (ns.TerrainRequest, for T2) - in portions of at most BUDGET ms a frame, and lets the zone unpacked before go when
-- it starts. Done, it tells who listens: fn("ready", mapID). Unpacking runs whatever the option says: in T1 the option
-- is only saved (T2 ties both to it).
local _, ns = ...
local floor, abs, min = math.floor, math.abs, math.min
local byte, char = string.byte, string.char
local concat = table.concat
local unpack = unpack

-- ms of unpacking a frame (the order: at most 2 ms); the clock is asked every CHECK squares and after each row.
-- (measured, tools/terrain_measure.lua: with 1.5 ms a frame took up to 1.9 ms - the row's string and the garbage
-- collector come on top; a slower Lua makes more frames, the last look at the clock is at most CHECK squares back)
local BUDGET = 1.25
local CHECK = 32
local MAXBITS = 15      -- the longest Huffman code
local NLEN = 21         -- length classes
local LEN_BASE = { [0] = 1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025 }
local LEN_EXTRA = { [0] = 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 10 }
local SIZE_SLACK = 1    -- yards: a zone's size as the client gives it may differ this much from the data's
-- a direction (Paths.lua's dir) -> 8^k of its slot k
local SLOT = { [0] = 1, [1] = 8, [2] = 64, [3] = 512, [5] = 4096, [6] = 32768, [7] = 262144, [8] = 2097152 }

-- (Codex N1) What a step costs in T2's grid search, per format: the factor of the class in the step's direction,
-- false = no step there; a diagonal step (dx and dy both not 0) is longer by DIAGONAL (its real length). Only in T2.
ns.TERRAIN_COST = {
    -- the 3-bit classes of Data/Terrain.lua (format 1): free 1, steep 1.5, blocked none, only down 1 (it is the
    -- class of the downward direction: up again is the neighbour's direction, blocked there), deep water 3, unknown 1.2
    bits3 = { [0] = 1, [1] = 1.5, [2] = false, [3] = 1, [4] = 3, [5] = 1.2 },
    -- the 2-bit fallback (concept F1.1, if the 3 bits had not fit): 0 free (free, steep and unknown together - their
    -- 1.5 and 1.2 are gone), 1 deep water 3, 2 only down 1, 3 blocked none
    bits2 = { [0] = 1, [1] = 3, [2] = 1, [3] = false },
    -- the 3-bit class -> the 2-bit class
    bits2Of3 = { [0] = 0, [1] = 0, [2] = 3, [3] = 2, [4] = 1, [5] = 0 },
    DIAGONAL = math.sqrt(2),
}
ns.TERRAIN_CLASS = { free = 0, steep = 1, blocked = 2, down = 3, water = 4, unknown = 5 }

-- the base64 alphabet: a character's 6 bits; BIT[v * 8 + n] = bit n (0 the lowest) of v
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local SIX, BIT = {}, {}
for i = 1, 64 do SIX[byte(B64, i)] = i - 1 end
for v = 0, 63 do
    for n = 0, 5 do BIT[v * 8 + n] = floor(v / 2 ^ n) % 2 end
end

local function Clock() return (ns.TerrainClock or debugprofilestop)() end

local function Data()
    local d = GathercraftTerrainData
    if type(d) == "table" and type(d.zones) == "table" then return d end
end

-- the block of a map (another map with the same box reads that one's): block, the block's map
local function Block(mapID)
    local d = Data()
    if not d or type(mapID) ~= "number" then return end
    local id = (type(d.same) == "table" and d.same[mapID]) or mapID
    local z = d.zones[id]
    if type(z) == "table" and type(z.data) == "string" then return z, id end
end

---------------------------------------------------------------------------
-- Unpacking: runs in a coroutine, gives way when its time in this frame is up. job.z the block; job.row the rows done.
local function UnpackZone(job)
    local z = job.z
    local data, w, h = z.data, z.w, z.h
    local pos, cur, nb = 1, 0, 0
    local function Get(n)
        local v = 0
        for _ = 1, n do
            if nb == 0 then cur, pos, nb = SIX[byte(data, pos)], pos + 1, 6 end
            nb = nb - 1
            v = v * 2 + BIT[cur * 8 + nb]
        end
        return v
    end
    -- (R1 M3; T2 Nachtrag 2 B) the portion ends at job.deadline, an absolute time on the loader's clock that is set
    -- before each resume: the loader's own frame sets its start + BUDGET, an outside driver its own (ns.TerrainStep).
    -- The header and its tables give way as the squares do.
    local function GiveWay()
        if Clock() >= job.deadline then coroutine.yield() end
    end
    job.inHeader = true
    GiveWay()
    local D = Get(8)
    local dic = {}
    for i = 0, D - 1 do
        dic[i] = Get(24)
        if i % CHECK == CHECK - 1 then GiveWay() end
    end
    local nsym = D + 1 + 2 * NLEN
    local count, lens, offs, sym = {}, {}, {}, {}
    for l = 0, MAXBITS do count[l] = 0 end
    for s = 0, nsym - 1 do
        local l = Get(4)
        lens[s] = l
        count[l] = count[l] + 1
        if s % CHECK == CHECK - 1 then GiveWay() end
    end
    offs[1] = 0
    for l = 1, MAXBITS - 1 do offs[l + 1] = offs[l] + count[l] end
    for s = 0, nsym - 1 do
        local l = lens[s]
        if l > 0 then sym[offs[l]] = s offs[l] = offs[l] + 1 end
    end
    GiveWay()
    job.inHeader = false
    local up0 = D + 1 + NLEN
    local tPrev, vPrev, tCur, vCur, buf, rows = {}, {}, {}, {}, {}, {}
    local since = 0
    for y = 1, h do
        local x, last = 1, nil
        while x <= w do
            -- one symbol (canonical code, read a bit at a time)
            local code, first, index, s = 0, 0, 0, nil
            for l = 1, MAXBITS do
                if nb == 0 then cur, pos, nb = SIX[byte(data, pos)], pos + 1, 6 end
                nb = nb - 1
                code = code + BIT[cur * 8 + nb]
                local c = count[l]
                if code - first < c then s = sym[index + code - first] break end
                index = index + c
                first = (first + c) * 2
                code = code * 2
            end
            if not s then error("terrain data: a code that is none", 0) end
            local n, val, isUp = 1, nil, false
            if s < D then
                val = dic[s]
                last = val
            elseif s == D then
                val = Get(24)
                last = val
            else
                isUp = s >= up0
                local c = isUp and s - up0 or s - D - 1
                n = LEN_BASE[c] + (LEN_EXTRA[c] > 0 and Get(LEN_EXTRA[c]) or 0)
                if x + n - 1 > w then error("terrain data: a run past the row's end", 0) end
                if isUp then
                    if y == 1 then error("terrain data: as the row above, in the first row", 0) end
                elseif last == nil then
                    error("terrain data: the last value, at a row's start", 0)
                end
                val = last
            end
            for _ = 1, n do
                local t = isUp and tPrev[x] or val
                tCur[x] = t
                -- the four backward slots back from "as the square before" (the stream never says so where there is none)
                local lo = t % 4096
                if lo == 0 then
                    vCur[x] = t + floor(vPrev[x - 1] / 2097152) + floor(vPrev[x] / 262144) % 8 * 8
                        + floor(vPrev[x + 1] / 32768) % 8 * 64 + floor(vCur[x - 1] / 4096) % 8 * 512
                else
                    local c0 = lo % 8
                    local r = (lo - c0) / 8
                    local c1 = r % 8
                    r = (r - c1) / 8
                    local c2 = r % 8
                    local c3 = (r - c2) / 8
                    if c0 == 0 then c0 = floor(vPrev[x - 1] / 2097152) else c0 = c0 - 1 end
                    if c1 == 0 then c1 = floor(vPrev[x] / 262144) % 8 else c1 = c1 - 1 end
                    if c2 == 0 then c2 = floor(vPrev[x + 1] / 32768) % 8 else c2 = c2 - 1 end
                    if c3 == 0 then c3 = floor(vCur[x - 1] / 4096) % 8 else c3 = c3 - 1 end
                    vCur[x] = t - lo + c0 + c1 * 8 + c2 * 64 + c3 * 512
                end
                x = x + 1
                since = since + 1
                if since >= CHECK then
                    since = 0
                    GiveWay()
                end
            end
            if isUp then last = tCur[x - 1] end
        end
        -- the row: 3 bytes a square, the low byte first (string.char in pieces: its arguments are limited)
        local m = 0
        for i = 1, w do
            local v = vCur[i]
            local b1 = v % 256
            local r = (v - b1) / 256
            local b2 = r % 256
            buf[m + 1], buf[m + 2], buf[m + 3] = b1, b2, (r - b2) / 256
            m = m + 3
        end
        if m <= 3000 then
            rows[y] = char(unpack(buf, 1, m))
        else
            local parts = {}
            for i = 1, m, 3000 do parts[#parts + 1] = char(unpack(buf, i, min(i + 2999, m))) end
            rows[y] = concat(parts)
        end
        job.row = y
        tPrev, tCur = tCur, tPrev
        vPrev, vCur = vCur, vPrev
        if y < h then
            since = 0
            GiveWay()
        end
    end
    if pos - 1 ~= #data then error("terrain data: the stream does not end with the zone", 0) end
    return rows
end

---------------------------------------------------------------------------
-- The loader: one zone unpacked (ready), one being unpacked (job)
local ready, job, lastRefused, lastFailed
local driver = false -- (T2 Nachtrag 2 B) an outside driver (ns.TerrainSetDriver): the own frame does nothing
-- (T2 build check M2) The frame lock both ways of driving share: workedAt is the frame (one value of GetTime) the
-- last portion was done in, whoever called. Where the driving changes hands in that very frame (ns.TerrainSetDriver),
-- the frame is locked (handAt): the side that takes over does nothing more in it - one portion a frame also across
-- the handover, in both directions.
local workedAt, handAt = nil, nil
local listeners = {}
local frame = CreateFrame("Frame")
frame:Hide()

local function Tell(what, mapID)
    for _, fn in ipairs(listeners) do
        local ok, err = pcall(fn, what, mapID)
        if not ok and geterrorhandler then geterrorhandler()(err) end
    end
end

-- (R1 M1) Whether the client's map mapID is the one the squares were cut from (its size in yards, within
-- SIZE_SLACK), and then the squares both have: the client's grid (Paths.lua's) and the block's - a size a hair
-- smaller in the client has a column or row less, and that one gives nil. Checked at each request of the map, for
-- that map alone (an alias may differ from its block's own map); ns.TerrainClass reads what was found.
local allowed = {} -- mapID -> { w = columns, h = rows } or false (refused)
local function Limits(mapID, z)
    if not (ns.PathsGrid and ns.PathsZoneSize) then return end
    local gw, gh = ns.PathsGrid(mapID)
    if not gw then return end
    local w, h = ns.PathsZoneSize(mapID)
    if not (w and type(z.yw) == "number" and type(z.yh) == "number" and abs(w - z.yw) <= SIZE_SLACK and abs(h - z.yh) <= SIZE_SLACK) then
        return
    end
    return { w = min(gw, z.w), h = min(gh, z.h) }
end

-- The zone needed (the player's, or a route target's in T2): unpacked unless it is or is being. A city or a zone
-- without data: false, and what is unpacked stays. true: it is ready or on its way (fn("ready", mapID) then).
-- (R1 M2) player: asked for by the player's zone change; such a job ends when the player goes on to a city or a
-- refused map - a job a request (T2's target zone) also wants is no longer the player's alone and goes on.
local function Request(mapID, player)
    if not ns.TerrainEnabled() then return false end
    local z, id = Block(mapID)
    if not z then return false end
    local lim = Limits(mapID, z)
    allowed[mapID] = lim or false
    if not lim then
        lastRefused = mapID
        return false
    end
    if ready and ready.id == id then return true end
    if job and job.id == id then
        if not player then job.player = false end
        -- (R1 N1) every map asked for that this block makes readable is told when it is ready
        if not job.asked[mapID] then
            job.asked[mapID] = true
            job.order[#job.order + 1] = mapID
        end
        return true
    end
    -- the zone unpacked before goes now, also one half unpacked: one zone at a time
    ready = nil
    job = { id = id, map = mapID, z = z, co = coroutine.create(UnpackZone), row = 0, work = 0, frames = 0, longest = 0,
        startedAt = GetTime(), player = player or false, asked = { [mapID] = true }, order = { mapID } }
    if not driver then frame:Show() end
    return true
end
function ns.TerrainRequest(mapID) return Request(mapID, false) end

-- One portion of unpacking up to deadline (absolute, on the loader's clock). true while work is left. A deadline
-- already past does nothing; the switches off end the job.
local function Work(deadline)
    local j = job
    if not j or not ns.TerrainEnabled() then
        job = nil
        frame:Hide()
        return false
    end
    local t0 = Clock()
    if t0 >= deadline then return true end
    workedAt = GetTime()
    j.deadline = deadline
    local ok, rows = coroutine.resume(j.co, j)
    local spent = Clock() - t0
    j.frames, j.work = j.frames + 1, j.work + spent
    if spent > j.longest then j.longest = spent end
    if not ok then
        lastFailed = { map = j.map, err = tostring(rows) }
        job = nil
        frame:Hide()
        return false
    end
    if coroutine.status(j.co) == "dead" then
        job = nil
        frame:Hide()
        ready = { id = j.id, map = j.map, w = j.z.w, h = j.z.h, rows = rows, bytes = j.z.w * j.z.h * 3, work = j.work,
            frames = j.frames, longest = j.longest, seconds = GetTime() - j.startedAt }
        -- (R1 N1) each map asked for, in the order asked, that still fits (a later request may have refused it)
        for _, m in ipairs(j.order) do
            if allowed[m] then Tell("ready", m) end
        end
        return false
    end
    return true
end
-- The loader's own frame: a portion of BUDGET from the frame's start (R1 M3) - nothing while a driver is set.
local function Tick(self)
    if driver then
        self:Hide()
        return
    end
    -- (M2) the driver did this frame's portion before it went: the own frames begin with the next one
    if handAt == GetTime() then return end
    Work(Clock() + BUDGET)
end
-- (0.2.6-terrain2) measured by /gcr perf on as the part "Terrain" (Perf.lua; off, the wrapper only passes it on)
local Wrap = ns.PerfWrap or function(_, fn) return fn end
frame:SetScript("OnUpdate", Wrap("Terrain", Tick))
-- for the tests and the measurement: one frame's unpacking, as the game calls it
function ns.TerrainTick() frame:GetScript("OnUpdate")(frame) end

-- (T2 Nachtrag 2, part B) The interface for the S1 frame control (Ways.lua, T2): it alone drives the loader in a
-- frame where it works, and hands it an absolute deadline on the same clock (ns.TerrainClock or debugprofilestop).
--   ns.TerrainStep(deadline): unpack up to deadline - the header and its tables too (R1 M3) - and say whether work is
--   left (true) or not (false: nothing asked for, ready, failed or switched off).
--   ns.TerrainSetDriver(on): on - the loader's own frame does nothing (it is hidden); off - the loader drives itself
--   again (its own portion of BUDGET, a frame at most 2 ms). A job goes on where it was when the driver changes.
-- One call a frame is the driver's to keep: Terrain.lua does not count the driver's calls. Only the frame of a
-- handover is locked here (M2): where the loader's own frame has done its portion, the driver's call in that same
-- frame does nothing and says that work is left - and the other way round (Tick).
ns.TerrainStep = Wrap("Terrain", function(deadline)
    if type(deadline) ~= "number" then return job ~= nil end
    if handAt == GetTime() then return job ~= nil end
    return Work(deadline)
end)
function ns.TerrainSetDriver(on)
    on = on and true or false
    if on ~= driver and workedAt == GetTime() then handAt = workedAt end
    driver = on
    if driver then
        frame:Hide()
    elseif job then
        frame:Show()
    end
end

-- the player's zone; (R1 M2) on to a city or a refused map, the player's job ends here - no work and no "ready"
-- after it (a zone already unpacked stays: back from a short city visit it is there)
-- (0.2.6-t2, Sven's live test of m3) The zone events alone are not enough: ZONE_CHANGED_NEW_AREA comes at the border
-- of the areas, and the client's map of the player's place may still be the old one then (or none) - it changes
-- later without any event, and the new zone was unpacked only with the next such event, minutes later. So the
-- player's map is also looked at once a second (watch, below); seenMap is the map last acted on.
-- ((t2d R2-M1) seenMap is nil whenever the player's zone is not looked after: the client gave no map, or the
-- switches went off and took the job and the unpacked zone with them - so the look takes the same map again.
-- (R2-N1) A look that found another map hands it on: the client is asked once.)
local seenMap
local function PlayerMap(self, _, map)
    if type(map) ~= "number" then map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") end
    if not map then
        seenMap = nil
        return
    end
    seenMap = map
    if not Request(map, true) and job and job.player then
        job = nil
        frame:Hide()
    end
end
frame:SetScript("OnEvent", Wrap("Terrain", PlayerMap))
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
-- The look, each frame: at most once a second the client is asked for the player's map; another one than the last
-- acted on is taken as the events are. Nothing while the switches are off (their change asks for itself).
local WATCH_SECONDS = 1
local watch, watchedAt = CreateFrame("Frame"), nil
local function Watch()
    local now = GetTime()
    if watchedAt and now >= watchedAt and now - watchedAt < WATCH_SECONDS then return end
    watchedAt = now
    if not ns.TerrainEnabled() then return end
    local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    if map and map ~= seenMap then PlayerMap(nil, nil, map) end
end
watch:SetScript("OnUpdate", Watch)
-- for the tests: one frame's look, as the game calls it
function ns.TerrainWatch() Watch() end

---------------------------------------------------------------------------
-- The class of the step from square (tx, ty) of the zone mapID in the direction dir (Paths.lua's), or nil: the
-- zone not unpacked (yet), a city or a zone without data, a map not asked for or refused, a square outside the
-- grid the client and the data share, dir 4 or none.
function ns.TerrainClass(mapID, tx, ty, dir)
    local r = ready
    local lim = allowed[mapID]
    if not r or not lim or type(tx) ~= "number" or type(ty) ~= "number" then return end
    if mapID ~= r.map and mapID ~= r.id then
        local _, id = Block(mapID)
        if id ~= r.id then return end
    end
    local d = SLOT[dir]
    if not d or tx < 0 or ty < 0 or tx >= lim.w or ty >= lim.h or tx % 1 ~= 0 or ty % 1 ~= 0 then return end
    local i = tx * 3 + 1
    local b1, b2, b3 = byte(r.rows[ty + 1], i, i + 2)
    return floor((b1 + b2 * 256 + b3 * 65536) / d) % 8
end
-- whether ns.TerrainClass answers for the zone mapID now
function ns.TerrainReady(mapID)
    local r = ready
    if not r or not allowed[mapID] then return false end
    if mapID == r.map or mapID == r.id then return true end
    local _, id = Block(mapID)
    return id ~= nil and id == r.id
end
-- who is told: fn("ready", mapID) when a zone is unpacked
function ns.TerrainListen(fn) listeners[#listeners + 1] = fn end
-- (T1) "Route around terrain (estimated)": on unless turned off
function ns.TerrainOptionOn() return not (ns.db and ns.db.routeTerrainOff) end
-- (R1, for T2) The terrain is used - and unpacked - only while "Route around terrain (estimated)" and the S1 switch
-- "Route line and arrow follow your ridden paths" are both on (Ways.lua reads routeWaysOff the same way).
function ns.TerrainEnabled()
    local db = ns.db
    return db ~= nil and not db.routeTerrainOff and not db.routeWaysOff
end
-- (R1, for T2) one of the two switches changed (Options.lua): off - the job ends and the unpacked zone goes; on
-- again - the player's zone is asked for
function ns.TerrainOptionChanged()
    if ns.TerrainEnabled() then
        local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
        seenMap = map or nil
        if map then Request(map, true) end
    else
        job, ready, seenMap = nil, nil, nil
        frame:Hide()
    end
end
-- for the tests: what is unpacked and what is being
function ns.TerrainState()
    return {
        ready = ready and { map = ready.map, id = ready.id, bytes = ready.bytes, work = ready.work, frames = ready.frames,
            longest = ready.longest, seconds = ready.seconds },
        job = job and { map = job.map, id = job.id, row = job.row, frames = job.frames, work = job.work, longest = job.longest,
            inHeader = job.inHeader == true, player = job.player },
        driver = driver, own = frame:IsShown() and true or false,
        refused = lastRefused, failed = lastFailed,
    }
end

-- /gcr mapdiag terrain: the data, the player's zone, what is unpacked (English, as the other diagnosis lines)
function ns.TerrainDiag()
    local d = Data()
    if not d then
        ns.Print("terrain: no data (Data/Terrain.lua not loaded).")
        return
    end
    local zones, chars = 0, 0
    for _, z in pairs(d.zones) do
        zones = zones + 1
        chars = chars + (type(z.data) == "string" and #z.data or 0)
    end
    local function Name(map) return tostring(ns.GetZoneName and ns.GetZoneName(map) or map) end
    ns.Print(("terrain: data of client build %s (generated %s), %d zones, %d bytes packed; cities have none."):format(
        tostring(d.build), tostring(d.generated), zones, chars))
    local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
    if map then
        local z = Block(map)
        local lim = z and Limits(map, z)
        print(("  your zone %s (%d): mask %s"):format(Name(map), map, z and (lim and ("yes, %d x %d squares shared with the client"):format(lim.w, lim.h)
            or "yes, but the zone's size differs - not used") or "no"))
    end
    if ready then
        print(("  unpacked: %s (%d), %d bytes, %.1f ms of work in %d frames (longest %.2f ms), %.2f s from the start"):format(
            Name(ready.map), ready.map, ready.bytes, ready.work, ready.frames, ready.longest, ready.seconds))
    else
        print("  unpacked: none")
    end
    if job then
        print(("  unpacking: %s (%d), row %d of %d, %d frames so far"):format(Name(job.map), job.map, job.row, job.z.h, job.frames))
    end
    if lastFailed then print(("  failed: %s (%d) - %s"):format(Name(lastFailed.map), lastFailed.map, lastFailed.err)) end
    print(("  option \"Route around terrain (estimated)\": %s - the loader follows it, and the route line and the arrow lead around what it marks as impassable (estimated)%s"):format(
        ns.TerrainOptionOn() and "on" or "off",
        (ns.db and ns.db.routeWaysOff) and " (\"Route line and arrow follow your ridden paths\" is off: nothing is unpacked)" or ""))
end
