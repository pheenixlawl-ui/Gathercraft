-- (0.2.6 T1, Gelände) The terrain data and its loader (Data/Terrain.lua, Terrain.lua): the order "Gelände T1" of
-- 30.11.2026 and Codex' points before T1's acceptance. Called by tools/smoke_test.lua, one step per part:
-- assert(loadfile(ROOT .. "/tools/terrain_test.lua"))()(part, H).
--   data    the file: its header sentence and build, 44 zones (no city), each zone's header, Hyjal = 2482, the alias
--           2665 -> 2521, at most 0.9 MB, in the TOC before Starter.lua
--   decode  every square of every zone in all 8 directions as the generator wrote it (tools/terrain_expect.lua:
--           the count of each class per direction and a hash over the squares in row order)
--   slots   the directions are Paths.lua's: its Dir() read through ns.PathsPiece; a step and the step back agree
--           in the data with Paths' offsets (and not with a mirrored or swapped one); the grid is ns.PathsGrid's
--   bounds  nil outside a zone's grid, for dir 4 and wrong arguments, in cities, without data, for a zone not unpacked
--   alias   Zephras Isle 2665 reads 2521's squares, all of them; asking for 2665 when 2521 is unpacked unpacks nothing
--   loader  portions of at most 2 ms a frame, the zone before let go, "ready" once, a zone change while unpacking,
--           a city keeps what is unpacked, a zone of another size is refused, the player's zone on a zone change
--   option  "Route around terrain (estimated)": on, saved, in every language, on Alerts under Farm runs, nothing reads it
--   diag    /gcr mapdiag terrain: data, mask, unpacked, bytes, the time it took
-- (0.2.6-terrain2, Codex' check of the T1 build, round 1)
--   guard      (M1) the size check bound to the map asked for: a Zephras 2665 of another size before, while and after
--              2521 unpacks; 1445 with a client 0.5 yd narrower - its column 210 outside the client's grid is nil
--   citychange (M2) the player's job ends on a city or a refused map: no work and no late "ready" after it; a zone
--              already unpacked stays on a city visit; a job asked for by T2 (a target zone) goes on
--   budget     (M3) the frame's start counts for the whole portion, the tables of the header too: a first portion
--              0.90 ms late (Codex' probe); the header itself can give way
--   alias2     (N1) "ready" for every map asked for that the block makes readable (2521 and 2665)
--   enabled    (for T2) ns.TerrainEnabled() and the loader follow "Route around terrain (estimated)" and the S1 switch
--              "Route line and arrow follow your ridden paths": off - no unpacking, the job ends, the zone is let go;
--              on again - the player's zone
--   perf       (for T2) /gcr perf on has a part "Terrain" with the loader's frames
--   driver     (T2 Nachtrag 2, part B) ns.TerrainStep(deadline) works up to an absolute deadline on the loader's clock
--              (also with the first look late) and says whether work is left; ns.TerrainSetDriver(true): the loader's
--              own frame does nothing; the driver switched while unpacking: nothing lost, nothing done twice
local BUILD = "1.60.1.71139"
local SENTENCE = "Terrain data (walkable/steep/water per 25-yd cell) derived from the WoW: Forever client terrain. No models or textures are included."
local CITIES = { 1453, 1454, 1455, 1456, 1457, 1458 }
local DIRS = { 0, 1, 2, 3, 5, 6, 7, 8 }

return function(part, H)
    local ns = H.ns
    local D = assert(GathercraftTerrainData, "no GathercraftTerrainData (Data/Terrain.lua not loaded)")
    local HBD = LibStub("HereBeDragons-2.0")
    local function Read(name) local f = assert(io.open(H.root .. "/" .. name, "rb")) local s = f:read("*a") f:close() return s end
    -- the client's zone sizes as the data's (the mock knows only a few zones): one zone, or all
    local keepSize, keepClock = HBD.GetZoneSize, ns.TerrainClock
    local sizes = {}
    local function SizeOf(mapID, w, h) sizes[mapID] = { w, h } end
    HBD.GetZoneSize = function(self, mapID)
        local s = sizes[mapID]
        if s then return s[1], s[2] end
        return keepSize(self, mapID)
    end
    -- (0.2.6-terrain2) the loader works only with both switches on: on for the part, as they were after it
    local keepSwitches = { ns.db.routeTerrainOff, ns.db.routeWaysOff }
    ns.db.routeTerrainOff, ns.db.routeWaysOff = nil, nil
    for id, z in pairs(D.zones) do SizeOf(id, z.yw, z.yh) end
    for alias, id in pairs(D.same) do SizeOf(alias, D.zones[id].yw, D.zones[id].yh) end
    -- unpack a zone at once (a clock that stands still: no portions) or by the ticks of a clock given
    local function Unpack(mapID, clock)
        ns.TerrainClock = clock or function() return 0 end
        assert(ns.TerrainRequest(mapID), "the zone " .. mapID .. " is not taken")
        local n = 0
        while not ns.TerrainReady(mapID) do
            n = n + 1
            assert(n < 100000, "the zone " .. mapID .. " is never ready")
            ns.TerrainTick()
            local st = ns.TerrainState()
            assert(not st.failed, "unpacking failed: " .. tostring(st.failed and st.failed.err))
        end
        return n
    end
    local function Value(mapID, tx, ty)
        local v = 0
        for k, d in ipairs(DIRS) do v = v + assert(ns.TerrainClass(mapID, tx, ty, d)) * 8 ^ (k - 1) end
        return v
    end
    -- (R1) a clock that goes on 0.01 ms at every look; ticks until the map is ready
    local fakeNow = 0
    local function Fake() fakeNow = fakeNow + 0.01 return fakeNow end
    local function Finish(mapID)
        local n = 0
        while not ns.TerrainReady(mapID) do
            n = n + 1
            assert(n < 10000, "the zone " .. mapID .. " is never ready")
            ns.TerrainTick()
        end
    end
    local function Told()
        local t = {}
        ns.TerrainListen(function(what, mapID) t[#t + 1] = what .. " " .. tostring(mapID) end)
        return t
    end
    local function Count(t, s, from)
        local c = 0
        for i = from or 1, #t do if t[i] == s then c = c + 1 end end
        return c
    end

    local ok, err = pcall(function()
        if part == "data" then
            local text = Read("Data/Terrain.lua")
            assert(#text <= 900 * 1024, "Data/Terrain.lua is " .. #text .. " bytes (the order: at most 0.9 MB)")
            assert(text:find("\n-- " .. SENTENCE .. "\n", 1, true), "the header lacks the sentence of F1.1 §7")
            assert(text:find("-- Client build " .. BUILD, 1, true), "the header lacks the build")
            assert(D.build == BUILD and D.format == 1 and type(D.generated) == "string" and D.generated:match("^%d%d%d%d%-%d%d%-%d%d$"),
                "the data's build, format, date")
            local n = 0
            for id, z in pairs(D.zones) do
                n = n + 1
                assert(z.build == BUILD and z.generated == D.generated and type(z.generator) == "string" and z.generator ~= "",
                    id .. ": the zone's header (build, date, generator)")
                assert(z.txmin == 0 and z.tymin == 0 and z.txmax == z.w - 1 and z.tymax == z.h - 1, id .. ": the grid's bounds")
                assert(math.ceil(z.yw / 25) == z.w and math.ceil(z.yh / 25) == z.h, id .. ": the grid is not the zone's size in 25-yd squares")
                assert(type(z.data) == "string" and z.data:match("^[A-Za-z0-9+/]+$"), id .. ": the data is not base64 characters")
            end
            assert(n == 44, n .. " zones (the order: 44)")
            for _, c in ipairs(CITIES) do assert(D.zones[c] == nil, "a city in the data: " .. c) end
            -- Hyjal is UiMap 2482 on Kalimdor (map 1; phase 1): its box 3989.58..6304.17 x -4395.83..-922.92
            local hy = assert(D.zones[2482], "no Mount Hyjal (2482)")
            assert(hy.w == 139 and hy.h == 93 and math.abs(hy.yw - 3472.918) < 0.01 and math.abs(hy.yh - 2314.583) < 0.01,
                ("Hyjal's grid %dx%d (%s x %s yd)"):format(hy.w, hy.h, hy.yw, hy.yh))
            -- (phase 1b) Zephras Isle 2665 has 2521's box: no block of its own
            assert(D.same[2665] == 2521 and D.zones[2665] == nil and D.zones[2521], "Zephras Isle 2665 -> 2521")
            local toc = Read("Gathercraft.toc"):gsub("\r", "")
            assert(toc:find("\nData\\Guides.lua\nData\\Terrain.lua\nTerrain.lua\nStarter.lua\n", 1, true),
                "the TOC: Data\\Terrain.lua and Terrain.lua after Data\\Guides.lua, before Starter.lua")
            local notice, readme = Read("NOTICE.md"), Read("README.md")
            assert(notice:find(SENTENCE, 1, true) and notice:find(BUILD, 1, true), "NOTICE.md lacks the terrain's origin")
            assert(readme:find(SENTENCE, 1, true), "README.md lacks the terrain's origin")

        elseif part == "decode" then
            local expect = assert(loadfile(H.root .. "/tools/terrain_expect.lua"))()
            local n, squares = 0, 0
            for id, e in pairs(expect) do
                local z = assert(D.zones[id], "no data for " .. id)
                assert(z.w == e.w and z.h == e.h, id .. ": the grid")
                Unpack(id)
                local counts, hash = {}, 0
                for k = 1, 8 do counts[k] = { 0, 0, 0, 0, 0, 0 } end
                for ty = 0, z.h - 1 do
                    for tx = 0, z.w - 1 do
                        local v = 0
                        for k, d in ipairs(DIRS) do
                            local c = ns.TerrainClass(id, tx, ty, d)
                            assert(c and c >= 0 and c <= 5, ("%d (%d,%d) dir %d: class %s"):format(id, tx, ty, d, tostring(c)))
                            counts[k][c + 1] = counts[k][c + 1] + 1
                            v = v + c * 8 ^ (k - 1)
                        end
                        hash = (hash * 31 + v) % 2147483647
                    end
                end
                for k = 1, 8 do
                    for c = 1, 6 do
                        assert(counts[k][c] == e.counts[k][c], ("%d: dir %d class %d - %d squares, the generator %d"):format(id, DIRS[k], c - 1, counts[k][c], e.counts[k][c]))
                    end
                end
                assert(hash == e.hash, ("%d: the squares differ from the generator's (hash %d, %d)"):format(id, hash, e.hash))
                n, squares = n + 1, squares + z.w * z.h
            end
            assert(n == 44, n .. " zones checked")
            H.note("MEASURE terrain decode:", n, "zones,", squares, "squares, 8 directions each, as the generator wrote them")

        elseif part == "slots" then
            -- Paths.lua's directions, through its own storage: a piece per direction, its count = dir + 1
            local keepPaths = ns.db.paths
            local Z, TX, TY = 2482, 40, 30
            local e = {}
            for d = 0, 8 do e[(TY * 1024 + TX) * 9 + d] = ((100 * 256) + d + 1) * 16384 + 1 end
            ns.db.paths = { zones = { [Z] = { e = e } } }
            local dirOf = {}
            for dy = -1, 1 do
                for dx = -1, 1 do
                    local count = ns.PathsPiece(Z, TX, TY, dx, dy)
                    dirOf[dx .. "," .. dy] = assert(count, "no piece") - 1
                end
            end
            ns.db.paths = keepPaths
            -- the same as the function in Paths.lua's text (its line "local function Dir")
            local src = Read("Paths.lua"):match("\nlocal function Dir%(dx, dy%) return ([^\n]-) end\n")
            assert(src, "Paths.lua: no line 'local function Dir(dx, dy) return ... end'")
            local Dir = assert(loadstring("return function(dx, dy) return " .. src .. " end"))()
            for dy = -1, 1 do
                for dx = -1, 1 do assert(Dir(dx, dy) == dirOf[dx .. "," .. dy], "Paths' Dir and its storage differ") end
            end
            assert(dirOf["0,0"] == 4, "the middle is not 4")
            -- a step and the step back: the same class in the data (phase 1c: 99.8 % in Hyjal), and a drop "only down"
            -- is steep or blocked back up (90 %) - with Paths' offsets, not with a mirrored or swapped grid
            Unpack(Z)
            local z = D.zones[Z]
            local function Agree(map)
                local same, all, down, downBack = 0, 0, 0, 0
                for dy = -1, 1 do
                    for dx = -1, 1 do
                        if dx ~= 0 or dy ~= 0 then
                            -- (the key by %d: -0 is "-0" as text)
                            local d, back = dirOf[dx .. "," .. dy], dirOf[("%d,%d"):format(-dx, -dy)]
                            assert(d and back, "no direction for " .. dx .. "," .. dy)
                            local ox, oy = map(dx, dy)
                            for ty = 1, z.h - 2 do
                                for tx = 1, z.w - 2 do
                                    local c, r = ns.TerrainClass(Z, tx, ty, d), ns.TerrainClass(Z, tx + ox, ty + oy, back)
                                    all = all + 1
                                    if c == r then same = same + 1 end
                                    if c == 3 then
                                        down = down + 1
                                        if r == 1 or r == 2 then downBack = downBack + 1 end
                                    end
                                end
                            end
                        end
                    end
                end
                return same / all, downBack / math.max(1, down)
            end
            local s, dn = Agree(function(dx, dy) return dx, dy end)
            assert(s >= 0.99 and dn >= 0.85, ("Paths' offsets: a step and its way back agree %.4f, a drop is steep/blocked back up %.3f"):format(s, dn))
            for name, map in pairs({ swapped = function(dx, dy) return dy, dx end, ["mirrored x"] = function(dx, dy) return -dx, dy end,
                ["mirrored y"] = function(dx, dy) return dx, -dy end }) do
                local s2 = Agree(map)
                assert(s2 < 0.95, ("a %s grid agrees as well (%.4f): the check tells nothing"):format(name, s2))
            end
            H.note(("MEASURE terrain slots: Hyjal, a step and its way back agree %.4f, a drop only down is steep/blocked back up %.3f"):format(s, dn))
            -- the grid is Paths.lua's: ns.PathsGrid and ns.PathsSquare at the zone's corners
            for id, zz in pairs(D.zones) do
                local w, h = ns.PathsGrid(id)
                assert(w == zz.w and h == zz.h, ("%d: ns.PathsGrid %sx%s, the data %dx%d"):format(id, tostring(w), tostring(h), zz.w, zz.h))
                -- the middle of the first square and of the one before the last: the same square (the last one may be a
                -- hair wide - Dustwallow Marsh is 5250.0001 yd, 211 squares - and the zone's edge its first part)
                for _, t in ipairs({ { 0, 0 }, { zz.w - 2, zz.h - 2 } }) do
                    local sx, sy = ns.PathsSquare(id, (t[1] + 0.5) * 25 / zz.yw, (t[2] + 0.5) * 25 / zz.yh)
                    assert(sx == t[1] and sy == t[2], ("%d: ns.PathsSquare of square (%d,%d) is (%s,%s)"):format(id, t[1], t[2], tostring(sx), tostring(sy)))
                end
                local ex, ey = ns.PathsSquare(id, 0.999999, 0.999999)
                assert(ex <= zz.w - 1 and ex >= zz.w - 2 and ey <= zz.h - 1 and ey >= zz.h - 2, id .. ": ns.PathsSquare at the far corner")
            end

        elseif part == "bounds" then
            Unpack(1413)
            local z = D.zones[1413]
            assert(ns.TerrainClass(1413, 0, 0, 5) and ns.TerrainClass(1413, z.w - 1, z.h - 1, 0), "the corners have classes")
            for _, a in ipairs({ { -1, 0, 5 }, { 0, -1, 5 }, { z.w, 0, 3 }, { 0, z.h, 1 }, { z.w - 1, z.h, 1 }, { 1.5, 2, 5 }, { 1, 2.5, 5 },
                { 1, 2, 4 }, { 1, 2, 9 }, { 1, 2, -1 }, { 1, 2, nil }, { 1, 2, 2.5 }, { "1", 2, 5 }, { 1, nil, 5 }, { 0 / 0, 2, 5 }, { 1 / 0, 2, 5 } }) do
                assert(ns.TerrainClass(1413, a[1], a[2], a[3]) == nil, ("(%s, %s) dir %s is not nil"):format(tostring(a[1]), tostring(a[2]), tostring(a[3])))
            end
            -- cities and maps without data: nil, nothing asked for, what is unpacked stays
            for _, c in ipairs(CITIES) do
                SizeOf(c, 1000, 700)
                assert(ns.TerrainRequest(c) == false and ns.TerrainClass(c, 1, 1, 5) == nil and not ns.TerrainReady(c), "city " .. c)
            end
            for _, m in ipairs({ 1414, 947, 9999, "1413", nil }) do
                assert(not ns.TerrainRequest(m) and ns.TerrainClass(m, 1, 1, 5) == nil, "no data: " .. tostring(m))
            end
            assert(ns.TerrainReady(1413) and ns.TerrainState().job == nil, "a city or no data let the unpacked zone go")
            -- a zone with data, not unpacked: nil
            assert(ns.TerrainClass(1411, 1, 1, 5) == nil and not ns.TerrainReady(1411), "Durotar answers while the Barrens are unpacked")

        elseif part == "alias" then
            Unpack(2521)
            local z = D.zones[2521]
            assert(ns.TerrainRequest(2665) and ns.TerrainState().job == nil, "2665 unpacks again what 2521 has")
            assert(ns.TerrainReady(2665), "2665 not ready with 2521")
            for ty = 0, z.h - 1 do
                for tx = 0, z.w - 1 do
                    assert(Value(2665, tx, ty) == Value(2521, tx, ty), ("(%d,%d): 2665 and 2521 differ"):format(tx, ty))
                end
            end
            assert(ns.TerrainClass(2665, z.w, 0, 5) == nil, "2665 outside its grid")

        elseif part == "loader" then
            local told = {}
            ns.TerrainListen(function(what, mapID) told[#told + 1] = what .. " " .. tostring(mapID) end)
            -- a clock that goes on 0.01 ms at every look (as the ways' in this test): the portions and their time
            local now = 0
            local function Fake() now = now + 0.01 return now end
            Unpack(1411)
            assert(told[#told] == "ready 1411", "no ready for Durotar")
            local was = #told
            assert(ns.TerrainRequest(1413) and not ns.TerrainReady(1411), "Durotar is not let go when the Barrens start")
            ns.TerrainClock = Fake
            local frames, longest = 0, 0
            while not ns.TerrainReady(1413) do
                local t0 = now
                ns.TerrainTick()
                frames = frames + 1
                longest = math.max(longest, now - t0)
                assert(frames < 10000, "the Barrens are never ready")
            end
            assert(frames > 5, "the Barrens in " .. frames .. " frames: no portions")
            assert(longest <= 2, ("a frame of unpacking took %.2f ms (the order: 2 ms)"):format(longest))
            -- (measured with tools/terrain_measure.lua: 1.5 ms of portion made frames of up to 1.9 ms with the row's
            -- string and the garbage collector) a portion of 1.25 ms and the clock asked after each row too: at most
            -- 1.25 ms and the few looks round the frame (each 0.01 ms in this clock; with 1.5 ms it was 1.54)
            assert(longest <= 1.25 + 0.05, ("a frame of unpacking took %.3f ms in the clock of the test (a portion: 1.25 ms)"):format(longest))
            assert(#told == was + 1 and told[#told] == "ready 1413", "ready not once for the Barrens: " .. table.concat(told, ", ", was + 1))
            local st = ns.TerrainState().ready
            assert(st.map == 1413 and st.bytes == 406 * 271 * 3 and st.frames == frames, "the state of the Barrens")
            -- another zone while unpacking: the one being unpacked goes, only the new one is ready
            was = #told
            assert(ns.TerrainRequest(1411))
            ns.TerrainTick() ns.TerrainTick()
            assert(ns.TerrainState().job.row > 0 and ns.TerrainState().job.map == 1411, "Durotar is not being unpacked")
            assert(ns.TerrainRequest(1412))
            local n = 0
            while not ns.TerrainReady(1412) do n = n + 1 ns.TerrainTick() assert(n < 10000) end
            assert(#told == was + 1 and told[#told] == "ready 1412" and not ns.TerrainReady(1411), "a zone change while unpacking: " .. table.concat(told, ", ", was + 1))
            -- a zone of another size than the data's (a changed client): refused, nothing unpacked, what is unpacked stays
            SizeOf(1411, D.zones[1411].yw + 30, D.zones[1411].yh)
            assert(ns.TerrainRequest(1411) == false and ns.TerrainState().refused == 1411 and ns.TerrainReady(1412), "a zone of another size")
            SizeOf(1411, D.zones[1411].yw + 0.5, D.zones[1411].yh - 0.5)
            assert(ns.TerrainRequest(1411), "half a yard off is the same zone")
            n = 0
            while not ns.TerrainReady(1411) do n = n + 1 ns.TerrainTick() assert(n < 10000) end
            -- the player's zone, on a zone change; a city after it keeps the zone
            local keepMap = H.player.map
            H.player.map = 1413
            H.fire("ZONE_CHANGED_NEW_AREA")
            assert(ns.TerrainState().job and ns.TerrainState().job.map == 1413, "the player's zone is not unpacked on a zone change")
            n = 0
            while not ns.TerrainReady(1413) do n = n + 1 ns.TerrainTick() assert(n < 10000) end
            H.player.map = 1454
            H.fire("ZONE_CHANGED_NEW_AREA")
            assert(ns.TerrainReady(1413) and ns.TerrainState().job == nil, "a city let the Barrens go")
            H.player.map = keepMap

        elseif part == "option" then
            local L = ns.L
            local label = "Route around terrain (estimated)"
            local keep = ns.db.routeTerrainOff
            ns.db.routeTerrainOff = nil
            assert(ns.TerrainOptionOn() == true, "the option is not on by default")
            ns.ToggleOptions()
            local used = ns.OptionsUsedHeight()
            assert(used.alerts == 420 and used.alerts <= 440, "Alerts goes down to " .. tostring(used.alerts) .. " px (394 + one row)")
            local page
            for _, f in ipairs(H.allFrames) do if f.key == "alerts" then page = f end end
            assert(page, "no page Alerts")
            local function On(text, kind)
                for _, f in ipairs(H.allFrames) do
                    if f.__parent == page and f.__kind == kind and f:GetText() == L[text] then return f end
                end
            end
            local fs = assert(On(label, "FontString"), "the switch is not on Alerts")
            local ring = assert(On("Show the search range on the minimap during farm runs", "FontString"), "no search range switch")
            local cb, rcb = fs.__pts.LEFT[1], ring.__pts.LEFT[1]
            assert(cb.__pts.TOPLEFT[2] == rcb.__pts.TOPLEFT[2] - 26 and cb.__pts.TOPLEFT[1] == rcb.__pts.TOPLEFT[1], "not the row under the search range")
            assert(cb:GetChecked() == true or cb.get() == true, "the switch is not on")
            cb:SetChecked(false) cb.__scripts.OnClick(cb)
            assert(ns.db.routeTerrainOff == true and ns.TerrainOptionOn() == false, "off is not saved")
            cb:SetChecked(true) cb.__scripts.OnClick(cb)
            assert(ns.db.routeTerrainOff == nil and ns.TerrainOptionOn() == true, "on is not saved as nil")
            -- every language has it, one row on the page (the width of the layout test: 6 px, 11 px for a wide character)
            local function width(text)
                local px = 0
                for c in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do px = px + (#c >= 3 and 11 or 6) end
                return px
            end
            local langs = 0
            for lang, dict in pairs(ns.Locales) do
                langs = langs + 1
                assert(type(dict[label]) == "string" and dict[label] ~= "" and dict[label] ~= label, lang .. " lacks " .. label)
                assert(width(dict[label]) <= 510 - 28, lang .. ": the label does not fit")
            end
            assert(langs >= 9, "the translations: " .. langs)
            -- only Options.lua, Terrain.lua and (T2: the ways around terrain) Ways.lua know its field
            assert(Read("Ways.lua"):find("routeTerrainOff", 1, true), "T2: Ways.lua reads the option")
            for _, f in ipairs({ "Route.lua", "Paths.lua", "UI.lua", "Pins.lua", "Core.lua", "Main.lua" }) do
                assert(not Read(f):find("routeTerrainOff", 1, true), f .. " reads the option")
            end
            ns.db.routeTerrainOff = keep
            ns.ShowOptionsSection("general")

        elseif part == "diag" then
            local log = H.log
            local function Lines(cmd)
                local mark = #log
                H.slash(cmd)
                local t = {}
                for i = mark + 1, #log do t[#t + 1] = log[i] end
                return table.concat(t, "\n")
            end
            assert(Lines("mapdiag"):find("/gcr mapdiag terrain", 1, true), "the mapdiag help does not name /gcr mapdiag terrain")
            local keepMap = H.player.map
            Unpack(1411)
            H.player.map = 1411
            local out = Lines("mapdiag terrain")
            for _, want in ipairs({ "terrain: data of client build " .. BUILD, "44 zones", ("%d bytes packed"):format((function()
                local c = 0 for _, z in pairs(D.zones) do c = c + #z.data end return c end)()), "(1411): mask yes",
                "unpacked: ", "(1411), " .. (212 * 141 * 3) .. " bytes", "ms of work in", "frames (longest", "s from the start",
                "\"Route around terrain (estimated)\": on - the loader follows it, and the route line and the arrow lead around what it marks as impassable (estimated)" }) do
                assert(out:find(want, 1, true), "/gcr mapdiag terrain does not say '" .. want .. "':\n" .. out)
            end
            H.player.map = 1454
            assert(Lines("mapdiag terrain"):find("(1454): mask no", 1, true), "a city: mask no")
            H.player.map = keepMap

        elseif part == "guard" then
            local z1 = D.zones[2521]
            Unpack(1411)
            -- 2665 30 yd wider than its block: refused cold, while 2521 unpacks and after
            SizeOf(2665, z1.yw + 30, z1.yh)
            assert(ns.TerrainRequest(2665) == false, "a 2665 of another size is taken cold")
            ns.TerrainClock = Fake
            assert(ns.TerrainRequest(2521), "2521 is not taken")
            ns.TerrainTick()
            assert(ns.TerrainState().job and ns.TerrainState().job.id == 2521, "2521 is not being unpacked")
            assert(ns.TerrainRequest(2665) == false, "a 2665 of another size is taken while 2521 unpacks")
            Finish(2521)
            assert(ns.TerrainRequest(2665) == false, "a 2665 of another size is taken when 2521 is unpacked")
            assert(not ns.TerrainReady(2665), "a 2665 of another size is ready")
            assert(ns.TerrainClass(2665, 97, 8, 5) == nil, "a 2665 of another size answers: " .. tostring((ns.TerrainClass(2665, 97, 8, 5))))
            assert(ns.TerrainClass(2521, 97, 8, 5) ~= nil and ns.TerrainReady(2521), "2521 no longer answers")
            -- its own size again: 2665 reads 2521's squares
            SizeOf(2665, z1.yw, z1.yh)
            assert(ns.TerrainRequest(2665) and ns.TerrainReady(2665), "2665 of its own size not ready")
            assert(ns.TerrainClass(2665, 97, 8, 5) == ns.TerrainClass(2521, 97, 8, 5), "2665 and 2521 differ")
            -- 1445 (5250.0001 yd, 211 columns): a client 0.5 yd narrower has 210 - column 210 is outside its grid
            local z2 = D.zones[1445]
            SizeOf(1445, z2.yw - 0.5, z2.yh)
            assert(ns.PathsGrid(1445) == 210, "test setup: the client's grid " .. tostring(ns.PathsGrid(1445)))
            Unpack(1445)
            assert(ns.TerrainClass(1445, 210, 0, 5) == nil, "1445: column 210 outside the client's grid answers " .. tostring((ns.TerrainClass(1445, 210, 0, 5))))
            assert(ns.TerrainClass(1445, 209, 0, 5) ~= nil, "1445: column 209 does not answer")
            SizeOf(1445, z2.yw, z2.yh)
            assert(ns.TerrainRequest(1445) and ns.TerrainClass(1445, 210, 0, 5) ~= nil, "1445 of the data's size: column 210 does not answer")

        elseif part == "citychange" then
            local told = Told()
            local keepMap = H.player.map
            local function StartBarrens()
                Unpack(1411)
                ns.TerrainClock = Fake
                H.player.map = 1413
                H.fire("ZONE_CHANGED_NEW_AREA")
                local j = ns.TerrainState().job
                assert(j and j.map == 1413, "the Barrens are not asked for on entering them")
                ns.TerrainTick()
                assert(ns.TerrainState().job.row > 0, "test setup: no row of the Barrens done")
            end
            for _, case in ipairs({ { 1456, "Thunder Bluff" }, { 1454, "Orgrimmar" }, { 1411, "a map whose mask is refused" } }) do
                StartBarrens()
                if case[1] == 1411 then SizeOf(1411, D.zones[1411].yw + 30, D.zones[1411].yh) end
                local mark = #told
                H.player.map = case[1]
                H.fire("ZONE_CHANGED_NEW_AREA")
                assert(ns.TerrainState().job == nil, "the Barrens' job goes on in " .. case[2])
                for _ = 1, 40 do ns.TerrainTick() end
                assert(#told == mark and not ns.TerrainReady(1413), "a late ready in " .. case[2] .. ": " .. table.concat(told, ", ", mark + 1))
                SizeOf(1411, D.zones[1411].yw, D.zones[1411].yh)
            end
            -- a zone already unpacked stays on a short city visit (T1)
            Unpack(1413)
            H.player.map = 1456
            H.fire("ZONE_CHANGED_NEW_AREA")
            assert(ns.TerrainReady(1413), "the unpacked Barrens are let go in a city")
            -- a job asked for by T2 (a route's target zone) is not the player's: it goes on in a city
            ns.TerrainClock = Fake
            assert(ns.TerrainRequest(1411))
            ns.TerrainTick()
            H.player.map = 1454
            H.fire("ZONE_CHANGED_NEW_AREA")
            assert(ns.TerrainState().job and ns.TerrainState().job.map == 1411, "a target zone's job ends in a city")
            Finish(1411)
            H.player.map = keepMap

        elseif part == "follow" then
            -- (Sven's live test of 0.2.6-m3, 01.12.) Ashenvale unpacked, ridden into the Barrens without a run: the
            -- Barrens were unpacked minutes later. The zone event comes at the border of the areas; the client's map
            -- of the player's place may still be the old one then, and changes later without any event.
            assert(type(ns.TerrainWatch) == "function", "no ns.TerrainWatch: the loader's look at the player's map, as the game calls it each frame")
            local keepMap = H.player.map
            local told = Told()
            -- a frame of the game, s seconds later: the clock of the frames alone goes on (no timer of the mock runs,
            -- so no frame script of another step's leftovers works on the loader's job meanwhile)
            local time, at = GetTime, GetTime()
            GetTime = function() return at end
            local function Later(s)
                at = at + s
                ns.TerrainWatch()
            end
            local ok, err = pcall(function()
                H.player.map = 1411
                Unpack(1411)
                Later(3)
                ns.TerrainClock = Fake
                -- 1. the event at the border while the client's map is still Durotar: nothing to do; then the map is
                -- the Barrens, without an event, no run - asked for within a few seconds, the loader's own frame works
                H.fire("ZONE_CHANGED_NEW_AREA")
                local st = ns.TerrainState()
                assert(st.ready and st.ready.map == 1411 and not st.job, "test setup: Durotar unpacked, the event changes nothing")
                local mark = #told
                H.player.map = 1413
                Later(0.5)
                Later(2.5)
                st = ns.TerrainState()
                assert(st.job and st.job.map == 1413, "3 s after the player's map changed without an event: the Barrens are not asked for")
                assert(st.driver == false and st.own == true, "no run: the loader's own frame works")
                Finish(1413)
                assert(#told == mark + 1 and told[#told] == "ready 1413" and ns.TerrainReady(1413), "the Barrens ready once: " .. table.concat(told, ", ", mark + 1))
                -- ... standing there: nothing asked for again
                mark = #told
                for _ = 1, 5 do Later(2) end
                st = ns.TerrainState()
                assert(not st.job and st.ready.map == 1413 and #told == mark, "the zone is asked for again while the player stays")
                -- 2. into a city without an event: the unpacked zone stays; a job of the player's ends there
                H.player.map = 1454
                Later(3)
                assert(ns.TerrainReady(1413) and not ns.TerrainState().job, "the unpacked Barrens are let go in a city")
                H.player.map = 1411
                Later(3)
                ns.TerrainTick()
                st = ns.TerrainState()
                assert(st.job and st.job.map == 1411 and st.job.row > 0, "test setup: Durotar is being unpacked")
                mark = #told
                H.player.map = 1454
                Later(3)
                assert(ns.TerrainState().job == nil, "Durotar's job goes on in Orgrimmar")
                for _ = 1, 40 do ns.TerrainTick() end
                assert(#told == mark and not ns.TerrainReady(1411), "a late ready in Orgrimmar")
                -- 3. the switch off: the look asks for nothing; on again, the option's change asks at once
                ns.db.routeTerrainOff = true
                ns.TerrainOptionChanged()
                H.player.map = 1413
                Later(3)
                st = ns.TerrainState()
                assert(not st.job and not st.ready, "unpacking with the switch off")
                ns.db.routeTerrainOff = nil
                ns.TerrainOptionChanged()
                assert(ns.TerrainState().job and ns.TerrainState().job.map == 1413, "the switch on again: the player's zone")
                Finish(1413)
                -- 3b. (Codex' check of 0.2.6-t2d, R2-M1) the switch off and on again while the client gives no map for
                -- a moment: no job at the switch - and the look catches up as soon as the same map is there again
                -- (it was passed over as "seen": no job and nothing unpacked for the rest of the stay)
                assert(ns.TerrainReady(1413), "test setup: the Barrens unpacked")
                ns.db.routeTerrainOff = true
                ns.TerrainOptionChanged()
                ns.db.routeTerrainOff = nil
                H.player.map = nil
                ns.TerrainOptionChanged()
                st = ns.TerrainState()
                assert(not st.job and not st.ready, "test setup: on again without a map - nothing asked for")
                H.player.map = 1413
                mark = #told
                Later(1)
                Later(1)
                st = ns.TerrainState()
                assert(st.job and st.job.map == 1413, "on again, the map back after a moment: the Barrens are not asked for (2 s)")
                Finish(1413)
                for _ = 1, 5 do Later(2) end
                assert(#told == mark + 1 and told[#told] == "ready 1413" and not ns.TerrainState().job, "ready once: " .. table.concat(told, ", ", mark + 1))
                -- ... the same at a zone event that finds no map: the look catches up
                H.player.map = nil
                H.fire("ZONE_CHANGED_NEW_AREA")
                H.player.map = 1411
                Later(2)
                assert(ns.TerrainState().job and ns.TerrainState().job.map == 1411, "a zone event without a map, then Durotar: not asked for")
                Finish(1411)
                -- 3c. (R2-N1) a look that finds another map asks the client once, not twice
                do
                    local asks, best = 0, C_Map.GetBestMapForUnit
                    C_Map.GetBestMapForUnit = function(...)
                        asks = asks + 1
                        return best(...)
                    end
                    H.player.map = 1413
                    Later(2)
                    C_Map.GetBestMapForUnit = best
                    assert(ns.TerrainState().job and ns.TerrainState().job.map == 1413, "test setup: the look found the Barrens")
                    assert(asks == 1, "the look that found another map asked the client " .. asks .. " times")
                    Finish(1413)
                end
                -- 4. the look is cheap: within a second of the last one it does not ask the client for the map
                local asks, best = 0, C_Map.GetBestMapForUnit
                C_Map.GetBestMapForUnit = function(...)
                    asks = asks + 1
                    return best(...)
                end
                Later(3)
                asks = 0
                for _ = 1, 50 do ns.TerrainWatch() end
                Later(1.5)
                C_Map.GetBestMapForUnit = best
                assert(asks == 1, "50 looks within a second and one after it asked the client " .. asks .. " times (1)")
                -- (as it was for the parts after this one)
                H.player.map = keepMap
                Later(3)
                ns.TerrainClock = function() return 0 end
                local n = 0
                while ns.TerrainState().job do
                    n = n + 1
                    assert(n < 100000)
                    ns.TerrainTick()
                end
            end)
            ns.db.routeTerrainOff = nil
            H.player.map = keepMap
            GetTime = time
            assert(ok, err)

        elseif part == "budget" then
            Unpack(1411)
            -- Codex' probe: the first look at the clock after the frame's start comes 0.90 ms late (the header's work)
            local now, calls = 0, 0
            local bump, bumpAt = 0.90, 2
            local function Late()
                calls = calls + 1
                now = now + 0.01
                if calls == bumpAt then now = now + bump end
                return now
            end
            ns.TerrainClock = Late
            assert(ns.TerrainRequest(1413))
            calls = 0
            local t0 = now
            ns.TerrainTick()
            local first = now - t0
            assert(first <= 2, ("the first frame took %.2f ms (at most 2 ms)"):format(first))
            assert(first <= 1.25 + 0.05, ("the first frame took %.2f ms in the clock of the test (a portion: 1.25 ms from the frame's start)"):format(first))
            local longest = first
            local n = 0
            while not ns.TerrainReady(1413) do
                t0 = now
                ns.TerrainTick()
                longest = math.max(longest, now - t0)
                n = n + 1
                assert(n < 10000)
            end
            assert(longest <= 1.25 + 0.05, ("a frame took %.2f ms"):format(longest))
            -- the header gives way: the third look (after the first 32 entries of the dictionary) 1.30 ms late - the
            -- first frame stops while the header is being read, before any square
            Unpack(1411)
            now, calls, bump, bumpAt = 0, 0, 1.30, 3
            ns.TerrainClock = Late
            assert(ns.TerrainRequest(1413))
            calls = 0
            ns.TerrainTick()
            local j = ns.TerrainState().job
            assert(j and j.inHeader == true and j.row == 0, "the header did not give way: in the header " .. tostring(j and j.inHeader) .. ", row " .. tostring(j and j.row))
            ns.TerrainClock = Fake
            Finish(1413)

        elseif part == "alias2" then
            local told = Told()
            Unpack(1411)
            ns.TerrainClock = Fake
            local mark = #told
            assert(ns.TerrainRequest(2521))
            ns.TerrainTick()
            assert(ns.TerrainRequest(2665) and ns.TerrainState().job and ns.TerrainState().job.id == 2521, "2665 not taken while 2521 unpacks")
            assert(not ns.TerrainReady(2665), "2665 ready before its block")
            Finish(2521)
            assert(ns.TerrainReady(2665), "2665 not ready with its block")
            assert(Count(told, "ready 2521", mark + 1) == 1 and Count(told, "ready 2665", mark + 1) == 1,
                "ready not once for each map asked for: " .. table.concat(told, ", ", mark + 1))

        elseif part == "enabled" then
            assert(type(ns.TerrainEnabled) == "function", "no ns.TerrainEnabled")
            local keep = { terrain = ns.db.routeTerrainOff, ways = ns.db.routeWaysOff, map = H.player.map }
            ns.db.routeTerrainOff, ns.db.routeWaysOff = nil, nil
            assert(ns.TerrainEnabled() == true, "not enabled with both switches on")
            ns.ToggleOptions()
            local function Box(pageKey, label)
                local page
                for _, f in ipairs(H.allFrames) do if f.key == pageKey then page = f end end
                for _, f in ipairs(H.allFrames) do
                    if f.__parent == page and f.__kind == "FontString" and f:GetText() == ns.L[label] then return f.__pts.LEFT[1] end
                end
                error("no switch " .. label)
            end
            local terrain = Box("alerts", "Route around terrain (estimated)")
            local s1 = Box("sync", "Route line and arrow follow your ridden paths")
            local function Click(cb, on) cb:SetChecked(on) cb.__scripts.OnClick(cb) end
            for _, sw in ipairs({ { terrain, "Route around terrain (estimated)" }, { s1, "the S1 switch" } }) do
                -- off with a zone unpacked: it goes, nothing is asked for
                Unpack(1411)
                Click(sw[1], false)
                assert(ns.TerrainEnabled() == false, sw[2] .. " off: still enabled")
                assert(not ns.TerrainReady(1411) and ns.TerrainClass(1411, 1, 1, 5) == nil, sw[2] .. " off: the zone is not let go")
                assert(ns.TerrainRequest(1411) == false and ns.TerrainState().job == nil, sw[2] .. " off: a zone is taken")
                -- on: the player's zone
                H.player.map = 1413
                Click(sw[1], true)
                assert(ns.TerrainEnabled() == true, sw[2] .. " on: not enabled")
                local j = ns.TerrainState().job
                assert(j and j.map == 1413, sw[2] .. " on: the player's zone is not asked for")
                -- off while unpacking: the job ends, no late ready
                ns.TerrainClock = Fake
                ns.TerrainTick()
                local told = Told()
                Click(sw[1], false)
                assert(ns.TerrainState().job == nil, sw[2] .. " off: the job goes on")
                for _ = 1, 40 do ns.TerrainTick() end
                assert(#told == 0 and not ns.TerrainReady(1413), sw[2] .. " off: a late ready")
                Click(sw[1], true)
                Finish(1413)
            end
            ns.db.routeTerrainOff, ns.db.routeWaysOff, H.player.map = keep.terrain, keep.ways, keep.map
            ns.ShowOptionsSection("general")

        elseif part == "perf" then
            local log = H.log
            Unpack(1411)
            H.slash("perf on")
            ns.TerrainClock = Fake
            assert(ns.TerrainRequest(1413))
            local frames = 0
            while not ns.TerrainReady(1413) do
                ns.TerrainTick()
                frames = frames + 1
                assert(frames < 10000)
            end
            local mark = #log
            H.advance(61)
            local line
            for i = mark + 1, #log do if log[i]:find("perf, 60 s:", 1, true) then line = log[i] end end
            assert(line, "/gcr perf on gave no line after a minute")
            local total, calls = line:match("Terrain ([%d.]+) ms %([%d.]+ ms/s, longest [%d.]+ ms, (%d+) calls%)")
            assert(total, "no part Terrain in the line: " .. line)
            assert(tonumber(calls) >= frames, ("Terrain counted %s calls, %d frames unpacked"):format(calls, frames))

        elseif part == "driver" then
            assert(type(ns.TerrainStep) == "function" and type(ns.TerrainSetDriver) == "function", "no ns.TerrainStep or ns.TerrainSetDriver")
            local expect = assert(loadfile(H.root .. "/tools/terrain_expect.lua"))()[1413]
            local function Hash(id)
                local z, hash = D.zones[id], 0
                for ty = 0, z.h - 1 do
                    for tx = 0, z.w - 1 do hash = (hash * 31 + Value(id, tx, ty)) % 2147483647 end
                end
                return hash
            end
            local told = Told()
            Unpack(1411)
            assert(ns.TerrainStep(0) == false, "work left with a zone ready and none asked for")
            -- the deadline is kept: 0.60 ms from now, with the first look after the start 0.30 ms late too
            local now, calls, bumpAt, bump = 0, 0, 0, 0
            local function Clock2()
                calls = calls + 1
                now = now + 0.01
                if calls == bumpAt then now = now + bump end
                return now
            end
            ns.TerrainClock = Clock2
            assert(ns.TerrainRequest(1413))
            for _, late in ipairs({ 0, 0.30 }) do
                calls, bumpAt, bump = 0, 2, late
                local dl = now + 0.60
                local left = ns.TerrainStep(dl)
                assert(left == true, "no work left after one step")
                assert(now <= dl + 0.03, ("the step went %.2f ms past its deadline (late %.2f)"):format(now - dl, late))
            end
            -- a deadline already past: nothing done
            local row = ns.TerrainState().job.row
            local frames = ns.TerrainState().job.frames
            assert(ns.TerrainStep(now - 1) == true and ns.TerrainState().job.row == row and ns.TerrainState().job.frames == frames,
                "a step with its deadline past did work")
            -- a driver: the loader's own frame does nothing, and it is not even shown
            assert(ns.TerrainState().own == true, "the loader's own frame does not run while unpacking")
            ns.TerrainSetDriver(true)
            assert(ns.TerrainState().own == false and ns.TerrainState().driver == true, "the loader's own frame runs with a driver")
            local f0 = ns.TerrainState().job.frames
            -- (T2 build check M2) the driver came in a frame a portion was done in: its call in that frame does nothing
            -- and says that work is left; the frames after are its own
            local time, at = GetTime, GetTime()
            assert(ns.TerrainStep(now + 1.0) == true and ns.TerrainState().job.frames == f0, "a second portion in the frame the driver came in")
            at = at + 1 / 60
            GetTime = function() return at end
            for _ = 1, 5 do ns.TerrainTick() end
            assert(ns.TerrainState().job.frames == f0, "the loader's own frame worked with a driver")
            -- the driver goes on, then gives the loader its own frames back: nothing lost, nothing twice, ready once
            calls, bumpAt = 0, 0
            for _ = 1, 4 do ns.TerrainStep(now + 1.0) end
            assert(ns.TerrainState().job.frames == f0 + 4, "four steps were not four portions")
            ns.TerrainSetDriver(false)
            -- (in the game a hidden frame gets no OnUpdate: the loader's own frame must run again)
            assert(ns.TerrainState().own == true and ns.TerrainState().driver == false, "the loader's own frame does not run again without a driver")
            -- (T2 build check M2) ... from the next frame on: in the frame of the driver's last portion it does nothing
            local f1 = ns.TerrainState().job.frames
            ns.TerrainTick()
            assert(ns.TerrainState().job.frames == f1, "a second portion in the frame the driver worked in")
            local mark = #told
            at = at + 1 / 60
            Finish(1413)
            GetTime = time
            assert(Count(told, "ready 1413", mark + 1) == 1 and #told == mark + 1, "ready not once: " .. table.concat(told, ", ", mark + 1))
            assert(ns.TerrainStep(now + 1) == false, "work left after the zone is ready")
            assert(Hash(1413) == expect.hash, "the Barrens differ from the generator's after the driver changed")
            -- switched off: no step works
            ns.db.routeTerrainOff = true
            ns.TerrainOptionChanged()
            assert(ns.TerrainStep(now + 1) == false and not ns.TerrainReady(1413), "a step with the switch off")
            ns.db.routeTerrainOff = nil
            ns.TerrainOptionChanged()
            ns.TerrainSetDriver(false)
        else
            error("terrain test: no part " .. tostring(part))
        end
    end)
    HBD.GetZoneSize, ns.TerrainClock = keepSize, keepClock
    ns.db.routeTerrainOff, ns.db.routeWaysOff = keepSwitches[1], keepSwitches[2]
    if not ok then error(err, 0) end
end
