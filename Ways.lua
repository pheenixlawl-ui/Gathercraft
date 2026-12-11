local ADDON_NAME, ns = ...
local Wrap = ns.PerfWrap or function(_, fn) return fn end -- (/gcr perf on, Perf.lua: measured only while it is on)

---------------------------------------------------------------------------
-- Ways (0.2.4, S1): the route line's head and the arrow follow the ways you
-- have ridden yourself, instead of pointing straight over a cliff.
--
--   The net is built from the path pieces of the zone you are in (Paths.lua).
--   Nothing shipped, nothing read from the game's files. It lives in memory
--   only - nothing of it is saved, nothing is sent.
--   (0.2.6, S4a-4) With "Use shared ways" on, the pieces other characters
--   reported for the zone (WaysReceive.lua's store) are added - those with two
--   sender codes or more, and only where your own pieces give no edge (see
--   "Shared ways in the net" below). With it off the net is built from your
--   own pieces and from nothing else, as before.
--   Only the line's head, the arrow's angle and one line in the run window
--   change. The planner, the choice of the next node, the distance, "Here!"
--   and the arrival are what they were.
--
-- First the net, then a way through it, then the navigation of a run.
--   Squares of 25 yards, numbered by their key, so the same pieces always
--   give the same net whatever order the game hands them out in.
--   An edge for every piece you rode, at its length times its cost (1.0 at
--   least). The other direction, where you never rode it:
--     - a piece without a fall, or one you also rode without one: the way
--       back at the same cost. It counts as ridden.
--     - a piece ridden once, with a fall (most of these marks were jumps):
--       a GUESSED way back at 1.5 times the cost.
--     - a piece ridden twice or more, every time with a fall: none. Down only.
--   Guessed connectors between two ridden squares side by side with no piece
--   between them: admitted one by one in a fixed order, and only while their
--   two squares are still in two different parts of the net. So connectors
--   never close a circle, and a detour you rode is never cut short by them.
--   Flat lists of numbers, two sets (one in use, one to build into), written
--   over and never made anew. At most 8,000 squares and 20,000 edges; above
--   that there is no net.
--   Everything is done in small pieces of work (BuildStep): the caller says
--   how many operations fit. No table.sort (it cannot be stopped half way).
--   Lua 5.1: no bit library, no goto, nothing of LuaJIT.
---------------------------------------------------------------------------
local M = {}
local floor, sqrt, huge = math.floor, math.sqrt, math.huge
local TILE = 25              -- yards: the side of a square, as in Paths.lua
local GRID = 1024            -- squares per row in a key, as in Paths.lua
local SQRT2 = sqrt(2)        -- the diagonal, as in Paths.lua
local MIN_COST = 1.0         -- a piece's cost counts as this at least (the search's estimate stays below the truth)
local DIAG = TILE * SQRT2
local UNSURE_FACTOR = 1.5    -- the guessed way back up a fall seen once
local CONNECTOR_FACTOR = 1.5 -- a guessed connector
local MAX_FIELDS = 8000      -- squares in a net at the most ...
local MAX_EDGES = 20000      -- ... and edges (ridden, ways back and connectors together)
M.TILE, M.GRID, M.MAX_FIELDS, M.MAX_EDGES = TILE, GRID, MAX_FIELDS, MAX_EDGES
-- (the tests of 0.2.6 S4a-4: a net at its limits without 8,000 squares; nil sets them back. The game never calls it.)
function M.SetLimits(fields, edges)
    MAX_FIELDS, MAX_EDGES = fields or 8000, edges or 20000
    M.MAX_FIELDS, M.MAX_EDGES = MAX_FIELDS, MAX_EDGES
end
-- An edge's kind (flag % 8): ridden, the way back, a guessed connector, the
-- guessed way back up a fall seen once. + 8: a sure fall, + 16: an unsure one.
-- (0.2.6, S4a-4) + 32: the edge comes from a shared piece, not from one of your own.
local OBS, REV, CON, GREV, FALL, UNSURE, FOREIGN = 1, 2, 3, 4, 8, 16, 32
M.OBS, M.REV, M.CON, M.GREV, M.FALL, M.UNSURE, M.FOREIGN = OBS, REV, CON, GREV, FALL, UNSURE, FOREIGN
-- (S4a-4) a shared piece among the build's pieces: its number is above this (a saved piece of your own never is)
local F_MARK = 281474976710656 -- 2^48
local F_MOST = 65535           -- shared candidates looked at in a zone at the most
local F_TRIES = 4              -- the choice made again for the connectors' edges at the most
local POW = {}
for d = 0, 8 do POW[d] = 2 ^ d end

local function NewSet()
    return {
        n = 0, m = 0, cap = 0,
        key = {}, x = {}, y = {}, first = {}, hasIn = {}, part = {}, -- per square
        to = {}, cost = {}, flag = {},                               -- per edge
    }
end

-- One context: the two sets, the work lists of a build, the state of a search.
function M.New()
    return {
        sets = { NewSet(), NewSet() },
        active = 0, -- 0: no net; 1 or 2: the set in use
        S = { -- the build's work lists
            pk = {}, pv = {}, tk = {}, tv = {}, cnt = {}, fc = {}, ft = {},
            pf = {}, pt = {}, pr = {}, mask = {}, deg = {}, uf = {}, psz = {},
            cA = {}, cB = {}, cD = {},
            gk = {}, gv = {}, gt = {}, gu = {}, gs = {}, gs2 = {}, gnew = {}, -- (S4a-4) the shared candidates
            gb = {}, gin = {}, gacc = {}, -- ((R1) their second square, the squares that are in, the candidates taken)
            cap = {}, -- how long the lists that are written out of order have been made
        },
        job = {},
        Q = { -- the search's lists
            g = {}, f = {}, par = {}, pedge = {}, seen = {}, heap = {}, hpos = {}, gen = 0,
            rx = {}, ry = {}, rk = {}, keep = {}, stack = {},
            cap = 0, rawCap = 0, -- how long the lists per square and per point have been made
        },
        q = {},
    }
end

-- The number of the square with this key (they are sorted by it), or nil
local function Find(keys, n, k)
    local lo, hi = 1, n
    while lo <= hi do
        local mid = floor((lo + hi) / 2)
        local v = keys[mid]
        if v == k then return mid end
        if v < k then lo = mid + 1 else hi = mid - 1 end
    end
end
M.Find = Find

local function Root(uf, i)
    local p = uf[i]
    while p ~= i do
        local gp = uf[p]
        uf[i] = gp
        i = gp
        p = uf[i]
    end
    return i
end

local function Union(uf, a, b)
    a, b = Root(uf, a), Root(uf, b)
    if a < b then uf[b] = a elseif b < a then uf[a] = b end
end

---------------------------------------------------------------------------
-- Build
---------------------------------------------------------------------------
local BUILD = {}
-- (0.2.6-luft2; the order "S1-Grundbau portionieren") A phase may name the lists it is going to write and the length
-- they need (pre: function(ctx, job) -> length, list, list, ...). They get that length BEFORE the phase's work, in
-- steps of their own - stage 8 of the phase, with its own count of work a step:
--   A list that grows past a power of two is moved by Lua as a whole (a new block, every place copied). Written
--   while the phase worked, that move fell into a step that had its usual work to do as well - and several lists
--   written in one loop were moved in the same step: 0.28 - 0.37 ms for a step at the edges' limit (the lists of
--   20,000 edges at 16,384 places), where 0.25 ms is the rule.
--   Now: one list a step; a step ends at the last place the list's block has room for; the next place - the one
--   that moves the list (from 1,024 places on) - is written in a step that does nothing else. The work of the
--   phase then writes into lists that are long enough: it moves none.
-- What the phases write is what they wrote before; a list that is long enough from the build before is not touched.
-- (The helpers live in this table: the file's main part has no room for more local names, Lua 5.1.)
-- A place set to 0 is an eighth of a piece of work (BUILD.FILL): a step given `budget` pieces sets 8 x budget places.
BUILD.PRE = {}
BUILD.MOVE, BUILD.FILL = 1024, 8
local function Phase(fn, pre)
    BUILD[#BUILD + 1] = fn
    BUILD.PRE[#BUILD] = pre
end
local F_FIRST, F_BACK -- (S4a-4) the first phase of the shared pieces, and the phase the build goes on with after them

-- A phase begins: first its lists' lengths (stage 8), then its work (stage 0, or job.after)
function BUILD.Enter(job, phase)
    job.phase, job.i, job.stage = phase, 0, 8
    job.ls, job.li, job.after, job.need, job.room = 1, nil, nil, nil, nil
end
local function Next(job)
    BUILD.Enter(job, job.phase + 1)
end
-- Places i + 1 .. `to` of a list set to 0, `budget` of them at the most. Returns the last place written and the
-- work done. From BUILD.MOVE places on a step stops at a power of two (the block is full there), and the place
-- behind it is written alone - counted as a whole step, the move is its work.
function BUILD.Lengthen(list, i, to, budget)
    local last = i + budget * BUILD.FILL
    if last > to then last = to end
    local b = BUILD.MOVE
    if i >= b then
        while b < i do b = b * 2 end
        if b == i then
            list[i + 1] = 0
            return i + 1, budget
        end
    end
    if last > b then last = b end
    for e = i + 1, last do list[e] = 0 end
    return last, floor((last - i) / BUILD.FILL)
end
-- Is one of the lists shorter than `to`? (job.ls: the list looked at, job.li: its length when known)
function BUILD.Short(job, to, ...)
    local n = select("#", ...)
    local k = job.ls
    while k <= n do
        local i = job.li or #(select(k, ...))
        if i < to then
            job.ls, job.li = k, i
            return true
        end
        k = k + 1
        job.li = nil
    end
    job.ls = k
    return false
end
-- One step of lengthening the list job.ls
function BUILD.Grow(job, budget, to, ...)
    local last, used = BUILD.Lengthen(select(job.ls, ...), job.li, to, budget)
    job.li = last
    return used + 1
end
-- (in a phase's work) a list written to as the work goes has no room left: the phase's lists get `need` places
-- first (stage 8 again), then the work goes on where it stopped
function BUILD.More(job, room)
    job.need = room < BUILD.MOVE and BUILD.MOVE or room * 2
    job.stage, job.after, job.ls, job.li, job.room = 8, 0, 1, nil, nil
end

-- The pieces are copied out of the saved table: key and value into two lists.
-- Paths goes on recording meanwhile. A piece that comes or goes while the copy
-- is spread over several frames makes it start again (BuildDisturbed): going
-- on through a table that got a new key is not defined in Lua. A piece whose
-- numbers change is no trouble.
Phase(function(ctx, job, budget)
    local S, e = ctx.S, job.e
    local pk, pv = S.pk, S.pv
    if job.disturbed then
        job.disturbed, job.k, job.pieces = false, nil, 0
        job.restarts = job.restarts + 1
    end
    local k, n, used = job.k, job.pieces, 0
    -- ((luft2) the room the two lists have: when it is used up they get their length first)
    local room = job.room
    if not room then
        room = #pk
        if #pv < room then room = #pv end
        job.room = room
    end
    while used < budget do
        if n >= room then
            job.k, job.pieces = k, n
            BUILD.More(job, room)
            return used + 1
        end
        local v
        k, v = next(e, k)
        if k == nil then
            job.pieces = n
            Next(job)
            return used + 1
        end
        used = used + 1
        local dir = k % 9
        local f = (k - dir) / 9
        local tx = f % GRID
        local dx = dir % 3 - 1
        local ty = (f - tx) / GRID + (dir - dir % 3) / 3 - 1
        if dir ~= 4 and tx + dx >= 0 and tx + dx < GRID and ty >= 0 and ty < GRID then
            n = n + 1
            pk[n], pv[n] = k, v
        end
    end
    job.k, job.pieces = k, n
    return used
end, function(ctx, job) return job.need or 0, ctx.S.pk, ctx.S.pv end)

-- A stable sort by one digit; twice, the low digit first, sorts the list.
-- (It can be stopped at any place, and it makes no garbage.)
local function Radix(src, dst, csrc, cdst, div, buckets, countField)
    return function(ctx, job, budget)
        local S = ctx.S
        local a, b, cnt, n = S[src], S[dst], S.cnt, job[countField]
        local ca, cb = csrc and S[csrc], cdst and S[cdst]
        local stage, i = job.stage, job.i
        local last
        if stage == 0 then -- the counts start at 0
            last = i + budget
            if last > buckets then last = buckets end
            for j = i + 1, last do cnt[j] = 0 end
            if last == buckets then job.stage, job.i, job.ls, job.li = 1, 0, 1, nil else job.i = last end
            return last - i + 1
        elseif stage == 1 then
            -- The list written to gets its length first, slot by slot: a list
            -- filled out of order would live in the table's hash part (more
            -- memory, and garbage whenever it is built again).
            -- ((luft2) one list a step, the place that moves a list alone - see BUILD.Lengthen)
            if cb then
                if BUILD.Short(job, n, b, cb) then return BUILD.Grow(job, budget, n, b, cb) end
            elseif BUILD.Short(job, n, b) then
                return BUILD.Grow(job, budget, n, b)
            end
            job.stage, job.i = 2, 0
            return 1
        elseif stage == 2 then -- count the digits
            last = i + budget
            if last > n then last = n end
            for j = i + 1, last do
                local d = floor(a[j] / div) % buckets + 1
                cnt[d] = cnt[d] + 1
            end
            if last == n then job.stage, job.i, job.sum = 3, 0, 1 else job.i = last end
            return last - i + 1
        elseif stage == 3 then -- where each digit starts
            last = i + budget
            if last > buckets then last = buckets end
            local sum = job.sum
            for j = i + 1, last do
                local c = cnt[j]
                cnt[j] = sum
                sum = sum + c
            end
            job.sum = sum
            if last == buckets then job.stage, job.i = 4, 0 else job.i = last end
            return last - i + 1
        end
        last = i + budget
        if last > n then last = n end
        for j = i + 1, last do
            local v = a[j]
            local d = floor(v / div) % buckets + 1
            local at = cnt[d]
            cnt[d] = at + 1
            b[at] = v
            if ca then cb[at] = ca[j] end
        end
        if last == n then Next(job) else job.i = last end
        return last - i + 1
    end
end

-- the pieces by their key (4096 x 4096 is more than the largest key)
Phase(Radix("pk", "tk", "pv", "tv", 1, 4096, "pieces"))
Phase(Radix("tk", "pk", "tv", "pv", 4096, 4096, "pieces"))

-- Both squares of every piece, then sorted and each one once: the squares, numbered by their key
Phase(function(ctx, job, budget)
    local S = ctx.S
    local pk, fc, n = S.pk, S.fc, job.pieces
    local i = job.i
    local last = i + budget
    if last > n then last = n end
    for j = i + 1, last do
        local k = pk[j]
        local dir = k % 9
        local f = (k - dir) / 9
        fc[2 * j - 1] = f
        fc[2 * j] = f + ((dir - dir % 3) / 3 - 1) * GRID + dir % 3 - 1
    end
    if last == n then
        job.cands = 2 * n
        Next(job)
    else
        job.i = last
    end
    return last - i + 1
end, function(ctx, job) return 2 * job.pieces, ctx.S.fc end)
Phase(Radix("fc", "ft", nil, nil, 1, 1024, "cands"))
Phase(Radix("ft", "fc", nil, nil, 1024, 1024, "cands"))
Phase(function(ctx, job, budget)
    local S, set = ctx.S, job.set
    local fc, key, x, y, hasIn = S.fc, set.key, set.x, set.y, set.hasIn
    local mask, deg, uf, psz = S.mask, S.deg, S.uf, S.psz
    local n, cands = job.n, job.cands
    local i = job.i
    local last = i + budget
    if last > cands then last = cands end
    if job.stage == 0 then
        -- ((luft2) how many squares there are: their lists get that length before a square is written)
        local count, was = job.cn, job.cprev
        if i == 0 then count, was = 0, nil end
        for j = i + 1, last do
            local k = fc[j]
            if k ~= was then
                was = k
                count = count + 1
                if count > MAX_FIELDS then
                    job.over, job.done = "fields", true
                    return j - i
                end
            end
        end
        job.cn, job.cprev = count, was
        if last == cands then
            job.need = count
            job.stage, job.after, job.ls, job.li, job.i = 8, 1, 1, nil, 0
        else
            job.i = last
        end
        return last - i + 1
    end
    local prev = job.prev
    for j = i + 1, last do
        local k = fc[j]
        if k ~= prev then
            prev = k
            n = n + 1
            if n > MAX_FIELDS then
                job.over, job.done = "fields", true
                return j - i
            end
            local tx = k % GRID
            key[n], x[n], y[n] = k, (tx + 0.5) * TILE, ((k - tx) / GRID + 0.5) * TILE
            hasIn[n], mask[n], deg[n], uf[n], psz[n] = 0, 0, 0, n, 0
        end
    end
    job.n, job.prev = n, prev
    if last == cands then
        -- (S4a-4) your own squares are known: now the shared pieces, when the build was given them
        if job.f and not job.united then BUILD.Enter(job, F_FIRST) else Next(job) end
    else
        job.i = last
    end
    return last - i + 1
end, function(ctx, job)
    local S, set = ctx.S, job.set
    return job.need or 0, set.key, set.x, set.y, set.hasIn, S.mask, S.deg, S.uf, S.psz
end)
F_BACK = #BUILD + 1

-- Every piece gets the numbers of its two squares; which directions are
-- ridden out of a square; what hangs together.
Phase(function(ctx, job, budget)
    local S, set = ctx.S, job.set
    local pk, pf, pt, mask, deg, uf, key = S.pk, S.pf, S.pt, S.mask, S.deg, S.uf, set.key
    local n, fields = job.pieces, job.n
    local i = job.i
    local last = i + budget
    if last > n then last = n end
    for j = i + 1, last do
        local k = pk[j]
        local dir = k % 9
        local f = (k - dir) / 9
        local fi = Find(key, fields, f)
        local ti = Find(key, fields, f + ((dir - dir % 3) / 3 - 1) * GRID + dir % 3 - 1)
        pf[j], pt[j] = fi, ti
        mask[fi] = mask[fi] + POW[dir]
        deg[fi] = deg[fi] + 1
        Union(uf, fi, ti)
    end
    if last == n then Next(job) else job.i = last end
    return last - i + 1
end, function(ctx, job) return job.pieces, ctx.S.pf, ctx.S.pt end)

-- The fall classes and the way back. The counts are read as they are saved
-- (they stop at 255): falls < count is normal, falls = count >= 2 a sure fall.
--   pr[j] = the way back (0 none, 1 ridden, 2 guessed) + 4 x the class
--   (0 normal, 1 an unsure fall, 2 a sure fall).
-- (the class of a saved piece: Paths' own rule, the one it tells a change of class by)
local Class = ns.PathsFallClass
M.Class = Class
Phase(function(ctx, job, budget)
    local S = ctx.S
    local pk, pv, pt, pr, mask, deg = S.pk, S.pv, S.pt, S.pr, S.mask, S.deg
    local n = job.pieces
    local i = job.i
    local last = i + budget
    if last > n then last = n end
    local nRev, nGrev, nFall, nUnsure, nJump = job.nRev, job.nGrev, job.nFall, job.nUnsure, job.nJump
    for j = i + 1, last do
        local v = pv[j]
        local falls = floor(v / 4294967296) % 256
        local class = 0
        if falls > 0 then
            class = Class(floor(v / 16384) % 256, falls)
            if class == 2 then nFall = nFall + 1 elseif class == 1 then nUnsure = nUnsure + 1 else nJump = nJump + 1 end
        end
        local back = 0
        if class ~= 2 then
            local t = pt[j]
            if floor(mask[t] / POW[8 - pk[j] % 9]) % 2 == 0 then
                deg[t] = deg[t] + 1
                if class == 1 then
                    back = 2
                    nGrev = nGrev + 1
                else
                    back = 1
                    nRev = nRev + 1
                end
            end
        end
        pr[j] = back + class * 4
    end
    job.nRev, job.nGrev, job.nFall, job.nUnsure, job.nJump = nRev, nGrev, nFall, nUnsure, nJump
    if last == n then Next(job) else job.i = last end
    return last - i + 1
end, function(ctx, job) return job.pieces, ctx.S.pr end)

-- How many parts the ridden net has (the direction plays no role; a fall's
-- two squares are one part)
Phase(function(ctx, job, budget)
    local uf = ctx.S.uf
    local n = job.n
    local i = job.i
    local last = i + budget
    if last > n then last = n end
    local parts = job.partsObs
    for j = i + 1, last do
        if Root(uf, j) == j then parts = parts + 1 end
    end
    job.partsObs = parts
    if last == n then Next(job) else job.i = last end
    return last - i + 1
end)

-- The guessed connectors. A candidate: two ridden squares side by side with
-- no piece between them in either direction. Each pair is looked at once
-- (east, south-west, south, south-east of every square), so the candidates
-- come in a fixed order: by the key of the smaller square, then by the
-- direction. A candidate becomes a connector only if its two squares are in
-- two different parts AT THAT MOMENT; the two parts are joined at once.
local HALF = { { 1, 0, 5 }, { -1, 1, 6 }, { 0, 1, 7 }, { 1, 1, 8 } }
Phase(function(ctx, job, budget)
    local S, set = ctx.S, job.set
    local key, mask, deg, uf = set.key, S.mask, S.deg, S.uf
    local cA, cB, cD = S.cA, S.cB, S.cD
    local n, nc = job.n, job.nCon
    local i = job.i
    local last = i + floor(budget / 4) + 1
    if last > n then last = n end
    -- ((luft2) the room the three lists have: a square brings four connectors at the most)
    local room = job.room
    if not room then
        room = #cA
        if #cB < room then room = #cB end
        if #cD < room then room = #cD end
        job.room = room
    end
    for a = i + 1, last do
        if nc + 4 > room then
            job.nCon, job.i = nc, a - 1
            BUILD.More(job, room)
            return (a - 1 - i) * 4 + 1
        end
        local k = key[a]
        local tx = k % GRID
        for h = 1, 4 do
            local half = HALF[h]
            local nx = tx + half[1]
            if nx >= 0 and nx < GRID then
                local b = Find(key, n, k + half[2] * GRID + half[1])
                local dir = half[3]
                if b and floor(mask[a] / POW[dir]) % 2 == 0 and floor(mask[b] / POW[8 - dir]) % 2 == 0
                    and Root(uf, a) ~= Root(uf, b) then
                    nc = nc + 1
                    cA[nc], cB[nc], cD[nc] = a, b, dir
                    deg[a], deg[b] = deg[a] + 1, deg[b] + 1
                    Union(uf, a, b)
                end
            end
        end
    end
    job.nCon = nc
    if last == n then Next(job) else job.i = last end
    return (last - i) * 4 + 1
end, function(ctx, job) return job.need or 0, ctx.S.cA, ctx.S.cB, ctx.S.cD end)

-- The edges, square by square: where each square's edges start, then the
-- ridden ones, the ways back, the connectors (always in this order).
Phase(function(ctx, job, budget)
    local S, set = ctx.S, job.set
    local deg, psz, first = S.deg, S.psz, set.first
    local n = job.n
    local i = job.i
    local last = i + budget
    if last > n then last = n end
    local at = i == 0 and 1 or first[i + 1]
    for j = i + 1, last do
        first[j] = at
        local d = deg[j]
        deg[j] = at -- from here on: where the square's next edge goes
        at = at + d
        psz[j] = 0
    end
    first[last + 1] = at
    if last == n then
        job.m = at - 1
        if job.m > MAX_EDGES then
            if job.f and job.fadmit > 0 then
                -- (S4a-4) with the connectors above the limit: the shared pieces are chosen again, with less room
                -- for their edges - the room they had, cut by how far above the limit the net came (the connectors
                -- come with the pieces: half the room, about half of them) - after F_TRIES times none is taken
                if job.tries < F_TRIES then
                    local own = job.eown
                    job.tries = job.tries + 1
                    job.fbudget = own + floor((job.fedges - own) * (MAX_EDGES - own) / (job.m - own))
                else
                    job.tries = job.tries + 1
                    job.f, job.fdrop = nil, true
                end
                job.again = true
            else
                job.over, job.done = "edges", true
            end
        else
            Next(job)
        end
    else
        job.i = last
    end
    return last - i + 1
end, function(ctx, job) return job.n + 1, job.set.first end)
-- (the edge lists get their length slot by slot before they are written out of order, see Radix)
-- ((luft2) that is all this phase does - as its lists' lengths, one list a step, see BUILD.Lengthen)
Phase(function(ctx, job, budget)
    job.set.cap = job.m
    Next(job)
    return 1
end, function(ctx, job)
    local set = job.set
    return job.m, set.to, set.cost, set.flag
end)
Phase(function(ctx, job, budget)
    local S, set = ctx.S, job.set
    local pk, pv, pf, pt, pr, cur = S.pk, S.pv, S.pf, S.pt, S.pr, S.deg
    local to, cost, flag, hasIn = set.to, set.cost, set.flag, set.hasIn
    local n = job.pieces
    local i = job.i
    local last = i + budget
    if last > n then last = n end
    for j = i + 1, last do
        local v, f, t = pv[j], pf[j], pt[j]
        local c = (floor(v / 4194304) % 1024) / 100
        if c < MIN_COST then c = MIN_COST end
        local e = cur[f]
        cur[f] = e + 1
        to[e] = t
        cost[e] = ((pk[j] % 9) % 2 == 0 and DIAG or TILE) * c
        local class = floor(pr[j] / 4)
        flag[e] = (class == 2 and OBS + FALL or (class == 1 and OBS + UNSURE or OBS)) + (v >= F_MARK and FOREIGN or 0)
        hasIn[t] = 1
    end
    if last == n then Next(job) else job.i = last end
    return last - i + 1
end)
Phase(function(ctx, job, budget)
    local S, set = ctx.S, job.set
    local pk, pv, pf, pt, pr, cur = S.pk, S.pv, S.pf, S.pt, S.pr, S.deg
    local to, cost, flag, hasIn = set.to, set.cost, set.flag, set.hasIn
    local n = job.pieces
    local i = job.i
    local last = i + budget
    if last > n then last = n end
    for j = i + 1, last do
        local back = pr[j] % 4
        if back ~= 0 then
            local f, t = pf[j], pt[j]
            local c = (floor(pv[j] / 4194304) % 1024) / 100
            if c < MIN_COST then c = MIN_COST end
            local e = cur[t]
            cur[t] = e + 1
            to[e] = f
            c = ((pk[j] % 9) % 2 == 0 and DIAG or TILE) * c
            if back == 2 then
                cost[e], flag[e] = c * UNSURE_FACTOR, GREV
            else
                cost[e], flag[e] = c, pv[j] >= F_MARK and REV + FOREIGN or REV
            end
            hasIn[f] = 1
        end
    end
    if last == n then Next(job) else job.i = last end
    return last - i + 1
end)
Phase(function(ctx, job, budget)
    local S, set = ctx.S, job.set
    local cA, cB, cD, cur = S.cA, S.cB, S.cD, S.deg
    local to, cost, flag, hasIn = set.to, set.cost, set.flag, set.hasIn
    local n = job.nCon
    local i = job.i
    local last = i + budget
    if last > n then last = n end
    for j = i + 1, last do
        local a, b = cA[j], cB[j]
        local c = (cD[j] % 2 == 0 and DIAG or TILE) * CONNECTOR_FACTOR
        local e = cur[a]
        cur[a] = e + 1
        to[e], cost[e], flag[e] = b, c, CON
        e = cur[b]
        cur[b] = e + 1
        to[e], cost[e], flag[e] = a, c, CON
        hasIn[a], hasIn[b] = 1, 1
    end
    if last == n then Next(job) else job.i = last end
    return last - i + 1
end)

-- The parts with the connectors in: only for the quick look before a search
Phase(function(ctx, job, budget)
    local S, set = ctx.S, job.set
    local uf, psz, part = S.uf, S.psz, set.part
    local n = job.n
    local i = job.i
    local last = i + budget
    if last > n then last = n end
    local parts, largest = job.parts, job.largest
    local Q = ctx.Q
    local cap, seen, g, f, par, pedge, hpos, heap = Q.cap, Q.seen, Q.g, Q.f, Q.par, Q.pedge, Q.hpos, Q.heap
    for j = i + 1, last do
        local r = Root(uf, j)
        part[j] = r
        if r == j then parts = parts + 1 end
        local s = psz[r] + 1
        psz[r] = s
        if s > largest then largest = s end
        if j > cap then
            -- the search's lists per square get their length here, slot by slot (see Radix)
            seen[j], g[j], f[j], par[j], pedge[j], hpos[j], heap[j] = 0, 0, 0, 0, 0, 0, 0
            cap = j
        end
    end
    Q.cap = cap
    job.parts, job.largest = parts, largest
    if last == n then
        -- done: the set that was free is the one in use now, the other one is free
        set.n, set.m = n, job.m
        set.pieces, set.nRev, set.nFall, set.nCon = job.pieces, job.nRev, job.nFall, job.nCon
        set.nGrev, set.nUnsure, set.nJump = job.nGrev, job.nUnsure, job.nJump
        set.partsObs, set.parts, set.largest = job.partsObs, parts, largest
        -- (S4a-4) the shared pieces in it, and those left out at the limits
        set.foreign = job.united and job.fadmit or 0
        set.fleft = job.fall - set.foreign
        set.fown = job.fown
        ctx.active = job.target
        job.done = true
    else
        job.i = last
    end
    return last - i + 1
end, function(ctx, job)
    local Q = ctx.Q
    return job.n, job.set.part, Q.seen, Q.g, Q.f, Q.par, Q.pedge, Q.hpos, Q.heap
end)
M.BUILD_PHASES = #BUILD

---------------------------------------------------------------------------
-- (0.2.6, S4a-4; concept "Wege teilen" F3 §6.4, §8, F4 §G) Shared ways in the net.
--   A build may be given the pieces other characters reported (`job.f`: the
--   zone and the receiver's function that copies a part of its store - only
--   pieces with two sender codes or more, "fit for the net", and only as they
--   are booked, WaysReceive.lua). Without `job.f` none of the phases below is
--   ever entered: the build is step for step what it was.
--   (Nachtrag 1 N3) Your own net stays what it is, edge for edge - the edges
--   it really has: the ridden ones, the ways back, the guessed ways back. A
--   shared piece only adds an edge from a square to its neighbour where your
--   own pieces give none. So the shared pieces are looked at with your own
--   net's pieces already known, and only those are taken on that leave every
--   edge of yours alone:
--     - the same key ridden yourself: the shared piece is left alone (also its
--       way back: where you fell, no shared piece makes a way up out of the
--       same report);
--     - your own piece the other way round with a way back (normal, or a fall
--       seen once - a guessed way back): that way back is the edge, at your
--       cost - the shared piece is left alone;
--     - your own piece the other way round without a way back (a sure fall
--       A -> B) and a shared piece B -> A: taken - two others rode up there
--       (a square is 25 yd wide, the way up may lie beside the edge); it gets
--       no way back (your fall goes that way).
--   A shared piece reported as normal is taken as a normal piece of your own
--   (ridden once, no fall): its way back at the same cost, unless a piece -
--   yours or a shared one - goes that way itself. Any other shared piece is
--   a sure fall: down only, in the direction it was reported. The cost is the
--   reported one (1.0, 1.5, 2.0 or 3.0 times the length).
--   What hangs together and the guessed connectors are worked out anew from
--   all the pieces taken on (as S1 does for yours).
--   The limits are the net's own (8,000 squares, 20,000 edges), for your
--   pieces and the shared ones together. Yours come first, all of them (above
--   the limits on their own there is no net, as before). Then the shared
--   pieces in the order of their keys - every one of them has two codes or
--   more, the collector's further codes change nothing. (0.2.6-s4a4-2, R1:
--   Claude's decision) Every piece that fits when its turn comes is taken; one
--   that does not fit is left out and the next one is looked at. Squares and
--   edges - the ridden one and the way back - are booked only for the pieces
--   taken. The guessed connectors are known only once the net is put
--   together: with them above 20,000 edges the choice is made again with
--   less room for the shared pieces' edges (four times at the most, then
--   without shared pieces - counted, see the navigation's diag.alone). The
--   result always fits; it is not promised to be the most that could fit.
--   Counted are pieces, not edges: those in the net (set.foreign), those left
--   out at the limits (set.fleft), those your own pieces stand for (set.fown).
--   The phases: the pieces fit for the net copied out of the store (the
--   receiver's R.Copy, in bites); which of them count beside your own pieces
--   (the candidates);
--   sorted by their key; your own edges counted; the candidates' squares
--   sorted; the squares each candidate brings; the choice; the chosen ones put
--   behind your own pieces - and the build goes on from its second phase with
--   all of them (or, with none chosen, where it left).
---------------------------------------------------------------------------
F_FIRST = #BUILD + 1
M.BUILD_FOREIGN = F_FIRST
-- the key of the piece that goes the other way
local function Back(k)
    local dir = k % 9
    return ((k - dir) / 9 + ((dir - dir % 3) / 3 - 1) * GRID + dir % 3 - 1) * 9 + 8 - dir
end
-- has this piece of your own (its saved number) a way back?
local function HasBack(v)
    local falls = floor(v / 4294967296) % 256
    return falls == 0 or Class(floor(v / 16384) % 256, falls) ~= 2
end
Phase(function(ctx, job, budget)
    local S = ctx.S
    -- (only the copy - what a piece is worth is looked at afterwards. The receiver reads its list of the zone's
    -- pieces fit for the net from the place the step before left it; a read begun anew starts the lists at 0)
    -- ((0.2.6-t2a) the room the two lists have: a bite never writes past it; when it is used up they get their
    -- length first, in steps of their own - as your own pieces' copy does it)
    local room = job.room
    if not room then
        room = #S.gk
        if #S.gv < room then room = #S.gv end
        job.room = room
    end
    local left = room - job.fcand
    if left <= 0 then
        BUILD.More(job, room)
        return 1
    end
    if budget > left then budget = left end
    local c, used, done = job.fcopy(job.fzone, S.gk, S.gv, job.fcand, job.fcur, budget)
    if c >= F_MOST then c, done = F_MOST, true end
    job.fcand = c
    if done ~= false then
        job.fraw = c
        job.fcand = 0
        Next(job)
    end
    return used
end, function(ctx, job) return job.need or 0, ctx.S.gk, ctx.S.gv end)
-- which of them count: a piece inside the grid, where no piece of your own gives the edge
Phase(function(ctx, job, budget)
    local S = ctx.S
    local pk, pv, gk, gv = S.pk, S.pv, S.gk, S.gv
    local n, own = job.fraw, job.pieces
    local i = job.i
    local last = i + budget
    if last > n then last = n end
    local c, covered = job.fcand, job.fown
    for j = i + 1, last do
        local key, v = gk[j], gv[j]
        local dir = key % 9
        local sq = (key - dir) / 9
        local tx = sq % GRID
        local dx = dir % 3 - 1
        local ty = (sq - tx) / GRID + (dir - dir % 3) / 3 - 1
        if dir ~= 4 and key == floor(key) and key >= 0 and tx + dx >= 0 and tx + dx < GRID and ty >= 0 and ty < GRID then
            local o = not Find(pk, own, key) and Find(pk, own, Back(key))
            if o == nil or (o and not HasBack(pv[o])) then
                c = c + 1
                gk[c] = key
                -- (read as a piece of your own is: ridden once without a fall - or twice, with a fall each time)
                local normal = v % 2
                local cost = (v - normal) / 2
                if normal == 1 then
                    gv[c] = F_MARK + cost * 4194304 + 16384
                else
                    gv[c] = F_MARK + 2 * 4294967296 + cost * 4194304 + 2 * 16384
                end
            else
                covered = covered + 1 -- (the same key is yours, or your way back is that edge)
            end
        end
    end
    job.fcand, job.fown = c, covered
    if last == n then
        job.fall = c
        if c == 0 then
            -- no shared piece to add: on with your own, where the build left
            job.united = true
            BUILD.Enter(job, F_BACK)
        else
            Next(job)
        end
    else
        job.i = last
    end
    return last - i + 1
end)
Phase(Radix("gk", "gt", "gv", "gu", 1, 4096, "fcand"))
Phase(Radix("gt", "gk", "gu", "gv", 4096, 4096, "fcand"))
-- your own edges without the connectors: every piece, and its way back where it has one
Phase(function(ctx, job, budget)
    local S = ctx.S
    local pk, pv = S.pk, S.pv
    local n = job.pieces
    local i = job.i
    local last = i + budget
    if last > n then last = n end
    local edges = job.eown
    for j = i + 1, last do
        edges = edges + 1
        if HasBack(pv[j]) and not Find(pk, n, Back(pk[j])) then edges = edges + 1 end
    end
    job.eown = edges
    if last == n then Next(job) else job.i = last end
    return last - i + 1
end)
-- both squares of every candidate with the candidate's number, sorted by the square
-- (0.2.6-s4a4-4, Codex R3-M1) One list a stage: the squares' list first (two places a candidate), then the three
-- lists of the choice - each candidate's two square numbers and whether it is taken - set to 0, each list in a stage
-- of its own. A list whose length passes a power of two is moved by Lua as a whole; written in one loop, the step
-- that came to candidate 16,384 moved all four lists at once (the squares' list at 32,768 places) - up to 0.5 ms in
-- a cold build of 25,000 candidates. Now such a step moves one list.
Phase(function(ctx, job, budget)
    local S = ctx.S
    local n = job.fcand
    local i, stage = job.i, job.stage
    local last = i + budget
    if last > n then last = n end
    if stage == 0 then
        local gk, gs = S.gk, S.gs
        for j = i + 1, last do
            local k = gk[j]
            local dir = k % 9
            local sq = (k - dir) / 9
            gs[2 * j - 1] = sq * 65536 + j
            gs[2 * j] = (sq + ((dir - dir % 3) / 3 - 1) * GRID + dir % 3 - 1) * 65536 + j
        end
    else
        local list = stage == 1 and S.gnew or (stage == 2 and S.gb or S.gacc)
        for j = i + 1, last do list[j] = 0 end
    end
    if last < n then
        job.i = last
    elseif stage < 3 then
        job.stage, job.i = stage + 1, 0
    else
        job.fsq = 2 * n
        Next(job)
    end
    return last - i + 1
-- ((0.2.6-t2a) the four lists get their length before the stages write them - the squares' list has two places a
-- candidate, the three lists of the choice get as many: places they never use)
end, function(ctx, job) return 2 * job.fcand, ctx.S.gs, ctx.S.gnew, ctx.S.gb, ctx.S.gacc end)
Phase(Radix("gs", "gs2", nil, nil, 65536, 1024, "fsq"))
Phase(Radix("gs2", "gs", nil, nil, 67108864, 1024, "fsq"))
-- the squares that are none of yours get a number each; a candidate is given the numbers of its squares (0: yours)
Phase(function(ctx, job, budget)
    local S, set = ctx.S, job.set
    local gs, ga, gb, gin, key = S.gs, S.gnew, S.gb, S.gin, set.key
    local n, fields = job.fsq, job.n
    local i = job.i
    local last = i + budget
    if last > n then last = n end
    local prev, cur, nu = job.fprev, job.fsqn, job.fnu
    for j = i + 1, last do
        local v = gs[j]
        local at = v % 65536
        local sq = (v - at) / 65536
        if sq ~= prev then
            prev = sq
            if Find(key, fields, sq) then
                cur = 0
            else
                nu = nu + 1
                cur = nu
                gin[nu] = 0
            end
        end
        if cur ~= 0 then
            if ga[at] == 0 then ga[at] = cur else gb[at] = cur end
        end
    end
    job.fprev, job.fsqn, job.fnu = prev, cur, nu
    if last == n then
        job.ffields, job.fedges, job.fadmit = fields, job.eown, 0
        Next(job)
    else
        job.i = last
    end
    return last - i + 1
end)
-- the choice: in the order of the keys, every piece whose squares and edges fit when its turn comes
Phase(function(ctx, job, budget)
    local S = ctx.S
    local pk, gk, gv, ga, gb, gin, gacc = S.pk, S.gk, S.gv, S.gnew, S.gb, S.gin, S.gacc
    local n, own = job.fcand, job.pieces
    local i = job.i
    local last = i + budget
    if last > n then last = n end
    local fields, edges, taken, room = job.ffields, job.fedges, job.fadmit, job.fbudget
    for j = i + 1, last do
        local k = gk[j]
        local normal = floor(gv[j] / 4294967296) % 256 == 0
        local bk = Back(k)
        local r = Find(gk, n, bk)
        local before = r and r < j and gacc[r] == 1
        local add = 0
        -- (a key given twice: taken once - its edge is the one edge)
        local twice = j > 1 and gk[j - 1] == k
        -- its own edge - unless the shared piece the other way round, taken before it, is normal: its way back is that edge
        if not (before and floor(gv[r] / 4294967296) % 256 == 0) then add = 1 end
        -- its way back - unless a piece goes that way itself: the shared one taken before it, or a sure fall of yours
        if normal and not before and not Find(pk, own, bk) then add = add + 1 end
        -- its squares that are not in yet
        local a, b = ga[j], gb[j]
        local need = 0
        if a ~= 0 and gin[a] == 0 then need = 1 end
        if b ~= 0 and gin[b] == 0 then need = need + 1 end
        if not twice and fields + need <= MAX_FIELDS and edges + add <= room then
            gacc[j] = 1
            if a ~= 0 then gin[a] = 1 end
            if b ~= 0 then gin[b] = 1 end
            fields, edges, taken = fields + need, edges + add, taken + 1
        end
    end
    job.ffields, job.fedges, job.fadmit = fields, edges, taken
    if last == n then
        job.fchosen = true
        Next(job)
    else
        job.i = last
    end
    return last - i + 1
end)
-- the pieces taken behind your own; then the build goes on with all of them
Phase(function(ctx, job, budget)
    local S = ctx.S
    local pk, pv, gk, gv, gacc = S.pk, S.pv, S.gk, S.gv, S.gacc
    local n, own = job.fcand, job.pieces
    local i = job.i
    local last = i + budget
    if last > n then last = n end
    local put = job.fput
    for j = i + 1, last do
        if gacc[j] == 1 then
            put = put + 1
            pk[own + put], pv[own + put] = gk[j], gv[j]
        end
    end
    job.fput = put
    if last == n then
        job.united = true
        if put == 0 then
            BUILD.Enter(job, F_BACK)
        else
            job.pieces = own + put
            job.n, job.prev, job.cands = 0, nil, 0
            BUILD.Enter(job, 2)
        end
    else
        job.i = last
    end
    return last - i + 1
end, function(ctx, job) return job.pieces + job.fadmit, ctx.S.pk, ctx.S.pv end)

-- (the build from its first phase: at its start - and (S4a-4) when the shared pieces are chosen again)
local function First(job)
    job.k = nil
    job.opsKind = nil
    BUILD.Enter(job, 1)
    job.done, job.over, job.disturbed = false, nil, false
    job.pieces, job.cands, job.n, job.m, job.prev = 0, 0, 0, 0, nil
    job.nRev, job.nFall, job.nCon = 0, 0, 0
    job.nGrev, job.nUnsure, job.nJump = 0, 0, 0
    job.partsObs, job.parts, job.largest = 0, 0, 0
    job.united, job.again = false, false
    job.fcand, job.fraw, job.fadmit, job.eown, job.fsq, job.fprev = 0, 0, 0, 0, 0, nil
    job.fsqn, job.fnu, job.fput, job.fchosen = 0, 0, 0, false
    local cur = job.fcur
    if not cur then
        cur = {}
        job.fcur = cur
    end
    cur.list, cur.i = nil, 0
    if not job.fdrop then job.fown = 0 end
end
-- A new build of the pieces `e` ({ [key] = value }, as Paths keeps them) into the free set.
-- (S4a-4) `f`: the shared pieces of the zone to add - { zone = the zone, copy = function(zone, keys, values, c,
-- cur, most) -> c, looked, done: the zone's pieces fit for the net written behind place c of the two lists, the key
-- and cost in hundredths * 2 + normal (1 or 0), `most` looked at a call; done false: the read goes on at the next
-- call (cur: the reader's place, a table kept here; a read begun anew gives c from 0); WaysReceive.lua's R.Copy } -
-- or nil: your own pieces alone, as before.
function M.BuildStart(ctx, e, f)
    local job = ctx.job
    job.e = e
    job.target = ctx.active == 1 and 2 or 1
    job.set = ctx.sets[job.target]
    job.restarts = 0
    job.f, job.fdrop, job.fall, job.fown, job.tries, job.fbudget = f, false, 0, 0, 0, MAX_EDGES
    job.fzone, job.fcopy = f and f.zone or nil, f and f.copy or nil
    First(job)
    return job
end

-- (0.2.6-luft2) Before a step: is the phase's work due (true) - or first the length of one of its lists (false:
-- job.stage is 8, the step's kind another one)? Whoever sets the step's count of work by its kind asks this first.
function M.BuildReady(ctx)
    local job = ctx.job
    if job.stage ~= 8 then return true end
    local pre = BUILD.PRE[job.phase]
    if pre and BUILD.Short(job, pre(ctx, job)) then return false end
    job.stage, job.after = job.after or 0, nil
    return true
end
-- One piece of work of the phase the build is in, `budget` operations at the
-- most. Returns the operations used.
function M.BuildStep(ctx, budget)
    local job = ctx.job
    local used
    if M.BuildReady(ctx) then
        used = BUILD[job.phase](ctx, job, budget)
    else
        used = BUILD.Grow(job, budget, BUILD.PRE[job.phase](ctx, job))
    end
    if job.again then First(job) end
    return used
end

-- (0.2.6-s4a4-2, R1 M2) Has the build - going on, or just done - taken the shared piece with this key, or the one
-- against it? true or false once its choice is made (and until the choice is made again); nil before - not known
-- yet. A build without shared pieces, or one still copying your own pieces (the copy starts again with a new
-- piece): false.
function M.BuildTakes(ctx, key)
    local job = ctx.job
    if not job.f or job.phase == 1 then return false end -- (a build is never done in its first phase)
    if not job.fchosen then return nil end
    local S = ctx.S
    local gk, gacc, n = S.gk, S.gacc, job.fcand
    local j = Find(gk, n, key)
    if j and gacc[j] == 1 then return true end
    j = Find(gk, n, Back(key))
    return j ~= nil and gacc[j] == 1
end

-- A piece came or went in the table a build is copying: the copy starts again
-- (after the copy it changes nothing - the build has its own lists by then)
function M.BuildDisturbed(ctx)
    local job = ctx.job
    if job.phase == 1 and not job.done then job.disturbed = true end
end

-- In one go (the tests; the game never does this)
function M.Build(ctx, e, f)
    local job = M.BuildStart(ctx, e, f)
    while not job.done do M.BuildStep(ctx, huge) end
    if job.over then return nil, job.over end
    return ctx.sets[ctx.active]
end

-- No net any more: both sets stay as tables to be written over, none is in use
function M.Drop(ctx)
    ctx.active = 0
end

-- The edge from the square with key ka to the one with key kb in a set: its
-- flag and its number, or nil (there is one at the most)
function M.Edge(set, ka, kb)
    local a, b = Find(set.key, set.n, ka), Find(set.key, set.n, kb)
    if not (a and b) then return end
    local to = set.to
    for e = set.first[a], set.first[a + 1] - 1 do
        if to[e] == b then return set.flag[e], e end
    end
end

---------------------------------------------------------------------------
-- A way through the net (W3)
--   Everything in yards of the zone, as the net is. A request goes through
--   its phases in small pieces of work like a build (QueryStep):
--     entry   the nearest square around you with an edge out, its middle 50
--             yards away at the most (only the 25 squares around you are
--             asked, never the whole net);
--     exit    the same around the node, with an edge in;
--     astar   a directed search with a heap that holds a square once at the
--             most; the estimate is the straight line (every edge costs its
--             length at least). At a tie the smaller f first, then the larger
--             g, then the smaller square number: the same data, the same way;
--     back    the way from the node back to you as points, its length, the
--             rule of length, the guessed share;
--     simple  simplified (Douglas-Peucker, 5 yards off the way of the net at
--             the most; with more than 32 segments 15, then 20 yards) and
--             written into the back buffer.
--   The straight line it is (result "line") when the node is nearer than 50
--   yards, there is no net, no entry or exit, both are the same square, they
--   are in two parts of the net, there is no directed way, or the way is too
--   long: longer than 3 times the straight line - or, for a new request to
--   the same node in the same run, longer than the rest of the way shown +
--   how far you are off it + 50 yards. The rest is measured along the way of
--   the net, not along its simplified line.
---------------------------------------------------------------------------
local ENTRY_TILES = 2    -- squares around a place that are asked (2: 25 lookups)
local ENTRY_YARDS = 50   -- the entry square's middle this near at the most
local NEAR_YARDS = 50    -- a node nearer than this: the straight line
M.NEAR_YARDS = NEAR_YARDS
-- (0.2.6-luft1) a stretch of the way to the target that is estimated, not known, is drawn faint from this length on
M.PALE_YARDS = 40
local MAX_DETOUR = 3.0   -- times the straight line
local SAME_SLACK = 50    -- yards on top of the rest of the shown way and your distance to it
local TOLERANCES = { 5, 15, 20 } -- yards off the way of the net
local SEGMENTS_MINI = 32 -- segments drawn on the minimap at the most (more: the next tolerance) ...
local SEGMENTS_MAP = 48  -- ... and on the world map
local OFF_YARDS = 25     -- further off the way shown than this: it is taken back
local AHEAD_YARDS = 50   -- the progress is looked for this far ahead along the way
local ARROW_YARDS = 30   -- the arrow turns to the point this far ahead along the way
M.SEGMENTS_MINI, M.SEGMENTS_MAP = SEGMENTS_MINI, SEGMENTS_MAP

local QUERY = {}
local function QPhase(fn) QUERY[#QUERY + 1] = fn end

local function Line(q, reason)
    q.result, q.reason, q.done = "line", reason, true
end

-- The nearest square around a place with an edge out (entry) or an edge in (exit)
local function Nearest(set, px, py, wantIn)
    local key, x, y, first, hasIn, n = set.key, set.x, set.y, set.first, set.hasIn, set.n
    local tx, ty = floor(px / TILE), floor(py / TILE)
    local best, bestD, maxD = nil, huge, ENTRY_YARDS * ENTRY_YARDS
    local asked = 0
    for dy = -ENTRY_TILES, ENTRY_TILES do
        local yy = ty + dy
        if yy >= 0 and yy < GRID then
            for dx = -ENTRY_TILES, ENTRY_TILES do
                local xx = tx + dx
                if xx >= 0 and xx < GRID then
                    asked = asked + 1
                    local i = Find(key, n, yy * GRID + xx)
                    if i then
                        local ok
                        if wantIn then ok = hasIn[i] == 1 else ok = first[i + 1] > first[i] end
                        if ok then
                            local ddx, ddy = x[i] - px, y[i] - py
                            local d = ddx * ddx + ddy * ddy
                            if d <= maxD and (d < bestD or (d == bestD and best and i < best)) then best, bestD = i, d end
                        end
                    end
                end
            end
        end
    end
    return best, asked, bestD
end

QPhase(function(ctx, q, budget) -- entry
    local dx, dy = q.tx - q.px, q.ty - q.py
    q.air = sqrt(dx * dx + dy * dy)
    if q.air < NEAR_YARDS then
        Line(q, "near")
        return 1
    end
    local set = ctx.active ~= 0 and ctx.sets[ctx.active]
    if not set or set.n == 0 then
        Line(q, "nonet")
        return 1
    end
    q.set = set
    local i, asked, d = Nearest(set, q.px, q.py, false)
    if not i then
        Line(q, "noentry")
        return asked
    end
    q.entry, q.entryD = i, sqrt(d)
    q.phase = q.phase + 1
    return asked
end)

QPhase(function(ctx, q, budget) -- exit
    local set = q.set
    local i, asked, d = Nearest(set, q.tx, q.ty, true)
    if not i then
        Line(q, "noexit")
        return asked
    end
    q.exit, q.exitD = i, sqrt(d)
    if i == q.entry then
        Line(q, "same")
        return asked
    end
    if set.part[i] ~= set.part[q.entry] then
        Line(q, "parts")
        return asked
    end
    -- the search starts: the entry square alone is open
    local Q = ctx.Q
    local gen = Q.gen + 1
    Q.gen = gen
    local s = q.entry
    local hx, hy = set.x[s] - set.x[i], set.y[s] - set.y[i]
    Q.g[s], Q.f[s], Q.par[s], Q.pedge[s], Q.seen[s] = 0, sqrt(hx * hx + hy * hy), 0, 0, gen
    Q.heap[1], Q.hpos[s] = s, 1
    q.heapN, q.expanded = 1, 0
    q.phase = q.phase + 1
    return asked
end)

QPhase(function(ctx, q, budget) -- astar
    local set, Q = q.set, ctx.Q
    local first, to, cost, x, y = set.first, set.to, set.cost, set.x, set.y
    local g, f, par, pedge, seen, heap, hpos, gen = Q.g, Q.f, Q.par, Q.pedge, Q.seen, Q.heap, Q.hpos, Q.gen
    local goal, hn = q.exit, q.heapN
    local gx, gy = x[goal], y[goal]
    local used, expanded, hmax = 0, q.expanded, q.heapMax
    while used < budget do
        if hn == 0 then
            q.heapN, q.expanded, q.heapMax = 0, expanded, hmax
            Line(q, "nodirected")
            return used + 1
        end
        -- the best open square leaves the heap
        local u = heap[1]
        if u == goal then
            q.heapN, q.expanded, q.heapMax = hn, expanded, hmax
            q.cost = g[u]
            q.phase, q.stage, q.i = q.phase + 1, 0, 0
            return used + 1
        end
        hpos[u] = 0
        local w = heap[hn]
        hn = hn - 1
        if hn > 0 then
            local fw, gw = f[w], g[w]
            local at = 1
            while true do
                local c = at * 2
                if c > hn then break end
                local a = heap[c]
                if c < hn then
                    local b = heap[c + 1]
                    local fa, fb = f[a], f[b]
                    if fb < fa or (fb == fa and (g[b] > g[a] or (g[b] == g[a] and b < a))) then
                        c, a = c + 1, b
                    end
                end
                local fa = f[a]
                if fa < fw or (fa == fw and (g[a] > gw or (g[a] == gw and a < w))) then
                    heap[at], hpos[a] = a, at
                    at = c
                    used = used + 1
                else
                    break
                end
            end
            heap[at], hpos[w] = w, at
        end
        expanded = expanded + 1
        local gu = g[u]
        for e = first[u], first[u + 1] - 1 do
            used = used + 1
            local v = to[e]
            local ng = gu + cost[e]
            local known = seen[v] == gen
            if not known or ng < g[v] then
                local at
                -- A square is in the heap once at the most: one that is in it
                -- moves up (its key goes down), it is not put in a second time.
                -- (The estimate never overrates, and the squares lie on a grid:
                -- a square that left the heap is never found cheaper again.)
                if known and hpos[v] ~= 0 then
                    at = hpos[v]
                else
                    hn = hn + 1
                    at = hn
                    if hn > hmax then hmax = hn end
                end
                seen[v] = gen
                local hx, hy = x[v] - gx, y[v] - gy
                local fv = ng + sqrt(hx * hx + hy * hy)
                g[v], f[v], par[v], pedge[v] = ng, fv, u, e
                -- up the heap
                while at > 1 do
                    local p = floor(at / 2)
                    local a = heap[p]
                    local fa = f[a]
                    if fv < fa or (fv == fa and (ng > g[a] or (ng == g[a] and v < a))) then
                        heap[at], hpos[a] = a, at
                        at = p
                        used = used + 1
                    else
                        break
                    end
                end
                heap[at], hpos[v] = v, at
            end
        end
    end
    q.heapN, q.expanded, q.heapMax = hn, expanded, hmax
    return used
end)

-- The way back from the exit to the entry, as points: you, the squares'
-- middles, the node. Its length in yards and how much of it is guessed.
QPhase(function(ctx, q, budget) -- back
    local set, Q = q.set, ctx.Q
    local par, pedge, rx, ry, rk, x, y, flag, key = Q.par, Q.pedge, Q.rx, Q.ry, Q.rk, set.x, set.y, set.flag, set.key
    local used = 0
    if q.stage == 0 then -- how many squares
        local u, hops = q.i == 0 and q.exit or q.at, q.i
        while u ~= q.entry and used < budget do
            u = par[u]
            hops = hops + 1
            used = used + 1
        end
        q.at, q.i = u, hops
        if u ~= q.entry then return used end
        q.rawN = hops + 3
        q.stage = 3
        return used + 1
    elseif q.stage == 3 then -- (the lists of points get their length slot by slot, see Radix)
        local keep = Q.keep
        local cap, n = Q.rawCap, q.rawN
        -- (0.2.4 a7, S1.1 B1) the centre line's lists too, the back one of this navigation
        local c = q.nav.cb
        local cx, cy, craw, ckey, ckind, ccap = c.x, c.y, c.raw, c.key, c.kind, c.cap or 0
        local cbx, cby, ccv, cdk, cdcum = c.bx, c.by, c.cv, c.dk, c.dcum
        while (cap < n or ccap < n) and used < budget do
            if cap < n then
                cap = cap + 1
                rx[cap], ry[cap], rk[cap], keep[cap] = 0, 0, 0, 0
            end
            if ccap < n then
                ccap = ccap + 1
                cx[ccap], cy[ccap], craw[ccap], ckey[ccap], ckind[ccap] = 0, 0, 0, 0, 0
                cbx[ccap], cby[ccap], ccv[ccap], cdk[ccap], cdcum[ccap] = 0, 0, -1, 0, 0
            end
            used = used + 1
        end
        Q.rawCap, c.cap = cap, ccap
        if cap < n or ccap < n then return used end
        q.stage, q.i, q.at = 1, n - 1, q.exit
        q.guessYards = 0
        rx[1], ry[1], rk[1] = q.px, q.py, -1
        rx[n], ry[n], rk[n] = q.tx, q.ty, -1
        cx[1], cy[1], ckey[1], ckind[1] = q.px, q.py, -1, -1
        cx[n], cy[n], ckey[n], ckind[n] = q.tx, q.ty, -1, -1
        c.stamp = c.stamp + 1 -- (a new way in this buffer: no world place put in before counts)
        return used + 1
    elseif q.stage == 1 then -- the points, from the end
        local u, at, guess = q.at, q.i, q.guessYards
        local c = q.nav.cb
        local cx, cy, ckey, ckind = c.x, c.y, c.key, c.kind
        while at >= 2 and used < budget do
            rx[at], ry[at], rk[at] = x[u], y[u], key[u]
            cx[at], cy[at], ckey[at], ckind[at] = x[u], y[u], key[u], -1
            if at > 2 then
                local p = par[u]
                local kind = flag[pedge[u]] % 8
                ckind[at] = kind -- (the edge from the square before into this one)
                if kind == CON or kind == GREV then
                    -- guessed: a connector, or the guessed way back up a fall seen once
                    local dx, dy = x[u] - x[p], y[u] - y[p]
                    guess = guess + sqrt(dx * dx + dy * dy)
                end
                u = p
            end
            at = at - 1
            used = used + 1
        end
        q.at, q.i, q.guessYards = u, at, guess
        if at >= 2 then return used end
        q.stage, q.i, q.yards = 2, 1, 0
        do
            local c = q.nav.cb
            c.raw[1], c.dn, c.dk[1], c.dcum[1] = 0, 1, 1, 0
        end
        return used + 1
    end
    local i, n, yards = q.i, q.rawN, q.yards
    local c = q.nav.cb
    local craw, dk, dcum, dn = c.raw, c.dk, c.dcum, c.dn
    while i < n and used < budget do
        local dx, dy = rx[i + 1] - rx[i], ry[i + 1] - ry[i]
        if i >= 2 then
            -- (S1.1 B1) the point i is drawn unless it lies on the point drawn before it or on the next one
            -- (you or the node on a middle: closer than a thousandth of a yard - they come from the map's
            -- fractions), or exactly on the straight line between them (F4 §B; the middles are exact)
            local k = dk[dn]
            local ax, ay = rx[i] - rx[k], ry[i] - ry[k]
            if not (ax * ax + ay * ay < 1e-6 or dx * dx + dy * dy < 1e-6 or (ax * dy - ay * dx == 0 and ax * dx + ay * dy > 0)) then
                dn = dn + 1
                dk[dn], dcum[dn] = i, craw[i]
            end
        end
        yards = yards + sqrt(dx * dx + dy * dy)
        i = i + 1
        craw[i] = yards
        used = used + 1
    end
    c.dn = dn
    q.i, q.yards = i, yards
    if i < n then return used end
    do
        dn = dn + 1
        dk[dn], dcum[dn], c.dn = n, yards, dn
        c.n, c.len, c.head, c.tail = n, yards, q.entryD, q.exitD
        local v = c.view
        v.n, v.len, v.tail = dn, yards, q.exitD
    end
    -- The rule of length: three times the straight line at the most; or, for
    -- a new request to the same node, not longer than the rest of the way
    -- shown + your distance to it + 50 yd.
    if yards > MAX_DETOUR * q.air then
        if not (q.allow and yards <= q.allow) then
            Line(q, "long")
            return used + 1
        end
        q.bySame = true
    end
    -- The guessed share: the guessed edges' length by the length of the way
    -- of the net without the first and the last bit; rounded, 1 % at least.
    q.netYards = yards - q.entryD - q.exitD
    local percent = 0
    if q.guessYards > 0 then
        percent = floor(100 * q.guessYards / q.netYards + 0.5)
        if percent < 1 then percent = 1 elseif percent > 100 then percent = 100 end
    end
    q.percent = percent
    q.phase, q.stage, q.i, q.tol = q.phase + 1, 0, 0, 1
    return used + 1
end)

-- Douglas-Peucker without recursion on the raw points 1..n: keep[i] = 1 for
-- the points that stay. Can stop anywhere; returns the operations used, done or not.
local function SimplifyStep(Q, q, n, tol, budget)
    local rx, ry, keep, stack = Q.rx, Q.ry, Q.keep, Q.stack
    local used = 0
    if q.stage == 0 then
        local i = q.i
        local last = i + budget
        if last > n then last = n end
        for j = i + 1, last do keep[j] = 0 end
        used = last - i
        if last < n then
            q.i = last
            return used, false
        end
        keep[1], keep[n] = 1, 1
        stack[1], stack[2] = 1, n
        q.stage, q.sp, q.kept, q.sa = 1, 2, 2, 0
        return used + 1, false
    end
    local sp, kept = q.sp, q.kept
    local tol2 = tol * tol
    -- the stretch a..b being looked through (a = 0: none), how far (j), the point furthest off so far
    local a, b, j, far, farD = q.sa, q.sb, q.sj, q.sfar, q.sfarD
    while used < budget do
        if a == 0 then
            if sp == 0 then break end
            a, b = stack[sp - 1], stack[sp]
            sp = sp - 2
            used = used + 1
            if b > a + 1 then
                j, far, farD = a + 1, 0, tol2
            else
                a = 0
            end
        end
        if a ~= 0 then
            local ax, ay = rx[a], ry[a]
            local vx, vy = rx[b] - ax, ry[b] - ay
            local len2 = vx * vx + vy * vy
            local last = j + (budget - used)
            if last > b - 1 then last = b - 1 end
            for i = j, last do
                local wx, wy = rx[i] - ax, ry[i] - ay
                local t = len2 > 0 and (wx * vx + wy * vy) / len2 or 0
                if t < 0 then t = 0 elseif t > 1 then t = 1 end
                local ex, ey = wx - t * vx, wy - t * vy
                local d = ex * ex + ey * ey
                if d > farD then far, farD = i, d end
            end
            used = used + (last - j + 1)
            j = last + 1
            if j > b - 1 then
                if far ~= 0 then
                    keep[far] = 1
                    kept = kept + 1
                    stack[sp + 1], stack[sp + 2], stack[sp + 3], stack[sp + 4] = a, far, far, b
                    sp = sp + 4
                end
                a = 0
            end
        end
    end
    q.sp, q.kept, q.sa, q.sb, q.sj, q.sfar, q.sfarD = sp, kept, a, b, j, far, farD
    return used, sp == 0 and a == 0
end

-- Simplify, then write the way into the back buffer: the points that stay
-- (x, y), how far along the simplified line each is (cum) and how far along
-- the way of the net (raw), which point of the way of the net it is (ri), and
-- the squares of the way of the net by their keys (rk; -1: you, the node).
-- Nothing is shown yet: the buffers change places when the way is published.
QPhase(function(ctx, q, budget) -- simple
    local Q = ctx.Q
    local used = 0
    if q.stage < 2 then
        local done
        used, done = SimplifyStep(Q, q, q.rawN, TOLERANCES[q.tol], budget)
        if not done then return used end
        if q.kept - 1 > SEGMENTS_MINI and q.tol < #TOLERANCES then
            q.tol, q.stage, q.i = q.tol + 1, 0, 0
            return used
        end
        q.stage, q.i, q.wn, q.wlen, q.wraw = 2, 0, 0, 0, 0
        return used + 1
    end
    local back = q.nav.back
    local bx, by, cum, raw, ri, brk = back.x, back.y, back.cum, back.raw, back.ri, back.rk
    local rx, ry, rk, keep = Q.rx, Q.ry, Q.rk, Q.keep
    local n, len, rawLen = q.wn, q.wlen, q.wraw
    local i, rawN = q.i, q.rawN
    local last = i + budget
    if last > rawN then last = rawN end
    for j = i + 1, last do
        if j > 1 then
            local dx, dy = rx[j] - rx[j - 1], ry[j] - ry[j - 1]
            rawLen = rawLen + sqrt(dx * dx + dy * dy)
        end
        brk[j] = rk[j]
        if keep[j] == 1 then
            n = n + 1
            bx[n], by[n] = rx[j], ry[j]
            if n > 1 then
                local dx, dy = bx[n] - bx[n - 1], by[n] - by[n - 1]
                len = len + sqrt(dx * dx + dy * dy)
            end
            cum[n], raw[n], ri[n] = len, rawLen, j
        end
    end
    used = used + (last - i) + 1
    q.wn, q.wlen, q.wraw, q.i = n, len, rawLen, last
    if last < rawN then return used end
    back.n, back.len, back.rawN = n, len, rawN
    back.yards, back.cost, back.guess, back.netYards, back.percent = q.yards, q.cost, q.guessYards, q.netYards, q.percent
    back.tx, back.ty = q.tx, q.ty
    -- where the last bit to the node starts, measured back from the end of the line
    back.tail = q.exitD
    q.segments, q.result, q.done = n - 1, "net", true
    return used
end)
M.QUERY_PHASES = #QUERY

local function NewBuffer()
    return { x = {}, y = {}, wx = {}, wy = {}, cum = {}, raw = {}, ri = {}, rk = {}, n = 0, len = 0, rawN = 0,
        yards = 0, cost = 0, guess = 0, netYards = 0, percent = 0, tail = 0, tx = 0, ty = 0 }
end

---------------------------------------------------------------------------
-- (0.2.4 a7, S1.1 B1) The centre line of a way: the way of the net as it was
-- found - you, the middle of every square, the node - with nothing left out.
-- It is safe to show: a stretch between the middles of two squares side by
-- side lies in those two squares and crosses the side or the corner between
-- them, also on a guessed edge. The navigation never reads it (it reads the
-- a5 buffer, front, as before); the line on the maps and the arrow do.
--   Written by the way back (phase back) for free: the points, their keys,
--   the kind of the edge into each point (-1: the first and last bit), and
--   along the way the yards so far (raw). Two of them, as the a5 buffers:
--   a request writes into cb, a published way swaps cb and cf.
--   World yards only when a reader asks for a point (wx, wy fill themselves
--   from x, y - HereBeDragons is affine within a zone): the arrow needs a few
--   points at once, the maps the ones they draw.
---------------------------------------------------------------------------
M.convs = 0 -- (the tests, /gcr perf: points put into world yards so far)
local function NewCentre()
    -- x, y, raw, key, kind: every point of the way (n of them). The line drawn passes over the points
    -- that lie exactly on the straight line between their neighbours and those on the point before them
    -- (F4 §B: "kollineare Zwischenpunkte dürfen beim Zeichnen übersprungen werden"): dk[k] is the point
    -- of the k-th of the dn points drawn, dcum[k] its yards along the way. The readers (the maps, the
    -- arrow) get `view`: wx, wy, cum, n, len, tail of the line drawn, as the a5 buffer has them.
    -- bx, by: the world places put in so far (cv[i] == stamp: put in for the way written now).
    local c = { x = {}, y = {}, raw = {}, key = {}, kind = {}, dk = {}, dcum = {}, dn = 0, bx = {}, by = {}, cv = {}, stamp = 0,
        n = 0, len = 0, tail = 0, head = 0, conv = nil, map = 0, w = 1, h = 1, pwx = 0, pwy = 0, twx = 0, twy = 0 }
    local function Fill(i)
        local x, y
        if not c.conv then
            x, y = c.x[i], c.y[i] -- (no conversion given: the tests' zone yards, as M.Query does it)
        elseif i == 1 then
            x, y = c.pwx, c.pwy -- (you and the node: their world places as the a5 buffer has them)
        elseif i == c.n then
            x, y = c.twx, c.twy
        else
            x, y = c.conv(c.x[i] / c.w, c.y[i] / c.h, c.map)
            M.convs = M.convs + 1
        end
        c.bx[i], c.by[i], c.cv[i] = x, y, c.stamp
    end
    -- (the view's wx, wy stay empty: every read goes through them - nothing grows while you ride)
    local v = { wx = {}, wy = {}, cum = c.dcum, n = 0, len = 0, tail = 0, centre = c }
    setmetatable(v.wx, { __index = function(_, k)
        if k >= 1 and k <= c.dn then
            local i = c.dk[k]
            if c.cv[i] ~= c.stamp then Fill(i) end
            return c.bx[i]
        end
    end })
    setmetatable(v.wy, { __index = function(_, k)
        if k >= 1 and k <= c.dn then
            local i = c.dk[k]
            if c.cv[i] ~= c.stamp then Fill(i) end
            return c.by[i]
        end
    end })
    c.view = v
    return c
end
M.NewCentre = NewCentre

-- The state of one navigation: the buffer shown (front) and the one a
-- request writes into (back), the progress along the way shown, and the rest
-- of the way last shown as two numbers (for the rule of length). cf, cb: the
-- centre lines of front and back (S1.1); gen: counts at every way published.
function M.NewNav()
    return {
        state = "line", seg = 1, pos = 0, on = false,
        front = NewBuffer(), back = NewBuffer(),
        have = false, rest = 0, offD = 0,
        cf = NewCentre(), cb = NewCentre(), gen = 0,
    }
end

-- A request: from (px, py) to the node at (tx, ty), in yards of the zone.
-- `same`: the caller says this is a new request for the same node in the same
-- run - then a way may also be as long as the rest of the way last shown.
function M.QueryStart(ctx, nav, px, py, tx, ty, same)
    local q = ctx.q
    q.nav, q.px, q.py, q.tx, q.ty = nav, px, py, tx, ty
    q.allow, q.bySame = nil, false
    if same and nav.have then
        q.allow = nav.rest + sqrt(nav.offD) + SAME_SLACK
    end
    q.phase, q.stage, q.i, q.opsKind = 1, 0, 0, nil
    q.done, q.result, q.reason = false, nil, nil
    q.entry, q.exit = nil, nil
    q.expanded, q.cost, q.yards, q.rawN, q.segments = 0, 0, 0, 0, 0
    q.guessYards, q.netYards, q.percent = 0, 0, 0
    q.heapMax = 1
    return q
end

function M.QueryStep(ctx, budget)
    local q = ctx.q
    return QUERY[q.phase](ctx, q, budget)
end

-- The back buffer becomes the one shown. Its points must be there in the
-- coordinates you are followed in (wx, wy) - the caller writes them.
function M.Publish(nav)
    local b = nav.back
    nav.back, nav.front = nav.front, b
    -- (0.2.4 a7, S1.1 B1) the centre line of the same way, in the same step: a swap, no copy
    nav.cb, nav.cf = nav.cf, nav.cb
    nav.gen = nav.gen + 1
    nav.state, nav.seg, nav.pos, nav.on = "net", 1, 0, true
    nav.have, nav.rest, nav.offD = true, b.yards, 0
end

-- In one go, the points taken as they are (the tests; the game never does this)
function M.Query(ctx, nav, px, py, tx, ty, same)
    local q = M.QueryStart(ctx, nav, px, py, tx, ty, same)
    while not q.done do M.QueryStep(ctx, huge) end
    if q.result == "net" then
        local b = nav.back
        for i = 1, b.n do b.wx[i], b.wy[i] = b.x[i], b.y[i] end
        M.Publish(nav)
    else
        nav.state = "line"
    end
    return q.result, q.reason
end

-- The progress along the way shown: forwards only, looked for only up to 50
-- yd of way ahead (at a hairpin it does not jump to a later bit that is near).
-- nav.on: you are on the way - false when you are more than 25 yd off it.
-- No table, no string is made here.
function M.Progress(nav, px, py)
    local b = nav.front
    local x, y, cum, raw, n = b.wx, b.wy, b.cum, b.raw, b.n
    local pos = nav.pos
    local to = pos + AHEAD_YARDS
    local s = nav.seg
    local bestD, bestPos, bestSeg, bestRaw = huge, pos, s, b.yards - nav.rest
    while s < n and cum[s] <= to do
        local ax, ay = x[s], y[s]
        local vx, vy = x[s + 1] - ax, y[s + 1] - ay
        local len = cum[s + 1] - cum[s]
        local t = 0
        if len > 0 then
            t = ((px - ax) * vx + (py - ay) * vy) / (len * len)
            -- only the part of this segment between where you are and 50 yd ahead
            local lo, hi = (pos - cum[s]) / len, (to - cum[s]) / len
            if lo < 0 then lo = 0 end
            if hi > 1 then hi = 1 end
            if t < lo then t = lo elseif t > hi then t = hi end
        end
        local ex, ey = px - (ax + t * vx), py - (ay + t * vy)
        local d = ex * ex + ey * ey
        if d < bestD then
            bestD, bestPos, bestSeg = d, cum[s] + t * len, s
            bestRaw = raw[s] + t * (raw[s + 1] - raw[s])
        end
        s = s + 1
    end
    nav.pos, nav.seg = bestPos, bestSeg
    -- the rest of the way (along the way of the net) and how far off it you are
    nav.rest, nav.offD = b.yards - bestRaw, bestD
    nav.on = bestD <= OFF_YARDS * OFF_YARDS
    return nav.on
end

-- Where the arrow turns to: the point 30 yd along the rest of the way. nil:
-- the node itself (the rest is shorter, or the point lies on the last bit to it).
function M.ArrowPoint(nav)
    local b = nav.front
    local x, y, cum, n = b.wx, b.wy, b.cum, b.n
    local at = nav.pos + ARROW_YARDS
    if at >= b.len - b.tail then return end
    local s = nav.seg
    while s < n - 1 and cum[s + 1] < at do s = s + 1 end
    local len = cum[s + 1] - cum[s]
    local t = len > 0 and (at - cum[s]) / len or 0
    if t > 1 then t = 1 end
    return x[s] + t * (x[s + 1] - x[s]), y[s] + t * (y[s + 1] - y[s])
end

-- The rest of the way shown against a new net: is every edge of it still
-- there, in this direction? (After a new build the search may find another
-- way that is too long - it looks for the cheapest, not the shortest. Then
-- the way shown stays, if the new net still allows all of it.)
-- In pieces of work; job.ok when done. The guessed share is counted anew for
-- what is left: an edge may be of another kind in the new net.
function M.KeepStart(ctx, nav)
    local k = ctx.keepJob
    if not k then
        k = {}
        ctx.keepJob = k
    end
    local b = nav.front
    local i = b.ri[nav.seg] or 1
    if i < 2 then i = 2 end
    k.nav, k.i, k.done, k.ok = nav, i, false, false
    k.guess, k.yards = 0, 0
    k.duty = false -- (0.2.4 a7, S1.1 B4) an edge of the rest went from smoothable to fixed or back (a9: fixed is CON only)
    return k
end

-- (0.2.4 a9, F4.6 §1) the anchor duty of an edge kept went from fixed to smoothable or back: only CON is fixed -
-- GREV -> CON (or OBS/REV -> CON) and back change it, OBS <-> GREV <-> REV do not. The guessed share below still
-- counts GREV as guessed (unchanged).
function M.DutyChanged(old, new) return (old == CON) ~= (new == CON) end

function M.KeepStep(ctx, budget)
    local k = ctx.keepJob
    local set = ctx.active ~= 0 and ctx.sets[ctx.active]
    if not set then
        k.done, k.ok = true, false
        return 1
    end
    local b = k.nav.front
    local rk, last = b.rk, b.rawN - 2
    local key, first, to, flag, n = set.key, set.first, set.to, set.flag, set.n
    local i, used, guess, yards = k.i, 0, k.guess, k.yards
    local ck = k.nav.cf.kind -- (S1.1 B4: the kinds of the centre line shown, point i + 1 has the edge i -> i + 1)
    while i <= last and used < budget do
        local ka, kb = rk[i], rk[i + 1]
        local a, bb = Find(key, n, ka), Find(key, n, kb)
        local kind
        if a and bb then
            for e = first[a], first[a + 1] - 1 do
                if to[e] == bb then
                    kind = flag[e] % 8
                    break
                end
            end
        end
        if not kind then
            k.done, k.ok = true, false
            return used + 1
        end
        -- (0.2.4 a7, S1.1 B4, F3 §5, F4.1 §A) the edge's kind in the new net: does it have to stay the straight
        -- stretch between its middles now, or no longer? The caller lets the thread go at the first change (T1).
        -- The centre line takes the new kind at once - it is drawn the same whatever the kinds, and a thread
        -- is only found for them again after the check (T2); a rest not kept is taken back.
        if M.DutyChanged(ck[i + 1], kind) then k.duty = true end
        ck[i + 1] = kind
        local d = kb - ka
        local len = (d == 1 or d == -1 or d == GRID or d == -GRID) and TILE or DIAG
        yards = yards + len
        if kind == CON or kind == GREV then guess = guess + len end
        i = i + 1
        used = used + 3
    end
    k.i, k.guess, k.yards = i, guess, yards
    if i <= last then return used end
    local percent = 0
    if guess > 0 and yards > 0 then
        percent = floor(100 * guess / yards + 0.5)
        if percent < 1 then percent = 1 elseif percent > 100 then percent = 100 end
    end
    k.percent, k.done, k.ok = percent, true, true
    return used + 1
end

---------------------------------------------------------------------------
-- (0.2.4 a7, S1.1 B2) The thread: the line of a way pulled tight through its
-- squares, as a thread through a tube (F3 §3, F4 §C, §F). Only the maps and
-- the arrow show it; the navigation never reads it.
--   Between two squares of the way lies their passage: the side they share
--   (a straight step) or the corner they share (a diagonal step).
--   Anchors are points the thread goes through: the middles of the first and
--   the last square (the bits from you and to the node stay straight), both
--   middles of a guessed edge (CON, GREV: it stays the straight stretch from
--   middle to middle), the corner of every diagonal step, and protective
--   anchors (below). From anchor to anchor the shortest line through the
--   passages in their order is found with a funnel (an apex and the left and
--   the right side of what can be seen from it through the passages so far;
--   when a side crosses the other one, that side's point is a point of the
--   thread and the funnel starts again from it). A side that runs through the
--   apex is passed there.
--   Events: where the thread crosses each passage, the first point on it
--   after the event before, with the yards along the thread (s) and along
--   the way of the net (r: the middle of the side, the corner). Two passages
--   at one point are only allowed at a corner the thread turns around: two
--   straight steps on two sides at right angles (an L). Three or more (a U
--   cut short), a diagonal's corner with another passage, the same side
--   crossed back: the middles of the squares between the first and the last
--   of them become protective anchors and the thread is found anew from the
--   anchor before them. The events are checked as the thread is written (a
--   passage once a point of the thread lies beyond it; the rest when the
--   stretch is done), the group of the stretch before included (the check
--   goes over the borders).
--   (0.2.4 a8, Codex M1) Looking ahead, the funnel sees where the pattern of
--   the steps could make the thread break the rules. A protective anchor only
--   where the thread's events are sure to break them: at once where the
--   pattern alone makes it sure (a diagonal's corner with the passage after
--   it, the same side back); for a U or a side and then a diagonal over its
--   end - the thread may run along the first side and cross the passages at
--   points apart - only a proposal: decided when the funnel comes to the
--   middle after the first side (it writes the shared point next, straight
--   from the thread's last point), else when the thread is written at that
--   point (then found anew from the funnel's state kept there), else by the
--   events, repaired from the last state kept before the first new anchor -
--   one the funnel kept before it looked as far on as that anchor - or from
--   the anchor before. The thread is never longer for the look ahead than
--   the one the events alone find.
--   Every piece of work is booked on one counter before it is done: a
--   passage or point looked at by the funnel or for the events, a square made
--   an anchor, a point of the thread given back or written. At 4 times the
--   passages the thread is given up (the centre line stays).
--   No table is made: the job's lists are written over and kept.
---------------------------------------------------------------------------
local THREAD_TOL = 0.01 -- yards: two events at one point (F4.1 §C)
local ON_EPS = 1e-7     -- yards: a point on a passage (the thread's points are exact, its crossings nearly)
local HALF = TILE / 2
-- (0.2.4 a9, F4.6 §2) Two margins at the ends of a straight passage (a side): the funnel works on sides cut by
-- 6 yd at both ends (the construction margin); the finished drawing - arcs and all - must cross every side
-- inside the side cut by 4 yd (the check margin). A diagonal's corner stays a point.
local BUILD_MARGIN, CHECK_MARGIN = 6, 4
M.buildMargin, M.checkMargin = BUILD_MARGIN, CHECK_MARGIN
M.sideShare = (HALF - BUILD_MARGIN) / TILE -- (Slot, Ends: half a side less the margin, as a share of the step)

-- One job per navigation. t: the thread as a line (x, y, raw = yards along the thread; the points drawn
-- and the view as the centre line has them). Per point: vu its slot (2j: the middle of square j, 2j + 1:
-- the step from square j to j + 1; 2: you, 2n: the node), va 1 for an anchor. Per event: s, r, its point
-- (ex, ey), its slot (eu) and kind (ek 0: a corner, 1: a side across x, 2: a side across y, 3: an anchor's
-- middle - the anchors' pairs (r, s) are in the list too, B3 maps with them).
function M.NewThread()
    return {
        t = NewCentre(), vu = {}, va = {},
        es = {}, er = {}, ex = {}, ey = {}, eu = {}, ek = {}, en = 0, gs = 1,
        prot = {}, stamp = 0,
        sv = {}, pc = 0, pslot = -1, far = 0, -- (0.2.4 a8, Codex M1) the proposals' kept states, SNAP values each; how many; one seen; the funnel's furthest slot
        -- (0.2.4 a9) the finished drawing with its arcs (f), an arc's points (qx, qy), its crossings' yards (fs); the
        -- corner drawn next (ai), what the arcs made shorter so far (ad), the first event not passed yet (ae), arcs
        -- drawn, corners left sharp by the check
        f = NewCentre(), qx = {}, qy = {}, fs = {}, fx = {}, fy = {}, ai = 0, ad = 0, ae = 0, arcs = 0, sharp = 0, tries = 0,
        -- (0.2.4 a9 R1, Codex M1) the call's pieces left, units carried over to the next call, pieces worked (pairs,
        -- points, checks, a repair's squares and points; the tests look at it), the pieces of the arcs that book no unit (free); the arcs' stage and its numbers;
        -- a repair's squares (from rj to rjb, of the group from square rja), anchors made, the point it went back to
        left = 0, debt = 0, work = 0, free = 0, ast = 0, apto = 0, anext = 0, aph = 1, apn = 1, athen = 0, an2 = 0,
        asv = 0, asa = 0, asb = 0, avx = 0, avy = 0, rja = 0, rj = 0, rjb = 0, radd = 0, rk = 0, rfirst = 0,
        c = nil, gen = -1, state = "none", reason = nil, used = 0, limit = 0, repairs = 0,
        phase = 0, u = 0, ax = 0, ay = 0, au = 0, lx = 0, ly = 0, lu = 0, rx = 0, ry = 0, ru = 0,
        sk = 0, wu = 0, wk = 0, wt = 0, fk = 0,
    }
end

-- (0.2.4 a9, F4.5 §2, F4.6 §1) only a CON edge is fixed (the straight stretch from middle to middle, anchored):
-- a GREV edge joins two squares side by side, the thread stays in their tube - it is smoothed like OBS and REV
local function Fixed(kind) return kind == CON end
M.Fixed = Fixed
local function IsAnchor(T, j)
    local c = T.c
    local kind = c.kind
    return j == 2 or j == c.n - 1 or T.prot[j] == T.stamp or Fixed(kind[j]) or Fixed(kind[j + 1])
end
M.ThreadAnchor = IsAnchor

-- What lies at slot u: 0 nothing to pass (a middle that is no anchor); 1 a point to pass, x, y (an anchor's
-- middle, a diagonal's corner); 2 a side, its left and its right end looking along the way; -1 the two
-- squares are not side by side (the thread is not made, the centre line stays)
local function Slot(T, u)
    local c = T.c
    local x, y = c.x, c.y
    local j = floor(u / 2)
    if u % 2 == 0 then
        if IsAnchor(T, j) then return 1, x[j], y[j] end
        return 0
    end
    local dx, dy = x[j + 1] - x[j], y[j + 1] - y[j]
    if (dx ~= 0 and dx ~= TILE and dx ~= -TILE) or (dy ~= 0 and dy ~= TILE and dy ~= -TILE) or (dx == 0 and dy == 0) then return -1 end
    local mx, my = x[j] + dx / 2, y[j] + dy / 2
    if dx ~= 0 and dy ~= 0 then return 1, mx, my end
    -- left of the way: (-dy, dx), half a side less the construction margin at each end (0.2.4 a9, F4.6 §2)
    local hx, hy = -dy * M.sideShare, dx * M.sideShare
    return 2, mx + hx, my + hy, mx - hx, my - hy
end

-- The two ends of the passage of step j (a corner: twice the same point); nil past the way's net part.
-- (0.2.4 a9, F4.6 §2) A side is cut by the construction margin at both ends: the funnel, the events and the
-- look ahead all work on the same shortened passages.
local function Ends(c, j)
    if j < 2 or j > c.n - 2 then return end
    local x, y = c.x, c.y
    local dx, dy = x[j + 1] - x[j], y[j + 1] - y[j]
    local mx, my = x[j] + dx / 2, y[j] + dy / 2
    if dx ~= 0 and dy ~= 0 then return mx, my, mx, my, dx, dy end
    local hx, hy = -dy * M.sideShare, dx * M.sideShare
    return mx + hx, my + hy, mx - hx, my - hy, dx, dy
end

-- (0.2.4 a8, Codex M1) A proposal: the funnel's state now, after the proposal's first side, before the middle
-- of the square after it (slot T.u) - the place the thread is found anew from when the rules are found broken
-- after it. Nothing of the thread up to here depends on an anchor at that square or after it.
-- What is kept with it (for the check when the thread is written at the point, Confirm below): the step j,
-- how many squares after it would be anchors (1: a side, then a diagonal over its end; 2: a U), the point the
-- passages share (px, py), the other end of the first side (qx, qy), and how far the funnel had looked (far):
-- a point it wrote while looking at a slot further on may depend on what lies there - the kept state holds
-- for anchors further on than that only.
local SNAP = 24
local function Propose(T, j, squares, px, py, qx, qy)
    local sv = T.sv
    -- (the list goes by the passage, forwards: one kept for this passage or one after it - before the funnel
    -- went back to a point it wrote - is let go; the funnel comes to it again and keeps it anew)
    local i = T.pc
    while i > 0 and sv[(i - 1) * SNAP + 1] > T.u do i = i - 1 end
    -- (one kept here before the funnel looked further on and came back: it holds for these squares, the new
    -- state would not - it stays)
    if i > 0 and sv[(i - 1) * SNAP + 1] == T.u and sv[(i - 1) * SNAP + 24] < T.u then
        T.pc = i
        return
    end
    while i > 0 and sv[(i - 1) * SNAP + 1] >= T.u do i = i - 1 end
    local o = i * SNAP
    T.pc = i + 1
    sv[o + 1], sv[o + 2], sv[o + 3], sv[o + 4], sv[o + 5] = T.u, T.t.n, T.ax, T.ay, T.au
    sv[o + 6], sv[o + 7], sv[o + 8], sv[o + 9], sv[o + 10], sv[o + 11] = T.lx, T.ly, T.lu, T.rx, T.ry, T.ru
    sv[o + 12], sv[o + 13], sv[o + 14], sv[o + 15], sv[o + 16], sv[o + 17] = T.en, T.gs, T.wu, T.wk, T.wt, T.sk
    sv[o + 18], sv[o + 19], sv[o + 20], sv[o + 21], sv[o + 22], sv[o + 23] = j, squares, px, py, qx, qy
    sv[o + 24] = T.far
end
-- A proposal seen while the funnel takes step j's side: kept when the funnel comes to the middle after it (the
-- funnel's start of a piece of work, FunnelSlot). Only when the squares it would make anchors are none yet.
local function Pend(T, j, squares, px, py, qx, qy)
    for q = j + 1, j + squares do
        if IsAnchor(T, q) then return end
    end
    T.pslot, T.pj, T.pq, T.ppx, T.ppy, T.pqx, T.pqy = 2 * (j + 1), j, squares, px, py, qx, qy
end
-- back to proposal i (of this stretch or one before): the funnel, the thread's points and the events as they
-- were then; the proposals after it are let go
local function Resume(T, i)
    local sv, o = T.sv, (i - 1) * SNAP
    T.pc, T.pslot = i, -1
    T.u, T.t.n, T.ax, T.ay, T.au = sv[o + 1], sv[o + 2], sv[o + 3], sv[o + 4], sv[o + 5]
    T.lx, T.ly, T.lu, T.rx, T.ry, T.ru = sv[o + 6], sv[o + 7], sv[o + 8], sv[o + 9], sv[o + 10], sv[o + 11]
    T.en, T.gs, T.wu, T.wk, T.wt, T.sk = sv[o + 12], sv[o + 13], sv[o + 14], sv[o + 15], sv[o + 16], sv[o + 17]
    T.far, T.phase = sv[o + 24], 1
end

-- (looked ahead from step j, in the funnel's piece of work for it) The thread could pass two passages
-- of the way at one point they share - and then the square between them with no length. Allowed is
-- only the L (two sides at right angles around a corner); a diagonal's corner on another passage, the
-- same side or corner passed back, three sides around one point (a U) are not (F4 §C).
-- (0.2.4 a8, Codex M1) Only where the thread's events are sure to break the rules is the square between
-- an anchor at once:
--   - a diagonal's corner and the passage after it on the same point: the thread goes through the corner
--     (an anchor), and the first point on the next passage after it is that corner - one point, a
--     corner with another passage;
--   - the same side back (A -> B -> A): the first point on it after the event on it is that event's point.
-- Where the thread may cross the passages at points apart - it can run along the first side to the point
-- (Codex' nine squares: a U in the pattern, an L in the thread) - only its events can tell: a side, then a
-- diagonal over its end; three sides around one point (a U). There only a proposal is kept, so a repair
-- need not find the stretch anew from the anchor before (the counter would rarely do for it).
local function Ahead(T, j)
    local c = T.c
    local ax, ay, bx, by, adx, ady = Ends(c, j)
    local cx, cy, dx2, dy2, cdx, cdy = Ends(c, j + 1)
    if not (ax and cx) then return end
    local px, py -- the point the two share
    if ax == cx and ay == cy or ax == dx2 and ay == dy2 then px, py = ax, ay
    elseif bx == cx and by == cy or bx == dx2 and by == dy2 then px, py = bx, by
    else return end
    local straightA, straightC = adx == 0 or ady == 0, cdx == 0 or cdy == 0
    -- (the other end of the first side: the thread may come to the point along it)
    local qx, qy = ax, ay
    if ax == px and ay == py then qx, qy = bx, by end
    if not (straightA and straightC and adx * cdx + ady * cdy == 0) then
        -- not an L: the square between them - at once after a diagonal's corner or on the same side back
        if not straightA or (straightC and adx * cdy - ady * cdx == 0) then
            -- (only while the funnel has not looked at that middle or beyond: else the points it wrote then
            -- may not be the ones it writes with the anchor - the events find it, the repair goes back far enough)
            if T.far < 2 * (j + 1) then T.prot[j + 1] = T.stamp end
            return
        end
        return Pend(T, j, 1, px, py, qx, qy)
    end
    -- an L around (px, py): and the next side around the same point too (a U)?
    local ex, ey, fx, fy, edx, edy = Ends(c, j + 2)
    if ex and (edx == 0 or edy == 0) and cdx * edx + cdy * edy == 0 and (ex == px and ey == py or fx == px and fy == py) then
        return Pend(T, j, 2, px, py, qx, qy)
    end
end

local function Fail(T, reason)
    T.state, T.reason = "failed", reason
end

-- book n pieces of work; false: the counter is spent (the thread is given up). (0.2.4 a9 R1, Codex M1) What does not
-- fit into the pieces the call has left is carried over (T.debt): the next call pays it first and does nothing else
-- for it - the counter goes up by the same in all, a call by 32 at the most
local function Book(T, n)
    if T.used + T.debt + n > T.limit then
        Fail(T, "count")
        return false
    end
    local left = T.left
    local now = n < left and n or left
    T.used, T.left, T.debt = T.used + now, left - now, T.debt + n - now
    return true
end
M.ThreadBook = Book -- (the tests: a piece that books several units at once)

local function AddPoint(T, x, y, u, anchor)
    local t = T.t
    local k = t.n + 1
    local dx, dy = x - t.x[k - 1], y - t.y[k - 1]
    t.x[k], t.y[k], t.raw[k] = x, y, t.raw[k - 1] + sqrt(dx * dx + dy * dy)
    T.vu[k], T.va[k] = u, anchor
    t.n = k
end

local function Restart(T, x, y, u)
    T.ax, T.ay, T.au = x, y, u
    T.lx, T.ly, T.lu, T.rx, T.ry, T.ru = x, y, u, x, y, u
    T.u = u + 1
end

-- A stretch begins at the anchor k (point k of the thread): the funnel from it, the events of its passages
-- from it on (0.2.4 a8: they run along with the funnel). The proposals of the stretches before stay: a
-- group of events over the border is repaired from them.
local function Begin(T, k)
    T.sk, T.phase = k, 1
    T.wu, T.wk, T.wt = T.vu[k] + 1, k, 0
end

-- the stretch up to the anchor just written is done: the rest of its events next
local function StretchDone(T)
    T.phase = 2
    if M.threadBendTest then M.threadBendTest(T) end -- (the tests: a bend moved off its square)
end

-- (0.2.4 a8) events to find now, while the stretch is not done: the thread up to its last point is final,
-- so the passages up to the one that point was written for, and the ones after it the point lies on too
-- (a corner the way turns around). A middle that is no anchor: the passage after it.
-- the slot of the next passage for the events (a middle that is no anchor: the passage after it); nil: an
-- anchor's middle (it ends the stretch: its pair when the stretch is done)
local function NextSlot(T)
    local u = T.wu
    if u % 2 == 0 then
        if IsAnchor(T, u / 2) then return nil end
        u = u + 1
    end
    return u
end
-- the passage of slot u holds the thread's last point
local function Holds(T, u)
    local ax, ay, bx, by = Ends(T.c, (u - 1) / 2)
    if not ax then return false end
    local t = T.t
    local px, py = t.x[t.n], t.y[t.n]
    if ax > bx then ax, bx = bx, ax end
    if ay > by then ay, by = by, ay end
    return px >= ax - ON_EPS and px <= bx + ON_EPS and py >= ay - ON_EPS and py <= by + ON_EPS
end
local function Pending(T)
    local u = NextSlot(T)
    if not u then return false end
    return u <= T.vu[T.t.n] or Holds(T, u)
end

-- (0.2.4 a8, Codex M1) The thread written from its point k straight to p (the point a proposal's passages
-- share; first side from p to (qx, qy), the passage of slot side): does it meet the first side only at p?
-- Yes when point k was written for a passage before the one before that side (the line from it crosses that
-- passage before p, its event lies on it) - or is the middle of the square before that side as an anchor (its
-- own event is the one before that side) - and the line does not run along the side (from its other end on).
-- Then the first point on that side after the event before is p (see Confirm).
local function OnlyAtP(T, k, px, py, qx, qy, side)
    local before = T.vu[k]
    if T.va[k] == 1 and before % 2 == 0 then before = before - 2 end
    if before >= side - 2 then
        -- (or it lies on the passage before that side, and that passage is the side across the square from it
        -- - the way goes straight through: from its event to point k the thread stays on it, 25 yd off)
        if before ~= side - 2 then return false end
        local j = (side - 1) / 2
        local _, _, _, _, dx1, dy1 = Ends(T.c, j - 1)
        local _, _, _, _, dx2, dy2 = Ends(T.c, j)
        if not (dx1 and dx2) or (dx1 ~= 0 and dy1 ~= 0) or dx1 ~= dx2 or dy1 ~= dy2 then return false end
    end
    local wx, wy = T.t.x[k] - px, T.t.y[k] - py
    qx, qy = qx - px, qy - py
    return not (wx * qy - wy * qx == 0 and wx * qx + wy * qy > 0)
end

-- a side, then a diagonal over its end (a proposal seen at step j = T.pj): decided at once when the funnel's
-- left or right side is the corner p after the side - the next slot is the corner itself (the middle between
-- is no anchor): the funnel writes p next, straight from its apex, the thread's last point. When that meets
-- the side only at p, the middle is a protective anchor now (booked; no thread found anew). true: decided.
local function Sure(T)
    local px, py = T.ppx, T.ppy
    if T.far >= T.u then return false end
    if not (T.lx == px and T.ly == py or T.rx == px and T.ry == py) then return false end
    local n = T.t.n
    if not OnlyAtP(T, n, px, py, T.pqx, T.pqy, 2 * T.pj + 1) then return false end
    if Book(T, 1) then T.prot[T.pj + 1] = T.stamp end
    return true
end

-- a U (three sides around p, seen at step j = T.pj): the two sides after the first one, taken by the funnel's
-- rule on a copy of its apex and sides (FunnelSlot below - the middle between them is no anchor). When the
-- first point the funnel would write there is p, from its side, it writes p straight from its apex, the
-- thread's last point; when that meets the first side only at p, the two middles are protective anchors now
-- (booked; no thread found anew). Another point first, or none: the proposal is kept. true: decided.
local function SureU(T)
    local px, py = T.ppx, T.ppy
    if T.far >= T.u then return false end
    local ax, ay, lx, ly, rx, ry = T.ax, T.ay, T.lx, T.ly, T.rx, T.ry
    if not (lx == px and ly == py or rx == px and ry == py) then return false end
    local c, j = T.c, T.pj
    local ex, ey
    for q = j + 1, j + 2 do
        local nlx, nly, nrx, nry = Ends(c, q)
        if not nlx then return false end
        if not ((nlx == ax and nly == ay) or (nrx == ax and nry == ay)) then
            if (rx - ax) * (nry - ay) - (ry - ay) * (nrx - ax) >= 0 then
                if (rx == ax and ry == ay) or (lx - ax) * (nry - ay) - (ly - ay) * (nrx - ax) < 0 then
                    rx, ry = nrx, nry
                else
                    ex, ey = lx, ly
                    break
                end
            end
            if (lx - ax) * (nly - ay) - (ly - ay) * (nlx - ax) <= 0 then
                if (lx == ax and ly == ay) or (rx - ax) * (nly - ay) - (ry - ay) * (nlx - ax) > 0 then
                    lx, ly = nlx, nly
                else
                    ex, ey = rx, ry
                    break
                end
            end
        end
    end
    if not (ex == px and ey == py) then return false end
    if not OnlyAtP(T, T.t.n, px, py, T.pqx, T.pqy, 2 * j + 1) then return false end
    if Book(T, 2) then T.prot[j + 1], T.prot[j + 2] = T.stamp, T.stamp end
    return true
end

-- the funnel: one slot
local function FunnelSlot(T)
    -- (0.2.4 a8) at the middle after a proposal's first side: the proposal is kept now - or, a side and then a
    -- diagonal over its end, decided at once when the funnel's side is that corner: the corner is the next
    -- slot, so the funnel writes it next, from its apex (the thread's last point), and Confirm's rule tells
    if T.pslot == T.u then
        T.pslot = -1
        local decided
        if T.pq == 1 then decided = Sure(T) else decided = SureU(T) end
        if not decided then Propose(T, T.pj, T.pq, T.ppx, T.ppy, T.pqx, T.pqy) end
        if T.state ~= "work" then return end
    end
    local u = T.u
    local what, a1, a2, a3, a4 = Slot(T, u)
    if what == 0 then
        -- (a middle that is no anchor: the step after it, in the same piece of work)
        u = u + 1
        T.u = u
        what, a1, a2, a3, a4 = Slot(T, u)
    end
    if what == -1 then return Fail(T, "step") end
    if u > T.far then T.far = u end
    if u % 2 == 1 and M.threadAhead ~= false then Ahead(T, (u - 1) / 2) end
    local ax, ay = T.ax, T.ay
    local nlx, nly, nrx, nry
    if what == 1 then
        if a1 == ax and a2 == ay then
            -- the anchor on the apex itself (a corner passed back): a stretch of no length
            AddPoint(T, a1, a2, u, 1)
            Restart(T, a1, a2, u)
            return StretchDone(T)
        end
        nlx, nly, nrx, nry = a1, a2, a1, a2
    else
        nlx, nly, nrx, nry = a1, a2, a3, a4
        if (nlx == ax and nly == ay) or (nrx == ax and nry == ay) then
            -- a side through the apex: the thread passes it there
            T.u = u + 1
            return
        end
    end
    local lx, ly, rx, ry = T.lx, T.ly, T.rx, T.ry
    -- the right side: narrower (or the same), unless it crosses the left one
    if (rx - ax) * (nry - ay) - (ry - ay) * (nrx - ax) >= 0 then
        if (rx == ax and ry == ay) or (lx - ax) * (nry - ay) - (ly - ay) * (nrx - ax) < 0 then
            T.rx, T.ry, T.ru = nrx, nry, u
            rx, ry = nrx, nry
        else
            AddPoint(T, lx, ly, T.lu, 0)
            return Restart(T, lx, ly, T.lu)
        end
    end
    -- the left side
    if (lx - ax) * (nly - ay) - (ly - ay) * (nlx - ax) <= 0 then
        if (lx == ax and ly == ay) or (rx - ax) * (nly - ay) - (ry - ay) * (nlx - ax) > 0 then
            T.lx, T.ly, T.lu = nlx, nly, u
        else
            local ru = T.ru
            local anchor = what == 1 and ru == u -- (the anchor itself: the stretch ends on it)
            AddPoint(T, rx, ry, ru, anchor and 1 or 0)
            Restart(T, rx, ry, ru)
            if anchor then return StretchDone(T) end
            return
        end
    end
    if what == 1 then
        -- the anchor is seen from the apex: the stretch ends on it
        AddPoint(T, a1, a2, u, 1)
        Restart(T, a1, a2, u)
        return StretchDone(T)
    end
    T.u = u + 1
end

-- The group of events at one point, from a to b: true when it breaks the rules
local function Broken(T, a, b)
    local g = b - a + 1
    if g < 2 then return false end
    local ek = T.ek
    if g >= 3 then return true end
    return ek[a] == 0 or ek[b] == 0 or ek[a] == ek[b]
end

-- (0.2.4 a9) jbTo: the last square to anchor when it is not the one of event b (a passage the thread missed)
-- (0.2.4 a9 R1, Codex M1) A repair goes on where it stood, a piece of work at a time: its squares made anchors one a
-- piece (phase 6), the thread's points given back one a piece (phase 7) - the same steps in the same order, the
-- same units booked; the piece that found the broken group starts it.
local RepairMarked
local function Repair(T, a, b, jbTo)
    local ja, jb = floor(T.eu[a] / 2), jbTo or floor(T.eu[b] / 2)
    T.rja, T.rj, T.rjb, T.radd, T.phase = ja, ja + 1, jb, 0, 6
    if ja + 1 > jb then return RepairMarked(T) end
end
-- (phase 6) one square of the repair made an anchor (the loop booked its unit)
local function RepairMark(T)
    local j = T.rj
    local anchor = M.threadAnchorTest or IsAnchor -- (the tests: a square taken for an anchor already)
    if not anchor(T, j) then
        T.prot[j] = T.stamp
        T.radd = T.radd + 1
    end
    T.work = T.work + 1
    if j < T.rjb then
        T.rj = j + 1
        return
    end
    return RepairMarked(T)
end
-- back to the last anchor of the thread before the first new one (point k); its events and the ones before stay
local function RepairBack(T, k)
    local t, vu = T.t, T.vu
    t.n = k
    local e, eu = T.en, T.eu
    while e > 1 and eu[e] > vu[k] do e = e - 1 end
    T.en = e
    local es, ek, gs = T.es, T.ek, e
    while gs > 1 and ek[gs] ~= 3 and ek[gs - 1] ~= 3 and es[e] - es[gs - 1] <= THREAD_TOL do gs = gs - 1 end
    T.gs = gs
    Restart(T, t.x[k], t.y[k], vu[k])
    Begin(T, k)
    T.far = vu[k] -- (the thread up to the anchor holds whatever lies beyond it)
end
RepairMarked = function(T)
    -- (none new: the same would be found again - the centre line stays)
    if T.radd == 0 then return Fail(T, "repair") end
    T.repairs = T.repairs + 1
    local first = 2 * (T.rja + 1)
    local t, vu, va = T.t, T.vu, T.va
    -- (0.2.4 a8, Codex M1) the last proposal kept before the passage into the first new anchor's square:
    -- the thread anew from there (the proposals after it are let go, each looked at is booked, so are the
    -- points given back). Nothing before that passage depends on the new anchors.
    local sv = T.sv
    for i = T.pc, 1, -1 do
        local o = (i - 1) * SNAP
        if sv[o + 24] < first then
            if not Book(T, T.pc - i + t.n - sv[o + 2]) then return end
            return Resume(T, i)
        end
    end
    if not Book(T, T.pc) then return end
    T.pc = 0 -- (all of them after it)
    local k = t.n
    if k > 2 and not (va[k] == 1 and vu[k] < first) then
        T.rk, T.rfirst, T.phase = k, first, 7
        return
    end
    return RepairBack(T, k)
end
-- (phase 7) one point of the thread given back (the loop booked its unit)
local function RepairWalk(T)
    local k = T.rk - 1
    T.work = T.work + 1
    if k > 2 and not (T.va[k] == 1 and T.vu[k] < T.rfirst) then
        T.rk = k
        return
    end
    return RepairBack(T, k)
end

-- (0.2.4 a8, Codex M1) The thread has just been written at a point p: is it the point a proposal's passages
-- share? Then their events may be known now. The point before p written for a passage before the one before
-- the proposal's first side (slot < 2j - 1): the straight line from it to p crosses that passage before (its
-- event lies on it) and, not running along the first side (from that side's other end on), meets the first
-- side only at p - the first point on it after the event before is p; p lies on the passages after it, so
-- their first points after it are p as well: the group of events at p holds a diagonal's corner and another
-- passage, or three sides - the rules are broken, as the events would find. The squares become protective
-- anchors and the thread is found anew from the proposal (the events of the passages before it on the way to
-- p are not worked out for nothing). Running along the first side, the thread crosses it before p, and the
-- point before p written later may lie beyond the first side: no anchor here - the events decide, as they do
-- everywhere. (Looking is part of the piece of work that wrote p: the proposals since the passage two before
-- p's, a few; the anchors and the points given back are booked.) true: repaired, or given up.
local function Confirm(T)
    local t = T.t
    local n = t.n
    local px, py, top = t.x[n], t.y[n], T.vu[n]
    local sv = T.sv
    for i = T.pc, 1, -1 do
        local o = (i - 1) * SNAP
        local su = sv[o + 1]
        -- (p is an end of the passages of a proposal at most two passages before the one it was written for;
        -- the proposal's first side is the passage before the slot it was kept at)
        local side = su - 1
        if side < top - 4 then break end
        if side <= top and sv[o + 20] == px and sv[o + 21] == py then
            if OnlyAtP(T, n - 1, px, py, sv[o + 22], sv[o + 23], side) then
                -- (a square between the passages that is an anchor already puts its middle's event between
                -- them: they are not crossed at one point - the events decide)
                local j, squares = sv[o + 18], sv[o + 19]
                local anchor = M.threadAnchorTest or IsAnchor
                local free = true
                for q = j + 1, j + squares do
                    if anchor(T, q) then free = false end
                end
                if free and sv[o + 24] < 2 * (j + 1) then
                    if not Book(T, squares + n - sv[o + 2]) then return true end
                    for q = j + 1, j + squares do T.prot[q] = T.stamp end
                    T.repairs = T.repairs + 1
                    Resume(T, i)
                    return true
                end
            end
        end
    end
    return false
end

-- an event; the group before it is checked when it is closed by one further on
local function Event(T, x, y, u, kind, r, s)
    local e = T.en + 1
    local es = T.es
    if e > 1 then
        local before = es[e - 1]
        if s < before - THREAD_TOL then return Fail(T, "order") end
        -- (F4 §F: the same r with another s cannot be mapped; the pairs never fall - a crossing found a
        -- rounding before the one before, at one point, is taken at it)
        if r <= T.er[e - 1] and s - before > THREAD_TOL then return Fail(T, "pairs") end
        if s < before then s = before end
    end
    es[e], T.er[e], T.ex[e], T.ey[e], T.eu[e], T.ek[e] = s, r, x, y, u, kind
    T.en = e
    local gs = T.gs
    if kind == 3 or s - es[gs] > THREAD_TOL or T.ek[gs] == 3 then
        if Broken(T, gs, e - 1) then
            -- (the event that closed the group goes again: it is found anew with the thread)
            T.en = e - 1
            return Repair(T, gs, e - 1)
        end
        T.gs = e
    end
end

-- (0.2.4 a7, S1.1 B5, F4 §E: the guard) The line from the event before to the point (kb, tb) lies in the
-- square of middle j (closed, THREAD_TOL): the event before, the points of the thread between and the
-- point itself - the square is convex, so the pieces between lie in it too. Every piece of the thread
-- between two events, anchors, its start and end belongs to one square of the way this way.
local function Within(T, j, kb, tb)
    local c, t = T.c, T.t
    local x0, x1 = c.x[j] - HALF - THREAD_TOL, c.x[j] + HALF + THREAD_TOL
    local y0, y1 = c.y[j] - HALF - THREAD_TOL, c.y[j] + HALF + THREAD_TOL
    local e = T.en
    local px, py = T.ex[e], T.ey[e]
    if px < x0 or px > x1 or py < y0 or py > y1 then return false end
    local tx, ty = t.x, t.y
    for k = T.wk + 1, kb do
        px, py = tx[k], ty[k]
        if px < x0 or px > x1 or py < y0 or py > y1 then return false end
    end
    if kb < t.n then
        px, py = tx[kb] + tb * (tx[kb + 1] - tx[kb]), ty[kb] + tb * (ty[kb + 1] - ty[kb])
        if px < x0 or px > x1 or py < y0 or py > y1 then return false end
    end
    return true
end

-- (0.2.4 a8, Codex M2, F4 §E) A guessed edge (CON, GREV) is the straight stretch between its middles, every
-- piece of it: the line from the event before to the point (kb, tb) - the event, the thread's points between
-- and the point - lies on the edge from middle j to middle j + 1, forwards (within THREAD_TOL), so a bend in
-- the right square before or after the crossing gives the thread up too. No table, no function made.
local function OnLine(ax, ay, dx, dy, len, px, py, last)
    local qx, qy = px - ax, py - ay
    local along, off = qx * dx + qy * dy, qx * dy - qy * dx
    if off > THREAD_TOL or off < -THREAD_TOL or along < last - THREAD_TOL or along > len + THREAD_TOL then return nil end
    if along > last then return along end
    return last
end
local function OnEdge(T, j, kb, tb)
    local c, t = T.c, T.t
    local ax, ay = c.x[j], c.y[j]
    local dx, dy = c.x[j + 1] - ax, c.y[j + 1] - ay
    local len = sqrt(dx * dx + dy * dy)
    if len <= 0 then return false end
    dx, dy = dx / len, dy / len
    local e = T.en
    local last = OnLine(ax, ay, dx, dy, len, T.ex[e], T.ey[e], 0)
    if not last then return false end
    local tx, ty = t.x, t.y
    for k = T.wk + 1, kb do
        last = OnLine(ax, ay, dx, dy, len, tx[k], ty[k], last)
        if not last then return false end
    end
    if kb < t.n then
        last = OnLine(ax, ay, dx, dy, len, tx[kb] + tb * (tx[kb + 1] - tx[kb]), ty[kb] + tb * (ty[kb + 1] - ty[kb]), last)
        if not last then return false end
    end
    return true
end

-- t from lo to hi of p + t d inside [b0, b1]
local function Clip(p, d, b0, b1, lo, hi)
    if d == 0 then
        if p < b0 or p > b1 then return 1, 0 end
        return lo, hi
    end
    local t1, t2 = (b0 - p) / d, (b1 - p) / d
    if t1 > t2 then t1, t2 = t2, t1 end
    if t1 > lo then lo = t1 end
    if t2 < hi then hi = t2 end
    return lo, hi
end

-- (0.2.4 a8) The group of events at the thread's last point, when the next passage does not hold that point:
-- it is whole (the next crossing lies a square's side on at least - the thread's points on passages are
-- the squares' corners), so it is checked now, as the next event would check it; true: it broke the rules
-- (repaired, or given up)
local function CheckLast(T)
    local gs, en = T.gs, T.en
    if en <= gs or T.ek[gs] == 3 then return false end
    local t = T.t
    local off = T.es[en] - t.raw[t.n]
    if off > THREAD_TOL or off < -THREAD_TOL or not Broken(T, gs, en) then return false end
    Repair(T, gs, en)
    return true
end

-- the stretch is checked (its last event written): the next one, or the end. (0.2.4 a8) The events found
-- while the stretch is not done (phase 4): back to the funnel when there are none to find now.
local function StretchChecked(T)
    if T.state ~= "work" then return end
    if T.phase == 4 then
        if Pending(T) then return end
        T.phase = 1
        CheckLast(T)
        return
    end
    if T.phase ~= 2 then return end
    local t = T.t
    if T.wu <= T.vu[t.n] then return end
    -- (the anchor that ends it may be a diagonal's corner with events of passages before it at it)
    local u = NextSlot(T)
    if not (u and Holds(T, u)) and CheckLast(T) then return end
    if T.vu[t.n] >= 2 * (T.c.n - 1) then
        T.phase, T.fk = 3, 0
    else
        Begin(T, t.n)
    end
end

-- the events of the stretch: one slot (phase 2: the stretch is done, up to its anchor; phase 4: the passages
-- before the passage of the thread's last point)
local function EventSlot(T)
    local t, c = T.t, T.c
    local ke = t.n
    local u = T.wu
    local what, a1, a2, a3, a4 = Slot(T, u)
    if what == 0 then
        -- (a middle that is no anchor: the step after it, in the same piece of work)
        u = u + 1
        T.wu = u
        what, a1, a2, a3, a4 = Slot(T, u)
    end
    if what == -1 then return Fail(T, "step") end
    local j = floor(u / 2)
    if u % 2 == 0 then
        -- the anchor's middle that ends the stretch: its pair (after a guessed edge into it: on that edge)
        if not Within(T, j, ke, 0) then return Fail(T, "guard") end
        if Fixed(c.kind[j]) and not OnEdge(T, j - 1, ke, 0) then return Fail(T, "guard") end
        T.wu, T.wk, T.wt = u + 1, ke, 0
        Event(T, t.x[ke], t.y[ke], u, 3, c.raw[j], t.raw[ke])
        return StretchChecked(T)
    end
    local x0, x1, y0, y1, kind
    if what == 1 then
        x0, x1, y0, y1, kind = a1, a1, a2, a2, 0
    else
        x0, x1, y0, y1 = a1, a3, a2, a4
        if x0 > x1 then x0, x1 = x1, x0 end
        if y0 > y1 then y0, y1 = y1, y0 end
        kind = x0 == x1 and 1 or 2
    end
    -- the first point of the thread on the passage from the event before
    local tx, ty, cum = t.x, t.y, t.raw
    local k, lo0 = T.wk, T.wt
    while true do
        if k >= ke then
            -- (0.2.4 a8: the stretch not done yet - the crossing lies beyond the thread written so far)
            if T.phase == 4 then
                T.phase = 1
                return
            end
            -- (0.2.4 a9, part 4) the thread written never crosses this passage (the funnel went past it: with the
            -- sides cut by the margin, a way round a corner point and back out over it): the squares from the
            -- last event's to the one beyond this passage become protective anchors, the thread is found anew
            if T.en >= 1 then return Repair(T, T.en, T.en, j + 1) end
            return Fail(T, "event")
        end
        local vx, vy = tx[k], ty[k]
        local dx, dy = tx[k + 1] - vx, ty[k + 1] - vy
        local lo, hi = Clip(vx, dx, x0 - ON_EPS, x1 + ON_EPS, lo0, 1)
        if lo <= hi then lo, hi = Clip(vy, dy, y0 - ON_EPS, y1 + ON_EPS, lo, hi) end
        if lo <= hi then
            -- (the crossing itself, not where the line comes within ON_EPS of the passage)
            if kind == 1 then
                if dx ~= 0 then lo = (x0 - vx) / dx else lo = Clip(vy, dy, y0, y1, lo0, 1) end
            elseif kind == 2 then
                if dy ~= 0 then lo = (y0 - vy) / dy else lo = Clip(vx, dx, x0, x1, lo0, 1) end
            elseif vx == x0 and vy == y0 then
                lo = lo0
            elseif tx[k + 1] == x0 and ty[k + 1] == y0 then
                lo = 1
            end
            if lo < lo0 then lo = lo0 elseif lo > 1 then lo = 1 end
            -- (the guard: from the event before to this crossing inside square j; a guessed edge crossed
            -- at the middle of its side or at its corner - the straight stretch between its middles)
            if not Within(T, j, k, lo) then return Fail(T, "guard") end
            if Fixed(c.kind[j + 1]) and not OnEdge(T, j, k, lo) then return Fail(T, "guard") end
            if Fixed(c.kind[j + 1]) then
                local mx, my = (c.x[j] + c.x[j + 1]) / 2, (c.y[j] + c.y[j + 1]) / 2
                local qx, qy = vx + lo * dx - mx, vy + lo * dy - my
                if qx * qx + qy * qy > THREAD_TOL * THREAD_TOL then return Fail(T, "guard") end
            end
            T.wk, T.wt, T.wu = k, lo, u + 1
            Event(T, vx + lo * dx, vy + lo * dy, u, kind, (c.raw[j] + c.raw[j + 1]) / 2, cum[k] + lo * (cum[k + 1] - cum[k]))
            if T.state == "work" and T.phase == 2 and u + 1 == T.vu[ke] and (u + 1) % 2 == 0 then
                -- (the anchor's middle that ends the stretch right after: its pair in the same piece of work)
                if not Within(T, j + 1, ke, 0) then return Fail(T, "guard") end
                if Fixed(c.kind[j + 1]) and not OnEdge(T, j, ke, 0) then return Fail(T, "guard") end
                T.wu, T.wk, T.wt = u + 2, ke, 0
                Event(T, t.x[ke], t.y[ke], u + 1, 3, c.raw[j + 1], t.raw[ke])
            end
            return StretchChecked(T)
        end
        -- (going on along the thread to the passage belongs to its check: bounded by the thread's
        -- points, each booked once when it is written)
        k, lo0 = k + 1, 0
    end
end

---------------------------------------------------------------------------
-- (0.2.4 a9, F4.5 §4, F4.6 §3) Arcs. The thread checked, its corners drawn round: at every point drawn where it
-- turns by 10 degrees or more - not at a diagonal's corner, not at a CON edge's middle, not at you, the first and
-- the last square's middle or the node - the corner is replaced by a circular arc that touches both stretches:
-- the radius as large as it may be up to 12 yd, the touching points no further from the corner than half the
-- shorter stretch, and the arc no further from the corner than the check margin (4 yd). Drawn as its two
-- touching points and 3 points between them (4 chords).
--   The finished drawing is checked arc by arc (the straight bits between are the thread's, checked by the
--   events): from its first touching point, in the square the thread is in there, each chord is cut at the
--   passages the thread crosses between the touching points, in their order - a side crossed inside the side
--   cut by the check margin, a diagonal's corner exactly at its point - and each piece between two cuts has both
--   ends in one square of the way (closed, THREAD_TOL; the square is convex, so the piece lies in it). An arc
--   that does not hold: that corner stays sharp (counted), the rest keeps its arcs (F4.6 §3: the one exception
--   to "never a corner", a single one at a tight place).
--   The finished drawing is T.f; one corner a piece of work, booked like the rest; nothing is made: the lists
--   are written over.
---------------------------------------------------------------------------
local cos, sin, abs = math.cos, math.sin, math.abs
local ARC_MIN = math.rad(10)   -- a turn smaller than this stays (F4.5 §4)
local ARC_MAX = math.rad(179)  -- (a turn back on itself: no circle touches both)
local ARC_RADIUS = 12          -- yards at the most
M.threadArcs = true            -- (the tests, the picture of a8 beside a9: false, no arcs)

-- the square j of the way holds (x, y), closed, within THREAD_TOL
local function InSquare(c, j, x, y)
    local cx, cy = c.x[j], c.y[j]
    return x >= cx - HALF - THREAD_TOL and x <= cx + HALF + THREAD_TOL and y >= cy - HALF - THREAD_TOL and y <= cy + HALF + THREAD_TOL
end

-- Where the chord from (px, py) to (qx, qy), from its share lo on, crosses the passage of step j (between the
-- squares j and j + 1): its share; nil: it does not; false: it crosses the side's line outside the side cut by
-- the check margin (but on the side).
local function CrossAt(c, j, px, py, qx, qy, lo)
    local x, y = c.x, c.y
    local dx, dy = x[j + 1] - x[j], y[j + 1] - y[j]
    local mx, my = x[j] + dx / 2, y[j] + dy / 2
    local vx, vy = qx - px, qy - py
    if dx ~= 0 and dy ~= 0 then
        -- a diagonal's corner: only exactly through its point
        local len2 = vx * vx + vy * vy
        if len2 <= 0 then return end
        local t = ((mx - px) * vx + (my - py) * vy) / len2
        if t < lo - 1e-9 or t > 1 + 1e-9 then return end
        local ex, ey = px + t * vx - mx, py + t * vy - my
        if ex * ex + ey * ey > 1e-12 then return end
        return t
    end
    local reach = HALF - CHECK_MARGIN
    local t
    if dx ~= 0 then
        -- a side across x (the line x = mx)
        if vx == 0 then return end
        t = (mx - px) / vx
        if t < lo - 1e-9 or t > 1 + 1e-9 then return end
        local cy = py + t * vy
        if cy < my - HALF - THREAD_TOL or cy > my + HALF + THREAD_TOL then return end
        if cy < my - reach - 1e-9 or cy > my + reach + 1e-9 then return false end
    else
        if vy == 0 then return end
        t = (my - py) / vy
        if t < lo - 1e-9 or t > 1 + 1e-9 then return end
        local cx = px + t * vx
        if cx < mx - HALF - THREAD_TOL or cx > mx + HALF + THREAD_TOL then return end
        if cx < mx - reach - 1e-9 or cx > mx + reach + 1e-9 then return false end
    end
    if t < lo then t = lo elseif t > 1 then t = 1 end
    return t
end

-- The check of an arc (T.qx, T.qy 1..5) from square j: the passages of the events from T.ae on up to the old
-- yards sb (the ones the thread crosses between the touching points), in their order. base: the drawing's yards
-- at the first touching point; the crossings' yards into T.fs (1..). true when the arc holds.
local function ArcHolds(T, j, sb, base)
    local c = T.c
    local qx, qy, fs = T.qx, T.qy, T.fs
    local es, eu, ek, en = T.es, T.eu, T.ek, T.en
    local e = T.ae
    if not InSquare(c, j, qx[1], qy[1]) then return false end
    local nf, along = 0, base
    for h = 1, 4 do
        local p1x, p1y, p2x, p2y = qx[h], qy[h], qx[h + 1], qy[h + 1]
        local len = sqrt((p2x - p1x) ^ 2 + (p2y - p1y) ^ 2)
        local lo = 0
        while true do
            -- the next event in the arc: a passage (its crossing); an anchor's middle (the corner) is passed
            while e <= en and es[e] <= sb and ek[e] == 3 do e = e + 1 end
            if not (e <= en and es[e] <= sb) then break end
            local pj = (eu[e] - 1) / 2
            if pj ~= j then return false end
            local tc = CrossAt(c, pj, p1x, p1y, p2x, p2y, lo)
            if tc == false then return false end
            if not tc then break end
            nf = nf + 1
            -- (0.2.4 a9 R1, Codex N2) and the point where the chord crosses it
            fs[nf], T.fx[nf], T.fy[nf] = along + tc * len, p1x + tc * (p2x - p1x), p1y + tc * (p2y - p1y)
            lo, j, e = tc, pj + 1, e + 1
        end
        if not InSquare(c, j, p2x, p2y) then return false end
        along = along + len
    end
    -- every passage between the touching points crossed?
    while e <= en and es[e] <= sb and ek[e] == 3 do e = e + 1 end
    return not (e <= en and es[e] <= sb)
end
M.ArcHolds = ArcHolds

-- (the arc's points, worked out into T.qx, T.qy 1..5: the touching points and the 3 between)
local function ArcPoints(T, vx, vy, ux, uy, wx, wy, th, R, tl)
    local qx, qy = T.qx, T.qy
    local ax, ay = vx - tl * ux, vy - tl * uy
    local sgn = (ux * wy - uy * wx) > 0 and 1 or -1
    local ox, oy = ax - sgn * R * uy, ay + sgn * R * ux
    local rx, ry = ax - ox, ay - oy
    qx[1], qy[1] = ax, ay
    for i = 1, 3 do
        local a = sgn * th * i / 4
        local ca, sa = cos(a), sin(a)
        qx[i + 1], qy[i + 1] = ox + rx * ca - ry * sa, oy + rx * sa + ry * ca
    end
    qx[5], qy[5] = vx + tl * wx, vy + tl * wy
end

-- write a point of the finished drawing (its yards along it in raw and dcum; it is drawn whole: dk[k] = k)
local function FPoint(F, x, y)
    local m = F.n
    local s = 0
    if m > 0 then
        local dx, dy = x - F.x[m], y - F.y[m]
        s = F.raw[m] + sqrt(dx * dx + dy * dy)
    end
    m = m + 1
    F.x[m], F.y[m], F.raw[m], F.dk[m], F.dcum[m] = x, y, s, m, s
    -- (the world places' lists get their length here, as the thread's do in FinishPoint - not while you ride)
    F.bx[m], F.by[m], F.cv[m] = 0, 0, -1
    F.n, F.dn = m, m
end

-- the square of the way the thread is in just after the last event passed (all events up to the arc's first
-- touching point are): after a passage the square beyond it, at an anchor's middle its square
local function SquareAt(T)
    local e = T.ae - 1
    if e < 1 then return 2 end
    local u = T.eu[e]
    if T.ek[e] == 3 then return floor(u / 2) end
    return (u - 1) / 2 + 1
end

local function ArcBegin(T)
    local F, t = T.f, T.t
    F.n, F.dn = 0, 0
    T.ai, T.ad, T.ae, T.arcs, T.sharp, T.tries, T.ast = 2, 0, 1, 0, 0, 0, 0
    FPoint(F, t.x[t.dk[1]], t.y[t.dk[1]])
    T.phase = 5
end

-- can the drawn point (thread point k) be drawn round at all (F4.5 §4)?
local function Roundable(T, k)
    local u, c = T.vu[k], T.c
    if u <= 4 or u >= 2 * (c.n - 1) then return false end -- (you, the first square's middle; the last one's, the node)
    local j = floor(u / 2)
    if u % 2 == 1 then
        local dx, dy = c.x[j + 1] - c.x[j], c.y[j + 1] - c.y[j]
        return dx == 0 or dy == 0 -- (a diagonal's corner stays a point)
    end
    return not (Fixed(c.kind[j]) or Fixed(c.kind[j + 1])) -- (a CON edge's middle stays)
end

-- One piece of the arcs' work (0.2.4 a9 R1, Codex M1: where it stood, one piece a call of the loop - before, a corner
-- moved all the pairs before it, wrote its five points and its arc's pairs at once, the end all the pairs left).
-- The stages (T.ast):
--   0  the next corner (or the end): decided - one unit booked, as a9 booked a corner
--   1  the pairs up to the old yards T.apto (inclusive): (0.2.4 a9, F4.6 §4) moved by what the arcs before them made
--      the drawing shorter - r stays, s is the yards along the drawing; one a piece, then stage T.anext
--   2  the points T.aph .. T.apn of T.qx, T.qy written, one a piece, then stage T.athen
--   3  the arc checked (the pairs up to its first touching point are passed): it holds - its five points, then its
--      pairs; it does not - that corner stays sharp
--   4  the pairs in the arc from the finished drawing, one a piece: a passage's s is where its chord crosses it
--      (ArcHolds wrote them in order); an anchor's middle drawn round maps to the arc's middle point. (Codex N2) The
--      event's point becomes that point of the drawing too (the thread's crossing before).
--   6  the end: the last point, the finished drawing's own numbers
-- A piece moves one pair, writes one point or checks one arc (T.work counts them); a stage with nothing to do
-- goes on to the next in the same piece. The same steps in the same order as a9: the same drawing.
local function ArcStep(T)
    local st = T.ast
    if st == 1 then
        local e = T.ae
        if e <= T.en and T.es[e] <= T.apto then
            T.es[e] = T.es[e] - T.ad
            T.ae = e + 1
            T.left, T.work, T.free = T.left - 1, T.work + 1, T.free + 1
            return
        end
        st = T.anext
        T.ast = st
    end
    if st == 2 then
        local h = T.aph
        FPoint(T.f, T.qx[h], T.qy[h])
        T.left, T.work, T.free = T.left - 1, T.work + 1, T.free + 1
        if h < T.apn then T.aph = h + 1 else T.ast = T.athen end
        return
    end
    if st == 3 then
        local F = T.f
        local dx0, dy0 = T.qx[1] - F.x[F.n], T.qy[1] - F.y[F.n]
        T.left, T.work, T.free = T.left - 1, T.work + 1, T.free + 1
        if not ArcHolds(T, SquareAt(T), T.asb, F.raw[F.n] + sqrt(dx0 * dx0 + dy0 * dy0)) then
            -- that corner stays sharp: the pairs up to it, then its point
            T.sharp = T.sharp + 1
            T.qx[6], T.qy[6] = T.avx, T.avy
            T.apto, T.anext, T.aph, T.apn, T.athen, T.ast = T.asv, 2, 6, 6, 0, 1
            return
        end
        T.aph, T.apn, T.athen, T.ast, T.an2 = 1, 5, 4, 2, 0
        return
    end
    if st == 4 then
        local e = T.ae
        if e <= T.en and T.es[e] <= T.asb then
            -- (0.2.4 a9 R1, Codex N2) its point too: the drawing's crossing, the arc's middle point
            if T.ek[e] == 3 then
                local F = T.f
                local m = F.n - 2
                T.es[e], T.ex[e], T.ey[e] = F.raw[m], F.x[m], F.y[m]
            else
                local n2 = T.an2 + 1
                T.an2, T.es[e], T.ex[e], T.ey[e] = n2, T.fs[n2], T.fx[n2], T.fy[n2]
            end
            T.ae = e + 1
            T.left, T.work, T.free = T.left - 1, T.work + 1, T.free + 1
            return
        end
        local F = T.f
        T.arcs = T.arcs + 1
        T.ad = T.ad + (T.asb - T.asa) - (F.raw[F.n] - F.raw[F.n - 4])
        T.ast = 0
    end
    local t, F = T.t, T.f
    if T.ast == 6 then
        local dn = t.dn
        FPoint(F, t.x[t.dk[dn]], t.y[t.dk[dn]])
        T.left, T.work, T.free = T.left - 1, T.work + 1, T.free + 1
        F.len, F.tail, F.head = F.raw[F.n], t.tail, t.head
        F.conv, F.map, F.w, F.h = t.conv, t.map, t.w, t.h
        F.pwx, F.pwy, F.twx, F.twy = t.pwx, t.pwy, t.twx, t.twy
        F.stamp = F.stamp + 1
        local v = F.view
        v.n, v.len, v.tail = F.n, F.len, F.tail
        T.state = "done"
        return
    end
    -- (stage 0) the next corner, or the end: one unit, as a9
    if not Book(T, 1) then return end
    local dk, i, dn = t.dk, T.ai, t.dn
    local x, y = t.x, t.y
    if i >= dn then
        T.apto, T.anext, T.ast = huge, 6, 1
        return
    end
    T.ai = i + 1
    local k = dk[i]
    local vx, vy = x[k], y[k]
    local sv = t.dcum[i]
    local px, py, qx, qy = x[dk[i - 1]], y[dk[i - 1]], x[dk[i + 1]], y[dk[i + 1]]
    local ax, ay, bx, by = vx - px, vy - py, qx - vx, qy - vy
    local la, lb = sqrt(ax * ax + ay * ay), sqrt(bx * bx + by * by)
    local th = 0
    if la > 0 and lb > 0 then
        ax, ay, bx, by = ax / la, ay / la, bx / lb, by / lb
        th = math.atan2(abs(ax * by - ay * bx), ax * bx + ay * by)
    end
    if not (M.threadArcs and th >= ARC_MIN and th <= ARC_MAX and Roundable(T, k)) then
        -- sharp: the pairs up to it, then its point
        T.qx[6], T.qy[6] = vx, vy
        T.apto, T.anext, T.aph, T.apn, T.athen, T.ast = sv, 2, 6, 6, 0, 1
        return
    end
    T.tries = T.tries + 1 -- (a corner to round)
    local half = th / 2
    local R = ARC_RADIUS
    local r2 = (la < lb and la or lb) / 2 / math.tan(half)
    if r2 < R then R = r2 end
    local r3 = CHECK_MARGIN / (1 / cos(half) - 1)
    if r3 < R then R = r3 end
    local tl = R * math.tan(half)
    ArcPoints(T, vx, vy, ax, ay, bx, by, th, R, tl)
    -- the pairs up to its first touching point, then the check
    T.asv, T.asa, T.asb, T.avx, T.avy = sv, sv - tl, sv + tl, vx, vy
    T.apto, T.anext, T.ast = sv - tl, 3, 1
end

-- the end: the node, then the points drawn (one a piece)
local function FinishPoint(T)
    local t, c = T.t, T.c
    if T.fk == 0 then
        -- (the node, and the first point drawn, in the same piece of work as the second point)
        AddPoint(T, c.x[c.n], c.y[c.n], 2 * c.n, 1)
        t.dn, t.dk[1], t.dcum[1] = 1, 1, 0
        t.bx[1], t.by[1], t.cv[1] = 0, 0, -1
        T.fk = 2
    end
    local k, n = T.fk, t.n
    -- (S1.1 B5: the world places' lists get their length here, a point at a time - not while you ride,
    -- when a reader asks for a point further on; the centre line's get it in the way back, phase back)
    t.bx[k], t.by[k], t.cv[k] = 0, 0, -1
    local x, y, dk, dn = t.x, t.y, t.dk, t.dn
    if k < n then
        -- drawn unless on the point drawn before it or on the next one, or (no anchor) on the straight
        -- line between them, between them (F3 §3.6, F4 §F: a turn back stays)
        local p = dk[dn]
        local ax, ay = x[k] - x[p], y[k] - y[p]
        local dx, dy = x[k + 1] - x[k], y[k + 1] - y[k]
        if not (ax * ax + ay * ay < 1e-6 or dx * dx + dy * dy < 1e-6 or (T.va[k] ~= 1 and ax * dy - ay * dx == 0 and ax * dx + ay * dy > 0)) then
            dn = dn + 1
            dk[dn], t.dcum[dn] = k, t.raw[k]
            t.dn = dn
        end
        T.fk = k + 1
        return
    end
    dn = dn + 1
    dk[dn], t.dcum[dn], t.dn = n, t.raw[n], dn
    t.len, t.tail, t.head = t.raw[n], c.tail, c.head
    t.conv, t.map, t.w, t.h = c.conv, c.map, c.w, c.h
    t.pwx, t.pwy, t.twx, t.twy = c.pwx, c.pwy, c.twx, c.twy
    t.stamp = t.stamp + 1 -- (a new line: no world place put in before counts)
    local v = t.view
    v.n, v.len, v.tail = dn, t.len, t.tail
    ArcBegin(T)
end

-- A thread for the centre line c (of the way generation gen). In pieces of work: ThreadStep(T, budget)
-- until T.state is "done" (T.t is the thread) or "failed" (T.reason; the centre line stays).
function M.ThreadStart(T, c, gen)
    T.c, T.gen = c, gen
    T.stamp = T.stamp + 1
    T.used, T.repairs, T.reason, T.state = 0, 0, nil, "work"
    T.debt, T.work, T.free = 0, 0, 0 -- (0.2.4 a9 R1)
    local n = c.n
    -- (0.2.4 a9, F4.3 §2, F4.4 §2) the whole budget: 16 times the passages (M.threadFactor: the tests, another one)
    T.limit = (M.threadFactor or 16) * (n - 3)
    T.en, T.gs, T.pc, T.pslot, T.far = 0, 1, 0, -1, 4
    if n < 4 then return Fail(T, "short") end -- (one square: nothing to pull tight)
    local t = T.t
    -- you and the first square's middle: the bit from you stays straight
    t.n = 1
    t.x[1], t.y[1], t.raw[1] = c.x[1], c.y[1], 0
    T.vu[1], T.va[1] = 2, 1
    AddPoint(T, c.x[2], c.y[2], 4, 1)
    Event(T, c.x[2], c.y[2], 4, 3, c.raw[2], t.raw[2])
    Restart(T, c.x[2], c.y[2], 4)
    Begin(T, 2)
end

-- (0.2.4 a9, F4.4 §2, order point 2) A call does `budget` pieces of work at the most and never more than 32, whatever
-- it is asked for. A unit is what the counter books - a passage the funnel or the events take, a point written or
-- given back, an anchor made, a corner decided. (0.2.4 a9 R1, Codex M1) Every unit booked is a piece of the call's
-- 32: units a piece books past them (a protective anchor's points given back) are carried over and paid first by
-- the next call, doing nothing else; a repair goes on where it stood, a square or a point a piece. The arcs' pairs,
-- points and checks are pieces too, booked on the counter as a9 booked them (a unit a corner): so the counter, and
-- with it every thread given up or not, is a9's. The call returns its pieces (the counter went up by no more).
local CALL_UNITS = 32
M.threadCall = CALL_UNITS
function M.ThreadStep(T, budget)
    local cap = M.threadCall
    if budget > cap then budget = cap end
    T.left = budget
    while T.left > 0 and T.state == "work" do
        if T.debt > 0 then
            -- (units booked past the call before: paid first, no work done for them now)
            local pay = T.debt < T.left and T.debt or T.left
            T.used, T.debt, T.left = T.used + pay, T.debt - pay, T.left - pay
        elseif T.phase == 5 then
            ArcStep(T)
        else
            if not Book(T, 1) then break end
            local phase = T.phase
            if phase == 1 then
                local n = T.t.n
                FunnelSlot(T)
                -- (0.2.4 a8, Codex M1) a point of the thread written: a proposal at it is confirmed or not; inside
                -- the stretch, the events of the passages before it now (a broken group is repaired near it)
                if T.state == "work" and T.t.n > n and not Confirm(T) and T.phase == 1 and Pending(T) then T.phase = 4 end
            elseif phase == 2 or phase == 4 then
                EventSlot(T)
            elseif phase == 6 then
                RepairMark(T)
            elseif phase == 7 then
                RepairWalk(T)
            else
                FinishPoint(T)
            end
        end
    end
    local done = budget - T.left
    if T.state ~= "work" and T.debt > 0 then
        -- (the thread is over: what it still owed is booked - no call works for it)
        T.used, T.debt = T.used + T.debt, 0
    end
    T.left = 0
    return done
end

-- (the tests) in one go
function M.Thread(T, c, gen)
    M.ThreadStart(T, c, gen or 0)
    while T.state == "work" do M.ThreadStep(T, huge) end
    return T.state, T.reason
end
M.THREAD_TOL = THREAD_TOL

ns.WaysCore = M

---------------------------------------------------------------------------
-- The navigation of a farm run (W3)
--
--   One state per run (`nav`), made when the run needs it and gone with it.
--   ONE place asks for a way: the run's head tick (Route.lua UpdateHead, ten
--   times a second) through ns.WaysTick. The line and the arrow only read.
--   A way is asked for when a run gets a node, when the net is new, when you
--   leave the way shown - and, while none is shown, whenever you are a
--   square's length (25 yd) from where you asked last.
--   A way is only ever shown for the context it was asked in. A request
--   carries a mark: the run (a number that counts at every start and stop),
--   the node AND its coordinates, the zone and the instance, the net it was
--   searched in, and the square you were in. A result whose mark is not the
--   one of now is dropped. Every reader looks at the run's target first: a
--   way to another node is taken back before anything of it is used.
--   Position, zone, instance and the node's coordinates are looked at for
--   being readable before anything is compared or worked out with them.
--
--   States (what ns.WaysRead tells): "net" - a way of the net is shown;
--   "line" - the straight line, drawn by the code that drew it before;
--   "none" - nothing can be read right now.
--
--   Work is done in small steps from one OnUpdate, and only as long as the
--   frame has room: all the time Ways.lua and the drawing of its line take in
--   one frame are added up (the frame sum), 1.0 ms at the most. Of that, 0.25
--   ms are kept back for taking a way back at once (hiding every dot of its
--   line in the same frame); the steps use the rest. A step aims at 0.125 ms:
--   each phase counts its operations and sets the count by the clock.
--   A request that is not done after 2 s, a build after 5 s, is given up.
---------------------------------------------------------------------------
local FRAME_MS = 1.0       -- all of S1 in one frame, at the most
local RESERVE_MS = 0.25    -- of it: kept back for hiding a way's line at once
local STEP_MS = 0.25       -- a step may take this (aimed at: half of it); a step only starts while this much is left
local STEP_AIM_MS = 0.125
local REQUEST_SECONDS = 2  -- a request not done by then is given up
local BUILD_SECONDS = 5    -- ... a build
local REBUILD_PIECES = 50  -- this many new pieces in the zone: the net is built anew
local REVISE_SECONDS = 10  -- (0.2.6-s4a4-2) between the starts of two builds asked for by booked messages of shared ways
-- (0.2.6-t2, Sven's live test of m3: steps of 1.0 and 2.1 ms in the game) A step may shrink to ONE piece of work:
-- the least was 16, and 16 dots put on the maps (HereBeDragons' work and the frames') or 16 pieces in a Lua several
-- times slower than the tests' are far more than a step may take.
local OPS_MIN, OPS_MAX = 1, 200000
local STEPS_MAX = 64       -- steps in one frame at the most (a clock that stands still must not hold the frame)

local AnySecret = ns.AnySecret
local HBD = LibStub and LibStub("HereBeDragons-2.0", true)
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })

local function Clock() return (ns.WaysClock or debugprofilestop)() end
-- (0.2.4 a13) M.mark(kind, work, ms): told every piece of S1's time in a frame - a step (its kind and work), the end
-- of Work (kind -1), a way in from outside (nil), and where they start: a way in (-3), Work (-4). Only the measure
-- step of tools/smoke_test.lua sets it; the game never does.
M.mark = nil

-- The frame sum: what S1 took in the frame going on (a frame is one value of GetTime)
local frameAt, frameSum, frameSteps = -1, 0, 0
local diag = { peak = 0, step = 0, requests = 0, cancelled = 0, late = 0, over = 0, builds = 0, invalid = 0, dropped = 0, ops = 0,
    -- (0.2.6, S4a-4) revisions: booked messages (and releases) that asked for a new build; (R1) alone: builds that
    -- ended with your own net alone because the shared pieces did not fit with their connectors after four more
    -- choices; stale: builds begun again or not used because what they read no longer held
    revisions = 0, alone = 0, stale = 0,
    threads = 0, repaired = 0, fellCount = 0, fellGuard = 0, fellOther = 0, booked = 0, pubReads = 0, pubPeak = 0,
    -- (0.2.4 a9, F4.5 §5, F4.6 §5) ways of the net published, their threads shown; corners drawn round and left sharp by
    -- the check; ways with a corner to round, and of them the ones with an arc
    ways = 0, shown = 0, arcs = 0, sharp = 0, roundWays = 0, arcWays = 0,
    -- (0.2.4 a9 R1, Codex M3) the generation of way each of the four way counters counted last: a way counts once,
    -- however often it is drawn (kept with new kinds of edge: drawn anew); shown, it counts among the ways too
    -- (published before the counters were reset)
    wayGen = -1, shownGen = -1, roundGen = -1, arcGen = -1,
    -- (0.2.6-t2) the longest step's kind and work; each kind's longest step; of the largest frame: its steps' part
    stepKind = 0, stepUsed = 0, byKind = {}, peakSteps = 0 }
local function Frame()
    local now = GetTime()
    if now ~= frameAt then frameAt, frameSum, frameSteps = now, 0, 0 end
end
local function Spend(ms)
    Frame()
    frameSum = frameSum + ms
    if frameSum > diag.peak then diag.peak, diag.peakSteps = frameSum, frameSteps end
end
-- (0.2.4 r1, Codex S1-N1) Every way in from outside counts its own work into the frame's sum,
-- once: a call made while another one is counting (the run window's line asked for while a
-- tick tells it the state changed) adds nothing of its own. A count an error left open is
-- closed at the next frame.
local inside, insideAt = 0, -1
local function Enter()
    local now = GetTime()
    if now ~= insideAt then insideAt, inside = now, 0 end
    inside = inside + 1
    if inside == 1 then
        local t = Clock()
        if M.mark then M.mark(-3, 0, 0) end
        return t
    end
end
local function Leave(t0)
    inside = inside - 1
    if t0 then
        local ms = Clock() - t0
        Spend(ms)
        if M.mark then M.mark(nil, nil, ms) end
    end
end
local function Outside() return inside <= 0 or insideAt ~= GetTime() end

local ctx        -- the net's lists (nil: none are held)
local nav        -- the run's navigation (nil: no S1 work)
local navRun     -- the run it belongs to
local gen = 0    -- counts at every start and stop of a run
local net = { mapID = nil, ready = false, building = false, over = nil, rev = 0, epoch = 0, fresh = 0, t0 = 0, w = 0, h = 0,
    -- (0.2.6, S4a-4; R1 M1) pub: what the net in use holds by when it was given shared pieces - fz, the saved data db,
    -- its store, the usage count and the day of its build's start; bld: the same of the build going on (two stamps:
    -- a build begun today never makes the net in use, built yesterday, one of today). shared, left, covered: the
    -- shared pieces in the net in use, those left out at its limits and those your own pieces stand for; tries: the
    -- choices made again in the build going on; pending: a booked message waits for its build, sAt: when the last
    -- build asked for by a booked message began (nil: none in this zone yet)
    pub = { fz = false }, bld = { fz = false }, shared = 0, left = 0, covered = 0, tries = 0, pending = false, sAt = nil,
    -- (0.2.6-s4a4-3, R2-M2) marks: the keys of your new pieces that came while the build going on had not made its
    -- choice (nMarks of them): asked for when the build is done
    marks = {}, nMarks = 0 }
local req = { active = false }
local keeping = false -- the rest of the way shown is being looked at against a new net
local read = { state = "none", n = 0, yards = 0, cost = 0, guessed = 0, percent = 0, seg = 1, pos = 0, serial = 0, pub = 0, straight = false }
-- (0.2.4 a7, S1.1) What the maps and the arrow show - the display: the centre line of the way
-- published (B1), later its thread. It has its own place along it (seg, pos), worked out from the
-- yards of the way you have come (d = the way's yards - its rest, both the navigation's), and its
-- own mark: read.pub counts at every change of what is shown (the display revision); the way's
-- generation (nav.core.gen) only at a way published. The navigation never reads any of it.
local disp = { buf = nil, seg = 1, pos = 0, gen = -1, kind = "none", mi = 1 }
-- (0.2.4 a7, S1.1 B2/B3) the thread's job: one for all runs, its lists written over and kept.
-- threadWant: the way generation a thread is wanted for (nil: none) - B5 makes it in pieces.
local thread = M.NewThread()
local threadWant = nil
local threadAsk = 0 -- (counts at every thread wanted: a job begun for an earlier one is begun anew)
local function Conv(fx, fy, mapID) return HBD:GetWorldCoordinatesFromZone(fx, fy, mapID) end
-- (the points the maps put into world yards in one step of the work: 16 at the most, F4.1 §B)
local MAP_POINTS = 16
local convStep = 0
-- (0.2.4 a8, Codex M3) the distances read by Locate and ThreadAt (a change of what is shown counts them)
local seen = 0
local WALK = 4 -- forwards from the last place this many at the most, then by halves
-- The segment of a line for a place along it, forwards from s: on the border of two segments the
-- next one (the very end of the way: the last one); a segment of no length is passed over - the segment
-- before the first point beyond the place. From s a few steps forwards (once a frame it moves one or two),
-- else by halves in the distances, which never fall: O(log n) from wherever it starts.
local function Locate(b, s, at)
    local cum, n = b.cum, b.n
    if n < 3 then return 1 end
    local lo = 1
    if s and s >= 1 and s < n then
        seen = seen + 1
        if cum[s] <= at then
            for _ = 1, WALK do
                if s >= n - 1 then return n - 1 end
                seen = seen + 1
                if cum[s + 1] > at then return s end
                s = s + 1
            end
            lo = s
        end
    end
    -- the first point in lo + 1 .. n beyond the place (n - 1 when none is)
    local a, z = lo + 1, n
    while a < z do
        local m = floor((a + z) / 2)
        seen = seen + 1
        if cum[m] > at then z = m else a = m + 1 end
    end
    seen = seen + 1
    if cum[a] > at then return a - 1 end
    return n - 1
end
-- (S1.1 B3, F3 §4, F4 §A/§F) Where the yards d along the way of the net lie on the thread: between the
-- pairs (r, s) of its passages and anchors, in a straight line; never falling (two passages at one corner:
-- the place stands still); the bits from you and to the node are the centre line's (s = r there, moved by
-- what the thread is shorter). Forwards from the pair found the last time (disp.mi).
local function ThreadAt(d)
    local T = thread
    local er, es, en = T.er, T.es, T.en
    seen = seen + 2
    local first, last = er[1], er[en]
    if d <= first then
        seen = seen + 1
        return es[1] - (first - d)
    end
    if d >= last then
        seen = seen + 1
        return es[en] + (d - last)
    end
    -- (0.2.4 a8, Codex M3) the pair before the first one beyond d: a few forwards from the last one, else by
    -- halves (d lies before the last pair's r, so there is one beyond it)
    local i, lo, found = disp.mi, 1, false
    if i >= 1 and i < en then
        seen = seen + 1
        if er[i] <= d then
            for _ = 1, WALK do
                seen = seen + 1
                if er[i + 1] > d then
                    found = true
                    break
                end
                i = i + 1
            end
            lo = i
        end
    end
    if not found then
        local a, z = lo + 1, en
        while a < z do
            local m = floor((a + z) / 2)
            seen = seen + 1
            if er[m] > d then z = m else a = m + 1 end
        end
        i = a - 1
    end
    disp.mi = i
    seen = seen + 4
    local r0, r1, s0, s1 = er[i], er[i + 1], es[i], es[i + 1]
    if r1 <= r0 then return s1 end
    return s0 + (d - r0) * (s1 - s0) / (r1 - r0)
end
-- The display's place for the navigation's progress (once a frame, with Follow): the yards of the way you
-- have come (d), on the centre line the same yards, on the thread where they lie on it
local function DisplayFollow()
    local b = disp.buf
    if not (b and nav) then return end
    if disp.kind == "ter" then
        -- ((t2a) the list with the ways around terrain: the place is its own - M.ter.Follow, on the list itself)
        local tn = M.ter.nav
        disp.pos, disp.seg = tn.pos, tn.seg
        return
    end
    local core = nav.core
    local at = core.front.yards - core.rest
    if disp.kind == "thread" then at = ThreadAt(at) end
    if at < 0 then at = 0 elseif at > b.len then at = b.len end
    disp.pos = at
    disp.seg = Locate(b, disp.seg, at)
end
-- (0.2.6-luft1; concept "Luftlinie" F2 §2) The style of the way shown: which stretches of the drawing are ESTIMATED
-- and long enough to be drawn faint.
--   disp.EST   the raw kinds that are estimated (the centre line's c.kind: the edge into point i) - the bits from
--              you and to the node outside the net (-1), a guessed connector (CON), the guessed way back up a
--              fall seen once (GREV). Ridden (OBS) and the regular way back (REV) are known. A shared piece's
--              edge has the same kinds (its mark is another bit). A kind to come is one more entry here.
--   disp.raw   the estimated stretches of the way in the raw way's yards: estimated edges one after another are
--              one stretch, a known edge parts two; only those of 40 yd (M.PALE_YARDS) or more are kept (a
--              drawing is never longer than the raw way between two of its places). Found by going along the
--              way ONCE when it is published (StyleScan, in the request's last step) and once more when a check
--              of its rest is done and the rest is kept - the kinds the check is still writing are never shown.
--   disp.style the faint stretches of the drawing shown: the raw stretches' ends put onto it (the thread: by
--              ThreadAt, a bounded search each; the centre line: the same yards), faint from exactly 40 yd of
--              the drawing on. n stretches from a[i] to b[i], in order; after[i]: the faint yards behind
--              stretch i; rev counts when they are others than before (the maps place the dots anew); i: the
--              first stretch not yet behind you. Made (StyleMake) when the way is published, when its thread is
--              shown and when the raw stretches were found anew; a change to the straight line empties it.
-- The maps go through the stretches by an index as they place the dots (Route.lua); nothing is looked at again in
-- a frame, and a change of the drawing never goes along the way (0.2.4 a8, Codex M3).
disp.EST = { [-1] = true, [CON] = true, [GREV] = true }
disp.raw = { n = 0, a = {}, b = {} }
disp.style = { n = 0, a = {}, b = {}, after = {}, i = 1, rev = 0 }
-- Returns the points it went along.
function disp.StyleScan()
    local rw = disp.raw
    local c = nav.core.cf
    local kind, raw, cn, EST, least = c.kind, c.raw, c.n, disp.EST, M.PALE_YARDS
    local a, b, n, from = rw.a, rw.b, 0, nil
    for i = 2, cn + 1 do
        if i <= cn and EST[kind[i]] then
            if not from then from = raw[i - 1] end
        elseif from then
            if raw[i - 1] - from >= least then
                n = n + 1
                a[n], b[n] = from, raw[i - 1]
            end
            from = nil
        end
    end
    rw.n = n
    return cn
end
-- Returns whether the stretches are others than before, and the work done (two places a raw stretch).
function disp.StyleMake()
    local st, rw = disp.style, disp.raw
    local a, b, n, changed = st.a, st.b, 0, false
    if disp.kind == "ter" and disp.buf and nav then
        n, changed = M.ter.Style(a, b) -- ((t2a) on the list with the ways around terrain)
    elseif disp.buf and nav and nav.core.state == "net" and (disp.kind == "thread" or disp.kind == "centre") then
        local onThread, mi, least = disp.kind == "thread", disp.mi, M.PALE_YARDS
        for i = 1, rw.n do
            local s0, s1 = rw.a[i], rw.b[i]
            if onThread then s0, s1 = ThreadAt(s0), ThreadAt(s1) end
            if s1 - s0 >= least then
                n = n + 1
                if a[n] ~= s0 or b[n] ~= s1 then a[n], b[n], changed = s0, s1, true end
            end
        end
        disp.mi = mi
    end
    if n ~= st.n then changed = true end
    st.n, st.i = n, 1
    local sum = 0
    for i = n, 1, -1 do
        st.after[i] = sum
        sum = sum + b[i] - a[i]
    end
    if changed then st.rev = st.rev + 1 end
    return changed, 2 * rw.n + 1
end
-- Is more than half of the rest of the way shown faint? (exactly half: no.) From the lengths made above and your
-- place on the drawing - forwards only, a stretch behind you is looked at no more.
function disp.StyleHint()
    local st, buf = disp.style, disp.buf
    if st.n == 0 or not buf then return false end
    local pos, i = disp.pos, st.i
    while i <= st.n and st.b[i] <= pos do i = i + 1 end
    st.i = i
    if i > st.n then return false end
    local from = st.a[i]
    local faint = st.after[i] + st.b[i] - (from > pos and from or pos)
    return 2 * faint > buf.len - pos
end
-- Where the arrow turns to on the display: the point 30 yd ahead of its place; nil: the node
-- itself (the point lies on the last bit to it, as in a5 - (t2a) and on the last straight piece of the
-- drawing: disp.tail, see M.ter)
local function DisplayArrow()
    local b = disp.buf
    local at = disp.pos + ARROW_YARDS
    if at >= b.len - (disp.tail or b.tail) then return end
    local s = Locate(b, disp.seg, at)
    local cum, wx, wy = b.cum, b.wx, b.wy
    seen = seen + 2
    local c0, c1 = cum[s], cum[s + 1]
    local len = c1 - c0
    local t = len > 0 and (at - c0) / len or 0
    if t > 1 then t = 1 end
    local ax, ay, bx, by = wx[s], wy[s], wx[s + 1], wy[s + 1]
    return ax + t * (bx - ax), ay + t * (by - ay)
end
-- Route.lua's part: the dots of the way's line. Hide() hides all of them now; Pending() says whether
-- dots are to be placed or taken off the maps; Step(ops) does up to ops of that and returns how many.
local drawer = ns.RouteWaysDrawer
local work = CreateFrame("Frame")
work:Hide()

-- how many operations a step of each kind of work does (set by the clock as it goes). (0.2.4 a9 R1, Codex M2) A kind
-- is a phase of the build or the search and its stage (a radix sort's five stages cost a piece of work very
-- differently - counting, spreading - and shared one setting: after a cheap step it doubled and the dear one ran
-- over), or one of the other kinds of work. A kind starts at 8 pieces at the most ((0.2.6-t2) it was 32: a first
-- step is done before the clock has said what a piece costs here) and grows by a quarter at the most.
local OPS_FIRST = 8
local ops = {}
local function Ops(kind, first, stageStart)
    local n = ops[kind]
    if not n then
        n = first < OPS_FIRST and first or OPS_FIRST
        ops[kind] = n
    elseif stageStart then
        -- (0.2.4 a13, Codex' check of a11, M2) the first step of a phase's stage in a new build or search: half of its
        -- setting, and it grows from there as any setting does (a quarter at the most a step). The setting is the one the
        -- stage had at its end the last time; in the measure step a stage's first step was over 0.2 ms ten to a hundred
        -- times as often as its other steps (with the collector stopped too).
        n = floor(n / 2)
        if n < OPS_MIN then n = OPS_MIN end
        ops[kind] = n
    end
    return n
end
local function Tune(kind, used, ms)
    -- ((0.2.6-t2) the longest step with its kind and work, and the longest of each kind: /gcr paths diag)
    if ms > diag.step then diag.step, diag.stepKind, diag.stepUsed = ms, kind, used end
    if ms > (diag.byKind[kind] or 0) then diag.byKind[kind] = ms end
    local n = ops[kind]
    if ms <= 0 or used < 1 or not n then return end -- ((t2a) a kind without a setting: a step that only decides)
    local want = floor(used * STEP_AIM_MS / ms)
    if want < OPS_MIN then want = OPS_MIN elseif want > OPS_MAX then want = OPS_MAX end
    -- down at once, up by a quarter at the most
    local up = n + floor(n / 4)
    if up < n + 1 then up = n + 1 end
    if want > up then want = up end
    -- ((0.2.6-t2) more only after a step that did at least half of what it was allowed (the terrain's search does
    -- half steps): one that ended early - nothing left to do, dots that are on no map, the maps' points of the step
    -- used up - says nothing about what a full one costs, and a row of such steps let the setting grow without end)
    if want > n and used * 2 < n then return end
    ops[kind] = want
end

-- the line in the run window (UI.lua) and the line on the maps (Route.lua) are told at once
local function Told()
    read.serial = read.serial + 1
    if ns.UpdateRunSource then ns.UpdateRunSource() end
end

-- The way shown is taken back, in this frame: the state first, then its line
-- is hidden (all of it, without pieces of work), then the run window.
local function Withdraw()
    if not nav then return end
    if M.ter.any then M.ter.Gone() end -- ((t2a) what the terrain plans, searches or shows goes with it)
    keeping = false
    threadWant = nil -- (S1.1: no thread for a way taken back)
    if nav.core.state == "net" then
        nav.core.state = "line"
        nav.core.on = false
        nav.source = nil
        if nav.state == "net" then nav.state = "line" end
        if drawer then drawer.Hide() end
        Told()
    end
end

-- (0.2.4 a7, S1.1 B1; F4 §B, F4.2) Another geometry shown for the same way: the navigation and its
-- progress stay as they are (this is never M.Publish); the drawing under way is given up and its
-- dots hidden in this frame; the display revision counts, so the maps start on the new geometry and
-- a step begun for the old one writes nothing.
-- (0.2.4 a8, Codex M3) Its place on the new geometry by a bounded search (Locate, ThreadAt: O(log n) from the
-- way's start), never by going along the way from the start. The distances it read are counted (/gcr perf)
-- and returned: the step it is done in books them. (Codex N2) The arrow takes the new direction in this frame.
-- ((t2a) tail: the arrow's end on this drawing - the last bit to the node where it is straight; true: worked out
-- here (M.ter.Tail - the distances it reads are counted with the others); nil: as a5.)
local function PublishDisplay(buf, kind, tail)
    if drawer then drawer.Hide() end
    seen = 0
    if tail == true then
        tail = M.ter.Tail(buf)
        seen = M.ter.reads
    end
    disp.buf, disp.kind, disp.seg, disp.mi, disp.tail = buf, kind, 1, 1, tail
    read.pub = read.pub + 1
    DisplayFollow()
    -- ((luft1) another drawing: the faint stretches of the one before are not its own - whoever shows a drawing
    -- of the way's own makes them for it right after this, see disp.StyleMake)
    if disp.style.n > 0 then disp.style.n, disp.style.rev = 0, disp.style.rev + 1 end
    read.seg, read.pos = disp.seg, disp.pos
    if ns.ArrowNow then ns.ArrowNow() end
    diag.pubReads = seen
    if seen > diag.pubPeak then diag.pubPeak = seen end
    return seen
end

local function SetState(state)
    if nav.state ~= state then
        nav.state = state
        Told()
    end
end

local function CancelRequest()
    if req.active then
        req.active = false
        diag.cancelled = diag.cancelled + 1
    end
    keeping = false
end

local BuildAnew, Rebuild

---------------------------------------------------------------------------
-- (0.2.6, S4a-4; concept "Wege teilen" F3 §7, §8, F4 §F; Nachtrag 1 N1, N2) The shared pieces and the navigation.
--   The store is WaysReceive.lua's: read only through R.Net and R.Copy, which give what is
--   booked - never what a message being taken in has written so far.
--   S1's own look at the switches: a build is given the zone's shared pieces only while the net
--   is released for them (R.Net: Sync on, "Use shared ways" on, and a look through the whole
--   store ended since both were last turned on, for the saved data of now - what has expired is
--   gone before anything of it is used). Until then a net is built from your own pieces alone;
--   when the release is given WaysReceive.lua says so ("free") and one ordinary new build follows.
--   A net with shared pieces holds while Sync and Use stay on, the saved data and the store are
--   the same and the day is the day its build began (a piece 91 days old is in no net, also
--   before the look through the store has taken it out). Asked by every reader and the head's
--   tick, only while a net or a build has shared pieces. (0.2.6-s4a4-2, R1 M1) The net in use
--   and the build going on are asked apart, each by its own stamp: a build begun after
--   midnight leaves the net in use the net of yesterday - gone at the next read. A build that
--   no longer holds is begun again; one that ends not holding is never used (asked right
--   before its net would be).
--   Nothing of S1 changes when the Sync channel is lost, Share is turned off or on, the
--   collector on or off, or the public sharing off.
--   What WaysReceive.lua tells of a zone's pieces fit for the net:
--     "new"    a message is booked that made pieces fit for the first time (their second sender
--              code), normal, or dearer: an ordinary new build in the background - the net in
--              use stays in use. (R1, Claude's decision) Such builds begin 10 s apart at the
--              least: the first at once (also right after a build going on), every message
--              booked before the next may begin waits, and then ONE build reads the store as
--              it is - no wait begins anew with a message. Another zone or the run's end
--              drops what waits.
--     "free"   the release is given: an ordinary new build, at once.
--     "gone"   pieces are gone (the store cleared): what was found is taken back in this frame -
--              the search, the line, the arrow, what waits to be shown - the net built anew.
--     "old"    one has expired and is taken out: the same, for a net of an earlier day.
--   And at once, in the same frame, whoever reads first: Use off, Sync off, another store or
--   other saved data (a login, a profile), another day.
--   (R1 M2) A piece of your own that is new takes the way back at once only where it takes the
--   place of a shared piece's edge in the net in use - an edge from its square to the other or
--   back. Where the net has no such edge (the shared piece there is too old, was left out at
--   the limits, or stands behind an edge of yours) it is counted as any new piece of yours, 50
--   for a new build. A build going on that has taken a shared piece there is begun again; the
--   net in use stays. (0.2.6-s4a4-3, R2-M2) While the build has not made its choice the key is
--   remembered, and the build is asked when it is done, right before its net would be used:
--   only a piece it has really taken makes it begin again - one it left out does not.
--   With "Use shared ways" off none of this does anything: no build is given shared pieces,
--   the check is one comparison of two flags, the net is your own as before.
---------------------------------------------------------------------------
-- (one table for these helpers: the file's main part has room for 200 local names, Lua 5.1)
local FS = { NONE = {} } -- (NONE: your own pieces of a zone you have none in - a net of shared pieces alone)
do
    local give = { zone = nil, copy = nil }
    function FS.Shared(mapID)
        local R = ns.WaysReceive
        if R and R.Net and R.Net(mapID) then
            give.zone, give.copy = mapID, R.Copy
            return give
        end
    end
    local function Today() return ns.PathsToday and ns.PathsToday() or nil end
    local function Clear(s) s.fz, s.db, s.store, s.usage, s.day = false, nil, nil, nil, nil end
    -- does what a stamp was made by still hold? (cheap: read from the saved data as it is now; day: the day too)
    local function Holds(s, day)
        local db = ns.db
        local sy = db and db.sync
        return db ~= nil and db == s.db and db.waysForeign == s.store and sy ~= nil and sy.enabled == true and not db.waysUseOff
            and ns.WaysReceive.Usage() == s.usage and (not day or Today() == s.day)
    end
    -- a build begins: with the shared pieces (f) it gets its stamp. It reads whatever is booked by now (or, without
    -- them, nothing of it): no booked message waits for a build any more
    function FS.Building(f)
        local s = net.bld
        if f then
            s.fz, s.db, s.store, s.usage, s.day = true, ns.db, ns.db.waysForeign, ns.WaysReceive.Usage(), Today()
        else
            Clear(s)
        end
        net.pending, net.nMarks = false, 0
    end
    -- no net in use and no build
    function FS.Reset()
        Clear(net.pub)
        Clear(net.bld)
        net.shared, net.left, net.covered, net.tries = 0, 0, 0, 0
    end
    -- another zone, another run: what waited for its build is dropped as well
    function FS.Leave()
        FS.Reset()
        net.pending, net.sAt = false, nil
    end
    -- nothing found in the net of before counts any more: the way is taken back in this frame, the net built anew
    function FS.Invalid()
        diag.invalid = diag.invalid + 1
        net.epoch = net.epoch + 1
        Withdraw()
        CancelRequest()
        nav.asked = false
        if net.mapID then BuildAnew() end
    end
    -- the build going on is begun again (or a build begins); the net in use is not touched
    function FS.Again()
        if net.ready then Rebuild() else BuildAnew() end
    end
    -- asked by every reader and the head's tick: a net in use with shared pieces that no longer holds is gone now (a
    -- net that was given the store and took no piece of it is your own net: it stays, only its stamp goes); a build
    -- going on that no longer holds is begun again
    function FS.Foreign()
        if not nav then return end
        local pub, bld = net.pub, net.bld
        if pub.fz and not Holds(pub, net.shared > 0) then
            if net.shared > 0 then return FS.Invalid() end
            local hinted = net.left > 0
            Clear(pub)
            net.left, net.covered = 0, 0
            if hinted then Told() end
        end
        if bld.fz and net.building and not Holds(bld, true) then
            diag.stale = diag.stale + 1
            FS.Again()
        end
    end
    -----------------------------------------------------------------------
    -- (0.2.6-luft1; concept "Luftlinie" F2, F2.1 §1, F2.2) S1's FINAL result for the way from you to the run's
    -- target of now - what the maps, the run window and the chat call go by (nav.res, read.result):
    --   "net"      a way of the net is shown (which of its stretches are estimated: the display's style, below)
    --   "nonet"    the zone has nothing a net could be made of - no piece of yours, no shared piece let in
    --   "noentry", "noexit", "parts", "nodirected", "same", "long" - whatever a search that is done says when it
    --              found no way (the search's own reasons): the net is there, no way of it leads to the target
    --   "near"     the target is nearer than 50 yd: the straight line on purpose
    --   "pending"  not known yet: the net is being built, the shared pieces are still being looked through, the
    --              search goes on, the line of the way found is still being drawn
    --   "other"    nothing to say: the target in another zone, your place not readable, your own pieces above the
    --              net's limits, a search or a drawing given up
    -- FS.KIND sorts them: "way" - the way shown is judged stretch by stretch; "plain" - the line is drawn as ever
    -- and nothing is said; every other result (no entry in the table: the rule of F2.2, also for results to come)
    -- means that no usable way leads to the target - the whole straight rest counts as estimated (nav.direct).
    -- nav.hint: more than half of the rest to the target is estimated and drawn faint - the run window's line and
    -- the chat call (only while a line is drawn at all).
    -- A search's result stays the result for its target until another search for it is done (nav.fin): asking
    -- anew every 25 yd does not make the line flicker. Another target, another zone or a net begun from nothing
    -- drops it. A result that is not final says nothing and uses nothing up.
    -----------------------------------------------------------------------
    -- ((t2a) "terrain": no way of the net, a way around terrain is shown in its place - judged as a way)
    FS.KIND = { net = "way", near = "plain", pending = "plain", other = "plain", terrain = "way" }
    function FS.Checking()
        local R = ns.WaysReceive
        return R ~= nil and R.Checking ~= nil and R.Checking()
    end
    function FS.LineOn()
        local db = ns.db
        if ns.RouteLineLength and ns.RouteLineLength() == "off" then return false end
        return not (db.routeLineHidden and db.routeLineMiniHidden)
    end
    function FS.Final(px, py)
        if nav.core.state == "net" then
            if disp.kind ~= "straight" then return "net" end
            -- (the straight line of a way found: until its thread is done - or for good, when it was given up)
            return (threadWant or keeping or req.active) and "pending" or "other"
        end
        local res = FS.Under(px, py)
        if M.ter.shownDirect and res ~= "other" then return "terrain" end
        return res
    end
    -- (the result without a way of the net, whatever the terrain shows in its place)
    function FS.Under(px, py)
        if not net.ready then
            if net.building or FS.Checking() then return "pending" end
            if net.over then return "other" end
            -- nothing to build a net of: the nearness is the rule here, as in a search
            local tp = navRun.targetPoint
            local dx, dy = tp.wx - px, tp.wy - py
            if dx * dx + dy * dy < NEAR_YARDS * NEAR_YARDS then return "near" end
            return "nonet"
        end
        if FS.Checking() then return "pending" end
        return nav.fin or "pending"
    end
    -- (0.2.6-t2a; Codex' check of the build, M1) The 50 yd of "near" on the way, at every head tick while the net
    -- is in use, no way of it is shown and the last search's result stands: a search says "near" or not for the
    -- place it was asked from, and the next one is asked a square further - until then the result was the old
    -- one. Now: within 50 yd of the target a result without a usable way becomes "near" at once (no search is
    -- needed for that); out of a "near" again, the result is not known (pending) and ONE search is asked from
    -- where you are - no second one until you were within the 50 yd again. A way of the net that is shown, the
    -- zone without anything to build a net of (it goes by your place already) and the chat call's zones keep
    -- their rules.
    function FS.Border(px, py)
        local tp = navRun.targetPoint
        local dx, dy = tp.wx - px, tp.wy - py
        if dx * dx + dy * dy < NEAR_YARDS * NEAR_YARDS then
            nav.left = false
            if FS.KIND[nav.fin] == nil then nav.fin = "near" end
        elseif nav.fin == "near" and not nav.left then
            nav.left, nav.fin, nav.asked = true, nil, false
        end
    end
    -- (0.2.9-w1; W1, Sven's play test 11.12.2026, Felwood) A way of the net that is SHOWN keeps the rule of length
    -- of a search at every head tick, not only when it was found. A way found from far away (its exit the nearest square
    -- with a ridden piece, reached by a loop; the way back to the node estimated, faint) stayed shown while you went
    -- straight to the node within 25 yd of it: at 30 yd the rest was 555 yd, a bow past you and the node.
    --   the rule of length: its rest (+ how far off it you are) longer than MAX_DETOUR times the straight line from
    --   here - a search would not take it from here either: it is taken back ...
    --   ... and asked for anew from here; the new search has no "same node" allowance (core.have): it does not take
    --   the same way again, it finds a shorter one or the straight line ("long");
    --   ... or, within NEAR_YARDS of the node, the straight line on purpose ("near", as FS.Border has it for a
    --   result without a way) - no search for it now (the next one when you are out of the 50 yd, as there).
    -- A way shown that holds the rule of length stays, within 50 yd too (luft1, Codex: "within 50 yd of the target it
    -- stays"; the arrow follows it to the node): a way around water or a cliff right before the node is kept, and a
    -- way you follow keeps the rule (its rest gets shorter with the straight line).
    -- Returns true when the way was taken back.
    function FS.Keep(px, py)
        local tp = navRun.targetPoint
        local dx, dy = tp.wx - px, tp.wy - py
        local air = sqrt(dx * dx + dy * dy)
        local core = nav.core
        if core.rest + sqrt(core.offD) <= MAX_DETOUR * air then return false end
        if req.active then CancelRequest() end
        Withdraw()
        core.have = false
        if air < NEAR_YARDS then
            nav.fin, nav.left, nav.asked, nav.ax, nav.ay = "near", false, true, px, py
            diag.keepNear = (diag.keepNear or 0) + 1
        else
            nav.fin, nav.asked = nil, false
            diag.keepLong = (diag.keepLong or 0) + 1
        end
        return true
    end
    -- At the end of every head tick (res: the result when the tick knows it, else it is worked out here)
    function FS.Judge(res, px, py)
        res = res or FS.Final(px, py)
        local kind = FS.KIND[res]
        local direct, hint = false, false
        if kind == "way" then
            hint = disp.StyleHint ~= nil and disp.StyleHint() or false
        elseif kind == nil then
            local tp = navRun.targetPoint
            local dx, dy = tp.wx - px, tp.wy - py
            direct = true
            hint = dx * dx + dy * dy >= M.PALE_YARDS * M.PALE_YARDS
        end
        if hint and not FS.LineOn() then hint = false end
        if res ~= nav.res or direct ~= nav.direct or hint ~= nav.hint then
            nav.res, nav.direct, nav.hint = res, direct, hint
            Told()
        end
        -- the chat call, once a zone and session (WaysDonationUI.lua keeps the zones): the zone you are in
        if hint and ns.WaysEstimatedCall then ns.WaysEstimatedCall(net.mapID) end
    end
    -- a build is done: may its net be used? (asked right before it is)
    function FS.Fresh()
        return not net.bld.fz or Holds(net.bld, true)
    end
    -- (R2-M2) ... and has it taken a shared piece where a piece of yours came while its choice was not made yet?
    function FS.Clash()
        local marks = net.marks
        for i = 1, net.nMarks do
            if M.BuildTakes(ctx, marks[i]) == true then return true end
        end
        return false
    end
    -- the build's net is the net in use now: its stamp and its counts
    function FS.Publish(job, set)
        local left = net.left
        net.shared, net.left, net.covered = set.foreign or 0, set.fleft or 0, set.fown or 0
        local pub, bld = net.pub, net.bld
        if bld.fz and (job.f or job.fdrop) then
            pub.fz, pub.db, pub.store, pub.usage, pub.day = true, bld.db, bld.store, bld.usage, bld.day
        else
            Clear(pub)
        end
        Clear(bld)
        if job.fdrop then diag.alone = diag.alone + 1 end
        if (net.left > 0) ~= (left > 0) then Told() end
    end
    -- the build a booked message waits for: when none goes on and the last one asked for began 10 s ago or more
    function FS.Revise()
        if not (net.pending and nav and net.mapID) or net.building or net.over then return end
        local now = GetTime()
        if net.sAt and now - net.sAt < REVISE_SECONDS then return end
        net.pending, net.sAt = false, now
        FS.Again()
    end
    -- (R1 M2) does a piece of yours with this key take the place of a shared piece's edge in the net in use?
    function FS.Replaces(key)
        if not (net.ready and net.shared > 0 and ctx and ctx.active ~= 0) then return false end
        local set = ctx.sets[ctx.active]
        local dir = key % 9
        local a = (key - dir) / 9
        local b = a + ((dir - dir % 3) / 3 - 1) * GRID + dir % 3 - 1
        local flag = M.Edge(set, a, b)
        if flag and flag >= FOREIGN then return true end
        flag = M.Edge(set, b, a)
        return flag ~= nil and flag >= FOREIGN
    end
    -- What changed in the shared pieces (WaysReceive.lua tells it; zoneID nil: in every zone)
    function FS.OnShared(zoneID, kind)
        if not nav or not net.mapID or (zoneID and zoneID ~= net.mapID) then return end
        local t0 = Enter()
        if kind == "new" or kind == "free" then
            -- a new build for what is booked (or released) - when the net is released and the zone has shared pieces
            -- (your own pieces above the limits: no net, whatever is shared - FS.Revise begins none)
            if FS.Shared(net.mapID) then
                diag.revisions = diag.revisions + 1
                net.pending = true
                if kind == "free" then net.sAt = nil end
                FS.Revise()
            end
        elseif kind == "old" then
            FS.Foreign() -- (a net of an earlier day is gone by its day)
        elseif net.pub.fz and net.shared > 0 then
            FS.Invalid()
        elseif net.bld.fz and net.building then
            diag.stale = diag.stale + 1
            FS.Again()
        end
        Leave(t0)
    end
end

-- What changed in the pieces (Paths.lua tells it; (S4a-4) with the key of a piece that is new)
local function OnPaths(mapID, kind, key)
    if not nav or (mapID and mapID ~= net.mapID) then return end
    local t0 = Enter()
    if kind == "new" and key and mapID and FS.Replaces(key) then
        -- (S4a-4; R1 M2) your own piece where the net in use has a shared piece's edge: the edge is yours from now on
        FS.Invalid()
    elseif kind == "new" then
        -- a new piece: the copy of a build going on starts again; 50 of them: a new net
        net.fresh = net.fresh + 1
        if net.building then
            M.BuildDisturbed(ctx)
            -- (R1 M2) a build past its copy of your pieces that has taken a shared piece there: begun again, with
            -- your piece; the net in use stays. (R2-M2) Its choice not made yet: the key is remembered and the
            -- build asked when it is done (FS.Clash) - a piece it leaves out begins nothing again
            if key and mapID and net.bld.fz then
                local takes = M.BuildTakes(ctx, key)
                if takes then
                    diag.stale = diag.stale + 1
                    FS.Again()
                elseif takes == nil then
                    local n = net.nMarks + 1
                    net.nMarks, net.marks[n] = n, key
                end
            end
        elseif net.fresh >= REBUILD_PIECES and net.mapID then
            if net.ready then Rebuild() else BuildAnew() end
        end
    else
        -- a piece may go another way now, or pieces are gone: nothing found in the old net counts any more
        diag.invalid = diag.invalid + 1
        net.epoch = net.epoch + 1
        Withdraw()
        CancelRequest()
        nav.asked = false
        if net.mapID then BuildAnew() end
    end
    Leave(t0)
end

-- A net from nothing: at the start, in another zone, after pieces changed
-- their direction or went. Whatever net was in use is not used any more.
BuildAnew = function()
    net.ready, net.building, net.over, net.fresh = false, false, nil, 0
    if nav then nav.fin = nil end -- ((luft1) what a search in the net before said is said no more)
    local hinted = net.left > 0
    FS.Reset()
    if hinted then Told() end -- ((S4a-4) the run window's hint goes with the net it was about)
    if ctx then M.Drop(ctx) end
    local e = ns.PathsZone and ns.PathsZone(net.mapID)
    local f = FS.Shared(net.mapID)
    if not e then
        if not f then return end -- (no piece in this zone yet: no net; 50 new ones build it)
        e = FS.NONE -- ((S4a-4) none of your own, but shared ones: a net of those)
    end
    ctx = ctx or M.New()
    M.BuildStart(ctx, e, f)
    FS.Building(f)
    net.building, net.t0 = true, GetTime()
    diag.builds = diag.builds + 1
    work:Show()
end

-- The ordinary new build (50 new pieces): the net in use stays in use
-- until the new one is done; it is written into the other set
Rebuild = function()
    local e = ns.PathsZone and ns.PathsZone(net.mapID)
    local f = FS.Shared(net.mapID)
    if not e and f then e = FS.NONE end
    if not (e and ctx) then return BuildAnew() end
    net.fresh, net.tries = 0, 0
    M.BuildStart(ctx, e, f)
    -- ((S4a-4; R1 M1) the net in use keeps its stamp, the build gets its own)
    FS.Building(f)
    net.building, net.t0 = true, GetTime()
    diag.builds = diag.builds + 1
    work:Show()
end

-- No S1 work any more (the run ended, the option is off, nothing is shown):
-- the way is taken back and hidden in this frame; (0.2.4 a9 R1) the net's lists stay for the next run, the option
-- off lets them go - also when no run is on. (Taking the hidden dots off the maps goes on in small steps, Route.lua.)
local function Release()
    if ns.db and ns.db.routeWaysOff then ctx = nil end
    if not nav then return end
    Withdraw()
    CancelRequest()
    nav.state = "none"
    nav, navRun = nil, nil
    disp.buf, disp.kind, disp.gen, disp.seg, disp.pos, disp.mi = nil, "none", -1, 1, 0, 1
    disp.tail = nil
    -- (0.2.4 a8, Codex N1) the thread's job lets the last centre line go; its own lists stay for the next run
    thread.c, threadWant = nil, nil
    read.state, read.points, read.n, read.source = "none", nil, 0, nil
    -- (0.2.4 a9 R1, Codex M2) the build's and the search's lists stay from run to run, no net in use: a run made them
    -- anew - about 2.8 MB for a net of 8,000 squares, and the garbage collector's steps for them fell into S1's steps.
    -- They are written over (8,000 squares and 20,000 edges at the most); what they held of the run goes (its
    -- navigation, the keep's: the last centre line is let go, a8 N1). The option off lets them go too (Codex R3-M2).
    if ctx and not (ns.db and ns.db.routeWaysOff) then
        M.Drop(ctx)
        ctx.q.nav = nil
        if ctx.keepJob then ctx.keepJob.nav = nil end
    else
        ctx = nil
    end
    net.mapID, net.ready, net.building, net.over, net.fresh = nil, false, false, nil, 0
    FS.Leave()
    if ns.PathsListen then ns.PathsListen(nil) end
    if ns.WaysReceive and ns.WaysReceive.Listen then ns.WaysReceive.Listen(nil) end
    Told()
    M.ter.Drive(false)
    M.ter.Unlocks()
    if not (drawer and drawer.Pending()) then work:Hide() end
end

local function Begin(run)
    nav = { core = M.NewNav(), state = "none", asked = false, node = nil, nx = nil, ny = nil, tmap = nil, source = nil, stamp = -1,
        res = "other", direct = false, hint = false, fin = nil, left = false } -- ((luft1) the final result, see FS.Final)
    navRun = run
    net.mapID, net.ready, net.building, net.over, net.fresh = nil, false, false, nil, 0
    FS.Leave()
    req.active, keeping = false, false
    if ns.PathsListen then ns.PathsListen(OnPaths) end
    if ns.WaysReceive and ns.WaysReceive.Listen then ns.WaysReceive.Listen(FS.OnShared) end
    M.ter.Drive(true) -- ((t2a) while a run uses S1, its work frame gives Terrain.lua's loader its time)
end

-- Does the run show its way at all? The option, a target, and the line's head or the arrow shown.
local function Wanted(run)
    local db = ns.db
    if not (db and run and run == ns.run) or db.routeWaysOff then return false end
    if not (run.targetPoint and run.target and run.path) then return false end
    if not db.arrowHidden then return true end
    if ns.RouteLineLength and ns.RouteLineLength() == "off" then return false end
    return not (db.routeLineHidden and db.routeLineMiniHidden)
end

-- (0.2.4 r1, Codex S1-M1) Where you are now, read as the head's tick reads it: the zone
-- (the game's map of you while it is the node's zone, else Paths' zone under a continent's
-- map) and the instance. nil when your place cannot be read. Read anew at every call, not
-- once a frame: a zone change and a reader in the same frame must not see the old way.
local function Here(tmap)
    local px, py, inst
    if HBD then px, py, inst = HBD:GetPlayerWorldPosition() end
    if px == nil or AnySecret("ways", px, py, inst) or type(px) ~= "number" or type(py) ~= "number" then return end
    local mapID = ns.PlayerMap and ns.PlayerMap()
    if mapID ~= tmap and ns.GetPlayerPos then mapID = ns.GetPlayerPos() end
    if type(mapID) ~= "number" or AnySecret("ways", mapID) then return end
    return mapID, inst
end

---------------------------------------------------------------------------
-- (0.2.6-t2a; concept "Gelände T2" F2, F2.1, F2.2, F2.3 with Codex' five checks; order of 30.11.2026 with its
-- Nachträge 1 and 2) The terrain's part of the way to the target: where S1 only ESTIMATES the way, a search over
-- the zone's squares (WaysTerrain.lua) finds a way around what the terrain data (Terrain.lua, T1) calls blocked.
--
-- WHAT IS SEARCHED (F2.1 R2-M2) - chosen on the drawing as it is without the terrain:
--   "way"     a way of the net is shown with its thread: every stretch of it made of guessed connectors (CON) and
--             the bits from you and to the node (-1), one after another, 40 yd or more together. The guessed way
--             back up a fall (GREV) is never searched and parts two stretches (25 yd CON + 25 yd GREV: nothing).
--   "direct"  S1's final result says that no usable way leads to the target (nonet, noentry, noexit, parts,
--             nodirected, same, long - FS.KIND knows none of them): from you to the node.
--   Nothing is searched for "near", "pending", "other", the straight line while a thread is made, with the
--   option "Route around terrain (estimated)" or S1's own option off, in a city or a zone without terrain data.
-- A SECTION is one such stretch. Its search runs from the square of its start to the square of its end. The
-- sections of a way wait in their order (the nearest first); two at the most are OPEN (waiting or being
-- searched), one is searched at a time, the next moves up by itself when one is done. A section further on that
-- is open while a nearer one comes back (its lock ended) is put back (displaced) and comes again later.
-- JOBS (F2.1 R2-M3, F2.2 R3-M2). Every search gets a running number; a section has exactly one valid number.
-- A search may only be used while its number is the section's, the run, the base (the way's generation and its
-- thread, or the target) and the net's epoch are the ones it began with, and - when it asked the net for an edge
-- - the net's revision too; the zone's squares must still be unpacked. Anything else: the search ends as
-- "stale", nothing of it is shown. Another target, another zone, the run's end: everything is dropped
-- (discarded). Drawing the same base again begins nothing.
-- WHAT IS SHOWN (F2 §2). The sections found are put into ONE list of points with the rest of the drawing - the
-- thread's points, and in place of each section its way around (the squares' middles, pulled straight where the
-- terrain allows) - with the yards along it. The maps, the arrow, the progress and the 25 yd of the way taken
-- back all read this one list (the display's kind "ter"): M.Progress on it, the navigation's rest worked out
-- from it. Without a way of the net ("direct") it is: you, the way around, the node - shown as a way to the
-- maps, the run window says "Path: estimated way around terrain". More than 25 yd off it: taken back, asked
-- anew from where you are at the next head tick.
-- A section that fails (no way, the limit of 8,000 squares, 2 s) leaves its stretch as it was; it is not tried
-- again for the same target and net revision until you are 50 yd from where you were. A zone still being
-- unpacked is no failure: the sections wait and begin when Terrain.lua says "ready".
-- WITHDRAWAL (F2 §3). Whatever takes the way back takes this back in the same frame (Withdraw: the shared
-- pieces gone or no longer released, other saved data, a piece that changed its direction). A new revision of
-- the net: a section whose search was given an edge of the net is shown no more at once and searched again.
-- THE ARROW'S END (F2.2 R3-M1, F2.3 R4-M1; Nachtrag 2 N1: always, whatever the terrain option says). The arrow
-- turns to the node itself only while the point 30 yd ahead lies on the last bit to the node AND on the last
-- straight piece of the drawing: from the node back, the turns of the drawing are summed up; turns closer than
-- 10 yd to each other are one arc and count as a whole; where the sum reaches 10 degrees the straight piece
-- begins (at the arc's end towards the node).
-- THE LOADER (Nachtrag 2, part A). S1's work frame is the one place that gives Terrain.lua's unpacking its time
-- while a run uses S1: after S1's own steps, what is left of the frame's 1.0 ms less the 0.25 ms kept back - or,
-- when S1 had nothing to do, the loader's own 1.25 ms. Through ns.TerrainStep(deadline) and
-- ns.TerrainSetDriver(on) alone (TR.Loader, TR.Drive) - while Terrain.lua has neither, nothing is driven.
---------------------------------------------------------------------------
M.ter = { any = false, shownDirect = false, driver = false, SECONDS = 2, LOCK_YARDS = 50, LOADER_MS = 1.25 }
;(function()
    local TR, WT = M.ter, ns.WaysTerrain
    local atan2, abs = math.atan2, math.abs
    local SEL = { [-1] = true, [CON] = true }
    local TOL, EPS, UNIT, CAP = math.rad(10) - 1e-9, 1e-6, 10, 32
    -- (/gcr paths diag) searches begun; found; no way; at the limit; out of time; ended because the net or the
    -- squares were others; dropped with their target; squares taken off the lists, the most in one search;
    -- sections shown; sections put back for a nearer one; the loader's steps and its longest
    TR.d = { searches = 0, found = 0, exhausted = 0, limit = 0, time = 0, stale = 0, discarded = 0, pops = 0, most = 0,
        shown = 0, displaced = 0, loads = 0, loadPeak = 0 }
    TR.S = WT and WT.New() or nil
    -- (build check M1) the stretches of the way shown: as many as it has - no upper bound; the tables are made
    -- when a way first needs them and kept (eight to begin with). Only two of them are open at a time (TR.Open).
    TR.secs, TR.nsec = {}, 0
    for i = 1, 8 do TR.secs[i] = { wx = {}, wy = {}, n = 0, state = "none", job = 0 } end
    TR.locks, TR.lockAt = {}, 0
    for i = 1, 8 do TR.locks[i] = { node = false } end
    TR.view = { wx = {}, wy = {}, cum = {}, raw = {}, n = 0, len = 0, tail = 0, yards = 0 }
    TR.back = { wx = {}, wy = {}, cum = {}, raw = {}, n = 0, len = 0, tail = 0, yards = 0 }
    TR.nav = { front = TR.view, pos = 0, seg = 1, rest = 0, offD = 0, on = true }
    TR.baseT, TR.scanT, TR.compT = { id = 0 }, {}, {}
    TR.base, TR.baseId, TR.jobNo = nil, 0, 0
    TR.cur, TR.scan, TR.conv, TR.comp, TR.loading, TR.noMask = nil, nil, nil, nil, nil, nil
    TR.px, TR.py, TR.stamp, TR.at = 0, 0, -1, 0

    -- Is the terrain used at all? The one place that asks (Nachtrag 1): Terrain.lua's answer when it has one,
    -- until then: its option on and S1's own option on.
    function TR.Enabled()
        if not WT then return false end
        if ns.TerrainEnabled then return ns.TerrainEnabled() == true end
        local db = ns.db
        return db ~= nil and not db.routeTerrainOff and not db.routeWaysOff
    end
    -- The zone's squares: "ready", "load" (being unpacked - Terrain.lua says when they are), false (a city, no
    -- data, another size)
    function TR.Mask(mapID)
        if not (mapID and ns.TerrainReady and ns.TerrainRequest and ns.TerrainClass) then return false end
        if ns.TerrainReady(mapID) then return "ready" end
        if not TR.listening and ns.TerrainListen then
            TR.listening = true
            ns.TerrainListen(function(what, id)
                if what ~= "ready" then return end
                TR.noMask = nil
                if TR.loading then
                    -- (once: whatever waited begins now; another zone's squares: asked for again at the next step)
                    TR.loading = nil
                    work:Show()
                end
            end)
        end
        if ns.TerrainRequest(mapID) then return ns.TerrainReady(mapID) and "ready" or "load" end
        return false
    end
    TR.class = function(x, y, dir) return ns.TerrainClass(TR.map, x, y, dir) end
    -- a known directed edge of the net in use makes this step: ridden, or the regular way back (yours or a shared
    -- one let in - the net's own order). A guessed connector or a guessed way back frees nothing.
    TR.free = function(x, y, dir)
        local set = TR.set
        if not set then return false end
        local ka = y * GRID + x
        local flag = M.Edge(set, ka, ka + ((dir - dir % 3) / 3 - 1) * GRID + dir % 3 - 1)
        if not flag then return false end
        local k = flag % 8
        return k == OBS or k == REV
    end
    local function Set() return (net.ready and ctx and ctx.active ~= 0) and ctx.sets[ctx.active] or nil end

    -- The last straight piece of a list of points drawn (see above): its yards, and the points looked at (32 at
    -- the most - then it begins where the look ended). A centre line's or thread's view is read in the zone's
    -- yards (no point is put into world yards for it), any other list as it is.
    function TR.Straight(v)
        local n = v.n
        TR.reads = 0
        if n < 3 then return v.len, n end
        local c, cum = v.centre, v.cum
        local xs, ys, dk
        if c then xs, ys, dk = c.x, c.y, c.dk else xs, ys = v.wx, v.wy end
        local k1, k0 = dk and dk[n] or n, dk and dk[n - 1] or n - 1
        local bx, by = xs[k1] - xs[k0], ys[k1] - ys[k0]
        local stop = n - CAP
        if stop < 2 then stop = 2 end
        local sum, unit, lastCum, reads = 0, nil, nil, 0
        local i = n - 1
        TR.reads = 0
        while i >= stop do
            local ki, kp = dk and dk[i] or i, dk and dk[i - 1] or i - 1
            local ax, ay = xs[ki] - xs[kp], ys[ki] - ys[kp]
            if ax * ax + ay * ay > 1e-9 then
                if bx * bx + by * by > 1e-9 then
                    local turn = abs(atan2(ax * by - ay * bx, ax * bx + ay * by))
                    if turn > EPS then
                        -- (the arc this turn belongs to: the turns before it - nearer the node - within 10 yd)
                        local ci = cum[i]
                        reads = reads + 1
                        if not (unit and lastCum - ci <= UNIT) then unit = i end
                        lastCum = ci
                        sum = sum + turn
                        if sum >= TOL then
                            TR.reads = reads + 1
                            return v.len - cum[unit], n - i + 1
                        end
                    end
                end
                bx, by = ax, ay
            end
            i = i - 1
        end
        TR.reads = reads + 1
        if stop == 2 then return v.len, n end
        return v.len - cum[stop], n - stop + 1
    end
    -- the arrow's end on a list drawn: the last bit to the node, where it is straight (and the points looked at)
    -- (TR.tails, TR.cut: the drawings asked, and those whose last bit is not straight all along - only there the
    -- arrow's end is another than before T2)
    TR.tails, TR.cut = 0, 0
    function TR.Tail(v)
        local s, pts = TR.Straight(v)
        local t = v.tail
        TR.tails = TR.tails + 1
        if s < t - 1e-6 then
            TR.cut = TR.cut + 1
            return s, pts
        end
        return t, pts
    end

    -- a search that is going on ends from outside
    local function Discard(why)
        if TR.cur then
            TR.d[why] = TR.d[why] + 1
            TR.d.pops = TR.d.pops + TR.S.pops
            TR.S.done = true
            TR.cur = nil
        end
    end
    -- nothing of the terrain is planned, searched or shown any more (the display, when it was the terrain's own
    -- list, is the straight line until whoever called shows something)
    function TR.Reset()
        Discard("discarded")
        for i = 1, TR.nsec do TR.secs[i].state = "none" end
        TR.nsec, TR.base, TR.scan, TR.conv, TR.comp, TR.loading = 0, nil, nil, nil, nil, nil
        TR.any = false
        if disp.kind == "ter" then disp.buf, disp.kind, disp.tail = nil, "straight", nil end
        if TR.shownDirect then
            TR.shownDirect = false
            if drawer then drawer.Hide() end
        end
    end
    -- taken back, in this frame
    function TR.Gone()
        local was = TR.shownDirect
        TR.Reset()
        if was then
            read.pub = read.pub + 1
            Told()
        end
    end

    -- Is the base the sections were planned for still what is there?
    function TR.BaseHolds()
        local b = TR.base
        if not (b and nav and b.run == gen) then return false end
        if b.kind == "way" then
            return nav.core.state == "net" and nav.core.gen == b.gen and threadAsk == b.ask
        end
        return nav.core.state ~= "net" and nav.node == b.node and nav.nx == b.nx and nav.ny == b.ny and nav.tmap == b.tmap
            and nav.inst == b.inst and net.mapID == b.map
    end
    local function NewBase(kind)
        local b = TR.baseT
        TR.baseId = TR.baseId + 1
        b.id, b.kind, b.run, b.map = TR.baseId, kind, gen, net.mapID
        TR.base, TR.any = b, true
        return b
    end

    -- the locks: a search that failed, for the same target and revision of the net, until you are 50 yd away
    local function Locked(sec, px, py)
        local reach = TR.LOCK_YARDS * TR.LOCK_YARDS
        for i = 1, 8 do
            local e = TR.locks[i]
            if e.node and e.node == nav.node and e.rev == net.rev and e.map == net.mapID and e.gx == sec.gx and e.gy == sec.gy
                and ((not e.fixed and not sec.fixed) or (e.fixed and sec.fixed and e.sx == sec.sx and e.sy == sec.sy)) then
                local dx, dy = px - e.px, py - e.py
                if dx * dx + dy * dy <= reach then return true end
            end
        end
        return false
    end
    local function Lock(sec)
        TR.lockAt = TR.lockAt % 8 + 1
        local e = TR.locks[TR.lockAt]
        e.node, e.rev, e.map, e.gx, e.gy, e.sx, e.sy, e.fixed, e.px, e.py = nav.node, net.rev, net.mapID, sec.gx, sec.gy, sec.sx, sec.sy,
            sec.fixed, TR.px, TR.py
    end
    function TR.Unlocks() for i = 1, 8 do TR.locks[i].node = false end end

    -- The two nearest sections that still want a search are open; one that is open further on goes back
    function TR.Open()
        local want, any = 0, false
        for i = 1, TR.nsec do
            local sec = TR.secs[i]
            local s = sec.state
            if s == "wait" or s == "open" or s == "run" then
                want = want + 1
                if want <= 2 then
                    if s == "wait" then sec.state = "open" end
                    any = true
                elseif s ~= "wait" then
                    if s == "run" then Discard("discarded") end
                    sec.state = "wait"
                    TR.d.displaced = TR.d.displaced + 1
                end
            end
        end
        if any then work:Show() end
    end
    -- how many are open, and how many wait behind them (the tests)
    function TR.Count()
        local open, wait = 0, 0
        for i = 1, TR.nsec do
            local s = TR.secs[i].state
            if s == "open" or s == "run" then open = open + 1 elseif s == "wait" then wait = wait + 1 end
        end
        return open, wait
    end

    local function NewSection(direct, fixed, sx, sy, gx, gy, a, b)
        local n = TR.nsec + 1
        local sec = TR.secs[n]
        if not sec then
            sec = { wx = {}, wy = {}, n = 0, state = "none", job = 0 }
            TR.secs[n] = sec
        end
        TR.nsec = n
        sec.direct, sec.fixed, sec.sx, sec.sy, sec.gx, sec.gy, sec.a, sec.b = direct, fixed, sx, sy, gx, gy, a, b
        sec.n, sec.job, sec.usedNet, sec.vis, sec.inc, sec.counted = 0, 0, false, false, false, false
        sec.state = Locked(sec, TR.px, TR.py) and "locked" or "wait"
        return sec
    end

    -- A way of the net is shown with its thread (ThreadWork): its sections are looked for, in steps
    function TR.Based()
        if TR.any then TR.Reset() end
        if not (TR.Enabled() and nav and nav.core.state == "net") then return end
        if not TR.Mask(net.mapID) then return end
        local b = NewBase("way")
        b.gen, b.ask, b.thread = nav.core.gen, threadAsk, disp.kind == "thread"
        b.view = disp.buf
        local sc = TR.scanT
        sc.i, sc.from = 2, nil
        TR.scan = sc
        work:Show()
    end
    local function ScanStep(budget)
        local sc, c = TR.scan, nav.core.cf
        local kind, raw, cn = c.kind, c.raw, c.n
        local i, from, used, done = sc.i, sc.from, 0, false
        local behind = nav.core.front.yards - nav.core.rest
        while used < budget do
            if i > cn + 1 then
                done = true
                break
            end
            if i <= cn and SEL[kind[i]] then
                if not from then from = i - 1 end
            elseif from then
                local to = i - 1
                if raw[to] - raw[from] >= M.PALE_YARDS and raw[to] > behind then
                    NewSection(false, from ~= 1, floor(c.x[from] / TILE), floor(c.y[from] / TILE), floor(c.x[to] / TILE), floor(c.y[to] / TILE),
                        raw[from], raw[to])
                end
                from = nil
            end
            i = i + 1
            used = used + 1
        end
        sc.i, sc.from = i, from
        if done then
            TR.scan = nil
            TR.Open()
        end
        return used + 1
    end

    -- No usable way leads to the target (the head tick): one section from you to the node
    local function Direct(px, py)
        local b = TR.base
        if b and b.kind == "direct" and TR.BaseHolds() then
            local sec = TR.secs[1]
            local s = sec.state
            if not ((s == "failed" or s == "locked") and not Locked(sec, px, py)) then return end
        elseif TR.noMask == net.mapID then
            return
        end
        if TR.any then TR.Reset() end
        local mask = TR.Mask(net.mapID)
        if not mask then
            TR.noMask = net.mapID
            return
        end
        local mapID, zx, zy
        if ns.GetPlayerPos then mapID, zx, zy = ns.GetPlayerPos() end
        if mapID ~= net.mapID or type(zx) ~= "number" or type(zy) ~= "number" then return end
        local w, h = net.w, net.h
        b = NewBase("direct")
        b.node, b.nx, b.ny, b.tmap, b.inst = nav.node, nav.nx, nav.ny, nav.tmap, nav.inst
        local sec = NewSection(true, false, floor(zx * w / TILE), floor(zy * h / TILE), floor(nav.nx * w / TILE), floor(nav.ny * h / TILE), 0, 0)
        sec.pwx, sec.pwy, sec.twx, sec.twy = px, py, navRun.targetPoint.wx, navRun.targetPoint.wy
        TR.Open()
    end

    -- your place on the list shown, forwards (M.Progress, as on a way of the net). Without a way of the net: once a frame.
    function TR.Follow(px, py)
        local tn = TR.nav
        M.Progress(tn, px, py)
        return tn.on
    end
    function TR.FollowDirect(px, py)
        local now = GetTime()
        if TR.stamp ~= now then
            TR.stamp = now
            local tn = TR.nav
            M.Progress(tn, px, py)
            disp.pos, disp.seg = tn.pos, tn.seg
            read.seg, read.pos = disp.seg, disp.pos
        end
        return TR.nav.on
    end
    -- Is the way around shown (without a way of the net) the one to the run's target of now? (its readers ask)
    function TR.Valid(run)
        if not (nav and TR.shownDirect) then return false end
        local tp
        if run and run == navRun and run == ns.run then tp = run.targetPoint end
        local node = tp and tp.node
        if node and node == nav.node and node == run.target and tp.mapID == nav.tmap and node.x == nav.nx and node.y == nav.ny
            and run.instance == nav.inst and TR.Enabled() and TR.BaseHolds() then
            local mapID, inst = Here(nav.tmap)
            if mapID == nav.tmap and mapID == net.mapID and inst == nav.inst then return true end
        end
        TR.Gone()
        nav.node = nil
        return false
    end

    -- The head tick (after S1's own): what is planned without a way of the net, the locks, the option
    function TR.Tick(px, py)
        TR.px, TR.py = px, py
        if not TR.Enabled() then
            if TR.any then TR.Off() end
            return
        end
        if nav.core.state == "net" then
            -- (a way of the net: its sections were planned when its thread was shown; a lock that ended)
            local again = false
            for i = 1, TR.nsec do
                local sec = TR.secs[i]
                if (sec.state == "locked" or sec.state == "failed") and not Locked(sec, px, py) then sec.state, again = "wait", true end
            end
            if again then TR.Open() end
            return
        end
        local res = FS.Under(px, py)
        if TR.shownDirect then
            if res == "other" then
                -- (nothing can be said of the way any more. Within 50 yd of the node the way around stays, as a
                -- way of the net that is shown stays there)
                TR.Gone()
            elseif TR.FollowDirect(px, py) then
                return
            else
                -- (more than 25 yd off the way around: taken back, asked anew from here - below)
                TR.Gone()
            end
        end
        if FS.KIND[res] ~= nil then
            if TR.any and res ~= "pending" then TR.Reset() end
            return
        end
        Direct(px, py)
    end

    -- the option was turned off (or S1's): what the terrain shows goes now; the thread again where there is one
    function TR.Off()
        local b = TR.base
        if b and b.kind == "way" and disp.kind == "ter" and nav and nav.core.state == "net" and TR.BaseHolds() then
            local view, kind = b.view, b.thread and "thread" or "centre"
            TR.Reset()
            PublishDisplay(view, kind, true)
            disp.StyleMake()
        else
            TR.Gone()
        end
    end

    -- A new revision of the net is in use (Step, the build's end)
    function TR.NetChanged()
        if not TR.any then return end
        local b = TR.base
        local changed = false
        for i = 1, TR.nsec do
            local sec = TR.secs[i]
            if (sec.state == "found" or sec.state == "conv") and sec.usedNet then
                if sec.vis then changed = true end
                if TR.conv == sec then TR.conv = nil end
                sec.state, sec.vis, sec.inc = "wait", false, false
            elseif sec.state == "failed" or sec.state == "locked" then
                sec.state = "wait"
            end
        end
        if changed then
            TR.comp = nil
            if b.kind == "way" and TR.BaseHolds() and disp.kind == "ter" then
                -- (the stretch is shown no more, in this frame: the thread; what else was found is put in again)
                PublishDisplay(b.view, b.thread and "thread" or "centre", true)
                disp.StyleMake()
                for i = 1, TR.nsec do
                    if TR.secs[i].state == "found" then
                        TR.StartComp()
                        break
                    end
                end
            else
                TR.Gone()
            end
        end
        if TR.any then TR.Open() end
    end

    ---------------------------------------------------------------- the search of a section, in steps
    local function Begin(sec)
        local mask = TR.Mask(net.mapID)
        if mask ~= "ready" then
            if mask == "load" then
                TR.loading = net.mapID
            else
                TR.noMask = net.mapID
                TR.Gone()
            end
            return false
        end
        local S = TR.S
        TR.jobNo = TR.jobNo + 1
        sec.job, sec.state, sec.t0 = TR.jobNo, "run", GetTime()
        S.job, S.run, S.base, S.epoch, S.rev = TR.jobNo, gen, TR.base.id, net.epoch, net.rev
        TR.map, TR.set = net.mapID, Set()
        WT.Start(S, sec.sx, sec.sy, sec.gx, sec.gy, TR.class, TR.set and TR.free or nil)
        S.opsKind = nil
        TR.cur, TR.at = sec, GetTime()
        TR.d.searches = TR.d.searches + 1
        return true
    end
    -- may the search going on still be used? (asked before every step of it and before its result is)
    function TR.JobHolds(sec)
        local S = TR.S
        if sec.job ~= S.job or S.run ~= gen or not TR.base or S.base ~= TR.base.id or S.epoch ~= net.epoch then return false end
        if TR.map ~= net.mapID or not ns.TerrainReady(TR.map) then return false end
        if S.rev ~= net.rev then
            if S.asked then return false end
            -- (the net was not asked so far: from here on the net in use now is)
            S.rev = net.rev
            TR.set = Set()
            S.free = TR.set and TR.free or nil
        end
        return true
    end
    local function Stale(sec)
        Discard("stale")
        sec.state = "wait"
        TR.Open()
    end
    local function Fail(sec, why)
        local S = TR.S
        TR.d[why] = TR.d[why] + 1
        TR.d.pops = TR.d.pops + S.pops
        if S.pops > TR.d.most then TR.d.most = S.pops end
        S.done = true
        TR.cur = nil
        sec.state = "failed"
        Lock(sec)
        TR.Open()
    end
    local function Finish(sec)
        local S = TR.S
        if S.result ~= "found" then return Fail(sec, S.result) end
        TR.d.found = TR.d.found + 1
        TR.d.pops = TR.d.pops + S.pops
        if S.pops > TR.d.most then TR.d.most = S.pops end
        TR.cur = nil
        sec.usedNet, sec.rev, sec.state, sec.n = S.usedNet, net.rev, "conv", 0
        TR.conv, TR.ci = sec, 2
        TR.Open()
    end
    -- the way found, its squares' middles in world yards (without the first and the last: the stretch's own ends)
    local function ConvStep(budget)
        local sec, S = TR.conv, TR.S
        local w, h, mapID = net.w, net.h, TR.map
        local qx, qy, last = S.qx, S.qy, S.qn - 1
        local i, used = TR.ci, 0
        while i <= last and used < budget do
            local ax, ay = Conv((qx[i] + 0.5) * TILE / w, (qy[i] + 0.5) * TILE / h, mapID)
            if type(ax) ~= "number" or type(ay) ~= "number" then
                TR.conv = nil
                sec.state = "failed"
                Lock(sec)
                return used + 1
            end
            local n = sec.n + 1
            sec.n, sec.wx[n], sec.wy[n] = n, ax, ay
            i = i + 1
            used = used + 1
        end
        TR.ci = i
        if i > last then
            TR.conv = nil
            sec.state = "found"
            if not sec.direct then
                -- (where the stretch lies on the drawing: the thread's yards of its ends)
                local sa, sb = sec.a, sec.b
                if TR.base.thread then
                    local mi = disp.mi
                    sa, sb = ThreadAt(sa), ThreadAt(sb)
                    disp.mi = mi
                end
                sec.sa, sec.sb = sa, sb
            end
            TR.StartComp()
        end
        return used + 1
    end

    ---------------------------------------------------------------- the one list of points, in steps
    function TR.StartComp()
        local c = TR.compT
        c.ph = 0
        TR.comp = c
        work:Show()
    end
    local function Emit(o, x, y, raw)
        local n = o.n
        if n > 0 then
            local dx, dy = x - o.wx[n], y - o.wy[n]
            local d = sqrt(dx * dx + dy * dy)
            if d < 1e-6 then
                if raw then o.raw[n] = raw end
                return
            end
            n = n + 1
            o.cum[n] = o.cum[n - 1] + d
        else
            n = 1
            o.cum[1] = 0
        end
        o.wx[n], o.wy[n], o.raw[n], o.n = x, y, raw or false, n
    end
    -- the yards along the way of the net for the yards s along the base drawn (the thread: between its pairs)
    local function RawAt(c, s)
        if not TR.base.thread then return s end
        local er, es, en = thread.er, thread.es, thread.en
        if s <= es[1] then return er[1] - (es[1] - s) end
        if s >= es[en] then return er[en] + (s - es[en]) end
        local i = c.ri
        while i < en - 1 and es[i + 1] < s do i = i + 1 end
        c.ri = i
        local s0, s1 = es[i], es[i + 1]
        if s1 <= s0 then return er[i + 1] end
        return er[i] + (s - s0) * (er[i + 1] - er[i]) / (s1 - s0)
    end
    local function NextFound(c)
        local k = c.k + 1
        while k <= TR.nsec and TR.secs[k].state ~= "found" do k = k + 1 end
        c.k = k
        c.sec = k <= TR.nsec and TR.secs[k] or nil
        if c.sec then c.sec.inc = true end
    end
    -- the place on the base drawn at its yards s: between the points bi - 1 and bi
    local function BaseAt(bv, bi, s)
        local n = bv.n
        if bi <= 1 then return bv.wx[1], bv.wy[1] end
        if bi > n then return bv.wx[n], bv.wy[n] end
        local c0, c1 = bv.cum[bi - 1], bv.cum[bi]
        local t = c1 > c0 and (s - c0) / (c1 - c0) or 0
        if t < 0 then t = 0 elseif t > 1 then t = 1 end
        local ax, ay = bv.wx[bi - 1], bv.wy[bi - 1]
        return ax + t * (bv.wx[bi] - ax), ay + t * (bv.wy[bi] - ay)
    end
    local function Place()
        local tn, o = TR.nav, TR.view
        tn.front = o
        if TR.base.kind == "direct" then
            tn.pos, tn.seg, tn.rest, tn.offD, tn.on = 0, 1, o.len, 0, true
            TR.stamp = -1
            return 0
        end
        -- (by halves in the yards of the way of the net, which never fall: where you are on the new list)
        local core = nav.core
        local r = core.front.yards - core.rest
        local raw, lo, hi, looked = o.raw, 1, o.n - 1, 0
        while lo < hi do
            local m = floor((lo + hi) / 2)
            looked = looked + 1
            if raw[m + 1] > r then hi = m else lo = m + 1 end
        end
        local r0, r1 = raw[lo], raw[lo + 1]
        local t = r1 > r0 and (r - r0) / (r1 - r0) or 0
        if t < 0 then t = 0 elseif t > 1 then t = 1 end
        tn.seg, tn.pos = lo, o.cum[lo] + t * (o.cum[lo + 1] - o.cum[lo])
        tn.rest, tn.offD, tn.on = core.rest, core.offD, core.on
        return looked
    end
    local function CompStep(budget)
        local c, o, b = TR.comp, TR.back, TR.base
        local way = b.kind == "way"
        local bv = way and b.view or nil
        local used = 0
        if c.ph == 0 then
            o.n, c.bi, c.k, c.ri = 0, 1, 0, 1
            for i = 1, TR.nsec do TR.secs[i].inc = false end
            NextFound(c)
            if not c.sec then
                TR.comp = nil
                return 1
            end
            c.ph = way and 1 or 2
            return 1
        end
        if c.ph == 1 then
            -- the base's points up to the next section (or to its end)
            local sec = c.sec
            local limit = sec and sec.sa - 1e-6 or huge
            local bi, bn, bcum = c.bi, bv.n, bv.cum
            while bi <= bn and bcum[bi] < limit do
                if used >= budget then
                    c.bi = bi
                    return used
                end
                Emit(o, bv.wx[bi], bv.wy[bi], RawAt(c, bcum[bi]))
                bi = bi + 1
                used = used + 1
            end
            c.bi = bi
            c.ph = sec and 2 or 6
            return used + 1
        end
        local sec = c.sec
        if c.ph == 2 then
            if way then
                local x, y = BaseAt(bv, c.bi, sec.sa)
                Emit(o, x, y, sec.a)
            else
                Emit(o, sec.pwx, sec.pwy, 0)
            end
            sec.ca, c.j0, c.j, c.ph = o.cum[o.n], o.n, 1, 3
            return 2
        end
        if c.ph == 3 then
            local j = c.j
            while j <= sec.n and used < budget do
                Emit(o, sec.wx[j], sec.wy[j], false)
                j = j + 1
                used = used + 1
            end
            c.j = j
            if j > sec.n then c.ph = 4 end
            return used + 1
        end
        if c.ph == 4 then
            if way then
                -- (the base's points the section stands for are passed over)
                local bi, bn, bcum, limit = c.bi, bv.n, bv.cum, sec.sb + 1e-6
                while bi <= bn and bcum[bi] <= limit do
                    if used >= budget then
                        c.bi = bi
                        return used
                    end
                    bi = bi + 1
                    used = used + 1
                end
                c.bi = bi
                local x, y = BaseAt(bv, bi, sec.sb)
                Emit(o, x, y, sec.b)
            else
                Emit(o, sec.twx, sec.twy, nil)
                sec.b = o.cum[o.n]
            end
            sec.cb, c.f, c.ph = o.cum[o.n], c.j0 + 1, 5
            return used + 2
        end
        if c.ph == 5 then
            -- the yards along the way of the net for the section's points: spread along its own length
            local f, last = c.f, o.n - 1
            local ca, cb, a, bb = sec.ca, sec.cb, sec.a, sec.b
            while f <= last and used < budget do
                o.raw[f] = cb > ca and a + (bb - a) * (o.cum[f] - ca) / (cb - ca) or a
                f = f + 1
                used = used + 1
            end
            c.f = f
            if f > last then
                o.raw[o.n] = bb
                c.last = sec
                NextFound(c)
                c.ph = way and 1 or 6
            end
            return used + 1
        end
        -- (6) the list is whole: shown, if everything it was made for is still there
        -- ((0.2.6-t2, Sven's live test of m3) in two steps: first the arrow's end on the new list (6) - it reads
        -- only the list that is not shown yet -, then the showing itself (7). Both look whether everything the list
        -- was made for is still there: a step of other work may lie between them.)
        if net.pub.fz or net.bld.fz then FS.Foreign() end
        if not (TR.base == b and TR.BaseHolds() and TR.Enabled()) or o.n < 2 then
            TR.comp = nil
            if TR.base == b and not TR.BaseHolds() then TR.Reset() end
            return 1
        end
        for i = 1, TR.nsec do
            local s = TR.secs[i]
            if s.inc and s.state ~= "found" then
                TR.comp = nil
                TR.StartComp()
                return 1
            end
        end
        if c.ph == 6 then
            o.len = o.cum[o.n]
            local exit = huge
            if way then
                o.yards = nav.core.front.yards
                if c.last.b < nav.core.cf.raw[nav.core.cf.n] - 1e-6 then exit = bv.tail end
            else
                o.yards = o.len
            end
            local st, pts = TR.Straight(o)
            o.tail = st < exit and st or exit
            c.ph = 7
            return pts + 1
        end
        TR.comp = nil
        local pts = 0
        TR.back, TR.view = TR.view, o
        for i = 1, TR.nsec do
            local s = TR.secs[i]
            s.vis = s.inc
            if s.vis and not s.counted then
                s.counted = true
                TR.d.shown = TR.d.shown + 1
            end
        end
        used = pts + Place()
        used = used + PublishDisplay(o, "ter", o.tail)
        if not way then
            disp.gen = -1
            TR.shownDirect = true
        end
        used = used + select(2, disp.StyleMake())
        if not way then Told() end
        return used + 1
    end
    -- the base drawn's yards s on the list shown (the sections in it are longer or shorter than what they stand for)
    local function Map(s)
        local off = 0
        for i = 1, TR.nsec do
            local sec = TR.secs[i]
            if sec.vis then
                if s <= sec.sa then return s + off end
                if s < sec.sb then return sec.ca + (s - sec.sa) * (sec.cb - sec.ca) / (sec.sb - sec.sa) end
                off = sec.cb - sec.sb
            end
        end
        return s + off
    end
    -- (disp.StyleMake) the faint stretches of the list shown: the way's estimated stretches, where they lie on it
    -- - a section found is estimated as what it stands for was; without a way of the net all of it. Faint from
    -- 40 yd of the list on. Returns their number and whether they are others.
    function TR.Style(a, b)
        local n, changed, least = 0, false, M.PALE_YARDS
        local base = TR.base
        if not base then return 0, false end
        if base.kind == "direct" then
            local len = TR.view.len
            if len >= least then
                n = 1
                if a[1] ~= 0 or b[1] ~= len then a[1], b[1], changed = 0, len, true end
            end
            return n, changed
        end
        local rw, mi = disp.raw, disp.mi
        for i = 1, rw.n do
            local s0, s1 = rw.a[i], rw.b[i]
            if base.thread then s0, s1 = ThreadAt(s0), ThreadAt(s1) end
            s0, s1 = Map(s0), Map(s1)
            if s1 - s0 >= least then
                n = n + 1
                if a[n] ~= s0 or b[n] ~= s1 then a[n], b[n], changed = s0, s1, true end
            end
        end
        disp.mi = mi
        return n, changed
    end

    -- One step of the terrain's work (Step: after a request, the dots, the thread and a build): the kind of work
    -- and the pieces done, or nil - nothing to do now
    function TR.Step()
        if TR.base and not TR.BaseHolds() then
            TR.Gone()
            return 210, 1
        end
        if TR.scan then return 210, ScanStep(Ops(210, 64)) end
        if TR.conv then return 215, ConvStep(Ops(215, 4)) end
        if TR.comp then return 216, CompStep(Ops(216, 8)) end
        local now = GetTime()
        local sec = TR.cur
        if not sec then
            for i = 1, TR.nsec do
                if TR.secs[i].state == "open" then
                    sec = TR.secs[i]
                    break
                end
            end
            if not sec or TR.loading then return end
            if not Begin(sec) then return end
            return 211, 1
        end
        local S = TR.S
        if not TR.JobHolds(sec) then
            Stale(sec)
            return 211, 1
        end
        -- (the 2 s count only while the search could work: a build or a request before it holds its clock)
        if now - TR.at > 0.25 then sec.t0 = sec.t0 + (now - TR.at) end
        TR.at = now
        if now - sec.t0 > TR.SECONDS then
            Fail(sec, "time")
            return 211, 1
        end
        local kind = 210 + S.kind
        local stageStart = S.opsKind ~= kind
        S.opsKind = kind
        local n = Ops(kind, 32, stageStart)
        if kind == 211 then
            -- (the search itself in half steps: what a square costs differs by a factor of three from one place to
            -- the next - the net asked for an edge, a row of squares met for the first time - and a step must stay
            -- below 0.25 ms; measured, tools/ways_shared_sim.lua case=terrain. The frame's sum is what limits the work.)
            -- ((0.2.6-t2) down to one square a step: the least was eight)
            n = floor(n / 2)
            if n < 1 then n = 1 end
        end
        local used = WT.Step(S, n)
        if S.done then Finish(sec) end
        return kind, used
    end

    ---------------------------------------------------------------- Terrain.lua's loader in S1's frame
    -- a run uses S1 (or no longer): S1's work frame drives the loader from now on
    function TR.Drive(on)
        on = on and ns.TerrainStep ~= nil and ns.TerrainSetDriver ~= nil
        if on == TR.driver then return end
        TR.driver = on
        if ns.TerrainSetDriver then ns.TerrainSetDriver(on) end
        if on then work:Show() end
    end
    -- At the end of S1's work in a frame (Work): the loader's turn. `idle`: S1 had nothing to do in this frame -
    -- then the loader's own rule (1.25 ms, not counted as S1's); else what is left of S1's frame (counted in it).
    -- Returns the time it took.
    function TR.Loader(idle, left)
        if not (TR.driver and ns.TerrainStep) then return 0 end
        local room = idle and TR.LOADER_MS or left
        if room <= 0 then return 0 end
        -- (once a frame, whatever calls the work frame: a frame is one value of GetTime, as for S1's sum)
        local frame = GetTime()
        if TR.loadAt == frame then return 0 end
        TR.loadAt = frame
        local t0 = Clock()
        ns.TerrainStep(t0 + room)
        local ms = Clock() - t0
        TR.d.loads = TR.d.loads + 1
        if ms > TR.d.loadPeak then TR.d.loadPeak = ms end
        return ms
    end

    -- /gcr paths diag: the terrain's line (English, as the other diagnosis lines)
    function TR.Diag()
        local d = TR.d
        local mask = net.mapID and (ns.TerrainReady and ns.TerrainReady(net.mapID) and "ready" or (TR.loading and "being unpacked" or "none or not asked")) or "no run"
        print(("Gathercraft paths diag, terrain: %s; this zone's squares: %s; %d stretches shown around terrain; %d searches - %d found, %d no way (exhausted), %d at the limit of %d squares, %d out of time (%d s), %d net or squares changed (stamp invalid), %d dropped with their target; %d squares taken off the lists, %d the most in one search; %d put back for a nearer one; searching now: %s")
            :format(TR.Enabled() and "on" or "off", mask, d.shown, d.searches, d.found, d.exhausted, d.limit, WT and WT.LIMIT or 0, d.time, TR.SECONDS,
                d.stale, d.discarded, d.pops, d.most, d.displaced, TR.cur and "yes" or "no"))
    end
end)()

-- Is the way shown the way to the run's target of now, from where you are now? (every reader asks this first)
local function Valid(run)
    if net.pub.fz or net.bld.fz then FS.Foreign() end -- ((S4a-4) shared pieces that no longer hold: gone before anything is read)
    if not nav or nav.core.state ~= "net" then return false end
    local tp
    if run and run == navRun and run == ns.run then tp = run.targetPoint end
    local node = tp and tp.node
    if node and node == nav.node and node == run.target and tp.mapID == nav.tmap and node.x == nav.nx and node.y == nav.ny
        and run.instance == nav.inst and not (ns.db and ns.db.routeWaysOff) then
        -- the context of now: still in the net's zone and the instance the way was found in
        local mapID, inst = Here(nav.tmap)
        if mapID == nav.tmap and mapID == net.mapID and inst == nav.inst then return true end
    end
    Withdraw()
    -- (the next tick takes whatever node the run has then for a new one - also the old one again:
    -- nothing of the way that was shown is used for it)
    nav.node = nil
    return false
end

local function Follow(px, py)
    local now = GetTime()
    if nav.stamp ~= now then
        nav.stamp = now
        local core = nav.core
        M.Progress(core, px, py)
        if disp.kind == "ter" then
            -- ((t2a) the list with the ways around terrain is what you are followed on: the rest of the way, how
            -- far off it you are and the 25 yd are its own)
            local tn = M.ter.nav
            M.ter.Follow(px, py)
            core.rest, core.offD, core.on = tn.rest, tn.offD, tn.on
        end
        DisplayFollow()
        read.seg, read.pos = disp.seg, disp.pos
    end
    return nav.core.on
end

local function SourceText(percent)
    -- (0.2.6-s4a4-2: "ridden ways", not "your ridden ways" - the way may lead over ways others rode)
    if percent > 0 then return (L["Path: ridden ways (%d%% guessed)"]):format(percent) end
    return L["Path: ridden ways"]
end

local function Ask(px, py, instance)
    if req.active then CancelRequest() end
    -- where you are in the zone, as Paths reads it (the squares are cut from that)
    local mapID, zx, zy
    if ns.GetPlayerPos then mapID, zx, zy = ns.GetPlayerPos() end
    if mapID ~= net.mapID or type(zx) ~= "number" or type(zy) ~= "number" then return end
    local w, h = net.w, net.h
    local ax, ay = zx * w, zy * h
    req.active, req.stage = true, "query"
    req.gen, req.node, req.nx, req.ny, req.tmap = gen, nav.node, nav.nx, nav.ny, nav.tmap
    req.map, req.inst, req.rev, req.epoch = net.mapID, instance, net.rev, net.epoch
    req.field = floor(ay / TILE) * GRID + floor(ax / TILE)
    req.pwx, req.pwy, req.twx, req.twy = px, py, navRun.targetPoint.wx, navRun.targetPoint.wy
    req.t0, req.i = GetTime(), 0
    nav.asked, nav.ax, nav.ay = true, px, py
    diag.requests = diag.requests + 1
    M.QueryStart(ctx, nav.core, ax, ay, nav.nx * w, nav.ny * h, nav.core.have)
    work:Show()
end

-- The one place that asks. Called at every head tick of the run with what
-- Route read of your place (world yards and instance, or nil). Returns the
-- state for the line's head: "net", "line" or "none"; nil when S1 does nothing.
local function Tick(run, px, py, instance)
    if not Wanted(run) then
        if nav then Release() end
        return nil
    end
    if nav and navRun ~= run then Release() end
    if not nav then Begin(run) end
    if net.pub.fz or net.bld.fz then FS.Foreign() end -- (S4a-4)
    if net.pending then FS.Revise() end -- ((R1) the build a booked message waits for, 10 s after the one before)
    local tp = run.targetPoint
    local node = tp.node
    -- readable first: nothing is compared, rounded or worked out before
    if not px or AnySecret("ways", px, py, instance) or type(px) ~= "number" or type(py) ~= "number" then
        Withdraw()
        CancelRequest()
        nav.asked = false -- (readable again: asked anew)
        SetState("none")
        FS.Judge("other")
        return "none"
    end
    local nx, ny, tmap = node.x, node.y, tp.mapID
    -- the zone you are in: the game's map of you while it is the node's zone (a number, nothing is
    -- made for it); else where Paths says you are (it knows the zone under a continent's map)
    local mapID = ns.PlayerMap and ns.PlayerMap()
    if mapID ~= tmap and ns.GetPlayerPos then mapID = ns.GetPlayerPos() end
    if instance ~= run.instance or AnySecret("ways", nx, ny, tmap) or type(nx) ~= "number" or type(ny) ~= "number"
        or type(tmap) ~= "number" or type(mapID) ~= "number" then
        Withdraw()
        CancelRequest()
        nav.asked = false
        SetState(instance == run.instance and "line" or "none")
        FS.Judge("other")
        return nav.state
    end
    -- another node, or the same node at another place: nothing of the old one is kept
    if nav.node ~= node or nav.nx ~= nx or nav.ny ~= ny or nav.tmap ~= tmap or nav.inst ~= instance then
        Withdraw()
        CancelRequest()
        nav.node, nav.nx, nav.ny, nav.tmap, nav.inst = node, nx, ny, tmap, instance
        nav.core.have, nav.asked = false, false
        nav.fin = nil
    end
    -- the net is the one of the zone you are in, and only that zone's
    local w, h
    if ns.PathsZoneSize then w, h = ns.PathsZoneSize(mapID) end
    if mapID ~= tmap or not w then
        -- the node lies on another map (or this one has no size): the straight line as before
        Withdraw()
        CancelRequest()
        nav.asked = false
        if net.mapID and net.mapID ~= mapID then
            net.mapID, net.ready, net.building = nil, false, false
            FS.Leave()
            if ctx then M.Drop(ctx) end
        end
        SetState("line")
        FS.Judge("other")
        return "line"
    end
    if net.mapID ~= mapID then
        -- another zone: what was found in the old one is gone at once
        net.epoch = net.epoch + 1
        Withdraw()
        CancelRequest()
        nav.asked = false
        net.mapID, net.w, net.h = mapID, w, h
        nav.fin = nil
        FS.Leave() -- ((R1) what waited for a build in the zone you left is dropped)
        BuildAnew()
    end
    if nav.core.state == "net" then
        -- further off the way than 25 yd: it is taken back, and asked for anew from here
        if not Follow(px, py) then
            Withdraw()
            nav.asked = false
        else
            FS.Keep(px, py) -- (0.2.9-w1) the near rule and the length rule hold for the way shown too
        end
    end
    if nav.asked and not req.active and nav.core.state ~= "net" and nav.ax then
        -- No way is shown (none was found from where you asked), and you are a square's length from
        -- there: what was found for that place says nothing about this one - asked anew from here.
        -- (So the line finds your net again when you ride back onto it, not only at the next node.)
        local dx, dy = px - nav.ax, py - nav.ay
        if dx * dx + dy * dy >= TILE * TILE then nav.asked = false end
    end
    if net.ready and nav.fin and nav.core.state ~= "net" and not req.active then FS.Border(px, py) end
    if net.ready and not nav.asked and not net.over then Ask(px, py, instance) end
    if M.ter.any or not ns.db.routeTerrainOff then M.ter.Tick(px, py) end -- (t2a)
    SetState(nav.core.state == "net" and "net" or "line")
    FS.Judge(nil, px, py)
    return nav.state
end

-- A request is done: is its mark still the one of now?
local function MarkHolds(anySquare)
    local run = navRun
    local tp = run and run == ns.run and run.targetPoint
    if not (nav and tp and req.gen == gen and tp.node == req.node and tp.node.x == req.nx and tp.node.y == req.ny
        and tp.mapID == req.tmap and req.rev == net.rev and req.epoch == net.epoch and req.map == net.mapID
        and run.instance == req.inst) then
        return false
    end
    if anySquare then return true end
    -- the square you are in now is the one you asked from
    local mapID, zx, zy
    if ns.GetPlayerPos then mapID, zx, zy = ns.GetPlayerPos() end
    if type(mapID) ~= "number" or type(zx) ~= "number" or type(zy) ~= "number" or mapID ~= req.map then return false end
    return floor(zy * net.h / TILE) * GRID + floor(zx * net.w / TILE) == req.field
end

local function Drop()
    req.active = false
    diag.dropped = diag.dropped + 1
    if nav then nav.asked = false end
end

-- (0.2.4 a7, S1.1 B5, F4 §D, F4.1 §B/§D) The thread of the way shown: a job of its own, wanted at every way
-- published (and after a check that changed the anchors, T2). It works in steps like the rest, after a
-- request and after the maps' dots; on the one counter of its job. Done, and the way, its generation and
-- the centre line shown still the ones it was wanted for: shown (a display revision of its own). Given up
-- (the counter, the guard, an error): the centre line stays. A way of another generation, a check that
-- changed the anchors, a way taken back: the job is let go, it never shows anything.
local function ThreadWork(budget)
    if not (nav and nav.core.state == "net" and threadWant == nav.core.gen) then
        threadWant = nil
        return 0
    end
    local T = thread
    local used = 0
    if T.ask ~= threadAsk then
        T.ask = threadAsk
        M.ThreadStart(T, nav.core.cf, threadWant)
        used = 1
    end
    if T.state == "work" then used = used + M.ThreadStep(T, budget) end
    if T.state == "done" then
        threadWant = nil
        diag.threads, diag.booked = diag.threads + 1, diag.booked + T.used
        if T.repairs > 0 then diag.repaired = diag.repaired + 1 end
        diag.arcs, diag.sharp = diag.arcs + T.arcs, diag.sharp + T.sharp
        local g = T.gen
        if T.tries > 0 and diag.roundGen ~= g then diag.roundWays, diag.roundGen = diag.roundWays + 1, g end
        if T.arcs > 0 and diag.arcGen ~= g then diag.arcWays, diag.arcGen = diag.arcWays + 1, g end
        -- (0.2.4 a9, F4.6 §4) shown: the finished drawing with its arcs - the maps and the arrow read this one list
        if (disp.kind == "straight" or disp.kind == "centre") and disp.gen == nav.core.gen then
            used = used + PublishDisplay(T.f.view, "thread", true) -- ((t2a) with the arrow's end: the last straight piece)
            used = used + select(2, disp.StyleMake()) -- ((luft1) the faint stretches, on the thread)
            M.ter.Based() -- ((t2a) the stretches of this way that are searched around terrain)
            if diag.shownGen ~= g then
                diag.shown, diag.shownGen = diag.shown + 1, g
                if diag.wayGen ~= g then diag.ways, diag.wayGen = diag.ways + 1, g end
            end
        end
    elseif T.state == "failed" then
        threadWant = nil
        diag.booked = diag.booked + T.used
        if T.reason == "count" then
            diag.fellCount = diag.fellCount + 1
        elseif T.reason == "guard" then
            diag.fellGuard = diag.fellGuard + 1
        elseif T.reason ~= "short" then
            diag.fellOther = diag.fellOther + 1
        end
    end
    return used
end

-- One step of the work that is due. Returns the kind of work and the
-- operations used, or nil when there is none.
--   The order: a request goes first (it is short, and a way is waited for);
--   then the dots of a way that is shown; then a build (the ordinary one
--   works in the background - the net in use stays in use); last the hidden
--   dots that are to come off the maps.
local function Step()
    if not req.active then
        -- (first a request - below; then the dots of a way that is shown; then a build; last the hidden dots)
        local pending = drawer and drawer.Pending()
        if pending == 2 then
            convStep = M.convs -- (the maps' points of this step, see MAP_POINTS)
            return 202, drawer.Step(Ops(202, 1))
        end
        -- (S1.1 B5) the thread of the way shown, after the request and the dots (F4.1 §B: fourth)
        if threadWant then
            local used = ThreadWork(Ops(204, 50))
            if used > 0 then return 204, used end
        end
        if not net.building then
            -- ((t2a) the ways around terrain: after a request, the dots, the thread and a build)
            if M.ter.any then
                local kind, used = M.ter.Step()
                if kind then return kind, used end
            end
            if pending then return 203, drawer.Step(Ops(203, 2)) end
            return
        end
        local job = ctx.job
        M.BuildReady(ctx) -- ((luft2) a list's length first: stage 8, a kind of its own)
        local kind = job.phase + 1000 * job.stage -- (0.2.4 a9 R1: each stage of a phase its own setting)
        local stageStart = job.opsKind ~= kind
        job.opsKind = kind
        local before = ctx.active
        local used = M.BuildStep(ctx, Ops(kind, 400, stageStart))
        -- ((S4a-4) the shared pieces chosen again at the edges' limit: the build begins anew, with its own 5 s)
        if job.tries ~= net.tries then net.tries, net.t0 = job.tries, GetTime() end
        if job.done then
            net.building = false
            if job.over then
                -- above the limits: no net, the straight line
                net.ready, net.over = false, job.over
                FS.Reset()
                diag.over = diag.over + 1
                M.Drop(ctx)
                Withdraw()
                CancelRequest()
            elseif not FS.Fresh() or FS.Clash() then
                -- (R1 M1) what the build read no longer holds (another day, Use off and on, another store) - or
                -- (R2-M2) it has taken a shared piece where a piece of yours came meanwhile: its net is never used -
                -- the net in use, if there is one, stays the one it was; the build begins again
                ctx.active = before
                diag.stale = diag.stale + 1
                FS.Again()
            else
                net.ready, net.rev = true, net.rev + 1
                if nav then nav.asked = false end
                M.ter.NetChanged() -- (t2a)
                -- (S4a-4) the shared pieces in the net in use, and those left out at its limits (the run window says so)
                FS.Publish(job, ctx.sets[ctx.active])
                -- (a message booked while this build went on: its build, when it may begin)
                FS.Revise()
            end
        end
        return kind, used
    end
    do
        if req.stage == "query" then
            local q = ctx.q
            local kind = 100 + q.phase + 1000 * (q.stage or 0) -- (0.2.4 a9 R1: each stage its own setting)
            local stageStart = q.opsKind ~= kind
            q.opsKind = kind
            local used = M.QueryStep(ctx, Ops(kind, 200, stageStart))
            if q.done then
                -- ((luft1) a search that is done: its reason is the final result while no way is shown)
                if q.result == "net" then nav.fin = nil else nav.fin = q.reason end
                if q.result == "net" then
                    req.stage, req.i = "world", 0
                elseif nav.core.state == "net" and q.reason ~= "near" and MarkHolds(true) then
                    -- no new way for the node whose way is shown: the way shown stays, if the net of now allows all of its rest
                    req.stage, keeping = "keep", true
                    M.KeepStart(ctx, nav.core).early = false
                else
                    req.active = false
                    if nav.core.state == "net" then Withdraw() end
                end
            end
            return kind, used
        elseif req.stage == "world" then
            -- the points of the way in the coordinates the line is drawn in (as the head is: HereBeDragons, world yards)
            local b = nav.core.back
            local x, y, wx, wy, n = b.x, b.y, b.wx, b.wy, b.n
            local i = req.i
            local last = i + Ops(200, 4)
            if last > n then last = n end
            local w, h, mapID = net.w, net.h, req.map
            for j = i + 1, last do
                if j == 1 then
                    wx[j], wy[j] = req.pwx, req.pwy
                elseif j == n then
                    wx[j], wy[j] = req.twx, req.twy
                else
                    local ax, ay = HBD:GetWorldCoordinatesFromZone(x[j] / w, y[j] / h, mapID)
                    if type(ax) ~= "number" or type(ay) ~= "number" then
                        req.active = false
                        return 200, last - i
                    end
                    wx[j], wy[j] = ax, ay
                end
            end
            req.i = last
            if last == n then
                if MarkHolds() then
                    -- published: the buffers change places; what was shown before is hidden first
                    if nav.core.state == "net" and drawer then drawer.Hide() end
                    if M.ter.any then M.ter.Reset() end -- ((t2a) another way: nothing of the terrain's is its own)
                    M.Publish(nav.core)
                    -- (0.2.4 a9, F4.3 §1) shown: the straight line, as with the option off, until its thread is done
                    -- (the centre line stays inside: the thread is made from it, it is never drawn)
                    local c = nav.core.cf
                    c.conv, c.map, c.w, c.h = Conv, req.map, net.w, net.h
                    c.pwx, c.pwy, c.twx, c.twy = req.pwx, req.pwy, req.twx, req.twy
                    -- (M.displayCentreTest: only the pre-S1.1 steps that test the dots along a way shown - the centre
                    -- line as a8 showed it; the game never sets it)
                    local centre = M.displayCentreTest
                    disp.buf, disp.kind, disp.gen, disp.seg, disp.pos, disp.mi = centre and c.view or nil, centre and "centre" or "straight", nav.core.gen, 1, 0, 1
                    disp.tail = centre and M.ter.Tail(c.view) or nil -- ((t2a) the arrow's end on this drawing)
                    -- ((luft1) the way's estimated stretches, once; the faint ones of what is shown now)
                    local scanned = disp.StyleScan()
                    disp.StyleMake()
                    last = last + scanned
                    read.pub = read.pub + 1
                    -- (S1.1 B5, F4 §D) its thread: a job of its own, after this publication
                    threadWant, threadAsk = nav.core.gen, threadAsk + 1
                    if diag.wayGen ~= nav.core.gen then diag.ways, diag.wayGen = diag.ways + 1, nav.core.gen end
                    nav.stamp = -1
                    nav.source = SourceText(nav.core.front.percent)
                    req.active = false
                    read.seg, read.pos = 1, 0
                    nav.state = "net"
                    Told()
                else
                    Drop()
                end
            end
            return 200, last - i + 1
        else -- "keep"
            local k = ctx.keepJob
            local used = M.KeepStep(ctx, Ops(201, 100))
            if k.duty and not k.early then
                -- (0.2.4 a7, S1.1 B4, F4.1 §A T1) the first edge whose anchor duty changed: in this frame the
                -- thread gives way to the centre line of the way shown - the geometry only; the navigation,
                -- the percent and the source stay as they were until the check is done. No thread is made
                -- for the old kinds any more.
                k.early = true
                threadWant = nil
                -- (0.2.4 a9, F4.3 §1) the straight line, as with the option off - not the centre line
                if disp.kind == "thread" or disp.kind == "ter" then used = used + PublishDisplay(nil, "straight") end
                if M.ter.any then M.ter.Reset() end -- ((t2a) other kinds: its stretches are looked for anew with the new thread)
            end
            if k.done then
                req.active, keeping = false, false
                if k.ok and nav.core.state == "net" and nav.core.on and MarkHolds(true) then
                    nav.core.front.percent = k.percent
                    nav.source = SourceText(k.percent)
                    -- (T2) percent, source and kinds as in a5; a thread for the new kinds
                    if k.early then threadWant, threadAsk = nav.core.gen, threadAsk + 1 end
                    -- ((luft1) the same drawing, the kinds confirmed now: its faint stretches may be others)
                    -- (found anew along the rest's kinds; with k.early its thread is made anew and brings them)
                    used = used + disp.StyleScan()
                    if not k.early then used = used + select(2, disp.StyleMake()) end
                    Told()
                else
                    Withdraw()
                end
            end
            return 201, used
        end
    end
end

local function Work()
    Enter() -- (its own work is counted below, step by step; what it calls counts nothing of its own)
    local t0 = Clock()
    if M.mark then M.mark(-4, 0, 0) end
    Frame()
    local now = GetTime()
    if net.building and now - net.t0 > BUILD_SECONDS then
        net.building, net.ready, net.over = false, false, "time"
        FS.Reset()
        diag.late = diag.late + 1
        if ctx then M.Drop(ctx) end
        Withdraw()
        CancelRequest()
    end
    if req.active and now - req.t0 > REQUEST_SECONDS then
        req.active, keeping = false, false
        if nav then nav.fin = "other" end -- ((luft1) a search given up says nothing of the ways)
        diag.late = diag.late + 1
        Withdraw()
    end
    local idle, steps = false, 0
    while frameSum + STEP_MS <= FRAME_MS - RESERVE_MS and steps < STEPS_MAX do
        steps = steps + 1
        local kind, used = Step()
        if not kind then
            idle = true
            break
        end
        diag.ops = diag.ops + used
        local t1 = Clock()
        local ms = t1 - t0
        t0 = t1
        frameSteps = frameSteps + ms
        Spend(ms)
        Tune(kind, used, ms)
        if M.mark then M.mark(kind, used, ms) end
    end
    local tail = Clock() - t0
    Spend(tail)
    if M.mark then M.mark(-1, 0, tail) end
    if M.ter.driver then
        -- ((t2a, Nachtrag 2 A) Terrain.lua's loader, here and nowhere else in the frame: S1 first, then what is left
        -- of S1's frame - or, when S1 had nothing to do in this frame, the loader's own portion)
        local alone = idle and steps == 1 and frameSum < STEP_MS
        local ms = M.ter.Loader(alone, FRAME_MS - RESERVE_MS - frameSum)
        if ms > 0 then
            if not alone then Spend(ms) end
            if M.mark then M.mark(-5, 0, ms) end
        end
    elseif idle then
        work:Hide()
    end
    Leave(nil)
end
work:SetScript("OnUpdate", Wrap("Ways", Work))

---------------------------------------------------------------------------
-- What the rest of the addon calls
---------------------------------------------------------------------------
-- Route.lua, at every head tick of a run (the one place that asks)
ns.WaysTick = Wrap("Ways", function(run, px, py, instance)
    local t0 = Enter()
    local state = Tick(run, px, py, instance)
    Leave(t0)
    return state
end)

-- A run started or stopped: whatever was found belongs to the run before
ns.WaysRunChanged = Wrap("Ways", function()
    local t0 = Enter()
    gen = gen + 1
    Release()
    Leave(t0)
end)

-- What is shown now. Always an answer, the same table each time:
--   state   "net", "line" or "none"
--   points  with "net": the way's buffer (wx, wy: the points in world yards; cum: how far along each is)
--   n       its points;  yards: its length (you - net - node);  cost: the search's cost (to look at only)
--   source  "net" or "line";  guessed: yards of guessed edges in it;  percent: their share of the way of the net
--   seg, pos  where you are on it;  serial: counts whenever what is shown changes;  pub: at every new way
--   (0.2.6-luft1) result: S1's final result for the way to the target (see FS.Final);  direct: no usable way leads
--   there - the whole straight rest counts as estimated;  hint: more than half of the rest is estimated (and faint)
--   style, srev  with "net": the faint stretches of the drawing (disp.style) and their revision
ns.WaysRead = Wrap("Ways", function(run)
    local t0 = Enter()
    if nav and run == navRun and Valid(run) then
        local b = nav.core.front
        -- (0.2.4 a7, S1.1) the points and the place are the display's; the numbers the navigation's
        -- (0.2.4 a9, F4.3 §1) straight: the way of the net is the navigation's, the maps draw the straight line as
        -- with the option off (Route.lua draws its own straight head when this is set) and the arrow turns to the node
        local d = disp.buf or b
        read.state, read.points, read.n, read.yards, read.cost = "net", d, d.n, b.yards, b.cost
        read.source, read.guessed, read.percent = "net", b.guess, b.percent
        read.seg, read.pos = disp.seg, disp.pos
        read.straight = disp.kind == "straight"
        read.result, read.direct, read.hint = nav.res, false, nav.res == "net" and nav.hint
        read.style, read.srev = disp.style, disp.style.rev
    elseif nav and run == navRun and M.ter.shownDirect and M.ter.Valid(run) then
        -- ((t2a) no way of the net, a way around terrain in its place: to the maps a way as any other)
        local d = M.ter.view
        read.state, read.points, read.n, read.yards, read.cost = "net", d, d.n, d.len, 0
        read.source, read.guessed, read.percent = "net", d.len, 100
        read.seg, read.pos = disp.seg, disp.pos
        read.straight = false
        read.result, read.direct, read.hint = "terrain", false, nav.hint
        read.style, read.srev = disp.style, disp.style.rev
    else
        -- ((luft1) a way just taken back: nothing is final before the next tick)
        local mine = nav ~= nil and run == navRun and FS.KIND[nav.res] ~= "way"
        read.result = mine and nav.res or (nav ~= nil and run == navRun and "pending" or "other")
        read.direct, read.hint = mine and nav.direct, mine and nav.hint
        local state = nav and run == navRun and nav.state or "none"
        if state == "net" then state = "line" end
        read.state, read.points, read.n, read.yards, read.cost = state, nil, 0, 0, 0
        read.source, read.guessed, read.percent = state == "line" and "line" or nil, 0, 0
        read.straight = false
    end
    Leave(t0)
    return read
end)

-- The arrow (UI.lua): where it turns to, in world yards - the point 30 yd
-- ahead along the way shown. nil: the node itself (no way of the net, the
-- rest is shorter, or the point lies on the last bit to the node). Only the
-- angle is this point's; the distance, the name, "Here!" and the arrival stay
-- with the node. Reading it moves the progress on (once a frame, whoever
-- reads first); more than 25 yd off the way, the way is taken back here and
-- the head tick asks anew.
ns.WaysArrow = Wrap("Ways", function(run, px, py)
    if not (nav and run == navRun) then return end
    local t0 = Enter()
    local x, y
    if Valid(run) and not AnySecret("ways", px, py) and type(px) == "number" and type(py) == "number" then
        if Follow(px, py) then
            -- (0.2.4 a7, S1.1) on the display, from its own place
            -- (0.2.4 a9, F4.3 §1: the straight line shown - the arrow turns to the node, as with the option off)
            if disp.kind == "straight" then
                x, y = nil, nil
            elseif disp.buf then
                x, y = DisplayArrow()
            else
                x, y = M.ArrowPoint(nav.core)
            end
        else
            Withdraw()
            nav.asked = false
        end
    elseif M.ter.shownDirect and M.ter.Valid(run) and not AnySecret("ways", px, py) and type(px) == "number" and type(py) == "number" then
        -- ((t2a) on the way around terrain; more than 25 yd off it: taken back, the head tick asks anew from here)
        if M.ter.FollowDirect(px, py) then x, y = DisplayArrow() else M.ter.Gone() end
    end
    Leave(t0)
    return x, y
end)

-- The line of the run window (UI.lua): a text kept until the way changes, or nil.
-- (0.2.4 r1, Codex S1-N1) It may be the first to see that the way no longer holds and take
-- it back: that work counts for the frame like every other reader's.
ns.WaysSource = function(run)
    if not (nav and run == navRun and run == ns.run) or (ns.db and ns.db.routeWaysOff) then return nil end
    local t0 = Enter()
    local text
    if nav.core.state == "net" then
        if Valid(run) then text = nav.source else text = L["Path: straight line"] end
    elseif M.ter.shownDirect and M.ter.Valid(run) then
        text = L["Path: estimated way around terrain"] -- (t2a)
    elseif nav.state == "line" then
        text = L["Path: straight line"]
    end
    Leave(t0)
    return text
end

-- (0.2.6, S4a-4) The run window's second line (UI.lua): shared pieces were left out of the net in use at its limits
-- (8,000 squares, 20,000 edges) - only while a way of the net or the straight line is told for this run
ns.WaysSharedLeft = function(run)
    return nav ~= nil and run == navRun and run == ns.run and net.ready and net.left > 0 and not (ns.db and ns.db.routeWaysOff)
end
-- (0.2.6-luft1) The run window's line "Way to the current target is mostly estimated." (UI.lua): S1's result for the
-- target of now is final and more than half of the rest is estimated and drawn faint (see FS.Final, FS.Judge)
ns.WaysHint = function(run)
    return nav ~= nil and run == navRun and run == ns.run and nav.hint == true and not (ns.db and ns.db.routeWaysOff)
end
-- /gcr ways (WaysReceive.lua): the shared pieces in the net in use, those left out at its limits and those your own
-- pieces stand for (0, 0, 0 without a net)
ns.WaysShared = function()
    if nav and net.ready then return net.shared, net.left, net.covered end
    return 0, 0, 0
end

-- The option's switch (Options.lua). Off: everything of S1 ends in this
-- frame - the way is taken back and unseen, a request and a build are given
-- up, the net's lists are let go; the line is drawn again as it was before
-- S1 and the run window loses its line. On: the next head tick starts anew.
ns.WaysOptionChanged = Wrap("Ways", function()
    local t0 = Enter()
    if ns.db and ns.db.routeWaysOff then Release() end
    Leave(t0)
    if ns.RedrawRouteLine then ns.RedrawRouteLine() end
    if ns.UpdateRunSource then ns.UpdateRunSource() end
end)

-- (0.2.6-t2a) "Route around terrain (estimated)" was switched (Options.lua): off - what the terrain shows goes in
-- this frame, the drawing is the one without it; on - the way shown gets its stretches looked at now
ns.WaysTerrainChanged = Wrap("Ways", function()
    if nav then
        local t0 = Enter()
        if not M.ter.Enabled() then
            M.ter.Off()
        elseif nav.core.state == "net" and (disp.kind == "thread" or disp.kind == "centre") and disp.gen == nav.core.gen and not threadWant then
            M.ter.Based()
        end
        Leave(t0)
    end
    if ns.RedrawRouteLine then ns.RedrawRouteLine() end
    if ns.UpdateRunSource then ns.UpdateRunSource() end
end)
-- /gcr paths diag (Paths.lua): the terrain's line
-- ((0.2.6-t2) and the steps' line: which kind of step was the longest - /gcr perf says only how long. The kinds:
-- 1-99 a phase of the net's build (+1000 x its stage), 100-199 a phase of the search for a way, 200 a way's points
-- put into world yards, 201 the check of a way's rest, 202 dots put on the maps, 203 dots taken off, 204 the thread,
-- 210-216 the way around terrain (scan, search, lengths, trace, smoothing, world points, the one list).)
local function KindName(kind)
    local m = kind % 1000
    if m >= 210 and m <= 216 then return "terrain"
    elseif m == 204 then return "thread"
    elseif m == 203 then return "dots off"
    elseif m == 202 then return "dots on"
    elseif m == 201 then return "rest check"
    elseif m == 200 then return "points"
    elseif m >= 100 then return "search"
    end
    return "build"
end
ns.WaysTerrainDiag = function()
    M.ter.Diag()
    -- (the five longest, picked one by one: a few dozen kinds at the most, and only when the line is asked for)
    local parts, taken = {}, {}
    for i = 1, 5 do
        local best
        for k, ms in pairs(diag.byKind) do
            if not taken[k] and (not best or ms > diag.byKind[best] or (ms == diag.byKind[best] and k < best)) then best = k end
        end
        if not best then break end
        taken[best] = true
        parts[i] = ("%d (%s) %.2f ms"):format(best, KindName(best), diag.byKind[best])
    end
    print(("Gathercraft paths diag, steps (since /gcr perf on or its reset): the longest step %.2f ms - kind %d (%s), %d pieces of work; the longest of each kind: %s; the largest frame %.2f ms, %.2f ms of it steps, the rest ways in from outside and the loader")
        :format(diag.step, diag.stepKind, KindName(diag.stepKind), diag.stepUsed, #parts > 0 and table.concat(parts, ", ") or "none", diag.peak, diag.peakSteps))
end

-- Route.lua has dots to place or to take off: the work goes on
ns.WaysWork = function() work:Show() end
-- (0.2.4 a7, S1.1 B1) Route.lua's drawing step asks before each dot: 16 points of the line put into
-- world yards in one step at the most (a dot needs two at the most)
ns.WaysMapFull = function() return M.convs - convStep > MAP_POINTS - 2 end
-- (the tests) another geometry for the way shown, without a new way: the centre line again
ns.WaysPublishDisplay = function(buf, kind)
    if nav and nav.core.state == "net" then
        if not kind and M.displayCentreTest then buf, kind = nav.core.cf.view, "centre" end
        PublishDisplay(buf, kind or "straight", buf and true or nil)
    end
end
ns.WaysDisplay = function() return disp end
-- (the tests, S1.1 B3) the thread of the way shown, in one go, and shown when it is done
ns.WaysThreadNow = function()
    if not (nav and nav.core.state == "net") then return "none" end
    if disp.kind == "thread" then PublishDisplay(nil, "straight") end
    local state, reason = M.Thread(thread, nav.core.cf, nav.core.gen)
    if state == "done" then PublishDisplay(thread.f.view, "thread", true) end
    return state, reason
end
ns.WaysThread = function() return thread, threadWant, threadAsk end
-- Route.lua's own S1 work outside the steps (hiding a line, starting one) counts for the frame too
ns.WaysNow = Clock
-- (0.2.4 r1, Codex S1-N1) not counted twice when it comes inside a call that counts already
ns.WaysSpend = function(ms) if Outside() then Spend(ms) end end

-- /gcr perf on (Perf.lua): what S1 counted since the minute began, as the last piece of its line.
-- WaysPerf(true) starts the count anew.
--   largest frame: the most time all of S1 took in one frame (the limit is 1.0 ms);
--   longest step: of the work done in pieces (aimed at 0.125 ms, 0.5 ms is too long);
--   requests: ways asked for - given up (another one came, or the context went), late (not done in
--   2 s), dropped (done, but for a context that was no longer the one of now);
--   builds: nets built - late (not done in 5 s) counts with the requests' late, over the limits
--   (more than 8,000 squares or 20,000 edges: no net); taken back at once: a piece changed its
--   direction, pieces went, other saved data.
--   (0.2.4 a7, S1.1 B5, F4.1 §D) threads: smooth lines done (of them repaired with protective anchors) and
--   the ones given up - the centre line stays - by the counter, by the guard, by another error; the work
--   they booked (a passage or point looked at, a point written).
--   (0.2.4 a8, Codex M3) a change of what is shown: the most distances one read to find its place.
--   (0.2.4 a9, F4.5 §5, F4.6 §5) given up, the straight line stays (no longer the centre line); the ways of the net
--   published and of them the ones shown as a thread; the corners drawn round and the ones the check left sharp;
--   the ways with a corner to round and of them the ones with an arc (the two quotas of F4.6 §5).
--   (0.2.6-s4a4-2) shared ways: the booked messages (and releases) that asked for a new build; the builds begun again
--   or not used because what they had read no longer held; the builds that ended with your own net alone because the
--   shared pieces did not fit with their connectors (after four more choices).
ns.WaysPerf = function(reset)
    if reset then
        diag.peak, diag.step, diag.requests, diag.cancelled, diag.late = 0, 0, 0, 0, 0
        diag.over, diag.builds, diag.invalid, diag.dropped = 0, 0, 0, 0
        diag.threads, diag.repaired, diag.fellCount, diag.fellGuard, diag.fellOther, diag.booked = 0, 0, 0, 0, 0, 0
        diag.pubPeak = 0
        diag.ways, diag.shown, diag.arcs, diag.sharp, diag.roundWays, diag.arcWays = 0, 0, 0, 0, 0, 0
        diag.wayGen, diag.shownGen, diag.roundGen, diag.arcGen = -1, -1, -1, -1
        diag.revisions, diag.alone, diag.stale = 0, 0, 0
        diag.stepKind, diag.stepUsed, diag.peakSteps = 0, 0, 0
        for k in pairs(diag.byKind) do diag.byKind[k] = nil end
        return
    end
    return ("ways: largest frame %.2f ms (limit %.1f), longest step %.2f ms, %d requests (%d given up, %d late, %d dropped), %d builds (%d over the limits), %d taken back at once; %d threads (%d repaired), %d on the straight line (%d counter, %d guard, %d other), %d booked; a change of what is shown read %d distances at the most; %d of %d ways shown as a thread; corners: %d drawn round, %d left sharp by the check; %d of %d ways with a corner to round have an arc; shared ways: %d booked changes, %d builds begun again or not used, %d times your own net alone at the edges' limit")
        :format(diag.peak, FRAME_MS, diag.step, diag.requests, diag.cancelled, diag.late, diag.dropped, diag.builds, diag.over, diag.invalid,
            diag.threads, diag.repaired, diag.fellCount + diag.fellGuard + diag.fellOther, diag.fellCount, diag.fellGuard, diag.fellOther, diag.booked, diag.pubPeak,
            diag.shown, diag.ways, diag.arcs, diag.sharp, diag.arcWays, diag.roundWays, diag.revisions, diag.stale, diag.alone)
end

-- for /gcr perf and the tests: the counters, and what is going on
ns.WaysDiag = function() return diag, frameSum end
ns.WaysState = function()
    return nav, net, req, ctx, ops, gen, work
end
ns.WaysLimits = function() return FRAME_MS, RESERVE_MS, STEP_MS, REQUEST_SECONDS, BUILD_SECONDS, REBUILD_PIECES, REVISE_SECONDS end
