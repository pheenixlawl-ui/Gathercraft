-- Contracts for the merge of the release 0.2.4 into the ways' sync (0.2.5-a9; order 2026-11-28, Codex' points from the
-- look at the probe merge): the node messages' sending of 0.2.4 (the number GathercraftSync has right now a10, a
-- message belongs to its join a13, the guild goes on) and the ways' P and W of 0.2.5 (their own prefix, behind the
-- node messages, a ping takes a tick) through the one coordinator, Sync.lua's send tick - together. And the login of
-- 0.2.4 (GathercraftSync joined behind General a16-a18, the line about /1 a21) with the ways' sync on.
-- The ways' sender itself is not this test's (S4a-2's steps): here it always has a W ready - what is asked is when
-- and where the coordinator lets it go. Called by the smoke test with the part to run and the mock's helpers.
return function(part, env)
    local ns = env.ns
    local S = assert(ns.WaysSend, "the ways' sender is missing")
    local fire, advance, slash, eventFrames = env.fire, env.advance, env.slash, env.eventFrames
    local db = ns.db
    local sync = db.sync
    local L = ns.L
    local TICK, QUIET = 1.2, 5
    local out = {}
    local keep = { send = C_ChatInfo.SendAddonMessage, chan = GetChannelName, print = ns.Print, take = S.Take, result = S.Result,
        enabled = sync.enabled, public = sync.public, shareOff = db.waysShareOff, useOff = db.waysUseOff, collector = db.waysCollector,
        join = JoinTemporaryChannel, leave = LeaveChannelByName, list = GetChannelList, server = EnumerateServerChannels, debug = db.debug }
    local said = {}
    -- the ways' sender as the coordinator sees it: a W ready whenever it is asked (while `ready`); what it was asked
    -- and told is counted
    local ready, takes, results = false, 0, {}
    local function world()
        C_ChatInfo.SendAddonMessage = function(prefix, msg, chan, target)
            out[#out + 1] = { prefix = prefix, msg = msg, chan = chan, target = target, t = GetTime() }
            return 0
        end
        ns.Print = function(text) said[#said + 1] = tostring(text) end
        S.Take = function()
            if not ready then return end
            takes = takes + 1
            return ("WTEST%05d"):format(takes)
        end
        S.Result = function(ok, _, result) results[#results + 1] = { ok = ok, result = result } end
        -- (Use on, Share off: the real sender makes nothing of its own; the ping may go)
        db.waysShareOff, db.waysUseOff, db.waysCollector = true, nil, nil
        db.debug = false
    end
    local function restore()
        C_ChatInfo.SendAddonMessage, GetChannelName, ns.Print = keep.send, keep.chan, keep.print
        S.Take, S.Result = keep.take, keep.result
        JoinTemporaryChannel, LeaveChannelByName, GetChannelList, EnumerateServerChannels = keep.join, keep.leave, keep.list, keep.server
        sync.enabled, sync.public = keep.enabled, keep.public
        db.waysShareOff, db.waysUseOff, db.waysCollector, db.debug = keep.shareOff, keep.useOff, keep.collector, keep.debug
        ns.WaysSync.Refresh()
        slash("sync on") -- (joined again at the mock's number)
        advance(10)
    end
    -- the sends since the mark `from` (an index of out): of a prefix, to a distribution, with a text in them
    local function sends(from, prefix, chan, text)
        local t = {}
        for i = (from or 0) + 1, #out do
            local o = out[i]
            if (not prefix or o.prefix == prefix) and (not chan or o.chan == chan) and (not text or o.msg:find(text, 1, true)) then t[#t + 1] = o end
        end
        return t
    end
    local NODE, WAY = "Gathercraft", "GathercraftW"
    local made = {}
    local function Share(x)
        local node = { id = "o1619", name = "Earthroot", type = "herb", x = x, y = 0.62, count = 1, last = time(), item = 2449 }
        table.insert(db.nodes[1412], node)
        -- (with many node messages heard shortly before - the steps before this one - Sync.lua lets only a share of
        -- the harvests out, by chance: not here)
        local random = math.random
        math.random = function() return 0 end
        ns.SyncShare(1412, node)
        math.random = random
        made[#made + 1] = node
        return (",%d,"):format(math.floor(x * 10000 + 0.5))
    end
    local function unshare()
        for _, n in ipairs(made) do
            for i, x in ipairs(db.nodes[1412]) do if x == n then table.remove(db.nodes[1412], i) break end end
        end
    end
    -- ticks until cond() holds, `limit` seconds at the most; returns whether it does
    local function wait(cond, limit)
        local s = 0
        while not cond() and s < limit do
            advance(TICK)
            s = s + TICK
        end
        return cond()
    end
    -- the node messages since `from` that carry one of the marks, in the order they went
    local function marked(from, chan, marks)
        local t = {}
        for _, o in ipairs(sends(from, NODE, chan)) do
            for i, mark in ipairs(marks) do
                if o.msg:find(mark, 1, true) then t[#t + 1] = { i = i, o = o } end
            end
        end
        return t
    end
    local function ping()
        local n = #said
        slash("ways ping")
        return said[n + 1]
    end

    if part == "channel" then
        -- The channel lost - the guild goes on - the channel back; a ping and the W behind the node messages, a node
        -- message behind a ping; left on purpose and joined again. One world, one after the other.
        local number = 5
        local ok, err = pcall(function()
            world()
            GetChannelName = function(name) if name == "GathercraftSync" then return number, name end return 0 end
            sync.enabled, sync.public = true, true
            slash("sync on") -- (joined: the number kept is 5)
            ns.WaysSync.Refresh()
            advance(70) -- (the last ping long ago)
            -- (what earlier steps left in the send queue goes out first: this test's node messages are the only ones)
            assert(wait(function() return ns.SyncQueued() == 0 end, 240), "test setup: the send queue does not run empty")
            advance(QUIET + TICK)
            -- 1. in the channel, nothing else to send: a W a tick, to the number of now
            local m = #out
            ready = true
            advance(6)
            local w = sends(m, WAY)
            assert(#w >= 3 and #sends(m, WAY, "CHANNEL") == #w, ("in the channel: %d W in 6 s"):format(#w))
            for _, o in ipairs(w) do assert(o.target == 5, "a W went to " .. tostring(o.target) .. ", GathercraftSync is 5") end
            assert(takes == #w and #results == #w and results[#results].ok == true, "the sender was not told what became of its W")

            -- 2. the channel lost (no number): three node messages made. Nothing goes to any channel - no node message,
            -- no W (the sender is not even asked: its W stays with it), no ping; the guild's node messages go on, one a
            -- tick
            number = 0
            m = #out
            local takes0 = takes
            local marks = { Share(0.4011), Share(0.4122), Share(0.4233) }
            wait(function() return #marked(m, "GUILD", marks) >= 3 end, 30)
            advance(4 * TICK)
            assert(#sends(m, nil, "CHANNEL") == 0, ("the channel lost: %d messages went to a channel"):format(#sends(m, nil, "CHANNEL")))
            for i, mark in ipairs(marks) do
                assert(#sends(m, NODE, "GUILD", mark) == 1, ("the channel lost: the guild's message of node %d went out %d times"):format(i, #sends(m, NODE, "GUILD", mark)))
            end
            assert(#sends(m, WAY) == 0 and takes == takes0, ("the channel lost: %d W, the sender asked %d times"):format(#sends(m, WAY), takes - takes0))
            assert(ping() == L["Ways ping not sent: you are not in the public Sync channel."] and #sends(m, WAY) == 0, "the channel lost: the ping")
            assert(ns.SyncQueued() >= 3, ("the channel lost: %d node messages wait (the three for the channel at the least)"):format(ns.SyncQueued()))

            -- 3. the channel back, renumbered to 7: the three node messages first - each once, to 7, in their order -,
            -- no W and no ping while one of them waits, and the first W not before 5 s after the last of them; to 7
            number = 7
            ns.WaysSync.Refresh()
            m = #out
            advance(TICK)
            assert(ping() == L["Ways ping: busy, try again later."], "the channel back, node messages waiting: the ping was not busy")
            advance(30)
            local nodes = marked(m, "CHANNEL", marks)
            assert(#nodes == 3, ("the channel back: %d of this test's node messages to the channel (the three that waited)"):format(#nodes))
            for i = 1, 3 do
                assert(nodes[i].i == i and nodes[i].o.target == 7, ("the channel back: node message %d is the %d. made, and went to %s"):format(i, nodes[i].i, tostring(nodes[i].o.target)))
            end
            assert(#marked(m, "GUILD", marks) == 0, "the channel back: a guild message went again")
            w = sends(m, WAY)
            assert(#w >= 3, "the channel back: no W after the node messages")
            -- (the last node message of any kind before the first W: the W keep 5 s from it)
            local lastNode
            for _, o in ipairs(sends(m, NODE)) do if o.t <= w[1].t then lastNode = o end end
            assert(lastNode and lastNode.t >= nodes[3].o.t, "the channel back: a W went before the node messages that waited")
            assert(w[1].t >= lastNode.t + QUIET - 0.001 and w[1].t <= lastNode.t + QUIET + 2 * TICK,
                ("the channel back: the first W %.2f s after the last node message (wanted %d s, and no more than two ticks later)"):format(w[1].t - lastNode.t, QUIET))
            for _, o in ipairs(w) do
                assert(o.target == 7 and o.chan == "CHANNEL" and o.msg:byte(1) == 87, "the channel back: a ways message to " .. tostring(o.target))
            end

            -- 4. a ping first: it takes its tick - a node message made right after it goes a tick later, the next W too
            advance(61) -- (the minute between two pings)
            ready = false
            assert(wait(function() return ns.SyncQueued() == 0 end, 120), "test setup: the send queue does not run empty before the ping")
            advance(QUIET + TICK) -- (nothing went for 5 s)
            m = #out
            assert(ping() == L["Ways ping sent. Another character with this build in the public Sync channel sees it in /gcr ways (pings seen)."], "the ping: " .. tostring(said[#said]))
            local p = sends(m, WAY)
            assert(#p == 1 and p[1].msg == "P" and p[1].target == 7 and p[1].chan == "CHANNEL", "the ping did not go to GathercraftSync (7)")
            local mark = Share(0.4344)
            ready = true
            advance(12)
            local first = sends(m, NODE)[1]
            assert(first and first.t >= p[1].t + TICK - 0.001 and #sends(m, NODE, nil, mark) >= 1,
                ("a node message after the ping: %.2f s after it (a tick is %.1f s)"):format(first and first.t - p[1].t or -1, TICK))
            local after = sends(m, WAY)
            assert(#after >= 2 and after[2].msg:byte(1) == 87, "no W after the ping and the node message")
            local last = sends(m, NODE)
            assert(after[2].t >= last[#last].t + QUIET - 0.001, ("the W after the ping's node message: %.2f s after it"):format(after[2].t - last[#last].t))
            assert(ping():find("%d") and #sends(m, WAY, nil, "P") == 1, "a second ping within the minute went out")

            -- 5. left on purpose (public off) with node messages waiting, and joined again at once at another number:
            -- the old channel messages are let go (a13), the guild's goes out once; no W and no ping while it is off;
            -- after the join the W go to the new number only
            ready = false
            assert(wait(function() return ns.SyncQueued() == 0 end, 120), "test setup: the send queue does not run empty before the off")
            number = 0
            advance(QUIET + TICK)
            m = #out
            local markF = Share(0.4455)
            advance(3)
            local markG = Share(0.4566)
            slash("sync public") -- (off)
            ready = true
            takes0 = takes
            advance(20)
            assert(#sends(m, WAY) == 0 and takes == takes0, ("the public channel off: %d W, the sender asked %d times"):format(#sends(m, WAY), takes - takes0))
            -- (the switch itself holds the W back, not only the missing number: the client still names a number for
            -- GathercraftSync - left by the switch, the game not done with it yet - and no W goes, the sender is not asked)
            number = 7
            advance(20)
            assert(#sends(m, WAY) == 0 and takes == takes0, ("the public channel off, a number still named: %d W, the sender asked %d times"):format(#sends(m, WAY), takes - takes0))
            assert(#sends(m, nil, "CHANNEL") == 0, "the public channel off, a number still named: a message went to the channel")
            number = 0
            advance(45)
            assert(ping() == L["Ways ping not sent: the public channel is off."], "the public channel off: the ping said " .. tostring(said[#said]))
            number = 6
            slash("sync public") -- (on again: joined at 6)
            ns.WaysSync.Refresh()
            local m2 = #out
            advance(20)
            assert(#sends(m, NODE, "CHANNEL", markF) == 0 and #sends(m, NODE, "CHANNEL", markG) == 0, "left on purpose: an old channel message went out after the next join")
            assert(#sends(m, NODE, "GUILD", markF) == 1 and #sends(m, NODE, "GUILD", markG) == 1, "left on purpose: the guild's messages did not go out once each")
            w = sends(m2, WAY)
            assert(#w >= 3, "joined again: no W")
            for _, o in ipairs(w) do assert(o.target == 6, "joined again at 6: a W went to " .. tostring(o.target)) end
            -- (and never, in all of this, a ways message under the node messages' prefix or the other way round, or one
            -- to a number GathercraftSync did not have at that moment)
            for _, o in ipairs(out) do
                local way = o.msg:sub(1, 5) == "WTEST" or o.msg == "P"
                assert(way == (o.prefix == WAY), "a message under the wrong prefix: " .. o.prefix .. " " .. o.msg:sub(1, 12))
                if o.prefix == WAY then assert(o.chan == "CHANNEL" and (o.target == 5 or o.target == 6 or o.target == 7), "a ways message not to the channel") end
            end
        end)
        ready = false
        unshare()
        restore()
        if not ok then error(err, 0) end
    elseif part == "login" then
        -- The login of 0.2.4 with the ways' sync on and a W ready all the time: no P and no W before GathercraftSync is
        -- joined - none into General, which has the number 1 by then -, the join as 0.2.4 does it (once, behind
        -- General, 30 s at the latest), and the line about GathercraftSync on /1 once, as without the ways.
        local frame
        for f in pairs(eventFrames.PLAYER_LOGIN or {}) do
            if eventFrames.CHAT_MSG_ADDON and eventFrames.CHAT_MSG_ADDON[f] and eventFrames.ZONE_CHANGED_NEW_AREA and eventFrames.ZONE_CHANGED_NEW_AREA[f] then
                assert(not frame, "test setup: two frames look like the Sync module's")
                frame = f
            end
        end
        assert(frame, "test setup: the Sync module's frame")
        local chans, joins, t0 = {}, 0, 0
        local ok, err = pcall(function()
            world()
            GetChannelList = function()
                local sorted, t = {}, {}
                for _, c in ipairs(chans) do sorted[#sorted + 1] = c end
                table.sort(sorted, function(a, b) return a[1] < b[1] end)
                for _, c in ipairs(sorted) do t[#t + 1], t[#t + 2], t[#t + 3] = c[1], c[2], false end
                return unpack(t)
            end
            EnumerateServerChannels = function() return "General", "Trade", "LocalDefense", "LookingForGroup" end
            local function number(name)
                for _, c in ipairs(chans) do if c[2] == name then return c[1] end end
                return 0
            end
            GetChannelName = function(name) local id = number(name) return id, id > 0 and name or nil end
            -- a join: the lowest free number, as the game gives it
            JoinTemporaryChannel = function(name)
                joins = joins + 1
                local used, n = {}, 1
                for _, c in ipairs(chans) do used[c[1]] = true end
                while used[n] do n = n + 1 end
                chans[#chans + 1] = { n, name }
            end
            LeaveChannelByName = function() end
            local function Zone(name, id)
                return function()
                    chans[#chans + 1] = { id, name }
                    fire("CHAT_MSG_CHANNEL_NOTICE", "YOU_CHANGED", "", "", id .. ". " .. name, "", "", 1, id, name)
                    fire("CHANNEL_UI_UPDATE")
                end
            end
            local function hints()
                local n = 0
                for _, s in ipairs(said) do if s:find("/leave GathercraftSync", 1, true) then n = n + 1 end end
                return n
            end
            -- one login: the list at the login, what comes at which second (steps of 0.25 s), 60 s; the transport is
            -- asked for a ping every second as well (ns.SyncWayNow itself - the ping's own minute is not this test's).
            -- Returns the first ways message's second, and what the pings asked before the join said.
            local function Login(start, plan, public)
                ready = false
                slash("sync off") -- (out of the channel: what follows is the login's)
                advance(1)
                for k in pairs(chans) do chans[k] = nil end
                for _, c in ipairs(start) do chans[#chans + 1] = { c[1], c[2] } end
                sync.enabled, sync.public = true, public ~= false
                for k in pairs(said) do said[k] = nil end
                for k in pairs(out) do out[k] = nil end
                joins = 0
                ns.SyncOrderToldReset()
                ready = true
                t0 = GetTime()
                frame.__scripts.OnEvent(frame, "PLAYER_LOGIN")
                ns.WaysSync.Refresh()
                local early = {}
                for i = 1, 240 do
                    advance(0.25)
                    local s = i * 0.25
                    if plan and plan[s] then plan[s]() end
                    if s % 1 == 0 and number("GathercraftSync") == 0 then
                        local sent, why = ns.SyncWayNow("P")
                        early[#early + 1] = tostring(sent) .. "/" .. tostring(why)
                    end
                end
                ready = false
                local first
                for _, o in ipairs(out) do if o.prefix == WAY then first = o.t - t0 break end end
                return first, early
            end
            local function ways() return sends(0, WAY) end
            advance(31) -- (what earlier logins of the test run look at is done)

            -- 1. a slow client: no channel at the login, General comes at 12 s and gets the number 1 - until then nothing
            -- under the ways' prefix goes anywhere and the transport says "channel"; GathercraftSync is joined right
            -- then, once, and gets 2; every P and W goes to 2, none to 1
            local first, early = Login({}, { [12] = Zone("General", 1) })
            assert(joins == 1 and number("GathercraftSync") == 2, ("a slow client: %d joins, GathercraftSync is %d"):format(joins, number("GathercraftSync")))
            assert(first and first >= 12 - 0.001, ("a slow client: the first ways message %s s after the login (General came at 12 s)"):format(tostring(first)))
            assert(#early >= 11, "test setup: the transport was not asked before the join")
            for _, e in ipairs(early) do assert(e == "nil/channel", "a slow client: a ping before the join said " .. e) end
            assert(#ways() >= 5, "a slow client: no W after the join")
            for _, o in ipairs(ways()) do
                assert(o.chan == "CHANNEL" and o.target == 2, ("a slow client: a ways message to %s %s (GathercraftSync is 2, General 1)"):format(o.chan, tostring(o.target)))
            end
            assert(hints() == 0, "a slow client: the line about /1 although GathercraftSync is behind General")

            -- 2. no zone channel at all (an instance): joined at 30 s - nothing under the ways' prefix before
            first, early = Login({}, nil)
            assert(joins == 1 and first and first >= 30 - 0.001, ("no zone channel: %d joins, the first ways message at %s s"):format(joins, tostring(first)))
            for _, e in ipairs(early) do assert(e == "nil/channel", "no zone channel: a ping before the join said " .. e) end
            for _, o in ipairs(ways()) do assert(o.target == number("GathercraftSync"), "no zone channel: a ways message to " .. tostring(o.target)) end

            -- 3. the public channel off at the login: never a join, never a ways message
            first = Login({}, { [3] = Zone("General", 1) }, false)
            assert(joins == 0 and not first and takes >= 0 and #ways() == 0, ("the public channel off: %d joins, %d ways messages"):format(joins, #ways()))

            -- 4. (0.2.4 a21) GathercraftSync on /1 from an older version, General 2 at 3 s: nothing is joined; the ways
            -- go to GathercraftSync as it is (1) - and the line about /1 is said once, not more with the ways' traffic
            first = Login({ { 1, "GathercraftSync" } }, { [3] = Zone("General", 2) })
            assert(joins == 0, "GathercraftSync on /1: " .. joins .. " joins")
            assert(#ways() >= 5, "GathercraftSync on /1: no W")
            for _, o in ipairs(ways()) do assert(o.target == 1, "GathercraftSync on /1: a ways message to " .. tostring(o.target)) end
            assert(hints() == 1, ("GathercraftSync on /1: the line was said %d times (once)"):format(hints()))
            local HINT = L["your sync channel is on /%d, before %s. To fix it: type /leave GathercraftSync and log out once, then check with /chatlist."]
            local told
            for _, s in ipairs(said) do if s == HINT:format(1, "General") then told = true end end
            assert(told, "GathercraftSync on /1: the line is not the release's")
        end)
        ready = false
        restore()
        if not ok then error(err, 0) end
    else
        error("no such part: " .. tostring(part))
    end
end
