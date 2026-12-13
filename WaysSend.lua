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
--   (0.2.5 a4, R1 M2) Keys in rest go first, also ones after the cursor (a
--   full rest never waits behind a blocked cursor); one after the cursor
--   that went from rest is kept in waysPass[zone].ahead (500 at the most,
--   saved, so over /reload too) and the cursor passes it without sending it
--   again; it leaves ahead when the cursor is past it.
--   Done: the cursor at the end and rest empty -> waysShared[zone] = cut - 1.
--   At most 3 passes open at once.
--   Nothing is written into the saved data before a pass begins - with
--   sharing off, nothing at all ("off = today").
--
-- (0.2.6-teilen1) "Schlaues Teilen" (concept of 01.12.2026: F1 §2-§4, F2,
-- F2.1, F2.2, F2.3): a pass has two phases, saved as waysPass[zone].phase.
--   Phase 1 goes through the due keys as above and sends the pieces of
--   step 1: not confirmed here - fewer than two OTHER characters have
--   reported this very piece (zone, square, direction; booked, within 90
--   days) - or carrying something the others do not know: walked normally
--   where they only fell, or a higher step of the cost. A piece of step 2 -
--   confirmed by two others, nothing better - is put back: its key goes
--   into waysPass[zone].later (ascending, saved; 2,000 a zone and 10,000 in
--   all at the most - with the list full the piece is sent in phase 1 as
--   any other). The cursor passes it. Nothing is ever left out.
--   Phase 2 begins when the cursor is at the end. It sends exactly the keys
--   of later, whatever became of their confirmation; a key leaves later
--   when its message went with success or its piece is gone. The pass is
--   done - the mark set - when later and rest are empty.
--   With "Use shared ways" off nothing counts: every piece is step 1. With
--   it on, only what is booked counts: while a message is being taken in or
--   the store is not looked through (R.Job(), R.Usable()) the step is not
--   taken - the piece waits for the next work frame; after 5 s of that,
--   pieces are step 1 until the store can be read again.
--   Between the zones: a first phase before any second one. A pass in
--   phase 2 gives its place to a zone whose first phase is due (it rests:
--   waysPass[zone].resting, all of it saved) and comes back when no first
--   phase waits. A message of a second phase goes only when no first
--   phase's message is made or can be made, and window and day allow it.
--   A pass without a phase (begun by a build before this one) ends as it
--   began.
-- (0.2.6-teilen4; Codex' check of teilen2: B1, V1, V2, V4)
--   A zone whose size the map does not give now (ns.PathsGrid: nil) is not
--   worked at all: no key of it can be looked at, so none is taken for
--   gone, nothing closes, no mark is set. Its pass holds no place meanwhile
--   (pass.resting with pass.nogrid) and comes back with the size.
--   A piece written after its pass began (its day after cut - 1) is not
--   this pass's any more, wherever it is met - at the cursor, in rest, in
--   later, in a message made: it comes with the next pass, once.
--   What rest holds takes its step as any piece when it may go again; and
--   the rest of a pass in its second phase is first work - looked at before
--   any second phase's message.
--   (0.2.6-teilen5) Also the rest of a second-phase pass that rests without
--   a place: only its rest is looked through, the pass rests on.
--   The state, the own sender code and whether the store can be read are
--   asked once for a bite of work, not for every key.
---------------------------------------------------------------------------
local S = {}
ns.WaysSend = S
local REST_MAX, OPEN_MAX, MSG_STEPS = 500, 3, 240
-- (0.2.6-teilen1) the keys put back for the second phase: a zone's list and all lists together; the seconds a
-- piece's step may wait for the store to be readable
local LATER_ZONE, LATER_ALL, HOLD = 2000, 10000, 5
local QUEUE_MAX = 10
-- (part 8) the most keys the cursor looks at in one bite: a zone of thousands of pieces with few of them due
-- is gone through over several bites, never in one. (0.2.5 a4, R1 M3: 64, not 256 - a frame works in bites up
-- to FRAME_MS less BITE_MS and then does one bite more, which must stay within the 0.5 ms; rest is looked at in
-- bites as well)
local SCAN_MAX = 64
S.REST_MAX, S.OPEN_MAX, S.MSG_STEPS, S.QUEUE_MAX, S.SCAN_MAX = REST_MAX, OPEN_MAX, MSG_STEPS, QUEUE_MAX, SCAN_MAX
S.LATER_ZONE, S.LATER_ALL, S.HOLD = LATER_ZONE, LATER_ALL, HOLD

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
-- (0.2.5 a4, R1 M3) the look through rest, in bites: zone -> { at, n, keys, values, big, ready, quiet, ver }
local restWalk = {}
-- (a change of a rest list - keys merged in, sent ones taken out - counted per list: a walk begun before it
-- begins anew; weak keys: a list that is gone takes its count with it)
local restVer = setmetatable({}, { __mode = "k" })
-- (0.2.6-teilen1) the look through later in the second phase, in bites as rest's: zone -> { at, n, keys, values, ... }
local laterWalk = {}
local queue = {} -- the messages made, in the order they are sent: { text, zone, keys, values, steps, fromRest, last, gen, madeAt, later }
S.queue, S.work = queue, work

local function InRest(pass, key)
    -- (rest is kept ascending: by halves)
    local rest = pass.rest
    local lo, hi = 1, #rest
    while lo <= hi do
        local mid = floor((lo + hi) / 2)
        local k = rest[mid]
        if k == key then return true end
        if k < key then lo = mid + 1 else hi = mid - 1 end
    end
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

-- (0.2.6-teilen1) later: the keys put back for the second phase (ascending, saved)
local function InLater(pass, key)
    local a = pass.later
    if type(a) ~= "table" then return false end
    local lo, hi = 1, #a
    while lo <= hi do
        local mid = floor((lo + hi) / 2)
        local k = a[mid]
        if k == key then return true end
        if k < key then lo = mid + 1 else hi = mid - 1 end
    end
    return false
end
local function LaterN(pass)
    return type(pass.later) == "table" and #pass.later or 0
end
-- the keys put back in all passes, the resting ones too
local function LaterAll()
    local n = 0
    for _, pass in pairs((ns.db and type(ns.db.waysPass) == "table" and ns.db.waysPass) or {}) do n = n + LaterN(pass) end
    return n
end
S.InLater, S.LaterAll = InLater, LaterAll

-- (0.2.6-teilen1, F2 §1, F2.2 P2/P3, F2.3 P2/P3) The step of a due piece of one's own, taken when its message is put
-- together: 1 - it goes in the first phase; 2 - it is put back for the second; nil - it cannot be said now (the
-- store is being written or not looked through): asked again in the next work frame.
local R -- (WaysReceive.lua: set below, where the receiving begins)
local holdSince
-- ((0.2.6-teilen4, V4) What a step is taken by, asked ONCE for a bite of work - the state, the own sender code, and
-- whether the store is booked and looked through do not change within a bite: "first" - every piece is step 1;
-- "hold" - it cannot be said now; or the own sender code (a number): the store may be read.
local function TierView()
    local st = W.State()
    -- "Use shared ways" off (the collector on or off): nothing counts, no waiting
    if not st.useForeign then
        holdSince = nil
        return "first"
    end
    -- ((V1) the own sender code not known: the own report in the store could not be told from another
    -- character's - every piece is step 1)
    local own = W.SelfID()
    if type(own) ~= "number" then
        holdSince = nil
        return "first"
    end
    if R.Job() or not R.Usable() then
        local now = GetTime()
        if not holdSince then holdSince = now end
        -- (rather too much sent than too little)
        if now - holdSince > HOLD then return "first" end
        return "hold"
    end
    holdSince = nil
    return own
end
local function Tier(zone, key, v, view)
    if view == nil then view = TierView() end
    if view == "first" then return 1 end
    if view == "hold" then return nil end
    local others, normal, stage = R.Confirmed(zone, key, view)
    if others < 2 then return 1 end
    -- the own piece as the wire says it (W.StepValue): walked normally unless every ride fell; the cost's step
    local fields = floor(v / 16384)
    local count, cost, falls = fields % 256, floor(fields / 256) % 1024, floor(fields / 262144) % 256
    local ownNormal = not (falls >= 1 and falls == count)
    local ownStage = cost < 125 and 0 or cost < 175 and 1 or cost < 250 and 2 or 3
    -- (i) walked normally where the others only fell - whatever the cost; (ii) a higher step of the cost
    if ownNormal and not normal then return 1 end
    if ownStage > stage then return 1 end
    return 2
end
S.Tier = Tier

-- (0.2.5 a4, R1 M3) Keys put into rest (or ahead) in one bite are gathered in ADD and merged in at its end, in one
-- pass from the back: every key of the list moves once a bite - not once for every smaller key put in before it
-- (500 keys in rest, 256 put in: 244 x 256 moves before). add[1..m]: ascending, none of them in the list yet; the
-- list gets its new slots one by one first (filled out of order it would live in the table's hash part).
local ADD = {}
local function MergeInto(list, add, m)
    if m > 0 then restVer[list] = (restVer[list] or 0) + 1 end
    local n = #list
    for k = n + 1, n + m do list[k] = 0 end
    local i, j, o = n, m, n + m
    while j >= 1 do
        local a = add[j]
        if i >= 1 and list[i] > a then
            list[o] = list[i]
            i = i - 1
        else
            list[o] = a
            j = j - 1
        end
        o = o - 1
    end
end
S.MergeInto = MergeInto

-- (0.2.5 a4, R1 M2) The keys after the cursor that went from rest already (saved: pass.ahead, ascending, 500 at
-- the most): the cursor's look passes them without sending them again; they leave the list as the cursor passes.
local function InAhead(pass, key)
    local a = pass.ahead
    if type(a) ~= "table" then return false end
    local lo, hi = 1, #a
    while lo <= hi do
        local mid = floor((lo + hi) / 2)
        local k = a[mid]
        if k == key then return true end
        if k < key then lo = mid + 1 else hi = mid - 1 end
    end
    return false
end
-- (the cursor moved: the keys it passed leave the list; an empty list is no list)
-- (it says whether one left: there is room again for rest's keys after the cursor)
local function PruneAhead(pass)
    local a = pass.ahead
    if type(a) ~= "table" then return false end
    local cursor, o, m = pass.cursor, 0, #a
    for i = 1, m do
        local k = a[i]
        a[i] = nil
        if k > cursor then o = o + 1 a[o] = k end
    end
    if o == 0 then pass.ahead = nil end
    return o < m
end
local function AheadRoom(pass)
    return REST_MAX - (type(pass.ahead) == "table" and #pass.ahead or 0)
end
S.InAhead = InAhead

-- Is the piece key (value v) of the zone (grid w x h) sendable now? true; or false and why:
-- "gone", "grid" (never sent, not left out), "later" (not due in this pass), "left" (left out: rest)
local function Check(zone, pass, mark, key, v, w, h, fromRest, today)
    if v == nil then return false, "gone" end
    if not W.InGrid(key, w, h) then return false, "grid" end
    local day = v % 16384
    if fromRest then
        -- ((0.2.6-teilen4, V2) written after this pass began: not this pass's any more - the next pass takes it
        -- (its day is after this pass's mark). Sent from here and again there, it went twice, the same bytes.)
        if day > pass.cut - 1 then return false, "next" end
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
            -- (0.2.5 a4, R1 M3) a merge goes on where the last call stopped it: budget keys moved a call at the
            -- most, not a whole run of up to 8,000
            local i, j, o = wk.mi or lo, wk.mj or mid, wk.mo or lo
            local start, stop = o, o + (budget - used)
            if stop > hi then stop = hi end
            while o < stop and i < mid and j < hi do
                if a[i] <= a[j] then b[o] = a[i]; i = i + 1 else b[o] = a[j]; j = j + 1 end
                o = o + 1
            end
            while o < stop and i < mid do b[o] = a[i]; i = i + 1; o = o + 1 end
            while o < stop and j < hi do b[o] = a[j]; j = j + 1; o = o + 1 end
            used = used + (o - start)
            if o < hi then
                wk.mi, wk.mj, wk.mo = i, j, o
                return used
            end
            wk.mi, wk.mj, wk.mo = nil, nil, nil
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
-- All keys in one W, or the longest first part of them (ascending) that the first W of all of them holds whole:
-- that W itself when it holds exactly that part (one encoding, part 8), else made anew on its own; if even that is
-- more than one W (its chains break up), a quarter fewer. (0.2.5 a4, R1 M3: the encoder says which keys its first W
-- holds - no decoding of it.)
-- (0.2.5 a5, R2-M2) In bites as well: m = { zone, keys (ascending), values }; every encoding makes the first W only
-- (W.EncodeBegin(..., true): it ends where a second would begin). m.phase: "first" (all keys), "shrink" (the first
-- m.n keys), then "made" (m.text holds the first m.n keys) or "none".
local function Encoding(m, n)
    local keys, values, edges = m.keys, m.values, {}
    for i = 1, n do local k = keys[i] edges[k] = values[k] end
    m.n, m.enc = n, W.EncodeBegin(m.zone, edges, true)
    if not m.enc then
        m.phase = "none"
        -- ((0.2.7-teilen8, Codex B1 of teilen7) Why, asked here and now: the zone's size is gone. Before, the work
        -- asked a step later, of the size of then - back in between, the reason was lost: the zone was taken for
        -- done for the day, or the cursor passed the pieces of a message being made anew.)
        if not ns.PathsGrid(m.zone) then m.nogrid = true end
    end
end
local function MakeBegin(m, min)
    m.phase, m.min = "first", min
    Encoding(m, #m.keys)
    return m
end
-- one bite of the making: the work done
local function MakeStep(m, budget)
    local e = m.enc
    local used = W.EncodeStep(e, budget)
    if e.phase ~= "done" then return used end
    if not e.failed and #e.packets == 1 and not e.more then
        m.text, m.phase = e.packets[1], "made"
        return used
    end
    local n = m.n
    local n0 = n
    if m.phase == "first" then
        if not e.failed and e.more then
            local rows = {}
            for i = 1, e.firstN do rows[e.order[i]] = true end
            local p = 0
            while p < n and rows[m.keys[p + 1]] do p = p + 1 end
            n = p
            -- ((0.2.7-teilen8, Codex N1 of teilen7) A second phase's message (m.min: ROOM_SMALL) is not made smaller
            -- than that by its bytes: the chains cross the keys' order (ways down the map), the first W holds only
            -- a few of the keys in order whole - then the first m.min keys in a W of their own. Any 20 steps fit
            -- into one W: 124 bytes at the most, each a chain of its own.)
            if m.min and p < m.min and n0 >= m.min then p, n = -1, m.min end
            if p > 0 and e.firstN == p then
                m.n, m.text, m.phase = p, e.packets[1], "made"
                return used
            end
        end
        m.phase = "shrink"
    else
        n = floor(n * 3 / 4)
        if m.min and n < m.min and n0 > m.min then n = m.min end -- ((teilen8) ... nor by a part cut again)
    end
    if n <= 0 then
        m.phase = "none"
        return used
    end
    Encoding(m, n)
    return used + 1
end
local function Message(m, gen, fromRest, last)
    local n, keys, values = m.n, m.keys, m.values
    local mk, mv = {}, {}
    for i = 1, n do mk[i], mv[keys[i]] = keys[i], values[keys[i]] end
    return { text = m.text, zone = m.zone, keys = mk, values = mv, steps = n, fromRest = fromRest,
        last = (n == #keys) and last or keys[n], gen = gen }
end
-- (all of it at once: the tests, and S.Next asked without bites)
local function Make(zone, keys, values, gen, fromRest, last)
    local m = MakeBegin({ zone = zone, keys = keys, values = values })
    while m.phase == "first" or m.phase == "shrink" do MakeStep(m, math.huge) end
    if m.phase == "made" then return Message(m, gen, fromRest, last) end
end
S.Make = Make

-- (0.2.5 a5, R2-M2) A message is made in bites by the work frame: a job (one at a time, outside the queue - the queue
-- holds made messages only). Its keys are looked at again first, SCAN_MAX of them a bite, as right before a message
-- goes (R1 M4, R2-M3): touched, of today, changed or gone since - not in it; touched, of today or changed - into rest
-- (rest full: no message, the zone waits for the next batch); a key of rest stays there, one no longer in rest is
-- left out. Then the message is made in bites of the encoder; and the bite that puts it into the queue looks at its
-- keys once more (one changed in between: looked at again, made anew). It notes its frame's time: the coordinator
-- does not take it in the frame that made it (S.Take).
local function NewJob(zone, keys, values, gen, fromRest, last, rebuild)
    return { making = true, zone = zone, keys = keys, values = values, gen = gen, fromRest = fromRest, last = last,
        rebuild = rebuild, phase = "check", ci = 1, kept = {}, kv = {} }
end
S.NewJob = NewJob

-- (0.2.6-teilen1) The second phase's look through later: as the look through rest - SCAN_MAX keys a bite, the keys
-- that may go gathered over the bites; a key whose piece is gone leaves the list; one touched in this session or
-- written today waits in it. Returns a message or a job; or nil and "more" / "make"; or nil, nil: none may go now.
-- (0.2.7-teilen6, Codex N1 of 0.2.6-teilen2; F2.2 P1) Not without room to send: a message of a second phase is put
-- together only when it could go right now. The look through the list begins only with room for a step at all (the
-- window not full of messages or steps, the day's account not full). Of the keys gathered (up to 240; a message
-- holds what its bytes allow, often 50 to 80) only as many are handed on as the window and the day have room for
-- now: the message made of them cannot be larger. The others stay in the list and are gathered again. Fewer than
-- ROOM_SMALL steps of room, and not all gathered fit: nothing is made (no scraps of messages at the window's edge).
-- Then nil, "room": nothing moves, the pieces stay in the list. Before, the message was made at once and waited in
-- the queue. (Room: below the window and the day's account.)
local ROOM_SMALL = 20
local Room
local ADD2 = {}
local function LaterNext(zone, pass, z, mark, w, h, gen, today, defer, bites)
    local later = pass.later
    if type(later) ~= "table" or #later == 0 then return end
    if Room(1, today) == 0 then return nil, "room" end
    local lw = laterWalk[zone]
    local ver = restVer[later] or 0
    if not lw or lw.list ~= later then
        lw = { at = 1, n = 0, keys = {}, values = {}, list = later, ver = ver }
        laterWalk[zone] = lw
    end
    if lw.ver ~= ver then
        for j = lw.n, 1, -1 do lw.values[lw.keys[j]] = nil lw.keys[j] = nil end
        lw.at, lw.n, lw.ready, lw.ver = 1, 0, nil, ver
    end
    if (lw.quiet ~= today or lw.qn ~= (z and z.n) or lw.qe ~= (z and z.e)) and not lw.ready then
        local keys, values = lw.keys, lw.values
        local i, looked, gone = lw.at, 0, 0
        while i <= #later and lw.n < MSG_STEPS and looked < SCAN_MAX do
            looked = looked + 1
            local key = later[i]
            local v = z and z.e[key]
            local ok, why = Check(zone, pass, mark, key, v, w, h, true, today)
            -- (gone, outside the zone's known size, or - V2 - the next pass's: it leaves the list)
            if why == "gone" or why == "grid" or why == "next" then
                later[i] = false
                gone = gone + 1
            elseif ok then
                lw.n = lw.n + 1
                keys[lw.n], values[key] = key, v
            end
            i = i + 1
        end
        if gone > 0 then
            local o, m = 0, #later
            for j = 1, m do
                local k = later[j]
                later[j] = nil
                if k then o = o + 1 later[o] = k end
            end
            i = i - gone
        end
        lw.at = i
        if lw.n > 0 and (lw.n >= MSG_STEPS or i > #later) then
            lw.ready = true
            lw.whole = i > #later -- (the look went through all of the list: what is gathered is all that may go now)
        elseif i <= #later then
            return nil, "more"
        else
            lw.at, lw.quiet, lw.qn, lw.qe = 1, today, z and z.n, z and z.e
        end
    end
    if not lw.ready then return end
    local fit = Room(lw.n, today)
    if fit == 0 then return nil, "room" end
    if defer then return nil, "make" end
    local keys, values = lw.keys, lw.values
    -- ((N1) only what fits now: the keys after it stay in the list - gathered again when this message went)
    -- ((0.2.7-teilen7, Codex R2-M2 of teilen6) all: these keys are all of the list that may go now - a message of
    -- them may be smaller than ROOM_SMALL. Of any other message "at least ROOM_SMALL steps" holds to the end: when
    -- keys fall out of it before it goes (ridden again, taken out, touched) and fewer are left, it is not sent -
    -- its pieces stay in the list and are gathered anew, others moving up (TooSmall, below).)
    local all = fit == lw.n and lw.whole == true
    for j = lw.n, fit + 1, -1 do values[keys[j]] = nil keys[j] = nil end
    lw.keys, lw.values = {}, {}
    lw.at, lw.n, lw.ready, lw.whole = 1, 0, nil, nil
    if bites then
        local j = NewJob(zone, keys, values, gen, false, nil)
        j.later, j.all, j.allVer = true, all, ver
        return j
    end
    local mk, mv = {}, {}
    for j = 1, #keys do
        local k = keys[j]
        local v = z and z.e[k]
        if v ~= nil and v == values[k] and not W.WasTouched(zone, k) and v % 16384 <= today - 1 and InLater(pass, k) then
            mk[#mk + 1], mv[k] = k, v
        end
    end
    if #mk > 0 and not (not all and #mk < #keys and #mk < ROOM_SMALL) then
        local msg = Make(zone, mk, mv, gen, false, nil)
        if msg then msg.later, msg.all, msg.allVer = true, all and msg.steps == #mk or nil, ver end
        return msg, msg == nil and "more" or nil
    end
    return nil, "more"
end

-- (0.2.5 a5, R2-M2) bites: the work frame's call - a message to make is handed back as a job (NewJob), not made here
-- (0.2.6-teilen1) firstOnly: only work of a first phase is wanted (a second phase's message waits to go): the look
-- through later is not begun
function S.Next(zone, gen, today, defer, bites, firstOnly)
    local zones = Zones()
    local z = zones and zones[zone]
    local passes = Passes(false)
    local pass = passes and passes[zone]
    if not pass then return nil, "none" end
    local marks = Marks(false)
    local mark = marks and marks[zone]
    local w, h = ns.PathsGrid(zone)
    -- ((0.2.6-teilen4, B1) the zone's size is not known now: no key can be looked at - nothing is taken for gone or
    -- for outside, nothing moves, nothing closes)
    if not w then return nil, "nogrid" end
    local phased = pass.phase ~= nil
    local view -- (the bite's view for the steps: asked when the first step is taken, V4)
    -- 1. rest first: its keys that are gone leave it; the ones sendable now go out - also keys after the cursor
    -- (R1 M2: a full rest goes before a blocked cursor). One after the cursor that went is noted in pass.ahead
    -- when it is sent: the cursor's look passes it, so it goes once (500 of them at the most: then it waits)
    -- (0.2.5 a4, R1 M3) In bites: SCAN_MAX of its keys at the most, on where the last bite stopped (restWalk); the
    -- keys that may go are gathered over the bites and looked at again right before the message is made (as R1
    -- M4). A round through all of rest that finds none to go leaves rest alone for the day: a key put into rest is
    -- touched or of today (or another value), it can go only in a new session or on a new day; a send from rest,
    -- or the cursor passing keys sent from rest ahead of it, begins a round again. A change of rest begins the walk
    -- anew (its places move).
    local rest = pass.rest
    if #rest > 0 then
        local rw = restWalk[zone]
        local ver = restVer[rest] or 0
        if not rw or rw.rest ~= rest then
            rw = { at = 1, n = 0, keys = {}, values = {}, big = 0, rest = rest, ver = ver }
            restWalk[zone] = rw
        end
        if rw.ver ~= ver then
            for j = rw.n, 1, -1 do rw.values[rw.keys[j]] = nil rw.keys[j] = nil end
            rw.at, rw.n, rw.big, rw.ready, rw.ver = 1, 0, 0, nil, ver
        end
        -- (left alone only for this day and while the zone's pieces are the same: one gone must leave rest)
        if (rw.quiet ~= today or rw.qn ~= (z and z.n) or rw.qe ~= (z and z.e)) and not rw.ready then
            local keys, values = rw.keys, rw.values
            local i, looked, gone = rw.at, 0, 0
            -- ((0.2.6-teilen4, V1) a key of rest that may go again takes its step as any piece: step 2 - it is put
            -- back (out of rest, into later; with the list full it goes now); the store not readable - the look
            -- stops before it and goes on in the next work frame)
            local nBack, backRoom, hold = 0, 0, false
            if phased then
                backRoom = LATER_ZONE - LaterN(pass)
                local all = LATER_ALL - LaterAll()
                if all < backRoom then backRoom = all end
            end
            while i <= #rest and rw.n < MSG_STEPS and looked < SCAN_MAX do
                looked = looked + 1
                local key = rest[i]
                local v = z and z.e[key]
                local ok, why = Check(zone, pass, mark, key, v, w, h, true, today)
                -- (gone, outside the zone's known size, or - V2 - the next pass's: it leaves rest)
                if why == "gone" or why == "grid" or why == "next" then
                    rest[i] = false -- (taken out below, in one pass)
                    gone = gone + 1
                elseif ok and (key <= pass.cursor or rw.big < AheadRoom(pass)) then
                    local tier = 1
                    if phased then
                        if view == nil then view = TierView() end
                        tier = Tier(zone, key, v, view)
                        looked = looked + 3 -- (a step taken is a look at the store: fewer keys in this bite)
                        if tier == nil then
                            hold = true
                            break
                        end
                        if tier == 2 and nBack >= backRoom then tier = 1 end
                    end
                    if tier == 2 then
                        nBack = nBack + 1
                        ADD2[nBack] = key
                        rest[i] = false
                        gone = gone + 1
                    else
                        rw.n = rw.n + 1
                        keys[rw.n], values[key] = key, v
                        if key > pass.cursor then rw.big = rw.big + 1 end
                    end
                end
                i = i + 1
            end
            if gone > 0 then
                local o, m = 0, #rest
                for j = 1, m do
                    local k = rest[j]
                    rest[j] = nil
                    if k then o = o + 1 rest[o] = k end
                end
                i = i - gone -- (every key taken out was before i)
            end
            if nBack > 0 then
                if type(pass.later) ~= "table" then pass.later = {} end
                MergeInto(pass.later, ADD2, nBack)
            end
            rw.at = i
            if hold then return nil, "hold" end
            if rw.n > 0 and (rw.n >= MSG_STEPS or i > #rest) then
                rw.ready = true
            elseif i <= #rest then
                return nil, "more" -- (the look through rest goes on in the next bite)
            else
                rw.at, rw.quiet, rw.qn, rw.qe = 1, today, z and z.n, z and z.e -- (none of rest may go now: left alone)
            end
        end
        if rw.ready then
            if defer then return nil, "make" end -- (made at the start of the next frame)
            if bites then
                -- (R2-M2: looked at again and made by the job, in bites - the walk's lists go with it)
                local keys, values = rw.keys, rw.values
                rw.keys, rw.values = {}, {}
                rw.at, rw.n, rw.big, rw.ready = 1, 0, 0, nil
                return NewJob(zone, keys, values, gen, true, nil)
            end
            local keys, values = rw.keys, rw.values
            local mk, mv = {}, {}
            for j = 1, rw.n do
                local k = keys[j]
                local v = z and z.e[k]
                if v ~= nil and v == values[k] and not W.WasTouched(zone, k) and v % 16384 <= today - 1 and InRest(pass, k) then
                    mk[#mk + 1], mv[k] = k, v
                end
                values[k], keys[j] = nil, nil
            end
            rw.at, rw.n, rw.big, rw.ready = 1, 0, 0, nil
            if #mk > 0 then return Make(zone, mk, mv, gen, true, nil) end
            return nil, "more"
        end
    end
    -- (0.2.6-teilen1) the second phase: the cursor is at the end - the keys put back, in the order of later
    if pass.phase == 2 then
        if not firstOnly then
            local msg, why = LaterNext(zone, pass, z, mark, w, h, gen, today, defer, bites)
            if msg or why then return msg, why end
        end
        if #pass.rest == 0 and LaterN(pass) == 0 then return nil, "done" end
        return nil, "empty"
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
    -- (part 8) at most SCAN_MAX keys in one bite, then "more": nothing due so far - the cursor may pass what was
    -- looked at; a message being gathered waits in wk.scan for the next bite (the cursor where it was)
    local sc = wk.scan
    wk.scan = nil
    local i, keys, values, passedTo
    local nAdd = 0 -- (R1 M3: the keys this bite puts into rest, in ADD, merged in before it returns)
    -- (0.2.6-teilen1) the keys this bite puts back (ADD2, merged into later before it returns); the room the lists have
    local nLater, laterRoom = 0, 0
    if phased then
        laterRoom = LATER_ZONE - LaterN(pass)
        local all = LATER_ALL - LaterAll()
        if all < laterRoom then laterRoom = all end
    end
    local function PutBack()
        if nLater > 0 then
            if type(pass.later) ~= "table" then pass.later = {} end
            MergeInto(pass.later, ADD2, nLater)
            nLater = 0
        end
    end
    if sc and sc.cursor == pass.cursor then
        i, keys, values, passedTo = sc.i, sc.keys, sc.values, sc.passedTo
        -- (0.2.5 a4, R1 M4) the keys gathered in an earlier bite are looked at again before they are encoded, as
        -- right before a message goes (Recheck): one gone is left out; one touched, changed or of today since goes
        -- into rest - rest full: the message ends before it (the cursor stops there)
        local kept, kv = {}, {}
        for j = 1, #keys do
            local k = keys[j]
            local v = z.e[k]
            if v ~= nil and v == values[k] and not W.WasTouched(zone, k) and v % 16384 <= today - 1 then
                kept[#kept + 1], kv[k] = k, v
            elseif v ~= nil and v % 16384 > pass.cut - 1 then
                -- ((0.2.6-teilen4, V2) written after the pass began: the next pass's - left out, not into rest)
            elseif v ~= nil and not InRest(pass, k) then
                if not W.WasTouched(zone, k) and v % 16384 <= today - 1 and restWalk[zone] then restWalk[zone].quiet = nil end
                if #pass.rest + nAdd >= REST_MAX then
                    MergeInto(pass.rest, ADD, nAdd)
                    if #kept > 0 then
                        if bites then return NewJob(zone, kept, kv, gen, false, k - 1) end
                        return Make(zone, kept, kv, gen, false, k - 1)
                    end
                    return nil, "wait"
                end
                nAdd = nAdd + 1
                ADD[nAdd] = k
            end
        end
        keys, values = kept, kv
        MergeInto(pass.rest, ADD, nAdd)
        nAdd = 0
    else
        i, keys, values, passedTo = After(sorted, n, pass.cursor), {}, {}, pass.cursor
    end
    local looked = 0
    while i <= n and #keys < MSG_STEPS do
        if looked >= SCAN_MAX then
            MergeInto(pass.rest, ADD, nAdd)
            PutBack()
            if #keys == 0 then
                pass.cursor = passedTo
                if PruneAhead(pass) then restWalk[zone] = nil end
            else
                wk.scan = { cursor = pass.cursor, i = i, keys = keys, values = values, passedTo = passedTo }
            end
            return nil, "more"
        end
        looked = looked + 1
        local key = sorted[i]
        local v = z.e[key]
        local ok, why = Check(zone, pass, mark, key, v, w, h, false, today)
        if ok then
            -- (a key in rest goes from there, never also from the cursor; one that went from rest already: passed)
            -- ((0.2.6-teilen1) one put back already - a look again after a send that failed, a new session - is passed)
            if not InRest(pass, key) and not InAhead(pass, key) and not (phased and InLater(pass, key)) then
                local tier = 1
                if phased then
                    if view == nil then view = TierView() end
                    tier = Tier(zone, key, v, view)
                    looked = looked + 3 -- ((V4) a step taken is a look at the store: fewer keys in this bite)
                    if tier == nil then
                        -- (the store cannot be read now: the look stops before this key and goes on in the next
                        -- work frame - what was gathered waits, the cursor may pass what was looked at)
                        MergeInto(pass.rest, ADD, nAdd)
                        PutBack()
                        if #keys == 0 then
                            pass.cursor = passedTo
                            if PruneAhead(pass) then restWalk[zone] = nil end
                        else
                            wk.scan = { cursor = pass.cursor, i = i, keys = keys, values = values, passedTo = passedTo }
                        end
                        return nil, "hold"
                    end
                    if tier == 2 then
                        if nLater < laterRoom then
                            nLater = nLater + 1
                            ADD2[nLater] = key
                        else
                            tier = 1 -- (the list is full: sent now, as any other piece)
                        end
                    end
                end
                if tier == 1 then keys[#keys + 1], values[key] = key, v end
            end
        elseif why == "left" then
            -- (rest is full: the cursor stops before it; one that went from rest already is passed)
            if not InRest(pass, key) and not InAhead(pass, key) then
                if #pass.rest + nAdd >= REST_MAX then break end
                nAdd = nAdd + 1
                ADD[nAdd] = key
            end
        end
        passedTo = key
        i = i + 1
    end
    MergeInto(pass.rest, ADD, nAdd)
    PutBack()
    if #keys > 0 then
        if defer then
            -- (gathered whole: made at the start of the next frame)
            wk.scan = { cursor = pass.cursor, i = i, keys = keys, values = values, passedTo = passedTo }
            return nil, "make"
        end
        if bites then return NewJob(zone, keys, values, gen, false, passedTo) end
        return Make(zone, keys, values, gen, false, passedTo)
    end
    -- nothing due after the cursor up to where the look stopped
    pass.cursor = passedTo
    if PruneAhead(pass) then restWalk[zone] = nil end
    if i > n then
        -- ((0.2.6-teilen1) the first phase is over; pieces were put back: the second begins - the batch puts the
        -- passes in order anew. None put back: the pass ends as it always did.)
        if pass.phase == 1 and LaterN(pass) > 0 then
            pass.phase = 2
            return nil, "phase"
        end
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
    work[zone], restWalk[zone], laterWalk[zone] = nil, nil, nil
end

-- A message is done: sent with success (ok), or not (back into the queue, nothing moves)
function S.Sent(msg)
    local passes = Passes(false)
    local pass = passes and passes[msg.zone]
    if not pass then return end
    restWalk[msg.zone] = nil -- (R1 M3: rest or the cursor moved - the look through rest begins a round anew)
    if msg.later then
        -- ((0.2.6-teilen1) a message of the second phase: its keys leave later, in one go over it)
        local later = pass.later
        if type(later) == "table" then
            local sent, o = {}, 0
            for _, key in ipairs(msg.keys) do sent[key] = true end
            for i = 1, #later do
                local key = later[i]
                later[i] = nil
                if not sent[key] then o = o + 1 later[o] = key end
            end
            restVer[later] = (restVer[later] or 0) + 1
        end
        laterWalk[msg.zone] = nil
        return
    end
    if msg.fromRest then
        -- (the keys sent leave rest, in one go over it)
        local sent, rest, o = {}, pass.rest, 0
        for _, key in ipairs(msg.keys) do sent[key] = true end
        for i = 1, #rest do
            local key = rest[i]
            rest[i] = nil
            if not sent[key] then o = o + 1 rest[o] = key end
        end
        -- (R1 M2) the ones after the cursor: the cursor's look passes them (merged in at once, R1 M3)
        local m = 0
        for _, key in ipairs(msg.keys) do
            if key > pass.cursor and not InAhead(pass, key) then
                m = m + 1
                ADD[m] = key
            end
        end
        if m > 0 then
            if type(pass.ahead) ~= "table" then pass.ahead = {} end
            MergeInto(pass.ahead, ADD, m)
        end
    elseif msg.last and msg.last > pass.cursor then
        pass.cursor = msg.last
        PruneAhead(pass)
    end
end

-- (0.2.6 m4b) The passes in turn: the zone that has waited longest first - the one sent the longest ago (its mark: the
-- day up to which it was sent, saved, so over logins too); a zone never sent before all; the map number only between
-- equals. Before: the smallest map number with pieces due - 3,000 steps a day in a zone of a small number kept a zone
-- of a larger one out for good (the day's 2,400 steps went to the small one every day).
local function Longest(marks)
    return function(a, b)
        local ma, mb = marks and marks[a] or -1, marks and marks[b] or -1
        if ma ~= mb then return ma < mb end
        return a < b
    end
end
S.Longest = Longest -- (the tests)

-- (0.2.6-teilen1) The order the zones take turns in: the fair order of 0.2.6-m4b (S.Longest: the zone that waited
-- longest first; since the merge with 0.2.6 it is always there - without it, the map number). The phases only ask
-- "who is first", and for the pass that gives its place "who waited shortest": the last in that order.
-- (0.2.9-w2) The end zones first: zones that reach level 50 or more (Classic's ranges; the net inventory of
-- 11.12.2026: their ways are known at 0-60 % of the places, the start zones' at up to 90 % - the donations are there).
-- (Moonglade has no level of its own and no nodes: not one of them.) Their passes go before the others', in the fair
-- order among them; the others' among them as before. Without a pass of an end zone nothing changes.
-- (0.2.9-a4, Codex' check of a3, M1-M3) The others' share is a turn of their own, counted in messages that went and
-- saved with the day's account (waysDay.ends: the end zones' messages since the last message of another zone;
-- waysDay.endsDay: the day of the last of them):
--   after END_RUN (3) messages of end zones in a row the other zones are first in turn (S.LowTurn), and on a new
--   day as well when an end zone sent last; one message of another zone - of any phase - begins the count anew.
--   So of four messages that go one is another zone's while one of them has a message to send in the phase that is
--   worked, and no day begins twice with an end zone while another zone waits. The count holds over days and logins.
--   (a3 turned the order only near the day's limit, every day anew: a zone that waited got no message for 60 days.)
--   The phases are as they were (0.2.6-teilen1): first phases before second ones, whatever the zone - the turn
--   holds among the passes of the phase that is worked.
--   The places: while another zone waits for a place (a pass that rests, or a zone that may have pieces due), the
--   end zones hold two of the three places at the most - looked at anew at every place given (S.Begin).
-- No zone's place in the store or message changes: the receiver and the format are 0.2.8's.
local END_ZONES = {
    [1444] = true, [1446] = true, [1447] = true, [1448] = true, [1449] = true, [1451] = true, [1452] = true, -- Feralas, Tanaris, Azshara, Felwood, Un'Goro, Silithus, Winterspring
    [1419] = true, [1422] = true, [1423] = true, [1425] = true, [1427] = true, [1428] = true, [1430] = true, -- Blasted Lands, Western/Eastern Plaguelands, The Hinterlands, Searing Gorge, Burning Steppes, Deadwind Pass
}
local END_RUN = 3
S.END_ZONES, S.END_RUN = END_ZONES, END_RUN
-- the other zones are first in turn now
function S.LowTurn(today)
    local d = ns.db and ns.db.waysDay
    if type(d) ~= "table" then return false end
    local n = type(d.ends) == "number" and d.ends or 0
    if n >= END_RUN then return true end
    return n >= 1 and type(d.endsDay) == "number" and d.endsDay < (today or Today())
end
local function Turn(marks)
    local fair = S.Longest and S.Longest(marks) or nil
    if not fair then return nil end
    local low = S.LowTurn()
    return function(a, b)
        local ea, eb = END_ZONES[a] == true, END_ZONES[b] == true
        if ea ~= eb then
            if low then return eb end
            return ea
        end
        return fair(a, b)
    end
end

-- The passes of a batch: open ones first, then zones with due pieces as new ones (3 open at the most)
-- (0.2.6-teilen1, F2.1 M2) Active passes: 3 at the most, as before. A zone whose first phase is due and that finds no
-- place takes the place of an active pass in its SECOND phase - the one that waited shortest: it rests
-- (pass.resting, saved with its phase, cursor and later) and holds no place. A pass in its first phase (or one
-- without phases) never gives its place - but an end zone's to another zone that waits ((0.2.9-a4), below). Resting passes come back when no first phase waits for a place, the one
-- that waited longest first. The list: the active passes, first phases before second ones, each in turn.
function S.Begin(today)
    local zones = Zones()
    if not zones then return end
    local list = {}
    local passes = Passes(false)
    local marks = Marks(false)
    -- ((0.2.6-teilen4, B1) A zone whose size the map does not give now cannot be worked: its pass is set aside - it
    -- rests (pass.nogrid says why), holds no place and is not in the list; a zone without a pass gets none. With the
    -- size back the pass takes a free place again, a pass in its first phase before any new zone. S.gridWaits: a
    -- zone waits for its size - the batch looks again now and then (Work).)
    S.gridWaits = false
    -- ((0.2.9-w2) another zone waits for a place: one with a pass that rests, or one without a pass that may have
    -- pieces due - then the end zones hold OPEN_MAX - 1 places at the most.
    -- (0.2.9-a4, Codex' M2) Asked anew at every place given, as the passes are then: a3 asked once before any place
    -- was given - a zone whose pass gave its place in the same call was not counted as waiting.)
    local endOpen = 0
    local function LowWaits()
        for zone in pairs(zones) do
            if not END_ZONES[zone] and ns.PathsGrid(zone) then
                local pass = passes and passes[zone]
                if pass then
                    if pass.resting and not pass.nogrid then return true end
                else
                    local mark = marks and marks[zone]
                    if not (mark and mark >= today - 1) then return true end
                end
            end
        end
        return false
    end
    local function EndFull(zone)
        return END_ZONES[zone] and endOpen >= OPEN_MAX - 1 and LowWaits()
    end
    local open, back = 0, {}
    for zone, pass in pairs(passes or {}) do
        if not ns.PathsGrid(zone) then
            pass.resting, pass.nogrid = true, true
            S.gridWaits = true
        elseif pass.nogrid then
            pass.nogrid = nil
            if pass.phase ~= 2 then back[#back + 1] = zone end
        elseif pass.resting and pass.phase ~= 2 then
            back[#back + 1] = zone
        end
        if not pass.resting then
            open = open + 1
            if END_ZONES[zone] then endOpen = endOpen + 1 end
        end
    end
    -- ((0.2.9-a4, Codex' M2/M3) Passes brought along: end zones hold all the places (they began when no other zone
    -- waited) and another zone waits now - the end zone's pass that waited shortest rests, one in its second phase
    -- before one in its first. It keeps its cursor and lists and comes back when no other zone waits or a place is
    -- free for it (back, below: first phases; the batch's end: second ones).)
    if endOpen >= OPEN_MAX and LowWaits() then
        local first, second = {}, {}
        for zone, pass in pairs(passes) do
            if END_ZONES[zone] and not pass.resting then
                if pass.phase == 2 then second[#second + 1] = zone else first[#first + 1] = zone end
            end
        end
        local from = #second > 0 and second or first
        table.sort(from, S.Longest(marks))
        local gives = from[#from]
        passes[gives].resting = true
        open, endOpen = open - 1, endOpen - 1
        if passes[gives].phase ~= 2 then back[#back + 1] = gives end
    end
    table.sort(back, Turn(marks))
    for _, zone in ipairs(back) do
        if open >= OPEN_MAX then break end
        if not EndFull(zone) then
            passes[zone].resting = nil
            open = open + 1
            if END_ZONES[zone] then endOpen = endOpen + 1 end
        end
    end
    local candidates = {}
    for zone in pairs(zones) do
        if not (passes and passes[zone]) then
            if ns.PathsGrid(zone) then
                candidates[#candidates + 1] = zone
            elseif not (marks and marks[zone] and marks[zone] >= today - 1) then
                -- (pieces may be due there: looked at again when the size is known)
                S.gridWaits = true
            end
        end
    end
    table.sort(candidates, Turn(marks))
    local waiting = false
    for _, zone in ipairs(candidates) do
        -- (a zone marked up to yesterday has nothing due; one with nothing due closes at once)
        local mark = marks and marks[zone]
        local isEnd = END_ZONES[zone] == true
        if not (mark and mark >= today - 1) and not (open < OPEN_MAX and EndFull(zone)) then
            if open >= OPEN_MAX then
                -- the active pass in its second phase that waited shortest gives its place
                -- ((0.2.9-a4, Codex' M2) to an end zone only when the end zones hold two places at the most after
                -- it: another end zone's pass, or - with fewer than two places theirs - any)
                local second = {}
                for z2, pass in pairs(passes or {}) do
                    if pass.phase == 2 and not pass.resting and (not isEnd or END_ZONES[z2] or endOpen < OPEN_MAX - 1) then
                        second[#second + 1] = z2
                    end
                end
                if #second > 0 then
                    table.sort(second, Turn(marks))
                    local gives = second[#second]
                    passes[gives].resting = true
                    open = open - 1
                    if END_ZONES[gives] then endOpen = endOpen - 1 end
                end
            end
            if open >= OPEN_MAX then
                waiting = true
                -- ((0.2.9-a4) an end zone that finds no place: another zone after it in line still may - a second
                -- phase gives its place to it)
                if not isEnd then break end
            else
                passes = Passes(true)
                passes[zone] = { cut = today, cursor = -1, rest = {}, phase = 1 }
                open = open + 1
                if isEnd then endOpen = endOpen + 1 end
            end
        end
    end
    passes = Passes(false)
    if not waiting and passes then
        local resting = {}
        for zone, pass in pairs(passes) do
            if pass.resting and not pass.nogrid then resting[#resting + 1] = zone end
        end
        table.sort(resting, Turn(marks))
        for _, zone in ipairs(resting) do
            if open >= OPEN_MAX then break end
            if not EndFull(zone) then
                passes[zone].resting = nil
                open = open + 1
                if END_ZONES[zone] then endOpen = endOpen + 1 end
            end
        end
    end
    local first, second = {}, {}
    for zone, pass in pairs(passes or {}) do
        if not pass.resting then
            if pass.phase == 2 then second[#second + 1] = zone else first[#first + 1] = zone end
        end
    end
    table.sort(first, Turn(marks))
    table.sort(second, Turn(marks))
    for _, zone in ipairs(first) do list[#list + 1] = zone end
    for _, zone in ipairs(second) do list[#list + 1] = zone end
    return list
end

S.Wrap = Wrap

---------------------------------------------------------------------------
-- (0.2.5 S4a-2, parts 2-4) The sending itself (F3 §5.1, F4 §B, F4 §F).
--   One coordinator for nodes and ways: Sync.lua's send tick (one message
--   every 1.2 s) sends a node message first; only with none waiting and 5 s
--   after the last one it asks S.Take for a way message and sends it under
--   the prefix GathercraftW into the public Sync channel - never the guild,
--   never under Gathercraft.
--   Limits per client: in the last 60 s (sliding, GetTime) 3 messages and
--   240 steps at the most; 4,800 steps a day (waysDay = {day, steps, later, ends, endsDay}, saved
--   - over /reload). A message goes only when it fits into both; it never
--   has more than 240 steps. At most 10 messages made and waiting.
--   Success is only the success value of the result (Enum, where there is
--   one) or true; anything else is a failure: nothing moves, nothing is
--   booked, the message stays first in the queue; the next try after 30 s,
--   after 3 failures in a row a pause of 10 minutes.
--   Right before a message goes, every piece in it is looked at again: as
--   it was when the message was made, not touched, not of today - and the
--   generation of W.State() is still the one it was made in (a change of
--   the switches, the channel, the profile or the own paths cleared): else
--   the queue is thrown away and made anew from the passes (nothing has
--   moved for it). A piece that fails goes into rest, the message is made
--   anew without it.
---------------------------------------------------------------------------
-- (0.2.6-teilen1) the day: 4,800 steps (2,400 before); the window as it was - no more in the channel a minute, only
-- for longer a day
local WINDOW, WINDOW_MSGS, WINDOW_STEPS, DAY_STEPS = 60, 3, 240, 4800
local RETRY_WAIT, FAIL_PAUSE, FAIL_MAX = 30, 600, 3
local PREFIX = "GathercraftW"
S.PREFIX = PREFIX
S.LIMITS = { window = WINDOW, windowMsgs = WINDOW_MSGS, windowSteps = WINDOW_STEPS, daySteps = DAY_STEPS,
    retry = RETRY_WAIT, pause = FAIL_PAUSE, fails = FAIL_MAX }
local windowT, windowN = {}, {} -- the ways messages sent in the last 60 s: their times and steps (kept short)
local fails, retryAt, pauseUntil = 0, -math.huge, -math.huge
local pending            -- the message handed to the coordinator, waiting for its result
local job                -- (R2-M2) the message being made, in bites (NewJob)
local run = { gen = nil, list = nil, zi = 1, day = nil, seen = {} }
local stats = { sent = 0, steps = 0, failed = 0, lastResult = nil, rebuilt = 0, dropped = 0 }
S.stats, S.run = stats, run

-- the name of the game's answer to a send: the key of Enum.SendAddonMessageResult ("AddonMessageThrottle"), "error"
-- (no answer: an error caught in Send), "?" (an answer that cannot be read). (0.2.7 wege2, Codex' check of wege1, M1)
-- Whether it can be read is asked first, before any compare - also for nil and false.
local function ResultName(result)
    if ns.AnySecret("ways send result", result) then return "?" end
    if result == nil or result == false then return "error" end
    local e = Enum and Enum.SendAddonMessageResult
    if type(e) == "table" then
        for name, v in pairs(e) do
            if v == result then return tostring(name) end
        end
    end
    return tostring(result)
end

-- (0.2.7 wege1, Sven 02.12.2026) In an instance or a battleground no ways message is handed to the game: there the
-- channel is not there (the live test of m7: three failed sends, then ten minutes' pause - after the instance as
-- well). Nothing is taken then; it sends again as soon as you are out. An answer that cannot be read: as outside
-- (a failure there is a failed send as before).
local function InInstance()
    if not IsInInstance then return false end
    local ok, inside = pcall(IsInInstance)
    if not ok or ns.AnySecret("ways instance", inside) then return false end
    return inside == true
end
S.InInstance = InInstance

-- the day's account: steps sent today (another day: none)
local function DaySteps(today)
    local d = ns.db and ns.db.waysDay
    if type(d) == "table" and d.day == today and type(d.steps) == "number" then return d.steps end
    return 0
end
S.DaySteps = DaySteps
local function Window(now)
    local o, msgs, steps = 0, 0, 0
    for i = 1, #windowT do
        local t, n = windowT[i], windowN[i]
        windowT[i], windowN[i] = nil, nil
        if now - t < WINDOW then
            o = o + 1
            windowT[o], windowN[o] = t, n
            msgs, steps = msgs + 1, steps + n
        end
    end
    return msgs, steps
end
S.Window = Window
local function Fits(msg, now, today)
    local msgs, steps = Window(now)
    return msgs < WINDOW_MSGS and steps + msg.steps <= WINDOW_STEPS and DaySteps(today) + msg.steps <= DAY_STEPS
end
-- ((0.2.7-teilen6, N1) How many of n steps a message of a second phase may have right now - asked before it is put
-- together (LaterNext): n when all fit into the window and the day; fewer when only so many fit and they are
-- ROOM_SMALL at the least; 0 when the window is full of messages or the room is smaller than that.
-- The time: the game's, as the coordinator's takes have it (S.now: the tests' coordinator).)
Room = function(n, today)
    local msgs, steps = Window((S.now or GetTime)())
    if msgs >= WINDOW_MSGS then return 0 end
    local room, day = WINDOW_STEPS - steps, DAY_STEPS - DaySteps(today)
    if day < room then room = day end
    if room >= n then return n end
    if room >= ROOM_SMALL then return room end
    return 0
end

local function Drop(why)
    for i = #queue, 1, -1 do queue[i] = nil end
    for _, wk in pairs(work) do wk.scan = nil end -- (a message being gathered is gathered anew)
    -- (R1 M3: the profile, the own paths, the switches changed - what was touched may be no longer: rest anew)
    for k in pairs(restWalk) do restWalk[k] = nil end
    for k in pairs(laterWalk) do laterWalk[k] = nil end
    pending, job = nil, nil
    run.list, run.zi = nil, 1
    if why then stats.dropped = stats.dropped + 1 end
end
S.Drop = Drop
S.Job = function() return job end -- (the tests)

-- The check right before a message goes: the pieces that fail go into rest, the message is made anew from
-- the others (fewer keys, its own last key). Returns the message, or nil when none of it is left.
local function Recheck(msg, today)
    local zones = Zones()
    local z = zones and zones[msg.zone]
    local passes = Passes(false)
    local pass = passes and passes[msg.zone]
    if not pass then return end
    local keys, values, bad = {}, {}, false
    local nAdd = 0 -- (R1 M3: the keys left out, merged into rest at once)
    for _, key in ipairs(msg.keys) do
        local v = z and z.e[key]
        local day = v and v % 16384
        if v == nil or v ~= msg.values[key] or W.WasTouched(msg.zone, key) or day > today - 1 then
            bad = true
            -- (gone: not left out; changed, touched or of today: left out, into rest - one only changed may go
            -- from rest at once: the look through rest is not left alone for the day, R1 M3)
            if v ~= nil and not W.WasTouched(msg.zone, key) and day <= today - 1 and restWalk[msg.zone] then
                restWalk[msg.zone].quiet = nil
            end
            -- ((0.2.6-teilen1) of a second phase's message it stays in later, where it waits: nothing into rest)
            -- ((0.2.6-teilen4, V2) one written after the pass began is the next pass's: not into rest either)
            if v ~= nil and not msg.later and day <= pass.cut - 1 and not InRest(pass, key) then
                if #pass.rest + nAdd >= REST_MAX then
                    -- (rest full: the message is not sent; the pass makes it anew later)
                    MergeInto(pass.rest, ADD, nAdd)
                    return nil, "full"
                end
                nAdd = nAdd + 1
                ADD[nAdd] = key
            end
        else
            keys[#keys + 1], values[key] = key, v
        end
    end
    MergeInto(pass.rest, ADD, nAdd)
    if not bad then return msg end
    stats.rebuilt = stats.rebuilt + 1
    if #keys == 0 then return nil, "empty" end
    -- (part 8) made anew by the work frame at the start of a frame, not here in the coordinator's tick; when
    -- fewer keys fit, it ends at its own last key and the others come again
    return nil, "rebuild", keys, values
end
S.Recheck = Recheck

-- (0.2.5 a5, R2-M2) One bite of the job (NewJob): the work done. When it is over, j.done: j.msg (the message, with the
-- time of its frame), or none and j.why - "empty" (none of its keys may go), "full" (rest is full), "none" (no W
-- of them), "gone" (the pass is gone).
local function JobStep(j, budget, today)
    local zones = Zones()
    local z = zones and zones[j.zone]
    local passes = Passes(false)
    local pass = passes and passes[j.zone]
    if not pass then
        j.done, j.why = true, "gone"
        return 1
    end
    local zone = j.zone
    if j.phase == "check" then
        local keys, values, kept, kv = j.keys, j.values, j.kept, j.kv
        local i, stop, nAdd = j.ci, j.ci + budget - 1, 0
        if stop > #keys then stop = #keys end
        while i <= stop do
            local k = keys[i]
            local v = z and z.e[k]
            local day = v and v % 16384
            if v ~= nil and v == values[k] and not W.WasTouched(zone, k) and day <= today - 1 and (not j.fromRest or InRest(pass, k))
                and (not j.later or InLater(pass, k)) then
                kept[#kept + 1], kv[k] = k, v
            elseif v ~= nil and not j.fromRest and not j.later and day <= pass.cut - 1 then
                -- (touched, of today or changed: into rest - one only changed may go from rest at once: the look
                -- through rest is not left alone for the day)
                if not W.WasTouched(zone, k) and day <= today - 1 and restWalk[zone] then restWalk[zone].quiet = nil end
                if not InRest(pass, k) then
                    if #pass.rest + nAdd >= REST_MAX then
                        MergeInto(pass.rest, ADD, nAdd)
                        j.done, j.why = true, "full"
                        return i - j.ci + 1
                    end
                    nAdd = nAdd + 1
                    ADD[nAdd] = k
                end
            end
            i = i + 1
        end
        MergeInto(pass.rest, ADD, nAdd)
        local used = i - j.ci + 1
        j.ci = i
        if i > #keys then
            if #kept < #keys then j.lost = true end -- ((R2-M2) keys fell out: fewer than were handed to it)
            if #kept == 0 then
                j.done, j.why = true, "empty"
            else
                j.m, j.phase = MakeBegin({ zone = zone, keys = kept, values = kv }, j.later and ROOM_SMALL or nil), "make"
            end
        end
        return used
    end
    if j.phase == "make" then
        local m = j.m
        local used = 1
        if m.phase == "first" or m.phase == "shrink" then used = MakeStep(m, budget) end
        if m.phase == "made" then
            j.phase = "final"
        elseif m.phase == "none" then
            j.done, j.why = true, m.nogrid and "nogrid" or "none"
        end
        return used
    end
    -- "final": the message's keys once more - as they were, not touched, not of today (rest is the job's own while it
    -- runs: nothing else takes keys out of it or puts any in); one changed in between: looked at again, made anew
    local m = j.m
    local keys, values = m.keys, m.values
    for i = 1, m.n do
        local k = keys[i]
        local v = z and z.e[k]
        if v == nil or v ~= values[k] or W.WasTouched(zone, k) or v % 16384 > today - 1 then
            j.keys, j.values, j.phase, j.ci, j.kept, j.kv, j.m = keys, values, "check", 1, {}, {}, nil
            return m.n
        end
    end
    j.msg = Message(m, j.gen, j.fromRest, j.last)
    -- ((0.2.7-teilen8, Codex N1 of teilen7) all: only when the message holds every key that was left to it - one cut
    -- to the first W of them holds a part. (Before, it kept the mark of the list looked through: made anew after
    -- keys fell out it went with fewer than ROOM_SMALL steps while more might have gone.) And only of the list as
    -- it was looked through (allVer, the list's count of changes): pieces put back into it since may go as well.)
    j.msg.later, j.msg.all, j.msg.allVer = j.later, j.all and m.n == #m.keys or nil, j.allVer
    j.msg.madeAt = GetTime()
    j.done = true
    return m.n
end
S.JobStep = JobStep -- (the tests)

-- (0.2.6-teilen1, F2.2 P1) Does work of a first phase wait - a message of one being made, or a pass in its first
-- phase (or one without phases) that this batch has not gone through yet? Also while the batch is not set up for
-- the day (a new day's zones get their passes there). A second phase's message does not go while it does.
function S.FirstWaits(today)
    if job and not job.later then return true end
    if run.day ~= today or not run.list then return true end
    local passes = Passes(false)
    for i = run.zi, #run.list do
        local entry = run.list[i]
        if not run.seen[entry] then
            -- ((0.2.6-teilen4, V1) a negative entry: the look through the rest of a pass in its second phase)
            if entry < 0 then return true end
            local pass = passes and passes[entry]
            if pass and pass.phase ~= 2 then return true end
        end
    end
    return false
end

-- For the coordinator: the text of the next ways message to send now, or nil (S.Take: timed, below)
local function Take(now)
    if pending or now < pauseUntil or now < retryAt then return end
    if InInstance() then return end
    local st = W.State()
    if not st.send then return end
    if st.generation ~= run.gen then
        Drop(run.gen ~= nil)
        run.gen = st.generation
        return
    end
    local today = Today()
    while queue[1] do
        -- ((0.2.7-teilen7, Codex R2-M1 of teilen6) A message made while its zone had a size does not go when the size
        -- is gone: it is taken out of the line, nothing is booked and nothing moves - its pieces are where they were
        -- (after the cursor, in rest, in later) and are put together again when the size is back. The batch is set
        -- up anew: S.Begin sets the zone's pass aside.
        while queue[1] and not ns.PathsGrid(queue[1].zone) do
            local zone = table.remove(queue, 1).zone
            restWalk[zone], laterWalk[zone] = nil, nil -- (the looks through its lists begin anew)
            S.gridWaits, run.list = true, nil
        end
        local msg = queue[1]
        if not msg then return end
        if msg.gen ~= st.generation then Drop(true) return end
        -- (0.2.5 a5, R2-M2) not in the frame that made it: that frame's time is the work frame's
        if msg.madeAt == now then return end
        -- ((0.2.6-teilen1, F2.2 P1) a message of a second phase goes only when no first phase has a message made or
        -- to make - also one whose making has not begun: it waits here, first in line, and is not thrown away)
        if msg.later and S.FirstWaits(today) then return end
        -- ((0.2.7-teilen9, Codex M1 of teilen8) A second phase's message smaller than ROOM_SMALL went as "all that
        -- may go" - of the list as it was looked through. Pieces put back into the list since (its count of changes
        -- moved) may go as well: the message is taken out of the line, nothing is booked, and the list is looked
        -- through anew - at least ROOM_SMALL steps or all of it, as it is now. (One comparison; the list is not
        -- gone through here.)
        if msg.later and msg.steps < ROOM_SMALL then
            local pass = (Passes(false) or {})[msg.zone]
            local later = pass and pass.later
            if type(later) == "table" and (restVer[later] or 0) ~= msg.allVer then
                table.remove(queue, 1)
                laterWalk[msg.zone] = nil
                return
            end
        end
        if not Fits(msg, now, today) then return end
        local fresh, why, keys, values = Recheck(msg, today)
        if fresh then
            queue[1] = fresh
            pending = fresh
            return fresh.text
        end
        -- nothing of it left: its keys are in rest (or gone) - the cursor may go past them; of a message from
        -- rest they stay in rest. Rest full: not sent, the zone waits for the next batch.
        if why == "rebuild" then
            -- (R2-M2: made anew by the work frame, as a job in bites - its keys looked at again first, R2-M3)
            table.remove(queue, 1)
            job = NewJob(msg.zone, keys, values, msg.gen, msg.fromRest, msg.last, true)
            job.later, job.all, job.allVer = msg.later, msg.all, msg.allVer
            return
        end
        table.remove(queue, 1)
        if why == "full" then
            run.seen[msg.zone], run.list = true, nil
        elseif not msg.fromRest and not msg.later then
            S.Sent(msg)
        end
    end
end

-- What the coordinator's send said: success (true) or not (S.Result: timed, below); result: the game's answer
-- (0.2.7 wege1: its name kept for /gcr ways when it was no success)
local function Result(ok, now, result)
    local msg = pending
    pending = nil
    if not msg then return end
    if ok then
        -- ((0.2.6-teilen1) the message that went, wherever it stands in line: a first phase's message made while
        -- this one was with the coordinator stands before it)
        for i = 1, #queue do
            if queue[i] == msg then
                table.remove(queue, i)
                break
            end
        end
        local today = Today()
        local d = ns.db.waysDay
        if type(d) ~= "table" or d.day ~= today then
            -- ((0.2.9-a4) the end zones' count goes on over the days: S.LowTurn)
            local old = type(d) == "table" and d or nil
            d = { day = today, steps = 0, ends = old and old.ends, endsDay = old and old.endsDay }
            ns.db.waysDay = d
        end
        d.steps = d.steps + msg.steps
        if END_ZONES[msg.zone] then
            d.ends, d.endsDay = (type(d.ends) == "number" and d.ends or 0) + 1, today
        else
            d.ends, d.endsDay = 0, nil
        end
        -- (the steps of second phases, for /gcr ways: "held back and sent later")
        if msg.later then d.later = (type(d.later) == "number" and d.later or 0) + msg.steps end
        Window(now)
        windowT[#windowT + 1], windowN[#windowN + 1] = now, msg.steps
        S.Sent(msg)
        fails = 0
        stats.sent, stats.steps = stats.sent + 1, stats.steps + msg.steps
    else
        fails = fails + 1
        stats.failed = stats.failed + 1
        stats.lastResult = ResultName(result)
        retryAt = now + RETRY_WAIT
        if fails >= FAIL_MAX then
            fails = 0
            pauseUntil = now + FAIL_PAUSE
        end
    end
end
function S.Pause(now)
    if now < pauseUntil then return "pause", pauseUntil - now end
    if now < retryAt then return "retry", retryAt - now end
end

-- (part 6, F3 §10) The first notice: once per character, with Sync and public sharing on, the public channel
-- joined and Share on - word for word as the concept has it. Its time is saved; W.State() lets the first
-- ways message go 10 minutes after it at the earliest, and 5 minutes after the login. Nothing with Share off.
S.NOTICE = "Gathercraft will start sharing your ridden ways from earlier days in 10 minutes. Your character is visible in the channel while it sends. Turn off: Options \226\128\186 Sharing \226\128\186 Share ridden ways."
local function Notice(st)
    if not (st.enabled and st.public and st.joined and st.share) then return end
    local who = ns.PlayerKey()
    local db = ns.db
    if not who then return end
    local seen = type(db.waysShareNotices) == "table" and db.waysShareNotices[who]
    if type(seen) == "number" then return end
    if type(db.waysShareNotices) ~= "table" then db.waysShareNotices = {} end
    db.waysShareNotices[who] = time()
    ns.Print(ns.L[S.NOTICE])
end

---------------------------------------------------------------------------
-- (part 9; 0.2.5 a6, S4a-3) What comes under GathercraftW. With Share, Use and the collector all off it is
-- dropped as the very first thing - nothing counted, kept or sent (F4.4 §2). Else it is told apart when it comes
-- and what is left is put in line and looked at by the work frame (see S.Heard and Look below). It counts only from the public
-- channel (joined, Sync and public sharing on, the distribution CHANNEL, and - R1 M1 - the event's own
-- channel fields saying GathercraftSync: Origin below), never from a blocked player, and only once the own
-- identity is certain (an echo before it cannot be told apart: dropped). A P from oneself is the own echo,
-- from another character a ping seen. A W of another character goes on to WaysReceive.lua (R.Arrive: its
-- own window; R.Offer: the sender's account, the buffer - taken in by the work frame); a W dropped here is counted
-- by its reason (the guild or another channel, an origin not known, the own name not known). Nothing is
-- ever answered.
-- The order (R2-M1, kept for the receiver): the kind, the blocked list (only asked, nothing learned) and
-- where the message came from - before anything that learns who oneself is.
-- The prefix is registered only once Share, Use or the collector is on; the game has no unregistering:
-- after all three are switched off the handler drops everything.
---------------------------------------------------------------------------
R = ns.WaysReceive
local heard = { ways = 0, pings = 0, echo = 0, misaddressed = 0, other = 0, unknown = 0 }
-- (0.2.5 a4, R1 M1) Where a P or W came from, by the event's own channel fields (the 7th, its number; the 8th,
-- its name): "sync" when they say GathercraftSync as it is now - its number, or its name (also as
-- "7. GathercraftSync", then with its number) - and none names another channel; "other" when one does;
-- "unknown" when neither can be read. Only "sync" counts; the others are counted apart, never as a hit.
-- (the merge of the release 0.2.4, 28.11.2026: there is one such function - Sync.lua's, which the node receiving asks
-- too since 0.2.4 a12; Sync.lua is loaded before this file. It keeps the answer to its last question, a7 R1-M1.)
local Origin = ns.SyncOrigin
S.Origin = Origin
S.heard = heard
local registered = false
local function AllOff(db)
    return db.waysShareOff and db.waysUseOff and db.waysCollector ~= true
end
-- (0.2.5 a5) /gcr ways heard, for the live ping test: the last five P/W messages heard, in memory only (nothing saved:
-- empty after a /reload) - their kind, distribution, the channel fields as the event gave them (its number, the 7th;
-- its name, the 8th), the number GathercraftSync has now, and what they counted as: "self" (the own echo, or an own W
-- back), "foreign" (another character, from GathercraftSync), "other" (another channel, or not from a channel),
-- "unknown" (no channel fields, the number of GathercraftSync not known, or the own identity not). For a first look at
-- what the game gives: the types of the event's fields 5 to 9 (only the types). (0.2.6 syncdiag) Under each message
-- the length of its text and its first 5 characters - for a W the kind and the zone's digits. No names, no
-- recipients, no more of the content;
-- a value that cannot be read is kept as "not readable" (false), a field the event did not give as nil. Only on the
-- command: no timer, nothing sent. A blocked player's messages are not kept.
local HEARD_KEEP = 5
local heardLog = {}
S.heardLog = heardLog -- (the tests)
local function Field(v, where)
    if v == nil then return nil end
    if ns.AnySecret(where, v) then return false end
    return v
end
local function TypeOf(v)
    if v == nil then return "nil" end
    if ns.AnySecret("ways heard field", v) then return false end
    return type(v)
end
-- (0.2.5 a8, Codex' check of S4a-3 round 2, R2-M1) the value as Field gives it and its type as TypeOf gives it -
-- with one check of the value, not two
local function Seen(v, where)
    if v == nil then return nil, "nil" end
    if ns.AnySecret(where, v) then return false, false end
    return v, type(v)
end
local function Keep(b, distribution, localID, name, channel, class, f5, f6, f9, text)
    -- (a8: the channel fields' number and name are checked once - for the value and its type)
    local id, idType = Seen(localID, "ways heard number")
    local label, labelType = Seen(name, "ways heard name")
    if id ~= nil and id ~= false and type(id) ~= "number" then id = false end
    if label ~= nil and label ~= false then label = type(label) == "string" and label:sub(1, 32) or false end
    local chan = Field(channel, "ways heard channel")
    if chan ~= false and (type(chan) ~= "number" or chan <= 0) then chan = nil end -- (not readable: false; none: nil)
    local entry = { kind = b == 80 and "P" or "W", distribution = type(distribution) == "string" and distribution or false,
        id = id, name = label, channel = chan, class = class,
        types = { TypeOf(f5), TypeOf(f6), idType, labelType, TypeOf(f9) } }
    -- (0.2.6 syncdiag) the text's length and its first 5 characters ("|" doubled: no chat code) - no more of it
    if type(text) == "string" and not ns.AnySecret("ways heard text", text) then
        entry.len, entry.head = #text, (text:sub(1, 5):gsub("|", "||"))
    end
    heardLog[#heardLog + 1] = entry
    if #heardLog > HEARD_KEEP then table.remove(heardLog, 1) end
    return entry
end
-- (0.2.5 a6, after the S4a-3 report: "a flood"; a7, R1-M1) A message is not worked on when it comes. When it comes
-- (S.Heard) it is only told apart, by what can be seen at once and in the order kept since R2-M1: the kind (a P or
-- a W), the blocked list, where it came from (the event's channel fields and the number GathercraftSync has at
-- that moment) - and only then, for a message from the public Sync channel, whether its sender's name is the own.
-- What ends there is counted there, by its true reason, and kept for /gcr ways heard: another channel or the
-- guild, an origin not known, the own name not known, the own echo, a W that is not wanted. For a W of another
-- name from the public channel the ways' window (10 in a second window, R.Arrive) is counted then, as a counter
-- only: the 11th is dropped as busy - counted, nothing kept of it. No sender's code is worked out when a message
-- comes, nothing is decoded, no account is asked.
-- What is left waits in line for the work frame: its text, the time it came, the channel's number and the
-- receiver's stamp of then (R.Stamp: it changes with every change of the switches, the channel or the profile, a
-- /gcr ways clear and a login - a W that came before a change is dropped as aborted: it never writes).
-- (R1-M1) The line has QUEUE places, as many as the receiver's buffer (order nr. 7, F3 §5.3: at most 20 W wait).
-- The W in line and the W in the buffer are counted together: a W that comes while 20 wait - in line, in the
-- buffer, or both - is dropped at once as "buffer", counted, nothing kept of it. There is no second limit: a look
-- moves a W from the line into the buffer, never more than were in line. A P waits in a free place of the line
-- and counts for no W; with all places taken it is not looked at.
-- Every message that came costs the frame it came in a foreseen ARRIVE_MS of the work frame's time (0.004 ms:
-- the dearest kind of coming - a W from another channel, kept for /gcr ways heard - took 0.002 ms in the mock).
-- The look (Look, from the work frame, in the order the messages came): the sender's code (the dearest part of a
-- message) - a P of the own code is the own echo, of another a ping seen; a W of another code goes to the
-- receiver (R.Offer) with the time it came and its stamp.
local QUEUE, LOOKS, ARRIVE_MS = R.LIMITS.buffer, 4, 0.004
S.QUEUE, S.ARRIVE_MS = QUEUE, ARRIVE_MS
local line = { kind = {}, text = {}, sender = {}, localID = {}, name = {}, f5 = {}, f6 = {}, f9 = {}, channel = {}, at = {}, stamp = {} }
local lineAt, lineN, lineW = 0, 0, 0 -- (a ring: the next to look at is the place lineAt % QUEUE + 1; lineN wait, lineW of them W)
local arrived = 0                    -- (the messages that came since the last work frame)
-- (0.2.5 a8, Codex' check of S4a-3 round 2, R2-M1) A burst: of the messages that come in one frame (one GetTime),
-- the first BURST are told apart as below; every one after them is dropped at once as "burst" - only counted: not
-- told apart (no secret check, no blocked list, no origin, no own name, no window), nothing kept, no place in line.
-- The game hands every message to the handler on its own, so each of them costs its frame; from a burst the
-- second's window takes 10 W at the most anyhow. The own P echo in a burst is dropped too. The next frame: as before.
local BURST = R.LIMITS.burst
local burstAt, burstN = nil, 0
local function Look(b, text, sender, localID, name, f5, f6, f9, channel, at, stamp)
    local db = ns.db
    if not db or AllOff(db) then return end
    local sync = db.sync
    if not (sync and sync.enabled == true and sync.public == true) then return end
    local own = W.SelfID()
    if not own then
        local entry = Keep(b, "CHANNEL", localID, name, channel, "unknown", f5, f6, f9, text)
        if b == 87 then R.Drop("identity", entry) end
        return
    end
    local id = W.SenderID(sender)
    local isSelf = id == own
    local entry = Keep(b, "CHANNEL", localID, name, channel, isSelf and "self" or "foreign", f5, f6, f9, text)
    if b == 80 then
        if isSelf then
            heard.echo = heard.echo + 1
            if S.OnEcho then S.OnEcho() end
        else
            heard.pings = heard.pings + 1
        end
    elseif not isSelf then
        -- (0.2.5 a6, S4a-3) a W of another character from the public channel: to the receiver
        heard.ways = heard.ways + 1
        R.Offer(text, id, entry, at, stamp)
    end
end
-- the handler: with Share, Use and the collector all off (or Sync, or the public channel) nothing at all
function S.Heard(text, distribution, sender, localID, name, f5, f6, f9)
    local db = ns.db
    if not db or AllOff(db) then return end
    local sync = db.sync
    if not (sync and sync.enabled == true and sync.public == true) then return end
    arrived = arrived + 1
    -- (0.2.5 a8, R2-M1) past the burst's limit: only counted
    local now = GetTime()
    if now ~= burstAt then burstAt, burstN = now, 0 end
    burstN = burstN + 1
    if burstN > BURST then return R.Drop("burst") end
    if ns.AnySecret("ways heard", text, sender) or type(text) ~= "string" or type(sender) ~= "string" then return end
    -- (0.2.5 a5, R2-M1) the kind and where it came from before anything that learns: a P or W from another channel
    -- (or a blocked player) right after the own one with the same text never makes its sender oneself
    local b = text:byte(1)
    if b ~= 80 and b ~= 87 then return end
    if ns.SyncSenderBlocked(sender) then return end
    -- (0.2.6-kanal1, Codex' check of m4b, M1) the number the sending uses (Sync.lua: GetChannelName's, else the channel
    -- list's) - before, GetChannelName alone: on /6 only in the list every P and W was dropped as "unknown"
    local channel = ns.SyncWayChannel and ns.SyncWayChannel()
    if channel == nil then channel = GetChannelName and GetChannelName("GathercraftSync") end
    -- (0.2.5 a6, S4a-3: a W that ends here is counted by its reason - the guild or another channel, an origin not
    -- known, the own name not known)
    if distribution ~= "CHANNEL" then
        local entry = Keep(b, distribution, localID, name, channel, "other", f5, f6, f9, text)
        if b == 87 then R.Drop("other", entry) end
        return
    end
    if ns.AnySecret("ways heard channel", channel) or type(channel) ~= "number" or channel <= 0 then
        local entry = Keep(b, distribution, localID, name, channel, "unknown", f5, f6, f9, text)
        if b == 87 then R.Drop("unknown", entry) end
        return
    end
    -- (0.2.5 a8, Codex' check of S4a-3 round 2, R2-N1) where it came from, as far as the fields tell it, before the
    -- own name: another channel stays "other" and no channel fields "unknown" when the own name is not known
    local from = Origin(channel, localID, name)
    if from ~= "sync" then
        heard[from] = heard[from] + 1
        local entry = Keep(b, distribution, localID, name, channel, from, f5, f6, f9, text)
        if b == 87 then R.Drop(from, entry) end
        return
    end
    if not W.SelfID() then
        local entry = Keep(b, distribution, localID, name, channel, "unknown", f5, f6, f9, text)
        if b == 87 then R.Drop("identity", entry) end
        return
    end
    -- from the public Sync channel. The own name (it may be learned here, from the echo of an own text): the own
    -- echo ends here - it takes no place, in the window or in line
    if ns.SyncSenderFlags(sender, text) then
        Keep(b, distribution, localID, name, channel, "self", f5, f6, f9, text)
        if b == 80 then
            heard.echo = heard.echo + 1
            if S.OnEcho then S.OnEcho() end
        end
        return
    end
    if b == 87 then
        -- (F3 §5.3) not wanted - Use and the collector off: counted, and no place taken
        if R.Unwanted() then
            heard.ways = heard.ways + 1
            R.Drop("unwanted", Keep(b, distribution, localID, name, channel, "foreign", f5, f6, f9, text))
            return
        end
        -- (F4.3 §2; R1-M1) the ways' window, counted as the W comes: with it full the W never waits
        if not R.Arrive(now) then
            heard.ways = heard.ways + 1
            R.Drop("busy")
            return
        end
        -- (R1-M1) at most 20 W wait, in line and in the buffer together
        if lineN >= QUEUE or lineW + R.Waiting() >= R.LIMITS.buffer then
            heard.ways = heard.ways + 1
            R.Drop("buffer")
            return
        end
        lineW = lineW + 1
    elseif lineN >= QUEUE then
        return
    end
    local i = (lineAt + lineN) % QUEUE + 1
    lineN = lineN + 1
    line.kind[i], line.text[i], line.sender[i], line.localID[i], line.name[i] = b, text, sender, localID, name
    line.f5[i], line.f6[i], line.f9[i], line.channel[i] = f5, f6, f9, channel
    line.at[i], line.stamp[i] = now, R.Stamp(now)
end
-- up to `most` of the messages in line looked at (all of them without it); returns how many
function S.Look(most)
    local n = 0
    while lineN > 0 and (not most or n < most) do
        local i = lineAt % QUEUE + 1
        lineAt, lineN = i, lineN - 1
        local b, text, sender, localID, name = line.kind[i], line.text[i], line.sender[i], line.localID[i], line.name[i]
        local f5, f6, f9, channel = line.f5[i], line.f6[i], line.f9[i], line.channel[i]
        -- (nothing of a message stays in the line once it is looked at)
        line.kind[i], line.text[i], line.sender[i], line.localID[i], line.name[i] = nil, nil, nil, nil, nil
        line.f5[i], line.f6[i], line.f9[i], line.channel[i] = nil, nil, nil, nil
        if b == 87 then lineW = lineW - 1 end
        n = n + 1
        Look(b, text, sender, localID, name, f5, f6, f9, channel, line.at[i], line.stamp[i])
    end
    return n
end
S.Queued = function() return lineN, lineW end -- (the tests)
function S.HeardCommand()
    local L = ns.L
    if #heardLog == 0 then
        ns.Print(L["Ways heard: nothing since the load (kept in memory only)."])
        return
    end
    ns.Print((L["Ways heard: the last %d P/W messages looked at, the newest first (kept in memory only). Messages turned away for a full window, full places or a burst are only counted (see /gcr ways):"]):format(#heardLog))
    local function show(v, absent)
        if v == false then return L["not readable"] end
        if v == nil then return absent end
        return tostring(v)
    end
    for i = #heardLog, 1, -1 do
        local e = heardLog[i]
        local types = {}
        for k = 1, 5 do types[k] = show(e.types[k], "nil") end
        -- (0.2.5 a6, S4a-3) a W with what became of it: waiting, taken in, or dropped and why
        ns.Print((L["  %d. %s, %s, channel %s / %s, GathercraftSync now %s: %s; fields 5-9: %s"]):format(#heardLog - i + 1, e.kind,
            show(e.distribution, "-"), show(e.id, "-"), show(e.name, "-"), show(e.channel, L["not joined"]),
            e.result and (e.class .. ", " .. e.result) or e.class, table.concat(types, ", ")))
        if e.len then ns.Print((L["     text: %d characters, begins %s"]):format(e.len, e.head)) end
    end
end
function S.Misaddressed() heard.misaddressed = heard.misaddressed + 1 end
local function Register()
    if registered then return end
    local db = ns.db
    if not db or AllOff(db) then return end
    registered = true
    if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then C_ChatInfo.RegisterAddonMessagePrefix(S.PREFIX) end
end
S.Registered = function() return registered end

---------------------------------------------------------------------------
-- (part 10, F4.4 §3) /gcr ways ping: one P under GathercraftW into the public channel, only on the command.
-- Only with Sync on, the public channel on and joined, and Share or Use on - otherwise the reason. Through
-- Sync.lua's coordinator, the nodes first: when it is not free right now, "busy" - never queued, never sent
-- later. At most one attempt in a sliding 60 s, a refused one too, and none in the first 60 s after the load
-- (so over a /reload as well). No way steps, no day account, nothing saved. The own echo is reported once, within the minute; another character counts it (pings seen).
---------------------------------------------------------------------------
local PING_LOCK = 60
S.PING_LOCK = PING_LOCK
-- (0.2.5 a4, R1 M5) the sliding minute holds over a /reload too, without saved data: a client freshly loaded
-- counts its load as the last attempt - its first ping not before 60 s after it
local pingTried, pingOpen = GetTime and GetTime() or -math.huge, nil
-- what happened: "sent"; "refused" and the reason; "busy"; "wait" and the seconds; "sync", "public",
-- "channel", "switches" (Share and Use off)
function S.Ping()
    local st = W.State()
    if not st.enabled then return "sync" end
    if not st.public then return "public" end
    if not st.joined then return "channel" end
    if not (st.share or st.use) then return "switches" end
    local now = GetTime()
    if now - pingTried < PING_LOCK then return "wait", math.ceil(PING_LOCK - (now - pingTried)) end
    if not ns.SyncWayNow then return "busy" end
    Register()
    local ok, result = ns.SyncWayNow("P")
    if ok == nil then return result == "channel" and "channel" or "busy" end
    pingTried = now
    if ok then
        pingOpen = now
        return "sent"
    end
    return "refused", ResultName(result)
end
function S.OnEcho()
    if pingOpen and GetTime() - pingOpen <= PING_LOCK then
        pingOpen = nil
        ns.Print(ns.L["Ways ping: your own echo arrived."])
    end
end
local PING_SAY = {
    sent = "Ways ping sent. Another character with this build in the public Sync channel sees it in /gcr ways (pings seen).",
    refused = "Ways ping not sent: the game refused it (%s).",
    sync = "Ways ping not sent: Sync is off.",
    public = "Ways ping not sent: the public channel is off.",
    channel = "Ways ping not sent: you are not in the public Sync channel.",
    switches = "Ways ping not sent: Share ridden ways and Use shared ways are both off.",
    busy = "Ways ping: busy, try again later.",
    wait = "Ways ping: once a minute - try again in %d s.",
}
function S.PingCommand()
    local what, x = S.Ping()
    local text = ns.L[PING_SAY[what] or PING_SAY.busy]
    if what == "refused" then text = text:format(x) elseif what == "wait" then text = text:format(x) end
    ns.Print(text)
end

-- The passes' work: messages made ahead (one waits at the most), in pieces of `budget` operations
-- (0.2.5 a5, R2-M2) A message is made in bites: the job first, while there is one; with a message waiting the work
-- frame has nothing to do.
local function Work(budget)
    Register()
    local st = W.State()
    if st.generation ~= run.gen then
        Drop(run.gen ~= nil)
        run.gen = st.generation
    end
    Notice(st)
    if not st.send then return 0 end
    if job then
        local j = job
        local used = JobStep(j, budget, Today())
        if j.done then
            job = nil
            local small = j.msg and j.msg.later and (j.lost or j.rebuild) and j.msg.steps < ROOM_SMALL
            if small and j.msg.all then
                -- ((0.2.7-teilen8) "all" holds of the list as it was looked through: pieces put back since may go too
                local pass = (Passes(false) or {})[j.zone]
                local later = pass and pass.later
                small = type(later) == "table" and (restVer[later] or 0) ~= j.msg.allVer
            end
            if small then
                -- ((0.2.7-teilen7, Codex R2-M2 of teilen6) A second phase's message that lost keys before it went
                -- and has fewer than ROOM_SMALL steps left, while more of the list may go: not sent ("at least 20
                -- steps or all"). Its pieces are in the list still; the look through it begins anew and hands on
                -- as many as fit now - others move up, or it waits for room.
                laterWalk[j.zone] = nil
            elseif j.msg then
                -- ((0.2.6-teilen1) a first phase's message stands before a second phase's that waits)
                if not j.msg.later and queue[1] and queue[1].later and queue[1] ~= pending then
                    table.insert(queue, 1, j.msg)
                else
                    queue[#queue + 1] = j.msg
                end
            elseif j.why == "full" then
                -- (rest full: nothing moves, the zone waits for the next batch - as the take does)
                run.seen[j.zone], run.list = true, nil
            elseif j.why == "nogrid" then
                -- ((0.2.6-teilen4, B1) no W of them because the zone's size is gone: nothing moves, nothing is passed)
                -- ((0.2.7-teilen7, R2-M1) ... and the zone is not done for the day: the batch is set up anew - S.Begin
                -- sets its pass aside until the size is back)
                -- ((0.2.7-teilen8, Codex B1 of teilen7) the reason is the job's own, noted when its encoding failed
                -- (Encoding) - also of a message made anew; the looks through the zone's lists begin anew)
                restWalk[j.zone], laterWalk[j.zone] = nil, nil
                S.gridWaits, run.list = true, nil
            elseif j.why == "empty" or (j.why == "none" and j.rebuild) then
                -- (none of its keys may go now: they are in rest, or gone - the cursor may go past them; of a message
                -- from rest they stay in rest; (0.2.6-teilen1) of a second phase's they stay in later)
                if not j.fromRest and not j.later then S.Sent(j) end
            elseif j.why == "none" then
                -- (no W of them: nothing more of this zone now, as before)
                run.seen[j.zone] = true
                run.zi = run.zi + 1
            end
        end
        return used
    end
    -- ((0.2.6-teilen1, F2.2 P1) one message waits at the most - but a second phase's message that waits does not
    -- hold a first phase's work: that is looked for and made on (firstOnly), and goes before it)
    local parked = queue[1] ~= nil and queue[1].later == true and #queue == 1 and not pending
    if queue[1] and not parked then return 0 end
    local today = Today()
    if run.day ~= today then
        -- another day: a new batch (the passes go on at their cursors)
        run.day, run.list, run.zi = today, nil, 1
        for k in pairs(run.seen) do run.seen[k] = nil end
    end
    -- ((0.2.9-w2; a4) the turn goes to the other zones or back to the end zones: the batch is set up anew in that order)
    do
        local low = S.LowTurn(today)
        if run.low ~= low then run.low, run.list = low, nil end
    end
    -- ((0.2.6-teilen1, F2.3 P3) a piece's step waited for the store in this frame: asked again in the next one)
    if run.holdAt == GetTime() then return 0 end
    if not run.list then
        local list = S.Begin(today) or {}
        run.list, run.zi, run.beganAt = {}, 1, GetTime()
        -- ((0.2.6-teilen4, V1) The order of the work: the passes in their first phase; then the REST of the passes
        -- in their second phase - a piece of rest that may go again is first work (an entry -zone: only the look
        -- through rest); then the second phases.
        local passes = Passes(false) or {}
        local nFirst = 0
        for _, zone in ipairs(list) do
            if passes[zone] and passes[zone].phase ~= 2 then
                nFirst = nFirst + 1
                if not run.seen[zone] then run.list[#run.list + 1] = zone end
            end
        end
        for i = nFirst + 1, #list do
            local zone = list[i]
            if passes[zone] and #passes[zone].rest > 0 and not run.seen[-zone] then run.list[#run.list + 1] = -zone end
        end
        -- ((0.2.6-teilen5) ... and the rest of a pass in its second phase that RESTS (it gave its place): what may
        -- go again there is first work as well. Only its rest is looked through - the pass keeps resting, its
        -- pieces put back wait for a place. (A pass set aside for its zone's size is not looked at.)
        local more = {}
        for zone, pass in pairs(passes) do
            if pass.resting and not pass.nogrid and pass.phase == 2 and #pass.rest > 0 and not run.seen[-zone] then more[#more + 1] = zone end
        end
        table.sort(more, Turn(Marks(false)))
        for _, zone in ipairs(more) do run.list[#run.list + 1] = -zone end
        for i = nFirst + 1, #list do
            local zone = list[i]
            if not run.seen[zone] then run.list[#run.list + 1] = zone end
        end
    end
    local entry = run.list[run.zi]
    if not entry then
        -- ((0.2.6-teilen4, B1) a zone waits for its size: the batch looks again every ten seconds)
        if S.gridWaits and GetTime() - (run.beganAt or 0) >= 10 then run.list = nil end
        return 0
    end
    local zone, restOnly = entry, false
    if entry < 0 then zone, restOnly = -entry, true end
    local zones = Zones()
    local z = zones and zones[zone]
    local passNow = (Passes(false) or {})[zone]
    -- ((0.2.6-teilen1) the second phase goes by the saved list alone: the zone's keys are not put in order for it)
    if z and not (passNow and passNow.phase == 2) then
        local used = Prepare(zone, z, budget)
        if used > 0 then return used end
    end
    local msg, why = S.Next(zone, st.generation, today, false, true, parked or restOnly)
    if msg then
        job = msg -- (R2-M2: made in the next bites)
        return 1
    end
    if why == "more" then return 1 end -- (the look goes on in the next bite)
    if why == "hold" then
        -- (the store cannot be read now: this zone again in the next work frame)
        run.holdAt = GetTime()
        return 0
    end
    if why == "room" then
        -- ((0.2.7-teilen6, N1) a second phase's pieces wait for room in the window or the day: nothing is put
        -- together, the zone keeps its turn - asked again in the next work frame. (A zone that waits for its size
        -- is still looked for every ten seconds, as at the list's end.)
        if S.gridWaits and GetTime() - (run.beganAt or 0) >= 10 then run.list = nil end
        return 0
    end
    if why == "phase" then
        -- (the zone's first phase is over: the passes in order anew - first phases before second ones)
        run.list = nil
        return 1
    end
    if why == "done" then
        S.Close(zone)
        -- (a place is free: another zone may begin in this batch)
        -- (0.2.6 syncfix, the live test of 0.2.6-m3: "Ways sent today: 0", three open passes) The zone is not done for
        -- the day here: a pass left open from an earlier day closes with pieces of a later day still due, S.Begin opens
        -- it anew at once, and it is worked in this batch. A pass of today closes for the day - its mark is yesterday,
        -- S.Begin does not open it again. Before, the zone was marked done: the pass opened anew took one of the three
        -- places and nobody worked it - with three of them no zone got a pass until the next day.
        run.list = nil
        return 1
    end
    -- ((0.2.6-teilen1) a second phase's message waits and this zone is in its second phase: nothing of a first
    -- phase here - the zone goes on when that message went)
    if parked and not restOnly and passNow and passNow.phase == 2 then return 0 end
    if why == "nogrid" then
        -- ((0.2.7-teilen7, Codex R2-M1 of teilen6) The zone's size went after the batch was set up: the zone is not
        -- done for the day (before: marked as seen - with the size back it was not worked until the next day, and
        -- the look every ten seconds never began). The batch is set up anew: S.Begin sets its pass aside - cursor,
        -- lists and mark as they are - and says that a zone waits (S.gridWaits); with the size back it is worked.
        S.gridWaits, run.list = true, nil
        return 1
    end
    -- nothing more of this zone now ("empty", "wait", "none"): the next one; this zone again next batch
    run.seen[entry] = true
    run.zi = run.zi + 1
    return 1
end
S.Work = Work

-- (the tests, and Sync.lua's coordinator) the session begins anew: nothing waits, the batch begins again
function S.Reset()
    Drop(false)
    run.gen, run.day, run.low = nil, nil, nil
    for k in pairs(run.seen) do run.seen[k] = nil end
    for i = #windowT, 1, -1 do windowT[i], windowN[i] = nil, nil end
    fails, retryAt, pauseUntil = 0, -math.huge, -math.huge
    for k in pairs(work) do work[k] = nil end
    for k in pairs(restWalk) do restWalk[k] = nil end
    for k in pairs(laterWalk) do laterWalk[k] = nil end
    holdSince, run.holdAt = nil, nil
    -- (nothing that came waits to be looked at)
    for _, list in pairs(line) do
        for i = 1, QUEUE do list[i] = nil end
    end
    lineAt, lineN, lineW, arrived = 0, 0, 0, 0
    burstAt, burstN = nil, 0
end

-- the work frame: at most 0.3 ms a frame of the passes' work (WaysSync all in all 0.5 ms, F3 §5.4).
-- (0.2.5 a7, S4a-3 R1-M2: 0.3, not 0.4. A bite begins only while it is foreseen to end within FRAME_MS, and it is
-- foreseen as dear as BITE_MS at the least: no bite begins later than 0.2 ms into the frame. With 0.4 a frame's
-- work ended at 0.4 ms when all went as foreseen - and beside other work of the machine a bite took two or three
-- times its usual time now and then (measured: up to 0.3 ms in place of 0.1), a frame came to 0.5 ms. Now a bite
-- twice as dear as foreseen, at the last moment, still ends by 0.4 ms.)
local FRAME_MS = 0.3
S.FRAME_MS = FRAME_MS
local clock = function() return (S.clock or debugprofilestop)() end
local frame = CreateFrame("Frame")
-- (a login or /reload begins a new session: nothing made waits, the batch begins anew; the passes go on)
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function() S.Reset() end)
-- (0.2.5 a5, R2-M2) What the coordinator spent in this frame - its take, the transport, the result (Sync.lua's send
-- tick, before the work frame in the same frame): the work frame keeps it free. And a bite is foreseen as dear as
-- BITE_MS at the least (the dearest kind of bite: the look through rest, a bite of a message being made) - a frame
-- of small bites does not go on to the end of its time and then meet a dear one.
local BITE_MS = 0.1
S.BITE_MS = BITE_MS
local coordAt, coordMs, takenAt = nil, 0, nil
local receiveTurn = false
local function Spent(now, ms)
    if coordAt ~= now then coordAt, coordMs = now, 0 end
    coordMs = coordMs + ms
end
S.Take = function(now)
    local t0 = clock()
    local text = Take(now)
    local t1 = clock()
    Spent(now, t1 - t0)
    takenAt = text and t1 or nil -- (the transport runs between the take and its result)
    return text
end
S.Result = function(ok, now, result)
    local t0 = clock()
    Result(ok, now, result)
    Spent(now, clock() - (takenAt or t0))
    takenAt = nil
end
function S.Frame()
    if not ns.db then return end
    local t0 = clock()
    -- (0.2.5 a6) what came since the last work frame was put in line: foreseen at ARRIVE_MS a message
    local spent = arrived * ARRIVE_MS
    arrived = 0
    if coordAt == GetTime() then spent = spent + coordMs end
    coordAt, coordMs = nil, 0
    -- (0.2.5 a4, R1 M3) a bite begins only while it fits into FRAME_MS: by the largest bite of this frame so far
    -- (0.2.5 a6) first the messages in line, in the order they came, LOOKS at a time - each such look a bite as any
    -- other; what does not fit waits for the next frame
    local now, biggest, idle = t0, BITE_MS, 0
    while lineN > 0 and now - t0 + biggest + spent < FRAME_MS do
        S.Look(LOOKS)
        local t = clock()
        if t - now > biggest then biggest = t - now end
        now = t
    end
    -- (0.2.5 a6, S4a-3) the receiver's work (a message checked and taken in, the look through the store) and the
    -- sender's take turns in the same time of a frame; the frame ends when neither has anything to do
    while now - t0 + biggest + spent < FRAME_MS do
        receiveTurn = not receiveTurn
        local used
        if receiveTurn then used = R.Work(64) else used = Work(64) end
        if used == 0 then
            idle = idle + 1
            if idle == 2 then break end
        else
            idle = 0
            local t = clock()
            if t - now > biggest then biggest = t - now end
            now = t
        end
    end
end
-- (S.Frame looked up each frame: the tests time it)
frame:SetScript("OnUpdate", Wrap("WaysSync", function() S.Frame() end))

-- (part 7) /gcr ways: today's steps of the day's limit, the open passes, the sending on / waiting and why /
-- paused, and what was heard (only counted in S4a-2)
local WAITS = {
    sync = "Sync is off",
    public = "the public channel is off",
    channel = "not in the public Sync channel",
    share = "Share ridden ways is off",
    notice = "less than 10 minutes since the first notice",
    login = "less than 5 minutes since the login",
    instance = "you are in an instance or a battleground", -- (0.2.7 wege1)
}
S.WAITS = WAITS
-- why it does not send now: nil (it sends), or a key of WAITS, "pause"/"retry" and the seconds, or "day"
function S.Why(now)
    local st = W.State()
    if not st.enabled then return "sync" end
    if not st.public then return "public" end
    if not st.joined then return "channel" end
    if not st.share then return "share" end
    if InInstance() then return "instance" end
    local what, left = S.Pause(now)
    if what then return what, math.ceil(left) end
    if not st.send then
        local who = ns.PlayerKey()
        local seen = who and type(ns.db.waysShareNotices) == "table" and ns.db.waysShareNotices[who]
        return (type(seen) ~= "number" or time() - seen < 600) and "notice" or "login"
    end
    if DaySteps(Today()) >= DAY_STEPS then return "day" end
end
function S.Status()
    local L = ns.L
    ns.Print((L["Ways sent today: %d of %d steps."]):format(DaySteps(Today()), DAY_STEPS))
    -- ((0.2.6-teilen1) of them: sent in a first phase (steps of a build before this one count here) and in a
    -- second; and the pieces put back that wait for their second phase. (0.2.6-teilen4, V3) The line names the
    -- phases of the sending - not what a piece is worth: one sent first because the list was full, or by a build
    -- before this one, is not "new or better".)
    do
        local d = ns.db.waysDay
        local all = DaySteps(Today())
        local second = (type(d) == "table" and d.day == Today() and type(d.later) == "number") and d.later or 0
        if second > all then second = all end
        ns.Print((L["  Of them sent first: %d, held back and sent later: %d. Held back and waiting: %d."]):format(all - second, second, LaterAll()))
    end
    local passes = Passes(false)
    local zones = {}
    for zone in pairs(passes or {}) do zones[#zones + 1] = zone end
    table.sort(zones)
    if #zones == 0 then
        ns.Print(L["Open passes: none."])
    else
        for i, zone in ipairs(zones) do zones[i] = (ns.GetZoneName and ns.GetZoneName(zone)) or tostring(zone) end
        ns.Print((L["Open passes: %d (%s)."]):format(#zones, table.concat(zones, ", ")))
    end
    local why, left = S.Why(GetTime())
    if not why then
        ns.Print(L["Sending ways: on."])
    elseif why == "pause" then
        ns.Print((L["Sending ways: paused for %d s after three failed sends."]):format(left))
    elseif why == "retry" then
        ns.Print((L["Sending ways: trying again in %d s after a failed send."]):format(left))
    elseif why == "day" then
        ns.Print(L["Sending ways: the day's limit is reached."])
    else
        ns.Print((L["Sending ways: waits - %s."]):format(L[WAITS[why]]))
    end
    -- (0.2.7 wege1) the failed sends of this session and the game's last answer to one, by its name
    if stats.failed > 0 then
        ns.Print((L["Failed sends this session: %d, the game's last answer: %s."]):format(stats.failed, stats.lastResult or "?"))
    end
    -- (0.2.5 a6, S4a-3) the foreign pieces, the senders' accounts, what was taken in and what was dropped, by reason
    R.Status()
    ns.Print((L["Heard: %d ways, %d pings seen, %d own echoes, %d misaddressed W."]):format(
        heard.ways, heard.pings, heard.echo, heard.misaddressed))
end

-- /gcr ways ping (Core.lua hands /gcr ways to WaysSharing.lua's command: the ping is this file's)
local command = W.Command
function W.Command(rest)
    local cmd = (rest or ""):lower():match("^%s*(.-)%s*$")
    if cmd == "ping" then return S.PingCommand() end
    if cmd == "heard" then return S.HeardCommand() end
    command(rest)
    if cmd == "" then S.Status() end
    if cmd ~= "" and cmd ~= "clear" and cmd ~= "collector on" and cmd ~= "collector off" then
        ns.Print(ns.L["  /gcr ways ping    - one test message to the public channel (once a minute)"])
        ns.Print(ns.L["  /gcr ways heard   - the last five P/W messages heard (kept in memory only)"])
    end
end

-- (/gcr perf: the coordinator's take and result and what comes under the ways' prefix - booked to "WaysSync" as
-- the work frame is; Sync.lua looks them up at each call)
S.Take, S.Result, S.Heard = Wrap("WaysSync", S.Take), Wrap("WaysSync", S.Result), Wrap("WaysSync", S.Heard)
