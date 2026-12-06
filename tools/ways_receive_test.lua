-- Contracts for S4a-3: receiving the ways (0.2.5-a6; concept F3 §5.2, §5.3, §6, §7, §9, §13; F4 §C-§F, §H;
-- F4.1 Nr. 3; F4.2 Nr. 3; F4.3 §2; F4.4 §2). Called by the smoke test with the part to run and the mock's helpers.
-- Everything goes through the real handler (CHAT_MSG_ADDON), the look at the line it fills and the receiver's real
-- work, where not said otherwise.
return function(part, env)
    local ns = env.ns
    local W, S, R = assert(ns.WaysSync, "W module missing"), assert(ns.WaysSend, "sender missing"), assert(ns.WaysReceive, "S4a-3 receiver missing")
    local advance, slash, note = env.advance, env.slash, env.note or function() end
    -- (after the S4a-3 report: "a flood") a message under the ways' prefix is put in line when it comes and looked at
    -- by the work frame: fire() here looks at the line right after the handler, as the work frame of the same frame
    -- does - fire0() is the handler alone (the part "arrival" is about the line itself)
    local fire0 = env.fire
    local look = S.Look or function() return 0 end
    local queued = S.Queued or function() return -1 end
    local function fire(event, ...)
        fire0(event, ...)
        if event == "CHAT_MSG_ADDON" then look() end
    end
    local db = ns.db
    local sync = db.sync
    local L = ns.L
    local floor = math.floor
    local function key(x, y, d) return (y * 1024 + x) * 9 + d end

    -- a W as text, written here on its own (not with the addon's encoder): chains { x, y, step, step, ... }, a step
    -- r * 8 + stage * 2 + fall
    local ALPHA = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    local function sym(n) return ALPHA:sub(n + 1, n + 1) end
    local function num(n, len)
        local s = ""
        for _ = 1, len do
            s = sym(n % 64) .. s
            n = floor(n / 64)
        end
        return s
    end
    local function wtext(zone, chains)
        local parts = {}
        for i, c in ipairs(chains) do
            local s = { num((c[1] * 1024 + c[2]) * 16, 4) }
            for j = 3, #c do s[#s + 1] = sym(c[j]) end
            parts[i] = table.concat(s)
        end
        return "WA" .. num(zone, 3) .. table.concat(parts, ".")
    end
    local EAST = 32 -- (r 4: east; stage 0; no fall)
    -- n steps east from (x, y): the pieces key(x .. x + n - 1, y, 5)
    local function row(zone, x, y, n, v)
        local c = { x, y }
        for i = 1, n do c[i + 2] = v or EAST end
        return wtext(zone, { c })
    end
    local VECTOR, VECTOR2 = "WAAWaAoFAg", "WAAWaAoFAg.AoFAn"

    -- the world of these tests: in the public Sync channel (number 7), the own name known, Share off (nothing is
    -- sent), Use on, the collector off, an empty foreign store, a new session of the receiver
    local keep
    local printed = {}
    local today
    local function world()
        keep = { chan = GetChannelName, full = UnitFullName, name = UnitName, print = ns.Print, enabled = sync.enabled,
            public = sync.public, shareOff = db.waysShareOff, useOff = db.waysUseOff, collector = db.waysCollector,
            grid = ns.PathsGrid, today = ns.PathsToday, foreign = db.waysForeign, limits = {}, send = C_ChatInfo.SendAddonMessage,
            getTime = GetTime, secret = rawget(_G, "issecretvalue"), pass = db.waysPass, shared = db.waysShared, day = db.waysDay,
            notices = db.waysShareNotices, paths = db.paths }
        for k, v in pairs(R.LIMITS) do keep.limits[k] = v end
        -- ((0.2.8-geteilt1) no ways of your own: the pieces you have yourself are pushed out first - what other steps
        -- left in these zones must not decide which piece goes; the steps "Shared ways 0.2.8" set their own)
        db.paths = { off = true, hinted = true, zones = {}, total = 0 }
        GetChannelName = function(name) if name == "GathercraftSync" then return 7, name end return 0 end
        UnitFullName = function(u) if u == "player" then return "Test Player", "Forever" end end
        ns.Print = function(t) printed[#printed + 1] = t end
        sync.enabled, sync.public = true, true
        db.waysShareOff, db.waysUseOff, db.waysCollector = true, nil, nil
        ns.PathsGrid = function(id) if id >= 1434 and id <= 1439 then return 512, 64 end end
        today = 5000 -- (a day of the receiver's own here: far enough from the first day for pieces hundreds of days old)
        ns.PathsToday = function() return today end
        db.waysForeign = nil
        R.Reset()
    end
    local function restore()
        R.Reset()
        GetChannelName, UnitFullName, UnitName, ns.Print = keep.chan, keep.full, keep.name, keep.print
        C_ChatInfo.SendAddonMessage, GetTime = keep.send, keep.getTime
        _G.issecretvalue = keep.secret
        sync.enabled, sync.public = keep.enabled, keep.public
        db.waysShareOff, db.waysUseOff, db.waysCollector = keep.shareOff, keep.useOff, keep.collector
        ns.PathsGrid, ns.PathsToday = keep.grid, keep.today
        for k, v in pairs(keep.limits) do R.LIMITS[k] = v end
        db.waysForeign = keep.foreign
        db.waysPass, db.waysShared, db.waysDay, db.waysShareNotices = keep.pass, keep.shared, keep.day, keep.notices
        db.paths = keep.paths
        R.Reset()
        W.State()
    end
    local function run(fn)
        world()
        local ok, err = pcall(fn)
        restore()
        if not ok then error(err, 0) end
    end
    -- a message under the ways' prefix through the real handler; from GathercraftSync where nothing else is said
    local function raw(text, who, dist, localID, name)
        fire("CHAT_MSG_ADDON", S.PREFIX, text, dist, who, nil, nil, localID, name)
    end
    local function event(text, who) raw(text, who, "CHANNEL", 7, "GathercraftSync") end
    -- the receiver's work to its end
    local function settle()
        local guard = 0
        while R.Work(64) > 0 do
            guard = guard + 1
            assert(guard < 2000000, "the receiver's work never ends")
        end
    end
    -- The store's layout, read here on its own (not with the addon's functions): a zone's pieces lie in parts 0-255,
    -- a key's part is the top 8 of the low 24 bits of key * m (m: the zone's multiplier, odd, below 2^24)
    local function partOf(z, k) return floor(k * z.m % 16777216 / 65536) end
    local function inPart(all, z, k)
        local t = all[partOf(z, k)]
        return t and t[k]
    end
    -- a value put into the store directly (nil takes it out; a part left empty goes)
    local function put(all, z, k, v)
        local b = partOf(z, k)
        if v == nil then
            if all[b] then
                all[b][k] = nil
                if next(all[b]) == nil then all[b] = nil end
            end
        else
            all[b] = all[b] or {}
            all[b][k] = v
        end
    end
    -- the entries in all the parts of e or i
    local function inParts(all)
        local n = 0
        for _, t in pairs(all) do
            for _ in pairs(t) do n = n + 1 end
        end
        return n
    end
    -- the store as text: zone/key:codes:normal:cost:day, in order - and its layout checked on the way: the
    -- multiplier, only parts 0-255, none empty, every piece in the part its key says, no codes without a piece
    local function dump()
        local s = db.waysForeign
        if s == nil then return "" end
        local zones = {}
        for z in pairs(s) do zones[#zones + 1] = z end
        table.sort(zones)
        local out = {}
        for _, z in ipairs(zones) do
            local rec = s[z]
            local m = rec.m
            assert(type(m) == "number" and m % 2 == 1 and m > 0 and m < 16777216, ("zone %d: its multiplier is %s"):format(z, tostring(m)))
            local keys = {}
            for b, t in pairs(rec.e) do
                assert(type(b) == "number" and b >= 0 and b <= 255 and b == floor(b) and type(t) == "table", "what is no part in e: " .. tostring(b))
                assert(next(t) ~= nil, "an empty part stayed in e")
                for k in pairs(t) do
                    assert(partOf(rec, k) == b, ("zone %d: the piece %d lies in part %d, its key says %d"):format(z, k, b, partOf(rec, k)))
                    keys[#keys + 1] = k
                end
            end
            table.sort(keys)
            assert(rec.n == #keys, ("zone %d says %d pieces and has %d"):format(z, rec.n, #keys))
            for b, t in pairs(rec.i) do
                assert(type(b) == "number" and b >= 0 and b <= 255 and b == floor(b) and type(t) == "table", "what is no part in i: " .. tostring(b))
                assert(next(t) ~= nil, "an empty part stayed in i")
                for k in pairs(t) do assert(partOf(rec, k) == b and inPart(rec.e, rec, k) ~= nil, "codes without a piece") end
            end
            for _, k in ipairs(keys) do
                local p = R.Read(z, k)
                out[#out + 1] = ("%d/%d:%s:%s:%d:%d"):format(z, k, table.concat(p.ids, ","), tostring(p.normal), p.cost, p.day)
            end
        end
        return table.concat(out, " ")
    end
    local function fresh()
        db.waysForeign = nil
        R.Reset()
    end
    local function id(who) return (assert(W.SenderID(who), "no code for " .. who)) end
    local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
    local function drops()
        local c = {}
        for k, v in pairs(R.dropped) do c[k] = v end
        return c
    end
    -- what was dropped since `a`, as text: "busy 1, quota 2" ("" for nothing)
    local function dropped(a)
        local out = {}
        for k, v in pairs(R.dropped) do
            if v ~= a[k] then out[#out + 1] = ("%s %d"):format(k, v - a[k]) end
        end
        table.sort(out)
        return table.concat(out, ", ")
    end
    local function source(file)
        local f = assert(io.open(env.root .. "/" .. file, "rb"))
        local t = f:read("*a")
        f:close()
        return (t:gsub("\r\n", "\n"))
    end
    local seed = 20261127
    local function rnd(n) -- 0 .. n - 1
        seed = (seed * 1103515245 + 12345) % 2147483648
        return floor(seed / 65536) % n
    end
    local function shuffle(list)
        for i = #list, 2, -1 do
            local j = rnd(i) + 1
            list[i], list[j] = list[j], list[i]
        end
    end

    if part == "merge" then
        -- (F3 §13 "Merge", complete) the same end whatever the order, the split or a repeat; the own code never counts
        run(function()
            assert(wtext(1434, { { 10, 20, EAST } }) == VECTOR, "test setup: the vector")
            local K = key(10, 20, 5)
            -- 1. all six orders of three senders: A a fall (stage 1), B a fall (stage 3), C normal (stage 0)
            local A, B, C = "Ada-Forever", "Bea-Forever", "Cid-Forever"
            local msg = { [A] = wtext(1434, { { 10, 20, 35 } }), [B] = wtext(1434, { { 10, 20, 39 } }), [C] = wtext(1434, { { 10, 20, 32 } }) }
            local three = { id(A), id(B), id(C) }
            table.sort(three)
            assert(three[1] ~= three[2] and three[2] ~= three[3], "test setup: three codes")
            local want = ("1434/%d:%d,%d:true:300:%d"):format(K, three[1], three[2], today)
            for _, o in ipairs({ { A, B, C }, { A, C, B }, { B, A, C }, { B, C, A }, { C, A, B }, { C, B, A } }) do
                fresh()
                for _, who in ipairs(o) do event(msg[who], who) end
                settle()
                assert(dump() == want, ("the order %s: %s (wanted %s)"):format(table.concat(o, ", "), dump(), want))
            end
            -- (A and B alone, both with a fall: not normal - "normal" is one report without a fall)
            fresh()
            event(msg[A], A)
            event(msg[B], B)
            settle()
            local two = { id(A), id(B) }
            table.sort(two)
            assert(dump() == ("1434/%d:%d,%d:false:300:%d"):format(K, two[1], two[2], today), "two falls: " .. dump())

            -- 2. nine senders with the collector, 120 random orders of their 12 messages (two zones, in two seconds):
            -- the same end, and the one worked out here on its own - the smallest 8 codes, normal by OR, the highest cost
            db.waysCollector = true
            local names, codes = {}, {}
            for s = 1, 9 do
                names[s] = ("Col%d-Forever"):format(s)
                codes[s] = id(names[s])
            end
            local COST = { 100, 150, 200, 300 }
            local model, msgs = {}, {}
            local function report(zone, p, s, list)
                -- (the pieces 1-4 from all nine; the others from six of them)
                if p > 4 and (s + p) % 3 == 0 then return end
                local stage, fall = (s * p) % 4, (s + 2 * p + floor(p / 3)) % 2
                list[#list + 1] = { 2 * p, 3, 32 + stage * 2 + fall }
                local name = zone .. "/" .. key(2 * p, 3, 5)
                local m = model[name] or { ids = {}, normal = false, cost = 0 }
                model[name] = m
                m.ids[#m.ids + 1] = codes[s]
                m.normal = m.normal or fall == 0
                if COST[stage + 1] > m.cost then m.cost = COST[stage + 1] end
            end
            for s = 1, 9 do
                local list = {}
                for p = 1, 12 do report(1434, p, s, list) end
                msgs[#msgs + 1] = { who = names[s], text = wtext(1434, list) }
            end
            for s = 1, 3 do
                local list = {}
                for p = 1, 6 do report(1435, p, s * 3, list) end
                msgs[#msgs + 1] = { who = names[s * 3], text = wtext(1435, list) }
            end
            local lines = {}
            for name, m in pairs(model) do
                table.sort(m.ids)
                for j = #m.ids, 9, -1 do m.ids[j] = nil end
                lines[#lines + 1] = ("%s:%s:%s:%d:%d"):format(name, table.concat(m.ids, ","), tostring(m.normal), m.cost, today)
            end
            table.sort(lines, function(a, b)
                local za, ka = a:match("^(%d+)/(%d+)")
                local zb, kb = b:match("^(%d+)/(%d+)")
                if za ~= zb then return tonumber(za) < tonumber(zb) end
                return tonumber(ka) < tonumber(kb)
            end)
            want = table.concat(lines, " ")
            local nine = 0
            for _, m in pairs(model) do if #m.ids == 8 then nine = nine + 1 end end
            assert(nine >= 4, "test setup: pieces with nine reporters")
            for o = 1, 120 do
                fresh()
                local zero = drops()
                shuffle(msgs)
                for i = 1, 6 do event(msgs[i].text, msgs[i].who) end
                advance(1.1)
                for i = 7, 12 do event(msgs[i].text, msgs[i].who) end
                settle()
                assert(R.stats.taken == 12, ("order %d: %d of 12 messages taken in (%s)"):format(o, R.stats.taken, dropped(zero)))
                local got = dump()
                assert(got == want, ("the collector, order %d: %s (wanted %s)"):format(o, got:sub(1, 300), want:sub(1, 300)))
            end
            db.waysCollector = nil

            -- 3. the same sender with the cost 100 and 300: 300, in either order; one code
            for _, o in ipairs({ { 32, 38 }, { 38, 32 } }) do
                fresh()
                event(wtext(1434, { { 10, 20, o[1] } }), A)
                event(wtext(1434, { { 10, 20, o[2] } }), A)
                settle()
                assert(dump() == ("1434/%d:%d:true:300:%d"):format(K, id(A), today), "the cost 100 and 300: " .. dump())
            end

            -- 4. a repeat changes nothing (idempotent): the same messages three times
            fresh()
            local big = row(1434, 5, 7, 40, 34)
            event(big, A)
            event(msg[B], B)
            settle()
            local once, changed, new = dump(), R.stats.changed, R.stats.new
            assert(new == 41 and changed == 0, ("test setup: %d new, %d changed"):format(new, changed))
            for _ = 1, 2 do
                event(big, A)
                event(msg[B], B)
            end
            settle()
            assert(dump() == once and R.stats.changed == 0 and R.stats.new == 41 and R.stats.taken == 6,
                ("a repeat: %d changed, %d new, %d taken in"):format(R.stats.changed, R.stats.new, R.stats.taken))

            -- 5. another split into messages and chains: the same end
            fresh()
            event(row(1434, 5, 7, 40, 34), A)
            settle()
            once = dump()
            fresh()
            event(row(1434, 5, 7, 10, 34), A)
            event(wtext(1434, { { 30, 7, 34, 34, 34, 34, 34 }, { 15, 7, 34, 34, 34, 34, 34 }, { 35, 7, 34, 34, 34, 34, 34 } }), A)
            event(row(1434, 20, 7, 10, 34), A)
            event(row(1434, 40, 7, 5, 34), A)
            settle()
            assert(dump() == once, "another split: " .. dump():sub(1, 200))

            -- 6. the own code changes nothing: the own name, and the own name written another way (the same code)
            fresh()
            event(msg[B], B)
            settle()
            once = dump()
            local zero = drops()
            assert(id("TESTPLAYER-forever") == W.SelfID(), "test setup: the own code written another way")
            event(msg[C], "Test Player-Forever")
            event(row(1434, 5, 7, 40), "Test Player-Forever")
            event(msg[C], "TESTPLAYER-forever")
            settle()
            assert(dump() == once and R.stats.taken == 1 and R.Accounts() == 1 and dropped(zero) == "",
                ("the own code: %s, %d taken in, %d accounts, dropped %s"):format(dump(), R.stats.taken, R.Accounts(), dropped(zero)))
        end)
    elseif part == "window" then
        -- (F4.3 §2, F3 §13 "Last") The ways' own window: 10 W in a second window, apart from the 40 places of the node
        -- messages - neither touches the other
        local maps = { 2541, 2542, 2543, 2544, 2545, 2546 }
        local counts = {}
        for k, v in pairs(sync.counts or {}) do counts[k] = v end
        local ok, err = pcall(run, function()
            local stats = ns.SyncStatsRef
            local function node(text, who) fire("CHAT_MSG_ADDON", "Gathercraft", text, "CHANNEL", who, nil, nil, nil, "GathercraftSync") end
            local function peers()
                local n = 0
                for _ in pairs(stats.peers) do n = n + 1 end
                return n
            end
            -- 1. 40 node messages, then in the same second 10 W that may come: all 10 through; the 11th dropped and
            -- counted; the node messages and their statistics as without any W
            advance(1.5)
            local zero, dropped0, received0, peers0 = drops(), stats.dropped, stats.received, peers()
            for i = 1, 40 do node(("N:2541;o99254%02d,h,%d,2000,2447"):format(i, 240 * i), "NodeA" .. i .. "-Forever") end
            for i = 1, 10 do event(row(1434, 5, i, 3), "Wsender" .. i .. "-Forever") end
            assert(R.Waiting() == 10 and dropped(zero) == "", ("10 W after 40 node messages: %d waiting, dropped %s"):format(R.Waiting(), dropped(zero)))
            -- (it is dropped without its sender's code being worked out: in a flood the dearest part of a message)
            local codes, senderID = 0, W.SenderID
            W.SenderID = function(...) codes = codes + 1 return senderID(...) end
            event(row(1434, 5, 11, 3), "Wsender11-Forever")
            W.SenderID = senderID
            assert(R.Waiting() == 10 and dropped(zero) == "busy 1", ("the 11th W: %d waiting, dropped %s"):format(R.Waiting(), dropped(zero)))
            assert(codes == 0, "the 11th W: its sender's code was worked out")
            assert(stats.dropped == dropped0 and stats.received == received0 + 40 and peers() == peers0 + 40
                and #(sync.pending[2541] or {}) == 40,
                ("the node messages: %d lost, %d received, %d peers more, %d reports waiting"):format(stats.dropped - dropped0,
                    stats.received - received0, peers() - peers0, #(sync.pending[2541] or {})))
            settle()
            assert(R.stats.taken == 10 and R.Accounts() == 10, ("%d of the 10 taken in, %d accounts"):format(R.stats.taken, R.Accounts()))
            -- (no account, no piece of the 11th)
            assert(not R.Account(id("Wsender11-Forever")) and not R.Read(1434, key(5, 11, 5)) and R.Read(1434, key(5, 10, 5)), "the W dropped at the window left something")

            -- 2. 11 senders at once: 10 through, one dropped and counted - then 40 node messages in the same second,
            -- all through
            advance(1.5)
            fresh()
            zero, dropped0, received0 = drops(), stats.dropped, stats.received
            for i = 1, 11 do event(row(1435, i, 6, 2), "Eleven" .. i .. "-Forever") end
            for i = 1, 40 do node(("N:2542;o99255%02d,h,%d,2000,2447"):format(i, 240 * i), "NodeB" .. i .. "-Forever") end
            assert(R.Waiting() == 10 and dropped(zero) == "busy 1", ("11 senders at once: %d waiting, dropped %s"):format(R.Waiting(), dropped(zero)))
            assert(stats.dropped == dropped0 and stats.received == received0 + 40 and #(sync.pending[2542] or {}) == 40,
                "11 senders at once: the node messages were touched")
            settle()

            -- 3. the other way round (F3 §13): 39 W that may come, with room on their accounts, then a node message in the
            -- same second - through at once (Codex' probe: the third report of a spot imports it)
            advance(1.5)
            fresh()
            local spot = "o992543"
            local entry = ("N:2543;%s,h,5000,5000,2447"):format(spot)
            node(entry, "ProbeA-Forever")
            node(entry, "ProbeB-Forever")
            local p = sync.pending[2543] and sync.pending[2543][1]
            assert(p and p.rc == 2 and not ns.FindNode(2543, spot, 0.5, 0.5, 1), "probe setup: two reports waiting")
            zero, dropped0 = drops(), stats.dropped
            for i = 1, 39 do event(row(1436, i, 7, 2), "Thirtynine" .. i .. "-Forever") end
            assert(R.Waiting() == 10 and dropped(zero) == "busy 29", ("39 W: %d waiting, dropped %s"):format(R.Waiting(), dropped(zero)))
            node(entry, "ProbeC-Forever")
            assert(ns.FindNode(2543, spot, 0.5, 0.5, 1) ~= nil and stats.dropped == dropped0, "39 W, then a node message: not through at once")
            settle()
            assert(R.stats.taken == 10, "the 10 of 39 not taken in")

            -- 4. the window begins with a message and lasts a second: 0.9 s later still full, 1.0 s later free
            advance(1.5)
            fresh()
            for i = 1, 10 do event(row(1434, i, 9, 1), "Sec" .. i .. "-Forever") end
            advance(0.9)
            zero = drops()
            event(row(1434, 11, 9, 1), "Sec11-Forever")
            assert(dropped(zero) == "busy 1", "0.9 s after the window began: " .. dropped(zero))
            advance(0.1)
            event(row(1434, 12, 9, 1), "Sec12-Forever")
            assert(dropped(zero) == "busy 1", "1.0 s after the window began: " .. dropped(zero))
            settle()
            assert(R.Read(1434, key(12, 9, 5)) and not R.Read(1434, key(11, 9, 5)), "the window's second")

            -- 5. no place is taken by a P, the own echo, a W from another channel, the guild, an origin not known, a
            -- blocked player
            advance(1.5)
            fresh()
            zero = drops()
            sync.blocked["Blocked-Forever"] = true
            for i = 1, 12 do
                event("P", "Pinger" .. i .. "-Forever")
                event(row(1434, i, 10, 1), "Test Player-Forever")
                raw(row(1434, i, 10, 1), "Trade" .. i .. "-Forever", "CHANNEL", 5, "Trade")
                raw(row(1434, i, 10, 1), "Guild" .. i .. "-Forever", "GUILD")
                raw(row(1434, i, 10, 1), "Nowhere" .. i .. "-Forever", "CHANNEL")
                event(row(1434, i, 10, 1), "Blocked-Forever")
                -- (0.2.5 a8: the 72 messages in two frames and the 10 after them in a third - more than 60 in one frame
                -- is a burst, see "arrival" 11)
                if i == 6 then advance(1 / 60) end
            end
            sync.blocked["Blocked-Forever"] = nil
            assert(dropped(zero) == "other 24, unknown 12" and R.Waiting() == 0, "what takes no place: " .. dropped(zero))
            advance(1 / 60)
            for i = 1, 10 do event(row(1434, i, 11, 1), "After" .. i .. "-Forever") end
            assert(R.Waiting() == 10 and dropped(zero) == "other 24, unknown 12", "the window was not free: " .. dropped(zero))
        end)
        sync.blocked["Blocked-Forever"] = nil
        for _, m in ipairs(maps) do
            sync.pending[m] = nil
            if ns.db.nodes then ns.db.nodes[m] = nil end
        end
        if sync.counts then
            for k in pairs(sync.counts) do sync.counts[k] = counts[k] end
        end
        if not ok then error(err, 0) end
    elseif part == "jitter" then
        -- (0.2.6-teilen2, Nachtrag 1 to "Schlaues Teilen") The sender may send 240 steps in any 60 s of its own clock.
        -- The receiver counts a sender's steps in 60 s by when they COME: with the channel's delay a little shorter
        -- for a later message, one window of the receiver holds the 240 steps of one window of the sender and one more
        -- full message of the next - 320. That message must be taken in: the sender has booked it as sent, its pieces
        -- would be missing here until they are ridden again. A sender that really floods is still held.
        run(function()
            local X = "Jitter-Forever"
            local x = id(X)
            local function minute()
                local a, sum = R.Account(x), 0
                if not a then return 0 end
                for i = 1, #a.t do if GetTime() - a.t[i] < 60 then sum = sum + a.n[i] end end
                return sum
            end
            local function send(text, who)
                local zero = drops()
                event(text, who or X)
                settle()
                return dropped(zero)
            end
            assert(S.LIMITS.windowSteps == 240 and S.LIMITS.window == 60, "test setup: the sender's window - 240 steps in 60 s")
            -- 1. the sender's first window: three messages of 80 steps, a second apart (240). Its second window begins
            -- 60 s after the first message - whose first message comes here 59.9 s after it: 320 steps in the
            -- receiver's 60 s. All of it is taken in.
            advance(1.5)
            for i = 1, 3 do
                assert(send(row(1434, 0, i, 80)) == "", "the first window, message " .. i)
                advance(1)
            end
            assert(minute() == 240, "test setup: 240 steps of the first window: " .. minute())
            advance(56.9) -- (59.9 s after the first message came)
            local said = send(row(1434, 0, 4, 80))
            assert(said == "" and minute() == 320, ("the next window's first message, 59.9 s after the first: %s (%d steps in the receiver's 60 s)"):format(said == "" and "taken in" or "dropped - " .. said, minute()))
            assert(R.Read(1434, key(0, 4, 5)) and R.Read(1434, key(79, 4, 5)), "its pieces are stored")
            -- ... and the rest of the second window, as the sender sends it (a second apart): taken in as well
            advance(1.1)
            assert(send(row(1434, 0, 5, 80)) == "" and send(row(1434, 0, 6, 80)) == "", "the second window's other messages")
            -- the same with two full messages: 240 steps, and 59.9 s later 240 more would be 480 - only what two of the
            -- sender's windows can bring into 60 s here is let in beyond the 240: a full message of 80, not one of 240
            fresh()
            advance(61)
            assert(send(row(1435, 0, 1, 240)) == "", "240 steps")
            advance(59.9)
            assert(send(row(1435, 0, 2, 160)) == "" and minute() == 400, "160 more inside the 60 s: 400 - " .. minute())
            -- ((0.2.6-teilen3) ... and 80 more: 480 - the limit; the 481st step is dropped. The largest case, 240 and
            -- 240: part "edge")
            assert(send(row(1435, 0, 3, 80)) == "" and minute() == 480, "80 more: 480 - " .. minute())
            assert(send(row(1435, 0, 4, 1)) == "quota 1", "the 481st step in 60 s is dropped")
            -- 2. a sender that floods: 500 steps in 30 s - 240, 15 s later 160 (400), another 15 s later 100: dropped;
            -- and it stays dropped until the first 240 are 60 s old
            fresh()
            advance(61)
            assert(send(row(1436, 0, 1, 240)) == "", "the flood: 240")
            advance(15)
            assert(send(row(1436, 0, 2, 160)) == "" and minute() == 400, "the flood: 400 after 15 s")
            advance(15)
            local decodes, begin = 0, W.DecodeBegin
            W.DecodeBegin = function(...) decodes = decodes + 1 return begin(...) end
            said = send(row(1436, 0, 3, 100))
            W.DecodeBegin = begin
            -- ((0.2.6-teilen3) 400 of 480 used: the message is looked at, and its 100 steps do not fit)
            assert(said == "quota 1" and minute() == 400 and not R.Read(1436, key(0, 3, 5)),
                ("500 steps in 30 s: the last 100 are %s"):format(said == "" and "taken in" or "dropped"))
            advance(29.9)
            assert(send(row(1436, 0, 3, 100)) == "quota 1", "59.9 s after the 240: still held")
            advance(0.2)
            assert(send(row(1436, 0, 3, 100)) == "" and minute() == 260, "60.1 s after the 240: " .. minute())
            -- the other limits are as they were
            assert(R.LIMITS.minuteSteps == 480 and R.LIMITS.minute == 60 and R.LIMITS.daySteps == 6000 and R.LIMITS.accounts == 200,
                "the receiver's limits: 480 steps a sender in 60 s; 6,000 a day and 200 senders as they were")
        end)
    elseif part == "edge" then
        -- (0.2.6-teilen3, Nachtrag 1b) The largest case of the same: a message may have 240 steps - the sender's whole
        -- window. Two of them go 60 s apart by the sender's clock; the second comes a little early: 480 steps in the
        -- receiver's 60 s. It must be taken in - exactly 480 still is; the 481st step is not. A flood is still held.
        run(function()
            local X = "Edge-Forever"
            local x = id(X)
            local function minute()
                local a, sum = R.Account(x), 0
                if not a then return 0 end
                for i = 1, #a.t do if GetTime() - a.t[i] < 60 then sum = sum + a.n[i] end end
                return sum
            end
            local function send(text, who)
                local zero = drops()
                event(text, who or X)
                settle()
                return dropped(zero)
            end
            assert(S.MSG_STEPS == 240 and S.LIMITS.windowSteps == 240, "test setup: a message and the sender's window hold 240 steps")
            -- 1. 240 steps, and 59.9 s later 240 more
            advance(1.5)
            assert(send(row(1434, 0, 1, 240)) == "" and minute() == 240, "the first message of 240 steps")
            advance(59.9)
            local said = send(row(1434, 0, 2, 240))
            assert(said == "" and minute() == 480, ("the second message of 240 steps, 59.9 s after the first: %s (%d steps in the receiver's 60 s)"):format(said == "" and "taken in" or "dropped - " .. said, minute()))
            assert(R.Read(1434, key(0, 2, 5)) and R.Read(1434, key(239, 2, 5)), "its pieces are stored")
            -- exactly 480 is taken, the 481st step is not - without a look at its message
            local decodes, begin = 0, W.DecodeBegin
            W.DecodeBegin = function(...) decodes = decodes + 1 return begin(...) end
            said = send(row(1434, 0, 3, 1))
            W.DecodeBegin = begin
            assert(said == "quota 1" and decodes == 0 and minute() == 480, ("the 481st step in 60 s: %s, %d looks at the message"):format(said == "" and "taken in" or "dropped", decodes))
            -- (479 and a message of two: looked at, and it does not fit; 479 and one: it does - 480)
            fresh()
            advance(61)
            assert(send(row(1435, 0, 1, 240)) == "" and send(row(1435, 0, 2, 239)) == "" and minute() == 479, "test setup: 479 steps")
            assert(send(row(1435, 0, 3, 2)) == "quota 1" and minute() == 479, "two steps beside 479: over")
            assert(send(row(1435, 0, 3, 1)) == "" and minute() == 480, "one step beside 479: exactly 480 is taken in")
            -- 2. a sender that floods: 600 steps in 30 s - 240, 15 s later 240 (480), another 15 s later 120: dropped,
            -- and held until the first 240 are 60 s old
            fresh()
            advance(61)
            assert(send(row(1436, 0, 1, 240)) == "", "the flood: 240")
            advance(15)
            assert(send(row(1436, 0, 2, 240)) == "" and minute() == 480, "the flood: 480 after 15 s")
            advance(15)
            said = send(row(1436, 0, 3, 120))
            assert(said == "quota 1" and minute() == 480 and not R.Read(1436, key(0, 3, 5)), "600 steps in 30 s: the last 120 are " .. (said == "" and "taken in" or "dropped"))
            advance(29.9)
            assert(send(row(1436, 0, 3, 120)) == "quota 1", "59.9 s after the first 240: still held")
            advance(0.2)
            assert(send(row(1436, 0, 3, 120)) == "" and minute() == 360, "60.1 s after the first 240: " .. minute())
            assert(R.LIMITS.minuteSteps == 480 and R.LIMITS.minute == 60 and R.LIMITS.daySteps == 6000 and R.LIMITS.accounts == 200,
                "the receiver's limits: 480 steps a sender in 60 s; 6,000 a day and 200 senders as they were")
        end)
    elseif part == "grenzen" then
        -- (0.2.6-grenzen1, Auftrag grenzen-rueckfall 02.12.2026) The receiver's higher limits: 480 steps per sender in a
        -- sliding 60 s (240 + 240 at the window's edge go through), 6,000 a day - each exactly at the limit and one over;
        -- a flood (600 in 30 s) is still limited. The other limits unchanged.
        run(function()
            local X = "Grenze-Forever"
            local x = id(X)
            local function minute()
                local a, sum = R.Account(x), 0
                if not a then return 0 end
                for i = 1, #a.t do if GetTime() - a.t[i] < 60 then sum = sum + a.n[i] end end
                return sum
            end
            local function day() local a = R.Account(x) return a and a.day == today and a.used or 0 end
            local function send(text, who)
                local zero = drops()
                event(text, who or X)
                settle()
                return dropped(zero)
            end
            local fails = {}
            local function check(c, t) if not c then fails[#fails + 1] = t end end
            check(R.LIMITS.minuteSteps == 480 and R.LIMITS.daySteps == 6000, ("the limits: %s in 60 s, %s a day (wanted 480, 6,000)"):format(
                tostring(R.LIMITS.minuteSteps), tostring(R.LIMITS.daySteps)))
            check(R.LIMITS.accounts == 200 and R.LIMITS.zone == 8000 and R.LIMITS.total == 60000 and R.LIMITS.ids == 2 and R.LIMITS.minute == 60,
                "a limit that stays changed")
            -- 1. 240 + 240 just under 60 s apart: both taken (the sender's two full messages at the window's edge)
            advance(1.5)
            check(send(row(1434, 0, 1, 240)) == "", "the first 240")
            advance(59.9)
            local said = send(row(1434, 0, 2, 240))
            check(said == "" and minute() == 480, ("240 more 59.9 s later: %s, %d in the 60 s"):format(said, minute()))
            -- ... and one step more in that window is over
            check(send(row(1434, 0, 3, 1)) == "quota 1", "the 481st step in 60 s")
            -- 2. a flood: 600 in 30 s - 240, 240, 120 ten seconds apart: the 120 are dropped
            fresh()
            advance(61)
            local f1 = send(row(1435, 0, 1, 240))
            advance(10)
            local f2 = send(row(1435, 0, 2, 240))
            advance(10)
            local f3 = send(row(1435, 0, 3, 120))
            check(f1 == "" and f2 == "" and f3 == "quota 1" and minute() == 480, ("600 in 30 s: %s/%s/%s, %d in the 60 s"):format(f1, f2, f3, minute()))
            -- 3. 6,000 a day: twelve times 240 + 240 (61 s apart) = 5,760, then 239 = 5,999; 2 more over, 1 more = 6,000;
            -- 61 s later one more step is over; another sender may
            fresh()
            advance(61)
            for i = 1, 12 do
                local a1, a2 = send(row(1436, 0, 2 * i - 1, 240)), send(row(1436, 0, 2 * i, 240))
                if a1 ~= "" or a2 ~= "" then check(false, ("the day's messages %d: %s/%s"):format(i, a1, a2)) break end
                advance(61)
            end
            check(day() == 5760, "test setup: 5,760 a day: " .. day())
            check(send(row(1436, 0, 25, 239)) == "" and day() == 5999, "239 more: " .. day())
            check(send(row(1436, 0, 26, 2)) == "quota 1" and day() == 5999, "2 more (6,001): taken")
            check(send(row(1436, 0, 26, 1)) == "" and day() == 6000, "1 more (6,000 exactly): " .. day())
            advance(61)
            check(send(row(1436, 0, 27, 1)) == "quota 1" and day() == 6000, "the 6,001st step of the day")
            check(send(row(1436, 0, 27, 1), "Andere-Forever") == "", "another sender on the same day")
            assert(#fails == 0, #fails .. " case(s) wrong:\n" .. table.concat(fails, "\n"))
        end)
    elseif part == "quota" then
        -- (F3 §5.2, F4 §D, F4.2 Nr. 3) The senders' accounts: 480 steps in a sliding 60 s, 6,000 a day (0.2.6-grenzen1;
        -- were 300 and 3,000 - the same scenarios, the mock's clock moved as before), 200 accounts a
        -- session; reserved at the check, booked at the take-over, given back at an abort; the steps as they were sent
        run(function()
            local X = "Quota-Forever"
            local x = id(X)
            local function minute() -- (the steps booked in the 60 s before now)
                local a, sum = R.Account(x), 0
                if not a then return 0 end
                for i = 1, #a.t do if GetTime() - a.t[i] < 60 then sum = sum + a.n[i] end end
                return sum
            end
            local function day() local a = R.Account(x) return a and a.day == today and a.used or 0 end
            local function send(text, who)
                local zero = drops()
                event(text, who or X)
                settle()
                return dropped(zero)
            end
            assert(R.LIMITS.minuteSteps == 480 and R.LIMITS.daySteps == 6000 and R.LIMITS.accounts == 200 and R.LIMITS.minute == 60
                and R.LIMITS.window == 10 and R.LIMITS.buffer == 20 and R.LIMITS.age == 30, "the limits are not the concept's")
            -- 1. 480 in a sliding 60 s: 240, a second later 240 - full; the next step is dropped without a look at it,
            -- until the first 240 are 60 s old; then 240 more do not fit beside the second 240 and the 1 (481)
            advance(1.5)
            assert(send(row(1434, 0, 1, 240)) == "" and minute() == 240, "240 steps")
            advance(1)
            assert(send(row(1434, 0, 2, 240)) == "" and minute() == 480 and day() == 480, "240 more: " .. minute())
            advance(1)
            local decodes, begin = 0, W.DecodeBegin
            W.DecodeBegin = function(...) decodes = decodes + 1 return begin(...) end
            local said = send(row(1434, 0, 3, 1))
            W.DecodeBegin = begin
            assert(said == "quota 1" and decodes == 0, ("the 481st step: %s, %d looks at the message"):format(said, decodes))
            advance(57.9) -- (59.9 s after the 240)
            assert(send(row(1434, 0, 3, 1)) == "quota 1", "59.9 s after the 240: not dropped")
            advance(0.2)
            assert(send(row(1434, 0, 3, 1)) == "" and minute() == 241, "60.1 s after the 240: " .. minute())
            assert(send(row(1434, 0, 4, 240)) == "quota 1" and minute() == 241, "240 beside 241: taken")
            assert(not R.Read(1434, key(0, 4, 5)), "a piece of the message over the limit was stored")
            advance(1.2) -- (the second 240 are 60 s old now)
            assert(send(row(1434, 0, 4, 240)) == "" and minute() == 241, "240 beside 1: " .. minute())
            assert(day() == 721, "the day's steps: " .. day())

            -- 2. 6,000 a day: 240 + 240 every 61 s up to 5,760, then 239 and 1 (6,000) - the next step is dropped, 61 s
            -- later too; the next day it is taken
            fresh()
            advance(61)
            for i = 1, 12 do
                assert(send(row(1435, 0, 2 * i - 1, 240)) == "" and send(row(1435, 0, 2 * i, 240)) == "", "the messages of the day " .. i)
                advance(61)
            end
            -- (5,760 used: 241 more are looked at and do not fit into the day - as 239 and 2; 239 and then 1 do)
            assert(send(row(1435, 0, 25, 239)) == "" and day() == 5999 and minute() == 239, "239 steps beside 5,760 of the day")
            assert(send(row(1435, 0, 26, 2)) == "quota 1" and day() == 5999, "2 steps beside 5,999 of the day")
            assert(send(row(1435, 0, 26, 1)) == "" and day() == 6000, "6,000 steps a day: " .. day())
            advance(61)
            decodes = 0
            W.DecodeBegin = function(...) decodes = decodes + 1 return begin(...) end
            said = send(row(1435, 0, 27, 1))
            W.DecodeBegin = begin
            assert(said == "quota 1" and minute() == 0 and decodes == 0, ("the 6,001st step of the day: %s, %d looks at the message"):format(said, decodes))
            assert(send(row(1435, 0, 27, 1), "Other-Forever") == "", "another sender on the same day")
            today = today + 1
            assert(send(row(1435, 0, 27, 1)) == "" and day() == 1, "the next day: " .. day())

            -- 3. (F4 §H) midnight with a 60 s window running: the day's counter is empty, the 60 s go on
            fresh()
            advance(61)
            assert(send(row(1436, 0, 1, 240)) == "" and send(row(1436, 0, 2, 240)) == "", "480 steps before midnight")
            today = today + 1
            advance(5)
            assert(send(row(1436, 0, 3, 1)) == "quota 1" and day() == 0, "a step 5 s after midnight, 480 in the last 60 s")
            advance(56)
            assert(send(row(1436, 0, 3, 1)) == "" and day() == 1 and minute() == 1, "61 s after the 480")

            -- 4. (F4.2 Nr. 3) 200 accounts: the 201st sender is dropped without a look at its message - over midnight
            -- too, which only empties the days' counters; after the session's end (a login) it may come
            fresh()
            advance(61)
            for i = 1, 200 do
                if i % 10 == 1 then advance(1.01) end
                event(row(1437, i, 1, 1), ("Account%d-Forever"):format(i))
            end
            settle()
            assert(R.Accounts() == 200 and R.stats.taken == 200, ("%d accounts, %d taken in"):format(R.Accounts(), R.stats.taken))
            advance(1.01)
            decodes = 0
            W.DecodeBegin = function(...) decodes = decodes + 1 return begin(...) end
            said = send(row(1437, 201, 1, 1), "Account201-Forever")
            W.DecodeBegin = begin
            assert(said == "accounts 1" and decodes == 0 and R.Accounts() == 200 and not R.Read(1437, key(201, 1, 5)),
                ("the 201st sender: %s, %d looks"):format(said, decodes))
            -- (a sender with an account still may; one of them at the day's limit may not)
            assert(send(row(1437, 7, 2, 1), "Account7-Forever") == "", "a sender with an account")
            local a9 = R.Account(id("Account9-Forever"))
            a9.used = R.LIMITS.daySteps
            assert(send(row(1437, 9, 2, 1), "Account9-Forever") == "quota 1", "test setup: an account at the day's limit")
            today = today + 1
            advance(1.01)
            assert(send(row(1437, 201, 1, 1), "Account201-Forever") == "accounts 1" and R.Accounts() == 200, "the 201st sender after midnight")
            assert(send(row(1437, 9, 2, 1), "Account9-Forever") == "" and a9.used == 1 and a9.day == today, "midnight did not empty the day's counter")
            fire("PLAYER_LOGIN")
            W.State()
            advance(1.01)
            assert(R.Accounts() == 0, "a login kept the accounts")
            assert(send(row(1437, 201, 1, 1), "Account201-Forever") == "" and R.Accounts() == 1 and R.Read(1437, key(201, 1, 5)),
                "the 201st sender after the session's end")
            -- (a message that is no W leaves no account; the last free place is not taken by it)
            fresh()
            advance(1.01)
            R.LIMITS.accounts = 2
            assert(send(row(1437, 1, 1, 1), "One-Forever") == "" and send("WAAWaAoFA!", "Bad-Forever") == "invalid 1" and R.Accounts() == 1,
                "a message that is no W left an account")
            assert(send(row(1437, 2, 1, 1), "Two-Forever") == "" and send(row(1437, 3, 1, 1), "Three-Forever") == "accounts 1", "two accounts")
            -- (two new senders waiting for the one place left: the first gets it, the second is turned away at its check)
            fresh()
            advance(1.01)
            R.LIMITS.accounts = 1
            local zero = drops()
            event(row(1437, 2, 1, 1), "Two-Forever")
            event(row(1437, 3, 1, 1), "Three-Forever")
            assert(R.Waiting() == 2, "test setup: both waiting")
            settle()
            assert(dropped(zero) == "accounts 1" and R.Accounts() == 1 and R.Read(1437, key(2, 1, 5)) and not R.Read(1437, key(3, 1, 5)),
                "two new senders and one place: " .. dropped(zero))
            R.LIMITS.accounts = 200
            -- the minute counts from when a message came, not from when it was taken in: 240 steps come and are taken in
            -- 20 s later; 61 s after they came the next 240 fit
            fresh()
            advance(61)
            event(row(1437, 0, 5, 240), X)
            local came, real = GetTime(), GetTime
            GetTime = function() return real() + 20 end
            settle()
            GetTime = real
            local booked = R.Account(x)
            assert(booked and #booked.t == 1 and booked.t[1] == came, "the steps are not booked at the time their message came")
            advance(61)
            assert(send(row(1437, 0, 6, 240)) == "", "61 s after the first message came: the next 240 do not fit")

            -- 5. the vector with a piece sent twice: two steps on the account, one piece stored (the higher cost, normal)
            fresh()
            advance(61)
            assert(send(VECTOR2) == "" and minute() == 2 and day() == 2, ("the vector: %d steps booked"):format(minute()))
            assert(dump() == ("1434/%d:%d:true:300:%d"):format(key(10, 20, 5), x, today), "the vector: " .. dump())
            -- an abort after the reservation gives both back - nothing booked, nothing stored
            fresh()
            advance(1.01)
            local function untilTaking()
                local guard = 0
                while not (R.Job() and R.Job().phase == "take") do
                    assert(R.Work(1) > 0, "test setup: the message is not being taken in")
                    guard = guard + 1
                    assert(guard < 2000, "test setup: never reserved")
                end
            end
            event(VECTOR2, X)
            untilTaking()
            local a = R.Account(x)
            assert(a and a.reserved == 2 and minute() == 0 and dump() == "", "the vector checked: 2 steps reserved, nothing booked or stored yet")
            local zero = drops()
            slash("ways clear")
            settle()
            assert(a.reserved == 0 and minute() == 0 and day() == 0 and dump() == "" and db.waysForeign == nil and dropped(zero) == "aborted 1",
                ("the abort: %d reserved, %d booked, dropped %s"):format(a.reserved, minute(), dropped(zero)))

            -- 6. 478 steps used in the minute, the vector's two reserved and not yet booked: the next W with one step is
            -- turned away already; after the take-over the account is full (480; 0.2.6-grenzen1, was 298 and 300)
            fresh()
            advance(61)
            assert(send(row(1434, 0, 1, 240)) == "" and send(row(1434, 0, 2, 238)) == "" and minute() == 478, "478 steps")
            event(VECTOR2, X)
            untilTaking()
            a = R.Account(x)
            assert(a.reserved == 2 and minute() == 478, "the two reserved beside 478")
            zero = drops()
            event(row(1434, 0, 3, 1), X)
            assert(dropped(zero) == "quota 1" and R.Waiting() == 0, "a step while the two are reserved: " .. dropped(zero))
            settle()
            assert(minute() == 480 and a.reserved == 0 and not R.Read(1434, key(0, 3, 5)), "after the take-over: " .. minute())
            -- (the same with the two given back: then the step fits)
            fresh()
            advance(61)
            assert(send(row(1434, 0, 1, 240)) == "" and send(row(1434, 0, 2, 238)) == "", "478 steps again")
            event(VECTOR2, X)
            untilTaking()
            slash("ways clear")
            assert(R.Account(x).reserved == 0, "the two not given back")
            local said = send(row(1434, 0, 3, 1))
            assert(said == "" and minute() == 479, ("a step after the two were given back: %d, dropped %s"):format(minute(), said))
            -- (479 used and a message of two: it is looked at, and does not fit)
            fresh()
            advance(61)
            assert(send(row(1434, 0, 1, 240)) == "" and send(row(1434, 0, 2, 239)) == "" and send(VECTOR2) == "quota 1" and minute() == 479,
                "two steps beside 479")
        end)
    elseif part == "origin" then
        -- (order nr. 1, 5; R2-M1) Only a W from the public Sync channel as it is now is taken in; the guild, other
        -- channels and an origin not known are dropped and counted. Where a message came from is decided before
        -- anything that learns who oneself is - also checked in the code itself (F3 §13 "statische Prüfung").
        run(function()
            local OTHER = "Other Player-Forever"
            local h = S.heard
            local function at() return { ways = h.ways, pings = h.pings, echo = h.echo, other = h.other, unknown = h.unknown } end
            local function moved(a)
                local b = at()
                return ("ways %+d pings %+d echo %+d other %+d unknown %+d"):format(b.ways - a.ways, b.pings - a.pings, b.echo - a.echo,
                    b.other - a.other, b.unknown - a.unknown)
            end
            -- 1. the right channel (by number and name, by one of them), another channel, an origin not known, the guild,
            -- a whisper: only the right channel is stored - the others counted by their reason
            local cases = {
                { "CHANNEL", 7, "GathercraftSync", "", true }, { "CHANNEL", nil, "GathercraftSync", "", true },
                { "CHANNEL", 7, nil, "", true }, { "CHANNEL", nil, "7. GathercraftSync", "", true },
                { "CHANNEL", 5, "Trade", "other 1" }, { "CHANNEL", 5, nil, "other 1" }, { "CHANNEL", nil, "Trade", "other 1" },
                { "CHANNEL", 7, "Trade", "other 1" }, { "CHANNEL", 5, "GathercraftSync", "other 1" },
                { "CHANNEL", nil, "5. GathercraftSync", "other 1" },
                { "CHANNEL", nil, nil, "unknown 1" }, { "CHANNEL", nil, "", "unknown 1" },
                { "GUILD", nil, nil, "other 1" }, { "WHISPER", nil, nil, "other 1" }, { "GUILD", 7, "GathercraftSync", "other 1" },
            }
            advance(1.5)
            for i, c in ipairs(cases) do
                local zero, heard0 = drops(), h.ways
                raw(row(1434, 1, i, 2), OTHER, c[1], c[2], c[3])
                settle()
                local stored = R.Read(1434, key(1, i, 5)) ~= nil
                assert(dropped(zero) == c[4] and stored == (c[5] == true) and h.ways - heard0 == (c[5] and 1 or 0),
                    ("case %d (%s, %s, %s): dropped %s, stored %s"):format(i, c[1], tostring(c[2]), tostring(c[3]), dropped(zero), tostring(stored)))
            end
            assert(R.Accounts() == 1 and R.stats.taken == 4, "only the four from GathercraftSync count")
            -- GathercraftSync's own number not known (not joined): an origin not known
            local zero = drops()
            GetChannelName = function() return 0 end
            event(row(1434, 30, 30, 2), OTHER)
            GetChannelName = function(name) if name == "GathercraftSync" then return 7, name end return 0 end
            settle()
            assert(dropped(zero) == "unknown 1" and not R.Read(1434, key(30, 30, 5)), "not in the channel: " .. dropped(zero))
            -- (a7: the answer to the last question about an origin is kept - the same channel fields are another answer
            -- once GathercraftSync has another number: channel 7 while it is 7 - from it; the same while it is 8 - from
            -- another channel; and from it again while it is 7)
            zero = drops()
            raw(row(1434, 40, 34, 2), OTHER, "CHANNEL", 7)
            GetChannelName = function(name) if name == "GathercraftSync" then return 8, name end return 0 end
            raw(row(1434, 40, 35, 2), OTHER, "CHANNEL", 7)
            GetChannelName = function(name) if name == "GathercraftSync" then return 7, name end return 0 end
            raw(row(1434, 40, 36, 2), OTHER, "CHANNEL", 7)
            settle()
            assert(dropped(zero) == "other 1" and R.Read(1434, key(40, 34, 5)) and not R.Read(1434, key(40, 35, 5)) and R.Read(1434, key(40, 36, 5)),
                ("the same channel fields while GathercraftSync has another number: dropped %s, stored %s/%s/%s, %d waiting"):format(dropped(zero),
                    tostring(R.Read(1434, key(40, 34, 5)) ~= nil), tostring(R.Read(1434, key(40, 35, 5)) ~= nil), tostring(R.Read(1434, key(40, 36, 5)) ~= nil), R.Waiting()))
            -- the own name not known for sure: every W is dropped - a foreign one, and the own echo (it could not be
            -- told apart); nothing stored, no account
            zero = drops()
            local accounts = R.Accounts()
            UnitFullName = function() end
            event(row(1434, 31, 30, 2), "Stranger-Forever")
            event(row(1434, 32, 30, 2), "Test Player-Forever")
            settle()
            UnitFullName = function(u) if u == "player" then return "Test Player", "Forever" end end
            settle()
            assert(dropped(zero) == "identity 2" and not R.Read(1434, key(31, 30, 5)) and not R.Read(1434, key(32, 30, 5))
                and R.Accounts() == accounts, "the own name not known: " .. dropped(zero))
            -- a blocked player: nothing counted, nothing stored
            zero = drops()
            sync.blocked["Blocked-Forever"] = true
            event(row(1434, 33, 30, 2), "Blocked-Forever")
            sync.blocked["Blocked-Forever"] = nil
            settle()
            assert(dropped(zero) == "" and not R.Read(1434, key(33, 30, 5)), "a blocked player")

            -- 2. (R2-M1) the own short name "Test"; the own P on GathercraftSync (7); at once a P with the same text from
            -- "Test Fern" on Trade (5): other +1. 12 s later a P of Test Fern on 7: a ping seen - not the own echo
            UnitFullName = function(u) if u == "player" then return "Test", "Forever" end end
            UnitName = function(u) if u == "player" then return "Test" end return keep.name(u) end
            local function expect(a, want, what) assert(moved(a) == want, ("%s: %s (wanted %s)"):format(what, moved(a), want)) end
            advance(11)
            ns.SyncWaySent("P")
            local a = at()
            raw("P", "Test Fern-Forever", "CHANNEL", 5, "Trade")
            expect(a, "ways +0 pings +0 echo +0 other +1 unknown +0", "a P of Test Fern on Trade right after the own P")
            advance(12)
            a = at()
            raw("P", "Test Fern-Forever", "CHANNEL", 7, "GathercraftSync")
            expect(a, "ways +0 pings +1 echo +0 other +0 unknown +0", "a P of Test Fern on GathercraftSync 12 s later")
            -- the same with a W in place of the late P: the lead-in on the other channel does not make the sender oneself -
            -- the W counts as a foreign voice (its sender's code with the piece)
            local W1 = row(1434, 3, 20, 2)
            ns.SyncWaySent(W1)
            a, zero = at(), drops()
            raw(W1, "Test Oak-Forever", "CHANNEL", 5, "Trade")
            expect(a, "ways +0 pings +0 echo +0 other +1 unknown +0", "the own W's text from Test Oak on Trade right after it")
            assert(dropped(zero) == "other 1", "the lead-in W: " .. dropped(zero))
            advance(12)
            a = at()
            raw(W1, "Test Oak-Forever", "CHANNEL", 7, "GathercraftSync")
            settle()
            expect(a, "ways +1 pings +0 echo +0 other +0 unknown +0", "a W of Test Oak on GathercraftSync 12 s later")
            local p = R.Read(1434, key(3, 20, 5))
            assert(p and #p.ids == 1 and p.ids[1] == id("Test Oak-Forever") and R.Account(id("Test Oak-Forever")),
                "the W of Test Oak is no foreign voice")
            -- an origin not known in the lead-in: the same
            ns.SyncWaySent("P")
            a = at()
            raw("P", "Test Elm-Forever", "CHANNEL")
            expect(a, "ways +0 pings +0 echo +0 other +0 unknown +1", "a P of Test Elm without channel fields right after the own P")
            advance(12)
            a = at()
            raw("P", "Test Elm-Forever", "CHANNEL", 7, "GathercraftSync")
            expect(a, "ways +0 pings +1 echo +0 other +0 unknown +0", "a P of Test Elm on GathercraftSync 12 s later")
            local W2 = row(1434, 3, 22, 2)
            ns.SyncWaySent(W2)
            a, zero = at(), drops()
            raw(W2, "Test Yew-Forever", "CHANNEL")
            expect(a, "ways +0 pings +0 echo +0 other +0 unknown +1", "the own W's text from Test Yew without channel fields")
            assert(dropped(zero) == "unknown 1", "the lead-in W, origin not known: " .. dropped(zero))
            advance(12)
            a = at()
            raw(W2, "Test Yew-Forever", "CHANNEL", 7, "GathercraftSync")
            settle()
            expect(a, "ways +1 pings +0 echo +0 other +0 unknown +0", "a W of Test Yew on GathercraftSync 12 s later")
            p = R.Read(1434, key(3, 22, 5))
            assert(p and p.ids[1] == id("Test Yew-Forever"), "the W of Test Yew is no foreign voice")
            -- (what the order keeps apart: on GathercraftSync itself, within the 10 s, the own W's text from a name that
            -- begins with the own is the own echo - not stored, no account)
            local W3 = row(1434, 3, 24, 2)
            ns.SyncWaySent(W3)
            a, zero = at(), drops()
            raw(W3, "Test Ivy-Forever", "CHANNEL", 7, "GathercraftSync")
            settle()
            expect(a, "ways +0 pings +0 echo +0 other +0 unknown +0", "the own W back under the own two-part name")
            assert(dropped(zero) == "" and not R.Read(1434, key(3, 24, 5)) and not R.Account(id("Test Ivy-Forever")), "the own echo was stored")

            -- 3. the code itself: in the receive path no call that learns stands before the decision where the message
            -- came from. Every call before it is one of a known few; none of those learns; the learning call stands once,
            -- after it; the receiver is offered the W after it.
            -- (a7, R1-M1: a message is told apart by the handler, S.Heard, when it comes - the receive path up to the
            -- window is the handler; Look, in the work frame, works out the sender's code and offers the W)
            local send = source("WaysSend.lua")
            local words = { ["and"] = true, ["or"] = true, ["not"] = true, ["if"] = true, ["function"] = true, ["return"] = true,
                ["elseif"] = true, ["while"] = true, ["until"] = true }
            local function callsOf(text, known, what)
                local n = 0
                for name in text:gmatch("([%a_][%w_%.:]*)%s*%(") do
                    if not words[name] then
                        n = n + 1
                        assert(known[name], ("a call %s that is not known: %s"):format(what, name))
                    end
                end
                return n
            end
            local from = assert(send:find("\nfunction S.Heard(", 1, true), "S.Heard not found")
            local to = assert(send:find("\nend\n", from, true))
            local body = send:sub(from, to):gsub("%-%-[^\n]*", "")
            local decision = assert(body:find('if from ~= "sync" then', 1, true), "the origin decision not found")
            local decided = assert(body:find("\n    end\n", decision, true))
            local before, after = body:sub(1, decided), body:sub(decided)
            -- ((0.2.5 a8) GetTime: the frame of the burst's counter, read before anything else)
            -- ((0.2.6-kanal1, M1) ns.SyncWayChannel: GathercraftSync's number as the sending reads it - it learns nothing)
            local allowed = { ["S.Heard"] = true, AllOff = true, ["ns.AnySecret"] = true, type = true, ["text:byte"] = true,
                ["ns.SyncSenderBlocked"] = true, GetChannelName = true, ["ns.SyncWayChannel"] = true, Keep = true, ["R.Drop"] = true, ["W.SelfID"] = true, Origin = true,
                GetTime = true }
            local calls = callsOf(before, allowed, "before the origin decision")
            assert(calls >= 12, "test setup: the calls before the origin decision were not read (" .. calls .. ")")
            local LEARNS = { "SyncSenderFlags", "LearnSelf", "selfNames", "IsSelf" }
            for _, w in ipairs(LEARNS) do assert(not before:find(w, 1, true), w .. " before the origin decision") end
            local _, flags = send:gsub("SyncSenderFlags", "")
            assert(flags == 1 and after:find("ns.SyncSenderFlags(sender, text)", 1, true), "the learning call is not once, after the decision")
            -- (after the decision and the own name: the window - only counted -, the places; nothing else is called)
            -- ((0.2.5 a8, R2-N1) the own code is asked after the origin decision: W.SelfID)
            local afterKnown = { ["ns.SyncSenderFlags"] = true, Keep = true, ["S.OnEcho"] = true, GetTime = true, ["R.Unwanted"] = true,
                ["R.Drop"] = true, ["R.Arrive"] = true, ["R.Waiting"] = true, ["R.Stamp"] = true, ["W.SelfID"] = true }
            assert(callsOf(after, afterKnown, "after the origin decision") >= 8, "test setup: the calls after the origin decision were not read")
            local window = assert(after:find("R.Arrive(", 1, true), "the ways' window is not counted when a W comes")
            assert(window > after:find("ns.SyncSenderFlags", 1, true) and not before:find("R.Arrive", 1, true), "the window is counted before the own check")
            -- (the handler works out no sender's code and offers nothing: that is the work frame's look)
            for _, w in ipairs({ "SenderID", "R.Offer", "Decode" }) do assert(not body:find(w, 1, true), w .. " in the handler") end
            local _, numbers = send:gsub('GetChannelName%("GathercraftSync"%)', "")
            assert(numbers == 1 and body:find('GetChannelName("GathercraftSync")', 1, true), "the channel's number is not read once, when a message comes")
            local lFrom = assert(send:find("\nlocal function Look(", 1, true), "Look not found")
            local lookBody = send:sub(lFrom, (assert(send:find("\nend\n", lFrom, true)))):gsub("%-%-[^\n]*", "")
            local inLook = { Look = true, AllOff = true, ["W.SelfID"] = true, Keep = true, ["R.Drop"] = true, ["W.SenderID"] = true,
                ["S.OnEcho"] = true, ["R.Offer"] = true }
            assert(callsOf(lookBody, inLook, "in the look") >= 7, "test setup: the look's calls were not read")
            for _, w in ipairs(LEARNS) do assert(not lookBody:find(w, 1, true), w .. " in the look") end
            assert(lookBody:find("R.Offer(text, id, entry, at, stamp)", 1, true) and not lookBody:find("GetChannelName", 1, true)
                and not lookBody:find("GetTime", 1, true), "the look does not offer the W with the time and the stamp of when it came")
            -- (the helpers called before the decision learn nothing)
            local function fn(text, head)
                local s = assert(text:find(head, 1, true), head .. " not found")
                return text:sub(s, (assert(text:find("\nend\n", s, true))))
            end
            for _, head in ipairs({ "local function AllOff(", "local function Keep(" }) do
                local f = fn(send, head)
                for _, w in ipairs(LEARNS) do assert(not f:find(w, 1, true), w .. " in " .. head) end
            end
            local syncLua = source("Sync.lua")
            -- (the merge of the release 0.2.4, 28.11.2026) There is one function that says where a message came from:
            -- Sync.lua's, asked by the node receiving (0.2.4 a12) and - as ns.SyncOrigin - by WaysSend.lua. WaysSend.lua
            -- has no copy of it and no other reading of the channel fields: the one call stands in the handler (the
            -- event's entry), the look in the work frame asks nothing about the origin again.
            local code = send:gsub("%-%-[^\n]*", "")
            assert(S.Origin == ns.SyncOrigin and type(ns.SyncOrigin) == "function", "WaysSend's Origin is not Sync.lua's one function")
            local _, lines = code:gsub("\nlocal Origin = ns%.SyncOrigin\n", "")
            assert(lines == 1 and not code:find("function Origin", 1, true) and not code:find("function S.Origin", 1, true),
                "WaysSend.lua does not take Sync.lua's Origin in one line, or has a copy of its own")
            local _, asked = code:gsub("[^%w_%.]Origin%(", "")
            assert(asked == 1 and body:find("local from = Origin(channel, localID, name)", 1, true), "the origin is not asked once, in the handler")
            assert(not lookBody:find("Origin", 1, true) and not lookBody:find("localID ==", 1, true), "the look asks where a message came from again")
            assert(not code:find('"gathercraftsync"', 1, true), "WaysSend.lua compares a channel's name itself")
            local _, defs = syncLua:gsub("\nlocal function Origin%(", "")
            local _, exports = syncLua:gsub("\nns%.SyncOrigin = Origin\n", "")
            assert(defs == 1 and exports == 1, ("Sync.lua has %d Origin functions and gives it out %d times"):format(defs, exports))
            local origin = fn(syncLua, "local function Origin(")
            for _, w in ipairs(LEARNS) do assert(not origin:find(w, 1, true), w .. " in Sync.lua's Origin") end
            -- (the other questions both receivings ask exist once as well)
            for _, head in ipairs({ "\nns.SyncSenderBlocked = function", "\nlocal function WayChannel(", "\nlocal function SendOK(" }) do
                local _, n = syncLua:gsub(head:gsub("[%(%.]", "%%%0"), "")
                assert(n == 1, ("%d times in Sync.lua: %s"):format(n, head:sub(2)))
            end
            assert(not syncLua:find("WayOK", 1, true), "Sync.lua has a second question whether the game took a message")
            for _, file in ipairs({ "WaysReceive.lua", "WaysIdentity.lua" }) do
                local text = source(file)
                for _, w in ipairs(LEARNS) do assert(not text:find(w, 1, true), w .. " in " .. file) end
            end
            local blocked = fn(syncLua, "ns.SyncSenderBlocked = function(sender)")
            assert(blocked:find("return DB().blocked[ShortName(sender)] == true", 1, true), "the blocked list's question is not the plain one")
            for _, w in ipairs(LEARNS) do assert(not blocked:find(w, 1, true), w .. " in the blocked list's question") end
            -- Sync.lua's handler: the ways' prefix ends in WaysSend's S.Heard, before the node messages' own check
            local receive = fn(syncLua, "local function Receive(")
            local branch = assert(receive:find("if prefix == WAY_PREFIX then", 1, true))
            local branchEnd = assert(receive:find("\n    end\n", branch, true))
            local ways = receive:sub(branch, branchEnd):gsub("%-%-[^\n]*", "")
            assert(ways:find("ns.WaysSend.Heard(text, distribution, sender, localID, chanName, f5, f6, f9)", 1, true) and ways:find("return", 1, true),
                "Sync.lua does not hand the ways' prefix to S.Heard and end")
            for _, w in ipairs(LEARNS) do assert(not ways:find(w, 1, true), w .. " in the ways' branch of Sync.lua") end
            assert(branch < assert(receive:find("LearnSelf", 1, true)), "the ways' branch is not before the node messages' own check")
        end)
        sync.blocked["Blocked-Forever"] = nil
    elseif part == "validate" then
        -- (F3 §3.4, F4 §C, §H "Empfang") All or nothing: a W is taken in only when all of it holds - a zone with a size
        -- (visited or not), every square inside its grid of ceil(size / 25), at most 240 steps, 10-250 bytes
        local HBD = LibStub("HereBeDragons-2.0")
        local keepSize = HBD.GetZoneSize
        local ok, err = pcall(run, function()
            local n = 0
            -- (every message from a sender of its own: an account is left only by one that is taken in)
            local function send(text)
                n = n + 1
                if n % 9 == 0 then advance(1.01) end
                local who = ("Valid%d-Forever"):format(n)
                local zero, before, taken = drops(), dump(), R.stats.taken
                event(text, who)
                settle()
                local said = dropped(zero)
                if said ~= "" then
                    assert(dump() == before and R.stats.taken == taken and not R.Account(id(who)), "a message dropped (" .. said .. ") left something")
                else
                    assert(R.stats.taken == taken + 1 and R.Account(id(who)), "a message neither dropped nor taken in")
                end
                return said
            end
            advance(1.5)
            -- 1. a zone never visited, with a size: taken. An id without a size, the zone 0, the largest id: dropped
            assert(not (db.paths and db.paths.zones and db.paths.zones[1439]), "test setup: a zone never visited")
            assert(send(row(1439, 1, 1, 2)) == "" and R.Read(1439, key(1, 1, 5)) and R.Read(1439, key(2, 1, 5)), "a zone never visited")
            assert(send(row(1440, 1, 1, 2)) == "invalid 1", "an id without a size")
            assert(send(row(0, 1, 1, 2)) == "invalid 1" and send(row(262143, 1, 1, 2)) == "invalid 1", "the zone 0, the largest id")

            -- 2. the last, partial square - with the sizes as the game gives them (the real ns.PathsGrid over
            -- HereBeDragons): 1010 x 512.5 yards are 41 x 21 squares, 1000 x 500 are 40 x 20
            ns.PathsGrid = keep.grid
            HBD.GetZoneSize = function(_, map)
                if map == 1450 then return 1010, 512.5 end
                if map == 1451 then return 1000, 500 end
                if map == 1452 then return 25601, 500 end
                if map == 1453 then return 0, 500 end
                if map == 1454 then return 25600, 25600 end
            end
            local w, h = ns.PathsGrid(1450)
            assert(w == 41 and h == 21, "test setup: the real grid")
            local WEST, SOUTH = 24, 48
            assert(send(wtext(1450, { { 39, 20, EAST } })) == "" and R.Read(1450, key(39, 20, 5)), "into the last partial square")
            assert(send(wtext(1450, { { 40, 20, WEST } })) == "" and R.Read(1450, key(40, 20, 3)), "out of the last partial square")
            assert(send(wtext(1450, { { 40, 20, EAST } })) == "invalid 1", "a step east out of the last square")
            assert(send(wtext(1450, { { 40, 20, SOUTH } })) == "invalid 1", "a step south out of the last square")
            assert(send(wtext(1450, { { 41, 0, WEST } })) == "invalid 1" and send(wtext(1450, { { 0, 21, EAST } })) == "invalid 1", "a start outside")
            assert(send(wtext(1451, { { 39, 19, WEST } })) == "" and send(wtext(1451, { { 38, 19, EAST } })) == "", "1000 x 500: the last whole square")
            assert(send(wtext(1451, { { 39, 19, EAST } })) == "invalid 1" and send(wtext(1451, { { 40, 0, WEST } })) == "invalid 1"
                and send(wtext(1451, { { 0, 19, SOUTH } })) == "invalid 1", "1000 x 500: no 41st square")
            assert(send(row(1452, 1, 1, 2)) == "invalid 1" and send(row(1453, 1, 1, 2)) == "invalid 1", "a zone wider than the keys, a zone without a width")
            assert(send(wtext(1454, { { 1023, 1023, WEST } })) == "", "the largest grid")
            ns.PathsGrid = function(zone) if zone >= 1434 and zone <= 1439 then return 512, 64 end end

            -- 3. every rule with a case of its own (F3 §3.4): each leaves nothing - no piece, no account
            local bad = {
                { "WAAWaAoFA", "9 bytes" },
                { "WBAWaAoFAg", "a version not known" },
                { "WAAWaAoFA!", "a letter that is none (a step)" },
                { "WAAWaAoF!g", "a letter that is none (a start)" },
                { "WAA!aAoFAg", "a letter that is none (the zone)" },
                { VECTOR .. ".", "a separator at the end" },
                { VECTOR .. "..AoFAg", "two separators" },
                { "WAAWa.AoFAg", "a separator at the beginning" },
                { "WAAWa" .. num(164160 + 1, 4) .. "g", "a start with its lower bits set" },
                { "WAAWa" .. num(164160 + 8, 4) .. "g", "a start with its fourth bit set" },
                { VECTOR .. ".AoFA", "a chain without a step" },
                { wtext(1434, { { 512, 0, WEST } }), "a start east of the grid" },
                { wtext(1434, { { 0, 64, EAST } }), "a start south of the grid" },
                { wtext(1434, { { 511, 0, EAST } }), "a step east out of the grid" },
                { wtext(1434, { { 0, 0, WEST } }), "a step west out of the grid" },
                { wtext(1434, { { 0, 0, 8 } }), "a step north out of the grid" },
                { wtext(1434, { { 5, 63, SOUTH } }), "a step south out of the grid" },
                { row(1434, 0, 1, 241), "241 steps" },
                { row(1434, 272, 2, 240), "a message whose last, 240th step leaves the grid" },
            }
            for _, c in ipairs(bad) do
                assert(send(c[1]) == "invalid 1", c[2] .. ": not dropped as invalid")
            end
            local chains = {}
            for i = 1, 42 do chains[i] = { i * 2, 30, EAST } end
            assert(#wtext(1434, chains) == 256 and send(wtext(1434, chains)) == "invalid 1", "256 bytes")
            -- (the letters of a P or W decide the kind: another first letter is no message of the ways - not counted)
            local zero = drops()
            event("XAAWaAoFAg", "Kind-Forever")
            settle()
            assert(dropped(zero) == "" and R.Waiting() == 0, "another first letter")
            -- and right at the limits: 10 bytes, 250 bytes (41 chains), 240 steps
            chains[42] = nil
            assert(#wtext(1434, chains) == 250 and send(wtext(1434, chains)) == "", "250 bytes")
            assert(#VECTOR == 10 and send(VECTOR) == "", "10 bytes")
            assert(send(row(1434, 0, 40, 240)) == "" and R.Read(1434, key(239, 40, 5)), "240 steps")
            assert(send(row(1434, 271, 41, 240)) == "" and R.Read(1434, key(510, 41, 5)), "240 steps to the grid's last square")

            -- 4. the look at a message is in bites and takes nothing in before it is through: one letter group a call -
            -- no piece, no account, nothing reserved until the last one; a call never looks at more than it was given
            advance(1.01)
            local text = row(1434, 0, 50, 100)
            local most, real = 0, W.DecodeStep
            W.DecodeStep = function(d, budget)
                local used = real(d, budget)
                assert(used <= budget, "a look at more than the bite")
                if used > most then most = used end
                return used
            end
            local okBites, errBites = pcall(function()
                local before = dump()
                event(text, "Bites-Forever")
                local calls = 0
                while R.Waiting() > 0 or (R.Job() and R.Job().phase == "decode") do
                    assert(dump() == before and not R.Account(id("Bites-Forever")), "something taken in before the look was through")
                    assert(R.Work(1) > 0, "no work")
                    calls = calls + 1
                    assert(calls < 1000, "the look never ends")
                end
                assert(calls >= 101 and most == 1, ("a look of %d calls, the most in one %d"):format(calls, most))
                assert(R.Job() and R.Job().phase == "take" and R.Account(id("Bites-Forever")).reserved == 100 and dump() == before,
                    "after the look: reserved, nothing stored yet")
                settle()
                assert(R.Read(1434, key(99, 50, 5)) and R.Account(id("Bites-Forever")).reserved == 0, "not taken in")
                -- (in the work frame's bites of 64)
                most = 0
                event(row(1434, 0, 51, 240), "Bites2-Forever")
                settle()
                assert(most == 64 and R.Read(1434, key(239, 51, 5)), "the bites of 64: " .. most)
            end)
            W.DecodeStep = real
            if not okBites then error(errBites, 0) end
        end)
        HBD.GetZoneSize = keepSize
        if not ok then error(err, 0) end
    elseif part == "store" then
        -- (F3 §6.2, §7; F4 §E, §H "Ablage") The store: the smallest 2 codes (the collector: 8); 8,000 pieces a zone and
        -- 60,000 in all (the collector: 50,000 and 200,000; (0.2.8-geteilt1) 30,000 in all before); a new piece at a limit
        -- pushes out a piece with one code - the zone's limit first, then the limit of all; never a piece with two codes.
        -- (0.2.8-geteilt1) Which one: by (class, day) - here no piece is yours (the world has no own ways; the class is
        -- the steps "Shared ways 0.2.8") -, at the same the zone with the most pieces of one code, then the smallest
        -- zone, in the zone the mixed key (was: by day, zone, key)
        run(function()
            local LIM = R.LIMITS
            assert(LIM.zone == 8000 and LIM.total == 60000 and LIM.zoneCollector == 50000 and LIM.totalCollector == 200000
                and LIM.ids == 2 and LIM.idsCollector == 8 and LIM.expire == 90, "the limits are not the concept's")
            -- the mixed key, worked out here on its own: the low 24 bits of key * m (the zone's multiplier) * 0x9E3779
            local function mixed(zone, k) return k * db.waysForeign[zone].m % 16777216 * 10368889 % 16777216 end
            local function send(text, who)
                local zero = drops()
                event(text, who)
                settle()
                assert(dropped(zero) == "", "test setup: dropped " .. dropped(zero))
            end
            local function one(zone, x, y) return wtext(zone, { { x, y, EAST } }) end
            local function ids(zone, x, y)
                local p = R.Read(zone, key(x, y, 5))
                return p and table.concat(p.ids, ",") or "none"
            end
            local A, B, C, D = "Sta-Forever", "Stb-Forever", "Stc-Forever", "Std-Forever"
            local a, b, c = id(A), id(B), id(C)
            local function pair(p, q) if p < q then return p .. "," .. q end return q .. "," .. p end
            advance(1.5)

            -- 1. the smallest two codes stay; a third, larger one changes nothing, a smaller one takes the larger's place
            local list = { A, B, C, D }
            table.sort(list, function(p, q) return id(p) > id(q) end) -- (the largest code first)
            for _, who in ipairs(list) do send(one(1434, 1, 1), who) end
            local sorted = { id(A), id(B), id(C), id(D) }
            table.sort(sorted)
            assert(ids(1434, 1, 1) == sorted[1] .. "," .. sorted[2], "the smallest two codes: " .. ids(1434, 1, 1))
            table.sort(list, function(p, q) return id(p) < id(q) end) -- (the smallest first: the others change nothing)
            fresh()
            local changed
            for i, who in ipairs(list) do
                send(one(1434, 1, 1), who)
                if i == 2 then changed = R.stats.changed + R.stats.new end
            end
            assert(ids(1434, 1, 1) == sorted[1] .. "," .. sorted[2] and R.stats.changed + R.stats.new == changed, "a larger third code changed the piece")

            -- 2. (F4 §H) the orders X1, X2, Y1 and X1, Y1, X2 with room for one piece: with pushing out the order
            -- decides - each has its own, fixed end; with room for both the end is the same
            LIM.zone = 1
            fresh()
            send(one(1434, 1, 1), A) send(one(1434, 1, 1), B) send(one(1434, 9, 9), C)
            assert(dump() == ("1434/%d:%s:true:100:%d"):format(key(1, 1, 5), pair(a, b), today) and R.stats.full == 1 and R.stats.evicted == 0,
                "X1, X2, Y1: " .. dump())
            fresh()
            send(one(1434, 1, 1), A) send(one(1434, 9, 9), C) send(one(1434, 1, 1), B)
            assert(dump() == ("1434/%d:%d:true:100:%d"):format(key(1, 1, 5), b, today) and R.stats.full == 0 and R.stats.evicted == 2,
                "X1, Y1, X2: " .. dump())
            LIM.zone = 8000
            local both
            for _, o in ipairs({ { 1, 2, 3 }, { 1, 3, 2 } }) do
                local m = { { one(1434, 1, 1), A }, { one(1434, 1, 1), B }, { one(1434, 9, 9), C } }
                fresh()
                for _, i in ipairs(o) do send(m[i][1], m[i][2]) end
                both = both or dump()
                assert(dump() == both and R.Count() == 2, "with room for both the order decided")
            end

            -- 3. a full zone without a piece to push out drops the new piece - and pushes out nothing elsewhere
            LIM.zone, LIM.total = 2, 100
            fresh()
            send(one(1434, 1, 1), A) send(one(1434, 1, 1), B) send(one(1434, 2, 1), A) send(one(1434, 2, 1), B)
            send(one(1435, 5, 5), C)
            local before = dump()
            send(one(1434, 3, 1), C)
            assert(dump() == before and R.stats.full == 1 and R.stats.evicted == 0, "a full zone of pieces with two codes: " .. dump())

            -- 4. the zone's limit first, then the limit of all: a new piece in a full zone pushes out that zone's oldest
            -- (not an older one elsewhere); a new piece in a zone with room, the store full, pushes out the oldest of all
            LIM.zone, LIM.total = 2, 3
            fresh()
            today = today - 5
            send(one(1435, 5, 5), C)           -- (the oldest of all, in another zone)
            today = today + 2
            send(one(1434, 1, 1), A)
            today = today + 1
            send(one(1434, 2, 1), A)
            today = today + 2
            send(one(1434, 3, 1), B)           -- (1434 is full: its oldest goes - 1,1)
            assert(ids(1434, 1, 1) == "none" and ids(1434, 2, 1) == tostring(a) and ids(1434, 3, 1) == tostring(b) and ids(1435, 5, 5) == tostring(c)
                and R.stats.evicted == 1, "the zone's limit first: " .. dump())
            send(one(1436, 7, 7), B)           -- (1436 has room, the store is full: the oldest of all goes - 1435's)
            assert(ids(1435, 5, 5) == "none" and ids(1436, 7, 7) == tostring(b) and R.Count() == 3 and R.stats.evicted == 2
                and db.waysForeign[1435] == nil, "then the limit of all: " .. dump())

            -- 5. (0.2.8-geteilt1) the same day everywhere: the zone with the most pieces of one code first - not the
            -- smallest -, at the same the smallest zone; in the zone the smallest mixed key
            LIM.zone, LIM.total = 100, 4
            fresh()
            send(one(1435, 3, 3), A) send(one(1434, 8, 2), A) send(one(1435, 1, 1), A) send(one(1435, 6, 6), A)
            -- (1434 has 1, 1435 has 3: 1435's piece of the smallest mixed key goes, then 1435 has 2)
            local function lowest(zone, list)
                local best
                for _, xy in ipairs(list) do
                    local k = key(xy[1], xy[2], 5)
                    if R.Read(zone, k) and (not best or mixed(zone, k) < mixed(zone, best)) then best = k end
                end
                return best
            end
            local three = { { 3, 3 }, { 1, 1 }, { 6, 6 } }
            local first = lowest(1435, three)
            send(one(1436, 1, 1), B)
            assert(not R.Read(1435, first) and R.Read(1434, key(8, 2, 5)) and R.Count() == 4,
                "the zone with the most pieces of one code was not the first: " .. dump())
            -- (1434: 1, 1435: 2, 1436: 1 - 1435 again, its smaller mixed key of the two left)
            local second = lowest(1435, three)
            send(one(1437, 1, 1), B)
            assert(not R.Read(1435, second) and R.Read(1434, key(8, 2, 5)) and R.Read(1436, key(1, 1, 5)), "1435's second piece: " .. dump())
            -- (now one each in 1434, 1435, 1436, 1437: the smallest zone)
            send(one(1438, 1, 1), B)
            assert(not R.Read(1434, key(8, 2, 5)) and db.waysForeign[1434] == nil and R.Count() == 4, "at the same count the smallest zone: " .. dump())
            -- (the pieces that came are of today and have one code: the zones with the most of them give first)
            send(one(1438, 2, 1), C)
            assert(R.Count() == 4 and #R.Read(1438, key(2, 1, 5)).ids == 1, "the next piece: " .. dump())
            -- a piece reported again on a later day is pushed out by its new day: X and Y of day 1 (the zone full); Z comes
            -- and pushes out one of X and Y (the smaller mixed key); on day 2 the one left is reported again; V comes and
            -- pushes Z out (day 1); U comes: the one left and V are both of day 2 - the smaller mixed key goes
            LIM.zone, LIM.total = 2, 100
            fresh()
            send(one(1434, 1, 1), A) send(one(1434, 2, 1), A)
            local x, y = key(1, 1, 5), key(2, 1, 5)
            local out = mixed(1434, x) < mixed(1434, y) and x or y
            local left = out == x and y or x
            local lx = left == x and 1 or 2
            send(one(1434, 9, 1), A)
            assert(not R.Read(1434, out) and R.Read(1434, left) and R.Read(1434, key(9, 1, 5)), "test setup: the smaller mixed key pushed out")
            today = today + 1
            send(one(1434, lx, 1), A)
            send(one(1434, 5, 1), A)
            assert(not R.Read(1434, key(9, 1, 5)) and R.Read(1434, left) and R.Read(1434, key(5, 1, 5)), "the piece of the day before was not pushed out first")
            local v = key(5, 1, 5)
            local goes = mixed(1434, left) < mixed(1434, v) and left or v
            send(one(1434, 7, 1), A)
            assert(not R.Read(1434, goes) and R.Read(1434, goes == v and left or v) and R.Read(1434, key(7, 1, 5)),
                "a piece reported again was not pushed out by its new day: " .. dump())
            today = today - 1
            LIM.zone, LIM.total = 100, 4
            -- a piece with two codes is never pushed out: a store of them takes no new piece
            fresh()
            for x = 1, 4 do send(one(1434, x, 1), A) send(one(1434, x, 1), B) end
            before = dump()
            send(one(1435, 1, 1), C)
            assert(dump() == before and R.stats.full == 1, "a piece with two codes was pushed out")

            -- 6. the collector: its own limits, 8 codes
            LIM.zone, LIM.total, LIM.zoneCollector, LIM.totalCollector = 1, 2, 3, 4
            fresh()
            db.waysCollector = true
            for x = 1, 3 do send(one(1434, x, 1), A) end
            send(one(1435, 1, 1), A)
            assert(R.Count() == 4 and R.stats.evicted == 0, "the collector's limits: " .. dump())
            local low = 1
            for x = 2, 3 do if mixed(1434, key(x, 1, 5)) < mixed(1434, key(low, 1, 5)) then low = x end end
            send(one(1434, 4, 1), A)
            assert(R.Count() == 4 and R.stats.evicted == 1 and ids(1434, low, 1) == "none", "the collector's zone limit")
            fresh()
            LIM.zoneCollector, LIM.totalCollector = 50000, 200000
            local nine = {}
            advance(1.01)
            for s = 1, 9 do
                nine[s] = id(("Nine%d-Forever"):format(s))
                send(one(1434, 1, 1), ("Nine%d-Forever"):format(s))
            end
            table.sort(nine)
            nine[9] = nil
            assert(ids(1434, 1, 1) == table.concat(nine, ","), "the collector's eight codes: " .. ids(1434, 1, 1))
            db.waysCollector = nil
            LIM.zone, LIM.total = 8000, 30000

            -- 7. against a model worked out here on its own (a plain search for the piece to push out): 6,000 random
            -- reports over 4 zones with small limits, the days going on - the store is the model's after each.
            -- (0.2.8-geteilt1) With pieces of your own: in 1434 the same keys (x 0-2), in 1435 your way back over the
            -- edge (x 0-2: the piece east of it going west, ridden without a fall; x 3: a sure fall - no way back, not
            -- yours). The model: by (class, day) - yours 0, the others 1 -, at the same the zone with the most pieces of
            -- one code, then the smallest zone; in the zone the smallest mixed key
            local function ownValue(count, falls) return (((falls * 1024) + 100) * 256 + count) * 16384 + today end
            local ownE = { [1434] = {}, [1435] = {} }
            for x = 0, 2 do
                for y = 1, 2 do
                    ownE[1434][key(x, y, 5)] = ownValue(1, 0)
                    ownE[1435][key(x + 1, y, 3)] = ownValue(1, 0)
                end
            end
            for y = 1, 2 do ownE[1435][key(4, y, 3)] = ownValue(2, 2) end
            db.paths = { off = true, hinted = true, zones = { [1434] = { n = 6, e = ownE[1434] }, [1435] = { n = 8, e = ownE[1435] } }, total = 14 }
            local function yours(zone, k)
                local x = (k - 5) / 9 % 1024
                return (zone == 1434 or zone == 1435) and x <= 2
            end
            for _, collector in ipairs({ false, true }) do
                fresh()
                LIM.zone, LIM.total, LIM.zoneCollector, LIM.totalCollector = 5, 12, 6, 14
                local zoneLimit, totalLimit, idLimit = collector and 6 or 5, collector and 14 or 12, collector and 8 or 2
                local model, total = {}, 0
                local function put(zone, k, code, cost, normal, day)
                    local z = model[zone]
                    local p = z and z[k]
                    if not p then
                        local n = 0
                        for _ in pairs(z or {}) do n = n + 1 end
                        local bz, bk, brank
                        local function rank(zz, kk, q) return ((yours(zz, kk) and 0 or 1) * 16384 + q.day) * 16777216 + mixed(zz, kk) end
                        if n >= zoneLimit then
                            for kk, q in pairs(z) do
                                if #q.ids == 1 and (not bk or rank(zone, kk, q) < brank) then bz, bk, brank = zone, kk, rank(zone, kk, q) end
                            end
                            if not bk then return end
                        elseif total >= totalLimit then
                            -- (each zone's first piece; its class and day decide, then the zone's pieces of one code)
                            local ones, firsts = {}, {}
                            for zz, t in pairs(model) do
                                ones[zz] = 0
                                for kk, q in pairs(t) do
                                    if #q.ids == 1 then
                                        ones[zz] = ones[zz] + 1
                                        local r = rank(zz, kk, q)
                                        if not firsts[zz] or r < firsts[zz][2] then firsts[zz] = { kk, r } end
                                    end
                                end
                            end
                            for zz, f in pairs(firsts) do
                                local cd = floor(f[2] / 16777216)
                                local bcd = brank and floor(brank / 16777216)
                                if not bk or cd < bcd or (cd == bcd and (ones[zz] > ones[bz] or (ones[zz] == ones[bz] and zz < bz))) then
                                    bz, bk, brank = zz, f[1], f[2]
                                end
                            end
                            if not bk then return end
                        end
                        if bk then
                            model[bz][bk] = nil
                            total = total - 1
                            if next(model[bz]) == nil then model[bz] = nil end
                        end
                        z = model[zone] or {}
                        model[zone] = z
                        z[k] = { ids = { code }, normal = normal, cost = cost, day = day }
                        total = total + 1
                        return
                    end
                    local found = false
                    for _, v in ipairs(p.ids) do if v == code then found = true end end
                    if not found then
                        p.ids[#p.ids + 1] = code
                        table.sort(p.ids)
                        p.ids[idLimit + 1] = nil
                    end
                    p.normal = p.normal or normal
                    if cost > p.cost then p.cost = cost end
                    if day > p.day then p.day = day end
                end
                local function modelDump()
                    local out = {}
                    local zones = {}
                    for z in pairs(model) do zones[#zones + 1] = z end
                    table.sort(zones)
                    for _, z in ipairs(zones) do
                        local keys = {}
                        for k in pairs(model[z]) do keys[#keys + 1] = k end
                        table.sort(keys)
                        for _, k in ipairs(keys) do
                            local p = model[z][k]
                            out[#out + 1] = ("%d/%d:%s:%s:%d:%d"):format(z, k, table.concat(p.ids, ","), tostring(p.normal), p.cost, p.day)
                        end
                    end
                    return table.concat(out, " ")
                end
                local COST = { 100, 150, 200, 300 }
                local day = today - 40
                for op = 1, 6000 do
                    if rnd(40) == 0 then day = day + 1 end
                    local zone, k = 1434 + rnd(4), key(rnd(12), 1 + rnd(2), 5)
                    local code, cost, normal = 1000 + rnd(collector and 12 or 6) * 7, COST[rnd(4) + 1], rnd(2) == 0
                    put(zone, k, code, cost, normal, day)
                    R.Put(zone, k, code, cost, normal, day, collector)
                    if op % 7 == 0 or op > 5900 then
                        local got, want = dump(), modelDump()
                        assert(got == want, ("the model, %s, report %d: %s (wanted %s)"):format(collector and "collector" or "plain", op, got:sub(1, 400), want:sub(1, 400)))
                    end
                end
                assert(R.stats.evicted > 100, "test setup: the model pushed little out (" .. R.stats.evicted .. ")")
            end
            LIM.zone, LIM.total, LIM.zoneCollector, LIM.totalCollector = 8000, 60000, 50000, 200000
            db.paths = { off = true, hinted = true, zones = {}, total = 0 }

            -- 8. the real limits. 8,000 pieces in a zone (put in directly; 100 of them with two codes), then a message
            -- with 3 new pieces: the three first with one code go (by day, then the mixed key), the zone stays at 8,000 -
            -- the order of the pieces to push out is made in bites
            fresh()
            local days, twoCodes = {}, {}
            for i = 0, 7999 do
                local x, y = i % 200, floor(i / 200)
                local d = today - (i * 7) % 50
                R.Put(1434, key(x, y, 5), 777, 100, true, d, false)
                if i % 80 == 0 then
                    R.Put(1434, key(x, y, 5), 778, 100, true, d, false)
                    twoCodes[key(x, y, 5)] = true
                else
                    days[#days + 1] = { d, key(x, y, 5) }
                end
            end
            assert(R.Count() == 8000 and db.waysForeign[1434].n == 8000, "test setup: 8,000 pieces")
            for _, p in ipairs(days) do p[3] = mixed(1434, p[2]) end
            table.sort(days, function(p, q) if p[1] ~= q[1] then return p[1] < q[1] end return p[3] < q[3] end)
            advance(1.01)
            event(row(1434, 300, 60, 3), A)
            local calls, most = 0, 0
            while true do
                local used = R.Work(64)
                if used == 0 then break end
                calls = calls + 1
                if used > most then most = used end
                assert(calls < 100000, "the take-over never ends")
            end
            assert(calls >= 8000 / 64 and most <= 200, ("the order made in %d calls, the most work in one %d"):format(calls, most))
            assert(R.stats.taken == 1 and R.stats.new == 3 and R.stats.evicted == 3 and db.waysForeign[1434].n == 8000, "8,000 and 3 new: " .. R.stats.evicted)
            for i = 1, 3 do assert(not R.Read(1434, days[i][2]), "the first piece " .. i .. " was not pushed out") end
            assert(R.Read(1434, days[4][2]) and R.Read(1434, key(302, 60, 5)), "the fourth went, or a new piece is missing")
            for k in pairs(twoCodes) do assert(R.Read(1434, k), "a piece with two codes went") end
            -- 60,000 in all (eight zones of 7,500), then a new piece in a ninth zone (1434): of the oldest day, the zones all with
            -- 7,500 of one code - the smallest zone, in it the smallest mixed key
            fresh()
            for z = 0, 7 do
                for i = 0, 7499 do
                    local d = today - 1 - (i * 11 + z) % 30
                    R.Put(1411 + z, key(i % 200, floor(i / 200), 5), 777, 100, true, d, false)
                end
            end
            local oldest
            for i = 0, 7499 do
                if (i * 11) % 30 == 29 then
                    local k = key(i % 200, floor(i / 200), 5)
                    if not oldest or mixed(1411, k) < mixed(1411, oldest) then oldest = k end
                end
            end
            assert(R.Count() == 60000 and R.Total() == 60000, "test setup: 60,000 pieces")
            advance(1.01)
            event(one(1434, 1, 1), A)
            settle()
            assert(R.stats.new == 1 and R.stats.evicted == 1 and R.Total() == 60000 and R.Count() == 60000 and R.Read(1434, key(1, 1, 5))
                and not R.Read(1411, oldest), "60,000 and a new piece")
            -- the next one: 1411 has one less now - the oldest day's first piece of 1412
            local nextOne
            for i = 0, 7499 do
                if (i * 11 + 1) % 30 == 29 then
                    local k = key(i % 200, floor(i / 200), 5)
                    if not nextOne or mixed(1412, k) < mixed(1412, nextOne) then nextOne = k end
                end
            end
            event(one(1434, 2, 1), A)
            settle()
            assert(R.stats.evicted == 2 and not R.Read(1412, nextOne) and R.Total() == 60000, "the zone with the most pieces of one code next")
        end)
    elseif part == "transitions" then
        -- (F4 §F with F4.1 Nr. 3, F4 §H "Übergänge") Every row of the table, also while a message is being taken in:
        -- what came before a change never writes afterwards - the message half taken in is taken back (its pieces,
        -- the pieces it pushed out, its codes), its steps are given back, what waits is dropped.
        local other
        local ok, err = pcall(run, function()
            local BASE = "Base-Forever"
            local n = 0
            local before, multipliers
            -- a store to begin with, a message of 30 pieces half taken in (one of them changes a piece that was there,
            -- with the limit of all reached: the others push pieces out), and one more message waiting
            local function half()
                n = n + 1
                fresh()
                R.LIMITS.total, R.LIMITS.totalCollector = 12, 12
                for x = 0, 9 do R.Put(1435, key(x, 1, 5), 500 + x, 100, false, today - 10 + x, false) end
                R.Put(1434, key(4, 10, 5), 600, 150, false, today - 3, false)
                R.Put(1434, key(4, 10, 5), 601, 150, false, today - 3, false)
                settle()
                before = dump()
                multipliers = { [1434] = db.waysForeign[1434].m, [1435] = db.waysForeign[1435].m }
                assert(R.Count() == 11, "test setup: the store to begin with")
                local who = ("Half%d-Forever"):format(n)
                event(row(1434, 0, 10, 30), who)
                event(row(1434, 0, 12, 5), ("Wait%d-Forever"):format(n))
                local guard = 0
                while not (R.Job() and R.Job().phase == "take" and R.Job().i > 12) do
                    assert(R.Work(1) > 0, "test setup: no work")
                    guard = guard + 1
                    assert(guard < 5000, "test setup: never half taken in")
                end
                local a = R.Account(id(who))
                assert(R.Job().i < 30 and R.Waiting() == 1 and a.reserved == 30 and dump() ~= before and R.Read(1434, key(3, 10, 5))
                    and R.Job().evicted >= 8 and #R.Read(1434, key(4, 10, 5)).ids == 2 and R.Read(1434, key(4, 10, 5)).normal,
                    "test setup: half taken in")
                -- (the ten pieces of the other zone are pushed out by now: that zone is gone)
                assert(R.Job().evicted >= 10 and db.waysForeign[1435] == nil, "test setup: the other zone still there")
                return a, who
            end
            -- after the change: nothing of the message stays, however long the work goes on
            local function gone(a, what, wantDropped, zero)
                for _ = 1, 3 do
                    settle()
                    for _ = 1, 200 do R.Work(64) end
                end
                assert(not R.Job() and R.Waiting() == 0, what .. ": something still waits or is being taken in")
                assert(a.reserved == 0 and #a.t == 0 and a.used == 0, what .. ": the steps were not given back")
                assert(dump() == before, what .. ": the store is not as before - " .. dump():sub(1, 300))
                -- (a zone that was emptied by the message and is made again has its multiplier of before; after
                -- /gcr ways clear there is no store)
                if before ~= "" then
                    for zone, m in pairs(multipliers) do
                        assert(db.waysForeign[zone].m == m, ("%s: zone %d has another multiplier than before"):format(what, zone))
                    end
                end
                assert(dropped(zero) == wantDropped, what .. ": dropped " .. dropped(zero) .. " (wanted " .. wantDropped .. ")")
            end
            local function taken(what, who, y)
                local zero = drops()
                event(row(1434, 0, y, 2), who)
                settle()
                return dropped(zero), R.Read(1434, key(1, y, 5)) ~= nil
            end
            local function expectTaken(what, who, y)
                advance(1.01)
                local said, stored = taken(what, who, y)
                assert(said == "" and stored, ("%s: a new W was not taken in (dropped %s)"):format(what, said))
            end

            -- "Use off, the collector off": the W dropped, the buffer emptied, the take-over aborted wholly; the store
            -- rests (an old piece stays). "Use on" again: taken in - the old piece gone first
            local a = half()
            local zero = drops()
            W.Set("use", false)
            gone(a, "Use off, the collector off", "aborted 2", zero)
            R.Put(1436, key(1, 1, 5), 700, 100, true, today - 200, false)
            before = dump()
            -- (with Share off as well all three are off: the W ends as the very first thing, not even counted, F4.4 §2;
            -- with Share on it is counted as not wanted - no frame of the game runs here: Share's sender does not work)
            local said, stored = taken("Use off", "New1-Forever", 20)
            assert(said == "" and not stored and dump() == before, "all three off: a W was " .. said)
            db.waysShareOff = nil
            W.Refresh()
            said, stored = taken("Use off", "New1-Forever", 20)
            assert(said == "unwanted 1" and not stored and dump() == before, "Use off, the collector off: a W was " .. said)
            db.waysShareOff = true
            W.Refresh()
            settle()
            assert(R.Read(1436, key(1, 1, 5)), "Use off, the collector off: the store did not rest")
            W.Set("use", true)
            assert(not R.Usable(), "Use on: usable before the look through the store")
            expectTaken("Use on", "New1-Forever", 20)
            assert(not R.Read(1436, key(1, 1, 5)) and R.Usable(), "Use on: the old piece is still there, or the store not usable")

            -- a change while a message is still being checked (not yet reserved): dropped - no account, nothing stored
            fresh()
            event(row(1434, 0, 14, 60), "Checking-Forever")
            local guard = 0
            while not (R.Job() and R.Job().phase == "decode" and R.Job().d.count > 20) do
                assert(R.Work(1) > 0, "test setup: no work")
                guard = guard + 1
                assert(guard < 500, "test setup: never being checked")
            end
            zero = drops()
            W.Set("use", false)
            settle()
            W.Set("use", true)
            settle()
            assert(dropped(zero) == "aborted 1" and not R.Job() and R.Accounts() == 0 and db.waysForeign == nil,
                "a change while a message is being checked: " .. dropped(zero))

            -- the same with the switch changed in the saved data alone (no call tells the receiver): the next bite sees it
            a = half()
            zero = drops()
            db.waysUseOff = true
            assert(R.Work(1) > 0, "no work")
            assert(not R.Job() and dump() == before, "the state was not looked at before the bite")
            gone(a, "Use off in the data", "aborted 2", zero)
            db.waysUseOff = nil

            -- "Use off, the collector on": taken in; the store is looked through; not usable for the ways
            a = half()
            zero = drops()
            db.waysCollector = true
            W.Set("use", false)
            gone(a, "Use off, the collector on", "aborted 2", zero)
            R.Put(1436, key(1, 1, 5), 700, 100, true, today - 200, true)
            expectTaken("Use off, the collector on", "New2-Forever", 21)
            assert(not R.Read(1436, key(1, 1, 5)) and not R.Usable(), "Use off, the collector on: the old piece stayed, or usable")
            W.Set("collector", false)
            W.Set("use", true)

            -- "Sync off": as Use and the collector off. "Sync on again" (Use on): taken in, the old piece gone first
            a = half()
            zero = drops()
            sync.enabled = false
            W.Refresh()
            gone(a, "Sync off", "aborted 2", zero)
            R.Put(1436, key(1, 1, 5), 700, 100, true, today - 200, false)
            before = dump()
            said, stored = taken("Sync off", "New3-Forever", 22)
            settle()
            assert(said == "" and not stored and dump() == before and not R.Usable() and R.Work(64) == 0, "Sync off: " .. said)
            sync.enabled = true
            W.Refresh()
            assert(not R.Usable(), "Sync on again: usable before the look through the store")
            expectTaken("Sync on again", "New3-Forever", 22)
            assert(not R.Read(1436, key(1, 1, 5)) and R.Usable(), "Sync on again: the old piece is still there")

            -- "the public channel off": the W dropped, the buffer emptied
            a = half()
            zero = drops()
            sync.public = false
            W.Refresh()
            gone(a, "public sharing off", "aborted 2", zero)
            said, stored = taken("public sharing off", "New4-Forever", 23)
            assert(said == "" and not stored and dump() == before, "public sharing off: a W was taken")
            sync.public = true
            W.Refresh()
            expectTaken("public sharing on again", "New4-Forever", 23)

            -- "the channel gone": (the careful way) what waits is dropped; a W cannot come from it
            a = half()
            zero = drops()
            GetChannelName = function() return 0 end
            gone(a, "the channel gone", "aborted 2", zero)
            said, stored = taken("the channel gone", "New5-Forever", 24)
            assert(said == "unknown 1" and not stored, "the channel gone: a W was " .. said)
            GetChannelName = function(name) if name == "GathercraftSync" then return 7, name end return 0 end
            expectTaken("the channel back", "New5-Forever", 24)

            -- "Share on", "Share off": (the careful way) what waits is dropped; the receiving goes on
            for _, on in ipairs({ true, false }) do
                a = half()
                zero = drops()
                -- (the first notice of Share is not this test's: seen long ago)
                local who = ns.PlayerKey()
                local notices = db.waysShareNotices
                db.waysShareNotices = { [who] = time() - 100000 }
                W.Set("share", on)
                gone(a, on and "Share on" or "Share off", "aborted 2", zero)
                -- (no frame of the game runs here: with Share on its sender would work)
                said, stored = taken(on and "Share on" or "Share off", "New6" .. tostring(on) .. "-Forever", 25)
                assert(said == "" and stored, (on and "Share on" or "Share off") .. ": a new W was not taken in - " .. said)
                db.waysShareNotices = notices
            end
            db.waysShareOff = true
            W.Refresh()

            -- "the collector on": taken in, up to 8 codes. "the collector off": new reports keep the smallest 2; the lists
            -- there are cut when the store is looked through - normal and the cost stay
            a = half()
            zero = drops()
            W.Set("collector", true)
            gone(a, "the collector on", "aborted 2", zero)
            fresh()
            R.LIMITS.total, R.LIMITS.totalCollector = keep.limits.total, keep.limits.totalCollector
            advance(1.01)
            local nine = {}
            for s = 1, 9 do
                local who = ("Trans%d-Forever"):format(s)
                nine[s] = id(who)
                event(wtext(1434, { { 6, 30, s == 4 and 38 or 33 } }), who) -- (falls; the fourth one normal, with the highest cost)
            end
            settle()
            table.sort(nine)
            local p = R.Read(1434, key(6, 30, 5))
            assert(#p.ids == 8 and table.concat(p.ids, ",") == table.concat(nine, ",", 1, 8) and p.normal and p.cost == 300, "the collector on: 8 codes")
            -- (the collector off while a message is half taken in: the message is taken back, the list of eight is cut)
            event(row(1434, 0, 31, 30), "Late-Forever")
            local guard = 0
            while not (R.Job() and R.Job().phase == "take" and R.Job().i > 12) do
                assert(R.Work(1) > 0, "test setup: no work")
                guard = guard + 1
                assert(guard < 5000, "test setup: never half taken in")
            end
            assert(R.Read(1434, key(3, 31, 5)), "test setup: half taken in")
            zero = drops()
            W.Set("collector", false)
            settle()
            assert(not R.Job() and R.Account(id("Late-Forever")).reserved == 0 and not R.Read(1434, key(3, 31, 5)) and R.Count() == 1
                and dropped(zero) == "aborted 1", "the collector off: the message half taken in was not taken back - " .. dropped(zero))
            p = R.Read(1434, key(6, 30, 5))
            assert(#p.ids == 2 and p.ids[1] == nine[1] and p.ids[2] == nine[2] and p.normal and p.cost == 300 and p.day == today,
                "the collector off: the list was not cut to the smallest two, or normal and the cost did not stay")
            advance(1.01)
            for s = 1, 3 do event(wtext(1434, { { 7, 30, 33 } }), ("Trans%d-Forever"):format(s)) end
            settle()
            local three = { id("Trans1-Forever"), id("Trans2-Forever"), id("Trans3-Forever") }
            table.sort(three)
            p = R.Read(1434, key(7, 30, 5))
            assert(#p.ids == 2 and p.ids[1] == three[1] and p.ids[2] == three[2], "the collector off: a new piece with more than two codes")
            R.LIMITS.total, R.LIMITS.totalCollector = 12, 12
            -- (a list from the collector's time, met by a report before the look through the store: cut at that write)
            fresh()
            for s = 1, 5 do R.Put(1434, key(8, 30, 5), 100 + s, 100, false, today, true) end
            assert(#R.Read(1434, key(8, 30, 5)).ids == 5, "test setup: five codes")
            R.Put(1434, key(8, 30, 5), 999, 100, false, today, false)
            p = R.Read(1434, key(8, 30, 5))
            assert(#p.ids == 2 and p.ids[1] == 101 and p.ids[2] == 102, "a list of five met by a report with the collector off")

            -- "/gcr ways clear": the buffer emptied, the take-over aborted, the store deleted - it says how many pieces
            -- went (those that were there: not the half of a message)
            a = half()
            zero = drops()
            printed = {}
            slash("ways clear")
            assert(printed[1] == L["Shared ways deleted: %d."]:format(11), "/gcr ways clear said: " .. tostring(printed[1]))
            before = ""
            gone(a, "/gcr ways clear", "aborted 2", zero)
            assert(db.waysForeign == nil, "/gcr ways clear: the store's table stays")
            expectTaken("after /gcr ways clear", "New7-Forever", 26)

            -- another profile: nothing of the old profile's message is written into the new one; the old one's store is
            -- as it was before the message
            a = half()
            zero = drops()
            local old, oldStore = ns.db, db.waysForeign
            other = { sync = db.sync, paths = { zones = {} }, waysShareOff = true }
            ns.db = other
            for _ = 1, 200 do R.Work(1) end
            assert(other.waysForeign == nil, "another profile: something was written into it")
            ns.db = old
            other = nil
            assert(db.waysForeign == oldStore, "test setup: the old profile's store")
            gone(a, "another profile", "aborted 2", zero)

            -- a login (/reload): the buffer and the accounts empty, nothing of the message half taken in
            a = half()
            fire("PLAYER_LOGIN")
            W.State()
            settle()
            assert(dump() == before and R.Waiting() == 0 and not R.Job() and R.Accounts() == 0 and a.reserved == 0, "a login: " .. dump():sub(1, 200))
            -- a logout with a message half taken in: nothing of it is in the saved data
            a = half()
            -- (the receiver's own handler of PLAYER_LOGOUT - a frame that listens to nothing else: the other parts'
            -- logout is not this test's)
            local leaving
            for f in pairs(env.eventFrames["PLAYER_LOGOUT"] or {}) do
                local others = 0
                for event, set in pairs(env.eventFrames) do
                    if event ~= "PLAYER_LOGOUT" and set[f] then others = others + 1 end
                end
                if others == 0 then
                    assert(not leaving, "test setup: two frames that only listen to the logout")
                    leaving = f
                end
            end
            assert(leaving, "the receiver does not listen to the logout")
            leaving.__scripts.OnEvent(leaving, "PLAYER_LOGOUT")
            assert(dump() == before and not R.Job() and a.reserved == 0, "a logout: " .. dump():sub(1, 200))
        end)
        if other then ns.db = db end
        if not ok then error(err, 0) end
    elseif part == "expiry" then
        -- (F3 §7, F4 §F, order nr. 8) Pieces not reported for 90 days go, in bites - only with Sync on and Use or the
        -- collector on; with Use on before the foreign pieces may be used (R.Usable); what is no piece goes as well
        run(function()
            local function old(zone, x, y, age, code) R.Put(zone, key(x, y, 5), code or 900, 100, true, today - age, false) end
            assert(R.LIMITS.expire == 90, "the limit is not the concept's")
            -- 1. 90 days stay, 91 go; what is no piece goes; the zones' counts are set right; an empty zone goes
            for x = 0, 9 do
                old(1434, x, 1, 91)
                old(1434, x, 2, 90)
                old(1434, x, 3, 0)
                old(1435, x, 1, 300)
            end
            local z = db.waysForeign[1434]
            local good = inPart(z.e, z, key(1, 3, 5))
            assert(type(good) == "number", "test setup: a piece of the zone")
            put(z.e, z, key(1, 9, 5), "x")
            put(z.e, z, key(2, 9, 5), -1)
            put(z.e, z, key(3, 9, 5), 1.5)
            put(z.e, z, key(4, 9, 4), good)            -- (a key of no direction)
            z.e[partOf(z, key(1, 3, 5))].k = good      -- (a key that is no number)
            put(z.i, z, key(2, 3, 5), 12)              -- (a second code with a piece that says it has one)
            -- (the parts) a piece in another part than its key says; what is no part: a text for a number, a number
            -- that is none of 0-255, a part that is no table - in e and in i; codes of a part without pieces
            local wrong = (partOf(z, key(5, 9, 5)) + 1) % 256
            z.e[wrong] = z.e[wrong] or {}
            z.e[wrong][key(5, 9, 5)] = good
            local free
            for b = 0, 255 do
                if z.e[b] == nil and z.i[b] == nil and b ~= wrong then free = b break end
            end
            assert(free, "test setup: a part not in use")
            z.e.part, z.e[256], z.e[0.5], z.e[free] = { [key(6, 9, 5)] = good }, { [key(7, 9, 5)] = good }, { [key(8, 9, 5)] = good }, 7
            z.i.part, z.i[300], z.i[free] = { [key(1, 3, 5)] = 12 }, "x", { [key(9, 9, 5)] = 12 }
            z.n = 999
            db.waysForeign[1438] = "junk"
            db.waysForeign.junk = { n = 1, m = 1, e = {}, i = {} }
            -- (a zone without a multiplier, or with one that is none, is no zone)
            db.waysForeign[1436] = { n = 1, e = { [0] = { [key(1, 1, 5)] = good } }, i = {} }
            db.waysForeign[1437] = { n = 1, m = 4, e = { [0] = { [key(1, 1, 5)] = good } }, i = {} }
            db.waysForeign[1439] = { n = 1, m = 16777217, e = { [0] = { [key(1, 1, 5)] = good } }, i = {} }
            settle()
            assert(R.stats.expired == 20, "expired: " .. R.stats.expired)
            assert(db.waysForeign[1435] == nil and db.waysForeign[1438] == nil and db.waysForeign.junk == nil and count(db.waysForeign) == 1,
                "an empty zone or what is no zone stayed")
            assert(z.n == 20 and inParts(z.e) == 20 and inParts(z.i) == 0, ("the zone after the look: %d, %d pieces, %d code lists"):format(z.n, inParts(z.e), inParts(z.i)))
            dump()
            for x = 0, 9 do
                assert(not R.Read(1434, key(x, 1, 5)) and R.Read(1434, key(x, 2, 5)) and R.Read(1434, key(x, 3, 5)), "90 days stay, 91 go")
            end
            assert(R.Total() == 20 and R.Usable(), "the count of all, or not usable after the look")
            -- everything expired: no table of the store stays
            today = today + 91
            settle()
            assert(db.waysForeign == nil, "the empty store's table stays")

            -- 2. in bites: 2,000 pieces, 1,000 of them old - no call looks at more than its 64
            fresh()
            for i = 0, 1999 do old(1434, i % 200, floor(i / 200), i % 2 == 0 and 91 or 5) end
            local calls, most = 0, 0
            while true do
                local used = R.Work(64)
                if used == 0 then break end
                calls = calls + 1
                if used > most then most = used end
            end
            assert(calls >= 2000 / 64 and most <= 65 and R.stats.expired == 1000 and R.Count() == 1000,
                ("%d calls, the most in one %d, %d expired"):format(calls, most, R.stats.expired))

            -- 3. only with Sync on and Use or the collector on: else the store rests
            local function rests(what)
                old(1436, 1, 1, 200)
                settle()
                for _ = 1, 50 do R.Work(64) end
                assert(R.Read(1436, key(1, 1, 5)) and not R.Usable(), what .. ": the store did not rest")
            end
            W.Set("use", false)
            rests("Use and the collector off")
            W.Set("collector", true)
            settle()
            assert(not R.Read(1436, key(1, 1, 5)) and not R.Usable(), "the collector on alone: the old piece stayed (or usable without Use)")
            W.Set("collector", false)
            W.Set("use", true)
            sync.enabled = false
            rests("Sync off")
            sync.enabled = true

            -- 4. before the pieces may be used: not usable from the switch on until the look is through - and the old
            -- piece is gone by then; the same after a login and at a new day; no message is taken in while the look runs
            W.Set("use", false)
            settle()
            old(1436, 1, 1, 200)
            for i = 0, 999 do old(1437, i % 100, floor(i / 100), 3) end
            W.Set("use", true)
            assert(not R.Usable(), "Use on: usable at once")
            event(row(1434, 0, 40, 3), "During-Forever")
            local steps = 0
            while not R.Usable() do
                assert(not R.Job() and R.Waiting() == 1 and not R.Read(1434, key(0, 40, 5)), "a message taken in while the store is looked through")
                assert(R.Work(64) > 0, "no work")
                steps = steps + 1
                assert(steps < 1000, "never usable")
            end
            assert(steps >= 1000 / 64 and not R.Read(1436, key(1, 1, 5)), "usable with the old piece still there")
            settle()
            assert(R.Read(1434, key(0, 40, 5)) and R.Usable(), "the message that waited was not taken in")
            today = today + 1
            assert(not R.Usable(), "a new day: usable before the look")
            settle()
            assert(R.Usable(), "a new day: not usable after the look")
            fire("PLAYER_LOGIN")
            assert(not R.Usable(), "a login: usable before the look")
            settle()
            assert(R.Usable(), "a login: not usable after the look")
            W.Set("use", false)
            settle()
            assert(not R.Usable(), "Use off: usable")
            W.Set("use", true)
        end)
    elseif part == "off" then
        -- (F3 §2a, F4.4 §2, F4 §H) "Off = today": Sync on, Share, Use and the collector off, and W coming in - nothing
        -- counted, kept, stored or sent, no new marker in the saved data. And with Share on alone (Use and the
        -- collector off): the W only counted as not wanted, nothing stored.
        run(function()
            local seen = {}
            local function ser(v, depth)
                local t = type(v)
                if t ~= "table" then return t == "string" and ("%q"):format(v) or tostring(v) end
                if seen[v] or depth > 12 then return "{...}" end
                seen[v] = true
                local keys = {}
                for k in pairs(v) do keys[#keys + 1] = k end
                table.sort(keys, function(a, b)
                    if type(a) ~= type(b) then return type(a) < type(b) end
                    if type(a) == "number" or type(a) == "string" then return a < b end
                    return tostring(a) < tostring(b)
                end)
                local out = {}
                for i, k in ipairs(keys) do out[i] = "[" .. ser(k, depth + 1) .. "]=" .. ser(v[k], depth + 1) end
                seen[v] = nil
                return "{" .. table.concat(out, ",") .. "}"
            end
            local function saved() return ser(db, 0) end
            local out = 0
            C_ChatInfo.SendAddonMessage = function() out = out + 1 return 0 end
            local function traffic()
                for i = 1, 30 do
                    event(row(1434, i, 5, 4), ("Off%d-Forever"):format(i))
                    event("P", ("Off%d-Forever"):format(i))
                    raw(row(1434, i, 6, 4), ("Off%d-Forever"):format(i), "CHANNEL", 5, "Trade")
                    raw(row(1434, i, 7, 4), ("Off%d-Forever"):format(i), "GUILD")
                    event(row(1434, i, 8, 4), "Test Player-Forever")
                    -- (0.2.5 a8: the 150 messages in three frames - more than 60 in one frame is a burst)
                    if i % 10 == 0 then advance(1 / 60) end
                end
                for _ = 1, 60 do S.Frame() end
                settle()
            end
            -- (the first notice of Share is not this test's: seen just now - its sender waits its ten minutes)
            local notices = db.waysShareNotices
            db.waysShareNotices = { [ns.PlayerKey()] = time() }
            local okRun, errRun = pcall(function()
                -- 1. all three off, an installation with a foreign store (an old piece in it): nothing moves
                R.Put(1436, key(1, 1, 5), 900, 100, true, today - 200, false)
                R.Put(1436, key(2, 1, 5), 900, 100, true, today - 1, false)
                db.waysShareOff, db.waysUseOff, db.waysCollector = true, true, nil
                W.State()
                settle()
                local before, zero, log, h = saved(), drops(), #S.heardLog, S.heard
                local heard = { h.ways, h.pings, h.echo, h.other, h.unknown }
                assert(#before > 1000, "test setup: the saved data")
                traffic()
                assert(saved() == before, "all off: the saved data changed")
                assert(dropped(zero) == "" and R.Waiting() == 0 and not R.Job() and R.Accounts() == 0 and R.stats.taken == 0, "all off: " .. dropped(zero))
                assert(table.concat(heard, ",") == table.concat({ h.ways, h.pings, h.echo, h.other, h.unknown }, ",") and #S.heardLog == log,
                    "all off: something counted or kept")
                assert(out == 0 and not R.Usable(), "all off: something sent, or the foreign pieces usable")
                -- (the same without a foreign store: no table of it comes)
                db.waysForeign = nil
                before = saved()
                traffic()
                assert(saved() == before and db.waysForeign == nil, "all off, no store: the saved data changed")

                -- 2. Share on, Use and the collector off: the W counted as not wanted - nothing stored, no account
                db.waysShareOff = nil
                W.State()
                settle()
                before, zero = saved(), drops()
                traffic()
                assert(dropped(zero) == "other 60, unwanted 30", "Share on alone: " .. dropped(zero))
                assert(saved() == before and db.waysForeign == nil and R.Accounts() == 0 and R.stats.taken == 0, "Share on alone: something stored")
                assert(out == 0, "Share on alone: something sent")
            end)
            db.waysShareNotices = notices
            if not okRun then error(errRun, 0) end
        end)
    elseif part == "display" then
        -- (order nr. 11, 12) /gcr ways: the foreign pieces, those the net could use, the accounts, what was dropped by
        -- its reason; /gcr ways heard with what became of a W; /gcr ways clear; /gcr perf books the receiving to
        -- "WaysSync"; the texts in every language; no name in the store; nothing of it used for a way yet.
        -- (0.2.8-geteilt1) The line of the pieces of one code, those you have yourself and what the limits cost - no
        -- own ways here (the world's; the steps "Shared ways 0.2.8" have them)
        run(function()
            local function show(cmd)
                printed = {}
                slash(cmd)
                return printed
            end
            local function has(lines, text, what)
                for _, l in ipairs(lines) do if l == text then return end end
                error(("%s: no line %q in %s"):format(what, text, table.concat(lines, " / ")), 2)
            end
            local KEYS = {
                own = "Own ways: %d of at most %d. Outside the map grid: %d.", -- (0.2.7 wege1: with the limit)
                shared = "Shared ways: %d, of them usable for the net (reported by 2 or more characters): %d. Sender accounts in this session: %d of %d.",
                taken = "Ways taken in: %d messages (%d steps), %d waiting. Pieces not stored at the limits: %d, pushed out: %d, expired: %d.",
                dropped = "Ways dropped: %d busy, %d other channel, %d unknown origin, %d own name not known, %d not wanted, %d over a sender's limit, %d sender accounts full, %d invalid, %d buffer full, %d too old, %d aborted.",
                heard = "Heard: %d ways, %d pings seen, %d own echoes, %d misaddressed W.",
                deleted = "Shared ways deleted: %d.",
                help = "  /gcr ways clear   - delete the shared ways taken in from others",
                -- (0.2.6 syncdiag) "invalid" by its cause; the text's length and first characters in /gcr ways heard
                invalidWhy = "Ways invalid: %d no sender code (id), %d protected text (secret), %d no map grid (grid), %d not decodable (decode).",
                heardText = "     text: %d characters, begins %s",
                geteilt = "Shared ways reported by one character only: %d. You have %d of the shared ways yourself (they are pushed out first). At the limits: %d pushed out (%d of them yours), %d not stored.",
            }
            local A, B = "Dis-Forever", "Play-Forever"
            local h = S.heard
            -- 1. three pieces, one of them from two characters; two accounts
            advance(1.5)
            event(row(1434, 1, 1, 3), A)
            event(wtext(1434, { { 2, 1, EAST } }), B)
            local lines = show("ways")
            has(lines, L[KEYS.shared]:format(0, 0, 0, 200), "before the take-over")
            has(lines, L[KEYS.taken]:format(0, 0, 2, 0, 0, 0), "two messages waiting")
            settle()
            lines = show("ways")
            has(lines, L[KEYS.shared]:format(3, 1, 2, 200), "three pieces, one of two characters")
            has(lines, L[KEYS.taken]:format(2, 4, 0, 0, 0, 0), "two messages taken in")
            has(lines, L[KEYS.geteilt]:format(2, 0, 0, 0, 0), "two pieces of one code")
            has(lines, L[KEYS.dropped]:format(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), "nothing dropped")
            has(lines, L[KEYS.heard]:format(h.ways, h.pings, h.echo, h.misaddressed), "heard")
            local own
            for _, l in ipairs(lines) do
                for a in l:gmatch("%d+") do
                    for b in l:gmatch("%d+") do
                        if l == L[KEYS.own]:format(tonumber(a), 60000, tonumber(b)) then own = true end
                    end
                end
                assert(not l:find(A, 1, true) and not l:find(B, 1, true) and not l:find("Dis", 1, true), "a name in /gcr ways: " .. l)
            end
            assert(own, "the own ways' line: " .. table.concat(lines, " / "))

            -- 2. every reason, counted where it belongs
            -- not wanted (Share on, Use and the collector off; no frame of the game runs: Share's sender does not work)
            db.waysShareOff, db.waysUseOff = nil, true
            event(row(1434, 1, 5, 1), "Unwanted-Forever")
            db.waysShareOff, db.waysUseOff = true, nil
            settle()
            -- busy: the 11th in a second
            advance(1.01)
            for i = 1, 11 do event(row(1434, i, 6, 1), ("Busy%d-Forever"):format(i)) end
            settle()
            advance(1.01)
            -- another channel, the guild; an origin not known; the own name not known
            raw(row(1434, 1, 7, 1), "Trade-Forever", "CHANNEL", 5, "Trade")
            raw(row(1434, 1, 7, 1), "Guild-Forever", "GUILD")
            raw(row(1434, 1, 7, 1), "Nowhere-Forever", "CHANNEL")
            UnitFullName = function() end
            event(row(1434, 1, 7, 1), "Noname-Forever")
            UnitFullName = function(u) if u == "player" then return "Test Player", "Forever" end end
            -- over a sender's limit
            event(row(1435, 0, 1, 240), "Limit-Forever")
            event(row(1435, 0, 2, 240), "Limit-Forever") -- (0.2.6-grenzen1: 480 full; was 240 + 60)
            settle()
            event(row(1435, 0, 3, 1), "Limit-Forever")
            -- no account free
            R.LIMITS.accounts = R.Accounts()
            event(row(1434, 1, 8, 1), "Late-Forever")
            R.LIMITS.accounts = 200
            -- invalid
            event("WAAWaAoFA!", "Bad-Forever")
            settle()
            -- the buffer full
            advance(1.01)
            R.LIMITS.buffer = 2
            for i = 1, 3 do event(row(1434, i, 9, 1), ("Buffer%d-Forever"):format(i)) end
            R.LIMITS.buffer = 20
            settle()
            -- too old: 31 s in the buffer
            event(row(1434, 1, 10, 1), "Old-Forever")
            local real = GetTime
            GetTime = function() return real() + 31 end
            settle()
            GetTime = real
            -- aborted: a change of the switches while it waits
            event(row(1434, 1, 11, 1), "Aborted-Forever")
            W.Set("collector", true)
            settle()
            W.Set("collector", false)
            settle()
            local d = R.dropped
            local got = table.concat({ d.busy, d.other, d.unknown, d.identity, d.unwanted, d.quota, d.accounts, d.invalid, d.buffer, d.old, d.aborted }, ",")
            assert(got == "1,2,1,1,1,1,1,1,1,1,1", "dropped by reason (busy, other, unknown, identity, unwanted, quota, accounts, invalid, buffer, old, aborted): " .. got)
            lines = show("ways")
            has(lines, L[KEYS.dropped]:format(1, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1), "dropped by reason")
            for _, x in ipairs({ { 1, 5 }, { 11, 6 }, { 1, 7 }, { 0, 3 }, { 1, 8 }, { 3, 9 }, { 1, 10 }, { 1, 11 } }) do
                assert(not R.Read(1434, key(x[1], x[2], 5)) and not R.Read(1435, key(x[1], x[2], 5)), ("a piece of a dropped message was stored (%d, %d)"):format(x[1], x[2]))
            end
            -- (the pieces pushed out and not stored at the limits, the pieces expired)
            fresh()
            R.LIMITS.zone = 2
            advance(1.01)
            event(row(1434, 1, 1, 2), A)
            event(row(1434, 1, 1, 2), B)
            event(row(1434, 1, 2, 2), A)
            settle()
            R.Put(1436, key(1, 1, 5), 900, 100, true, today - 91, false)
            today = today + 1
            settle()
            today = today - 1
            lines = show("ways")
            has(lines, L[KEYS.taken]:format(3, 6, 0, 2, 0, 1), "two pieces not stored at the limit, one expired")
            has(lines, L[KEYS.geteilt]:format(0, 0, 0, 0, 2), "the two pieces not stored")
            fresh()
            event(row(1434, 1, 1, 2), A)
            event(row(1434, 1, 2, 2), A)
            settle()
            lines = show("ways")
            has(lines, L[KEYS.taken]:format(2, 4, 0, 0, 2, 0), "two pieces pushed out")
            has(lines, L[KEYS.geteilt]:format(2, 0, 2, 0, 0), "two pieces pushed out, none yours")
            R.LIMITS.zone = 8000

            -- 3. /gcr ways heard: a W with what became of it - nothing of its content, no name
            fresh()
            advance(1.01)
            event("P", B)
            raw(row(1434, 1, 1, 2), A, "CHANNEL", 5, "Trade")
            event("WAAWaAoFA!", A)
            event(row(1434, 1, 1, 2), A)
            settle()
            event(row(1434, 1, 2, 2), B)
            lines = show("ways heard")
            local line = L["  %d. %s, %s, channel %s / %s, GathercraftSync now %s: %s; fields 5-9: %s"]
            local types = "nil, nil, number, string, nil"
            -- (0.2.6 syncdiag) under each message its text's length and its first 5 characters
            local function txt(t) return L[KEYS.heardText]:format(#t, t:sub(1, 5)) end
            local want = {
                (L["Ways heard: the last %d P/W messages looked at, the newest first (kept in memory only). Messages turned away for a full window, full places or a burst are only counted (see /gcr ways):"]):format(5),
                line:format(1, "W", "CHANNEL", "7", "GathercraftSync", "7", "foreign, waiting", types), txt(row(1434, 1, 2, 2)),
                line:format(2, "W", "CHANNEL", "7", "GathercraftSync", "7", "foreign, taken in", types), txt(row(1434, 1, 1, 2)),
                line:format(3, "W", "CHANNEL", "7", "GathercraftSync", "7", "foreign, dropped (invalid: decode)", types), txt("WAAWaAoFA!"),
                line:format(4, "W", "CHANNEL", "5", "Trade", "7", "other, dropped (other)", types), txt(row(1434, 1, 1, 2)),
                line:format(5, "P", "CHANNEL", "7", "GathercraftSync", "7", "foreign", types), txt("P"),
            }
            assert(#lines == #want, ("/gcr ways heard said %d lines: %s"):format(#lines, table.concat(lines, " | ")))
            for i = 1, #want do assert(lines[i] == want[i], ("/gcr ways heard, line %d: %s (wanted %s)"):format(i, tostring(lines[i]), want[i])) end
            for _, l in ipairs(lines) do
                assert(not l:find(A, 1, true) and not l:find(B, 1, true) and not l:find("AoFA", 1, true), "a name or the content in /gcr ways heard: " .. l)
            end
            settle()

            -- 4. /gcr ways clear says how many went; the help names it
            lines = show("ways clear")
            assert(#lines == 1 and lines[1] == L[KEYS.deleted]:format(4), "/gcr ways clear: " .. table.concat(lines, " / "))
            lines = show("ways clear")
            assert(lines[1] == L[KEYS.deleted]:format(0) and db.waysForeign == nil, "/gcr ways clear on an empty store")
            lines = show("ways help")
            has(lines, L[KEYS.help], "the help")
            lines = show("ways")
            has(lines, L[KEYS.shared]:format(0, 0, 2, 200), "after /gcr ways clear: the accounts stay, the pieces are gone")

            -- 5. /gcr perf: what comes under the ways' prefix and the receiver's work are booked to "WaysSync"
            advance(1.01)
            local function perfCalls(fn)
                printed = {}
                slash("perf on")
                fn()
                slash("perf off")
                local l
                for _, p in ipairs(printed) do if p:find("WaysSync ", 1, true) then l = p end end
                return l and tonumber(l:match("WaysSync [%d%.]+ ms %([%d%.]+ ms/s, longest [%d%.]+ ms, (%d+) calls%)")) or 0
            end
            local calls = perfCalls(function()
                for i = 1, 5 do event(row(1434, i, 3, 2), ("Perf%d-Forever"):format(i)) end
            end)
            assert(calls == 5, "/gcr perf: 5 messages under the ways' prefix, " .. calls .. " calls booked to WaysSync")
            local taken = R.stats.taken
            local frames = perfCalls(function() advance(3) end)
            assert(frames > 0 and R.stats.taken == taken + 5, "/gcr perf: the work frame not booked, or the messages not taken in by it")

            -- 6. the texts in every language, with the same placeholders
            for lang, dict in pairs(ns.Locales) do
                for _, k in pairs(KEYS) do
                    local tr = dict[k]
                    assert(type(tr) == "string" and tr ~= "" and tr ~= k, ("%s: %q not translated"):format(lang, k))
                    local function marks(s) local m = {} for x in s:gmatch("%%[ds]") do m[#m + 1] = x end return table.concat(m) end
                    assert(marks(tr) == marks(k), ("%s: %q has other placeholders"):format(lang, k))
                end
                assert(dict["Heard, not taken in yet: %d ways, %d pings seen, %d own echoes, %d misaddressed W."] == nil
                    and dict["Own ways: %d. Outside the map grid: %d. Shared ways: 0."] == nil
                    and dict["Own ways: %d. Outside the map grid: %d."] == nil, lang .. ": a text of before is still there")
            end

            -- 7. the store as it is saved: numbers, and letters of the codes - no name, no text of a message
            fresh()
            db.waysCollector = true
            advance(1.01)
            local names = {}
            for s = 1, 9 do
                names[s] = ("Saved%d-Forever"):format(s)
                event(row(1434, 1, 1, 3), names[s])
            end
            settle()
            db.waysCollector = nil
            local function walk(v, where)
                if type(v) == "table" then
                    for k, x in pairs(v) do
                        assert(type(k) == "number" or k == "n" or k == "m" or k == "e" or k == "i", "a key in the store: " .. tostring(k))
                        walk(x, where .. "/" .. tostring(k))
                    end
                elseif type(v) == "string" then
                    assert(#v % 4 == 0 and #v <= 28 and not v:find("[^%w%-_]"), "a text in the store at " .. where .. ": " .. v)
                    for _, name in ipairs(names) do assert(not v:find(name:sub(1, 6), 1, true), "a name in the store") end
                else
                    assert(type(v) == "number", "a " .. type(v) .. " in the store at " .. where)
                end
            end
            assert(R.Count() == 3 and #R.Read(1434, key(1, 1, 5)).ids == 8, "test setup: pieces with eight codes")
            walk(db.waysForeign, "waysForeign")

            -- 8. nothing of the store is drawn: only the receiver's own files know it - and (0.2.6, S4a-4) the route's
            -- net, Ways.lua, which reads it through the receiver's reading side alone (R.Net, R.Copy, R.Fit, R.Listen;
            -- the store's table itself only to see that it is still the same one) and never writes it
            local toc = source("Gathercraft.toc")
            local files = 0
            for file in toc:gmatch("[^\n]+") do
                if file:match("%.lua$") and not file:match("^#") and not file:match("^Libs") then
                    files = files + 1
                    -- (the code: a comment may name the store or the receiver)
                    local text = source((file:gsub("\\", "/"))):gsub("%-%-[^\n]*", "")
                    if file == "Ways.lua" then
                        assert(not text:find("waysForeign%s*=[^=]") and not text:find("waysForeign%s*[%[%.]"), "Ways.lua writes the foreign store or reads into it")
                        local asked = 0
                        for call in text:gmatch("WaysReceive%.([%a_]+)") do
                            asked = asked + 1
                            assert(call == "Fit" or call == "Listen" or call == "Usage", "Ways.lua asks the receiver for " .. call)
                        end
                        -- (the one place that takes the receiver as R: the build's start)
                        for call in text:gmatch("[^%w_%.]R%.([%a_]+)") do
                            asked = asked + 1
                            -- ((0.2.6-luft1) Checking: is the store still being looked through for the net? It reads the two flags.)
                            assert(call == "Net" or call == "Copy" or call == "Checking", "Ways.lua asks the receiver (R) for " .. call)
                        end
                        assert(asked >= 4, "test setup: Ways.lua's calls of the receiver are found: " .. asked)
                    elseif file ~= "WaysReceive.lua" then
                        assert(not text:find("waysForeign", 1, true), file .. " reads the foreign store")
                    end
                    if file ~= "WaysReceive.lua" and file ~= "WaysSend.lua" and file ~= "WaysSharing.lua" and file ~= "Ways.lua" then
                        assert(not text:find("WaysReceive", 1, true), file .. " asks the receiver")
                    end
                end
            end
            assert(files > 50 and toc:find("WaysSharing.lua\nWaysReceive.lua\nWaysSend.lua", 1, true), "the files' order")
        end)
    elseif part == "invalid" then
        -- (0.2.6 syncdiag; the live test of 01.12.2026: 24 of 24 W heard dropped as "invalid") "invalid" by its cause,
        -- each through the real handler (the event, the line, the look, the buffer, the work): "id" - no sender code
        -- (a sender without a realm while the game gives no realm of its own), "secret" - the text protected at the
        -- decoding, "grid" - a zone without a map grid, "decode" - a text that is no W. /gcr ways counts each cause;
        -- /gcr ways heard shows it with the text's length and its first 5 characters - no name, no more of the text
        run(function()
            local function show(cmd)
                printed = {}
                slash(cmd)
                return printed
            end
            local function has(lines, text, what)
                for _, l in ipairs(lines) do if l == text then return end end
                error(("%s: no line %q in %s"):format(what, text, table.concat(lines, " / ")), 2)
            end
            advance(1.01)
            -- (the log of /gcr ways heard lives as long as the sender's file: what the parts before left goes)
            for i = #S.heardLog, 1, -1 do S.heardLog[i] = nil end
            local a = drops()
            -- id: a sender no code can be worked out of (an empty name; (0.2.6 syncfix) a name without a realm has the
            -- own realm since the fix - see the part "realm")
            assert(W.SelfID(), "test setup: the own code")
            local tId = row(1434, 1, 1, 2)
            event(tId, "-Forever")
            settle()
            -- secret: the text is protected when the decoding asks (only there)
            local any = ns.AnySecret
            ns.AnySecret = function(where, ...)
                if where == "ways decode" then return true end
                return any(where, ...)
            end
            local tSecret = row(1435, 1, 2, 2)
            event(tSecret, "Secret-Forever")
            settle()
            ns.AnySecret = any
            -- grid: a zone the client knows no map grid of (here: only 1434-1439)
            local tGrid = row(1500, 1, 3, 2)
            event(tGrid, "Grid-Forever")
            settle()
            -- decode: a text that is no W
            local tDecode = "WAAWaAoFA!"
            event(tDecode, "Decode-Forever")
            settle()
            assert(dropped(a) == "invalid 4", "dropped: " .. dropped(a))
            local w = R.invalidWhy
            assert(type(w) == "table" and w.id == 1 and w.secret == 1 and w.grid == 1 and w.decode == 1,
                ("invalid by cause (id, secret, grid, decode): %s, %s, %s, %s"):format(tostring(w and w.id), tostring(w and w.secret),
                tostring(w and w.grid), tostring(w and w.decode)))
            local KEY = "Ways invalid: %d no sender code (id), %d protected text (secret), %d no map grid (grid), %d not decodable (decode)."
            has(show("ways"), L[KEY]:format(1, 1, 1, 1), "/gcr ways: invalid by cause")
            local lines = show("ways heard")
            local line = L["  %d. %s, %s, channel %s / %s, GathercraftSync now %s: %s; fields 5-9: %s"]
            local text = L["     text: %d characters, begins %s"]
            local types = "nil, nil, number, string, nil"
            local want = {
                (L["Ways heard: the last %d P/W messages looked at, the newest first (kept in memory only). Messages turned away for a full window, full places or a burst are only counted (see /gcr ways):"]):format(4),
                line:format(1, "W", "CHANNEL", "7", "GathercraftSync", "7", "foreign, dropped (invalid: decode)", types), text:format(#tDecode, "WAAWa"),
                line:format(2, "W", "CHANNEL", "7", "GathercraftSync", "7", "foreign, dropped (invalid: grid)", types), text:format(#tGrid, tGrid:sub(1, 5)),
                line:format(3, "W", "CHANNEL", "7", "GathercraftSync", "7", "foreign, dropped (invalid: secret)", types), text:format(#tSecret, tSecret:sub(1, 5)),
                line:format(4, "W", "CHANNEL", "7", "GathercraftSync", "7", "foreign, dropped (invalid: id)", types), text:format(#tId, tId:sub(1, 5)),
            }
            assert(#lines == #want, ("/gcr ways heard said %d lines: %s"):format(#lines, table.concat(lines, " | ")))
            for i = 1, #want do assert(lines[i] == want[i], ("/gcr ways heard, line %d: %s (wanted %s)"):format(i, tostring(lines[i]), want[i])) end
            for _, l in ipairs(lines) do
                assert(not l:find("Lonely", 1, true) and not l:find("Forever", 1, true), "a name in /gcr ways heard: " .. l)
            end
            -- a "|" in the text's first characters is shown doubled (no chat code)
            fresh()
            advance(1.01)
            event("W|cff", "Pipe-Forever")
            settle()
            lines = show("ways heard")
            has(lines, text:format(5, "W||cff"), "a | in the text's first characters")
            -- the causes go with the reset of the counts, as the reasons do
            R.Reset()
            assert(R.invalidWhy.id == 0 and R.invalidWhy.decode == 0, "the causes after a reset")
        end)
    elseif part == "realm" then
        -- (0.2.6 syncfix; the live test of 0.2.6-m3, 01.12.2026: 24 of 24 W heard "invalid") A sender's name comes
        -- without a realm when it is on the own realm, and the client may give no realm of its own by
        -- GetNormalizedRealmName (nil or ""), while the player's full name has it: the realm of the player's full
        -- name is the sender's then - the code is the one the sender works out for itself, the W is taken in, and the
        -- own echo without a realm is the own one. Through the real handler, a W from the sender's own encoder.
        run(function()
            advance(1.01)
            local realm = GetNormalizedRealmName
            -- (the client of the live test has GetRealmName, the mock not: other files fall back on it while the
            -- normalized realm is missing - Prices.lua's frame does)
            local plain = rawget(_G, "GetRealmName")
            GetRealmName = plain or function() return "Forever" end
            local ok, err = pcall(function()
                for _, mode in ipairs({ "nil", "empty" }) do
                    fresh()
                    advance(1.01)
                    GetNormalizedRealmName = function() if mode == "empty" then return "" end return nil end
                    local a = drops()
                    -- the sender works out its own code from its full name (as W.SelfID does: name and realm)
                    local own = W.SenderID("Lonely", "Forever")
                    assert(own and W.SenderID("Lonely") == own, mode .. ": a sender without a realm has another code than it works out itself: "
                        .. tostring((W.SenderID("Lonely"))) .. " / " .. tostring(own))
                    event(row(1434, 1, 1, 2), "Lonely")
                    settle()
                    assert(dropped(a) == "", mode .. ": dropped " .. dropped(a))
                    assert(R.stats.taken == 1, mode .. ": not taken in")
                    local p = R.Read(1434, key(1, 1, 5))
                    assert(p and #p.ids == 1 and p.ids[1] == own, mode .. ": the piece's code")
                    -- the own echo: the own name without a realm is the own code
                    assert(W.SenderID("Test Player") == W.SelfID(), mode .. ": the own name without a realm is not the own code")
                end
                -- a name with an empty realm part ("Name-") takes the own realm as well
                GetNormalizedRealmName = function() return nil end
                assert(W.SenderID("Lonely-") == W.SenderID("Lonely", "Forever"), "a name with an empty realm part")
                -- no realm anywhere (neither the name, nor the client's realm, nor the player's full name): no code, invalid
                local full = UnitFullName
                UnitFullName = function(u) if u == "player" then return "Test Player", nil end end
                assert(W.SenderID("Lonely") == nil, "a code without any realm")
                UnitFullName = full
            end)
            GetNormalizedRealmName = realm
            GetRealmName = plain
            if not ok then error(err, 0) end
        end)
    elseif part == "arrival" then
        -- (0.2.5 a6, after the S4a-3 report: "a flood"; a7, R1-M1) A message under the ways' prefix is not worked on
        -- when it comes. When it comes it is told apart by what can be seen at once - its kind, the blocked list,
        -- where it came from, the own name - and what ends there is counted there by its true reason; for a W of
        -- another name from the public channel the ways' window is counted then (the 11th of a second never waits).
        -- What is left waits in line - with the time it came, the number GathercraftSync had then and the receiver's
        -- stamp - for the work frame, which works out the sender's code and hands a W to the receiver. At most 20 W
        -- wait: those in line and those in the receiver's buffer together.
        -- come(): the message through the real handler, not looked at; look(): the line looked through.
        local function come(text, who, dist, localID, name) fire0("CHAT_MSG_ADDON", S.PREFIX, text, dist or "CHANNEL", who, nil, nil, localID, name) end
        local function comes(text, who) come(text, who, "CHANNEL", 7, "GathercraftSync") end
        local okAll, errAll = pcall(run, function()
            local bad = {}
            local function hold(ok, text)
                if not ok then bad[#bad + 1] = text end
            end
            local h = S.heard
            local function counted() return ("%d/%d/%d/%d/%d"):format(h.ways, h.pings, h.echo, h.other, h.unknown) end
            local frameT = GetTime()
            GetTime = function() return frameT end
            local function later(s) frameT = frameT + s end
            local function begin()
                fresh()
                later(120)
                W.State()
                R.Work(0)
                look()
                -- (a work frame: what came before it is not foreseen as a cost of the next one)
                S.Frame()
            end
            -- the W that wait: in line and in the receiver's buffer
            local function inLine()
                local _, w = queued()
                return w or -1
            end
            local function waiting() return inLine() + R.Waiting() end
            local function lastKept(n)
                local kinds = {}
                for i = math.max(1, #S.heardLog - n + 1), #S.heardLog do
                    local e = S.heardLog[i]
                    kinds[#kinds + 1] = e.kind .. ":" .. e.class .. (e.result and ("=" .. e.result) or "")
                end
                return table.concat(kinds, " ")
            end

            -- 1. what is decided when a message comes, and what is not: 12 W from the public channel in one moment, a
            -- P, a W from another channel, a W from the guild. The 11th and 12th W are dropped as busy at once -
            -- counted, nothing kept of them; the two from elsewhere are counted and kept as "other". Ten W and the P
            -- wait in line: nothing of them is counted or kept yet, nothing waits in the buffer - and no sender's
            -- code is worked out for any of the 15. The work frame looks at the eleven.
            begin()
            local zero, c0 = drops(), counted()
            local codes, senderID = 0, W.SenderID
            W.SenderID = function(...) codes = codes + 1 return senderID(...) end
            for i = 1, 12 do comes(row(1434, 0, i, 3), "Came" .. i .. "-Forever") end
            comes("P", "Pinger-Forever")
            come(row(1434, 0, 20, 3), "Trader-Forever", "CHANNEL", 5, "Trade")
            come(row(1434, 0, 21, 3), "Guildy-Forever", "GUILD")
            assert(queued() == 11 and inLine() == 10, ("15 messages came: %d in line, %d of them W"):format(queued(), inLine()))
            assert(dropped(zero) == "busy 2, other 2" and R.Waiting() == 0 and codes == 0,
                ("15 messages came: dropped %s, %d waiting in the buffer, %d codes worked out"):format(dropped(zero), R.Waiting(), codes))
            assert(lastKept(2) == "W:other=dropped (other) W:other=dropped (other)", "kept when the 15 came: " .. lastKept(5))
            -- (the work frame looks at four at a time while its time lasts - on a busy machine not at all 11 in one frame:
            -- the frames after go on)
            local workFrames = 0
            repeat
                S.Frame()
                workFrames = workFrames + 1
                later(1 / 60)
            until queued() <= 0 or workFrames == 50
            W.SenderID = senderID
            hold(queued() <= 0, ("after %d work frames: %d in line"):format(workFrames, queued()))
            settle()
            look()
            settle()
            assert(R.stats.taken == 10 and dropped(zero) == "busy 2, other 2", ("the 15 messages: %d taken in, dropped %s"):format(R.stats.taken, dropped(zero)))
            assert(h.pings == tonumber(c0:match("^%d+/(%d+)")) + 1, "the P was not counted as a ping seen")
            -- (/gcr ways heard: the last five - the W from the public channel in the order they came, then the P)
            assert(lastKept(5) == "W:foreign=taken in W:foreign=taken in W:foreign=taken in W:foreign=taken in P:foreign",
                "the order of the looks: " .. lastKept(5))

            -- 2. the time that counts is the time a message came: the ways' window, the sender's minute, the 30 s
            -- a. (R1-M1) eleven W in one second: the 11th is dropped as busy when it comes - it never waits. Ten W at t,
            -- three 0.5 s later (the same window), four 1.1 s after t (a new window) - all looked at only 5 s later
            begin()
            zero = drops()
            for i = 1, 10 do comes(row(1434, 0, i, 3), "Win" .. i .. "-Forever") end
            assert(queued() == 10 and dropped(zero) == "", ("ten W in a second: %d in line, dropped %s"):format(queued(), dropped(zero)))
            later(0.5)
            comes(row(1434, 0, 11, 3), "Win11-Forever")
            assert(queued() == 10 and waiting() == 10 and dropped(zero) == "busy 1",
                ("the 11th W of a second, when it came: %d in line, %d W waiting, dropped %s"):format(queued(), waiting(), dropped(zero)))
            for i = 12, 13 do comes(row(1434, 0, i, 3), "Win" .. i .. "-Forever") end
            later(0.6)
            for i = 14, 17 do comes(row(1434, 0, i, 3), "Win" .. i .. "-Forever") end
            later(5)
            assert(queued() == 14 and dropped(zero) == "busy 3", ("the window: %d in line, dropped %s"):format(queued(), dropped(zero)))
            look()
            assert(R.Waiting() == 14 and dropped(zero) == "busy 3", ("the window by the time the messages came: %d waiting, dropped %s"):format(R.Waiting(), dropped(zero)))
            settle()
            assert(R.stats.taken == 14 and not R.Read(1434, key(0, 11, 5)), "the window: taken in " .. R.stats.taken)
            -- b. 30 s: a message that came 31 s ago is too old when the work comes to it; one of 29 s is taken in
            begin()
            zero = drops()
            comes(row(1434, 0, 1, 3), "Old1-Forever")
            later(2)
            comes(row(1434, 0, 2, 3), "Old2-Forever")
            later(29)
            hold(queued() == 2, ("the 30 s: %d in line"):format(queued()))
            look()
            settle()
            assert(R.stats.taken == 1 and dropped(zero) == "old 1" and R.Read(1434, key(0, 2, 5)) and not R.Read(1434, key(0, 1, 5)),
                ("the 30 s from when a message came: %d taken in, dropped %s"):format(R.stats.taken, dropped(zero)))
            -- c. the sender's minute: 480 steps taken in (0.2.6-grenzen1; was 240); 240 more that came 59 s after them
            -- do not fit, though they are looked at 61 s after them; 240 that came 61 s after them do
            begin()
            zero = drops()
            comes(row(1434, 0, 1, 240), "Minute-Forever")
            comes(row(1434, 0, 4, 240), "Minute-Forever")
            look()
            settle()
            later(59)
            comes(row(1434, 0, 2, 240), "Minute-Forever")
            later(2)
            look()
            settle()
            assert(R.stats.taken == 2 and dropped(zero) == "quota 1", ("the minute from when a message came: %d taken in, dropped %s"):format(R.stats.taken, dropped(zero)))
            comes(row(1434, 0, 3, 240), "Minute-Forever")
            look()
            settle()
            assert(R.stats.taken == 3 and dropped(zero) == "quota 1", ("61 s after the first: %d taken in, dropped %s"):format(R.stats.taken, dropped(zero)))
            -- c2. (0.2.6-grenzen2, Codex M1 on grenzen1) the same times with 479 steps taken in (240 + 239): the account
            -- is not full yet when 240 more come 59 s after them, so the look at the account when they came lets them
            -- wait - only the reservation, at the look 61 s after the first and measured from the time they came, turns
            -- them away; 240 that came 61 s after the first are taken in
            begin()
            zero = drops()
            comes(row(1434, 0, 5, 240), "Minute479-Forever")
            comes(row(1434, 0, 6, 239), "Minute479-Forever")
            look()
            settle()
            assert(R.stats.taken == 2 and dropped(zero) == "", ("479 steps: %d taken in, dropped %s"):format(R.stats.taken, dropped(zero)))
            later(59)
            comes(row(1434, 0, 7, 240), "Minute479-Forever")
            later(2)
            look()
            assert(R.Waiting() == 1 and dropped(zero) == "",
                ("479 taken, 240 more that came 59 s after them, when looked at: %d waiting, dropped %s"):format(R.Waiting(), dropped(zero)))
            settle()
            assert(R.stats.taken == 2 and dropped(zero) == "quota 1",
                ("479 taken, the reservation by the time the 240 came: %d taken in, dropped %s"):format(R.stats.taken, dropped(zero)))
            comes(row(1434, 0, 8, 240), "Minute479-Forever")
            look()
            settle()
            assert(R.stats.taken == 3 and dropped(zero) == "quota 1",
                ("479 taken, 240 that came 61 s after the first: %d taken in, dropped %s"):format(R.stats.taken, dropped(zero)))

            -- 3. a change between a message's coming and the look at it: it never writes
            local function changed(name, change, want, undo)
                begin()
                zero, c0 = drops(), counted()
                comes(row(1434, 0, 1, 3), "Chg1-Forever")
                comes(row(1434, 0, 2, 3), "Chg2-Forever")
                hold(queued() == 2, ("%s: %d in line"):format(name, queued()))
                change()
                look()
                settle()
                local said = dropped(zero)
                assert(R.stats.taken == 0 and db.waysForeign == nil and R.Waiting() == 0 and not R.Job(), name .. ": something was taken in")
                hold(said == want, ("%s: dropped %s"):format(name, said))
                if undo then undo() end
            end
            changed("the collector on", function() db.waysCollector = true end, "aborted 2", function() db.waysCollector = nil end)
            changed("/gcr ways clear", function() slash("ways clear") end, "aborted 2")
            changed("Use off, Share on", function() db.waysUseOff, db.waysShareOff = true, nil end, "unwanted 2",
                function() db.waysUseOff, db.waysShareOff = nil, true end)
            changed("the public channel left", function() GetChannelName = function() return 0 end end, "aborted 2",
                function() GetChannelName = function(name) if name == "GathercraftSync" then return 7, name end return 0 end end)
            -- (all off, or Sync off: nothing is counted at all, as for a message that comes then)
            changed("Use off, Share off", function() db.waysUseOff = true end, "", function() db.waysUseOff = nil end)
            hold(counted() == c0, "all off between coming and look: something counted")
            changed("Sync off", function() sync.enabled = false end, "", function() sync.enabled = true end)
            hold(counted() == c0, "Sync off between coming and look: something counted")
            -- (the own name no longer known at the look: dropped by that reason)
            changed("the own name not known at the look", function() UnitFullName = function() end end, "identity 2",
                function() UnitFullName = function(u) if u == "player" then return "Test Player", "Forever" end end end)
            -- (a login: nothing waits)
            begin()
            comes(row(1434, 0, 1, 3), "Login1-Forever")
            fire0("PLAYER_LOGIN")
            hold(queued() <= 0 and inLine() <= 0, ("a login: %d in line"):format(queued()))
            zero = drops()
            look()
            settle()
            assert(R.stats.taken == 0 and dropped(zero) == "" and db.waysForeign == nil, "a login: a message from before it was looked at")
            -- (the change came first, the message after it - in a later frame: taken in)
            begin()
            db.waysCollector = true
            later(0.02)
            comes(row(1434, 0, 1, 3), "After-Forever")
            look()
            settle()
            assert(R.stats.taken == 1, "a message after a change was not taken in")
            db.waysCollector = nil

            -- 4. where a message came from is judged when it comes, by the number GathercraftSync has then (a message
            -- that says only its channel's number): 7 then and 5 at the look - the message of channel 7 is from
            -- GathercraftSync and taken in, the message of channel 5 was from another channel and never waited
            begin()
            zero = drops()
            come(row(1434, 0, 1, 3), "Seven-Forever", "CHANNEL", 7)
            come(row(1434, 0, 2, 3), "Five-Forever", "CHANNEL", 5)
            assert(queued() == 1 and dropped(zero) == "other 1", ("channel 7 and channel 5 came: %d in line, dropped %s"):format(queued(), dropped(zero)))
            GetChannelName = function(name) if name == "GathercraftSync" then return 5, name end return 0 end
            look()
            GetChannelName = function(name) if name == "GathercraftSync" then return 7, name end return 0 end
            settle()
            assert(dropped(zero) == "other 1" and R.stats.taken == 1 and R.Read(1434, key(0, 1, 5)) and not R.Read(1434, key(0, 2, 5)),
                ("the channel's number of when a message came: %d taken in, dropped %s"):format(R.stats.taken, dropped(zero)))

            -- 5. all off when a message comes: it is not even told apart
            begin()
            zero, c0 = drops(), counted()
            db.waysUseOff = true
            comes(row(1434, 0, 1, 3), "Off-Forever")
            come(row(1434, 0, 1, 3), "Off-Forever", "GUILD")
            hold(queued() <= 0 and dropped(zero) == "" and counted() == c0, ("all off: %d in line, dropped %s"):format(queued(), dropped(zero)))
            db.waysUseOff = nil

            -- 6. (R1-M1; order nr. 7, F3 §5.3) at most 20 W wait - in line and in the buffer together
            -- a. 21 W that may come, before the first work frame (ten a second: the window is never full): 20 wait,
            -- the 21st is dropped as "buffer" when it comes - counted, nothing kept of it
            begin()
            zero = drops()
            for s = 0, 1 do
                for i = 1, 10 do comes(row(1434, s, i, 3), ("First%d-Forever"):format(s * 10 + i)) end
                later(1)
            end
            assert(waiting() == 20 and queued() == 20 and dropped(zero) == "", ("20 W before the first work frame: %d waiting, dropped %s"):format(waiting(), dropped(zero)))
            codes = 0
            W.SenderID = function(...) codes = codes + 1 return senderID(...) end
            local kept0 = lastKept(5)
            comes(row(1434, 0, 21, 3), "First21-Forever")
            W.SenderID = senderID
            assert(waiting() == 20 and queued() == 20 and dropped(zero) == "buffer 1",
                ("the 21st W before the first work frame: %d waiting (%d in line, %d in the buffer), dropped %s"):format(waiting(), queued(), R.Waiting(), dropped(zero)))
            assert(codes == 0 and lastKept(5) == kept0, "the 21st W: its sender's code was worked out, or something of it kept")
            -- (the look moves them into the buffer - 20 still, none lost, none more)
            look()
            assert(waiting() == 20 and R.Waiting() == 20 and queued() == 0 and dropped(zero) == "buffer 1",
                ("the 20 looked at: %d in the buffer, dropped %s"):format(R.Waiting(), dropped(zero)))
            -- b. with 20 in the buffer the next W never comes into the line
            later(1)
            comes(row(1434, 0, 22, 3), "First22-Forever")
            assert(queued() == 0 and waiting() == 20 and dropped(zero) == "buffer 2",
                ("a W with the buffer full: %d in line, %d waiting, dropped %s"):format(queued(), waiting(), dropped(zero)))
            -- c. the reason is the true one: with 20 waiting, a W from another channel, the guild or an origin not known
            -- is counted by where it came from; the own W back and a blocked player's W are counted nowhere; a P is no W
            -- - it waits and is looked at
            sync.blocked["Blocked-Forever"] = true
            come(row(1434, 0, 24, 3), "Trader-Forever", "CHANNEL", 5, "Trade")
            come(row(1434, 0, 24, 3), "Guildy-Forever", "GUILD")
            come(row(1434, 0, 24, 3), "Nowhere-Forever", "CHANNEL")
            comes(row(1434, 0, 24, 3), "Test Player-Forever")
            comes(row(1434, 0, 24, 3), "Blocked-Forever")
            sync.blocked["Blocked-Forever"] = nil
            assert(dropped(zero) == "buffer 2, other 2, unknown 1" and queued() == 0,
                ("with 20 waiting, W from elsewhere, the own, a blocked one: dropped %s, %d in line"):format(dropped(zero), queued()))
            local pings = h.pings
            comes("P", "Pinger-Forever")
            assert(queued() == 1 and inLine() == 0 and waiting() == 20, ("a P with 20 W waiting: %d in line, %d W waiting"):format(queued(), waiting()))
            look()
            assert(h.pings == pings + 1, "a P with 20 W waiting was not looked at")
            -- d. a place is free again when the work takes a W out of the buffer
            local guard = 0
            while R.Waiting() == 20 do
                R.Work(64)
                guard = guard + 1
                assert(guard < 100000, "test setup: the work takes nothing out of the buffer")
            end
            later(1)
            comes(row(1434, 0, 23, 3), "First23-Forever")
            assert(queued() == 1 and waiting() == 20 and dropped(zero) == "buffer 2, other 2, unknown 1",
                ("a place free again: %d in line, %d waiting, dropped %s"):format(queued(), waiting(), dropped(zero)))
            look()
            settle()
            assert(R.stats.taken == 21 and R.Read(1434, key(0, 23, 5)) and not R.Read(1434, key(0, 21, 5)) and not R.Read(1434, key(0, 22, 5)) and not R.Read(1434, key(0, 24, 5)),
                ("the 21 that had a place: %d taken in"):format(R.stats.taken))
            -- e. line and buffer together: 12 in the buffer, 8 in line - the 21st is dropped
            begin()
            zero = drops()
            for i = 1, 10 do comes(row(1434, 0, i, 3), ("Both%d-Forever"):format(i)) end
            later(1)
            for i = 11, 12 do comes(row(1434, 0, i, 3), ("Both%d-Forever"):format(i)) end
            look()
            for i = 13, 20 do comes(row(1434, 0, i, 3), ("Both%d-Forever"):format(i)) end
            assert(R.Waiting() == 12 and inLine() == 8 and dropped(zero) == "", ("12 in the buffer, 8 in line: %d / %d, dropped %s"):format(R.Waiting(), inLine(), dropped(zero)))
            later(1)
            comes(row(1434, 0, 21, 3), "Both21-Forever")
            assert(waiting() == 20 and dropped(zero) == "buffer 1", ("the 21st with 12 and 8 waiting: %d waiting, dropped %s"):format(waiting(), dropped(zero)))
            look()
            settle()
            assert(R.stats.taken == 20, "12 and 8: taken in " .. R.stats.taken)
            -- (the receiver itself takes no 21st either - R.Offer asked directly, past the line: its own check stays)
            begin()
            zero = drops()
            for i = 1, 21 do R.Offer(row(1434, 0, i, 3), id(("Direct%d-Forever"):format(i)), nil, frameT) end
            assert(R.Waiting() == 20 and dropped(zero) == "buffer 1", ("21 W offered to the receiver directly: %d waiting, dropped %s"):format(R.Waiting(), dropped(zero)))
            settle()
            assert(R.stats.taken == 20, "the 20 offered directly: taken in " .. R.stats.taken)
            -- f. the line's places are P's too: 20 P in line, a W finds no place (dropped as "buffer"), a 21st P is not
            -- looked at; the 20 are looked at in their order, and the line goes on after it was full
            begin()
            zero = drops()
            pings = h.pings
            for i = 1, 20 do comes("P", "Line" .. i .. "-Forever") end
            assert(queued() == 20 and inLine() == 0, ("20 P came: %d in line"):format(queued()))
            comes(row(1434, 0, 1, 3), "Over1-Forever")
            comes("P", "Over2-Forever")
            assert(queued() == 20 and dropped(zero) == "buffer 1", ("the line full: %d in line, dropped %s"):format(queued(), dropped(zero)))
            look()
            assert(h.pings == pings + 20 and queued() == 0, ("the 20 P: %d pings seen, %d in line"):format(h.pings - pings, queued()))
            for i = 1, 300 do
                later(0.2)
                comes(row(1434, 0, 2, 3), "Again" .. (i % 100) .. "-Forever")
                if i % 7 == 0 then
                    look()
                    settle()
                end
            end
            look()
            settle()
            assert(queued() == 0 and inLine() == 0 and R.stats.taken == 300 and dropped(zero) == "buffer 1",
                ("the line after it was full: %d in line, %d taken in, dropped %s"):format(queued(), R.stats.taken, dropped(zero)))

            -- 7. the reason is the true one with the window full too: ten W took the second's places - a W from another
            -- channel, the guild, an origin not known is counted by where it came from; the own W back, a blocked
            -- player's W and a P count nowhere; with Use and the collector off a W is "not wanted", not busy. And none
            -- of them takes a place in the window: after twelve rounds of them, ten W find the second free.
            begin()
            zero = drops()
            for i = 1, 10 do comes(row(1434, 0, i, 3), ("Full%d-Forever"):format(i)) end
            sync.blocked["Blocked-Forever"] = true
            come(row(1434, 1, 1, 3), "Trader-Forever", "CHANNEL", 5, "Trade")
            come(row(1434, 1, 1, 3), "Guildy-Forever", "GUILD")
            come(row(1434, 1, 1, 3), "Nowhere-Forever", "CHANNEL")
            comes(row(1434, 1, 1, 3), "Test Player-Forever")
            comes(row(1434, 1, 1, 3), "Blocked-Forever")
            comes("P", "Pinger-Forever")
            assert(dropped(zero) == "other 2, unknown 1" and queued() == 11, ("the window full, from elsewhere: dropped %s, %d in line"):format(dropped(zero), queued()))
            comes(row(1434, 1, 2, 3), "Full11-Forever")
            assert(dropped(zero) == "busy 1, other 2, unknown 1", "the window full, a W that may come: " .. dropped(zero))
            db.waysUseOff, db.waysShareOff = true, nil
            comes(row(1434, 1, 3, 3), "Full12-Forever")
            db.waysUseOff, db.waysShareOff = nil, true
            assert(dropped(zero) == "busy 1, other 2, unknown 1, unwanted 1" and queued() == 11, "the window full, a W not wanted: " .. dropped(zero))
            UnitFullName = function() end
            comes(row(1434, 1, 4, 3), "Full13-Forever")
            UnitFullName = function(u) if u == "player" then return "Test Player", "Forever" end end
            assert(dropped(zero) == "busy 1, identity 1, other 2, unknown 1, unwanted 1", "the window full, the own name not known: " .. dropped(zero))
            look()
            settle()
            begin()
            zero = drops()
            for i = 1, 12 do
                if i <= 5 then comes("P", "Pinger" .. i .. "-Forever") end
                comes(row(1434, 3, i, 1), "Test Player-Forever")
                come(row(1434, 3, i, 1), "Trade" .. i .. "-Forever", "CHANNEL", 5, "Trade")
                come(row(1434, 3, i, 1), "Guild" .. i .. "-Forever", "GUILD")
                come(row(1434, 3, i, 1), "Nowhere" .. i .. "-Forever", "CHANNEL")
                comes(row(1434, 3, i, 1), "Blocked-Forever")
                -- (0.2.5 a8: the 75 messages in three frames - more than 60 in one frame is a burst, see 11)
                if i == 6 then later(1 / 60) end
            end
            sync.blocked["Blocked-Forever"] = nil
            later(1 / 60)
            for i = 1, 10 do comes(row(1434, 4, i, 1), "After" .. i .. "-Forever") end
            assert(dropped(zero) == "other 24, unknown 12" and inLine() == 10 and queued() == 15,
                ("what takes no place in the window: dropped %s, %d W in line, %d in line"):format(dropped(zero), inLine(), (queued())))
            look()
            settle()
            assert(R.stats.taken == 10, "the ten after what takes no place: taken in " .. R.stats.taken)

            -- 8. the own P back: it is the own echo by its name when it comes - counted and told then (S.OnEcho; the
            -- ping itself is the sender's test "S4a-2: ping"), whatever waits: 20 W in the buffer, the line full of P
            begin()
            for s = 0, 1 do
                for i = 1, 10 do comes(row(1434, s, i, 3), ("Echo%d-Forever"):format(s * 10 + i)) end
                later(1)
            end
            look()
            for i = 1, 20 do comes("P", "EchoP" .. i .. "-Forever") end
            assert(R.Waiting() == 20 and queued() == 20, "test setup: 20 W in the buffer, 20 P in line")
            local echo, echoes, onEcho = h.echo, 0, S.OnEcho
            S.OnEcho = function(...) echoes = echoes + 1 return onEcho(...) end
            comes("P", "Test Player-Forever")
            S.OnEcho = onEcho
            assert(h.echo == echo + 1 and echoes == 1, ("the own echo with everything full: %d counted, %d told"):format(h.echo - echo, echoes))
            look()
            settle()

            -- 9. the work frame looks at what waits within its time: of 60 messages in one frame (40 W, 10 P, 10 W from
            -- another channel) 30 W are dropped as busy and the 10 from elsewhere counted when they come; 20 wait and
            -- are looked at a few frames later, the ten W taken in. A frame whose messages alone are foreseen to take
            -- its time looks at none.
            begin()
            zero = drops()
            for i = 1, 40 do comes(row(1434, 0, i, 3), "Flood" .. i .. "-Forever") end
            for i = 1, 10 do comes("P", "FloodP" .. i .. "-Forever") end
            for i = 1, 10 do come(row(1434, 0, 50, 3), "FloodT" .. i .. "-Forever", "CHANNEL", 5, "Trade") end
            assert(queued() == 20 and inLine() == 10 and dropped(zero) == "busy 30, other 10",
                ("60 messages came: %d in line, dropped %s"):format(queued(), dropped(zero)))
            local frames = 0
            repeat
                later(1 / 60)
                S.Frame()
                frames = frames + 1
            until (queued() <= 0 and R.stats.taken == 10) or frames == 200
            hold(frames < 200 and dropped(zero) == "busy 30, other 10", ("60 messages in a frame: %d frames, dropped %s, %d taken in"):format(
                frames, dropped(zero), R.stats.taken))
            begin()
            for i = 1, 200 do comes("P", "Many" .. i .. "-Forever") end
            later(1 / 60)
            S.Frame()
            hold(queued() == 20, ("200 messages in a frame: %d in line after its work frame"):format(queued()))
            later(1 / 60)
            S.Frame()
            hold(queued() >= 0 and queued() < 20, ("the frame after: %d in line"):format(queued()))
            look()

            -- 10. the own code, with a name that is not known as the own when the message comes (Sync.lua's question
            -- says no): the message waits as any other of the channel, and the look - which works out the code -
            -- finds the own echo: a P is counted and told as the echo, a W is kept as "self" and goes nowhere
            begin()
            zero = drops()
            local flags = ns.SyncSenderFlags
            ns.SyncSenderFlags = function() return false, false end
            echo, echoes = h.echo, 0
            S.OnEcho = function(...) echoes = echoes + 1 return onEcho(...) end
            comes("P", "Test Player-Forever")
            comes(row(1434, 0, 1, 3), "Test Player-Forever")
            ns.SyncSenderFlags = flags
            assert(queued() == 2 and h.echo == echo and echoes == 0, ("the own code under a name not known: %d in line, %d echoes"):format(queued(), h.echo - echo))
            look()
            S.OnEcho = onEcho
            settle()
            assert(h.echo == echo + 1 and echoes == 1 and R.stats.taken == 0 and R.Waiting() == 0 and dropped(zero) == "" and db.waysForeign == nil
                and R.Accounts() == 0 and lastKept(2) == "P:self W:self",
                ("the own code at the look: %d echoes, %d taken in, dropped %s, kept %s"):format(h.echo - echo, R.stats.taken, dropped(zero), lastKept(2)))

            -- 11. (0.2.5 a8, Codex' check of S4a-3 round 2, R2-M1) a burst: of the messages that come in one frame, those
            -- after the first R.LIMITS.burst (60) are dropped at once as "burst" - only counted: not told apart (no
            -- origin, no own name, no window, no account), nothing kept for /gcr ways heard, no place in line. The own
            -- P echo too, in a burst. In the next frame the same kind of message is taken as before, the own echo told
            -- at once; /gcr ways says how many a burst dropped.
            begin()
            zero = drops()
            local BURST = R.LIMITS.burst
            hold(BURST == 60, "test setup: the burst limit " .. tostring(BURST))
            for i = 1, 60 do come(row(1434, 5, i, 1), "Burst" .. i .. "-Forever", "CHANNEL", 5, "Trade") end
            assert(dropped(zero) == "other 60" and queued() == 0, "60 messages from another channel in a frame: dropped " .. dropped(zero))
            local last = S.heardLog[#S.heardLog]
            local origins, senderBlocked = 0, ns.SyncSenderBlocked
            ns.SyncSenderBlocked = function(...) origins = origins + 1 return senderBlocked(...) end
            comes(row(1434, 5, 61, 1), "BurstW-Forever")
            echo, echoes = h.echo, 0
            S.OnEcho = function(...) echoes = echoes + 1 return onEcho(...) end
            comes("P", "Test Player-Forever")
            ns.SyncSenderBlocked = senderBlocked
            assert(dropped(zero) == "burst 2, other 60" and queued() == 0 and S.heardLog[#S.heardLog] == last and origins == 0
                and h.echo == echo and echoes == 0,
                ("the 61st and 62nd in the frame: dropped %s, %d in line, kept anew %s, %d told apart, %d echoes"):format(dropped(zero),
                    queued(), tostring(S.heardLog[#S.heardLog] ~= last), origins, echoes))
            -- the next frame: as before
            later(1 / 60)
            comes(row(1434, 5, 62, 1), "BurstW-Forever")
            comes("P", "Test Player-Forever")
            S.OnEcho = onEcho
            assert(dropped(zero) == "burst 2, other 60" and queued() == 1 and inLine() == 1 and h.echo == echo + 1 and echoes == 1,
                ("the next frame: dropped %s, %d in line (%d W), %d echoes told"):format(dropped(zero), queued(), inLine(), echoes))
            local printed, print0 = {}, ns.Print
            ns.Print = function(t) printed[#printed + 1] = t end
            slash("ways")
            ns.Print = print0
            local want = (ns.L["Ways not looked at, more than %d in one frame: %d."]):format(60, R.dropped.burst)
            local said = false
            for _, l in ipairs(printed) do if l == want then said = true end end
            assert(said, "/gcr ways does not say the burst: " .. table.concat(printed, " / "))
            look()
            settle()

            -- 12. (0.2.5 a8, Codex' check of S4a-3 round 2, R2-N1) where a message came from is told before the own
            -- name: the number of GathercraftSync is 7, the own name not known (UnitFullName gives nothing) - a W from
            -- 5/Trade is "other", one without channel fields "unknown", one from 7/GathercraftSync "identity"; all three
            -- dropped, none waits
            begin()
            zero = drops()
            local unit = UnitFullName
            UnitFullName = function() end
            come(row(1434, 6, 1, 1), "NoSelf1-Forever", "CHANNEL", 5, "Trade")
            come(row(1434, 6, 2, 1), "NoSelf2-Forever", "CHANNEL")
            comes(row(1434, 6, 3, 1), "NoSelf3-Forever")
            UnitFullName = unit
            assert(dropped(zero) == "identity 1, other 1, unknown 1" and queued() == 0,
                ("the own name not known: dropped %s, %d in line"):format(dropped(zero), queued()))
            look()
            settle()
            assert(#bad == 0, table.concat(bad, "; "))
        end)
        sync.blocked["Blocked-Forever"] = nil
        S.Reset()
        if not okAll then error(errAll, 0) end
    elseif part == "frame" or part == "stock" or part == "tables" then
        -- (order nr. 13, F3 §5.4) WaysSync at most 0.5 ms in a frame all in all - what comes under the ways' prefix
        -- (S.Heard, as Sync.lua's handler calls it), the work frame (S.Frame: the receiver's work and the sender's) and
        -- the coordinator's tick (Sync.lua's real SendNext) in the same frame; the game's clock a frame on at each
        -- frame. Frame by frame by a fine clock, the most in one frame; 15 runs each, the JIT off (the game's Lua has
        -- none), the memory collected before each run and not during its frames. The frame's CPU time (the thread's
        -- own) is held to 0.5 ms, and the wall clock; a frame over it by the wall clock whose thread was off the CPU
        -- for 0.1 ms or more is counted apart with its numbers (the machine's other work). At rest: no garbage.
        -- (a7, R1-M2) Every cell is noted with three times apart, each the most in one frame of a run - the least, the
        -- median and the most of the 15 runs: the CPU time, the wall time counted (the frames not set apart) and the
        -- raw wall time (all frames). And with the work frame's own view, by its clock: the dearest single bite, and
        -- how late in the frame its work ended at the most.
        -- "stock" (F3 §13): the limit stock with the collector - 200,000 pieces with 8 codes each - measured: the saved
        -- data's size, the memory, the most work in one frame while it is looked through and while pieces come.
        local ffi = require("ffi")
        pcall(ffi.cdef, "int QueryPerformanceCounter(int64_t *); int QueryPerformanceFrequency(int64_t *);")
        pcall(ffi.cdef, "void *GetCurrentThread(void); int QueryThreadCycleTime(void *, uint64_t *);")
        local qc, cyc, me = ffi.new("int64_t[1]"), ffi.new("uint64_t[1]"), ffi.C.GetCurrentThread()
        ffi.C.QueryPerformanceFrequency(qc)
        local freq = tonumber(qc[0])
        local function Wall() ffi.C.QueryPerformanceCounter(qc) return tonumber(qc[0]) * 1000 / freq end
        local function Cycles() ffi.C.QueryThreadCycleTime(me, cyc) return tonumber(cyc[0]) end
        local perMs = 0
        for _ = 1, 10 do
            local w0, c0 = Wall(), Cycles()
            while Wall() - w0 < 20 do end
            local r = (Cycles() - c0) / (Wall() - w0)
            if r > perMs then perMs = r end
        end
        local keepMore = { clock = S.clock, paths = db.paths }
        local jitOn = jit and jit.status and jit.status()
        local ok, err = pcall(run, function()
            local function pack(cost, falls, day, n) return ((falls * 1024 + cost) * 256 + (n or 2)) * 16384 + day end
            -- the real coordinator: Sync.lua's send tick, as the mock's timer list has it (wrapped for /gcr perf: Sync.lua's
            -- own function is the wrapper's upvalue fn)
            local function fromSync(fn)
                local info = debug.getinfo(fn, "S")
                if info and info.source:find("[/\\]Sync%.lua$") then return true end
                for i = 1, 20 do
                    local name, v = debug.getupvalue(fn, i)
                    if not name then break end
                    if name == "fn" and type(v) == "function" then return fromSync(v) end
                end
                return false
            end
            local tick
            for _, t in ipairs(env.timers or {}) do
                if not t.cancelled and t.every == 1.2 and fromSync(t.fn) then tick = t.fn end
            end
            assert(tick, "test setup: Sync.lua's send tick not found")
            C_ChatInfo.SendAddonMessage = function() return 0 end
            -- (the JIT off for the frames that are measured, what it compiled before thrown away; on for the setups)
            local function interpreted(on)
                if not (jit and jit.off) then return end
                if on then
                    jit.off()
                    jit.flush()
                elseif jitOn then
                    jit.on()
                end
            end
            local frameT = GetTime()
            GetTime = function() return frameT end
            -- one frame: the messages that come in it (before the frame's own work, as the game hands them out), the work
            -- frame, the coordinator's tick - or (late) the messages after the work frame
            local late = false
            local cameMs = 0
            -- (the work frame's own clock, listened to: the times it read in this frame - the first when it began, one
            -- after every bite)
            local read, reads = {}, 0
            S.clock = function()
                local now = Wall()
                reads = reads + 1
                read[reads] = now
                return now
            end
            local listened = S.clock
            local biteMs, endMs = 0, 0
            local function frame(incoming)
                frameT = frameT + 1 / 60
                reads = 0
                local w0, c0 = Wall(), Cycles()
                if incoming and not late then
                    for i = 1, #incoming do
                        local m = incoming[i]
                        S.Heard(m[1], "CHANNEL", m[2], m[3] or 7, m[4] or "GathercraftSync")
                    end
                    -- (what the coming of the frame's messages took alone)
                    cameMs = (Cycles() - c0) / perMs
                end
                S.Frame()
                local framed = reads
                tick()
                if incoming and late then
                    for i = 1, #incoming do
                        local m = incoming[i]
                        S.Heard(m[1], "CHANNEL", m[2], m[3] or 7, m[4] or "GathercraftSync")
                    end
                end
                local wall, cpu = Wall() - w0, (Cycles() - c0) / perMs
                -- (the bites of the work frame, by its own clock; a bite during which the thread was off the CPU is
                -- the machine's, as the frame is: left out when the frame is set apart)
                if not (wall > 0.5 and wall - cpu >= 0.1) then
                    for i = 2, framed do
                        if read[i] - read[i - 1] > biteMs then biteMs = read[i] - read[i - 1] end
                    end
                    if framed >= 2 and read[framed] - read[1] > endMs then endMs = read[framed] - read[1] end
                end
                return wall, cpu
            end
            -- `runs` of a case: build() sets it up and returns what comes in which frame (a function of the frame's
            -- number, or nil); frames up to done()
            local function measure(name, build, frames, done, runs)
                runs = runs or 15
                local wallMax, rawMax, cpuMax, worst, worstWall, overC, overW = {}, {}, {}, 0, 0, 0, 0
                local off, offWall, offCpu = 0, 0, 0
                local lastFrames, framesLeast, framesMost = 0, math.huge, 0
                local came = {}
                biteMs, endMs = 0, 0
                for rep = 1, runs do
                    local incoming = build(rep)
                    local cameMost = 0
                    local zeroDrops = drops()
                    interpreted(true)
                    collectgarbage("collect")
                    collectgarbage("stop")
                    local wm, raw, cm, wOver, finished = 0, 0, 0, false, false
                    for f = 1, frames do
                        cameMs = 0
                        local wt, ct = frame(incoming and incoming(f))
                        if cameMs > cameMost then cameMost = cameMs end
                        if wt > raw then raw = wt end
                        if ct > cm then cm = ct end
                        if wt > 0.5 and wt - ct >= 0.1 then
                            -- (set apart: over by the wall clock, the thread off the CPU for 0.1 ms or more)
                            off = off + 1
                            if wt > offWall then offWall, offCpu = wt, ct end
                        else
                            if wt > wm then wm = wt end
                            if wt > 0.5 then
                                wOver = true
                                if wt > worstWall then worstWall = wt end
                            end
                        end
                        if done(f) then
                            finished, lastFrames = true, f
                            break
                        end
                    end
                    collectgarbage("restart")
                    interpreted(false)
                    assert(finished, ("%s: test setup: not done in %d frames (%d taken in, %d waiting, dropped: %s)"):format(name, frames,
                        R.stats.taken, R.Waiting(), dropped(zeroDrops)))
                    if lastFrames < framesLeast then framesLeast = lastFrames end
                    if lastFrames > framesMost then framesMost = lastFrames end
                    wallMax[rep], rawMax[rep], cpuMax[rep], came[rep] = wm, raw, cm, cameMost
                    if cm > worst then worst = cm end
                    if cm > 0.5 then overC = overC + 1 end
                    if wOver then overW = overW + 1 end
                end
                table.sort(wallMax)
                table.sort(rawMax)
                table.sort(cpuMax)
                table.sort(came)
                local mid = floor((runs + 1) / 2)
                -- (the most in one frame of a run, in ms: the least, the median and the most of the runs - the CPU time,
                -- the wall time counted, the raw wall time; the runs with a frame over 0.5 ms by the CPU time / by the
                -- wall time counted; the frames set apart, the thread off the CPU)
                -- (three lines: the mock cuts a note at a fixed length)
                note("MEASURE S4a-3 " .. part .. ": " .. name .. ":", ("CPU %.3f/%.3f/%.3f, wall counted %.3f/%.3f/%.3f, wall raw %.3f/%.3f/%.3f"):format(
                    cpuMax[1], cpuMax[mid], cpuMax[runs], wallMax[1], wallMax[mid], wallMax[runs], rawMax[1], rawMax[mid], rawMax[runs]))
                note("MEASURE S4a-3 " .. part .. ": " .. name .. ", over 0.5 ms:", ("%d/%d of %d runs (CPU / wall counted); set apart %d frames%s"):format(
                    overC, overW, runs, off, off > 0 and (", the most %.3f wall with %.3f CPU"):format(offWall, offCpu) or ""))
                note("MEASURE S4a-3 " .. part .. ": " .. name .. ", the work frame:", ("dearest bite %.3f, work ended at %.3f at the most; %d-%d frames"):format(
                    biteMs, endMs, framesLeast, framesMost))
                -- (came: what the coming of a frame's messages took alone, the most in a frame - the median of the runs)
                return { name = name, cpu = worst, wall = worstWall, overC = overC, overW = overW, frames = framesMost, came = came[mid],
                    bite = biteMs, ended = endMs }
            end
            local results = {}
            local function check()
                local bad = {}
                for _, r in ipairs(results) do
                    if r.overC > 0 or r.overW > 0 then
                        bad[#bad + 1] = ("%s: %d/%d runs over, the most %.3f / %.3f ms"):format(r.name, r.overC, r.overW, r.cpu, r.wall)
                    end
                end
                assert(#bad == 0, "a frame of WaysSync over 0.5 ms (CPU/wall) - " .. table.concat(bad, "; "))
            end
            -- ten messages of 240 steps from ten senders in the frames 1, 62, 123, ...: `seconds` times
            local serial = 0
            local function tenASecond(seconds, zoneOf, rowOf)
                local batches = {}
                for s = 1, seconds do
                    local list = {}
                    for i = 1, 10 do
                        serial = serial + 1
                        local n = (s - 1) * 10 + i
                        list[i] = { row(zoneOf(n), 0, rowOf(n), 240), ("Frame%d-Forever"):format(serial) }
                    end
                    batches[s] = list
                end
                -- (61 frames apart: 60 sixtieths of a second do not add up to a whole second for sure)
                return function(f)
                    if f % 61 == 1 then return batches[(f - 1) / 61 + 1] end
                end
            end
            local function begin()
                fresh()
                frameT = frameT + 120 -- (the ways' window and the senders' minutes of the run before are over)
                W.State()
            end

            if part == "frame" then
                -- 1. at rest, with a store: no garbage in 1,000 frames, and next to no time
                begin()
                for i = 0, 999 do R.Put(1434, key(i % 200, floor(i / 200), 5), 900 + i % 3, 100, true, today, false) end
                interpreted(true)
                for _ = 1, 50 do frame() end
                assert(R.Usable(), "test setup: at rest")
                -- (by the thread's own CPU time: a frame during which the machine did something else is not the code's)
                local most = 0
                for _ = 1, 200 do
                    local _, ct = frame()
                    if ct > most then most = ct end
                end
                -- (the fine clock of this test makes garbage itself: the frames counted for garbage run on the game's clock)
                S.clock = keepMore.clock
                collectgarbage("collect")
                collectgarbage("stop")
                local kb = collectgarbage("count")
                for _ = 1, 1000 do
                    frameT = frameT + 1 / 60
                    S.Frame()
                    tick()
                end
                local made = collectgarbage("count") - kb
                collectgarbage("restart")
                S.clock = listened
                interpreted(false)
                note("MEASURE S4a-3 frame: at rest, 1,000 pieces stored:", ("garbage in 1,000 frames %.2f KB, a frame at the most %.3f ms"):format(made, most))
                -- (as the sender's test holds it: less than 1 KB in 1,000 frames - nothing made frame by frame)
                assert(made < 1, ("garbage at rest: %.2f KB in 1,000 frames"):format(made))
                assert(most < 0.1, ("a frame at rest took %.3f ms"):format(most))

                -- 2. ten messages of 240 new pieces each in one frame, every second, three seconds: checked and taken in
                results[#results + 1] = measure("10 W x 240 steps in a frame, 3 s", function()
                    begin()
                    return tenASecond(3, function(n) return 1434 + floor((n - 1) / 15) end, function(n) return (n - 1) % 15 end)
                end, 400, function(f) return f > 123 and R.stats.taken == 30 end)
                assert(R.stats.new == 7200 and R.Count() == 7200, "test setup: the 30 messages' pieces")
                -- the same pieces again from other senders: every piece gets its second code
                results[#results + 1] = measure("10 W x 240, the pieces known", function()
                    begin()
                    for n = 1, 10 do
                        for x = 0, 239 do R.Put(1434, key(x, n, 5), 900, 100, true, today, false) end
                    end
                    return tenASecond(1, function() return 1434 end, function(n) return n end)
                end, 200, function() return R.stats.taken == 10 end)
                -- 3. a full zone (8,000 pieces with one code): ten messages of 240 new pieces - the order of the pieces to
                -- push out is made in bites, 2,400 pieces are pushed out
                results[#results + 1] = measure("10 W x 240 into a full zone", function()
                    begin()
                    for i = 0, 7999 do R.Put(1436, key(i % 200, floor(i / 200), 5), 900, 100, true, today - 1 - i % 40, false) end
                    return tenASecond(1, function() return 1436 end, function(n) return 40 + n end)
                end, 1500, function() return R.stats.taken == 10 end)
                assert(R.stats.evicted == 2400 and db.waysForeign[1436].n == 8000, "test setup: pushed out " .. R.stats.evicted)
                -- 4. the look through a store of 30,000 pieces, half of them expired - and ten messages coming meanwhile
                results[#results + 1] = measure("look through 30,000, 10 W coming", function()
                    begin()
                    for z = 0, 3 do
                        for i = 0, 7499 do
                            R.Put(1434 + z, key(i % 200, floor(i / 200), 5), 900, 100, true, today - (i % 2 == 0 and 91 or 5), false)
                        end
                    end
                    return tenASecond(1, function() return 1438 end, function(n) return n end)
                end, 3000, function() return R.Usable() and R.stats.taken == 10 end)
                assert(R.stats.expired == 15000, "test setup: expired " .. R.stats.expired)
                -- 5. a burst in one frame: 20 W from the public channel (10 take a place, 10 are dropped as busy), 5 P,
                -- 5 W from another channel - and a flood of 60: 40 W (10 take a place, 30 are dropped as busy), 10 P,
                -- 10 W from another channel. A message is only told apart when it comes (a7, R1-M1: where it came from,
                -- the own name, the ways' window - 30 of the 40 W never wait); the work frame looks at what waits within
                -- its time, the rest of it in the frames after. Both are held to the limit; the coming of the 60 alone
                -- is held to what the work frame foresees for it (60 x ARRIVE_MS - it keeps that much of its time free).
                local function burst(w, p, other)
                    begin()
                    local list = {}
                    for i = 1, w do
                        serial = serial + 1
                        list[#list + 1] = { row(1434, 0, i, 60), ("Flood%d-Forever"):format(serial) }
                    end
                    for i = 1, p do list[#list + 1] = { "P", ("Flood%d-Forever"):format(serial + i) } end
                    for i = 1, other do list[#list + 1] = { row(1434, 0, 50, 3), ("Elsewhere%d-Forever"):format(i), 5, "Trade" } end
                    return function(f)
                        if f == 1 then return list end
                    end
                end
                results[#results + 1] = measure("30 messages in a frame", function() return burst(20, 5, 5) end, 200,
                    function() return R.stats.taken == 10 and queued() <= 0 end)
                assert(R.dropped.busy == 10, "test setup: the burst")
                local flood = measure("60 messages in a frame", function() return burst(40, 10, 10) end, 200,
                    function() return R.stats.taken == 10 and queued() <= 0 end)
                results[#results + 1] = flood
                assert(R.dropped.busy == 30 and R.dropped.other == 10, "test setup: the flood")
                note("MEASURE S4a-3 frame: the coming of 60 messages alone:", ("%.3f ms (the median of the runs)"):format(flood.came))
                -- 6. the sender at work too: 500 pieces of its own in rest (in chains) to be made into messages and sent,
                -- and ten messages a second coming
                db.waysShareOff = nil
                db.waysShareNotices = { [ns.PlayerKey()] = time() - 700 }
                fire("PLAYER_LOGIN")
                frameT = frameT + 400
                local sent0
                results[#results + 1] = measure("sender at work too, 10 W x 240", function()
                    begin()
                    local e, rest = {}, {}
                    for y = 5, 6 do
                        for x = 0, 249 do
                            local k = key(x, y, 5)
                            e[k] = pack(100, 0, today - 5)
                            rest[#rest + 1] = k
                        end
                    end
                    table.sort(rest)
                    db.paths = { zones = { [1439] = { n = 500, e = e } } }
                    db.waysShared, db.waysDay = nil, nil
                    db.waysPass = { [1439] = { cut = today, cursor = -1, rest = rest } }
                    S.Reset()
                    sent0 = S.stats.sent
                    return tenASecond(1, function() return 1434 end, function(n) return n end)
                end, 3000, function() return S.stats.sent > sent0 and R.stats.taken == 10 end)
                db.waysShareOff = true
                db.paths = keepMore.paths
                db.waysPass, db.waysShared, db.waysDay = nil, nil, nil
                S.Reset()
                check()
                assert(flood.came <= 60 * S.ARRIVE_MS, ("the coming of 60 messages alone took %.3f ms, foreseen are %.3f"):format(flood.came, 60 * S.ARRIVE_MS))
                -- (0.2.5 a8, Codex' check of S4a-3 round 2, R2-M1: held to the limit now, as every cell) 240 messages in
                -- one frame: 160 W from the public channel, 40 P, 40 W from another channel. The first R.LIMITS.burst (60)
                -- are told apart as they come (10 W take a place, 50 are dropped as busy); the 180 after them are dropped
                -- at once as a burst, only counted
                local most = measure("240 messages in a frame", function() return burst(160, 40, 40) end, 400,
                    function() return R.stats.taken == 10 and queued() <= 0 end)
                results[#results + 1] = most
                assert(R.dropped.busy == 50 and R.dropped.other == 0 and (R.dropped.burst or 0) == 180,
                    ("240 messages in a frame: dropped busy %d, other %d, burst %s"):format(R.dropped.busy, R.dropped.other, tostring(R.dropped.burst)))
                assert(most.came <= 240 * S.ARRIVE_MS, ("the coming of 240 messages alone took %.3f ms, foreseen are %.3f"):format(most.came, 240 * S.ARRIVE_MS))
                note("MEASURE S4a-3 frame: the coming of 240 messages alone:", ("%.3f ms (the median of the runs)"):format(most.came))
                check()
                -- 7. (noted, not held to the limit: the game hands the messages out before the frames' own work) the ten
                -- messages after the work frame of their frame
                late = true
                local r = measure("(noted) 10 W after the work frame", function()
                    begin()
                    return tenASecond(1, function() return 1434 end, function(n) return n end)
                end, 200, function() return R.stats.taken == 10 end)
                late = false
                assert(r.cpu < 1, "the messages after the work frame: " .. r.cpu)
            elseif part == "tables" then
                -- (0.2.5 a6, after the S4a-3 report: "a full zone") The game puts a table in order all at once when a
                -- new key finds no room in it - a zone's 8,000 pieces in one table: tenths of a millisecond in one step,
                -- which no bite can be cut around (and the same when such a table grows). So no table of the foreign
                -- store, and none of the orders of pieces to push out, holds more than 1,024 entries - whatever the
                -- keys are - and the dearest single step stays small: at a full zone (every new piece pushes one out)
                -- and while a zone grows. A step is one report put into the store (R.Put: what a message's step does),
                -- timed by the thread's own CPU time, the JIT off, nothing collected meanwhile; held is the 3rd dearest
                -- of the steps (one step alone may be the machine's), noted the dearest.
                local MOST, STEP_MS = 1024, 0.05
                local function widest(t, seen)
                    seen = seen or {}
                    local most, n = 0, 0
                    for k, v in pairs(t) do
                        n = n + 1
                        -- (an order's z is its zone's record: the store's, looked at there)
                        if type(v) == "table" and k ~= "z" and not seen[v] then
                            seen[v] = true
                            local w = widest(v, seen)
                            if w > most then most = w end
                        end
                    end
                    return n > most and n or most
                end
                local DIRS = { 0, 1, 2, 3, 5, 6, 7, 8 }
                local PAIRS = { { 5, 2 }, { 7, 0 }, { 1, 3 } }
                -- the keys of a zone's pieces, by their pattern: piece i (from 0) of the lane (0: the stock; 1, 2: what
                -- comes at the limit)
                local patterns = {
                    { "rows", function(i, lane) return key(i % 250, lane * 100 + floor(i / 250), 5) end },
                    -- one column, all its 8 directions: the keys 9,216 apart (the same but for the direction by 256)
                    { "a column", function(i, lane) return key(7 + lane, floor(i / 8), DIRS[i % 8 + 1]) end },
                    -- every 256th field of the grid: the keys 2,304 apart
                    { "256 apart", function(i, lane) return PAIRS[lane + 1][floor(i / 4000) + 1] + 2304 * (i % 4000) end },
                }
                local bad = {}
                local function hold(ok, text)
                    if not ok then bad[#bad + 1] = text end
                end
                local orders = R.Orders or function() return {} end
                -- `count` steps, each timed: fn(i) is the step; returns the times in order, the dearest last
                local function timed(count, fn)
                    interpreted(true)
                    collectgarbage("collect")
                    collectgarbage("stop")
                    local times = {}
                    for i = 0, count - 1 do
                        local c0 = Cycles()
                        fn(i)
                        times[i + 1] = (Cycles() - c0) / perMs
                    end
                    collectgarbage("restart")
                    interpreted(false)
                    table.sort(times)
                    return times
                end
                local function report(name, times)
                    local n = #times
                    note("MEASURE S4a-3 tables: " .. name .. ":", ("a step: median %.4f ms, the 3rd dearest %.4f, the dearest %.4f (of %d)"):format(
                        times[floor((n + 1) / 2)], times[n - 2], times[n], n))
                    hold(times[n - 2] < STEP_MS, ("%s: the 3rd dearest step took %.3f ms"):format(name, times[n - 2]))
                end
                -- 1. a zone at the plain limit (8,000 pieces), by each pattern: 16,000 new pieces, each pushes one out
                for _, p in ipairs(patterns) do
                    local name, at = p[1], p[2]
                    begin()
                    for i = 0, 7999 do R.Put(1436, at(i, 0), 900, 100, true, today - 1 - i % 40, false) end
                    assert(R.Total() == 8000 and R.Count() == 8000, "test setup: 8,000 pieces, " .. name)
                    hold(widest(db.waysForeign) <= MOST, ("%s, 8,000 pieces: a table of the store holds %d entries"):format(name, widest(db.waysForeign)))
                    -- (the order of the pieces to push out is made with the first one that comes: not a step of these)
                    assert(R.Put(1436, at(0, 1), 901, 100, true, today, false) == "new", "test setup: the first piece at the limit")
                    local times = timed(15999, function(i)
                        local j = i + 1
                        R.Put(1436, at(j % 8000, 1 + floor(j / 8000)), 901, 100, true, today, false)
                    end)
                    assert(R.Total() == 8000 and R.Count() == 8000 and R.stats.evicted == 16000, ("test setup: %s, pushed out %d"):format(name, R.stats.evicted))
                    -- (what is left: 8,000 of the pieces of today - the older days went first, then (0.2.8-geteilt1) the
                    -- smallest mixed key, not the smallest key; the last one that came stays)
                    local old = 0
                    for i = 0, 7999 do if R.Read(1436, at(i, 0)) ~= nil then old = old + 1 end end
                    assert(old == 0 and R.Read(1436, at(7999, 2)) ~= nil, ("test setup: %s, what was pushed out (%d of the older days left)"):format(name, old))
                    hold(widest(db.waysForeign) <= MOST, ("%s, at the limit: a table of the store holds %d entries"):format(name, widest(db.waysForeign)))
                    hold(widest(orders()) <= MOST, ("%s, at the limit: a table of an order holds %d entries"):format(name, widest(orders())))
                    report("a full zone (8,000), " .. name, times)
                end
                -- 2. the collector: a zone growing from nothing to its limit (50,000 pieces), then 60,000 new pieces at
                -- the limit
                db.waysCollector = true
                begin()
                local at = patterns[1][2]
                local times = timed(50000, function(i) R.Put(1437, at(i, 0), 900, 100, true, today - 1 - i % 40, true) end)
                assert(R.Total() == 50000, "test setup: 50,000 pieces")
                hold(widest(db.waysForeign) <= MOST, ("the collector's zone, 50,000 pieces: a table of the store holds %d entries"):format(widest(db.waysForeign)))
                report("a zone growing to 50,000", times)
                assert(R.Put(1437, at(0, 3), 901, 100, true, today, true) == "new", "test setup: the first piece at the collector's limit")
                times = timed(59999, function(i) R.Put(1437, at(i + 1, 3), 901, 100, true, today, true) end)
                assert(R.Total() == 50000 and R.stats.evicted == 60000, "test setup: the collector's zone, pushed out " .. R.stats.evicted)
                hold(widest(db.waysForeign) <= MOST, ("the collector's zone, at the limit: a table of the store holds %d entries"):format(widest(db.waysForeign)))
                hold(widest(orders()) <= MOST, ("the collector's zone, at the limit: a table of an order holds %d entries"):format(widest(orders())))
                report("a full zone (50,000)", times)
                db.waysCollector = nil
                -- 3. a zone's multiplier is its own, by chance: 16 zones do not all get the same, and each is an odd
                -- number below 2^24 (dump() checks it, and every piece's part by it)
                begin()
                local seen, different = {}, 0
                for zone = 1434, 1439 do
                    for round = 1, 3 do
                        R.Put(zone, key(1, 1, 5), 900, 100, true, today, false)
                        local m = db.waysForeign[zone].m
                        if not seen[m] then seen[m], different = true, different + 1 end
                        if round < 3 then
                            dump()
                            db.waysForeign[zone] = nil
                            R.Reset()
                        end
                    end
                end
                dump()
                hold(different >= 9, ("18 zones made got %d different multipliers"):format(different))
                assert(#bad == 0, table.concat(bad, "; "))
            else
                -- the saved data as the game writes it: one line a value
                local bytes, lines
                local function size(v, depth)
                    for k, x in pairs(v) do
                        local head = depth + (type(k) == "number" and #("[" .. k .. "] = ") or #('["' .. k .. '"] = '))
                        if type(x) == "table" then
                            bytes, lines = bytes + head + 2, lines + 2 -- ("{" and "},")
                            bytes = bytes + depth + 3
                            size(x, depth + 1)
                        else
                            local text = type(x) == "string" and ('"' .. x .. '"') or ("%.14g"):format(x)
                            bytes, lines = bytes + head + #text + 2, lines + 1
                            assert(type(x) == "number" or not x:find("[^%w%-_]"), "a text in the store that is no list of codes")
                        end
                    end
                end
                -- (for comparison: the plain limit - 30,000 pieces, 4 zones of 7,500, with 2 codes each)
                begin()
                collectgarbage("collect")
                local kb0 = collectgarbage("count")
                for z = 0, 3 do
                    for i = 0, 7499 do
                        local k = key(i % 250, floor(i / 250), 5)
                        R.Put(1434 + z, k, 1000000 + (i * 31 + z) % 2000, 100 + (i % 4) * 50, i % 3 == 0, today - i % 80, false)
                        R.Put(1434 + z, k, 2000000 + (i * 17 + z) % 2000, 100, false, today - i % 80, false)
                    end
                end
                collectgarbage("collect")
                local kbPlain = collectgarbage("count") - kb0
                assert(R.Count() == 30000 and #R.Read(1434, key(3, 3, 5)).ids == 2, "test setup: the plain limit stock")
                bytes, lines = 0, 0
                size(db.waysForeign, 1)
                note("MEASURE S4a-3 stock: 30,000 pieces x 2 codes:", ("saved data about %.1f MB in %d lines, memory %.1f MB"):format(
                    bytes / 1048576, lines, kbPlain / 1024))
                -- the limit stock with the collector: 200,000 pieces (4 zones of 50,000) with 8 codes each
                db.waysCollector = true
                begin()
                collectgarbage("collect")
                kb0 = collectgarbage("count")
                for z = 0, 3 do
                    for i = 0, 49999 do
                        local k = key(i % 250, floor(i / 250), 5)
                        for c = 1, 8 do
                            R.Put(1434 + z, k, 1000000 + ((i * 31 + c * 977 + z) % 2000) * 8 + c, 100 + (i % 4) * 50, i % 3 == 0, today - i % 80, true)
                        end
                    end
                end
                collectgarbage("collect")
                local kb = collectgarbage("count") - kb0
                assert(R.Count() == 200000 and R.Total() == 200000 and #R.Read(1434, key(3, 3, 5)).ids == 8, "test setup: the limit stock")
                bytes, lines = 0, 0
                size(db.waysForeign, 1)
                note("MEASURE S4a-3 stock: 200,000 pieces x 8 codes:", ("saved data about %.1f MB in %d lines, memory %.1f MB"):format(
                    bytes / 1048576, lines, kb / 1024))
                -- the look through it (every piece; none expires), frame by frame - 15 times: a new session of the
                -- receiver each time (the store has to be looked through again)
                frameT = frameT + 120
                today = today + 1
                local r = measure("look through 200,000", function()
                    R.Reset()
                    frameT = frameT + 120
                    return nil
                end, 60000, function() return R.Usable() end)
                results[#results + 1] = r
                assert(R.stats.expired == 0 and R.Count() == 200000, "test setup: the look through the limit stock took a piece")
                -- a new session with the store looked through (not measured), the orders of the pieces to push out not made
                local function session()
                    R.Reset()
                    frameT = frameT + 120
                    W.State()
                    local guard = 0
                    while not R.Usable() do
                        R.Work(64)
                        guard = guard + 1
                        assert(guard < 10000000, "test setup: the look through the store never ends")
                    end
                end
                -- ten messages of 240 new pieces into the full store: the orders of the pieces to push out are made (every
                -- zone's, 200,000 pieces looked at) - no piece has one code only, so the new pieces are dropped
                local round = 0
                results[#results + 1] = measure("10 W x 240 into the full store", function()
                    session()
                    round = round + 1
                    return tenASecond(1, function() return 1438 end, function(n) return n end)
                end, 60000, function() return R.stats.taken == 10 end)
                assert(R.stats.full == 2400 and R.Count() == 200000, "test setup: the full store took a piece")
                -- the same with 3,000 pieces of one code among them: 2,400 of them are pushed out, the oldest first (in
                -- the runs after the first: the 600 left and the 2,400 that came the run before - 3,000 again)
                local z = db.waysForeign[1434]
                for i = 0, 2999 do
                    local k = key(i % 250, floor(i / 250), 5)
                    put(z.e, z, k, nil)
                    put(z.i, z, k, nil)
                    z.n = z.n - 1
                end
                R.Reset()
                for i = 0, 2999 do R.Put(1434, key(i % 250, 300 + floor(i / 250), 5), 777, 100, true, today - 3 - i % 50, true) end
                assert(R.Count() == 200000, "test setup: the limit stock with pieces of one code")
                round = 0
                results[#results + 1] = measure("10 W x 240, 2,400 pushed out", function()
                    session()
                    round = round + 1
                    -- (new pieces every run: two zones, two halves of the grid, four blocks of rows)
                    local q = floor(round / 2)
                    local zone, x0, y0 = 1438 + round % 2, (q % 2) * 256, 1 + floor(q / 2) * 10
                    local list = {}
                    for i = 1, 10 do
                        serial = serial + 1
                        list[i] = { row(zone, x0, y0 + i, 240), ("Frame%d-Forever"):format(serial) }
                    end
                    return function(f)
                        if f == 1 then return list end
                    end
                end, 120000, function() return R.stats.taken == 10 end)
                assert(R.stats.evicted == 2400 and R.stats.full == 0 and R.Count() == 200000 and R.Total() == 200000,
                    ("test setup: %d pushed out, %d not stored"):format(R.stats.evicted, R.stats.full))
                check()
                note("MEASURE S4a-3 stock: frames needed:", ("look through %d, 10 W into the full store %d, with 2,400 pushed out %d"):format(
                    results[1].frames, results[2].frames, results[3].frames))
            end
        end)
        collectgarbage("restart")
        if jitOn and jit.on then jit.on() end
        S.clock = keepMore.clock
        db.paths = keepMore.paths
        S.Reset()
        if not ok then error(err, 0) end
    elseif part == "fair" or part == "own" or part == "fit" or part == "waves" or part == "spread" or part == "ridden" or part == "bites" or part == "wait" then
        -- (0.2.8-geteilt1, Sven 04.12.2026: stage 1 of Opus 2's concept "geteilte Wege") Which piece goes at the limits:
        -- the pieces you have yourself first (class 0: your own piece of the same key, or your own way back over the
        -- edge), then by day; between the zones, at the same, the zone with the most pieces of one code (the smallest
        -- zone before: in the live test of 04.12.2026 zones with small numbers kept almost nothing), then the smallest
        -- zone; in the zone the mixed key. A piece with two codes never goes. Own ways here are set for each case (the
        -- world has none; it gives the ones of before back).
        local function ownPaths(zones)
            local t, total = {}, 0
            for zone, e in pairs(zones) do
                local n = 0
                for _ in pairs(e) do n = n + 1 end
                t[zone] = { n = n, e = e }
                total = total + n
            end
            db.paths = { off = true, hinted = true, zones = t, total = total }
        end
        -- your own piece as Paths.lua saves it: ridden `count` times, `falls` of them with a fall, the cost 100
        local function ownValue(count, falls) return ((falls * 1024 + 100) * 256 + count) * 16384 + today end
        run(function()
            local LIM = R.LIMITS
            assert(LIM.zone == 8000 and LIM.total == 60000, "the limits are not stage 1's: " .. LIM.zone .. ", " .. LIM.total)
            local function n(zone) local z = db.waysForeign and db.waysForeign[zone] return z and z.n or 0 end
            -- the zone's pieces with one code and with two or more
            local function counts(zone)
                local z = db.waysForeign and db.waysForeign[zone]
                local one, two = 0, 0
                if z then
                    for _, t in pairs(z.e) do
                        for k in pairs(t) do
                            if #R.Read(zone, k).ids == 1 then one = one + 1 else two = two + 1 end
                        end
                    end
                end
                return one, two
            end
            local function send(text, who)
                local zero = drops()
                event(text, who)
                settle()
                assert(dropped(zero) == "", "test setup: dropped " .. dropped(zero))
            end
            local function geteilt()
                printed = {}
                slash("ways")
                local want = L["Shared ways reported by one character only: %d. You have %d of the shared ways yourself (they are pushed out first). At the limits: %d pushed out (%d of them yours), %d not stored."]
                for _, l in ipairs(printed) do
                    local pat = want:gsub("%%d", "\001"):gsub("[%(%)%.%-%?%[%]%+%*%^%$%%]", "%%%0"):gsub("\001", "(%%d+)")
                    local a, b, c, d, e = l:match("^" .. pat .. "$")
                    if a then return { tonumber(a), tonumber(b), tonumber(c), tonumber(d), tonumber(e) } end
                end
                return { "no line of the pieces of one code in /gcr ways: " .. table.concat(printed, " / ") }
            end
            -- the line as text: "a, b, c, d, e" - or what is missing
            local function said(l) return table.concat(l, ", ") end

            if part == "fair" then
                -- 1. two zones, a small and a large number, 50 pieces of one code each, the store full (100); 200 new pieces,
                -- the zones in turn: both keep their half all the way (the smaller one lost all of its before)
                LIM.zone, LIM.total = 1000, 100
                fresh()
                for i = 0, 49 do
                    R.Put(1434, key(i, 1, 5), 900, 100, true, today, false)
                    R.Put(1439, key(i, 1, 5), 900, 100, true, today, false)
                end
                local worst = 0
                for i = 0, 199 do
                    local zone = i % 2 == 0 and 1434 or 1439
                    assert(R.Put(zone, key(i % 100, 2 + floor(i / 100), 5), 901, 100, true, today, false) == "new", "test setup: a new piece")
                    local d = math.abs(n(1434) - n(1439))
                    if d > worst then worst = d end
                end
                assert(n(1434) + n(1439) == 100 and R.stats.evicted == 200 and worst <= 2 and math.abs(n(1434) - n(1439)) <= 2,
                    ("in turn: 1434 keeps %d, 1439 keeps %d (the widest gap on the way %d)"):format(n(1434), n(1439), worst))
                -- 2. not in turn: 1434 gets three of every four new pieces - the busy zone pushes out its own, 1439 keeps its half
                fresh()
                for i = 0, 49 do
                    R.Put(1434, key(i, 1, 5), 900, 100, true, today, false)
                    R.Put(1439, key(i, 1, 5), 900, 100, true, today, false)
                end
                worst = 0
                for i = 0, 199 do
                    local zone = i % 4 == 3 and 1439 or 1434
                    R.Put(zone, key(i % 100, 2 + floor(i / 100), 5), 901, 100, true, today, false)
                    local d = math.abs(n(1434) - n(1439))
                    if d > worst then worst = d end
                end
                assert(n(1434) + n(1439) == 100 and worst <= 2, ("three to one: 1434 keeps %d, 1439 keeps %d (the widest gap %d)"):format(n(1434), n(1439), worst))
                -- 3. the same through the messages: four of 10 new pieces, the zones in turn
                fresh()
                for i = 0, 49 do
                    R.Put(1434, key(i, 1, 5), 900, 100, true, today, false)
                    R.Put(1439, key(i, 1, 5), 900, 100, true, today, false)
                end
                advance(1.01)
                for m = 1, 4 do send(row(m % 2 == 1 and 1434 or 1439, 0, 10 + m, 10), ("Fair%d-Forever"):format(m)) end
                assert(R.stats.taken == 4 and R.stats.new == 40 and R.stats.evicted == 40 and n(1434) + n(1439) == 100
                    and math.abs(n(1434) - n(1439)) <= 2, ("four messages in turn: 1434 keeps %d, 1439 keeps %d"):format(n(1434), n(1439)))
                -- 4. the day before goes first, in any zone: 1439 has 10 pieces of the day before, 1434 90 of today - the 10 go
                -- first; then the zone with the most pieces of one code
                fresh()
                for i = 0, 9 do R.Put(1439, key(i, 1, 5), 900, 100, true, today - 1, false) end
                for i = 0, 89 do R.Put(1434, key(i % 50, 1 + floor(i / 50), 5), 900, 100, true, today, false) end
                for i = 0, 9 do R.Put(1436, key(i, 1, 5), 901, 100, true, today, false) end
                assert(n(1439) == 0 and n(1434) == 90 and n(1436) == 10, ("the day before first: 1439 %d, 1434 %d"):format(n(1439), n(1434)))
                R.Put(1436, key(20, 1, 5), 901, 100, true, today, false)
                assert(n(1434) == 89 and n(1436) == 11, "then the zone with the most pieces of one code: 1434 " .. n(1434))
                -- 5. the count of pieces with one code after the look of a new day took expired ones out: 1434 has 40 of
                -- a day 90 days back and 20 of today, 1439 41 of today - one pushed out (the orders are made: 1434 counts
                -- 59); a day later the look takes 1434's 39 old ones; at the limit then the zone with more is 1439 (41
                -- against 20), not 1434 by the count of before
                LIM.zone, LIM.total = 1000, 100
                fresh()
                for i = 0, 39 do R.Put(1434, key(i, 1, 5), 900, 100, true, today - 90, false) end
                for i = 0, 19 do R.Put(1434, key(i, 2, 5), 900, 100, true, today, false) end
                for i = 0, 40 do R.Put(1439, key(i, 1, 5), 900, 100, true, today, false) end
                assert(n(1434) == 59 and n(1439) == 41 and R.stats.evicted == 1, ("test setup: one old one out: 1434 %d, 1439 %d"):format(n(1434), n(1439)))
                today = today + 1
                settle()
                assert(R.stats.expired == 39 and n(1434) == 20 and n(1439) == 41, ("test setup: the look of the next day: %d expired, 1434 %d"):format(R.stats.expired, n(1434)))
                LIM.total = 61
                R.Put(1436, key(1, 1, 5), 901, 100, true, today, false)
                assert(n(1434) == 20 and n(1439) == 40, ("after the look: the zone with more pieces of one code (1439) gives: 1434 %d, 1439 %d"):format(n(1434), n(1439)))
            elseif part == "own" then
                -- your own ways: in 1434 the same keys (x 0-9, row 5, going east; ridden once without a fall); in 1435 the
                -- way back over the edge (the piece east of it, going west): x 0-4 without a fall, x 5-6 a sure fall (twice,
                -- a fall each time: no way back - not yours), x 7 an unsure fall (once, with a fall: a way back - yours)
                local e34, e35 = {}, {}
                for x = 0, 9 do e34[key(x, 5, 5)] = ownValue(1, 0) end
                for x = 0, 4 do e35[key(x + 1, 5, 3)] = ownValue(1, 0) end
                for x = 5, 6 do e35[key(x + 1, 5, 3)] = ownValue(2, 2) end
                e35[key(8, 5, 3)] = ownValue(1, 1)
                ownPaths({ [1434] = e34, [1435] = e35 })
                -- 1. a piece of yours is taken in and kept while there is room (smart sharing asks how many others have it)
                fresh()
                advance(1.01)
                send(row(1434, 0, 5, 10), "Own1-Forever")
                assert(R.stats.new == 10 and n(1434) == 10, "pieces of yours were not taken in: " .. n(1434))
                local line1 = geteilt() -- (checked at the end: the order first)
                -- 2. the store full (30): 1436 10 pieces of another of 5 days ago; 1434 6 of yours of one code (x 0-5) and
                -- 2 of two codes (x 6-7); 1435 8 of one code (x 0-4 and 7 yours, x 5-6 not), 1437 4 of two codes. 12 new
                -- pieces push out the 12 of yours with one code first - although the 10 of another are older; then the oldest
                LIM.zone, LIM.total = 1000, 30
                fresh()
                for x = 0, 9 do R.Put(1436, key(x, 1, 5), 900, 100, true, today - 5, false) end
                for x = 0, 7 do
                    R.Put(1434, key(x, 5, 5), 900, 100, true, today, false)
                    if x >= 6 then R.Put(1434, key(x, 5, 5), 901, 100, true, today, false) end
                    R.Put(1435, key(x, 5, 5), 900, 100, true, today, false)
                end
                for x = 0, 3 do
                    R.Put(1437, key(x, 1, 5), 900, 100, true, today, false)
                    R.Put(1437, key(x, 1, 5), 901, 100, true, today, false)
                end
                assert(R.Count() == 30, "test setup: 30 pieces")
                advance(1.01)
                send(row(1438, 0, 1, 12), "Own2-Forever")
                local gone = {}
                for x = 0, 7 do
                    if not R.Read(1434, key(x, 5, 5)) then gone[#gone + 1] = "1434/" .. x end
                    if not R.Read(1435, key(x, 5, 5)) then gone[#gone + 1] = "1435/" .. x end
                end
                for x = 0, 9 do if not R.Read(1436, key(x, 1, 5)) then gone[#gone + 1] = "1436/" .. x end end
                table.sort(gone)
                assert(table.concat(gone, " ") == "1434/0 1434/1 1434/2 1434/3 1434/4 1434/5 1435/0 1435/1 1435/2 1435/3 1435/4 1435/7"
                    and R.stats.evicted == 12 and R.stats.evictedOwn == 12 and n(1438) == 12,
                    "the 12 pushed out: " .. table.concat(gone, " ") .. " (yours " .. tostring(R.stats.evictedOwn) .. ")")
                local line2 = geteilt()
                -- the next one: no piece of yours with one code is left - the oldest day, 1436's
                send(row(1439, 0, 1, 1), "Own3-Forever")
                assert(n(1436) == 9 and R.stats.evicted == 13 and R.stats.evictedOwn == 12 and R.Read(1434, key(6, 5, 5)) and R.Read(1434, key(7, 5, 5))
                    and R.Read(1435, key(5, 5, 5)) and R.Read(1435, key(6, 5, 5)), "then the oldest of another: " .. dump())
                -- 3. a piece that is not yours any more goes as another's: two of yours (today), the store full (4) with one
                -- of another of the day before; one goes as yours; your ways gone, the next is the other's of the day before
                LIM.total = 4
                ownPaths({ [1434] = { [key(1, 5, 5)] = ownValue(1, 0), [key(2, 5, 5)] = ownValue(1, 0) } })
                fresh()
                R.Put(1434, key(1, 5, 5), 900, 100, true, today, false)
                R.Put(1434, key(2, 5, 5), 900, 100, true, today, false)
                R.Put(1435, key(1, 1, 5), 900, 100, true, today - 1, false)
                R.Put(1435, key(2, 1, 5), 900, 100, true, today, false)
                R.Put(1436, key(1, 1, 5), 901, 100, true, today, false)
                assert(R.stats.evictedOwn == 1 and n(1434) == 1 and R.Read(1435, key(1, 1, 5)), "test setup: one of yours went first")
                ownPaths({})
                R.Put(1436, key(2, 1, 5), 901, 100, true, today, false)
                assert(R.stats.evictedOwn == 1 and n(1434) == 1 and not R.Read(1435, key(1, 1, 5)),
                    "a piece no longer yours went before an older one of another: " .. dump())
                -- 4. /gcr ways (the lines of case 1 and 2): of one code, yours, pushed out, of them yours, not stored
                assert(said(line1) == "10, 10, 0, 0, 0", "/gcr ways, ten of yours taken in: " .. said(line1))
                assert(said(line2) == "24, 2, 12, 12, 0", "/gcr ways, twelve of yours pushed out: " .. said(line2))
            elseif part == "fit" then
                -- (the protection of the pieces with two codes stays: stage 2 of the concept is a step of its own)
                -- 1. the store full of pieces with two codes - yours and another's, old ones too: every new piece is dropped
                ownPaths({ [1434] = (function() local e = {} for x = 0, 19 do e[key(x, 1, 5)] = ownValue(1, 0) end return e end)() })
                LIM.zone, LIM.total = 1000, 40
                fresh()
                for x = 0, 19 do
                    for _, zone in ipairs({ 1434, 1435 }) do
                        local d = today - (zone == 1435 and 80 or 0)
                        R.Put(zone, key(x, 1, 5), 900, 100, true, d, false)
                        R.Put(zone, key(x, 1, 5), 901, 100, true, d, false)
                    end
                end
                local before = dump()
                advance(1.01)
                send(row(1436, 0, 1, 5), "Fit1-Forever")
                send(row(1434, 0, 2, 5), "Fit2-Forever")
                assert(dump() == before and R.stats.full == 10 and R.stats.evicted == 0, "a piece with two codes went: " .. R.stats.evicted)
                -- 2. 5,000 random reports in 6 zones at small limits, some of yours: every piece that had two codes is
                -- still there, all the time
                ownPaths({ [1434] = (function() local e = {} for x = 0, 7 do e[key(x, 1, 5)] = ownValue(1, 0) end return e end)() })
                LIM.zone, LIM.total = 9, 30
                fresh()
                local two, nTwo = {}, 0
                local day = today - 60
                for op = 1, 5000 do
                    if rnd(100) == 0 and day < today then day = day + 1 end
                    local zone, k = 1434 + rnd(6), key(rnd(16), 1 + rnd(2), 5)
                    R.Put(zone, k, 1000 + rnd(5), 100, true, day, false)
                    local p = R.Read(zone, k)
                    if p and #p.ids >= 2 and not two[zone * 16777216 + k] then
                        two[zone * 16777216 + k], nTwo = true, nTwo + 1
                    end
                    if op % 50 == 0 then
                        for zk in pairs(two) do
                            assert(R.Read(floor(zk / 16777216), zk % 16777216), ("report %d: a piece with two codes went"):format(op))
                        end
                    end
                end
                assert(nTwo >= 20 and R.stats.evicted > 300, ("test setup: %d with two codes, %d pushed out"):format(nTwo, R.stats.evicted))
                -- 3. the real limit: 60,000 pieces (half of them with two codes) in 8 zones, then 2,000 new ones in messages:
                -- each pushes out one of one code, every piece with two codes stays
                ownPaths({})
                LIM.zone, LIM.total = 8000, 60000
                fresh()
                for z = 0, 7 do
                    for i = 0, 7499 do
                        local k = key(i % 200, floor(i / 200), 5)
                        R.Put(1411 + z, k, 900, 100, true, today - 1 - i % 20, false)
                        if i % 2 == 0 then R.Put(1411 + z, k, 901, 100, true, today - 1 - i % 20, false) end
                    end
                end
                local pieces, capable = R.Count()
                assert(pieces == 60000 and capable == 30000, "test setup: 60,000 pieces, 30,000 with two codes")
                advance(1.01)
                for m = 0, 8 do
                    send(row(1434 + m % 4, 0, 1 + floor(m / 4), m < 8 and 240 or 80), ("Full%d-Forever"):format(m))
                    advance(1.01)
                end
                pieces, capable = R.Count()
                assert(pieces == 60000 and capable == 30000 and R.stats.new == 2000 and R.stats.evicted == 2000 and R.Total() == 60000,
                    ("60,000 and 2,000 new: %d pieces, %d with two codes, %d new, %d pushed out"):format(pieces, capable, R.stats.new, R.stats.evicted))
            elseif part == "waves" then
                -- The three waves of the concept (02-Uebergabe/2026-12-04_claude-code_konzept_geteilte-wege.md): the store
                -- of 30,000 pieces as Sven's saved data had it on 04.12.2026 17:14 - per zone only the counts: pieces with
                -- two codes or more (of them yours), with one code (of them yours); all of one code of the same day - and
                -- the limit of all at 30,000 as then. Each wave: new pieces (of another) into one zone. The counts after each
                -- wave against a model of its own (counts only: at the same day the class and the zones' counts decide).
                -- Before (the smallest zone first, nothing yours first) the second wave kept 1 of its 2,000 pieces.
                local SHAPE = {
                    { 1411, 1145, 413, 1141, 49 }, { 1412, 1365, 223, 648, 50 }, { 1413, 3173, 144, 2756, 29 }, { 1416, 321, 0, 0, 0 },
                    { 1417, 1176, 24, 834, 42 }, { 1418, 944, 452, 111, 35 }, { 1419, 213, 0, 0, 0 }, { 1420, 581, 45, 12, 2 },
                    { 1421, 195, 53, 0, 0 }, { 1422, 292, 0, 0, 0 }, { 1423, 62, 0, 1102, 0 }, { 1424, 634, 151, 0, 0 },
                    { 1425, 1650, 1033, 0, 0 }, { 1426, 6, 0, 0, 0 }, { 1427, 89, 48, 1004, 103 }, { 1428, 84, 54, 577, 241 },
                    { 1431, 16, 9, 113, 11 }, { 1432, 35, 0, 569, 4 }, { 1434, 1002, 305, 7, 1 }, { 1435, 42, 22, 0, 0 },
                    { 1436, 32, 4, 0, 0 }, { 1437, 130, 0, 125, 0 }, { 1440, 305, 110, 0, 0 }, { 1441, 387, 34, 32, 17 },
                    { 1442, 112, 26, 48, 0 }, { 1443, 280, 150, 478, 207 }, { 1444, 184, 159, 398, 206 }, { 1445, 25, 17, 350, 73 },
                    { 1446, 287, 179, 838, 290 }, { 1447, 26, 6, 0, 0 }, { 1448, 33, 31, 0, 0 }, { 1449, 93, 49, 0, 0 },
                    { 1452, 90, 46, 0, 0 }, { 1454, 485, 396, 21, 8 }, { 1456, 169, 120, 0, 0 }, { 1458, 336, 252, 30, 26 },
                    { 2482, 619, 27, 228, 0 }, { 2548, 233, 65, 1727, 460 },
                }
                LIM.zone, LIM.total = 8000, 30000
                local own, model = {}, {}
                for _, r in ipairs(SHAPE) do
                    local e = {}
                    for i = 0, r[3] - 1 do e[key(i % 500, floor(i / 500), 5)] = ownValue(1, 0) end
                    for i = r[2], r[2] + r[5] - 1 do e[key(i % 500, floor(i / 500), 5)] = ownValue(1, 0) end
                    own[r[1]] = e
                end
                ownPaths(own)
                fresh()
                local all = 0
                for _, r in ipairs(SHAPE) do
                    local zone, fit, one = r[1], r[2], r[4]
                    for i = 0, fit + one - 1 do
                        local k = key(i % 500, floor(i / 500), 5)
                        R.Put(zone, k, 900, 100, true, i < fit and today - 1 or today, false)
                        if i < fit then R.Put(zone, k, 901, 100, true, today - 1, false) end
                    end
                    -- (the model: pieces with two codes, of one code yours, of one code another's)
                    model[zone] = { fit = fit, own = r[5], other = one - r[5] }
                    all = all + fit + one
                end
                assert(all == 30000 and R.Count() == 30000, "test setup: the store of 30,000")
                local function modelPut(zone)
                    local m = model[zone]
                    if not m then
                        m = { fit = 0, own = 0, other = 0 }
                        model[zone] = m
                    end
                    local function take(z) if z.own > 0 then z.own = z.own - 1 else z.other = z.other - 1 end end
                    if m.fit + m.own + m.other >= 8000 then
                        if m.own + m.other == 0 then return end
                        take(m)
                    else
                        local sum = 0
                        for _, z in pairs(model) do sum = sum + z.fit + z.own + z.other end
                        if sum >= 30000 then
                            local anyOwn = false
                            for _, z in pairs(model) do if z.own > 0 then anyOwn = true end end
                            local best, bestId
                            for id, z in pairs(model) do
                                if (anyOwn and z.own > 0) or (not anyOwn and z.other > 0) then
                                    local o = z.own + z.other
                                    if not best or o > best.own + best.other or (o == best.own + best.other and id < bestId) then best, bestId = z, id end
                                end
                            end
                            if not best then return end
                            take(best)
                        end
                    end
                    m.other = m.other + 1
                end
                local function stored(zone)
                    local z = db.waysForeign[zone]
                    local fit, mine, other = 0, 0, 0
                    if z then
                        for _, t in pairs(z.e) do
                            for k in pairs(t) do
                                if #R.Read(zone, k).ids >= 2 then fit = fit + 1 elseif own[zone] and own[zone][k] then mine = mine + 1 else other = other + 1 end
                            end
                        end
                    end
                    return fit, mine, other
                end
                local WAVES = { { 2548, 2000 }, { 1411, 2000 }, { 1446, 3000 } }
                for w, wave in ipairs(WAVES) do
                    local zone, count = wave[1], wave[2]
                    local before = model[zone].other
                    for i = 0, count - 1 do
                        modelPut(zone)
                        local k = key(i % 500, 300 + 10 * w + floor(i / 500), 5)
                        R.Put(zone, k, 910 + w, 100, true, today, false)
                    end
                    local bad = {}
                    for id, m in pairs(model) do
                        local fit, mine, other = stored(id)
                        if fit ~= m.fit or mine ~= m.own or other ~= m.other then
                            bad[#bad + 1] = ("%d: %d/%d/%d (model %d/%d/%d)"):format(id, fit, mine, other, m.fit, m.own, m.other)
                        end
                    end
                    table.sort(bad)
                    local _, mine, other = stored(zone)
                    local kept = other - before
                    note(("MEASURE geteilt1 waves: wave %d, %d new pieces into %d:"):format(w, count, zone),
                        ("kept %d of them; the zone %d of one code (%d yours); pushed out in all %d, %d of them yours"):format(
                            kept, mine + other, mine, R.stats.evicted, R.stats.evictedOwn or 0))
                    assert(#bad == 0, ("wave %d into %d: %d zone(s) not as the model: %s"):format(w, zone, #bad, table.concat(bad, "; ", 1, math.min(#bad, 6))))
                    assert(R.Count() == 30000, "wave " .. w .. ": the store is not 30,000")
                end
                -- (the second wave: 1411 keeps a fair share - before 1 of 2,000)
                local _, _, other = stored(1411)
                assert(other >= 1000, "the second wave: 1411 keeps " .. other .. " pieces of another")
                for id, m in pairs(model) do
                    local fit = stored(id)
                    assert(fit == m.fit, "a piece with two codes went in " .. id)
                end
            elseif part == "spread" then
                -- The pieces that stay at a full zone do not gather in a few of the store's parts: a zone of 8,000 pieces
                -- of one code, then 24,000 new ones (each pushes one out) - in three patterns of keys. With the part's
                -- number as the order (key * m) the pieces left would lie in the last third of the parts, some hundred in
                -- one; the mixed key spreads them (8,000 in 256 parts: about 31 a part)
                local MOST = 100
                local function widest(z)
                    local w = 0
                    for _, t in pairs(z.e) do
                        local c = 0
                        for _ in pairs(t) do c = c + 1 end
                        if c > w then w = c end
                    end
                    return w
                end
                local patterns = {
                    { "rows", function(i) return key(i % 250, floor(i / 250), 5) end },
                    { "a column", function(i) return key(7 + floor(i / 8 / 1000), floor(i / 8) % 1000, ({ 0, 1, 2, 3, 5, 6, 7, 8 })[i % 8 + 1]) end },
                    { "256 apart", function(i) return 9 * (256 * i % 1048576 + floor(256 * i / 1048576)) + 5 end },
                }
                for _, p in ipairs(patterns) do
                    fresh()
                    for i = 0, 31999 do R.Put(1436, p[2](i), 900, 100, true, today, false) end
                    local z = db.waysForeign[1436]
                    note("MEASURE geteilt1 spread:", ("%s: 8,000 kept of 32,000, the widest part %d"):format(p[1], widest(z)))
                    assert(z.n == 8000 and R.stats.evicted == 24000, ("test setup, %s: %d pieces, %d pushed out"):format(p[1], z.n, R.stats.evicted))
                    assert(widest(z) <= MOST, ("%s: a part of the store holds %d pieces"):format(p[1], widest(z)))
                end
            elseif part == "wait" then
                -- (0.2.8-geteilt3, Codex' R2-H1 of 04.12.2026) While the orders of the pieces to push out are made anew -
                -- here after /gcr paths clear yes, 60,000 in the store - the messages waiting behind that work are not too
                -- old by it. Codex' cases through the real work frame: S.Heard (as Sync.lua's handler calls it) and S.Frame,
                -- the game's clock a frame on at each frame. The work frame's clock is a model of the game's, the same on
                -- every machine: a bite of the receiver 0.35 us for each unit it reports and 2 us more, a message looked at
                -- in line 20 us (the sender has nothing to do here) - measured in LuaJIT's interpreter with Codex' case on
                -- this machine: 0.20-0.27 us a unit; the game's Lua 5.1 is slower. Each time anew: 40 zones of 1,500 pieces,
                -- each yours and reported by one other the day before; two messages make the orders; your ways cleared.
                -- 1. Two senders with a W of one step each, at once, 10 frames a second: both are stored.
                -- 2. 16 senders with one W of 240 steps each, a row of 1434 each - 6 at once, 10 two seconds later - 20
                -- frames a second: all 16 are stored. Nothing is dropped; the first and the last piece of each are read back.
                -- 3. A message that waits more than 30 s behind other work (no order made then) still goes as too old.
                local ZONES = {}
                for z = 1434, 1473 do ZONES[#ZONES + 1] = z end
                local grid = ns.PathsGrid
                ns.PathsGrid = function(zone) if zone >= 1434 and zone <= 1473 then return 512, 64 end return grid(zone) end
                local keepClock, keepTime, keepWork, keepLook = S.clock, GetTime, R.Work, S.Look
                local ok, err = pcall(function()
                    local frameT, cut, watch, heavy
                    -- the store as Codex had it, your ways cleared; then the game's clock and the work frame's are the model's
                    local function cleared()
                        GetTime, S.clock, R.Work, S.Look = keepTime, keepClock, keepWork, keepLook
                        LIM.zone, LIM.total = 8000, 60000
                        local own = {}
                        for _, z in ipairs(ZONES) do
                            local e = {}
                            for i = 0, 1499 do e[key(i % 500, floor(i / 500), 5)] = ownValue(1, 0) end
                            own[z] = e
                        end
                        ownPaths(own)
                        fresh()
                        for _, z in ipairs(ZONES) do
                            for i = 0, 1499 do R.Put(z, key(i % 500, floor(i / 500), 5), 900, 100, true, today - 1, false) end
                        end
                        advance(1.01)
                        send(row(1435, 0, 40, 1), "WaitA-Forever")
                        advance(1.01)
                        send(row(1436, 0, 40, 1), "WaitB-Forever")
                        assert(R.Total() == 60000 and R.stats.evicted == 2 and R.stats.evictedOwn == 2, "test setup: two of yours went")
                        advance(1.01)
                        slash("paths clear yes")
                        frameT = GetTime()
                        GetTime = function() return frameT end
                        local clock = 0
                        S.clock = function() return clock end
                        R.Work = function(budget)
                            -- (cases 5 and 6: the test's own account of the time, before and after each bite)
                            if watch then watch(true) end
                            local used = keepWork(budget)
                            if watch then watch(false) end
                            clock = clock + used * 0.00035 + 0.002
                            -- (case 4: the frame ends after the bite that brought the state to pause in)
                            if cut and cut() then clock = clock + 1 end
                            return used
                        end
                        S.Look = function(most)
                            local n = keepLook(most)
                            clock = clock + n * 0.02
                            -- (cases 5 and 6: a dear look - the frame's time is gone, no bite of the work after it)
                            if heavy and n > 0 then clock = clock + 1 end
                            return n
                        end
                    end
                    local function heard(text, who) S.Heard(text, "CHANNEL", who, 7, "GathercraftSync") end
                    -- the messages { frame it comes in, its text, the sender, the zone, its first and last piece }, `fps` frames
                    -- a second, until each is taken in or dropped; then: each one's two pieces read back with its sender's code
                    local function drive(name, fps, list)
                        local zero, taken = drops(), R.stats.taken
                        local last, seen, at = 0, {}, {}
                        for _, m in ipairs(list) do if m[1] > last then last = m[1] end end
                        local frames = 0
                        while true do
                            frames = frames + 1
                            assert(frames <= 300 * fps, name .. ": the messages are not done after 300 s")
                            frameT = frameT + 1 / fps
                            for j, m in ipairs(list) do
                                if m[1] == frames then
                                    heard(m[2], m[3])
                                    at[j] = frameT
                                end
                            end
                            S.Frame()
                            for j, m in ipairs(list) do
                                if at[j] and not seen[j] and R.Read(m[4], m[5]) then seen[j] = frameT end
                            end
                            local n = R.stats.taken - taken
                            for k, v in pairs(R.dropped) do n = n + v - (zero[k] or 0) end
                            if frames >= last and n >= #list then break end
                        end
                        local most, stored, missing = 0, 0, {}
                        for j, m in ipairs(list) do
                            local p, q = R.Read(m[4], m[5]), R.Read(m[4], m[6])
                            local mine = false
                            if p and q then
                                for _, c in ipairs(p.ids) do if c == id(m[3]) then mine = true end end
                            end
                            if mine then stored = stored + 1 else missing[#missing + 1] = j end
                            if seen[j] and seen[j] - at[j] > most then most = seen[j] - at[j] end
                        end
                        note("MEASURE geteilt3 wait:", ("%s: %d of %d stored after %.1f s (%d frames), the longest wait %.1f s, dropped: %s"):format(
                            name, stored, #list, frames / fps, frames, most, dropped(zero) == "" and "nothing" or dropped(zero)))
                        assert(stored == #list and dropped(zero) == "", ("%s: %d of %d stored (missing %s), dropped: %s"):format(name, stored,
                            #list, table.concat(missing, ","), dropped(zero)))
                    end
                    -- 1. two, 10 frames a second
                    cleared()
                    drive("two at 10 frames a second", 10, {
                        { 1, row(1434, 0, 50, 1), "WaitTwo1-Forever", 1434, key(0, 50, 5), key(0, 50, 5) },
                        { 1, row(1437, 0, 50, 1), "WaitTwo2-Forever", 1437, key(0, 50, 5), key(0, 50, 5) },
                    })
                    -- 2. sixteen, 20 frames a second
                    cleared()
                    local list = {}
                    for i = 1, 16 do
                        list[i] = { i <= 6 and 1 or 41, row(1434, 0, 19 + i, 240), ("Wait%02d-Forever"):format(i), 1434, key(0, 19 + i, 5), key(239, 19 + i, 5) }
                    end
                    drive("16 at 20 frames a second", 20, list)
                    -- 3. two messages in one frame; the second waits while the first is taken in - then 31 s without a frame
                    -- (a pause of the game): the second is too old, the first is stored
                    local zero2 = drops()
                    frameT = frameT + 2
                    heard(row(1435, 0, 50, 240), "WaitOld1-Forever")
                    heard(row(1435, 0, 51, 240), "WaitOld2-Forever")
                    S.Frame()
                    assert(R.Job() ~= nil and R.Waiting() == 1, "test setup: the first is taken in, the second waits")
                    frameT = frameT + 31
                    local guard = 0
                    repeat
                        frameT = frameT + 0.05
                        S.Frame()
                        guard = guard + 1
                        assert(guard < 6000, "the two messages are not done")
                    until R.Job() == nil and R.Waiting() == 0
                    assert(dropped(zero2) == "old 1" and R.Read(1435, key(0, 50, 5)) and not R.Read(1435, key(0, 51, 5)),
                        "31 s behind another's work: not too old - dropped: " .. dropped(zero2))
                    -- 4. (0.2.8-geteilt4, Codex' R3-H1 of 05.12.2026) The rest of the 30 s is for the work's frames, not for a
                    -- break of them: 31 s without a frame (the game paused) age the messages waiting also while the
                    -- message being taken in waits for the order. Codex' pair, each time anew: a W of one step, then one
                    -- of 240 new steps from another sender; the frames run (20 a second) until the first is taken in -
                    -- a. and does not wait for the order yet, b. and waits for it - then 31 s without a frame, then
                    -- frames until all is done. In both: the first is stored, the second goes as too old, one piece
                    -- that was there before is pushed out (by the first's step), all others are read back.
                    local function goneBefore()
                        local gone = 0
                        for _, z in ipairs(ZONES) do
                            for i = 0, 1499 do
                                if not R.Read(z, key(i % 500, floor(i / 500), 5)) then gone = gone + 1 end
                            end
                        end
                        return gone
                    end
                    local function paused(name, waiting)
                        cleared()
                        local zero, evicted, gone0 = drops(), R.stats.evicted, goneBefore()
                        heard(row(1434, 0, 60, 1), "PauseOne-Forever")
                        heard(row(1437, 0, 61, 240), "PauseTwo-Forever")
                        cut = function() return R.Job() ~= nil and R.Holding() == waiting end
                        local guard = 0
                        repeat
                            frameT = frameT + 0.05
                            S.Frame()
                            guard = guard + 1
                            assert(guard < 6000 and (guard == 1 or R.Job() or R.Waiting() > 0), name .. ": the frame to pause in never came")
                        until cut()
                        cut = nil
                        local job = R.Job()
                        assert(job.id == id("PauseOne-Forever") and R.Waiting() == 1, ("%s: test setup: the first is taken in, the second waits - job of %s (first %s), %d waiting, frame %d"):format(name, tostring(job.id), tostring(id("PauseOne-Forever")), R.Waiting(), guard))
                        frameT = frameT + 31
                        guard = 0
                        repeat
                            frameT = frameT + 0.05
                            S.Frame()
                            guard = guard + 1
                            assert(guard < 6000, name .. ": the two messages are not done")
                        until R.Job() == nil and R.Waiting() == 0
                        local gone = goneBefore() - gone0
                        local first, last = R.Read(1434, key(0, 60, 5)), R.Read(1437, key(239, 61, 5))
                        note("MEASURE geteilt4 pause:", ("%s: first %s, second's last piece %s, dropped: %s, pushed out %d, gone of those before %d"):format(
                            name, first and "stored" or "missing", last and "stored" or "missing", dropped(zero) == "" and "nothing" or dropped(zero),
                            R.stats.evicted - evicted, gone))
                        assert(first and not last and dropped(zero) == "old 1" and R.stats.evicted - evicted == 1 and gone == 1,
                            ("%s: 31 s without a frame are not the work's time - first %s, second %s, dropped: %s, pushed out %d, gone %d"):format(
                                name, first and "stored" or "missing", last and "stored" or "missing", dropped(zero), R.stats.evicted - evicted, gone))
                    end
                    paused("a. the pause before the first waits", false)
                    paused("b. the pause while the first waits", true)
                    -- 5./6. (0.2.8-geteilt5, Codex' R4-H1 of 05.12.2026; Sven 06.12.2026) The time model of the buffer, told
                    -- by the test on its own: a message's age is the time since the frame it came in, less the credited
                    -- time since then. Credited is only the span from one bite of the message being taken in, while it
                    -- waits for the order, to its next bite, when that comes within 1 s; a message gets the part of each
                    -- such span after it came. The account here watches the bites (R.Work) and the buffer from outside:
                    -- the spans, each message's time of coming and of its look, and what the look gave.
                    local function account()
                        local o = { spans = {}, list = {}, head = 1, waitAt = nil }
                        local before
                        function o.heard(text, who)
                            heard(text, who)
                            o.list[#o.list + 1] = { who = who, at = GetTime(), during = R.Job() ~= nil and R.Holding() }
                        end
                        function o.age(m, now)
                            local c = 0
                            for _, s in ipairs(o.spans) do
                                local a, b = math.max(s[1], m.at), math.min(s[2], now)
                                if b > a then c = c + b - a end
                            end
                            return now - m.at - c, c
                        end
                        o.watch = function(pre)
                            local now = GetTime()
                            if pre then
                                if o.waitAt and now - o.waitAt > 0 and now - o.waitAt <= 1 then
                                    o.spans[#o.spans + 1] = { o.waitAt, now }
                                end
                                before = { waiting = R.Waiting(), old = R.dropped.old or 0 }
                                return
                            end
                            o.waitAt = (R.Job() ~= nil and R.Holding()) and now or nil
                            if R.Waiting() < before.waiting then
                                local m = o.list[o.head]
                                o.head = o.head + 1
                                m.look = now
                                m.age, m.credit = o.age(m, now)
                                if (R.dropped.old or 0) > before.old then
                                    m.got = "old"
                                elseif R.Job() and R.Job().id == id(m.who) then
                                    m.got = "kept"
                                else
                                    m.got = "?"
                                end
                            end
                        end
                        return o
                    end
                    -- 5. Codex' R4-H1: the first W (one step) waits for the order; d s after that bite the second (240 new
                    -- steps) comes in a frame whose look takes all its time (no bite after it); then P s without a frame;
                    -- then frames, 100 a second, until all is done. Codex' rows: 0.20 s + 29.90 s and 0.10 s + 29.95 s
                    -- (stored: the time since it came, less the work since, is under 30 s), 0 + 29.90 s (the control),
                    -- 0.20 s + 31.00 s (too old). The second's 240 pieces are read back with its sender's code.
                    -- And the other side of the model: a message gets only the part of the work after it came - e./f. the
                    -- second comes after 8 s of the order's work (frames 20 a second), in a frame with a bite after its
                    -- look, then 30.30 s (too old: the 8 s before it are not its) or 29.70 s without a frame (stored);
                    -- g./h. the same, but the frames go on until the first is taken in (the order made), and the pause
                    -- comes then, before the second's look - no bite between them.
                    local function late(name, d, P, want, work, done)
                        cleared()
                        local o = account()
                        watch = o.watch
                        local zero = drops()
                        o.heard(row(1434, 0, 62, 1), "LateOne-Forever")
                        cut = function() return R.Job() ~= nil and R.Holding() end
                        local guard = 0
                        repeat
                            frameT = frameT + 0.05
                            S.Frame()
                            guard = guard + 1
                            assert(guard < 6000, name .. ": test setup: the first never waited")
                        until cut()
                        cut = nil
                        if work then
                            local t0 = frameT
                            while frameT < t0 + work do
                                frameT = frameT + 0.05
                                S.Frame()
                            end
                            assert(R.Job() and R.Holding(), name .. ": test setup: the order is still being made")
                        end
                        frameT = frameT + d
                        heavy = not work
                        o.heard(row(1437, 0, 63, 240), "LateTwo-Forever")
                        S.Frame()
                        heavy = false
                        assert(R.Job() and R.Job().id == id("LateOne-Forever") and R.Waiting() == 1 and R.Holding(),
                            name .. ": test setup: the second waits, the first waits for the order")
                        if done then
                            cut = function() return R.Job() == nil and R.Waiting() == 1 end
                            guard = 0
                            repeat
                                frameT = frameT + 0.05
                                S.Frame()
                                guard = guard + 1
                                assert(guard < 6000, name .. ": test setup: the first is never taken in")
                            until cut()
                            cut = nil
                        end
                        frameT = frameT + P
                        -- (after the pause 100 frames a second: the frames before the second's look that are not
                        -- credited - one or two, by the turn of the receiver and the sender in the frame - add 0.02 s
                        -- at the most)
                        guard = 0
                        repeat
                            frameT = frameT + 0.01
                            S.Frame()
                            guard = guard + 1
                            assert(guard < 6000, name .. ": the two messages are not done")
                        until R.Job() == nil and R.Waiting() == 0
                        watch = nil
                        local mine = 0
                        for i = 0, 239 do
                            local p = R.Read(1437, key(i, 63, 5))
                            if p then
                                for _, c in ipairs(p.ids) do if c == id("LateTwo-Forever") then mine = mine + 1 end end
                            end
                        end
                        local m = o.list[2]
                        note("MEASURE geteilt5 late:", ("%s: at its look %.2f s since it came, %.2f s of it credited: age %.2f s - %d of 240 stored, dropped: %s"):format(
                            name, m.look - m.at, m.credit, m.age, mine, dropped(zero) == "" and "nothing" or dropped(zero)))
                        assert((m.age < 30) == (want == "stored"), ("%s: test setup: the account's age %.3f s does not fit the case"):format(name, m.age))
                        if want == "stored" then
                            assert(mine == 240 and dropped(zero) == "", ("%s: its age %.2f s is under 30 s - %d of 240 stored, dropped: %s"):format(
                                name, m.age, mine, dropped(zero)))
                        else
                            assert(mine == 0 and dropped(zero) == "old 1", ("%s: its age %.2f s is over 30 s - %d of 240 stored, dropped: %s"):format(
                                name, m.age, mine, dropped(zero)))
                        end
                    end
                    local red = {}
                    for _, c in ipairs({
                        { "a. 0.20 s after the bite, 29.90 s without a frame", 0.2, 29.9, "stored" },
                        { "b. 0.10 s after the bite, 29.95 s without a frame", 0.1, 29.95, "stored" },
                        { "c. at the bite, 29.90 s without a frame (control)", 0, 29.9, "stored" },
                        { "d. 0.20 s after the bite, 31.00 s without a frame", 0.2, 31, "old" },
                        { "e. after 8 s of the work, 30.30 s without a frame", 0.05, 30.3, "old", 8 },
                        { "f. after 8 s of the work, 29.70 s without a frame", 0.05, 29.7, "stored", 8 },
                        { "g. after 8 s of the work, the first taken in, 30.30 s", 0.05, 30.3, "old", 8, true },
                        { "h. after 8 s of the work, the first taken in, 29.70 s", 0.05, 29.7, "stored", 8, true },
                    }) do
                        local ok5, err5 = pcall(late, c[1], c[2], c[3], c[4], c[5], c[6])
                        watch, heavy, cut = nil, false, nil
                        if not ok5 then red[#red + 1] = tostring(err5):gsub("^.-:%d+: ", "") end
                    end
                    -- 6. Random runs, fixed seeds: 3 to 8 messages (one step, or 1 to 240 new steps; each of another sender)
                    -- come at random frames - close together, spread, or far apart (some after the order is made). The
                    -- frames: mostly 16-50 ms apart, seldom 50 ms to 1.5 s (around the 1 s), more seldom a pause of 1.5 to
                    -- 31.5 s. Where a message comes: the frame before it often a hitch (0.1-1 s), its look often takes the
                    -- frame's whole time, and after it often a pause near the 30 s (29-30.5 s) or of 1.5-20 s. The first
                    -- message makes the order; the others come before, while and after it is made. The rule, message by
                    -- message, at its look: an age by the account under 30 s is never too old (so never one that came less
                    -- than 30 s ago); an age over 30 s is too old.
                    local SEEDS = 500
                    local sum = { msgs = 0, kept = 0, old = 0, credited = 0, near = 0, saved = 0, young = 0, during = 0 }
                    local bad = {}
                    for s = 1, SEEDS do
                        local x = s * 7919 + 13
                        local function r(n)
                            x = (x * 1103515245 + 12345) % 2147483648
                            return floor(x / 65536) % n
                        end
                        local function span(lo, hi) return (lo + r(hi - lo + 1)) / 1000 end -- (ms to s)
                        cleared()
                        local o = account()
                        watch = o.watch
                        local zero = drops()
                        local n = 3 + r(6)
                        local spread = ({ 10, 60, 250 })[1 + r(3)]
                        local sent, frames, nextAt, after = 0, 0, 1, false
                        while true do
                            frames = frames + 1
                            assert(frames < 60000, ("random seed %d: not done after 60,000 frames"):format(s))
                            local arrive = sent < n and frames >= nextAt
                            local g = r(100)
                            if after then
                                -- (the frame after a message came)
                                if g < 25 then frameT = frameT + span(29000, 30500)
                                elseif g < 33 then frameT = frameT + span(1500, 20000)
                                else frameT = frameT + span(16, 50) end
                            elseif arrive and g < 50 then
                                frameT = frameT + span(100, 1000)
                            elseif g < 95 or r(10) > 0 then
                                frameT = frameT + span(16, 50)
                            elseif g < 99 then
                                frameT = frameT + span(50, 1500)
                            else
                                frameT = frameT + span(1500, 31500)
                            end
                            heavy = r(100) < (arrive and 60 or 3)
                            after = false
                            if arrive then
                                sent, after = sent + 1, true
                                nextAt = frames + 1 + r(spread)
                                local steps = r(2) == 0 and 1 or 1 + r(240)
                                o.heard(row(ZONES[1 + r(#ZONES)], 0, 10 + sent, steps), ("Rand%03dx%d-Forever"):format(s, sent))
                            end
                            S.Frame()
                            heavy = false
                            if sent == n and R.Job() == nil and R.Waiting() == 0 and queued() == 0 then break end
                        end
                        watch = nil
                        local d = dropped(zero)
                        -- (only too old: else the account's order of the looks is not the buffer's)
                        assert(d == "" or d:match("^old %d+$"), ("random seed %d: dropped %s"):format(s, d))
                        for j, m in ipairs(o.list) do
                            sum.msgs = sum.msgs + 1
                            local why
                            if not m.got or m.got == "?" then
                                why = "its look not seen"
                            elseif m.age > 30 + 1e-6 and m.got ~= "old" then
                                why = "over 30 s and taken in"
                            elseif m.age < 30 - 1e-6 and m.got ~= "kept" then
                                why = "under 30 s and too old"
                            end
                            if why then
                                bad[#bad + 1] = ("seed %d message %d: %s - %.2f s since it came, %.2f s credited, age %.3f s"):format(
                                    s, j, why, (m.look or 0) - m.at, m.credit or 0, m.age or -1)
                            end
                            if m.got == "kept" then sum.kept = sum.kept + 1 elseif m.got == "old" then sum.old = sum.old + 1 end
                            if m.look and m.look - m.at < 30 then sum.young = sum.young + 1 end
                            if (m.credit or 0) > 0 then sum.credited = sum.credited + 1 end
                            if m.age and math.abs(m.age - 30) < 1 then sum.near = sum.near + 1 end
                            if m.got == "kept" and m.look - m.at > 30 then sum.saved = sum.saved + 1 end
                            if m.during then sum.during = sum.during + 1 end
                        end
                    end
                    note("MEASURE geteilt5 random:", ("%d seeds, %d messages: %d taken in, %d too old, %d against the rule"):format(SEEDS, sum.msgs, sum.kept, sum.old, #bad))
                    note("MEASURE geteilt5 random:", ("%d came while the work waited for the order, %d had credited time"):format(sum.during, sum.credited))
                    note("MEASURE geteilt5 random:", ("%d looked at under 30 s after they came, %d taken in over 30 s after"):format(sum.young, sum.saved))
                    note("MEASURE geteilt5 random:", ("%d within 1 s of the 30 s"):format(sum.near))
                    if #bad > 0 then
                        red[#red + 1] = ("random runs: %d of %d messages against the rule - %s"):format(#bad, sum.msgs, table.concat(bad, "; ", 1, math.min(#bad, 4)))
                    end
                    assert(#red == 0, table.concat(red, " || "))
                    assert(sum.old > 0 and sum.saved > 0 and sum.near > 0, "test setup: the random runs did not reach the cases (too old, taken in by credited time, near 30 s)")
                end)
                S.clock, GetTime, R.Work, S.Look = keepClock, keepTime, keepWork, keepLook
                ns.PathsGrid = grid
                if not ok then error(err, 0) end
            elseif part == "ridden" then
                -- (0.2.8-geteilt2, Codex' B1 of 04.12.2026) A piece of another that you ride yourself later is yours from
                -- then on - also while the zone's order stands: at the next push-out it goes before an older piece known
                -- only from another (that one would be lost; yours stays in your own ways). The same key and your way
                -- back over it (the piece the other way). The real ride, the real recording (Paths.lua): in 1412, east
                -- from square 100 - your pieces x 100-104 going east
                local grid = ns.PathsGrid
                ns.PathsGrid = function(zone) if zone == 1412 then return 512, 64 end return grid(zone) end
                local P = env.PathsWorld()
                local ok, err = pcall(function()
                    local function ride(y)
                        P.Start(100, y)
                        P.Go(1, 0, 150)
                        for tx = 100, 104 do assert(P.Piece(tx, y, 1, 0) == 1, ("test setup: your piece %d,%d going east"):format(tx, y)) end
                    end
                    local function has(k) return R.Read(1412, k) ~= nil end
                    -- 1. six places in the zone: three of another of the day before (row 60), of today F (the piece you
                    -- ride later), G (your way back later: from 104 going west) and C with two codes; one more pushes out
                    -- one of the day before (the order is made). Then you ride - and the next two push out F and G, not the
                    -- two of the day before; the next one then one of those
                    LIM.zone, LIM.total = 6, 1000
                    fresh()
                    for x = 0, 2 do R.Put(1412, key(x, 60, 5), 900, 100, true, today - 1, false) end
                    local F, G, C = key(102, 50, 5), key(104, 50, 3), key(101, 50, 5)
                    R.Put(1412, F, 901, 100, true, today, false)
                    R.Put(1412, G, 901, 100, true, today, false)
                    R.Put(1412, C, 900, 100, true, today, false)
                    R.Put(1412, C, 901, 100, true, today, false)
                    local function old() local c = 0 for x = 0, 2 do if has(key(x, 60, 5)) then c = c + 1 end end return c end
                    R.Put(1412, key(0, 61, 5), 902, 100, true, today, false)
                    assert(n(1412) == 6 and R.stats.evicted == 1 and old() == 2 and has(F) and has(G), "test setup: one of the day before went")
                    ride(50)
                    R.Put(1412, key(1, 61, 5), 902, 100, true, today, false)
                    R.Put(1412, key(2, 61, 5), 902, 100, true, today, false)
                    assert(not has(F) and not has(G) and old() == 2 and has(C) and R.stats.evicted == 3 and R.stats.evictedOwn == 2,
                        ("ridden by you after the order was made: F %s, G %s, of the day before %d left, yours pushed out %d"):format(
                        tostring(has(F)), tostring(has(G)), old(), R.stats.evictedOwn))
                    R.Put(1412, key(3, 61, 5), 902, 100, true, today, false)
                    assert(old() == 1 and has(C) and R.stats.evictedOwn == 2, "then the oldest of another")
                    assert(P.Piece(102, 50, 1, 0) == 1 and P.Piece(103, 50, 1, 0) == 1, "your own pieces are still there")
                    -- 2. Codex' case at the zone's real limit, through the messages: 7,999 of another of the day before and
                    -- F2 of today; a message pushes out one of the day before (the order is made); you ride F2; the next
                    -- message pushes out F2 - the 7,998 of another stay
                    LIM.zone, LIM.total = 8000, 60000
                    fresh()
                    for i = 0, 7998 do R.Put(1412, key(i % 500, floor(i / 500), 5), 900, 100, true, today - 1, false) end
                    local F2 = key(102, 40, 5)
                    R.Put(1412, F2, 901, 100, true, today, false)
                    local function olds()
                        local c = 0
                        for i = 0, 7998 do if has(key(i % 500, floor(i / 500), 5)) then c = c + 1 end end
                        return c
                    end
                    advance(1.01)
                    send(row(1412, 0, 62, 1), "Ridden1-Forever")
                    assert(n(1412) == 8000 and R.stats.evicted == 1 and olds() == 7998 and has(F2), "test setup: the first message pushed out one of the day before")
                    ride(40)
                    send(row(1412, 1, 62, 1), "Ridden2-Forever")
                    assert(not has(F2) and olds() == 7998 and R.stats.evicted == 2 and R.stats.evictedOwn == 1 and n(1412) == 8000,
                        ("8,000 in the zone: F2 %s, of another %d of 7,998 left, yours pushed out %d"):format(tostring(has(F2)), olds(), R.stats.evictedOwn))
                end)
                P.Done()
                ns.PathsGrid = grid
                if not ok then error(err, 0) end
            elseif part == "bites" then
                -- (0.2.8-geteilt2, Codex' B2 of 04.12.2026) After many of your ways went the order of the pieces to push out
                -- is no longer right: it is put right in bites, as it was made - no call of the receiver's work does more
                -- than its budget allows (here 8, a little more for the last step begun). The message is taken in to its
                -- end and pushes out the right piece: the oldest of another. 8,000 in a zone, all of them yours but one,
                -- the order made by a message
                local BUDGET, MOST = 8, 64
                -- (the time of a call: the wall clock, Windows' fine counter - a note only)
                local ffi = require("ffi")
                pcall(ffi.cdef, "int QueryPerformanceCounter(int64_t *); int QueryPerformanceFrequency(int64_t *);")
                local qc = ffi.new("int64_t[1]")
                ffi.C.QueryPerformanceFrequency(qc)
                local freq = tonumber(qc[0])
                local function wall() ffi.C.QueryPerformanceCounter(qc) return tonumber(qc[0]) / freq end
                local function bites(text, who)
                    local zero = drops()
                    event(text, who)
                    local most, slowest, calls = 0, 0, 0
                    while true do
                        local t0 = wall()
                        local used = R.Work(BUDGET)
                        local t = wall() - t0
                        if used == 0 then break end
                        calls = calls + 1
                        assert(calls < 5000000, "the receiver's work never ends")
                        if used > most then most = used end
                        if t > slowest then slowest = t end
                    end
                    assert(dropped(zero) == "", "test setup: dropped " .. dropped(zero))
                    return most, slowest, calls
                end
                local function mine(zone)
                    local e = {}
                    for i = 0, 7999 do e[key(i % 500, floor(i / 500), 5)] = ownValue(1, 0) end
                    ownPaths({ [zone] = e })
                    return e
                end
                local function fill(zone)
                    LIM.zone, LIM.total = 8000, 60000
                    fresh()
                    for i = 0, 7998 do R.Put(zone, key(i % 500, floor(i / 500), 5), 900, 100, true, today, false) end
                    R.Put(zone, key(0, 30, 5), 900, 100, true, today - 1, false) -- (another's only, of the day before)
                    advance(1.01)
                    send(row(zone, 0, 40, 1), "Bites" .. zone .. "-Forever")
                    assert(n(zone) == 8000 and R.stats.evictedOwn == 1 and R.Read(zone, key(0, 30, 5)), "test setup: one of yours went first")
                end
                -- 1. your ways cleared (/gcr paths clear yes)
                mine(1436)
                fill(1436)
                slash("paths clear yes")
                local most, slowest, calls = bites(row(1436, 1, 40, 1), "BitesA-Forever")
                note("MEASURE geteilt2 bites:", ("your ways cleared: %d calls of R.Work(%d), the most one did %d, the slowest %.3f ms"):format(calls, BUDGET, most, slowest * 1000))
                assert(not R.Read(1436, key(0, 30, 5)) and R.stats.evicted == 2 and R.stats.evictedOwn == 1 and n(1436) == 8000,
                    "your ways cleared: the oldest of another did not go: " .. dump())
                assert(most <= MOST, ("your ways cleared: one call of R.Work(%d) did %d"):format(BUDGET, most))
                -- (made anew - about 3 a piece: read, put in order - not put right piece by piece, about 10 a piece)
                assert(calls <= 4000, ("your ways cleared: the order was not made anew (%d calls)"):format(calls))
                -- 2. your ways taken out of their table (as Paths.lua's Prune does: the table stays)
                local e = mine(1437)
                fill(1437)
                for k in pairs(e) do e[k] = nil end
                most, slowest, calls = bites(row(1437, 1, 40, 1), "BitesB-Forever")
                note("MEASURE geteilt2 bites:", ("your ways taken out: %d calls of R.Work(%d), the most one did %d, the slowest %.3f ms"):format(calls, BUDGET, most, slowest * 1000))
                assert(not R.Read(1437, key(0, 30, 5)) and R.stats.evicted == 2 and R.stats.evictedOwn == 1 and n(1437) == 8000,
                    "your ways taken out: the oldest of another did not go: " .. dump())
                assert(most <= MOST, ("your ways taken out: one call of R.Work(%d) did %d"):format(BUDGET, most))
                -- 3. a long ride: 500 pieces of the zone told as yours (through Paths.lua's hook) after the order was made -
                -- looked at in bites as well; one of them goes
                -- (one piece of yours there already, not shared: Paths.lua keeps no zone without pieces)
                local e3 = { [key(0, 63, 5)] = ownValue(1, 0) }
                ownPaths({ [1438] = e3 })
                LIM.zone, LIM.total = 8000, 60000
                fresh()
                for i = 0, 7999 do R.Put(1438, key(i % 500, floor(i / 500), 5), 900, 100, true, today, false) end
                advance(1.01)
                send(row(1438, 0, 40, 1), "Bites1438-Forever")
                assert(n(1438) == 8000 and R.stats.evicted == 1 and R.stats.evictedOwn == 0, "test setup: the order made")
                local told = {}
                for i = 0, 499 do
                    local k = key(i, 10, 5)
                    if R.Read(1438, k) then
                        e3[k] = ownValue(1, 0)
                        told[k] = true
                        ns.WaysTouched(1438, k)
                    end
                end
                most, slowest, calls = bites(row(1438, 1, 40, 1), "BitesC-Forever")
                note("MEASURE geteilt2 bites:", ("500 told: %d calls of R.Work(%d), the most one did %d, the slowest %.3f ms"):format(calls, BUDGET, most, slowest * 1000))
                local went = 0
                for k in pairs(told) do if not R.Read(1438, k) then went = went + 1 end end
                assert(went == 1 and R.stats.evicted == 2 and R.stats.evictedOwn == 1 and n(1438) == 8000, ("500 told: %d of them went, pushed out %d (yours %d), the zone %d"):format(went, R.stats.evicted, R.stats.evictedOwn, n(1438)))
                assert(most <= MOST, ("500 told: one call of R.Work(%d) did %d"):format(BUDGET, most))
            end
        end)
    else
        error("no such part: " .. tostring(part))
    end
end
