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

-- Input is one zone's own packed records (or the sender's selection of them).
-- This pure construction is called on demand; it registers no events or timers.
function W.Encode(zone, edges)
    if ns.AnySecret("ways encode", zone) or (issecretvalue and issecretvalue(edges)) then return end
    local w,h = grid(zone)
    if not w or type(edges) ~= "table" then return end
    local keys, steps = {}, {}
    for key,v in pairs(edges) do
        if ns.AnySecret("ways piece", key,v) or not uint(v,2^48-1) then return end
        if W.InGrid(key,w,h) then
            local fields = floor(v / 16384)
            local n,c,f,swim = fields%256, floor(fields/256)%1024, floor(fields/262144)%256, floor(fields/67108864)
            if n==0 or c<100 or f>n or swim>n then return end
            keys[#keys+1],steps[key] = key,stepValue(key%9,c,f,n)
        end
    end
    table.sort(keys)
    local head = "WA"..symbols[floor(zone/4096)]..symbols[floor(zone/64)%64]..symbols[zone%64]
    local packets,payload,size,count = {},{},5,0
    local function flush()
        packets[#packets+1]=head..table.concat(payload)
        payload,size,count={},5,0
    end
    for _,root in ipairs(keys) do
        local key,continuing=root,false
        while steps[key] do
            local dir,cell=key%9,floor(key/9)
            local x,y=cell%1024,floor(cell/1024)
            local prefix=continuing and "" or ((count>0 and "." or "")..chainStart(x,y))
            if count==240 or size+#prefix+1>250 then
                flush()
                prefix=chainStart(x,y)
            end
            payload[#payload+1]=prefix..symbols[steps[key]]
            size,count=size+#prefix+1,count+1
            steps[key]=nil
            local target=((y+floor(dir/3)-1)*1024+x+dir%3-1)*9
            local following
            for _,d in ipairs(dirs) do
                if steps[target+d] then following=target+d; break end
            end
            if not following then break end
            key,continuing=following,true
        end
    end
    if count>0 then flush() end
    return packets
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
