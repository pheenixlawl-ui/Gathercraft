local _, ns = ...
local W = ns.WaysSync
local floor = math.floor

---------------------------------------------------------------------------
-- (0.2.5 a6, S4a-3) Receiving the ways (concept F3 §5.2, §5.3, §6, §7, §9; F4 §C-§F; F4.1 Nr. 3; F4.2 Nr. 3;
-- F4.3 §2; F4.4 §2). Foreign pieces are taken in, stored and counted here - nothing of them is used for a
-- way or drawn (that is S4a-4).
--   The entry is WaysSend.lua: only a W under GathercraftW from the public Sync channel as it was when the W
--   came, from another character, comes here. When it comes (R.Arrive): the ways' own window (10 W in a second
--   window - independent of the 40 places of the node messages), only counted. A moment later, in the work
--   frame, with the time it came (R.Offer): wanted at all (Use or the collector on), the sender's account (see
--   below), the buffer (30 s; 20 W wait at the most - those WaysSend.lua has in line for its look and those in
--   the buffer together, see there; (0.2.8-geteilt3..5) the time the work waits for an order of pieces to push
--   out is credited, see Age). Nothing is decoded in the event: the
--   work frame (WaysSend.lua's S.Frame, within WaysSync's 0.5 ms a frame) decodes a message in bites, all
--   or nothing, reserves its steps on the sender's account and takes its pieces in, in bites.
--   Accounts, by the sender's code (24 bits, WaysIdentity.lua), per session of the receiver: 480 steps in
--   a sliding 60 s (by the time the message came) and 6,000 a day (3,000 before 0.2.6-teilen1). At most 200 accounts a session; with
--   all 200 taken every new code stays out until the session ends (midnight frees none: it only empties
--   the days' counters; the 60 s go on over it). Counted are the steps as they were sent - a piece sent
--   twice in one message counts twice and is stored once. The steps are reserved when the message is
--   checked, booked when it is taken in, given back when it is aborted.
--   The store: ns.db.waysForeign[zone] = { n = pieces, m = the zone's multiplier, e = { [part] = { [key] =
--   number } }, i = { [part] = { [key] = more codes } } }, the key as Paths.lua has it. The number holds the
--   day of the last report (14 bits), the cost's stage (0-3: 100/150/200/300), "normal" (one report without
--   a fall), how many codes are kept (1-8) and the smallest code; i holds the others: the second code as a
--   number, with three or more (the collector) the codes after the first as four letters each. No name is
--   ever stored.
--   A zone's pieces lie in 256 small tables (parts 0-255), not in one: the game puts a table in order all at
--   once when a new key finds no room in it - 8,000 pieces in one table are tenths of a millisecond in one
--   step, at a full zone (a piece out, a piece in) again and again, and no bite can be cut around it. The
--   part is the top 8 of the low 24 bits of key * m; m is an odd number below 2^24 the zone gets by chance
--   when it is made, on this computer only (never sent) - whatever keys come, no sender can aim them at one
--   part. A part that is empty is no table. The orders of the pieces to push out are kept in pages of 1,024.
--   Joining (F3 §6.3): normal by OR, the cost's highest stage, the latest day, the smallest 2 codes (the
--   collector: 8) - the same whatever the order, the split into messages or a repeat. The own code never
--   counts.
--   Limits: 8,000 pieces a zone and 60,000 in all (the collector: 50,000 and 200,000; (0.2.8-geteilt1) 30,000 in
--   all before). A new piece at a limit pushes out a piece with one code only - the zone's limit first (a full zone
--   without such a piece drops the new one and pushes out nothing elsewhere), then the limit of all. (0.2.8-geteilt1,
--   Sven 04.12.2026, stage 1 of the concept "geteilte Wege") Which one: the pieces you have yourself first (see
--   "Pushing out at the limits"), then the oldest day; between the zones, at the same, the zone with the most pieces
--   of one code (the smallest zone before - zones with small numbers kept almost nothing), then the smallest zone;
--   in the zone a mixed order of the keys (the smallest key before). Pieces not reported for 90 days expire, in bites - only with
--   Sync on and Use or the collector on; after every change of the switches, a login and at a new day the
--   whole store is looked through first: until then nothing is taken in and R.Usable() says no. (0.2.6,
--   S4a-4: the route's net has its own release, R.Free - see "The reading side for the route's net".)
--   Changes (F4 §F): every message waiting and the one being taken in carry the generation of W.State()
--   they came in; after any change of it they are dropped - what was written of a message half taken in
--   is taken back (the pieces, the pieces pushed out, the codes), its steps are given back.
---------------------------------------------------------------------------
local R = {}
ns.WaysReceive = R

local LIMITS = {
    window = 10,                     -- W in a second window
    -- steps per sender in a sliding 60 s, by when they came. ((0.2.6-teilen2, teilen3) 480, 300 before: a sender
    -- sends 240 in any 60 s of its own clock; with the channel's delay a little shorter for a later message, 60 s
    -- here hold one window's 240 and the first message of the next. That message was dropped, and the sender had
    -- booked it as sent. A message may have 240 steps itself: 480 - the sender's window and one full message - lets
    -- every such pair in; a sender that floods is still held.)
    minute = 60, minuteSteps = 480,
    daySteps = 6000,                 -- steps per sender a day ((0.2.6-teilen1) 3,000 before: a sender sends 4,800 a day now)
    accounts = 200,                  -- senders a session
    buffer = 20, age = 30,           -- messages waiting, and for how long (s)
    burst = 60,                      -- (0.2.5 a8, R2-M1) P/W told apart in one frame; the ones after: dropped as a burst
    ids = 2, idsCollector = 8,       -- sender codes kept with a piece
    -- pieces ((0.2.8-geteilt1) 30,000 in all before; a zone keeps 8,000 - as many as your own ways keep in a zone,
    -- and about what a zone's net takes: 8,000 squares, 20,000 edges with your own)
    zone = 8000, total = 60000,
    zoneCollector = 50000, totalCollector = 200000,
    expire = 90,                     -- days
}
R.LIMITS = LIMITS

local DAYS, KEYS = 16384, 16777216
local sym = W.Symbols
local digit = {}
for n = 0, 63 do digit[sym[n]:byte()] = n end

local stats = { taken = 0, steps = 0, new = 0, changed = 0, full = 0, evicted = 0, evictedOwn = 0, expired = 0 }
local dropped = { other = 0, unknown = 0, identity = 0, unwanted = 0, busy = 0, quota = 0, accounts = 0, invalid = 0,
    buffer = 0, old = 0, aborted = 0, burst = 0 }
local REASONS = { "busy", "other", "unknown", "identity", "unwanted", "quota", "accounts", "invalid", "buffer", "old", "aborted", "burst" }
local RESULT = { waiting = "waiting", taken = "taken in" }
for _, reason in ipairs(REASONS) do RESULT[reason] = "dropped (" .. reason .. ")" end
-- (0.2.6 syncdiag; the live test of 01.12.2026: every W heard "invalid") the causes of "invalid": no sender code
-- (id), the text protected at the decoding (secret), a zone without a map grid (grid), a text that is no W (decode)
local invalidWhy = { id = 0, secret = 0, grid = 0, decode = 0 }
R.stats, R.dropped, R.invalidWhy = stats, dropped, invalidWhy

-- (0.2.6, S4a-4; F3 §8, Nachtrag 1 N1/N2) The route's net (Ways.lua) uses the pieces fit for the net - two sender
-- codes or more, not older than 90 days - through the narrow reading side further down (R.Net, R.Copy): it gives
-- only what is BOOKED.
-- What a message being taken in has written so far is not seen there - the pieces it touched read as they were
-- before it, until its last step is done and it is booked (or it is taken back, and nothing was ever seen).
-- While a farm run listens (R.Listen) it is told:
--   "new", n   a message is booked, and n of its steps made a piece fit for the first time (its second code),
--              normal, or dearer: one change for the net, with all of the message's pieces. A repeat, a later
--              day, a further code or a list cut from 8 codes to 2 tells nothing.
--   "gone"     pieces are gone (the store cleared, something that was no piece taken out): nothing found with
--              them counts.
--   "old"      a piece fit for the net has expired and is taken out: nothing found with it counts - in a net
--              built on an earlier day (R.Copy gives no piece older than 90 days: a net of today never had it).
--   "free"     the net is released for the shared pieces (see R.Free) - told when it was not before.
-- With nobody listening this is one empty check each. Nothing of the store, of what is taken in, of what is
-- counted or of the rules changes for it.
local listen
local function Tell(zoneID, kind, n)
    if not listen then return end
    -- (an error in the listener never stops the receiver's own work half done: it is shown, not thrown)
    local ok, err = pcall(listen, zoneID, kind, n)
    if not ok then
        if geterrorhandler then geterrorhandler()(err) else error(err, 0) end
    end
end
function R.Listen(fn) listen = fn end

-- (0.2.6-s4a4-3, R2-M1; Codex' second check of the build) The keys of the pieces fit for the net - two sender codes
-- or more - zone by zone, each a plain list in the order they were found: what the route's net reads (R.Copy), in
-- bites, by its place in the list. (A part of the store holds what its keys' multiplier sends there - with a small
-- multiplier a whole zone: walking a part could not be cut into bites without a rule, and a rule cut pieces off.)
-- In memory only. Made by the look through the whole store (the one that gives the release): every piece it leaves
-- in the store with two codes or more; it becomes the list in use when the look ends, the list before it stays in
-- use until then. A piece booked as fit for the first time is put at its zone's end (a message's when the message
-- is booked). Nothing is taken out between two looks: a piece that is gone, or not fit any more, is found so when
-- it is read (R.Copy asks the store for every key). No key comes into a list twice, and a list is never longer than
-- its zone has pieces: at the limits only pieces with ONE code are pushed out (see Top), so a piece fit for the net
-- leaves the store only by a look (which makes the lists anew) or with the whole store (R.Clear).
-- db: the saved data the lists are of (nil: there are none - no look has ended with Sync and Use on).
local fit = { db = nil, zones = {}, n = {} }
local function FitAdd(lists, counts, zoneID, key)
    local list = lists[zoneID]
    if not list then
        list = {}
        lists[zoneID], counts[zoneID] = list, 0
    end
    local n = counts[zoneID] + 1
    counts[zoneID], list[n] = n, key
end
local function FitBooked(zoneID, key)
    if fit.db ~= nil and fit.db == ns.db then FitAdd(fit.zones, fit.n, zoneID, key) end
end
local function FitSet(st, db, lists, counts)
    if st.useForeign then
        fit.db, fit.zones, fit.n = db, lists or {}, counts or {}
    else
        fit.db, fit.zones, fit.n = nil, {}, {}
    end
end

-- a message is dropped: counted by its reason; /gcr ways heard says it with the message
local function Drop(reason, entry, why)
    dropped[reason] = dropped[reason] + 1
    if reason == "invalid" and invalidWhy[why] then
        invalidWhy[why] = invalidWhy[why] + 1
        if entry then entry.result = "dropped (invalid: " .. why .. ")" end
        return
    end
    if entry then entry.result = RESULT[reason] end
end
R.Drop = Drop

---------------------------------------------------------------------------
-- The store
---------------------------------------------------------------------------
local function Pack(id1, n, normal, stage, day)
    return (((id1 * 16 + n) * 2 + normal) * 4 + stage) * DAYS + day
end
local function Unpack(meta)
    local day = meta % DAYS
    local r = (meta - day) / DAYS
    local stage = r % 4
    r = (r - stage) / 4
    local normal = r % 2
    r = (r - normal) / 2
    local n = r % 16
    return (r - n) / 16, n, normal, stage, day
end
local function Store(make)
    local db = ns.db
    if not db then return end
    local s = db.waysForeign
    if type(s) ~= "table" then
        if not make then return end
        s = {}
        db.waysForeign = s
    end
    return s
end
local function Good(z)
    if type(z) ~= "table" or type(z.e) ~= "table" or type(z.i) ~= "table" or type(z.n) ~= "number" then return false end
    local m = z.m
    return type(m) == "number" and m > 0 and m < KEYS and m % 2 == 1
end
-- how many pieces there are in all: by the zones' counts (the look through the store sets them right)
local countedFor, total = nil, 0
local indexes, building = {}, nil
local function Total()
    local s = Store()
    if s ~= countedFor then
        countedFor, total = s, 0
        indexes, building = {}, nil
        if s then
            for _, z in pairs(s) do
                if Good(z) then total = total + z.n end
            end
        end
    end
    return total
end
-- a zone's multiplier, by chance: an odd number below 2^24
local function Salt()
    return math.random(0, 8388607) * 2 + 1
end
local function Zone(s, zoneID)
    local z = s[zoneID]
    if Good(z) then return z end
end
-- the zone's record, made when there is none
local function MakeZone(s, zoneID)
    local z = s[zoneID]
    if Good(z) then return z end
    z = { n = 0, m = Salt(), e = {}, i = {} }
    s[zoneID] = z
    indexes[zoneID] = nil
    return z
end
-- the part of the zone a key lies in (0-255)
local function Part(z, key)
    local h = key * z.m % KEYS
    return (h - h % 65536) / 65536
end
-- the piece's number (nil: there is none) and its part
local function Find(z, key)
    local h = key * z.m % KEYS
    local b = (h - h % 65536) / 65536
    local t = z.e[b]
    if type(t) == "table" then return t[key], b end
    return nil, b
end
-- the codes of a piece after its first
local function More(z, b, key)
    local t = z.i[b]
    if type(t) == "table" then return t[key] end
end
-- a value into a part of e or i (`all`); nil takes it out, and a part left empty is no table
local function Set(all, b, key, v)
    local t = all[b]
    if v == nil then
        if type(t) == "table" then
            t[key] = nil
            if next(t) == nil then all[b] = nil end
        end
    else
        if type(t) ~= "table" then
            t = {}
            all[b] = t
        end
        t[key] = v
    end
end
-- the store is empty: no table of it stays in the saved data
local function Tidy()
    local db = ns.db
    local s = db and db.waysForeign
    if type(s) == "table" and next(s) == nil then
        db.waysForeign = nil
        countedFor, total = nil, 0
        indexes, building = {}, nil
    end
end

-- a piece's codes, the smallest first, in `ids` (one list for all: read, changed, written back)
local ids = {}
local function ReadIds(z, b, key, id1, n)
    ids[1] = id1
    if n < 2 then return 1 end
    local v = More(z, b, key)
    if n == 2 then
        if type(v) ~= "number" then return 1 end
        ids[2] = v
        return 2
    end
    if type(v) ~= "string" or #v ~= (n - 1) * 4 then return 1 end
    for j = 2, n do
        local a, b, c, d = v:byte((j - 2) * 4 + 1, (j - 2) * 4 + 4)
        ids[j] = ((digit[a] * 64 + digit[b]) * 64 + digit[c]) * 64 + digit[d]
    end
    return n
end
local letters = {}
local function IdsValue(n)
    if n < 2 then return nil end
    if n == 2 then return ids[2] end
    for j = 2, n do
        local id = ids[j]
        letters[j - 1] = sym[floor(id / 262144)] .. sym[floor(id / 4096) % 64] .. sym[floor(id / 64) % 64] .. sym[id % 64]
    end
    return table.concat(letters, "", 1, n - 1)
end

-- what a message being taken in changed, to take it back: zone, key, the number and the codes of before
-- (false: there was none)
local function Log(job, zoneID, key, meta, more)
    if not job then return end
    local log = job.log
    local p = #log
    log[p + 1], log[p + 2], log[p + 3], log[p + 4] = zoneID, key, meta or false, more or false
end

---------------------------------------------------------------------------
-- Pushing out at the limits: per zone the pieces with one code, in order - a heap, made in bites when the zone (or
-- the store) is first full, in memory only. A piece that changed since (a second code, a later day, gone) is found
-- out when it comes up.
-- (0.2.8-geteilt1) The order: (class * 2^14 + day) * 2^24 + the mixed key.
--   class  0: a piece you have yourself - your own piece of the same key, or your own way back over that edge (as
--          Ways.lua's net counts a shared piece "covered by your own": it never uses it); 1: the others. Yours go
--          first: such a piece is still taken in and kept while there is room (smart sharing asks how many others
--          reported a piece of yours, R.Confirmed), but it is worth least. The class is read when the piece comes
--          into the order (it comes, a later day, the order made); when it comes up it is read again - a piece that
--          is not yours any more goes back into the order as another's. ((0.2.8-geteilt2, Codex' B1) A piece that
--          becomes yours since - you ride it, or the piece the other way - is told by Paths.lua (R.Touched): it comes
--          into the order once more, as yours, before the next piece is pushed out. Your table of the zone replaced
--          (/gcr paths clear yes, another profile): the order is made anew, in bites (B2).)
--   the mixed key: key * m * MIX, the low 24 bits - a fixed order of the zone's pieces that looks like chance, the
--          same after every login (m is the zone's own multiplier, MIX one for all). Not the part's number itself
--          (key * m): the pieces that stay would gather in the last parts, and a part of thousands is put in order
--          at once when it grows (see the store). The key is got back with the inverse of m * MIX.
-- Measured for the choice (concept "geteilte Wege", Opus 2, 04.12.2026): the order in which the pieces came
-- (first in, first out) made 0-9 % more pieces fit at 60,000 in a model, up to 30 % with a store far too small;
-- it would be lost at every login and needs a list of its own. The mixed order needs nothing kept.
---------------------------------------------------------------------------
local MIX = 10368889 -- (odd: 0x9E3779)
-- the inverse of an odd number modulo 2^24 (Newton: every round doubles the right bits - 3, 6, 12, 24)
local function Inverse(a)
    local x = a
    for _ = 1, 4 do x = x * ((2 - a * x % KEYS) % KEYS) % KEYS end
    return x
end
-- the place in the order (class 0 or 1, the day, the mixed key)
local function Order(class, day, mixed)
    return (class * DAYS + day) * KEYS + mixed
end
-- The pieces of your own in the zone - Paths.lua's saved table of the zone ({ [key] = value }), read only, here
-- without its functions (they may look through the whole saved data first) - nil: none
local GRID = 1024 -- (squares per row in a key, as in Paths.lua)
local function OwnPieces(zoneID)
    local db = ns.db
    local p = db and db.paths
    local zones = type(p) == "table" and p.zones
    local z = type(zones) == "table" and zones[zoneID]
    local e = type(z) == "table" and z.e
    if type(e) == "table" then return e end
end
-- the piece the other way over the same edge (both ways: Back(Back(key)) is key)
local function Back(key)
    local dir = key % 9
    return ((key - dir) / 9 + ((dir - dir % 3) / 3 - 1) * GRID + dir % 3 - 1) * 9 + 8 - dir
end
-- Do you have this piece yourself (`own`: OwnPieces of its zone)? The same key, or the piece the other way with a
-- way back - ridden without a fall, or not every time with one (Ways.lua's Back and HasBack, Paths.lua's fall class)
local function IsOwn(own, key)
    if not own then return false end
    if own[key] ~= nil then return true end
    local v = own[Back(key)]
    if type(v) ~= "number" then return false end
    local falls = floor(v / 4294967296) % 256
    if falls == 0 then return true end
    local count = floor(v / 16384) % 256
    -- (Paths.lua's FallClass: 2, a sure fall, is ridden twice or more and every time with a fall)
    return not (falls >= count and count >= 2)
end
local units = 0 -- work a bite did beyond its steps (the heaps)
-- ((0.2.8-geteilt2, Codex' B2) the work Top may do in a bite: it stops at `cap` units when it did some (stirred) -
-- and the bite ends with the step not done (deferred): the next bite goes on with it)
local cap, stirred, deferred = math.huge, false, false
local LATE = 1024 -- (keys told by Paths.lua waiting for the zone's next push-out: more, and the order is made anew)
-- The heap lies in pages of 1,024 (no table of it grows beyond that): its place i (from 1) is the slot i % 1024 + 1
-- of the page (i - i % 1024) / 1024 + 1 - the two children of a place, 2i and 2i + 1, lie in the same page.
local PAGE = 1024
local function SiftDown(pages, n, i)
    local o = i % PAGE
    local page = pages[(i - o) / PAGE + 1]
    local v = page[o + 1]
    while true do
        local c = i * 2
        if c > n then break end
        local oc = c % PAGE
        local pc = pages[(c - oc) / PAGE + 1]
        local cv = pc[oc + 1]
        if c < n then
            local other = pc[oc + 2]
            if other < cv then c, oc, cv = c + 1, oc + 1, other end
        end
        if cv >= v then break end
        page[o + 1] = cv
        i, o, page = c, oc, pc
    end
    page[o + 1] = v
end
-- the page of the place i, made when there is none (the first page's first slot is no place: filled, the page a list)
local function PageOf(pages, i, o)
    local p = (i - o) / PAGE + 1
    local page = pages[p]
    if not page then
        page = p == 1 and { 0 } or {}
        pages[p] = page
    end
    return page
end
local function Push(ix, v)
    local pages = ix.heap
    local i = ix.n + 1
    ix.n = i
    local o = i % PAGE
    local page = PageOf(pages, i, o)
    while i > 1 do
        local parent = (i - i % 2) / 2
        local op = parent % PAGE
        local pp = pages[(parent - op) / PAGE + 1]
        local pv = pp[op + 1]
        if pv <= v then break end
        page[o + 1] = pv
        i, o, page = parent, op, pp
    end
    page[o + 1] = v
end
local function Pop(ix)
    local pages, n = ix.heap, ix.n
    local o = n % PAGE
    local page = pages[(n - o) / PAGE + 1]
    local last = page[o + 1]
    page[o + 1] = nil
    n = n - 1
    ix.n = n
    if n > 0 then
        pages[1][2] = last
        SiftDown(pages, n, 1)
    end
    units = units + 4
end
-- ((0.2.8-geteilt1) ones: the zone's pieces with one code now - kept while the order is ready; id: the zone; inv:
-- the inverse of m * MIX)
-- ((0.2.8-geteilt2) own: your table of the zone the order knows (see Top); late, nl: the keys told, their number)
local function Index(zoneID, z)
    local ix = indexes[zoneID]
    if ix and (ix.z ~= z or (ix.ready and ix.n > 2 * z.n + 64)) then ix = nil end
    if not ix then
        ix = { z = z, id = zoneID, heap = {}, n = 0, ones = 0, inv = Inverse(z.m * MIX % KEYS), ready = false, phase = "scan",
            own = OwnPieces(zoneID), late = {}, nl = 0 }
        indexes[zoneID] = ix
    end
    if not ix.ready then building = ix end
    return ix
end
-- the zone's order is no longer right: made anew when it is needed
local function Forget(zoneID)
    local ix = indexes[zoneID]
    if ix then
        indexes[zoneID] = nil
        if building == ix then building = nil end
    end
end
local function BuildStep(ix, budget)
    local used = 0
    if ix.phase == "scan" then
        -- (part by part: ix.b the part being read - ix.t its table, ix.key the last key read of it)
        local e, pages, n, ones, m = ix.z.e, ix.heap, ix.n, ix.ones, ix.z.m
        local own = OwnPieces(ix.id)
        local b, part, key = ix.b, ix.t, ix.key
        while used < budget do
            used = used + 1
            if not part then
                b, part = next(e, b)
                if b == nil then
                    ix.phase, ix.at = "heap", floor(n / 2)
                    break
                end
                if type(part) ~= "table" then part = nil end
                key = nil
            else
                local meta
                key, meta = next(part, key)
                if key == nil then
                    part = nil
                else
                    local _, count, _, _, day = Unpack(meta)
                    if count == 1 then
                        n, ones = n + 1, ones + 1
                        local o = n % PAGE
                        PageOf(pages, n, o)[o + 1] = Order(IsOwn(own, key) and 0 or 1, day, key * m % KEYS * MIX % KEYS)
                    end
                end
            end
        end
        ix.n, ix.ones, ix.b, ix.t, ix.key = n, ones, b, part, key
        return used + 1
    end
    local heap, n, at = ix.heap, ix.n, ix.at
    while at >= 1 and used < budget do
        SiftDown(heap, n, at)
        at = at - 1
        used = used + 2
    end
    ix.at = at
    if at < 1 then
        ix.ready = true
        if building == ix then building = nil end
    end
    return used + 1
end
-- ((0.2.8-geteilt2) your table of the zone - false: another one than the order was made with (/gcr paths clear yes,
-- a zone of yours emptied: Paths.lua makes a new one): the order is made anew, in bites - not put right piece by
-- piece (Codex' B2). Read where a piece of yours is looked at: only then can it matter - the pieces of yours come
-- first in the order. No table before: the one now is the order's (what came into it since was told, R.Touched).
local function Mine(ix)
    local own = OwnPieces(ix.id)
    if own ~= ix.own then
        if ix.own then return false end
        ix.own = own
    end
    return own
end
-- the zone's piece to push out next: its key, its class (0: yours) and class * 2^14 + day - nil when it has none
-- with one code only; ((0.2.8-geteilt2) nil, nil, nil, true: the bite's work is done, come again - "anew": the
-- order is to be made anew, see Mine)
local function Top(ix, z)
    local own, read
    -- ((0.2.8-geteilt2, B1) the pieces that became yours since: into the order as yours, once more - the place they
    -- had as another's is found out when it comes up: the piece gone, or yours)
    local late, nl = ix.late, ix.nl
    while nl > 0 do
        if stirred and units >= cap then
            ix.nl = nl
            return nil, nil, nil, true
        end
        stirred = true
        local key = late[nl]
        late[nl] = nil
        nl = nl - 1
        units = units + 2
        local meta = Find(z, key)
        if meta then
            local _, count, _, _, day = Unpack(meta)
            if not read then own, read = Mine(ix), true end
            if own == false then
                ix.nl = nl
                return nil, nil, nil, "anew"
            end
            if count == 1 and IsOwn(own, key) then
                Push(ix, Order(0, day, key * z.m % KEYS * MIX % KEYS))
                units = units + 4
            end
        end
    end
    ix.nl = 0
    local first = ix.heap[1]
    while ix.n > 0 do
        -- ((B2) a piece that is not yours any more, or one that changed: work - the bite's own when it did some)
        if stirred and units >= cap then return nil, nil, nil, true end
        local v = first[2]
        local mixed = v % KEYS
        local rank = (v - mixed) / KEYS
        local day = rank % DAYS
        local key = mixed * ix.inv % KEYS
        local meta = Find(z, key)
        if meta then
            local _, count, _, _, d = Unpack(meta)
            if count == 1 and d == day then
                if rank < DAYS then
                    -- (the first class: still yours? - or back into the order as another's)
                    if not read then own, read = Mine(ix), true end
                    if own == false then return nil, nil, nil, "anew" end
                    if IsOwn(own, key) then return key, 0, rank end
                    Pop(ix)
                    Push(ix, Order(1, day, mixed))
                    units = units + 4
                else
                    return key, 1, rank
                end
            else
                Pop(ix)
            end
        else
            Pop(ix)
        end
        stirred = true
    end
end
local function Evict(s, zoneID, z, key, class, job)
    local meta, b = Find(z, key)
    Log(job, zoneID, key, meta, More(z, b, key))
    Set(z.e, b, key, nil)
    Set(z.i, b, key, nil)
    z.n = z.n - 1
    total = total - 1
    local ix = indexes[zoneID]
    if ix and ix.ready then
        Pop(ix)
        ix.ones = ix.ones - 1
    end
    if job then job.evicted = job.evicted + 1 else stats.evicted = stats.evicted + 1 end
    if class == 0 then
        if job then job.evictedOwn = job.evictedOwn + 1 else stats.evictedOwn = stats.evictedOwn + 1 end
    end
    if z.n <= 0 and next(z.e) == nil then
        -- (a message taken back makes the zone again as it was: with its multiplier)
        if job then
            if not job.salts then job.salts = {} end
            job.salts[zoneID] = z.m
        end
        s[zoneID] = nil
        indexes[zoneID] = nil
    end
    units = units + 4
end
-- room for a new piece in this zone: true; false (the piece is dropped); nil (an order of pieces to push out is
-- being made, or (0.2.8-geteilt2) put right - deferred: come again)
local function Room(s, zoneID, z, collector, job)
    local zoneLimit = collector and LIMITS.zoneCollector or LIMITS.zone
    local totalLimit = collector and LIMITS.totalCollector or LIMITS.total
    if z and z.n >= zoneLimit then
        local ix = Index(zoneID, z)
        if not ix.ready then return nil end
        local key, class, _, later = Top(ix, z)
        if later == "anew" then
            Forget(zoneID)
            Index(zoneID, z)
            return nil
        elseif later then
            deferred = true
            return nil
        end
        if not key then return false end
        Evict(s, zoneID, z, key, class, job)
        return true
    end
    if Total() >= totalLimit then
        -- ((0.2.8-geteilt1) each zone's next piece: the lowest class and day; at the same, the zone with the most
        -- pieces of one code, then the smallest zone)
        local bestZone, bestKey, bestRank, bestOnes, bestClass
        for id, zz in pairs(s) do
            if Good(zz) then
                units = units + 1
                local ix = Index(id, zz)
                if not ix.ready then return nil end
                local key, class, rank, later = Top(ix, zz)
                if later == "anew" then
                    Forget(id)
                    Index(id, zz)
                    return nil
                elseif later then
                    deferred = true
                    return nil
                end
                if key and (not bestKey or rank < bestRank or (rank == bestRank and (ix.ones > bestOnes
                    or (ix.ones == bestOnes and id < bestZone)))) then
                    bestZone, bestKey, bestRank, bestOnes, bestClass = id, key, rank, ix.ones, class
                end
            end
        end
        if not bestKey then return false end
        Evict(s, bestZone, s[bestZone], bestKey, bestClass, job)
        return true
    end
    return true
end

-- One report of a piece by the sender `id` (F3 §6.3): "new", "changed", "same" - or "full" (no room: dropped),
-- "wait" (see Room)
local function Merge(s, zoneID, key, id, stage, normal, today, collector, job)
    local z = Zone(s, zoneID)
    local meta, b
    if z then meta, b = Find(z, key) end
    if not z or meta == nil then
        local room = Room(s, zoneID, z, collector, job)
        if room == nil then return "wait" end
        if not room then return "full" end
        -- (the piece pushed out may have been the zone's last: the zone is made anew then, with another multiplier)
        z = MakeZone(s, zoneID)
        Log(job, zoneID, key, false, false)
        Set(z.e, Part(z, key), key, Pack(id, 1, normal, stage, today))
        z.n = z.n + 1
        total = total + 1
        local ix = indexes[zoneID]
        if ix and ix.z == z and ix.ready then
            Push(ix, Order(IsOwn(OwnPieces(zoneID), key) and 0 or 1, today, key * z.m % KEYS * MIX % KEYS))
            ix.ones = ix.ones + 1
        elseif ix then
            -- (an order not made to its end, or of another table: made anew when it is needed)
            indexes[zoneID] = nil
            if building == ix then building = nil end
        end
        return "new"
    end
    local id1, n, normal0, stage0, day0 = Unpack(meta)
    local limit = collector and LIMITS.idsCollector or LIMITS.ids
    local had = n
    n = ReadIds(z, b, key, id1, n)
    local changed = n ~= had
    local pos, found = n + 1, false
    for j = 1, n do
        local other = ids[j]
        if other == id then
            found = true
            break
        elseif other > id then
            pos = j
            break
        end
    end
    if not found then
        for j = n, pos, -1 do ids[j + 1] = ids[j] end
        ids[pos] = id
        n = n + 1
        if pos <= limit then changed = true end
    end
    if n > limit then
        -- (the largest go - also those of a list from the collector's time)
        if had > limit then changed = true end
        n = limit
    end
    if stage0 > stage then stage = stage0 end
    if normal0 == 1 then normal = 1 end
    local day = day0 > today and day0 or today
    local now = Pack(ids[1], n, normal, stage, day)
    if now == meta and not changed then return "same" end
    Log(job, zoneID, key, meta, More(z, b, key))
    Set(z.e, b, key, now)
    if changed then Set(z.i, b, key, IdsValue(n)) end
    -- ((R2-M1) fit for the first time: its key into the zone's list - a message's when the message is booked)
    if n >= 2 and had < 2 then
        if job then
            local list = job.fitKeys
            if not list then
                list = {}
                job.fitKeys = list
            end
            list[#list + 1] = key
        else
            FitBooked(zoneID, key)
        end
    end
    -- (S4a-4, F3 §8) for the net: fit for the first time, normal now, or dearer - counted with the message and
    -- told when it is booked (N1); a report put in directly (R.Put) is booked as it is written
    if n >= 2 and (had < 2 or normal ~= normal0 or stage ~= stage0) then
        if job then job.fit = (job.fit or 0) + 1 else Tell(zoneID, "new", 1) end
    end
    if n == 1 and day ~= day0 then
        local ix = indexes[zoneID]
        if ix and ix.z == z and ix.ready then Push(ix, Order(IsOwn(OwnPieces(zoneID), key) and 0 or 1, day, key * z.m % KEYS * MIX % KEYS)) end
    end
    -- ((0.2.8-geteilt1) a piece of one code got its second: one less in the zone's count - an order not made to its
    -- end may have counted it already, it is made anew)
    if n >= 2 and had < 2 then
        local ix = indexes[zoneID]
        if ix and ix.z == z and ix.ready then
            ix.ones = ix.ones - 1
        elseif ix then
            Forget(zoneID)
        end
    end
    return "changed"
end

-- what a message half taken in wrote is taken back, the last first - in the store it wrote to (job.s: after a
-- change of the profile that is no longer the store of now)
local function Rollback(job)
    local log, s = job.log, job.s
    local counted = s == countedFor
    for p = #log - 3, 1, -4 do
        local zoneID, key, meta, more = log[p], log[p + 1], log[p + 2], log[p + 3]
        local z = s[zoneID]
        if not Good(z) then
            z = { n = 0, m = job.salts and job.salts[zoneID] or Salt(), e = {}, i = {} }
            s[zoneID] = z
        end
        local was, b = Find(z, key)
        local had = was ~= nil
        Set(z.e, b, key, meta or nil)
        Set(z.i, b, key, more or nil)
        if meta and not had then
            z.n = z.n + 1
            if counted then total = total + 1 end
        elseif had and not meta then
            z.n = z.n - 1
            if counted then total = total - 1 end
        end
    end
    for p = #log - 3, 1, -4 do
        local z = s[log[p]]
        if Good(z) and z.n <= 0 and next(z.e) == nil then s[log[p]] = nil end
    end
    indexes, building = {}, nil
    -- (the store is empty again: no table of it stays in the saved data)
    if next(s) == nil and job.db and job.db.waysForeign == s then
        job.db.waysForeign = nil
        if counted then countedFor, total = nil, 0 end
    end
end

---------------------------------------------------------------------------
-- The senders' accounts, in memory only: { t, n: the steps booked and when their messages came; day, used: the
-- day's steps; reserved: the steps of the message being taken in }
---------------------------------------------------------------------------
local accounts, nAccounts = {}, 0
-- the steps booked in the 60 s before `at`; what is older goes (messages are taken in in the order they came)
local function Used(a, at)
    local t, n = a.t, a.n
    local o, sum = 0, 0
    for i = 1, #t do
        local ti, ni = t[i], n[i]
        t[i], n[i] = nil, nil
        if at - ti < LIMITS.minute then
            o = o + 1
            t[o], n[o] = ti, ni
            sum = sum + ni
        end
    end
    return sum
end
-- the same without taking anything off (a message waiting may still be measured from its own, earlier time)
local function Peek(a, at)
    local t, n = a.t, a.n
    local sum = 0
    for i = 1, #t do
        if at - t[i] < LIMITS.minute then sum = sum + n[i] end
    end
    return sum
end
-- the message's steps reserved on its sender's account: nil - or why not
local function Reserve(job, today)
    local a = accounts[job.id]
    if not a and nAccounts >= LIMITS.accounts then return "accounts" end
    local minute = a and (Used(a, job.at) + a.reserved) or 0
    local day = a and ((a.day == today and a.used or 0) + a.reserved) or 0
    if minute + job.count > LIMITS.minuteSteps or day + job.count > LIMITS.daySteps then return "quota" end
    if not a then
        a = { t = {}, n = {}, day = today, used = 0, reserved = 0 }
        accounts[job.id] = a
        nAccounts = nAccounts + 1
    end
    a.reserved = a.reserved + job.count
    job.acct = a
end
local function Book(job, today)
    local a = job.acct
    a.reserved = a.reserved - job.count
    a.t[#a.t + 1], a.n[#a.n + 1] = job.at, job.count
    if a.day ~= today then a.day, a.used = today, 0 end
    a.used = a.used + job.count
end

---------------------------------------------------------------------------
-- The entry (from WaysSend.lua's look at a message that came): a W of another character, from the public Sync
-- channel as it was when the message came. Nothing is decoded here.
---------------------------------------------------------------------------
local buffer, bufN = {}, 0
local current -- the message being checked or taken in
-- The age of a message in the buffer ((0.2.8-geteilt5, Codex' R4-H1; one model for R2-H1, R3-H1 and R4-H1)):
-- its age is the time since it came - GetTime() of the frame it came in, the time it is offered with - less the
-- credited time since then; at its look an age over LIMITS.age (30 s) is too old. Credited is only the work of an
-- order of pieces to push out being made (the first push-out after a login, after /gcr paths clear yes) or put right:
-- the span from one bite of the message being taken in, while it waits for that order, to its next bite, when that
-- next bite comes within HOLD_GAP (1 s). Such a span is a fixed piece of the clock, decided by the bite that ends it;
-- a longer one is a break of the frames (a loading screen, the game paused, a long hitch) and is not credited, nor is
-- any other wait. A message gets of each credited span the part after it came - nothing for a span still open, and
-- the same whenever it is offered or looked at. (geteilt2 credited nothing, geteilt3 also a break of the frames,
-- geteilt4 kept for a message offered within an open span that span's part, though it was not credited in the
-- end.) The credited spans next to each other are one run: runs[i] = { from, to, the credited time
-- before from }. A run is forgotten when, since its end, more than LIMITS.age of time not credited went by: a message
-- that came before its end is too old by that alone.
local HOLD_GAP = 1
local runs, credited, holdAt = {}, 0, nil -- credited: all credited time; holdAt: the last bite while the work waits
-- all credited time before t
local function CreditedAt(t)
    for i = #runs, 1, -1 do
        local r = runs[i]
        if t >= r[1] then return r[3] + math.min(t, r[2]) - r[1] end
    end
    local r = runs[1]
    return r and r[3] or credited
end
-- the age of a message that came at `at`, now (all spans are closed when a message is looked at: no work waits then)
local function Age(at, now)
    return now - at - (credited - CreditedAt(at))
end
-- a bite of the message being taken in; `on`: it waits for the order after it
local function Hold(on)
    local now = GetTime()
    if holdAt and now > holdAt and now - holdAt <= HOLD_GAP then
        local r = runs[#runs]
        if r and r[2] == holdAt then
            r[2] = now
        else
            runs[#runs + 1] = { holdAt, now, credited }
        end
        credited = credited + now - holdAt
    end
    holdAt = on and now or nil
    local r = runs[1]
    while r and now - r[2] - (credited - r[3] - (r[2] - r[1])) > LIMITS.age do
        table.remove(runs, 1)
        r = runs[1]
    end
end
local win = { start = -math.huge, count = 0 }
-- The stamp: a number that changes with every change of W.State()'s generation the receiver comes to see, with
-- /gcr ways clear and with a login. A message is given the stamp of when it came - the state read anew for the
-- first message of a frame's time, and when the generation moved since (a switch set by its command or the
-- options, a clear); at the look at it (R.Offer, the state read anew) another stamp means a change since it came -
-- or one made in the saved data alone in the very frame it came in, before or after it: it never writes.
local epoch, lastGen, stampAt = 0, nil, nil
local function Observe(st)
    if st.generation ~= lastGen then lastGen, epoch = st.generation, epoch + 1 end
    return st
end
function R.Stamp(now)
    if now ~= stampAt or W.Generation() ~= lastGen then
        stampAt = now
        Observe(W.State())
    end
    return epoch
end
-- (F3 §5.3) a W is not wanted: Use and the collector off
function R.Unwanted()
    local db = ns.db
    return not db or (db.waysUseOff and db.waysCollector ~= true) or false
end
-- (F4.3 §2; a7, R1-M1) the ways' own window, counted when a W comes (`now`): 10 in a second window that begins
-- with a W. Only a counter - false: the window is full, the W is dropped as busy (WaysSend.lua counts it)
function R.Arrive(now)
    if now - win.start >= 1 then win.start, win.count = now, 0 end
    if win.count >= LIMITS.window then return false end
    win.count = win.count + 1
    return true
end
-- a W that had its place in the window when it came. `at`: when it came (now, without it); `stamp`: the receiver's
-- stamp of then (R.Stamp)
function R.Offer(text, id, entry, at, stamp)
    local db = ns.db
    if not db then return end
    -- (F3 §5.3) not wanted: Use and the collector off - dropped at once, only counted
    if R.Unwanted() then return Drop("unwanted", entry) end
    local now = at or GetTime()
    local st = Observe(W.State())
    -- (F4 §F) a change since the message came: it had its place in the window, and never writes
    if stamp ~= nil and stamp ~= epoch then return Drop("aborted", entry) end
    if not st.receive then return Drop("unwanted", entry) end
    if type(id) ~= "number" then return Drop("invalid", entry, "id") end
    -- the sender's account: full, or no place for a new sender - dropped without a look at the message
    local a = accounts[id]
    if a then
        if Peek(a, now) + a.reserved >= LIMITS.minuteSteps
            or (a.day == ns.PathsToday() and a.used or 0) + a.reserved >= LIMITS.daySteps then
            return Drop("quota", entry)
        end
    elseif nAccounts >= LIMITS.accounts then
        return Drop("accounts", entry)
    end
    if bufN >= LIMITS.buffer then return Drop("buffer", entry) end
    bufN = bufN + 1
    buffer[bufN] = { text = text, id = id, at = now, gen = st.generation, entry = entry }
    if entry then entry.result = RESULT.waiting end
end

---------------------------------------------------------------------------
-- The work, in bites (from WaysSend.lua's work frame)
---------------------------------------------------------------------------
-- (At a limit every new piece pushes one out. With a zone's pieces in one table the game put that table in order
-- now and then, all of it at once, and such a bite had to be foreseen as dear: with the parts - see the store - a
-- bite at a limit is a bite as any other.)
local function AbortJob()
    local job = current
    current = nil
    Hold(false)
    if job.phase == "take" then
        if job.s then Rollback(job) end
        job.acct.reserved = job.acct.reserved - job.count
    end
    Drop("aborted", job.entry)
end
local function JobStep(job, budget, st, today)
    -- (F3 §9: the state that holds now, before every bite)
    if job.gen ~= st.generation or not st.receive then
        AbortJob()
        return 1
    end
    local d = job.d
    if job.phase == "decode" then
        local used = W.DecodeStep(d, budget)
        if d.failed then
            current = nil
            Drop("invalid", job.entry, "decode")
        elseif d.done then
            job.count = d.count
            local why = Reserve(job, today)
            if why then
                current = nil
                Drop(why, job.entry)
            else
                job.phase, job.i, job.log = "take", 1, {}
                job.new, job.changed, job.full, job.evicted, job.evictedOwn = 0, 0, 0, 0, 0
            end
        end
        return used + 1
    end
    local s = job.s
    if not s then
        s = Store(true)
        job.s, job.db = s, ns.db
    elseif ns.db ~= job.db or ns.db.waysForeign ~= s then
        -- (another profile, or the store is another table: nothing more is written)
        AbortJob()
        return 1
    end
    Total()
    local keys, vals, n, zoneID, id, collector = d.keys, d.vals, d.n, d.zone, job.id, st.collector
    local i, used, waited = job.i, 0, false
    units, stirred, deferred = 0, false, false
    while i <= n and used + units < budget do
        local v = vals[i]
        cap = budget - used
        local what = Merge(s, zoneID, keys[i], id, floor(v / 2), v % 2, today, collector, job)
        if what == "wait" then
            -- (an order put right: the bite's work is done; an order being made: a bite of it)
            if not deferred then used = used + BuildStep(building, budget) end
            waited = true
            break
        end
        if what == "new" then
            job.new = job.new + 1
        elseif what == "changed" then
            job.changed = job.changed + 1
        elseif what == "full" then
            job.full = job.full + 1
        end
        i, used = i + 1, used + 1
    end
    job.i = i
    -- ((0.2.8-geteilt3..5) the span since the last bite is credited to the messages waiting when it waited for the
    -- order and this bite came within HOLD_GAP - see Age)
    Hold(waited)
    if i > n then
        current = nil
        Book(job, today)
        stats.taken, stats.steps = stats.taken + 1, stats.steps + job.count
        stats.new, stats.changed = stats.new + job.new, stats.changed + job.changed
        stats.full, stats.evicted = stats.full + job.full, stats.evicted + job.evicted
        stats.evictedOwn = stats.evictedOwn + job.evictedOwn
        if job.entry then job.entry.result = RESULT.taken end
        Tidy()
        -- ((S4a-4, N1) booked: the net hears of the message's pieces that count for it - once, all of them;
        -- (R2-M1) the keys of those that are fit for the first time stand in the zone's list before it hears)
        local fitKeys = job.fitKeys
        if fitKeys then
            for k = 1, #fitKeys do FitBooked(zoneID, fitKeys[k]) end
        end
        if job.fit then Tell(zoneID, "new", job.fit) end
    end
    return used + units + 1
end

-- The look through the whole store: what was not reported for 90 days goes; a list of codes longer than the
-- switches allow now is cut to the smallest; what is no piece goes (also a piece that lies in another part than
-- its key says), what is no part goes; the zones' counts are set right. Zone by zone, part by part: run.b the
-- part being read (run.t its table, run.more its codes' table, run.key the last key read); then the zone's i.
local pass = { db = nil, gen = nil, day = nil, run = nil }
-- (0.2.6, S4a-4, Nachtrag 1 N2) The release of the shared pieces for the route's net - its own, not R.Usable:
-- given when a look through the whole store ends with Sync and Use on, for the saved data it looked through and
-- the usage count of then (WaysSharing.lua: it moves with every change of "Sync on and Use on" and of the saved
-- data). It holds while both stay - also through a channel lost, Share off or on, the collector on or off and the
-- public sharing off, which start a new look but take nothing from the net; what such a look finds expired is told
-- piece by piece ("gone"). Use off, Sync off or other saved data end it at once; on again it is given only by the
-- next look's end. In memory only.
local free = { db = nil, usage = nil }
local function Release(st, db)
    if not st.useForeign then return end
    local was = free.db == db and free.usage == st.usage
    free.db, free.usage = db, st.usage
    if not was then Tell(nil, "free") end
end
local function IsPart(b)
    return type(b) == "number" and b >= 0 and b <= 255 and b == floor(b)
end
local function NextZone(run)
    run.zi, run.b, run.t, run.more, run.key, run.codes, run.cb, run.seen, run.gone = run.zi + 1, nil, nil, nil, nil, nil, nil, 0, 0
end
local function PassStep(budget, st, today, db)
    local s = Store()
    local run = pass.run
    if run and (run.gen ~= st.generation or run.db ~= db or run.s ~= s) then run = nil end
    if not run then
        if not s then
            pass.db, pass.gen, pass.day, pass.run = db, st.generation, today, nil
            FitSet(st, db) -- ((R2-M1) nothing stored: no piece fit for the net)
            Release(st, db) -- ((S4a-4) nothing stored: nothing can be too old)
            return 1
        end
        run = { gen = st.generation, db = db, s = s, day = today, zones = {}, zi = 1, key = nil, seen = 0, gone = 0 }
        -- ((R2-M1) with Sync and Use on the look makes the lists of the pieces fit for the net)
        if st.useForeign then run.fit, run.fitN = {}, {} end
        for id in pairs(s) do run.zones[#run.zones + 1] = id end
        table.sort(run.zones, function(a, b)
            local ta, tb = type(a), type(b)
            if ta ~= tb then return ta < tb end
            if ta == "number" or ta == "string" then return a < b end
            return tostring(a) < tostring(b)
        end)
        pass.run = run
        return 1 + #run.zones
    end
    if not s then
        -- (a look under way has its store: run.s)
        pass.run = nil
        return 1
    end
    local limit = st.collector and LIMITS.idsCollector or LIMITS.ids
    local used = 0
    while used < budget do
        local zoneID = run.zones[run.zi]
        if zoneID == nil then
            pass.db, pass.gen, pass.day, pass.run = db, run.gen, run.day, nil
            -- (the count of all, by the zones' counts as they are now)
            total = 0
            for _, z in pairs(s) do
                if Good(z) then total = total + z.n end
            end
            countedFor = s
            Tidy()
            FitSet(st, db, run.fit, run.fitN) -- ((R2-M1) the lists of this look are the lists in use)
            Release(st, db) -- (S4a-4)
            return used + 1
        end
        used = used + 1
        local z = s[zoneID]
        if type(zoneID) ~= "number" or not Good(z) then
            s[zoneID] = nil
            indexes[zoneID] = nil
            NextZone(run)
        elseif run.codes then
            -- (the zone's pieces are read) what lies in i and is no part with codes goes: not a table, not a part's
            -- number, empty, or of a part without pieces
            local all = z.i
            local b, t = next(all, run.cb)
            if b == nil then
                local n = run.seen - run.gone
                z.n = n
                if n == 0 then
                    s[zoneID] = nil
                    indexes[zoneID] = nil
                elseif run.gone > 0 then
                    -- ((0.2.8-geteilt1) pieces went: the order's count of pieces with one code is made anew with it)
                    Forget(zoneID)
                end
                NextZone(run)
            else
                run.cb = b
                if not IsPart(b) or type(t) ~= "table" or next(t) == nil or type(z.e[b]) ~= "table" then all[b] = nil end
            end
        elseif not run.t then
            -- the next part of the zone (what is no part goes)
            local b, t = next(z.e, run.b)
            if b == nil then
                run.codes, run.cb = true, nil
            else
                run.b = b
                if not IsPart(b) or type(t) ~= "table" then
                    z.e[b] = nil
                else
                    local more = z.i[b]
                    run.t, run.key, run.more = t, nil, type(more) == "table" and more or nil
                end
            end
        else
            local t, more, b = run.t, run.more, run.b
            local key, meta = next(t, run.key)
            if key == nil then
                -- (the part's end: a part left empty is no table)
                if next(t) == nil then z.e[b] = nil end
                if more and next(more) == nil then z.i[b] = nil end
                run.t, run.more = nil, nil
            else
                run.key = key
                run.seen = run.seen + 1
                local fine = type(key) == "number" and type(meta) == "number" and meta >= 0 and meta == floor(meta)
                    and meta < 70368744177664 and key >= 0 and key < 9437184 and key == floor(key) and key % 9 ~= 4
                    and Part(z, key) == b
                local id1, n, normal, stage, day
                if fine then
                    id1, n, normal, stage, day = Unpack(meta)
                    local v
                    if more then v = more[key] end
                    if n < 1 or n > 8 then
                        fine = false
                    elseif n == 1 then
                        if v ~= nil then more[key] = nil end
                    elseif n == 2 then
                        fine = type(v) == "number" and v > id1 and v < KEYS and v == floor(v)
                    else
                        fine = type(v) == "string" and #v == (n - 1) * 4 and not v:find("[^%w%-_]")
                    end
                end
                if not fine then
                    t[key] = nil
                    if more then more[key] = nil end
                    run.gone = run.gone + 1
                    Tell(zoneID, "gone") -- ((S4a-4) whatever it was)
                elseif today - day > LIMITS.expire then
                    t[key] = nil
                    if more then more[key] = nil end
                    run.gone = run.gone + 1
                    stats.expired = stats.expired + 1
                    if n >= 2 then Tell(zoneID, "old") end -- ((S4a-4) a piece fit for the net has expired)
                elseif n > limit and more then
                    -- (F4 §F, the collector off: the lists are cut to the smallest codes; normal and the cost stay)
                    ReadIds(z, b, key, id1, n)
                    t[key] = Pack(id1, limit, normal, stage, day)
                    more[key] = IdsValue(limit)
                end
                -- ((R2-M1) a piece that stays, with two codes or more: its key into the zone's list)
                if fine and n >= 2 and run.fit and t[key] ~= nil then FitAdd(run.fit, run.fitN, zoneID, key) end
            end
        end
    end
    return used
end

local seenGen
function R.Work(budget)
    local db = ns.db
    if not db then return 0 end
    local st = Observe(W.State())
    local gen = st.generation
    if gen ~= seenGen then
        -- a change (F4 §F): what came before it never writes
        seenGen = gen
        if current then AbortJob() end
        local kept = 0
        for i = 1, bufN do
            local m = buffer[i]
            buffer[i] = nil
            if m.gen == gen then
                kept = kept + 1
                buffer[kept] = m
            else
                Drop("aborted", m.entry)
            end
        end
        bufN = kept
        return 1
    end
    if not st.expire then return 0 end
    local today = ns.PathsToday()
    if current then return JobStep(current, budget, st, today) end
    if pass.gen ~= gen or pass.day ~= today or pass.db ~= db then return PassStep(budget, st, today, db) end
    if bufN == 0 then return 0 end
    local m = table.remove(buffer, 1)
    bufN = bufN - 1
    if m.gen ~= gen or not st.receive then
        Drop("aborted", m.entry)
    -- (its age: the time since it came less the credited time since then - see Age)
    elseif Age(m.at, GetTime()) > LIMITS.age then
        Drop("old", m.entry)
    else
        local d, why = W.DecodeBegin(m.text)
        if d then
            m.d, m.phase = d, "decode"
            current = m
        else
            Drop("invalid", m.entry, why or "decode")
        end
    end
    return 1
end

-- Foreign pieces may be used (S4a-4 asks): Sync and Use on, and the store looked through since the last change of
-- the switches, the login and the day's beginning
function R.Usable()
    local st = W.State()
    return st.useForeign == true and pass.run == nil and pass.db == ns.db and pass.gen == st.generation
        and pass.day == ns.PathsToday()
end

---------------------------------------------------------------------------
-- (0.2.6, S4a-4, Nachtrag 1 N1/N2) The reading side for the route's net. Ways.lua reads the store through these
-- and through nothing else; the store's layout and the numbers stay this file's.
---------------------------------------------------------------------------
-- Is the net released for the shared pieces? (see `free` above; the state is read anew)
function R.Free()
    local st = W.State()
    return st.useForeign == true and free.db ~= nil and free.db == ns.db and free.usage == st.usage
end
-- (0.2.6-luft1) Are the shared pieces still being looked through for the net - Sync and "Use shared ways" on, the
-- release not given yet (a login, a change of the switches)? What S1 says of a way is not final until then.
function R.Checking()
    local st = W.State()
    return st.useForeign == true and not (free.db ~= nil and free.db == ns.db and free.usage == st.usage)
end
-- The pieces the message being taken in has written so far, as they were before it: { [zone * 2^24 + key] = the
-- number of before, false: there was none } - nil when no message has written into the store read now. Made from
-- the message's own list of what to take back, as far as it has grown (the first entry of a piece is the booked one).
local booked = { job = nil, p = 0, t = nil }
local function Before(s)
    local job = current
    if not (job and job.s == s and job.log and job.log[1] ~= nil) then
        booked.job, booked.t = nil, nil
        return
    end
    if booked.job ~= job then booked.job, booked.p, booked.t = job, 0, {} end
    local log, t = job.log, booked.t
    for p = booked.p + 1, #log, 4 do
        local k = log[p] * KEYS + log[p + 1]
        if t[k] == nil then t[k] = log[p + 2] end
    end
    booked.p = #log
    return t
end
-- The usage count the release goes by, as W.State() left it last (nothing read anew): a net with shared pieces holds
-- only while it stays what it was at the net's build.
function R.Usage()
    return W.Usage()
end
-- May a build take the zone's shared pieces now? Released, and the zone has pieces.
function R.Net(zoneID)
    if not R.Free() then return false end
    local s = Store()
    local z = s and Zone(s, zoneID)
    return z ~= nil and z.n > 0
end
-- The zone's pieces fit for the net, as they are booked: behind place `c` of the two lists the key and cost (100,
-- 150, 200 or 300) * 2 + normal (1 or 0). Two sender codes or more, and not older than 90 days (a piece too old is
-- never given, also before the look through the store has taken it out).
-- (0.2.6-s4a4-3, R2-M1) Read from the zone's list of keys (`fit`, above), `most` of them a bite, from the reader's
-- place on (`cur`, a table of its own, empty at a read's start) - every key of the list once, however the pieces lie
-- in the store's parts, nothing cut off. A key that was booked while the read went on stands at the list's end and
-- is read too. When the list is another one than at the bite before (a look through the store ended meanwhile) the
-- read begins anew: the lists' end is 0 again. Returns the lists' new end, the keys looked at, and whether the read
-- is done.
local COSTS = { 100, 150, 200, 300 }
function R.Copy(zoneID, keys, vals, c, cur, most)
    local list = fit.db ~= nil and fit.db == ns.db and fit.zones[zoneID] or nil
    if cur.list ~= list then
        cur.list, cur.i = list, 0
        c = 0
    end
    if not list then return c, 1, true end
    local n = fit.n[zoneID]
    local i = cur.i or 0
    local s = Store()
    local z = s and Zone(s, zoneID)
    if not z then
        cur.i = n
        return c, 1, true
    end
    local last = i + (most >= 1 and most or 1)
    if last > n then last = n end
    local before = Before(s)
    local zk = zoneID * KEYS
    local today, expire = ns.PathsToday(), LIMITS.expire
    for j = i + 1, last do
        local key = list[j]
        local meta = Find(z, key)
        if before then
            local was = before[zk + key]
            if was ~= nil then meta = was end
        end
        if type(meta) == "number" then
            local _, codes, normal, stage, day = Unpack(meta)
            if codes >= 2 and today - day <= expire then
                c = c + 1
                keys[c], vals[c] = key, COSTS[stage + 1] * 2 + normal
            end
        end
    end
    cur.i = last
    return c, last - i + 1, last >= n
end
-- (the tests) Is the piece with this key fit for the net, as it is booked - would R.Copy give it? (two sender codes
-- or more, not older than 90 days)
function R.Fit(zoneID, key)
    local s = Store()
    local z = s and Zone(s, zoneID)
    if not z then return false end
    local meta = Find(z, key)
    local before = Before(s)
    if before then
        local was = before[zoneID * KEYS + key]
        if was ~= nil then meta = was end
    end
    if type(meta) ~= "number" then return false end
    local _, n, _, _, day = Unpack(meta)
    return n >= 2 and ns.PathsToday() - day <= LIMITS.expire
end

-- /gcr ways clear: the foreign store goes; what waits and what is being taken in is dropped. Returns the pieces
-- that went.
function R.Clear()
    -- (a message half taken in is taken back first: the pieces counted are those that were there)
    if current then AbortJob() end
    local n = 0
    local s = Store()
    if s then
        for _, z in pairs(s) do
            if Good(z) then n = n + z.n end
        end
    end
    for i = bufN, 1, -1 do
        Drop("aborted", buffer[i].entry)
        buffer[i] = nil
    end
    bufN = 0
    if ns.db then ns.db.waysForeign = nil end
    countedFor, total = nil, 0
    indexes, building = {}, nil
    pass.run = nil
    fit.zones, fit.n = {}, {} -- ((R2-M1) nothing stored: no piece fit for the net)
    -- (a message that came before and is not looked at yet never writes)
    epoch = epoch + 1
    Tell(nil, "gone") -- ((S4a-4) every zone's pieces)
    return n
end

-- a session begins (login, /reload): nothing waits, no accounts, no counters
function R.Reset()
    if current then AbortJob() end
    for i = bufN, 1, -1 do buffer[i] = nil end
    bufN, current = 0, nil
    runs, credited, holdAt = {}, 0, nil
    accounts, nAccounts = {}, 0
    R.accounts = accounts
    win.start, win.count = -math.huge, 0
    for k in pairs(stats) do stats[k] = 0 end
    for k in pairs(dropped) do dropped[k] = 0 end
    for k in pairs(invalidWhy) do invalidWhy[k] = 0 end
    countedFor, total = nil, 0
    indexes, building = {}, nil
    pass.db, pass.gen, pass.day, pass.run = nil, nil, nil, nil
    free.db, free.usage = nil, nil -- ((S4a-4) the release is given by the first look through the store)
    fit.db, fit.zones, fit.n = nil, {}, {} -- ((R2-M1) and the lists of the pieces fit for the net are made by it)
    seenGen = nil
    epoch, lastGen, stampAt = epoch + 1, nil, nil
end

-- the pieces stored, those the net could use (two codes or more), the zones; (0.2.8-geteilt1) those with one code,
-- and those you have yourself (see IsOwn)
function R.Count()
    local pieces, capable, zones, yours = 0, 0, 0, 0
    local s = Store()
    if s then
        for zoneID, z in pairs(s) do
            if Good(z) then
                zones = zones + 1
                local own = OwnPieces(zoneID)
                for _, part in pairs(z.e) do
                    if type(part) == "table" then
                        for key, meta in pairs(part) do
                            if type(meta) == "number" then
                                pieces = pieces + 1
                                local _, n = Unpack(meta)
                                if n >= 2 then capable = capable + 1 end
                                if own and type(key) == "number" and IsOwn(own, key) then yours = yours + 1 end
                            end
                        end
                    end
                end
            end
        end
    end
    return pieces, capable, zones, pieces - capable, yours
end

-- /gcr ways: the foreign pieces, the accounts, what was taken in and what was dropped, by its reason
function R.Status()
    local L = ns.L
    local pieces, capable, _, ones, yours = R.Count()
    ns.Print((L["Shared ways: %d, of them usable for the net (reported by 2 or more characters): %d. Sender accounts in this session: %d of %d."]):format(
        pieces, capable, nAccounts, LIMITS.accounts))
    ns.Print((L["Ways taken in: %d messages (%d steps), %d waiting. Pieces not stored at the limits: %d, pushed out: %d, expired: %d."]):format(
        stats.taken, stats.steps, bufN + (current and 1 or 0), stats.full, stats.evicted, stats.expired))
    -- (0.2.8-geteilt1) the pieces of one code, those you have yourself, and what the limits cost - those of yours first
    ns.Print((L["Shared ways reported by one character only: %d. You have %d of the shared ways yourself (they are pushed out first). At the limits: %d pushed out (%d of them yours), %d not stored."]):format(
        ones, yours, stats.evicted, stats.evictedOwn, stats.full))
    ns.Print((L["Ways dropped: %d busy, %d other channel, %d unknown origin, %d own name not known, %d not wanted, %d over a sender's limit, %d sender accounts full, %d invalid, %d buffer full, %d too old, %d aborted."]):format(
        dropped.busy, dropped.other, dropped.unknown, dropped.identity, dropped.unwanted, dropped.quota, dropped.accounts,
        dropped.invalid, dropped.buffer, dropped.old, dropped.aborted))
    -- (0.2.6 syncdiag) "invalid" by its cause: only when there was one
    if dropped.invalid > 0 then
        ns.Print((L["Ways invalid: %d no sender code (id), %d protected text (secret), %d no map grid (grid), %d not decodable (decode)."]):format(
            invalidWhy.id, invalidWhy.secret, invalidWhy.grid, invalidWhy.decode))
    end
    -- (0.2.5 a8, R2-M1) what a burst dropped: only when there was one
    if dropped.burst > 0 then
        ns.Print((L["Ways not looked at, more than %d in one frame: %d."]):format(LIMITS.burst, dropped.burst))
    end
    -- (0.2.6, S4a-4) the route's net of the farm run going on: the shared pieces in it, those left out at its limits
    -- (8,000 squares, 20,000 edges), and those your own pieces stand for (pieces, not edges)
    local inNet, left, own = 0, 0, 0
    if ns.WaysShared then inNet, left, own = ns.WaysShared() end
    ns.Print((L["Shared pieces in the network: %d (left out: %d, covered by your own: %d)."]):format(inNet, left, own))
end

-- (the tests) the keys in the list of the zone's pieces fit for the net (nil: there is no list)
function R.FitKeys(zoneID)
    if fit.db == nil or fit.db ~= ns.db then return nil end
    return fit.n[zoneID] or 0
end
-- (the tests) a piece as it is stored: { ids, normal, cost, day } - nil when there is none
function R.Read(zoneID, key)
    local s = Store()
    local z = s and Zone(s, zoneID)
    if not z then return end
    local meta, b = Find(z, key)
    if not meta then return end
    local id1, n, normal, stage, day = Unpack(meta)
    n = ReadIds(z, b, key, id1, n)
    local list = {}
    for j = 1, n do list[j] = ids[j] end
    return { ids = list, normal = normal == 1, cost = COSTS[stage + 1], day = day }
end
-- ((0.2.8-geteilt2, Codex' B1) Paths.lua: your piece `key` of the zone is new or changed (WaysSharing.lua's
-- ns.WaysTouched) - it and the piece the other way may be yours now: the zone's order looks at them before it
-- pushes out its next piece. No order: it reads your pieces when it is made.
function R.Touched(zoneID, key)
    local ix = indexes[zoneID]
    if not ix or type(key) ~= "number" then return end
    local nl = ix.nl
    if nl >= LATE then
        Forget(zoneID)
        return
    end
    ix.late[nl + 1], ix.late[nl + 2] = key, Back(key)
    ix.nl = nl + 2
end
-- (the tests, the measuring) a report put into the store directly, as a message's step is
function R.Put(zoneID, key, id, cost, normal, day, collector)
    local s = Store(true)
    Total()
    local stage = cost < 125 and 0 or cost < 175 and 1 or cost < 250 and 2 or 3
    units, cap, stirred, deferred = 0, math.huge, false, false
    local what
    repeat
        what = Merge(s, zoneID, key, id, stage, normal and 1 or 0, day, collector, nil)
        if what == "wait" then BuildStep(building, math.huge) end
    until what ~= "wait"
    return what
end
-- (0.2.6-teilen1, "Schlaues Teilen" F2.3 P3) What the sender asks before it puts a piece of its own back: how many
-- OTHER characters (`own`: the own sender code, never counted) have reported this very piece - zone, square and
-- direction - as it is stored and still valid (reported within 90 days), and what they reported: walked normally
-- (true) or only fallen, and the cost's step (0-3). 0: no such piece, or none valid.
-- Only for a store that is booked: the sender asks R.Usable() and R.Job() first - while a message is being taken in
-- (its pieces written, not booked yet) or the store is not looked through, it does not ask at all.
function R.Confirmed(zoneID, key, own)
    local s = Store()
    local z = s and Zone(s, zoneID)
    if not z then return 0 end
    local meta, b = Find(z, key)
    if type(meta) ~= "number" then return 0 end
    local id1, n, normal, stage, day = Unpack(meta)
    if ns.PathsToday() - day > LIMITS.expire then return 0 end
    n = ReadIds(z, b, key, id1, n)
    local others = 0
    for j = 1, n do
        if ids[j] ~= own then others = others + 1 end
    end
    return others, normal == 1, stage
end
R.Job = function() return current end
R.Waiting = function() return bufN end
R.Holding = function() return holdAt ~= nil end -- ((0.2.8-geteilt4) the tests: the work waits for an order)
R.Account = function(id) return accounts[id] end
R.Accounts = function() return nAccounts end
R.Pass = function() return pass end
R.Total = Total
R.Orders = function() return indexes end
R.accounts = accounts

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function() R.Reset() end)
-- (a logout or /reload while a message is half taken in: nothing of it stays in the saved data)
function R.Logout()
    if current then AbortJob() end
end
-- (a frame of its own for the logout: the tests find the starter data's loader as the one frame that listens to
-- both the login and the logout)
local leaving = CreateFrame("Frame")
leaving:RegisterEvent("PLAYER_LOGOUT")
leaving:SetScript("OnEvent", function() R.Logout() end)
