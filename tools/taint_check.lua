-- (0.2.8-linie6, Sven's play test of linie4: ADDON_ACTION_BLOCKED, 'Gathercraft' called the protected
-- Button:SetPassThroughButtons() when the world map opened) A static check of every Lua file of the addon (the TOC's,
-- not Libs/) for the ways an addon taints Blizzard's code:
--   call   a Blizzard method that writes Blizzard's own state, called from our code (it runs tainted, every value it
--          writes is tainted): the manager of pin levels (InsertFrameLevelAbove/Below, AddFrameLevel, SetOverride,
--          ClearOverride), the map (AcquirePin, RemovePin, AddDataProvider, RemoveDataProvider, ReapplyPinFrameLevels,
--          RefreshAllDataProviders, SetMapID, NavigateToMap), the protected mouse calls (SetPassThroughButtons,
--          SetPropagateMouseClicks, SetPropagateMouseMotion)
--   field  a field of a global of the game set (WorldMapFrame.x = ..., Minimap[k] = ...), its method replaced in
--          particular (only hooksecurefunc is safe) - and of the Lua libraries (math.x = ...)
--   script SetScript on a global frame of the game (HookScript is the safe way)
--   alias  a field set on a local that holds the game's map, its canvas, its manager, its pools or its scroll container
--   _G     _G[...] = / _G.x = other than our own names (BINDING_*, SLASH_*, Gathercraft*)
--   rawset rawset on a global of the game, _G, a Lua library or an alias (the same as a field set)
-- Allowed, with the reason: SlashCmdList.GATHERCRAFT* (our slash command: only /gcr reads it), StaticPopupDialogs.
-- GATHERCRAFT_* (our own popups: Blizzard reads that key only when we show it). Comments and strings are left out.
-- Returns the findings { file, line, rule, text } and the allowed { file, line, why }.
-- (read: a function giving a file's text by its path in the addon - the check's own probe; else the files on disk)
return function(root, read)
    local function Read(p)
        if read then return read(p) end
        local f = io.open(root .. "/" .. p, "rb")
        if not f then return nil end
        local s = f:read("*a")
        f:close()
        return s
    end
    local toc = assert(Read("Gathercraft.toc"), "no TOC")
    local files = {}
    for line in toc:gmatch("[^\r\n]+") do
        local p = line:gsub("\\", "/"):match("^%s*([^#%s][^\r\n]-%.lua)%s*$")
        if p and not p:find("^Libs/") then files[#files + 1] = p end
    end
    -- the globals that are ours (the TOC's saved variables, our frames' and bindings' names)
    local ours = {}
    for v in (toc:match("## SavedVariables:%s*([^\r\n]+)") or ""):gmatch("[%w_]+") do ours[v] = true end
    local function Ours(name)
        return ours[name] or name:find("^Gathercraft") or name:find("^GC_") or name:find("^BINDING_") or name:find("^SLASH_")
            or name:find("^WoWFFarm")
    end
    local LUALIB = { math = true, string = true, table = true, bit = true, os = true, io = true, coroutine = true, debug = true }
    local CALLS = { "InsertFrameLevelAbove", "InsertFrameLevelBelow", "AddFrameLevel", "SetOverride", "ClearOverride", "AcquirePin",
        "RemovePin", "AddDataProvider", "RemoveDataProvider", "ReapplyPinFrameLevels", "RefreshAllDataProviders", "SetMapID",
        "NavigateToMap", "SetPassThroughButtons", "SetPropagateMouseClicks", "SetPropagateMouseMotion" }
    local ALIAS_FROM = { "WorldMapFrame", "GetCanvas%(", "GetPinFrameLevelsManager%(", "%.pinPools", "%.ScrollContainer", "%.definitions" }
    -- a line without its comment and with its strings emptied (long strings and block comments across lines too)
    local function Clean(src)
        local out, i, n, cur = {}, 1, #src, {}
        local lines = {}
        local function Put(c) cur[#cur + 1] = c end
        while i <= n do
            local c = src:sub(i, i)
            if c == "\n" then
                lines[#lines + 1] = table.concat(cur)
                cur = {}
                i = i + 1
            elseif src:sub(i, i + 1) == "--" then
                local lvl = src:match("^%[(=*)%[", i + 2)
                if lvl then
                    local close = "]" .. lvl .. "]"
                    local e = src:find(close, i + 4 + #lvl, true) or n
                    for _ in src:sub(i, e):gmatch("\n") do lines[#lines + 1] = table.concat(cur) cur = {} end
                    i = e + #close
                else
                    local e = src:find("\n", i, true) or (n + 1)
                    i = e
                end
            elseif c == "[" and src:match("^%[=*%[", i) then
                local lvl = src:match("^%[(=*)%[", i)
                local close = "]" .. lvl .. "]"
                local e = src:find(close, i + 2 + #lvl, true) or n
                Put('""')
                for _ in src:sub(i, e):gmatch("\n") do lines[#lines + 1] = table.concat(cur) cur = {} end
                i = e + #close
            elseif c == '"' or c == "'" then
                local j = i + 1
                while j <= n do
                    local d = src:sub(j, j)
                    if d == "\\" then j = j + 2
                    elseif d == c or d == "\n" then break
                    else j = j + 1 end
                end
                -- (the string's text kept apart for the allowed keys: SlashCmdList["GATHERCRAFT"])
                Put(c .. src:sub(i + 1, j - 1):gsub("[^%w_]", "") .. c)
                i = j + 1
            else
                Put(c)
                i = i + 1
            end
        end
        lines[#lines + 1] = table.concat(cur)
        return lines
    end
    local found, allowed = {}, {}
    local function Find(f, ln, rule, text) found[#found + 1] = { file = f, line = ln, rule = rule, text = text } end
    for _, f in ipairs(files) do
        local src = Read(f)
        if src then
            local lines = Clean(src)
            -- the names a file declares local (anywhere in it: a local of the same name hides the game's global)
            local locals, alias = {}, {}
            for _, l in ipairs(lines) do
                for list in l:gmatch("%f[%w_]local%s+([%w_,%s]+)") do
                    for name in list:gmatch("[%w_]+") do if name ~= "function" then locals[name] = true end end
                end
                for name in l:gmatch("%f[%w_]local%s+function%s+([%w_]+)") do locals[name] = true end
                for name in l:gmatch("%f[%w_]function%s*[%w_.:]*%(([^)]*)%)") do
                    for p in name:gmatch("[%w_]+") do locals[p] = true end
                end
            end
            for ln, l in ipairs(lines) do
                -- alias: local x = <the map, its canvas, manager, pools, scroll container>
                local lhs, rhs = l:match("%f[%w_]local%s+([%w_]+)%s*=%s*(.+)$")
                if lhs then
                    -- (a name bound anew further down - another function's local of the same name - is no alias then)
                    alias[lhs] = nil
                    for _, pat in ipairs(ALIAS_FROM) do
                        if rhs:find(pat) and not rhs:find("^%s*type%(") then alias[lhs] = true end
                    end
                end
                -- call
                for _, m in ipairs(CALLS) do
                    if l:find("[:.]" .. m .. "%s*%(") or l:find("pcall%(%s*[%w_.]+%." .. m .. "%s*,") then
                        Find(f, ln, "call", m)
                    end
                end
                -- field / _G / alias: an assignment to a.b or a[b] (not ==, not a local declaration)
                for target in l:gsub("%f[%w_]local%s+[%w_,%s]+=", ""):gmatch("%f[%w_]([%a_][%w_]*[%.%[][%w_%.%[%]\"']*)%s*=%f[^=]") do
                    local base = target:match("^([%w_]+)")
                    local rest = target:sub(#base + 1)
                    if rest ~= "" and base then
                        local key = rest:match("^%.([%w_]+)") or rest:match("^%[[\"']([%w_]*)[\"']%]")
                        if base == "_G" then
                            -- (below: _G[...] with any key)
                        elseif base == "SlashCmdList" and key and key:find("^GATHERCRAFT") then
                            allowed[#allowed + 1] = { file = f, line = ln, why = "SlashCmdList." .. key .. ": our slash command" }
                        elseif base == "StaticPopupDialogs" and key and key:find("^GATHERCRAFT_") then
                            allowed[#allowed + 1] = { file = f, line = ln, why = "StaticPopupDialogs." .. key .. ": our own popup" }
                        elseif LUALIB[base] and not locals[base] then
                            Find(f, ln, "field", target)
                        elseif base:find("^%u") and not locals[base] and not Ours(base) then
                            Find(f, ln, "field", target)
                        elseif alias[base] then
                            Find(f, ln, "alias", target)
                        end
                    end
                end
                -- _G: _G.x = / _G[<any key>] = - our names only (the key's first string: "BINDING_NAME_" .. x is ours)
                for key in l:gmatch("%f[%w_]_G%s*%.%s*([%w_]+)%s*=%f[^=]") do
                    if not Ours(key) then Find(f, ln, "_G", "_G." .. key) end
                end
                for inner in l:gmatch("%f[%w_]_G%s*(%b[])%s*=%f[^=]") do
                    local key = inner:match("^%[%s*[\"']([%w_]*)[\"']")
                    if not (key and Ours(key)) then Find(f, ln, "_G", "_G" .. inner) end
                end
                -- rawset on a global of the game (the same as a field set)
                for base in l:gmatch("%f[%w_]rawset%s*%(%s*([%w_]+)%s*,") do
                    if base == "_G" or LUALIB[base] or (base:find("^%u") and not locals[base] and not Ours(base)) or alias[base] then
                        Find(f, ln, "rawset", base)
                    end
                end
                -- script
                for base in l:gmatch("%f[%w_]([%u][%w_]*)%s*:%s*SetScript%s*%(") do
                    if not locals[base] and not Ours(base) then Find(f, ln, "script", base .. ":SetScript") end
                end
            end
        end
    end
    return found, allowed, files
end
