-- Integrations.lua
-- Optional extras from other addons, each used only when installed:
--   AtlasLoot (Forever build): dungeon/raid boss loot tables and drop rates.
--   Auctionator: auction house prices.

local ADDON_NAME, AskBot = ...
local D = AskBot.Data

--------------------------------------------------------------------------------------------
-- AtlasLoot
--------------------------------------------------------------------------------------------

local Loot = {
    status = "absent", -- absent | loading | ready
    byItem = {},       -- itemID -> list of { boss = boss, rate = number? }
    bossNames = {},    -- list of { key, boss, displayName } for D.FindByName
    instanceNames = {},
    instances = {},
}
AskBot.Loot = Loot

local LOOT_MODULES = { "AtlasLootClassic_DungeonsAndRaids" }

local function stripCodes(s)
    s = tostring(s or ""):gsub("|T.-|t", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    return (s:match("^%s*(.-)%s*$"))
end

local function firstNpcId(npcID)
    if type(npcID) == "table" then return npcID[1] end
    return npcID
end

--- Drop rate (percent) from AtlasLoot's table, or nil.
function Loot.DropRate(npcId, itemId)
    local dr = _G.AtlasLoot and AtlasLoot.Data and AtlasLoot.Data.Droprate
    if not dr or not dr.GetData then return nil end
    local ok, rate = pcall(dr.GetData, dr, npcId, itemId)
    return ok and rate or nil
end

-- Item names AtlasLoot knows but Questie doesn't arrive asynchronously from the server.
local pendingNames = {}
local function addItemName(id, name)
    if name and not D.itemIds[id] then
        D.itemIds[id] = true
        D.itemNames[#D.itemNames + 1] = { D.NameKey(name), id, name }
    end
end

local itemEvents = CreateFrame("Frame")
itemEvents:RegisterEvent("GET_ITEM_INFO_RECEIVED")
itemEvents:SetScript("OnEvent", function(_, _, itemId, success)
    if pendingNames[itemId] then
        pendingNames[itemId] = nil
        if success ~= false and C_Item and C_Item.GetItemNameByID then
            addItemName(itemId, C_Item.GetItemNameByID(itemId))
        end
    end
end)

local function requestName(id)
    if D.itemIds[id] or not C_Item then return end
    local name = C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
    if name then
        addItemName(id, name)
    elseif C_Item.RequestLoadItemDataByID then
        pendingNames[id] = true
        C_Item.RequestLoadItemDataByID(id)
    end
end

--- Index AtlasLoot's loot modules. Runs as a coroutine (yields between instances).
function Loot.Build()
    local AL = _G.AtlasLoot
    if not (AL and AL.ItemDB and AL.ItemDB.Storage and AL.Loader) then
        Loot.status = "absent"
        return
    end
    Loot.status = "loading"

    -- Load the modules through AtlasLoot's own loader (it defers loading during combat).
    for _, name in ipairs(LOOT_MODULES) do
        local loaded = false
        local result = AL.Loader:LoadModule(name, function() loaded = true end)
        if result == true then loaded = true end
        if result == nil or result == "DISABLED" or result == "MISSING" then loaded = nil end
        while loaded == false do coroutine.yield() end
    end

    for _, moduleName in ipairs(LOOT_MODULES) do
        local mod = AL.ItemDB.Storage[moduleName]
        if type(mod) == "table" then
            for key, inst in pairs(mod) do
                if type(key) == "string" and key:sub(1, 2) ~= "__" and type(inst) == "table" and type(inst.items) == "table" then
                    local instance = {
                        key = key, name = stripCodes(inst.name or key), areaId = inst.MapID,
                        levelRange = type(inst.LevelRange) == "table" and inst.LevelRange or nil,
                        bosses = {},
                    }
                    for _, b in ipairs(inst.items) do
                        if type(b) == "table" and b.name then
                            local boss = { name = stripCodes(b.name), npcId = firstNpcId(b.npcID), instance = instance, items = {} }
                            local seen = {}
                            for difficulty, list in pairs(b) do
                                if type(difficulty) == "number" and type(list) == "table" then
                                    for _, entry in ipairs(list) do
                                        local id = type(entry) == "table" and entry[2]
                                        if type(id) == "number" and id > 0 and not seen[id] then
                                            seen[id] = true
                                            boss.items[#boss.items + 1] = id
                                            local sources = Loot.byItem[id]
                                            if not sources then sources = {}; Loot.byItem[id] = sources end
                                            sources[#sources + 1] = { boss = boss, rate = boss.npcId and Loot.DropRate(boss.npcId, id) }
                                            requestName(id)
                                        end
                                    end
                                end
                            end
                            if #boss.items > 0 then
                                instance.bosses[#instance.bosses + 1] = boss
                                Loot.bossNames[#Loot.bossNames + 1] = { D.NameKey(boss.name), boss, boss.name }
                            end
                        end
                    end
                    if #instance.bosses > 0 then
                        Loot.instances[#Loot.instances + 1] = instance
                        Loot.instanceNames[#Loot.instanceNames + 1] = { D.NameKey(instance.name), instance, instance.name }
                    end
                    coroutine.yield()
                end
            end
        end
    end
    Loot.status = "ready"
end

--------------------------------------------------------------------------------------------
-- Crafting data: every recipe with its skill colours, reagents, recipe item and trainer cost,
-- baked from ForeverRecipes into RecipeData.lua (tools/frbake.lua): Forever's own numbers.
--------------------------------------------------------------------------------------------

local Crafts = {
    status = "absent", -- absent | ready
    bySpell = {},      -- spell id -> craft
    byProf = {},       -- profession name -> list of crafts
    list = {},
}
AskBot.Crafts = Crafts

--- craft = { spell, item, made, prof, learn, yellow, green, grey, reagents = { { id, count } },
--- recipe (item that teaches it), trainCost (copper a trainer charges; nil = no trainer teaches
--- it, 0 = free or automatic), spec (specialisation spell it needs), name }
--- (skill colours: orange from `learn`, yellow from `yellow`, green from `green`, grey from `grey`).
function Crafts.Build(data)
    Crafts.bySpell, Crafts.byProf, Crafts.list, Crafts.byItem = {}, {}, {}, {}
    Crafts.status, Crafts.why, Crafts.version = "absent", "RecipeData.lua is missing", nil
    if not (data and data.crafts) then return end
    local spells = {}
    for spell in pairs(data.crafts) do spells[#spells + 1] = spell end
    table.sort(spells)
    for _, spell in ipairs(spells) do
        local d = data.crafts[spell]
        local c = { spell = spell, prof = d[1], learn = d[2], yellow = d[3], green = d[4], grey = d[5],
            item = d[6] or nil, made = d[7] or 1, recipe = d[8] or nil, trainCost = d[9] or nil,
            spec = d[10] or nil, name = d[11], reagents = {} }
        local r = d[12] or {}
        for i = 1, #r, 2 do c.reagents[#c.reagents + 1] = { id = r[i], count = r[i + 1] } end
        Crafts.bySpell[spell] = c
        Crafts.list[#Crafts.list + 1] = c
        local l = Crafts.byProf[c.prof]
        if not l then l = {}; Crafts.byProf[c.prof] = l end
        l[#l + 1] = c
        if c.item then
            local m = Crafts.byItem[c.item]
            if not m then m = {}; Crafts.byItem[c.item] = m end
            m[#m + 1] = c
        end
    end
    -- Easiest to learn first: a recipe you can get, then the lowest skill.
    for _, m in pairs(Crafts.byItem) do
        table.sort(m, function(a, b)
            local la, lb = (a.trainCost or a.recipe) and 0 or 1, (b.trainCost or b.recipe) and 0 or 1
            if la ~= lb then return la < lb end
            if a.learn ~= b.learn then return a.learn < b.learn end
            return a.spell < b.spell
        end)
    end
    Crafts.status, Crafts.why, Crafts.version = "ready", nil, data.version
end
Crafts.Build(AskBot.RecipeData)

--- Records, for the offline profession planner (planner/build.lua), each craft product's vendor
--- sell price and each recipe item's required character level: AskBotDB.itemInfo[id] =
--- { minLevel, sellPrice }. Runs after login in batches of 100 a second; items the client hasn't
--- cached yet are requested and read on a second pass. Items already recorded are skipped.
function Crafts.RecordItemInfo()
    local get = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if not (get and C_Timer) then return end
    AskBotDB = AskBotDB or {}
    AskBotDB.itemInfo = AskBotDB.itemInfo or {}
    local info, request = AskBotDB.itemInfo, C_Item and C_Item.RequestLoadItemDataByID
    local ids, seen = {}, {}
    for _, c in ipairs(Crafts.list or {}) do
        for _, id in ipairs({ c.item or 0, c.recipe or 0 }) do
            if id > 0 and not seen[id] and not info[id] then seen[id] = true; ids[#ids + 1] = id end
        end
    end
    local i, retry, missed = 1, true, {}
    local function step()
        for _ = 1, 100 do
            local id = ids[i]
            if not id then break end
            i = i + 1
            local name, _, _, _, minLevel, _, _, _, _, _, sellPrice = get(id)
            if name then
                info[id] = { minLevel or 0, sellPrice or 0 }
            else
                missed[#missed + 1] = id
                if request then pcall(request, id) end
            end
        end
        if ids[i] then
            C_Timer.After(1, step)
        elseif retry and #missed > 0 then
            retry, ids, i, missed = false, missed, 1, {}
            C_Timer.After(10, step)
        end
    end
    step()
end

-- Forever's profession talent tree (the legacy professions tree, 1187). Overtime (1225451)
-- raises the skill-up chance by 4% of itself per rank: yellow 87% is 90% with one rank. Read
-- the way ForeverRecipes does: purchased ranks are on the node, for committed entries only.
local OVERTIME = 1225451
local talentRanks
function Crafts.InvalidateTalents() talentRanks = nil end

local function readTalentRanks()
    local CT = C_Traits
    if not (CT and CT.GetConfigIDByTreeID and CT.GetTreeNodes and CT.GetNodeInfo and CT.GetEntryInfo
        and CT.GetDefinitionInfo) then return {} end
    local treeID = Constants and Constants.LegacyConsts and Constants.LegacyConsts.LEGACY_TREE_PROFESSIONS_ID or 1187
    local configID = CT.GetConfigIDByTreeID(treeID)
    local nodes = configID and CT.GetTreeNodes(treeID)
    if type(nodes) ~= "table" then return nil end
    local ranks = {}
    for _, nodeID in ipairs(nodes) do
        local node = CT.GetNodeInfo(configID, nodeID)
        for _, entryID in ipairs(node and node.entryIDs or {}) do
            local entry = CT.GetEntryInfo(configID, entryID)
            local def = entry and CT.GetDefinitionInfo(entry.definitionID)
            local spell = def and (def.spellID or def.overriddenSpellID)
            if spell then
                local committed = false
                for _, e in ipairs(node.entryIDsWithCommittedRanks or {}) do
                    if e == entryID then committed = true end
                end
                ranks[spell] = committed and (node.ranksPurchased or 0) or 0
            end
        end
    end
    return ranks
end

--- How much your talents raise a skill-up chance (0.04 per Overtime rank).
function Crafts.SkillUpBonus()
    if not talentRanks then
        local ok, r = pcall(readTalentRanks)
        if not (ok and r) then return 0 end -- tree not loaded yet: try again next time
        talentRanks = r
    end
    return 0.04 * (talentRanks[OVERTIME] or 0)
end

--- Skill-up chance of craft `c` at `skill`: 1 for orange, (grey - skill) / (grey - yellow) after,
--- raised by Overtime (at most 1).
function Crafts.Chance(c, skill)
    if skill < c.yellow then return 1 end
    local base = math.max(0.05, (c.grey - skill) / math.max(1, c.grey - c.yellow))
    return math.min(1, base * (1 + Crafts.SkillUpBonus()))
end

--- Can you learn craft `c` (ignoring skill)? A trainer or recipe item teaches it, and you have
--- the specialisation it needs. Recipes with no known source (some Forever ones) are out.
function Crafts.Learnable(c)
    if c.spec then
        local known = (IsPlayerSpell and IsPlayerSpell(c.spec)) or (IsSpellKnown and IsSpellKnown(c.spec))
        if not known then return false end
    end
    return c.trainCost ~= nil or c.recipe ~= nil
end

--- A craft's name: the recipe's (baked in), else what it makes or the spell's name.
function Crafts.Name(c)
    if c.name then return c.name end
    local n = c.item and ((C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(c.item)) or ItemDB.name(c.item))
    if not n then
        local getSpell = (C_Spell and C_Spell.GetSpellName) or GetSpellInfo
        n = getSpell and getSpell(c.spell)
    end
    c.name = n
    return n
end

--- Crafts called `name` (exact first, then containing it).
function Crafts.Find(name)
    local key = D.NameKey(name)
    local exact, partial = {}, {}
    for _, c in ipairs(Crafts.list) do
        local n = Crafts.Name(c)
        local k = n and D.NameKey(n)
        if k == key then exact[#exact + 1] = c
        elseif k and k:find(key, 1, true) then partial[#partial + 1] = c end
    end
    return #exact > 0 and exact or (#partial > 0 and partial or nil)
end

--- "orange" | "yellow" | "green" | "grey" | "unlearnable" (below `learn`) | nil (no colour data).
function Crafts.Colour(c, skill)
    if not skill then return nil end
    if skill < c.learn then return "unlearnable" end
    if c.yellow <= 0 or c.grey <= 0 then return nil end
    if skill < c.yellow then return "orange" end
    if skill < c.green then return "yellow" end
    if skill < c.grey then return "green" end
    return "grey"
end

--- An instance's levels: low, high, or nil. Its quests' levels (D.DungeonLevels) when it has
--- quests, as they follow Forever's changes; else AtlasLoot's recommended range. AtlasLoot's
--- LevelRange is { minEnter, recMin, recMax }, and the minimum to enter isn't a level to go at.
function Loot.Levels(instance)
    if instance.areaId then
        local lo, hi = D.DungeonLevels(instance.areaId)
        if lo then return lo, hi end
    end
    local r = instance.levelRange
    if not (r and r[1]) then return nil end
    if #r >= 3 then return r[2], r[3] end
    return r[1], r[#r]
end

--- A place for the instance's entrance(s), from QuestieDB's dungeon table, or nil.
function Loot.EntrancePlace(instance)
    if instance.entrance ~= nil then return instance.entrance or nil end
    instance.entrance = false
    local ok, dungeons = pcall(AskBot.Compat.Dungeons)
    local d = ok and type(dungeons) == "table" and instance.areaId and dungeons[instance.areaId]
    if d and type(d[4]) == "table" then
        local spawnList = {}
        for _, e in ipairs(d[4]) do
            if type(e) == "table" and e[1] then
                spawnList[e[1]] = spawnList[e[1]] or {}
                table.insert(spawnList[e[1]], { e[2], e[3] })
            end
        end
        local spawns = D.ResolveSpawns(spawnList)
        if #spawns > 0 then
            instance.entrance = { kind = "entrance", name = instance.name .. " entrance", spawns = spawns }
        end
    end
    return instance.entrance or nil
end

--------------------------------------------------------------------------------------------
-- Auctionator
--------------------------------------------------------------------------------------------

local Prices = {}
AskBot.Prices = Prices

function Prices.Available()
    return _G.Auctionator ~= nil and Auctionator.API and Auctionator.API.v1 ~= nil
end

local function call(fn, id)
    if not Prices.Available() or not Auctionator.API.v1[fn] then return nil end
    local ok, v = pcall(Auctionator.API.v1[fn], ADDON_NAME, id)
    return ok and v or nil
end

-- When Auctionator last stored each item's price (item id -> server time): its price is then
-- newer than any AHDB scan from before. Auctionator only keeps the day, so AskBot notes the time
-- itself as Auctionator stores a price: the Sell tab's check of an item, a search, its own scans,
-- and /ab refresh prices. Kept for a day in AskBotDB.ahSeen, so a /reload doesn't lose it.
local SEEN_SECONDS = 86400
local refreshedAt = {}
local hookedDB
--- Hooks Auctionator's price database (once per instance; it's made when Auctionator loads).
function Prices.WatchAuctionator()
    local db = Prices.Available() and Auctionator.Database
    if type(db) ~= "table" or type(db.SetPrice) ~= "function" or hookedDB == db or not hooksecurefunc then return end
    AskBotDB = AskBotDB or {}
    local seen = AskBotDB.ahSeen
    if type(seen) ~= "table" then seen = {}; AskBotDB.ahSeen = seen end
    local now = GetServerTime and GetServerTime() or 0
    for id, t in pairs(refreshedAt) do if t > (seen[id] or 0) then seen[id] = t end end
    for id, t in pairs(seen) do if now - t > SEEN_SECONDS then seen[id] = nil end end
    refreshedAt = seen
    hookedDB = db
    hooksecurefunc(db, "SetPrice", function(_, key, price)
        local id = type(key) == "string" and key:match("^%d+$") and tonumber(key)
        if id and price and price > 0 and GetServerTime then refreshedAt[id] = GetServerTime() end
    end)
end

--- AHDB's last scan of the item at your faction's AH: lowest buyout, server time; nil if none.
local function lastScan(id)
    local adb = _G.AuctionDB
    if not (id and type(adb) == "table" and adb.LastPrice and GetServerTime) then return nil end
    local ok, p = pcall(adb.LastPrice, adb, id, adb:PlayerHouse())
    if ok and type(p) == "table" and p[1] and p[2] and p[2] > 0 then return p[2], p[1] end
end

--- The latest AH price: Auctionator's, or AHDB's last scan when that's newer (Auctionator only
--- updates on its own scans and searches). Auctionator only knows the day, so on the same day
--- AHDB's full scan wins unless AskBot refreshed the item since. Returns price, age in days.
local function latest(id)
    local price, age = call("GetAuctionPriceByItemID", id), call("GetAuctionAgeByItemID", id)
    local scanned, ts = lastScan(id)
    if not scanned then return price, age end
    local scanAge = math.max(0, math.floor((GetServerTime() - ts) / 86400))
    if price and (age and age < scanAge or (refreshedAt[id] or 0) > ts) then return price, age end
    return scanned, scanAge
end

function Prices.Auction(id) return (latest(id)) end
function Prices.AgeDays(id) return select(2, latest(id)) end
-- What vendors charge. Auctionator's "vendor price" is what a vendor pays you (Ice Cold Milk: 6c,
-- sold at 25c), so AskBot records the merchants' prices itself (account-wide, per item: copper
-- for one) whenever a merchant window opens.
local function merchantPrices()
    AskBotDB = AskBotDB or {}
    AskBotDB.vendorPrices = AskBotDB.vendorPrices or {}
    return AskBotDB.vendorPrices
end

--- Records the price of each item the open merchant sells for gold (not tokens).
function Prices.RecordMerchant()
    local count = GetMerchantNumItems and GetMerchantNumItems() or 0
    local prices = merchantPrices()
    for i = 1, count do
        local id = GetMerchantItemID and GetMerchantItemID(i)
        local price, stack, extended
        if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
            local info = C_MerchantFrame.GetItemInfo(i)
            if info then price, stack, extended = info.price, info.stackCount, info.hasExtendedCost end
        elseif GetMerchantItemInfo then
            local _, _, p, q, _, _, _, ext = GetMerchantItemInfo(i)
            price, stack, extended = p, q, ext
        end
        if id and price and price > 0 and not extended then
            prices[id] = math.ceil(price / math.max(stack or 1, 1))
        end
    end
end

--- What a vendor charges for one: the price seen at a merchant, else (when Questie lists a
--- vendor for it) about 4x what a vendor pays, the usual markup. Returns price, estimated.
function Prices.VendorBuy(id)
    if not id then return nil end
    local seen = merchantPrices()[id]
    if seen then return seen, false end
    local sold = ItemDB and ItemDB.vendors and ItemDB.vendors(id)
    local sell = sold and #sold > 0 and Prices.VendorSell(id)
    if sell then return sell * 4, true end
end

-- AHDB (Auction House DataBase, global AuctionDB) keeps a price history per auction house from
-- its full scans. Its typical price is the median, over the last 30 days, of each day's lowest
-- buyout: one silly listing can't move it, unlike Auctionator's latest price.
local HISTORY_DAYS, MIN_DAYS = 30, 3

function Prices.HasHistory()
    local adb = _G.AuctionDB
    return type(adb) == "table" and type(adb.Typical) == "function"
end

-- Until then, the median of the lowest buyouts of AHDB's recent scans (MIN_SCANS or more) stands in:
-- prices swing within the day (Wool Cloth 1s 58c -> 50c in an hour), one scan can't be trusted.
local MIN_SCANS = 3

local function median(values)
    table.sort(values)
    local n = #values
    if n == 0 then return nil end
    if n % 2 == 1 then return values[(n + 1) / 2] end
    return math.floor((values[n / 2] + values[n / 2 + 1]) / 2)
end

--- Lowest buyouts of AHDB's scans of the item in the last `days` days, oldest first.
local function scanMins(id, days)
    local adb = _G.AuctionDB
    if not (type(adb.RecentHistory) == "function" and GetServerTime) then return {} end
    local ok, list = pcall(adb.RecentHistory, adb, id, adb:PlayerHouse())
    local from, mins = GetServerTime() - days * 86400, {}
    if ok and type(list) == "table" then
        for _, p in ipairs(list) do
            if p[1] and p[1] >= from and p[2] and p[2] > 0 then mins[#mins + 1] = p[2] end
        end
    end
    return mins
end

--- Typical AH price of the item at your faction's auction house, the days it's based on, and
--- the number of scans when it's from the recent scans only (AHDB has seen it on fewer than
--- MIN_DAYS days); nil when there's too little to go on.
function Prices.Typical(id)
    if not (id and Prices.HasHistory()) then return nil end
    local adb = _G.AuctionDB
    local ok, low, _, days = pcall(adb.Typical, adb, id, adb:PlayerHouse(), HISTORY_DAYS)
    if ok and low and low > 0 and days and days >= MIN_DAYS then return low, days end
    local mins = scanMins(id, 7)
    if #mins >= MIN_SCANS then return median(mins), (ok and days and days > 0) and days or 1, #mins end
end

-- The lowest buyout swinging this much between the scans of the last 2 days: a profit worked out
-- from the price now may be gone by the time yours is listed (84s 98c undercut to 59s 99c).
local UNSTABLE = 1.4

--- Has the item's lowest AH price swung a lot across the scans of the last 2 days?
function Prices.Unstable(id)
    if not (id and Prices.HasHistory()) then return false end
    local mins = scanMins(id, 2)
    if #mins < MIN_SCANS then return false end
    table.sort(mins)
    return mins[#mins] >= mins[1] * UNSTABLE
end

--- " price unstable" in orange when the item's AH price has been swinging, else "".
function Prices.UnstableNote(id)
    return Prices.Unstable(id) and " |cffff8040price unstable|r" or ""
end

-- Fewer listings than this and one seller sets the price (one overpriced listing looked like profit).
local THIN_SUPPLY = 3

--- How many AHDB saw listed at your faction's AH in a scan of the last 2 days, or nil.
function Prices.Listed(id)
    if not (id and Prices.HasHistory() and _G.AuctionDB.LastPrice) then return nil end
    local adb = _G.AuctionDB
    local ok, p = pcall(adb.LastPrice, adb, id, adb:PlayerHouse())
    local now = GetServerTime and GetServerTime()
    if ok and type(p) == "table" and p[1] and p[4] and now and now - p[1] < 2 * 86400 then return p[4] end
end

--- The listing count when so few are up that the price can't be trusted, else nil.
function Prices.Thin(id)
    local n = Prices.Listed(id)
    if n and n < THIN_SUPPLY then return n end
end

--- When AHDB last scanned your faction's AH (server time), or nil; and that house's saved data.
function Prices.LastScan()
    local adb = _G.AuctionDB
    if not (type(adb) == "table" and type(adb.SavedHouse) == "function") then return nil end
    local ok, house = pcall(adb.SavedHouse, adb, adb:PlayerHouse())
    local scans = ok and type(house) == "table" and house.scans
    local last = type(scans) == "table" and scans[#scans]
    if last then return last[1], house end
end

--- How many of the item AHDB's last scan saw, and how many are usually up: the median of the
--- scans before it in the last week. A scan without the item counts as none listed. nil with
--- fewer than MIN_SCANS earlier scans.
function Prices.Supply(id)
    local last, house = Prices.LastScan()
    local adb = _G.AuctionDB
    if not (id and last and GetServerTime and type(adb.RecentHistory) == "function") then return nil end
    local ok, points = pcall(adb.RecentHistory, adb, id, adb:PlayerHouse())
    if not (ok and type(points) == "table" and points[1]) then return nil end
    -- AHDB rolls older scans up by day, so scans from before the item's first point say nothing.
    local from, listed = math.max(GetServerTime() - 7 * 86400, points[1][1]), {}
    for _, scan in ipairs(house.scans) do if scan[1] >= from then listed[scan[1]] = 0 end end
    for _, p in ipairs(points) do if p[1] >= from then listed[p[1]] = p[4] or 0 end end
    local now, earlier = listed[last], {}
    for t, n in pairs(listed) do if t < last then earlier[#earlier + 1] = n end end
    if not now or #earlier < MIN_SCANS then return nil end
    return now, median(earlier)
end

--- " only 1 listed" in orange when the AH price rests on one or two listings, else "".
function Prices.ThinNote(id)
    local n = Prices.Thin(id)
    return n and (" |cffff8040only " .. n .. " listed|r") or ""
end

--- " usually 2s" in orange when buying at `price` now pays well over the item's usual AH price
--- (worth waiting for the spike to pass), else "".
function Prices.BuyNote(id, price)
    local typical = price and Prices.Typical(id)
    if typical and price > typical * 1.25 then return " |cffff8040usually " .. Prices.Format(typical) .. "|r" end
    return ""
end

--- What the item can be expected to sell for on the AH: the lower of the latest price and the
--- typical one, so a brief spike doesn't look like profit. Returns price, typical, spiked
--- (the latest is well above the typical one).
function Prices.Sale(id)
    local live = Prices.Available() and Prices.Auction(id) or nil
    local typical = Prices.Typical(id)
    if not typical then return live end
    if not live then return typical, typical end
    return math.min(live, typical), typical, live > typical * 1.25
end

--- AHDB's history key of random suffix gear ("itemID:bonusIDs") when AHDB has prices for that
--- suffix, else nil. AHDB keeps the item ID's history as all its suffixes together.
function Prices.SuffixKey(link)
    local adb = _G.AuctionDB
    if not (link and type(adb) == "table" and type(adb.SuffixKey) == "function") then return nil end
    local ok, key = pcall(adb.SuffixKey, adb, link)
    if ok and key and lastScan(key) then return key end
end

--- Prices.Sale for an item you hold (`link`): random suffix gear at its own suffix's prices.
--- Bandit Bracers of Strength (2026-12-07): 39s-49s typical for "of Strength", 21s-76s across
--- every suffix, and one listing at 89s.
function Prices.SaleOf(id, link)
    local key = Prices.SuffixKey(link)
    if not key then return Prices.Sale(id) end
    local live = lastScan(key)
    local typical = Prices.Typical(key)
    if not typical then return live end
    return math.min(live, typical), typical, live > typical * 1.25
end

--- What a vendor pays you for the item (from the game's item info), or nil.
function Prices.VendorSell(id)
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if not getInfo then return nil end
    local sell = select(11, getInfo(id))
    return (sell and sell > 0) and sell or nil
end

--- Is the auction house window open? (Searches only work then.)
function Prices.IsAHOpen()
    return (AuctionFrame and AuctionFrame:IsShown()) or (AuctionHouseFrame and AuctionHouseFrame:IsShown()) or false
end

-- Auctionator calls us back whenever new prices are stored (a search or a full scan).
local updateListeners = {}
local registeredForUpdates = false
local function listenForUpdates()
    if registeredForUpdates or not (Prices.Available() and Auctionator.API.v1.RegisterForDBUpdate) then return end
    registeredForUpdates = pcall(Auctionator.API.v1.RegisterForDBUpdate, ADDON_NAME, function()
        for token, fn in pairs(updateListeners) do fn(token) end
    end)
end

local function itemNameFor(id)
    return (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)) or (ItemDB and ItemDB.name(id))
end

--- Search the open auction house for these items through Auctionator, then call
--- onDone(results, reason) with results = { { id, before, after, age }, ... }.
--- reason is "done", "timeout", or an error message.
function Prices.Refresh(ids, onDone)
    local names, results = {}, {}
    for _, id in ipairs(ids) do
        local name = itemNameFor(id)
        if name then
            names[#names + 1] = name
            results[#results + 1] = { id = id, before = Prices.Auction(id) }
        end
    end
    if #names == 0 then return onDone(results, "no item names") end
    listenForUpdates()

    local token, finished, quietTimer, limitTimer = {}, false, nil, nil
    local function finish(reason)
        if finished then return end
        finished = true
        updateListeners[token] = nil
        if quietTimer then quietTimer:Cancel() end
        if limitTimer then limitTimer:Cancel() end
        local now = GetServerTime and GetServerTime()
        for _, r in ipairs(results) do
            if now and reason == "done" and call("GetAuctionAgeByItemID", r.id) == 0 then refreshedAt[r.id] = now end
            r.after, r.age = Prices.Auction(r.id), Prices.AgeDays(r.id)
        end
        onDone(results, reason)
    end
    -- Results can arrive in several batches; finish once they've been quiet for a moment.
    updateListeners[token] = function()
        if quietTimer then quietTimer:Cancel() end
        quietTimer = C_Timer.NewTimer(#names > 1 and 3 or 0.5, function() finish("done") end)
    end
    limitTimer = C_Timer.NewTimer(math.min(120, 10 + 3 * #names), function() finish("timeout") end)

    local ok, err = pcall(Auctionator.API.v1.MultiSearchExact, ADDON_NAME, names)
    if not ok then finish(tostring(err)) end
end

--- Items whose prices this character has asked about, for /ab refresh prices.
function Prices.Watch(id)
    if AskBotCharDB then
        AskBotCharDB.priceWatch = AskBotCharDB.priceWatch or {}
        AskBotCharDB.priceWatch[id] = true
    end
end

function Prices.WatchedIds()
    local ids = {}
    for id in pairs(AskBotCharDB and AskBotCharDB.priceWatch or {}) do ids[#ids + 1] = id end
    table.sort(ids)
    return ids
end

function Prices.Format(copper)
    if GetMoneyString then return GetMoneyString(copper, true) end
    local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = g .. "g" end
    if s > 0 then parts[#parts + 1] = s .. "s" end
    if c > 0 or #parts == 0 then parts[#parts + 1] = c .. "c" end
    return table.concat(parts, " ")
end
