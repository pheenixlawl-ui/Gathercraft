-- Check all sections at the embedded width used by the UI regression tests.
-- (the merge of the release 0.2.4, 28.11.2026) The donation of the ways is on Sharing again (0.2.4 a16: its switch and
-- its button under Paths - the release's own step checks them and that Fishing has none). The two switches of the
-- ways' sharing stand to the right of those two rows, in a second column at 264 px: the page has no row left
-- (432 of 440 px), and nothing of the release's page moves.
return function(ns, frames)
    ns.ToggleOptions()
    local used=ns.OptionsUsedHeight()
    local function width(text)
        local px=0
        for char in (text or ""):gsub("|c%x%x%x%x%x%x%x%x",""):gsub("|r",""):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
            px=px+(#char>=3 and 11 or 6)
        end
        return px
    end
    local pages={}
    for _,f in ipairs(frames) do
        if type(f.key)=="string" and used[f.key] then pages[f.key]=f end
    end
    for _,k in ipairs({"map","runs","level","sync","alerts","fishing","general"}) do
        local page=assert(pages[k],k)
        local bottom=assert(used[k])
        if type(page.rows)=="table" then
            local flow=-page.rowsTop
            for _,row in ipairs(page.rows) do
                local h=12*math.max(1,math.ceil(width(row.fs and row.fs:GetText())/436))
                flow=flow+(row.holder and row.h or row.cb and math.max(26,h+12) or math.max(16,h+5))
            end
            bottom=math.max(bottom,flow)
        end
        assert(bottom<=440,k.." needs "..bottom.." px")
    end
    -- (the release's page: Sharing goes down to 432 px - the two switches of the ways' sharing cost no row)
    assert(used.sync==432,"Sharing goes down to "..tostring(used.sync).." px (the release 0.2.4: 432)")
    local function findOn(page,label,kind)
        for _,f in ipairs(frames) do
            if f.__parent==page and f.__kind==kind and f:GetText()==ns.L[label] then return f end
        end
    end
    local function box(fs) return assert((fs.__pts.LEFT or fs.__pts.TOPLEFT)[1],"a switch's label without its box") end
    local function at(f) local p=assert(f.__pts.TOPLEFT,"not placed by its top left corner") return p[1],p[2] end
    local COLUMN,PAGE=264,510
    -- the donation's two rows, as the release has them: the switch at the left edge, the button under it
    local hint=assert(findOn(pages.sync,"Donation hint in chat","FontString"),"the donation's switch is not on Sharing")
    local button=assert(findOn(pages.sync,"Share my ways...","Button"),"the donation's button is not on Sharing")
    local hx,hy=at(box(hint))
    local bx,by=at(button)
    assert(hx==0 and bx==6 and by==hy-26,("the donation's rows: the switch at %s/%s, the button at %s/%s"):format(hx,hy,bx,by))
    assert(bx+240<=COLUMN-8,"the donation's button reaches into the second column")
    -- the ways' two switches: on Sharing, in the second column, one beside each of the donation's rows
    local share=assert(findOn(pages.sync,"Share ridden ways","FontString"),"Share ridden ways is not on Sharing")
    local use=assert(findOn(pages.sync,"Use shared ways","FontString"),"Use shared ways is not on Sharing")
    local sx,sy=at(box(share))
    local ux,uy=at(box(use))
    assert(sx==COLUMN and ux==COLUMN and sy==hy and uy==by,
        ("the ways' switches: Share at %s/%s, Use at %s/%s (the donation's switch at %s, its button at %s)"):format(sx,sy,ux,uy,hy,by))
    for _,k in ipairs({"map","runs","level","alerts","fishing","general"}) do
        assert(not findOn(pages[k],"Share ridden ways","FontString") and not findOn(pages[k],"Use shared ways","FontString"),"a ways switch on the page "..k)
    end
    -- nothing lies over anything, in every language: the donation's label ends before the second column, the
    -- ways' labels end inside the page
    local langs=0
    local function each(label,room,what)
        assert(width(label)<=room,("enUS: %s is %d px wide, the room is %d"):format(what,width(label),room))
        for lang,dict in pairs(ns.Locales) do
            local text=dict[label]
            assert(type(text)=="string" and text~="",lang.." lacks "..label)
            assert(width(text)<=room,("%s: %s '%s' is %d px wide, the room is %d"):format(lang,what,text,width(text),room))
        end
    end
    for _ in pairs(ns.Locales) do langs=langs+1 end
    assert(langs>=9,"test setup: the translations ("..langs..")")
    each("Donation hint in chat",COLUMN-28-4,"the donation switch's label")
    each("Share ridden ways",PAGE-COLUMN-28,"the label of Share ridden ways")
    each("Use shared ways",PAGE-COLUMN-28,"the label of Use shared ways")
    local detail = "Shares the ways you rode on earlier days with other Gathercraft players. A pseudonymous sender code is stored with them, and players in the channel can see which character sends. Turn off to stop sharing."
    for lang, dict in pairs(ns.Locales) do
        assert(type(dict[detail])=="string" and dict[detail]~="", lang.." lacks the Share explanation")
    end
    local cb = box(share)
    cb:GetScript("OnEnter")(cb)
    assert(GameTooltip:GetText()==ns.L[detail], "Share tooltip differs from section 10")
    cb:GetScript("OnLeave")(cb)
    -- the switches work where they stand now (the same saved values as before)
    local keep={share=ns.db.waysShareOff,use=ns.db.waysUseOff}
    local ub=box(use)
    local was=ns.WaysSync.State().use
    ub:SetChecked(not was) ub.__scripts.OnClick(ub)
    local now=ns.WaysSync.State().use
    ub:SetChecked(was) ub.__scripts.OnClick(ub)
    assert(now==not was and ns.WaysSync.State().use==was,"Use shared ways does not switch where it stands")
    ns.db.waysShareOff,ns.db.waysUseOff=keep.share,keep.use
    -- the nodes' switch on this page tells the ways' sync at once (0.2.5 S4a-1, kept in the merge): what waits for
    -- the ways belongs to the state before - the ways' generation moves with the click, not a frame later
    local nodes=assert(findOn(pages.sync,"Share nodes with other players","FontString"),"the nodes' switch is not on Sharing")
    local nb=box(nodes)
    local on=ns.db.sync.enabled==true
    ns.WaysSync.State()
    local gen=ns.WaysSync.Generation()
    nb:SetChecked(not on) nb.__scripts.OnClick(nb)
    local moved=ns.WaysSync.Generation()~=gen
    nb:SetChecked(on) nb.__scripts.OnClick(nb)
    assert(moved and (ns.db.sync.enabled==true)==on,"the nodes' switch on Sharing does not tell the ways' sync at once")
    ns.ShowOptionsSection("general")
end
