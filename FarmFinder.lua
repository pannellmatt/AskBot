-- FarmFinder.lua
-- "where should I grind", "best farm", "best vendor farm" and "farm <item>": where to kill things, from FarmData.lua
-- (mobs, drops and what they sell for) and your own kill times (Farming.lua). Only normal mobs. One with a different best
-- spot for each side is listed twice.
-- The numbers below match planner/service/AskBot.Planner.Core/Guesses.cs and FarmRanker.cs.

local _, AskBot = ...
local D, Out = AskBot.Data, AskBot.Out
local GOLD, GREY, say = Out.GOLD, Out.GREY, Out.say
local Finder = {}
AskBot.FarmFinder = Finder

local KILL_SECONDS, OTHER_SECONDS = 20, 4 -- guesses, until enough of your kills are timed
local PACE_LEVELS, MIN_TIMED, PACE_WEIGHT = 3, 5, 10
local MIN_SPAWNS, MIN_GRIND_SPAWNS = 3, 12
local STALE_DAYS = 3

-- The other side's home zones (guards, towns and flights are your enemies): left out. As in the service's Territory.cs.
local HOME = {
    Alliance = { [1429] = true, [1426] = true, [1438] = true, [1436] = true, [1432] = true, [1439] = true, [1453] = true, [1455] = true, [1457] = true },
    Horde = { [1411] = true, [1412] = true, [1420] = true, [1421] = true, [1413] = true, [1454] = true, [1456] = true, [1458] = true },
}

Finder.HOME = HOME

local GRIND = { "^where should i grind", "^where can i grind", "^where do i grind", "^where to grind", "^what should i grind",
    "^best grind", "^grind$", "^grinding$", "^grind spots?$", "^grinding spots?$", "^best place to grind", "^best places to grind",
    "^best spot to grind", "^where should i farm xp$", "^best xp farm" }
local FARM = { "^best farms?$", "^best gold farms?$", "^best farms? for gold$", "^best farming spots?$", "^gold farms?$", "^farms$", "^where should i farm$",
    "^where can i farm$", "^where do i farm$", "^where to farm$", "^what should i farm$", "^where should i farm gold$",
    "^where can i farm gold$", "^where do i farm gold$", "^where to farm gold$", "^farm gold$", "^best place to farm", "^best places to farm",
    "^best spot to farm", "^best gold per hour$", "^best gph$" }

-- "best vendor farm", "where should I grind for vendor gold": the same questions, counting vendor prices only.
local VENDOR = { " for vendors? gold$", " for vendors?$", " for the vendor$", " to vendor$", " at vendor prices$", " vendor prices only$", " vendor only$", " vendor gold$" }
local function withoutVendor(q)
    for _, p in ipairs(VENDOR) do
        local rest, n = q:gsub(p, "")
        if n > 0 then return rest end
    end
    return (q:gsub("vendor ", "", 1))
end

--- "grind" or "farm" when the question asks for one, else nil; and true when it's for vendor prices only.
function Finder.question(q)
    if q:find("vendor", 1, true) then
        local rest = withoutVendor(q)
        if rest:find("vendor", 1, true) then return nil end
        local kind = (rest == "farm" or rest == "farming") and "farm" or Finder.question(rest)
        return kind, kind and true
    end
    for _, p in ipairs(GRIND) do if q:find(p) then return "grind" end end
    for _, p in ipairs(FARM) do if q:find(p) then return "farm" end end
end

local Data = AskBot.FarmData

local function myKills()
    local all = AskBotDB and AskBotDB.farm and AskBotDB.farm.chars
    local c = all and all[AskBot.Farm.CharKey()]
    return c and c.kills or {}
end

--- Your kills of one mob within a few levels of yours, added up. buffed: true for those with extra buffs on, false for
--- those without, nil for all.
local function near(kills, level, buffed)
    local s = { n = 0, f = 0, p = 0, s = 0 }
    for l, e in pairs(kills or {}) do
        if math.abs(l - level) <= PACE_LEVELS then
            for _, k in ipairs({ buffed ~= true and e or false, buffed ~= false and e.b or false }) do
                if k then s.n, s.f, s.p, s.s = s.n + k.n, s.f + k.f, s.p + k.p, s.s + k.s end
            end
        end
    end
    return s
end

local function paceOf(level, buffed)
    local n, f, p, between = 0, 0, 0, 0
    local kills = myKills()
    local counted = {}
    for _, mob in ipairs(Data.List()) do
        local k = kills[mob.id] and not counted[mob.id] and near(kills[mob.id], level, buffed)
        if k then
            counted[mob.id] = true
            n, f = n + k.n, f + k.f
            if k.n > 0 and k.p > 0 then p, between = p + k.p, between + k.s - k.p * (k.f / k.n + mob.walk) end
        end
    end
    return { fight = n >= MIN_TIMED and f / n or KILL_SECONDS, other = p >= MIN_TIMED and math.max(0, between / p) or OTHER_SECONDS,
        fights = n >= MIN_TIMED and n or 0, gaps = p >= MIN_TIMED and p or 0, buffed = buffed }
end

--- Your average fight, and what's between fights besides the run to the next mob: with extra buffs if you have one on,
--- without if not, or from all kills while there are too few of those (either part by itself). fights = 0: guessed.
function Finder.Pace(level)
    local pace = paceOf(level, #AskBot.Farm.ExtraBuffs() > 0)
    if pace.fights > 0 and pace.gaps > 0 then return pace end
    local all = paceOf(level, nil)
    if pace.fights == 0 then return all end
    pace.other = all.other
    return pace
end

--- What your last kills gave: XP a kill without the rested bonus, seconds from kill to kill (nil: too few in a row) and
--- the level they were made at; nil without enough. This level's, else the nearest lower one's within PACE_LEVELS.
function Finder.OwnPace(level)
    for l = level, math.max(1, level - PACE_LEVELS), -1 do
        local x, xs, p, s = 0, 0, 0, 0
        for _, levels in pairs(myKills()) do
            local e = levels[l]
            for _, k in ipairs({ e or false, e and e.b or false }) do
                if k then x, xs, p, s = x + (k.x or 0), xs + (k.xs or 0), p + (k.p or 0), s + (k.s or 0) end
            end
        end
        if x >= MIN_TIMED and xs > 0 then return xs / x, p >= MIN_TIMED and s / p or nil, l end
    end
end

local function blend(usual, weight, seen, count) return (weight * usual + count * seen) / (weight + count) end

local function skinLevel()
    local skill = AskBot.ProfessionSkill("Skinning")
    return type(skill) == "number" and AskBot.SkinLevelFor(skill) or nil
end

local classicXp

--- The mobs `fits` accepts, best `by` first, each with your kills, gold (vendor: without the AH) and XP an hour.
local function rank(level, minSpawns, fits, by, vendor)
    local pace, kills, skin, out = Finder.Pace(level), myKills(), skinLevel(), {}
    local hostile = HOME[UnitFactionGroup("player") == "Alliance" and "Horde" or "Alliance"]
    local scan = Data.Refresh(vendor)
    for _, m in ipairs(Data.List()) do
        if m.spawns >= minSpawns and not hostile[m.map] and fits(m) then
            local own = near(kills[m.id], level, pace.buffed)
            local fight = own.n > 0 and blend(pace.fight, PACE_WEIGHT, own.f / own.n, own.n) or pace.fight
            local cycle = math.max(fight + pace.other + m.walk, m.respawn / m.spawns)
            -- Your real pace there has the respawns and the running in it.
            if own.p > 0 then cycle = blend(cycle, PACE_WEIGHT, own.s / own.p, own.p) end
            local classic = classicXp(level, (m.min + m.max) / 2)
            local seen = kills[m.id] and kills[m.id][level]
            if seen and seen.x == 0 then seen = seen.b end
            local xp = seen and seen.x > 0 and seen.xs / seen.x
            if not xp then
                -- Others' XP over 1.3 times Classic's has a rested bonus in it.
                xp = tonumber((("," .. m.xp):match("," .. level .. ":([%d%.]+)")))
                if xp and xp > 1.3 * classicXp(level, m.max) then xp = nil end
            end
            local r = { mob = m, kph = 3600 / cycle, timed = own.p, xpKnown = xp ~= nil }
            local copper
            copper, r.best = Data.Value(m, r.kph, skin and m.max <= skin)
            r.copper = r.kph * copper
            r.xp = r.kph * (xp or classic)
            r.by = by(r)
            if r.by > 0 then out[#out + 1] = r end
        end
    end
    table.sort(out, function(a, b) return a.by > b.by end)
    local best, had = {}, {}
    for _, r in ipairs(out) do
        if not had[r.mob.id] then had[r.mob.id] = true; best[#best + 1] = r end
    end
    return best, pace, scan
end
Finder.Rank = rank

--- Classic's XP for a normal mob, which most XP recorded in Forever agrees with.
local ZERO_AT = { { 8, 5 }, { 10, 6 }, { 12, 7 }, { 16, 8 }, { 20, 9 }, { 30, 11 }, { 40, 12 }, { 45, 13 }, { 50, 14 }, { 55, 15 }, { 60, 16 } }
function classicXp(level, mobLevel)
    local base, below, zero = 5 * level + 45, level - mobLevel, 17
    if below <= 0 then return base * (1 - 0.05 * below) end
    for i = #ZERO_AT, 1, -1 do if level < ZERO_AT[i][1] then zero = ZERO_AT[i][2] end end
    return base * math.max(0, 1 - below / zero)
end

local function goldFits(level) return function(m) return m.min >= level - 10 and m.max <= level + 2 end end
local function xpFits(level) return function(m) return m.min >= level and m.max <= level + 2 end end

local function gold(r)
    local c = r.copper
    return AskBot.Prices.Format(math.floor(c >= 10000 and math.floor(c / 100) * 100 or c)) .. " an hour"
end
local function thousands(n) return (tostring(math.floor(n + 0.5)):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")) end
local function xpText(r) return (r.xpKnown and "" or "~") .. thousands(r.xp) .. " XP an hour" end

--- One line per farm, the first pinned.
local function show(list, max, text)
    for i = 1, math.min(max, #list) do
        local r = list[i]
        local m = r.mob
        local places = { { name = m.name, minLevel = m.min, maxLevel = m.max, spawns = D.SpawnsFromMapPoints({ { m.map, m.x, m.y } }) } }
        local at = D.Rank(places)[1]
        if at then
            say("  " .. Out.describe(at, "farm", true, function()
                return ": " .. text(r) .. (r.timed > 0 and " |cff66cc33(your pace)|r" or "")
            end))
            if i == 1 then
                Out.autoPin(at.place, at.spawn, "farm")
                local names = {}
                for n = 1, math.min(3, #r.best) do names[n] = AskBot.Quests.itemName(r.best[n][1]) end
                if #names > 0 then say(GREY .. "    Best drops: " .. table.concat(names, ", ") .. "|r") end
            end
        end
    end
end

local function age(t)
    local h = math.max(0, ((time and time() or 0) - (t or 0)) / 3600)
    return h < 1 and "under an hour" or h < 48 and math.floor(h) .. " h" or math.floor(h / 24) .. " days"
end

local function footer(pace, scan, vendor)
    local old = not vendor and (not scan or (time and time() or 0) - scan > STALE_DAYS * 86400)
    say(GREY .. "  " .. (pace.fights > 0 and string.format("Your pace: %.1f s a fight over %d normal mobs%s. ", pace.fight, pace.fights,
            pace.buffed and ", with extra buffs like now" or "")
        or string.format("Guessing %d s a fight until %d normal mobs near this level are timed. ", KILL_SECONDS, MIN_TIMED))
        .. "|r" .. (old and "|cffff8040" or GREY) .. (vendor and "Coin and vendor prices only."
            or scan and "AH prices are " .. age(scan) .. " old" .. (old and ": scan again." or ".")
            or "No AH scan by AHDB (Auction House DataBase): drops count at vendor prices.") .. "|r")
end

local function askLink(q) return Out.makeLink(q, function() AskBot.Ask(q) end) end

function Finder.answer(kind, vendor)
    local level, max = UnitLevel("player") or 1, AskBot.Option("maxResults")
    if kind == "farm" then
        local list, pace, scan = rank(level, MIN_SPAWNS, goldFits(level), function(r) return r.copper end, vendor)
        if #list == 0 then return say("I don't know a farm for level " .. level .. ".") end
        say((vendor and "Best farms for vendor gold at level " or "Best gold farms for level ") .. level .. ":")
        show(list, max, gold)
        footer(pace, scan, vendor)
        return say("  " .. askLink(vendor and "best farm" or "best vendor farm") .. "  " .. askLink("where should I grind"))
    end
    if vendor then
        local list, pace = rank(level, MIN_GRIND_SPAWNS, goldFits(level), function(r) return r.copper end, true)
        if #list == 0 then return say("I don't know a grinding spot for level " .. level .. ".") end
        say("Grinding for vendor gold at level " .. level .. ":")
        show(list, max, gold)
        footer(pace, nil, true)
        return say("  " .. askLink("where should I grind") .. "  " .. askLink("best vendor farm"))
    end
    local xp, pace, scan = rank(level, MIN_GRIND_SPAWNS, xpFits(level), function(r) return r.xp end)
    local rich = rank(level, MIN_GRIND_SPAWNS, goldFits(level), function(r) return r.copper end)
    if #xp + #rich == 0 then return say("I don't know a grinding spot for level " .. level .. ".") end
    local each = math.max(1, math.min(2, max))
    -- Gold first, so the pin that stays is the XP one.
    if #rich > 0 then
        say("Grinding for gold at level " .. level .. ":")
        show(rich, each, gold)
    end
    if #xp > 0 then
        say("Grinding for XP at level " .. level .. " (pinned):")
        show(xp, each, function(r) return xpText(r) .. ", " .. gold(r) end)
    end
    footer(pace, scan)
    say("  " .. askLink("best farm"))
end

--- "farm <item>": the mobs near your level that give the most of it an hour. False if there's nothing to say.
function Finder.answerItem(id, name)
    if AskBot.asker then return false end
    local level, rates = UnitLevel("player") or 1, {}
    local list, pace, scan = rank(level, MIN_SPAWNS, function(m)
        if not goldFits(level)(m) then return false end
        rates[m.id] = Data.PerKill(m, id)
        return rates[m.id] ~= nil
    end, function(r) return r.kph * rates[r.mob.id] end)
    if #list == 0 then return false end
    say("Farming " .. GOLD .. name .. "|r at level " .. level .. ":")
    show(list, AskBot.Option("maxResults"), function(r)
        return string.format(r.by >= 10 and "%d an hour" or "%.1f an hour", r.by >= 10 and math.floor(r.by + 0.5) or r.by) .. ", " .. gold(r) .. " in all"
    end)
    footer(pace, scan)
    say("  " .. askLink("what drops " .. name))
    return true
end
