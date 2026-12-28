-- Recipe Scout
-- Shows a small window when you come near a vendor who sells recipes for your professions that you
-- haven't learned and don't already have in your bags or bank. Vendor data: Data.lua.

local ADDON, ns = ...
local TITLE = "Recipe Scout"
local defaults = {
    enabled = true, sound = true, chat = true, aboveSkill = true, locked = false, mark = true, ping = true, range = 150, debug = false,
    soundID = 45142, -- Discovery
}
local RANGES = { 50, 100, 150, 250, 400 }
-- { sound kit ID, name }: all in this client's SOUNDKIT table (1.60.1.70959)
local SOUNDS = {
    { 31578, "Epic loot" },               -- UI_EPICLOOT_TOAST
    { 63971, "Legendary loot" },          -- UI_LEGENDARY_LOOT_TOAST
    { 51402, "Item won" },                -- UI_RAID_LOOT_TOAST_LESSER_ITEM_WON
    { 73919, "New recipe learned" },      -- UI_PROFESSIONS_NEW_RECIPE_LEARNED_TOAST
    { 208810, "Critical craft" },         -- UI_PROFESSION_CRAFTING_RESULT_CRIT
    { 120, "Coins" },                     -- LOOT_WINDOW_COIN_SOUND
    { 5274, "Auction house" },            -- AUCTION_WINDOW_OPEN
    { 878, "Quest complete" },            -- IG_QUEST_LIST_COMPLETE
    { 73277, "World quest complete" },    -- UI_WORLDQUEST_COMPLETE
    { 45142, "Discovery" },               -- UI_BONUS_EVENT_SYSTEM_VIGNETTES
    { 3175, "Map ping" },                 -- MAP_PING
    { 3081, "Whisper" },                  -- TELL_MESSAGE
    { 18019, "Battle.net message" },      -- UI_BNET_TOAST
    { 8960, "Ready check" },              -- READY_CHECK
    { 8959, "Raid warning" },             -- RAID_WARNING
    { 12867, "Alarm clock" },             -- ALARM_CLOCK_WARNING_2
}
local ALERT_COOLDOWN = 600      -- seconds before the same vendor alerts again
local SOLD_OUT_TIME = 1800      -- limited stock: say "sold out" for this long after seeing it gone
local NOT_SOLD_TIME = 7 * 86400 -- recipe missing from a shop you opened: hide it this long, then list it again
local NO_RECIPES_TIME = 86400   -- vendor listed none of its recipes: could be a filter, so ask again after a day
local MAX_VENDORS = 3
local MAX_RECIPES = 3           -- per vendor, until you click "+x more"
local MARKER = 1                -- raid marker for the vendor: star
local PING = 5                  -- ping type for /ping: "not a threat" (the numbers work in every language)
local WIDTH, PAD = 344, 4
local ROW = WIDTH - 2 * PAD
local HEADER_H, VENDOR_H, RECIPE_H, MORE_H = 34, 28, 25, 24
local INDENT = 50              -- where the recipe names start

-- Data.lua fields
local SPELL, SKILL, REQ, PRICE, FACTION, STANDING, SIDE, SPEC, QUEST, RENOWN, NAME, TOKEN = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12
local V_NAME, V_SIDE, V_SEASONAL, V_AREA, V_POS, V_ITEMS = 1, 2, 3, 4, 5, 6

local function db() return RecipeScoutDB end
local function say(msg) print("|cff66ccff" .. TITLE .. ":|r " .. msg) end
local function dbg(msg) if db() and db().debug then say("|cff808080" .. msg .. "|r") end end
local function secret(v) return issecretvalue and issecretvalue(v) end

---------------------------------------------------------------------------
-- What this character can use
---------------------------------------------------------------------------
local skills = {}        -- skillLine -> rank
local skillCaps = {}     -- skillLine -> highest rank you can reach without more training
local skillNames = {}    -- skillLine -> name in the game's language
local side               -- "A" / "H"
local class              -- "ROGUE", ...
local known = {}         -- spell -> true (only "yes" is remembered)
local wanted = {}        -- npc -> list, emptied whenever something changes

local function Changed() wipe(wanted) end

local function ReadSkills()
    wipe(skills)
    wipe(skillCaps)
    -- GetProfessions has nil holes, so no ipairs
    local t = { GetProfessions() }
    for i = 1, select("#", GetProfessions()) do
        if t[i] then
            local name, _, rank, cap, _, _, line = GetProfessionInfo(t[i])
            if line then
                skills[line] = rank or 0
                skillCaps[line] = cap or 0
                skillNames[line] = name
            end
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

-- A skill book is done with once the cap is raised, whichever way that happened
local function CapRaised(item, line)
    local cap = ns.raisesCap[item]
    return cap and (skillCaps[line] or 0) >= cap or false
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

---------------------------------------------------------------------------
-- Holidays: seasonal vendors only count while their event is on
---------------------------------------------------------------------------
local ELWYNN, MULGORE = 1429, 1412
-- [calendar event ID] = map the event is on, or true
local WINTER_VEIL = { [141] = true }
local FAIRE = { [263] = ELWYNN, [264] = MULGORE }
local HOLIDAY_OF = {     -- seasonal vendor -> its event
    [13420] = WINTER_VEIL, [13429] = WINTER_VEIL, [13432] = WINTER_VEIL, [13433] = WINTER_VEIL, [13435] = WINTER_VEIL,
    [14828] = FAIRE,
}
-- The Faire's opening Mondays in the client data, as yyyymmdd. It lasts a week, from 4:00 to 4:00.
local FAIRE_DATES = {
    [20261207] = MULGORE, [20270104] = ELWYNN, [20270208] = MULGORE, [20270308] = ELWYNN,
    [20270405] = MULGORE, [20270503] = ELWYNN, [20270607] = MULGORE, [20270705] = ELWYNN,
    [20270809] = MULGORE, [20270906] = ELWYNN, [20271004] = MULGORE, [20271108] = ELWYNN,
    [20271206] = MULGORE, [20280207] = MULGORE,
}
local holidays = {}      -- event -> where it is on now (map or true), nil when it's off

-- Calendar time as one number that sorts: yyyymmddhh
local function Stamp(t) return ((t.year * 100 + t.month) * 100 + t.monthDay) * 100 + (t.hour or 0) end

-- Known dates, for when the calendar isn't loaded yet or its holidays are filtered out
local function OnByDate(event, now)
    if event == WINTER_VEIL then -- 15 December to 2 January, 6:00
        local day = now % 1000000
        return day >= 121506 or day < 10206
    end
    for start, map in pairs(FAIRE_DATES) do
        if now >= start * 100 + 4 and now < (start + 7) * 100 + 4 then return map end
    end
end

local function OnByCalendar(event, today, now)
    local month = C_Calendar.GetMonthInfo(0) -- the month the calendar window shows, not always this one
    if not month then return end
    local offset = (today.year - month.year) * 12 + today.month - month.month
    for i = 1, C_Calendar.GetNumDayEvents(offset, today.monthDay) or 0 do
        local e = C_Calendar.GetDayEvent(offset, today.monthDay, i)
        if e and not secret(e.eventID) and e.calendarType == "HOLIDAY" and event[e.eventID]
            and now >= Stamp(e.startTime) and now < Stamp(e.endTime) then
            return event[e.eventID]
        end
    end
end

local function ReadHolidays()
    local today = C_DateAndTime.GetCurrentCalendarTime()
    if not today then return end
    local now = Stamp(today)
    for _, event in ipairs({ WINTER_VEIL, FAIRE }) do
        local ok, on = pcall(OnByCalendar, event, today, now)
        on = ok and on or OnByDate(event, now) or nil
        if holidays[event] ~= on then
            holidays[event] = on
            Changed()
        end
    end
end

-- Is this vendor around today?
local function InSeason(npc)
    local event = HOLIDAY_OF[npc]
    return not event or holidays[event] ~= nil
end

-- The Faire moves between Elwynn and Mulgore: is it at this spot now?
local function SpotInSeason(npc, map)
    local where = HOLIDAY_OF[npc] and holidays[HOLIDAY_OF[npc]]
    return type(where) ~= "number" or where == map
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
                if type(offer) == "table" then
                    wifShops[npc] = true
                    db().wifSeen[npc] = db().wifSeen[npc] or time()
                end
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

-- Did a visit show that this vendor doesn't sell the recipe? Our own last visit counts first. This wears off:
-- the recipe may only have been sold out.
local function NotSoldHere(npc, item)
    if db().visited[npc] then
        local absent = db().absent[npc]
        local untilTime = absent and absent[item]
        return untilTime and untilTime > time() or false
    end
    return wifShops[npc] and time() < db().wifSeen[npc] + NOT_SOLD_TIME and not WifSaw(npc, item) or false
end

-- Recipes worth buying from this vendor:
-- { {item, r, low = skill too low, locked = reason, limited, gone = when you saw it sold out} }
local function Wanted(npc)
    local list = wanted[npc]
    if list then return list end
    list = {}
    local v = ns.vendors[npc]
    if (v[V_SIDE] == "" or v[V_SIDE] == side) and InSeason(npc) then
        for _, item in ipairs(v[V_ITEMS]) do
            local r = ns.recipes[item]
            local rank = r and skills[r[SKILL]]
            local limited = IsLimited(npc, item)
            -- a limited recipe may just be sold out, so it always stays on the list
            local hidden = not limited and NotSoldHere(npc, item)
            if rank and (r[SIDE] == "" or r[SIDE] == side) and not hidden
                and (not ns.classOnly[item] or ns.classOnly[item] == class)
                and not CapRaised(item, r[SKILL]) and not Knows(r[SPELL]) and not Owns(item) then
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
        if s[1] == continent and SpotInSeason(npc, s[4]) then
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
-- name, quality colour (r, g, b, hex)
local function ItemName(e)
    local name, _, quality = C_Item.GetItemInfo(e.item)
    if not name then
        C_Item.RequestLoadItemDataByID(e.item)
        name = C_Item.GetItemNameByID(e.item) or (e.r[NAME] ~= "" and e.r[NAME]) or ("item " .. e.item)
    end
    local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality or 1]
    if c then return name, c.r or 1, c.g or 1, c.b or 1, c.hex or "|cffffffff" end
    return name, 1, 1, 1, "|cffffffff"
end

local function ItemText(e)
    local name, _, _, _, hex = ItemName(e)
    return hex .. name .. "|r"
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
local category          -- our page in Esc > Options > AddOns, made at login

local function OpenSettings()
    if InCombatLockdown() then return say("can't open the settings during combat.") end
    Settings.OpenToCategory(category:GetID())
end

-- No frame: gold headings and the quest tracker's fonts on a soft dark background that fades out at the edges
local function TrackerFont(size, fallback)
    return _G["ObjectiveTrackerFont" .. size] and "ObjectiveTrackerFont" .. size or fallback
end
local TITLE_FONT = TrackerFont(18, "GameFontNormalLarge")
local VENDOR_FONT = TrackerFont(16, "GameFontNormalLarge")
local LINE_FONT = TrackerFont(14, "GameFontHighlight")
local SMALL_FONT = TrackerFont(12, "GameFontHighlightSmall")
local GOLD = NORMAL_FONT_COLOR or { r = 1, g = 0.82, b = 0 }
local LIT = { r = 1, g = 0.95, b = 0.6 }
local WHITE = { r = 1, g = 1, b = 1 }
local BACKGROUND_ALPHA = 0.8

local function Text(parent, font, color)
    local fs = parent:CreateFontString(nil, "ARTWORK", font)
    fs:SetShadowOffset(1, -1)
    fs:SetShadowColor(0, 0, 0)
    fs:SetJustifyH("LEFT")
    fs:SetWordWrap(false)
    if color then fs:SetTextColor(color.r, color.g, color.b) end
    return fs
end

local win = CreateFrame("Frame", "RecipeScoutFrame", UIParent)
win:SetSize(WIDTH, 60)
win:SetPoint("RIGHT", UIParent, "RIGHT", -260, 80)
win:SetFrameStrata("MEDIUM")
win:SetClampedToScreen(true)
win:SetMovable(true)
win:EnableMouse(true)
win:RegisterForDrag("LeftButton")
win:Hide()
win:SetScript("OnDragStart", win.StartMoving)

-- Keeps the top edge in place when the window grows or shrinks
local function PinTop(self)
    local left, top = self:GetLeft(), self:GetTop()
    if not (left and top) then return end
    self:ClearAllPoints()
    self:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
    return left, top
end

win:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local left, top = PinTop(self)
    if left then db().pos = { left, top } end
end)

-- The background, in nine pieces so the soft edge keeps its width whatever the window's size
local bg = CreateFrame("Frame", nil, win)
bg:SetFrameLevel(win:GetFrameLevel())
bg:SetPoint("TOPLEFT", -28, 16)
bg:SetPoint("BOTTOMRIGHT", 28, -10)
bg:SetAlpha(BACKGROUND_ALPHA)
do
    local EDGE_X, EDGE_Y = 40, 18
    local function Piece(left, right, top, bottom)
        local t = bg:CreateTexture(nil, "BACKGROUND")
        t:SetTexture("Interface\\AddOns\\RecipeScout\\Fade.tga")
        t:SetTexCoord(left, right, top, bottom)
        return t
    end
    local A, B = 0.495, 0.505 -- the solid middle of the texture
    local topLeft, topRight = Piece(0, 0.5, 0, 0.5), Piece(0.5, 1, 0, 0.5)
    local bottomLeft, bottomRight = Piece(0, 0.5, 0.5, 1), Piece(0.5, 1, 0.5, 1)
    for point, t in pairs({ TOPLEFT = topLeft, TOPRIGHT = topRight, BOTTOMLEFT = bottomLeft, BOTTOMRIGHT = bottomRight }) do
        t:SetSize(EDGE_X, EDGE_Y)
        t:SetPoint(point)
    end
    local function Between(t, from, fromPoint, to, toPoint)
        t:SetPoint("TOPLEFT", from, fromPoint)
        t:SetPoint("BOTTOMRIGHT", to, toPoint)
    end
    Between(Piece(A, B, 0, 0.5), topLeft, "TOPRIGHT", topRight, "BOTTOMLEFT")
    Between(Piece(A, B, 0.5, 1), bottomLeft, "TOPRIGHT", bottomRight, "BOTTOMLEFT")
    Between(Piece(0, 0.5, A, B), topLeft, "BOTTOMLEFT", bottomLeft, "TOPRIGHT")
    Between(Piece(0.5, 1, A, B), topRight, "BOTTOMLEFT", bottomRight, "TOPRIGHT")
    Between(Piece(A, B, A, B), topLeft, "BOTTOMRIGHT", bottomRight, "TOPLEFT")
end

local header = CreateFrame("Frame", nil, win)
header:SetPoint("TOPLEFT", PAD, 0)
header:SetPoint("TOPRIGHT", -PAD, 0)
header:SetHeight(HEADER_H - 4)
local head = Text(header, TITLE_FONT, GOLD)
head:SetPoint("LEFT")
head:SetText(TITLE)
-- a gold line under the title, fading out to the right
local rule = header:CreateTexture(nil, "ARTWORK")
rule:SetTexture("Interface\\Buttons\\WHITE8X8")
rule:SetGradient("HORIZONTAL", CreateColor(GOLD.r, GOLD.g, GOLD.b, 1), CreateColor(GOLD.r, GOLD.g, GOLD.b, 0))
rule:SetPoint("BOTTOMLEFT")
rule:SetPoint("BOTTOMRIGHT")
rule:SetHeight(2)

-- Fades in when a vendor comes into range
local fade = win:CreateAnimationGroup()
local alpha = fade:CreateAnimation("Alpha")
alpha:SetFromAlpha(0)
alpha:SetToAlpha(1)
alpha:SetDuration(0.3)
alpha:SetSmoothing("OUT")
win:SetScript("OnShow", function() fade:Play() end)

local shown = {}         -- what the window lists: { {npc, dist, spot}, ... }
local dismissed = {}     -- npc -> true until you walk away
local preview = false

-- Blizzard's grey art comes out dark when tinted gold: a second copy on top, added to the first, makes it bright
local function Gild(base, copy)
    for _, t in ipairs({ base, copy }) do
        t:SetDesaturated(true)
        t:SetVertexColor(GOLD.r, GOLD.g, GOLD.b)
    end
    copy:SetAllPoints(base)
    copy:SetBlendMode("ADD")
end

-- Flat gold buttons: dim, and bright under the mouse
local BUTTON_ALPHA = 0.7
local close = CreateFrame("Button", nil, win)
close:SetSize(16, 16)
close:SetPoint("RIGHT", header, "RIGHT", 0, 0)
close:SetHitRectInsets(-2, -4, -4, -4)
close:SetAlpha(BUTTON_ALPHA)
for _, y in ipairs({ 1, -1 }) do
    local line = close:CreateLine(nil, "ARTWORK")
    line:SetColorTexture(GOLD.r, GOLD.g, GOLD.b)
    line:SetThickness(2)
    line:SetStartPoint("CENTER", -5, -5 * y)
    line:SetEndPoint("CENTER", 5, 5 * y)
end
close:SetScript("OnEnter", function(self) self:SetAlpha(1) end)
close:SetScript("OnLeave", function(self) self:SetAlpha(BUTTON_ALPHA) end)
close:SetScript("OnClick", function()
    for _, n in ipairs(shown) do dismissed[n.npc] = true end
    preview = false
    win:Hide()
end)

local gear = CreateFrame("Button", nil, win)
gear:SetSize(16, 16)
gear:SetPoint("RIGHT", close, "LEFT", -5, 0)
gear:SetHitRectInsets(-2, -1, -2, -2)
gear:SetNormalAtlas("questlog-icon-setting")
local gearGlow = gear:CreateTexture(nil, "OVERLAY")
gearGlow:SetAtlas("questlog-icon-setting")
Gild(gear:GetNormalTexture(), gearGlow)
gear:SetAlpha(BUTTON_ALPHA)
gear:SetScript("OnClick", OpenSettings)
gear:SetScript("OnEnter", function(self)
    self:SetAlpha(1)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Settings", 1, 0.82, 0)
    GameTooltip:Show()
end)
gear:SetScript("OnLeave", function(self)
    self:SetAlpha(BUTTON_ALPHA)
    GameTooltip:Hide()
end)

local vendorRows, recipeRows = {}, {}

-- Vendor names brighten under the mouse, like quest titles in the tracker
local function Light(row, on)
    local c = on and LIT or GOLD
    row.name:SetTextColor(c.r, c.g, c.b)
end

-- Marking or pinging an NPC only works from Blizzard's secure button, but such a button inside the window (or anchored to it)
-- would keep the window from showing, hiding or resizing in combat. So one invisible button, placed by screen
-- position, covers the vendor row you point at. It goes away in combat: a click then only sets the waypoint.
local markBtn = CreateFrame("Button", "RecipeScoutMarkButton", UIParent, "SecureActionButtonTemplate")
markBtn:SetFrameStrata("MEDIUM")
markBtn:SetFrameLevel(win:GetFrameLevel() + 50)
markBtn:RegisterForClicks("LeftButtonUp")
markBtn:SetAttribute("useOnKeyDown", false)
markBtn:SetAttribute("type", "macro")
markBtn:Hide()

local function HideMarkButton()
    if markBtn.row then Light(markBtn.row, false) end
    markBtn.row = nil
    markBtn:Hide()
end

local function UpdateMarkButton()
    if InCombatLockdown() then return end
    local over
    if (db().mark or db().ping) and win:IsVisible() then
        for _, row in ipairs(vendorRows) do
            if row:IsShown() and (row:IsMouseMotionFocus() or markBtn:IsShown() and row:IsMouseOver()) then over = row end
        end
    end
    local left, bottom, width, height
    if over then left, bottom, width, height = over:GetRect() end
    if not left then
        if markBtn:IsShown() then HideMarkButton() end
        return
    end
    if markBtn.row and markBtn.row ~= over then Light(markBtn.row, false) end
    markBtn.row = over
    Light(over, true)
    local scale = over:GetEffectiveScale() / UIParent:GetEffectiveScale()
    markBtn:ClearAllPoints()
    markBtn:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left * scale, bottom * scale)
    markBtn:SetSize(width * scale, height * scale)
    -- /cleartarget first: when the vendor isn't around, nothing else may get the marker or ping
    markBtn:SetAttribute("macrotext", "/cleartarget\n/targetexact " .. ns.vendors[over.near.npc][V_NAME]
        .. (db().mark and "\n/tm [@target,exists] " .. MARKER or "")
        .. (db().ping and "\n/ping [@target,exists] " .. PING or ""))
    markBtn:Show()
end

local function ClickVendor(row) SetWaypoint(row.near.spot, ns.vendors[row.near.npc][V_NAME]) end

local function VendorTip(row)
    local v = ns.vendors[row.near.npc]
    GameTooltip:SetOwner(row, "ANCHOR_LEFT")
    GameTooltip:SetText(v[V_NAME], 1, 0.82, 0)
    if v[V_SEASONAL] then GameTooltip:AddLine("Only here during a holiday event.", 1, 0.5, 0.25) end
    if row.near.spot then GameTooltip:AddLine("Click: set a map waypoint", 0.4, 0.8, 1) end
    local mark, ping = db().mark, db().ping
    if mark or ping then
        local what = mark and ping and "mark and ping" or mark and "mark" or "ping"
        GameTooltip:AddLine(InCombatLockdown() and "Can't " .. what .. " it during combat."
            or "Click: " .. what .. " it, when close enough", 0.4, 0.8, 1)
    end
    GameTooltip:Show()
end

markBtn:SetScript("PostClick", function(self) if self.row then ClickVendor(self.row) end end)
markBtn:SetScript("OnEnter", function(self) if self.row then VendorTip(self.row) end end)
markBtn:SetScript("OnLeave", function()
    GameTooltip:Hide()
    if not InCombatLockdown() then HideMarkButton() end
end)
win:SetScript("OnHide", function() if not InCombatLockdown() then HideMarkButton() end end)

-- The game's own highlight for lines in a list
local function Highlight(row)
    local t = row:CreateTexture(nil, "HIGHLIGHT")
    t:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    t:SetBlendMode("ADD")
    t:SetAlpha(0.5)
    t:SetAllPoints()
end

local function VendorRow(i)
    local row = vendorRows[i]
    if row then return row end
    row = CreateFrame("Button", nil, win)
    row:SetSize(ROW, VENDOR_H)
    row.arrow = row:CreateTexture(nil, "ARTWORK")
    row.arrow:SetSize(26, 26)
    row.arrow:SetPoint("CENTER", row, "LEFT", 8, 0)
    row.arrow:SetTexture("Interface\\Minimap\\MinimapArrow")
    row.arrowGlow = row:CreateTexture(nil, "OVERLAY")
    row.arrowGlow:SetTexture("Interface\\Minimap\\MinimapArrow")
    Gild(row.arrow, row.arrowGlow)
    row.dist = Text(row, LINE_FONT, WHITE)
    row.dist:SetPoint("RIGHT")
    row.name = Text(row, VENDOR_FONT, GOLD)
    row.name:SetPoint("LEFT", 23, 0)
    row.name:SetPoint("RIGHT", row.dist, "LEFT", -6, 0)
    row:SetScript("OnClick", ClickVendor)
    row:SetScript("OnEnter", function(self)
        Light(self, true)
        VendorTip(self)
        UpdateMarkButton()
    end)
    row:SetScript("OnLeave", function(self)
        GameTooltip:Hide()
        if markBtn.row ~= self then Light(self, false) end -- the button now covering the row keeps it lit
    end)
    vendorRows[i] = row
    return row
end

local function RecipeRow(i)
    local row = recipeRows[i]
    if row then return row end
    row = CreateFrame("Button", nil, win)
    row:SetSize(ROW, RECIPE_H)
    Highlight(row)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(18, 18)
    row.icon:SetPoint("LEFT", 23, 0)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    row.price = Text(row, LINE_FONT, WHITE)
    row.price:SetPoint("RIGHT")
    row.name = Text(row, LINE_FONT)
    row.name:SetPoint("LEFT", INDENT, 0)
    row.sub = Text(row, SMALL_FONT, { r = 0.79, g = 0.77, b = 0.71 })
    row.sub:SetPoint("LEFT", row.name, "RIGHT", 6, 0)
    row:SetScript("OnClick", ClickVendor)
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
        local cap = ns.raisesCap[e.item]
        if cap then GameTooltip:AddLine("Lets you raise this skill to " .. cap .. ".", 0.4, 1, 0.4) end
        if e.low then GameTooltip:AddLine("Your skill is too low for now: needs " .. e.r[REQ] .. ".", 1, 0.3, 0.3) end
        if e.locked then GameTooltip:AddLine("Can't use yet: " .. e.locked .. ".", 1, 0.3, 0.3, true) end
        if self.near.spot then GameTooltip:AddLine("Click: set a map waypoint", 0.4, 0.8, 1) end
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", GameTooltip_Hide)
    recipeRows[i] = row
    return row
end

local Render
local expanded, scroll = nil, 0  -- npc whose whole list is open, and how many of its recipes are scrolled past

-- The line under a list: "+5 more" / "show less" (row.npc), or plain text
local moreRows = {}
local function MoreRow(i)
    local row = moreRows[i]
    if row then return row end
    row = CreateFrame("Button", nil, win)
    row:SetSize(ROW, MORE_H)
    Highlight(row)
    row.text = Text(row, LINE_FONT, GOLD)
    row.text:SetPoint("LEFT", INDENT, 0)
    row.text:SetPoint("RIGHT")
    row:SetScript("OnClick", function(self)
        if expanded == self.npc then expanded = nil else expanded = self.npc end
        scroll = 0
        PinTop(win) -- so the list opens downwards
        Render()
    end)
    moreRows[i] = row
    return row
end

-- "Tailoring 260  limited": what the recipe is for, and anything that stands in the way. Short: only the number.
local function SubText(e, short)
    local parts = {}
    local skill = short and "" or skillNames[e.r[SKILL]] or ""
    if e.r[REQ] > 0 then skill = skill .. (skill == "" and "" or " ") .. e.r[REQ] end
    if skill ~= "" then parts[1] = e.low and ("|cffff7a6b" .. skill .. "|r") or skill end
    if e.locked then parts[#parts + 1] = "|cffff7a6blocked|r" end
    local stock = StockText(e):match("^(.-)%s*$")
    if stock ~= "" then parts[#parts + 1] = stock end
    return table.concat(parts, "  ")
end

-- Name, skill and price share one line. When they don't fit, the skill loses its name first, then the recipe's
-- name is cut off (the tooltip has it all).
local function FitRecipe(r, e)
    local room = ROW - INDENT - 6 - 8 - r.price:GetStringWidth()
    r.name:SetWidth(0) -- its natural width
    local width = r.name:GetStringWidth()
    r.sub:SetText(SubText(e))
    if width + r.sub:GetStringWidth() > room then r.sub:SetText(SubText(e, true)) end
    r.name:SetWidth(math.max(1, math.min(math.ceil(width) + 1, room - r.sub:GetStringWidth())))
end

-- Recipes listed before "+x more". A single extra one is simply shown: the line would need almost as much room.
local function Closed(n) return n <= MAX_RECIPES + 1 and n or MAX_RECIPES end

-- How many recipes of the open list fit on the screen
local function OpenRoom(vendors)
    local used = HEADER_H + 12 + (#shown > vendors and MORE_H or 0)
    for n = 1, vendors do
        local npc = shown[n].npc
        local total = #Wanted(npc)
        used = used + VENDOR_H + 4 + (Closed(total) < total and MORE_H or 0)
        if npc ~= expanded then used = used + Closed(total) * RECIPE_H end
    end
    return math.max(MAX_RECIPES, math.floor(((UIParent:GetHeight() or 768) * 0.9 - used) / RECIPE_H))
end

function Render()
    local y, vi, ri, mi = -HEADER_H - 4, 0, 0, 0
    local vendors = math.min(#shown, MAX_VENDORS)
    local canScroll = false
    local function More(text, npc)
        mi = mi + 1
        local m = MoreRow(mi)
        m.npc = npc
        m.text:SetText(text)
        m:EnableMouse(npc ~= nil)
        m:ClearAllPoints()
        m:SetPoint("TOPLEFT", PAD, y)
        m:Show()
        y = y - MORE_H
    end
    for n = 1, vendors do
        local near = shown[n]
        vi = vi + 1
        local row = VendorRow(vi)
        row.near = near
        row.name:SetText(ns.vendors[near.npc][V_NAME])
        row.dist:SetText(near.dist and ("%d yd"):format(near.dist) or "in here")
        row.arrow:SetShown(near.spot ~= nil)
        row.arrowGlow:SetShown(near.spot ~= nil)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", PAD, y)
        row:Show()
        y = y - VENDOR_H
        local list = Wanted(near.npc)
        local count, first = Closed(#list), 0
        local long = count < #list
        local open = long and expanded == near.npc
        if open then
            count = math.min(#list, OpenRoom(vendors))
            scroll = math.max(0, math.min(scroll, #list - count))
            first = scroll
            canScroll = count < #list
        end
        for i = first + 1, first + count do
            local e = list[i]
            ri = ri + 1
            local r = RecipeRow(ri)
            r.entry, r.near = e, near
            local off = (e.low or e.locked) and true or false
            local name, cr, cg, cb = ItemName(e)
            r.icon:SetTexture(C_Item.GetItemIconByID(e.item))
            r.icon:SetDesaturated(off)
            -- the skill beside it names the profession, so "Pattern: " only takes up room (the tooltip has it all)
            r.name:SetText(name:match("^[^:]+: (.+)$") or name)
            local dim = off and 0.72 or 1
            r.name:SetTextColor(cr * dim, cg * dim, cb * dim)
            r.price:SetText(PriceText(e.r))
            FitRecipe(r, e)
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", PAD, y)
            r:Show()
            y = y - RECIPE_H
        end
        if open then
            More(canScroll and ("show less  |cff808080(%d-%d of %d, scroll for the rest)|r"):format(first + 1, first + count, #list)
                or "show less", near.npc)
        elseif long then
            More("+" .. (#list - count) .. " more", near.npc)
        end
        y = y - 4
    end
    if #shown > vendors then
        local names = {}
        for n = vendors + 1, #shown do names[#names + 1] = ns.vendors[shown[n].npc][V_NAME] end
        More(("|cff808080and %d more vendor%s: %s|r"):format(#names, #names == 1 and "" or "s", table.concat(names, ", ")))
    end
    for i = vi + 1, #vendorRows do vendorRows[i]:Hide() end
    for i = ri + 1, #recipeRows do recipeRows[i]:Hide() end
    for i = mi + 1, #moreRows do moreRows[i]:Hide() end
    win:SetHeight(-y + 2)
    win:EnableMouseWheel(canScroll) -- otherwise the wheel keeps zooming the camera
    UpdateMarkButton()
end

win:SetScript("OnMouseWheel", function(_, delta)
    scroll = scroll - delta
    Render()
    -- another recipe is under the mouse now: refresh its tooltip
    for _, row in ipairs(recipeRows) do
        if row:IsShown() and row:IsMouseMotionFocus() then row:GetScript("OnEnter")(row) end
    end
end)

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
                local angle = math.atan2(west, north) - facing
                row.arrow:SetRotation(angle)
                row.arrowGlow:SetRotation(angle)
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
                if expanded == npc then expanded = nil end
            end
        end
        if ding and db().sound then PlaySound(db().soundID, "Master") end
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
    -- A vendor we learned: whose side is it on? (Up to 0.8.0 it was saved for the finder's own side only.)
    local faction = UnitFactionGroup("npc")
    local vendorSide = faction == "Alliance" and "A" or faction == "Horde" and "H" or "" -- "" = sells to both
    if v and db().learned[npc] == v and not secret(faction) then v[V_SIDE] = vendorSide end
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
                    v = { name, vendorSide, false, 0, { map, mx * 100, my * 100 }, {} }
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
    -- in the shop is hidden for a week, whatever the data says. Each visit starts over.
    if v and not loading then
        local absent, gone = {}, {}
        for _, item in ipairs(v[V_ITEMS]) do
            if soldOut[item] or not sold[item] then
                if IsLimited(npc, item) then
                    gone[item] = time()
                else
                    absent[item] = time() + (next(sold) and NOT_SOLD_TIME or NO_RECIPES_TIME)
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
-- Settings panel (Esc > Options > AddOns > Recipe Scout)
---------------------------------------------------------------------------
local panel = CreateFrame("Frame")
panel.name = TITLE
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
    AddCheck("enabled", "Enable Recipe Scout", "Watch for recipe vendors while you travel.")
    AddCheck("sound", "Play a sound", "When a new vendor comes into range.")
    AddCheck("chat", "Print a chat line", "When a new vendor comes into range.")
    AddCheck("mark", "Target and mark the vendor I click",
        "Clicking a vendor's name also targets it and puts a star over it, if it is close enough. In a group the others see the star too. Not during combat.")
    AddCheck("ping", "Ping the vendor I click",
        "Clicking a vendor's name also targets it and pings it, if it is close enough. In a group the others see and hear the ping too. Not during combat.")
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

    -- Alert sound: picking one plays it; the button plays it again
    local playing
    local function PlayPicked()
        if playing then StopSound(playing) end
        local _, handle = PlaySound(db().soundID, "Master")
        playing = handle
    end
    local soundLabel = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    soundLabel:SetText("Alert sound")
    local soundDrop = CreateFrame("DropdownButton", nil, panel, "WowStyle1DropdownTemplate")
    soundDrop:SetPoint("TOPLEFT", drop, "BOTTOMLEFT", 0, -10)
    soundDrop:SetWidth(180)
    soundLabel:SetPoint("RIGHT", soundDrop, "LEFT", -12, 0)
    soundDrop:SetupMenu(function(_, root)
        for _, sound in ipairs(SOUNDS) do
            root:CreateRadio(sound[2], function(id) return db().soundID == id end, function(id)
                db().soundID = id
                PlayPicked()
            end, sound[1])
        end
    end)
    local play = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    play:SetSize(60, 22)
    play:SetPoint("LEFT", soundDrop, "RIGHT", 8, 0)
    play:SetText("Play")
    play:SetScript("OnClick", PlayPicked)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local f = CreateFrame("Frame")
local handlers = {}

function handlers.ADDON_LOADED(name)
    if name ~= ADDON then return end
    f:UnregisterEvent("ADDON_LOADED")
    RecipeScoutDB = RecipeScoutDB or {}
    -- 0.5.2 made Discovery the default. The old default was saved like a choice, so switch it over once.
    if not RecipeScoutDB.discoveryDefault then
        if RecipeScoutDB.soundID == 31578 then RecipeScoutDB.soundID = nil end
        RecipeScoutDB.discoveryDefault = true
    end
    for k, v in pairs(defaults) do
        if RecipeScoutDB[k] == nil then RecipeScoutDB[k] = v end
    end
    RecipeScoutDB.learned = RecipeScoutDB.learned or {}
    RecipeScoutDB.absent = RecipeScoutDB.absent or {}
    RecipeScoutDB.gone = RecipeScoutDB.gone or {}
    RecipeScoutDB.limited = RecipeScoutDB.limited or {}
    RecipeScoutDB.visited = RecipeScoutDB.visited or {}
    RecipeScoutDB.wifSeen = RecipeScoutDB.wifSeen or {}
    RecipeScoutDB.stock = nil -- v0.1
    -- Up to 0.8.0 a missing recipe was hidden for good, saved as 0
    for npc, items in pairs(RecipeScoutDB.absent) do
        for item, untilTime in pairs(items) do
            if untilTime == 0 then items[item] = (RecipeScoutDB.visited[npc] or time()) + NOT_SOLD_TIME end
        end
    end
    for npc, l in pairs(RecipeScoutDB.learned) do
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
    class = select(2, UnitClass("player"))
    if db().pos then
        win:ClearAllPoints()
        win:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", db().pos[1], db().pos[2])
    end
    category = Settings.RegisterCanvasLayoutCategory(panel, TITLE)
    Settings.RegisterAddOnCategory(category)
    BuildPanel()
    ReadWifShops()
    ReadSkills()
    pcall(C_Calendar.OpenCalendar) -- asks the server for the calendar; the window stays closed
    ReadHolidays()
    C_Timer.NewTicker(60, ReadHolidays)
    C_Timer.NewTicker(1, Scan)
end

handlers.PLAYER_REGEN_DISABLED = HideMarkButton -- the last moment it may still be hidden
handlers.PLAYER_ENTERING_WORLD = ReadSkills
handlers.CALENDAR_UPDATE_EVENT_LIST = ReadHolidays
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

SLASH_RECIPESCOUT1 = "/rs"
SLASH_RECIPESCOUT2 = "/recipescout"
SLASH_RECIPESCOUT3 = "/radar" -- from when it was called Recipe Radar
SlashCmdList.RECIPESCOUT = function(arg)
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
            say("preview of the closest vendors, however far. /rs test again to stop.")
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
        OpenSettings()
    else
        say("/rs (settings), /rs zone, /rs test, /rs toggle, /rs debug")
    end
end
