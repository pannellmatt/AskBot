-- Spelling.lua
-- The closest name to one AskBot couldn't find ("coper" -> copper, "gryan stoutmantel"), so a typo still gets an answer.
-- Only used once an answer has given up (Out.miss), so a name that exists is never second-guessed.

local _, AskBot = ...
local D = AskBot.Data
local Spelling = {}
AskBot.Spelling = Spelling

local min, abs, byte = math.min, math.abs, string.byte

--- Letters you may get wrong in a word or name this long. Short words turn into each other too easily.
local function allowed(length) return length < 4 and 0 or length < 8 and 1 or 2 end

local before, last, row = {}, {}, {}
--- Letters added, missed, wrong or swapped with the next between a and b; nil when over `most`.
function Spelling.Distance(a, b, most)
    local la, lb = #a, #b
    if abs(la - lb) > most then return nil end
    for j = 0, lb do last[j] = j end
    for i = 1, la do
        row[0] = i
        local ca, least = byte(a, i), i
        for j = 1, lb do
            local cb = byte(b, j)
            local d = min(last[j] + 1, row[j - 1] + 1, last[j - 1] + (ca == cb and 0 or 1))
            if i > 1 and j > 1 and ca == byte(b, j - 1) and byte(a, i - 1) == cb then d = min(d, before[j - 2] + 1) end
            row[j] = d
            if d < least then least = d end
        end
        if least > most then return nil end
        before, last, row = last, row, before
    end
    return last[lb] <= most and last[lb] or nil
end

-- What can be asked about, as lists of { name key, ... }.
local function places()
    local out, seen = {}, {}
    for _, target in ipairs({ "flight", "inn" }) do
        for _, p in ipairs(D.byTarget[target] or {}) do
            for _, s in ipairs(p.spawns or {}) do
                if s.uiMapId and not seen[s.uiMapId] then
                    seen[s.uiMapId] = true
                    out[#out + 1] = { D.NameKey(D.ZoneName(s.uiMapId)) }
                end
            end
        end
    end
    for _, e in ipairs(D.DungeonNames()) do out[#out + 1] = e end
    return out
end
local function services()
    local out = {}
    for _, t in ipairs(AskBot.targets) do out[#out + 1] = { D.NameKey(t.label) } end
    return out
end
local LISTS = {
    services = services, places = places,
    gather = function() return D.gatherNames end, items = function() return D.itemNames end,
    npcs = function() return D.npcNames end, quests = function() return D.questNames end,
    bosses = function() return AskBot.Loot.bossNames or {} end, instances = function() return AskBot.Loot.instanceNames or {} end,
}
-- Where to look for each kind of question; the first list wins between equally close names.
local ORDER = {
    gather = { "gather", "items" }, get = { "gather", "items", "npcs", "quests" },
    buy = { "items" }, drop = { "items" }, price = { "items" }, loot = { "bosses", "instances", "npcs", "items" },
    chain = { "places", "quests" }, after = { "quests" }, whoHas = { "quests" }, questStart = { "quests" }, questEnd = { "quests" },
    any = { "services", "npcs", "gather", "items", "quests", "places" },
}

-- The words in each list, and how many names have them.
local words, wordsFrom = {}, {}
local function wordsOf(name, list)
    if words[name] and wordsFrom[name] == #list then return words[name] end
    local w = {}
    for _, e in ipairs(list) do
        for word in e[1]:gmatch("%S+") do w[word] = (w[word] or 0) + 1 end
    end
    words[name], wordsFrom[name] = w, #list
    return w
end

--- The closest whole name in `list`, and how far off it is.
local function closestName(list, key)
    local most, first, best = allowed(#key), byte(key, 1), nil
    if most == 0 then return nil end
    for _, e in ipairs(list) do
        local name = e[1]
        if byte(name, 1) == first and abs(#name - #key) <= most then
            local d = Spelling.Distance(key, name, most)
            if d and d > 0 then
                best, most = name, d - 1
                if d == 1 then break end
            end
        end
    end
    return best, best and most + 1
end

--- `key` with each word `list` doesn't have swapped for the closest it does ("coper vein"), if a name fits then.
local function closestWords(name, list, key)
    local have, out, off = wordsOf(name, list), {}, 0
    for word in key:gmatch("%S+") do
        if not have[word] then
            local most, first, best, times = allowed(#word), byte(word, 1), nil, 0
            if most == 0 then return nil end
            local near = most + 1
            for other, n in pairs(have) do
                if byte(other, 1) == first and abs(#other - #word) <= most then
                    local d = Spelling.Distance(word, other, most)
                    -- As close: the more common word, then by the alphabet, so the answer is always the same.
                    if d and (d < near or (d == near and (n > times or (n == times and other < best)))) then best, near, times = other, d, n end
                end
            end
            if not best then return nil end
            word, off = best, off + near
        end
        out[#out + 1] = word
    end
    if off == 0 then return nil end
    local fixed = table.concat(out, " ")
    return D.FindByName(list, fixed) and fixed or nil, off
end

--- The name `text` most likely means, for a question of this intent (see ORDER; nil: any); nil if nothing is close.
function Spelling.Fix(text, intent)
    local key = D.NameKey(text)
    if #key < 4 or #key > 60 then return nil end
    local order, best, off = ORDER[intent or "any"] or ORDER.any, nil, nil
    -- Spelt right, just not what the question needed ("mats for" something nobody makes).
    for _, name in ipairs(order) do
        for _, e in ipairs(LISTS[name]()) do if e[1] == key then return nil end end
    end
    for _, name in ipairs(order) do
        local list = LISTS[name]()
        local found, d = closestName(list, key)
        -- An everyday word on its own ("thanks", "mount") isn't a slip in one word of some long name.
        local loose = intent ~= nil or key:find(" ") or #key >= 8 or name == "gather" or name == "services" or name == "places"
        if loose and (not found or d > 1) then
            local fixed, f = closestWords(name, list, key)
            if fixed and (not found or f < d) then found, d = fixed, f end
        end
        if found and (not off or d < off) then best, off = found, d end
        if off == 1 then break end
    end
    return best
end
