-- Professions.lua
-- Gathering and professions: nodes, recipe sources, mats, skill-up plans, skinning, and
-- recording recipes from the profession window.

local _, AskBot = ...
local D = AskBot.Data
local Out = AskBot.Out
local Professions = {}
AskBot.Professions = Professions
local GOLD, GREY, say, captureForMap, autoPin = Out.GOLD, Out.GREY, Out.say, Out.captureForMap, Out.autoPin
local makeLink, pinLink, shortHow, describe = Out.makeLink, Out.pinLink, Out.shortHow, Out.describe
local pinBest = Out.pinBest
local itemName, answerItem = AskBot.Quests.itemName, AskBot.Quests.answerItem
local itemLinkText, bagCount = AskBot.Quests.itemLinkText, AskBot.Quests.bagCount

--------------------------------------------------------------------------------------------
-- Gathering: mining veins, herbs, fishing schools
--------------------------------------------------------------------------------------------

--- Your rank in a profession: a number, false if you don't have it, nil if unknown
--- (answering someone else, or the skill API is missing).
local function professionSkill(prof)
    if AskBot.asker then return nil end
    if GetNumSkillLines and GetSkillLineInfo then
        for i = 1, GetNumSkillLines() do
            local name, isHeader, _, rank = GetSkillLineInfo(i)
            if name == prof and not isHeader then return rank end
        end
        return false
    end
    -- Modern clients: GetProfessions() gives indexes for GetProfessionInfo().
    if GetProfessions and GetProfessionInfo then
        local list = { GetProfessions() }
        for i = 1, 5 do
            local index = list[i]
            if index then
                local name, _, rank = GetProfessionInfo(index)
                if name == prof then return rank end
            end
        end
        return false
    end
    return nil
end
AskBot.ProfessionSkill = professionSkill

-- Vanilla gathering colours: orange until skill+25, yellow until +50, green until +100.
local function skillColour(rank, req)
    if not rank or not req then return "|cffc0c0c0" end
    if rank < req then return "|cffff4040" end
    if rank < req + 25 then return "|cffff8040" end
    if rank < req + 50 then return "|cffffff00" end
    if rank < req + 100 then return "|cff40c040" end
    return "|cff808080"
end

local function skillLabel(node, rank)
    if not node.skill then return node.prof end
    return skillColour(rank, node.skill) .. node.prof .. " " .. node.skill .. "|r"
end

--- Node names for a gathering subject ("copper", "copper ore", "peacebloom", "tin vein").
--- `mode`: nil for the exact name only; "suffix" also tries adding " ore", " vein" etc.;
--- "fuzzy" also accepts partial names. Returns the node names and the display name matched.
local function nodeLookup(subject, mode)
    subject = subject:gsub("^the ", "")
    local tries = { subject }
    if mode then
        for _, suffix in ipairs({ " ore", " vein", " deposit", " school" }) do tries[#tries + 1] = subject .. suffix end
    end
    for _, t in ipairs(tries) do
        local e = D.gatherKeys[D.NameKey(t)]
        if e then return e.nodes, e.display end
    end
    if mode == "fuzzy" then
        local hits = D.FindByName(D.gatherNames, subject)
        if hits then
            local e = D.gatherKeys[hits[1][1]]
            return e.nodes, e.display
        end
    end
end

--- Is the zone on `uiMapId` called `key` (a NameKey)? "stormwind" matches Stormwind City.
local function zoneIs(uiMapId, key)
    local name = D.NameKey(D.ZoneName(uiMapId) or "")
    return name == key or name:sub(1, #key + 1) == key .. " "
end

--- The uiMapId of a spawn of these gathering nodes in zone `key`, or nil.
local function nodesIn(nodeNames, key)
    for _, name in ipairs(nodeNames) do
        local p = D.GatherPlace(name)
        for _, s in ipairs(p and p.spawns or {}) do
            if s.uiMapId and zoneIs(s.uiMapId, key) then return s.uiMapId end
        end
    end
end

--- Like nodeLookup, plus a zone after the node ("tin loch modan", "copper in elwynn"): returns
--- the node names, the display name and the zone ({ key = NameKey, map = uiMapId }). The zone must be one some
--- gathering node spawns in, so "tin loch modan" can't be mistaken for a longer node name.
local function gatherLookup(subject, mode)
    local nodes, display = nodeLookup(subject, mode)
    if nodes then return nodes, display end
    local words = {}
    for w in subject:gmatch("%S+") do words[#words + 1] = w end
    for i = #words - 1, 1, -1 do
        local left = table.concat(words, " ", 1, i):gsub(" in$", ""):gsub(" at$", ""):gsub(" around$", "")
        local key = D.NameKey(table.concat(words, " ", i + 1):gsub("^in ", ""):gsub("^at ", ""):gsub("^around ", ""))
        nodes, display = nodeLookup(left, mode or "suffix")
        if nodes and key ~= "" then
            local map = nodesIn(nodes, key)
            if not map then
                for other in pairs(D.gather) do
                    map = nodesIn({ other }, key)
                    if map then break end
                end
            end
            if map then return nodes, display, { key = key, map = map } end
        end
    end
end

--- Nearest node of each type, then the zones with the most spawn points, then a skill check.
--- With `zone` (from gatherLookup), only that zone's spawns count.
local function answerGather(nodeNames, heading, noSkillNote, zone)
    local places, all = {}, {}
    for _, name in ipairs(nodeNames) do
        local p = D.GatherPlace(name)
        if p and zone then
            local inZone = {}
            for _, s in ipairs(p.spawns) do
                if s.uiMapId and zoneIs(s.uiMapId, zone.key) then inZone[#inZone + 1] = s end
            end
            p = setmetatable({ spawns = inZone }, { __index = p })
        end
        if p and #p.spawns > 0 then
            places[#places + 1] = p
            for _, s in ipairs(p.spawns) do all[#all + 1] = s end
        end
    end
    if #places == 0 and zone then
        return say("Questie has no " .. GOLD .. table.concat(nodeNames, ", ") .. "|r spawn points in "
            .. (D.ZoneName(zone.map) or "that zone") .. ".")
    end
    if #places == 0 then
        return say("Questie has no spawn points for " .. GOLD .. table.concat(nodeNames, ", ") .. "|r.")
    end
    if heading then say(heading) end

    local prof = places[1].node.prof
    local rank = professionSkill(prof)
    for _, p in ipairs(places) do p.sub = skillLabel(p.node, rank) end
    captureForMap(places)
    local results, havePosition = D.Rank(places)
    for i = 1, math.min(3, #results) do
        say((heading and "  " or "") .. describe(results[i]))
    end

    -- Where the nodes are thickest: the top zones by spawn points, with travel to each.
    local byZone, zones = {}, {}
    for _, s in ipairs(all) do
        local z = byZone[s.uiMapId]
        if not z then
            z = { spawns = {}, uiMapId = s.uiMapId }
            byZone[s.uiMapId] = z
            zones[#zones + 1] = z
        end
        z.spawns[#z.spawns + 1] = s
    end
    if #zones > 1 then
        table.sort(zones, function(a, b) return #a.spawns > #b.spawns end)
        local parts = {}
        for i = 1, math.min(3, #zones) do
            local z = zones[i]
            local zp = { kind = "object", name = results[1].place.name, spawns = z.spawns }
            local r = D.Rank({ zp })[1]
            local how = r.time and (" (" .. shortHow(r) .. ")") or ""
            parts[#parts + 1] = D.ZoneName(z.uiMapId) .. " " .. #z.spawns .. how .. " " .. pinLink(zp, r.spawn)
        end
        say(GREY .. "  Most nodes:|r " .. table.concat(parts, ", "))
    end

    -- Can you gather it?
    local lowest
    for _, p in ipairs(places) do
        if p.node.skill and (not lowest or p.node.skill < lowest) then lowest = p.node.skill end
    end
    if noSkillNote or prof == "Fishing" then
        -- nothing to add (a "where should I mine" heading already says it)
    elseif rank == false then
        say(GREY .. "  You don't have " .. prof .. ".|r")
    elseif rank and lowest and rank < lowest then
        say(GREY .. "  You need " .. prof .. " " .. lowest .. " (you have " .. rank .. ").|r")
    end
    if not havePosition then
        say(GREY .. "  (No position known, so these aren't sorted by distance.)|r")
    end
    pinBest(results[1])
end

--- "Where should I mine?": the best node type for your skill, and what opens up next.
local function answerGatherBest(prof)
    local rank = professionSkill(prof)
    local best, nextUp = {}, nil
    local target = rank or 1
    local bestSkill
    for name, node in pairs(D.gather) do
        if node.prof == prof and node.skill and not node.special then
            if node.skill <= target and (not bestSkill or node.skill > bestSkill) then bestSkill = node.skill end
        end
    end
    for name, node in pairs(D.gather) do
        if node.prof == prof and node.skill and not node.special then
            if node.skill == bestSkill then best[#best + 1] = name end
            if node.skill > target and (not nextUp or node.skill < nextUp.skill) then nextUp = node end
        end
    end
    if #best == 0 then return say("Questie doesn't list any " .. prof .. " nodes.") end
    table.sort(best)
    local heading
    if rank then
        heading = prof .. " " .. rank .. ": best for skill-ups"
            .. (nextUp and (GREY .. " (" .. nextUp.name .. " at " .. nextUp.skill .. ")|r") or "") .. ":"
    elseif rank == false then
        heading = "You don't have " .. prof .. " yet. Starter nodes:"
    else
        heading = "I can't see your " .. prof .. " skill, so here are the starter nodes:"
    end
    answerGather(best, heading, true)
end

--------------------------------------------------------------------------------------------
-- Professions: recipe sources, mats shopping lists, skill-up plans
--------------------------------------------------------------------------------------------

-- Words for each profession, and whether it's a crafting one (its recipes are recorded
-- from the profession window).
local PROFESSIONS = {
    { "Tailoring", { "tailoring", "tailor" }, craft = true },
    { "Leatherworking", { "leatherworking", "lw", "leatherwork" }, craft = true },
    { "Blacksmithing", { "blacksmithing", "bs", "blacksmith" }, craft = true },
    { "Alchemy", { "alchemy", "alch" }, craft = true },
    { "Enchanting", { "enchanting", "ench", "enchant" }, craft = true },
    { "Engineering", { "engineering", "engi", "eng" }, craft = true },
    { "Cooking", { "cooking", "cook" }, craft = true },
    { "First Aid", { "first aid", "firstaid" }, craft = true },
    { "Mining", { "mining", "mine" } },
    { "Herbalism", { "herbalism", "herb", "herbing" } },
    { "Skinning", { "skinning", "skin" } },
    { "Fishing", { "fishing", "fish" } },
}
local TRAINER_QUESTION = { Tailoring = "nearest tailoring trainer", Leatherworking = "nearest leatherworking trainer",
    Blacksmithing = "nearest blacksmithing trainer", Alchemy = "nearest alchemy trainer",
    Enchanting = "nearest enchanting trainer", Engineering = "nearest engineering trainer",
    Cooking = "nearest cooking trainer", ["First Aid"] = "nearest first aid trainer",
    Mining = "nearest mining trainer", Herbalism = "nearest herbalism trainer",
    Skinning = "nearest skinning trainer", Fishing = "nearest fishing trainer" }

local function professionNamed(text)
    text = " " .. text .. " "
    for _, p in ipairs(PROFESSIONS) do
        for _, w in ipairs(p[2]) do
            if text:find(" " .. w .. " ", 1, true) then return p[1], p.craft end
        end
    end
end

local function trainerLink(prof)
    local question = TRAINER_QUESTION[prof]
    return question and makeLink(prof .. " trainer", function() AskBot.Ask(question) end) or ""
end

--- Recorded recipes: AskBotCharDB.professions[prof] = { rank, max, recipes = { [key] = recipe } },
--- recipe = { name, item (id or nil), made, diff ("optimal"|"medium"|"easy"|"trivial"),
--- reagents = { { id, name, count } } }. Filled whenever a profession window opens.
local function recordedProfessions()
    return AskBotCharDB and AskBotCharDB.professions or {}
end

local function itemIdOf(link)
    return link and tonumber(link:match("|Hitem:(%d+)"))
end

local DIFFICULTY = { [0] = "optimal", [1] = "medium", [2] = "easy", [3] = "trivial" }

--- The modern profession API (C_TradeSkillUI): profession, rank, max, recipes; or nil.
local function readModernRecipes()
    local T = C_TradeSkillUI
    if not (T and T.GetAllRecipeIDs and T.GetRecipeInfo) then return nil end
    local info = (T.GetChildProfessionInfo and T.GetChildProfessionInfo())
    if not (info and info.professionName and info.professionName ~= "") then
        info = T.GetBaseProfessionInfo and T.GetBaseProfessionInfo()
    end
    local prof = info and (info.parentProfessionName or info.professionName)
    if not prof or prof == "" then
        if T.GetTradeSkillLine then prof = T.GetTradeSkillLine() end
        if not prof then return nil end
    end
    local recipes = {}
    for _, rid in ipairs(T.GetAllRecipeIDs() or {}) do
        local ri = T.GetRecipeInfo(rid)
        if ri and ri.learned and ri.name then
            local r = { name = ri.name, diff = DIFFICULTY[ri.relativeDifficulty] or "easy", reagents = {} }
            local schematic = T.GetRecipeSchematic and T.GetRecipeSchematic(rid, false)
            if schematic then
                r.item = schematic.outputItemID
                r.made = schematic.quantityMin
                for _, slot in ipairs(schematic.reagentSlotSchematics or {}) do
                    local reagent = slot.reagents and slot.reagents[1]
                    local id = reagent and reagent.itemID
                    if id then
                        local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
                        r.reagents[#r.reagents + 1] = { id = id, name = name, count = slot.quantityRequired or 1 }
                    end
                end
            end
            recipes[D.NameKey(ri.name)] = r
        end
    end
    return prof, info and info.skillLevel, info and info.maxSkillLevel, recipes
end

--- Is the open profession window someone else's: a player's linked profession, a guild list or
--- an NPC crafting order? Those aren't your recipes (Protect got another player's Enchanting 300).
local function notYours()
    local T = C_TradeSkillUI
    if IsTradeSkillLinked and IsTradeSkillLinked() then return true end
    if IsTradeSkillGuild and IsTradeSkillGuild() then return true end
    if T then
        if T.IsTradeSkillLinked and T.IsTradeSkillLinked() then return true end
        if T.IsTradeSkillGuild and T.IsTradeSkillGuild() then return true end
        if T.IsNPCCrafting and T.IsNPCCrafting() then return true end
    end
    return false
end

local function recordRecipes(kind)
    if notYours() then return end
    local api
    if kind == "craft" then
        api = { line = GetCraftDisplaySkillLine, num = GetNumCrafts, info = GetCraftInfo, link = GetCraftItemLink,
            nReag = GetCraftNumReagents, reag = GetCraftReagentInfo, reagLink = GetCraftReagentItemLink }
    else
        api = { line = GetTradeSkillLine, num = GetNumTradeSkills, info = GetTradeSkillInfo, link = GetTradeSkillItemLink,
            nReag = GetTradeSkillNumReagents, reag = GetTradeSkillReagentInfo, reagLink = GetTradeSkillReagentItemLink,
            made = GetTradeSkillNumMade }
    end
    local prof, rank, max
    local recipes = {}
    if api.line and api.num and api.info then
        prof, rank, max = api.line()
    elseif kind ~= "craft" then
        prof, rank, max, recipes = readModernRecipes()
        recipes = recipes or {}
    end
    if not prof or prof == "UNKNOWN" or prof == "" then return end
    for i = 1, (api.line and api.num and api.info and api.num()) or 0 do
        local name, kindOrSub, diffOrNil = api.info(i)
        -- Trade skills: name, type. Crafts (enchanting): name, subSpellName, type.
        local diff = (kind == "craft") and diffOrNil or kindOrSub
        if name and diff and diff ~= "header" and diff ~= "subheader" then
            local r = { name = name, diff = diff, reagents = {} }
            r.item = api.link and itemIdOf(api.link(i))
            if api.made then r.made = api.made(i) end
            for j = 1, (api.nReag and api.nReag(i)) or 0 do
                local rName, _, count = api.reag(i, j)
                local id = api.reagLink and itemIdOf(api.reagLink(i, j))
                if rName or id then r.reagents[#r.reagents + 1] = { id = id, name = rName, count = count or 1 } end
            end
            recipes[D.NameKey(name)] = r
        end
    end
    if not next(recipes) then return end
    AskBotCharDB = AskBotCharDB or {}
    AskBotCharDB.professions = AskBotCharDB.professions or {}
    -- Merge: collapsed categories and filters hide recipes, and recipes are never unlearned.
    local old = AskBotCharDB.professions[prof]
    if old then for k, r in pairs(old.recipes or {}) do if not recipes[k] then recipes[k] = r end end end
    AskBotCharDB.professions[prof] = { rank = rank, max = max, recipes = recipes, seen = time and time() or 0 }
end
AskBot.RecordRecipes = recordRecipes

local PRIMARY = { "Alchemy", "Blacksmithing", "Enchanting", "Engineering", "Herbalism", "Leatherworking", "Mining", "Skinning", "Tailoring" }
--- At login: main professions you don't have (dropped, or another player's linked window recorded before
--- AskBot told them apart) leave the recorded ones, kept aside in formerProfessions. Only once the game
--- lists one you do have: a closed or unread skill list shows none of them.
function AskBot.DropFormerProfessions()
    local recorded = recordedProfessions()
    local gone, has = {}, false
    for _, prof in ipairs(PRIMARY) do
        local rank = professionSkill(prof)
        if rank then has = true elseif rank == false and recorded[prof] then gone[#gone + 1] = prof end
    end
    if not has then return end
    if recorded[""] then gone[#gone + 1] = "" end
    for _, prof in ipairs(gone) do
        AskBotCharDB.formerProfessions = AskBotCharDB.formerProfessions or {}
        AskBotCharDB.formerProfessions[prof], recorded[prof] = recorded[prof], nil
    end
end

--- A recipe you know by (crafted) name: recipe, profession.
local function knownRecipe(name)
    local key = D.NameKey(name)
    for prof, p in pairs(recordedProfessions()) do
        if p.recipes[key] then return p.recipes[key], prof end
    end
    for prof, p in pairs(recordedProfessions()) do
        for k, r in pairs(p.recipes) do
            if k:find(key, 1, true) then return r, prof end
        end
    end
end

--- Price of one reagent: copper, and where ("AH" / "vendor"), or nil. `steady`: an AH mat at
--- its usual price (from AHDB's history) rather than today's listing, when there's history.
local function reagentPrice(id, steady)
    local P = AskBot.Prices
    if not id then return nil end
    local vendor = ItemDB.vendors and ItemDB.vendors(id)
    local vb, guessed = nil, false
    if P and P.VendorBuy then vb, guessed = P.VendorBuy(id) end
    -- A price seen at a merchant wins. A guessed one (4x what vendors pay) only stands in when the
    -- AH has none: Frilled Lichen is listed as sold by a Black Market agent, so the guess said
    -- 1s 20c while the AH wanted 35s.
    if vendor and #vendor > 0 and vb and not guessed then return vb, "vendor" end
    local ah = P and P.Available() and P.Auction(id) or nil
    if steady and P and P.Typical then ah = P.Typical(id) or ah end
    if ah then return ah, "AH" end
    if vendor and #vendor > 0 and vb then return vb, "vendor" end
    if vendor and #vendor > 0 then return nil, "vendor" end
end

--- Mats for `count` crafts: lines with what you have and what to buy, and the cost.
local function answerMats(recipe, prof, count, ignoreHeld)
    count = math.max(1, count or 1)
    local made = recipe.made or 1
    local itemText = recipe.item and itemLinkText(recipe.item) or (GOLD .. recipe.name .. "|r")
    say(itemText .. (count > 1 and (" x" .. count) or "") .. " (" .. prof .. "):"
        .. (made > 1 and (GREY .. " makes " .. made * count .. "|r") or "")
        .. (ignoreHeld and (GREY .. " buying everything|r") or ""))
    local total, unknown, haveAll = 0, false, true
    for _, r in ipairs(recipe.reagents) do
        local need = r.count * count
        local have = ignoreHeld and 0 or bagCount(r.id, true)
        local buy = math.max(0, need - have)
        local name = r.id and itemLinkText(r.id) or r.name or "?"
        local line = "  " .. need .. " " .. name .. ": "
        if buy == 0 then
            line = line .. "|cff40ff40have " .. have .. "|r"
        else
            haveAll = false
            local price, where = reagentPrice(r.id)
            line = line .. (have > 0 and ("have " .. have .. ", ") or "") .. "buy " .. buy
            if price then
                total = total + price * buy
                line = line .. GREY .. " (" .. where .. " " .. AskBot.Prices.Format(price) .. " each)|r"
                    .. (where == "AH" and AskBot.Prices.BuyNote(r.id, price) or "")
            elseif where == "vendor" then
                line = line .. GREY .. " (vendors)|r"; unknown = true
            else
                unknown = true
            end
        end
        say(line)
    end
    local P = AskBot.Prices
    local sells, spiked
    if recipe.item then
        local typical
        sells, typical, spiked = P.Sale(recipe.item)
    end
    -- Mats valued at full price (held ones too), against what the item sells for.
    local fullCost, allPriced = 0, true
    for _, r in ipairs(recipe.reagents) do
        local price = reagentPrice(r.id)
        if not price then allPriced = false end
        fullCost = fullCost + (price or 0) * r.count
    end
    local function saleText()
        local perItem = fullCost / made
        return "On the AH it sells for " .. P.Format(sells) .. " each"
            .. (spiked and (GREY .. " (usual price; listed at " .. P.Format(P.Auction(recipe.item)) .. " now)|r") or "")
            .. P.ThinNote(recipe.item) .. P.UnstableNote(recipe.item) .. ", "
            .. (sells > perItem and ("so crafting saves " .. P.Format(math.floor(sells - perItem)) .. " each")
                or ("so buying it is " .. P.Format(math.floor(perItem - sells)) .. " cheaper each"))
    end
    if haveAll then
        local text = "  You have everything for " .. count .. "."
        if sells and allPriced and fullCost > 0 then
            text = text .. " Mats worth " .. P.Format(math.floor(fullCost / made)) .. " each. " .. saleText() .. "."
        end
        return say(text)
    end
    local summary = "  To buy: " .. (total > 0 and AskBot.Prices.Format(total) or "?") .. (unknown and total > 0 and "+" or "")
    if sells and total > 0 and not unknown then summary = summary .. ". " .. saleText() end
    say(summary .. ".")
end

--- The craft called `name` (one of your professions first), or nil.
local function craftFor(name)
    local C = AskBot.Crafts
    if not C or C.status ~= "ready" then return nil end
    local found = C.Find(name)
    if not found then return nil end
    for _, c in ipairs(found) do
        if professionSkill(c.prof) or recordedProfessions()[c.prof] then return c end
    end
    return found[1]
end

--- A craft in the shape answerMats takes.
local function craftAsRecipe(c)
    local r = { name = AskBot.Crafts.Name(c) or ("spell " .. c.spell), item = c.item, made = c.made, reagents = {} }
    for _, g in ipairs(c.reagents) do r.reagents[#r.reagents + 1] = { id = g.id, count = g.count } end
    return r
end

--- "[Tailoring trainer]" (when a trainer teaches it) or "[Pattern: X]" (a link to where it comes from).
local function learnFrom(c)
    if c.recipe and not c.trainCost then
        local id = c.recipe
        return makeLink(itemName(id) or ("recipe " .. id), function() answerItem(nil, "get", { { nil, id, itemName(id) } }) end)
    end
    return trainerLink(c.prof)
end

--- "X is made with Alchemy 90 (you have 120), from [Alchemy trainer]. [mats]": up to 2 crafts
--- that make item `id`. Returns true if it said anything. (Quests.lua's item answer calls it.)
function AskBot.CraftedLines(id, name)
    local list = AskBot.Crafts.byItem and AskBot.Crafts.byItem[id]
    if not list then return false end
    for i = 1, math.min(2, #list) do
        local c = list[i]
        local rank = professionSkill(c.prof)
        local note = ""
        if rank and rank >= c.learn then note = GREY .. " (you have " .. rank .. ")|r"
        elseif rank then note = GREY .. " (you have " .. rank .. ", " .. (c.learn - rank) .. " to go)|r" end
        local from = (c.recipe or c.trainCost) and (", from " .. learnFrom(c)) or (GREY .. ", recipe source unknown|r")
        if c.spec and not (IsPlayerSpell and IsPlayerSpell(c.spec)) then
            local getSpell = (C_Spell and C_Spell.GetSpellName) or GetSpellInfo
            from = from .. " |cffff8040(needs " .. tostring(getSpell and getSpell(c.spec) or "a specialisation") .. ")|r"
        end
        local made = (c.made and c.made > 1) and (" (makes " .. c.made .. ")") or ""
        say((i == 1 and (GOLD .. (name or itemName(id) or "It") .. "|r is made with ") or "  or ") .. GOLD .. c.prof .. " " .. c.learn .. "|r"
            .. note .. from .. made .. ". " .. makeLink("mats", function() answerMats(craftAsRecipe(c), c.prof, 1) end))
    end
    return true
end

--- Where to get the recipe for `name`: recipe item sources, or the trainer.
local function answerRecipe(name)
    local known, prof
    if not AskBot.asker then known, prof = knownRecipe(name) end
    if known then
        say("You already know " .. (known.item and itemLinkText(known.item) or (GOLD .. known.name .. "|r")) .. " (" .. prof .. "). "
            .. makeLink("mats", function() answerMats(known, prof, 1) end))
        return
    end
    local c = craftFor(name)
    if c then
        -- The skill it needs, then how far you are from it.
        local cName = AskBot.Crafts.Name(c)
        local learn = c.learn
        local what = (c.item and itemLinkText(c.item) or (GOLD .. (cName or name) .. "|r"))
            .. " (" .. c.prof .. " " .. learn .. ")"
        local mats = makeLink("mats", function() answerMats(craftAsRecipe(c), c.prof, 1) end)
        local rank = not AskBot.asker and professionSkill(c.prof)
        if not AskBot.asker and rank == nil then
            local p = recordedProfessions()[c.prof]
            rank = p and p.rank
        end
        local gap = ""
        if rank == false then gap = " You don't have " .. c.prof .. "."
        elseif rank and rank >= learn then gap = " |cff40ff40You can learn it now (" .. rank .. ").|r"
        elseif rank then gap = " You're at " .. rank .. ": " .. (learn - rank) .. " to go." end
        local spec = ""
        if c.spec and not AskBot.Crafts.Learnable(c) then
            local getSpell = (C_Spell and C_Spell.GetSpellName) or GetSpellInfo
            spec = " |cffff8040Needs " .. ((getSpell and getSpell(c.spec)) or "a specialisation") .. ".|r"
        end
        if c.trainCost then
            say(what .. ": taught by trainers" .. (c.trainCost > 0 and (" for " .. AskBot.Prices.Format(c.trainCost)) or "")
                .. "." .. gap .. spec .. " " .. trainerLink(c.prof) .. " " .. mats)
        elseif c.recipe then
            say(what .. ": learn it from " .. itemLinkText(c.recipe) .. "." .. gap .. spec .. " " .. mats)
            answerItem(nil, "get", { { nil, c.recipe, itemName(c.recipe) } })
        else
            say(what .. ": no trainer or recipe item for it is known." .. gap .. " " .. mats)
        end
        return
    end
    local key = D.NameKey(name)
    local hits = {}
    for _, e in ipairs(D.recipeItems) do
        if e[1] == key then hits[#hits + 1] = { nil, e[2], e[3] } end
    end
    if #hits == 0 then
        for _, e in ipairs(D.recipeItems) do
            if e[1]:find(key, 1, true) and #hits < 3 then hits[#hits + 1] = { nil, e[2], e[3] } end
        end
    end
    if #hits > 0 then
        answerItem(nil, "get", { hits[1] })
        if #hits > 1 then
            local more = {}
            for i = 2, #hits do
                local h = hits[i]
                more[#more + 1] = makeLink(h[3], function() answerItem(nil, "get", { h }) end)
            end
            say(GREY .. "  Also: |r" .. table.concat(more, ", "))
        end
        return
    end
    -- No recipe item: a trainer teaches it (if it's craftable at all).
    local mine = {}
    for _, p in ipairs(PROFESSIONS) do
        if p.craft and (professionSkill(p[1]) or recordedProfessions()[p[1]]) then mine[#mine + 1] = trainerLink(p[1]) end
    end
    say("No pattern, plan or recipe item teaches \"" .. name .. "\", so if it's craftable a trainer teaches it."
        .. (#mine > 0 and (" " .. table.concat(mine, " ")) or ""))
end

-- Skinning: skill needed for a mob of `level` (vanilla).
local function skinLevelFor(skill)
    if skill < 100 then return 10 + math.floor(skill / 10) end
    return math.floor(skill / 5)
end

AskBot.SkinLevelFor = skinLevelFor -- for Hints.lua

local DIFF_LABEL = { optimal = "|cffff8040orange|r", medium = "|cffffff00yellow|r", easy = "|cff40c040green|r" }

--- What one craft's mats are worth (AH or vendor price, whether or not you have them),
--- whether a needed mat has no price, and whether your bags and bank hold them all.
-- The auction house's cut of a sale: 5% at the faction AHs (confirmed on Forever from an
-- "Auction successful" mail: 3x 1s 47c sold, 22c cut). Set in Junk.lua.
local AH_CUT = AskBot.Junk.AH_CUT

--- What a mat you already hold is worth to you: what you'd get selling it on the AH (after the
--- cut), or what it costs from a vendor (you'd only buy it again). nil if neither is known.
local function holdValue(id, steady)
    local price, source = reagentPrice(id, steady)
    if source == "AH" then return math.floor(((not steady and AskBot.Prices.Sale(id)) or price) * (1 - AH_CUT)) end
    return price
end

--- One craft's mats: ones you hold at holdValue, the rest at the buy price. `stock` (item id ->
--- count) overrides your bags and bank; `steady` prices AH mats at their usual price. Returns
--- cost, unknown (a mat to buy has no price), inBags.
local function matsValue(reagents, stock, steady)
    local cost, unknown, inBags = 0, false, true
    for _, g in ipairs(reagents) do
        local have = stock and (stock[g.id] or 0) or bagCount(g.id, true)
        local held, buy = math.min(have, g.count), math.max(0, g.count - have)
        if buy > 0 then inBags = false end
        local price, hv = reagentPrice(g.id, steady), holdValue(g.id, steady)
        if held > 0 and hv then cost = cost + hv * held end
        if buy > 0 then
            if price then cost = cost + price * buy else unknown = true end
        end
    end
    return cost, unknown, inBags
end

--- Skill-up chance of one craft at `skill`: 1 for orange, (grey - skill) / (grey - yellow) after.
local function craftChance(c, skill) return AskBot.Crafts.Chance(c, skill) end

--- What one craft's output sells for: the AH price less the cut, or a vendor's price if that's
--- more. Returns copper (for all `made`) and "AH" / "vendor", or nil.
local function saleValue(item, made)
    local P = AskBot.Prices
    if not (item and P) then return nil end
    local ah = P.Sale(item)
    local net = ah and math.floor(ah * (1 - AH_CUT)) or nil
    local vendor = P.VendorSell and P.VendorSell(item)
    if vendor and (not net or vendor > net) then return vendor * (made or 1), "vendor" end
    if net then return net * (made or 1), "AH" end
end

--- What one craft brings back: `mode` "vendor" = what vendors pay (fixed, whatever the AH
--- does); any other true value = the better of the AH (after its cut) and a vendor; nil = nil.
local function craftSale(c, mode)
    if not (mode and c.item) then return nil end
    if mode == "vendor" then
        local v = AskBot.Prices.VendorSell(c.item)
        return v and v * (c.made or 1) or nil
    end
    return (saleValue(c.item, c.made))
end

--- Does a trainer teach craft `c` (and you have any specialisation it needs)?
local function trainerTeaches(c)
    return c.trainCost ~= nil and AskBot.Crafts.Learnable(c)
end

--- Plays out levelling from `rank` to `target`: each point goes to the craft with the cheapest
--- expected cost per point (mats you hold at their sale value, the rest bought, training paid
--- once), using up your stock as it goes. Orange and yellow crafts you know or a trainer teaches.
--- Returns { steps = { { c, from, to, crafts } }, buy = { [id] = n }, cost, spare = { [id] = n },
--- reached } or nil.
local function planSkillUps(prof, rank, target, known, crafts, withProfit)
    local C = AskBot.Crafts
    local sales = 0
    local steady = withProfit == "vendor"
    local function sale(c) return craftSale(c, withProfit) or 0 end
    local stock, startStock, buy, learned = {}, {}, {}, {}
    local function have(id)
        if stock[id] == nil then stock[id] = bagCount(id, true); startStock[id] = stock[id] end
        return stock[id]
    end
    local function isKnown(c)
        local name = C.Name(c)
        return name and known[D.NameKey(name)]
    end
    local function trainCost(c) return c.trainCost or 0 end
    local steps, cost, skill = {}, 0, rank
    while skill < target do
        local best, bestCost
        for _, c in ipairs(crafts) do
            local colour = C.Colour(c, skill)
            if (colour == "orange" or colour == "yellow") and (isKnown(c) or trainerTeaches(c)) then
                for _, g in ipairs(c.reagents) do have(g.id) end
                local mats, unknown = matsValue(c.reagents, stock, steady)
                if not unknown then
                    local train = (isKnown(c) or learned[c]) and 0 or trainCost(c)
                    local perPoint = (mats - sale(c)) / craftChance(c, skill) + train / math.max(1, c.grey - skill)
                    if not bestCost or perPoint < bestCost then best, bestCost = c, perPoint end
                end
            end
        end
        if not best then break end
        local crafts = 1 / craftChance(best, skill)
        sales = sales + sale(best) * crafts
        if not learned[best] and not isKnown(best) then
            learned[best] = true
            cost = cost + trainCost(best)
        end
        for _, g in ipairs(best.reagents) do
            local need = g.count * crafts
            local fromStock = math.min(have(g.id), need)
            stock[g.id] = stock[g.id] - fromStock
            if need > fromStock then
                buy[g.id] = (buy[g.id] or 0) + need - fromStock
                cost = cost + (reagentPrice(g.id, steady) or 0) * (need - fromStock)
            end
        end
        local last = steps[#steps]
        if last and last.c == best then last.to, last.crafts = skill + 1, last.crafts + crafts
        else steps[#steps + 1] = { c = best, from = skill, to = skill + 1, crafts = crafts } end
        skill = skill + 1
    end
    if #steps == 0 then return nil end
    local spare = {}
    for id, n in pairs(startStock) do
        local left = math.floor(stock[id] + 0.001)
        if left > 0 and n > 0 then spare[id] = left end
    end
    return { steps = steps, buy = buy, cost = cost, spare = spare, reached = skill, sales = sales, vendor = steady }
end

--- "Plan to 150: ~28 crafts, ~1g 20s to buy" + recipe ranges, what to buy, what's left to sell.
local function sayPlan(plan, target)
    local C = AskBot.Crafts
    local crafts = 0
    for _, s in ipairs(plan.steps) do crafts = crafts + s.crafts end
    say("  " .. GOLD .. "Plan to " .. plan.reached .. "|r"
        .. (plan.reached < target and (GREY .. " (then nothing orange or yellow I can price)|r") or "")
        .. ": ~" .. math.ceil(crafts - 0.001) .. " crafts, ~" .. AskBot.Prices.Format(math.floor(plan.cost)) .. " to buy"
        .. (plan.vendor and plan.sales > 0 and (", ~" .. AskBot.Prices.Format(math.floor(plan.sales)) .. " back from vendors, "
            .. (plan.sales >= plan.cost and ("|cff40ff40+" .. AskBot.Prices.Format(math.floor(plan.sales - plan.cost)) .. " net|r")
                or ("~" .. AskBot.Prices.Format(math.floor(plan.cost - plan.sales)) .. " net"))) or "")
        .. (not plan.vendor and plan.sales > 0 and (", sell what you make for ~" .. AskBot.Prices.Format(math.floor(plan.sales))
            .. (plan.sales >= plan.cost and (" |cff40ff40(+" .. AskBot.Prices.Format(math.floor(plan.sales - plan.cost)) .. ")|r")
                or (GREY .. " (costs ~" .. AskBot.Prices.Format(math.floor(plan.cost - plan.sales)) .. ")|r"))) or ""))
    local parts = {}
    for i, s in ipairs(plan.steps) do
        if i > 4 then parts[#parts + 1] = GREY .. "+" .. (#plan.steps - 4) .. " more|r"; break end
        local name = C.Name(s.c) or "?"
        parts[#parts + 1] = s.from .. "-" .. s.to .. " " .. (s.c.item and itemLinkText(s.c.item) or (GOLD .. name .. "|r"))
            .. " x" .. math.ceil(s.crafts - 0.001)
    end
    say("    " .. table.concat(parts, ", "))
    local list = {}
    for id, n in pairs(plan.buy) do list[#list + 1] = { id = id, n = math.ceil(n - 0.001) } end
    table.sort(list, function(a, b) return a.id < b.id end)
    if #list > 0 then
        local p = {}
        for _, e in ipairs(list) do
            local _, where = reagentPrice(e.id)
            p[#p + 1] = e.n .. " " .. itemLinkText(e.id) .. (where == "AH" and AskBot.Prices.UnstableNote(e.id) or "")
        end
        say("    Buy: " .. table.concat(p, ", "))
    end
    local spare, value = {}, 0
    for id, n in pairs(plan.spare) do
        local price, source = reagentPrice(id)
        if source == "AH" then
            spare[#spare + 1] = { id = id, n = n }
            value = value + math.floor((AskBot.Prices.Sale(id) or price) * (1 - AH_CUT)) * n
        end
    end
    table.sort(spare, function(a, b) return a.id < b.id end)
    if #spare > 0 then
        local p = {}
        for _, e in ipairs(spare) do p[#p + 1] = e.n .. " " .. itemLinkText(e.id) end
        say("    " .. GREY .. "Not needed, sell for ~" .. AskBot.Prices.Format(value) .. ":|r " .. table.concat(p, ", "))
    end
end

--- "mats 1s 20c (in bags)", "mats 10c+", "mats ?"
local function matsLabel(e)
    return "mats " .. (e.cost > 0 and AskBot.Prices.Format(e.cost) or (e.unknown and "?" or "free"))
        .. (e.unknown and e.cost > 0 and "+" or "") .. (e.inBags and " |cff40ff40(in bags)|r" or "")
end

--- nearMe: skinning zones quickest first. here: true (the zone you're in) or a zone name: that
--- zone's beasts one by one.
local function answerSkillUp(prof, withProfit, nearMe, here)
    if prof == "Mining" or prof == "Herbalism" then return answerGatherBest(prof) end
    local rank = professionSkill(prof)
    if prof == "Skinning" then
        if rank == false then return say("You don't have Skinning. " .. trainerLink(prof)) end
        if not rank then
            return say("I can't read your Skinning skill here. You can skin beasts up to level 10 + skill/10 (skill/5 from"
                .. " 100), so skill 50 skins level 15 and 150 skins level 30; the highest you can skin give the most skill-ups.")
        end
        local top = skinLevelFor(rank)
        local lo = math.max(1, top - 4)
        -- Zones with the most beasts in [top - 4, top]: the best skill-up chances.
        local zones = {}
        -- Beasts by name, corrected by what you've seen in game (AskBotDB.creatureTypes).
        local seen = AskBotDB and AskBotDB.creatureTypes or {}
        local ids, inList = {}, {}
        for _, id in ipairs(D.beasts) do
            inList[id] = true
            if seen[id] ~= 0 then ids[#ids + 1] = id end
        end
        for id, v in pairs(seen) do
            if v == 1 and not inList[id] and NpcDB.name(id) and not AskBot.IsUnskinnableName(NpcDB.name(id)) then ids[#ids + 1] = id end
        end
        -- A beast whose middle level is in range is a good one ("core"); one that only reaches the
        -- range at its top level (13-15 when it starts at 15) counts a quarter, isn't pinned and is
        -- named last. Each zone's pin is the nearest spot dense with core beasts, not the nearest
        -- single spawn (a straggler at the zone edge among lower mobs).
        for _, id in ipairs(ids) do
            local minL, maxL = NpcDB.minLevel(id) or 0, NpcDB.maxLevel(id) or NpcDB.minLevel(id) or 0
            -- Rows spanning more than 4 levels are placeholders whose level isn't known (Forever's
            -- "Cat" 7-30, "Marsh Owl" 34-60; every real beast spans 0-2): left out.
            if maxL >= lo and minL <= top and maxL - minL <= 4 then
                local place = D.NpcPlace(id)
                local core = (minL + maxL) / 2 >= lo
                for _, s in ipairs(place and place.spawns or {}) do
                    if s.uiMapId and s.wx then
                        local z = zones[s.uiMapId]
                        if not z then
                            z = { mapId = s.uiMapId, count = 0, names = {}, nameList = {}, spawns = {}, core = {} }
                            zones[s.uiMapId] = z
                        end
                        z.count = z.count + (core and 1 or 0.25)
                        z.spawns[#z.spawns + 1] = { s = s, name = place.name }
                        if core then z.core[#z.core + 1] = z.spawns[#z.spawns] end
                        local n = z.names[place.name]
                        if not n then
                            n = { name = place.name, minL = minL, maxL = maxL, core = core }
                            z.names[place.name] = n
                            z.nameList[#z.nameList + 1] = n
                        end
                    end
                end
            end
        end
        local list = {}
        for _, z in pairs(zones) do
            table.sort(z.nameList, function(a, b)
                if a.core ~= b.core then return a.core end
                -- Highest you can skin first: a 19-20 beast counts as 19 when you skin up to 19.
                local ta, tb = math.min(a.maxL, top), math.min(b.maxL, top)
                if ta ~= tb then return ta > tb end
                return a.name < b.name
            end)
            list[#list + 1] = z
        end
        table.sort(list, function(a, b) return a.count > b.count end)
        -- A spot to skin: among `pool`'s spawns, the ones with the most of the zone's in-range beasts
        -- (core ones; all, if none) within 120 yards, at least three quarters of the best such
        -- count; the quickest of those to reach. The result carries `around` (that count).
        local RADIUS2 = 120 * 120
        local function spot(z, pool)
            local others = #z.core > 0 and z.core or z.spawns
            local dens, most = {}, 0
            for i, a in ipairs(pool) do
                local n = 0
                for _, b in ipairs(others) do
                    if a.s.inst == b.s.inst then
                        local dx, dy = a.s.wx - b.s.wx, a.s.wy - b.s.wy
                        if dx * dx + dy * dy <= RADIUS2 then n = n + 1 end
                    end
                end
                dens[i] = n
                if n > most then most = n end
            end
            local byName, places = {}, {}
            for i, e in ipairs(pool) do
                if dens[i] * 4 >= most * 3 then
                    local p = byName[e.name]
                    if not p then p = { kind = "beasts", name = e.name, spawns = {}, around = {} }; byName[e.name] = p; places[#places + 1] = p end
                    p.spawns[#p.spawns + 1] = e.s
                    p.around[e.s] = dens[i]
                end
            end
            local r = D.Rank(places)[1]
            if r then r.around = r.place.around[r.spawn] end
            return r
        end
        local function zoneBest(z) return spot(z, #z.core > 0 and z.core or z.spawns) end
        local function aroundText(r)
            return (r and r.around and r.around > 1) and (GREY .. " ~" .. r.around .. " around|r") or ""
        end

        -- "here" / "in <zone>": every beast of that zone in your range, highest level first, each
        -- with its own best spot.
        if here then
            local z, zoneName
            if here == true then
                local m = D.CurrentZoneMap and D.CurrentZoneMap()
                z, zoneName = m and zones[m], m and D.ZoneName(m)
            else
                local key = D.NameKey(here)
                for _, cand in ipairs(list) do
                    local n = D.ZoneName(cand.mapId)
                    if D.NameKey(n) == key or (not z and D.NameKey(n):find(key, 1, true)) then z, zoneName = cand, n end
                end
                zoneName = zoneName or here:gsub("(%a)([%w']*)", function(a, b) return a:upper() .. b end)
            end
            if not z then
                say("Skinning " .. rank .. ": no beasts of level " .. lo .. "-" .. top .. " in " .. GOLD .. tostring(zoneName or "this zone")
                    .. "|r that I know of." .. (list[1] and (" Try " .. GOLD .. D.ZoneName(list[1].mapId) .. "|r.") or ""))
                return
            end
            say("Skinning " .. rank .. " in " .. GOLD .. zoneName .. "|r: beasts of level " .. lo .. "-" .. top .. ", highest first:")
            local firstBest
            for i = 1, math.min(6, #z.nameList) do
                local n = z.nameList[i]
                local pool = {}
                for _, e in ipairs(z.spawns) do if e.name == n.name then pool[#pool + 1] = e end end
                local best = spot(z, pool)
                firstBest = firstBest or best
                local lv = n.minL == n.maxL and tostring(n.maxL) or (n.minL .. "-" .. n.maxL)
                say("  " .. (n.core and "" or GREY) .. n.name .. " " .. lv .. (n.core and "" or "|r") .. GREY .. ", " .. #pool .. " here|r"
                    .. (best and (" - " .. shortHow(best) .. aroundText(best) .. " " .. pinLink(best.place, best.spawn, "skinning")) or ""))
            end
            if #z.nameList > 6 then say(GREY .. "  +" .. (#z.nameList - 6) .. " more|r") end
            if firstBest then autoPin(firstBest.place, firstBest.spawn, "skinning") end
            return
        end

        -- "near me": among zones with a fair share of beasts (a quarter of the best zone's, and 3+),
        -- the quickest to reach first.
        if nearMe and #list > 0 then
            local floor, keep = math.max(3, list[1].count / 4), {}
            for _, z in ipairs(list) do
                if z.count >= floor then
                    z.best = zoneBest(z)
                    keep[#keep + 1] = z
                end
            end
            table.sort(keep, function(a, b)
                local ta, tb = a.best and a.best.time or math.huge, b.best and b.best.time or math.huge
                if ta ~= tb then return ta < tb end
                return a.count > b.count
            end)
            list = keep
        end
        say("Skinning " .. rank .. ": you can skin beasts up to level " .. top .. ". Most skill-ups from level " .. lo .. "-" .. top
            .. (#list > 0 and (nearMe and ", nearest first:" or ":") or "."))
        local firstBest
        for i = 1, math.min(3, #list) do
            local z = list[i]
            local best = z.best or zoneBest(z)
            firstBest = firstBest or best
            local names = {}
            for j = 1, math.min(3, #z.nameList) do names[j] = z.nameList[j].name end
            say("  " .. i .. ". " .. GOLD .. D.ZoneName(z.mapId) .. "|r: " .. table.concat(names, ", ")
                .. (#z.nameList > 3 and GREY .. " +" .. (#z.nameList - 3) .. "|r" or "")
                .. (best and (" - " .. shortHow(best) .. aroundText(best) .. " " .. pinLink(best.place, best.spawn, "skinning")) or ""))
        end
        if firstBest then autoPin(firstBest.place, firstBest.spawn, "skinning") end
        if #list > 0 then say(GREY .. "  More choice where you are: /ab skinning here|r") end
        return
    end
    if prof == "Fishing" then
        if rank == false then return say("You don't have Fishing. " .. trainerLink(prof)) end
        return say("Fishing " .. (rank or "?") .. ": every catch can give a skill-up; fish where the zone's fish don't get away. "
            .. trainerLink(prof))
    end
    local p = recordedProfessions()[prof]
    local C = AskBot.Crafts
    if C and C.status == "ready" and C.byProf[prof] then
        if rank == false and not p then return say("You don't have " .. prof .. ". " .. trainerLink(prof)) end
        rank = (rank ~= false and rank) or (p and p.rank)
        if not rank then return say("Open your " .. prof .. " window once so I can see your skill, then ask again.") end
        local known = {}
        for k in pairs(p and p.recipes or {}) do known[k] = true end
        local list, nextAt = {}, nil
        local crafts = C.byProf[prof]
        for _, c in ipairs(crafts) do
            local colour = C.Colour(c, rank)
            local name = C.Name(c)
            local isKnown = name and known[D.NameKey(name)]
            -- Not known and no trainer or recipe item teaches it (or it needs a specialisation you
            -- don't have): leave it out.
            if not isKnown and not C.Learnable(c) then
                colour = nil
            end
            if colour == "orange" or colour == "yellow" then
                local cost, unknown, inBags = matsValue(c.reagents, nil, withProfit == "vendor")
                -- "with profit" / "vendor": what the craft sells for comes off its cost.
                local sale = craftSale(c, withProfit)
                local how = isKnown and 1 or (trainerTeaches(c) and 2 or 3)
                -- A trainer recipe you haven't learned: add what it costs to train, so it ranks
                -- fairly against the ones you know.
                local train = how == 2 and c.trainCost or nil
                -- Cost per skill point: orange always gives one, yellow only with chance
                -- (grey - skill) / (grey - yellow); training is paid once, so spread it over the
                -- points the recipe can give before it goes grey.
                local chance = AskBot.Crafts.Chance(c, rank)
                local perPoint = (cost - (sale or 0)) / chance + (train or 0) / math.max(1, c.grey - rank)
                list[#list + 1] = { c = c, name = name or "?", colour = colour, how = how, cost = cost, unknown = unknown,
                    train = train, chance = chance, perPoint = perPoint, inBags = inBags, sale = sale }
            elseif colour == "unlearnable" and trainerTeaches(c) and (not nextAt or c.learn < nextAt) then
                nextAt = c.learn
            end
        end
        table.sort(list, function(a, b)
            -- Recipes you know and trainer recipes compete on cost per skill point (orange beats
            -- yellow only when it's no dearer per point); recipe items to hunt down go last.
            if (a.how == 3) ~= (b.how == 3) then return b.how == 3 end
            if a.unknown ~= b.unknown then return not a.unknown end
            if a.perPoint ~= b.perPoint then return a.perPoint < b.perPoint end
            if a.colour ~= b.colour then return a.colour == "orange" end
            if a.how ~= b.how then return a.how < b.how end
            return a.name < b.name
        end)
        local atCap = p and p.max and rank >= p.max
        say(prof .. " " .. rank .. (p and p.max and ("/" .. p.max) or "") .. ": cheapest skill-ups"
            .. (withProfit == "vendor" and (GREY .. " (vendoring what you make; AH mats at their usual price)|r")
                or withProfit and (GREY .. " (counting what you can sell them for)|r") or "")
            .. (atCap and (" |cffff8040(at your cap: train the next rank)|r " .. trainerLink(prof)) or "") .. ":")
        if #list == 0 then say(GREY .. "  Nothing orange or yellow at " .. rank .. ".|r") end
        local COLOUR = { orange = "|cffff8040orange|r", yellow = "|cffffff00yellow|r" }
        for i = 1, math.min(5, #list) do
            local e = list[i]
            local c = e.c
            local cost = matsLabel(e)
            if e.sale then
                local net = e.sale - e.cost
                cost = cost .. (withProfit == "vendor" and ", vendors " or ", sells ") .. AskBot.Prices.Format(e.sale) .. " "
                    .. (net >= 0 and ("|cff40ff40(+" .. AskBot.Prices.Format(net) .. ")|r")
                        or (GREY .. "(-" .. AskBot.Prices.Format(-net) .. ")|r"))
            end
            local how = e.how == 1 and GREY .. "(known)|r" or ("learn: " .. learnFrom(c)
                .. (e.train and (e.train == 0 and " free" or (" " .. AskBot.Prices.Format(e.train))) or ""))
            local odds = e.colour == "yellow" and (GREY .. " " .. math.floor(e.chance * 100 + 0.5) .. "%|r") or ""
            say("  " .. (c.item and itemLinkText(c.item) or (GOLD .. e.name .. "|r")) .. " " .. COLOUR[e.colour] .. odds .. " - " .. cost
                .. " " .. how .. " " .. makeLink("list", function() answerMats(craftAsRecipe(c), prof, 1) end))
        end
        if p and p.max and rank < p.max then
            local plan = planSkillUps(prof, rank, p.max, known, crafts, withProfit)
            if plan then sayPlan(plan, p.max) end
        end
        if nextAt then say(GREY .. "  New trainer recipes at " .. nextAt .. ".|r " .. trainerLink(prof)) end
        return
    end
    if p then
        say(GREY .. "(Only recipes you know: " .. ((C and C.why) or ("no " .. prof .. " recipe data")) .. ".)|r")
    end
    if not p then
        if rank == false then return say("You don't have " .. prof .. ". " .. trainerLink(prof)) end
        return say("Open your " .. prof .. " window once so I can read your recipes, then ask again.")
    end
    rank = rank or p.rank
    local list = {}
    for _, r in pairs(p.recipes) do
        if r.diff == "optimal" or r.diff == "medium" then
            local cost, unknown, inBags = matsValue(r.reagents)
            list[#list + 1] = { r = r, cost = cost, unknown = unknown, inBags = inBags }
        end
    end
    table.sort(list, function(a, b)
        if a.r.diff ~= b.r.diff then return a.r.diff == "optimal" end
        if a.unknown ~= b.unknown then return not a.unknown end
        if a.cost ~= b.cost then return a.cost < b.cost end
        return a.r.name < b.r.name
    end)
    local atCap = p.max and rank and rank >= p.max
    say(prof .. " " .. (rank or "?") .. (p.max and ("/" .. p.max) or "") .. ": cheapest skill-ups"
        .. (atCap and (" |cffff8040(at your cap: train the next rank)|r " .. trainerLink(prof)) or "") .. ":")
    if #list == 0 then
        return say(GREY .. "  Nothing orange or yellow. Learn new recipes: |r" .. trainerLink(prof))
    end
    for i = 1, math.min(4, #list) do
        local e = list[i]
        local r = e.r
        local cost = matsLabel(e)
        say("  " .. (r.item and itemLinkText(r.item) or (GOLD .. r.name .. "|r")) .. " " .. DIFF_LABEL[r.diff] .. " - " .. cost
            .. " " .. makeLink("list", function() answerMats(r, prof, 1) end))
    end
    if p.seen and time and time() - p.seen > 3 * 86400 then
        say(GREY .. "  (From when you last opened your " .. prof .. " window.)|r")
    end
end

--- "blacksmithing for profit": crafts you know (or a trainer teaches at your skill) whose output
--- sells for more than its mats bought now. Mats are priced at what you'd pay, so the profit
--- holds craft after craft, not just while your bags last.
local function answerProfit(prof)
    local p = recordedProfessions()[prof]
    local rank = professionSkill(prof)
    if rank == false and not p then return say("You don't have " .. prof .. ". " .. trainerLink(prof)) end
    rank = (rank ~= false and rank) or (p and p.rank)
    local P = AskBot.Prices
    if not (P and P.Available()) then return say("I need Auctionator's prices for that: install it and scan the AH.") end
    local C = AskBot.Crafts
    local entries, unpriced = {}, 0
    local function add(name, item, made, reagents, colour, learn)
        local sale, where = saleValue(item, made)
        local cost, unknown = matsValue(reagents, {})
        if not sale or unknown then unpriced = unpriced + 1; return end
        if sale > cost then
            entries[#entries + 1] = { name = name, item = item, made = made or 1, sale = sale, where = where, cost = cost,
                profit = sale - cost, colour = colour, learn = learn, reagents = reagents }
        end
    end
    local known = p and p.recipes or {}
    if C and C.status == "ready" and C.byProf[prof] and rank then
        for _, c in ipairs(C.byProf[prof]) do
            local name = C.Name(c)
            local isKnown = name and known[D.NameKey(name)]
            local colour = C.Colour(c, rank)
            if c.item and (isKnown or (trainerTeaches(c) and colour ~= "unlearnable")) then
                add(name or "?", c.item, c.made, c.reagents, colour, not isKnown and c or nil)
            end
        end
    elseif p then
        local COLOUR = { optimal = "orange", medium = "yellow", easy = "green", trivial = "grey" }
        for _, r in pairs(p.recipes) do
            if r.item then add(r.name, r.item, r.made, r.reagents, COLOUR[r.diff]) end
        end
    else
        return say("Open your " .. prof .. " window once so I can read your recipes, then ask again.")
    end
    table.sort(entries, function(a, b)
        if a.profit ~= b.profit then return a.profit > b.profit end
        return a.name < b.name
    end)
    say(prof .. (rank and (" " .. rank) or "") .. ": most profitable crafts" .. GREY .. " (sale less the AH cut, mats bought)|r"
        .. (#entries > 0 and ":" or "."))
    if #entries == 0 then say("  Nothing sells for more than its mats cost right now.") end
    local TAG = { orange = " |cffff8040(skill-up)|r", yellow = " |cffffff00(skill-up)|r" }
    for i = 1, math.min(5, #entries) do
        local e = entries[i]
        local each = e.made > 1 and (" x" .. e.made) or ""
        say("  " .. itemLinkText(e.item) .. each .. " |cff40ff40+" .. AskBot.Prices.Format(e.profit) .. "|r"
            .. GREY .. " (sells " .. AskBot.Prices.Format(e.sale) .. (e.where == "vendor" and " to a vendor" or "")
            .. ", mats " .. AskBot.Prices.Format(e.cost) .. ")|r"
            .. (e.where == "AH" and (AskBot.Prices.ThinNote(e.item) .. AskBot.Prices.UnstableNote(e.item)) or "") .. (TAG[e.colour] or "")
            .. (e.learn and (" learn: " .. learnFrom(e.learn)) or "")
            .. " " .. makeLink("list", function()
                answerMats({ name = e.name, item = e.item, made = e.made, reagents = e.reagents }, prof, 1)
            end))
    end
    if unpriced > 0 then
        say(GREY .. "  " .. unpriced .. " more with no price for the item or a mat: scan the AH to include them.|r")
    end
end

-- "mats for 3 linen bag", "what do I need to make Linen Bag", "recipe for X", "how do I level tailoring"
local MATS_PATTERNS = { "^mats for (.+)$", "^materials for (.+)$", "^reagents for (.+)$", "^what do i need to make (.+)$",
    "^what does it take to make (.+)$", "^shopping list for (.+)$", "^how much to make (.+)$", "^cost to make (.+)$",
    "^cost of making (.+)$", "^(.+) mats$", "^(.+) materials$", "^how do i make (.+)$", "^how to make (.+)$",
    "^can i make (.+)$", "^cost to craft (.+)$", "^cost of crafting (.+)$", "^how much to craft (.+)$",
    "^what does it cost to make (.+)$", "^what does it cost to craft (.+)$", "^how much does it cost to make (.+)$",
    "^how much does it cost to craft (.+)$", "^price to make (.+)$", "^price to craft (.+)$", "^craft cost (.+)$",
    "^crafting cost (.+)$", "^(.+) craft cost$", "^(.+) crafting cost$", "^mats to make (.+)$", "^mats to craft (.+)$" }
local RECIPE_PATTERNS = { "^recipe for (.+)$", "^pattern for (.+)$", "^plans for (.+)$", "^formula for (.+)$",
    "^schematic for (.+)$", "^where do i get the recipe for (.+)$", "^where do i get the pattern for (.+)$",
    "^where do i get the plans for (.+)$", "^where do i get the formula for (.+)$", "^where do i get the schematic for (.+)$",
    "^where can i get the recipe for (.+)$", "^where can i learn (.+)$", "^how do i learn (.+)$", "^where do i learn (.+)$",
    "^who teaches (.+)$", "^where is the recipe for (.+)$", "^when can i learn (.+)$", "^when do i learn (.+)$",
    "^when can i make (.+)$", "^when can i craft (.+)$", "^what skill for (.+)$", "^what skill do i need for (.+)$",
    "^what level can i learn (.+)$", "^what skill to make (.+)$", "^what skill to learn (.+)$" }
local SKILLUP_PATTERNS = { "^how do i level (.+)$", "^how to level (.+)$", "^how should i level (.+)$", "^level up (.+)$",
    "^levelling (.+)$", "^leveling (.+)$", "^skill up (.+)$", "^(.+) skill ?ups?$", "^(.+) skill up plan$", "^plan (.+)$", "^(.+) plan$", "^plan for (.+)$",
    "^(.+) levelling$", "^(.+) leveling$", "^(.+) guide$", "^best (.+) skill ?ups$", "^what (.+) should i craft$",
    "^what should i craft for (.+)$",
    -- Skinning only: "skinning here", "skinning in Darkshore" (other professions + "in X" mean a trainer there).
    "^(skinning) here$", "^(skinning) around here$", "^(skinning) in this zone$", "^(skinning) in [%a' ]+$" }
-- Looser: a levelling word anywhere plus a profession ("cheapest leveling [Blacksmithing (Apprentice)]").
local SKILLUP_WORDS = { " leveling ", " levelling ", " level up ", " skill up ", " skill ups ", " skillup ", " skillups ",
    " to level ", " i level " }
local SKILLUP_FILLER = { cheapest = true, way = true, to = true, the = true, a = true, my = true, up = true,
    apprentice = true, journeyman = true, expert = true, artisan = true, master = true }

-- "[Blacksmithing] for profit", "profit tailoring", "most profitable tailoring"
local PROFIT_PATTERNS = { "^(.+) for profit$", "^(.+) for money$", "^profit (.+)$", "^profit from (.+)$",
    "^(.+) profits?$", "^most profitable (.+)$", "^profitable (.+)$", "^(.+) to sell$", "^make money with (.+)$",
    "^make money from (.+)$" }
local function profitProfession(q)
    for _, pattern in ipairs(PROFIT_PATTERNS) do
        local s = q:match(pattern)
        s = s and s:gsub("^what ", ""):gsub(" crafts?$", ""):gsub("^crafting ", "")
        local prof = s and professionNamed(s)
        if prof then return prof end
    end
end

--- The profession a skill-up question names, or nil.
local function skillUpProfession(q)
    for _, pattern in ipairs(SKILLUP_PATTERNS) do
        local s = q:match(pattern)
        local prof = s and professionNamed(s)
        if prof then return prof end
    end
    local padded = " " .. q .. " "
    if padded:find(" trainers? ") then return nil end
    for _, w in ipairs(SKILLUP_WORDS) do
        if padded:find(w, 1, true) then return (professionNamed(q)) end
    end
    -- Misspellings (levling, lvling, leveing, lvl) and "cheapest [Blacksmithing]" with nothing else.
    local others = false
    for word in q:gmatch("%S+") do
        if word:match("^l[ev]*l+i?n?g?$") or word:match("^l[ev]*l+i?n?g?up$") or word:match("^lv?l+$") then
            return (professionNamed(q))
        end
        if not (SKILLUP_FILLER[word] or professionNamed(word)) then others = true end
    end
    if not others and padded:find(" cheapest ", 1, true) then return (professionNamed(q)) end
end

-- "level blacksmithing vendor": skill-ups that vendor what you make (needs a levelling word, as
-- "blacksmithing vendor" alone could be a merchant).
-- "level [Leatherworking] AH": sell what you make on the AH (the "with profit" mode).
-- One table (mode -> endings) to stay under the file's 200-locals limit.
local PLAN_ENDINGS = {
    { mode = "vendor", " and vendor what i make", " and vendor everything", " and vendor it", " and vendor them",
        " and vendor", " vendoring everything", " vendoring it", " vendoring them", " vendoring", " by vendoring",
        " to vendor", " for vendor", " for vendoring", " for vendors", " selling to vendors", " selling to vendor",
        " sell to vendor", " sell to vendors", " with vendoring", " vendor everything", " vendor it", " vendor" },
    { mode = true, " and sell on the ah", " and sell on the auction house", " selling on the ah",
        " selling on the auction house", " sell on the ah", " sell on the auction house", " on the ah",
        " on the auction house", " for the ah", " for ah", " to the ah", " with ah", " auction house", " ah" } }

--- "level [Blacksmithing] with profit" / "... AH" / "... vendor": the profession, and the mode
--- (true = count what crafts sell for; "vendor" = what vendors pay, with AH mats at their usual price).
local function withProfitProfession(q)
    for _, endings in ipairs(PLAN_ENDINGS) do
        for _, w in ipairs(endings) do
            if q:sub(-#w) == w then
                local prof = skillUpProfession(q:sub(1, -#w - 1))
                if prof then return prof, endings.mode end
            end
        end
    end
    local base = q:gsub(" with profits?$", ""):gsub(" profitably$", ""):gsub(" and profit$", "")
    if base == q then return nil end
    return skillUpProfession(base) or professionNamed(base), true
end

--- Is `q` a profession question that needs your own recipes or skills? (For "!ask".)
-- "... from scratch": price every mat as bought, ignoring what you hold.
local IGNORE_HELD = { " from scratch", " ignoring bags", " ignoring my bags", " ignore bags", " ignore my bags",
    " buying everything", " buying all", " buying all mats", " without my mats", " ignoring what i have",
    " ignoring what i hold", " ignore what i have", " ignore what i hold", " fresh" }
local function stripIgnoreHeld(q)
    for _, w in ipairs(IGNORE_HELD) do
        if q:sub(-#w) == w then return q:sub(1, -#w - 1), true end
    end
    return q, false
end

local function personalProfession(q)
    q = stripIgnoreHeld(q)
    for _, pattern in ipairs(MATS_PATTERNS) do
        if q:match(pattern) then return true end
    end
    if skillUpProfession(q) or profitProfession(q) or withProfitProfession(q) then return true end
    return q == "what should i craft"
end

--- Answers profession questions; returns true if it did.
local function professionQuestion(q, isServiceQuestion)
    local withProfit, mode = withProfitProfession(q)
    if withProfit then answerSkillUp(withProfit, mode); return true end
    local forProfit = profitProfession(q)
    if forProfit then answerProfit(forProfit); return true end
    -- Skill-ups need a profession named.
    local skillUp = skillUpProfession(q)
    if skillUp then
        local padded = " " .. q .. " "
        local near = padded:find(" near me ", 1, true) or padded:find(" nearby ", 1, true)
            or padded:find(" closest ", 1, true) or padded:find(" nearest ", 1, true)
        -- "here" (also "this zone", "around here"), or "in <zone>": one zone, beast by beast.
        local here = (padded:find(" here ", 1, true) or padded:find(" this zone ", 1, true) or padded:find(" this area ", 1, true)) and true
            or q:match(" in ([%a' ]+)$")
        answerSkillUp(skillUp, nil, near and true, here)
        return true
    end
    if q == "what should i craft" then
        local any, done = false, {}
        for prof in pairs(recordedProfessions()) do any = true; done[prof] = true; answerSkillUp(prof) end
        for _, p in ipairs(PROFESSIONS) do
            if p.craft and not done[p[1]] and professionSkill(p[1]) then any = true; answerSkillUp(p[1]) end
        end
        if not any then say("Open a profession window once so I can read your recipes, then ask again.") end
        return true
    end
    local matsQ, ignoreHeld = stripIgnoreHeld(q)
    for _, pattern in ipairs(MATS_PATTERNS) do
        local s = matsQ:match(pattern)
        if s and not professionNamed(s) then
            local count = tonumber(s:match("^(%d+) ")) or tonumber(s:match(" x ?(%d+)$")) or tonumber(s:match(" (%d+)$"))
            s = s:gsub("^%d+ ", ""):gsub(" x ?%d+$", ""):gsub(" %d+$", ""):gsub("^an? ", ""):gsub("^the ", "")
            local recipe, prof
            if not AskBot.asker then recipe, prof = knownRecipe(s) end
            if recipe then answerMats(recipe, prof, count, ignoreHeld); return true end
            local c = craftFor(s)
            if c then
                answerMats(craftAsRecipe(c), c.prof, count, ignoreHeld)
                if not AskBot.asker then
                    say(GREY .. "  You don't know it yet (" .. c.prof .. " " .. c.learn .. "), learn: |r" .. learnFrom(c))
                end
                return true
            end
            -- Not one of yours: where to learn it (or how to let AskBot read your recipes).
            local isRecipe = false
            local key = D.NameKey(s)
            for _, e in ipairs(D.recipeItems) do if e[1] == key then isRecipe = true; break end end
            if isRecipe then
                if not next(recordedProfessions()) then
                    say(GREY .. "I haven't seen your recipes yet: open your profession window once.|r")
                end
                say("You don't know how to make that yet.")
                answerRecipe(s)
                return true
            end
            if pattern ~= "^how do i make (.+)$" and pattern ~= "^how to make (.+)$" and pattern ~= "^can i make (.+)$" then
                if next(recordedProfessions()) then Out.miss("None of your recipes makes \"" .. s .. "\".", s); return true end
                say("Open your profession window once so I can read your recipes, then ask again.")
                return true
            end
        end
    end
    for _, pattern in ipairs(RECIPE_PATTERNS) do
        local s = q:match(pattern)
        if s and not professionNamed(s) then
            s = s:gsub("^an? ", ""):gsub("^the ", "")
        end
        -- A real recipe wins over a service word in its name ("fine *leather* boots").
        local isRecipe = false
        if s and not professionNamed(s) then
            isRecipe = craftFor(s) ~= nil or (not AskBot.asker and knownRecipe(s) ~= nil)
            if not isRecipe then
                local key = D.NameKey(s)
                for _, e in ipairs(D.recipeItems) do if e[1] == key then isRecipe = true; break end end
            end
        end
        if s and not professionNamed(s) and (isRecipe or not isServiceQuestion()) then
            answerRecipe(s)
            return true
        end
    end
    return false
end

--- A recipe shift-clicked from a profession window, "[Blacksmithing: Bronze Shortsword]" (a
--- link, or the same typed in brackets), as the question to answer: "mats for X" (what you
--- hold, the cost and the AH profit), "mats for 3 X", "... from scratch", or "recipe for X"
--- when the words around it ask where to learn it. nil if there's no such link.
function Professions.craftLinkQuestion(question)
    local text = question:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    local s, e, prof, name = text:find("%[([%a ]+): ([^%]]+)%]")
    if not s then return nil end
    local craft = false
    for _, p in ipairs(PROFESSIONS) do
        if p.craft and p[1]:lower() == prof:lower() then craft = true end
    end
    if not craft then return nil end
    local rest = (text:sub(1, s - 1) .. " " .. text:sub(e + 1)):gsub("|H.-|h.-|h", " "):gsub("|H[^|]*|h", " "):gsub("|h", " ")
    rest = " " .. rest:lower():gsub("[^%w ]", " "):gsub("%s+", " ") .. " "
    name = name:gsub("^%s+", ""):gsub("%s+$", "")
    for _, w in ipairs({ " recipe ", " pattern ", " plans ", " learn ", " teaches ", " teach ", " where ", " when " }) do
        if rest:find(w, 1, true) then return "recipe for " .. name end
    end
    local count = tonumber(rest:match(" x? ?(%d+) "))
    local _, ignoreHeld = stripIgnoreHeld((rest:gsub("%s+$", "")))
    return "mats for " .. (count and count > 1 and (count .. " ") or "") .. name .. (ignoreHeld and " from scratch" or "")
end

-- For the files loaded after this one.
Professions.professionSkill, Professions.gatherLookup = professionSkill, gatherLookup
Professions.answerGather, Professions.answerGatherBest = answerGather, answerGatherBest
Professions.professionQuestion, Professions.recordRecipes = professionQuestion, recordRecipes
Professions.personalProfession, Professions.reagentPrice = personalProfession, reagentPrice
Professions.professionNamed, Professions.matsValue = professionNamed, matsValue
