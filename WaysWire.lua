local _, ns = ...
local floor = math.floor
local W = {}
ns.WaysSync = W
local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
local symbols, digits = {}, {}
for n = 0, 63 do
    local c = alphabet:sub(n + 1, n + 1)
    symbols[n], digits[c] = c, n
end
local dirs = {0, 1, 2, 3, 5, 6, 7, 8}
local costs = {100, 150, 200, 300}
local function uint(n, max)
    return type(n) == "number" and n >= 0 and n <= max and n == floor(n)
end
-- Shared with the manual GCWAYS2 writer. Both wrappers keep their own grid policy.
local function stepValue(dir, cost, falls, count)
    local rank = dir < 4 and dir or dir - 1
    local stage = cost < 125 and 0 or cost < 175 and 1 or cost < 250 and 2 or 3
    return rank * 8 + stage * 2 + (falls >= 1 and falls == count and 1 or 0)
end
local function chainStart(x, y)
    local n = (x * 1024 + y) * 16
    return symbols[floor(n / 262144)] .. symbols[floor(n / 4096) % 64]
        .. symbols[floor(n / 64) % 64] .. symbols[n % 64]
end
W.Symbols, W.Directions, W.StepValue, W.ChainStart = symbols, dirs, stepValue, chainStart

local function grid(zone)
    if not uint(zone, 262143) or zone == 0 then return end
    return ns.PathsGrid(zone)
end
local function inside(x, y, w, h)
    return x >= 0 and y >= 0 and x < w and y < h
end
function W.InGrid(key, w, h)
    if not w or not uint(key, 1024*1024*9-1) then return false end
    local dir, cell = key % 9, floor(key / 9)
    local x, y = cell % 1024, floor(cell / 1024)
    return dir ~= 4 and inside(x,y,w,h) and inside(x+dir%3-1,y+floor(dir/3)-1,w,h)
end

-- (0.2.5 a4, R1 M3) The pieces' checks in one pass, protected as a whole: a bite fails when one of them is no piece
-- of a way. A number that cannot be compared (a secret value) breaks the pass; then the checks of before run, piece
-- by piece - with their own note - from the start, and give the same answer. (Before: a protected call for every
-- number, two a piece - without issecretvalue, as in Classic, the most of an encoding's time.)
-- (0.2.5 a5, R2-N1) Where the game has its protection API (mode "secret": issecretvalue), the pass asks it for every
-- key and value itself: one marked as protected - even a number that can still be compared - fails the pass, as the
-- checks of before do (with their note). Without the API the pass is as it was (mode "fast").
-- (0.2.5 a5, R2-M2) In bites: `budget` pieces at the most, on where the last bite stopped (the table is the encoder's
-- own: it does not change in between). Returns the pieces looked at, and "done", "bad" or nil (more to look at).
local function CollectBite(e, budget)
    local edges, w, h, keys, steps = e.edges, e.w, e.h, e.keys, e.steps
    local checked = e.mode == "checked"
    local secret = e.mode == "secret" and issecretvalue or nil
    local key, used = e.at, 0
    while used < budget do
        local v
        key, v = next(edges, key)
        if key == nil then
            e.at = nil
            return used, "done"
        end
        used = used + 1
        if checked then
            if ns.AnySecret("ways piece", key,v) then return used, "bad" end
        elseif secret and (secret(key) or secret(v)) then
            ns.AnySecret("ways piece", key, v)
            return used, "bad"
        end
        if not uint(v,2^48-1) then return used, "bad" end
        if W.InGrid(key,w,h) then
            local fields = floor(v / 16384)
            local n,c,f,swim = fields%256, floor(fields/256)%1024, floor(fields/262144)%256, floor(fields/67108864)
            if n==0 or c<100 or f>n or swim>n then return used, "bad" end
            keys[#keys+1],steps[key] = key,stepValue(key%9,c,f,n)
        end
    end
    e.at = key
    return used
end

-- The chains written, on where the last bite stopped (e.ri: the root, e.key: the step written next, e.cont: inside a
-- chain): `budget` steps written or roots passed at the most. With e.first it ends at the end of the first packet
-- (e.more: keys were left for a second one). Returns the work done.
local function WriteBite(e, budget)
    local keys, steps, order, head, packets = e.keys, e.steps, e.order, e.head, e.packets
    local payload, size, count, written = e.payload, e.size, e.count, e.written
    local key, cont, ri = e.key, e.cont, e.ri
    local used, ended = 0, false
    while used < budget do
        used = used + 1
        if key == nil then
            ri = ri + 1
            key = keys[ri]
            if key == nil then
                ended = true
                break
            end
            cont = false
        end
        if not steps[key] then
            key = nil -- (a root written already, inside a chain from an earlier one)
        else
            local dir,cell=key%9,floor(key/9)
            local x,y=cell%1024,floor(cell/1024)
            local prefix=cont and "" or ((count>0 and "." or "")..chainStart(x,y))
            if count==240 or size+#prefix+1>250 then
                packets[#packets+1]=head..table.concat(payload)
                if not e.firstN then e.firstN = count end
                if e.first then
                    e.more, e.phase, e.written = true, "done", written
                    return used
                end
                payload,size,count={},5,0
                prefix=chainStart(x,y)
            end
            -- (0.2.5 a4: a step inside a chain is its symbol alone - no joining with the empty prefix)
            if prefix == "" then payload[#payload+1]=symbols[steps[key]] else payload[#payload+1]=prefix..symbols[steps[key]] end
            size,count=size+#prefix+1,count+1
            written=written+1
            order[written]=key
            steps[key]=nil
            local target=((y+floor(dir/3)-1)*1024+x+dir%3-1)*9
            local following
            for i=1,8 do
                local d=dirs[i]
                if steps[target+d] then following=target+d; break end
            end
            key, cont = following, following ~= nil
        end
    end
    if ended then
        if count>0 then
            packets[#packets+1]=head..table.concat(payload)
            if not e.firstN then e.firstN = count end
        end
        e.phase = "done"
    end
    e.payload, e.size, e.count, e.written, e.key, e.cont, e.ri = payload, size, count, written, key, cont, ri
    return used
end

-- Input is one zone's own packed records (or the sender's selection of them).
-- This pure construction is called on demand; it registers no events or timers.
-- (0.2.5 a5, R2-M2) In bites: W.EncodeBegin(zone, edges, first) -> the encoding's state, or nil (no grid, no table, a
-- protected zone); W.EncodeStep(e, budget) -> the work of one bite, until e.phase is "done": then e.failed (a piece
-- that is no piece of a way: no packets), or e.packets, e.order (the keys in the order they were written) and e.firstN
-- (how many of them the first packet holds). With first, only the first packet is made (e.more: keys were left).
local function EncodeBegin(zone, edges, first)
    if ns.AnySecret("ways encode", zone) or (issecretvalue and issecretvalue(edges)) then return end
    local w,h = grid(zone)
    if not w or type(edges) ~= "table" then return end
    return { edges = edges, w = w, h = h, first = first, mode = issecretvalue and "secret" or "fast", phase = "collect",
        keys = {}, steps = {}, packets = {}, order = {}, payload = {}, size = 5, count = 0, written = 0, ri = 0,
        head = "WA"..symbols[floor(zone/4096)]..symbols[floor(zone/64)%64]..symbols[zone%64] }
end
local function EncodeStep(e, budget)
    if e.phase == "collect" then
        local fine, used, said = pcall(CollectBite, e, budget)
        if not fine then
            -- (a number that could not be compared broke the pass: the checks of before, from the start)
            if e.mode == "checked" then
                e.failed, e.phase = true, "done"
            else
                e.mode, e.at, e.keys, e.steps = "checked", nil, {}, {}
            end
            return 1
        end
        if said == "bad" then
            e.failed, e.phase = true, "done"
        elseif said == "done" then
            e.phase = "sort"
        end
        return used + 1
    elseif e.phase == "sort" then
        table.sort(e.keys)
        e.phase = "write"
        return 1 + floor(#e.keys / 8)
    elseif e.phase == "write" then
        return WriteBite(e, budget)
    end
    return 0
end
W.EncodeBegin, W.EncodeStep = EncodeBegin, EncodeStep
-- (all of it at once) the packets, the keys in the order they were written, how many of them the first packet holds
function W.Encode(zone, edges)
    local e = EncodeBegin(zone, edges)
    if not e then return end
    while e.phase ~= "done" do EncodeStep(e, math.huge) end
    if e.failed then return end
    return e.packets, e.order, e.firstN or 0
end

-- Build only local results. The count is the wire count, including duplicates.
function W.Decode(text)
    if ns.AnySecret("ways decode",text) or type(text)~="string" or #text<10 or #text>250
        or text:sub(1,2)~="WA" then return end
    local function numberAt(pos,len)
        local n=0
        for i=pos,pos+len-1 do
            local d=digits[text:sub(i,i)]
            if not d then return end
            n=n*64+d
        end
        return n
    end
    local zone=numberAt(3,3)
    local w,h=grid(zone)
    if not w then return end
    local rows,pos,count={},6,0
    while pos<=#text do
        local word=numberAt(pos,4)
        if not word or word%16~=0 then return end
        local x,y=floor(word/16384),floor(word/16)%1024
        pos=pos+4
        if not inside(x,y,w,h) or not digits[text:sub(pos,pos)] then return end
        while pos<=#text and text:sub(pos,pos)~="." do
            local v=digits[text:sub(pos,pos)]
            if not v or count==240 then return end
            local dir=dirs[floor(v/8)+1]
            local k=(y*1024+x)*9+dir
            x,y=x+dir%3-1,y+floor(dir/3)-1
            if not inside(x,y,w,h) then return end
            local cost,normal=costs[floor(v/2)%4+1],v%2==0
            local row=rows[k]
            if row then
                row.cost=math.max(row.cost,cost)
                row.normal=row.normal or normal
            else
                rows[k]={cost=cost,normal=normal}
            end
            pos,count=pos+1,count+1
        end
        if pos==#text then return end -- trailing separator
        pos=pos+1
    end
    return zone,rows,count
end
