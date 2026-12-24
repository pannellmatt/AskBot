-- Worn.lua
-- Notes what each of your characters wears, for the planner's Upgrade Finder, which can't look into the game. Written as
-- you log out or /reload, when the game saves it. In AskBotDB.worn["Name-Realm"]:
--   { class, side, level, t, spec = AskBot's name for it, items = { [slot] = "itemId" or "itemId:suffix" },
--     plain = { [slot] = { name, two-hander?, armour, damage a second } } for white and grey gear, which the planner's list lacks,
--     skills = { weapon and armour skills you've trained, professions }, quests = { ids of quests you've done } }

local _, AskBot = ...
local Gear = AskBot.Gear
local Worn = {}
AskBot.Worn = Worn

local LAST_SLOT = 18

--- "item:suffix" of a link, or just the item.
function Worn.Key(link)
    local id, rest = tostring(link):match("item:(%-?%d+)(:?[%-%d:]*)")
    if not id then return nil end
    local fields = {}
    for f in rest:gmatch(":(%-?%d*)") do fields[#fields + 1] = f end
    local suffix = tonumber(fields[6]) -- after the enchant and four gems
    return suffix and suffix ~= 0 and (id .. ":" .. suffix) or id
end

local function itemInfo(link)
    local name, _, quality, _, _, _, _, _, loc = ((C_Item and C_Item.GetItemInfo) or GetItemInfo)(link)
    return name, quality, loc
end

local function questsDone()
    local done = {}
    if C_QuestLog and C_QuestLog.GetAllCompletedQuestIDs then
        for _, id in ipairs(C_QuestLog.GetAllCompletedQuestIDs() or {}) do done[#done + 1] = id end
    elseif GetQuestsCompleted then
        for id in pairs(GetQuestsCompleted() or {}) do done[#done + 1] = id end
        table.sort(done)
    end
    return done
end

function Worn.Save()
    local class = select(2, UnitClass("player"))
    if not class then return end
    local items, plain = {}, {}
    for slot = 1, LAST_SLOT do
        local link = GetInventoryItemLink and GetInventoryItemLink("player", slot)
        items[slot] = link and Worn.Key(link) or nil
        local name, quality, loc
        if link then name, quality, loc = itemInfo(link) end
        if name and (quality or 2) < 2 then
            local s = Gear.Stats(link)
            plain[slot] = { name, loc == "INVTYPE_2HWEAPON", s.ARMOR or 0, s.DPS or 0 }
        end
    end
    if not next(items) then return end -- the game didn't say, rather than nothing on
    local skills, have = {}, Gear.Skills() or {}
    for _, name in pairs(Gear.WEAPON_NAMES) do if have[name] then skills[#skills + 1] = name end end
    for _, name in ipairs({ "Shield", "Mail", "Plate Mail" }) do if have[name] then skills[#skills + 1] = name end end
    for _, name in ipairs({ "Alchemy", "Blacksmithing", "Enchanting", "Engineering", "Leatherworking", "Tailoring" }) do
        if have[name] then skills[#skills + 1] = name end
    end
    table.sort(skills)
    local spec = Gear.Spec(class)
    AskBotDB = AskBotDB or {}
    AskBotDB.worn = AskBotDB.worn or {}
    AskBotDB.worn[AskBot.Farm.CharKey()] = { class = class, side = UnitFactionGroup("player"), level = UnitLevel("player"),
        t = time and time() or 0, spec = spec and spec.name, items = items, plain = plain, skills = skills, quests = questsDone() }
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGOUT")
frame:SetScript("OnEvent", function()
    local ok, err = pcall(Worn.Save)
    if not ok and geterrorhandler then geterrorhandler()("AskBot worn gear: " .. tostring(err)) end
end)
