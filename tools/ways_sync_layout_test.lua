-- Check all sections at the embedded width used by the UI regression tests.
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
    local function findOn(page,label,kind)
        for _,f in ipairs(frames) do
            if f.__parent==page and f.__kind==kind and f:GetText()==ns.L[label] then return f end
        end
    end
    assert(findOn(pages.fishing,"Ways","FontString") and findOn(pages.fishing,"Share my ways...","Button"))
    for _,label in ipairs({"Share ridden ways","Use shared ways"}) do
        local fs=assert(findOn(pages.sync,label,"FontString"),label)
        assert(width(fs:GetText())<=235-28,label.." overlaps the next control")
    end
    local detail = "Shares the ways you rode on earlier days with other Gathercraft players. A pseudonymous sender code is stored with them, and players in the channel can see which character sends. Turn off to stop sharing."
    for lang, dict in pairs(ns.Locales) do
        assert(type(dict[detail])=="string" and dict[detail]~="", lang.." lacks the Share explanation")
    end
    local label = findOn(pages.sync,"Share ridden ways","FontString")
    local anchor = label.__pts.LEFT or label.__pts.TOPLEFT
    local box = assert(anchor[1])
    box:GetScript("OnEnter")(box)
    assert(GameTooltip:GetText()==ns.L[detail], "Share tooltip differs from section 10")
    box:GetScript("OnLeave")(box)
    ns.ShowOptionsSection("general")
end
