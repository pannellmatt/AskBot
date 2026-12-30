-- Smoke test: load AskBot with stubbed WoW/Questie APIs and ask some questions.
-- Run from the addon folder:  luajit tests\smoke.lua .
local dir = arg[1] or "."

local output = {}
-- Quest names are coloured AskBot links; tests match them as plain coloured text too.
local function withPlainQuestLinks(text)
    local plain = text:gsub("(|c%x%x%x%x%x%x%x%x)|Haddon:askbot:%d+|h(.-)|h|r", function(color, t)
        if color:lower() == "|cff71d5ff" then return nil end
        return color .. t .. "|r"
    end)
    return text .. "\n" .. plain
end
DEFAULT_CHAT_FRAME = { AddMessage = function(_, m)
    output[#output + 1] = m
    print((m:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|Haddon:askbot:(%d+)|h", "<%1>"):gsub("|h", "")))
end }

-- Frames, timers, events -----------------------------------------------------------------
local frames, tickerFn = {}, nil
function CreateFrame()
    local f = { scripts = {} }
    -- Forever's client has no TRADE_SKILL_UPDATE (registering it errors in the game).
    function f:RegisterEvent(event)
        if event == "TRADE_SKILL_UPDATE" then error("Attempt to register unknown event \"" .. event .. "\"") end
    end
    function f:SetScript(k, fn) self.scripts[k] = fn end
    function f:SetSize() end
    function f:Hide() end
    function f:CreateTexture() return { SetAllPoints = function() end, SetTexture = function() end } end
    frames[#frames + 1] = f
    return f
end
UIParent = {}
-- Fake clock: timers run when the test calls advance(seconds).
local now, timers = 0, {}
local function newTimer(sec, fn)
    local t = { due = now + sec, fn = fn }
    function t:Cancel() self.cancelled = true end
    timers[#timers + 1] = t
    return t
end
local function advance(sec)
    now = now + sec
    local ran = true
    while ran do
        ran = false
        for _, t in ipairs(timers) do
            if not t.cancelled and not t.done and t.due <= now then t.done = true; ran = true; t.fn() end
        end
    end
end
C_Timer = {
    NewTicker = function(_, fn) tickerFn = fn; return { Cancel = function() tickerFn = nil end } end,
    NewTimer = newTimer,
    After = function(sec, fn) newTimer(sec, fn) end,
}
local linkCallback
EventRegistry = { RegisterCallback = function(_, event, fn) if event == "SetItemRef" then linkCallback = fn end end }
SlashCmdList = {}
function geterrorhandler() return function(e) print("ERROR HANDLER: " .. tostring(e)) end end

-- Player ---------------------------------------------------------------------------------
local faction = "Alliance"
function UnitFactionGroup() return faction end
local units = { player = { "Me", "Warrior", "WARRIOR", 20, 2500, 500 }, party1 = { "Buddy", "Hunter", "HUNTER", 30, 9350, 550 } }
local inGroup = false
function UnitClass(u) local d = units[u or "player"]; return d[2], d[3] end
function UnitName(u) local d = units[u]; return d and (u == "player" or inGroup) and d[1] or nil end
function UnitExists(u) return UnitName(u) ~= nil end
function UnitGUID(u) return UnitExists(u) and ({ player = "Player-1-0001", party1 = "Player-1-0002" })[u] or nil end
function IsInGroup() return inGroup end
function IsInRaid() return false end
function UnitLevel(u) return units[u or "player"][4] end
function GetTime() return now end
function IsInGuild() return true end
function GetNumGuildMembers() return 1 end
function GetGuildRosterInfo(i) return "Guildie-Realm", "Member", 1, 20, "Mage", "Stormwind City", "", "", true, 0, "MAGE" end
local sentChat, sentAddon = {}, {}
C_ChatInfo = {
    RegisterAddonMessagePrefix = function() end,
    SendAddonMessage = function(prefix, text, dist) sentAddon[#sentAddon + 1] = { prefix, text, dist } end,
    SendChatMessage = function(text, chatType, _, target) sentChat[#sentChat + 1] = { text, chatType, target } end,
}
function IsMounted() return false end

-- Maps: each zone is 1000x1000 yards; Eastern Kingdoms = instance 0, Kalimdor = 1 ----------
local maps = {
    [1453] = { "Stormwind City", 0, 0, 0 }, [1436] = { "Westfall", 2000, 0, 0 },
    [1426] = { "Dun Morogh", 5000, 0, 0 }, [1433] = { "Redridge Mountains", 9000, 0, 0 },
    [1454] = { "Orgrimmar", 0, 0, 1 },
    [1434] = { "Stranglethorn Vale", 2000, 2000, 0 }, [1411] = { "Durotar", 1000, 0, 1 },
    [1439] = { "Darkshore", 3000, 0, 1 }, [1438] = { "Teldrassil", 3000, -2000, 1 },
    [1413] = { "The Barrens", 3000, 2000, 1 }, [1420] = { "Tirisfal Glades", 2000, 30000, 0 },
}
-- The game's map pin (one at a time) and its chat link
local userWaypoint
UiMapPoint = { CreateFromCoordinates = function(map, x, y) return { uiMapID = map, position = { x = x, y = y } } end }
C_Map = {
    GetBestMapForUnit = function(unit) return ({ player = 1436, party1 = 1433 })[unit] end,
    GetMapInfo = function(id) return maps[id] and { name = maps[id][1], mapType = 3 } end,
    CanSetUserWaypointOnMap = function(id) return maps[id] ~= nil end,
    SetUserWaypoint = function(p) userWaypoint = p end,
    ClearUserWaypoint = function() userWaypoint = nil end,
    HasUserWaypoint = function() return userWaypoint ~= nil end,
    GetUserWaypoint = function() return userWaypoint end,
    GetUserWaypointHyperlink = function()
        local p = userWaypoint
        return p and string.format("|cffffff00|Hworldmap:%d:%d:%d|h[Map Pin Location]|h|r", p.uiMapID,
            math.floor(p.position.x * 10000 + 0.5), math.floor(p.position.y * 10000 + 0.5))
    end,
}
local hbd = {
    GetWorldCoordinatesFromZone = function(_, x, y, map)
        local m = maps[map]
        if not m then return nil end
        return m[2] + x * 1000, m[3] + y * 1000, m[4]
    end,
    GetPlayerWorldPosition = function() return 2500, 500, 0 end, -- middle of Westfall
    GetZoneCoordinatesFromWorld = function(_, x, y, map)
        local m = maps[map]
        if m then return (x - m[2]) / 1000, (y - m[3]) / 1000 end
    end,
    GetUnitWorldPosition = function(_, u) local d = units[u]; if d then return d[5], d[6], 0 end end,
    mapData = maps,
    GetWorldDistance = function(_, _, x1, y1, x2, y2) return math.sqrt((x1 - x2) ^ 2 + (y1 - y2) ^ 2) end,
    -- HereBeDragons-Pins (LibStub returns this one object for every library)
    worldIcons = 0,
    AddWorldMapIconMap = function(self) self.worldIcons = self.worldIcons + 1 end,
    AddMinimapIconMap = function() end,
    RemoveAllWorldMapIcons = function(self) self.worldIcons = 0 end,
    RemoveAllMinimapIcons = function() end,
}
LibStub = function() return hbd end

local tomtomWaypoints, lastPinTitle = 0, nil
TomTom = {
    AddWaypoint = function(_, map, x, y, opts)
        tomtomWaypoints = tomtomWaypoints + 1
        lastPinTitle = opts.title
        print(string.format("   [TomTom] %s at %s %.3f,%.3f", opts.title, maps[map][1], x, y))
        return tomtomWaypoints
    end,
    RemoveWaypoint = function() end,
}

-- QuestieDB data -------------------------------------------------------------------------
local W, SW, DM, RR, OG = 40, 1519, 1, 44, 1637 -- area ids
local TD, DS, BAR = 141, 148, 17
local areaToMap = { [SW] = 1453, [W] = 1436, [DM] = 1426, [RR] = 1433, [OG] = 1454, [TD] = 1438, [DS] = 1439, [BAR] = 1413 }
local npcs = {
    [11867] = { "Woo Ping", "Weapon Master", 16, "A", { [SW] = { { 63.9, 69.1 } } } },
    [11866] = { "Ilyenia Moonfire", "Weapon Master", 16, "A", { [DM] = { { 40, 40 } } } },
    [2704] = { "Hanashi", "Weapon Master", 16, "H", { [OG] = { { 50, 50 } } } },
    [260080] = { "Ember Bladewhisper", "Weapons Trainer", 16, "A", { [DM] = { { 45, 45 } } } },
    [1] = { "Helene Peltskinner", "Skinning Trainer", 16, "A", { [SW] = { { 71.6, 62.8 } } } },
    [2] = { "Far Skinner", "Skinning Trainer", 16, "A", { [DM] = { { 50, 50 } } } },
    [3] = { "Horde Skinner", "Skinning Trainer", 16, "H", { [W] = { { 55, 50 } } } },
    [4] = { "Thor", "Gryphon Master", 8, "A", { [W] = { { 56.6, 52.6 } } } },
    [5] = { "Innkeeper Heather", "Innkeeper", 128, "A", { [W] = { { 52.9, 53.6 } } } },
    [6] = { "Ander Germaine", "Warrior Trainer", 16, "A", { [SW] = { { 79, 70 } } } },
    [7] = { "Orc Skinner", "Skinning Trainer", 16, "H", { [OG] = { { 63, 45 } } } },
    [8] = { "Dungeon Guy", "Skinning Trainer", 16, "A", { [W] = { { -1, -1 } } } },
    [9] = { "Gryan Stoutmantle", "People's Militia", 2, "A", { [W] = { { 56.3, 47.5 } } } },
    [36] = { "Rune Broker", nil, 4, "A", { [W] = { { 50, 50 } } } },  -- in Questie's data, not in the game
    [10] = { "Defias Thug", nil, 0, nil, { [W] = { { 40, 40 }, { 45, 45 } } }, 9, 10 },
    [11] = { "Kobold Vermin", nil, 0, nil, { [DM] = { { 30, 30 } } }, 2, 3 },
    [12] = { "Thread Seller", "Trade Supplies", 4, "A", { [SW] = { { 60, 70 } } } },
    [13] = { "Horde Vendor", "Trade Supplies", 4, "H", { [OG] = { { 50, 50 } } } },
    [14] = { "Dungar Longdrink", "Gryphon Master", 8, "A", { [SW] = { { 66, 62 } } } },
    [15] = { "Ariena Stormfeather", "Gryphon Master", 8, "A", { [RR] = { { 30, 60 } } } },
    [16] = { "Martie Jainrose", nil, 0, "A", { [RR] = { { 35, 55 } } } },
    [17] = { "Defias Pillager", nil, 0, nil, { [W] = { { 60, 30 } } }, 14, 15 },
    [18] = { "Defias Cutpurse", nil, 0, nil, { [W] = { { 30, 70 } } }, 9, 10 },
    [19] = { "Leprithus", nil, 0, nil, { [W] = { { 45, 35 } } }, 19, 19, 4 },       -- rare
    [20] = { "Foreman Grills", nil, 0, nil, { [W] = { { 30, 30 } } }, 21, 21, 2 },  -- rare elite
    [21] = { "Far Rare", nil, 0, nil, { [DM] = { { 50, 50 } } }, 10, 10, 4 },
    [22] = { "Jannok Breezesong", nil, 0, "A", { [TD] = { { 56, 60 } } } },
    [23] = { "Auberdine Quester", nil, 2, "A", { [DS] = { { 37, 44 } } } },
    [24] = { "Thork", nil, 2, "H", { [BAR] = { { 51, 30 } } } },                -- Horde quest giver
    [25] = { "Chain Giver", nil, 2, "A", { [DM] = { { 40, 40 } } } },
    [12144] = { "Lunaclaw Spirit", nil, 0, nil, {} },                           -- summoned: no spawns
    -- Beasts for skinning (by name); the Pathstalker is a Defias, not a beast
    [31] = { "Coyote", nil, 0, nil, { [W] = { { 60, 20 }, { 62, 22 }, { 64, 24 } } }, 14, 15 },
    [32] = { "Black Bear", nil, 0, nil, { [RR] = { { 30, 30 } } }, 15, 16 },
    [33] = { "Defias Pathstalker", nil, 0, nil, { [RR] = { { 31, 31 }, { 32, 32 }, { 33, 33 }, { 34, 34 } } }, 15, 16 },
    [34] = { "Elder Wolf", nil, 0, nil, { [W] = { { 50, 50 } } }, 40, 41 },     -- too high to skin
    [35] = { "Grey Thing", nil, 0, nil, { [W] = { { 70, 30 } } }, 14, 15 },      -- a beast only the game knows
    [641] = { "Goblin Woodcarver", nil, 0, nil, { [1581] = { { -1, -1 } } }, 18, 19 }, -- inside the Deadmines
    [5676] = { "Summoned Voidwalker", nil, 0, nil, {} },
    [376] = { "High Priestess Laurena", "Priest Trainer", 16, "A", { [SW] = { { 49.5, 44.6 } } } },
}
local quests = {
    [100] = { "The Defias Brotherhood", 1, { { 9 } }, { { 9 } }, 18, 14 },
    [101] = { "The Defias Brotherhood", 2, { { 13 } }, { { 13 } }, 18, 14 },
    [102] = { "Bounty on Murlocs", 0, { nil, { 500 } }, { { 5 } }, 12, 10 },
    [103] = { "Red Linen Goods", 1, { { 9 } }, { { 9 } }, 10, 8,
        { { { 10 } }, nil, { { 2589 } } }, nil, nil, nil,                    -- kill thugs, collect linen
        { "Kill 10 Defias Thugs and bring 6 Linen Cloth to Gryan." } },
    [104] = { "Scout Redridge", 1, { { 9 } }, { { 16 } }, 15, 12, {},
        { "Scout the Redridge camp", { [RR] = { { 50, 50 } } } } },          -- explore objective
    [105] = { "Patrolling Westfall", 1, { { 9 } }, { { 9 } }, 14, 10 },     -- available at Gryan
    [106] = { "Too Easy", 1, { { 9 } }, { { 9 } }, 3, 1 },                  -- grey for a level 20
    [107] = { "Too Hard", 1, { { 9 } }, { { 9 } }, 30, 28 },                -- level 28 needed
    [108] = { "Already Done", 1, { { 5 } }, { { 5 } }, 15, 10 },            -- Questie says not doable
    [109] = { "Westfall Stew", 1, { { 9 } }, { { 9 } }, 15, 12,           -- loot linen from thugs
        { nil, nil, { { 2589 } } }, nil, nil, nil, { "Bring 6 Linen Cloth to Gryan Stoutmantle." } },
    [110] = { "Goretusk Liver Pie", 1, { { 9 } }, { { 9 } }, 16, 12,      -- kill thugs
        { { { 10 } } }, nil, nil, nil, { "Kill 10 Defias Thugs, then return to Gryan." } },
    [160] = { "Thug Cull", 1, { { 9 } }, { { 9 } }, 23, 21,               -- kill thugs, opens at 21
        { { { 10 } } }, nil, nil, nil, { "Kill 15 Defias Thugs." } },
    [111] = { "Redridge Goulash", 1, { { 16 } }, { { 16 } }, 18, 15 },
    [112] = { "Blackrock Menace", 1, { { 16 } }, { { 16 } }, 19, 16 },
    [113] = { "Shadowhide Gnolls", 1, { { 16 } }, { { 16 } }, 22, 18 },
    [114] = { "Horde Errand 1", 0, { { 24 } }, { { 24 } }, 19, 15 },   -- no race rule, but the giver is Horde
    [115] = { "Horde Errand 2", 0, { { 24 } }, { { 24 } }, 19, 15 },
    [116] = { "Horde Errand 3", 0, { { 24 } }, { { 24 } }, 20, 15 },
    [117] = { "City Errand 1", 1, { { 6 } }, { { 6 } }, 19, 15 },      -- given in Stormwind
    [118] = { "City Errand 2", 1, { { 6 } }, { { 6 } }, 19, 15 },
    [119] = { "City Errand 3", 1, { { 6 } }, { { 6 } }, 20, 15 },
    [120] = { "Darkshore Task 1", 1, { { 23 } }, { { 23 } }, 19, 15 }, -- across the sea
    [121] = { "Darkshore Task 2", 1, { { 23 } }, { { 23 } }, 20, 15 },
    [122] = { "Darkshore Task 3", 1, { { 23 } }, { { 23 } }, 21, 15 },
    [125] = { "Far Errand", 1, { { 22 } }, { { 22 } }, 20, 15 },         -- handed in on Teldrassil
    -- Deadmines quests (filed under the dungeon, area 1581), given in Stormwind so they don't
    -- change the Westfall counts; only doable during the dungeon prep test.
    [142] = { "Red Silk Bandanas", 1, { { 6 } }, { { 6 } }, 17, 14 },
    [143] = { "Oh Brother", 1, { { 6 } }, { { 6 } }, 20, 15 },             -- after 142
    [144] = { "Underground Assault", 1, { { 6 } }, { { 6 } }, 24, 22 },    -- needs level 22
    [145] = { "Test of Righteousness", 1, { { 6 } }, { { 6 } }, 22, 20,   -- paladin: lumber from inside
        { nil, nil, { { 6994 } } } },
    [146] = { "Warrior Errand", 1, { { 6 } }, { { 6 } }, 20, 18, { { { 641 } } } }, -- warrior: kill inside
    [147] = { "The Defias Note", 1, { nil, nil, { 9030 } }, { { 9 } }, 20, 15 },  -- started by an item
    -- Handed in at Redridge, given in Stormwind: one needs level 21, one comes after another quest,
    -- one is for paladins
    [148] = { "Redridge Summons", 1, { { 6 } }, { { 16 } }, 21, 21 },
    [149] = { "Redridge Orders", 1, { { 6 } }, { { 16 } }, 18, 15 },
    [150] = { "Paladin Summons", 1, { { 6 } }, { { 16 } }, 18, 15 },
    [151] = { "Lead-in Orders", 1, { { 6 } }, { { 6 } }, 15, 12 },
    [130] = { "Chain Part 1", 1, { { 25 } }, { { 25 } }, 14, 10 },
    [131] = { "Chain Part 2", 1, { { 25 } }, { { 25 } }, 16, 12 },
    [132] = { "Chain Part 3", 1, { { 25 } }, { { 25 } }, 18, 15 },
    [133] = { "Side Errand", 1, { { 25 } }, { { 25 } }, 15, 12 },
    [134] = { "Horde Version", 2, { { 24 } }, { { 24 } }, 14, 10 },
    [135] = { "Done Earlier", 1, { { 25 } }, { { 25 } }, 12, 10 },
    [136] = { "After Done", 1, { { 25 } }, { { 25 } }, 13, 10 },
    [137] = { "Lead-in", 1, { { 25 } }, { { 25 } }, 12, 10 },
    -- Class quests with community locations (real IDs, so KnownLocations.lua applies)
    [6001] = { "Body and Heart", 1, { { 9 } }, { { 9 } }, 10, 10, { { { 12144, "Lunaclaw Spirit" } } } },
    [1786] = { "The Tome of Divinity", 1, { { 9 } }, { { 16 } }, 13, 12, { { { 16 } } }, nil, nil, { 6866 } },
    [1789] = { "The Symbol of Life", 1, { { 6 } }, { { 6 } }, 12, 12 },
    [1689] = { "The Binding", 1, { { 6 } }, { { 6 } }, 10, 10, { { { 5676 } } } },
    [94778] = { "Divine Grace", 1, {}, {}, 10, 10 },
    [141] = { "Thread Run", 1, { { 9 } }, { { 9 } }, 12, 10, { nil, nil, { { 2320 } } } },
    [124] = { "Trial of the Sea Lion", 1, { { 9 } }, { { 9 } }, 16, 16,          -- items Questie cannot place
        { nil, nil, { { 15885 } } }, nil,                                  -- objective: the combined pendant
        { { { [W] = { { 30, 30 } } }, 0, "Speak with the spirit" } }, { 15882, 15883 } },  -- halves to bring
}
-- What Questie's IsDoable would say (completed quests, prerequisites, etc.)
local doable = { [102] = true, [105] = true, [106] = true, [107] = true, [109] = true, [110] = true,
    [111] = true, [112] = true, [113] = true, [114] = true, [115] = true, [116] = true,
    [117] = true, [118] = true, [119] = true, [120] = true, [121] = true, [122] = true }
-- Quest log: 100 complete, 103 half done (thugs killed), 104 in progress; 102 not taken.
local questLog = {
    [100] = { complete = true, objectives = {} },
    [103] = { complete = false, objectives = {
        { text = "Defias Thug slain: 10/10", finished = true, numFulfilled = 10, numRequired = 10 },
        { text = "Linen Cloth: 2/6", finished = false, numFulfilled = 2, numRequired = 6 } } },
    [104] = { complete = false, objectives = { { text = "Scout the Redridge camp", finished = false } } },
}
-- Quest chains: 132 needs all of {131, 133}; 131 needs any one of {130, 134 (Horde only)};
-- 136 follows 135, which is done; 137 is an optional lead-in to 132.
local chain = {
    [131] = { single = { 130, 134 } }, [132] = { group = { 131, 133 }, crumbs = { 137 } },
    [136] = { single = { 135 } }, [130] = { nextQuest = 131 },
    [143] = { single = { 142 } }, [149] = { single = { 151 } },
}
local questZone = { [142] = 1581, [143] = 1581, [144] = 1581 }
-- Reputation rewards: Stormwind (72)
local questRep = { [100] = { { 72, 75 } }, [105] = { { 72, 250 } }, [109] = { { 72, 150 } }, [107] = { { 72, 500 } } }
local questClasses = { [145] = 2, [146] = 1, [150] = 2 } -- paladin, warrior
local completed = { [135] = true }
C_QuestLog = {
    IsQuestFlaggedCompleted = function(id) return completed[id] == true end,
    GetLogIndexForQuestID = function(id) return questLog[id] and 1 or nil end,
    IsComplete = function(id) return questLog[id] and questLog[id].complete or false end,
    GetQuestObjectives = function(id) return questLog[id] and questLog[id].objectives end,
    GetNumQuestLogEntries = function() return 4 end,
    GetInfo = function(i)
        return ({ { isHeader = true, title = "Westfall" }, { questID = 100, title = "The Defias Brotherhood" },
            { questID = 103, title = "Red Linen Goods" }, { questID = 104, title = "Scout Redridge" } })[i]
    end,
}
local items = {
    [2589] = { name = "Linen Cloth", npcDrops = { 10, 11, 17, 18 } },
    [2320] = { name = "Coarse Thread", vendors = { 12 } },
    [999] = { name = "Horde Goods", vendors = { 13 } },
    [3000] = { name = "Gryan's Medal", questRewards = { 100 } },
    [281290] = { name = "Replica Crescent Necklace" },                    -- a Forever reward Questie doesn't list
    [15883] = { name = "Half Pendant of Aquatic Agility" },
    [15882] = { name = "Half Pendant of Aquatic Endurance", objectDrops = { 502 } },
    [15885] = { name = "Pendant of the Sea Lion", objectDrops = { 501 } },
    [4238] = { name = "Linen Bag" },
    [2570] = { name = "Linen Shirt", vendors = { 12 } },
    [2996] = { name = "Bolt of Linen Cloth" },
    [6866] = { name = "Symbol of Life", questRewards = { 1789 } },
    [6994] = { name = "Whitestone Oak Lumber", npcDrops = { 641 } },
    [9001] = { name = "Militia Leggings", questRewards = { 112 } },
    [9005] = { name = "Apprentice Wand", questRewards = { 112 } },
    [9020] = { name = "Grills' Girdle", npcDrops = { 20 } },               -- dropped by a rare in Westfall
    [9022] = { name = "Spell Ring" },
    [5771] = { name = "Pattern: Red Linen Bag", vendors = { 12 } },          -- a recipe sold by the Thread Seller
    [2406] = { name = "Pattern: Fine Leather Boots", vendors = { 12 } },
    [9030] = { name = "Strange Note", npcDrops = { 10 } },                   -- starts The Defias Note
    [9004] = { name = "Silver Ring" },
}
local objects = { [500] = { "Wanted Poster", { [W] = { { 53, 52 } } } }, [501] = { "Shrine of Remulos", { [W] = { { 20, 80 } } } },
    -- Gathering: copper in Westfall (2 points; 2055 repeats one) and Dun Morogh (3)
    [1731] = { "Copper Vein", { [W] = { { 40, 50 }, { 60, 50 } }, [DM] = { { 10, 10 }, { 20, 20 }, { 30, 30 } } } },
    [2055] = { "Copper Vein", { [W] = { { 40, 50 } } } },
    [1732] = { "Tin Vein", { [RR] = { { 50, 50 } } } },
    [1733] = { "Silver Vein", { [RR] = { { 60, 60 } } } },
    [1618] = { "Peacebloom", { [W] = { { 55, 45 } } } },
    [439558] = { "Cold Iron Deposit", { [RR] = { { 10, 90 } } } },
    [92015] = { "Summoning Circle", { [SW] = { { 25, 77 } } } },
    -- Mailboxes: one with a side, two without (a Horde city's, and a neutral one far off)
    [142075] = { "Mailbox", { [SW] = { { 60, 60 } } }, 12 }, [696264] = { "Mailbox", { [OG] = { { 50, 50 } } } },
    [556646] = { "Mailbox", { [W] = { { 52, 53 } } } }, [140908] = { "Mailbox", {} }, [143981] = { "Mailbox", { [W] = { { 51, 50 } } }, 29 },
    [502] = { "Strange Lockbox", { [W] = { { 20, 20 } } } },    -- Questie links the wrong half to it
}
-- Skills: Mining 70, no Herbalism
local skillLines = { { "Professions", true }, { "Mining", false, 70 }, { "Secondary Skills", true }, { "Fishing", false, 20 },
    { "Weapon Skills", true }, { "Axes", false, 100 }, { "Swords", false, 100 }, { "Maces", false, 100 },
    { "Armor Proficiencies", true }, { "Cloth", false, 1 }, { "Leather", false, 1 }, { "Mail", false, 1 }, { "Shield", false, 1 } }
function GetNumSkillLines() return #skillLines end
function GetSkillLineInfo(i) local s = skillLines[i]; return s[1], s[2], true, s[3] end

local function ids(t) local out = {} for id in pairs(t) do out[#out + 1] = id end table.sort(out) return out end
NpcDB = {
    GetAllIds = function() return ids(npcs) end,
    name = function(id) return npcs[id] and npcs[id][1] end,
    subName = function(id) return npcs[id][2] end,
    npcFlags = function(id) return npcs[id][3] end,
    friendlyToFaction = function(id) return npcs[id][4] end,
    spawns = function(id) return npcs[id][5] end,
    minLevel = function(id) return npcs[id][6] end,
    maxLevel = function(id) return npcs[id][7] end,
    rank = function(id) return npcs[id][8] or 0 end,
}
QuestDB = {
    GetAllIds = function() return ids(quests) end,
    name = function(id) return quests[id] and quests[id][1] end,
    requiredRaces = function(id) return quests[id][2] end,
    startedBy = function(id) return quests[id][3] end,
    finishedBy = function(id) return quests[id][4] end,
    questLevel = function(id) return quests[id][5] end,
    requiredLevel = function(id) return quests[id][6] end,
    requiredMaxLevel = function() return 0 end,
    objectives = function(id) return quests[id][7] end,
    triggerEnd = function(id) return quests[id][8] end,
    extraObjectives = function(id) return quests[id][9] end,
    requiredSourceItems = function(id) return quests[id][10] end,
    objectivesText = function(id) return quests[id][11] end,
    preQuestSingle = function(id) return chain[id] and chain[id].single end,
    preQuestGroup = function(id) return chain[id] and chain[id].group end,
    nextQuestInChain = function(id) return chain[id] and chain[id].nextQuest end,
    breadcrumbs = function(id) return chain[id] and chain[id].crumbs end,
    zoneOrSort = function(id) return questZone[id] end,
    requiredClasses = function(id) return questClasses[id] end,
    reputationReward = function(id) return questRep[id] end,
}
ItemDB = { GetAllIds = function() return ids(items) end }
for _, field in ipairs({ "name", "npcDrops", "objectDrops", "vendors", "questRewards", "itemDrops" }) do
    ItemDB[field] = function(id) return items[id] and items[id][field] end
end
local gear -- filled in with the game item stubs below
ItemDB.class = function(id) return gear[id] and gear[id][3] end
ItemDB.subClass = function(id) return gear[id] and gear[id][4] end
ItemDB.requiredLevel = function(id) return gear[id] and gear[id][5] end
ItemDB.itemLevel = function(id) return gear[id] and gear[id][6] end
ObjectDB = {
    GetAllIds = function() return ids(objects) end,
    name = function(id) return objects[id] and objects[id][1] end,
    spawns = function(id) return objects[id][2] end,
    factionID = function(id) return objects[id][3] end,
}
LibQuestieDB = {
    RequireContract = function() return true end,
    Enum = {
        npcFlags = { QUEST_GIVER = 2, VENDOR = 4, FLIGHT_MASTER = 8, TRAINER = 16, INNKEEPER = 128,
            BANKER = 256, AUCTIONEER = 4096, STABLEMASTER = 8192, REPAIR = 16384 },
        factionRaceMasks = { Alliance = 1, Horde = 2 },
        classKeys = { WARRIOR = 1, PALADIN = 2, HUNTER = 4 },
    },
}
Questie = { started = true }
-- Questie's party sync: quest id -> { player name -> objectives }, and players who sent data
local remoteLogs, remoteClasses = {}, {}
-- QuestieDB's quest XP: { quest level, base XP }; level 60 so it isn't scaled down for you.
local questXp = { [100] = 2000, [103] = 900, [105] = 1050, [109] = 850, [110] = 1200, [104] = 1100, [111] = 1400,
    [112] = 1500, [113] = 1700, [120] = 1400, [121] = 1500, [122] = 1600 }
local xpDb = setmetatable({}, { __index = function(_, id) return questXp[id] and { 60, questXp[id] } end })
-- QuestieDB's support tables (zone maps ship as Lua source, as in the real data)
local areaSource = {}
for a, m in pairs(areaToMap) do areaSource[#areaSource + 1] = "[" .. a .. "]=" .. m end
local supportData = {
    ZoneDB = { private = { areaIdToUiMapId = "return {" .. table.concat(areaSource, ",") .. "}",
        areaIdToUiMapIdOverride = "return { [0] = 0 }",
        dungeons = { [1581] = { "The Deadmines", {}, W, { { W, 42.6, 71.8 } } } } } },
    QuestXP = { db = xpDb },
}
LibQuestieDB.Support = { Get = function(name) return supportData[name] end }
-- Questie's own modules: its quest check and party sync (all AskBot still takes from Questie)
QuestieLoader = { ImportModule = function() return {
    GetQuest = function(_, id) return remoteLogs[id] end,
    remotePlayerClasses = remoteClasses,
    IsDoable = function(id) return doable[id] == true end,
} end }

-- Game item cache: names for gear Questie doesn't know; 2589 has a link and vendor price.
local bags = {}  -- item id -> count in your bags
local itemCache = { [5193] = "Cape of the Brotherhood", [5202] = "Corsair's Overshirt",
    [10399] = "Blackened Defias Armor", [872] = "Rockslicer", [2589] = "Linen Cloth" }
-- Gear: { name, equipLoc, classID, subclassID, requiredLevel, itemLevel, stats, loaded }
gear = {
    [9010] = { "Worn Leggings", "INVTYPE_LEGS", 4, 3, 10, 15, { ITEM_MOD_STRENGTH_SHORT = 1, ITEM_MOD_STAMINA_SHORT = 1 } },
    [9011] = { "Old Tunic", "INVTYPE_CHEST", 4, 3, 10, 15, { ITEM_MOD_STAMINA_SHORT = 2 } },
    [9012] = { "Worn Mace", "INVTYPE_WEAPON", 2, 4, 10, 15, { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 5, ITEM_MOD_STRENGTH_SHORT = 1 } },
    [9001] = { "Militia Leggings", "INVTYPE_LEGS", 4, 3, 18, 23, { ITEM_MOD_STRENGTH_SHORT = 5, ITEM_MOD_STAMINA_SHORT = 4, RESISTANCE0_NAME = 100 }, false },
    [9005] = { "Apprentice Wand", "INVTYPE_RANGEDRIGHT", 2, 19, 15, 20, { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 10 } },
    [9004] = { "Silver Ring", "INVTYPE_FINGER", 4, 0, 18, 22, { ITEM_MOD_STRENGTH_SHORT = 3 } },
    [5193] = { "Cape of the Brotherhood", "INVTYPE_CLOAK", 4, 1, 19, 24, { ITEM_MOD_AGILITY_SHORT = 3, ITEM_MOD_STAMINA_SHORT = 3 } },
    [10399] = { "Blackened Defias Armor", "INVTYPE_CHEST", 4, 2, 21, 26, { ITEM_MOD_AGILITY_SHORT = 8, ITEM_MOD_STAMINA_SHORT = 8, RESISTANCE0_NAME = 80 } },
    [872] = { "Rockslicer", "INVTYPE_2HWEAPON", 2, 1, 19, 24, { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 15, ITEM_MOD_STRENGTH_SHORT = 10 } },
    [9020] = { "Grills' Girdle", "INVTYPE_WAIST", 4, 3, 19, 24, { ITEM_MOD_STRENGTH_SHORT = 4 } },
    [9021] = { "Heavy Plate Helm", "INVTYPE_HEAD", 4, 4, 20, 25, { ITEM_MOD_STAMINA_SHORT = 6 } },
    [9022] = { "Spell Ring", "INVTYPE_FINGER", 4, 0, 18, 22, {} },          -- its only stat is an Equip: line
    [9014] = { "Ragged Leather Boots", "INVTYPE_FEET", 4, 2, 1, 5, { RESISTANCE0_NAME = 16 } },
    [9015] = { "Flimsy Chain Boots", "INVTYPE_FEET", 4, 3, 1, 5, { RESISTANCE0_NAME = 34 } },
}
-- Tooltip lines (C_TooltipInfo) for items whose bonuses only show as "Equip:" text
local tooltips = { [9022] = { "Spell Ring", "Equip: Increases damage and healing done by magical spells and effects by up to 7." } }
C_TooltipInfo = { GetHyperlink = function(link)
    local id = tonumber(tostring(link):match("item:(%d+)"))
    local lines = {}
    for _, t in ipairs(tooltips[id] or {}) do lines[#lines + 1] = { leftText = t } end
    return { lines = lines }
end }
for id, g in pairs(gear) do
    if g[8] == nil then g[8] = true end
    itemCache[id] = itemCache[id] or g[1]
end
local function gearLink(id) return "|cff1eff00|Hitem:" .. id .. "::|h[" .. gear[id][1] .. "]|h|r" end
local equipped = { [7] = 9010, [5] = 9011, [16] = 9012 }
function GetInventoryItemLink(_, slot) return equipped[slot] and gearLink(equipped[slot]) end
local talents = { 11, 0, 0 }
function GetNumTalentTabs() return 3 end
function GetTalentTabInfo(i) return ({ "Arms", "Fury", "Protection" })[i], "icon", talents[i] end
C_Item = {
    GetItemNameByID = function(id) return itemCache[id] end,
    RequestLoadItemDataByID = function() end,
    GetItemCount = function(id) return bags[id] or 0 end,
    GetItemInfo = function(id)
        if type(id) == "string" then id = tonumber(id:match("item:(%d+)")) end
        if id == 2589 then return "Linen Cloth", "|cffffffff|Hitem:2589::|h[Linen Cloth]|h|r", 1, 5, 0, "Trade Goods", "Cloth", 20, "", 0, 13 end
        local g = gear[id]
        if g and g[8] then return g[1], gearLink(id), 2, g[6], g[5] end
    end,
    GetItemInfoInstant = function(id)
        if type(id) == "string" then id = tonumber(id:match("item:(%d+)")) end
        local g = gear[id]
        if g then return id, nil, nil, g[2], nil, g[3], g[4] end
    end,
    GetItemStats = function(link)
        local id = tonumber(tostring(link):match("item:(%d+)"))
        return gear[id] and gear[id][7] or {}
    end,
}

-- AtlasLoot (Forever): Deadmines with two bosses, plus drop rates
local rates = { [639] = { [5193] = 23.08, [5202] = 23.19 }, [644] = { [872] = 3.91 }, [10] = { [2589] = 12.6 } }
AtlasLoot = {
    ItemDB = { Storage = { AtlasLootClassic_DungeonsAndRaids = {
        __atlaslootdata = {},
        BlackrockDepths = {
            name = "Blackrock Depths", MapID = 1584, LevelRange = { 48, 52, 60 },
            items = { { name = "Emperor Dagran Thaurissan", npcID = 9019, [1] = { { 1, 11684 } } } },
        },
        TheDeadmines = {
            name = "The Deadmines|cffffffff|TInterface\\AddOns\\AtlasLootClassic\\ltn4.tga:18:18:2:0|t|r",
            MapID = 1581, LevelRange = { 10, 17, 26 },
            items = {
                { name = "Rhahk'Zor", npcID = 644, [1] = { { 1, 872 }, { 16, "INV_Box_01", nil, "Forever" } } },
                { name = "Edwin VanCleef", npcID = 639, [1] = { { 1, 5193 }, { 2, 5202 }, { 3, 10399 } } },
            },
        },
    },
    } },
    Loader = { LoadModule = function(_, name, onLoad) onLoad(name) end },
    Data = {
        Droprate = { GetData = function(_, npc, item) return rates[npc] and rates[npc][item] end },

    },
}

-- Auctionator: a price database, and a search that finds `ahListings` while the AH is open
local ahPrices, ahAges = { [2589] = 1250, [9004] = 5000 }, { [2589] = 0, [9004] = 0 }
-- Eight auction chests with a higher item level but weaker stats than the Deadmines chest:
-- they mustn't crowd it out of the items AskBot scores.
for i = 0, 7 do
    local id = 9100 + i
    gear[id] = { "Market Tunic " .. i, "INVTYPE_CHEST", 4, 3, 20, 30, { ITEM_MOD_STAMINA_SHORT = 3 }, true }
    items[id] = { name = "Market Tunic " .. i }
    itemCache[id] = gear[id][1]
    ahPrices[id], ahAges[id] = 2000, 0
end
local ahListings = {}   -- item name -> price the next search will find
local searches = 0
local dbUpdated
AuctionFrame = { shown = false, IsShown = function(self) return self.shown end }
Auctionator = { API = { v1 = {
    GetAuctionPriceByItemID = function(caller, id) assert(caller == "AskBot"); return ahPrices[id] end,
    GetAuctionAgeByItemID = function(_, id) return ahAges[id] end,
    RegisterForDBUpdate = function(_, fn) dbUpdated = fn end,
    MultiSearchExact = function(_, names)
        if not AuctionFrame.shown then error("Auction house is not open") end
        searches = searches + 1
        for _, name in ipairs(names) do
            for id, n in pairs(itemCache) do
                if n == name and ahListings[name] then ahPrices[id], ahAges[id] = ahListings[name], 0 end
            end
        end
        if dbUpdated then dbUpdated() end
    end,
} } }

-- Load the addon in .toc order ------------------------------------------------------------
local AskBot = {}
for line in io.lines(dir .. "/AskBot.toc") do
    if line:match("%.lua%s*$") then assert(loadfile(dir .. "/" .. line:match("^%s*(.-)%s*$")))("AskBot", AskBot) end
end
-- Recipes: a small fixture in RecipeData.lua's shape (the real data is checked further down).
-- [spell] = { prof, learn, yellow, green, grey, item, made, recipe item, train cost, spec, name, reagents }
local realRecipeData = AskBot.RecipeData
AskBot.Crafts.Build({ version = "test", crafts = {
    [2149] = { "Leatherworking", 1, 40, 55, 70, 2302, 1, false, 500, false, "Handstitched Leather Boots", { 2318, 2, 2320, 1 } },
    [2153] = { "Leatherworking", 30, 45, 60, 75, 2303, 1, false, 50, false, "Handstitched Leather Pants", { 2318, 4, 2320, 1 } },
    [2158] = { "Leatherworking", 90, 120, 140, 160, 2307, 1, 2406, false, false, "Fine Leather Boots", { 2318, 5, 2320, 2 } },
    [2161] = { "Leatherworking", 55, 85, 105, 125, 2309, 1, false, 300, false, "Embossed Leather Boots", { 2318, 6 } },
} })

-- Events go to every frame, as in the game.
local function fire(event, ...)
    for _, f in ipairs(frames) do if f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end end
end
fire("PLAYER_LOGIN")
SlashCmdList.ASKBOT("where is my nearest skinning trainer") -- asked before ready -> queued
tickerFn()                                                   -- Questie ready -> start indexing
for _ = 1, 10 do
    for _, f in ipairs(frames) do if f.scripts.OnUpdate then f.scripts.OnUpdate(f) end end
end

-- Questions --------------------------------------------------------------------------------
local failures = 0
local function ask(q, expect, reject)
    local from = #output + 1
    print("\n> /askbot " .. q)
    SlashCmdList.ASKBOT(q)
    local text = withPlainQuestLinks(table.concat(output, "\n", from))
    for _, e in ipairs(type(expect) == "table" and expect or { expect }) do
        if not text:find(e, 1, true) then failures = failures + 1; print("   !! FAIL: expected " .. e) end
    end
    for _, r in ipairs(reject or {}) do
        if text:find(r, 1, true) then failures = failures + 1; print("   !! FAIL: did not expect " .. r) end
    end
    return text
end

ask("status", { "ready", " mobs (forever-db " .. AskBot.FarmTables.version .. " data)." })
-- A fresh install (no saved AskBotDB at login): junk selling and login sales tips start off;
-- one welcome line, once.
do
    local text = table.concat(output, "\n")
    if AskBotDB.autoVendor ~= false or AskBotDB.junkGear ~= false or AskBotDB.salesTips ~= false
        or AskBotDB.junkGrey ~= true or AskBotDB.junkFood ~= true or AskBotDB.salesLog ~= true then
        failures = failures + 1; print("   !! FAIL: fresh-install defaults")
    end
end
-- Saved settings from before: nobody's behaviour changes under them.
do
    local saved = AskBotDB
    local function load(db) AskBotDB = db; AskBot.LoadOptions(); return AskBotDB end
    local function check(label, ok) if not ok then failures = failures + 1; print("   !! FAIL: migration: " .. label) end end
    local db = load({ autoVendor = true, maxResults = 3 })
    check("saved autoVendor keeps selling gear", db.autoVendor == true and db.junkGear == true and db.junkGrey and db.junkFood)
    check("existing user isn't welcomed or told about selling", db.welcomed and db.soldOnce)
    db = load({ autoVendor = false })
    check("autoVendor off stays off", db.autoVendor == false and db.junkGear == true)
    db = load({ autoVendor = true, junkGear = false })
    check("a saved junkGear wins", db.junkGear == false)
    db = load({})
    check("fresh: all off", db.autoVendor == false and db.junkGear == false and db.salesTips == false and not db.welcomed and not db.soldOnce)
    db.welcomed = true
    db = load(db) -- the same new install's second login: the first sale is still to come
    check("new install's second login still gets the first-sale line", not db.soldOnce and db.junkGear == false)
    db = load({ autoVendor = true, sales = { v = 1, log = {} } })
    check("saved history without tipsOff: tips stay on", db.salesTips == true)
    db = load({ autoVendor = true, sales = { v = 1, log = {}, tipsOff = true } })
    check("tipsOff: tips stay off, old flag cleared", db.salesTips == false and db.sales.tipsOff == nil)
    db = load({ autoVendor = true, salesTips = false, sales = { v = 1, log = {} } })
    check("a saved salesTips wins", db.salesTips == false)
    AskBotDB = saved
end
-- "Where can I get X" searched for anything: say so, not "a quest". "Who gives X" is about a quest.
ask("where can i get zorblax fizzwhip", "I couldn't find anything called \"zorblax fizzwhip\".", { "a quest called" })
ask("who gives zorblax fizzwhip", "I couldn't find a quest called")
-- Meta questions: help, and the addon's version (not an NPC called "Horde Version").
do
    C_AddOns = { GetAddOnMetadata = function(addon, field) return addon == "AskBot" and field == "Version" and "1.8.1" or nil end }
    for _, q in ipairs({ "help me", "what can you do", "commands", "help" }) do ask(q, { "Topics:", "[levelling]", "[commands]" }, { "Sorry" }) end
    ask("version", "AskBot 1.8.1", { "Horde Version" })
    ask("status", { "AskBot 1.8.1", "AHDB: not installed" })
    C_AddOns = nil
    ask("version", "AskBot (version unknown)", { "Horde Version" })
    -- Each topic: a click or "/ab help <topic>" lists example questions; together they cover the README.
    local topicLink
    for i = #output, 1, -1 do topicLink = topicLink or output[i]:match("|H(addon:askbot:%d+)|h%[gear%]") end
    print("\n> click [gear]")
    local from = #output + 1
    linkCallback(nil, topicLink)
    if not table.concat(output, "\n", from):find("anything in my bags an upgrade", 1, true) then
        failures = failures + 1; print("   !! FAIL: [gear] topic link")
    end
    local all = {}
    for _, t in ipairs({ "levelling", "quests", "items", "gear", "professions", "auction house", "hunter/rogue", "group", "commands" }) do
        all[#all + 1] = ask("help " .. t, nil, { "Topics:", "Sorry" })
    end
    all = table.concat(all, "\n"):lower()
    for _, feature in ipairs({ "what should i do", "where should i level", "levelling plan", "best quests", "quickest route",
        "my quests", "hand in route", "abandon", "quests here", "kill only quests", "quests near", "quests take me to",
        "who gives", "what do i need before", "what comes after", "deadmines", "rep", "quest starters", "dungeons", "rares",
        "what skills can i learn", "nearest", "class trainer", "weapon master", "where can i buy", "drop", "what does vancleef drop",
        "target", "upgrades", "boss drops", "an upgrade", "in my bags", "as tank", "how do i level", "for profit", "mats for",
        "recipe for", "when can i learn", "vendor", "mine copper", "peacebloom", "where should i mine", "price of",
        "refresh prices", "ah quests", "cost to complete", "my sales", "what should i sell", "sales tips",
        "pet upgrades", "for cat", "lockpicking", "lockpicking quests", "where is my party", "who has", "share",
        "clear", "again", "history", "hearth", "show all", "status", "options", "version", "forget flights", "forget prices" }) do
        if not all:find(feature, 1, true) then failures = failures + 1; print("   !! FAIL: help doesn't mention " .. feature) end
    end
    ask("help dragons", { "Topics:" })
end
-- Without the settings panel, /ab options lists every setting.
ask("options", { "pin best answer", "results", "rare alerts", "sales tips at login", "Sell junk",
    "greys", "food", "gear", "other specs", "auction history", "/ab share" })
-- Baked recipe data behind the installed ForeverRecipes: /ab status says so (compared per dotted
-- part: 2.12.0 is newer than 2.5.1, though a string compare says otherwise). Nothing without it.
do
    local baked = AskBot.RecipeData.version
    local meta = {}
    C_AddOns = { GetAddOnMetadata = function(addon, field) return field == "Version" and meta[addon] or nil end }
    AskBot.RecipeData.version = "2.5.1"
    AskBot.Crafts.version = "2.5.1"
    meta.ForeverRecipes = "2.12.0"
    ask("status", "(ForeverRecipes 2.5.1 data; you have 2.12.0, newer)")
    meta.ForeverRecipes = "2.5.1"
    ask("status", "(ForeverRecipes 2.5.1 data).", { "data; you have" })
    meta.ForeverRecipes = "2.4.9"
    ask("status", "(ForeverRecipes 2.5.1 data).", { "data; you have" })
    meta.ForeverRecipes = nil
    ask("status", "(ForeverRecipes 2.5.1 data).", { "data; you have" })
    for _, c in ipairs({ { "2.12.0", "2.5.1", true }, { "2.5.1", "2.12.0", false }, { "2.5.1", "2.5.1", false },
        { "2.5.1.1", "2.5.1", true }, { "2.5", "2.5.0", false }, { "3", "2.99.99", true }, { "v2.6", "2.5.1", true } }) do
        if AskBot.NewerVersion(c[1], c[2]) ~= c[3] then
            failures = failures + 1; print("   !! FAIL: NewerVersion(" .. c[1] .. ", " .. c[2] .. ") ~= " .. tostring(c[3]))
        end
    end
    AskBot.RecipeData.version, AskBot.Crafts.version, C_AddOns = baked, baked, nil
end
ask("where is my nearest skinning trainer", "Helene Peltskinner", { "Horde Skinner" })
ask("nearest fp?", "Thor")
ask("closest inn", "Innkeeper Heather")
ask("where is my nearest vendor", "Thread Seller", { "Horde Vendor", "Rune Broker", "Sorry" })
ask("nearest merchant", "Thread Seller")
ask("where's my class trainer", "Ander Germaine")
ask("where is the nearest ahead", "Sorry")
ask("who gives The Defias Brotherhood", { "Gryan Stoutmantle", "level 18, needs 14" }, { "Horde Vendor" })
ask("who do i turn in bounty on murlocs to", "Innkeeper Heather")
ask("where does bounty on murlocs start", "Wanted Poster")
ask("where can i buy coarse thread", "Thread Seller")
ask("where can i buy horde goods", "No vendor friendly")
ask("where does linen cloth drop", { "Linen Cloth|r drops from (4 sources):", "Defias Thug", "lvl 9-10", "13%" },
    { "more sources", "TomTom waypoint set", "No drop rates" })
ask("where do linen cloths drop", "Defias Thug")

-- AtlasLoot: boss loot, instance loot, gear drops; Auctionator: prices
ask("what does vancleef drop", { "Edwin VanCleef|r (The Deadmines) drops:", "Cape of the Brotherhood", "23%",
    "Entrance: Westfall 42.6, 71.8" })
ask("deadmines loot", { "The Deadmines|r (levels 17-24), bosses:", "[Rhahk'Zor]", "[Edwin VanCleef]", "Entrance:" })
ask("vancleef", "Edwin VanCleef|r (The Deadmines) drops:")
ask("where does rockslicer drop", { "Rhahk'Zor|r", "3.9%", "The Deadmines, entrance Westfall 42.6, 71.8" })
ask("what does hogger drop", "I don't know what \"hogger\" drops")
ask("price of linen cloth", { "AH 12s 50c", "seen today", "vendors pay 13c" })
ask("how much is rockslicer worth", "no AH price yet")
ask("|cffffffff|Hitem:2589::|h[Linen Cloth]|h|r price", "AH 12s 50c")

-- Refreshing prices: away from the AH it waits for the next visit, then reports changes
ask("refresh prices", "I'll refresh 2 prices next time you open the auction house")
ahListings["Linen Cloth"] = 1080
AuctionFrame.shown = true
do
    local from = #output + 1
    print("\n> (open the auction house)")
    fire("AUCTION_HOUSE_SHOW")
    advance(2)  -- AskBot starts the search
    advance(4)  -- results settle
    local text = withPlainQuestLinks(table.concat(output, "\n", from))
    for _, e in ipairs({ "refreshing 2 prices", "Price changes:", "12s 50c > ", "10s 80c", "1 not listed right now" }) do
        if not text:find(e, 1, true) then failures = failures + 1; print("   !! FAIL: expected " .. e) end
    end
end
-- At the AH, a price question is answered live
GetServerTime = os.time
ahListings["Linen Cloth"] = 900
ask("price of linen cloth", "Checking the auction house")
do
    local from = #output + 1
    advance(1)
    if not table.concat(output, "\n", from):find("AH 9s |cffaaaaaa(seen today)", 1, true) then
        failures = failures + 1; print("   !! FAIL: expected live price AH 9s")
    end
end
-- AHDB's full scans: AskBot takes the newer of its last scan (7s) and Auctionator's price (9s).
-- Auctionator only knows "today", so a refresh through AskBot counts as newer than a scan before it.
do
    AuctionFrame.shown = false
    local scanTs
    AuctionDB = { PlayerHouse = function() return "Alliance" end, Typical = function() return 0, 0, 0 end,
        LastPrice = function(_, id) if id == 2589 then return { scanTs, 700, 800, 40 } end end }
    scanTs = os.time() - 600   -- scanned before the live search just now
    ask("price of linen cloth", "AH 9s", { "AH 7s" })
    scanTs = os.time() + 60    -- a later scan
    ask("price of linen cloth", { "AH 7s", "seen today" })
    ahAges[2589] = 1           -- Auctionator's price is from yesterday, the scan today
    scanTs = os.time() - 3 * 86400
    ask("price of linen cloth", { "AH 9s", "seen yesterday" })   -- the scan is older
    ahAges[2589], AuctionDB, AuctionFrame.shown = 0, nil, true
end
ask("refresh prices", { "Refreshing 2 prices" })
advance(4)
AuctionFrame.shown = false
ask("where does linen drop", { "Linen Cloth|r drops from", "Defias Thug" }, { "Linen Bag|r", "Did you mean" })
ask("where can i buy linen", "Linen Shirt|r is sold by", { "Did you mean" })
ask("where can i get linen", "Linen Cloth|r", { "Linen Bag|r" })
ask("where is defias", { "Defias Thug", "Did you mean:" })

-- Clicking a "did you mean" name asks again with that name
local suggestion
for _, m in ipairs(output) do suggestion = m:match("|H(addon:askbot:%d+)|h%[Defias Pillager%]") or suggestion end
print("\n> click suggestion " .. tostring(suggestion))
local from = #output + 1
linkCallback(nil, suggestion)
if not table.concat(output, "\n", from):find("Defias Pillager|r lvl 14-15", 1, true) then
    failures = failures + 1; print("   !! FAIL: suggestion click did not ask again")
end
ask("where can i get gryans medal", "Gryan's Medal|r is a reward from quest")
-- Typed with the apostrophe: "'s" is only "is" after a question word ("what's next"), never in a name.
ask("where can i get gryan's medal", "Gryan's Medal|r is a reward from quest", { "Sorry", "couldn't find" })
-- Quest rewards Questie doesn't list are learned from the quest dialog (the quest may be unknown too).
local necklace = "|cff1eff00|Hitem:281290::|h[Replica Crescent Necklace]|h|r"
ask(necklace, "Questie doesn't know where to get")
GetQuestID = function() return 98099 end
GetTitleText = function() return "A Forever Quest" end
GetNumQuestRewards = function() return 0 end
GetNumQuestChoices = function() return 2 end
GetQuestItemLink = function(kind, i) return kind == "choice" and (i == 1 and "|cff1eff00|Hitem:2589::|h[x]|h|r" or necklace) or nil end
AskBot.Data.LearnDialogRewards()
ask(necklace, { "Replica Crescent Necklace|r is a reward from quest ", "A Forever Quest|r", "seen in game" }, { "doesn't know where" })
ask("where can i get gryans medal", { "Gryan's Medal|r is a reward from quest" }, { "seen in game" })
ask("where does corsair's overshirt drop", "Edwin VanCleef", { "Sorry", "couldn't find" })
ask("price of corsair's overshirt", "Corsair's Overshirt", { "Sorry", "couldn't find", "Did you mean" })
ask("what's next", nil, { "Sorry", "couldn't find" })
ask("where's my class trainer", "Ander Germaine")
ask("where is gryan stoutmantle", "Gryan Stoutmantle")
ask("where is martie jainrose", { "Martie Jainrose", "fly Westfall > Redridge Mountains" })
ask("defias brotherhood", "Gryan Stoutmantle")
ask("|cffffffff|Hitem:2589::::::::|h[Linen Cloth]|h|r", "Defias Thug")
ask("who gives |cffffff00|Hquest:100:18|h[The Defias Brotherhood]|h|r", { "starts at", "Gryan Stoutmantle" })
-- Bare quest links: in your log -> progress and turn-in; not in your log -> where it starts
ask("|cffffff00|Hquest:100:18|h[The Defias Brotherhood]|h|r", { "is complete:", "Turn in: ", "Gryan Stoutmantle" })
ask("|cffffff00|Hquest:103:10|h[Red Linen Goods]|h|r",
    { "is in progress:", "Collect ", "Linen Cloth|r from: ", "Turn in: " }, { "Kill: " })
ask("|cffffff00|Hquest:104:15|h[Scout Redridge]|h|r", { "Go to: ", "Scout the Redridge camp", "Turn in: ", "Martie Jainrose" })
ask("|cffffff00|Hquest:102:12|h[Bounty on Murlocs]|h|r", { "starts at", "Wanted Poster" })
ask("turn in |cffffff00|Hquest:103:10|h[Red Linen Goods]|h|r", { "is handed in to", "Gryan Stoutmantle" })
ask("red linen goods", "is in progress:")
-- Questie's quest links, as plain text (how they reached /ab in-game) and as real links
ask("[[10] Red Linen Goods (103)]", { "Red Linen Goods", "is in progress:" })
ask("[[10+] Red Linen Goods]", { "Red Linen Goods", "is in progress:" })
ask("who gives [[18D] The Defias Brotherhood (100)]", { "starts at", "Gryan Stoutmantle" })
ask("|Hquestie:103:Player-1-0001|h|cffffff00[|r|cffffff00[10] Red Linen Goods (103)|r|cffffff00]|r|h",
    "is in progress:")
ask("where can i find an innkeeper", "Innkeeper Heather")
ask("what is the meaning of life", "Sorry")

-- Clicking a [pin] link
local lastLink
for _, m in ipairs(output) do lastLink = m:match("|H(addon:askbot:%d+)|h%[pin%]") or lastLink end
print("\n> click " .. tostring(lastLink))
local before = tomtomWaypoints
linkCallback(nil, lastLink)
if tomtomWaypoints ~= before + 1 then failures = failures + 1; print("   !! FAIL: link click did not pin") end

-- Output follows the chat window the command was typed in
local tabMessages = {}
ChatFrame3 = { GetID = function() return 3 end, AddMessage = function(_, m) tabMessages[#tabMessages + 1] = m end }
SlashCmdList.ASKBOT("closest inn", { chatFrame = ChatFrame3 })
if not (tabMessages[1] and tabMessages[1]:find("Innkeeper", 1, true)) then
    failures = failures + 1; print("   !! FAIL: answer did not go to the typed-in chat window")
else
    print("\n> answer went to ChatFrame3 (" .. #tabMessages .. " lines)")
end
if AskBotCharDB.chatFrame ~= 3 then failures = failures + 1; print("   !! FAIL: chat window not remembered") end
ChatFrame3 = nil
SlashCmdList.ASKBOT("status", { chatFrame = DEFAULT_CHAT_FRAME }) -- switch back for the rest

-- Levelling helper
ask("my quests", { "Ready to hand in:", "The Defias Brotherhood", "Gryan Stoutmantle", "Nearest objectives:",
    "Linen Cloth|r from: ", "Scout the Redridge camp" }, { "Kill: " })
ask("what should i do next", { "What to do next (level 20):", "Hand in: ", "Objective: ", "New quests: ",
    "Dungeon: ", "[my quests]", "Best zone: |cffffd100Redridge Mountains|r (1 yours + 3 new)" })
ask("quests here", { "Quests you can pick up (10 on this continent)", "Gryan Stoutmantle", "Patrolling Westfall",
    "Wanted Poster", "Bounty on Murlocs" }, { "Too Easy", "Too Hard", "Already Done", "Defias Brotherhood" })
ask("what quests can i get", "Patrolling Westfall")
-- Kill-only quests: Goretusk Liver Pie (kill thugs) yes; Westfall Stew (loot linen), Red Linen
-- Goods (kill + linen) and Bounty on Murlocs (no objectives) only with loot / not at all.
ask("what are all the kill only quests in the area that i can get", { "Kill-only quests to pick up in Westfall",
    "Goretusk Liver Pie", "Coming up:|r |cffffd100[23] Thug Cull|r|cffaaaaaa (at 21)",
    "Also 1 with mob drops to collect:" }, { "Westfall Stew", "Patrolling Westfall", "Bounty on Murlocs", "Wanted Poster" })
ask("kill and loot quests", { "Kill and loot quests to pick up in Westfall", "Goretusk Liver Pie", "Westfall Stew" },
    { "Patrolling Westfall", "Bounty on Murlocs" })
-- Quests finished with AH reagents: Westfall Stew (6 Linen Cloth, a mob-dropped trade good, 9s
-- on the AH by now) yes; Red Linen Goods (also kills) and Goretusk Liver Pie (kills only) no.
ask("what reagent quests are in my level range", { "AH reagent quests (1)",
    "Westfall Stew", "6 Linen Cloth ~54s", "hand in |cffffd100Gryan Stoutmantle" },
    { "Red Linen Goods", "Goretusk Liver Pie", "Bounty on Murlocs" })
ask("ah quests", { "To buy for this quest, ~54s in all:", "6 Linen Cloth x 9s = 54s" })
-- Forever's real Westfall Stew also wants Okra, a quest item (class 12) mobs drop: still listed,
-- the Okra to farm, only the linen to buy.
do
    local saved = { quests[109][7], quests[109][11] }
    quests[109][7] = { nil, nil, { { 2589 }, { 732 } } }
    quests[109][11] = { "Bring 6 Linen Cloth and 3 Okra to Gryan Stoutmantle." }
    items[732], gear[732] = { name = "Okra", npcDrops = { 10 } }, { "Okra", "", 12, 0, 0, 1 }
    ask("ah quests", { "Westfall Stew", "6 Linen Cloth|cffaaaaaa (farm 3 Okra)|r ~54s",
        "To buy for this quest, ~54s in all:", "6 Linen Cloth x 9s = 54s", "Farm yourself (not on the AH): 3 Okra" })
    ask("cost to complete westfall stew", { "~54s to buy", "3 Okra: can't be bought" })
    -- "log" limits it to your quest log: nothing there until Westfall Stew is taken.
    ask("ah quests in my log", "No quests in your log that the auction house can help with.", { "Westfall Stew" })
    local savedInfo, savedNum = C_QuestLog.GetInfo, C_QuestLog.GetNumQuestLogEntries
    C_QuestLog.GetNumQuestLogEntries = function() return 1 end
    C_QuestLog.GetInfo = function(n) return n == 1 and { questID = 109, title = "Westfall Stew" } or nil end
    questLog[109] = { complete = false, objectives = {} }
    ask("log ah quests", { "AH reagent quests in your log (1)", "Westfall Stew", "Farm yourself" }, { "[in log]" })
    C_QuestLog.GetInfo, C_QuestLog.GetNumQuestLogEntries, questLog[109] = savedInfo, savedNum, nil
    quests[109][7], quests[109][11] = saved[1], saved[2]
    items[732], gear[732] = nil, nil
end
bags[2589] = 2
ask("ah quests", { "To buy for this quest, ~36s in all:", "4 Linen Cloth|cffaaaaaa (have 2)|r x 9s = 36s" })
ask("cost to complete westfall stew", { "Westfall Stew", "4 Linen Cloth", "(have 2)", "x 9s = 36s",
    "Hand in: |cffffd100Gryan Stoutmantle" })
ask("|cffffff00|Hquest:109:15|h[Westfall Stew]|h|r cost to complete", { "4 Linen Cloth", "= 36s" }, { "starts at" })
ask("|cffffff00|Hquest:103:10|h[Red Linen Goods]|h|r how much would it cost", { "4 Linen Cloth",
    "plus objectives you can't buy" })
ask("|cffffff00|Hquest:110:16|h[Goretusk Liver Pie]|h|r cost", "doesn't ask for items")
-- AHDB says Linen Cloth is usually 5s: buying at 9s now is flagged.
AuctionDB = { PlayerHouse = function() return "Alliance" end,
    Typical = function(_, id) if id == 2589 then return 500, 600, 10 end return 0, 0, 0 end }
ask("cost to complete westfall stew", "x 9s |cffff8040usually 5s|r = 36s")
ask("ah quests", "x 9s |cffff8040usually 5s|r = 36s")
AuctionDB = nil
do -- A price Auctionator stores after AHDB's scan (its Sell tab check) is the newer one, though both are "today".
    local P, gst, hsf = AskBot.Prices, GetServerTime, hooksecurefunc
    local T = os.time() + 100000
    GetServerTime = function() return T end
    hooksecurefunc = function(t, k, post) local orig = t[k]; t[k] = function(...) local r = { orig(...) }; post(...); return unpack(r) end end
    local keepPrice, keepAge = ahPrices[2589], ahAges[2589]
    ahPrices[2589], ahAges[2589] = 400, 0
    AuctionDB = { PlayerHouse = function() return "Alliance" end, LastPrice = function() return { T - 600, 900 } end }
    assert(P.Auction(2589) == 900, "AHDB's newer scan first: " .. tostring(P.Auction(2589)))
    Auctionator.Database = { SetPrice = function(_, key, price) ahPrices[tonumber(key)] = price end }
    P.WatchAuctionator()
    P.WatchAuctionator() -- hooks once
    Auctionator.Database:SetPrice("2589", 650)
    assert(P.Auction(2589) == 650, "Auctionator's later check wins: " .. tostring(P.Auction(2589)))
    assert(AskBotDB.ahSeen[2589] == T, "check time kept")
    Auctionator.Database, AuctionDB, GetServerTime, hooksecurefunc = nil, nil, gst, hsf
    ahPrices[2589], ahAges[2589] = keepPrice, keepAge
end
bags[2589] = nil
-- Quest names are links: clicking one asks about that quest.
do
    local questLink
    for _, m in ipairs(output) do questLink = m:match("|H(addon:askbot:%d+)|h%[16%] Goretusk Liver Pie|h") or questLink end
    print("\n> click " .. tostring(questLink))
    local from = #output + 1
    linkCallback(nil, questLink)
    local text = table.concat(output, "\n", from)
    if not text:find("Gryan Stoutmantle", 1, true) then failures = failures + 1; print("   !! FAIL: quest link click") end
end
-- Zones at level 20, standing in Westfall with two Westfall quests in the log: Redridge first
-- (the most XP: new quests 18-22 plus one of yours, 6 min away), then Darkshore (more XP than
-- Westfall; 20 min of travel would halve it, 6 min doesn't), then Westfall (only your two). Quests more than 2 levels from yours, Horde givers' quests and
-- capitals never count.
do
    local from = #output + 1
    ask("where should i level", { "Where to quest at level 20:",
        "3. |cffffd100Westfall|r: 2 yours, lvl 10-18, 2900 xp", "Gryan Stoutmantle, 68 yds",
        "1. |cffffd100Redridge Mountains|r: 1 yours + 3 new, lvl 15-22, 5700 xp", "Scout the Redridge camp",
        "2. |cffffd100Darkshore|r: 3 new, lvl 19-21, 4500 xp", "~6 min by boat" },
        { "The Barrens", "Stormwind City|r:", "Horde Errand" })
    local text = withPlainQuestLinks(table.concat(output, "\n", from))
    local function pos(s) return text:find(s, 1, true) or math.huge end
    if not (pos("Redridge Mountains|r:") < pos("Darkshore|r:") and pos("Darkshore|r:") < pos("Westfall|r:")) then
        failures = failures + 1; print("   !! FAIL: expected Redridge, then Darkshore, then Westfall")
    end
end
-- Debug: explains the zone you're in (Westfall) and the ranking
C_Map.GetBestMapForUnit = function(unit) return ({ player = 1436, party1 = 1433 })[unit] end
ask("zones debug", { "|cffffd100Westfall|r|cffaaaaaa: 15", "counted", "in your log", "too easy (grey)",
    "How these were ranked", "of yours", "away, score" }, { "The Barrens" })
-- "What now" while the map says you're in the best zone (Redridge): no "Best zone" line
do
    local saved = C_Map.GetBestMapForUnit
    C_Map.GetBestMapForUnit = function(unit) return ({ player = 1433 })[unit] end
    ask("what now", "What to do next", { "Best zone" })
    C_Map.GetBestMapForUnit = saved
end
ask("quests here", "Quests you can pick up", { "Thork", "Horde Errand" })

-- Quest picks: XP per minute, and quests whose objectives share a spot
-- (Best quests was written before the Redridge and Darkshore quests had XP.)
local zoneXp = {}
for _, id in ipairs({ 111, 112, 113, 120, 121, 122 }) do zoneXp[id], questXp[id] = questXp[id], nil end
ask("best quests", { "Best XP per minute near you (level 20):", "Patrolling Westfall", "1050 xp", "(talk)",
    "Goretusk Liver Pie", "1200 xp", "(kill 10)", "Westfall Stew", "(loot 6)", "Red Linen Goods", "(loot 4)",
    "in your log", "Rough estimates" })
ask("which quests give the most xp", "Best XP per minute near you")
-- A level-60 quest anyone can take (event / war effort) isn't a pick at level 20
quests[105][5] = 60
ask("best quests", "Goretusk Liver Pie", { "Patrolling Westfall" })
for id, xp in pairs(zoneXp) do questXp[id] = xp end
quests[105][5] = 14
ask("quests near red linen goods", { "Quests with objectives near |cffffd100Red Linen Goods|r:", "Goretusk Liver Pie",
    "1200 xp", "from|r |cffffd100Gryan Stoutmantle", "Westfall Stew" }, { "Patrolling Westfall" })
ask("what else can i do near goretusk liver pie", { "Westfall Stew", "Red Linen Goods", "in your log" })
ask("who gives goretusk liver pie", { "Goretusk Liver Pie|r (level 16, needs 12, 1200 xp)", "Same area:", "Westfall Stew" })
ask("quests near me", "Quests you can pick up")
ask("quests near patrolling westfall", "has nothing to do out in the world")
-- Quests that take you to a zone: Scout Redridge (in your log) and a new quest handed in there
doable[1786] = true
ask("what quests take me to redridge", { "Quests that take you to |cffffd100Redridge Mountains|r (2):",
    "Scout Redridge", "in your log", "The Tome of Divinity", "hand in to |cffffd100Martie Jainrose",
    "from|r |cffffd100Gryan Stoutmantle" }, { "Redridge Goulash", "Blackrock Menace" })
doable[1786] = nil
ask("quests that take me to narnia", "None of your quests")
ask("what quests take me to redridge", { "Coming up:|r ", "Redridge Summons|r|cffaaaaaa (at 21)",
    "Redridge Orders|r|cffaaaaaa (after Lead-in Orders)" }, { "Paladin Summons", "Lead-in Orders|r|cffaaaaaa" })
-- Linen Cloth also drops from Kobold Vermin in Dun Morogh, but the nearest source is Westfall's thugs
ask("what quests take me to dun morogh", "None of your quests", { "Westfall Stew", "Red Linen Goods" })

-- Next town: zones you're not in name their town's flight path, once a flight map has
-- shown its name; "not learned" when AskBot knows your flight paths and it isn't one.
C_TaxiMap = { GetAllTaxiNodes = function()
    return { { name = "Lakeshire, Redridge", position = { x = 0.30, y = 0.60 }, state = 2 } }
end }
GetTaxiMapID = function() return 1433 end
fire("TAXIMAP_OPENED")
do
    local savedKnown = AskBotCharDB.knownTaxi
    AskBotCharDB.knownTaxi = { [4] = true, [14] = true } -- Westfall and Stormwind, not Lakeshire
    ask("where should i go at 18", { "Where to quest at level 18:",
        "Redridge Mountains|r: 1 yours + 2 new", ", FP |cffffd100Lakeshire|r|cffaaaaaa (not learned)" },
        { "Westfall|r, " })
    AskBotCharDB.knownTaxi = savedKnown
end

-- Quest log tidy-up and the hand-in route, with a bigger quest log: 100 (complete, tagged
-- elite), 103 (level 10: grey), 104 (complete: hand in at Martie in Redridge) and 125
-- (complete: hand in on Teldrassil, two boats away).
do
    local savedInfo, savedNum = C_QuestLog.GetInfo, C_QuestLog.GetNumQuestLogEntries
    local log = { { questID = 100, title = "The Defias Brotherhood" }, { questID = 103, title = "Red Linen Goods" },
        { questID = 104, title = "Scout Redridge" }, { questID = 125, title = "Far Errand" } }
    C_QuestLog.GetInfo = function(i) return log[i] end
    C_QuestLog.GetNumQuestLogEntries = function() return #log end
    C_QuestLog.GetQuestTagInfo = function(id) return id == 100 and { tagID = 1, tagName = "Elite" } or nil end
    questLog[104].complete, questLog[125] = true, { complete = true, objectives = {} }

    ask("which quests should i abandon", { "Quest log: 4 of 20. Could drop:", "Grey (little XP): ", "Red Linen Goods",
        "Need a group: ", "The Defias Brotherhood|r|cffaaaaaa (elite)", "Far away: ", "Far Errand|r|cffaaaaaa (Teldrassil" },
        { "Scout Redridge" })
    local from = #output + 1
    ask("hand in route", { "Hand-in route (3 quests, ", "1. |cffffd100Gryan Stoutmantle|r, 68 yds",
        "2. |cffffd100Martie Jainrose|r", "3. |cffffd100Jannok Breezesong|r", "by boat" })
    ask("turn in bounty on murlocs", "Bounty on Murlocs", { "Hand-in route" }) -- still a quest question
    ask("what now", "[+2 more]")

    questLog[104].complete, questLog[125] = false, nil
    C_QuestLog.GetInfo, C_QuestLog.GetNumQuestLogEntries, C_QuestLog.GetQuestTagInfo = savedInfo, savedNum, nil
end
ask("tidy quest log", { "Quest log: 3 of 20. Could drop:", "Grey (little XP): " }, { "Need a group", "Far away" })
ask("zones for level 14", { "Where to quest at level 14:", "Westfall|r: 2 yours + 3 new, lvl 10-18, 6000 xp" },
    { "Too Easy" })
ask("which region should i level in now", { "Where to quest at level 20:", "Redridge Mountains|r: 1 yours + 3 new" })
ask("best place to level", "Where to quest at level 20:")
-- A quest only elites can complete: listed as a group quest, its XP not counted (Redridge's
-- Tharil'zun and Gath'Ilzogg, 2026-12-07). At 5 levels over it, it's soloable and counts again.
do
    local realRank, realObj = NpcDB.rank, quests[113][7]
    NpcDB.rank = function(id) if id == 777 then return 1 end return realRank(id) end
    quests[113][7] = { { { 777 } } }
    ask("where should i level", { "Redridge Mountains|r: 1 yours + 2 new", "(+1 group, not counted)" })
    units.player[4] = 27
    ask("where should i level", "Where to quest at level 27:", { "group, not counted" })
    units.player[4] = 20
    NpcDB.rank, quests[113][7] = realRank, realObj
end
-- Travel to a zone: its flight master, else inn, else a quest giver there
ask("quickest route to redridge", { "Quickest way to |cffffd100Redridge Mountains|r, ",
    "fly Westfall > Redridge Mountains - |cffffd100Ariena Stormfeather" }, { "Where to quest" })
ask("how do i get to darkshore", { "Quickest way to |cffffd100Darkshore|r", "boat" })
ask("route to hand in", "Hand-in route", { "Quickest way" })
ask("how do i get to the defias brotherhood", "Defias Brotherhood", { "Quickest way" })
-- A dungeon by name or short name: the way to its entrance, not an item search.
for _, q in ipairs({ "get to the deadmines", "get to deadmines", "how do i get to vc", "route to the deadmines",
    "getting to the deadmines" }) do
    ask(q, { "Quickest way to |cffffd100The Deadmines|r", "the entrance" }, { "couldn't find" })
end
ask("where should i quest next?", { "Where to quest at level 20:", "Redridge Mountains", "Quests you can pick up",
    "Wanted Poster" })
ask("dungeons", { "Dungeons for level 20:", "The Deadmines|r (17-24)", "[loot]", "entrance Westfall 42.6, 71.8" },
    { "Blackrock Depths" })
ask("dungeons for level 55", "Blackrock Depths|r (52-60)", { "Deadmines" })
for _, q in ipairs({ "what is my next dungeon", "my next dungeon", "next dungeon", "what's my next dungeon" }) do
    ask(q, "Dungeons for level 20:")
end

-- Dungeon prep: the Deadmines' quests for a level 20 warrior. 142 to pick up, 143 after it,
-- 144 at level 22, the warrior quest (objective inside) yes, the paladin one no.
doable[142], doable[146] = true, true
ask("what do i need before deadmines", { "The Deadmines|r (lvl 17-24): entrance 230 yds", "[loot]",
    "Pick up from |cffffd100Ander Germaine|r, ~2 min flying", "Red Silk Bandanas",
    "[20] Warrior Errand", "Later: ", "Underground Assault|r|cffaaaaaa (needs 22)",
    "Not available yet: |cff71d5ff|Haddon:askbot:" }, { "Test of Righteousness", "Bounty on Murlocs" })
ask("vc quests", "The Deadmines|r (lvl 17-24)")
for _, q in ipairs({ "prep for the deadmines", "prep deadmines", "prep vc", "prepare the deadmines" }) do ask(q, "Red Silk Bandanas") end
ask("what do i need before oh brother", { "Red Silk Bandanas" }, { "entrance" }) -- a quest, not the dungeon
doable[142], doable[146] = nil, nil
ask("rares near me", { "Rare mobs nearest you:", "Leprithus|r lvl 19 |cffc0c0c0(rare)", "Foreman Grills", "(rare elite)" })

-- Another continent, two boats: Westfall > Stormwind > Auberdine > Rut'theran
ask("where is jannok breezesong", { "Jannok Breezesong", "boat Stormwind Harbor > Auberdine",
    "boat Auberdine > Rut'theran Village" }, { "other continent" })

faction = "Horde"
ask("skinner please", { "Horde Skinner", "Orc Skinner|r <Skinning Trainer> - Orgrimmar", "zeppelin Grom'gol > Orgrimmar" },
    { "Helene", "other continent" })
-- Same continent, but the zeppelin beats the long ride: Grom'gol > Undercity (Tirisfal far north).
do
    local pos = hbd.GetPlayerWorldPosition
    hbd.GetPlayerWorldPosition = function() return 2310, 2295, 0 end -- at Grom'gol
    local place = { kind = "entrance", name = "Test entrance", spawns = {
        { uiMapId = 1420, x = 62, y = 60, wx = 2620, wy = 30600, inst = 0 } } }
    local r = AskBot.Data.Rank({ place })[1]
    local text = r and AskBot.Data.RouteText(r.steps) or ""
    if not text:find("zeppelin Grom'gol > Undercity", 1, true) then
        failures = failures + 1; print("   !! FAIL: expected the zeppelin on the same continent, got: " .. text)
    end
    -- Close by, it's a straight ride.
    place.spawns[1] = { uiMapId = 1434, x = 40, y = 30, wx = 2400, wy = 2300, inst = 0 }
    r = AskBot.Data.Rank({ place })[1]
    if not (r and #r.steps == 0) then
        failures = failures + 1; print("   !! FAIL: expected a straight ride, got: " .. AskBot.Data.RouteText(r and r.steps))
    end
    hbd.GetPlayerWorldPosition = pos
end
faction = "Alliance"

-- Quest items Questie can't place, modelled as Questie has Trial of the Sea Lion: the objective
-- is the combined pendant (made at a shrine); the two halves are items the quest needs you to
-- bring. Questie links the Endurance half to the wrong lockbox (object 502, Westfall); the
-- community locations in KnownLocations.lua win. You already carry the Agility half.
questLog[124] = { complete = false, objectives = {} }
bags[15883] = 1
do
    local pins = tomtomWaypoints
    ask("[[16] Trial of the Sea Lion (124)]", { "is in progress:",
        "|cff66cc33Got|r |cffffd100Half Pendant of Aquatic Agility",
        "Collect |cffffd100Half Pendant of Aquatic Endurance|r from: |cffffd100Strange Lockbox|r - Darkshore 48.9, 11.3",
        "(community info)", "Then make |cffffd100Pendant of the Sea Lion|r at: |cffffd100Shrine of Remulos",
        "Do: |cffffd100Speak with the spirit" }, { "doesn't know where", "Westfall 17.9", "Westfall 20.0, 20.0" })
    -- The pin goes to the missing half, not the shrine (making the pendant comes later).
    if not (tomtomWaypoints == pins + 1 and lastPinTitle and lastPinTitle:find("Strange Lockbox", 1, true)) then
        failures = failures + 1; print("   !! FAIL: expected the pin on the missing half, got " .. tostring(lastPinTitle))
    end
end
bags[15883] = nil
ask("[[16] Trial of the Sea Lion (124)]", { "Collect |cffffd100Half Pendant of Aquatic Agility|r from: "
    .. "|cffffd100Strange Lockbox (underwater)|r - Westfall 17.9, 33.0" })
faction = "Horde"
ask("[[16] Trial of the Sea Lion (124)]", { "The Barrens 56.7, 8.3", "29.6, 29.5" }, { "Darkshore 48.9" })
faction = "Alliance"
ask("debug quest [[16] Trial of the Sea Lion (124)]", { "Quest 124", "collect item 15885 Pendant of the Sea Lion",
    "0 npcs, 1 objects", "bring item 15882 Half Pendant of Aquatic Endurance", "has a community location",
    "extra: Speak with the spirit, 1 spots" })
questLog[124] = nil
-- Asking about a half directly also uses the community location
ask("where can i get half pendant of aquatic endurance", { "Half Pendant of Aquatic Endurance|r is found in:",
    "Darkshore 48.9, 11.3", "(community info)" })

-- Class quests: a community step and a summoned NPC (Body and Heart), per faction
questLog[6001] = { complete = false, objectives = {} }
ask("[[10] Body and Heart (6001)]", { "Do: |cffffd100Use the Cenarion Moondust at the Moonkin Stone|r - Darkshore 43.5, 46.0",
    "Kill: |cffffd100Lunaclaw (use the moondust at the Moonkin Stone)|r - Darkshore 43.5, 46.0", "(community info)" },
    { "doesn't know where", "Barrens" })
questLog[6001] = nil
-- An item an earlier quest rewarded: who gives it (Symbol of Life)
questLog[1786] = { complete = false, objectives = {} }
ask("[[13] The Tome of Divinity (1786)]", { "Collect |cffffd100Symbol of Life|r from: |cffffd100Ander Germaine",
    "(reward for The Symbol of Life)" }, { "doesn't know where" })
bags[6866] = 1
ask("[[13] The Tome of Divinity (1786)]", { "|cff66cc33Got|r |cffffd100Symbol of Life" })
bags[6866] = nil
questLog[1786] = nil
-- Mobs inside dungeons point at the entrance
ask("where does whitestone oak lumber drop", { "Goblin Woodcarver", "in The Deadmines, entrance Westfall 42.6, 71.8" })
-- Warlock demon: summon it at the city's summoning circle (a Questie object borrowed for the quest)
questLog[1689] = { complete = false, objectives = {} }
ask("[[10] The Binding (1689)]", { "Do: |cffffd100Use the Bloodstone Choker at the summoning circle|r - Stormwind City 25.0, 77.0",
    "Kill: |cffffd100Summoned Voidwalker (at the summoning circle)|r - Stormwind City 25.0, 77.0" }, { "doesn't know where" })
questLog[1689] = nil
-- A turn-in Questie doesn't list
ask("turn in divine grace", { "Divine Grace", "High Priestess Laurena", "Stormwind City 49.5, 44.6" }, { "doesn't know where" })
-- A quest item sold by a vendor
questLog[141] = { complete = false, objectives = {} }
ask("[[12] Thread Run (141)]", { "Collect |cffffd100Coarse Thread|r from: |cffffd100Thread Seller", "(sells it)" })
questLog[141] = nil

-- Quest chains (Questie would say Part 1, Side Errand, After Done and Lead-in can be taken now)
for _, id in ipairs({ 130, 133, 136, 137 }) do doable[id] = true end
ask("what do i need before chain part 3", { "To get ", "Chain Part 3", "first:",
    "1. |cffffd100[14] Chain Part 1|r - pick up from |cffffd100Chain Giver",
    "2. |cffffd100[16] Chain Part 2|r - |cffaaaaaaafter the step above",
    "3. |cffffd100[15] Side Errand|r - pick up from", "Optional lead-in:|r |cffffd100[12] Lead-in" },
    { "Horde Version" })
ask("[[16] Chain Part 2 (131)] prereqs", { "To get ", "1. |cffffd100[14] Chain Part 1|r - pick up" }, { "Side Errand" })
ask("how do i unlock side errand", { "[15] Side Errand|r is ready to pick up from |cffffd100Chain Giver" })
ask("what comes after chain part 1", { "After ", "Chain Part 1", "Chain Part 2|r - |cffaaaaaaopens when you finish it" })
ask("what comes after done earlier", { "After ", "[13] After Done|r - pick up from |cffffd100Chain Giver" })
ask("what do i need before done earlier", "You've already done")
ask("what comes after chain part 3", "Nothing follows")
for _, id in ipairs({ 130, 133, 136, 137 }) do doable[id] = nil end

-- Without Questie: AskBot's own quest check gives the same chain answers.
Questie.started = false
ask("what do i need before chain part 3", { "1. |cffffd100[14] Chain Part 1|r - pick up from |cffffd100Chain Giver",
    "3. |cffffd100[15] Side Errand|r - pick up from" }, { "Horde Version" })
ask("what comes after done earlier", "[13] After Done|r - pick up from |cffffd100Chain Giver")
local Compat = AskBot.Compat
for id, want in pairs({ [130] = true, [131] = false, [132] = false, [135] = false, [136] = true,
    [145] = false, [146] = true }) do
    if Compat.IsDoable(id) ~= want then
        failures = failures + 1; print("   !! FAIL: own IsDoable(" .. id .. ") should be " .. tostring(want))
    end
end
if Compat.QuestXP(109) ~= 850 or Compat.UiMapIdByAreaId(W) ~= 1436 or not Compat.IsTrivial(10) or Compat.IsTrivial(15) then
    failures = failures + 1; print("   !! FAIL: Compat XP, zone map or grey quests")
end
Questie.started = true

-- Gathering
ask("where can i mine copper", { "Copper Vein|r <", "Mining 1|r> - Westfall 40.0, 50.0", "Most nodes:|r Dun Morogh 3",
    "Westfall 2 (" }, { "You need", "Westfall 3" })
if lastPinTitle ~= "Copper Vein" then
    failures = failures + 1; print("   !! FAIL: pin title " .. tostring(lastPinTitle))
end
ask("where can i get copper ore", "Copper Vein|r <")
-- A zone after the node limits it to that zone ("tin loch modan", as typed in-game).
ask("copper dun morogh", { "Copper Vein|r <", "Dun Morogh 10.0, 10.0" }, { "Westfall", "Most nodes", "Sorry" })
ask("copper in westfall", { "Copper Vein|r <", "- Westfall 40.0, 50.0" }, { "Dun Morogh" })
ask("where can i mine tin in redridge", { "Tin Vein|r <", "Redridge Mountains 50.0, 50.0" })
ask("copper ore westfall", "Westfall 40.0, 50.0", { "Dun Morogh" })
ask("tin westfall", "Questie has no |cffffd100Tin Vein|r spawn points in Westfall.", { "Redridge" })
ask("copper nodes", "Copper Vein|r <")
ask("where to mine silver", { "Silver Vein|r <", "You need Mining 75 (you have 70)" })
ask("peacebloom", { "Peacebloom|r <", "Herbalism 1", "You don't have Herbalism." }, { "Most nodes" })
ask("where can i find peacebloom", "Peacebloom|r <")
ask("where should i mine", { "Mining 70: best for skill-ups", "(Silver Vein at 75)", "Tin Vein|r <" }, { "Copper Vein|r <" })
ask("where should i level herbalism", { "You don't have Herbalism yet. Starter nodes:", "Peacebloom|r <" },
    { "You don't have Herbalism.", "zone" })
ask("where are cold iron deposit nodes", { "Cold Iron Deposit|r <Mining> - Redridge" })
ask("where can i get linen cloth", "Linen Cloth", { "Vein", "Peacebloom" })

-- Gear upgrades -----------------------------------------------------------------------------
-- You wear weak legs, an old tunic and a 1H mace; no rings or cloak. Talents: Arms (11/0/0).
-- The quest reward legs aren't in the item cache yet, so the answer waits for the server.
ask("upgrades", { "Checking 1 items" }, { "Upgrades for" })
gear[9001][8] = true
do
    local from = #output + 1
    fire("GET_ITEM_INFO_RECEIVED", 9001, true)
    local text = withPlainQuestLinks(table.concat(output, "\n", from))
    for _, e in ipairs({ "Upgrades for Arms Warrior, level 20:", "Legs: ", "Militia Leggings", "+514%",
        "quest |cffffd100Blackrock Menace|r, from Martie Jainrose (Redridge Mountains",
        "Two-hander: ", "Rockslicer", "(train Two-Handed Axes)", "[weapon master]",
        "Chest: ", "Blackened Defias Armor", "(at 21)", "The Deadmines",
        "Back: ", "Cape of the Brotherhood", "empty slot", "Edwin VanCleef|r |cff66cc3323%",
        "Ring: ", "Silver Ring", "AH ",
        "Best dungeon:|r |cffffd100The Deadmines|r lvl 17-24: 3 upgrades (" }) do
        if not text:find(e, 1, true) then failures = failures + 1; print("   !! FAIL: expected " .. e) end
    end
    for _, r in ipairs({ "Apprentice Wand", "Guessing", "Checking" }) do
        if text:find(r, 1, true) then failures = failures + 1; print("   !! FAIL: did not expect " .. r) end
    end
end
if lastPinTitle ~= "Martie Jainrose (upgrade)" then failures = failures + 1; print("   !! FAIL: pinned " .. tostring(lastPinTitle)) end
ask("upgrades legs", { "(legs)", "Militia Leggings" }, { "Rockslicer", "Silver Ring" })
-- Only gear you can use within two levels: the same chest needing level 23 is left out
gear[10399][5] = 23
ask("upgrades chest", "Upgrades for", { "Blackened Defias Armor" })
gear[10399][5] = 21
-- Dungeon drops only, with the dungeons ranked
ask("what boss drops are good for me?", { "Upgrades from dungeons for Arms Warrior", "Chest: ", "Blackened Defias Armor",
    "Back: ", "Two-hander: ", "By dungeon:", "The Deadmines|r lvl 17-24: 3 upgrades (" },
    { "Silver Ring", "Militia", "Market Tunic", "Sorry" })
ask("upgrades from quests", { "Upgrades from quests for", "Militia Leggings" }, { "Rockslicer", "Silver Ring" })
ask("what does vancleef drop", "Edwin VanCleef", { "Upgrades" })
ask("better weapon", { "Two-hander: ", "Rockslicer" }, { "Militia" })
-- A weapon type: Rockslicer is an axe, not a dagger.
ask("upgrade axes", { "(axes)", "Rockslicer" }, { "Militia" })
ask("upgrade daggers", { "Upgrades for Arms Warrior (daggers)", "Nothing better" }, { "Rockslicer" })
ask("upgrades as tank", { "Upgrades for Protection Warrior" }, { "Guessing" })
talents = { 0, 0, 0 }
ask("what gear should i get", { "Upgrades for Arms Warrior", "Guessing Arms (no talent points spent yet)",
    "/ab upgrades as fury, prot" })
talents = { 11, 0, 0 }
ask("debug item 9001", { "slot legs", "needs level 18", "ITEM_MOD_STRENGTH_SHORT=5", "score for Arms: 8.6" })
ask("nearest weapon master", "Weapon Master", { "Upgrades for" })
ask("nearest weapon master", { "Woo Ping", "(Crossbows, Daggers, Polearms, Staves, Swords, 2H Swords)" }, { "Hanashi" })
ask("what weapon master teaches bow", { "Nearest Weapon Master for Bows:", "Ilyenia Moonfire" }, { "Woo Ping", "Hanashi", "Crossbows" })
ask("where can i learn two handed swords", { "Weapon Master for Two-Handed Swords:", "Woo Ping" }, { "Ilyenia" })
ask("who teaches swords", { "Weapon Master for Swords", "(you already know it)", "Woo Ping" })
ask("where do i train wands", "No one teaches Wands")
ask("weapon master for guns", { "I don't know a Weapon Master friendly to you who teaches Guns",
    "Not known yet: Ember Bladewhisper" })
ask("when do i learn hammer of wrath", nil, { "Weapon Master" })

-- One item against what you wear
local function link(id) return "|cff1eff00|Hitem:" .. id .. "::|h[" .. gear[id][1] .. "]|h|r" end
ask("is " .. link(9001) .. " an upgrade?", { "[Militia Leggings]|h|r (Legs): ", "upgrade|r, +514% over",
    "[Worn Leggings]", "for Arms Warrior." }, { "not an upgrade", "drops from" })
ask("is militia leggings an upgrade", { "(Legs): ", "upgrade|r, +514%" })
ask("is " .. link(9012) .. " better as tank", { "(Weapon): you're wearing it." })
ask(link(9021) .. " upgrade?", { "(Head): ", "upgrade|r for Arms Warrior, fills an empty slot.", "(Plate Mail at 40)" }, { "(at 40)" })
ask("should i use " .. link(9005), "[Apprentice Wand]|h|r: Warriors can't use Wands.")
-- A bare shift-clicked piece of gear: where it comes from, then the verdict
ask(link(872), { "Rockslicer", "  |cff1eff00|Hitem:872::|h[Rockslicer]|h|r (Two-hander): ", "(train Two-Handed Axes)" })
-- "Equip:" bonuses the game's stat list leaves out are read from the tooltip
ask("debug item 9022", { "stats: none reported", "from Equip: lines: SP=7" })
-- Hit and crit come as ratings (10 and 14 to a percent), and count for spells too; attack power against beasts isn't attack power.
do
    gear[9801] = { "Test Trident", "INVTYPE_2HWEAPON", 2, 1, 18, 23, { ITEM_MOD_HIT_RATING_SHORT = 16, ITEM_MOD_CRIT_RATING_SHORT = 7, ITEM_MOD_ATTACK_POWER_VS_BEAST_SHORT = 33 } }
    tooltips[9801] = { "Test Trident", "Equip: +33 Attack Power when fighting Beasts." }
    gear[9802] = { "Test Slayer Ring", "INVTYPE_FINGER", 4, 0, 18, 22, {} }
    tooltips[9802] = { "Test Slayer Ring", "Equip: +20 Attack Power when fighting Undead." }
    gear[9803] = { "Test Ring", "INVTYPE_FINGER", 4, 0, 18, 22, {} }
    tooltips[9803] = { "Test Ring", "Equip: +20 Attack Power." }
    local function near(what, got, want)
        if math.abs((got or -1) - want) > 0.001 then failures = failures + 1; print("   !! FAIL: " .. what .. ": " .. tostring(got) .. ", not " .. want) end
    end
    local G, melee, caster = AskBot.Gear, { HIT = 10, CRIT = 10, AP = 0.5 }, { SPELLHIT = 8, SPELLCRIT = 6, CRIT = 0 }
    near("hit and crit rating", G.Score(link(9801), melee), 21)
    near("hit and crit rating for spells", G.Score(link(9801), caster), 15.8)
    near("attack power against undead", G.Score(link(9802), melee), 0)
    near("attack power", G.Score(link(9803), melee), 10)
    gear[9801], gear[9802], gear[9803] = nil, nil, nil
end
ask("is " .. link(9022) .. " an upgrade as healer", "not an upgrade for Arms Warrior")  -- no healer spec: talents decide
-- "/ab target"
ask("target", "Target something first")

-- Class training ---------------------------------------------------------------------------
-- Ander Germaine's window (Warrior Trainer, NPC 6): two spells learned, two ready at 20, two later
ask("what skills can i learn", { "Open your class trainer once", "Warrior trainer: ", "Ander Germaine" })
local trainerList = {
    { "Arms", nil, "header", true },
    { "Rend", "Rank 3", "available", nil, 20, 1800 },
    { "Hamstring", "Rank 1", "available", nil, 8, 200 },
    { "Rend", "Rank 4", "unavailable", nil, 30, 6000 },
    { "Mocking Blow", "Rank 2", "unavailable", nil, 30, 6000 },
    { "Overpower", "Rank 2", "unavailable", nil, 28, 5000 },
}
local realGuid = UnitGUID
function IsTradeskillTrainer() return false end
function GetNumTrainerServices() return #trainerList end
function GetTrainerServiceInfo(i) local s = trainerList[i]; return s[1], s[2], s[3], s[4] end
function GetTrainerServiceLevelReq(i) return trainerList[i][5] end
function GetTrainerServiceCost(i) return trainerList[i][6] end
function GetTrainerServiceTypeFilter(kind) return kind ~= "used" end
UnitGUID = function(u) if u == "npc" then return "Creature-0-1-1-1-6-0000" end return realGuid(u) end
fire("TRAINER_SHOW")
advance(1)
ask("what skills can i learn right now", { "Ready to train (2): |cffffd100Hamstring|r 1, |cffffd100Rend|r 3", " - 20s",
    "Warrior trainer: |cffffd100Ander Germaine", "Next at level 28:|r |cffffd100Overpower|r 2" }, { "Rank 4", "Mocking" })
-- Hamstring learned: it leaves the list
table.remove(trainerList, 3)
fire("TRAINER_UPDATE")
advance(1)
ask("what can i train", { "Ready to train (1): |cffffd100Rend|r 3", " - 18s" }, { "Hamstring" })
-- A profession or service named means that, not class spells
ask("where can i learn skinning skills", "Skinning trainer", { "Ready to train" })
-- A pet trainer's window isn't recorded
UnitGUID = function(u) if u == "npc" then return "Creature-0-1-1-1-3-0000" end return realGuid(u) end
trainerList = { { "Growl", "Rank 2", "available", nil, 10, 100 } }
fire("TRAINER_SHOW")
advance(1)
ask("spells i can learn", "Ready to train (1): |cffffd100Rend|r 3", { "Growl" })
ask("skills available", "Ready to train (1): |cffffd100Rend|r 3")
ask("available spells", "Ready to train (1): |cffffd100Rend|r 3")
-- Beast Training (the spellbook, no NPC) uses the same window: it isn't read, and class spells stay unlearned
UnitGUID = realGuid
trainerList = { { "Claw", "Rank 2", "available", nil, 1, 4 } }
fire("TRAINER_SHOW")
advance(1)
ask("skills available", { "Ready to train (1): |cffffd100Rend|r 3", "Next at level 28" }, { "Claw" })
-- Forever's rows: name, type, no rank. Each rank of a spell is its own entry (by level), and
-- an old list that stored the type as the rank is dropped.
AskBotCharDB.training.spells["Heroic Strike|unavailable"] = { name = "Heroic Strike", rank = "unavailable", level = 56 }
UnitGUID = function(u) if u == "npc" then return "Creature-0-1-1-1-6-0000" end return realGuid(u) end
trainerList = {
    { "Heroic Strike", "available", nil, nil, 8, 60 },
    { "Hamstring", "available", nil, nil, 8, 100 },
    { "Heroic Strike", "unavailable", nil, nil, 24, 1000 },
    { "Heroic Strike", "unavailable", nil, nil, 56, 42000 },
}
GetTrainerServiceInfo = function(i) local s = trainerList[i]; return s[1], s[2], s[3], s[4] end
fire("TRAINER_SHOW")
advance(1)
ask("what skills can i learn", { "Ready to train (2): |cffffd100Hamstring|r, |cffffd100Heroic Strike|r", " - 1s 60c",
    "Next at level 24:|r |cffffd100Heroic Strike" }, { "Rend", "unavailable", "56" })
-- A weapon master's window (Forever rows: name, type) is remembered account-wide.
UnitGUID = function(u) if u == "npc" then return "Creature-0-1-1-1-260080-0000" end return realGuid(u) end
trainerList = { { "Guns", "available", nil, nil, 1, 1000 }, { "One-Handed Maces", "unavailable", nil, nil, 1, 1000 } }
fire("TRAINER_SHOW")
advance(1)
ask("weapon master for guns", { "Weapon Master for Guns:", "Ember Bladewhisper" }, { "Not known yet" })
ask("nearest weapon master", "Guns, Maces")
-- ...and what it offers your class counts as usable gear, even against Classic's rules.
if not (AskBotDB.classWeapons and AskBotDB.classWeapons.WARRIOR and AskBotDB.classWeapons.WARRIOR.Guns) then
    failures = failures + 1; print("   !! FAIL: weapon master's skills not recorded for the class")
end
do
    gear[9198] = { "Test Wand", "INVTYPE_RANGEDRIGHT", 2, 19, 5, 8, { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 2 }, true }
    local g1, _, _, cannot = AskBot.Gear.Check(9198, "WARRIOR", 20, AskBot.Gear.Skills(), true)
    AskBotDB.classWeapons.WARRIOR.Wands = true
    local g2, _, needs = AskBot.Gear.Check(9198, "WARRIOR", 20, AskBot.Gear.Skills(), true)
    AskBotDB.classWeapons.WARRIOR.Wands = nil
    if g1 or cannot ~= "Wands" or g2 ~= "ranged" or needs ~= "train Wands" then
        failures = failures + 1; print("   !! FAIL: class-learnable weapon check: " .. tostring(g1) .. " " .. tostring(cannot) .. " " .. tostring(g2) .. " " .. tostring(needs))
    end
    gear[9198] = nil
end
UnitGUID = realGuid
GetNumTrainerServices = nil

-- Professions -------------------------------------------------------------------------------
-- Your Tailoring window (75/75): pants are orange, the bag yellow, bolts grey.
for id, name in pairs({ [2996] = "Bolt of Linen Cloth", [4238] = "Linen Bag", [4343] = "Brown Linen Pants",
    [2320] = "Coarse Thread" }) do
    itemCache[id] = name
end
local function il(id) return "|cffffffff|Hitem:" .. id .. "::|h[" .. itemCache[id] .. "]|h|r" end
local tradeSkills = {
    { "Pants", "header" },
    { "Brown Linen Pants", "optimal", 4343, { { 2996, 2 }, { 2320, 1 } } },
    { "Linen Bag", "medium", 4238, { { 2996, 3 }, { 2320, 3 } } },
    { "Bolt of Linen Cloth", "trivial", 2996, { { 2589, 2 } } },
}
function GetTradeSkillLine() return "Tailoring", 75, 75 end
function GetNumTradeSkills() return #tradeSkills end
function GetTradeSkillInfo(i) return tradeSkills[i][1], tradeSkills[i][2] end
function GetTradeSkillItemLink(i) return tradeSkills[i][3] and il(tradeSkills[i][3]) end
function GetTradeSkillNumMade() return 1, 1 end
function GetTradeSkillNumReagents(i) return #(tradeSkills[i][4] or {}) end
function GetTradeSkillReagentInfo(i, j) local r = tradeSkills[i][4][j]; return itemCache[r[1]], "icon", r[2], bags[r[1]] or 0 end
function GetTradeSkillReagentItemLink(i, j) return il(tradeSkills[i][4][j][1]) end
ahPrices[2996], ahAges[2996] = 400, 0
ahPrices[4238], ahAges[4238] = 5000, 0
bags[2996] = 1
ask("mats for linen bag", "Open your profession window once")
-- Another player's profession from a chat link isn't yours (Protect got someone's Enchanting 300).
function IsTradeSkillLinked() return true, "Someone" end
fire("TRADE_SKILL_SHOW")
advance(1)
assert(not (AskBotCharDB.professions and AskBotCharDB.professions.Tailoring), "linked profession not recorded")
IsTradeSkillLinked = nil
fire("TRADE_SKILL_SHOW")
advance(1)
assert(AskBotCharDB.professions.Tailoring, "own profession recorded")
-- What vendors charge: Auctionator's "vendor price" is what a vendor pays you, so AskBot records
-- merchants' prices itself. Before a visit: ~4x what a vendor pays (2c) for an item Questie lists
-- a vendor for; afterwards the merchant's price for one (5 for 50c), token items left out.
do
    local realInfo = C_Item.GetItemInfo
    C_Item.GetItemInfo = function(id)
        if id == 2320 then return "Coarse Thread", il(2320), 1, 5, 0, "Trade Goods", "Cloth", 20, "", 0, 2 end
        return realInfo(id)
    end
    ask("price of " .. il(2320), "vendors sell it for ~8c", { "vendors sell it for 10c" })
    local goods = { { 2320, 50, 5 }, { 2589, 0, 1, true } }
    function GetMerchantNumItems() return #goods end
    function GetMerchantItemID(i) return goods[i][1] end
    function GetMerchantItemInfo(i) local g = goods[i]; return itemCache[g[1]], "icon", g[2], g[3], -1, true, true, g[4] end
    AskBot.Prices.RecordMerchant()
    assert(AskBotDB.vendorPrices[2320] == 10 and AskBotDB.vendorPrices[2589] == nil, "merchant prices recorded")
    ask("price of " .. il(2320), "vendors sell it for 10c", { "~" })
    C_Item.GetItemInfo = realInfo
end
ask("mats for 2 linen bag", { "[Linen Bag]|r x2 (Tailoring):", "  6 |cffffffff[Bolt of Linen Cloth]|r: have 1, buy 5",
    "(AH 4s each)", "  6 |cffffffff[Coarse Thread]|r: buy 6", "(vendor 10c each)", "To buy: 20s 60c",
    "sells for 50s each, so crafting saves 37s 70c each" })
-- A guessed vendor price (4x what vendors pay) gives way to the AH (Frilled Lichen: a Black Market
-- agent "sells" it, guess 1s 20c, AH 35s); a price seen at a merchant still wins.
do
    local realInfo = C_Item.GetItemInfo
    C_Item.GetItemInfo = function(id)
        if id == 2320 then return "Coarse Thread", il(2320), 1, 5, 0, "Trade Goods", "Cloth", 20, "", 0, 2 end
        return realInfo(id)
    end
    local seen = AskBotDB.vendorPrices[2320]
    AskBotDB.vendorPrices[2320] = nil
    ahPrices[2320], ahAges[2320] = 50, 0
    ask("mats for 2 linen bag", { "(AH 50c each)" }, { "(vendor" })
    AskBotDB.vendorPrices[2320] = seen
    ask("mats for 2 linen bag", { "(vendor 10c each)" })
    ahPrices[2320], ahAges[2320] = nil, nil
    C_Item.GetItemInfo = realInfo
end
ask("what do i need to make brown linen pants", { "Brown Linen Pants", "have 1, buy 1" })
-- A recipe shift-clicked from the profession window: mats, cost and profit.
local craftLink = "|cffffd000|Henchant:3755|h[Tailoring: Linen Bag]|h|r"
ask(craftLink, { "[Linen Bag]|r (Tailoring):", "have 1, buy 2", "sells for 50s each, so crafting saves" })
ask(craftLink .. " x2", { "[Linen Bag]|r x2 (Tailoring):", "have 1, buy 5" })
ask(craftLink .. " from scratch", { "buying everything", "[Bolt of Linen Cloth]|r: buy 3" }, { "have 1" })
ask("[Tailoring: Linen Bag]", "[Linen Bag]|r (Tailoring):")
ask("recipe " .. craftLink, { "You already know", "(Tailoring)" })
-- Holding every mat still shows the profit.
bags[2996], bags[2320] = 3, 3
ask(craftLink, { "You have everything for 1. Mats worth 12s 30c each. On the AH it sells for 50s each, so crafting saves 37s 70c each." })
bags[2996], bags[2320] = 1, nil
ask("cost to craft " .. il(4238), { "[Linen Bag]|r", "To buy: ", "sells for 50s each" })
ask("how much does it cost to craft linen bag", { "[Linen Bag]|r", "To buy: " })
-- "from scratch": the bolt in your bags is bought too (3 x 4s + 3 x 10c).
ask("cost to craft " .. il(4238) .. " from scratch", { "buying everything", "[Bolt of Linen Cloth]|r: buy 3", "To buy: 12s 30c" },
    { "have 1" })
ask("mats for 2 linen bag ignoring bags", { "[Linen Bag]|r x2 (Tailoring):", "buy 6", "To buy: 24s 60c" })
ask("how do i level tailoring", { "Tailoring 75/75: cheapest skill-ups", "at your cap", "[Tailoring trainer]",
    "Brown Linen Pants]|r |cffff8040orange|r - mats 7s 90c", "Linen Bag]|r |cffffff00yellow|r - mats 12s 10c", "[list]" },
    { "Bolt of Linen Cloth]|r |c" })
-- A profession link with words around it ("cheapest leveling [Blacksmithing (Apprentice)]")
ask("cheapest leveling |cffffd000|Htrade:Player-1:2018:164|h[Tailoring (Apprentice)]|h|r", "Tailoring 75/75: cheapest skill-ups",
    { "Nearest" })
ask("cheapest tailoring levelling", "Tailoring 75/75: cheapest skill-ups")
ask("cheapest levling |cffffd000|Htrade:Player-1:2018:164|h[Tailoring]|h|r", "Tailoring 75/75: cheapest skill-ups")
ask("lvl tailoring", "Tailoring 75/75: cheapest skill-ups")
ask("plan |cffffd000|Htrade:Player-1:2018:164|h[Tailoring]|h|r", "Tailoring 75/75: cheapest skill-ups")
ask("plan for tailoring", "Tailoring 75/75: cheapest skill-ups")
ask("plans for red linen bag", "Pattern: Red Linen Bag", { "cheapest skill-ups" })
ask("cheapest tailoring", "Tailoring 75/75: cheapest skill-ups")
ask("cheapest way to level tailoring", "Tailoring 75/75: cheapest skill-ups")
-- For profit: the bag sells for 47s 50c after the cut, mats 12s 30c bought; bolts need unpriced cloth.
ask("|cffffd000|Htrade:Player-1:2018:164|h[Tailoring]|h|r for profit", { "Tailoring 75: most profitable crafts",
    "[Linen Bag]|r |cff40ff40+35s 20c|r", "(sells 47s 50c, mats 12s 30c)", "|cffffff00(skill-up)", "[list]",
    "no price for the item or a mat" }, { "cheapest skill-ups", "Bolt of Linen Cloth]|r |c" })
ask("most profitable tailoring", "Tailoring 75: most profitable crafts")
-- AHDB's history: the bag usually sells for 20s, so the 50s listing is a spike. Selling is valued
-- at the lower price (19s after the cut); buying mats still uses the live price.
GetServerTime = os.time
AuctionDB = { PlayerHouse = function() return "Alliance" end,
    Typical = function(_, id, house, days)
        assert(house == "Alliance" and days == 30)
        if id == 4238 then return 2000, 2600, 10 end
        if id == 2589 then return 500, 600, 2 end   -- too few days to trust
        if id == 2996 then return 200, 250, 10 end  -- the bolts are usually 2s: 4s now is a spike
        return 0, 0, 0
    end,
    -- last scan {ts, min, median, listed}: one bag up (one seller sets its price), plenty of cloth
    LastPrice = function(_, id)
        if id == 4238 then return { GetServerTime() - 3600, 5000, 5000, 1 } end
        if id == 2589 then return { GetServerTime() - 3600, 900, 1000, 40 } end
        if id == 2996 then return { GetServerTime() - 5 * 86400, 400, 400, 1 } end   -- too old to count
    end }
ask("tailoring for profit", { "[Linen Bag]|r |cff40ff40+6s 70c|r", "mats 12s 30c)|r |cffff8040only 1 listed|r" },
    { "+35s 20c" })
ask("mats for linen bag", { "sells for 20s each", "(usual price; listed at 50s now)|r |cffff8040only 1 listed|r",
    "(AH 4s each)|r |cffff8040usually 2s|r" }, { "Thread]|r: buy 3 (vendor 10c each)|r |cffff8040" })
ask("price of " .. il(4238), { "AH 50s", "only 1 listed", "usually 20s", "(10 days)" })
ask("price of linen cloth", { "seen today", "40 listed" }, { "usually", "only" })
ask("price of " .. il(2996), "AH 4s", { "listed" })
-- Only today's scans so far (AHDB's Typical has 1 day): the median of the scans' lowest buyouts
-- stands in. The bag's swung 50s -> 20s between scans: valued at 22s and flagged unstable.
do
    local now = GetServerTime()
    local function scans(...)
        local list = {}
        for i, min in ipairs({ ... }) do list[i] = { now - (4 - i) * 1200, min, min, 10 } end
        return list
    end
    AuctionDB = { PlayerHouse = function() return "Alliance" end,
        Typical = function() return 0, 0, 1 end,
        RecentHistory = function(_, id, house)
            assert(house == "Alliance")
            if id == 4238 then return scans(5000, 2000, 2200) end
            if id == 2589 then return scans(900, 880, 850) end
            if id == 2996 then return scans(400, 390) end    -- too few scans to go on
            return {}
        end }
    ask("tailoring for profit", { "[Linen Bag]|r |cff40ff40+8s 60c|r", "|cffff8040price unstable|r" }, { "+35s 20c" })
    ask("mats for linen bag", { "sells for 22s each", "(usual price; listed at 50s now)|r |cffff8040price unstable|r" })
    ask("price of " .. il(4238), { "AH 50s", "price unstable", "usually 22s", "(3 scans)" })
    ask("price of linen cloth", { "usually 8s 80c", "(3 scans)" }, { "unstable" })
    ask("price of " .. il(2996), "AH 4s", { "usually", "unstable" })
end
AuctionDB, GetServerTime = nil, nil
ask("nearest tailoring trainer for levelling up", "Tailoring trainer", { "cheapest skill-ups" })
ask("recipe for red linen bag", { "Pattern: Red Linen Bag", "Thread Seller" })
ask("recipe for linen bag", { "You already know", "(Tailoring)", "[mats]" })
ask("how do i learn flying carpet", "No pattern, plan or recipe item teaches \"flying carpet\"")
ask("mats for flying carpet", "None of your recipes makes \"flying carpet\"")
ask("how do i level mining", "Mining 70: best for skill-ups")
ask("skinning skill ups", "You don't have Skinning")
ask("who teaches skinning", "Helene Peltskinner", { "No pattern" })
ask("debug skills", { "GetSkillLineInfo yes", "Skills seen: Mining 70, Fishing 20", "Recipes read: Tailoring 75/75 (3 recipes)" })
-- Professions this character doesn't have leave the recorded ones, but not when the list can't be read.
do
    local num, info, saved = GetNumSkillLines, GetSkillLineInfo, AskBotCharDB.professions
    local bs, alch, aid = { rank = 300, recipes = {} }, { rank = 225, recipes = {} }, { rank = 93, recipes = {} }
    AskBotCharDB.professions = { Blacksmithing = bs, Alchemy = alch, ["First Aid"] = aid, [""] = { rank = 0, recipes = {} } }
    local lines = { { "Professions", true } } -- the heading is closed
    GetNumSkillLines = function() return #lines end
    GetSkillLineInfo = function(i) return lines[i][1], lines[i][2], nil, lines[i][3] end
    AskBot.DropFormerProfessions()
    assert(AskBotCharDB.professions.Blacksmithing == bs, "an unread list drops nothing")
    lines = { { "Professions", true }, { "Alchemy", false, 225 }, { "Skinning", false, 121 } }
    AskBot.DropFormerProfessions()
    local p = AskBotCharDB.professions
    assert(p.Blacksmithing == nil and p[""] == nil and p.Alchemy == alch and p["First Aid"] == aid, "only what you have stays")
    assert(AskBotCharDB.formerProfessions.Blacksmithing == bs, "kept aside")
    AskBotCharDB.formerProfessions = nil
    GetNumSkillLines, GetSkillLineInfo, AskBotCharDB.professions = num, info, saved
end
-- Without the classic skill list: modern GetProfessions, or an honest "can't read it"
do
    local getInfo, getNum = GetSkillLineInfo, GetNumSkillLines
    GetSkillLineInfo, GetNumSkillLines = nil, nil
    ask("how do i level skinning", "I can't read your Skinning skill here", { "You don't have" })
    function GetProfessions() return 1, nil, nil, nil, nil end
    function GetProfessionInfo(i) return "Skinning", "icon", 60, 75 end
    ask("how do i level skinning", { "Skinning 60: you can skin beasts up to level 16. Most skill-ups from level 12-16:",
        "1. |cffffd100Westfall|r: Coyote - ", "2. |cffffd100Redridge Mountains|r: Black Bear" }, { "Pathstalker", "Elder Wolf" })
    ask("where can i level skinning near me", { "Most skill-ups from level 12-16, nearest first:", "|cffffd100Westfall|r: Coyote - " },
        { "Pathstalker", "Elder Wolf" })
    -- A beast only reaching the range at its top level (8-12 for 12-16), right beside you, isn't
    -- pinned: the pin is the dense group of in-range Coyotes, and the Runt Boar is named last.
    npcs[90001] = { "Runt Boar", nil, 0, nil, { [W] = { { 51, 51 } } }, 8, 12 }
    npcs[90002] = { "Cat", nil, 0, nil, { [W] = { { 52, 52 } } }, 7, 30 } -- a placeholder row: left out
    npcs[90003] = { "Reef Crawler", nil, 0, nil, { [W] = { { 53, 53 } } }, 15, 16 } -- a crab: beast, not skinnable
    AskBotDB.creatureTypes = { [90001] = 1, [90002] = 1, [90003] = 1 }
    ask("how do i level skinning", "|cffffd100Westfall|r: Coyote, Runt Boar - 295 yds")
    -- "here": the zone you're in, beast by beast, highest first; ones only reaching the range last, greyed.
    ask("where can i level skinning here", { "Skinning 60 in |cffffd100Westfall|r: beasts of level 12-16, highest first:",
        "Coyote 14-15", ", 3 here|r - 295 yds", "Runt Boar 8-12", ", 1 here|r - 14 yds" }, { "Black Bear", "Elder Wolf", "Cat", "Crawler" })
    ask("skinning here", "Skinning 60 in |cffffd100Westfall|r")
    ask("skinning in redridge", { "Skinning 60 in |cffffd100Redridge Mountains|r", "Black Bear 15-16" }, { "Coyote" })
    ask("skinning in durotar", "no beasts of level 12-16 in |cffffd100Durotar|r that I know of. Try ")
    npcs[90001], npcs[90002], npcs[90003], AskBotDB.creatureTypes = nil, nil, nil, nil
    GetProfessions, GetProfessionInfo = nil, nil
    GetSkillLineInfo, GetNumSkillLines = getInfo, getNum
end
-- Crafting data: every recipe, known or not, with Forever's colours and trainer costs
for id, name in pairs({ [2302] = "Handstitched Leather Boots", [2303] = "Handstitched Leather Pants",
    [2307] = "Fine Leather Boots", [2309] = "Embossed Leather Boots", [2318] = "Light Leather" }) do
    itemCache[id] = name
end
if AskBot.Crafts.status ~= "ready" then failures = failures + 1; print("   !! FAIL: crafts " .. AskBot.Crafts.status) end
skillLines[#skillLines + 1] = { "Leatherworking", false, 35 }
-- Crafted items: a linked item that only a profession makes says how, not "Questie doesn't know".
do
    local boots = "|cffffffff|Hitem:2302::|h[Handstitched Leather Boots]|h|r"
    ask("where can i get " .. boots, { "Handstitched Leather Boots|r is made with ", "Leatherworking 1|r", "(you have 35)",
        "Leatherworking trainer", "mats" }, { "Questie doesn't know" })
    ask("|cffffffff|Hitem:2307::|h[Fine Leather Boots]|h|r", { "is made with ", "Leatherworking 90|r", "55 to go", "Pattern: Fine Leather Boots" },
        { "Questie doesn't know" })
    local tip = AskBot.Tooltip.SourceLine(2302)
    if not (tip and tip:find("Made with Leatherworking 1", 1, true)) then
        failures = failures + 1; print("   !! FAIL: tooltip crafted line, got " .. tostring(tip))
    end
end
-- Training costs join the ranking (Pants 50c beats Boots 5s).
ask("how do i level leatherworking", { "Leatherworking 35: cheapest skill-ups:",
    "[Handstitched Leather Pants]|r |cffff8040orange|r - mats 10c+ learn: ", "[Leatherworking trainer]", " 50c ", " 5s ",
    "New trainer recipes at 55." }, { "Fine Leather Boots", "Embossed" })
do
    local C = AskBot.Crafts
    local boots, pants, embossed = C.bySpell[2149], C.bySpell[2153], C.bySpell[2161]
    -- Orange only wins when it's no dearer per point: at 42 the Boots are yellow (93%) but free
    -- to train, the orange Pants cost 50s to train (~1s 50c a point over the 33 points left).
    local lw = skillLines[#skillLines]
    lw[3] = 42
    boots.trainCost, pants.trainCost = 0, 5000
    ask("how do i level leatherworking", { "Leatherworking 42: cheapest skill-ups:",
        "[Handstitched Leather Boots]|r |cffffff00yellow|r", " 93%|r - mats 10c+ learn: ", " free ",
        "[Handstitched Leather Pants]|r |cffff8040orange|r - mats 10c+ learn: ", " 50s " }, { "~93%" })
    -- One rank of Forever's Overtime talent: 4% more of the chance (93% -> 97%).
    C_Traits = {
        GetConfigIDByTreeID = function(tree) return tree == 1187 and 7 or nil end,
        GetTreeNodes = function() return { 1 } end,
        GetNodeInfo = function() return { entryIDs = { 11 }, entryIDsWithCommittedRanks = { 11 }, ranksPurchased = 1 } end,
        GetEntryInfo = function() return { definitionID = 21 } end,
        GetDefinitionInfo = function() return { spellID = 1225451 } end,
    }
    AskBot.Crafts.InvalidateTalents()
    ask("how do i level leatherworking", " 97%|r - mats 10c+ learn: ")
    C_Traits = nil
    AskBot.Crafts.InvalidateTalents()
    lw[3] = 35
    -- A plan to your cap: priced Light Leather (1s on the AH), 40 in your bags.
    ahPrices[2318], ahAges[2318] = 100, 0
    bags[2318] = 40
    AskBotCharDB.professions.Leatherworking = { rank = 35, max = 75, recipes = {} }
    ask("how do i level leatherworking", { "Plan to 75", " crafts, ~", "Buy: " })
    -- For profit: Boots a trainer teaches sell for 19s after the cut, mats 2s 10c.
    ahPrices[2302], ahAges[2302] = 2000, 0
    ask("leatherworking for profit", { "Leatherworking 35: most profitable crafts",
        "[Handstitched Leather Boots]|r |cff40ff40+16s 90c|r", "(sells 19s, mats 2s 10c)", "learn: " },
        { "Fine Leather Boots", "Open your Leatherworking trainer" })
    -- Levelling with profit: sales come off each craft's cost, and the plan says what they bring.
    ask("level leatherworking with profit", { "Leatherworking 35/75: cheapest skill-ups", "counting what you can sell them for",
        "[Handstitched Leather Boots]|r |cffff8040orange|r - mats 2s, sells 19s |cff40ff40(+17s)|r",
        "sell what you make for ~" }, { "for profit" })
    ask("|cffffd000|Htrade:Player-1:2018:165|h[Leatherworking]|h|r skill ups profitably", "counting what you can sell them for")
    ask("how do i level leatherworking", "Leatherworking 35/75: cheapest skill-ups", { "counting what", "sells 19s" })
    -- Levelling by vendoring: only what vendors pay counts (Boots 25c, Pants 3s), so the Pants
    -- (mats 3s 90c, free to train here) now beat the Boots (mats 2s) that win on AH prices.
    pants.trainCost = 0
    local itemInfo = C_Item.GetItemInfo
    local vendorPays = { [2302] = 25, [2303] = 300 }
    C_Item.GetItemInfo = function(id)
        if vendorPays[id] then return itemCache[id], nil, 1, 10, 5, "Armor", "Leather", 1, "", 0, vendorPays[id] end
        return itemInfo(id)
    end
    local vendorText = ask("level leatherworking vendor", { "Leatherworking 35/75: cheapest skill-ups",
        "(vendoring what you make; AH mats at their usual price)", "vendors 3s", "vendors 25c",
        "back from vendors, ~", " net", "35-60 |cffffffff[Handstitched Leather Pants]|r x31" },
        { "sells 19s", "sell what you make for" })
    if not (vendorText:find("Pants]", 1, true) < vendorText:find("Boots]", 1, true)) then
        failures = failures + 1; print("   !! FAIL: vendoring should rank the Pants first")
    end
    ask("how do i level leatherworking and vendor everything", "(vendoring what you make")
    ask("leveling [leatherworking] ah", "(counting what you can sell them for)", { "vendoring what you make" })
    ask("level leatherworking and sell on the ah", "(counting what you can sell them for)")
    ask("leatherworking ah", nil, { "cheapest skill-ups" })
    -- With AHDB history, AH mats count at their usual price (Light Leather 2s, not 1s today).
    AuctionDB = { PlayerHouse = function() return "Alliance" end,
        Typical = function(_, id) if id == 2318 then return 200, 250, 5 end return 0, 0, 0 end }
    ask("level leatherworking vendor", "[Handstitched Leather Boots]|r |cffff8040orange|r - mats 3s 90c, vendors 25c")
    ask("level leatherworking with profit", "[Handstitched Leather Boots]|r |cffff8040orange|r - mats 2s, sells")
    AuctionDB = nil
    ask("leatherworking vendor", nil, { "cheapest skill-ups" })
    C_Item.GetItemInfo = itemInfo
    pants.trainCost = 5000
    -- Embossed Leather Boots with no trainer and no recipe item (some Forever recipes): left out
    -- of profit and skill-ups even when you could make them.
    ahPrices[2309], ahAges[2309] = 9000, 0
    lw[3] = 60
    ask("leatherworking for profit", "[Embossed Leather Boots]")
    embossed.trainCost = nil
    ask("leatherworking for profit", "Handstitched Leather Boots", { "Embossed" })
    ask("how do i level leatherworking", "Leatherworking 60/75: cheapest skill-ups", { "Embossed" })
    ask("recipe for embossed leather boots", "no trainer or recipe item for it is known")
    embossed.trainCost = 300
    -- A specialisation you don't have (Elemental Leatherworking): left out, and the recipe says so.
    embossed.spec = 10658
    local savedIsPlayerSpell = IsPlayerSpell
    IsPlayerSpell = function() return false end
    ask("leatherworking for profit", "Handstitched Leather Boots", { "Embossed" })
    ask("recipe for embossed leather boots", "Needs ")
    IsPlayerSpell = function(id) return id == 10658 end
    ask("leatherworking for profit", "[Embossed Leather Boots]")
    IsPlayerSpell, embossed.spec = savedIsPlayerSpell, nil
    lw[3] = 35
    ahPrices[2302], ahPrices[2309] = nil, nil
    -- More than the plan uses: the rest is worth selling (1s less the 5% cut each).
    bags[2318] = 200
    ask("how do i level leatherworking", { "Not needed, sell for ~27s 55c:", "29 |cffffffff[Light Leather]" }, { "Buy: 1" })
    AskBotCharDB.professions.Leatherworking = nil
    bags[2318] = nil
end
ask("recipe for fine leather boots", { "[Fine Leather Boots]|r (Leatherworking 90): learn it from",
    "Pattern: Fine Leather Boots", "Thread Seller" })
ask("how do i learn handstitched leather pants", "(Leatherworking 30): taught by trainers for 50s. |cff40ff40You can learn it now (35).")
-- "when can I learn [item]": the skill it needs and how far you are.
ask("when can i learn " .. il(2309), { "[Embossed Leather Boots]|r (Leatherworking 55): taught by trainers for 3s. You're at 35: 20 to go.",
    "[Leatherworking trainer]" })
ask("when can i learn fine leather boots", { "(Leatherworking 90): learn it from", "You're at 35: 55 to go." })
ask("mats for 2 fine leather boots", { "[Fine Leather Boots]|r x2 (Leatherworking):", "10 |cffffffff[Light Leather]|r: buy 10",
    "You don't know it yet (Leatherworking 90), learn: " })
ask("cost to craft " .. il(2307) .. " from scratch", { "[Fine Leather Boots]|r (Leatherworking):", "buying everything",
    "You don't know it yet" })
table.remove(skillLines)
-- The real baked data (ForeverRecipes): Forever's numbers, not Classic's.
do
    local C = AskBot.Crafts
    local fixture = { bySpell = C.bySpell, byProf = C.byProf, list = C.list, byItem = C.byItem, version = C.version }
    C.Build(realRecipeData)
    local function check(ok, what) if not ok then failures = failures + 1; print("   !! FAIL: real recipe data: " .. what) end end
    check(C.status == "ready" and #C.list > 2000, "status " .. C.status .. ", " .. #C.list .. " recipes")
    local coarse = C.bySpell[3326]   -- Coarse Grinding Stone: green at 70 on Forever (Classic: 75)
    check(coarse and coarse.prof == "Blacksmithing" and coarse.green == 70 and coarse.trainCost == 250, "Coarse Grinding Stone")
    local heavy = C.bySpell[3337]    -- Heavy Grinding Stone: learnt at 100 on Forever (Classic: 125)
    check(heavy and heavy.learn == 100, "Heavy Grinding Stone")
    local boots = C.bySpell[1252232] -- Sterling Silver Boots: Forever plans, no trainer
    check(boots and boots.recipe == 251335 and boots.trainCost == nil and #boots.reagents == 4, "Sterling Silver Boots")
    check(C.bySpell[10630] and C.bySpell[10630].spec == 10658, "Gauntlets of the Sea specialisation")
    C.bySpell, C.byProf, C.list, C.byItem, C.version = fixture.bySpell, fixture.byProf, fixture.list, fixture.byItem, fixture.version
end

-- Beasts you meet: the game says "Coyote" isn't one here, and "Grey Thing" is
do
    local saved = { UnitExists, UnitGUID, UnitIsPlayer, UnitCreatureType }
    local targetGuid, targetType
    UnitExists = function(u) if u == "target" then return targetGuid ~= nil end return saved[1](u) end
    UnitGUID = function(u) if u == "target" then return targetGuid end return saved[2](u) end
    UnitIsPlayer = function() return false end
    UnitCreatureType = function() return targetType end
    targetGuid, targetType = "Creature-0-1-0-1-31-0000AAAA", "Humanoid"
    fire("PLAYER_TARGET_CHANGED")
    targetGuid, targetType = "Creature-0-1-0-1-35-0000BBBB", "Beast"
    fire("PLAYER_TARGET_CHANGED")
    targetGuid = nil
    skillLines[#skillLines + 1] = { "Skinning", false, 60 }
    ask("how do i level skinning", { "|cffffd100Westfall|r: Grey Thing" }, { "Coyote" })
    table.remove(skillLines)
    UnitExists, UnitGUID, UnitIsPlayer, UnitCreatureType = saved[1], saved[2], saved[3], saved[4]
    AskBotDB.creatureTypes = nil
end

-- The modern profession API (no classic trade skill functions): a Cooking window
do
    local classic = { GetTradeSkillLine, GetNumTradeSkills, GetTradeSkillInfo }
    GetTradeSkillLine, GetNumTradeSkills, GetTradeSkillInfo = nil, nil, nil
    itemCache[2680] = "Spiced Wolf Meat"; itemCache[2672] = "Stringy Wolf Meat"
    C_TradeSkillUI = {
        GetBaseProfessionInfo = function() return { professionName = "Cooking", skillLevel = 40, maxSkillLevel = 75 } end,
        GetAllRecipeIDs = function() return { 2538, 2539 } end,
        GetRecipeInfo = function(id)
            if id == 2538 then return { name = "Spiced Wolf Meat", learned = true, relativeDifficulty = 0 } end
            return { name = "Unlearned Stew", learned = false, relativeDifficulty = 0 }
        end,
        GetRecipeSchematic = function(id)
            return { outputItemID = 2680, quantityMin = 1,
                reagentSlotSchematics = { { reagents = { { itemID = 2672 } }, quantityRequired = 1 } } }
        end,
    }
    fire("TRADE_SKILL_LIST_UPDATE")
    advance(1)
    ask("how do i level cooking", { "Cooking 40/75: cheapest skill-ups", "[Spiced Wolf Meat]|r |cffff8040orange" },
        { "Unlearned Stew" })
    ask("mats for spiced wolf meat", { "[Spiced Wolf Meat]|r (Cooking):", "1 |cffffffff[Stringy Wolf Meat]|r: buy 1" })
    GetTradeSkillLine, GetNumTradeSkills, GetTradeSkillInfo = classic[1], classic[2], classic[3]
    C_TradeSkillUI = nil
end

-- Rare alerts: Foreman Grills (rare elite, Westfall, level 21) drops a belt; your waist is empty
do
    local from = #output + 1
    fire("ZONE_CHANGED_NEW_AREA")
    advance(1)
    advance(2)
    local text = withPlainQuestLinks(table.concat(output, "\n", from))
    for _, e in ipairs({ "Rare here: |cffffd100Foreman Grills|r (21 elite) can drop", "[Grills' Girdle]",
        "for your empty waist slot", "[pin]" }) do
        if not text:find(e, 1, true) and not text:find(e:gsub("%[pin%]", "|Haddon:askbot:"), 1, true) then
            failures = failures + 1; print("   !! FAIL: expected " .. e)
        end
    end
    from = #output + 1
    fire("ZONE_CHANGED_NEW_AREA")
    advance(1)
    advance(2)
    if #output >= from then failures = failures + 1; print("   !! FAIL: rare alert repeated") end
    AskBot.SetOption("rareAlerts", false)
end

-- Travel and map ---------------------------------------------------------------------------
-- History: /ab again and /ab history
ask("closest inn", "Innkeeper Heather")
ask("again", { "Again: closest inn", "Innkeeper Heather" })
ask("history", { "Recent questions: ", "[closest inn]" }, { "[again]" })
-- Every skinning trainer on the map
ask("show all skinning trainers", { "Nearest Skinning trainer", "Put 2 icons on your map" })
if hbd.worldIcons ~= 2 then failures = failures + 1; print("   !! FAIL: world icons " .. hbd.worldIcons) end
ask("clear", "Pin cleared")
if hbd.worldIcons ~= 0 then failures = failures + 1; print("   !! FAIL: icons not cleared") end
ask("show all flying carpets", "Sorry", { "Nothing to put on the map" })

-- Hearthstone: learned by using it (you arrive in Auberdine), then used for travel times
do
    local hearthCd = { 0, 0 }
    function GetBindLocation() return "Auberdine" end
    function GetItemCooldown() return hearthCd[1], hearthCd[2] end
    bags[6948] = 1
    ask("hearth", "Your hearthstone is set to |cffffd100Auberdine|r. Use it once")
    local pos, best = hbd.GetPlayerWorldPosition, C_Map.GetBestMapForUnit
    hbd.GetPlayerWorldPosition = function() return 3370, 440, 1 end           -- Darkshore 37, 44
    C_Map.GetBestMapForUnit = function() return 1439 end
    fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-1", 8690)
    advance(1)
    advance(2)
    hbd.GetPlayerWorldPosition, C_Map.GetBestMapForUnit = pos, best
    ask("hearth", { "Hearthstone: |cffffd100Auberdine|r (Darkshore), |cff40ff40ready|r", "[pin]" })
    ask("where is auberdine quester", "hearth to Auberdine", { "boat" })
    hearthCd[1], hearthCd[2] = now, 3600                                        -- just used
    ask("hearth", "ready in 60 min")
    ask("where is auberdine quester", "boat", { "hearth to" })
    bags[6948], AskBotCharDB.bind, GetBindLocation, GetItemCooldown = nil, nil, nil, nil
end

-- More Questie data ------------------------------------------------------------------------
-- Reputation: Stormwind quests in your log, to pick up, and for later
ask("quests for stormwind rep", { "Stormwind|r: 4 quests give reputation.", "In your log: ", "The Defias Brotherhood|r |cff66cc33+75",
    "Gryan Stoutmantle|r", "Patrolling Westfall|r |cff66cc33+250", "Westfall Stew|r |cff66cc33+150",
    "Later: ", "Too Hard|r |cff66cc33+500|r|cffaaaaaa (needs 28)" })
ask("sw rep quests", "Stormwind|r: 4 quests give reputation")
ask("how do i get rep with timbuktu", "I don't know a faction called \"timbuktu\"")
-- Items that start quests: the item answer says so, and "quest starters" lists them
itemCache[9030] = "Strange Note"
ask("where can i get strange note", { "Defias Thug", "Starts quest ", "[The Defias Note]", "right-click it to begin" })
ask("quest starters", { "Items that start quests at your level, nearest first:", "[Strange Note]|r > ", "The Defias Note",
    "from |cffffd100Defias Thug|r (Westfall" }, { "In your bags" })
C_Container = { GetContainerNumSlots = function(bag) return bag == 0 and 1 or 0 end,
    GetContainerItemID = function() return 9030 end }
ask("quest starters", "In your bags (right-click to start): ", { "nearest first" })
-- "anything in my bags an upgrade?": leggings beat the worn ones; a wand and a note don't count
local bagItems = { 9005, 9001, 9030, 9010 }
C_Container = { GetContainerNumSlots = function(bag) return bag == 0 and #bagItems or 0 end,
    GetContainerItemID = function(_, slot) return bagItems[slot] end }
ask("anything in my bag an upgrade", { "Upgrades in your bags for Arms Warrior:", "[Militia Leggings]|h|r (Legs): +514% over",
    "[Worn Leggings]" }, { "Apprentice Wand", "Strange Note", "Sorry" })
-- No talents yet: say the spec is a guess
local savedTalents = talents
talents = { 0, 0, 0 }
ask("anything in my bag an upgrade", "Upgrades in your bags for Warrior (no talents yet, scored as Arms):")
ask("is militia leggings an upgrade", "for Warrior (no talents yet, scored as Arms).")
talents = { 6, 4, 0 }
ask("bag upgrades", "for Warrior (talents unclear, scored as Arms)")
ask("bag upgrades as fury", "Upgrades in your bags for Fury Warrior:")
talents = savedTalents
-- Armour-only boots: a tiny score, but more than twice as good
equipped[8] = 9014
bagItems = { 9015 }
ask("anything in my bag an upgrade", { "[Flimsy Chain Boots]", "(Feet): +113% over", "[Ragged Leather Boots]" })
-- Level 5: the game reports no talent trees yet
local realTabs, realLevel = GetNumTalentTabs, units.player[4]
GetNumTalentTabs, units.player[4] = function() return 0 end, 5
ask("anything in my bag an upgrade", "for Warrior (no talents yet, scored as Arms)", { "spec unknown" })
GetNumTalentTabs, units.player[4] = realTabs, realLevel
equipped[8] = nil
bagItems = { 9005, 9030 }
ask("any upgrades in my bags?", "Nothing in your bags beats what you wear for Arms Warrior")
bagItems = { 9030 }
ask("is anything in my inventory better", "There's no gear in your bags.")
-- Selling junk at a merchant: 13 grey items (12 sell, then a [sell] link for the last), a wand a
-- warrior can't use (AH barely more: vendor it), an outgrown tunic, a tunic better sold on the AH,
-- a green wand with no AH price (kept), and gear you'd still use (kept quietly).
do
    gear[9016] = { "Frayed Tunic", "INVTYPE_CHEST", 4, 3, 5, 8, { ITEM_MOD_STAMINA_SHORT = 1 }, true }
    gear[9017] = { "Fine Tunic", "INVTYPE_CHEST", 4, 3, 5, 8, { ITEM_MOD_STAMINA_SHORT = 1 }, true }
    gear[9018] = { "Cracked Wand", "INVTYPE_RANGEDRIGHT", 2, 19, 5, 8, { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 2 }, true }
    -- The Mining Pick is a low white one-hander, but a profession tool: never sold.
    gear[2901] = { "Mining Pick", "INVTYPE_WEAPON", 2, 0, 0, 4, { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 1 }, true }
    -- Worse than the worn leggings for Arms (your spec), better for Protection: off-spec, kept.
    gear[9019] = { "Bulky Leggings", "INVTYPE_LEGS", 4, 3, 5, 8, { ITEM_MOD_STAMINA_SHORT = 3 }, true }
    for _, id in ipairs({ 9016, 9017, 9018, 2901, 9019 }) do itemCache[id] = gear[id][1] end
    itemCache[9190] = "Broken Fang"
    -- id -> { quality, vendor price }
    local junkInfo = { [9190] = { 0, 50 }, [9005] = { 2, 100 }, [9016] = { 1, 30 }, [9017] = { 2, 40 },
        [9018] = { 2, 60 }, [9001] = { 2, 500 }, [2901] = { 1, 2 }, [9019] = { 1, 20 } }
    local realInfo = C_Item.GetItemInfo
    C_Item.GetItemInfo = function(id)
        local n = tonumber(id) or tonumber(tostring(id):match("item:(%d+)"))
        local j = junkInfo[n]
        if not j then return realInfo(id) end
        local name, link, _, ilvl, req = realInfo(id)
        name = name or itemCache[n]
        link = link or ("|cff9d9d9d|Hitem:" .. n .. "::|h[" .. name .. "]|h|r")
        return name, link, j[1], ilvl or 1, req or 0, nil, nil, nil, nil, nil, j[2], gear[n] and gear[n][3] or 15
    end
    ahPrices[9005], ahAges[9005] = 120, 0     -- 114 after the cut: not worth listing
    ahPrices[9017], ahAges[9017] = 5000, 0    -- 47s 50c after the cut vs 40c: list it
    local slots = {}
    for i = 1, 13 do slots[i] = 9190 end
    for _, id in ipairs({ 9005, 9016, 9017, 9018, 9001, 2901, 9019 }) do slots[#slots + 1] = id end
    local soldIds = {}
    C_Container = { GetContainerNumSlots = function(bag) return bag == 0 and #slots or 0 end,
        GetContainerItemID = function(_, slot) return slots[slot] end,
        GetContainerItemInfo = function(_, slot) return slots[slot] and { stackCount = 1, isLocked = false } end,
        UseContainerItem = function(_, slot) soldIds[#soldIds + 1] = slots[slot]; slots[slot] = false end }
    MerchantFrame = { IsShown = function() return true end }
    -- The welcome line came once, a few seconds after the index was ready.
    local all = table.concat(output, "\n")
    local _, welcomes = all:gsub("Junk selling at merchants is available but off", "")
    if welcomes ~= 1 or not all:find("/ab help", 1, true) or not all:find("/ab options", 1, true) or not AskBotDB.welcomed then
        failures = failures + 1; print("   !! FAIL: welcome line (" .. welcomes .. ")")
    end
    -- A fresh install sells nothing until junk selling is switched on.
    fire("MERCHANT_SHOW")
    advance(1)
    if #soldIds ~= 0 then failures = failures + 1; print("   !! FAIL: fresh install sold " .. #soldIds .. " items") end
    -- The tests below are from when junk selling was on, for gear too.
    AskBotDB.autoVendor, AskBotDB.junkGear = true, true
    local from = #output + 1
    print("\n> MERCHANT_SHOW")
    fire("MERCHANT_SHOW")
    advance(1)
    local text = table.concat(output, "\n", from)
    for _, e in ipairs({ "Sold 12 junk items for 6s: ", "Broken Fang]|h|r x12", "3 more for 1s 80c", "Better on the AH: ", "Fine Tunic",
        "~47s 50c", "(vendor 40c)", "Kept, no AH price yet:", "Cracked Wand" }) do
        if not text:find(e, 1, true) then failures = failures + 1; print("   !! FAIL: expected " .. e) end
    end
    -- The first sale ever names the setting and the buyback; only once.
    if not text:find("Sell junk at merchants", 1, true) or not text:find("Buyback", 1, true) or not AskBotDB.soldOnce then
        failures = failures + 1; print("   !! FAIL: first-sale line")
    end
    if #soldIds ~= 12 then failures = failures + 1; print("   !! FAIL: sold " .. #soldIds .. ", expected 12") end
    for _, id in ipairs(soldIds) do
        if id ~= 9190 then failures = failures + 1; print("   !! FAIL: sold " .. tostring(id) .. " in the first 12") end
    end
    -- Click [sell]: the grey, the wand and the outgrown tunic go; the leggings never do.
    local sellLink
    for i = from, #output do sellLink = output[i]:match("|H(addon:askbot:%d+)|h%[sell%]") or sellLink end
    print("\n> click [sell]")
    local clickFrom = #output + 1
    linkCallback(nil, sellLink)
    advance(2)
    local clickText = table.concat(output, "\n", clickFrom)
    print(clickText)
    if clickText:find("Buyback", 1, true) then failures = failures + 1; print("   !! FAIL: first-sale line repeated") end
    for _, e in ipairs({ "Sold 3 junk items for 1s 80c: ", "Broken Fang]", "Frayed Tunic]" }) do
        if not clickText:find(e, 1, true) then failures = failures + 1; print("   !! FAIL: expected " .. e) end
    end
    local sold = {}
    for _, id in ipairs(soldIds) do sold[id] = (sold[id] or 0) + 1 end
    if sold[9190] ~= 13 or sold[9005] ~= 1 or sold[9016] ~= 1 or sold[9017] or sold[9018] or sold[9001] or sold[2901] or sold[9019] then
        failures = failures + 1; print("   !! FAIL: [sell] sold the wrong items")
    end
    -- Soulbound: the AH can't take it, so the unpriced green wand sells after all.
    slots = { 9018 }
    soldIds = {}
    C_Container.GetContainerItemInfo = function(_, slot) return slots[slot] and { stackCount = 1, isLocked = false, isBound = true } end
    fire("MERCHANT_SHOW")
    advance(1)
    if soldIds[1] ~= 9018 then failures = failures + 1; print("   !! FAIL: soulbound unpriced green not sold") end
    C_Container.GetContainerItemInfo = function(_, slot) return slots[slot] and { stackCount = 1, isLocked = false } end
    -- Random suffix gear: priced as its own suffix (AHDB "itemID:bonusIDs"), not every suffix of the
    -- item. The tunic's suffix goes for 45c (42c after the cut, vs 40c at the vendor): sell it, though
    -- the item across all suffixes is worth 50s.
    slots, soldIds = { 9017 }, {}
    C_Container.GetContainerItemLink = function(_, slot)
        return slots[slot] and "|cff1eff00|Hitem:9017::::::::20:::1:12721:::|h[Fine Tunic of Strength]|h|r"
    end
    local realServerTime = GetServerTime
    GetServerTime = function() return 1800000000 end
    AuctionDB = { PlayerHouse = function() return "Alliance" end,
        SuffixKey = function(_, link) return link and link:find("12721") and "9017:12721" or nil end,
        LastPrice = function(_, key) if key == "9017:12721" then return { 1800000000 - 3600, 45, 45, 1 } end end,
        Typical = function() return nil end, RecentHistory = function() return {} end }
    fire("MERCHANT_SHOW")
    advance(1)
    if soldIds[1] ~= 9017 then failures = failures + 1; print("   !! FAIL: random suffix tunic priced as any suffix, not sold") end
    -- Its suffix worth listing: kept, and named with its suffix.
    AuctionDB.LastPrice = function(_, key) if key == "9017:12721" then return { 1800000000 - 3600, 3000, 3000, 4 } end end
    slots, soldIds = { 9017 }, {}
    local from2 = #output + 1
    fire("MERCHANT_SHOW")
    advance(1)
    local text2 = table.concat(output, "\n", from2)
    if soldIds[1] or not text2:find("Fine Tunic of Strength]|h|r ~28s 50c", 1, true) then
        failures = failures + 1; print("   !! FAIL: random suffix tunic worth listing not kept with its suffix")
    end
    -- One cheap listing today (45c) but a 20s typical price: kept at the typical price, not vendored.
    AuctionDB.LastPrice = function(_, key) if key == "9017:12721" then return { 1800000000 - 3600, 45, 2000, 9 } end end
    AuctionDB.Typical = function(_, key) if key == "9017:12721" then return 2000, 2500, 12 end end
    slots, soldIds = { 9017 }, {}
    local from3 = #output + 1
    fire("MERCHANT_SHOW")
    advance(1)
    local text3 = table.concat(output, "\n", from3)
    if soldIds[1] or not text3:find("Fine Tunic of Strength]|h|r ~19s", 1, true) then
        failures = failures + 1; print("   !! FAIL: a dip in today's lowest price got the tunic vendored")
    end
    AuctionDB, GetServerTime, C_Container.GetContainerItemLink = nil, realServerTime, nil
    -- Food: Haunch of Meat (level 5) sells at 20; a level-15 snack doesn't yet; a level-3 potion
    -- never does (food and drink only). A grey worth 1s 31c on the AH vs 15c at the vendor stays.
    itemCache[9191], itemCache[9192], itemCache[9195], itemCache[9196] = "Haunch of Meat", "Hearty Snack",
        "Lesser Healing Potion", "Odd Trinket"
    junkInfo[9191], junkInfo[9192], junkInfo[9195], junkInfo[9196] = { 1, 12 }, { 1, 25 }, { 1, 100 }, { 0, 15 }
    ahPrices[9196], ahAges[9196] = 138, 0
    local consumableReq = { [9191] = 5, [9192] = 15, [9195] = 3 }
    local consumableSub = { [9191] = 5, [9192] = 5, [9195] = 1 }
    local withJunk = C_Item.GetItemInfo
    C_Item.GetItemInfo = function(id)
        local n = tonumber(id) or tonumber(tostring(id):match("item:(%d+)"))
        if consumableReq[n] then
            return itemCache[n], "|cffffffff|Hitem:" .. n .. "::|h[" .. itemCache[n] .. "]|h|r", 1, 5, consumableReq[n],
                nil, nil, nil, "", nil, junkInfo[n][2], 0, consumableSub[n]
        end
        return withJunk(id)
    end
    slots, soldIds = { 9191, 9192, 9195, 9196 }, {}
    local junkFrom = #output + 1
    fire("MERCHANT_SHOW")
    advance(1)
    if not table.concat(output, "\n", junkFrom):find("Odd Trinket", 1, true) then
        failures = failures + 1; print("   !! FAIL: cheap grey worth 9x on the AH not listed")
    end
    if soldIds[1] ~= 9191 or soldIds[2] then failures = failures + 1; print("   !! FAIL: food: sold " .. table.concat(soldIds, ",")) end
    AskBotDB.junkFood = false
    slots, soldIds = { 9191 }, {}
    fire("MERCHANT_SHOW")
    advance(1)
    if soldIds[1] then failures = failures + 1; print("   !! FAIL: junkFood off: sold low food") end
    AskBotDB.junkFood = true
    -- A hunter keeps meat for the pet (outgrown or not); the grey fang still sells.
    local wasClass = { units.player[2], units.player[3] }
    units.player[2], units.player[3] = "Hunter", "HUNTER"
    slots, soldIds = { 9191, 9190 }, {}
    fire("MERCHANT_SHOW")
    advance(1)
    if soldIds[1] ~= 9190 or soldIds[2] then failures = failures + 1; print("   !! FAIL: hunter meat: sold " .. table.concat(soldIds, ",")) end
    units.player[2], units.player[3] = wasClass[1], wasClass[2]
    C_Item.GetItemInfo = withJunk
    -- Sword and shield vs a two-hander: the shield's armour doesn't count for Arms, so the
    -- two-handed damage upgrade is kept (it lost to the shield's armour before).
    gear[9193] = { "Test Shield", "INVTYPE_SHIELD", 4, 6, 10, 15, { RESISTANCE0_NAME = 400, ITEM_MOD_STRENGTH_SHORT = 2, ITEM_MOD_STAMINA_SHORT = 3 }, true }
    gear[9194] = { "Test Greataxe", "INVTYPE_2HWEAPON", 2, 1, 5, 10, { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 6, ITEM_MOD_STRENGTH_SHORT = 3, ITEM_MOD_STAMINA_SHORT = 4 }, true }
    itemCache[9193], itemCache[9194] = "Test Shield", "Test Greataxe"
    junkInfo[9194] = { 2, 100 }
    equipped[17] = 9193
    slots, soldIds = { 9194 }, {}
    C_Container.GetContainerItemInfo = function(_, slot) return slots[slot] and { stackCount = 1, isLocked = false, isBound = true } end
    fire("MERCHANT_SHOW")
    advance(1)
    if soldIds[1] then failures = failures + 1; print("   !! FAIL: sold the two-handed upgrade") end
    equipped[17] = nil
    -- "Keep gear for other specs" off: leggings only Protection wants are sold.
    AskBotDB.junkOffSpec = false
    slots, soldIds = { 9019 }, {}
    fire("MERCHANT_SHOW")
    advance(1)
    if soldIds[1] ~= 9019 then failures = failures + 1; print("   !! FAIL: off-spec leggings kept with the setting off") end
    AskBotDB.junkOffSpec = nil
    -- What gets sold, by kind: greys, low food, gear (off for new installs).
    AskBotDB.junkGear = false
    slots, soldIds = { 9190, 9016 }, {}
    fire("MERCHANT_SHOW")
    advance(1)
    if soldIds[1] ~= 9190 or soldIds[2] then failures = failures + 1; print("   !! FAIL: junkGear off: sold " .. table.concat(soldIds, ",")) end
    AskBotDB.junkGrey, AskBotDB.junkGear = false, true
    slots, soldIds = { 9190, 9016 }, {}
    fire("MERCHANT_SHOW")
    advance(1)
    if soldIds[1] ~= 9016 or soldIds[2] then failures = failures + 1; print("   !! FAIL: junkGrey off: sold " .. table.concat(soldIds, ",")) end
    AskBotDB.junkGrey = true
    -- Utility gear is never sold, whatever the settings: no stats for any spec (a charm), a "Use:"
    -- line (an outgrown rocket vest), or an "Equip:" effect that isn't for fighting (an outgrown
    -- fishing vest: armour scores for every spec, so only its Fishing line keeps it). All three
    -- listed as kept. A Use: item that's an upgrade anyway (the helm) was never junk: not listed.
    gear[9198] = { "Odd Charm", "INVTYPE_TRINKET", 4, 0, 1, 5, {}, true }
    gear[9199] = { "Rocket Helm", "INVTYPE_HEAD", 4, 1, 1, 5, { RESISTANCE0_NAME = 20 }, true }
    gear[9186] = { "Rocket Vest", "INVTYPE_CHEST", 4, 3, 5, 8, { ITEM_MOD_STAMINA_SHORT = 1 }, true }
    gear[9187] = { "Fishing Vest", "INVTYPE_CHEST", 4, 3, 5, 8, { RESISTANCE0_NAME = 20 }, true }
    itemCache[9198], itemCache[9199], itemCache[9186], itemCache[9187] = "Odd Charm", "Rocket Helm", "Rocket Vest", "Fishing Vest"
    junkInfo[9198], junkInfo[9199], junkInfo[9186], junkInfo[9187] = { 1, 30 }, { 1, 40 }, { 1, 40 }, { 1, 40 }
    tooltips[9199] = { "Rocket Helm", "Use: Launch yourself a short distance." }
    tooltips[9186] = { "Rocket Vest", "Use: Launch yourself a short distance." }
    tooltips[9187] = { "Fishing Vest", "Equip: Increased Fishing +5." }
    C_Container.GetContainerItemInfo = function(_, slot) return slots[slot] and { stackCount = 1, isLocked = false, isBound = true } end
    slots, soldIds = { 9198, 9199, 9186, 9187, 9016 }, {}
    local utilFrom = #output + 1
    fire("MERCHANT_SHOW")
    advance(1)
    local utilText = table.concat(output, "\n", utilFrom)
    if soldIds[1] ~= 9016 or soldIds[2] then failures = failures + 1; print("   !! FAIL: utility gear: sold " .. table.concat(soldIds, ",")) end
    if not (utilText:find("Kept", 1, true) and utilText:find("Odd Charm", 1, true) and utilText:find("Rocket Vest", 1, true)
        and utilText:find("Fishing Vest", 1, true)) then
        failures = failures + 1; print("   !! FAIL: utility gear not listed as kept")
    end
    if utilText:find("Rocket Helm", 1, true) then failures = failures + 1; print("   !! FAIL: upgrade listed as kept utility gear") end
    C_Container.GetContainerItemInfo = function(_, slot) return slots[slot] and { stackCount = 1, isLocked = false } end
    gear[9198], gear[9199], gear[9186], gear[9187], tooltips[9199], tooltips[9186], tooltips[9187] = nil, nil, nil, nil, nil, nil, nil
    -- Outgrown resistance gear is kept and listed, whether the game reports the resistance as a
    -- stat (the robe) or only on the tooltip (the leggings); plain outgrown gear still sells.
    gear[9188] = { "Fireward Robe", "INVTYPE_CHEST", 4, 1, 5, 8, { RESISTANCE0_NAME = 10, RESISTANCE2_NAME = 10 }, true }
    gear[9189] = { "Frostward Leggings", "INVTYPE_LEGS", 4, 1, 5, 8, { RESISTANCE0_NAME = 10 }, true }
    itemCache[9188], itemCache[9189] = "Fireward Robe", "Frostward Leggings"
    junkInfo[9188], junkInfo[9189] = { 2, 40 }, { 2, 40 }
    tooltips[9189] = { "Frostward Leggings", "+8 Frost Resistance" }
    C_Container.GetContainerItemInfo = function(_, slot) return slots[slot] and { stackCount = 1, isLocked = false, isBound = true } end
    slots, soldIds = { 9188, 9189, 9016 }, {}
    local resFrom = #output + 1
    fire("MERCHANT_SHOW")
    advance(1)
    local resText = table.concat(output, "\n", resFrom)
    if soldIds[1] ~= 9016 or soldIds[2] then failures = failures + 1; print("   !! FAIL: resistance gear: sold " .. table.concat(soldIds, ",")) end
    if not (resText:find("Fireward Robe", 1, true) and resText:find("Frostward Leggings", 1, true)) then
        failures = failures + 1; print("   !! FAIL: resistance gear not listed as kept: " .. resText)
    end
    C_Container.GetContainerItemInfo = function(_, slot) return slots[slot] and { stackCount = 1, isLocked = false } end
    gear[9188], gear[9189], tooltips[9189] = nil, nil, nil
    -- Saved autoVendor = true from an older version, no junkGear yet: gear still sells after login.
    do
        local saved = AskBotDB
        AskBotDB = { autoVendor = true, maxResults = 3, classWeapons = saved.classWeapons, vendorPrices = saved.vendorPrices }
        AskBot.LoadOptions()
        slots, soldIds = { 9016 }, {}
        fire("MERCHANT_SHOW")
        advance(1)
        if soldIds[1] ~= 9016 then failures = failures + 1; print("   !! FAIL: migrated autoVendor didn't sell outgrown gear") end
        AskBotDB = saved
    end
    -- An outgrown dagger you haven't trained Daggers for: kept (you'll skill up with it). Once
    -- Daggers is trained, it's outgrown junk again.
    gear[9197] = { "Dull Dagger", "INVTYPE_WEAPON", 2, 15, 5, 8, { ITEM_MOD_DAMAGE_PER_SECOND_SHORT = 1 }, true }
    itemCache[9197], junkInfo[9197] = "Dull Dagger", { 1, 30 }
    slots, soldIds = { 9197 }, {}
    fire("MERCHANT_SHOW")
    advance(1)
    if soldIds[1] then failures = failures + 1; print("   !! FAIL: sold a weapon whose skill isn't trained") end
    skillLines[#skillLines + 1] = { "Daggers", false, 1 }
    slots, soldIds = { 9197 }, {}
    -- It's damaged, so the vendor pays 25c, not its listed 30c: the message says what came in.
    local wallet, use = 1000, C_Container.UseContainerItem
    GetMoney = function() return wallet end
    C_Container.UseContainerItem = function(b, s) wallet = wallet + 25; use(b, s) end
    local moneyFrom = #output + 1
    fire("MERCHANT_SHOW")
    advance(1)
    advance(2)
    if soldIds[1] ~= 9197 then failures = failures + 1; print("   !! FAIL: outgrown trained dagger kept") end
    if not table.concat(output, "\n", moneyFrom):find("Sold 1 junk item for 25c: [^\n]*Dull Dagger%]") then
        failures = failures + 1; print("   !! FAIL: sale message didn't use the money received")
    end
    GetMoney, C_Container.UseContainerItem = nil, use
    table.remove(skillLines)
    gear[9197] = nil
    C_Container.GetContainerItemInfo = function(_, slot) return slots[slot] and { stackCount = 1, isLocked = false } end
    gear[9193], gear[9194] = nil, nil
    -- Turned off: nothing sells.
    AskBotDB.autoVendor = false
    slots = { 9190 }
    soldIds = {}
    fire("MERCHANT_SHOW")
    advance(1)
    if #soldIds ~= 0 then failures = failures + 1; print("   !! FAIL: sold with autoVendor off") end
    AskBotDB.autoVendor = nil
    C_Item.GetItemInfo, MerchantFrame = realInfo, nil
    for _, id in ipairs({ 9016, 9017, 9018, 2901, 9019 }) do gear[id] = nil end
end
C_Container = nil

-- Settings and "!ask" from other players --------------------------------------------------
local function expectChat(label, fn, expect, reject)
    local from = #sentChat + 1
    print("\n> " .. label)
    fn()
    for _ = 1, 50 do advance(0.1) end -- small steps, so timers started by timers run too
    local lines = {}
    for i = from, #sentChat do
        local m = sentChat[i]
        lines[#lines + 1] = m[2] .. (m[3] and (" to " .. m[3]) or "") .. ": " .. m[1]
        print("   " .. lines[#lines])
    end
    local text = table.concat(lines, "\n")
    for _, e in ipairs(expect or {}) do
        if not text:find(e, 1, true) then failures = failures + 1; print("   !! FAIL: expected " .. e) end
    end
    for _, r in ipairs(reject or {}) do
        if text:find(r, 1, true) then failures = failures + 1; print("   !! FAIL: did not expect " .. r) end
    end
    if not expect and #lines > 0 then failures = failures + 1; print("   !! FAIL: expected no reply") end
end

ask("share", { "guild |cffff6060off|r", "party/raid |cffff6060off|r", "whispers |cffff6060off|r" })
expectChat("guild !ask while sharing is off", function()
    fire("CHAT_MSG_GUILD", "!ask nearest skinning trainer", "Guildie-Realm")
end)
ask("share guild on", "guild |cff66cc33on|r")

-- A guild member in Stormwind: answered from the middle of their zone, as plain chat
-- Pins become the game's map pin links (clickable without AskBot);
-- your own map pin is put back afterwards.
local pinsBefore = tomtomWaypoints
local myWaypoint = UiMapPoint.CreateFromCoordinates(1436, 0.5, 0.5)
userWaypoint = myWaypoint
expectChat("guild: !ask nearest skinning trainer", function()
    fire("CHAT_MSG_GUILD", "!ask nearest skinning trainer", "Guildie-Realm")
end, { "GUILD: [AskBot] Nearest Skinning trainer:", "Helene Peltskinner <Skinning Trainer> - Stormwind City 71.6, 62.8 (",
    "|cffffff00|Hworldmap:1453:7160:6280|h[Map Pin Location]|h|r" },
    { "|Haddon", "[pin]", "AskBot:", "/way" })
if tomtomWaypoints ~= pinsBefore then failures = failures + 1; print("   !! FAIL: answering someone else placed a pin") end
if userWaypoint ~= myWaypoint then failures = failures + 1; print("   !! FAIL: your own map pin wasn't put back") end
userWaypoint = nil
expectChat("same guild member again within the cooldown", function()
    fire("CHAT_MSG_GUILD", "!ask closest inn", "Guildie-Realm")
end)
advance(10)
expectChat("guild: their class trainer (they're a mage, I'm a warrior)", function()
    fire("CHAT_MSG_GUILD", "!ask where's my class trainer", "Guildie-Realm")
end, { "Mage trainer" }, { "Warrior" })
advance(10)
expectChat("guild: quest log questions need their own AskBot", function()
    fire("CHAT_MSG_GUILD", "!ask what's next", "Guildie-Realm")
end, { "[AskBot] That one needs your own quest log or gear" })
advance(10)
expectChat("guild: gear questions need their own AskBot too", function()
    fire("CHAT_MSG_GUILD", "!ask what gear should i get", "Guildie-Realm")
end, { "[AskBot] That one needs your own quest log or gear" })
advance(10)
-- Your auction income and tips are yours: never answered for someone else, and they can't switch your tips off.
local savedSales = AskBotDB.sales
AskBotDB.sales = { v = 1, log = { { k = "sold", t = os.time(), c = "Me-Forever", name = "Secret Elixir", q = 5, qs = "subject",
    net = 123456, id = 3390 } } }
local SALES_LEAKS = { "Secret Elixir", "123456", "Last 7 days", "Worth selling", "Sales tips at login" }
AskBot.SetOption("salesTips", true)
for _, q in ipairs({ "my sales", "what should i sell", "sales tips off" }) do
    advance(10)
    expectChat("guild: !ask " .. q .. " is refused", function()
        fire("CHAT_MSG_GUILD", "!ask " .. q, "Guildie-Realm")
    end, { "[AskBot] That one needs your own quest log or gear" }, SALES_LEAKS)
end
if AskBotDB.sales.tipsOff ~= nil or AskBotDB.salesTips ~= true then failures = failures + 1; print("   !! FAIL: a guild member turned your sales tips off") end
-- Second line of defence: the answers themselves refuse while answering someone else.
for _, q in ipairs({ "my sales", "what should i sell", "sales tips off", "sales tips on" }) do
    local text = table.concat(AskBot.AnswerFor(q, { name = "Guildie", class = "MAGE", level = 20 }), "\n")
    print("\n> AnswerFor " .. q .. ": " .. text)
    for _, leak in ipairs(SALES_LEAKS) do
        if text:find(leak, 1, true) then failures = failures + 1; print("   !! FAIL: answered for someone else: " .. leak) end
    end
end
if AskBotDB.sales.tipsOff ~= nil or AskBotDB.salesTips ~= true then failures = failures + 1; print("   !! FAIL: AnswerFor turned your sales tips off") end
-- Questie-style brackets around a personal question don't get past the check (it reads the
-- question the way the answer does).
for _, q in ipairs({ "[[1] my quests]", "[[1] what should i do]", "[[1] my sales]", "|cffffd000[[1] hand in route]|r" }) do
    if not AskBot.IsPersonalQuestion(q) then failures = failures + 1; print("   !! FAIL: personal question got past the check: " .. q) end
end
advance(10)
expectChat("guild: real item links survive", function()
    fire("CHAT_MSG_GUILD", "!ask price of linen cloth", "Guildie-Realm")
end, { "|cffffffff|Hitem:2589::|h[Linen Cloth]|h|r: AH" })
advance(10)
expectChat("guild: another player's AskBot claimed it first", function()
    fire("CHAT_MSG_GUILD", "!ask closest inn", "Guildie-Realm")
    fire("CHAT_MSG_ADDON", "AskBot", "claim:Guildie:closest inn", "GUILD", "Other-Realm")
end)
if not (sentAddon[1] and sentAddon[1][1] == "AskBot" and sentAddon[1][2]:find("^claim:Guildie:")) then
    failures = failures + 1; print("   !! FAIL: no claim message sent")
end

-- A party member in Redridge: answered from their exact position, routed back to Westfall
AskBot.SetOption("shareParty", true)
inGroup = true
expectChat("party: !ask closest inn", function()
    fire("CHAT_MSG_PARTY", "!ask closest inn", "Buddy")
end, { "PARTY: [AskBot] Nearest Innkeeper:", "Innkeeper Heather", "fly Redridge Mountains > Westfall" })
-- Group members: from your side, and from Buddy's (his group includes you)
ask("where is my party member", { "Your group:", "Buddy|r <30 Hunter> - Redridge Mountains 35.0, 55.0" }, { "Me|r" })
ask("where is buddy", { "Buddy|r <30 Hunter> - Redridge Mountains 35.0, 55.0" }, { "Your group:" })
advance(10)
expectChat("party: !ask where is my party member", function()
    fire("CHAT_MSG_PARTY", "!ask where is my party member", "Buddy")
end, { "PARTY: [AskBot] Your group:", "Me <20 Warrior> - Westfall 50.0, 50.0", "|Hworldmap:1436:5000:5000|h",
    }, { "Buddy <", "/way" })
advance(10)
-- Forever shows names differently in chat ("Buddy Hunterson"): the chat event's GUID decides,
-- and without one, a first name matches a full one.
expectChat("party: !ask from a differently written name, with the sender's GUID", function()
    fire("CHAT_MSG_PARTY", "!ask where is everyone", "Buddy Hunterson-Realm", "", "", "", "", 0, 0, "", 0, 1, "Player-1-0002")
end, { "PARTY: [AskBot] Your group:", "Me <20 Warrior> - Westfall 50.0, 50.0" }, { "you're not in it", "Buddy <" })
advance(10)
-- Secret values (CHAT_MSG_PARTY_LEADER in an instance): type() says "string", but comparing or
-- reading one errors. A secret GUID falls back to the name; a secret message is skipped.
do
    local realType = type
    local function secret() return setmetatable({}, { __index = function() error("attempt to index a secret value") end,
        __concat = function() error("attempt to concatenate a secret value") end }) end
    local secrets = {}
    local function mark(v) secrets[v] = true; return v end
    type = function(v) if secrets[v] then return "string" end return realType(v) end
    issecretvalue = function(v) return secrets[v] == true end
    local errors = 0
    local realHandler = geterrorhandler
    geterrorhandler = function() return function(e) errors = errors + 1; print("ERROR HANDLER: " .. tostring(e)) end end
    advance(10)
    expectChat("party leader: !ask with a secret GUID", function()
        fire("CHAT_MSG_PARTY_LEADER", "!ask where is my party", "Buddy Hunterson-Realm", "", "", "", "", 0, 0, "", 0, 1,
            mark(secret()))
    end, { "PARTY: [AskBot] Your group:", "Me <20 Warrior>" }, { "you're not in it", "Buddy <" })
    advance(10)
    expectChat("party leader: a secret message", function()
        fire("CHAT_MSG_PARTY_LEADER", mark(secret()), "Buddy")
    end)
    advance(10)
    if errors > 0 then failures = failures + 1; print("   !! FAIL: secret values raised " .. errors .. " error(s)") end
    type, issecretvalue, geterrorhandler = realType, nil, realHandler
end
expectChat("party: !ask from a full name without a GUID", function()
    fire("CHAT_MSG_PARTY", "!ask where is my group", "Buddy Hunterson")
end, { "PARTY: [AskBot] Your group:", "Me <20 Warrior>" }, { "you're not in it", "Buddy <" })
advance(10)
inGroup = true
ask("debug share", { "Last !ask: Buddy Hunterson", "matched party1", "party1: Buddy (GUID Player-1-0002)" })
expectChat("party: a question AskBot doesn't know", function()
    fire("CHAT_MSG_PARTY", "!ask what is the meaning of life", "Buddy")
end, { "Try !ask help" }, { "/askbot help" })
advance(10)
-- Group quest progress, from Questie's party sync
ask("who has red linen goods", { "Red Linen Goods|r: you 2/6", "(No Questie party data from Buddy.)" }, { "Buddy " })
remoteLogs[103] = { ["Buddy-Realm"] = { { fulfilled = 10, required = 10, finished = true },
    { fulfilled = 3, required = 6, finished = false } } }
remoteLogs[142] = { Buddy = { { fulfilled = 1, required = 1, finished = true } } }
remoteClasses.Buddy = "HUNTER"
ask("who has red linen goods", "Red Linen Goods|r: you 2/6, Buddy 3/6", { "No Questie" })
ask("who needs bounty on murlocs", "you |cffaaaaaanot taken|r, Buddy |cffaaaaaanot taken")
ask("red linen goods", "  Group: Buddy 3/6")
ask("who gives red silk bandanas", "  Group: Buddy |cff66cc33ready")
ask("deadmines quests", "Group has: |cffffd100[17] Red Silk Bandanas|r|cffaaaaaa (Buddy)")
remoteLogs[103], remoteLogs[142], remoteClasses.Buddy = nil, nil, nil
inGroup = false
ask("where is my party", "You're not in a group.")
ask("where is guildie", { "Guildie|r (level 20 Mage) is in Stormwind City", "guild roster" })
expectChat("whisper while whisper sharing is off", function()
    fire("CHAT_MSG_WHISPER", "!ask closest inn", "Stranger")
end)
AskBot.SetOption("shareWhisper", true)
advance(10)
expectChat("whisper: no position known, so no distances", function()
    fire("CHAT_MSG_WHISPER", "!ask closest inn", "Stranger")
end, { "Innkeeper Heather", "No position known" }, { "other continent", "Nearest" })
for _, q in ipairs({ "my sales", "what should i sell", "sales tips off" }) do
    advance(10)
    expectChat("whisper: !ask " .. q .. " is refused", function()
        fire("CHAT_MSG_WHISPER", "!ask " .. q, "Stranger")
    end, { "[AskBot] That one needs your own quest log or gear" }, SALES_LEAKS)
end
if AskBotDB.sales.tipsOff ~= nil or AskBotDB.salesTips ~= true then failures = failures + 1; print("   !! FAIL: a stranger turned your sales tips off") end
AskBot.SetOption("shareWhisper", false)
AskBot.SetOption("salesTips", false)
AskBotDB.sales = savedSales
advance(10)

-- Settings: fewer results, no automatic pin
AskBot.SetOption("maxResults", 1)
AskBot.SetOption("autoPin", false)
pinsBefore = tomtomWaypoints
ask("nearest fp", "Thor", { "Dungar Longdrink" })
if tomtomWaypoints ~= pinsBefore then failures = failures + 1; print("   !! FAIL: pinned with auto-pin off") end
AskBot.SetOption("maxResults", 3)
AskBot.SetOption("autoPin", true)

-- Rogue lockpicking quests: Alther's Mill (Alliance) after Redridge Rendezvous; Plundering the
-- Plunderers is Horde only. Added late so earlier answers don't see them.
quests[2281] = { "Redridge Rendezvous", 1, { { 9 } }, { { 16 } }, 16, 16 }
quests[2282] = { "Alther's Mill", 1, { { 16 } }, { { 16 } }, 20, 16 }
quests[2381] = { "Plundering the Plunderers", 2, { { 3 } }, { { 3 } }, 18, 16 }
quests[2359], quests[1999], quests[2478] = nil, nil, nil
chain[2282] = { single = { 2281 } }
doable[2281] = true
ask("rogue lockpicking quests", { "Rogue lockpicking quests|cffaaaaaa (rogues only)|r:", "Alther's Mill",
    "first ", "Redridge Rendezvous", "pick up from |cffffd100Gryan Stoutmantle" }, { "Plundering" })
completed[2281], completed[2282] = true, true
-- Typed with the apostrophe (the name index is built at load, so add it the way the loader does).
local questNames = AskBot.Data.questNames
questNames[#questNames + 1] = { AskBot.Data.NameKey("Alther's Mill"), 2282, "Alther's Mill" }
ask("who gives alther's mill", { "Alther's Mill", "Martie Jainrose" }, { "Sorry", "couldn't find" })
ask("turn in alther's mill", "Alther's Mill", { "Sorry", "couldn't find" })
table.remove(questNames)
ask("pick lock quests", { "Alther's Mill", "done" }, { "Redridge Rendezvous" })
ask("lockpicking", nil, { "Rogue lockpicking quests" })
quests[2281], quests[2282], quests[2381], chain[2282], doable[2281] = nil, nil, nil, nil, nil
completed[2281], completed[2282] = nil, nil

-- Planner item info: products' sell price and recipe items' required level, recorded after login
-- (2302 and 2406 cached; 2303 only after a load request, picked up on the second pass).
do
    local realInfo, loaded = C_Item.GetItemInfo, false
    C_Item.GetItemInfo = function(id)
        if id == 2302 then return "Handstitched Leather Boots", nil, 1, 8, 3, nil, nil, 1, "", 0, 41 end
        if id == 2406 then return "Pattern: Fine Leather Boots", nil, 1, 28, 18, nil, nil, 1, "", 0, 25 end
        if id == 2303 and loaded then return "Handstitched Leather Pants", nil, 1, 10, 5, nil, nil, 1, "", 0, 60 end
    end
    local realReq = C_Item.RequestLoadItemDataByID
    C_Item.RequestLoadItemDataByID = function(id) if id == 2303 then loaded = true end end
    AskBotDB.itemInfo = nil
    AskBot.Crafts.RecordItemInfo()
    local info = AskBotDB.itemInfo or {}
    local ok = info[2302] and info[2302][2] == 41 and info[2406] and info[2406][1] == 18 and not info[2303]
    advance(15)
    ok = ok and info[2303] and info[2303][2] == 60
    if not ok then failures = failures + 1; print("   !! FAIL: item info for the planner") else print("ok   item info for the planner") end
    C_Item.GetItemInfo, C_Item.RequestLoadItemDataByID = realInfo, realReq
end


-- Levelling plan: a level 20 warrior to 22. Westfall (your log + new quests) and Redridge,
-- then the Deadmines twice: 143 opens only once the plan has done 142 (the dungeon has no
-- kill XP, so it counts quest XP alone). 144 needs 22 and isn't doable, so it's left out.
do
    units.player[4] = 20
    doable[142] = true
    questXp[142], questXp[143], questXp[144] = 3000, 3000, 4000
    ask("levelling plan to 22", { "Levelling plan 20 to 22 (", "Westfall|r: 5 quests - Gryan Stoutmantle",
        "Redridge Mountains|r: 4 quests", "The Deadmines|r (dungeon): 2 quests, 2 runs, pick up in Stormwind City", "[quests]",
        "Questie runs out of quests for you at 21" }, { "Underground Assault", "Stormwind City|r:" })
    ask("leveling plan 22", "Levelling plan 20 to 22")
    ask("how do i get to level 22", "Levelling plan 20 to 22", { "Quickest way" })
    ask("level plan", "Levelling plan 20 to 25")
    ask("levelling plan to 15", "You're already level 20.")
    -- Debug: why each stop won. Your log counts (Red Linen Goods is grey but yours).
    ask("levelling plan to 22 debug", { "How the first stops were picked", "At 20: |cffffd100Westfall|r",
        "Westfall: 5 quests (2 yours)", "Redridge Mountains: 4 quests (1 yours)" })
    if not AskBot.Compat.IsDoableAssuming(143, { [142] = true }) or AskBot.Compat.IsDoableAssuming(143, {}) then
        failures = failures + 1; print("   !! FAIL: IsDoableAssuming")
    end
    doable[142] = nil
    questXp[142], questXp[143], questXp[144] = nil, nil, nil
end

-- Where to level lockpicking: a level 20 rogue with Lockpicking 85. Waterlogged Footlockers
-- (~70) are yellow, the Practice Lockbox is green, Battered (~110) is next; Defias Pillagers
-- drop Iron Lockboxes (~70). Then the tooltip says the Waterlogged one needs 75.
do
    local realClass = { units.player[2], units.player[3] }
    units.player[2], units.player[3] = "Rogue", "ROGUE"
    skillLines[#skillLines + 1] = { "Lockpicking", false, 85 }
    objects[179487] = { "Waterlogged Footlocker", { [RR] = { { 40, 60 }, { 42, 62 } }, [W] = { { 30, 30 } } } }
    objects[179486] = { "Battered Footlocker", { [RR] = { { 60, 60 } } } }
    objects[178244] = { "Practice Lockbox", { [RR] = { { 25, 25 } } } }
    items[4634] = { name = "Iron Lockbox", npcDrops = { 17 } }
    ask("where should i level lockpicking", { "Lockpicking 85|cffaaaaaa (up to 100)|r:",
        "Waterlogged Footlocker|r <|cffff8040Lockpicking ~70|r>", "Most footlockers:|r Redridge Mountains 2",
        "then Battered Footlocker at ~110", "Lockboxes: pick pockets of mobs level 14-15 for",
        "Iron Lockbox", "Most of those mobs:|r Westfall 1" }, { "Practice Lockbox" })
    ask("lockpicking", "Waterlogged Footlocker")
    -- The user's case: Lockpicking (80 of 100) under a collapsed "Class Skills" header is hidden
    -- from the skill list; it's opened for the look and closed again.
    do
        local realNum, realInfo = GetNumSkillLines, GetSkillLineInfo
        local all = { { "Class Skills", true }, { "Lockpicking", false, 80, 100 }, { "Professions", true }, { "Mining", false, 70, 75 } }
        local open = { ["Class Skills"] = false, Professions = true }
        local function visible()
            local list, show = {}, true
            for _, l in ipairs(all) do
                if l[2] then list[#list + 1] = l; show = open[l[1]] elseif show then list[#list + 1] = l end
            end
            return list
        end
        GetNumSkillLines = function() return #visible() end
        GetSkillLineInfo = function(i)
            local l = visible()[i]
            if l[2] then return l[1], true, open[l[1]] end
            return l[1], false, nil, l[3], 0, 0, l[4]
        end
        ExpandSkillHeader = function(i) open[visible()[i][1]] = true end
        CollapseSkillHeader = function(i) open[visible()[i][1]] = false end
        ask("where should i level lockpicking", "Lockpicking 80|cffaaaaaa (up to 100)|r:", { "You don't have" })
        if open["Class Skills"] ~= false then failures = failures + 1; print("   !! FAIL: header left open") end
        GetNumSkillLines, GetSkillLineInfo, ExpandSkillHeader, CollapseSkillHeader = realNum, realInfo, nil, nil
    end

    local lines = { "Waterlogged Footlocker", "Locked", "Requires Lockpicking (75)" }
    for i in ipairs(lines) do _G["TestTipTextLeft" .. i] = { GetText = function() return lines[i] end } end
    local tip = { NumLines = function() return #lines end, GetName = function() return "TestTip" end,
        GetItem = function() return nil end }
    AskBot.Lockpicking.ReadTooltip(tip)
    ask("where to level lockpicking", "Waterlogged Footlocker|r <|cffff8040Lockpicking 75|r>")
    lines[1], lines[3] = "Iron Lockbox", "Requires Lockpicking (80)"
    tip.GetItem = function() return "Iron Lockbox", "|cffffffff|Hitem:4634::::::::20:::::|h[Iron Lockbox]|h|r" end
    AskBot.Lockpicking.ReadTooltip(tip)
    ask("where to level lockpicking", "Iron Lockbox|r <|cffff8040Lockpicking 80|r>")

    -- Forever: no Lockpicking skill line. Unknown until a skill-up message or "/ab lockpicking N".
    table.remove(skillLines)
    local realIPS = IsPlayerSpell
    IsPlayerSpell = function(id) return id == 1804 end
    ask("where should i level lockpicking", "I haven't seen your Lockpicking skill yet (the most at level 20 is 100)",
        { "You don't have", "Footlocker" })
    AskBot.Lockpicking.OnSkillMessage("Your skill in Mining has increased to 71.")
    AskBot.Lockpicking.OnSkillMessage("Your skill in Lockpicking has increased to 81.")
    ask("lockpicking", { "Lockpicking 81|cffaaaaaa (up to 100)|r:", "Waterlogged Footlocker" })
    ask("my lockpicking is 45", { "Lockpicking 45|cffaaaaaa (up to 100)|r:", "Practice Lockbox", "then Waterlogged Footlocker" })
    ask("lockpicking", "Lockpicking 45")
    AskBotCharDB.lockpicking = nil
    IsPlayerSpell = realIPS
    units.player[2], units.player[3] = realClass[1], realClass[2]
    ask("where to level lockpicking", "Lockpicking is a rogue skill.")
    objects[179487], objects[179486], objects[178244], items[4634] = nil, nil, nil, nil
    AskBotDB.lockSkill = nil
end
-- Pet upgrades: a level 20 hunter with a level 16 wolf that knows Bite 2 and Growl 1. The
-- hunter knows Furious Howl 1 (teach now); Bite 3 needs a tame: the verified Elite Wolf beats
-- the untamed Coyote; Bite 4's only beast is level 25 (too high), and Dash needs pet 30.
do
    local realData, realClass = AskBot.PetData, { units.player[2], units.player[3] }
    local function pack(x, y)
        local A = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
        local n = math.floor(x * 5 + 0.5) * 501 + math.floor(y * 5 + 0.5)
        local function d(v) return A:sub(v + 1, v + 1) end
        return d(math.floor(n / 4096)) .. d(math.floor(n / 64) % 64) .. d(n % 64)
    end
    AskBot.PetData = { version = "test",
        families = { Wolf = { diet = "Meat" }, Cat = { diet = "Meat, Fish" } },
        abilities = {
            { name = "Bite", families = { "Wolf", "Cat" }, ranks = { { 1, 1, 1, 101, 201, {} }, { 2, 8, 4, 102, 202, { 900 } },
                { 3, 16, 7, 103, 203, { 901, 902 } }, { 4, 24, 10, 104, 204, { 903 } } } },
            { name = "Dash", families = { "Wolf", "Cat" }, ranks = { { 1, 30, 15, 121, 221, { 905 } } } },
            { name = "Furious Howl", families = { "Wolf" }, ranks = { { 1, 10, 10, 111, 211, { 904 } }, { 2, 24, 15, 112, 212, {} } } },
            { name = "Growl", trainer = true, ranks = { { 1, 1, 0, 131, 231, {} }, { 2, 10, 0, 132, 232, {} } } },
            { name = "Prowl", families = { "Cat" }, ranks = { { 1, 12, 0, 141, 241, { 906 } } } },
        },
        beasts = {
            [900] = { "Young Wolf", "Wolf", 8, 9, false, true, { 40 }, { [1436] = pack(50, 50) } },
            [901] = { "Elite Wolf", "Wolf", 16, false, "Elite", true, { 40 }, { [1436] = pack(60, 60) .. pack(61, 61) } },
            [902] = { "Coyote", "Wolf", 16, 17, false, false, { 40 }, { [1436] = pack(40, 40) } },
            [903] = { "Big Wolf", "Wolf", 25, 26, false, true, { 44 }, { [1433] = pack(50, 50) } },
            [904] = { "Howler", "Wolf", 12, 12, false, true, { 44 }, { [1433] = pack(50, 50) } },
            [906] = { "Night Cat", "Cat", 13, 14, "Rare", true, { 44 }, { [1433] = pack(20, 30) } },
        } }
    units.player[2], units.player[3] = "Hunter", "HUNTER"
    local petOut = true
    local realExists, realLevelFn, realIPS, realName = UnitExists, UnitLevel, IsPlayerSpell, UnitName
    UnitExists = function(u) if u == "pet" then return petOut end return realExists(u) end
    UnitLevel = function(u) if u == "pet" then return 16 end return realLevelFn(u) end
    UnitName = function(u) if u == "pet" then return "Fang" end return realName(u) end
    UnitCreatureFamily = function(u) return u == "pet" and "Wolf" or nil end
    HasPetSpells = function() return 2 end
    GetSpellBookItemInfo = function(slot) return "PETACTION", ({ 202, 231 })[slot] end
    GetPetTrainingPoints = function() return 20, 5 end
    IsPlayerSpell = function(id) return id == 111 end
    ask("pet upgrades", { "Fang, Wolf level 16, 15 TP free", "eats Meat",
        "Furious Howl 1|r <+10 TP>: you know it - teach it in Beast Training",
        "Bite 3 <+3 TP>: tame |cffffd100Elite Wolf|r 16", "elite", "Westfall", "rank 4 at pet 24",
        "Pet trainer:|r Growl 2", "To learn: stable your pet" },
        { "Coyote", "Big Wolf", "Dash", "Prowl" })
    -- Stabled: the last pet seen is used.
    petOut = false
    ask("what can my pet learn", { "Fang, Wolf level 16", "(last seen)", "Bite 3" })
    -- A fresh cat at your level: Prowl from the rare Night Cat in Redridge.
    ask("what can a cat learn", { "A new Cat at level 20", "Prowl 1 <0 TP>: tame |cffffd100Night Cat|r 13-14", "rare",
        "Redridge Mountains" }, { "Furious Howl" })
    ask("pet upgrades for dragons", "I don't know the pet family \"dragons\". Families: Cat, Wolf.")
    units.player[2], units.player[3] = realClass[1], realClass[2]
    ask("pet upgrades", "Pet upgrades are for hunters")
    ask("pet upgrades for wolves", "A new Wolf at level 20")
    if AskBot.IsPersonalQuestion("pet upgrades for wolf") or AskBot.IsPersonalQuestion("what can a cat learn")
        or not AskBot.IsPersonalQuestion("pet upgrades") or not AskBot.IsPersonalQuestion("what can my pet learn") then
        failures = failures + 1; print("   !! FAIL: pet upgrades personal check")
    end
    local petText = table.concat(AskBot.AnswerFor("pet upgrades for wolves", { name = "Guildie", class = "HUNTER", level = 14 }), "\n")
    print("\n> AnswerFor pet upgrades for wolves: " .. petText)
    if not petText:find("A new Wolf at level 14", 1, true) then failures = failures + 1; print("   !! FAIL: !ask pet upgrades for a family") end
    UnitExists, UnitLevel, IsPlayerSpell, UnitName = realExists, realLevelFn, realIPS, realName
    UnitCreatureFamily, HasPetSpells, GetSpellBookItemInfo, GetPetTrainingPoints = nil, nil, nil, nil
    AskBot.PetData, AskBotCharDB.pet = realData, nil
end
-- Auction history: postings, then sold / expired / bought mail as it's taken (each mail once).
do
    function hooksecurefunc(t, name, fn)
        if type(t) ~= "table" then t, name, fn = _G, t, name end
        local orig = t[name]
        t[name] = function(...) local r = { orig(...) }; fn(...); return unpack(r) end
    end
    function GetRealmName() return "Forever" end
    local clock = 1800000000
    time = function() return clock end
    -- Mailbox: { header = {sender, subject, money, daysLeft, hasItem}, invoice = {...}, item = {name, id, count} }
    local mail = {}
    function GetInboxHeaderInfo(i)
        local m = mail[i]; if not m then return nil end
        return nil, nil, m.sender, m.subject, m.money or 0, 0, m.days, m.item and 1 or nil
    end
    function GetInboxInvoiceInfo(i) local m = mail[i]; if m and m.invoice then return unpack(m.invoice) end end
    function GetInboxNumItems() return #mail end
    function GetInboxItem(i, a)
        local m = mail[i]
        local it = m and (m.items and m.items[a or 1] or (a or 1) == 1 and m.item)
        if it then return it[1], it[2], nil, it[3] end
    end
    function TakeInboxMoney() end
    function TakeInboxItem() end
    function AutoLootMailItem() end
    local sellSlot
    function GetAuctionSellItemInfo() if sellSlot then return sellSlot[1], nil, sellSlot[3], 1, true, 0, 0, 1, sellSlot[3], sellSlot[2] end end
    function PostAuction() sellSlot = nil end -- the slot empties once posted
    function CalculateAuctionDeposit() return 120 end
    AUCTION_EXPIRED_MAIL_SUBJECT, AUCTION_REMOVED_MAIL_SUBJECT = "Auction expired: %s", "Auction cancelled: %s"
    AskBotDB.sales = nil
    -- Auctionator's event bus: it announces each post (PostAttempt) before calling PostAuction.
    local listener
    local realAuctionator = Auctionator
    Auctionator = Auctionator or {}
    Auctionator.EventBus = { Register = function(_, l, events) if events[1] == "selling_post_attempt" then listener = l end end }
    Auctionator.Selling = { Events = { PostAttempt = "selling_post_attempt" } }
    function GetOwnerAuctionItems() end
    AskBot.Sales.Hook()

    sellSlot = { "Elixir of Lesser Agility", 3390, 5 }
    fire("NEW_AUCTION_UPDATE")
    PostAuction(4500, 5000, 2, 5, 2)
    local log = AskBotDB.sales.log
    assert(#log == 1 and log[1].k == "posted" and log[1].id == 3390 and log[1].q == 5 and log[1].stacks == 2
        and log[1].hours == 8 and log[1].deposit == 120 and log[1].c == "Me-Forever", "posting recorded")
    -- Posted through Auctionator: recorded once, from its event (the item's link, its deposit for all stacks).
    assert(listener, "listening to Auctionator's posts")
    listener:ReceiveEvent("selling_post_attempt", { numStacks = 3, stackSize = 1, duration = 2, startingBid = 7600,
        buyoutPrice = 7999, deposit = 1227,
        itemInfo = { itemLink = "|cff1eff00|Hitem:3490::::::::20:::::|h[Deadly Bronze Poniard]|h|r" } })
    PostAuction(7600, 7999, 2, 1, 3)
    assert(#log == 2 and log[2].name == "Deadly Bronze Poniard" and log[2].id == 3490 and log[2].stacks == 3
        and log[2].q == 1 and log[2].buyout == 7999 and log[2].hours == 8 and log[2].deposit == 1227, "Auctionator posting recorded once")
    table.remove(log, 2)
    AskBot.SetOption("salesLog", false) -- auction history off: an Auctionator post isn't recorded
    listener:ReceiveEvent("selling_post_attempt", { numStacks = 1, stackSize = 1, duration = 2, startingBid = 7600,
        buyoutPrice = 7999, deposit = 409, itemInfo = { itemLink = "|cff1eff00|Hitem:3490::::::::20:::::|h[Deadly Bronze Poniard]|h|r" } })
    PostAuction(7600, 7999, 2, 1, 1)
    assert(#log == 1, "salesLog off: Auctionator post recorded")
    AskBot.SetOption("salesLog", true)
    Auctionator.EventBus, Auctionator.Selling = nil, nil
    if not realAuctionator then Auctionator = nil end

    mail = {
        { sender = "Stormwind Auction House", subject = "Auction successful: Elixir of Lesser Agility", money = 4750, days = 29.9,
          invoice = { "seller", "Elixir of Lesser Agility", "Buyer", 5000, 5000, 120, 250 } },
        { sender = "Stormwind Auction House", subject = "Auction expired: Elixir of Lesser Agility", days = 29.8,
          item = { "Elixir of Lesser Agility", 3390, 5 } },
        { sender = "Stormwind Auction House", subject = "Auction won: Swiftthistle", days = 29.7, item = { "Swiftthistle", 2452, 20 },
          invoice = { "buyer", "Swiftthistle", "Seller", 13000, 13000, 0, 0 } },
        { sender = "Friend", subject = "Auction expired: a joke", days = 29.6, money = 100 },
        -- 50 bought in one purchase: three stacks in one mail, one invoice for all of them.
        { sender = "Stormwind Auction House", subject = "Auction won: Copper Bar", days = 29.55,
          item = { "Copper Bar", 2840, 20 },
          items = { { "Copper Bar", 2840, 20 }, { "Copper Bar", 2840, 20 }, { "Copper Bar", 2840, 10 } },
          invoice = { "buyer", "Copper Bar", "Seller", 7850, 7850, 0, 0 } },
        -- Posted before AskBot recorded postings, and Forever's invoice has no count: unknown, not 1.
        { sender = "Stormwind Auction House", subject = "Auction successful: Frilled Lichen", money = 40673, days = 29.5,
          invoice = { "seller", "Frilled Lichen", "", 42750, 42750, 60, 2137, 0, 0, false, nil } },
        -- Sold below buyout: matched to the posting by its deposit per auction (120 over 2 stacks = 60).
        { sender = "Stormwind Auction House", subject = "Auction successful: Elixir of Lesser Agility", money = 4300, days = 29.4,
          invoice = { "seller", "Elixir of Lesser Agility", "", 4500, 5000, 60, 225 } },
    }
    AskBot.SetOption("salesLog", false) -- auction history off: a sale's or purchase's mail isn't recorded
    TakeInboxMoney(1); TakeInboxItem(3)
    assert(#log == 1, "salesLog off: mail recorded")
    AskBot.SetOption("salesLog", true)
    TakeInboxMoney(1); mail[1].money = 0; TakeInboxMoney(1) -- a retry (money already gone) counts once
    AutoLootMailItem(2); TakeInboxItem(3)
    TakeInboxMoney(4) -- ordinary mail money: not a sale
    TakeInboxItem(5, 1); TakeInboxItem(5, 2) -- stacks taken one at a time: one purchase
    assert(log[5].k == "bought" and log[5].q == 50 and log[5].price == 7850, "multi-stack purchase: " .. tostring(log[5].q))
    table.remove(log, 5)
    TakeInboxMoney(6); TakeInboxMoney(7)
    assert(#log == 6, "six entries, got " .. #log)
    assert(log[5].k == "sold" and log[5].q == nil and log[5].qs == nil, "unknown count stays unknown")
    assert(log[6].q == 5 and log[6].qs == "posting", "count from the posting's deposit")
    -- The invoice gave no count: the posting at that buyout says 5.
    assert(log[2].k == "sold" and log[2].id == 3390 and log[2].q == 5 and log[2].net == 4750 and log[2].cut == 250, "sale recorded")
    assert(log[3].k == "expired" and log[3].id == 3390 and log[3].q == 5, "expiry recorded")
    assert(log[4].k == "bought" and log[4].id == 2452 and log[4].q == 20 and log[4].price == 13000, "purchase recorded")
    -- Two auctions of the same item won together: their mails are alike, but both are purchases.
    local realMail = mail
    local function won() return { sender = "Stormwind Auction House", subject = "Auction won: Kingsblood", days = 29.9,
        item = { "Kingsblood", 3356, 10 }, invoice = { "buyer", "Kingsblood", "Seller", 7440, 7440, 0, 0 } } end
    mail = { won(), won() }
    TakeInboxItem(1); TakeInboxItem(1) -- a retry while it is still there counts once
    table.remove(mail, 1)
    TakeInboxItem(1)
    assert(#log == 8 and log[7].k == "bought" and log[8].k == "bought" and log[8].q == 10, "both alike purchases recorded, got " .. #log)
    table.remove(log); table.remove(log)
    mail = realMail
    -- A sale's mail without the item's name (not loaded yet): the subject's, else the posting it fits, else unknown;
    -- never whatever a blank name was once stored for.
    do
        local kept, ids, lots = #log, AskBotDB.sales.ids, AskBotDB.sales.lots
        AskBotDB.sales.ids = { [""] = 3490 }
        AskBotDB.sales.lots = { [10546] = { { q = 21, each = 5750, t = clock } }, [3490] = { { q = 2, each = 100, t = clock } } }
        local function sale(subject) return { sender = "Stormwind Auction House", subject = subject, money = 172329, days = 28 + #log / 100,
            invoice = { "seller", "", "", 179820, 179820, 1500, 8991, 0, 0, true, 20 } } end
        local function posted(id, name, each) AskBot.Sales.Add({ k = "posted", id = id, name = name, q = 8, stacks = 1, buyout = each * 8, each = each, deposit = 600 }) end
        posted(10546, "Deadly Scope", 8991); posted(7, "Something Else", 8000)
        mail = { sale("Auction successful: ") }
        TakeInboxMoney(1)
        local e = log[#log]
        assert(e.k == "sold" and e.id == 10546 and e.name == "Deadly Scope" and e.q == 20, "nameless sale found by its posting: " .. tostring(e.id))
        assert(AskBotDB.sales.lots[10546][1].q == 1 and AskBotDB.sales.lots[3490][1].q == 2, "the right item leaves what you have")
        posted(8, "Same Price", 8991)
        mail = { sale("Auction successful: ") }
        TakeInboxMoney(1)
        assert(log[#log].id == nil and log[#log].name == nil and log[#log].q == 20, "two items fit: unknown")
        mail = { sale("Auction successful: Same Price (20)") }
        TakeInboxMoney(1)
        assert(log[#log].name == "Same Price" and log[#log].id == 8, "the subject's name")
        table.remove(log); table.remove(log); table.remove(log) -- and the posting at the same price
        -- One recorded wrongly before: put right at login, once.
        e.id, e.name = 3490, ""
        AskBotDB.sales.ids[""] = 3490
        AskBotDB.sales.lots[10546][1].q = 21
        AskBot.Sales.NameSales(); AskBot.Sales.NameSales()
        assert(e.id == 10546 and e.name == "Deadly Scope" and AskBotDB.sales.lots[10546][1].q == 1 and AskBotDB.sales.ids[""] == nil, "put right at login")
        while #log > kept do table.remove(log) end
        AskBotDB.sales.ids, AskBotDB.sales.lots, mail = ids, lots, realMail
    end
    -- Sold to a merchant: counted once the item has left its slot, for what you crafted or bought only.
    do
        local kept, savedLots, realC, realInfo, realCursor = #log, AskBotDB.sales.lots, C_Container, C_Item.GetItemInfo, CursorHasItem
        AskBotDB.sales.lots = { [4238] = { { q = 30, each = 150, t = clock, made = true } }, [5] = { { q = 9, each = 1, t = clock } } }
        local slots = { { 4238, 1 }, { 4238, 1 }, { 9190, 1 }, { 5, 4 }, { 4238, 20 } }
        local back, refuse, cursor, going = {}, false, nil, {}
        C_Container = { GetContainerNumSlots = function(bag) return bag == 0 and #slots or 0 end,
            GetContainerItemID = function(_, i) return slots[i] and slots[i][1] end,
            GetContainerItemInfo = function(_, i) return slots[i] and { stackCount = slots[i][2] } end,
            UseContainerItem = function(_, i) if not refuse then going[#going + 1] = { i, slots[i] and slots[i][2] } end end,
            PickupContainerItem = function(_, i) cursor = not cursor and { i, slots[i][2] } or nil end,
            SplitContainerItem = function(_, i, n) cursor = { i, n } end }
        C_Item.GetItemInfo = function(id) local names = { [4238] = "Linen Bag", [9190] = "Broken Fang", [5] = "Quest Thing" }
            if names[id] then return names[id], nil, 1, 1, 0, nil, nil, nil, nil, nil, ({ [4238] = 200, [9190] = 50, [5] = 0 })[id], 1 end
            return realInfo(id) end
        CursorHasItem = function() return cursor ~= nil end
        PickupMerchantItem = function() if cursor then going[#going + 1] = cursor; cursor = nil end end
        GetNumBuybackItems = function() return #back end
        GetBuybackItemLink = function(i) return "|Hitem:" .. back[i][1] .. "::|h[x]|h" end
        GetBuybackItemInfo = function(i) return "x", 1, 200, back[i][2] end
        BuybackItem = function(i) table.remove(back, i) end
        -- The server answers a moment later: slots empty, and the bags' event comes.
        local function server()
            for _, g in ipairs(going) do
                local x = slots[g[1]]
                back[#back + 1] = { x[1], g[2] }
                x[2] = x[2] - g[2]
                if x[2] <= 0 then slots[g[1]] = false end
            end
            going = {}
            fire("BAG_UPDATE_DELAYED")
        end
        local function have() local n = 0; for _, l in ipairs(AskBotDB.sales.lots[4238] or {}) do n = n + l.q end; return n end
        AskBot.Sales.HookMerchant()
        C_Container.UseContainerItem(0, 1) -- no merchant: used, not sold
        going = {}
        fire("MERCHANT_SHOW")
        C_Container.UseContainerItem(0, 1); C_Container.UseContainerItem(0, 1) -- clicked twice
        table.remove(going)
        assert(#log == kept, "nothing yet: it's still in the bag")
        C_Container.UseContainerItem(0, 2); C_Container.UseContainerItem(0, 3)
        server()
        local e = log[#log]
        assert(#log == kept + 1 and e.k == "vendored" and e.id == 4238 and e.name == "Linen Bag" and e.q == 2 and e.price == 400 and e.net == 400
            and e.cost == 300 and have() == 28, "two bags in one entry, junk not counted: " .. #log - kept .. ", " .. have())
        refuse = true
        C_Container.UseContainerItem(0, 5); advance(3); server(); refuse = false
        C_Container.UseContainerItem(0, 4); server() -- no vendor price: can't be sold
        assert(e.q == 2 and have() == 28 and #log == kept + 1, "refused: nothing recorded")
        C_Container.SplitContainerItem(0, 5, 5); PickupMerchantItem(0); server() -- part of a stack, dragged
        assert(e.q == 7 and have() == 23, "five of a stack: " .. e.q)
        C_Container.PickupContainerItem(0, 5); C_Container.PickupContainerItem(0, 5); PickupMerchantItem(1); server() -- put back, then something bought
        assert(e.q == 7 and have() == 23, "put back in the bag: not sold")
        BuybackItem(#back); advance(2)
        assert(e.q == 2 and have() == 28 and math.abs(e.price - 400) < 0.01 and math.abs(e.cost - 300) < 0.01, "bought back: " .. e.q .. ", " .. have())
        C_Container.UseContainerItem(0, 5); fire("MERCHANT_CLOSED") -- closed before the server answered
        for _, g in ipairs(going) do slots[g[1]] = false end
        advance(3)
        assert(e.q == 17 and have() == 13, "sold as the window closed: " .. e.q)
        AskBotDB.sales.lots[4238][1].q = 13
        ask("sold 3 linen bags to a vendor", "Noted: 3 Linen Bag sold to a vendor. That leaves 10.")
        -- No number: all but what's in the bags and bank.
        local realCount, here = C_Item.GetItemCount, 4
        C_Item.GetItemCount = function(id, bank) return id == 4238 and bank and here or 0 end
        ask("vendored linen bags", "Noted: 6 Linen Bag sold to a vendor. That leaves 4.")
        ask("vendored linen bags", "You still have 4 Linen Bag here")
        here = 0
        ask("i vendored linen bag", "Noted: 4 Linen Bag sold to a vendor. That leaves 0.")
        C_Item.GetItemCount = realCount
        ask("vendored 5 linen bags", "I don't have you down for any Linen Bag")
        ask("sales", "of your crafts and buys to vendors for 60s")
        -- Built again from the history, those stay gone.
        AskBotDB.sales.lots = nil
        AskBot.Sales.SeedLots()
        assert(have() == 0, "the history remembers")
        while #log > kept do table.remove(log) end
        AskBotDB.sales.lots, C_Container, C_Item.GetItemInfo, CursorHasItem = savedLots, realC, realInfo, realCursor
        PickupMerchantItem, GetNumBuybackItems, GetBuybackItemLink, GetBuybackItemInfo, BuybackItem = nil, nil, nil, nil, nil
    end
    -- The Auctions tab: a snapshot of what's listed; auctions no posting accounts for get one.
    -- 2 of the 3 poniards at 67s were posted before postings were recorded; the agility elixirs were.
    local owned = {
        { "Deadly Bronze Poniard", 1, 6000, 6700, 0, 3490, 4 },
        { "Deadly Bronze Poniard", 1, 6000, 6700, 0, 3490, 4 },
        { "Deadly Bronze Poniard", 1, 6000, 6700, 1, 3490, 1 }, -- sold, gold in the mail
        { "Elixir of Lesser Agility", 5, 4500, 5000, 0, 3390, 3 },
    }
    sellSlot = { "Deadly Bronze Poniard", 3490, 1 }
    fire("NEW_AUCTION_UPDATE")
    PostAuction(6000, 6700, 2, 1, 1) -- one of the poniards, recorded
    local before = #log
    assert(log[before].name == "Deadly Bronze Poniard", "poniard posting recorded")
    function GetNumAuctionItems(list) return list == "owner" and #owned or 0 end
    function GetAuctionItemInfo(_, i)
        local a = owned[i]
        return a[1], nil, a[2], 2, true, 20, nil, a[3], 0, a[4], 0, nil, nil, "Me", nil, a[5], a[6]
    end
    function GetAuctionItemTimeLeft(_, i) return owned[i][7] end
    fire("AUCTION_OWNED_LIST_UPDATE"); fire("AUCTION_OWNED_LIST_UPDATE")
    advance(1)
    local snap = AskBotDB.sales.listed["Me-Forever"]
    assert(snap and #snap.items == 4 and snap.items[3].sold and snap.items[1].timeLeft == 4, "owned auctions snapshot")
    assert(#log == before + 1 and log[#log].k == "posted" and log[#log].name == "Deadly Bronze Poniard"
        and log[#log].stacks == 2 and log[#log].buyout == 6700 and log[#log].via == "auctions list",
        "unrecorded poniards backfilled: " .. (#log - before))
    fire("AUCTION_OWNED_LIST_UPDATE"); advance(1)
    assert(#log == before + 1, "no second backfill")
    -- No event: the Auctions tab's request for the list still gets it read.
    owned = { owned[4] }
    GetOwnerAuctionItems(); advance(2)
    assert(#AskBotDB.sales.listed["Me-Forever"].items == 1, "read after the Auctions tab asked for the list")
    -- Closing the AH with the list already emptied keeps the last snapshot.
    owned = {}
    fire("AUCTION_HOUSE_CLOSED")
    assert(#AskBotDB.sales.listed["Me-Forever"].items == 1, "an empty list on closing doesn't wipe the snapshot")
    for _ = before, #log do table.remove(log) end
    GetNumAuctionItems, GetAuctionItemInfo, GetAuctionItemTimeLeft, GetOwnerAuctionItems = nil, nil, nil, nil

    -- The modern AH (Forever's): posts through C_AuctionHouse, owned auctions from GetOwnedAuctionInfo.
    before = #log
    local bag = { [1] = { "|cff1eff00|Hitem:3490::::::::20:::::|h[Deadly Bronze Poniard]|h|r", 3490 },
        [2] = { "|cffffffff|Hitem:2841::::::::20:::::|h[Bronze Bar]|h|r", 2841 } }
    C_Item.GetItemLink = function(loc) return bag[loc] and bag[loc][1] end
    C_Item.GetItemID = function(loc) return bag[loc] and bag[loc][2] end
    local modernOwned = {}
    C_AuctionHouse = {
        PostItem = function() return true end, PostCommodity = function() return true end,
        CalculateItemDeposit = function(_, _, n) return 102 * n end,
        CalculateCommodityDeposit = function(_, _, n) return 2 * n end,
        QueryOwnedAuctions = function() end,
        GetNumOwnedAuctions = function() return #modernOwned end,
        GetOwnedAuctionInfo = function(i) return modernOwned[i] end,
    }
    AskBot.Sales.Hook = nil -- (already hooked: hook the new table directly, as at login)
    hooksecurefunc(C_AuctionHouse, "PostItem", function(...) AskBot.Sales.OnModernPost(false, ...) end)
    hooksecurefunc(C_AuctionHouse, "PostCommodity", function(...) AskBot.Sales.OnModernPost(true, ...) end)
    AskBot.SetOption("salesLog", false) -- auction history off: modern posts aren't recorded
    C_AuctionHouse.PostItem(1, 2, 1, nil, 6700)
    assert(#log == before, "salesLog off: modern post recorded")
    AskBot.SetOption("salesLog", true)
    C_AuctionHouse.PostItem(1, 2, 3, nil, 6700)       -- 3 poniards, an auction each
    C_AuctionHouse.PostCommodity(2, 2, 100, 300)      -- 100 bars at 3s each
    assert(#log == before + 2, "modern posts recorded: " .. (#log - before))
    local p1, p2 = log[before + 1], log[before + 2]
    assert(p1.name == "Deadly Bronze Poniard" and p1.q == 1 and p1.stacks == 3 and p1.buyout == 6700 and p1.deposit == 306
        and p1.hours == 8, "modern item post")
    assert(p2.name == "Bronze Bar" and p2.q == 100 and p2.stacks == 1 and p2.buyout == 30000 and p2.each == 300
        and p2.deposit == 200, "modern commodity post")
    -- Listed: the 3 poniards (one sold), the bars, and a poniard posted before recording began.
    local key = { itemID = 3490 }
    modernOwned = {
        { itemKey = key, itemLink = bag[1][1], quantity = 1, buyoutAmount = 6700, timeLeft = 3, status = 0 },
        { itemKey = key, itemLink = bag[1][1], quantity = 1, buyoutAmount = 6700, timeLeft = 3, status = 0 },
        { itemKey = key, itemLink = bag[1][1], quantity = 1, buyoutAmount = 6700, timeLeft = 3, status = 1 },
        { itemKey = key, itemLink = bag[1][1], quantity = 1, buyoutAmount = 6700, timeLeft = 3, status = 0 },
        { itemKey = { itemID = 2841 }, itemLink = bag[2][1], quantity = 100, buyoutAmount = 300, timeLeft = 3, status = 0 },
    }
    fire("OWNED_AUCTIONS_UPDATED"); advance(1)
    local snap2 = AskBotDB.sales.listed["Me-Forever"].items
    assert(#snap2 == 5 and snap2[3].sold and snap2[1].timeLeft == 4 and snap2[5].buyout == 30000, "modern owned snapshot")
    assert(#log == before + 3 and log[#log].stacks == 1 and log[#log].via == "auctions list", "one poniard backfilled: " .. (#log - before))
    for _ = before + 1, #log do table.remove(log) end
    -- A link whose name hasn't loaded reads "[]": the item's name is used, not "" (Item 3490 on the page).
    modernOwned[1].itemLink = "|cff1eff00|Hitem:3490::::::::20:::::|h[]|h|r"
    fire("OWNED_AUCTIONS_UPDATED"); advance(1)
    assert(AskBotDB.sales.listed["Me-Forever"].items[1].name ~= "", "unloaded link name")
    for _ = before + 1, #log do table.remove(log) end
    -- 100 bars posted at 3s; 16 sold (the sold auction reads the whole price, 48s), 84 still listed
    -- (priced per unit): the stack's posting covers both, nothing is backfilled.
    C_AuctionHouse.PostCommodity(2, 2, 100, 300)
    before = #log
    local bars = { itemID = 2841 }
    modernOwned = {
        { itemKey = bars, itemLink = bag[2][1], quantity = 16, buyoutAmount = 4800, status = 1 },
        { itemKey = bars, itemLink = bag[2][1], quantity = 84, buyoutAmount = 300, timeLeft = 2, status = 0 },
    }
    fire("OWNED_AUCTIONS_UPDATED"); advance(1)
    local sold16 = AskBotDB.sales.listed["Me-Forever"].items[1]
    assert(sold16.each == 300 and sold16.buyout == 4800, "sold auction priced as a total: " .. tostring(sold16.each))
    assert(AskBotDB.sales.listed["Me-Forever"].items[2].buyout == 25200, "listed auction priced per unit")
    assert(#log == before, "partly sold stack not backfilled: " .. (#log - before))
    -- 4 more listed than posted: one backfilled auction of 4.
    modernOwned[3] = { itemKey = bars, itemLink = bag[2][1], quantity = 4, buyoutAmount = 300, timeLeft = 2, status = 0 }
    fire("OWNED_AUCTIONS_UPDATED"); advance(1)
    assert(#log == before + 1 and log[#log].q == 4 and log[#log].buyout == 1200, "extra auction backfilled")
    for _ = before, #log do table.remove(log) end
    C_AuctionHouse, C_Item.GetItemLink, C_Item.GetItemID = nil, nil, nil
    GetNumAuctionItems, GetAuctionItemInfo, GetAuctionItemTimeLeft, GetOwnerAuctionItems = nil, nil, nil, nil
    GetMoneyString = function(c) return c .. "c" end
    ask("sales", { "Last 7 days", -- income is the price less the cut: the deposit the mail returns was paid when listing
        "10 + 1 stack sold for 49483c", "1 expired", "2 posted", "13000c spent",
        "Elixir of Lesser Agility: 10 sold 8870c", "Frilled Lichen: 1 stack sold 40613c" })
    do -- Tips: something you've sold priced well above usual; a craft you've made with a wide margin.
        local P, Pr = AskBot.Prices, AskBot.Professions
        local keep = { P.Available, P.Auction, P.AgeDays, P.Typical, Pr.reagentPrice }
        local eid
        for _, e in ipairs(log) do if e.name == "Elixir of Lesser Agility" then eid = e.id end end
        local now, usual = { [eid] = 2000, [2841] = 300 }, { [eid] = 1000 }
        P.Available, P.AgeDays = function() return true end, function() return 0 end
        P.Auction, P.Typical = function(id) return now[id] end, function(id) return usual[id] end
        Pr.reagentPrice = function() return 50 end
        AskBot.Crafts.bySpell[999001] = { reagents = { { id = 2840, count = 1 }, { id = 3576, count = 1 } }, made = 1 }
        log[#log + 1] = { k = "crafted", t = 1, c = "Me-Forever", id = 2841, name = "Bronze Bar", q = 10, spell = 999001 }
        ask("what should I sell", { "Worth selling today", "Sell ", "2000c|r now, usually 1000c (+100%)",
            "Make ", "sells 300c, mats 100c (", "+185c|r each after the cut" })
        -- A sale recorded without an id (before AskBot knew it) counts by name once the id is known.
        AskBotDB.sales.ids = AskBotDB.sales.ids or {}
        AskBotDB.sales.ids["Umbra Lichen"] = 249399
        log[#log + 1] = { k = "sold", t = 2, c = "Me-Forever", name = "Umbra Lichen", q = 11, qs = "manual", price = 47450 }
        now[249399], usual[249399] = 7128, 4300
        ask("what should I sell", { "7128c|r now, usually 4314c (+65%)" })
        table.remove(log); now[249399] = nil
        -- Made by an alt: suggested on that alt, by name (Nelf was told to make an alt's Elixir).
        log[#log].c = "Alt-Forever"
        ask("what should I sell", { "Sell ", " on ", "Alt|r: sells 300c" }, { "Alt-Forever" })
        log[#log].c = "Me-Forever"
        -- A spiked product is judged at its usual price, mats at the higher of now and usual (spike bait,
        -- 2026-12-10): Bronze Bar usually 120c (spiked to 300c) isn't worth making from 100c of mats.
        usual[2841] = 120
        ask("what should I sell", "Worth selling today", { "Make " })
        usual[2841] = 250 -- still worth it at its usual price: shown at that, with the spike noted
        ask("what should I sell", { "sells 250c", "(usually; 300c now)|r, mats 100c" })
        Pr.reagentPrice = function() return 50, "AH" end
        usual[2840] = 90 -- a mat's cheap listing (50c) priced at its usual 90c: mats 140c
        ask("what should I sell", { "mats 140c (" })
        Pr.reagentPrice, usual[2841], usual[2840] = function() return 50 end, nil, nil
        -- A fresh install: nothing at login, though there is something to say.
        local before0 = #output
        AskBot.Sales.LoginTips()
        assert(#output == before0, "fresh install: no sales tips at login")
        -- Switched on: printed, with the "how to stop" hint the first time only.
        ask("sales tips on", "on")
        assert(AskBotDB.salesTips == true, "sales tips on sets the option")
        before0 = #output
        AskBot.Sales.LoginTips()
        local first = table.concat(output, "\n", before0 + 1)
        assert(first:find("Worth selling today", 1, true) and first:find("/ab sales tips off to stop this", 1, true), "tips at login with hint")
        before0 = #output
        AskBot.Sales.LoginTips()
        local second = table.concat(output, "\n", before0 + 1)
        assert(second:find("Worth selling today", 1, true) and not second:find("to stop this", 1, true), "hint only once")
        -- Auction history off: no login tips either; "what should I sell" still answers.
        AskBot.SetOption("salesLog", false)
        before0 = #output
        AskBot.Sales.LoginTips()
        assert(#output == before0, "salesLog off: no login tips")
        ask("what should I sell", "Worth selling today")
        AskBot.SetOption("salesLog", true)
        ask("sales tips off", "off")
        assert(AskBotDB.salesTips == false and AskBotDB.sales.tipsOff == nil, "sales tips off sets the option")
        local before = #output
        AskBot.Sales.LoginTips()
        assert(#output == before, "tips off: nothing at login")
        ask("sales tips on", "on")
        now[eid], now[2841] = 1100, 120 -- usual price, thin margin: nothing to say
        before = #output
        AskBot.Sales.LoginTips()
        assert(#output == before, "login tips quiet when nothing stands out")
        ask("worth selling", "Nothing you've sold before")
        -- A mats -> mats craft this character knows (never sold): its product is some recipe's reagent.
        local rid = AskBot.Crafts.list[1].reagents[1].id
        now[rid] = 400
        AskBot.Crafts.byProf.Testcraft = { { spell = 999002, item = rid, made = 1, reagents = { { id = 2840, count = 1 } } } }
        AskBotCharDB.professions = AskBotCharDB.professions or {}
        AskBotCharDB.professions.Testcraft = { recipes = {} }
        local isp, skill = IsPlayerSpell, AskBot.ProfessionSkill
        IsPlayerSpell = function(sp) return sp == 999002 end
        -- Recorded, but the character doesn't have the profession: another player's window.
        AskBot.ProfessionSkill = function() return false end
        ask("what should I sell", "Nothing you've sold before", { "sells 400c" })
        AskBot.ProfessionSkill = function(prof) return prof == "Testcraft" and 100 or false end
        ask("what should I sell", { "Make ", "sells 400c, mats 50c (" })
        assert(AskBotDB.sales.recipes["Me-Forever"][1] == 999002, "known recipes kept account-wide")
        -- Another character's saved recipes: its mats craft is suggested on it.
        IsPlayerSpell = function() return false end
        AskBot.Crafts.bySpell[999002] = AskBot.Crafts.byProf.Testcraft[1]
        AskBotDB.sales.recipes["Smith-Forever"] = { 999002 }
        ask("what should I sell", { "Make ", " on ", "Smith|r: sells 400c" })
        AskBotDB.sales.recipes["Smith-Forever"], AskBot.Crafts.bySpell[999002] = nil, nil
        ask("what should I sell", "Nothing you've sold before")
        IsPlayerSpell, AskBot.Crafts.byProf.Testcraft, AskBotCharDB.professions.Testcraft, now[rid] = isp, nil, nil, nil
        AskBot.ProfessionSkill = skill
        table.remove(log); AskBot.Crafts.bySpell[999001] = nil
        P.Available, P.Auction, P.AgeDays, P.Typical, Pr.reagentPrice = unpack(keep)
    end
    -- Crafts: each records its mats' value; a "Create All" run shares one entry.
    fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-1", 2149)
    fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-2", 2149)
    fire("UNIT_SPELLCAST_SUCCEEDED", "party1", "cast-3", 2149) -- not yours
    local c = log[#log]
    assert(#log == 7 and c.k == "crafted" and c.id == 2302 and c.q == 2 and type(c.cost) == "number" and c.c == "Me-Forever",
        "crafts recorded: " .. #log .. " " .. tostring(c.k) .. " " .. tostring(c.q))
    do -- Mats bought on the AH are costed at what you paid, oldest first; the rest at the usual price.
        local per = c.cost / 2
        local r1 = AskBot.Crafts.bySpell[2149].reagents[1]
        local usual = AskBot.Professions.reagentPrice(r1.id, true) or 0
        AskBot.Sales.AddLot({ id = r1.id, q = r1.count, price = 1000 * r1.count, t = time() })
        local before = c.cost
        fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-4", 2149)
        local want = per - usual * r1.count + 1000 * r1.count
        assert(math.abs((c.cost - before) - want) < 0.01 and c.paid, "craft at what was paid: " .. (c.cost - before) .. " vs " .. want)
        before = c.cost
        fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-5", 2149) -- the purchase is used up
        assert(math.abs((c.cost - before) - per) < 0.01, "then the usual price again")
        assert(c.q == 4 and #log == 7, "still one merged entry")
    end
    do -- A crafted mat costs the next craft what it cost to make (bars smelted from bought bars, into poniards).
        local B = AskBot.Crafts.bySpell
        B[999010] = { spell = 999010, item = 50001, made = 2, name = "Test Bar", reagents = { { id = 50003, count = 2 } } }
        B[999011] = { spell = 999011, item = 50002, made = 1, name = "Test Blade", reagents = { { id = 50001, count = 1 } } }
        AskBot.Sales.AddLot({ id = 50003, q = 2, price = 400, t = time() })
        fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-6", 999010)
        assert(log[#log].name == "Test Bar" and log[#log].cost == 400 and log[#log].q == 2, "bar from bought mats")
        fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-7", 999011)
        assert(log[#log].name == "Test Blade" and log[#log].cost == 200 and not log[#log].missing, "blade at the bar's cost: " .. tostring(log[#log].cost))
        table.remove(log); table.remove(log); B[999010], B[999011] = nil, nil
    end
    do -- Mats bought and then resold leave the list: the next craft doesn't pay for them (Kingsblood, 2026-12-20).
        local B = AskBot.Crafts.bySpell
        B[999012] = { spell = 999012, item = 50004, made = 1, name = "Test Elixir", reagents = { { id = 50005, count = 1 } } }
        AskBot.Sales.AddLot({ id = 50005, q = 2, price = 600, t = time() }) -- 3s each, resold
        AskBot.Sales.AddLot({ id = 50005, q = 1, price = 70, t = time() })
        AskBot.Sales.TakeSold({ k = "sold", id = 50005, q = 2 })
        fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-8", 999012)
        assert(log[#log].name == "Test Elixir" and log[#log].cost == 70, "resold mats not charged: " .. tostring(log[#log].cost))
        table.remove(log); B[999012] = nil
        if AskBotDB.sales.lots then AskBotDB.sales.lots[50004] = nil end
    end
    do -- Auction history off: nothing is recorded (posts, crafts, purchases, the Auctions tab).
        AskBot.SetOption("salesLog", false)
        local n, lots = #log, AskBotDB.sales.lots and AskBotDB.sales.lots[2840] and #AskBotDB.sales.lots[2840] or 0
        sellSlot = { "Elixir of Lesser Agility", 3390, 5 }
        fire("NEW_AUCTION_UPDATE")
        PostAuction(4500, 5000, 2, 5, 2)
        fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-off", 2149)
        AskBot.Sales.AddLot({ id = 2840, q = 1, price = 100, t = time() })
        AskBot.Sales.OnOwnedList()
        assert(#log == n, "salesLog off: log grew to " .. #log)
        assert((AskBotDB.sales.lots and AskBotDB.sales.lots[2840] and #AskBotDB.sales.lots[2840] or 0) == lots, "salesLog off: lot added")
        AskBot.SetOption("salesLog", true)
    end
    clock = clock + 8 * 86400
    ask("my sales", { "0 sold", "0 posted", "github.com/pannellmatt/AskBot" }, { "Elixir of Lesser Agility:", "update.cmd" })
    GetMoneyString, time = nil, nil
end

do -- The Ask window (AskPanel.lua): examples come from the help topics; ones to fill in go in the box.
    local function check(label, ok) if not ok then failures = failures + 1; print("   !! FAIL: ask window: " .. label) end end
    check("help topics exported", AskBot.HELP_TOPICS and AskBot.HELP_TOPICS[1][1] == "levelling")
    check("plain example runs", not AskBot.AskPanelNeedsInput("nearest flight master"))
    check("[quest] goes in the box", AskBot.AskPanelNeedsInput("who gives [quest]"))
    check("<name> goes in the box", AskBot.AskPanelNeedsInput("where is <name>"))
    check("setting changes go in the box", AskBot.AskPanelNeedsInput("forget prices"))
    check("minimap button on by default", AskBot.Option("minimapButton") == true)
    output = {}
    SlashCmdList.ASKBOT("minimap off")
    check("minimap off", AskBot.Option("minimapButton") == false and table.concat(output, "\n"):find("Minimap button off", 1, true))
    SlashCmdList.ASKBOT("minimap on")
    check("minimap on", AskBot.Option("minimapButton") == true)
    -- A client that can't build the window: bare /ab still gives the chat help.
    local toggle = AskBot.ToggleAskPanel
    AskBot.ToggleAskPanel = function() return false end
    output = {}
    SlashCmdList.ASKBOT("")
    check("bare /ab falls back to help", table.concat(output, "\n"):find("Topics:", 1, true))
    local opened = false
    AskBot.ToggleAskPanel = function() opened = true; return true end
    output = {}
    SlashCmdList.ASKBOT("")
    check("bare /ab opens the window", opened and #output == 0)
    AskBot.ToggleAskPanel = toggle
end

do -- Item tooltip lines (Tooltip.lua).
    local function check(label, ok, got) if not ok then failures = failures + 1; print("   !! FAIL: tooltip: " .. label .. " got " .. tostring(got)) end end
    local T = AskBot.Tooltip
    T.Reset()
    local girdle = T.SourceLine(9020)
    check("rare drop named", girdle and girdle:find("Drops from", 1, true) and girdle:find("Westfall", 1, true), girdle)
    local thread = T.SourceLine(2320)
    check("vendor named", thread and thread:find("Sold by", 1, true), thread)
    check("many droppers: no line", T.SourceLine(2589) == nil, T.SourceLine(2589))
    check("Horde vendor not shown to Alliance", T.SourceLine(999) == nil, T.SourceLine(999))
    -- AtlasLoot dungeon loot: a boss by name; trash loot (a "boss" called Trash) as trash mobs.
    local rfk = { name = "Razorfen Kraul" }
    AskBot.Loot.byItem[77701] = { { boss = { name = "Trash", instance = rfk } } }
    AskBot.Loot.byItem[77702] = { { boss = { name = "Charlga Razorflank", instance = rfk }, rate = 15 } }
    local trash, boss = T.SourceLine(77701), T.SourceLine(77702)
    check("trash drop", trash and trash:find("Drops from trash mobs in Razorfen Kraul", 1, true), trash)
    check("boss drop", boss and boss:find("Drops from Charlga Razorflank", 1, true) and boss:find("(Razorfen Kraul)", 1, true)
        and boss:find("15%", 1, true), boss)
    AskBot.Loot.byItem[77701], AskBot.Loot.byItem[77702] = nil, nil
    local legs = T.UpgradeLine(link(9001))
    check("upgrade line", legs and legs:find("AskBot:", 1, true) and legs:find("upgrade", 1, true), legs)
    check("non-gear: no upgrade line", T.UpgradeLine("|cffffffff|Hitem:2589::|h[Linen Cloth]|h|r") == nil)
    -- A tooltip gets both lines; with the option off, none.
    GameTooltip = { lines = {} }
    function GameTooltip:GetItem() return "Grills' Girdle", self.link end
    function GameTooltip:AddLine(t) self.lines[#self.lines + 1] = t end
    function GameTooltip:Show() end
    GameTooltip.link = link(9020)
    T.OnItem(GameTooltip)
    check("tooltip got lines", #GameTooltip.lines >= 1, #GameTooltip.lines)
    AskBot.SetOption("tooltipLines", false)
    GameTooltip.lines = {}
    T.OnItem(GameTooltip)
    check("option off: no lines", #GameTooltip.lines == 0, #GameTooltip.lines)
    AskBot.SetOption("tooltipLines", true)
    GameTooltip = nil
end

do -- Hints (Hints.lua): off by default; each one line, said once per change.
    local H = AskBot.Hints
    local function said(fn, ...)
        output = {}
        fn(...)
        return table.concat(output, "\n")
    end
    local function check(label, ok, got) if not ok then failures = failures + 1; print("   !! FAIL: hints: " .. label .. " got " .. tostring(got)) end end
    check("off by default", said(H.Tidy) == "" and said(H.LevelUp, 14) == "")
    local t = said(SlashCmdList.ASKBOT, "hints on")
    check("/ab hints on", t:find("best zone on level up |cff66cc33on", 1, true) and AskBot.Option("hintTidy"), t)
    t = said(H.Tidy)
    check("grey quest named", t:find("1 quest in your log is grey (little XP): ", 1, true) and t:find("which quests should I abandon", 1, true), t)
    check("grey: once per count", said(H.Tidy) == "")
    t = said(H.LevelUp, 14)
    check("level up: best zone", t:find("Level 14: best zone now |cffffd100Westfall|r.", 1, true) and t:find("where should I level", 1, true), t)
    AskBotCharDB.skinTop = nil
    check("skinning: first reading only stored", said(H.Skinning, 60) == "" and AskBotCharDB.skinTop == 16)
    check("skinning: same level, nothing", said(H.Skinning, 65) == "")
    t = said(H.Skinning, 70)
    check("skinning: higher level", t:find("Skinning 70: you can skin level 17 beasts now.", 1, true) and t:find("skinning here", 1, true), t)
    said(SlashCmdList.ASKBOT, "hints off")
    check("off: still tracked, not said", said(H.Skinning, 80) == "" and AskBotCharDB.skinTop == 18)
    AskBotCharDB.skinTop = nil
end

-- Farming: kills timed and loot counted from the game's own events ---------------------------
do
    local realExists, realGUID, realName, realGroup = UnitExists, UnitGUID, UnitName, IsInGroup
    local function check(name, ok, got)
        if not ok then failures = failures + 1; print("FAILED: farming: " .. name .. " (" .. tostring(got) .. ")") end
    end
    local function said(...)
        local from = #output + 1
        SlashCmdList.ASKBOT(...)
        return table.concat(output, "\n", from)
    end
    local target, targetName, tapped
    local function wolf(n) return "Creature-0-1-0-1-299-00000" .. n end
    function UnitExists(u) if u == "target" then return target ~= nil end return realExists(u) end
    function UnitGUID(u) if u == "target" then return target end return realGUID(u) end
    function UnitName(u) if u == "target" then return targetName end return realName(u) end
    function UnitIsTapDenied() return tapped end
    local slots, empty = {}, {}
    function GetNumLootItems() return #slots end
    function GetLootSourceInfo(i) return unpack(slots[i].src) end
    function GetLootSlotLink(i) return slots[i].id and ("|Hitem:" .. slots[i].id .. "::|h[x]|h") end
    function GetLootSlotInfo(i) return nil, slots[i].money or "x" end
    function CanLootUnit(guid) return not empty[guid], true end
    function GetSpellInfo(id) return id == 8613 and "Skinning" or id == 8617 and "Skinning" or "Other" end
    AskBotDB.farm = nil
    fire("PLAYER_ENTERING_WORLD")
    check("nothing yet", said("farm"):find("No kills timed yet", 1, true))

    -- A 10 s fight every 25 s: fight, loot (both loot events), run on.
    local function kill(n, how)
        target, targetName = wolf(n), "Young Wolf"
        fire("PLAYER_TARGET_CHANGED")
        fire("PLAYER_REGEN_DISABLED")
        advance(10)
        if how ~= "died" then fire("PARTY_KILL", "Player-1-0001", wolf(n)) end
        fire("UNIT_DIED", wolf(n))
        fire("CHAT_MSG_COMBAT_XP_GAIN", "Young Wolf dies, you gain 90 experience. (+30 exp Rested bonus)")
        fire("PLAYER_REGEN_ENABLED")
        advance(2)
        if not empty[wolf(n)] then
            slots = { { money = "1 Silver\n5 Copper", src = { wolf(n), 105 } }, { id = 2589, src = { wolf(n), 2 } } }
            fire("LOOT_READY"); fire("LOOT_OPENED")
        end
        advance(13)
    end
    empty[wolf(3)] = true
    for n = 1, 4 do kill(n) end
    local char = AskBotDB.farm.chars.Me or select(2, next(AskBotDB.farm.chars))
    local e = char.kills[299][20]
    check("fights timed", e.n == 4 and math.abs(e.f - 40) < 0.01, e.n .. "/" .. e.f)
    check("no pace from under 5 kills", e.p == 0 and said("farm"):find("5 or more in a row", 1, true), e.p)
    kill(5, "died") -- a pet's kill: told only as a death
    check("pace once 5 in a row, all gaps", e.n == 5 and e.p == 4 and math.abs(e.s - 100) < 0.01, e.n .. "/" .. e.p .. "/" .. e.s .. "/" .. e.f)
    check("xp without the rested bonus", e.x == 5 and e.xs == 300, e.xs)
    local function xp(text, before, after)
        advance(1)
        local rested = before
        GetXPExhaustion = function() return rested end
        fire("PLAYER_REGEN_DISABLED")
        rested = after
        before = e.xs
        fire("CHAT_MSG_COMBAT_XP_GAIN", "Young Wolf dies, you gain 90 experience." .. text)
        advance(1)
        GetXPExhaustion = nil
        e.x = e.x - 1
        local got = e.xs - before
        e.xs = before
        return got
    end
    check("bonus without a plus", xp(" (45 exp Rested bonus)", 900, 900) == 45)
    check("rested, bonus not told", xp("", 900, 810) == 45)
    check("the last of the rested XP", xp("", 30, 0) == 60)
    check("rested XP not used", xp("", 2, 2) == 90)
    check("not rested", xp("") == 90)
    check("last XP message kept", said("debug farm"):find("you gain 90 experience. [rested 0 > 0]", 1, true))
    AskBotDB.farm.v = 1
    fire("CHAT_MSG_COMBAT_XP_GAIN", "Young Wolf dies, you gain 60 experience.")
    advance(1)
    check("XP from before the fix forgotten", AskBotDB.farm.v == 3 and e.x == 1 and e.xs == 60 and e.n == 5, e.xs)
    local loot = AskBotDB.farm.loot[299]
    check("each corpse once, the empty one too", loot.n == 5 and loot.c == 420, loot.n .. "/" .. loot.c)
    check("times and count of an item", loot.i[2589][1] == 4 and loot.i[2589][2] == 8)
    do local t = said("farm"); check("kills an hour", t:find("144|r kills and ", 1, true), t) end

    fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", 8617)
    slots = { { id = 2318, src = { wolf(5), 1 } } }
    fire("LOOT_OPENED")
    check("skinning kept apart", AskBotDB.farm.skin[299].i[2318][2] == 1 and loot.n == 5 and not loot.i[2318])

    -- Two corpses in one window share the coin.
    slots = { { money = "10 Copper", src = { wolf(6), 5, wolf(7), 5 } } }
    advance(5); fire("LOOT_OPENED")
    check("coin shared out", loot.n == 7 and loot.c == 430, loot.c)

    advance(200); kill(8)
    check("a break is no gap", e.p == 4 and e.n == 6, e.p)
    fire("PLAYER_REGEN_DISABLED"); target, tapped = wolf(9), true
    fire("PLAYER_TARGET_CHANGED"); fire("UNIT_DIED", wolf(9)); fire("UNIT_DIED", wolf(10))
    check("others' kills left out", e.n == 6, e.n)
    tapped = nil
    issecretvalue = function(v) return v == "secret" end
    fire("PARTY_KILL", "Player-1-0001", "secret"); fire("CHAT_MSG_COMBAT_XP_GAIN", "secret")
    check("unreadable values skipped", e.n == 6 and said("debug farm"):find("1 unreadable", 1, true))
    issecretvalue = nil
    IsInGroup = function() return true end
    kill(11)
    check("nothing in a group", e.n == 6 and loot.n == 8, e.n .. "/" .. loot.n)
    IsInGroup = realGroup
    AskBot.SetOption("farmLog", false); kill(12)
    check("nothing when switched off", e.n == 6 and said("farm"):find("is off", 1, true))
    AskBot.SetOption("farmLog", true)
    -- Extra buffs: long ones that aren't your own spells; not readable in combat.
    local buffs, hidden, savedAuras, savedSecrets, savedSpellInfo = {}, false, C_UnitAuras, C_Secrets, GetSpellInfo
    C_UnitAuras = { GetAuraDataByIndex = function(_, i) if hidden then error("secret") end return buffs[i] end }
    C_Secrets = { ShouldAurasBeSecret = function() return hidden end }
    GetSpellInfo = function(s) if s == "Lightning Shield" or type(s) == "number" then return "Lightning Shield" end end
    local function buff(name, lasts, left) return { name = name, spellId = 1, duration = lasts, expirationTime = GetTime() + left } end
    buffs = { buff("Lightning Shield", 600, 600), buff("Lucky Proc", 15, 15), buff("Mount", 0, 0) }
    fire("UNIT_AURA", "player")
    check("own and short buffs aren't extra", #AskBot.Farm.ExtraBuffs() == 0, table.concat(AskBot.Farm.ExtraBuffs(), ","))
    advance(300)
    local function usual() return char.kills[299][20].n end
    local before = usual()
    kill(20)
    check("usual kill", usual() == before + 1 and not char.kills[299][20].b)
    buffs[4] = buff("Well Fed", 900, 40)
    fire("UNIT_AURA", "player")
    check("named in debug", said("debug farm"):find("Extra buffs: Well Fed", 1, true))
    hidden = true
    kill(21)
    local b = char.kills[299][20].b
    check("buffed kill kept apart", usual() == before + 1 and b and b.n == 1 and b.x == 1 and b.xs == 60, b and b.xs)
    advance(20); kill(22) -- it has run out by now, though the game still hides buffs
    check("until it runs out", usual() == before + 2 and b.n == 1, usual())
    C_UnitAuras, C_Secrets, GetSpellInfo = savedAuras, savedSecrets, savedSpellInfo
    advance(3600)

    -- Saved sessions: 25 s a kill, coin 105 and 2 cloth a corpse, 60 XP and 30 rested.
    do
        local savedTime, savedZone, savedPos, savedInfo, zone = time, C_Map.GetBestMapForUnit, C_Map.GetPlayerMapPosition, C_Map.GetMapInfo, 1436
        time = function() return math.floor(1800000000 + GetTime()) end
        C_Map.GetBestMapForUnit = function() return zone end
        -- 9999: a cave in 1429.
        C_Map.GetMapInfo = function(id) if id == 9999 then return { name = "Cave", mapType = 5, parentMapID = 1429 } end return savedInfo(id) end
        C_Map.GetPlayerMapPosition = function() return { x = 0.4, y = 0.6 } end
        local f = AskBotDB.farm
        f.now, f.sessions = nil, nil
        local n = 100
        local function kills(count) for _ = 1, count do n = n + 1; kill(n) end end
        kills(9)
        check("still open", f.now and f.now.n == 9 and not f.sessions)
        zone = 1429; kills(1)
        check("under 10 kills not kept, another zone starts anew", not f.sessions and f.now.n == 1 and f.now.map == 1429)
        zone = 9999; kills(3); zone = 1429
        advance(400); kills(7) -- a break, not the end
        local s = f.now
        check("kills and place", s.n == 11 and s.mobs[299] == 11 and math.abs(s.x - 40) < 0.01 and math.abs(s.y - 60) < 0.01, s.n)
        check("a break isn't counted", math.abs(s.s - (10 + 3 * 25 + 10 + 6 * 25)) <= 2, s.s)
        check("coin, loot and XP", s.c == 11 * 105 and s.items[2589] == 22 and s.xp == 660 and s.r == 330, s.c .. "/" .. s.xp .. "/" .. s.r)
        check("mob named", f.names[299] == "Young Wolf")
        fire("PLAYER_ENTERING_WORLD"); kills(1)
        check("goes on after a /reload", f.now == s and s.n == 12)
        advance(700); kills(1)
        check("10 minutes without a kill ends it", #f.sessions == 1 and f.sessions[1] == s and f.now.n == 1)
        kills(9); said("farm reset")
        check("reset ends it", #f.sessions == 2 and not f.now and f.sessions[2].n == 10)
        time, C_Map.GetBestMapForUnit, C_Map.GetPlayerMapPosition, C_Map.GetMapInfo = savedTime, savedZone, savedPos, savedInfo
    end
    said("farm reset")
    check("reset", said("farm"):find("No kills timed yet", 1, true))
    UnitExists, UnitGUID, UnitName, IsInGroup, CanLootUnit = realExists, realGUID, realName, realGroup, nil
end

-- Where to farm, ranked with your own kill times ----
do
    local savedFarm, savedMax, realTables, savedSell, savedADB = AskBotDB.farm, AskBotDB.maxResults, AskBot.FarmTables, AskBot.Prices.VendorSell, AuctionDB
    AskBotDB.farm, AskBotDB.maxResults = nil, 3
    ask("best farm", { "Best gold farms for level 20:", "an hour" }) -- the real tables
    AskBot.Prices.VendorSell = function() return 0 end
    local realTime = time
    time = os.time
    local t = time()
    local function row(id, name, lo, hi, spawns, copper, skin, xp, drops)
        return table.concat({ id, name, lo, hi, 300, copper, 1e6, xp, "1436,50,50," .. spawns .. ",5", skin, drops, "" }, "|"):gsub("1e%+06", "1000000"), nil
    end
    local function tables(list) AskBot.FarmTables = { mobs = list, items = { "2589:?,12589:?" } } end
    AuctionDB = { PlayerHouse = function() return "Alliance" end, SavedHouse = function() return { items = {}, scans = { { t - 7200 } } } end, RecentHistory = function() return {} end }
    local data = {
        (row(1, "Rich Wolf", 18, 19, 20, 100, "", "", "2589:10")),
        (row(2, "Poor Wolf", 20, 21, 20, 50, "", "20:150", "2589:50,12589:0.09")),
        (row(3, "High Wolf", 30, 31, 20, 999, "", "", "2589:99.99")),
        (row(4, "Lone Wolf", 20, 20, 2, 999, "", "", "2589:99.99")),
        (row(5, "Few Wolves", 20, 20, 5, 90, "", "", "12589:99.99")) }
    tables(data)
    -- Guessed: 20 + 4 + 5 s a kill; Few Wolves by respawns, 300 / 5 s.
    local text = ask("best farm", { "Best gold farms for level 20:", "Rich Wolf|r lvl 18-19: 1g 24s an hour", "Poor Wolf|r lvl 20-21: 62s 6c an hour",
        "Few Wolves|r lvl 20: 54s an hour", "Guessing 20 s a fight until 5 normal mobs", "AH prices are 2 h old.", "Westfall 50.0, 50.0" },
        { "High Wolf", "Lone Wolf", "your pace", "other continent" })
    if not text:find("Westfall 50.0, 50.0 %([%d,]+ yds, ") then failures = failures + 1; print("   !! FAIL: farm without a distance") end
    if not (text:find("Rich Wolf", 1, true) < text:find("Poor Wolf", 1, true)) then failures = failures + 1; print("   !! FAIL: farm order") end
    if lastPinTitle ~= "Rich Wolf (farm)" then failures = failures + 1; print("   !! FAIL: best farm pinned: " .. tostring(lastPinTitle)) end
    -- Vendor prices only: a cloth is worth 200 on the AH and 100 at a vendor.
    do
        local savedAH, vendorSell = AuctionDB, AskBot.Prices.VendorSell
        local points = {}
        for d = 0, 7 do points[#points + 1] = { t - 7300 - (7 - d) * 86400, 200, 200, d % 2 == 0 and 30000 or 100 } end
        AuctionDB = { PlayerHouse = savedAH.PlayerHouse, SavedHouse = function() return { items = {}, scans = { { t - 7300 } } } end, RecentHistory = function(_, id) return id == 2589 and points or {} end }
        AskBot.Prices.VendorSell = function(id) return id == 2589 and 100 or 0 end
        -- 124.1 kills an hour: Poor Wolf 50 + 0.5 * 100, Rich Wolf 100 + 0.1 * 100.
        local vendorText = { "Rich Wolf|r lvl 18-19: 1g 36s an hour", "Poor Wolf|r lvl 20-21: 1g 24s an hour", "Coin and vendor prices only." }
        for _, q in ipairs({ "best vendor farm", "vendor farm", "best farm for vendor gold", "where should I farm for the vendor", "farm vendor gold", "best farm vendor only" }) do
            ask(q, { "Best farms for vendor gold at level 20:", "[best farm]", unpack(vendorText) }, { "AH prices are", "No AH scan" })
        end
        ask("where should I grind for vendor gold", { "Grinding for vendor gold at level 20:", unpack(vendorText) }, { "for XP", "Few Wolves", "AH prices are" })
        if lastPinTitle ~= "Rich Wolf (farm)" then failures = failures + 1; print("   !! FAIL: vendor grind pinned: " .. tostring(lastPinTitle)) end
        -- And the AH counts again in the next answer.
        local ah = ask("best farm", { "Best gold farms for level 20:", "AH prices are 2 h old.", "[best vendor farm]" }, { "Coin and vendor", "Poor Wolf|r lvl 20-21: 1g 24s an hour" })
        if not (ah:find("Poor Wolf", 1, true) < ah:find("Rich Wolf", 1, true)) then failures = failures + 1; print("   !! FAIL: AH farm order") end
        if not AskBot.IsPersonalQuestion("best vendor farm") then failures = failures + 1; print("   !! FAIL: vendor farms are personal") end
        AuctionDB, AskBot.Prices.VendorSell = savedAH, vendorSell
    end
    ask("where should I grind", { "Grinding for gold at level 20:", "Rich Wolf", "Grinding for XP at level 20 (pinned):", "Poor Wolf|r lvl 20-21: 18,621 XP an hour, 62s 6c an hour" }, { "Few Wolves" })
    if lastPinTitle ~= "Poor Wolf (farm)" then failures = failures + 1; print("   !! FAIL: XP grind pinned: " .. tostring(lastPinTitle)) end
    ask("farm linen cloth", { "Farming |cffffd100Linen Cloth|r at level 20:", "Poor Wolf|r lvl 20-21: 62 an hour, 62s 6c an hour in all", "Rich Wolf|r lvl 18-19: 12 an hour",
        "[what drops Linen Cloth]" }, { "Few Wolves", "High Wolf" })
    ask("where can I farm |cffffffff|Hitem:2589::|h[Linen Cloth]|h|r", "Farming |cffffd100Linen Cloth|r")
    ask("what drops linen cloth", "Linen Cloth", { "Farming" })
    ask("farm coarse thread", nil, { "Farming" }) -- no mob here drops it
    -- The other side's home zones are left out; a mob with a spot elsewhere is ranked there, once.
    data[6] = ((row(6, "Barrens Boar", 20, 20, 20, 500, "", "", "")):gsub("|1436,", "|1413,"))
    data[7] = ((row(1, "Rich Wolf", 18, 19, 20, 400, "", "", "2589:10")):gsub("|1436,", "|1411,"))
    tables(data)
    ask("best farm", { "Rich Wolf|r lvl 18-19: 1g 24s an hour", "Westfall" }, { "Barrens Boar", "Durotar" })
    faction = "Horde"
    ask("best farm", { "Barrens Boar", "The Barrens 50.0, 50.0", "Durotar" }, { "Westfall" })
    faction = "Alliance"
    data[6], data[7] = nil, nil
    tables(data)
    -- Your own times: 10 s fights, 25 s from kill to kill.
    AskBotDB.farm = { v = 1, loot = {}, skin = {}, chars = { [AskBot.Farm.CharKey()] = { kills = {
        [1] = { [20] = { n = 100, f = 1000, p = 100, s = 2500, x = 0, xs = 0 }, [10] = { n = 99, f = 9999, p = 0, s = 0, x = 0, xs = 0 } } } } } }
    ask("best farm", { "Rich Wolf|r lvl 18-19: 1g 44s an hour |cff66cc33(your pace)", "Poor Wolf|r lvl 20-21: 72s an hour -", "Your pace: 10.0 s a fight over 100 normal mobs" })
    -- With an extra buff on now, the kills made with one count; without enough of them, all do.
    local realBuffs, kills = AskBot.Farm.ExtraBuffs, AskBotDB.farm.chars[AskBot.Farm.CharKey()].kills
    AskBot.Farm.ExtraBuffs = function() return { "Well Fed" } end
    kills[1][20].b = { n = 4, f = 20, p = 0, s = 0, x = 0, xs = 0 }
    ask("best farm", "Your pace: 9.8 s a fight over 104 normal mobs.")
    kills[1][20].b = { n = 50, f = 250, p = 50, s = 1000, x = 0, xs = 0 }
    ask("best farm", { "Rich Wolf|r lvl 18-19: 1g 80s an hour |cff66cc33(your pace)", "Your pace: 5.0 s a fight over 50 normal mobs, with extra buffs like now." })
    -- Enough buffed fights but few in a row: the time between them comes from all kills, not a guess.
    kills[1][20].b = { n = 5, f = 25, p = 4, s = 100, x = 0, xs = 0 }
    local pace = AskBot.FarmFinder.Pace(20)
    if not (pace.fight == 5 and pace.buffed and pace.other > 9 and pace.other < 12) then failures = failures + 1; print("   !! FAIL: time between buffed fights", pace.fight, pace.other) end
    AskBot.Farm.ExtraBuffs = realBuffs
    ask("best farm", "Your pace: 10.0 s a fight over 100 normal mobs.")
    tables({})
    ask("best farm", "I don't know a farm for level 20.")
    tables(data)
    AuctionDB = nil
    ask("best farm", "No AH scan by AHDB")
    if not AskBot.IsPersonalQuestion("where should I farm") then failures = failures + 1; print("   !! FAIL: farms are personal") end
    time = realTime
    AskBotDB.farm, AskBotDB.maxResults, AskBot.FarmTables, AskBot.Prices.VendorSell, AuctionDB = savedFarm, savedMax, realTables, savedSell, savedADB
end

-- What a kill is worth, by hand (FarmData.lua), and the real tables it ships with.
do
    local function check(what, ok, got) if not ok then failures = failures + 1; print("   !! FAIL: farm data: " .. what, got) end end
    local Data, real, savedFarm, savedADB, savedSell = AskBot.FarmData, AskBot.FarmTables, AskBotDB.farm, AuctionDB, AskBot.Prices.VendorSell
    local list, seen, bad = Data.List(), {}, 0
    for _, m in ipairs(list) do
        seen[m.id] = true
        if not (m.min and m.max and m.respawn and m.map and m.x and m.y and m.spawns >= 2.9 and m.walk and m.loot.coin) then bad = bad + 1 end
    end
    local n = 0
    for _ in pairs(seen) do n = n + 1 end
    check("every row is read", n == #real.mobs and n > 1000 and bad == 0, n .. " of " .. #real.mobs .. ", bad " .. bad)

    AskBot.Prices.VendorSell = function() end
    AskBot.FarmTables = { mobs = { "1|Test Wolf|18|19|300|100|90|19:290|1436,50,48.3,20,5|77:50|88:0.5,2589:50|2:1,3;4:2" }, items = { "77:20,88:1000v,2589:10,9000:5000v" } }
    AskBotDB.farm, AuctionDB = nil, nil
    local m = Data.List()[1]
    check("no scan", Data.Refresh() == nil)
    -- Coin 100, cloth 0.5 * 10, thing 0.005 * 1000; skin 0.5 * 20. Rare: 77 and 9000 at 0.02%, 88 at 0.04%.
    local rare = 0.0002 * (20 + 5000) + 0.0004 * 1000
    check("at vendor prices", math.abs(Data.Value(m, 100) - 110 - rare) < 0.001 and math.abs(Data.Value(m, 100, true) - 120 - rare) < 0.001, Data.Value(m, 100))
    local day, points = 86400, {}
    -- Four a day gone of 100: 0.6 sold, 0.3 of them yours. So 100 * 0.6 * 0.3 = 18 a day at up to 95 copper.
    for d = 0, 7 do points[#points + 1] = { d * day, 100, 100, d % 2 == 0 and 300 or 100 } end
    AuctionDB = { PlayerHouse = function() return "Alliance" end, SavedHouse = function() return { items = {}, scans = { { 7 * day } } } end,
        RecentHistory = function(_, id) return id == 2589 and points or {} end }
    check("the scan's time", Data.Refresh() == 7 * day)
    local quote, sold = Data.Stats(points, 7 * day)
    check("price and sales", quote == 100 and math.abs(sold - 600 / 6 * 0.6) < 0.001, sold)
    -- 100 kills an hour, 2 hours: 100 cloths; the AH takes 18 at 95 * (1 - 0.15), the rest go to the vendor at 10.
    local want = 100 + 5 + rare + (18 * 95 * 0.85 + 82 * 10) / 200
    local copper, best = Data.Value(m, 100)
    check("at the AH's", math.abs(copper - want) < 0.001 and best[1][1] == 2589, copper .. " not " .. want)
    -- 100 corpses of your own: cloth on 80, 2 at a time; coin 200.
    AskBotDB.farm = { loot = { [1] = { n = 100, c = 20000, i = { [2589] = { 80, 160 } } } } }
    AuctionDB = nil
    Data.Refresh()
    local coin, cloth = (100 * 100 + 200 * 100) / 200, 0.65 * 161 / 81 * 10
    check("your own loot", math.abs(Data.Value(m, 100) - (coin + cloth + 5 + rare)) < 0.001, Data.Value(m, 100))
    check("how many a kill", math.abs(Data.PerKill(m, 2589) - 0.65 * 161 / 81) < 0.001 and Data.PerKill(m, 88) == nil and Data.PerKill(m, 5) == nil)
    AskBot.FarmTables, AskBotDB.farm, AuctionDB, AskBot.Prices.VendorSell = real, savedFarm, savedADB, savedSell
end

-- The mountains between Loch Modan and the Wetlands: on foot only through Dun Algaz (real map positions).
do
    local D = AskBot.Data
    local real = { [1424] = { 18.70, -0.046920, 33.31, -0.031291 }, [1432] = { -244.10, -0.054393, -73.02, -0.036486 }, [1437] = { -78.07, -0.036317, -9.48, -0.024216 } }
    local saved, savedFms = hbd.GetWorldCoordinatesFromZone, D.FlightMasters
    hbd.GetWorldCoordinatesFromZone = function(_, x, y, map)
        local m = real[map]
        if m then return (x * 100 - m[3]) / m[4], (y * 100 - m[1]) / m[2], 0 end
    end
    local function upvalue(f, name) for i = 1, 60 do local n, v = debug.getupvalue(f, i); if n == name then return v end end end
    local graphs = upvalue(upvalue(D.Rank, "transportGraph"), "graphs")
    local savedGraphs = {}
    for k, v in pairs(graphs) do savedGraphs[k] = v; graphs[k] = nil end
    local function check(what, ok, got) if not ok then failures = failures + 1; print("   !! FAIL: Dun Algaz: " .. what, got) end end
    local function fm(id, map, x, y) return { id = id, name = "fm", spawns = { { uiMapId = map, wx = x, wy = y, inst = 0 } } } end
    local ironforge, thelsamar = fm(1573, 1455, -1155, -4821), fm(1572, 1432, -2930, -5425)
    D.FlightMasters = function() return { ironforge, thelsamar } end
    local function route(x, y)
        local r = D.Rank({ { name = "Watchman", spawns = D.SpawnsFromMapPoints({ { 1424, 78.7, 42.0 } }) } }, { x = x, y = y, inst = 0 })[1]
        return D.RouteText(r.steps), r.time / 60
    end
    local d = D.WalkDistance(0, -1155, -4821, -577, -3711)
    check("Ironforge to Menethil isn't straight", d > 3500 and d < 6000, d)
    check("both ways the same", math.abs(d - D.WalkDistance(0, -577, -3711, -1155, -4821)) < 1)
    check("same side is straight", math.abs(D.WalkDistance(0, -2930, -5425, -2930, -5325) - 100) < 1)
    local text, minutes = route(-2900, -5300)
    print("   Loch Modan > Hillsbrad: " .. text .. string.format(" (%.1f min)", minutes))
    check("not by Ironforge", not text:find("fly", 1, true), text)
    check("the run is told before a boat", not text:find("boat", 1, true) or text:find("run to Menethil Harbor, boat Menethil Harbor > Southshore", 1, true), text)
    text, minutes = route(-1000, -3700) -- in the Wetlands
    print("   Wetlands > Hillsbrad: " .. text .. string.format(" (%.1f min)", minutes))
    for k in pairs(graphs) do graphs[k] = nil end
    for k, v in pairs(savedGraphs) do graphs[k] = v end
    hbd.GetWorldCoordinatesFromZone, D.FlightMasters = saved, savedFms
end

-- Worn gear for the planner's Upgrade Finder: saved at logout.
do
    local function check(name, ok, got) if not ok then failures = failures + 1; print("   !! FAIL: worn gear: " .. name .. " (" .. tostring(got) .. ")") end end
    local W = AskBot.Worn
    check("worn key: plain", W.Key("|cff1eff00|Hitem:2140:0:0:0:0:0:0:0:20|h[Carving Knife]|h|r") == "2140")
    check("worn key: no suffix fields", W.Key("item:2140") == "2140")
    check("worn key: suffix", W.Key("|Hitem:2140:15:0:0:0:0:12718:99:20|h[x]|h") == "2140:12718")
    check("worn key: empty fields", W.Key("|Hitem:2140::::::12718:99:20|h[x]|h") == "2140:12718")
    check("worn key: Forever's bonus", W.Key("|Hitem:9775::::::::20:1489:::1:12733::::::|h[x]|h") == "9775:12733")
    check("worn key: bonus and modifiers", W.Key("item:6584::::::::20:1489::1:1:12732:1:28:5242:::::") == "6584:12732")
    check("worn key: no bonus", W.Key("item:5195::::::::20:1489:::::::::") == "5195")
    AskBotDB.worn = nil
    local real, realDone = GetInventoryItemLink, C_QuestLog and C_QuestLog.GetAllCompletedQuestIDs
    GetInventoryItemLink = function() return nil end
    W.Save()
    check("nothing readable saves nothing", AskBotDB.worn == nil)

    GetInventoryItemLink = function(_, slot) return slot == 1 and "|Hitem:2140::::::12718:1:20|h[x]|h" or nil end
    C_QuestLog = C_QuestLog or {}
    C_QuestLog.GetAllCompletedQuestIDs = function() return { 5, 9 } end
    local realSkills = AskBot.Gear.Skills
    AskBot.Gear.Skills = function() return { Maces = true, Tailoring = true, Cooking = true } end
    W.NoteSkills()
    AskBot.Gear.Skills = function() return {} end -- as at logout
    W.Save()
    AskBot.Gear.Skills = realSkills
    GetInventoryItemLink, C_QuestLog.GetAllCompletedQuestIDs = real, realDone
    local w = AskBotDB.worn and AskBotDB.worn[AskBot.Farm.CharKey()] or {}
    check("worn gear saved", w.items and w.items[1] == "2140:12718" and w.items[2] == nil and w.class and w.level and #w.quests == 2, w.class)
    local skills = "," .. table.concat(w.skills or {}, ",") .. ","
    check("skills remembered from before logout", skills:find(",Maces,") and skills:find(",Tailoring,") and not skills:find("Cooking"), skills)
    AskBotDB.worn = nil
end

-- planner/gear.json must carry Gear.lua's weights: the page and /ab upgrades agree.
do
    local function check(name, ok, got) if not ok then failures = failures + 1; print("   !! FAIL: worn gear: " .. name .. " (" .. tostring(got) .. ")") end end
    local f = io.open((arg[1] or ".") .. "/planner/gear.json", "rb")
    local text = f and f:read("*a") or ""
    if f then f:close() end
    for class, specs in pairs(AskBot.Gear.SPECS) do
        for _, s in ipairs(specs) do
            for k, v in pairs(s.weights) do
                local block = text:match('"name":"' .. s.name:gsub("%p", "%%%0") .. '","weights":(%b{})', (text:find('"' .. class .. '":{"default"', 1, true)))
                if not block or not (block:gsub("}", ","):find('"' .. k .. '":' .. tostring(v) .. ",", 1, true)) then
                    check("gear.json has Gear.lua's weights (else: node tools/build_gear.js)", false, class .. " " .. s.name .. " " .. k)
                end
            end
        end
    end
end

-- What an ordinary mob drops (MobDrops.lua), names spelt nearly right (Spelling.lua), questions without an answer.
do
    local function check(what, ok, got) if not ok then failures = failures + 1; print("   !! FAIL: " .. what .. " (" .. tostring(got) .. ")") end end
    local real, savedFarm, savedMissed, savedADB = AskBot.FarmTables, AskBotDB.farm, AskBotDB.missed, AuctionDB
    AskBotDB.farm, AskBotDB.missed, AuctionDB = nil, nil, nil
    AskBot.FarmTables = { mobs = { "10|Defias Thug|9|10|300|20|90||1436,45,45,20,5|2318:40|2589:30,9030:2|1:1" }, items = { "9020:5000v,2589:13,9030:1v,2318:15" } }
    -- Linen at the AH's 9s less 5%.
    ask("what does defias thug drop", { "Defias Thug|r lvl 9-10 drops", "[Linen Cloth]", "30%", "8s 55c", "a kill at vendors", "Rare: ", "0.01%", "50s", "Skinning: ", "40%",
        "Westfall 45.0, 45.0" }, { "AtlasLoot", "couldn't find" })
    ask("defias thug drops", "Defias Thug|r lvl 9-10 drops")
    ask("linen cloth drops", "Linen Cloth|r drops from")
    ask("what does vancleef drop", "Edwin VanCleef|r (The Deadmines) drops:")
    ask("what does defais thug drop", { "Showing", "defias thug", "for \"defais thug\"", "Defias Thug|r lvl 9-10 drops" })

    -- An elite the tables leave out: Questie's drops, looked up over a few frames.
    npcs[9448] = { "Hogger", nil, 0, nil, { [W] = { { 30, 30 } } }, 11, 11 }
    table.insert(AskBot.Data.npcNames, { "hogger", 9448, "Hogger" })
    table.insert(items[9030].npcDrops, 9448)
    local function frame() for _ = 1, 10 do for _, f in ipairs(frames) do if f.scripts.OnUpdate then f.scripts.OnUpdate(f) end end end end
    local from = #output + 1
    ask("what does hogger drop")
    frame()
    local text = table.concat(output, "\n", from)
    check("an elite's drops from Questie", text:find("Hogger|r drops, as far as Questie knows", 1, true) and text:find("Strange Note", 1, true), text)
    local lines = AskBot.AnswerFor("what does hogger drop", { name = "Guildie", class = "MAGE", level = 20 })
    check("someone else's question gets its answer now or not at all", lines[1] and lines[1]:find("I don't know what", 1, true), lines[1])
    npcs[9448] = nil
    table.remove(AskBot.Data.npcNames)
    table.remove(items[9030].npcDrops)

    ask("where can i mine coper", { "Showing", "for \"coper\"", "Copper Vein" }, { "couldn't find" })
    ask("where is gryan stoutmantel", { "Showing", "Gryan Stoutmantle|r" }, { "Sorry" })
    ask("where can i get linen cloths", "Linen Cloth|r drops from", { "couldn't find" })
    ask("nearest alchmy trainer", { "Showing", "for \"alchmy trainer\"", "Alchemy trainer" }, { "Sorry" })
    ask("where can i mine copper", "Copper Vein", { "Showing" })
    ask("get to deadmine", { "Showing", "Quickest way to |cffffd100The Deadmines" }, { "couldn't find" })
    ask("how to get to gryan stoutmantle", "Gryan Stoutmantle|r", { "couldn't find", "Showing" })
    ask("how to get to sesame street", "anything called \"sesame street\"", { "Showing" })
    AskBotDB.missed = nil
    ask("how do i get to redrige", { "Showing", "Quickest way to |cffffd100Redridge Mountains" })
    check("a name spelt right is left alone", AskBot.Spelling.Fix("linen cloth", "drop") == nil and AskBot.Spelling.Fix("thanks") == nil)
    check("a name that was found in the end isn't missed", AskBotDB.missed == nil, AskBotDB.missed and AskBotDB.missed[1] and AskBotDB.missed[1].q)

    ask("missed", "No questions I couldn't answer")
    for _ = 1, 2 do ask("What is the meaning of life?", "Sorry", { "Showing" }) end
    ask("who gives zorblax fizzwhip", "couldn't find a quest", { "Showing" })
    ask("missed", { "[what is the meaning of life]", " x2", "[who gives zorblax fizzwhip]" })
    AskBot.AnswerFor("what is love", { name = "Guildie", class = "MAGE", level = 20 })
    check("other players' questions aren't kept", #AskBotDB.missed == 2, #AskBotDB.missed)
    ask("missed clear", "Forgot")
    check("cleared", AskBotDB.missed == nil)
    -- An answer called from a link, outside a question, still says what it couldn't find.
    local n = #output
    AskBot.Quests.answerQuest("zorblax fizzwhip", "auto")
    check("said outside a question too", #output == n + 1, #output - n)
    local dist = AskBot.Spelling.Distance
    check("letters off", dist("coper", "copper", 2) == 1 and dist("mantel", "mantle", 1) == 1 and dist("abcd", "wxyz", 2) == nil and dist("same", "same", 1) == 0)
    AskBot.FarmTables, AskBotDB.farm, AskBotDB.missed, AuctionDB = real, savedFarm, savedMissed, savedADB
end

-- Common.lua: levels, XP to level, what you can craft, mailboxes, how long to a place, and what to ask instead.
do
    local function check(name, ok, got) if not ok then failures = failures + 1; print("   !! FAIL: common: " .. name .. " (" .. tostring(got) .. ")") end end
    local keep = { AskBotCharDB.professions, AskBotDB.farm, AskBotDB.missed, AskBot.ProfessionSkill, UnitXP, UnitXPMax, GetXPExhaustion, GetMaxPlayerLevel }
    AskBotDB.missed, AskBotDB.farm = nil, nil

    for _, q in ipairs({ "what level is deadmines", "what level is the deadmines?", "vc level", "deadmines levels", "what level should I be for vc" }) do
        ask(q, { "The Deadmines|r: level ", "[quests]" }, { "Sorry", "don't know" })
    end
    ask("what level is defias thug", "Defias Thug|r: level 9-10.")
    ask("what level is stormwind", "Stormwind City|r is a city")
    ask("what level is deadmins", { "Showing", "The Deadmines|r: level " })
    ask("what level is zorblax fizzwhip", "I don't know what level \"zorblax fizzwhip\" is.")
    ask("zones for my level", nil, { "I don't know what level", "is a city" })
    C_Map.GetMapLevels = function(map) if map == 1436 then return 10, 20 end return 0, 0 end
    ask("what level is westfall", "Westfall|r: level 10-20.")
    ask("westfall level range", "Westfall|r: level 10-20.")
    C_Map.GetMapLevels = nil
    local lo, hi = AskBot.Data.LevelBand({ 10, 12, 13, 60 })
    check("a stray level doesn't stretch the band", lo == 10 and hi == 13, tostring(lo) .. "-" .. tostring(hi))

    ask("how long to redridge", { "Quickest way to |cffffd100Redridge Mountains|r, ~" }, { "Sorry" })
    ask("how far is the deadmines", "Quickest way to |cffffd100The Deadmines|r, ")
    ask("how far away is gryan stoutmantle", "Gryan Stoutmantle|r", { "Sorry" })

    ask("where is the mailbox", { "Nearest Mailbox:", "Westfall 52.0, 53.0", "Stormwind City 60.0, 60.0" }, { "Orgrimmar", "Westfall 51.0" })
    ask("nearest mail box", "Westfall 52.0, 53.0")
    faction = "Horde"
    ask("mailbox", { "Westfall 51.0, 50.0" }, { "Stormwind City 60" })
    faction = "Alliance"

    UnitXP, UnitXPMax, GetXPExhaustion = function() return 4000 end, function() return 10000 end, function() return 2000 end
    ask("how much xp to level", { "6,000 XP|r to level 21 (40% done, 2,000 rested)", "once I've seen a few" })
    AskBotDB.farm = { v = 3, loot = {}, skin = {}, chars = { [AskBot.Farm.CharKey()] = { kills = {
        [1] = { [20] = { n = 6, f = 60, p = 3, s = 90, x = 6, xs = 1200, b = { n = 4, f = 40, p = 3, s = 90, x = 4, xs = 800 } }, [19] = { n = 9, f = 9, p = 9, s = 9, x = 9, xs = 9 } } } } } }
    -- 200 XP a kill: 2,000 rested go in 5 kills of 400, the other 4,000 in 20; 30 s a kill.
    ask("how long to level", { "About |cffffd10025 kills|r, ~13 min", "(200 XP each before rested XP)" }, { "at level 19", "Quickest way" })
    units.player[4] = 22
    ask("how many kills to level", "going by your last kills at level 20")
    units.player[4] = 60
    ask("xp to level", "as high as it goes")
    units.player[4] = 20
    check("rested covers it all", AskBot.Common.KillsFor(1000, 100, 5000) == 5, AskBot.Common.KillsFor(1000, 100, 5000))
    check("not rested", AskBot.Common.KillsFor(1000, 100, 0) == 10)
    check("XP and crafts are personal", AskBot.IsPersonalQuestion("how much xp to level") and AskBot.IsPersonalQuestion("what can I craft")
        and not AskBot.IsPersonalQuestion("what level is deadmines") and not AskBot.IsPersonalQuestion("nearest mailbox"))

    AskBot.ProfessionSkill = function(prof) return prof ~= "Alchemy" and 50 or false end
    local cloth, thread = { id = 2589, count = 2 }, { id = 2320, count = 1 }
    AskBotCharDB.professions = {
        Tailoring = { recipes = { a = { name = "Zz Bag", diff = "optimal", reagents = { cloth, thread } }, b = { name = "Aa Bolt", diff = "trivial", reagents = { cloth } },
            c = { name = "Unreadable Robe", diff = "optimal", reagents = { { name = "Mystery", count = 1 } } } } },
        Alchemy = { recipes = { d = { name = "Old Potion", diff = "optimal", reagents = { cloth } } } } }
    ask("what can i craft", "don't make anything you know")
    bags[2589], bags[2320] = 7, 2
    local text = ask("what can I craft?", { "Zz Bag", " x2", "Aa Bolt", " x3", "counted alone" }, { "Unreadable", "Old Potion", "Sorry" })
    check("best skill-up first", (text:find("Zz Bag") or 9e9) < (text:find("Aa Bolt") or 0))
    ask("what can i make with tailoring", "Zz Bag")
    ask("what can i cook", "Open your Cooking window once")
    -- Low on the AH: far fewer listed than usual, and worth more than the mats.
    do
        local savedADB, savedTime, savedAuction = AuctionDB, GetServerTime, AskBot.Prices.Auction
        AuctionDB = nil
        ask("what's low on the ah", "I need the AHDB addon")
        local now = 1800000000
        GetServerTime = function() return now end
        local scans, points = {}, {}
        for i = 1, 5 do scans[i] = { now - 600 - (5 - i) * 7200 } end
        local function item(id, price, ...)
            points[id] = {}
            for i, n in ipairs({ ... }) do if n > 0 then table.insert(points[id], { scans[i][1], price, price, n }) end end
        end
        local typical = { [901] = 3000, [902] = 9000, [903] = 9000, [904] = 100, [905] = 5000, [906] = 9000, [907] = 500, [908] = 9000, [909] = 1100 }
        item(901, 8000, 40, 60, 50, 50, 9)   -- a spike: 80s now, 30s usually
        item(902, 9000, 40, 60, 50, 50, 45)  -- as many as ever
        item(903, 9000, 1, 2, 2, 1, 1)       -- never many up
        item(904, 100, 40, 60, 50, 50, 5)    -- worth less than its mats
        item(905, 5000, 20, 0, 20, 20, 0)    -- sold out
        item(906, 9000, 0, 0, 0, 40, 5)      -- too few scans to know
        item(907, 4000, 40, 40, 40, 40, 20)  -- pays now, a loss at its usual price
        item(908, 900, 30, 30, 30, 30, 7)    -- usually pays, but not at today's price
        item(909, 1100, 34, 34, 34, 34, 8)   -- 45c on 10s of mats
        AuctionDB = { PlayerHouse = function() return "Alliance" end, SavedHouse = function() return { scans = scans, items = {} } end,
            RecentHistory = function(_, id) return points[id] or {} end,
            LastPrice = function(_, id) local p = points[id]; return p and p[#p] end,
            Typical = function(_, id) return typical[id] or 0, 0, typical[id] and 9 or 0 end }
        AskBot.Prices.Auction = function(id) return id == 2589 and 500 or id == 2320 and 10 or points[id] and points[id][#points[id]][2] or nil end
        local saved, recipes = AskBotCharDB.professions, {}
        for id = 901, 909 do recipes[id] = { name = "Gizmo " .. id, item = id, made = 1, reagents = { cloth } } end
        recipes.x = { name = "Mystery Gizmo", item = 901, made = 1, reagents = { cloth } } -- the same item twice
        AskBotCharDB.professions = { Tailoring = { recipes = recipes } }
        check("supply now and usually", select(2, AskBot.Prices.Supply(901)) == 50 and AskBot.Prices.Supply(901) == 9)
        check("sold out is none listed", AskBot.Prices.Supply(905) == 0 and select(2, AskBot.Prices.Supply(905)) == 20)
        check("too few scans", AskBot.Prices.Supply(906) == nil)
        local low = ask("what's low on the AH?", { "Low on the AH and worth making", "(AH scanned 10 min ago)", "9 listed, usually 50: |cff40ff40+66s|r now, |cff40ff40+18s 50c|r at its usual price",
            "none listed, usually 20: |cff40ff40+37s 50c|r at its usual price", "20 listed, usually 40: |cff40ff40+28s|r now, |cffff8040-5s 25c|r at its usual price", "(mats 10s)" },
            { "45 listed", "1 listed", "5 listed", "7 listed", "8 listed", "Supply can change", "Sorry" })
        check("ranked by the worse profit", (low:find("none listed") or 9e9) < (low:find("9 listed") or 0) and (low:find("9 listed") or 9e9) < (low:find("20 listed") or 0))
        check("each item once", not low:match("%[item 901%][^\n]*\n[^\n]*%[item 901%]"))
        now = now + 7200
        ask("what should I craft to sell", { "none listed", "scan the AH before you craft" })
        ask("low supply tailoring", "none listed")
        ask("low supply alchemy", "Open your Alchemy window once")
        check("low supply is personal", AskBot.IsPersonalQuestion("what's low on the ah") and AskBot.IsPersonalQuestion("low supply tailoring"))
        AskBotCharDB.professions = saved
        ask("low supply", "Nothing you can make is both low")
        AuctionDB, GetServerTime, AskBot.Prices.Auction = savedADB, savedTime, savedAuction
    end
    bags[2589], bags[2320] = nil, nil
    AskBotCharDB.professions = nil
    ask("what can i craft", "Open your profession window once")

    ask("tell me about grinding quickly", { "Sorry", "You could ask:", "[where should I grind]" })
    ask("what is the meaning of life", "Sorry", { "You could ask" })
    for _, e in ipairs(AskBot.Common.Suggest("clear reset forget prices")) do check("nothing that changes something", not AskBot.HELP_NO_CLICK[e], e) end
    local lines = AskBot.AnswerFor("tell me about grinding quickly", { name = "Guildie", class = "MAGE", level = 20 })
    check("one line for other players", #lines == 1, #lines)
    AskBotCharDB.professions, AskBotDB.farm, AskBotDB.missed, AskBot.ProfessionSkill, UnitXP, UnitXPMax, GetXPExhaustion, GetMaxPlayerLevel = unpack(keep, 1, 8)
end

print(failures == 0 and "\nALL PASSED" or ("\n" .. failures .. " FAILURE(S)"))
os.exit(failures == 0 and 0 or 1)
