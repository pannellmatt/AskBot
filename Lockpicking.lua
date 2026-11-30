-- Lockpicking.lua
-- "/ab where should I level lockpicking": the footlockers and mob lockboxes that give you
-- skill-ups. QuestieDB has the footlockers' spawn points and which mobs drop each lockbox,
-- but not the skill a lock needs: these tables hold vanilla's numbers as estimates, and
-- AskBot records the real ones from the game's tooltip ("Requires Lockpicking (110)") when
-- you mouse over a footlocker or a lockbox, in AskBotDB.lockSkill.

local _, AskBot = ...
local D, Out = AskBot.Data, AskBot.Out
local Lock = {}
AskBot.Lockpicking = Lock
local GOLD, GREY, say, describe = Out.GOLD, Out.GREY, Out.say, Out.describe
local pinLink, shortHow, pinBest, askerClass = Out.pinLink, Out.shortHow, Out.pinBest, Out.askerClass

-- Footlockers by object ID (variants sharing a name need different skills).
Lock.FOOTLOCKERS = {
    [178244] = 1, [178246] = 1,                    -- Practice Lockbox
    [179487] = 70, [179489] = 70, [179491] = 175,  -- Waterlogged Footlocker
    [179486] = 110, [179488] = 150, [179490] = 175, -- Battered Footlocker
    [179492] = 175, [179494] = 225, [179496] = 225, -- Dented Footlocker
    [179493] = 175, [179497] = 250,                -- Mossy Footlocker
    [179498] = 250,                                -- Scarlet Footlocker
}
-- Lockboxes from mobs (picked from pockets or looted), by item ID.
Lock.LOCKBOXES = {
    [4632] = 1, [4633] = 25, [4634] = 70, [4636] = 125, [4637] = 175,  -- Ornate Bronze .. Steel
    [4638] = 225, [5758] = 225, [5759] = 225, [5760] = 225,            -- Reinforced Steel, Mithril, Thorium, Eternium
}

local function recorded() return AskBotDB and AskBotDB.lockSkill end

--- The skill a lock needs and whether the game told us (false: our estimate).
local function footlockerSkill(id)
    local r = recorded()
    if r and r[id] then return r[id], true end
    return Lock.FOOTLOCKERS[id], false
end
local function lockboxSkill(id)
    local r = recorded()
    if r and r["i" .. id] then return r["i" .. id], true end
    return Lock.LOCKBOXES[id], false
end

-- Vanilla's skill-up colours: orange until +25, yellow until +50, green until +100.
local function colour(rank, req)
    if rank < req then return "|cffff4040" end
    if rank < req + 25 then return "|cffff8040" end
    if rank < req + 50 then return "|cffffff00" end
    if rank < req + 100 then return "|cff40c040" end
    return "|cff808080"
end
local function skillText(rank, req, known)
    return colour(rank, req) .. "Lockpicking " .. (known and "" or "~") .. req .. "|r"
end

--- Of `entries` ({ id, skill }), the ones worth opening at `rank`: orange or yellow, else
--- the highest green. Also the lowest skill still above you.
local function bestFor(entries, rank)
    local good, green, nextUp = {}, nil, nil
    for _, e in ipairs(entries) do
        if e.skill <= rank and rank < e.skill + 50 then
            good[#good + 1] = e
        elseif e.skill <= rank and rank < e.skill + 100 then
            if not green or e.skill > green then green = e.skill end
        elseif e.skill > rank and (not nextUp or e.skill < nextUp.skill) then
            nextUp = e
        end
    end
    if #good == 0 and green then
        for _, e in ipairs(entries) do
            if e.skill == green then good[#good + 1] = e end
        end
    end
    return good, nextUp
end

--- "Wetlands 32 (~4 min) [pin], Hillsbrad Foothills 23 [pin]": the zones with the most spawns.
local function zonesText(name, spawns, max)
    local byZone, zones = {}, {}
    for _, s in ipairs(spawns) do
        local z = byZone[s.uiMapId]
        if not z then z = { uiMapId = s.uiMapId, spawns = {} }; byZone[s.uiMapId] = z; zones[#zones + 1] = z end
        z.spawns[#z.spawns + 1] = s
    end
    table.sort(zones, function(a, b) return #a.spawns > #b.spawns end)
    local parts = {}
    for i = 1, math.min(max or 3, #zones) do
        local z = zones[i]
        local zp = { kind = "object", name = name, spawns = z.spawns }
        local r = D.Rank({ zp })[1]
        local how = r and r.time and (" (" .. shortHow(r) .. ")") or ""
        parts[#parts + 1] = D.ZoneName(z.uiMapId) .. " " .. #z.spawns .. how .. (r and (" " .. pinLink(zp, r.spawn)) or "")
    end
    return table.concat(parts, ", ")
end

local PICK_LOCK = 1804 -- the rogue spell; knowing it means you have the skill

local function findSkillLine()
    for i = 1, GetNumSkillLines() do
        local name, isHeader, _, rank, _, _, maxRank = GetSkillLineInfo(i)
        if not isHeader and type(name) == "string" and name:lower():gsub(" ", "") == "lockpicking" then
            return rank, maxRank
        end
    end
end

--- Your Lockpicking rank and the skill line's max, false if you don't have it, nil if unknown.
--- The skill list only shows lines under expanded headers, so collapsed ones are opened for
--- the look and closed again.
local function lockpickingRank()
    if AskBot.asker then return nil end
    if not (GetNumSkillLines and GetSkillLineInfo) then return nil end
    local rank, maxRank = findSkillLine()
    if not rank and ExpandSkillHeader and CollapseSkillHeader then
        local collapsed = {}
        for i = 1, GetNumSkillLines() do
            local name, isHeader, isExpanded = GetSkillLineInfo(i)
            if isHeader and not isExpanded then collapsed[#collapsed + 1] = name end
        end
        if #collapsed > 0 then
            for i = GetNumSkillLines(), 1, -1 do
                local _, isHeader, isExpanded = GetSkillLineInfo(i)
                if isHeader and not isExpanded then ExpandSkillHeader(i) end
            end
            rank, maxRank = findSkillLine()
            local wasCollapsed = {}
            for _, name in ipairs(collapsed) do wasCollapsed[name] = true end
            for i = GetNumSkillLines(), 1, -1 do
                local name, isHeader, isExpanded = GetSkillLineInfo(i)
                if isHeader and isExpanded and wasCollapsed[name] then CollapseSkillHeader(i) end
            end
        end
    end
    if rank then return rank, maxRank end
    -- Forever has no Lockpicking skill line: the rank comes from the last skill-up message
    -- ("Your skill in Lockpicking has increased to 81."), or from "/ab lockpicking 81".
    local saved = AskBotCharDB and AskBotCharDB.lockpicking
    if saved then return saved end
    if IsPlayerSpell and IsPlayerSpell(PICK_LOCK) then return nil end -- have it, rank unseen
    return false
end

local function saveRank(n)
    AskBotCharDB = AskBotCharDB or {}
    AskBotCharDB.lockpicking = n
end

--- CHAT_MSG_SKILL: saves your Lockpicking rank from "Your skill in Lockpicking has increased to N."
function Lock.OnSkillMessage(msg)
    if type(msg) ~= "string" then return end
    local template = SKILL_RANK_UP or "Your skill in %s has increased to %d."
    local pattern = "^" .. template:gsub("[%(%)%.%[%]%+%-%*%?%^%$]", "%%%0"):gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)") .. "$"
    local skill, n = msg:match(pattern)
    if skill and n and skill:lower():gsub(" ", "") == "lockpicking" then saveRank(tonumber(n)) end
end

local function answerFootlockers(rank)
    local entries = {}
    for id in pairs(Lock.FOOTLOCKERS) do
        local skill, known = footlockerSkill(id)
        local p = D.ObjectPlace(id)
        if p and #p.spawns > 0 then entries[#entries + 1] = { id = id, skill = skill, known = known, place = p } end
    end
    local good, nextUp = bestFor(entries, rank)
    if #good == 0 then
        say("  Footlockers: none for your skill yet"
            .. (nextUp and (GREY .. " (" .. nextUp.place.name .. " at " .. (nextUp.known and "" or "~") .. nextUp.skill .. ")|r") or "") .. ".")
        return
    end
    local places, all = {}, {}
    for _, e in ipairs(good) do
        places[#places + 1] = setmetatable({ sub = skillText(rank, e.skill, e.known) }, { __index = e.place })
        for _, s in ipairs(e.place.spawns) do all[#all + 1] = s end
    end
    local results = D.Rank(places)
    say("  " .. describe(results[1]))
    say("  " .. GREY .. "Most footlockers:|r " .. zonesText(results[1].place.name, all)
        .. (nextUp and (GREY .. " - then " .. nextUp.place.name .. " at " .. (nextUp.known and "" or "~") .. nextUp.skill .. "|r") or ""))
    pinBest(results[1])
end

--- Mobs that drop the lockbox, the middle half by level: { lo, hi, spawns }.
local function droppers(itemId)
    local npcs = ItemDB.npcDrops and ItemDB.npcDrops(itemId) or {}
    local list = {}
    for _, npc in ipairs(npcs) do
        local p = D.NpcPlace(npc)
        if p and p.minLevel and #p.spawns > 0 then list[#list + 1] = p end
    end
    if #list == 0 then return nil end
    table.sort(list, function(a, b) return a.minLevel < b.minLevel end)
    local from, to = math.floor(#list * 0.25) + 1, math.max(1, math.ceil(#list * 0.75))
    local spawns = {}
    for i = from, to do
        for _, s in ipairs(list[i].spawns) do spawns[#spawns + 1] = s end
    end
    return { lo = list[from].minLevel, hi = list[to].maxLevel or list[to].minLevel, spawns = spawns }
end

local function answerLockboxes(rank)
    local entries = {}
    for id in pairs(Lock.LOCKBOXES) do
        local skill, known = lockboxSkill(id)
        entries[#entries + 1] = { id = id, skill = skill, known = known }
    end
    local good = bestFor(entries, rank)
    table.sort(good, function(a, b) if a.skill ~= b.skill then return a.skill > b.skill end return a.id < b.id end)
    local e = good[1]
    local mobs = e and droppers(e.id)
    if not mobs then return end
    local name = AskBot.Quests.itemName(e.id) or ("item " .. e.id)
    say("  Lockboxes: pick pockets of mobs level " .. mobs.lo .. (mobs.hi > mobs.lo and ("-" .. mobs.hi) or "")
        .. " for " .. GOLD .. name .. "|r <" .. skillText(rank, e.skill, e.known) .. ">")
    say("  " .. GREY .. "Most of those mobs:|r " .. zonesText(name, mobs.spawns))
end

--- `setTo`: a rank you told AskBot ("/ab lockpicking 45"), saved before answering.
function Lock.answer(setTo)
    if setTo and not AskBot.asker then saveRank(setTo) end
    local rank, maxRank = lockpickingRank()
    if rank == false then
        if askerClass() ~= "ROGUE" then return say("Lockpicking is a rogue skill.") end
        return say("You don't have Lockpicking yet: a rogue trainer teaches it from level 16.")
    end
    local level = UnitLevel("player") or 1
    local cap = (maxRank and maxRank > 0) and maxRank or level * 5
    if not rank then
        return say("I haven't seen your Lockpicking skill yet (the most at level " .. level .. " is " .. cap
            .. "). Open a lock and I'll pick it up from the skill-up message, or tell me: "
            .. GOLD .. "/ab lockpicking 45|r.")
    end
    say("Lockpicking " .. rank .. (rank >= cap and (GREY .. " (the most at level " .. level .. ": gain a level for more)|r")
        or (GREY .. " (up to " .. cap .. ")|r")) .. ":")
    answerFootlockers(rank)
    answerLockboxes(rank)
end

--------------------------------------------------------------------------------------------
-- Recording the real lock skills from the tooltip
--------------------------------------------------------------------------------------------

--- Of the footlockers called `name`, the one with a spawn nearest you.
local function footlockerNamed(name)
    local best, bestDist
    for id in pairs(Lock.FOOTLOCKERS) do
        local p = D.ObjectPlace(id)
        if p and p.name == name and #p.spawns > 0 then
            local r = D.Rank({ p })[1]
            local dist = r and r.dist or math.huge
            if not best or dist < bestDist then best, bestDist = id, dist end
        end
    end
    return best
end

--- Reads "Requires Lockpicking (N)" off the tooltip; saves it for the footlocker or lockbox shown.
function Lock.ReadTooltip(tip)
    local lines = tip:NumLines() or 0
    local skill
    for i = 2, lines do
        local fs = _G[tip:GetName() .. "TextLeft" .. i]
        local text = fs and fs:GetText()
        if type(text) == "string" then
            skill = tonumber(text:match("Lockpicking %((%d+)%)")) or skill
        end
    end
    if not skill then return end
    local key
    local link
    if tip.GetItem then link = select(2, tip:GetItem()) end
    local itemId = link and tonumber(link:match("item:(%d+)"))
    if itemId then
        if Lock.LOCKBOXES[itemId] then key = "i" .. itemId end
    else
        local fs = _G[tip:GetName() .. "TextLeft1"]
        local name = fs and fs:GetText()
        key = type(name) == "string" and footlockerNamed(name)
    end
    if key then
        AskBotDB = AskBotDB or {}
        AskBotDB.lockSkill = AskBotDB.lockSkill or {}
        AskBotDB.lockSkill[key] = skill
    end
end

function Lock.HookTooltip()
    if not (GameTooltip and GameTooltip.HookScript) then return end
    GameTooltip:HookScript("OnShow", function(tip) pcall(Lock.ReadTooltip, tip) end)
end
