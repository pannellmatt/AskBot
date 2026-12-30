-- Common.lua
-- Everyday questions: "what level is Deadmines", "how much xp to level", "what can I craft", "what's low on the AH", and the
-- questions to try instead when AskBot has no answer. Questions.lua asks Common.question first; answer() is at Lua's 60-upvalue limit.

local _, AskBot = ...
local D, Out, Q = AskBot.Data, AskBot.Out, AskBot.Quests
local GOLD, GREY, say = Out.GOLD, Out.GREY, Out.say
local QuestDB, NpcDB, ItemDB = QuestDB, NpcDB, ItemDB
local Common = {}
AskBot.Common = Common

local function askLink(text, q) return Out.makeLink(text, function() AskBot.Ask(q or text) end) end
local function thousands(n) return (tostring(math.floor(n + 0.5)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")) end
local function range(lo, hi) return lo == hi and tostring(lo) or (lo .. "-" .. hi) end

local function matchAny(q, patterns)
    for _, p in ipairs(patterns) do
        local s = q:match(p)
        if s then return s end
    end
end

--------------------------------------------------------------------------------------------
-- "what level is Deadmines / Westfall / Hogger"
--------------------------------------------------------------------------------------------

-- Asked outright, an unknown name is said to be unknown; the looser wordings only count for a dungeon or zone.
local LEVEL_OF = { "^what level is (.+)$", "^what level are (.+)$", "^what levels? is (.+) for$", "^level of (.+)$",
    "^what is the level of (.+)$", "^what level should i be for (.+)$", "^what level do i need to be for (.+)$",
    "^what level for (.+)$", "^level range of (.+)$", "^level range for (.+)$" }
local LEVEL_LOOSE = { "^(.+) level range$", "^(.+) levels?$" }

-- A zone's quest levels, for your side: { [uiMapId] = { levels } }.
local zoneLevels
local MIN_ZONE_QUESTS = 3
local function questLevelsByZone()
    if zoneLevels then return zoneLevels end
    zoneLevels = {}
    for id, info in pairs(D.questInfo) do
        local area = QuestDB.zoneOrSort and QuestDB.zoneOrSort(id)
        local map = area and area > 0 and info.level and info.level > 0 and not D.DungeonLevels(area) and D.UiMapFor(area)
        if map and Q.questForMe(id) then
            zoneLevels[map] = zoneLevels[map] or {}
            table.insert(zoneLevels[map], info.level)
        end
    end
    return zoneLevels
end

--- The zone called `name`, as a map ID: one with quests, or one with a flight master or inn.
local function zoneNamed(name)
    local key = D.NameKey(name)
    local function is(map)
        local zone = D.NameKey(D.ZoneName(map))
        return zone == key or zone:sub(1, #key + 1) == key .. " " or zone == "the " .. key
    end
    for map in pairs(questLevelsByZone()) do if is(map) then return map end end
    for map in pairs(AskBot.Levelling.CAPITALS) do if is(map) then return map end end
    for _, target in ipairs({ "flight", "inn" }) do
        for _, p in ipairs(D.byTarget[target] or {}) do
            for _, s in ipairs(p.spawns or {}) do if s.uiMapId and is(s.uiMapId) then return s.uiMapId end end
        end
    end
end

--- What the game's own map says, where it says anything.
local function mapLevels(map)
    if not (C_Map and C_Map.GetMapLevels) then return nil end
    local ok, lo, hi = pcall(C_Map.GetMapLevels, map)
    if ok and type(lo) == "number" and type(hi) == "number" and lo > 0 and hi >= lo then return lo, hi end
end

local function lootInstance(d)
    if AskBot.Loot.status ~= "ready" then return nil end
    for _, i in ipairs(AskBot.Loot.instances) do
        for _, a in ipairs(d.areaIds) do if i.areaId == a then return i end end
    end
end

local function answerDungeonLevel(d)
    local inst = lootInstance(d)
    local lo, hi = D.DungeonLevels(d.areaId)
    if not lo and inst then lo, hi = AskBot.Loot.Levels(inst) end
    say(GOLD .. d.name .. "|r: " .. (lo and ("level " .. range(lo, hi)) or "I don't know its levels") .. ". "
        .. askLink("quests", "prep for " .. d.name) .. (inst and (" " .. askLink("loot", "what does " .. inst.name .. " drop")) or ""))
end

--- false when the zone's levels aren't known, so a mob or item of that name can answer.
local function answerZoneLevel(map)
    local name = D.ZoneName(map)
    if AskBot.Levelling.CAPITALS[map] then
        say(GOLD .. name .. "|r is a city, for any level.")
        return true
    end
    local lo, hi = mapLevels(map)
    if lo then
        say(GOLD .. name .. "|r: level " .. range(lo, hi) .. ".")
        return true
    end
    local levels = questLevelsByZone()[map]
    if not levels or #levels < MIN_ZONE_QUESTS then return false end
    lo, hi = D.LevelBand(levels)
    say(GOLD .. name .. "|r: most of its quests are level " .. range(lo, hi) .. ".")
    return true
end

local function exact(list, name)
    local hits = D.FindByName(list, name)
    return hits and hits[1][1] == D.NameKey(name) and hits[1] or nil
end

local RANKS = { [1] = ", elite", [2] = ", rare elite", [3] = ", boss", [4] = ", rare" }

--- Answers what level `name` is; false if nothing has that name.
local function answerLevel(name, placesOnly)
    name = name:gsub("^the ", ""):gsub("^my ", "")
    local d = Q.findDungeon(name, true)
    if d then answerDungeonLevel(d); return true end
    local map = zoneNamed(name)
    if map and answerZoneLevel(map) then return true end
    if placesOnly then return false end
    local npc = exact(D.npcNames, name)
    local lo = npc and NpcDB.minLevel(npc[2])
    if lo and lo > 0 then
        say(GOLD .. npc[3] .. "|r: level " .. range(lo, math.max(lo, NpcDB.maxLevel(npc[2]) or lo)) .. (RANKS[NpcDB.rank(npc[2]) or 0] or "") .. ".")
        return true
    end
    local item = exact(D.itemNames, name)
    if item then
        local req = ItemDB.requiredLevel and ItemDB.requiredLevel(item[2]) or 0
        say(GOLD .. item[3] .. "|r: " .. (req > 1 and ("needs level " .. req) or "no level needed") .. ".")
        return true
    end
    local quest = exact(D.questNames, name)
    local info = quest and D.questInfo[quest[2]]
    if info and info.level and info.level > 0 then
        say(GOLD .. quest[3] .. "|r: a level " .. info.level .. " quest" .. (info.req and info.req > 0 and (", from level " .. info.req) or "") .. ".")
        return true
    end
    return false
end

--------------------------------------------------------------------------------------------
-- "how much xp to level"
--------------------------------------------------------------------------------------------

local XP_QUESTIONS = { "^how much xp$", "^how much xp to level", "^how much xp to next level", "^how much xp to the next level",
    "^how much xp do i need", "^how much xp until", "^how much xp till", "^how much xp left", "^how much more xp",
    "^xp to level$", "^xp to next level$", "^xp left$", "^xp needed$", "^my xp$", "^xp$", "^rested$", "^rested xp$", "^my rested xp$",
    "^how much rested", "^am i rested", "^how long to level$", "^how long to level up$", "^how long until i level", "^how long till i level",
    "^how long to next level$", "^how long to the next level$", "^how long until next level$", "^how long until the next level$",
    "^how many kills to level", "^how many kills until", "^how many kills to next level", "^how many mobs to level",
    "^how far to next level$", "^how far to the next level$", "^how close am i to level", "^time to level$", "^time to next level$" }

local function isXpQuestion(q) return matchAny((q:gsub("experience", "xp"):gsub("exp ", "xp ")), XP_QUESTIONS) ~= nil end

local function known(v)
    if issecretvalue and issecretvalue(v) then return nil end
    return type(v) == "number" and v or nil
end

--- Kills that `need` XP takes at `each` XP a kill. Rested XP doubles a kill's XP, and the pool drops by all of it.
function Common.KillsFor(need, each, rested)
    local doubled = math.min(need, rested or 0)
    return math.ceil(doubled / (2 * each) + (need - doubled) / each)
end

local function answerXp()
    local level = UnitLevel("player") or 1
    local have, max = UnitXP and known(UnitXP("player")), UnitXPMax and known(UnitXPMax("player"))
    if level >= (GetMaxPlayerLevel and known(GetMaxPlayerLevel()) or 60) or max == 0 then return say("You're level " .. level .. ", as high as it goes.") end
    if not have or not max then return say("The game won't tell me your XP right now.") end
    local need, rested = max - have, GetXPExhaustion and known(GetXPExhaustion()) or 0
    say(GOLD .. thousands(need) .. " XP|r to level " .. (level + 1) .. " (" .. math.floor(have / max * 100) .. "% done"
        .. (rested > 0 and (", " .. thousands(rested) .. " rested") or ", not rested") .. ").")
    local each, seconds, from = AskBot.FarmFinder.OwnPace(level)
    if each then
        local kills = Common.KillsFor(need, each, rested)
        say("  About " .. GOLD .. thousands(kills) .. " kill" .. (kills == 1 and "" or "s") .. "|r"
            .. (seconds and (", " .. Out.formatTime(kills * seconds)) or "")
            .. GREY .. ", going by your last kills" .. (from ~= level and (" at level " .. from) or "")
            .. " (" .. thousands(each) .. " XP each before rested XP).|r")
    else
        say(GREY .. "  I'll say how many kills that is once I've seen a few of yours, solo in the open world.|r")
    end
    say("  " .. askLink("where should I grind") .. "  " .. askLink("best quests"))
end

--------------------------------------------------------------------------------------------
-- "what can I craft": from the mats in your bags
--------------------------------------------------------------------------------------------

local CRAFT_QUESTIONS = { "^what can i craft$", "^what can i make$", "^what can i craft now$", "^what can i make now$",
    "^what can i craft right now$", "^what can i make right now$", "^what can i craft with what i have$", "^what can i make with what i have$",
    "^what can i craft with my mats$", "^what can i make with my mats$", "^what can i craft from my bags$", "^what can i make from my bags$",
    "^what am i able to craft$", "^can i craft anything$", "^anything i can craft$", "^craftable$", "^craftable items$" }
local CRAFT_WITH = { "^what can i craft with (.+)$", "^what can i make with (.+)$", "^what (.+) can i craft$", "^what (.+) can i make$" }
local COLOURS = { orange = { 1, "|cffff8040" }, yellow = { 2, "|cffffff00" }, green = { 3, "|cff40c040" }, grey = { 4, "|cff808080" } }
local RECORDED = { optimal = "orange", medium = "yellow", easy = "green", trivial = "grey" }
local MAX_CRAFTS = 8

--- Whether q asks what you can craft, and the profession it names if any.
local function craftQuestion(q)
    if matchAny(q, CRAFT_QUESTIONS) then return true end
    if q == "what can i cook" then return true, "Cooking" end
    local s = matchAny(q, CRAFT_WITH)
    local prof = s and AskBot.Professions.professionNamed(s)
    return prof ~= nil, prof
end

--- How many times the mats in your bags make a recipe.
local function timesFor(recipe)
    local times
    for _, r in ipairs(recipe.reagents or {}) do
        if not r.id then return 0 end
        local n = math.floor(Q.bagCount(r.id) / math.max(1, r.count or 1))
        times = math.min(times or n, n)
        if times == 0 then return 0 end
    end
    return times or 0
end

local function colourOf(recipe, prof, skill)
    local c = recipe.item and AskBot.Crafts.byItem and AskBot.Crafts.byItem[recipe.item]
    for _, craft in ipairs(c or {}) do
        local colour = craft.prof == prof and type(skill) == "number" and AskBot.Crafts.Colour(craft, skill)
        if COLOURS[colour] then return colour end
    end
    return RECORDED[recipe.diff] or "grey"
end

local function answerCraftable(only)
    local seen, shown = false, 0
    local profs = {}
    for prof in pairs(AskBotCharDB and AskBotCharDB.professions or {}) do
        if not only or prof == only then profs[#profs + 1] = prof end
    end
    table.sort(profs)
    for _, prof in ipairs(profs) do
        local skill = AskBot.ProfessionSkill(prof)
        if skill ~= false then -- false: unlearned since
            seen = true
            local list = {}
            for _, recipe in pairs(AskBotCharDB.professions[prof].recipes or {}) do
                local times = timesFor(recipe)
                if times > 0 then
                    local colour = colourOf(recipe, prof, skill)
                    list[#list + 1] = { name = recipe.name, times = times, colour = COLOURS[colour] }
                end
            end
            table.sort(list, function(a, b)
                if a.colour[1] ~= b.colour[1] then return a.colour[1] < b.colour[1] end
                return a.name < b.name
            end)
            local parts = {}
            for i = 1, math.min(MAX_CRAFTS, #list) do
                local e = list[i]
                parts[i] = Out.makeLink(e.name, function() AskBot.Ask("mats for " .. e.name) end, e.colour[2]) .. " x" .. e.times
            end
            if #parts > 0 then
                shown = shown + #list
                say(GOLD .. prof .. "|r: " .. table.concat(parts, ", ") .. (#list > #parts and (GREY .. ", +" .. (#list - #parts) .. " more|r") or ""))
            end
        end
    end
    if not seen then return say("Open your " .. (only and (only .. " ") or "profession ") .. "window once so I can read your recipes, then ask again.") end
    if shown == 0 then
        return say("The mats in your bags don't make anything you know" .. (only and (" in " .. only) or "") .. ". " .. askLink("what should I craft"))
    end
    say(GREY .. "  From your bags, best for skill-ups first." .. (shown > 1 and " Each is counted alone: ones that share mats use up each other's." or "") .. "|r")
end

--------------------------------------------------------------------------------------------
-- "what's low on the AH": your crafts with far fewer listed than usual that sell for more than their mats
--------------------------------------------------------------------------------------------

local LOW_QUESTIONS = { "^low supply$", "^low supply crafts$", "^low stock$", "^low stock crafts$", "^low on the ah$", "^low on the auction house$",
    "^what is low on the ah$", "^what is low on the auction house$", "^whats low on the ah$", "^whats low on the auction house$",
    "^what crafts are low on the ah$", "^what is in short supply$", "^what is low in supply$",
    "^what should i craft to sell$", "^what can i craft to sell$", "^what should i make to sell$", "^what can i make to sell$",
    "^what should i craft for profit$", "^what can i craft for profit$", "^what should i craft for the ah$", "^what can i craft for the ah$" }
local LOW_WITH = { "^low supply (.+)$", "^(.+) low supply$", "^low stock (.+)$", "^(.+) low stock$", "^what (.+) is low on the ah$" }
-- Low: at most half of what's usually up. With fewer than MIN_USUAL usually up, one sale would look like a shortage.
-- Under MIN_MARGIN of the mats' cost, a lost deposit or one undercut takes the profit.
local LOW_SHARE, MIN_USUAL, MIN_MARGIN, MAX_LOW, OLD_SCAN = 0.5, 4, 0.1, 6, 3600

--- Whether q asks for crafts in short supply, and the profession it names if any.
local function lowQuestion(q)
    if matchAny(q, LOW_QUESTIONS) then return true end
    local s = matchAny(q, LOW_WITH)
    local prof = s and AskBot.Professions.professionNamed(s)
    return prof ~= nil, prof
end

local function ago(seconds)
    if seconds < 5400 then return math.max(1, math.floor(seconds / 60 + 0.5)) .. " min ago" end
    if seconds < 2 * 86400 then return math.floor(seconds / 3600 + 0.5) .. " h ago" end
    return math.floor(seconds / 86400 + 0.5) .. " days ago"
end

--- The recipe as an entry when few are listed and it sells for more than its mats bought, else nil; true when its
--- mats have no price.
local function lowEntry(recipe)
    local P, id = AskBot.Prices, recipe.item
    local listed, usual = P.Supply(id)
    if not listed or usual < MIN_USUAL or listed > usual * LOW_SHARE then return nil end
    local cost, unknown = AskBot.Professions.matsValue(recipe.reagents or {}, {})
    if unknown then return nil, true end
    local function profit(price) return price and math.floor(price * (1 - AskBot.Junk.AH_CUT)) * (recipe.made or 1) - cost end
    -- None listed: the last price is from an earlier scan, so only the usual one says anything.
    local now, typical = listed > 0 and profit(P.Auction(id)) or nil, profit((P.Typical(id)))
    local gain = now or typical
    if not gain or gain <= 0 or gain < cost * MIN_MARGIN then return nil end
    -- Ranked by the worse of the two: a price that jumped comes down as others post theirs.
    return { name = recipe.name, item = id, made = recipe.made or 1, listed = listed, usual = usual, cost = cost, now = now, typical = typical,
        rank = math.min(now or typical, typical or now) }
end

local function answerLow(only)
    local P = AskBot.Prices
    if not P.HasHistory() then return say("I need the AHDB addon (Auction House DataBase) for that: it counts what's listed. Install it and scan the AH.") end
    local scanned = P.LastScan()
    if not (scanned and GetServerTime) then return say("Scan the AH with AHDB first, then ask again.") end
    local seen, unpriced, list, had = false, 0, {}, {}
    for prof, p in pairs(AskBotCharDB and AskBotCharDB.professions or {}) do
        if (not only or prof == only) and AskBot.ProfessionSkill(prof) ~= false then
            seen = true
            for _, recipe in pairs(p.recipes or {}) do
                if recipe.item and not had[recipe.item] then
                    had[recipe.item] = true
                    local e, noPrice = lowEntry(recipe)
                    if e then list[#list + 1] = e elseif noPrice then unpriced = unpriced + 1 end
                end
            end
        end
    end
    if not seen then return say("Open your " .. (only and (only .. " ") or "profession ") .. "window once so I can read your recipes, then ask again.") end
    table.sort(list, function(a, b)
        if a.rank ~= b.rank then return a.rank > b.rank end
        return a.name < b.name
    end)
    local age = math.max(0, GetServerTime() - scanned)
    local when = GREY .. " (AH scanned " .. ago(age) .. ")|r"
    if #list == 0 then
        say("Nothing you can make is both low on the AH and worth more than its mats" .. when .. ".")
    else
        say("Low on the AH and worth making" .. when .. ":")
    end
    local function gain(copper) return (copper > 0 and "|cff40ff40+" or "|cffff8040-") .. P.Format(math.abs(copper)) .. "|r" end
    for i = 1, math.min(MAX_LOW, #list) do
        local e, parts = list[i], {}
        if e.now then parts[1] = gain(e.now) .. " now" end
        if e.typical then parts[#parts + 1] = gain(e.typical) .. " at its usual price" end
        say("  " .. Q.itemLinkText(e.item) .. (e.made > 1 and (" x" .. e.made) or "") .. " " .. (e.listed > 0 and e.listed or "none") .. " listed, usually "
            .. math.floor(e.usual + 0.5) .. ": " .. table.concat(parts, ", ") .. GREY .. " (mats " .. P.Format(e.cost) .. ")|r "
            .. Out.makeLink("list", function() AskBot.Ask("mats for " .. e.name) end))
    end
    if #list > MAX_LOW then say(GREY .. "  +" .. (#list - MAX_LOW) .. " more.|r") end
    if #list > 0 then say(GREY .. "  Profit a craft, after the AH cut, with all mats bought. Make a few at a time: others see the same gap.|r") end
    if unpriced > 0 then say(GREY .. "  " .. unpriced .. " more low on the AH, with no price for a mat.|r") end
    if age > OLD_SCAN then say("  |cffff8040Supply can change within the hour: scan the AH before you craft.|r") end
end

--------------------------------------------------------------------------------------------
-- Which question it is
--------------------------------------------------------------------------------------------

--- Answers q if it's one of these; true if it did.
function Common.question(q)
    if isXpQuestion(q) then answerXp(); return true end
    local craft, prof = craftQuestion(q)
    if craft then answerCraftable(prof); return true end
    local low, lowProf = lowQuestion(q)
    if low then answerLow(lowProf); return true end
    local s = matchAny(q, LEVEL_OF)
    if s then
        if not answerLevel(s) then Out.miss("I don't know what level \"" .. s .. "\" is.", s) end
        return true
    end
    s = matchAny(q, LEVEL_LOOSE)
    return s ~= nil and answerLevel(s, true)
end

--- Does q need the asker's own XP or recipes? (For "!ask".)
function Common.personal(q) return isXpQuestion(q) or craftQuestion(q) or (lowQuestion(q)) end

--------------------------------------------------------------------------------------------
-- What to ask instead, under "Sorry"
--------------------------------------------------------------------------------------------

local STOP = {}
for w in ("a an and any are at be best can do does for from get go has have how i im in is it me much my need no of on or should some that "
    .. "the there this to up was what when where which who why will with you your"):gmatch("%S+") do STOP[w] = true end
-- Words people use for things the examples call something else.
local ALSO = { xp = "grind", experience = "grind", exp = "grind", craft = "mats", crafting = "mats", gold = "farm", money = "profit", cash = "profit",
    sell = "price", worth = "price", zone = "level", zones = "level", instance = "dungeons", instances = "dungeons", post = "mailbox", mail = "mailbox",
    armor = "upgrades", armour = "upgrades", weapon = "upgrades", ore = "mine", herbs = "mine", friend = "party", friends = "party" }
local MAX_SUGGESTIONS, MIN_SCORE = 3, 2

local function wordsIn(text)
    local out = {}
    for w in text:lower():gsub("[^%w%s]", ""):gmatch("%S+") do if not STOP[w] then out[#out + 1] = w end end
    return out
end

--- Up to three example questions like this one, most alike first.
function Common.Suggest(question)
    local asked = wordsIn(question)
    for i = 1, #asked do if ALSO[asked[i]] then asked[#asked + 1] = ALSO[asked[i]] end end
    local found = {}
    for _, topic in ipairs(AskBot.HELP_TOPICS or {}) do
        for _, example in ipairs(topic[3]) do
            if not example:find("[%[<(]") and not AskBot.HELP_NO_CLICK[example] then
                local score, words = 0, wordsIn(example)
                for _, w in ipairs(words) do
                    local best = 0
                    for _, a in ipairs(asked) do
                        -- "grinding" is "grind", "mailboxes" is "mailbox".
                        local short = math.min(#a, #w)
                        if a == w or (short >= 4 and a:sub(1, short) == w:sub(1, short)) then best = 2 elseif best == 0 and #a >= 4 and #w >= 4 and a:sub(1, 4) == w:sub(1, 4) then best = 1 end
                    end
                    score = score + best
                end
                if score >= MIN_SCORE then found[#found + 1] = { text = example, score = score, words = #words, n = #found } end
            end
        end
    end
    -- As alike: the one with less else in it, then the order of the help.
    table.sort(found, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        if a.words ~= b.words then return a.words < b.words end
        return a.n < b.n
    end)
    local out = {}
    for i = 1, math.min(MAX_SUGGESTIONS, #found) do out[i] = found[i].text end
    return out
end

function Common.SaySuggestions(question)
    if AskBot.asker then return end
    local links = {}
    for i, text in ipairs(Common.Suggest(question)) do links[i] = Out.makeLink(text, function() SlashCmdList.ASKBOT(text) end) end
    if #links > 0 then say("  You could ask: " .. table.concat(links, " ")) end
end
