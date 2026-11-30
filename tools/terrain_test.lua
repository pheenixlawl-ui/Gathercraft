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
                "\"Route around terrain (estimated)\": on - no effect yet" }) do
                assert(out:find(want, 1, true), "/gcr mapdiag terrain does not say '" .. want .. "':\n" .. out)
            end
            H.player.map = 1454
            assert(Lines("mapdiag terrain"):find("(1454): mask no", 1, true), "a city: mask no")
            H.player.map = keepMap
        else
            error("terrain test: no part " .. tostring(part))
        end
    end)
    HBD.GetZoneSize, ns.TerrainClock = keepSize, keepClock
    if not ok then error(err, 0) end
end
