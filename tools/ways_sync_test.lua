-- Contracts for the offline W format and its local controls. Called by the smoke test.
return function(part, ns)
    local W = assert(ns.WaysSync, "W module missing")
    local function key(x,y,d) return (y*1024+x)*9+d end
    local function pack(cost,falls) return ((falls*1024+cost)*256+2)*16384+17 end
    -- Load only this module into a fresh mock session, as on /reload. Keep
    -- the supplied profile across sessions and dispatch its real event handler.
    local function sharingSession(db, printLine)
        local isolated = setmetatable({db=db, WaysSync={SelfID=W.SelfID}, Print=printLine}, {__index=ns})
        local create, onEvent = CreateFrame
        CreateFrame = function()
            return {RegisterEvent=function() end,
                SetScript=function(_, script, fn) if script=="OnEvent" then onEvent=fn end end}
        end
        local ok, err = pcall(assert(loadfile(arg[1] .. "/WaysSharing.lua")), "Gathercraft", isolated)
        CreateFrame = create
        assert(ok,err)
        return isolated.WaysSync, function(event) onEvent(nil,event) end
    end
    if part == "format" then
        local grid = ns.PathsGrid
        ns.PathsGrid = function(id) if id==1434 then return 512,32 end end
        local ok,err=pcall(function()
            local example="WAAWaAoFAg"
            local id,rows,n=W.Decode(example)
            assert(id==1434 and n==1 and rows[key(10,20,5)].cost==100 and rows[key(10,20,5)].normal)
            local function encode(edges)
                local result,why=W.Encode(1434,edges)
                assert(result,why or "valid own pieces rejected")
                return result
            end
            assert(encode({[key(10,20,5)]=pack(124,0)})[1]==example)
            local alphabet="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
            for rank,dir in ipairs({0,1,2,3,5,6,7,8}) do
                for _,c in ipairs({100,124,125,174,175,249,250,1023}) do
                    for falls=0,2 do
                        local s=c<125 and 0 or c<175 and 1 or c<250 and 2 or 3
                        local i=(rank-1)*8+s*2+(falls==2 and 1 or 0)+1
                        local packet=encode({[key(10,20,dir)]=pack(c,falls)})[1]
                        assert(packet=="WAAWaAoFA"..alphabet:sub(i,i))
                        local _,a=W.Decode(packet)
                        local edge=a[key(10,20,dir)]
                        assert(edge.cost==({100,150,200,300})[s+1] and edge.normal==(falls~=2))
                    end
                end
            end
            local _,dups,count=W.Decode(example..".AoFAn")
            assert(count==2 and dups[key(10,20,5)].cost==300 and dups[key(10,20,5)].normal)
            for _,bad in ipairs({"",example.."|",example..".",example.."..AoFAg","WBAWaAoFAg",
                "WAAAAAoFAg","WAAWaAoFBg","WAAWaAAAAA","WAAWaAoFA"..string.rep("g",241),
                example..".AAAAA"}) do assert(W.Decode(bad)==nil,"accepted "..bad) end
            -- Two chains put the byte limit before the independent 240-step limit.
            local prefix = "WAAWaAAAQg.AAAg"
            local exact = prefix .. string.rep("g",235)
            local over = exact .. "g"
            assert(#exact==250 and #over==251)
            local map,_,countAtLimit = W.Decode(exact)
            assert(map==1434 and countAtLimit==236, "decoder rejected 250 bytes")
            assert(W.Decode(over)==nil, "decoder accepted 251 bytes")
            local splitEdges = {[key(0,1,5)]=pack(100,0)}
            for x=0,235 do splitEdges[key(x,2,5)] = pack(100,0) end
            local split = encode(splitEdges)
            assert(#split==2 and split[1]==exact, "encoder did not split at 250 bytes")
            local nextMap,tail,tailCount=W.Decode(split[2])
            assert(nextMap==1434 and tailCount==1 and tail[key(235,2,5)], "lost split edge")

            local edges={}
            for x=1,241 do edges[key(x,2,5)]=pack(100,0) end
            local parts=encode(edges)
            assert(#parts==2)
            local seen={}
            for _,packet in ipairs(parts) do
                local map,a,num=W.Decode(packet)
                assert(map==1434 and num<=240 and #packet<=250)
                for k in pairs(a) do assert(edges[k] and not seen[k]); seen[k]=true end
            end
            for k in pairs(edges) do assert(seen[k]) end
            assert(#encode({[key(511,0,5)]=pack(100,0)})==0)
        end)
        ns.PathsGrid=grid
        assert(ok,err)
    elseif part=="identity" then
        for _,v in ipairs({{"Alice-Realm",nil,7122873},{"ALICE","Area 52",14074280},
            {"Aß-Un'goro",nil,9132871},{"Äna-éire",nil,4179044},{"Bób","Argent Dawn",14174761},
            {string.rep("Z",120),"Realm",8668843}}) do assert(W.SenderID(v[1],v[2])==v[3],v[1]) end
        assert(W.SenderID("")==nil and W.SenderID("-Realm")==nil)
        local full,realm,secret=UnitFullName,GetNormalizedRealmName,ns.AnySecret
        local ok,err=pcall(function()
            UnitFullName=function() return "Alice",nil end
            GetNormalizedRealmName=function() end
            assert(W.SelfID()==nil)
            GetNormalizedRealmName=function() return "Realm" end
            assert(W.SelfID()==7122873)
            ns.AnySecret=function(_,...) for i=1,select("#",...) do if select(i,...)=="Alice" then return true end end end
            assert(W.SelfID()==nil)
        end)
        UnitFullName,GetNormalizedRealmName,ns.AnySecret=full,realm,secret
        assert(ok,err)
    elseif part=="touch" then
        assert(ns.PathsToday and ns.PathsGrid and ns.WaysTouched)
        local hbd=LibStub("HereBeDragons-2.0")
        local size=hbd.GetZoneSize
        hbd.GetZoneSize=function(_,id)
            if id==1434 then return 250,251 elseif id==99 then return 25601,1 end
            return 0,0
        end
        local w,h=ns.PathsGrid(1434)
        local huge,missing=ns.PathsGrid(99),ns.PathsGrid(10)
        hbd.GetZoneSize=size
        assert(w==10 and h==11 and not huge and not missing and type(ns.PathsToday())=="number")
        local function findFunc(root,name,seen)
            seen=seen or {}
            if seen[root] then return end
            seen[root]=true
            for i=1,100 do
                local k,v=debug.getupvalue(root,i)
                if not k then break end
                if k==name then return v end
                if type(v)=="function" then local f=findFunc(v,name,seen); if f then return f end end
            end
        end
        local record=assert(findFunc(ns.PathsLook,"Record"))
        local fall=assert(findFunc(ns.PathsLook,"AddFall"))
        local prune=assert(findFunc(record,"Prune"))
        local repair=assert(findFunc(ns.PathsLook,"LookThrough"))
        local old=ns.WaysTouched
        local z,k,n=1434,key(4,4,5),0
        ns.WaysTouched=function(zone,id) assert(zone==z); if id==k then n=n+1 end end
        local ok,err=pcall(function()
            local p={total=0,zones={}}
            record(p,z,4,4,1,0,1,false,false); assert(n==1,"new")
            record(p,z,4,4,1,0,1,false,false); assert(n==2,"repeat")
            fall(p,z,k); assert(n==3,"fall")
            local _,limit=ns.PathsLimits()
            for i=1,limit do p.zones[z].e[i]=pack(100,0)+1 end
            p.zones[z].e[k]=pack(100,0)
            p.zones[z].n,p.total=limit+1,limit+1
            prune(p,z); assert(n==4,"prune")
            p.zones[z]={n=1,e={[k]=-1}}
            repair(p); assert(n==5,"repair")
        end)
        ns.WaysTouched=old
        assert(ok,err)
    elseif part=="controls" then
        local send,write,grid=C_ChatInfo.SendAddonMessage,ns.Print,ns.PathsGrid
        C_ChatInfo.SendAddonMessage=function() error("offline controls used the channel") end
        local lines={}
        ns.Print=function(msg) lines[#lines+1]=msg end
        local old, full, realm = ns.db, UnitFullName, GetNormalizedRealmName
        UnitFullName = function() return "Alice","Realm" end
        GetNormalizedRealmName = function() return "Realm" end
        local db={sync={enabled=true,public=true},paths={total=0,zones={}}}
        local ok,err=pcall(function()
            ns.db=db
            ns.PathsGrid=function(map) if map==1434 then return 2,2 end end
            db.paths.zones[1434]={e={[key(0,0,5)]=pack(100,0),[key(1,0,5)]=pack(100,0)}}
            db.paths.zones[99]={e={[key(0,0,5)]=pack(100,0)}}
            SlashCmdList.GATHERCRAFT("ways")
            -- (0.2.7 wege1) the limit of the own pieces stands beside their number
            assert(lines[1]==ns.L["Own ways: %d of at most %d. Outside the map grid: %d."]:format(3,60000,1),tostring(lines[1]))
            assert(lines[2]==ns.L["Ways with unknown map size: %d."]:format(1))
            local state=W.State()
            assert(state.share and state.use and not state.collector)
            W.Set("share",false); W.Set("use",false)
            local generation=W.State().generation
            ns.WaysTouched(1434,8)
            assert(W.WasTouched(1434,8))
            assert(not W.State().send and not W.State().receive)
            db.sync.enabled=false; assert(W.State().generation>generation)
            db.sync.enabled=true; assert(not W.State().send)
            W.Command("collector on"); assert(W.State().receive and not W.State().use)
            UnitFullName=function() end
            assert(not W.State().receive,"unsafe own identity")
            UnitFullName=function() return "Alice","Realm" end
            W.Command("collector off"); assert(not W.State().receive)
            assert(not db.waysShareNotices)
            W.Set("share",true)
            W.Refresh()
            assert(not db.waysShareNotices and not W.State().send, "Share created a first-notice marker")

            local defaults={sync={enabled=true, public=true}}
            local function unexpected() error("unexpected way-sharing announcement") end
            for login=1,2 do
                local sharing,event=sharingSession(defaults,unexpected)
                event("PLAYER_LOGIN")
                event("PLAYER_ENTERING_WORLD")
                event("CHANNEL_UI_UPDATE")
                for _,flag in ipairs({"enabled","public"}) do
                    defaults.sync[flag]=false; sharing.Refresh()
                    defaults.sync[flag]=true; sharing.Refresh()
                end
                assert(not defaults.waysShareNotices and not sharing.State().send, "first notice consumed")
            end
            local clock, wallClock, getChannel = GetTime, time, GetChannelName
            local age, sinceNotice = 0, 0
            local who=assert(ns.PlayerKey())
            local timed={sync={enabled=true,public=true},waysShareNotices={[who]=10000}}
            local timedOK,timedError=pcall(function()
                GetTime=function() return 1000+age end
                time=function() return 10000+sinceNotice end
                GetChannelName=function() return 1 end
                local sharing,event=sharingSession(timed,unexpected)
                event("PLAYER_LOGIN")
                age,sinceNotice=299,900
                assert(not sharing.State().send, "send before 300 seconds after login")
                age=300
                assert(sharing.State().send, "send still blocked at 300 seconds after login")
                age,sinceNotice=900,599
                assert(not sharing.State().send, "send before 600 seconds after notice")
                sinceNotice=600
                assert(sharing.State().send, "send still blocked at 600 seconds after notice")
                timed.waysShareNotices=nil
                assert(not sharing.State().send, "send without notice")
                local gen=sharing.State().generation
                sharing.Set("use",false)
                assert(sharing.State().generation>gen, "Use off kept the generation")
                gen=sharing.State().generation
                sharing.Set("use",true)
                assert(sharing.State().generation>gen, "Use on kept the generation")
            end)
            GetTime,time,GetChannelName=clock,wallClock,getChannel
            assert(timedOK,timedError)
            -- A packet already encoded before a confirmed clear must become stale.
            local queued = assert(W.Encode(1434,db.paths.zones[1434].e))[1]
            assert(queued, "missing queued test packet")
            local beforeClear=W.State().generation
            SlashCmdList.GATHERCRAFT("paths clear")
            assert(W.State().generation==beforeClear and db.paths.total>0, "clear prompt invalidated own ways")
            SlashCmdList.GATHERCRAFT("paths clear yes")
            assert(W.State().generation>beforeClear and db.paths.total==0 and next(db.paths.zones)==nil,
                "confirmed clear left queued ways valid")
            ns.db={sync=db.sync}; assert(not W.WasTouched(1434,8))
        end)
        C_ChatInfo.SendAddonMessage,ns.Print,ns.PathsGrid=send,write,grid
        ns.db,UnitFullName,GetNormalizedRealmName=old,full,realm
        W.State()
        assert(ok,err)
    end
end
