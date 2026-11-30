-- LevelPlan.lua
-- "/ab levelling plan to 35": the zones and dungeons to quest through from your level to a
-- target level. Simulated quest by quest from Questie's data: each stop is the zone with the
-- most XP per minute, or a dungeon once you're at the level for most of its quests. Quests
-- done along the way unlock their follow-ups, and quest XP is scaled to the level you'll be.
-- On Forever dungeon mobs give no XP, so a dungeon is worth only its quests.

local _, AskBot = ...
local D, Out, C, Q = AskBot.Data, AskBot.Out, AskBot.Compat, AskBot.Quests
local Plan = {}
AskBot.LevelPlan = Plan
local GOLD, GREY, say, askerLevel = Out.GOLD, Out.GREY, Out.say, Out.askerLevel
local makeLink, pinLink = Out.makeLink, Out.pinLink

-- XP from one level to the next (vanilla's table; Forever's may differ). Your current level
-- uses the game's own number.
local XP_TO_LEVEL = { 400, 900, 1400, 2100, 2800, 3600, 4500, 5400, 6500, 7600, 8800, 10100, 11400, 12900,
    14400, 16000, 17700, 19400, 21300, 23200, 25200, 27300, 29400, 31700, 34000, 36400, 38900, 41400, 44300,
    47400, 50800, 54500, 58600, 62800, 67100, 71600, 76100, 80800, 85700, 90700, 95800, 101000, 106300,
    111800, 117500, 123200, 129100, 135100, 141200, 147500, 153900, 160400, 167100, 173900, 180800, 187900,
    195000, 202300, 209800 }

local WINDOW = 2          -- quests count up to this many levels above you
local GREY_LEVELS = 7     -- and down to this many below (then they're grey)
local KILL_BONUS = 0.4    -- open-world kills add this share on top of quest XP; dungeon mobs give none
local QUEST_MIN = 7       -- minutes per open-world quest (half that for one in your log)
local LOG_DONE_MIN = 1    -- and to hand in one that's complete
local TRAVEL_MIN, OTHER_CONTINENT_MIN = 10, 25
local DUNGEON_MIN, PICKUP_MIN = 60, 3
local MIN_ZONE_QUESTS, MIN_DUNGEON_QUESTS = 3, 2
local MAX_LINES = 12
local DEBUG_DECISIONS = 3 -- stops explained by "levelling plan to 35 debug"

local function maxLevel() return (GetMaxPlayerLevel and GetMaxPlayerLevel()) or 60 end

local function continentOf(map)
    local info = C_Map.GetMapInfo(map)
    while info and info.mapType and info.mapType > 2 and info.parentMapID and info.parentMapID > 0 do
        map = info.parentMapID
        info = C_Map.GetMapInfo(map)
    end
    return map
end

--- Questie's dungeons, each once, with their area IDs as a set.
local function dungeonList()
    local list, byArea, seen = {}, {}, {}
    for _, n in ipairs(D.DungeonNames()) do
        local e = n[2]
        if not seen[e] then
            seen[e] = true
            local areas = {}
            for _, a in ipairs(e.areaIds) do areas[a] = true; byArea[a] = e end
            list[#list + 1] = { entry = e, areas = areas }
        end
    end
    return list, byArea
end

local function prerequisites(id)
    local pres = {}
    for _, pre in ipairs(QuestDB.preQuestSingle and QuestDB.preQuestSingle(id) or {}) do pres[#pres + 1] = math.abs(pre) end
    for _, pre in ipairs(QuestDB.preQuestGroup and QuestDB.preQuestGroup(id) or {}) do pres[#pres + 1] = math.abs(pre) end
    return pres
end

--- Every quest the plan could use: yours to take now, in your log, or locked behind quests the
--- plan may do first. Each is { id, level, req, key (zone map or dungeon), dungeon, giver, spawn, open }.
--- Returns the pool and lockedBy: prerequisite id -> locked quests waiting on it.
local function buildPool(level, target)
    local inLog, completed = {}, (C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted) or IsQuestFlaggedCompleted
    for _, q in ipairs(Q.questLogEntries()) do inLog[q.id] = true end
    local dungeons, byArea = dungeonList()
    local capitals = AskBot.Levelling.CAPITALS

    local function dungeonOf(id)
        local zone = QuestDB.zoneOrSort and QuestDB.zoneOrSort(id)
        if zone and byArea[zone] then return byArea[zone] end
        local classes = QuestDB.requiredClasses and QuestDB.requiredClasses(id)
        if classes and classes ~= 0 then
            for _, d in ipairs(dungeons) do
                if Q.questInDungeon(id, d.areas) then return d.entry end
            end
        end
    end

    local pool, lockedBy = {}, {}
    for id, info in pairs(D.questInfo) do
        local ql = info.level or 0
        local req = (info.req and info.req > 0) and info.req or ql
        if ql > 0 and (inLog[id] or (ql >= level - GREY_LEVELS and req <= target and not (info.max and info.max > 0 and info.max < level)))
            and not (completed and completed(id)) and Q.questForMe(id) and Q.forMyClass(id)
            and C.QuestXPAt(id, level) then
            local dungeon = dungeonOf(id)
            local giver = Q.placesForIds(info.npcs, info.objects, true)[1]
            local spawn = giver and giver.spawns[1]
            -- Quests in your log count where their next step is: the nearest objective left,
            -- or the hand-in once complete (else, as new ones do, where they're given).
            local complete
            if inLog[id] and not dungeon then
                local objectives, turnIn
                complete, objectives, turnIn = Q.questTasks(id)
                local step
                for _, o in ipairs(complete and {} or objectives) do
                    if o.best and not o.have and (not step or Q.quicker(o.best, step)) then step = o.best end
                end
                step = step or turnIn
                if step and step.spawn and not capitals[step.spawn.uiMapId] then giver, spawn = step.place, step.spawn end
            end
            if dungeon or (spawn and not capitals[spawn.uiMapId]) then
                local p = { id = id, level = ql, req = req, dungeon = dungeon, giver = giver, spawn = spawn,
                    key = dungeon and ("dungeon" .. dungeon.areaId) or spawn.uiMapId,
                    inLog = inLog[id], complete = complete }
                p.open = inLog[id] or C.IsDoable(id)
                local pres = not p.open and prerequisites(id)
                if p.open or #pres > 0 then
                    pool[#pool + 1] = p
                    for _, pre in ipairs(pres or {}) do
                        lockedBy[pre] = lockedBy[pre] or {}
                        table.insert(lockedBy[pre], p)
                    end
                end
            end
        end
    end
    table.sort(pool, function(a, b) if a.level ~= b.level then return a.level < b.level end return a.id < b.id end)
    return pool, lockedBy
end

--- The route: a list of stops { key, dungeon, from, to, quests = { pool entries } }, and the
--- level reached.
local function simulate(level, target)
    local pool, lockedBy = buildPool(level, target)
    local bonus = C.QuestXPBonus()
    local byId, done = {}, {}
    for _, p in ipairs(pool) do byId[p.id] = p end

    local xp = (UnitXP and UnitXP("player")) or 0
    local function need(l)
        if l == askerLevel() and UnitXPMax and (UnitXPMax("player") or 0) > 0 then return UnitXPMax("player") end
        return XP_TO_LEVEL[l]
    end
    -- Quests in your log are taken already, whatever their level.
    local function eligible(p)
        if not p.open or p.done then return false end
        if p.inLog then return true end
        return p.req <= level and p.level <= level + WINDOW and p.level >= level - GREY_LEVELS
    end
    -- Minutes a quest takes: a hand-in is quick, one you've started is half done.
    local function minutes(p)
        if p.complete then return LOG_DONE_MIN end
        return p.inLog and QUEST_MIN / 2 or QUEST_MIN
    end
    local function worth(p)
        return (C.QuestXPAt(p.id, level) or 0) * (1 + bonus) * (p.dungeon and 1 or 1 + KILL_BONUS)
    end
    local function complete(p)
        xp = xp + worth(p)
        while need(level) and xp >= need(level) and level < maxLevel() do
            xp = xp - need(level)
            level = level + 1
        end
        p.done, done[p.id] = true, true
        for _, other in ipairs(QuestDB.exclusiveTo and QuestDB.exclusiveTo(p.id) or {}) do
            if byId[other] then byId[other].done = true end
        end
        for _, waiting in ipairs(lockedBy[p.id] or {}) do
            if not waiting.open and C.IsDoableAssuming(waiting.id, done) then waiting.open = true end
        end
    end

    local entranceMaps = {}
    local function dungeonMap(d)
        if entranceMaps[d] == nil then
            local spawns = D.DungeonEntranceSpawns(d.areaId)
            entranceMaps[d] = spawns and spawns[1] and spawns[1].uiMapId or false
        end
        return entranceMaps[d] or nil
    end
    local function travel(map, lastMap)
        if not map or map == lastMap then return 0 end
        return (lastMap and continentOf(map) ~= continentOf(lastMap)) and OTHER_CONTINENT_MIN or TRAVEL_MIN
    end

    -- Every stop you could make now, best XP per minute first: { key, n, yours, xp, minutes,
    -- rate, dungeon, due }. A zone needs MIN_ZONE_QUESTS (unless you were questing there before
    -- a dungeon). A dungeon is due once you're within WINDOW of the median level of its quests
    -- still to do and MIN_DUNGEON_QUESTS of them are open.
    local function options(lastMap, resume)
        local groups, levels = {}, {}
        for _, p in ipairs(pool) do
            if p.dungeon and not p.done then
                levels[p.key] = levels[p.key] or {}
                table.insert(levels[p.key], p.level)
            end
            if eligible(p) then
                local g = groups[p.key]
                if not g then g = { key = p.key, n = 0, yours = 0, xp = 0, minutes = 0, dungeon = p.dungeon }; groups[p.key] = g end
                g.n, g.xp = g.n + 1, g.xp + worth(p)
                if p.inLog then g.yours = g.yours + 1 end
                if p.dungeon then
                    if not p.inLog then g.minutes = g.minutes + PICKUP_MIN end
                else
                    g.minutes = g.minutes + minutes(p)
                end
            end
        end
        local list = {}
        for key, g in pairs(groups) do
            if g.dungeon then
                local l = levels[key]
                g.due = g.n >= MIN_DUNGEON_QUESTS and level >= l[math.ceil(#l / 2)] - WINDOW
                g.minutes = g.minutes + DUNGEON_MIN + travel(dungeonMap(g.dungeon), lastMap)
                list[#list + 1] = g
            elseif g.n >= MIN_ZONE_QUESTS or key == resume then
                g.minutes = g.minutes + travel(key, lastMap)
                list[#list + 1] = g
            end
            g.rate = g.xp / math.max(1, g.minutes)
        end
        table.sort(list, function(a, b) return a.rate > b.rate end)
        return list
    end

    -- The next stop: a due dungeon on the continent you're on, best first; else the best rate.
    local function nextStop(lastMap, resume)
        local list = options(lastMap, resume)
        local here = lastMap and continentOf(lastMap)
        for _, g in ipairs(list) do
            if g.due and (not here or continentOf(dungeonMap(g.dungeon) or 0) == here) then return g, list end
        end
        return list[1], list
    end

    local stops, lastMap, resume, decisions = {}, AskBot.Levelling.currentZoneMap(), nil, {}
    while level < target and #stops < 40 do
        local choice, list = nextStop(lastMap, resume)
        if not choice then break end
        local key = choice.key
        if #decisions < DEBUG_DECISIONS then decisions[#decisions + 1] = { level = level, choice = choice, list = list } end
        local stop = { key = key, from = level, quests = {}, runs = 1 }
        -- Do the stop's quests, easiest first, while it has any. A dungeon is one run, with the
        -- quests you could take before going in (follow-ups wait for the next run).
        local again = true
        while again and level < target do
            again = false
            local todo = {}
            for _, p in ipairs(pool) do
                if p.key == key and eligible(p) then todo[#todo + 1] = p end
            end
            for _, p in ipairs(todo) do
                if eligible(p) then
                    stop.dungeon = p.dungeon
                    complete(p)
                    stop.quests[#stop.quests + 1] = p
                    again = not p.dungeon
                    if level >= target then break end
                end
            end
            -- Leave a zone when a dungeon comes due (and come back to it after).
            if again then
                local nextOne = nextStop(key, key)
                if nextOne and nextOne.dungeon and nextOne.due then again = false; resume = key end
            end
        end
        stop.to = level
        if not stop.dungeon then
            if lastMap ~= key and resume ~= key then resume = nil end
            lastMap = key
        end
        local prev = stops[#stops]
        if prev and prev.key == key then
            for _, p in ipairs(stop.quests) do prev.quests[#prev.quests + 1] = p end
            prev.to, prev.runs = stop.to, prev.runs + 1
        else
            stops[#stops + 1] = stop
        end
    end
    return stops, level, decisions
end

--- The giver with most of the stop's quests: { place, spawn }.
local function hub(stop)
    local counts, best = {}, nil
    for _, p in ipairs(stop.quests) do
        if p.giver and p.spawn then
            local k = (p.giver.kind or "") .. (p.giver.id or p.giver.name)
            counts[k] = (counts[k] or 0) + 1
            if not best or counts[k] > best.n then best = { place = p.giver, spawn = p.spawn, n = counts[k] } end
        end
    end
    return best
end

local function levels(stop)
    return stop.to > stop.from and (stop.from .. "-" .. stop.to) or tostring(stop.from)
end

local function stopLine(stop)
    local n = #stop.quests .. (#stop.quests == 1 and " quest" or " quests")
    if stop.dungeon then
        local zones, seen = {}, {}
        for _, p in ipairs(stop.quests) do
            local name = p.spawn and D.ZoneName(p.spawn.uiMapId)
            if name and not seen[name] and name ~= stop.dungeon.name then seen[name] = true; zones[#zones + 1] = name end
        end
        local d = stop.dungeon
        local list = makeLink("quests", function() Q.answerDungeonPrep(d) end)
        return levels(stop) .. " " .. GOLD .. d.name .. "|r (dungeon): " .. n
            .. (stop.runs > 1 and (", " .. stop.runs .. " runs") or "")
            .. (#zones > 0 and (", pick up in " .. table.concat(zones, ", ", 1, math.min(2, #zones))) or "") .. " " .. list
    end
    local zoneName = D.ZoneName(stop.key)
    local h = hub(stop)
    local line = levels(stop) .. " " .. GOLD .. zoneName .. "|r: " .. n
    if h then
        line = line .. " - " .. h.place.name .. " " .. pinLink(h.place, h.spawn, zoneName)
            .. AskBot.Levelling.townFlightText({ map = stop.key, hubSpawn = h.spawn })
    end
    return line
end

local PATTERNS = { "^levell?ing plan to level (%d+)$", "^levell?ing plan to (%d+)$", "^levell?ing plan (%d+)$",
    "^level plan to (%d+)$", "^level plan (%d+)$", "^plan to level (%d+)$", "^plan to (%d+)$",
    "^plan levell?ing to (%d+)$", "^levell?ing route to level (%d+)$", "^levell?ing route to (%d+)$",
    "^levell?ing route (%d+)$", "^level route to (%d+)$", "^route to level (%d+)$",
    "^how do i get to level (%d+)$", "^how to get to level (%d+)$", "^level up to (%d+)$",
    "^levell?ing plan$", "^levell?ing route$", "^level plan$" }

--- The target level asked for ("levelling plan to 35" -> 35; "levelling plan" -> true), or nil.
--- The target level asked for ("levelling plan to 35" -> 35; "levelling plan" -> true), or nil,
--- and whether "debug" was added.
function Plan.question(q)
    local base = q:gsub(" debug$", "")
    for _, pattern in ipairs(PATTERNS) do
        local found, _, n = base:find(pattern)
        if found then return tonumber(n) or true, base ~= q end
    end
end

local function optionName(g)
    return g.dungeon and (g.dungeon.name .. (g.due and " (due)" or "")) or D.ZoneName(g.key)
end

--- For "debug": the first few choices, each with the best options it was picked from.
local function explain(decisions)
    say(GREY .. "How the first stops were picked (XP per minute; " .. QUEST_MIN .. " min a quest, half for one in your log, "
        .. DUNGEON_MIN .. " min a dungeon run, +" .. (KILL_BONUS * 100) .. "% kill XP outside dungeons):|r")
    for _, d in ipairs(decisions) do
        say("  At " .. d.level .. ": " .. GOLD .. optionName(d.choice) .. "|r")
        for i = 1, math.min(5, #d.list) do
            local g = d.list[i]
            say(string.format("      %s: %d quests (%d yours), %d xp, %d min, %d/min", optionName(g), g.n, g.yours,
                g.xp, g.minutes, g.rate))
        end
    end
end

function Plan.answer(target, debug)
    if AskBot.asker then return say("That depends on which quests you've done, so it needs your own AskBot.") end
    local level = askerLevel()
    if target == true then target = level + 5 end
    target = math.min(target, maxLevel())
    if target <= level then return say("You're already level " .. level .. ".") end
    if not C.HasXPTable() then return say("The levelling plan needs QuestieDB's quest XP data.") end

    local stops, reached, decisions = simulate(level, target)
    if #stops == 0 then
        return say("Questie doesn't know of enough quests for you to plan from level " .. level .. ".")
    end
    local total = 0
    for _, s in ipairs(stops) do total = total + #s.quests end
    say("Levelling plan " .. level .. " to " .. target .. " (" .. total .. " quests):")
    for i = 1, math.min(MAX_LINES, #stops) do say("  " .. stopLine(stops[i])) end
    if #stops > MAX_LINES then say("  " .. GREY .. "... then " .. (#stops - MAX_LINES) .. " more stops|r") end
    if reached < target then
        say("  " .. GREY .. "Questie runs out of quests for you at " .. reached .. ".|r")
    end
    if debug then explain(decisions) end
end

Plan.simulate = simulate -- for tests
