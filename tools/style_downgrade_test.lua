-- tools/style_downgrade_test.lua <this tree> <client> [<client> ...]
-- (0.2.8-linie6, Nachtrag 2 point 3) The route line's strengths "Thin line" and "Thick line", saved by this tree, read
-- by an older build (<client>: an export of 0.2.7, 57cd490, or of 0.2.6, 0bb8c5b; (0.2.9-l2) or of 0.2.8, 5840ab0, which
-- knows the two itself) and back by this one. The older
-- builds know the styles dots, fine, line and big only and take an unknown code for their first style (the dots); this
-- tree saves the two as the line ("line") with a key of their own (routeLineWidth), so the older build shows the line,
-- the standard.
--   1. This tree, its own mini WoW (its tools/smoke_test.lua as HARNESS_ONLY): thin and thick chosen as the switcher
--      saves them (ns.SetRouteLineStyle), the saved data written as the game writes it.
--   2. Each client's mini WoW logs in with that saved data: its route line style is the line (size 4 on the map,
--      3 on the minimap), no Lua error. For comparison: the code saved as the style itself would be its dots.
--   3. The client's saved data read back by this tree: the strength chosen is there again.
-- Prints one line per check and "style downgrade: ok" or "style downgrade: FAILED"; nothing is written outside the
-- mini WoWs.
local ROOT = arg[1]
local CLIENTS = {}
for i = 2, #arg do CLIENTS[#CLIENTS + 1] = arg[i] end
assert(ROOT and #CLIENTS > 0, "usage: style_downgrade_test.lua <this tree> <client> [<client> ...]")
local write = function(s) io.write(s) io.stdout:flush() end -- (the mock takes print for its log)

local failed = false
local function Say(ok, text)
    write(("%s %s\n"):format(ok and "  ok  " or "  FAIL", text))
    if not ok then failed = true end
end

-- the saved data as the game writes it (the keys in order) and reads it
local function Serialize(v, out)
    out = out or {}
    if type(v) == "table" then
        local keys = {}
        for k in pairs(v) do keys[#keys + 1] = k end
        table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
        out[#out + 1] = "{\n"
        for _, k in ipairs(keys) do
            out[#out + 1] = "\t[" .. (type(k) == "string" and ("%q"):format(k) or tostring(k)) .. "] = "
            Serialize(v[k], out)
            out[#out + 1] = ",\n"
        end
        out[#out + 1] = "}"
    elseif type(v) == "string" then
        out[#out + 1] = ("%q"):format(v)
    else
        out[#out + 1] = tostring(v)
    end
    return out
end
local function Read(text)
    local chunk = assert(loadstring("GathercraftDB = " .. text, "saved data"))
    local box = {}
    setfenv(chunk, box)
    chunk()
    return box.GathercraftDB
end
local function Saved(db) return table.concat(Serialize({ routeLineStyle = db.routeLineStyle, routeLineWidth = db.routeLineWidth })) end

-- a mini WoW of `root`, logged in with the saved data `saved` (nil: none)
local function World(root, saved)
    GathercraftDB, WoWFFarmDB = nil, nil
    HARNESS_ONLY = true
    local keepArg = arg
    arg = { root }
    local H = dofile(root .. "/tools/smoke_test.lua")
    arg = keepArg
    HARNESS_ONLY = nil
    assert(type(H) == "table" and H.ns and H.fire, "no mock in " .. root)
    assert(#H.errors == 0, "loading " .. root .. ": " .. table.concat(H.errors, "; "))
    if saved then GathercraftDB = saved end
    H.fire("ADDON_LOADED", "Gathercraft")
    H.fire("PLAYER_LOGIN")
    H.fire("PLAYER_ENTERING_WORLD")
    H.advance(5)
    local v = "?"
    for line in io.lines(root .. "/Gathercraft.toc") do v = line:match("^## Version:%s*(.-)%s*$") or v end
    return { H = H, ns = H.ns, db = H.ns.db, version = v }
end

for _, code in ipairs({ "thin", "thick" }) do
    -- 1. this tree
    local A = World(ROOT, nil)
    A.ns.SetRouteLineStyle(code)
    local st = A.ns.RouteLineStyle()
    local text = Saved(A.db)
    Say(st.code == code and A.db.routeLineStyle == "line" and A.db.routeLineWidth == code and #A.H.errors == 0,
        ("this tree (%s): %s chosen - saved routeLineStyle %s, routeLineWidth %s; map %d px, minimap %d px"):format(A.version, code,
            tostring(A.db.routeLineStyle), tostring(A.db.routeLineWidth), st.map, st.mini))
    for _, client in ipairs(CLIENTS) do
        -- (for comparison: the strength's code saved as the style itself - ((0.2.9-l2) a client that shows it knows the
        -- strengths: 0.2.8 and later)
        local D = World(client, Read(table.concat(Serialize({ routeLineStyle = code }))))
        local knows = D.ns.RouteLineStyle().code == code
        -- 2. the client: one that knows the strengths (0.2.8) shows the one chosen, as this tree does; an older one
        -- (0.2.7, 0.2.6) the line, the standard
        local B = World(client, Read(text))
        local bs = B.ns.RouteLineStyle()
        local ok, err = pcall(B.ns.RedrawRouteLine or function() end)
        local want = knows and (bs.code == code and bs.map == st.map and bs.mini == st.mini)
            or (not knows and bs.code == "line" and bs.map == 4 and bs.mini == 3)
        Say(want and ok and #B.H.errors == 0,
            ("the client %s with %s saved: its style %s (%s), map %d px, minimap %d px, line drawn %s, Lua errors %d%s"):format(B.version, code,
                tostring(bs.code), tostring(bs.name), bs.map, bs.mini, ok and "ok" or tostring(err), #B.H.errors,
                knows and " - it knows the strengths: want the one chosen" or " - want the line"))
        write(("        (the code %q saved as the style itself: the client %s would show %s)\n"):format(code, D.version, tostring(D.ns.RouteLineStyle().code)))
        -- 3. back to this tree with what the client keeps
        local back = Saved(B.db)
        local C = World(ROOT, Read(back))
        local cs = C.ns.RouteLineStyle()
        Say((cs.code == code or (B.db.routeLineWidth == nil and cs.code == "line")) and #C.H.errors == 0,
            ("back from %s: routeLineWidth %s kept by the client, this tree's style %s"):format(B.version,
                tostring(B.db.routeLineWidth), tostring(cs.code)))
        for _, T in ipairs({ B, C }) do
            for _, e in ipairs(T.H.errors) do write("  error: " .. tostring(e):sub(1, 300) .. "\n") end
        end
    end
end
write(failed and "style downgrade: FAILED\n" or "style downgrade: ok\n")
