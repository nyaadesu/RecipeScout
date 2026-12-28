-- Hand-kept additions and corrections to Data.lua, which is generated. Same fields as there.
-- Checked against AllTheThings' and LibProfessionDB's WoW Forever data (credits in CREDITS.txt).
local _, ns = ...
local recipes, vendors = ns.recipes, ns.vendors

-- Expert skill books: they raise the skill cap to this
ns.raisesCap = { [16072] = 225, [16083] = 225, [16084] = 225 }
-- Only this class can learn these
ns.classOnly = { [7678] = "ROGUE", [18160] = "ROGUE" }

recipes[16072] = { 3413, 185, 125, 10000, 0, 0, "", 0, 0, "", "Expert Cookbook", "" }
recipes[16083] = { 7732, 356, 125, 10000, 0, 0, "", 0, 0, "", "Expert Fishing - The Bass and You", "" }
recipes[16084] = { 7924, 129, 125, 10000, 0, 0, "", 0, 0, "", "Expert First Aid - Under Wraps", "" }
recipes[18160] = { 9513, 185, 60, 200, 0, 0, "", 0, 0, "", "Recipe: Thistle Tea", "" }
recipes[20253] = { 19068, 165, 250, 16000, 576, 4, "", 10660, 0, "", "Pattern: Warbear Harness", "" }

vendors[2626] = { "Old Man Heming", "", false, 0, { 1434, 27.4, 77.1 }, {} }
vendors[3955] = { "Shandrina", "A", false, 0, { 1440, 49.6, 67.1 }, {} }
vendors[4894] = { "Craig Nollward", "A", false, 0, { 1445, 66.9, 45.2 }, {} }

local function Sells(npc, ...)
    local items = vendors[npc][6]
    for _, item in ipairs({ ... }) do items[#items + 1] = item end
end

-- Data.lua lists another item for the same recipe: swap it for the one this vendor sells
local function Swap(npc, old, new)
    for i, item in ipairs(vendors[npc][6]) do
        if item == old then vendors[npc][6][i] = new end
    end
end

Sells(2626, 16083)           -- Booty Bay
Sells(3955, 16072)           -- Ashenvale
Sells(12033, 16072)          -- Wulan, Desolace
Sells(2805, 16084)           -- Deneb Walker, Arathi Highlands
Sells(13476, 16084)          -- Balai Lok'Wein, Dustwallow Marsh
Sells(4894, 21099, 21219)    -- Theramore
Swap(6779, 7678, 18160)      -- Smudge Thunderwood
Swap(11557, 15742, 20253)    -- Meilosh: needs Timbermaw Hold Friendly
