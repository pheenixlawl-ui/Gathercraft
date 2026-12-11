local ADDON_NAME, ns = ...
local Wrap = ns.PerfWrap or function(_, fn) return fn end -- (/gcr perf on, Perf.lua: measured only while it is on)
local C_Timer = (C_Timer and ns.PerfTimers) and ns.PerfTimers("Sync") or C_Timer -- (/gcr perf on: every timer of this file)
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })

---------------------------------------------------------------------------
-- Sync: share harvested nodes with other Gathercraft users
--
--   Transport : invisible addon messages (never shown in chat)
--               * public channel "GathercraftSync" (everyone online, one channel)
--               * guild channel (trusted)
--   Push      : a harvest is sent live only while the network doesn't know
--               the node yet (we heard it from fewer than PUSH_KNOWN_LIMIT
--               other players). The fuller the map, the quieter the channel.
--   Pull      : entering a zone we ask "I know N nodes here, who has more?".
--               Only players who know more answer, at most 3.
--   Trust     : guild members and friends count right away, everyone else
--               needs CONFIRMATIONS different reporters.
--   Load      : max RECV_BUDGET incoming messages per second are processed,
--               and when the channel is busy everyone sends less.
--   Safety    : sender names come from the server, strict validation,
--               rate limit per sender, blocklist. Received data is never run.
--
--   Messages (prefix "Gathercraft"):
--     N:<mapID>;<id>,<h|o>,<x>,<y>,<item>;...   nodes (x/y = 0..10000)
--     Q:<mapID>:<count>                          "I know <count> nodes here, who has more?"
--     V:gc<version>                              "I run Gathercraft <version>" (0.2.2 d1, see SayVersion)
---------------------------------------------------------------------------
local PREFIX = "Gathercraft"
local CHANNEL = "GathercraftSync"
local CONFIRMATIONS = 3       -- different players needed for a public node
ns.SYNC_CONFIRMATIONS = CONFIRMATIONS -- Options > Sharing says it
local PUSH_KNOWN_LIMIT = 3    -- stop live-sending a node once this many others reported it
local MERGE_RADIUS = 10       -- yards: same kind closer than this = same node
-- Self-healing: a node that only came from other players, that you found
-- empty again and again over a long time and never harvested, was most likely
-- wrong (or a fake: several characters of one player can confirm anything).
-- It is parked, not deleted: out of routes, faded on the map, not shared.
-- Real spawn points are often empty (spawn pools, other players), so this is
-- slow on purpose. A parked node comes back when a player who didn't report
-- it before reports it, or when you harvest it.
local HEAL_MISSES = 5              -- empty visits (on the run target, not in combat) ...
local HEAL_SPACING = 600           -- ... at least this many seconds apart ...
local HEAL_SPAN = 12 * 3600        -- ... spread over at least this long
local HEAL_RESET = 3 * 24 * 3600   -- no empty visit for this long: start counting again
-- reporter names remembered per node: 4 since 0.2.2 (Sync 2.0 analysis,
-- 21.11.2026, d4; up to 0.2.1: 8). They are read only by the push brake
-- (from 3), self-healing (real from more than 3), unparking (a new name)
-- and the merge of two nodes (Core.lua) - none needs more than 4. Names
-- already saved stay as they are (no migration).
local HEARD_KEEP = 4
local SEND_INTERVAL = 1.2     -- seconds between outgoing messages
local MAX_MSG_LEN = 240
local RECV_BUDGET = 40        -- max incoming messages processed per second
local BUSY_RATE = 20          -- incoming messages per second above which we send less
local RATE_WINDOW = 60        -- seconds
local RATE_MAX_NODES = 150    -- max nodes accepted per sender per window
local QUERY_COOLDOWN = 600    -- seconds before asking for the same zone again
local QUERY_HEARD = 120       -- someone else asked for the zone this recently: their answers reach us too
local MAX_RESPONDERS = 3
local ANSWER_WAIT_MIN, ANSWER_WAIT_MAX = 2, 15 -- seconds: the random wait before an answer starts
local ANSWER_HOLD = 4        -- seconds an answer waits that was not among the first: do the first go on? (see AnswerStops)
local ANSWER_MORE_SHARE = 0.2 -- a zone question is answered only with this much more than the asker knows ...
local ANSWER_MORE_NODES = 20  -- ... and at least this many nodes more (see WorthAnswering)
local ANSWER_MIN_NODES = 2    -- ... and never fewer than this many, in all and more than the asker knows
local PENDING_MAX_AGE = 7 * 24 * 3600
local PENDING_MAX_AGE_NEW = 14 * 24 * 3600 -- zones without known spawn points (new Forever zones): keep them longer
local PENDING_MAX_TOTAL = 2000 -- unconfirmed reports kept in all zones together
local PENDING_MAX_PER_ZONE = 300 -- unconfirmed reports kept per zone (oldest go first)
local PENDING_PER_REPORTER = 30  -- one stranger can't fill the list with fake reports
-- ... in all zones together. (0.2.8 sync3) Every listener in the channel keeps the answers to all zone questions it
-- hears, not only to its own: a stranger's 100 were full of other players' zones before the answer to our own question
-- came (sync2's report, section 4: all four answered zone 1420, its asker kept 2). Now reports for a zone we neither
-- are in nor asked for (within QUERY_COOLDOWN, PendingCap.Wanted) count apart, against a smaller limit of their own
-- (PENDING_HEARD_PER_REPORTER) - they still confirm, and they still wait for whoever goes there later. What is stored
-- stays as it is and runs out as before; it counts by its zone, the same as a new report. Measured in
-- tools/sync_stress.lua (budget, four worlds; normal, mixed): from 10 to 100 the askers keep the same in their own
-- zones (the limit only takes the heard reports away from the 100), the evenings are the same; what a listener keeps
-- grows with it. 30: one whole answer of each player (PENDING_PER_REPORTER) stays for the zone he answered - about
-- half the waiting reports of a listener before. (one table: the file's main chunk is at Lua's 200 locals)
-- (0.2.8 sync3b; Codex' check of sync3, M2) A zone we asked for stays ours for the whole QUERY_COOLDOWN: PendingCap.asked
-- keeps every zone we asked for or put in a farm run, apart from the questions' pauses (lastQuery), which /gcr sync ask
-- and a question asked again empty.
-- (0.2.8 sync3c; Codex' checks of sync3 M1 and sync3b) The limit takes no vote: with a player's heard limit full, his new
-- report pushes out his oldest waiting report of a heard zone and waits as a real one - three players' reports confirm a
-- spot as before sync3, in any order and around the first report's place (all within MERGE_RADIUS of it). No second
-- list of votes (sync3b kept the turned away reports apart: Codex found a third vote lost, a spot moved 18 yd, the
-- newest vote lost at its limit, used ones kept). A report confirmed (a node), our own nodes, his reports in the zones
-- we want and other players' reports are never pushed out; the other players' votes on the one pushed out go with it.
-- (0.2.8 sync3d; Codex' check of sync3c, Sven's rule) A new report takes at most one waiting report away. With the target
-- zone full (PENDING_MAX_PER_ZONE) its oldest goes, as in 0.2.7, and the push out over his own limit is left out - before,
-- both went (his oldest elsewhere and the zone's oldest, another player's). His heard reports can then pass the limit by
-- the ones he puts into full zones; those stay bounded by the 30 per zone, the 300 and the 2000.
-- (0.2.8 sync3e; Codex' check of sync3d, Sven's rule) ... and by the 100 of 0.2.7: with 100 waiting reports of his in all
-- zones together (heard or not) a new one is turned away when it would take another player's place (the zone's oldest
-- or the oldest of all) - sync3d took his 101st into a full zone and lost another player's report with two votes. A
-- vote for a waiting report and the exchange of his own oldest heard report (room left) are not new places of others.
local PendingCap = {
    total = 100, -- PENDING_PER_REPORTER_TOTAL, the zones we are in or asked for
    heard = 30,  -- PENDING_HEARD_PER_REPORTER, all the other zones together
    asked = {},  -- mapID -> time() we last asked for it (or put it in a farm run)
}
local ANSWER_COOLDOWN = 300   -- seconds: a zone is answered at most once in this time
-- (0.2.8 sync1) The send budget. Sven's debug log of 06.12.2026: four players answered zone questions one after
-- another, a message every 1.2 s with about 8 nodes - up to 400 nodes a minute - while every receiver takes at most
-- RATE_MAX_NODES from one player in RATE_WINDOW (RateOK): 179 of 290 node messages were refused there. Nothing on
-- the sending side counted over more than one answer. Now what a receiver counts of us - an N message's nodes, a Q as
-- QUERY_COST (OnQuery), channel and guild together (the receiver counts per player, and who is in the guild and in
-- the channel hears both) - stays within SEND_BUDGET in any SEND_WINDOW seconds. The receiver's window is fixed, from
-- its first message after the last one ran out, in whole seconds (61 s at the most); ours slides and is longer: it
-- holds for any phase of the receiver's, and for a few seconds of the way. An answer takes at most ANSWER_BUDGET of
-- it - the rest is the share of the own harvests (and questions): they never starve behind answers.
-- (one table: the file's main chunk is at Lua's 200 locals)
local Budget = {
    limit = RATE_MAX_NODES - 10,  -- 140 (SEND_BUDGET)
    window = RATE_WINDOW + 5,     -- 65 s, sliding (SEND_WINDOW)
    share = 20,                   -- the harvests' (PUSH_SHARE): a harvest goes to channel and guild (2), a question costs 10 at each
    query = 10,                   -- what a receiver counts for a Q (QUERY_COST, OnQuery)
    -- (QUEUE_ANSWER_MAX, kept here since sync1 - one local fewer) answers to zone queries only while fewer than this wait
    queueAnswers = 20,
}
Budget.answers = Budget.limit - Budget.share -- 120 (ANSWER_BUDGET)
-- (0.2.8 sync2) An answer in the channel as big as the asker can use. Of the nodes it does not know, an asker keeps
-- at most PENDING_PER_REPORTER (30) new reports per zone from one player (HandleNode); what goes beyond them only
-- confirms reports other players made (and once three named a node, it is the asker's and frees its place). So a
-- channel answer is at most what the asker knows (it may be ours) plus those 30 plus CONFIRM_SHARE - measured in
-- tools/sync_stress.lua (scenario "budget", the worlds the knowers share), not guessed. A guild answer is trusted
-- (taken whole, no 30): it stays as big as the budget lets it. Before, every answer was as big as the budget let
-- it: from about the 31st node on, the asker kept nothing of it, and it used up the budget the next zone's
-- question needed (sync1's report, section 6).
Budget.confirm = 45 -- CONFIRM_SHARE
-- (0.2.8 sync2) A zone question that fewer than ASK_WANT players answered (the asker keeps 30 from each, three of
-- them confirm a node), its times together, is asked again after ASK_AGAIN_WAIT seconds instead of QUERY_COOLDOWN
-- (10 min), at most ASK_AGAIN_MAX times. Who answered it is still in its ANSWER_COOLDOWN then: the next question is
-- answered by others - those that had no room in their send budget a moment ago (sync1), or were not among the
-- first three. No storm: a question for the zone by another player meanwhile keeps ours quiet (QUERY_HEARD, as
-- before), its answers count for ours; the wait has a random part; the times are few, all within the first
-- answerers' ANSWER_COOLDOWN; only the public channel (the guild's answers are taken whole). ASK_WANT 6: twice the
-- first three of one question, because a busy channel's answers are smaller now (about 75 instead of 150). Three are
-- enough when one of them answered in full (more nodes than the asker can keep from one player: then the others
-- knew no more, and a further question would only bring the same nodes again - the simulation's long answers).
-- (one table: the file's main chunk is at Lua's 200 locals; QUERY_JITTER moved into it)
local Ask = {
    jitter = 15,    -- (QUERY_JITTER) seconds: wait a random moment before asking (others may ask first)
    wait = 75,      -- ASK_AGAIN_WAIT, seconds after a question (plus up to `jitter`)
    again = 2,      -- ASK_AGAIN_MAX
    want = 6,       -- ASK_WANT: players who answered, all the question's times together - while none answered in full
    zones = {},     -- mapID -> the last channel question for it: { heard = { sender = nodes }, n = answers, full, again }
}
local QUEUE_MAX = 60          -- outgoing messages waiting at most (about a minute of sending)
local MAX_ITEM_ID = 2 ^ 31 - 1
local JOIN_DELAY = 8          -- seconds after login at the earliest (let General/Trade join first)
local JOIN_LATEST = 30        -- (0.2.4 a16) seconds after login at the latest, General or not (see LoginJoin)
local VERSION_MAX = 24        -- characters of a version a player may send (V:gc<version>)

local TYPE_CODE = { herb = "h", ore = "o", chest = "c" }
local CODE_TYPE = { h = "herb", o = "ore", c = "chest" }

local queue = {}              -- outgoing messages { text, target, answer, gen }
local sendTicker                -- the ticker that sends the queue, one message every SEND_INTERVAL
-- (0.2.5 S4a-2) the ways' messages go through the same tick, under their own prefix, only into the public
-- channel, only with no node message waiting and WAY_QUIET seconds after the last one (WaysSend.lua)
local WAY_PREFIX, WAY_QUIET = "GathercraftW", 5
local lastNodeAt = -math.huge
-- the ways' own texts sent in the last minute: their echo is ours (as sentAt for the nodes, kept apart)
local waySentAt = {}
local lastWayAt, pingAt = -math.huge, -math.huge -- the last ways message and the last ping that went (GetTime)
local channelID
-- (0.2.4 a13, Codex' check of a10, M1) counts at every leave on purpose (/gcr sync off, public off): a channel message
-- belongs to the join it was made in - one made before the leave is let go, also when the channel is joined again
-- before the queue's next turn. The guild's messages do not belong to a join.
local channelGen = 0
local rate = {}               -- sender -> { start, count }
local lastQuery = {}          -- mapID -> time, the guild's "g"..mapID -> time (kept in the saved data: a /reload doesn't ask again)
local answering = {}          -- mapID -> our answer to a zone question, from the question to its last packet (see OnQuery)
local answeredAt = {}         -- mapID -> time we last answered a query for it
local heardQuery = {}         -- mapID -> time someone else asked for it in the channel
local recv = { start = 0, count = 0, processed = 0 }
local incomingRate = 0        -- smoothed messages per second
local stats = { received = 0, imported = 0, dropped = 0, skippedKnown = 0, skippedBusy = 0, peers = {},
    -- (0.2.8 sync1, since login) answers not started for the send budget, answers shortened for it, turns a message
    -- waited for it, and the most nodes the budget counted in one window
    budgetNotStarted = 0, budgetShortened = 0, budgetWaited = 0, budgetPeak = 0,
    -- (0.2.8 sync2, since login) zone questions asked again sooner (Ask), channel answers made smaller for the asker
    askedAgain = 0, answersSized = 0, heardFull = 0 }
local stress                  -- running stress test (fake data, nothing stored)
local stays = {}              -- nodes with a healStay (self-healing, see SelfHeal), looked at while you move

local function DB()
    return ns.db.sync
end

local function Debug(text)
    ns.Debug("|cff66ccffsync|r " .. text)
end

---------------------------------------------------------------------------
-- /gcr perf (v0.1.22 S3): what sharing cost in the last full minute.
--   Sven, 12.11.2026: the channel is full, receivers refuse a lot, and
--   nothing in the game said how much of the addon's time and memory is
--   sharing. Counted per minute: messages received and send attempts,
--   nodes announced, what was refused (the budget per second, the limit per
--   player), messages of other addons that pass our handler, and the time
--   in the two handlers. The command only reads.
--   What the numbers are and are not (R1 S-N2; Codex, 13.11.2026):
--     - "send attempts": every try to send, also one the client refused -
--       not what arrived anywhere;
--     - "nodes announced": the entries the messages carried, counted before
--       any of them is checked - not what was taken;
--     - "time in the receive and send handlers": the handler for incoming
--       addon messages and the tick that sends one message. Not in it:
--       work in timers (picking and packing an answer to a zone question,
--       the chat line) and whatever else sharing sets off elsewhere.
---------------------------------------------------------------------------
local perf = {} -- cur = the running minute, last = the one before it (nil in the first minute after login)

local function PerfNow()
    local minute = math.floor(GetTime() / 60)
    local cur = perf.cur
    if not cur or cur.minute ~= minute then
        if cur then
            -- (minutes nothing happened in are full minutes of zeros)
            perf.last = cur.minute == minute - 1 and cur or { minute = minute - 1, msgIn = 0, msgOut = 0, other = 0, nodes = 0, overBudget = 0, overLimit = 0, ms = 0,
                throttled = 0, chanThrottled = 0, badChannel = 0 }
        end
        cur = { minute = minute, msgIn = 0, msgOut = 0, other = 0, nodes = 0, overBudget = 0, overLimit = 0, ms = 0,
            throttled = 0, chanThrottled = 0, badChannel = 0 }
        perf.cur = cur
    end
    return cur
end

local function PerfTime(t0)
    local cur = PerfNow()
    cur.ms = cur.ms + (debugprofilestop() - t0)
end

-- The addon's memory in KB, where the client tells it (asked for only here,
-- on the command: the game adds it up for all addons)
local function PerfMemory()
    if type(UpdateAddOnMemoryUsage) ~= "function" or type(GetAddOnMemoryUsage) ~= "function" then return end
    local ok, kb = pcall(function()
        UpdateAddOnMemoryUsage()
        return GetAddOnMemoryUsage(ADDON_NAME)
    end)
    if ok and type(kb) == "number" and not ns.AnySecret("perf", kb) then return kb end
end

local function Perf()
    PerfNow()
    local b, what = perf.last, "last full minute"
    if not b then
        b, what = perf.cur, ("running minute, %d s"):format(GetTime() % 60)
    end
    local kb = PerfMemory()
    -- (v0.1.23 P1: the minimap pins registered with HereBeDragons, of the ones your zone has)
    local near, inZone = 0, 0
    if ns.MiniPinCounts then near, inZone = ns.MiniPinCounts() end
    -- (own messages heard back: since login - does this realm send our own
    -- messages back to us? AnswerStops counts on it and has a rule without it)
    ns.Print(("perf (%s): sync messages received %d, send attempts %d; nodes announced %d (before any check); refused: %d messages over the budget, %d nodes over the limit per player; refused by the game when sending: %d throttled, %d channel throttled, %d channel not valid; other addons' messages %d; time in the receive and send handlers %.1f ms; own messages heard back %d of %d send attempts since login; refused for where they came from since login: %d from another channel, %d of unknown origin; %s; minimap pins: %d near / %d in zone"):format(
        what, b.msgIn, b.msgOut, b.nodes, b.overBudget, b.overLimit, b.throttled or 0, b.chanThrottled or 0, b.badChannel or 0, b.other, b.ms,
        perf.back or 0, perf.sent or 0, perf.otherChannel or 0, perf.unknownOrigin or 0, kb and ("memory %.1f MB"):format(kb / 1024) or "memory not readable in this client", near, inZone))
end

---------------------------------------------------------------------------
-- Names and trust
---------------------------------------------------------------------------
local playerName

local function ShortName(sender)
    return Ambiguate and Ambiguate(sender, "none") or sender
end

-- Forever names can have two parts ("Syndra Earthroot"): the sender of a
-- message then has the full name, UnitName("player") may only give the first
-- part. Such a name is learned from our own messages coming back: same text
-- moments after we sent it, from a name that starts with ours.
local selfNames, sentAt = {}, {}

local function IsSelf(sender)
    local short = ShortName(sender)
    return sender == playerName or short == ns.Readable(UnitName("player"), "sync") or selfNames[short] == true
end

local function LearnSelf(sender, text, sent)
    local t = (sent or sentAt)[text]
    if not t or time() - t > 10 then return false end
    local short, me = ShortName(sender), ns.Readable(UnitName("player"), "sync")
    if me and short:sub(1, #me + 1) == me .. " " then
        selfNames[short] = true
        return true
    end
    return false
end

-- (0.2.4 a12) whether LearnSelf would take the sender for oneself (the same rule) - nothing learned
local function SelfLike(sender, text)
    local t = sentAt[text]
    if not t or time() - t > 10 then return false end
    local short, me = ShortName(sender), ns.Readable(UnitName("player"), "sync")
    return me ~= nil and short:sub(1, #me + 1) == me .. " "
end

local function IsFriend(sender)
    if C_FriendList and C_FriendList.GetFriendInfo then
        local ok, info = pcall(C_FriendList.GetFriendInfo, ShortName(sender))
        if ok and info then return true end
    end
    return false
end

local function IsTrusted(sender, distribution)
    if distribution == "GUILD" then return true end
    return IsFriend(sender)
end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------
-- (0.2.8 sync2) Is our budget wanted elsewhere? Something of it in use (room less than an answer's most), or a question
-- for another zone in the channel within the budget's window: then a channel answer is as big as the asker can use
-- (Budget.confirm). One question in a quiet channel is answered as big as before: the answerers' packets come
-- together, each node is confirmed by the next ones at once and frees its place - the 30 a stranger may have waiting
-- never fill up, and a smaller answer would only be fewer nodes (tools/sync_stress.lua, echo and answers).
function Budget.Busy(mapID, room)
    if room < Budget.answers then return true end
    local now = time()
    for other, t in pairs(heardQuery) do
        if other ~= mapID and now - t < Budget.window then return true end
    end
    return false
end

-- (0.2.8 sync1) What a receiver counts of a message of ours (RateOK): an N message's nodes, a Q as QUERY_COST, nothing
-- else (V, and the ways' messages under their own prefix)
function Budget.Cost(text)
    local kind = text:sub(1, 2)
    if kind == "N:" then
        local _, n = text:gsub(";", ";")
        return n
    end
    return kind == "Q:" and Budget.query or 0
end

-- (0.2.8 sync1) The budget's book: what went out in the last SEND_WINDOW seconds ({ at, cost }, oldest first) and its
-- sum. Looked at only when a message is to go and when an answer is to start - nothing per frame. `waiting`: a message
-- waits for the budget (its debug line once, not every turn).
Budget.book, Budget.sum, Budget.waiting = {}, 0, false
function Budget.Spent(now)
    local book = Budget.book
    while book[1] and now - book[1].at >= Budget.window do
        Budget.sum = Budget.sum - table.remove(book, 1).cost
    end
    -- (a clock that went back - never the game's GetTime, but a test's: an entry "later than now" would never leave the
    -- window and hold the budget full for good; it is let go)
    while book[#book] and book[#book].at > now do
        Budget.sum = Budget.sum - table.remove(book).cost
    end
    return Budget.sum
end
function Budget.Spend(cost, now)
    if cost <= 0 then return end
    local book = Budget.book
    book[#book + 1] = { at = now, cost = cost }
    Budget.sum = Budget.Spent(now) + cost
    if Budget.sum > stats.budgetPeak then stats.budgetPeak = Budget.sum end
    -- (0.2.8 sync2b) and in the saved variables (Budget.Load), the window's only
    local saved = Budget.saved
    if saved then
        local t = time()
        saved[#saved + 1] = t
        saved[#saved + 1] = cost
        while saved[1] and t - saved[1] >= Budget.window do
            table.remove(saved, 1)
            table.remove(saved, 1)
        end
    end
end
-- (0.2.8 sync2b; Codex' check of sync2, M1) The book over a /reload or a new login. It was in memory only and began
-- empty, while every receiver that stayed logged in kept its window for us (RateOK): in Codex' mock 27 of 120 nodes
-- of the next answer arrived, and the harvest after it was refused for good. Now what goes is also kept in the saved
-- variables - db.sync.budgetBook[name-realm] = { when (time()), cost, when, cost, ... }, the last SEND_WINDOW seconds
-- only - and the login takes it back: each entry as young as it may be (time() counts whole seconds), so the window
-- we keep is never shorter than the receivers'. Entries later than now (a clock set back) go, as in Budget.Spent;
-- other characters' entries stay for their login while they are in the window. Old versions leave the key alone.
-- A harvest after the /reload waits in the queue for room (Budget.Fits), as any message does.
function Budget.Load()
    local s = DB()
    if not s then return end
    if type(s.budgetBook) ~= "table" then s.budgetBook = {} end
    local books, now, at = s.budgetBook, time(), GetTime()
    local me = (UnitName("player") or "?") .. "-" .. (GetNormalizedRealmName() or "")
    for key, list in pairs(books) do
        if type(list) ~= "table" then
            books[key] = nil
        else
            local j = 0
            for i = 1, #list - 1, 2 do
                local t, c = tonumber(list[i]), tonumber(list[i + 1])
                if t and c and c > 0 and t <= now and now - t < Budget.window then
                    list[j + 1], list[j + 2] = t, c
                    j = j + 2
                end
            end
            for i = #list, j + 1, -1 do list[i] = nil end
            if j == 0 and key ~= me then books[key] = nil end
        end
    end
    books[me] = books[me] or {}
    local list = books[me]
    Budget.saved = list
    Budget.book, Budget.sum = {}, 0
    for i = 1, #list - 1, 2 do
        Budget.book[#Budget.book + 1] = { at = at - math.max(0, now - list[i] - 1), cost = list[i + 1] }
        Budget.sum = Budget.sum + list[i + 1]
    end
    table.sort(Budget.book, function(x, y) return x.at < y.at end)
end
-- whether a message may go now (a message the receivers do not count always may)
function Budget.Fits(item, now)
    return item.cost <= 0 or Budget.Spent(now) + item.cost <= Budget.limit
end
-- What an answer may still take now: ANSWER_BUDGET less what went out in the window and what waits to go - in the
-- queue, and the packets an answer holds back (AnswerStops). The window only frees room while that goes out, and what
-- comes after it (a harvest, a question) is behind it and has the share kept for it: an answer started within this
-- goes out whole.
function Budget.Room(now)
    local committed = Budget.Spent(now)
    for _, item in ipairs(queue) do committed = committed + item.cost end
    for _, a in pairs(answering) do
        for _, item in ipairs(a.held or {}) do committed = committed + item.cost end
    end
    return math.max(0, Budget.answers - committed)
end

local function Enqueue(text, target, answer)
    -- never more than about a minute of sending waits: a flood of work can't
    -- block our own harvest messages for long
    if #queue >= QUEUE_MAX then
        stats.dropped = stats.dropped + 1
        return false
    end
    queue[#queue + 1] = { text = text, target = target, answer = answer, gen = channelGen, cost = Budget.Cost(text) }
    return true
end

-- Which Gathercraft the players run (0.2.2 d1; Sync 2.0 analysis of
-- 21.11.2026): one message "V:gc<version>" after joining the channel, and
-- one per login in the guild - nothing more. A kind of its own, never a
-- token on N: an old client counts every ";..." of an N message as a node,
-- and a push with two parts would look like an answer to it (AnswerHeard).
-- The "gc" is on purpose: old clients read "^(%u):(%d+)" and would take a
-- number right after "V:" for the zone of the player. A kind other than N
-- or Q they leave alone. The version heard is kept per player in memory
-- only, with the other things of the last hour (/gcr sync).
local versionSaid = {} -- "channel" / "guild" -> true once said (this join, this login)
local function OwnVersion()
    local v = (C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON_NAME, "Version"))
        or (GetAddOnMetadata and GetAddOnMetadata(ADDON_NAME, "Version"))
    if type(v) ~= "string" or ns.AnySecret("sync version", v) or #v > VERSION_MAX or not v:match("^[%w%.%-]+$") then return end
    return v
end
local function SayVersion(target)
    local v = OwnVersion()
    if v then Enqueue("V:gc" .. v, target) end
end
ns.SyncVersionSaid = versionSaid -- (the tests: a new login starts with nothing said)

-- Our answer to a zone question goes out packet by packet, and before every
-- packet it is asked again whether enough others answer (v0.1.22 S2; Sven's
-- debug logs of 11. and 12.11.2026: 6-7 players answered one question. The
-- lock used to count only answers that had arrived before the own wait was
-- over - several players started before any answer was heard).
--   Who goes on? The first MAX_RESPONDERS in the channel. The channel hands
-- everyone the messages in one order, so each player can tell his place: the
-- others' answers he heard before his own first packet came back to him.
-- After that nothing is counted any more (`closed`).
--   That alone is not safe (R1 S-M1; Codex, 13.11.2026): where the own
-- packet does not come back, or comes back later than the others' packets,
-- eight players who started together each counted three ahead of them and
-- all stopped - no answer. A first packet says nothing about whether its
-- sender goes on. So nobody stops for good because of first packets:
--   - Three were ahead when our packet came back: we give way and hold the
--     rest for ANSWER_HOLD seconds. Those who are truly first send their
--     second packet in that time (`went`: others past their first packet).
--     Three of them: we stop. Fewer: we go on after all.
--   - Our packet is not back when the second one is due: it goes out.
--   - Whoever goes on without a known place (`byName`) stops only when
--     three others who went past their first packet too come before him by
--     name (`before`). A late echo changes nothing any more.
-- Past the first packet one stops only for players who are past theirs, and
-- of those the one whose name comes first never stops: one answer always
-- arrives. With everybody's echo in order it is the first three and nobody
-- else sends a second packet; with nobody's it is the three first names,
-- and the others stop after their second packet; where it is mixed, one or
-- two more may go on - rather an answer more than none.
--   Returns true when this packet must not be sent (now).
local AnswerHoldOver

local function AnswerStopped(a, why)
    a.stopped, a.held = true, nil
    if answering[a.mapID] == a then answering[a.mapID] = nil end
    stats.answersStopped = (stats.answersStopped or 0) + 1
    Debug(("stopped answering zone %d after %d of %d packets: %s"):format(a.mapID, a.sent, a.packets, why))
end

local function AnswerStops(a, item)
    if a.stopped then return true end
    if a.byName then
        if a.before >= MAX_RESPONDERS then
            AnswerStopped(a, a.before .. " others who went on come first by name")
        end
    elseif a.sent == 0 then
        -- (not started yet: as many answers as are wanted are on their way)
        if a.ahead >= MAX_RESPONDERS then AnswerStopped(a, a.ahead .. " others were first") end
    elseif a.sent == 1 and a.closed and a.ahead >= MAX_RESPONDERS then
        -- our place is known and it is not among the first: give way, and see whether they go on
        a.holding, a.held = true, { item }
        for i = #queue, 1, -1 do
            if queue[i].answer == a then table.insert(a.held, 2, table.remove(queue, i)) end
        end
        Debug(("answer to zone %d: %d others were first - waiting %d s to see whether they go on"):format(a.mapID, a.ahead, ANSWER_HOLD))
        C_Timer.After(ANSWER_HOLD, function() AnswerHoldOver(a) end)
        return true
    end
    return a.stopped
end

AnswerHoldOver = function(a)
    if a.stopped or not a.holding then return end
    a.holding = nil
    if a.went >= MAX_RESPONDERS then
        AnswerStopped(a, a.went .. " others were first and went on")
        return
    end
    -- too few of them went on: this answer is wanted after all
    a.byName = true
    for i, item in ipairs(a.held or {}) do table.insert(queue, i, item) end
    a.held = nil
    Debug(("answer to zone %d: only %d of the %d who were first went on - going on, names decide"):format(a.mapID, a.went, a.ahead))
end

local function AnswerSent(a, text)
    a.sent = a.sent + 1
    if a.sent == 1 then
        a.first = text
    elseif not a.closed then
        a.closed, a.byName = true, true
        Debug(("answer to zone %d: our first packet is not back - going on, names decide"):format(a.mapID))
    end
    if a.sent >= a.packets and answering[a.mapID] == a then answering[a.mapID] = nil end
end

-- Our own first packet came back from the channel in time: our place is known
local function AnswerEcho(text)
    for _, a in pairs(answering) do
        if a.first == text and not a.closed then a.closed = true end
    end
end

-- Somebody's nodes for a zone we are answering ourselves: an answer of his
-- (two nodes or more in his first message - one node is a harvest), and
-- with a second message he went past his first packet
local function AnswerHeard(a, sender, nodes)
    local seen = a.responders[sender]
    if not seen then
        if nodes < ANSWER_MIN_NODES then return end
        a.responders[sender] = 1
        if not a.closed then a.ahead = a.ahead + 1 end
    elseif seen == 1 then
        a.responders[sender] = 2
        a.went = a.went + 1
        local me = ns.Readable(UnitName("player"), "sync")
        if me and ShortName(sender) < me then a.before = a.before + 1 end
    end
end

-- What the game said to a send (0.2.2 d1; Sync 2.0 analysis of 21.11.2026):
-- SendAddonMessage returns a result code (Enum.SendAddonMessageResult; an
-- older client true or false). Three of them are counted - throttled (the
-- limit per prefix), the channel throttled, the channel not valid - in the
-- minute (/gcr perf) and since login (/gcr sync). The message is dropped
-- as before, never retried.
local RESULT = (Enum and Enum.SendAddonMessageResult) or {}
local REFUSED = {
    [RESULT.AddonMessageThrottle or 3] = "throttled",
    [RESULT.ChannelThrottle or 8] = "chanThrottled",
    [RESULT.InvalidChannel or 7] = "badChannel",
}
local sendRefused = { throttled = 0, chanThrottled = 0, badChannel = 0 } -- since login
local function NoteResult(result)
    local what = type(result) == "number" and REFUSED[result]
    if not what then return end
    sendRefused[what] = sendRefused[what] + 1
    local cur = PerfNow()
    cur[what] = (cur[what] or 0) + 1
end

-- A client that refuses addon messages (e.g. a trial account) may throw
-- instead of saying no: the message is dropped either way, never retried
local function Send(...)
    local cur = PerfNow()
    cur.msgOut = cur.msgOut + 1
    perf.sent = (perf.sent or 0) + 1
    local fine, result = pcall(C_ChatInfo.SendAddonMessage, ...)
    if fine then
        if not ns.AnySecret("sync send", result) then NoteResult(result) end
        return result
    end
    return false, result
end

local function WaySent(text)
    local t = time()
    waySentAt[text] = t
    for old, at in pairs(waySentAt) do
        if t - at > 60 then waySentAt[old] = nil end
    end
end
ns.SyncWaySent = WaySent -- (the tests)
ns.SyncQueued = function() return #queue end -- (the tests: node messages waiting)

-- (0.2.4 a16, Codex' check of a14; 0.2.5 S4a-2, F4 §B - one rule for both since the merge of 28.11.2026) whether the
-- game took a message: the result's success value (the game's Enum) or true (an older client); anything else - a
-- refusal, an error caught in Send, a result that cannot be read - is no success. Asked for a node message to the
-- guild (its echo's proof) and for every P and W.
local function SendOK(result)
    if ns.AnySecret("sync send result", result) then return false end
    return result == true or (RESULT.Success ~= nil and result == RESULT.Success)
end

-- (0.2.4 a10 for the node messages; 0.2.5 a4, R1 H1 for P and W - one function) The number GathercraftSync has
-- right now, read at the send: the game can give the channel another number while it runs, without a new join - the
-- number kept at the join (channelID) may be another channel's by then. nil when it is not known (no number, or one
-- that cannot be read - also before the join after a login): then nothing goes to the channel, neither a node
-- message nor a P or W.
local ChannelNumber -- (0.2.6 m4b, below: the game's number, else the channel list's)
local function WayChannel()
    if not GetChannelName then return end
    return ChannelNumber()
end
ns.SyncWayChannel = WayChannel -- (the tests)

-- (0.2.5 S4a-2) No node message waits: a ways message may go - to the number GathercraftSync has right now, never to
-- one kept from before; without a number it stays where it is (WaysSend.lua takes nothing).
local function SendWay()
    local W = ns.WaysSend
    if not (W and W.Take and DB().enabled and DB().public) then return end
    local target = WayChannel()
    if not target then return end
    local now = GetTime()
    if now - lastNodeAt < WAY_QUIET then return end
    local text = W.Take(now)
    if not text then return end
    local result = Send(WAY_PREFIX, text, "CHANNEL", target)
    lastWayAt = now
    WaySent(text)
    W.Result(SendOK(result), now, result)
end
ns.SyncWayQuiet = function(now) return #queue == 0 and now - lastNodeAt >= WAY_QUIET end
-- (0.2.5 S4a-2, F4.4 §3) /gcr ways ping goes through this coordinator, and only while it is free right now:
-- no node message waits, none went in the last 5 s, no ways message in this tick. It is never queued: not
-- free -> nil, "busy" (no attempt); no channel -> nil, "channel". Otherwise one attempt: its success (as
-- F4 §B) and the result. The tick after it waits.
ns.SyncWayNow = function(text)
    local target = DB().enabled and DB().public and WayChannel()
    if not target then return nil, "channel" end
    local now = GetTime()
    if #queue > 0 or now - lastNodeAt < WAY_QUIET or now - lastWayAt < SEND_INTERVAL then return nil, "busy" end
    pingAt, lastWayAt = now, now
    local result = Send(WAY_PREFIX, text, "CHANNEL", target)
    WaySent(text)
    return SendOK(result), result
end
-- (WaysSend: what it counts) the sender is oneself (also a two-part name, learned from the echo of an own
-- ways text), the sender is blocked
ns.SyncSenderFlags = function(sender, text)
    return IsSelf(sender) or LearnSelf(sender, text, waySentAt), DB().blocked[ShortName(sender)] == true
end
-- (0.2.5 a5, R2-M1 for P and W; 0.2.4 a12 for the node messages - one function) only whether the sender is blocked -
-- nothing learned: asked before the receiving knows where a message came from (what learns an own two-part name -
-- SyncSenderFlags, LearnSelf - comes only after that)
ns.SyncSenderBlocked = function(sender)
    return DB().blocked[ShortName(sender)] == true
end

-- one message out (a channel message to the number `target`; without one it is let go, as before)
local function Out(item, target)
    local ok, err
    local guildSent = false
    if item.target == "GUILD" then
        if IsInGuild() then
            ok, err = Send(PREFIX, item.text, "GUILD")
            Budget.Spend(item.cost, GetTime()) -- (0.2.8 sync1: every attempt - one the game took may have arrived)
            -- (0.2.4 a16, Codex' check of a14) only a send the game took: a refused one or one that threw is no proof
            guildSent = SendOK(ok)
        end
    elseif target then
        ok, err = Send(PREFIX, item.text, "CHANNEL", target)
        Budget.Spend(item.cost, GetTime())
    end
    -- (0.2.4 a14, Codex' check of a12, M1) a text that went to the guild is the proof for its echo there too: with the
    -- public channel off the own messages go to the guild only (the receiving lets only GathercraftSync and the guild
    -- teach a name)
    if item.target ~= "GUILD" or guildSent then
        sentAt[item.text] = time()
        for text, t in pairs(sentAt) do
            if time() - t > 60 then sentAt[text] = nil end
        end
    end
    if item.answer then AnswerSent(item.answer, item.text) end
    Debug(("sent [%s] %s -> %s%s"):format(item.target, item.text:sub(1, 60), tostring(ok),
        err and (" (" .. tostring(err) .. ")") or ""))
end

local function SendNext()
    -- (0.2.5 S4a-2: a ping took the place of this tick's message: never two in one tick)
    if GetTime() - pingAt < SEND_INTERVAL then return end
    local item
    repeat
        -- (the packets of a stopped answer cost no turn: what waits behind them goes out now)
        item = table.remove(queue, 1)
        -- (0.2.5 S4a-2) no node message waits: a ways message may go
        if not item then return SendWay() end
    until not (item.answer and AnswerStops(item.answer, item))
    -- (0.2.8 sync1) a message the send budget has no room for now waits in front - nothing goes this turn (what waits
    -- behind it is counted too, and the room comes back as the window moves on). Asked only for a message that is
    -- really sent: one let go (the channel left) costs nothing. AnswerStops says nothing new for it next turn: a
    -- packet it let go has no side effect.
    local now = GetTime()
    local function Wait(w)
        stats.budgetWaited = stats.budgetWaited + 1
        if not Budget.waiting then
            Budget.waiting = true
            Debug(("send budget: %d of %d nodes in the last %d s - waiting with %s"):format(Budget.Spent(now), Budget.limit, Budget.window, w.text:sub(1, 30)))
        end
    end
    -- (0.2.5 S4a-2) lastNodeAt: when a node message last left the queue, sent or let go - the ways keep 5 s from it
    -- (WAY_QUIET); one that waits for the channel's number has not left it (and no way goes meanwhile: the queue is
    -- not empty, and without the number SendWay sends nothing)
    if item.target == "GUILD" or not (channelID and channelID > 0) or item.gen ~= channelGen then
        -- (the guild's; a channel message after the channel was left: let go, as before - (0.2.4 a13) also when it was
        -- joined again since)
        if item.target == "GUILD" and IsInGuild() and not Budget.Fits(item, now) then
            table.insert(queue, 1, item)
            return Wait(item)
        end
        Budget.waiting = false
        lastNodeAt = now
        return Out(item)
    end
    -- (0.2.4 a10) in the channel: to the number it has right now
    local target = WayChannel()
    if target then
        if not Budget.Fits(item, now) then
            table.insert(queue, 1, item)
            return Wait(item)
        end
        Budget.waiting = false
        lastNodeAt = now
        return Out(item, target)
    end
    -- not known: nothing goes to the channel, the message waits in front; a guild message behind it goes in this
    -- turn (one message a turn, as before - the guild's do not wait for the channel)
    table.insert(queue, 1, item)
    local i = 2
    while i <= #queue do
        local g = queue[i]
        if g.target == "GUILD" then
            -- (0.2.8 sync1) not while the budget has no room for it: then nothing goes this turn
            if IsInGuild() and not Budget.Fits(g, now) then return Wait(g) end
            Budget.waiting = false
            table.remove(queue, i)
            if not (g.answer and AnswerStops(g.answer, g)) then
                lastNodeAt = GetTime()
                return Out(g)
            end
        else
            i = i + 1
        end
    end
end

local function Coord(v)
    return math.floor(v * 10000 + 0.5)
end

local function EncodeNode(n)
    return ("%s,%s,%d,%d,%d"):format(n.id, TYPE_CODE[n.type] or "x", Coord(n.x), Coord(n.y), n.item or 0)
end

-- Sends a list of nodes of one zone, packed into as few messages as possible.
-- `answer`: the packets belong to this answer to a zone question (see
-- AnswerStops). Returns how many messages wait in the queue for it.
local function SendNodes(mapID, nodes, targets, answer)
    local head = "N:" .. mapID
    local msg = head
    local queued = 0
    local function flush()
        if msg ~= head then
            for _, t in ipairs(targets) do
                if Enqueue(msg, t, answer) then queued = queued + 1 end
            end
        end
        msg = head
    end
    for _, n in ipairs(nodes) do
        local part = ";" .. EncodeNode(n)
        if #msg + #part > MAX_MSG_LEN then flush() end
        msg = msg .. part
    end
    flush()
    return queued
end

local function Targets()
    local t = {}
    if DB().public and channelID and channelID > 0 then t[#t + 1] = "CHANNEL" end
    if IsInGuild() then t[#t + 1] = "GUILD" end
    return t
end

local function Shareable(n, mapID)
    -- Only nodes we harvested ourselves (real game object), never re-share
    -- imports from other players or from the beta starter data, and never
    -- known spawn points: every Gathercraft user has those already
    -- (only seen on the minimap: rough position, not shared until harvested)
    -- and never a quest object an older version booked (0.2.1 A3)
    return n.id and n.id:match("^o%d+$") and n.type and not n.source and not n.seenOnly
        and not (ns.IsKnownSpawn and ns.IsKnownSpawn(mapID, n.id, n.x, n.y))
        and not (ns.IsQuestNode and ns.IsQuestNode(n.id, n.item))
end

local function Busy()
    -- When the channel is busy, only a share of the players send
    return incomingRate > BUSY_RATE and math.random() > BUSY_RATE / incomingRate
end

-- Push: called by the recorder after every harvest
local function ShareHarvest(mapID, node)
    if not DB().enabled or not Shareable(node, mapID) then return end
    if (node.heard or 0) >= PUSH_KNOWN_LIMIT then
        stats.skippedKnown = stats.skippedKnown + 1
        Debug(("not sending %s: %d others already reported it"):format(node.name, node.heard))
        return
    end
    if Busy() then
        stats.skippedBusy = stats.skippedBusy + 1
        Debug("channel busy, not sending " .. node.name)
        return
    end
    SendNodes(mapID, { node }, Targets())
end

-- (0.2.6-kanal2, Codex' check of kanal1, R2-M1) The pause after a zone question is kept per recipient: the channel's
-- under the zone's number (as before, also in the saved data), the guild's under "g" and the number. Before, one pause
-- for both: the login's question and its public catch-up wait a moment each, and when the catch-up went first, the
-- login's question found the zone asked and never reached the guild; another player's public question kept the guild
-- quiet too. Now a question books only the recipients it was meant for.
local function QueryKey(mapID, t) return t == "GUILD" and ("g" .. mapID) or mapID end
local function QueryDue(mapID, t) return time() - (lastQuery[QueryKey(mapID, t)] or 0) >= QUERY_COOLDOWN end
-- the recipients a question for the zone goes to now: the ones there are (only the one asked, if so) whose pause is over
local function QueryTargets(mapID, only)
    local out = {}
    for _, t in ipairs(Targets()) do
        if (not only or t == only) and QueryDue(mapID, t) then out[#out + 1] = t end
    end
    return out
end

-- Pull: ask who knows more nodes for a zone than we do
-- (0.2.8 sync2) `again`: the times this question was asked again (Ask)
local function QueryZone(mapID, now, only, again)
    if not DB().enabled or not mapID then return end
    -- (no recipient whose pause is over - also not one still to come, the channel after the login: nothing to ask)
    if not (QueryDue(mapID, only or "CHANNEL") or (not only and QueryDue(mapID, "GUILD"))) then return end
    PendingCap.asked[mapID] = time() -- (sync3b: the zone is ours - its reports count against the 100)
    -- a moment later: when many log in at once (launch, a megaserver), the
    -- first one asks and the others just listen to the answers
    if not now then
        C_Timer.After(math.random() * Ask.jitter, function() QueryZone(mapID, true, only, again) end)
        return
    end
    local heard = time() - (heardQuery[mapID] or 0) < QUERY_HEARD
    -- the recipients now: the channel only once we are in it (not in it yet, e.g. right after the login: its pause is
    -- not used up, the catch-up asks once we are in); each one's pause begins - the channel's also when another
    -- player's question keeps it quiet (its answers reach us), the guild's never by that
    local targets = QueryTargets(mapID, only)
    if #targets == 0 then return end
    for _, t in ipairs(targets) do lastQuery[QueryKey(mapID, t)] = time() end
    -- Count only what sync can add: nodes beyond the known spawn points
    local known = 0
    for _, n in ipairs(ns.db.nodes[mapID] or {}) do
        if n.source ~= "questie" and n.source ~= "starter"
            and not (ns.IsKnownSpawn and ns.IsKnownSpawn(mapID, n.id, n.x, n.y)) then
            known = known + 1
        end
    end
    for _, t in ipairs(targets) do
        -- the channel's answers to someone else's question reach us anyway; (0.2.6-kanal1) `only`: the one target asked
        if not (heard and t == "CHANNEL") then
            Enqueue(("Q:%d:%d"):format(mapID, known), t)
        end
        -- (0.2.8 sync2) the channel's answers - to ours, or to the other player's question we listen to: counted
        if t == "CHANNEL" then Ask.Watch(mapID, again or 0, known) end
    end
    Debug(("asked for zone %d (we know %d)%s"):format(mapID, known, heard and ", channel: listening to another player's answers" or ""))
end

-- (0.2.8 sync2) Who answers the channel question for a zone: after Ask.wait seconds (and a random moment), fewer
-- than Ask.want players since the question (its times asked again included) - the channel's pause for the zone is
-- over, the question goes again (at most Ask.again times; then QUERY_COOLDOWN as before). A new question for the
-- zone (not one asked again) begins the count anew.
function Ask.Watch(mapID, again, known)
    local last = Ask.zones[mapID]
    local q = (again > 0 and last) or { heard = {}, n = 0, full = 0 }
    q.again = again
    -- an answer bigger than one made as big as we can use (Budget.Busy) is one in full
    q.fullAt = math.min(Budget.answers, known + PENDING_PER_REPORTER + Budget.confirm + 1)
    Ask.zones[mapID] = q
    C_Timer.After(Ask.wait + math.random() * Ask.jitter, function()
        if Ask.zones[mapID] ~= q or q.again ~= again then return end
        if q.n >= Ask.want or (q.full > 0 and q.n >= MAX_RESPONDERS) or q.again >= Ask.again or not DB().enabled then
            Ask.zones[mapID] = nil
            return
        end
        lastQuery[QueryKey(mapID, "CHANNEL")] = nil
        stats.askedAgain = stats.askedAgain + 1
        Debug(("zone %d: %d of %d answered - asking again (%d of %d)"):format(mapID, q.n, Ask.want, q.again + 1, Ask.again))
        QueryZone(mapID, nil, "CHANNEL", q.again + 1)
    end)
end

-- an answer is two nodes or more in its first message (one node is a harvest); one player counts once; in full: more
-- nodes than an answer made as big as we can use (or an answer's most) - its sender was not short of room
-- (0.2.8 sync2b; Codex' check of sync2, M3) Only answer packets count - a message of two nodes or more. A single node
-- is a harvest (or can't be told from one): before, after an answer of 75 a harvest of the same player made it 76, "in
-- full", and the question was not asked again. (The last packet of an answer with a single node is not counted
-- either: the answer then counts one node less - at worst the question goes again.)
-- (0.2.8 sync2b) a player's name without the realm (one player asking in the channel and in the guild, M2)
function Ask.Base(sender)
    return (ShortName(sender or "") or ""):match("^[^%-]*")
end
-- (0.2.8 sync2c) Where a waiting answer goes, from all who asked for the zone in its wait (names without the realm):
-- the guild - taken whole there - only when every public asker asked in the guild too (one player asking both, or
-- guild members only); else the channel, and the guild, if it asked, gets the rest apart after it (a.guild). What
-- the asker knew: the first question's of each way.
function Ask.Route(a, distribution, sender, theirCount)
    local way = distribution == "GUILD" and "GUILD" or "CHANNEL"
    local who = Ask.Base(sender)
    if way == "GUILD" then a.kin[who] = true else a.public[who] = true end
    if a.count[way] == nil then a.count[way] = theirCount end
    for name in pairs(a.public) do
        if not a.kin[name] then
            a.to, a.their, a.guild = "CHANNEL", a.count.CHANNEL, a.count.GUILD
            return
        end
    end
    a.to, a.their, a.guild = "GUILD", a.count.GUILD, nil
end
function Ask.Heard(mapID, sender, nodes)
    local q = Ask.zones[mapID]
    if not q or nodes < ANSWER_MIN_NODES then return end
    local had = q.heard[sender]
    if not had then q.n = q.n + 1 end
    q.heard[sender] = (had or 0) + nodes
    if (had or 0) < q.fullAt and q.heard[sender] >= q.fullAt then q.full = q.full + 1 end
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------
local function RateOK(sender, count)
    local r = rate[sender]
    if not r or time() - r.start > RATE_WINDOW then
        r = { start = time(), count = 0 }
        rate[sender] = r
    end
    r.count = r.count + count
    return r.count <= RATE_MAX_NODES
end

local function FindNear(list, id, mapID, x, y)
    if not list then return end
    for _, n in ipairs(list) do
        if n.id == id and ns.Distance(mapID, x, y, n.x, n.y) <= MERGE_RADIUS then
            return n
        end
    end
end

local function DisplayName(id, item, nodeType)
    -- Prefer a name we already know for this object (in our own language)
    local known = ns.KnownName(id)
    if known then return known end
    if nodeType == "chest" then return L["Unknown Chest"] end -- loot says nothing about the name
    local name = item and item > 0 and C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(item)
    return name or (nodeType == "herb" and L["Unknown Herb"] or L["Unknown Ore"])
end

-- For those who want to see that sharing works: now and then one line in
-- chat with what other players' spots added (never more than one line every
-- few minutes). Off unless you turn it on (since 0.1.21, T9: the line was on
-- by default and read as chat spam). The choice is kept as announceOn = true;
-- the old announceOff (0.1.20 and before: true = turned off, nil = never
-- touched) is not asked any more - both mean "off" now.
local ANNOUNCE_DELAY, ANNOUNCE_GAP = 20, 180
local announce = { zones = {}, total = 0, lastAt = 0, pending = false, round = 0 }

-- The line that waits is thrown away, with what was counted for it. A
-- timer already on its way belongs to a round that is over and says nothing
-- (R1 S-N1; Codex, 13.11.2026: off and on again within a second - the timer
-- only asked the switch when its time had come, and the old line came).
local function AnnounceDrop()
    announce.zones, announce.total, announce.pending = {}, 0, false
    announce.round = announce.round + 1
end

-- The switch in the options
local function SetAnnounce(on)
    local db = DB()
    if not db then return end
    -- off by default (0.1.21, T9); the old "turned off" mark goes with the
    -- first choice made here
    db.announceOn = on and true or nil
    db.announceOff = nil
    if not on then AnnounceDrop() end
end

local function AnnounceImport(mapID)
    if DB().announceOn ~= true then
        if announce.pending then AnnounceDrop() end
        return
    end
    announce.zones[mapID] = (announce.zones[mapID] or 0) + 1
    announce.total = announce.total + 1
    if announce.pending then return end
    announce.pending = true
    local wait = math.max(ANNOUNCE_DELAY, announce.lastAt + ANNOUNCE_GAP - time())
    local round = announce.round
    C_Timer.After(wait, function()
        if announce.round ~= round then return end
        announce.pending = false
        -- turned off while the line waited: it is dropped, and what was
        -- counted for it is not said late (v0.1.22 S4; Codex, 12.11.2026, R3-N1)
        if DB().announceOn ~= true then
            announce.zones, announce.total = {}, 0
            return
        end
        announce.lastAt = time()
        local names = {}
        for zone in pairs(announce.zones) do
            names[#names + 1] = ns.GetZoneName and ns.GetZoneName(zone) or tostring(zone)
            if #names >= 3 then break end
        end
        if announce.total > 0 then
            ns.Print((L["%d spots shared by other players added (%s)."]):format(announce.total, table.concat(names, ", ")))
        end
        announce.zones, announce.total = {}, 0
    end)
end

-- What other players sent, over all sessions (ns.db.sync.counts): a spot
-- counts once per player who sent it, and only when it is taken (a new node:
-- right away from guild and friends, after the confirmations from others)
-- or when it confirms a node you know (a player not heard for it before).
-- Reports still waiting for confirmations are not counted here.
local function Counted(what, trusted)
    local db = DB()
    db.counts = db.counts or {}
    local c = db.counts
    c.received = (c.received or 0) + 1
    if what == "new" then
        c.new = (c.new or 0) + 1
        if trusted then c.trusted = (c.trusted or 0) + 1 else c.public = (c.public or 0) + 1 end
    else
        c.confirmed = (c.confirmed or 0) + 1
    end
end

-- (0.2.6-m1b) The node of a waiting report p - or, p nil, of a new spot from guild or friends taken at once (id, kind,
-- place, item; its one reporter who): the same node as the report with that one reporter would give, field for field
local function Import(mapID, p, id, nodeType, x, y, item, who)
    if p then id, nodeType, x, y, item = p.id, p.type, p.x, p.y, p.item end
    local rc = p and p.rc or 1
    ns.db.nodes[mapID] = ns.db.nodes[mapID] or {}
    local node = {
        id = id, name = DisplayName(id, item, nodeType), type = nodeType,
        x = x, y = y, count = rc, last = time(),
        item = item > 0 and item or nil, source = "sync",
        heard = rc, heardBy = {},
        -- named after its item (no name of ours for the object): never used
        -- as the object's name when our own loot is checked (Core.lua ObjectName)
        itemName = not ns.KnownName(id) or nil,
    }
    if p then
        for reporter in pairs(p.reporters or {}) do node.heardBy[reporter] = true end
    else
        node.heardBy[who] = true
    end
    table.insert(ns.db.nodes[mapID], node)
    stats.imported = stats.imported + 1
    ns.NotifyNodesChanged("add", mapID, node) -- adds just this pin, keeps the index current
    AnnounceImport(mapID)
end

-- Parked by self-healing (Route.lua leaves it out, Pins.lua fades it).
-- Harvesting it makes it your own node (source cleared, hits > 0): not parked.
local function IsParked(n)
    return (n and n.parked and n.source == "sync" and (n.hits or 0) == 0) and true or false
end

-- The zone a node is saved in (parking is rare: a plain search will do)
local function MapOf(n)
    for mapID, list in pairs(ns.db.nodes) do
        for _, x in ipairs(list) do
            if x == n then return mapID end
        end
    end
end

-- Parked or back: only this node's pins (they fade) and the route's node
-- list change. Telling everyone "all changed" would take every pin of the
-- continent off and on again for one node.
local function ParkChanged(n, mapID)
    mapID = mapID or MapOf(n)
    if ns.RouteNodeListChanged then ns.RouteNodeListChanged() end
    if mapID then
        ns.NotifyNodesChanged("update", mapID, n)
    else
        ns.NotifyNodesChanged()
    end
end

local function Unpark(n, why, mapID)
    if not n.parked then return end
    n.parked, n.healMisses, n.healAt, n.healFirst, n.healStay = nil, nil, nil, nil, nil
    stays[n] = nil
    Debug(("%s is back (%s)"):format(tostring(n.name), why))
    ParkChanged(n, mapID)
end

-- Route.lua calls this when the run target was found empty (not skipped,
-- not in combat). Returns true when the node was parked just now.
-- An empty visit counts once per stay: standing at the spot (or waiting
-- there through a stop and a new run) the route checks it again and again,
-- but that is still the same visit. The spot of the last counted visit is
-- kept on the node (n.healStay, world position) until you are seen clearly
-- away from it during a run (see NoteWhere).

-- Route.lua, every check of a run: where you are. pos() gives the player's
-- world position; leave: yards from the spot that count as gone from it.
local function NoteWhere(pos, leave)
    if not next(stays) then return end
    local px, py, inst = pos()
    if not px then return end
    for n in pairs(stays) do
        local s = n.healStay
        if not s or s.inst ~= inst or (px - s.wx) ^ 2 + (py - s.wy) ^ 2 > leave * leave then
            n.healStay, stays[n] = nil, nil
            if s then Debug(("left the spot of %s: its next empty visit counts again"):format(tostring(n.name))) end
        end
    end
end

-- at: { wx, wy, inst } of the spot (Route.lua); without it nothing is kept
local function SelfHeal(n, at)
    if not n or n.parked or n.source ~= "sync" or (n.hits or 0) > 0 then return end
    -- seen with your own eyes (tooltip), or more players than the first
    -- confirmations know it: real
    if n.seenAt or (n.heard or 0) > CONFIRMATIONS then return end
    -- still the stay of the last counted empty visit: not a visit of its own
    if n.healStay then return end
    local now = time()
    if n.healAt and now - n.healAt < HEAL_SPACING then return end
    if n.healAt and now - n.healAt > HEAL_RESET then
        n.healFirst, n.healMisses = nil, nil -- long ago: count from scratch
    end
    if at and at.wx then
        n.healStay = { wx = at.wx, wy = at.wy, inst = at.inst }
        stays[n] = true
    end
    n.healAt = now
    n.healFirst = n.healFirst or now
    n.healMisses = (n.healMisses or 0) + 1
    if n.healMisses < HEAL_MISSES or now - n.healFirst < HEAL_SPAN then return end
    n.parked = now
    ns.Print((L["%s was always empty and only came from other players: left out of routes until someone new reports it."]):format(n.name))
    Debug(("parked %s"):format(tostring(n.id)))
    ParkChanged(n)
    return true
end

---------------------------------------------------------------------------
-- An entry that is sent again (v0.1.23 P2)
--   Sven, 13.11.2026, /gcr perf: 580 messages and 4,460 nodes a minute,
--   380 ms a minute in the handlers - most of the nodes sent again and
--   again (six or seven players of 0.1.21 answer one question with the same
--   nodes). Every entry was taken apart, checked, and searched by distance:
--   among the known nodes of its kind, then among the waiting reports.
--   Now the text of an entry ("o1731,o,3000,3000,2770") that led to a known
--   node or to a waiting report is remembered per zone, with that node or
--   report. The same text again goes straight to it. What happens then is
--   the same code as before.
--   A remembered entry is only as good as the search would be now, so it
--   goes when the search could end differently:
--     - a node is added: what is remembered for its kind within twice the
--       merge radius of it (it could be the nearer one, or the first one);
--     - a node moved or changed ("update"): everything of that zone;
--     - anything else (deleted, cleared, imported in bulk): everything;
--     - a report leaves the waiting list: what pointed to it;
--     - the waiting list of a zone is another table than it was: not used.
--   Kept small: after EXACT_MAX remembered entries everything is dropped.
--   ns.SyncExactOff = true: the lookup is not used (the tests compare the
--   two ways with it).
---------------------------------------------------------------------------
local EXACT_MAX = 6000
local exact = {}       -- mapID -> entry text -> the known node or the waiting report it led to
local exactList = setmetatable({}, { __mode = "k" }) -- a waiting report -> the list it was found in
local exactCount = 0

local function ExactDrop(mapID)
    if mapID then
        exact[mapID] = nil
    else
        wipe(exact)
        exactCount = 0
    end
end

local function ExactKeep(mapID, entry, what, list)
    if ns.SyncExactOff then return end
    if exactCount >= EXACT_MAX then ExactDrop() end
    local zone = exact[mapID]
    if not zone then
        zone = {}
        exact[mapID] = zone
    end
    if zone[entry] == nil then exactCount = exactCount + 1 end
    zone[entry] = what
    if list then exactList[what] = list end
end

-- a report left the waiting list of mapID
local function ExactGone(mapID, p)
    local zone = exact[mapID]
    if not zone then return end
    for entry, what in pairs(zone) do
        if what == p then zone[entry] = nil end
    end
end

-- Core.lua tells every change of the nodes (NotifyNodesChanged)
table.insert(ns.nodeListeners, Wrap("Sync", function(kind, mapID, node)
    if kind == "add" and mapID and node then
        local zone = exact[mapID]
        if zone and node.x and node.y then
            for entry, what in pairs(zone) do
                if what.id == node.id and ns.Distance(mapID, node.x, node.y, what.x, what.y) <= 2 * MERGE_RADIUS + 1 then
                    zone[entry] = nil
                end
            end
        elseif zone then
            ExactDrop(mapID)
        end
    elseif kind == "update" and mapID then
        ExactDrop(mapID)
    else
        ExactDrop()
    end
end))

-- What arrived and is not counted by Counted (0.2.2 d1, honest counters;
-- Sync 2.0 analysis of 21.11.2026): the same player again for a spot or a
-- waiting report ("repeats"), and a spot HEARD_KEEP players confirmed
-- already ("full"). Over all sessions, like the counts above.
local function NotCounted(what)
    local db = DB()
    db.counts = db.counts or {}
    db.counts[what] = (db.counts[what] or 0) + 1
end

-- A node we know was named by `who`: remember that others know it too (for push suppression)
local function HeardKnown(known, who, mapID)
    known.heardBy = known.heardBy or {}
    if not known.heardBy[who] then
        local names = 0
        for _ in pairs(known.heardBy) do names = names + 1 end
        -- enough names known: more of them change nothing (and one
        -- player repeating himself can't push the count up)
        if names < HEARD_KEEP then
            known.heardBy[who] = true
            known.heard = (known.heard or 0) + 1
            Counted("confirmed")
            -- someone new has it: it is real after all
            if known.parked then Unpark(known, "reported by " .. who, mapID) end
        else
            NotCounted("full")
        end
    else
        NotCounted("repeats")
    end
end

-- A waiting report was named by `who`: one more reporter, and with enough of
-- them (or from guild and friends) it becomes a node
local function HeardPending(mapID, list, p, who, trusted, dry)
    if not p.reporters[who] then
        p.reporters[who] = true
        p.rc = p.rc + 1
    elseif not dry then
        NotCounted("repeats")
    end

    if trusted or p.rc >= CONFIRMATIONS then
        for i, q in ipairs(list) do
            if q == p then
                table.remove(list, i)
                break
            end
        end
        if dry then
            stress.imported = stress.imported + 1
        else
            ExactGone(mapID, p)
            if ns.OnPendingChanged then ns.OnPendingChanged(mapID, p, "remove") end
            Import(mapID, p)
            Counted("new", trusted)
            -- (0.2.6-m1b) the line only made when debug output is on (Debug says nothing else)
            if ns.db.debug then Debug(("imported %s in %d (%s)"):format(p.id, mapID, trusted and "trusted" or (p.rc .. " reports"))) end
        end
    end
end

-- (0.2.8 sync3) A zone we want reports for from strangers up to PendingCap.total: the one we are in, or one we asked
-- for (the channel or the guild) within QUERY_COOLDOWN - also when another player's question kept ours quiet (its
-- answers are ours). The others' reports were only heard: up to PendingCap.heard.
function PendingCap.Wanted(mapID, here, now)
    return mapID == here or now - (PendingCap.asked[mapID] or 0) < QUERY_COOLDOWN
        or now - (lastQuery[mapID] or 0) < QUERY_COOLDOWN or now - (lastQuery["g" .. mapID] or 0) < QUERY_COOLDOWN
end

local function HandleNode(mapID, entry, who, trusted, dry)
    -- the same entry as before (see above): straight to what it led to
    if not dry and not ns.SyncExactOff then
        local zone = exact[mapID]
        local what = zone and zone[entry]
        if what then
            local list = exactList[what]
            if not list then
                HeardKnown(what, who, mapID)
                return
            elseif list == DB().pending[mapID] then
                HeardPending(mapID, list, what, who, trusted, dry)
                return
            end
            zone[entry] = nil -- (the waiting list was replaced: search again)
        end
    end
    local id, code, xs, ys, items = strsplit(",", entry)
    -- Validation: only real game objects, valid type, plain whole numbers
    -- (tonumber alone lets "nan", "1e3" or hex through)
    if not (xs and ys and xs:match("^%d+$") and ys:match("^%d+$")) then return end
    if items and items ~= "" and not items:match("^%d+$") then return end
    local x, y, item = tonumber(xs), tonumber(ys), tonumber(items) or 0
    if item > MAX_ITEM_ID then return end
    local nodeType = CODE_TYPE[code or ""]
    if not (id and id:match("^o%d+$") and nodeType and x and y) then return end
    if x > 10000 or y > 10000 then return end
    -- a quest object (its item is a quest item, 0.2.1 A3): no herb or ore.
    -- A report without an item (0) can't tell: it comes in as before.
    if item > 0 and ns.IsQuestNode and ns.IsQuestNode(id, item) then return end
    x, y = x / 10000, y / 10000

    -- Already known: just remember that others know it too (for push suppression)
    local known = ns.FindNode(mapID, id, x, y, MERGE_RADIUS)
    if known then
        if not dry then
            ExactKeep(mapID, entry, known)
            HeardKnown(known, who, mapID)
        end
        return
    end

    -- Pending confirmations
    local root = dry and stress.pending or DB().pending
    root[mapID] = root[mapID] or {}
    local list = root[mapID]
    local p = FindNear(list, id, mapID, x, y)
    if not p then
        local mine = 0
        for _, q in ipairs(list) do
            if q.by == who then mine = mine + 1 end
        end
        if mine >= PENDING_PER_REPORTER then return end
        if not trusted and not dry then
            -- one stranger in all zones together, and all reports together:
            -- the oldest unconfirmed report goes (a flood can't block others for days)
            -- (0.2.8 sync3) his reports for the zones we want and for the others (heard) apart
            local here, now = ns.PlayerMap(), time()
            local heard = not PendingCap.Wanted(mapID, here, now)
            local total, theirs, all, oldest, oldestMap, oldestIndex = 0, 0, 0, nil, nil, nil
            local his, hisMap, hisIndex -- (sync3c) his oldest of the same kind (heard or wanted)
            for m, l in pairs(root) do
                local same = heard ~= PendingCap.Wanted(m, here, now)
                for i, q in ipairs(l) do
                    total = total + 1
                    if q.by == who then all = all + 1 end
                    if same and q.by == who then
                        theirs = theirs + 1
                        if not his or (q.first or 0) < (his.first or 0) then his, hisMap, hisIndex = q, m, i end
                    end
                    if not oldest or (q.first or 0) < (oldest.first or 0) then oldest, oldestMap, oldestIndex = q, m, i end
                end
            end
            if theirs >= (heard and PendingCap.heard or PendingCap.total) then
                -- the zones we want: no more of his, as before. (sync3c) The heard ones: his oldest heard report goes,
                -- the new one waits (a vote it would have been for another player's report is counted above, by FindNear)
                if not (heard and his) then return end
                -- (sync3d) one entry per new report: a full zone makes room below (its oldest, as in 0.2.7), not his
                if #list < PENDING_MAX_PER_ZONE then
                    table.remove(root[hisMap], hisIndex)
                    ExactGone(hisMap, his)
                    if ns.OnPendingChanged then ns.OnPendingChanged(hisMap, his, "remove") end
                    stats.heardFull = stats.heardFull + 1
                    total = total - 1
                    if oldest == his then
                        oldest = nil
                    elseif oldestMap == hisMap and oldestIndex > hisIndex then
                        oldestIndex = oldestIndex - 1
                    end
                end
            end
            -- (sync3e) 100 waiting reports of his in all zones together, as in 0.2.7: a new one that would take another
            -- player's place (a full zone, all reports full) is turned away. Below, his heard reports pass their 30 in
            -- full zones as in sync3d; at 100 the exchange above (his own oldest heard report goes, room left) still works.
            if all >= PendingCap.total and (#list >= PENDING_MAX_PER_ZONE or total >= PENDING_MAX_TOTAL) then return end
            if total >= PENDING_MAX_TOTAL and oldest then
                table.remove(root[oldestMap], oldestIndex)
                ExactGone(oldestMap, oldest)
                if ns.OnPendingChanged then ns.OnPendingChanged(oldestMap, oldest, "remove") end
            end
        end
        if #list >= PENDING_MAX_PER_ZONE then
            local gone = table.remove(list, 1) -- oldest unconfirmed report goes
            if not dry then ExactGone(mapID, gone) end
            if not dry and ns.OnPendingChanged then ns.OnPendingChanged(mapID, gone, "remove") end
        end
        -- (0.2.6-m1b) From guild or friends a new spot is taken at once. It no longer goes through the waiting list on
        -- its way (a report made, put in, remembered as an entry, taken out again, its "remove" told to the pins for a
        -- pin it never had): HeardPending did exactly this with it - one reporter, then the import. The node is the
        -- same, field for field; the list ends as it did (the oldest gone above when it was full).
        if trusted and not dry then
            Import(mapID, nil, id, nodeType, x, y, item, who)
            Counted("new", trusted)
            if ns.db.debug then Debug(("imported %s in %d (%s)"):format(id, mapID, "trusted")) end
            return
        end
        p = { id = id, type = nodeType, x = x, y = y, item = item, reporters = {}, rc = 0, first = time(), by = who }
        table.insert(list, p)
        -- new zones show single reports as grey pins (Pins.lua); an instant
        -- import (guild, friends) doesn't need one
        if not dry and not trusted and ns.OnPendingChanged then ns.OnPendingChanged(mapID, p, "add") end
    end
    if not dry then ExactKeep(mapID, entry, p, list) end
    HeardPending(mapID, list, p, who, trusted, dry)
end

local function OnNodes(body, sender, trusted, dry)
    local parts = { strsplit(";", body) }
    if not (parts[1] and parts[1]:match("^%d+$")) then return end
    local mapID = tonumber(parts[1])
    if not mapID or not C_Map.GetMapInfo(mapID) then return end
    if not RateOK(sender, #parts - 1) then
        if not dry then
            local cur = PerfNow()
            cur.overLimit = cur.overLimit + #parts - 1
        end
        Debug("rate limit hit by " .. sender)
        return
    end
    if not dry then
        local cur = PerfNow()
        cur.nodes = cur.nodes + #parts - 1
    end
    -- Someone answers a zone query: we may not need to answer ourselves, or
    -- not to the end (see AnswerStops). A harvest somebody shares is one node
    -- in a message - that is no answer.
    local a = answering[mapID]
    if a and not dry then AnswerHeard(a, sender, #parts - 1) end
    if not dry then Ask.Heard(mapID, sender, #parts - 1) end
    local who = ShortName(sender) -- (once a message, not once an entry)
    for i = 2, #parts do
        HandleNode(mapID, parts[i], who, trusted, dry)
    end
end

-- Nodes we can tell a newcomer about: our own harvests plus nodes that
-- reached us through sync and were confirmed (trusted or several reporters)
local function OwnNodes(mapID)
    local own = {}
    for _, n in ipairs(ns.db.nodes[mapID] or {}) do
        local ok = Shareable(n, mapID) or (n.source == "sync" and not IsParked(n) and n.id and n.id:match("^o%d+$") and n.type
            and not (ns.IsKnownSpawn and ns.IsKnownSpawn(mapID, n.id, n.x, n.y))
            and not (ns.IsQuestNode and ns.IsQuestNode(n.id, n.item)))
        if ok then own[#own + 1] = n end
    end
    return own
end

-- Is an answer worth its messages? (v0.1.22 S1; Sven's debug log,
-- 12.11.2026: "answered zone 1420 with 150 nodes (they knew 151)".) What
-- counts is what would really be sent - never more than RATE_MAX_NODES, the
-- others take no more from one player in a minute - against what the asker
-- knows: at least ANSWER_MORE_SHARE more and at least ANSWER_MORE_NODES more.
-- An asker who knows fewer than that many needs only as many more as he
-- knows, so somebody who knows nothing is told whatever there is. The two
-- numbers only say how many each side knows, not which: an answer of about
-- the asker's size is mostly what he has, and it costs a message per 8 nodes.
--   Never with one node, and never for one node more (R1 S-M2; Sven,
-- 13.11.2026): a message with a single node is a harvest for everyone who
-- hears it, not an answer - nobody could count it, so nobody stopped. That
-- node goes out with its next harvest. So the first packet of every answer
-- has two nodes or more (two always fit in one message).
local function WorthAnswering(ownCount, theirCount)
    -- (0.2.8 sync1: an answer is never more than ANSWER_BUDGET - before, RATE_MAX_NODES)
    local sent = math.min(ownCount, Budget.answers)
    local more = math.max(math.ceil(theirCount * ANSWER_MORE_SHARE), math.min(ANSWER_MORE_NODES, theirCount), ANSWER_MIN_NODES)
    return sent >= ANSWER_MIN_NODES and sent >= theirCount + more
end

local function OnQuery(body, sender, distribution)
    local mapID, theirCount = body:match("^(%d+):?(%d*)$")
    mapID, theirCount = tonumber(mapID), tonumber(theirCount) or 0
    if not mapID then return end
    -- a query costs like a few nodes: one player asking again and again is cut off
    if not RateOK(sender, 10) then return end
    -- a real question in the channel: its answers reach us too (a spammer's
    -- don't count: nobody answers those)
    if distribution ~= "GUILD" then heardQuery[mapID] = time() end
    if answering[mapID] then
        -- (0.2.8 sync2) the guild asks for the zone we wait to answer in the channel (a guild member asks both, the
        -- channel first): the answer goes to the guild - trusted there, taken whole, none of the 30 a stranger keeps.
        -- (0.2.8 sync2b; Codex' check of sync2, M2) Only when the same player asked in the channel (his name without the
        -- realm: the guild's sender may come without it). Another guild member's question took the public asker's
        -- whole answer: it stays, and the guild is answered apart after it, as far as the budget lets (a.guild).
        -- ... and the other way round: a public question from another player while a guild answer waits (the guild's
        -- question came first) - the answer goes to the channel, as before sync2 (the public asker keeps his 30), and
        -- the guild is answered apart after it. The same player asking both: the guild keeps it.
        -- (0.2.8 sync2c; Codex' check of sync2b, M2) Not the first public asker only: every one. A guild member and an
        -- outsider asking publicly, then the guild member in the guild, turned the answer to the guild - the outsider got
        -- none. Now Ask.Route decides on all who asked in the answer's wait.
        local a = answering[mapID]
        if not a.started then Ask.Route(a, distribution, sender, theirCount) end
        return
    end
    if time() - (answeredAt[mapID] or 0) < ANSWER_COOLDOWN then return end
    if #queue >= Budget.queueAnswers then return end
    local own = OwnNodes(mapID)
    -- Only answer if we can add something
    if not WorthAnswering(#own, theirCount) then return end
    if Busy() then return end
    -- Wait a random moment; if enough others answer first, stay quiet. The
    -- answer is kept in `answering` until its last packet is out: the others'
    -- answers are counted for it up to the moment our place is known.
    local a = { mapID = mapID, responders = {}, ahead = 0, went = 0, before = 0, sent = 0, packets = 0,
        public = {}, kin = {}, count = {} } -- (sync2c: who asked, where, and what they knew - Ask.Route)
    Ask.Route(a, distribution, sender, theirCount)
    answering[mapID] = a
    -- one answer to one recipient: as big as it may be, begun only with room (see below); the packets it queued
    local function Start(distribution, theirCount, own)
        -- (0.2.8 sync1) the send budget: what it has room for now, with everything that waits to go. Not worth an
        -- answer with that: none starts - quiet, and the zone's ANSWER_COOLDOWN is not taken (the next question for it
        -- may be answered); others answer meanwhile (we are none of the first three).
        -- (0.2.8 sync2) and in the channel, while the budget is wanted elsewhere (Budget.Busy: another zone's question
        -- within the window, or less room than a whole answer), no bigger than the asker can use: what he knows, the
        -- 30 new reports he keeps from us, the share that confirms other players' reports (Budget.confirm). In a quiet
        -- channel the answer stays whole: the first three answer the same nodes at the same time, their reports
        -- confirm each other packet by packet and the 30 never fill up (a shorter answer was just fewer nodes - the
        -- simulation's long answers learned 75 of 120). Without room for the 30 he
        -- keeps (`need`), a channel answer does not start: a shorter one took one of the first three places and the
        -- zone's ANSWER_COOLDOWN for less than he keeps, and the question was not asked again for it.
        local room = Budget.Room(GetTime())
        local fit = Budget.answers
        if distribution ~= "GUILD" and Budget.Busy(mapID, room) then fit = math.min(fit, theirCount + PENDING_PER_REPORTER + Budget.confirm) end
        local need = distribution ~= "GUILD" and math.min(#own, theirCount + PENDING_PER_REPORTER, Budget.answers) or 0
        if room < need or not WorthAnswering(math.min(#own, room, fit), theirCount) then
            stats.budgetNotStarted = stats.budgetNotStarted + 1
            Debug(("not answering zone %d: the send budget has room for %d nodes now (we know %d, they knew %d)"):format(mapID, room, #own, theirCount))
            return 0
        end
        answeredAt[mapID] = time()
        -- others take at most RATE_MAX_NODES from one player a minute, and the budget leaves an answer at most
        -- ANSWER_BUDGET (less what went or waits to go): send the best known ones, no more - a shorter answer, never
        -- one cut off by the receivers. "Shortened" counts the answers the budget's use made smaller than a free
        -- budget would have sent; (sync2) "sized" the channel answers made as big as the asker can use.
        local most = math.min(room, fit)
        if #own > most then
            if room < fit then
                stats.budgetShortened = stats.budgetShortened + 1
                Debug(("answer to zone %d shortened to %d of %d nodes: the send budget"):format(mapID, most, #own))
            elseif fit < Budget.answers then
                stats.answersSized = stats.answersSized + 1
            end
            table.sort(own, function(x, y) return (x.count or 0) > (y.count or 0) end)
            for i = #own, most + 1, -1 do own[i] = nil end
        end
        local packets = SendNodes(mapID, own, { distribution }, a)
        Debug(("answering zone %d with %d nodes in %d packets (they knew %d)"):format(mapID, #own, packets, theirCount))
        return packets
    end
    C_Timer.After(ANSWER_WAIT_MIN + math.random() * (ANSWER_WAIT_MAX - ANSWER_WAIT_MIN), function()
        a.started = true
        if a.ahead >= MAX_RESPONDERS then
            if answering[mapID] == a then answering[mapID] = nil end
            return
        end
        local packets = Start(a.to, a.their, own)
        -- (sync2b) another guild member asked meanwhile: the guild apart, after the channel's answer, with what the
        -- budget leaves (none of the 30 there: as big as it may be)
        if a.guild and a.to ~= "GUILD" and IsInGuild() then packets = packets + Start("GUILD", a.guild, OwnNodes(mapID)) end
        a.packets = packets
        if packets == 0 and answering[mapID] == a then answering[mapID] = nil end
    end)
end

-- Incoming load: process at most RECV_BUDGET messages per second
local function WithinBudget()
    local now = GetTime()
    local elapsed = now - recv.start
    if elapsed >= 1 then
        incomingRate = incomingRate * 0.5 + (recv.count / elapsed) * 0.5
        recv.start, recv.count, recv.processed = now, 0, 0
    end
    recv.count = recv.count + 1
    if recv.processed >= RECV_BUDGET then
        stats.dropped = stats.dropped + 1
        return false
    end
    recv.processed = recv.processed + 1
    return true
end

-- (0.2.4 a12 for the node messages; 0.2.5 a4/a5 for P and W - one function since the merge of 28.11.2026: WaysSend.lua
-- uses this one, ns.SyncOrigin) Where a channel message came from, by the fields of the event (its channel's number,
-- the 7th; its name, the 8th): "sync" from GathercraftSync (number `channel`), "other" from another channel,
-- "unknown" when the event does not say.
-- (0.2.5 a7, R1-M1: asked for every message when it comes - the answer to the last question is kept: the messages
-- of a channel all ask the same. The answer hangs on all three: the channel's number, the number field, the name
-- field.)
local lastChannel, lastID, lastName, lastFrom
local function Origin(channel, localID, name)
    if ns.AnySecret("sync heard origin", localID, name) then return "unknown" end
    if lastFrom and channel == lastChannel and localID == lastID and name == lastName then return lastFrom end
    lastChannel, lastID, lastName, lastFrom = channel, localID, name, nil
    local byNumber, byName
    if type(localID) == "number" and localID > 0 then byNumber = localID == channel end
    if type(name) == "string" and name ~= "" then
        local n, base = name:match("^(%d+)%.%s*(.+)$")
        if base then
            byName = base:lower() == "gathercraftsync" and tonumber(n) == channel
        else
            byName = name:lower() == "gathercraftsync"
        end
    end
    lastFrom = ((byNumber == false or byName == false) and "other") or ((byNumber or byName) and "sync") or "unknown"
    return lastFrom
end
ns.SyncOrigin = Origin

-- (0.2.4 a12) where a node message came from: the guild; a channel as Origin says ("unknown" too while the number
-- GathercraftSync has now is not known); "direct" for a whisper, the party or the raid - never an own message back
local function From(distribution, localID, name)
    if distribution == "GUILD" then return "guild" end
    if distribution ~= "CHANNEL" then return "direct" end
    local channel = WayChannel()
    if not channel then return "unknown" end
    return Origin(channel, localID, name)
end

local function Receive(prefix, text, distribution, sender, dry, localID, chanName, f5, f6, f9)
    if prefix == WAY_PREFIX then
        -- (0.2.5 S4a-2) the ways' own prefix: WaysSend's S.Heard takes what comes (0.2.5 a6: it puts the message
        -- in line, the ways' work frame looks at it; S4a-3: a W of another character from the public channel
        -- goes on from there to WaysReceive.lua, with a window of its own). None of it is a node message: it
        -- touches neither the node budget, nor the peer list, nor the node counters.
        -- (0.2.5 a4, R1 M1) with the event's own channel fields: where it came from decides what it counts as
        -- (0.2.5 a5) and the event's fields 5, 6 and 9 - /gcr ways heard shows only their types
        if not dry and ns.WaysSend and ns.WaysSend.Heard then ns.WaysSend.Heard(text, distribution, sender, localID, chanName, f5, f6, f9) end
        return
    end
    if prefix ~= PREFIX then
        -- (every addon's messages pass this handler)
        if not dry then
            local cur = PerfNow()
            cur.other = cur.other + 1
        end
        return
    end
    -- (0.2.5 S4a-2, F4.4 §1) a W under Gathercraft is wrongly addressed: it ends here, right after the
    -- prefix - before the node rate, the peer list and the 40 places of the second (only counted)
    if text:byte(1) == 87 then
        if not dry and ns.WaysSend and ns.WaysSend.Misaddressed then ns.WaysSend.Misaddressed() end
        return
    end
    if not DB().enabled then return end
    local msgKind, msgMap = text:match("^(%u):(%d+)")
    msgMap = tonumber(msgMap)
    if not dry then
        -- (0.2.4 a12, as WaysSend in 0.2.5 a5, R2-M1) the kind, where it came from and whether the sender is blocked
        -- before anything that learns who oneself is: a node message from another channel - or one the event does not
        -- say where from, or from a blocked player - right after the own one with the same text never makes its
        -- sender oneself. Only GathercraftSync and the guild, where the own messages come back, teach an own
        -- two-part name. A message from another channel is refused; one of unknown origin only if it looks like the
        -- own echo (own or not: nobody can tell - neither learned nor taken as somebody else's), the others as before.
        local kind = text:match("^(%u):")
        local from = From(distribution, localID, chanName)
        if from == "other" then
            perf.otherChannel = (perf.otherChannel or 0) + 1
            return
        end
        local mine = IsSelf(sender)
        if not mine and (kind == "N" or kind == "Q" or kind == "V") and not ns.SyncSenderBlocked(sender) then
            if from == "sync" or from == "guild" then
                mine = LearnSelf(sender, text)
            elseif from == "unknown" and SelfLike(sender, text) then
                perf.unknownOrigin = (perf.unknownOrigin or 0) + 1
                return
            end
        end
        -- our own messages come back from the channel: not worth a debug line
        if mine then
            perf.back = (perf.back or 0) + 1
            AnswerEcho(text)
            return
        end
        local cur = PerfNow()
        cur.msgIn = cur.msgIn + 1
        if ns.db.debug then
            local zone = msgMap and ns.GetZoneName and ns.GetZoneName(msgMap)
            Debug(("recv [%s] %s: %s%s"):format(distribution, sender, text:sub(1, 60),
                zone and ("  (" .. zone .. ")") or ""))
        end
    end
    if DB().blocked[ShortName(sender)] then return end
    if distribution == "CHANNEL" and not DB().public then return end
    if not WithinBudget() then
        if not dry then
            local cur = PerfNow()
            cur.overBudget = cur.overBudget + 1
        end
        return
    end

    if not dry then
        stats.received = stats.received + 1
        local peer = stats.peers[ShortName(sender)] or { asked = 0, nodes = 0 }
        stats.peers[ShortName(sender)] = peer
        peer.t, peer.map = time(), msgMap or peer.map
        if msgKind == "Q" then peer.asked = peer.asked + 1 end
        if msgKind == "N" then
            local _, count = text:gsub(";", ";")
            peer.nodes = peer.nodes + count
        end
    end

    local kind, body = text:match("^(%u):(.*)$")
    if kind == "N" then
        OnNodes(body, sender, not dry and IsTrusted(sender, distribution), dry)
    elseif kind == "Q" and not dry then
        OnQuery(body, sender, distribution)
    elseif kind == "V" and not dry then
        -- the player's version (see SayVersion): plain letters, digits, "." and "-"
        local v = body:match("^gc([%w%.%-]+)$")
        local peer = stats.peers[ShortName(sender)]
        if v and #v <= VERSION_MAX and peer then peer.version = v end
    end
end

---------------------------------------------------------------------------
-- Stress test: /gcr sync stress <messages per second> <seconds>
--   Feeds fake messages from 300 fake players into the receiver and
--   measures the cost. Nothing is stored or sent.
---------------------------------------------------------------------------
local function StressTest(perSecond, seconds)
    if stress then
        ns.Print("A stress test is already running.")
        return
    end
    perSecond = math.max(1, math.min(2000, perSecond or 200))
    seconds = math.max(1, math.min(60, seconds or 10))
    local mapID = ns.PlayerMap() or 1412
    stress = {
        sent = 0, ms = 0, imported = 0, pending = {},
        fpsMin = math.huge, fpsSum = 0, fpsN = 0,
        dropped = stats.dropped, start = GetTime(),
    }
    ns.Print(("Stress test: %d messages/s for %d s (fake data, nothing is stored)..."):format(perSecond, seconds))

    local acc = 0
    local ticker
    ticker = C_Timer.NewTicker(0.1, function()
        acc = acc + perSecond / 10
        while acc >= 1 do
            acc = acc - 1
            local parts = {}
            for k = 1, math.random(1, 6) do
                parts[k] = ("o%d,%s,%d,%d,2447"):format(900000 + math.random(1, 60),
                    math.random() < 0.5 and "h" or "o", math.random(0, 10000), math.random(0, 10000))
            end
            local text = "N:" .. mapID .. ";" .. table.concat(parts, ";")
            local t0 = debugprofilestop()
            Receive(PREFIX, text, "CHANNEL", "StressBot" .. math.random(1, 300), true)
            stress.ms = stress.ms + (debugprofilestop() - t0)
            stress.sent = stress.sent + 1
        end
        local fps = GetFramerate()
        stress.fpsMin = math.min(stress.fpsMin, fps)
        stress.fpsSum = stress.fpsSum + fps
        stress.fpsN = stress.fpsN + 1

        if GetTime() - stress.start >= seconds then
            ticker:Cancel()
            local s = stress
            local dropped = stats.dropped - s.dropped
            stats.dropped = s.dropped -- fake drops don't count in the real stats
            ns.Print("Stress test finished:")
            print(("  Messages: %d sent, %d processed, %d dropped by the budget (%d/s)"):format(
                s.sent, s.sent - dropped, dropped, RECV_BUDGET))
            print(("  CPU: %.3f ms per message, %.1f ms per second in total"):format(
                s.sent > 0 and s.ms / s.sent or 0, s.ms / seconds))
            print(("  FPS: average %.0f, lowest %.0f"):format(s.fpsSum / math.max(1, s.fpsN), s.fpsMin))
            print(("  Fake nodes that would have been confirmed: %d"):format(s.imported))
            stress = nil
        end
    end)
end

---------------------------------------------------------------------------
-- Channel handling
---------------------------------------------------------------------------
local function HideChannelFromChat()
    if not ChatFrame_RemoveChannel then return end
    for i = 1, NUM_CHAT_WINDOWS do
        local frame = _G["ChatFrame" .. i]
        if frame then pcall(ChatFrame_RemoveChannel, frame, CHANNEL) end
    end
end

-- (0.2.6 m4b; the tester's login with 0.2.6-m4: GathercraftSync in the game's list as /6, Gathercraft not in it until
-- a /reload) GathercraftSync's number as the game has it now: GetChannelName's, else its line in the channel list (a
-- channel the game joined at the login itself was listed while GetChannelName said none); nil when neither knows it
ChannelNumber = function()
    local id = GetChannelName(CHANNEL)
    if not ns.AnySecret("sync channel number", id) and type(id) == "number" and id > 0 then return id end
    if not GetChannelList then return end
    local ok, list = pcall(function() return { n = select("#", GetChannelList()), GetChannelList() } end)
    if not ok then return end
    for i = 1, list.n, 3 do
        local cid, name = list[i], list[i + 1]
        if ns.AnySecret("sync channel list", cid, name) then return end
        if type(cid) == "number" and cid > 0 and type(name) == "string" and name:lower() == CHANNEL:lower() then return cid end
    end
end
ns.SyncChannelNumber = function() return ChannelNumber() end

local function Joined()
    HideChannelFromChat()
    Debug("channel " .. CHANNEL .. " = " .. tostring(channelID))
    -- once after joining: which Gathercraft this is (0.2.2 d1)
    if channelID and channelID > 0 and not versionSaid.channel then
        versionSaid.channel = true
        SayVersion("CHANNEL")
    end
end

-- (0.2.6 m4b) A join is answered later, not in the call, and the game joins a channel of one's own at the login
-- itself - its number may come after the join. Until it is there: its number is looked for at every channel notice
-- and update of the list (the events are listened to only while it is missing), and the join is tried again after
-- 15, 45 and 105 s (one-shot timers, no ticker). Sync or the public channel off, or the channel left: it ends.
-- Before, the number was read once right after the join; when it was not there yet, nothing read it again.
local catchUp = { on = false, gen = 0, tries = 0 }
local catchFrame, LoginWaiting -- (the module's frame and the login join's state: made below, set there)
local CATCH_UP_WAIT = { 15, 30, 60 }
local CatchUpTry
-- (0.2.6-kanal1, Codex' check of m4b, M2) the two channel events are the login join's and the catch-up's: let go only
-- when neither waits any more (the login join let them go while a number was awaited - the list's update was missed)
local function ChannelEventsRelease()
    if catchUp.on or (LoginWaiting and LoginWaiting()) then return end
    catchFrame:UnregisterEvent("CHANNEL_UI_UPDATE")
    catchFrame:UnregisterEvent("CHAT_MSG_CHANNEL_NOTICE")
end
-- (0.2.6-kanal1, M3) the login's public question for the zone had no target (the number was missing): asked when it comes
local zoneAskOwed = false
local function CatchUpEnd()
    catchUp.on = false
    catchUp.gen = catchUp.gen + 1
    ChannelEventsRelease()
end
local function CatchUpRetry(gen)
    if gen ~= catchUp.gen or not catchUp.on then return end
    if CatchUpTry() then return end
    catchUp.tries = catchUp.tries + 1
    Debug(("channel: no number yet, joined again (%d)"):format(catchUp.tries))
    JoinTemporaryChannel(CHANNEL)
    if CatchUpTry() then return end
    local wait = CATCH_UP_WAIT[catchUp.tries + 1]
    if wait then C_Timer.After(wait, function() CatchUpRetry(gen) end) end
end
local function CatchUpArm()
    if catchUp.on then return end
    catchUp.on, catchUp.tries = true, 0
    catchUp.gen = catchUp.gen + 1
    catchFrame:RegisterEvent("CHANNEL_UI_UPDATE")
    catchFrame:RegisterEvent("CHAT_MSG_CHANNEL_NOTICE")
    local gen = catchUp.gen
    C_Timer.After(CATCH_UP_WAIT[1], function() CatchUpRetry(gen) end)
end
-- the number now, if it is there: taken (true); sync or the public channel off: ended
CatchUpTry = function()
    if not catchUp.on then return true end
    if not (DB().enabled and DB().public) then
        CatchUpEnd()
        return true
    end
    local id = ChannelNumber()
    if not id then return false end
    channelID = id
    CatchUpEnd()
    Debug("channel: the number came after the join")
    Joined()
    -- (0.2.6-kanal1, M3) once: the zone's public question of the login, with its rules (the cooldown, another
    -- player's question, the moment's wait) - only to the channel: the guild was asked at the login
    if zoneAskOwed then
        zoneAskOwed = false
        C_Timer.After(2, function() QueryZone(ns.PlayerMap(), nil, "CHANNEL") end)
    end
    return true
end

local function JoinChannel()
    if not DB().enabled or not DB().public then return end
    -- (0.2.6-kanal1, M2) a join under way (its number awaited): the same one for the login, /gcr sync on and the public
    -- switch - no second call to the game; its number taken if it is there now
    if catchUp.on then
        CatchUpTry()
        return
    end
    local id = ChannelNumber()
    if not id then
        JoinTemporaryChannel(CHANNEL)
        id = ChannelNumber()
    end
    channelID = id
    if not id then
        -- (0.2.6 m4b) not there yet: taken when it comes
        CatchUpArm()
        return
    end
    Joined()
end

local function LeaveChannel()
    if catchUp.on then CatchUpEnd() end
    zoneAskOwed = false
    -- (0.2.6-kanal1, N1) a membership only in the channel list is left too
    if ChannelNumber() then
        LeaveChannelByName(CHANNEL)
    end
    channelID = nil
    channelGen = channelGen + 1 -- (0.2.4 a13) what waits for the channel was made for the join that ends here
    versionSaid.channel = nil -- (joined again: said again)
end

local function CurrentZoneQuery()
    local mapID = ns.PlayerMap()
    QueryZone(mapID)
end

-- A farm run through other zones: ask for those too, so new spots others
-- found there are in the route from the start. A few zones only (the ones
-- the route reaches first), one after another - never the whole world.
local ROUTE_QUERY_MAX = 5     -- zones asked for per run
local ROUTE_QUERY_GAP = 15    -- seconds between them
local function QueryRouteZones(mapIDs)
    if not DB().enabled then return end
    for _, mapID in ipairs(mapIDs) do PendingCap.asked[mapID] = time() end -- (sync3b: a farm run's zones are ours)
    -- not in the public channel (yet): the zone cooldown doesn't count there,
    -- so don't ask at all (the current zone is asked once we are in)
    if DB().public and not (channelID and channelID > 0) then return end
    local here = ns.PlayerMap()
    local n = 0
    for _, mapID in ipairs(mapIDs) do
        if mapID ~= here and #QueryTargets(mapID) > 0 and n < ROUTE_QUERY_MAX then
            n = n + 1
            C_Timer.After(n * ROUTE_QUERY_GAP, function() QueryZone(mapID) end)
        end
    end
    if n > 0 then Debug(("route: asking for %d more zone(s)"):format(n)) end
end

---------------------------------------------------------------------------
-- Commands: /gcr sync [on|off|public|ask|stress|block <name>|unblock <name>]
---------------------------------------------------------------------------
local function CountPending()
    local n = 0
    for _, list in pairs(DB().pending) do n = n + #list end
    return n
end

local OrderLine -- (0.2.4 a21) GathercraftSync before the zone channels: the line, or nil (below)
local function Status()
    local peers, now, recent = 0, time(), {}
    for name, p in pairs(stats.peers) do
        if now - p.t < 3600 then
            peers = peers + 1
            recent[#recent + 1] = { name = name, p = p }
        end
    end
    table.sort(recent, function(a, b) return a.p.t > b.p.t end)
    ns.Print((L["Sync %s, public channel %s (%s), guild %s."]):format(
        DB().enabled and L["|cff00ff00ON|r"] or L["|cffff0000OFF|r"],
        DB().public and "on" or "off",
        -- (0.2.4 a13) the number GathercraftSync has now (the one of the join may be another channel's by then); "?" while
        -- the game gives none - its messages wait
        (channelID and channelID > 0) and ("#" .. (WayChannel() or "?")) or L["not joined"],
        IsInGuild() and "yes" or "no"))
    -- (0.2.4 a21) GathercraftSync before the zone channels (from an older version): the line, as long as it is so
    local orderLine = OrderLine and OrderLine()
    if orderLine then print("  " .. orderLine) end
    print((L["  Players seen (1h): %d   Messages received: %d   Incoming: %.1f/s"]):format(
        peers, stats.received, incomingRate))
    print((L["  Imported this session: %d   Waiting for confirmation: %d"]):format(stats.imported, CountPending()))
    local c = DB().counts or {}
    print((L["  Received from other players (all sessions): %d spots, %d new (%d guild/friends, %d public, confirmed), %d confirm spots you know"]):format(
        c.received or 0, c.new or 0, c.trusted or 0, c.public or 0, c.confirmed or 0))
    -- (0.2.2 d1) what arrived and is not counted there
    print((L["  Received but not counted (all sessions): %d repeats (the same player again), %d for spots already confirmed by %d players"]):format(
        c.repeats or 0, c.full or 0, HEARD_KEEP))
    print((L["  Not sent (already known): %d   Not sent (busy): %d   Dropped (budget): %d"]):format(
        stats.skippedKnown, stats.skippedBusy, stats.dropped))
    -- (0.2.8 sync1) the send budget: the nodes the receivers count of us in the window now, the most since login, and
    -- what it held back
    print((L["  Send budget: %d of %d nodes in the last %d s, at most %d since login; answers not started for it: %d, shortened: %d; waited %d times"]):format(
        Budget.Spent(GetTime()), Budget.limit, Budget.window, stats.budgetPeak, stats.budgetNotStarted, stats.budgetShortened, stats.budgetWaited))
    print((L["  Refused by the game when sending (since login): %d throttled, %d channel throttled, %d channel not valid"]):format(
        sendRefused.throttled, sendRefused.chanThrottled, sendRefused.badChannel))
    print((L["  Confirmations needed: %d (guild and friends count instantly)"]):format(CONFIRMATIONS))
    -- the versions of the players of the last hour (0.2.2 d1): a player's
    -- version is heard once, when he joins - who was online before you, or
    -- runs a version before 0.2.2, is "no version heard"
    local versions, unheard, parts = {}, 0, {}
    for _, r in ipairs(recent) do
        if r.p.version then versions[r.p.version] = (versions[r.p.version] or 0) + 1 else unheard = unheard + 1 end
    end
    local order = {}
    for v, n in pairs(versions) do order[#order + 1] = { v = v, n = n } end
    table.sort(order, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.v > b.v end)
    for _, e in ipairs(order) do parts[#parts + 1] = ("%s: %d"):format(e.v, e.n) end
    parts[#parts + 1] = (L["no version heard: %d"]):format(unheard)
    print((L["  Versions of the players seen (1h): %s"]):format(table.concat(parts, " · ")))
    -- who was active where: tells whether someone shared nodes or only asked
    for i = 1, math.min(8, #recent) do
        local r = recent[i]
        local zone = r.p.map and ns.GetZoneName and ns.GetZoneName(r.p.map) or "?"
        local what = (r.p.nodes > 0 and (L["%d nodes shared"]):format(r.p.nodes))
            or (r.p.asked > 0 and L["only asked for nodes"]) or "-"
        print(("  |cffffd100%s|r  %s  ·  %s  ·  %d min  ·  %s"):format(r.name, zone, what,
            math.floor((now - r.p.t) / 60), r.p.version or "-"))
    end
end

local function Command(rest)
    local cmd, arg = (rest or ""):match("^(%S*)%s*(.-)$")
    cmd = cmd:lower()
    local db = DB()
    if cmd == "on" then
        db.enabled = true
        JoinChannel()
        ns.Print(L["Sync enabled."])
    elseif cmd == "off" then
        db.enabled = false
        LeaveChannel()
        ns.Print(L["Sync disabled."])
    elseif cmd == "public" then
        db.public = not db.public
        if db.public then JoinChannel() else LeaveChannel() end
        ns.Print(L["Public sync "] .. (db.public and "on" or L["off (guild and friends only)"]) .. ".")
    elseif cmd == "block" and arg ~= "" then
        db.blocked[arg] = true
        ns.Print(L["Ignoring sync data from "] .. arg .. ".")
    elseif cmd == "unblock" and arg ~= "" then
        db.blocked[arg] = nil
        ns.Print(L["No longer ignoring "] .. arg .. ".")
    elseif cmd == "ask" then
        wipe(lastQuery)
        CurrentZoneQuery()
        ns.Print(L["Asked other players for nodes in this zone."])
    elseif cmd == "stress" then
        local a, b = arg:match("^(%d*)%s*(%d*)$")
        StressTest(tonumber(a), tonumber(b))
    else
        Status()
        print("  /gcr sync on|off | public | ask | stress [msg/s] [sec] | block <name> | unblock <name>")
    end
end

---------------------------------------------------------------------------
-- Init
---------------------------------------------------------------------------
-- Drop old unconfirmed reports
local function DropOldPending(s)
    for mapID, list in pairs(s.pending) do
        for i = #list, 1, -1 do
            local maxAge = (ns.HasKnownSpawns and ns.HasKnownSpawns(mapID)) and PENDING_MAX_AGE or PENDING_MAX_AGE_NEW
            if time() - (list[i].first or 0) > maxAge then
                ExactGone(mapID, table.remove(list, i))
            end
        end
        if #list == 0 then s.pending[mapID] = nil end
    end
end
ns.DropOldPending = function() DropOldPending(ns.db.sync) end -- for the tests (tools/smoke_test.lua)

local frame = CreateFrame("Frame")
catchFrame = frame -- (0.2.6 m4b: the catch-up after the join listens with it)
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("CHAT_MSG_ADDON")
frame:RegisterEvent("ZONE_CHANGED_NEW_AREA")

---------------------------------------------------------------------------
-- (0.2.4 a16, order part 2; a player on Discord: GathercraftSync landed on
-- /1) The join after the login, once, behind General. A channel gets the
-- lowest free number, and a slow client had no General yet when the fixed
-- 8 s were over. Now the join waits for a zone channel (General, Trade, ...)
-- in the channel list: 8 s after the login at the earliest, 30 s at the
-- latest (an instance, no General).
-- (0.2.4 a18, Codex' check of a17) What tells is the channel list alone:
-- one of the game's server channels in GetChannelList (ZoneListed), looked
-- at at 8 s and at every channel notice (CHAT_MSG_CHANNEL_NOTICE) or list
-- update (CHANNEL_UI_UPDATE) while it waits. A notice is only the cue to
-- look - nothing of it is kept: in a16/a17 a notice counted on its own, and
-- a zone channel left again could leave one behind (told by its id and by
-- its base name, left by its id). The list lagging behind at the login: the
-- join comes with its next update; General never in the list: at 30 s.
-- Two one-shot timers, and the two events only while it waits: no ticker.
-- Nothing else is left, moved or set.
-- Nothing to wait for at 8 s: sync or the public channel off (JoinChannel
-- does nothing then, as before), or GathercraftSync in the list already (a
-- /reload: nothing to order).
---------------------------------------------------------------------------
local loginJoin             -- nil (not armed), "early" (before 8 s), "wait", "done"
LoginWaiting = function() return loginJoin == "early" or loginJoin == "wait" end
local loginGen, loginAt = 0, 0

-- the strings among the values (GetChannelList: id, name, disabled, ...); one that cannot be read: none at all
local function Names(...)
    local t = {}
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        if ns.AnySecret("sync channel list", v) then return {} end
        if type(v) == "string" then t[#t + 1] = v end
    end
    return t
end

-- whether a zone channel is in the channel list: its name (or the part before " - ") one of the game's server channels
local function ZoneListed()
    if not (GetChannelList and EnumerateServerChannels) then return false end
    local okS, server = pcall(function() return Names(EnumerateServerChannels()) end)
    local okL, list = pcall(function() return Names(GetChannelList()) end)
    if not (okS and okL) then return false end
    local isServer = {}
    for _, name in ipairs(server) do isServer[name] = true end
    for _, name in ipairs(list) do
        if name ~= CHANNEL and (isServer[name] or isServer[name:match("^(.-) %- ") or ""]) then return true end
    end
    return false
end

local function LoginJoin(why)
    if loginJoin ~= "wait" then return end
    loginJoin = "done"
    JoinChannel()
    -- (0.2.6-kanal1, M2) the events stay while the number is awaited
    ChannelEventsRelease()
    -- (0.2.6-kanal1, M3) no number yet: the public question goes when it comes
    zoneAskOwed = catchUp.on
    Debug(("login join: %s (%.1f s after the login)"):format(why, GetTime() - loginAt))
    C_Timer.After(2, CurrentZoneQuery)
end

-- from 8 s on, at every event while it waits: the join now when there is nothing (more) to wait for - (0.2.4 a18) a
-- zone channel in the list now; when tells the debug line
local function LoginJoinTry(when)
    if loginJoin ~= "wait" then return end
    if not (DB().enabled and DB().public) then return LoginJoin("sync or the public channel off") end
    -- (0.2.6-kanal1, N1) by the shared look: also a membership only in the channel list
    if ChannelNumber() then
        return LoginJoin("in " .. CHANNEL .. " already")
    end
    if ZoneListed() then return LoginJoin("a zone channel in the list at " .. when) end
end

-- the login; told twice while it waits, the first one's timers stay. Returns the login's number for its timers.
local function LoginJoinArm()
    if loginJoin == "early" or loginJoin == "wait" then return loginGen end
    loginGen, loginJoin, loginAt = loginGen + 1, "early", GetTime()
    frame:RegisterEvent("CHANNEL_UI_UPDATE")
    frame:RegisterEvent("CHAT_MSG_CHANNEL_NOTICE")
    local gen = loginGen
    C_Timer.After(JOIN_LATEST, function()
        -- (0.2.4 a19, Codex' check of a18) what was seen until now - the list is not read again for a line
        if gen == loginGen then LoginJoin(JOIN_LATEST .. " s, no zone channel seen in the list") end
    end)
    return gen
end
local function LoginJoinEight(gen)
    if gen ~= loginGen or loginJoin ~= "early" then return end
    loginJoin = "wait"
    LoginJoinTry(JOIN_DELAY .. " s")
end

---------------------------------------------------------------------------
-- (0.2.4 a21, Sven's live test with a20) GathercraftSync on /1 from an
-- older version: the game keeps a channel of one's own over the logout and
-- joins it at the login itself, before General - the login join sees "in it
-- already" and joins nothing. Seen now: once a zone channel is in the list,
-- looked at where the login join looks (8 s, a channel notice, the list's
-- update - also when the join is done already), at 30 s at the latest.
-- GathercraftSync's number below the lowest number of a zone channel: said
-- once a session in the chat, and in /gcr sync while it is so. Nothing is
-- joined, left or moved for it: the player's /leave and a relog put it
-- behind, as a new join. Sync or the public channel off: nothing. Its own
-- frame for the two events; the login join's stay as they are.
---------------------------------------------------------------------------
local orderCheck            -- nil (not armed), "early" (before 8 s), "wait", "done"
local orderGen = 0
local orderTold             -- the line was said this session
local orderFrame = CreateFrame("Frame")

local function Pack(...) return { n = select("#", ...), ... } end

-- GathercraftSync's number, and the lowest numbered zone channel's number and name (as the client gives it) in the
-- channel list (GetChannelList: number, name, disabled, ...); nothing when the list cannot be read
local function ChannelOrder()
    if not (GetChannelList and EnumerateServerChannels) then return end
    local okS, server = pcall(function() return Names(EnumerateServerChannels()) end)
    local okL, list = pcall(function() return Pack(GetChannelList()) end)
    if not (okS and okL) then return end
    local isServer = {}
    for _, name in ipairs(server) do isServer[name] = true end
    local mine, zoneID, zoneName
    for i = 1, list.n, 3 do
        local id, name = list[i], list[i + 1]
        if ns.AnySecret("sync channel order", id, name) then return end
        if type(id) == "number" and type(name) == "string" then
            if name == CHANNEL then
                mine = id
            elseif (isServer[name] or isServer[name:match("^(.-) %- ") or ""]) and (not zoneID or id < zoneID) then
                zoneID, zoneName = id, name
            end
        end
    end
    return mine, zoneID, zoneName
end

-- the line for one look at the list (GathercraftSync's number, the first zone channel's number and name), or nil;
-- (0.2.4 release, Codex' check of a21, N1) it says what to do and how to look, it promises no place
local function LineOf(mine, zoneID, zoneName)
    if not (mine and zoneID and mine < zoneID) then return end
    local name = ns.Readable(zoneName, "sync channel order") or "General"
    return (L["your sync channel is on /%d, before %s. To fix it: type /leave GathercraftSync and log out once, then check with /chatlist."]):format(mine, name)
end
OrderLine = function()
    if not (DB().enabled and DB().public) then return end
    return LineOf(ChannelOrder())
end

local function OrderDone(why)
    orderCheck = "done"
    orderFrame:UnregisterEvent("CHANNEL_UI_UPDATE")
    orderFrame:UnregisterEvent("CHAT_MSG_CHANNEL_NOTICE")
    Debug(("channel order: %s (%.1f s after the login)"):format(why, GetTime() - loginAt))
end

-- from 8 s on, at every channel event while it waits, and at 30 s (last): decided once a zone channel is in the list
local function OrderTry(when, last)
    if orderCheck ~= "wait" then return end
    if not (DB().enabled and DB().public) then return OrderDone("sync or the public channel off") end
    -- one look at the list: what is decided and what is said
    local mine, zoneID, zoneName = ChannelOrder()
    if not zoneID then
        if last then OrderDone(JOIN_LATEST .. " s, no zone channel in the list") end
        return
    end
    if not mine then
        -- (0.2.4 release, Codex' check of a21, M1) in GathercraftSync by its name, its line not in the list yet: on at
        -- the next update, 30 s at the latest - then it ends quietly
        local id = GetChannelName(CHANNEL)
        if not ns.AnySecret("sync channel number", id) and type(id) == "number" and id > 0 then
            if last then OrderDone(JOIN_LATEST .. " s, " .. CHANNEL .. "'s line not in the list") end
            return
        end
    end
    local line = LineOf(mine, zoneID, zoneName)
    if line and not orderTold then
        orderTold = true
        ns.Print(line)
    end
    OrderDone(("%s /%s, the first zone channel /%d, at %s"):format(CHANNEL, tostring(mine or "-"), zoneID, when))
end

-- the login (told twice while it waits: the first one's timers stay); returns the login's number for its timers
local function OrderArm()
    if orderCheck == "early" or orderCheck == "wait" then return orderGen end
    orderGen, orderCheck = orderGen + 1, "early"
    local gen = orderGen
    C_Timer.After(JOIN_LATEST, function() if gen == orderGen then OrderTry(JOIN_LATEST .. " s", true) end end)
    return gen
end
local function OrderEight(gen)
    if gen ~= orderGen or orderCheck ~= "early" then return end
    orderCheck = "wait"
    orderFrame:RegisterEvent("CHANNEL_UI_UPDATE")
    orderFrame:RegisterEvent("CHAT_MSG_CHANNEL_NOTICE")
    OrderTry(JOIN_DELAY .. " s")
end
orderFrame:SetScript("OnEvent", Wrap("Sync", function(_, event)
    OrderTry(event == "CHANNEL_UI_UPDATE" and "the list's update" or "a channel notice")
end))
ns.SyncOrderToldReset = function() orderTold = nil end -- for the tests (tools/smoke_test.lua): a new session

frame:SetScript("OnEvent", function(self, event, ...)
    if event == "PLAYER_LOGIN" then
        local db = ns.db
        db.sync = db.sync or {}
        local s = db.sync
        if s.enabled == nil then s.enabled = true end
        if s.public == nil then s.public = true end
        s.pending = s.pending or {}
        s.blocked = s.blocked or {}
        Budget.Load() -- (0.2.8 sync2b) what went in the last 65 s before a /reload still counts
        -- per realm and faction: an alt elsewhere talks to other players
        local scope = (GetNormalizedRealmName() or "") .. "-" .. (UnitFactionGroup and UnitFactionGroup("player") or "")
        if type(s.lastQuery) ~= "table" then s.lastQuery = {} end
        for key, list in pairs(s.lastQuery) do
            if type(list) ~= "table" then
                s.lastQuery[key] = nil
            else
                for mapID, t in pairs(list) do
                    if time() - t >= QUERY_COOLDOWN then list[mapID] = nil end
                end
                if not next(list) then s.lastQuery[key] = nil end
            end
        end
        s.lastQuery[scope] = s.lastQuery[scope] or {}
        lastQuery = s.lastQuery[scope]

        -- spots of counted empty visits you were not seen leaving yet (kept over a reload)
        for _, list in pairs(ns.db.nodes or {}) do
            for _, n in ipairs(list) do
                if n.healStay then stays[n] = true end
            end
        end

        DropOldPending(s)

        playerName = (ns.Readable(UnitName("player"), "sync") or "") .. "-" .. (GetNormalizedRealmName() or "")
        C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
        -- (one ticker, whatever tells us about the login twice: two would send two
        -- packets of an answer before the first has come back, see AnswerStops)
        if not sendTicker then
            sendTicker = C_Timer.NewTicker(SEND_INTERVAL, function()
                local t0 = debugprofilestop()
                SendNext()
                PerfTime(t0)
            end)
        end
        -- (0.2.4 a16) the channel behind General: at 8 s, or when a zone channel comes, 30 s at the latest (LoginJoin);
        -- the zone's question 2 s after that join, as before
        local gen = LoginJoinArm()
        local orderAt = OrderArm() -- (0.2.4 a21) GathercraftSync before the zone channels, from an older version
        C_Timer.After(JOIN_DELAY, function()
            LoginJoinEight(gen)
            OrderEight(orderAt)
            -- once per login in the guild: which Gathercraft this is (0.2.2 d1)
            if DB().enabled and IsInGuild() and not versionSaid.guild then
                versionSaid.guild = true
                SayVersion("GUILD")
            end
        end)
    elseif event == "CHAT_MSG_CHANNEL_NOTICE" then
        -- (0.2.4 a18) a channel joined or left while the join after the login waits: only the cue to look at the list,
        -- nothing of the notice is read or kept
        LoginJoinTry("a channel notice")
        if catchUp.on then CatchUpTry() end -- (0.2.6 m4b: the number after the join)
    elseif event == "CHANNEL_UI_UPDATE" then
        LoginJoinTry("the list's update")
        if catchUp.on then CatchUpTry() end
    elseif event == "CHAT_MSG_ADDON" then
        -- (the 7th and 8th fields: the channel's number and name, for a CHANNEL message - read by the node receiving
        -- (0.2.4 a12) and by WaysSend; the 5th, 6th and 9th go to WaysSend as well: /gcr ways heard shows their types)
        local prefix, text, distribution, sender, f5, f6, localID, chanName, f9 = ...
        if ns.AnySecret("CHAT_MSG_ADDON", prefix, text, distribution, sender) then return end
        local t0 = debugprofilestop()
        Receive(prefix, text, distribution, sender, false, localID, chanName, f5, f6, f9)
        PerfTime(t0)
    elseif event == "ZONE_CHANGED_NEW_AREA" then
        if ns.db and ns.db.sync then
            C_Timer.After(3, CurrentZoneQuery)
        end
    end
end)

ns.SyncShare = ShareHarvest
ns.SyncQueryRouteZones = QueryRouteZones
-- unconfirmed reports of one zone (grey pins in zones without known spawn points)
ns.SyncSelfHeal = SelfHeal
ns.SyncNoteWhere = NoteWhere
ns.IsParked = IsParked
-- For the options: players seen in the last hour, spots received this session, waiting
ns.SyncSummary = function()
    local peers, now = 0, time()
    for _, p in pairs(stats.peers) do
        if now - p.t < 3600 then peers = peers + 1 end
    end
    local joined = channelID and channelID > 0
    return peers, stats.imported, CountPending(), joined
end
ns.SyncUnpark = Unpark
-- over all sessions: received, new, confirmations, new from guild and friends, new from others
ns.SyncCounts = function()
    local c = (ns.db and ns.db.sync and ns.db.sync.counts) or {}
    return c.received or 0, c.new or 0, c.confirmed or 0, c.trusted or 0, c.public or 0
end
ns.SyncPending = function(mapID)
    local db = ns.db and ns.db.sync
    return db and db.pending and db.pending[mapID]
end
ns.SyncDisplayName = DisplayName
ns.SyncCommand = Command
ns.SyncSetAnnounce = SetAnnounce
ns.SyncPerf = Perf
ns.SyncStatsRef = stats -- (the tests: what the node budget let through and dropped)
-- (0.2.8 sync1; the tests and tools/sync_stress.lua) the send budget: its numbers, what it counts now, and what it held back
ns.SyncBudgetLoad = Budget.Load -- (0.2.8 sync2b; the tests) what a login does with the budget
ns.SyncBudget = function()
    return { budget = Budget.limit, window = Budget.window, answers = Budget.answers, spent = Budget.Spent(GetTime()), peak = stats.budgetPeak,
        notStarted = stats.budgetNotStarted, shortened = stats.budgetShortened, waited = stats.budgetWaited,
        -- (0.2.8 sync2) the answer's share to confirm, the questions asked again, the channel answers made smaller for the asker
        confirm = Budget.confirm, askedAgain = stats.askedAgain, sized = stats.answersSized,
        -- (0.2.8 sync3) the limit per player for heard zones; (sync3c) the reports that pushed out an older one there
        heard = PendingCap.heard, heardFull = stats.heardFull }
end
-- (/gcr perf on: the event script above, measured while it is on)
frame:SetScript("OnEvent", Wrap("Sync", frame:GetScript("OnEvent")))
