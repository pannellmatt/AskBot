-- MobDrops.lua
-- "what does Defias Thug drop": an ordinary mob's drops with their chance and what each is worth, from FarmTables.lua.
-- Mobs those tables leave out (elites, rares, mobs with too few spawns) get the drops Questie lists, without prices per kill.
-- Bosses stay with AtlasLoot (Quests.answerLoot decides).

local _, AskBot = ...
local D, Out, Data = AskBot.Data, AskBot.Out, AskBot.FarmData
local GOLD, GREY, say = Out.GOLD, Out.GREY, Out.say
local Drops = {}
AskBot.MobDrops = Drops

local COMMON, MAX_COMMON, MAX_RARE, MAX_SKINS, MAX_LISTED = 0.01, 6, 3, 3, 9
local PER_FRAME = 400 -- items read a frame while looking through Questie's

local byId, byIdFrom
--- FarmTables' entries of a mob (one for each side's best spot), or nil.
local function entriesOf(id)
    local list = Data.List()
    if byIdFrom ~= list then
        byId, byIdFrom = {}, list
        for _, m in ipairs(list) do
            byId[m.id] = byId[m.id] or {}
            table.insert(byId[m.id], m)
        end
    end
    return byId[id]
end

local function percent(chance)
    local p = chance * 100
    return (p >= 10 and string.format("%d", p + 0.5) or p >= 0.1 and string.format("%.1f", p) or string.format("%.2f", p)) .. "%"
end

local function money(copper) return AskBot.Prices.Format(math.floor(copper + 0.5)) end

local function dropText(d)
    return AskBot.Quests.itemLinkText(d[1]) .. " |cff66cc33" .. percent(d[2]) .. "|r" .. (d[3] >= 1 and (" " .. money(d[3])) or "")
end

local function sayDrops(heading, list, most)
    for i = 1, math.min(most, #list), 3 do
        local parts = {}
        for k = i, math.min(i + 2, most, #list) do parts[#parts + 1] = dropText(list[k]) end
        say("  " .. (i == 1 and heading or "") .. table.concat(parts, ", "))
    end
end

local function answerKnown(name, ids)
    local places, copper = {}, nil
    local scan = Data.Refresh()
    local mob
    for _, id in ipairs(ids) do
        for _, m in ipairs(entriesOf(id) or {}) do
            mob = mob or m
            if m.id == mob.id then
                places[#places + 1] = { name = m.name, minLevel = m.min, maxLevel = m.max, spawns = D.SpawnsFromMapPoints({ { m.map, m.x, m.y } }) }
            end
        end
    end
    local drops, skins
    drops, skins, copper = Data.Drops(mob)
    local common, rare = {}, {}
    for _, d in ipairs(drops) do table.insert(d[2] >= COMMON and common or rare, d) end
    -- What fills your purse first; of the rare ones, what's worth most when it does drop.
    table.sort(common, function(a, b)
        local x, y = a[2] * a[3], b[2] * b[3]
        if x ~= y then return x > y end
        if a[2] ~= b[2] then return a[2] > b[2] end
        return a[1] < b[1]
    end)
    table.sort(rare, function(a, b) if a[3] ~= b[3] then return a[3] > b[3] end return a[1] < b[1] end)
    local at = D.Rank(places)[1]
    local levels = mob.min == mob.max and mob.min or (mob.min .. "-" .. mob.max)
    say(GOLD .. name .. "|r lvl " .. levels .. " drops " .. GREY .. "(about " .. money(copper) .. " a kill" .. (scan and "" or " at vendors") .. ")|r:")
    sayDrops("", common, MAX_COMMON)
    sayDrops("Rare: ", rare, MAX_RARE)
    sayDrops("Skinning: ", skins, MAX_SKINS)
    if at then
        say("  Most at: " .. Out.whereText(at, name))
        Out.autoPin(at.place, at.spawn, "drops")
    end
end

local listed = {} -- npc id -> item ids Questie says it drops, once looked for

local function sayListed(name, ids)
    local items, had, rated = {}, {}, {}
    for _, npc in ipairs(ids) do
        for _, id in ipairs(listed[npc] or {}) do
            if not had[id] then
                had[id] = true
                items[#items + 1] = id
                rated[id] = AskBot.Loot.status == "ready" and tonumber(AskBot.Loot.DropRate(npc, id)) or 0
            end
        end
    end
    if #items == 0 then return say("Questie lists no drops for " .. GOLD .. name .. "|r.") end
    local worth = {}
    for _, id in ipairs(items) do worth[id] = Data.Price(id) end
    table.sort(items, function(a, b)
        if rated[a] ~= rated[b] then return rated[a] > rated[b] end
        if worth[a] ~= worth[b] then return worth[a] > worth[b] end
        return a < b
    end)
    say(GOLD .. name .. "|r drops, as far as Questie knows" .. (#items > MAX_LISTED and (GREY .. " (" .. MAX_LISTED .. " of " .. #items .. ")|r") or "") .. ":")
    for i = 1, math.min(MAX_LISTED, #items), 3 do
        local parts = {}
        for k = i, math.min(i + 2, MAX_LISTED, #items) do
            local id = items[k]
            parts[#parts + 1] = AskBot.Quests.itemLinkText(id) .. (rated[id] > 0 and Out.formatRate(rated[id]) or "")
                .. (worth[id] >= 1 and (" " .. money(worth[id])) or "")
        end
        say("  " .. table.concat(parts, ", "))
    end
    local places = {}
    for _, npc in ipairs(ids) do
        local p = D.NpcPlace(npc)
        if p and #p.spawns > 0 then places[#places + 1] = p end
    end
    local at = D.Rank(places)[1]
    if at then
        say("  At: " .. Out.whereText(at, name))
        Out.autoPin(at.place, at.spawn, "drops")
    end
end

--- Questie keeps drops by item, so finding a mob's means reading every item: spread over about a second.
local function answerListed(name, ids)
    local want, missing = {}, false
    for _, npc in ipairs(ids) do if not listed[npc] then want[npc], missing = {}, true end end
    local function done()
        for npc, items in pairs(want) do listed[npc] = items end
        Data.Refresh()
        sayListed(name, ids)
    end
    if not missing then return done() end
    AskBot.RunInBackground(function()
        for i, e in ipairs(D.itemNames) do
            for _, npc in ipairs(ItemDB.npcDrops(e[2]) or {}) do
                if want[npc] then table.insert(want[npc], e[2]) end
            end
            if i % PER_FRAME == 0 then coroutine.yield() end
        end
    end, function(ok, err)
        if ok then ok, err = pcall(done) end
        if not ok and geterrorhandler then geterrorhandler()(err) end
    end)
end

--- Answers for the mob called `subject`: only by its exact name, or (partial) the best match. tablesOnly: leave out mobs that
--- need Questie's list. False if it knows no such mob.
function Drops.Answer(subject, partial, tablesOnly)
    local hits, others = D.FindByName(D.npcNames, subject, function(e) return entriesOf(e[2]) ~= nil end)
    if not hits or (not partial and hits[1][1] ~= D.NameKey(subject)) then return false end
    local ids, known = {}, false
    for _, e in ipairs(hits) do
        ids[#ids + 1] = e[2]
        known = known or entriesOf(e[2]) ~= nil
    end
    if known then
        answerKnown(hits[1][3], ids)
    elseif tablesOnly or AskBot.asker then -- the answer to someone else's !ask can't wait for Questie's
        return false
    else
        answerListed(hits[1][3], ids)
    end
    Out.didYouMean(others, "what does %s drop")
    return true
end
