-- Recipe Radar
-- Shows a small window when you come near a vendor who sells recipes for your professions that you
-- haven't learned and don't already have in your bags or bank. Vendor data: Data.lua.

local ADDON, ns = ...
local TITLE = "Recipe Radar"
local defaults = {
    enabled = true, sound = true, chat = true, aboveSkill = true, locked = false, range = 150, debug = false,
}
local RANGES = { 50, 100, 150, 250, 400 }
local ALERT_COOLDOWN = 600      -- seconds before the same vendor alerts again
local SOLD_OUT_TIME = 1800      -- limited stock: say "sold out" for this long after seeing it gone
local NO_RECIPES_TIME = 86400   -- vendor listed none of its recipes: could be a filter, so ask again after a day
local MAX_VENDORS, MAX_RECIPES = 3, 8
local WIDTH, ROW = 310, 18

-- Data.lua fields
local SPELL, SKILL, REQ, PRICE, FACTION, STANDING, SIDE, SPEC, QUEST, RENOWN, NAME, TOKEN = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12
local V_NAME, V_SIDE, V_SEASONAL, V_AREA, V_POS, V_ITEMS = 1, 2, 3, 4, 5, 6

local function db() return RecipeRadarDB end
local function say(msg) print("|cff66ccff" .. TITLE .. ":|r " .. msg) end
local function dbg(msg) if db() and db().debug then say("|cff808080" .. msg .. "|r") end end
local function secret(v) return issecretvalue and issecretvalue(v) end

---------------------------------------------------------------------------
-- What this character can use
---------------------------------------------------------------------------
local skills = {}        -- skillLine -> rank
local side               -- "A" / "H"
local known = {}         -- spell -> true (only "yes" is remembered)
local wanted = {}        -- npc -> list, emptied whenever something changes

local function Changed() wipe(wanted) end

local function ReadSkills()
    wipe(skills)
    -- GetProfessions has nil holes, so no ipairs
    local t = { GetProfessions() }
    for i = 1, select("#", GetProfessions()) do
        if t[i] then
            local _, _, rank, _, _, _, line = GetProfessionInfo(t[i])
            if line then skills[line] = rank or 0 end
        end
    end
    Changed()
end

local function Knows(spell)
    if known[spell] then return true end
    local ok, yes = pcall(C_SpellBook.IsSpellKnown, spell)
    if not (ok and yes) then
        local ok2, info = pcall(C_TradeSkillUI.GetRecipeInfo, spell)
        yes = ok2 and type(info) == "table" and info.learned
    end
    if yes then known[spell] = true end
    return yes and true or false
end

-- bags + bank + account bank
local function Owns(item)
    return (C_Item.GetItemCount(item, true, false, true, true) or 0) > 0
end

-- Merchant's Favor patterns ask a standing that isn't in the item data; guides agree it follows the price
local function FavorStanding(token)
    local amount = tonumber(token:match("^currency:3402,(%d+)$"))
    if not amount or amount < 60 then return end
    return side == "A" and 2586 or 2587, amount >= 90 and 6 or 5
end

-- Why this character can't use the recipe even with enough skill, or nil
local function LockedBy(r)
    if r[SPEC] > 0 and not Knows(r[SPEC]) then
        local info = C_Spell.GetSpellInfo(r[SPEC])
        return "needs " .. (info and info.name or "a specialization")
    end
    local faction, reaction = r[FACTION], r[STANDING] + 1
    if faction == 0 then faction, reaction = FavorStanding(r[TOKEN]) end
    if faction then
        local data = C_Reputation.GetFactionDataByID(faction)
        if not data or data.reaction < reaction then
            return "needs " .. (_G["FACTION_STANDING_LABEL" .. reaction] or "reputation") ..
                (data and data.name and (" with " .. data.name) or "")
        end
    end
    if r[QUEST] > 0 and not C_QuestLog.IsQuestFlaggedCompleted(r[QUEST]) then return "needs a quest done first" end
    if r[RENOWN] ~= "" then
        local level, track = r[RENOWN]:match("^(%d+)|(.*)$")
        return "needs " .. (track or "renown") .. " " .. (level or "")
    end
end

-- What's It For? (optional) saves every shop you open on Forever: [item][npc] = {limited, ...}
local wifShops = {}      -- npc -> true: a shop it has seen

local function WifData()
    local t = type(WhatsItForVendors) == "table" and WhatsItForVendors.Forever
    return type(t) == "table" and t or nil
end

local function WifSaw(npc, item)
    local offers = WifData() and WifData()[item]
    local offer = type(offers) == "table" and offers[npc]
    return type(offer) == "table" and offer or nil
end

local function ReadWifShops()
    for _, offers in pairs(WifData() or {}) do
        if type(offers) == "table" then
            for npc, offer in pairs(offers) do
                if type(offer) == "table" then wifShops[npc] = true end
            end
        end
    end
end

-- Limited stock, only as seen in real shops: few recipes are limited on Forever (Classic's lists are wrong here)
local function IsLimited(npc, item)
    if db().limited[npc] and db().limited[npc][item] then return true end
    local offer = WifSaw(npc, item)
    return offer and offer.limited and true or false
end

-- Did a visit show that this vendor doesn't sell the recipe? Our own last visit counts first.
local function NotSoldHere(npc, item)
    if db().visited[npc] then
        local absent = db().absent[npc]
        local untilTime = absent and absent[item]
        return untilTime and (untilTime == 0 or untilTime > time()) or false
    end
    return wifShops[npc] and not WifSaw(npc, item) or false
end

-- Recipes worth buying from this vendor:
-- { {item, r, low = skill too low, locked = reason, limited, gone = when you saw it sold out} }
local function Wanted(npc)
    local list = wanted[npc]
    if list then return list end
    list = {}
    local v = ns.vendors[npc]
    if v[V_SIDE] == "" or v[V_SIDE] == side then
        for _, item in ipairs(v[V_ITEMS]) do
            local r = ns.recipes[item]
            local rank = r and skills[r[SKILL]]
            local limited = IsLimited(npc, item)
            -- a limited recipe may just be sold out, so it always stays on the list
            local hidden = not limited and NotSoldHere(npc, item)
            if rank and (r[SIDE] == "" or r[SIDE] == side) and not hidden
                and not Knows(r[SPELL]) and not Owns(item) then
                local low = rank < r[REQ]
                local locked = LockedBy(r)
                if (db().aboveSkill or not low) and (db().locked or not locked) then
                    list[#list + 1] = { item = item, r = r, low = low, locked = locked, limited = limited,
                        gone = limited and db().gone[npc] and db().gone[npc][item] or nil }
                end
            end
        end
        table.sort(list, function(a, b)
            local ab, bb = (a.low or a.locked) and 1 or 0, (b.low or b.locked) and 1 or 0
            if ab ~= bb then return ab < bb end
            if a.r[REQ] ~= b.r[REQ] then return a.r[REQ] < b.r[REQ] end
            return a.item < b.item
        end)
    end
    wanted[npc] = list
    return list
end

---------------------------------------------------------------------------
-- Where vendors are. World positions are in yards: x grows north, y grows west.
---------------------------------------------------------------------------
local spots = {}         -- npc -> { {continent, x, y, map, mx, my}, ... }

local function BuildSpots(npc)
    local out, pos = {}, ns.vendors[npc][V_POS]
    for i = 1, #pos, 3 do
        local map, mx, my = pos[i], pos[i + 1] / 100, pos[i + 2] / 100
        local continent, p = C_Map.GetWorldPosFromMapPos(map, CreateVector2D(mx, my))
        if continent and p then
            local x, y = p:GetXY()
            out[#out + 1] = { continent, x, y, map, mx, my }
        end
    end
    if #out > 0 or #pos == 0 then spots[npc] = out end -- maps not ready yet: ask again next scan
    return out
end

local function PlayerPos()
    local x, y, _, continent = UnitPosition("player")
    if not x or secret(x) then return end
    return continent, x, y
end

-- Distance to the vendor's closest spot, and that spot
local function Nearest(npc, continent, x, y)
    local best, spot
    for _, s in ipairs(spots[npc] or BuildSpots(npc)) do
        if s[1] == continent then
            local d = (s[2] - x) ^ 2 + (s[3] - y) ^ 2
            if not best or d < best then best, spot = d, s end
        end
    end
    if best then return math.sqrt(best), spot end
end

-- Every vendor with something to buy on this continent, closest first
local function AllByDistance()
    local out = {}
    local continent, x, y = PlayerPos()
    if not continent then return out end
    for npc in pairs(ns.vendors) do
        local dist, spot = Nearest(npc, continent, x, y)
        if dist and #Wanted(npc) > 0 then out[#out + 1] = { npc = npc, dist = dist, spot = spot } end
    end
    table.sort(out, function(a, b) return a.dist < b.dist end)
    return out
end

---------------------------------------------------------------------------
-- Text
---------------------------------------------------------------------------
local function ItemText(e)
    local name, _, quality = C_Item.GetItemInfo(e.item)
    if not name then
        C_Item.RequestLoadItemDataByID(e.item)
        name = C_Item.GetItemNameByID(e.item) or (e.r[NAME] ~= "" and e.r[NAME]) or ("item " .. e.item)
    end
    local color = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality or 1]
    return (color and color.hex or "|cffffffff") .. name .. "|r"
end

local function PriceText(r)
    local kind, id, amount = r[TOKEN]:match("^(%a+):(%d+),(%d+)$")
    if kind then
        local icon
        if kind == "currency" then
            local info = C_CurrencyInfo.GetCurrencyInfo(tonumber(id))
            icon = info and info.iconFileID
        else
            icon = C_Item.GetItemIconByID(tonumber(id))
        end
        return amount .. (icon and (" |T" .. icon .. ":12|t") or " tokens")
    end
    return r[PRICE] > 0 and C_CurrencyInfo.GetCoinTextureString(r[PRICE], 10) or ""
end

local function StockText(e)
    if not e.limited then return "" end
    if e.gone and time() - e.gone < SOLD_OUT_TIME then return "|cffff5050sold out|r  " end
    return "|cffffa040limited|r  "
end

---------------------------------------------------------------------------
-- Waypoint
---------------------------------------------------------------------------
local function SetWaypoint(spot, name)
    if not spot then return end
    local map, x, y = spot[4], spot[5], spot[6]
    if C_Map.CanSetUserWaypointOnMap(map) then
        C_Map.SetUserWaypoint({ uiMapID = map, position = CreateVector2D(x, y) })
        C_SuperTrack.SetSuperTrackedUserWaypoint(true)
        say("waypoint set to " .. name .. ".")
    else
        say(("%s is at %.1f, %.1f (this map doesn't allow waypoints)."):format(name, x * 100, y * 100))
    end
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local win = CreateFrame("Frame", "RecipeRadarFrame", UIParent, "BackdropTemplate")
win:SetSize(WIDTH, 60)
win:SetPoint("RIGHT", UIParent, "RIGHT", -260, 80)
win:SetFrameStrata("MEDIUM")
win:SetClampedToScreen(true)
win:SetMovable(true)
win:EnableMouse(true)
win:RegisterForDrag("LeftButton")
win:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 14, insets = { left = 3, right = 3, top = 3, bottom = 3 },
})
win:SetBackdropColor(0.05, 0.05, 0.08, 0.9)
win:SetBackdropBorderColor(0.6, 0.5, 0.3)
win:Hide()
win:SetScript("OnDragStart", win.StartMoving)
win:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    -- keep the top edge in place when the window grows or shrinks
    local left, top = self:GetLeft(), self:GetTop()
    if left and top then
        db().pos = { left, top }
        self:ClearAllPoints()
        self:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
    end
end)

local head = win:CreateFontString(nil, "ARTWORK", "GameFontNormal")
head:SetPoint("TOPLEFT", 10, -9)
head:SetText(TITLE)

local shown = {}         -- what the window lists: { {npc, dist, spot}, ... }
local dismissed = {}     -- npc -> true until you walk away
local preview = false

local close = CreateFrame("Button", nil, win, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", 0, 0)
close:SetScale(0.8)
close:SetScript("OnClick", function()
    for _, n in ipairs(shown) do dismissed[n.npc] = true end
    preview = false
    win:Hide()
end)

local vendorRows, recipeRows = {}, {}

local function VendorRow(i)
    local row = vendorRows[i]
    if row then return row end
    row = CreateFrame("Button", nil, win)
    row:SetSize(WIDTH - 16, ROW + 2)
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    row.arrow = row:CreateTexture(nil, "ARTWORK")
    row.arrow:SetSize(22, 22)
    row.arrow:SetPoint("LEFT", -2, 0)
    row.arrow:SetTexture("Interface\\Minimap\\MinimapArrow")
    row.dist = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    row.dist:SetPoint("RIGHT", -4, 0)
    row.name = row:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    row.name:SetPoint("LEFT", 22, 0)
    row.name:SetPoint("RIGHT", row.dist, "LEFT", -6, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    row:SetScript("OnClick", function(self) SetWaypoint(self.near.spot, ns.vendors[self.near.npc][V_NAME]) end)
    row:SetScript("OnEnter", function(self)
        local v = ns.vendors[self.near.npc]
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText(v[V_NAME], 1, 0.82, 0)
        if v[V_SEASONAL] then GameTooltip:AddLine("Only here during a holiday event.", 1, 0.5, 0.25) end
        if self.near.spot then GameTooltip:AddLine("Click: set a map waypoint", 0.4, 0.8, 1) end
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", GameTooltip_Hide)
    vendorRows[i] = row
    return row
end

local function RecipeRow(i)
    local row = recipeRows[i]
    if row then return row end
    row = CreateFrame("Frame", nil, win)
    row:SetSize(WIDTH - 16, ROW)
    row:EnableMouse(true)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(15, 15)
    row.icon:SetPoint("LEFT", 4, 0)
    row.price = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    row.price:SetPoint("RIGHT", -4, 0)
    row.name = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    row.name:SetPoint("LEFT", row.icon, "RIGHT", 5, 0)
    row.name:SetPoint("RIGHT", row.price, "LEFT", -6, 0)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    row:SetScript("OnEnter", function(self)
        local e = self.entry
        if not e then return end
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetItemByID(e.item)
        if e.limited then
            GameTooltip:AddLine("Limited stock: it may be sold out.", 1, 0.63, 0.25)
            if e.gone then
                local min = math.floor((time() - e.gone) / 60)
                GameTooltip:AddLine("Not there when you last looked, " .. (min < 1 and "just now"
                    or min < 120 and min .. " min ago" or math.floor(min / 60) .. " hours ago") .. ".", 1, 0.63, 0.25)
            end
        end
        if e.low then GameTooltip:AddLine("Your skill is too low for now: needs " .. e.r[REQ] .. ".", 1, 0.3, 0.3) end
        if e.locked then GameTooltip:AddLine("Can't use yet: " .. e.locked .. ".", 1, 0.3, 0.3, true) end
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", GameTooltip_Hide)
    recipeRows[i] = row
    return row
end

local function Render()
    local y, vi, ri = -28, 0, 0
    for n = 1, math.min(#shown, MAX_VENDORS) do
        local near = shown[n]
        vi = vi + 1
        local row = VendorRow(vi)
        row.near = near
        row.name:SetText(ns.vendors[near.npc][V_NAME])
        row.dist:SetText(near.dist and ("%d yd"):format(near.dist) or "in here")
        row.arrow:SetShown(near.spot ~= nil)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 8, y)
        row:Show()
        y = y - ROW - 2
        local list = Wanted(near.npc)
        local count = #list > MAX_RECIPES and MAX_RECIPES - 1 or #list
        for i = 1, count do
            local e = list[i]
            ri = ri + 1
            local r = RecipeRow(ri)
            r.entry = e
            r.icon:SetTexture(C_Item.GetItemIconByID(e.item))
            r.icon:SetDesaturated((e.low or e.locked) and true or false)
            r.name:SetText(ItemText(e) .. (e.low and (" |cffff5050(" .. e.r[REQ] .. ")|r") or "")
                .. (e.locked and " |cffff5050(locked)|r" or ""))
            r.price:SetText(StockText(e) .. PriceText(e.r))
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", 8, y)
            r:Show()
            y = y - ROW
        end
        if #list > count then
            ri = ri + 1
            local r = RecipeRow(ri)
            r.entry = nil
            r.icon:SetTexture(nil)
            r.name:SetText("|cff808080and " .. (#list - count) .. " more|r")
            r.price:SetText("")
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", 8, y)
            r:Show()
            y = y - ROW
        end
        y = y - 4
    end
    for i = vi + 1, #vendorRows do vendorRows[i]:Hide() end
    for i = ri + 1, #recipeRows do recipeRows[i]:Hide() end
    win:SetHeight(-y + 6)
end

-- Arrows and distances follow you smoothly between scans
local elapsed = 0
win:SetScript("OnUpdate", function(_, dt)
    elapsed = elapsed + dt
    if elapsed < 0.05 then return end
    elapsed = 0
    local continent, x, y = PlayerPos()
    local facing = GetPlayerFacing()
    if not continent then return end
    for _, row in ipairs(vendorRows) do
        local s = row:IsShown() and row.near.spot
        if s and s[1] == continent then
            local north, west = s[2] - x, s[3] - y
            row.dist:SetText(("%d yd"):format(math.sqrt(north * north + west * west)))
            if facing and not secret(facing) then
                row.arrow:SetRotation(math.atan2(west, north) - facing)
            end
        end
    end
end)

---------------------------------------------------------------------------
-- Scan
---------------------------------------------------------------------------
local inRange = {}       -- npc -> true
local lastAlert = {}     -- npc -> GetTime()

local function Alert(near)
    local now = GetTime()
    if lastAlert[near.npc] and now - lastAlert[near.npc] < ALERT_COOLDOWN then return false end
    lastAlert[near.npc] = now
    if db().chat then
        local n = #Wanted(near.npc)
        say(("|cffffd100%s|r%s sells %d recipe%s you don't have."):format(ns.vendors[near.npc][V_NAME],
            near.dist and (" (%d yd)"):format(near.dist) or "", n, n == 1 and "" or "s"))
    end
    return true
end

local function Scan()
    if preview then
        if #shown > 0 then Render() end
        return
    end
    wipe(shown)
    if db().enabled and next(skills) and not UnitOnTaxi("player") then
        local continent, x, y = PlayerPos()
        local zone = GetRealZoneText()
        local ding = false
        for npc, v in pairs(ns.vendors) do
            local dist, spot
            if continent then dist, spot = Nearest(npc, continent, x, y) end
            -- a little slack on the way out, so the edge of the range doesn't flicker
            local near = dist and dist <= db().range * (inRange[npc] and 1.2 or 1)
            if not dist and #v[V_POS] == 0 and v[V_AREA] > 0 and zone and zone ~= "" then
                near = C_Map.GetAreaInfo(v[V_AREA]) == zone -- dungeon vendor: no position, just "in here"
            end
            if near and #Wanted(npc) > 0 then
                local entry = { npc = npc, dist = dist, spot = spot }
                if not inRange[npc] then
                    inRange[npc] = true
                    ding = Alert(entry) or ding
                end
                if not dismissed[npc] then shown[#shown + 1] = entry end
            elseif not near then
                inRange[npc], dismissed[npc] = nil, nil
            end
        end
        if ding and db().sound then PlaySound(SOUNDKIT and SOUNDKIT.UI_EPICLOOT_TOAST or 31578, "Master") end
        table.sort(shown, function(a, b) return (a.dist or 0) < (b.dist or 0) end)
    end
    if #shown > 0 then
        Render()
        win:Show()
    else
        win:Hide()
    end
end

---------------------------------------------------------------------------
-- An open vendor window shows what is really in stock
---------------------------------------------------------------------------
local reading = 0       -- newest read; an older delayed retry gives up

local function ReadMerchant(tries)
    tries = type(tries) == "number" and tries or 0
    reading = reading + 1
    local this = reading
    local guid = UnitGUID("npc")
    if not guid or secret(guid) then return end
    local npc = tonumber(guid:match("^Creature%-.-%-.-%-.-%-.-%-(%d+)%-") or "")
    local count = GetMerchantNumItems() or 0
    if not npc or count == 0 then return end
    local soldOut, sold, loading = {}, {}, false
    for i = 1, count do
        local item = GetMerchantItemID(i)
        local info = C_MerchantFrame.GetItemInfo(i)
        if not item then
            if not (info and info.currencyID) then loading = true end
        elseif ns.recipes[item] then
            sold[item] = true
            if info and info.numAvailable and info.numAvailable >= 0 then -- unlimited says -1
                db().limited[npc] = db().limited[npc] or {}
                db().limited[npc][item] = true
                if info.numAvailable == 0 then soldOut[item] = true end
            end
        end
    end
    if loading and tries < 10 then
        C_Timer.After(0.5, function() if this == reading then ReadMerchant(tries + 1) end end)
        return
    end
    local v = ns.vendors[npc]
    -- A vendor (or a recipe on one) the data doesn't have: remember it
    if next(sold) then
        local learned = db().learned[npc]
        local has = {}
        if v then for _, item in ipairs(v[V_ITEMS]) do has[item] = true end end
        for item in pairs(sold) do
            if not has[item] then
                if not v then
                    local map = C_Map.GetBestMapForUnit("player")
                    local p = map and C_Map.GetPlayerMapPosition(map, "player")
                    local name = UnitName("npc")
                    if not p or not name or secret(name) then break end
                    local mx, my = p:GetXY()
                    v = { name, side, false, 0, { map, mx * 100, my * 100 }, {} }
                    ns.vendors[npc] = v
                    learned = v
                    db().learned[npc] = v
                end
                v[V_ITEMS][#v[V_ITEMS] + 1] = item
                learned = learned or { v[V_NAME], v[V_SIDE], v[V_SEASONAL], v[V_AREA], v[V_POS], {} }
                if learned ~= v then learned[V_ITEMS][#learned[V_ITEMS] + 1] = item end
                db().learned[npc] = learned
                dbg("learned that " .. v[V_NAME] .. " sells item " .. item)
            end
        end
    end
    -- Limited recipes not in the shop are sold out: they stay on the list, marked. Any other recipe that isn't
    -- in the shop is not sold here, whatever the data says. Each visit starts over.
    if v and not loading then
        local absent, gone = {}, {}
        for _, item in ipairs(v[V_ITEMS]) do
            if soldOut[item] or not sold[item] then
                if IsLimited(npc, item) then
                    gone[item] = time()
                else
                    absent[item] = next(sold) and 0 or time() + NO_RECIPES_TIME
                end
            end
        end
        db().visited[npc] = time()
        db().absent[npc] = next(absent) and absent or nil
        db().gone[npc] = next(gone) and gone or nil
        local n = 0
        for _ in pairs(absent) do n = n + 1 end
        for _ in pairs(gone) do n = n + 1 end
        dbg(("%s: %d items in the shop, %d of %d known recipes missing or sold out (filter %s)"):format(
            v[V_NAME], count, n, #v[V_ITEMS], tostring(GetMerchantFilter())))
    else
        dbg("couldn't read this shop's stock (loading " .. tostring(loading) .. ")")
    end
    Changed()
    Scan()
end

---------------------------------------------------------------------------
-- Settings panel (Esc > Options > AddOns > Recipe Radar)
---------------------------------------------------------------------------
local panel = CreateFrame("Frame")
panel.name = TITLE
local category
local checks = {}

local function RefreshPanel()
    for key, cb in pairs(checks) do cb:SetChecked(db()[key]) end
end
panel:SetScript("OnShow", RefreshPanel)

local function Apply()
    Changed()
    RefreshPanel()
    Scan()
end

local function BuildPanel()
    local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -16)
    title:SetText(TITLE)
    local desc = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    desc:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    desc:SetText("Shows nearby vendors with recipes for your professions that you haven't learned and don't own.")
    local anchor = desc
    local function AddCheck(key, label, tip)
        local cb = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
        cb:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -10)
        local text = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        text:SetPoint("LEFT", cb, "RIGHT", 4, 1)
        text:SetText(label)
        cb:SetScript("OnClick", function(self)
            db()[key] = self:GetChecked() and true or false
            Apply()
        end)
        cb:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(label, 1, 1, 1)
            GameTooltip:AddLine(tip, nil, nil, nil, true)
            GameTooltip:Show()
        end)
        cb:SetScript("OnLeave", GameTooltip_Hide)
        checks[key] = cb
        anchor = cb
    end
    AddCheck("enabled", "Enable Recipe Radar", "Watch for recipe vendors while you travel.")
    AddCheck("sound", "Play a sound", "When a new vendor comes into range.")
    AddCheck("chat", "Print a chat line", "When a new vendor comes into range.")
    AddCheck("aboveSkill", "Include recipes above my skill",
        "Recipes for your professions that you can't learn yet. They are listed last, with the skill they need in red.")
    AddCheck("locked", "Include locked recipes",
        "Recipes that need a reputation, specialization, quest or renown you don't have yet.")

    local label = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    label:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 4, -18)
    label:SetText("Alert distance")
    local drop = CreateFrame("DropdownButton", nil, panel, "WowStyle1DropdownTemplate")
    drop:SetPoint("LEFT", label, "RIGHT", 12, 0)
    drop:SetWidth(130)
    drop:SetupMenu(function(_, root)
        for _, yards in ipairs(RANGES) do
            root:CreateRadio(yards .. " yards", function(v) return db().range == v end, function(v)
                db().range = v
                Apply()
            end, yards)
        end
    end)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local f = CreateFrame("Frame")
local handlers = {}

function handlers.ADDON_LOADED(name)
    if name ~= ADDON then return end
    f:UnregisterEvent("ADDON_LOADED")
    RecipeRadarDB = RecipeRadarDB or {}
    for k, v in pairs(defaults) do
        if RecipeRadarDB[k] == nil then RecipeRadarDB[k] = v end
    end
    RecipeRadarDB.learned = RecipeRadarDB.learned or {}
    RecipeRadarDB.absent = RecipeRadarDB.absent or {}
    RecipeRadarDB.gone = RecipeRadarDB.gone or {}
    RecipeRadarDB.limited = RecipeRadarDB.limited or {}
    RecipeRadarDB.visited = RecipeRadarDB.visited or {}
    RecipeRadarDB.stock = nil -- v0.1
    for npc, l in pairs(RecipeRadarDB.learned) do
        local v = ns.vendors[npc]
        if not v then
            ns.vendors[npc] = l
        else
            local has = {}
            for _, item in ipairs(v[V_ITEMS]) do has[item] = true end
            for _, item in ipairs(l[V_ITEMS]) do
                if not has[item] then v[V_ITEMS][#v[V_ITEMS] + 1] = item end
            end
        end
    end
end

function handlers.PLAYER_LOGIN()
    side = UnitFactionGroup("player") == "Horde" and "H" or "A"
    if db().pos then
        win:ClearAllPoints()
        win:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", db().pos[1], db().pos[2])
    end
    category = Settings.RegisterCanvasLayoutCategory(panel, TITLE)
    Settings.RegisterAddOnCategory(category)
    BuildPanel()
    ReadWifShops()
    ReadSkills()
    C_Timer.NewTicker(1, Scan)
end

handlers.PLAYER_ENTERING_WORLD = ReadSkills
handlers.SKILL_LINES_CHANGED = ReadSkills
handlers.SPELLS_CHANGED = Changed
handlers.NEW_RECIPE_LEARNED = function(spell) known[spell] = true Changed() end
handlers.BAG_UPDATE_DELAYED = Changed
handlers.UPDATE_FACTION = Changed
handlers.QUEST_TURNED_IN = Changed
handlers.MERCHANT_SHOW = function() ReadMerchant() end
handlers.MERCHANT_UPDATE = function() ReadMerchant() end
handlers.MERCHANT_CLOSED = function() reading = reading + 1 end

for ev in pairs(handlers) do pcall(f.RegisterEvent, f, ev) end
f:SetScript("OnEvent", function(_, ev, ...) handlers[ev](...) end)

---------------------------------------------------------------------------
-- Slash command
---------------------------------------------------------------------------
local function onoff(v) return v and "|cff00ff00ON|r" or "|cffff0000OFF|r" end

local function ListZone()
    local map = C_Map.GetBestMapForUnit("player")
    local n = 0
    for _, near in ipairs(AllByDistance()) do
        if near.spot[4] == map then
            n = n + 1
            say(("|cffffd100%s|r, %d yd (%.0f, %.0f):"):format(ns.vendors[near.npc][V_NAME], near.dist,
                near.spot[5] * 100, near.spot[6] * 100))
            for _, e in ipairs(Wanted(near.npc)) do
                print("   " .. ItemText(e) .. (e.low and (" |cffff5050(needs " .. e.r[REQ] .. ")|r") or "")
                    .. (e.locked and (" |cffff5050(" .. e.locked .. ")|r") or "") .. "  " .. StockText(e) .. PriceText(e.r))
            end
        end
    end
    if n == 0 then say("no known vendor in this zone has a recipe you still need.") end
end

SLASH_RECIPERADAR1 = "/reciperadar"
SLASH_RECIPERADAR2 = "/radar"
SlashCmdList.RECIPERADAR = function(arg)
    arg = (arg or ""):lower():match("^%s*(.-)%s*$")
    if arg == "zone" then
        ListZone()
    elseif arg == "test" then
        preview = not preview
        if preview then
            local all = AllByDistance()
            if #all == 0 then
                preview = false
                say("nothing to preview: no vendor on this continent has a recipe you still need.")
                return
            end
            wipe(shown)
            for i = 1, math.min(2, #all) do shown[i] = all[i] end
            say("preview of the closest vendors, however far. /radar test again to stop.")
            Render()
            win:Show()
        else
            Scan()
        end
    elseif arg == "toggle" then
        db().enabled = not db().enabled
        say("enabled " .. onoff(db().enabled))
        Apply()
    elseif arg == "debug" then
        db().debug = not db().debug
        say("debug messages " .. onoff(db().debug))
        local continent, x, y = PlayerPos()
        local list = {}
        for line, rank in pairs(skills) do list[#list + 1] = line .. "=" .. rank end
        dbg("skills " .. table.concat(list, ", ") .. "; position " .. tostring(continent) .. " " .. tostring(x)
            .. " " .. tostring(y) .. "; map " .. tostring(C_Map.GetBestMapForUnit("player")))
        local first = AllByDistance()[1]
        if first then dbg(("closest: %s, %d yd"):format(ns.vendors[first.npc][V_NAME], first.dist)) end
    elseif arg == "" then
        Settings.OpenToCategory(category:GetID())
    else
        say("/radar (settings), /radar zone, /radar test, /radar toggle, /radar debug")
    end
end
