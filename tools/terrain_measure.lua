-- (0.2.6 T1, Gelände) Measures Data/Terrain.lua and Terrain.lua alone, outside the mini WoW of the smoke test:
-- the file's size, Lua memory before and after loading it, after unpacking the largest zone (the Barrens), the
-- highest point on a zone change, the frames of unpacking (the loader's own work in each) and the time of one
-- ns.TerrainClass. Only measures; changes nothing.
--
--   luajit tools/terrain_measure.lua <Gathercraft folder> [jit=off|on] [zones=all] [late=0.9]
--
-- (0.2.6-terrain2) late=<ms>: Codex' probe on the real clock - in each zone's first frame the loader's second look
-- at the clock comes <ms> later (as if the frame's first work had taken that long); the frame times are read with
-- the same clock, so the late time is in them.
-- jit=off (the default) runs LuaJIT's interpreter: nearer to the game's Lua 5.1, which is slower still - the
-- loader's portions are cut by the clock, so a slower Lua makes more frames, not longer ones. The clock is the
-- high-resolution counter of Windows (ffi) where there is one, else os.clock (1 ms steps on Windows).
-- Memory is collectgarbage("count") of LuaJIT; the game's Lua 5.1 keeps strings about as large.
local ROOT = arg[1] or "."
local opts = {}
for i = 2, #arg do
    local k, v = arg[i]:match("^(%w+)=(.+)$")
    if k then opts[k] = v end
end
if jit and opts.jit ~= "on" then jit.off() jit.flush() end

-- the clock in ms
local Clock, hires
do
    local ok, ffi = pcall(require, "ffi")
    if ok and ffi.os == "Windows" then
        ffi.cdef [[ int QueryPerformanceCounter(int64_t *c); int QueryPerformanceFrequency(int64_t *f); ]]
        local c, f = ffi.new("int64_t[1]"), ffi.new("int64_t[1]")
        ffi.C.QueryPerformanceFrequency(f)
        local per = tonumber(f[0]) / 1000
        Clock = function() ffi.C.QueryPerformanceCounter(c) return tonumber(c[0]) / per end
        hires = true
    else
        Clock = function() return os.clock() * 1000 end
    end
end
-- (late=) the clock the loader and the frame times read: the real one, plus the late time once per zone
local LATE = tonumber(opts.late or "0") or 0
local shift, calls, armed = 0, 0, false
local function LoaderClock()
    calls = calls + 1
    if armed and calls == 2 then shift = shift + LATE end
    return Clock() + shift
end

-- the little of the game the two files need
debugprofilestop = Clock
local NOW = 0
GetTime = function() return NOW end
local frames = {}
CreateFrame = function()
    local f = { shown = true, scripts = {} }
    function f:Hide() self.shown = false end
    function f:Show() self.shown = true end
    function f:SetScript(k, fn) self.scripts[k] = fn end
    function f:GetScript(k) return self.scripts[k] end
    function f:IsShown() return self.shown end
    function f:RegisterEvent() end
    frames[#frames + 1] = f
    return f
end
C_Map = { GetBestMapForUnit = function() return nil end }
local ns = { db = {} }
ns.Print = function(...) print(...) end

local function KB() return collectgarbage("count") end
local function Full() collectgarbage("collect") collectgarbage("collect") return KB() end

local size = assert(io.open(ROOT .. "/Data/Terrain.lua", "rb")):seek("end")
local m0 = Full()
assert(loadfile(ROOT .. "/Data/Terrain.lua"))("Gathercraft", ns)
local m1 = Full()
local D = GathercraftTerrainData
ns.PathsGrid = function(mapID) local z = D.zones[D.same[mapID] or mapID] if z then return z.w, z.h end end
ns.PathsZoneSize = function(mapID) local z = D.zones[D.same[mapID] or mapID] if z then return z.yw, z.yh end end
assert(loadfile(ROOT .. "/Terrain.lua"))("Gathercraft", ns)
ns.TerrainClock = LoaderClock
local m2 = Full()
local chars, zones = 0, 0
for _, z in pairs(D.zones) do chars, zones = chars + #z.data, zones + 1 end
print(("terrain measure (%s, %s%s)"):format(jit and (jit.status() and "LuaJIT, JIT on" or "LuaJIT, JIT off") or _VERSION,
    hires and "high-resolution clock" or "os.clock", LATE > 0 and (", each zone's first portion %.2f ms late"):format(LATE) or ""))
print(("file Data/Terrain.lua %d bytes, %d zones, %d data characters"):format(size, zones, chars))
print(("Lua memory: %.0f KB before, %.0f KB after Data/Terrain.lua (+%.0f KB), %.0f KB after Terrain.lua (+%.0f KB)"):format(m0, m1, m1 - m0, m2, m2 - m1))

-- unpack one zone frame by frame, as the game's frames call the loader; the loader's own time per frame
local function Unpack(mapID, watchPeak)
    assert(ns.TerrainRequest(mapID), "not taken: " .. mapID)
    local work, longest, n, peak = 0, 0, 0, KB()
    while not ns.TerrainReady(mapID) do
        calls, armed = 0, n == 0 and LATE > 0
        local t0 = LoaderClock()
        calls = 0 -- (Tick's own start is look 1, the loader's first look after it look 2)
        ns.TerrainTick()
        armed = false
        local dt = LoaderClock() - t0
        n, work = n + 1, work + dt
        if dt > longest then longest = dt end
        NOW = NOW + 1 / 60
        if watchPeak then peak = math.max(peak, KB()) end
        local st = ns.TerrainState()
        assert(not st.failed, st.failed and st.failed.err)
        assert(n < 1e6)
    end
    return n, work, longest, peak
end

-- the Barrens: memory after, frames
local n, work, longest = Unpack(1413)
local m3 = KB()
local m3f = Full()
print(("Barrens (406 x 271): %d frames, %.1f ms of work, longest frame %.3f ms, mean %.3f ms"):format(n, work, longest, work / n))
print(("Lua memory after unpacking the Barrens: %.0f KB as it is, %.0f KB after a full collect (+%.0f KB on the data loaded)"):format(m3, m3f, m3f - m2))

-- a zone change: the Barrens unpacked, then Winterspring, then the Barrens again; the highest count while it goes
local zoneOrder = { 1452, 1413 }
for _, z in ipairs(zoneOrder) do
    local before = KB()
    local n2, w2, l2, peak = Unpack(z, true)
    print(("zone change to %d: %d frames, %.1f ms of work, longest %.3f ms; Lua memory %.0f KB before, highest %.0f KB while unpacking (garbage not yet collected), %.0f KB after a full collect"):format(
        z, n2, w2, l2, before, peak, Full()))
end

-- every zone: frames and the longest frame
if opts.zones == "all" then
    local all, worst, worstZone, total = 0, 0, nil, 0
    local ids = {}
    for id in pairs(D.zones) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local nz, wz, lz = Unpack(id)
        all, total = all + nz, total + wz
        if lz > worst then worst, worstZone = lz, id end
    end
    print(("all %d zones one after another: %d frames, %.1f ms of work, longest frame %.3f ms (zone %d)"):format(#ids, all, total, worst, worstZone))
end

-- access: random squares and directions of the zone unpacked
Unpack(1413)
local z = D.zones[1413]
local N = 1000000
local seed = 12345
local function Rand(m) seed = (seed * 1103515245 + 12345) % 2147483648 return seed % m end
local q = {}
for i = 1, 3 * 1000 do q[i] = Rand(1000000) end
local dirs = { 0, 1, 2, 3, 5, 6, 7, 8 }
local TC = ns.TerrainClass
local t0 = Clock()
local s = 0
for i = 1, N do
    local r = q[(i % 3000) + 1]
    local c = TC(1413, r % z.w, r % z.h, dirs[(i % 8) + 1])
    s = s + c
end
local dt = Clock() - t0
print(("ns.TerrainClass: %d calls in %.1f ms, %.3f microseconds a call (sum %d)"):format(N, dt, dt * 1000 / N, s))
