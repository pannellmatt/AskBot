-- PetPlanner.lua
-- "/ab pet upgrades": what your hunter pet can learn next and which beast to tame for it.
-- WoW Forever keeps vanilla's loop: tame a beast that knows a rank, fight with it until chat
-- says you learned it, then teach your pet in Beast Training (pet level and training points
-- permitting). The hunter keeps every learned rank. You can only tame beasts up to your level.
-- Data: PetData.lua, baked from TrueshotLodge (tools/tslbake.lua).

local _, AskBot = ...
local D, Out = AskBot.Data, AskBot.Out
local Pet = {}
AskBot.PetPlanner = Pet
local GOLD, GREY, say = Out.GOLD, Out.GREY, Out.say
local pinLink, shortHow, makeLink = Out.pinLink, Out.shortHow, Out.makeLink
local RED, GREEN = "|cffff4040", "|cff40c040"
local MAX_POINTS = 30 -- spawn points per beast handed to the route planner

local function data() return AskBot.PetData end

--- "Owl" (the old name) and plural or lower-case family names to the data's family name.
function Pet.FamilyName(text)
    if type(text) ~= "string" then return nil end
    local key = text:lower():gsub("^%s+", ""):gsub("%s+$", "")
    if (key == "owl" or key == "owls") and data().families["Bird of Prey"] then return "Bird of Prey" end
    if key == "wolves" then return "Wolf" end
    for name in pairs(data().families) do
        local n = name:lower()
        if key == n or key == n .. "s" or key == n .. "es" then return name end
    end
end

-- spell id -> { ability, rank } for the pet's own spells (to read its spellbook).
local bySpell
local function rankOfSpell(id)
    if not bySpell then
        bySpell = {}
        for _, a in ipairs(data().abilities) do
            for _, r in ipairs(a.ranks) do bySpell[r[5]] = { a, r } end
        end
    end
    return bySpell[id]
end

local function isTrue(v) return v == true or v == 1 end

--- Whether the hunter has learned a rank (the rank's own teaching spell).
function Pet.HunterKnows(rank)
    local id = rank[4]
    if not id or id == 0 then return false end
    if IsPlayerSpell then
        local ok, v = pcall(IsPlayerSpell, id)
        if ok and isTrue(v) then return true end
    end
    if C_SpellBook and C_SpellBook.IsSpellKnown then
        local ok, v = pcall(C_SpellBook.IsSpellKnown, id)
        if ok and isTrue(v) then return true end
    end
    return false
end

--- The pet's spells from its spellbook: { [ability name] = rank number }, and how many
--- active (non-passive) abilities it has.
local function readPetBook()
    local known, actives = {}, 0
    local count
    if C_SpellBook and C_SpellBook.HasPetSpells then count = C_SpellBook.HasPetSpells()
    elseif HasPetSpells then count = HasPetSpells() end
    if type(count) ~= "number" then return known, actives end
    local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Pet
    for slot = 1, count do
        local id
        if C_SpellBook and C_SpellBook.GetSpellBookItemInfo and bank then
            local info = C_SpellBook.GetSpellBookItemInfo(slot, bank)
            id = info and info.spellID
        elseif GetSpellBookItemInfo then
            local _, action = GetSpellBookItemInfo(slot, BOOKTYPE_PET or "pet")
            id = type(action) == "number" and action % 0x1000000 or nil
        end
        local hit = type(id) == "number" and rankOfSpell(id)
        if hit then
            local name, n = hit[1].name, hit[2][1]
            if not known[name] then
                if not hit[1].passive then actives = actives + 1 end
            end
            if n > (known[name] or 0) then known[name] = n end
        end
    end
    return known, actives
end

--- Your pet now, or the last one seen (saved per character): { family, level, name, known,
--- actives, free, stale }. nil if there's none.
local function currentPet()
    if UnitExists("pet") then
        local family = Pet.FamilyName(UnitCreatureFamily("pet"))
        if family then
            local known, actives = readPetBook()
            local free
            if GetPetTrainingPoints then
                local total, spent = GetPetTrainingPoints()
                if type(total) == "number" and type(spent) == "number" then free = total - spent end
            end
            local pet = { family = family, level = UnitLevel("pet"), name = UnitName("pet"), known = known,
                actives = actives, free = free }
            AskBotCharDB = AskBotCharDB or {}
            AskBotCharDB.pet = pet
            return pet
        end
    end
    local saved = AskBotCharDB and AskBotCharDB.pet
    if saved then
        local copy = {}
        for k, v in pairs(saved) do copy[k] = v end
        copy.stale = true
        return copy
    end
end

local function canLearn(a, family)
    if not a.families then return true end
    for _, f in ipairs(a.families) do if f == family then return true end end
    return false
end

-- Beasts as places for the route planner, cached.
local PACK = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local digit = {}
for i = 1, #PACK do digit[PACK:byte(i)] = i - 1 end
local function unpackPoints(map, packed, into)
    for i = 1, #packed - 2, 3 do
        local a, b, c = packed:byte(i, i + 2)
        local n = digit[a] * 4096 + digit[b] * 64 + digit[c]
        into[#into + 1] = { map, math.floor(n / 501) / 5, (n % 501) / 5 }
    end
end
local places = {}
function Pet.BeastPlace(id)
    local p = places[id]
    if p ~= nil then return p or nil end
    local b = data().beasts[id]
    if not b then places[id] = false; return nil end
    local points = {}
    for map, packed in pairs(b[8]) do unpackPoints(map, packed, points) end
    local spawns
    if #points > 0 then
        local step, picked = math.max(1, #points / MAX_POINTS), {}
        for i = 1, #points, step do picked[#picked + 1] = points[math.floor(i)] end
        spawns = D.SpawnsFromMapPoints(picked)
    else
        spawns = {}
        for _, area in ipairs(b[7]) do
            for _, s in ipairs(D.DungeonEntranceSpawns(area) or {}) do spawns[#spawns + 1] = s end
        end
        if #spawns == 0 then
            local q = D.NpcPlace(id)
            spawns = q and q.spawns or {}
        end
    end
    p = { kind = "npc", id = id, name = b[1], family = b[2], minLevel = b[3] or nil, maxLevel = b[4] or b[3] or nil,
        class = b[5] or nil, tamed = b[6], spawns = spawns }
    places[id] = p
    return p
end

--- The best beast to tame for `rank` at your level: verified tames first, then not elite,
--- then the nearest. nil if none is within your level (or none is known).
local function bestBeast(rank, level)
    local pool = {}
    for _, id in ipairs(rank[6]) do
        local p = Pet.BeastPlace(id)
        if p and #p.spawns > 0 and (p.minLevel or 0) <= level then pool[#pool + 1] = p end
    end
    if #pool == 0 then return nil end
    for _, keep in ipairs({ function(p) return p.tamed end, function(p) return not (p.class or ""):find("Elite") end }) do
        local kept = {}
        for _, p in ipairs(pool) do if keep(p) then kept[#kept + 1] = p end end
        if #kept > 0 then pool = kept end
    end
    return D.Rank(pool)[1]
end

local function rankName(a, r) return a.name .. " " .. r[1] end

local function tpText(cost, free)
    local t = cost > 0 and ("+" .. cost .. " TP") or "0 TP"
    if free and cost > free then return RED .. t .. " (" .. free .. " free)|r" end
    return t
end

local function beastText(r)
    local p = r.place
    local lvl = p.minLevel and (" " .. p.minLevel .. (p.maxLevel and p.maxLevel ~= p.minLevel and ("-" .. p.maxLevel) or "")) or ""
    local tag = p.class and (GREY .. " " .. p.class:lower() .. "|r") or ""
    local where = r.spawn.dungeon and ("in " .. r.spawn.dungeon) or D.ZoneName(r.spawn.uiMapId)
    return GOLD .. p.name .. "|r" .. lvl .. tag .. " - " .. where .. " (" .. shortHow(r) .. ") " .. pinLink(p, r.spawn)
end

--- One plan line per ability the pet's family learns by taming.
local function planAbility(a, pet, level, lines)
    local have = pet.known[a.name] or 0
    local haveTp = 0
    local target -- highest rank the pet's level allows
    for _, r in ipairs(a.ranks) do
        if r[1] == have then haveTp = r[3] end
        if r[2] <= pet.level then target = r end
    end
    local nextRank
    for _, r in ipairs(a.ranks) do
        if r[1] > have and r[2] > pet.level then nextRank = r; break end
    end
    local later = nextRank and (GREY .. " - rank " .. nextRank[1] .. " at pet " .. nextRank[2] .. "|r") or ""
    if not target or target[1] <= have then
        if nextRank and have > 0 then lines.waiting[#lines.waiting + 1] = rankName(a, nextRank) .. " at pet " .. nextRank[2] end
        return
    end
    local isNew = have == 0 and not a.passive
    local slots = isNew and pet.actives and pet.actives >= 4 and (GREY .. " (all 4 slots used)|r") or ""
    -- Taught now: the highest rank above the pet's that you know and its level allows.
    local teach
    for _, r in ipairs(a.ranks) do
        if r[1] > have and r[2] <= pet.level and not AskBot.asker and Pet.HunterKnows(r) then teach = r end
    end
    if teach == target then
        lines.teach[#lines.teach + 1] = "  " .. GREEN .. rankName(a, target) .. "|r <" .. tpText(target[3] - haveTp, pet.free)
            .. ">: you know it - teach it in Beast Training" .. slots .. later
        return
    end
    -- Otherwise tame for the highest rank (above what you know) that has a beast within your level.
    local floor = teach and teach[1] or have
    for i = #a.ranks, 1, -1 do
        local r = a.ranks[i]
        if r[1] > floor and r[2] <= pet.level then
            local best = bestBeast(r, level)
            if best then
                local also = teach and (GREY .. " (or teach rank " .. teach[1] .. " now)|r") or ""
                local list = isNew and lines.new or lines.tame
                list[#list + 1] = { time = best.time or math.huge, text = "  " .. rankName(a, r) .. " <"
                    .. tpText(r[3] - haveTp, pet.free) .. ">: tame " .. beastText(best) .. also .. slots .. later }
                return
            end
        end
    end
    if teach then
        lines.teach[#lines.teach + 1] = "  " .. GREEN .. rankName(a, teach) .. "|r <" .. tpText(teach[3] - haveTp, pet.free)
            .. ">: you know it - teach it in Beast Training" .. slots .. later
    else
        lines.none[#lines.none + 1] = rankName(a, target)
    end
end

--- Trainer ranks (Growl, Great Stamina, Natural Armor, resistances) the pet's level allows.
local function trainerLine(pet)
    local parts, resist = {}, nil
    for _, a in ipairs(data().abilities) do
        if a.trainer then
            local have, top = pet.known[a.name] or 0, nil
            for _, r in ipairs(a.ranks) do if r[2] <= pet.level and r[1] > have then top = r end end
            if top then
                if a.name:find("Resistance$") then resist = math.max(resist or 0, top[1])
                else parts[#parts + 1] = rankName(a, top) end
            end
        end
    end
    if resist then parts[#parts + 1] = "resistances up to " .. resist end
    if #parts == 0 then return nil end
    return "  " .. GREY .. "Pet trainer:|r " .. table.concat(parts, ", ") .. " "
        .. makeLink("nearest", function() AskBot.Ask("where is my nearest pet trainer") end)
end

local function byTime(a, b) return a.time < b.time end

local PATTERNS = {
    "^pet upgrades? for an? (.+)$", "^pet upgrades? for (.+)$", "^pet planner for an? (.+)$", "^pet planner for (.+)$",
    "^what can an? (.+) learn$", "^what should an? (.+) learn$",
    "^pet upgrades?$", "^pet planner$", "^pet plan$", "^what can my pet learn$", "^what should my pet learn$",
    "^what should i tame$", "^what should i tame next$", "^what to tame$", "^what to tame next$",
    "^pet abilities$", "^pet skills$", "^upgrade my pet$", "^my pet upgrades?$", "^pet training$",
}

--- Whether `q` (normalized) asks for pet upgrades, and the family it names, if any.
function Pet.question(q)
    for _, p in ipairs(PATTERNS) do
        local found, _, family = q:find(p)
        if found then return true, family end
    end
    return false
end

--- `familyText`: plan for a fresh pet of that family at your level instead of your own pet.
function Pet.answer(familyText)
    if not data() then return say("Pet data isn't loaded.") end
    local level = Out.askerLevel()
    local pet
    if familyText then
        local family = Pet.FamilyName(familyText)
        if not family then
            local names = {}
            for name in pairs(data().families) do names[#names + 1] = name end
            table.sort(names)
            return say("I don't know the pet family \"" .. familyText .. "\". Families: " .. table.concat(names, ", ") .. ".")
        end
        pet = { family = family, level = level, known = {}, actives = 0, fresh = true }
    else
        if Out.askerClass() ~= "HUNTER" then return say("Pet upgrades are for hunters. Try " .. GOLD .. "/ab pet upgrades for cat|r.") end
        if AskBot.asker then return say("I can't see your pet from here: ask " .. GOLD .. "!ask pet upgrades for wolf|r (your pet's family).") end
        pet = currentPet()
        if not pet then return say("Summon your pet first (or ask " .. GOLD .. "/ab pet upgrades for wolf|r).") end
    end
    pet.level = math.min(pet.level or level, level)
    local head = pet.fresh and ("A new " .. pet.family .. " at level " .. pet.level)
        or ((pet.name and (pet.name .. ", ") or "") .. pet.family .. " level " .. pet.level
            .. (pet.free and (", " .. pet.free .. " TP free") or "") .. (pet.stale and (GREY .. " (last seen)|r") or ""))
    local diet = data().families[pet.family].diet
    say(head .. GREY .. " - eats " .. diet .. "|r:")

    local lines = { teach = {}, tame = {}, new = {}, none = {}, waiting = {} }
    for _, a in ipairs(data().abilities) do
        if not a.trainer and canLearn(a, pet.family) then planAbility(a, pet, level, lines) end
    end
    table.sort(lines.tame, byTime)
    table.sort(lines.new, byTime)
    for _, t in ipairs(lines.teach) do say(t) end
    for _, t in ipairs(lines.tame) do say(t.text) end
    if #lines.new > 0 then
        if not pet.fresh then say("  " .. GREY .. "New abilities:|r") end
        for _, t in ipairs(lines.new) do say(t.text) end
    end
    local trainer = trainerLine(pet)
    if trainer then say(trainer) end
    if #lines.none > 0 then
        say("  " .. GREY .. "No known beast within your level for: " .. table.concat(lines.none, ", ") .. "|r")
    end
    if #lines.teach + #lines.tame + #lines.new == 0 and not trainer then
        say("  Nothing to learn now." .. (#lines.waiting > 0 and (GREY .. " Next: " .. table.concat(lines.waiting, ", ") .. "|r") or ""))
    end
    if #lines.tame + #lines.new > 0 then
        say("  " .. GREY .. "To learn: stable your pet, tame the beast, turn its other skills off and use the skill until chat says you learned it.|r")
    end
end
