-- (0.2.6-t2a; concept "Gelände T2" F2, F2.1, F2.2, F2.3 of 30.11.2026 with Codex' five checks) The terrain's part
-- of the route's way: a search over the squares of a zone, around what the terrain data (Terrain.lua, T1) calls
-- blocked - for the stretches of the way to the target that S1 only estimates. This file is the search itself and
-- what is made of its result; it knows nothing of a farm run. Ways.lua (S1) decides which stretches are searched,
-- gives the work its place in S1's frame and shows the result.
--
-- The search (F2 §4, F2.1 R2-M4, F2.2 R3-N1). A* over the 25-yd squares of the zone (Paths.lua's: tx, ty), eight
-- neighbours, a diagonal step longer by sqrt 2, the octile distance as the guess. A step's cost is its length times
-- the factor of the terrain's class in the step's direction (ns.TERRAIN_COST: free 1, steep 1.5, deep water 3,
-- unknown 1.2, only down 1 in that direction; blocked: no step). No class for a step (outside the zone's grid): no
-- step. A step that a KNOWN DIRECTED edge of the net in use makes (ridden, or its regular way back; your own or a
-- shared one let in) costs 1 whatever the terrain says - exactly that direction, nothing else (F2 §3: a bridge over
-- "water"); S.usedNet says that the search asked the net for one.
--   One open entry a square; of two with the same sum the one with the larger cost so far comes first (as S1's
--   own search). Counted are the squares taken off the open list, the target among them: 8,000 at the most
--   (T.LIMIT). The results:
--     "found"      the target was taken off the list (also as the 8,000th)
--     "exhausted"  the list is empty, the target not reached - also when it runs empty exactly with the 8,000th
--     "limit"      8,000 squares taken off, the list not empty (or the lists' room of 16,384 squares used up)
--   ("time" and "stale" - the stamp no longer holds - are Ways.lua's: it ends a search from outside.)
--
-- The work is done in steps (T.Step): a square taken off the list with its eight neighbours is 8 pieces of work;
-- the lists get their length before they are written (one list a step, the place that makes Lua move a list in a
-- step of its own - Ways.lua's BUILD.Lengthen, the same rule); the way back from the target and the smoothing are
-- stages of their own. S.kind says which kind of work the next step is (Ways.lua keeps a count of work for each).
--
-- The smoothing (F2 §5). The squares of the way found are pulled straight where the straight line between two of
-- them only makes steps that are allowed and cost 1 (the line's squares one after the other, a corner crossed
-- exactly is the diagonal step): every stretch of the result is checked against the terrain in its own direction.
-- Where the line would cut a corner that is blocked - or lead through steep ground or water the way found goes
-- around - the squares of the way found stay as they are.
local _, ns = ...
local floor, sqrt, huge = math.floor, math.sqrt, math.huge

local T = {}
ns.WaysTerrain = T
T.LIMIT = 8000     -- squares taken off the open list in one search
T.NODES = 16384    -- squares a search can know of (its lists' room)
T.SPAN = 24        -- squares a straight stretch of the smoothing may bridge
local MOVE, FILL = 1024, 8
local SQRT2 = sqrt(2)
-- the eight directions (Paths.lua's dir = (dy + 1) * 3 + (dx + 1)): dx, dy, dir, diagonal
local DX = { -1, 0, 1, -1, 1, -1, 0, 1 }
local DY = { -1, -1, -1, 0, 0, 1, 1, 1 }
local DIR = { 0, 1, 2, 3, 5, 6, 7, 8 }
local LEN = { SQRT2, 1, SQRT2, 1, 1, SQRT2, 1, SQRT2 }
local W = 4096 -- (a square's key here: ty * W + tx; a zone's grid is far smaller)

-- a search's lists: the squares it knows by number (key, cost so far, sum, where it came from, its place in the
-- open list: 0 not in it, -1 taken off), the open list (a heap of numbers), a row of numbers per ty
function T.New()
    return { nkey = {}, ng = {}, nf = {}, npar = {}, nhp = {}, heap = {}, rows = {}, cap = 0, n = 0, hn = 0,
        px = {}, py = {}, pn = 0, qx = {}, qy = {}, qn = 0, done = true, result = nil, pops = 0, kind = 0 }
end

-- places i + 1 .. `to` of a list set to 0 (the rule of Ways.lua's BUILD.Lengthen): returns the last place written
-- and the work done
local function Lengthen(list, i, to, budget)
    local last = i + budget * FILL
    if last > to then last = to end
    local b = MOVE
    if i >= b then
        while b < i do b = b * 2 end
        if b == i then
            list[i + 1] = 0
            return i + 1, budget
        end
    end
    if last > b then last = b end
    for e = i + 1, last do list[e] = 0 end
    return last, floor((last - i) / FILL)
end
T.Lengthen = Lengthen

-- the cost factor of the step from (x, y) in direction number d (1..8), or nil: no step
local function Factor(S, x, y, d)
    local dir = DIR[d]
    local c = S.class(x, y, dir)
    if c == nil then return nil end
    local f = S.cost[c]
    if f == 1 then return 1 end
    -- not free by the terrain: a known directed edge of the net makes exactly this step
    local free = S.free
    if free then
        S.asked = true
        if free(x, y, dir) then
            S.usedNet = true
            return 1
        end
    end
    return f or nil
end

-- A search from square (sx, sy) to square (gx, gy). class(tx, ty, dir) -> the terrain's class or nil;
-- free(tx, ty, dir) -> true when a known directed edge of the net leads that way (may be nil); cost: class -> factor
-- or false.
function T.Start(S, sx, sy, gx, gy, class, free, cost)
    S.class, S.free, S.cost = class, free, cost or ns.TERRAIN_COST.bits3
    S.sx, S.sy, S.gx, S.gy = sx, sy, gx, gy
    S.n, S.hn, S.pops, S.pn, S.qn = 0, 0, 0, 0, 0
    S.done, S.result, S.usedNet, S.asked = false, nil, false, false
    S.stage, S.li, S.ls, S.need = "length", nil, 1, MOVE
    S.kind = 2
    S.goal = nil
    if S.cap >= MOVE then S.stage, S.kind = "seed", 1 end
    return S
end

local function Octile(x, y, gx, gy)
    local dx, dy = x - gx, y - gy
    if dx < 0 then dx = -dx end
    if dy < 0 then dy = -dy end
    if dx < dy then return dy + (SQRT2 - 1) * dx end
    return dx + (SQRT2 - 1) * dy
end

-- the open list: a heap of squares' numbers; before: smaller sum, or the same sum and larger cost so far
local function Up(S, at)
    local heap, nf, ng, nhp = S.heap, S.nf, S.ng, S.nhp
    local i = heap[at]
    local f, g = nf[i], ng[i]
    while at > 1 do
        local up = floor(at / 2)
        local j = heap[up]
        local fj = nf[j]
        if f < fj or (f == fj and g > ng[j]) then
            heap[at] = j
            nhp[j] = at
            at = up
        else
            break
        end
    end
    heap[at] = i
    nhp[i] = at
end
local function Down(S, at)
    local heap, nf, ng, nhp, hn = S.heap, S.nf, S.ng, S.nhp, S.hn
    local i = heap[at]
    local f, g = nf[i], ng[i]
    while true do
        local c = at * 2
        if c > hn then break end
        local j = heap[c]
        if c < hn then
            local k = heap[c + 1]
            local fk, fj = nf[k], nf[j]
            if fk < fj or (fk == fj and ng[k] > ng[j]) then c, j = c + 1, k end
        end
        local fj = nf[j]
        if fj < f or (fj == f and ng[j] > g) then
            heap[at] = j
            nhp[j] = at
            at = c
        else
            break
        end
    end
    heap[at] = i
    nhp[i] = at
end

-- the number of the square (x, y) in this search, or nil
local function Known(S, x, y)
    local row = S.rows[y]
    if not row then return nil end
    local i = row[x]
    if i and i <= S.n and S.nkey[i] == y * W + x then return i end
end
local function Add(S, x, y, g, par)
    local n = S.n + 1
    S.n = n
    S.nkey[n], S.ng[n], S.nf[n], S.npar[n] = y * W + x, g, g + Octile(x, y, S.gx, S.gy), par
    local row = S.rows[y]
    if not row then
        row = {}
        S.rows[y] = row
    end
    row[x] = n
    local hn = S.hn + 1
    S.hn = hn
    S.heap[hn] = n
    Up(S, hn)
    return n
end

-- One step: `budget` pieces of work at the most. Returns the work done.
function T.Step(S, budget)
    if S.done then return 0 end
    local stage = S.stage
    if stage == "length" then
        -- the six lists' room: S.need squares (one list a step)
        local lists = S.lists
        if not lists then
            lists = { S.nkey, S.ng, S.nf, S.npar, S.nhp, S.heap }
            S.lists = lists
        end
        local need = S.need
        local k = S.ls
        while k <= 6 do
            local i = S.li or #lists[k]
            if i < need then
                local last, used = Lengthen(lists[k], i, need, budget)
                S.ls, S.li = k, last
                return used + 1
            end
            k = k + 1
            S.li = nil
        end
        S.cap, S.ls, S.li = need, 1, nil
        S.stage, S.kind = S.n == 0 and "seed" or "search", 1
        return 1
    elseif stage == "seed" then
        Add(S, S.sx, S.sy, 0, 0)
        S.stage = "search"
        return 1
    elseif stage == "search" then
        local used = 0
        local nkey, ng, nf, npar, nhp, heap = S.nkey, S.ng, S.nf, S.npar, S.nhp, S.heap
        local gx, gy, limit = S.gx, S.gy, T.LIMIT
        while used < budget do
            if S.hn == 0 then
                S.done, S.result = true, "exhausted"
                return used + 1
            end
            if S.pops >= limit then
                S.done, S.result = true, "limit"
                return used + 1
            end
            if S.n + 8 > S.cap then
                -- no room for this square's neighbours: the lists get more first
                if S.cap >= T.NODES then
                    S.done, S.result = true, "limit"
                    return used + 1
                end
                S.need = S.cap * 2
                S.stage, S.kind, S.ls, S.li = "length", 2, 1, nil
                return used + 1
            end
            -- the first of the open list
            local i = heap[1]
            local hn = S.hn
            local lastI = heap[hn]
            S.hn = hn - 1
            nhp[i] = -1
            if hn > 1 then
                heap[1] = lastI
                Down(S, 1)
            end
            S.pops = S.pops + 1
            used = used + 8
            local key = nkey[i]
            local x = key % W
            local y = (key - x) / W
            if x == gx and y == gy then
                S.goal = i
                S.stage, S.kind, S.ti, S.pn = "trace", 3, i, 0
                return used
            end
            local g = ng[i]
            for d = 1, 8 do
                local f = Factor(S, x, y, d)
                if f then
                    local qx, qy = x + DX[d], y + DY[d]
                    local cost = g + f * LEN[d]
                    local j = Known(S, qx, qy)
                    if not j then
                        Add(S, qx, qy, cost, i)
                    elseif nhp[j] > 0 and cost < ng[j] then
                        nf[j] = nf[j] - ng[j] + cost
                        ng[j], npar[j] = cost, i
                        Up(S, nhp[j])
                    end
                end
            end
        end
        return used
    elseif stage == "trace" then
        -- how long the way back is, then its squares from the start on
        local npar = S.npar
        local used = 0
        if S.pn == 0 or S.counting then
            S.counting = true
            local i, n = S.ti, S.pn
            while i ~= 0 and used < budget do
                n = n + 1
                i = npar[i]
                used = used + 1
            end
            S.ti, S.pn = i, n
            if i ~= 0 then return used end
            S.counting, S.ti, S.pi = false, S.goal, n
            return used + 1
        end
        local nkey, px, py = S.nkey, S.px, S.py
        local i, at = S.ti, S.pi
        while at >= 1 and used < budget do
            local key = nkey[i]
            local x = key % W
            px[at], py[at] = x, (key - x) / W
            i = npar[i]
            at = at - 1
            used = used + 1
        end
        S.ti, S.pi = i, at
        if at >= 1 then return used end
        S.stage, S.kind = "smooth", 4
        S.si, S.sk, S.qn = 1, 2, 1
        S.qx[1], S.qy[1] = px[1], py[1]
        return used + 1
    else -- "smooth"
        local px, py, qx, qy, pn = S.px, S.py, S.qx, S.qy, S.pn
        local used = 0
        local i, k = S.si, S.sk
        while used < budget do
            if i >= pn then
                S.done, S.result = true, "found"
                return used + 1
            end
            -- k: the next square to try a straight line to from square i; k - 1 is reached already
            local ok = false
            if k <= pn and k - i <= T.SPAN then
                if k == i + 1 then
                    ok = true
                    used = used + 1
                else
                    local steps
                    ok, steps = T.Clear(S, px[i], py[i], px[k], py[k])
                    used = used + steps
                end
            end
            if ok then
                k = k + 1
            else
                local n = S.qn + 1
                S.qn = n
                qx[n], qy[n] = px[k - 1], py[k - 1]
                i, k = k - 1, k
            end
        end
        S.si, S.sk = i, k
        return used
    end
end

-- Is the straight line from the middle of square (ax, ay) to the middle of (bx, by) made of allowed steps that cost
-- 1 - the line's squares one after the other, a corner crossed exactly being the diagonal step? Returns that and
-- the steps looked at.
function T.Clear(S, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local nx, ny = dx < 0 and -dx or dx, dy < 0 and -dy or dy
    local sx, sy = dx < 0 and -1 or 1, dy < 0 and -1 or 1
    local x, y, ix, iy, steps = ax, ay, 0, 0, 0
    while ix < nx or iy < ny do
        local a, b = (1 + 2 * ix) * ny, (1 + 2 * iy) * nx
        local mx, my = 0, 0
        if a == b then
            mx, my = sx, sy
            ix, iy = ix + 1, iy + 1
        elseif a < b then
            mx = sx
            ix = ix + 1
        else
            my = sy
            iy = iy + 1
        end
        steps = steps + 1
        local dir = (my + 1) * 3 + mx + 1
        local d = dir < 4 and dir + 1 or dir
        if Factor(S, x, y, d) ~= 1 then return false, steps end
        x, y = x + mx, y + my
    end
    return true, steps
end

-- (the tests) a search in one go: the result, the squares taken off the list
function T.Run(S, sx, sy, gx, gy, class, free, cost)
    T.Start(S, sx, sy, gx, gy, class, free, cost)
    local guard = 0
    while not S.done do
        T.Step(S, 1000000)
        guard = guard + 1
        assert(guard < 1000000, "the search never ends")
    end
    return S.result, S.pops
end
